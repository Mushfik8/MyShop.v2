import 'dart:async';

import 'package:drift/drift.dart';
import 'package:intl/intl.dart';

import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/finance_models.dart';
import '../../../core/domain/pos_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../database/app_database.dart';
import 'ledger_audit_outbox_writer.dart';
import 'tenancy_auth_repository.dart';

class FinancePurchasingRepository {
  FinancePurchasingRepository({
    required this._db,
    LedgerAuditOutboxWriter? ledgerWriter,
    int Function()? clockUtcMs,
  }) : _ledgerWriter = ledgerWriter ?? LedgerAuditOutboxWriter(db: _db),
       _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  final AppDatabase _db;
  final LedgerAuditOutboxWriter _ledgerWriter;
  final int Function() _clockUtcMs;

  Future<void> _writeTail = Future<void>.value();

  String _nextId() => _ledgerWriter.nextId();

  String? _trimToNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  List<String>? _resolveScopedStoreIds(
    AuthenticatedStaffSession session,
    String? requestedStoreId,
  ) {
    if (requestedStoreId != null) {
      if (!session.canAccessStore(requestedStoreId)) {
        throw PermissionDeniedException(
          HishabPermission.storeManage,
          'User "${session.staffUser.username}" does not have access to store $requestedStoreId',
        );
      }
      return <String>[requestedStoreId];
    }
    if (session.staffUser.canAccessAllStores ||
        session.role.systemRole == SystemRoleCode.owner ||
        session.role.systemRole == SystemRoleCode.admin) {
      return null;
    }
    return session.accessibleStores.map((s) => s.id).toList();
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) async {
    final prev = _writeTail;
    final gate = Completer<void>();
    _writeTail = gate.future;
    await prev;
    try {
      return await action();
    } finally {
      gate.complete();
    }
  }

  // ---------------------------------------------------------------------------
  // Suppliers & Payable Ledger
  // ---------------------------------------------------------------------------

  Future<List<SupplierEntity>> listSuppliers({
    required AuthenticatedStaffSession session,
    String searchQuery = '',
    bool payableOnly = false,
  }) async {
    if (!session.hasPermission(HishabPermission.supplierManage) &&
        !session.hasPermission(HishabPermission.purchaseViewCreate)) {
      throw const PermissionDeniedException(
        HishabPermission.supplierManage,
        'Role is not permitted to inspect supplier accounts',
      );
    }

    final rows =
        await (_db.select(_db.productSuppliers)
              ..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.deletedAt.isNull(),
              )
              ..orderBy([(s) => OrderingTerm.asc(s.name)]))
            .get();

    final q = searchQuery.trim().toLowerCase();
    return rows
        .where((s) {
          if (payableOnly && s.currentPayablePaisa <= 0) return false;
          if (q.isEmpty) return true;
          return s.name.toLowerCase().contains(q) ||
              (s.contactPerson?.toLowerCase().contains(q) ?? false) ||
              (s.phone?.toLowerCase().contains(q) ?? false);
        })
        .map(_mapSupplier)
        .toList();
  }

  Future<SupplierEntity> upsertSupplier({
    required AuthenticatedStaffSession session,
    String? existingId,
    required String name,
    String? contactPerson,
    String? phone,
    String? address,
    String? taxId,
    int openingPayablePaisa = 0,
  }) async {
    session.requirePermission(HishabPermission.supplierManage);
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw const ValidationDomainException('Supplier name is required');
    }
    if (openingPayablePaisa < 0) {
      throw const ValidationDomainException(
        'Opening payable cannot be negative',
      );
    }
    final cleanContact = _trimToNull(contactPerson);
    final cleanPhone = _trimToNull(phone);
    final cleanAddr = _trimToNull(address);
    final cleanTaxId = _trimToNull(taxId);
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String supplierId;
      await _db.transaction(() async {
        if (existingId != null) {
          final existing =
              await (_db.select(_db.productSuppliers)..where(
                    (s) =>
                        s.businessId.equals(session.business.id) &
                        s.id.equals(existingId) &
                        s.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          if (existing == null) {
            throw const ValidationDomainException('Supplier not found');
          }
          supplierId = existing.id;
          await (_db.update(
            _db.productSuppliers,
          )..where((s) => s.id.equals(supplierId))).write(
            ProductSuppliersCompanion(
              name: Value(cleanName),
              contactPerson: Value(cleanContact),
              phone: Value(cleanPhone),
              address: Value(cleanAddr),
              taxId: Value(cleanTaxId),
              updatedAt: Value(nowMs),
            ),
          );
          await _ledgerWriter.appendAuditAndOutboxTx(
            businessId: session.business.id,
            storeId: session.activeStore.id,
            deviceId: session.device.id,
            actorUserId: session.staffUser.id,
            actionCode: 'SUPPLIER_UPDATED',
            entityType: 'supplier',
            entityId: supplierId,
            beforeMap: <String, Object?>{'name': existing.name},
            afterMap: <String, Object?>{'name': cleanName, 'phone': cleanPhone},
            outboxOpType: 'UPSERT_SUPPLIER',
            nowMs: nowMs,
          );
        } else {
          supplierId = _nextId();
          await _db
              .into(_db.productSuppliers)
              .insert(
                ProductSuppliersCompanion.insert(
                  id: supplierId,
                  businessId: session.business.id,
                  name: cleanName,
                  contactPerson: Value(cleanContact),
                  phone: Value(cleanPhone),
                  address: Value(cleanAddr),
                  taxId: Value(cleanTaxId),
                  currentPayablePaisa: Value(openingPayablePaisa),
                  createdAt: nowMs,
                  updatedAt: nowMs,
                ),
              );
          if (openingPayablePaisa > 0) {
            await _db
                .into(_db.supplierLedgerEntries)
                .insert(
                  SupplierLedgerEntriesCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: Value(session.activeStore.id),
                    supplierId: supplierId,
                    entryType: SupplierLedgerEntryType.openingPayable.code,
                    amountPaisa: openingPayablePaisa,
                    balanceAfterPaisa: openingPayablePaisa,
                    referenceType: const Value('opening'),
                    notes: const Value('Opening supplier payable'),
                    actorUserId: session.staffUser.id,
                    createdAt: nowMs,
                  ),
                );
          }
          await _ledgerWriter.appendAuditAndOutboxTx(
            businessId: session.business.id,
            storeId: session.activeStore.id,
            deviceId: session.device.id,
            actorUserId: session.staffUser.id,
            actionCode: 'SUPPLIER_CREATED',
            entityType: 'supplier',
            entityId: supplierId,
            afterMap: <String, Object?>{
              'id': supplierId,
              'name': cleanName,
              'opening_payable_paisa': openingPayablePaisa,
            },
            outboxOpType: 'UPSERT_SUPPLIER',
            nowMs: nowMs,
          );
        }
      });

      final row = await (_db.select(
        _db.productSuppliers,
      )..where((s) => s.id.equals(supplierId))).getSingle();
      return _mapSupplier(row);
    });
  }

  Future<List<SupplierLedgerEntryEntity>> listSupplierLedger({
    required AuthenticatedStaffSession session,
    required String supplierId,
    int limit = 100,
  }) async {
    if (!session.hasPermission(HishabPermission.supplierManage) &&
        !session.hasPermission(HishabPermission.purchaseViewCreate)) {
      throw const PermissionDeniedException(
        HishabPermission.supplierManage,
        'Role cannot access supplier ledger',
      );
    }

    final rows =
        await (_db.select(_db.supplierLedgerEntries)
              ..where(
                (e) =>
                    e.businessId.equals(session.business.id) &
                    e.supplierId.equals(supplierId),
              )
              ..orderBy([(e) => OrderingTerm.desc(e.createdAt)])
              ..limit(limit))
            .get();
    return rows.map(_mapSupplierLedgerEntry).toList();
  }

  Future<SupplierLedgerEntryEntity> recordSupplierPayment({
    required AuthenticatedStaffSession session,
    required String idempotencyKey,
    required String supplierId,
    String? purchaseId,
    required int amountPaisa,
    PosPaymentMethod method = PosPaymentMethod.cash,
    String? transactionRef,
    bool paidFromCashDrawer = false,
    String? notes,
  }) async {
    session.requirePermission(HishabPermission.supplierManage);
    final cleanIdemp = _trimToNull(idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    if (amountPaisa <= 0) {
      throw const ValidationDomainException(
        'Supplier payment amount must be greater than zero',
      );
    }
    if (!method.isImmediateTender) {
      throw const ValidationDomainException(
        'Select a valid settlement tender (Cash, Bank, bKash, Nagad, Rocket, or Card)',
      );
    }
    if (paidFromCashDrawer && method != PosPaymentMethod.cash) {
      throw const ValidationDomainException(
        'Only Cash payments can deduct from the Cash Drawer',
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String entryId;
      await _db.transaction(() async {
        final existingIdemp =
            await (_db.select(_db.supplierLedgerEntries)..where(
                  (e) =>
                      e.businessId.equals(session.business.id) &
                      e.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existingIdemp != null) {
          entryId = existingIdemp.id;
          return;
        }

        final sup =
            await (_db.select(_db.productSuppliers)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(supplierId) &
                      s.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (sup == null) {
          throw const ValidationDomainException('Supplier not found');
        }

        String? shiftId;
        if (paidFromCashDrawer) {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: session.activeStore.id,
            deviceId: session.device.id,
          );
          if (openShift == null) {
            throw const SaleStateException(
              'An open cash shift is required to pay supplier from the cash drawer',
            );
          }
          shiftId = openShift.id;
          await _applyDrawerOutflowTx(
            shift: openShift,
            businessId: session.business.id,
            storeId: session.activeStore.id,
            amountPaisa: amountPaisa,
            reason: 'Supplier payment: ${sup.name}',
            actorUserId: session.staffUser.id,
            nowMs: nowMs,
          );
        }

        if (purchaseId != null) {
          final pur =
              await (_db.select(_db.purchases)..where(
                    (p) =>
                        p.businessId.equals(session.business.id) &
                        p.id.equals(purchaseId) &
                        p.supplierId.equals(supplierId),
                  ))
                  .getSingleOrNull();
          if (pur == null) {
            throw const ValidationDomainException(
              'Purchase invoice not found for this supplier',
            );
          }
          final newPaid = pur.paidPaisa + amountPaisa;
          final newDue = (pur.totalPaisa - newPaid).clamp(0, pur.totalPaisa);
          final nextStatus = newDue == 0
              ? PurchaseStatus.paid
              : PurchaseStatus.partialPaid;
          await (_db.update(
            _db.purchases,
          )..where((p) => p.id.equals(pur.id))).write(
            PurchasesCompanion(
              paidPaisa: Value(newPaid),
              duePaisa: Value(newDue),
              status: Value(nextStatus.code),
            ),
          );
          await _db
              .into(_db.purchasePayments)
              .insert(
                PurchasePaymentsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  purchaseId: pur.id,
                  supplierId: supplierId,
                  paymentMethod: method.code,
                  amountPaisa: amountPaisa,
                  transactionRef: Value(_trimToNull(transactionRef)),
                  paidFromCashDrawer: Value(paidFromCashDrawer),
                  shiftId: Value(shiftId),
                  notes: Value(_trimToNull(notes)),
                  actorUserId: session.staffUser.id,
                  idempotencyKey: '$cleanIdemp:pur',
                  paidAt: nowMs,
                ),
              );
        } else {
          // Record in purchase_payments under synthetic/unlinked? No: keep standalone supplier ledger entry
          // cleanly tracked in payment history via SupplierLedgerEntries (`supplierPayment`).
        }

        final newBal = sup.currentPayablePaisa - amountPaisa;
        await (_db.update(
          _db.productSuppliers,
        )..where((s) => s.id.equals(sup.id))).write(
          ProductSuppliersCompanion(
            currentPayablePaisa: Value(newBal),
            updatedAt: Value(nowMs),
          ),
        );

        entryId = _nextId();
        await _db
            .into(_db.supplierLedgerEntries)
            .insert(
              SupplierLedgerEntriesCompanion.insert(
                id: entryId,
                businessId: session.business.id,
                storeId: Value(session.activeStore.id),
                supplierId: supplierId,
                entryType: SupplierLedgerEntryType.supplierPayment.code,
                amountPaisa: -amountPaisa,
                balanceAfterPaisa: newBal,
                referenceType: Value(
                  purchaseId != null ? 'purchase' : 'settlement',
                ),
                referenceId: Value(purchaseId),
                paymentMethod: Value(method.code),
                notes: Value(_trimToNull(notes)),
                paidFromCashDrawer: Value(paidFromCashDrawer),
                shiftId: Value(shiftId),
                actorUserId: session.staffUser.id,
                idempotencyKey: Value(cleanIdemp),
                createdAt: nowMs,
              ),
            );

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: session.activeStore.id,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'SUPPLIER_PAYMENT_RECORDED',
          entityType: 'supplier_ledger',
          entityId: entryId,
          beforeMap: <String, Object?>{
            'supplier_id': supplierId,
            'payable_paisa': sup.currentPayablePaisa,
          },
          afterMap: <String, Object?>{
            'supplier_id': supplierId,
            'paid_paisa': amountPaisa,
            'method': method.code,
            'paid_from_cash_drawer': paidFromCashDrawer,
            'payable_after_paisa': newBal,
          },
          reason: _trimToNull(notes),
          outboxOpType: 'SUPPLIER_PAYMENT',
          outboxIdempotencyKey: cleanIdemp,
          nowMs: nowMs,
        );
      });

      final row = await (_db.select(
        _db.supplierLedgerEntries,
      )..where((e) => e.id.equals(entryId))).getSingle();
      return _mapSupplierLedgerEntry(row);
    });
  }

  // ---------------------------------------------------------------------------
  // Purchase Invoices / GRN (Perpetual Moving Weighted Average Cost)
  // ---------------------------------------------------------------------------

  Future<PurchaseRecord> createPurchase({
    required AuthenticatedStaffSession session,
    required PurchaseCreateInput input,
  }) async {
    session.requirePermission(HishabPermission.purchaseViewCreate);
    if (!session.canAccessStore(input.storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user cannot receive purchases into this store',
      );
    }
    final cleanIdemp = _trimToNull(input.idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    if (input.items.isEmpty) {
      throw const ValidationDomainException(
        'Purchase invoice must contain at least one item',
      );
    }
    if (input.billDiscountPaisa < 0 || input.paidPaisa < 0) {
      throw const ValidationDomainException(
        'Discount and payment cannot be negative',
      );
    }
    if (input.paidFromCashDrawer &&
        input.paymentMethod != PosPaymentMethod.cash) {
      throw const ValidationDomainException(
        'Only Cash payments can deduct from Cash Drawer',
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String purchaseId;
      await _db.transaction(() async {
        final existing =
            await (_db.select(_db.purchases)..where(
                  (p) =>
                      p.businessId.equals(session.business.id) &
                      p.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existing != null) {
          purchaseId = existing.id;
          return;
        }

        final store =
            await (_db.select(_db.stores)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(input.storeId) &
                      s.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (store == null) {
          throw const ValidationDomainException('Store not found');
        }

        final sup =
            await (_db.select(_db.productSuppliers)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(input.supplierId) &
                      s.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (sup == null) {
          throw const ValidationDomainException('Supplier not found');
        }

        // Resolve items & line subtotals using decimal-safe BigInt math
        final lineGrosses = <int>[];
        final lineDiscounts = <int>[];
        final lineAfterDiscs = <int>[];
        final lineBaseQtys = <int>[];
        final lineMultipliers = <int>[];
        final variants = <ProductVariant>[];
        final products = <Product>[];
        final unitSymbols = <String>[];

        var subtotalPaisa = 0;
        var totalLineDiscounts = 0;

        for (final reqLine in input.items) {
          if (reqLine.qtyScaled <= 0) {
            throw const ValidationDomainException(
              'Purchase quantity must be greater than zero',
            );
          }
          if (reqLine.unitCostPaisa < 0 || reqLine.discountPaisa < 0) {
            throw const ValidationDomainException(
              'Unit cost and discount cannot be negative',
            );
          }

          final variant =
              await (_db.select(_db.productVariants)..where(
                    (v) =>
                        v.businessId.equals(session.business.id) &
                        v.id.equals(reqLine.variantId) &
                        v.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          if (variant == null) {
            throw const ValidationDomainException('Product variant not found');
          }
          final product = await (_db.select(
            _db.products,
          )..where((p) => p.id.equals(variant.productId))).getSingle();

          final factor = await _resolveUnitMultiplierTx(
            businessId: session.business.id,
            productId: product.id,
            productBaseUnitId: product.baseUnitId,
            inputUnitId: reqLine.unitId,
          );
          final baseQty = UnitConversionCalculator.convertToBaseScaled(
            inputQtyScaled: reqLine.qtyScaled,
            factorToBaseScaled: factor,
          );
          if (baseQty <= 0) {
            throw const ValidationDomainException(
              'Converted base quantity must be positive',
            );
          }

          final unitIdForSym = reqLine.unitId ?? product.baseUnitId;
          final unitRow = unitIdForSym != null
              ? await (_db.select(
                  _db.measureUnits,
                )..where((u) => u.id.equals(unitIdForSym))).getSingleOrNull()
              : null;

          final cleanBatch = _trimToNull(reqLine.batchNumber);
          if (product.trackBatchExpiry && cleanBatch == null) {
            throw ValidationDomainException(
              'Batch number is required for batch-tracked item "${product.name}"',
            );
          }

          final gross = DecimalMoneyMath.lineValuePaisa(
            qtyScaled: reqLine.qtyScaled,
            unitAmountPaisa: reqLine.unitCostPaisa,
          );
          final cappedDisc = reqLine.discountPaisa > gross
              ? gross
              : reqLine.discountPaisa;
          final net = gross - cappedDisc;

          subtotalPaisa += gross;
          totalLineDiscounts += cappedDisc;
          lineGrosses.add(gross);
          lineDiscounts.add(cappedDisc);
          lineAfterDiscs.add(net);
          lineBaseQtys.add(baseQty);
          lineMultipliers.add(factor);
          variants.add(variant);
          products.add(product);
          unitSymbols.add(unitRow?.symbol ?? 'pcs');
        }

        final afterLineDiscSum = subtotalPaisa - totalLineDiscounts;
        final billDisc = input.billDiscountPaisa > afterLineDiscSum
            ? afterLineDiscSum
            : input.billDiscountPaisa;
        final billDiscShares = DecimalMoneyMath.allocateProportionally(
          totalAmountPaisa: billDisc,
          weights: lineAfterDiscs,
        );

        var totalTaxPaisa = 0;
        var grandTotalPaisa = 0;
        final lineTaxes = <int>[];
        final lineNetExTax = <int>[];
        final lineTotals = <int>[];

        for (var i = 0; i < input.items.length; i++) {
          final taxable = lineAfterDiscs[i] - billDiscShares[i];
          final tax = DecimalMoneyMath.applyRateBps(
            basePaisa: taxable,
            rateBps: input.items[i].taxRateBps,
          );
          final lineTotal = taxable + tax;
          totalTaxPaisa += tax;
          grandTotalPaisa += lineTotal;
          lineNetExTax.add(taxable);
          lineTaxes.add(tax);
          lineTotals.add(lineTotal);
        }

        if (input.paidPaisa > grandTotalPaisa) {
          throw const ValidationDomainException(
            'Initial purchase payment cannot exceed invoice total',
          );
        }
        final duePaisa = grandTotalPaisa - input.paidPaisa;
        final totalAllDiscounts = totalLineDiscounts + billDisc;
        final purStatus = duePaisa == 0
            ? PurchaseStatus.paid
            : (input.paidPaisa > 0
                  ? PurchaseStatus.partialPaid
                  : PurchaseStatus.received);

        String? shiftId;
        if (input.paidPaisa > 0 && input.paidFromCashDrawer) {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: store.id,
            deviceId: session.device.id,
          );
          if (openShift == null) {
            throw const SaleStateException(
              'Open a cash shift before paying for purchases out of the cash drawer',
            );
          }
          shiftId = openShift.id;
          await _applyDrawerOutflowTx(
            shift: openShift,
            businessId: session.business.id,
            storeId: store.id,
            amountPaisa: input.paidPaisa,
            reason: 'Purchase payment to ${sup.name}',
            actorUserId: session.staffUser.id,
            nowMs: nowMs,
          );
        }

        purchaseId = _nextId();
        final purchaseNumber = await _generateNextPurchaseNumberTx(
          businessId: session.business.id,
          storeCode: store.code,
          nowMs: nowMs,
        );

        await _db
            .into(_db.purchases)
            .insert(
              PurchasesCompanion.insert(
                id: purchaseId,
                businessId: session.business.id,
                storeId: store.id,
                supplierId: sup.id,
                deviceId: session.device.id,
                shiftId: Value(shiftId),
                purchaseNumber: purchaseNumber,
                supplierInvoiceNo: Value(_trimToNull(input.supplierInvoiceNo)),
                status: Value(purStatus.code),
                subtotalPaisa: subtotalPaisa,
                discountPaisa: Value(totalAllDiscounts),
                taxPaisa: Value(totalTaxPaisa),
                totalPaisa: grandTotalPaisa,
                paidPaisa: Value(input.paidPaisa),
                duePaisa: Value(duePaisa),
                receivedByUserId: session.staffUser.id,
                notes: Value(_trimToNull(input.notes)),
                idempotencyKey: cleanIdemp,
                purchasedAt: nowMs,
              ),
            );

        // Apply each purchase line to inventory with Moving Weighted Average Cost!
        // IMPORTANT: Updating `inventory_balances.avg_cost_paisa` and optional future
        // `product_variants.purchase_price_paisa` NEVER modifies historical `sale_items`.
        for (var i = 0; i < input.items.length; i++) {
          final reqLine = input.items[i];
          final product = products[i];
          final variant = variants[i];
          final baseQty = lineBaseQtys[i];
          final cleanBatch = _trimToNull(reqLine.batchNumber);

          // Effective merchandise cost per base unit ex-tax
          final effectiveBaseUnitCostPaisa =
              DecimalMoneyMath.unitCostPerBaseUnit(
                totalCostPaisa: lineNetExTax[i],
                baseQtyScaled: baseQty,
              );

          String? batchId;
          if (cleanBatch != null) {
            final existingBatch =
                await (_db.select(_db.productBatches)..where(
                      (b) =>
                          b.businessId.equals(session.business.id) &
                          b.storeId.equals(store.id) &
                          b.variantId.equals(variant.id) &
                          b.batchNumber.equals(cleanBatch),
                    ))
                    .getSingleOrNull();
            if (existingBatch == null) {
              batchId = _nextId();
              await _db
                  .into(_db.productBatches)
                  .insert(
                    ProductBatchesCompanion.insert(
                      id: batchId,
                      businessId: session.business.id,
                      storeId: store.id,
                      variantId: variant.id,
                      batchNumber: cleanBatch,
                      manufactureDate: Value(reqLine.manufactureDateMs),
                      expiryDate: Value(reqLine.expiryDateMs),
                      purchasePricePaisa: Value(effectiveBaseUnitCostPaisa),
                      sellingPricePaisa: Value(variant.sellingPricePaisa),
                      createdAt: nowMs,
                      updatedAt: nowMs,
                    ),
                  );
            } else {
              batchId = existingBatch.id;
            }
          }

          // Ensure store assignment exists
          final assign =
              await (_db.select(_db.productStoreAssignments)..where(
                    (a) =>
                        a.businessId.equals(session.business.id) &
                        a.productId.equals(product.id) &
                        a.storeId.equals(store.id),
                  ))
                  .getSingleOrNull();
          if (assign == null) {
            await _db
                .into(_db.productStoreAssignments)
                .insert(
                  ProductStoreAssignmentsCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    productId: product.id,
                    storeId: store.id,
                    isAssigned: const Value(true),
                    createdAt: nowMs,
                    updatedAt: nowMs,
                  ),
                );
          } else if (!assign.isAssigned) {
            await (_db.update(
              _db.productStoreAssignments,
            )..where((a) => a.id.equals(assign.id))).write(
              ProductStoreAssignmentsCompanion(
                isAssigned: const Value(true),
                updatedAt: Value(nowMs),
              ),
            );
          }

          if (product.trackInventory) {
            final batchKey = batchId ?? '';
            final bal =
                await (_db.select(_db.inventoryBalances)..where(
                      (b) =>
                          b.businessId.equals(session.business.id) &
                          b.storeId.equals(store.id) &
                          b.variantId.equals(variant.id) &
                          b.batchKey.equals(batchKey),
                    ))
                    .getSingleOrNull();
            final curQty = bal?.onHandQtyScaled ?? 0;
            final curAvgCost = bal?.avgCostPaisa ?? 0;
            final newQty = curQty + baseQty;
            final newAvgCost = DecimalMoneyMath.movingWeightedAvgCostPaisa(
              existingQtyScaled: curQty,
              existingAvgCostPaisa: curAvgCost,
              intakeQtyScaled: baseQty,
              intakeUnitCostPaisa: effectiveBaseUnitCostPaisa,
            );

            if (bal == null) {
              await _db
                  .into(_db.inventoryBalances)
                  .insert(
                    InventoryBalancesCompanion.insert(
                      id: _nextId(),
                      businessId: session.business.id,
                      storeId: store.id,
                      variantId: variant.id,
                      batchId: Value(batchId),
                      batchKey: Value(batchKey),
                      onHandQtyScaled: Value(newQty),
                      allocatedOfflineQtyScaled: const Value(0),
                      avgCostPaisa: Value(newAvgCost),
                      version: const Value(1),
                      updatedAt: nowMs,
                    ),
                  );
            } else {
              await (_db.update(
                _db.inventoryBalances,
              )..where((b) => b.id.equals(bal.id))).write(
                InventoryBalancesCompanion(
                  onHandQtyScaled: Value(newQty),
                  avgCostPaisa: Value(newAvgCost),
                  version: Value(bal.version + 1),
                  updatedAt: Value(nowMs),
                ),
              );
            }

            final allBals =
                await (_db.select(_db.inventoryBalances)..where(
                      (b) =>
                          b.businessId.equals(session.business.id) &
                          b.storeId.equals(store.id) &
                          b.variantId.equals(variant.id),
                    ))
                    .get();
            final totalStoreOnHand = allBals.fold<int>(
              0,
              (s, r) => s + r.onHandQtyScaled,
            );

            await _db
                .into(_db.stockMovements)
                .insert(
                  StockMovementsCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: store.id,
                    deviceId: session.device.id,
                    variantId: variant.id,
                    batchId: Value(batchId),
                    movementType: StockMovementType.purchaseIn.code,
                    qtyDeltaScaled: baseQty,
                    unitId: Value(reqLine.unitId ?? product.baseUnitId),
                    inputQtyScaled: reqLine.qtyScaled,
                    unitCostPaisa: Value(effectiveBaseUnitCostPaisa),
                    balanceAfterScaled: totalStoreOnHand,
                    referenceType: const Value('purchase'),
                    referenceId: Value(purchaseId),
                    reasonNote: Value('GRN $purchaseNumber (${sup.name})'),
                    actorUserId: session.staffUser.id,
                    idempotencyKey: Value('$cleanIdemp:p$i'),
                    createdAt: nowMs,
                  ),
                );
          }

          if (reqLine.updateVariantDefaultCost) {
            await (_db.update(
              _db.productVariants,
            )..where((v) => v.id.equals(variant.id))).write(
              ProductVariantsCompanion(
                purchasePricePaisa: Value(effectiveBaseUnitCostPaisa),
                updatedAt: Value(nowMs),
              ),
            );
          }

          await _db
              .into(_db.purchaseItems)
              .insert(
                PurchaseItemsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  purchaseId: purchaseId,
                  productId: product.id,
                  variantId: variant.id,
                  batchId: Value(batchId),
                  batchNumber: Value(cleanBatch),
                  expiryDate: Value(reqLine.expiryDateMs),
                  unitId: Value(reqLine.unitId ?? product.baseUnitId),
                  unitSymbolSnapshot: Value(unitSymbols[i]),
                  productNameSnapshot: product.name,
                  variantNameSnapshot: Value(variant.variantName),
                  qtyScaled: reqLine.qtyScaled,
                  baseQtyScaled: baseQty,
                  unitMultiplierScaled: Value(lineMultipliers[i]),
                  unitCostPaisa: reqLine.unitCostPaisa,
                  discountPaisa: Value(lineDiscounts[i]),
                  taxRateBps: Value(reqLine.taxRateBps),
                  taxPaisa: Value(lineTaxes[i]),
                  lineTotalPaisa: lineTotals[i],
                ),
              );
        }

        // Supplier Payable Ledger: record Bill Credit (+total) then Initial Payment (-paid)
        var runningSupBal = sup.currentPayablePaisa + grandTotalPaisa;
        await _db
            .into(_db.supplierLedgerEntries)
            .insert(
              SupplierLedgerEntriesCompanion.insert(
                id: _nextId(),
                businessId: session.business.id,
                storeId: Value(store.id),
                supplierId: sup.id,
                entryType: SupplierLedgerEntryType.purchaseCredit.code,
                amountPaisa: grandTotalPaisa,
                balanceAfterPaisa: runningSupBal,
                referenceType: const Value('purchase'),
                referenceId: Value(purchaseId),
                notes: Value('Purchase $purchaseNumber'),
                actorUserId: session.staffUser.id,
                idempotencyKey: Value('$cleanIdemp:credit'),
                createdAt: nowMs,
              ),
            );

        if (input.paidPaisa > 0) {
          runningSupBal -= input.paidPaisa;
          await _db
              .into(_db.purchasePayments)
              .insert(
                PurchasePaymentsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  purchaseId: purchaseId,
                  supplierId: sup.id,
                  paymentMethod: input.paymentMethod.code,
                  amountPaisa: input.paidPaisa,
                  transactionRef: Value(_trimToNull(input.paymentRef)),
                  paidFromCashDrawer: Value(input.paidFromCashDrawer),
                  shiftId: Value(shiftId),
                  notes: Value('Payment on receipt $purchaseNumber'),
                  actorUserId: session.staffUser.id,
                  idempotencyKey: '$cleanIdemp:pay',
                  paidAt: nowMs,
                ),
              );
          await _db
              .into(_db.supplierLedgerEntries)
              .insert(
                SupplierLedgerEntriesCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  storeId: Value(store.id),
                  supplierId: sup.id,
                  entryType: SupplierLedgerEntryType.supplierPayment.code,
                  amountPaisa: -input.paidPaisa,
                  balanceAfterPaisa: runningSupBal,
                  referenceType: const Value('purchase'),
                  referenceId: Value(purchaseId),
                  paymentMethod: Value(input.paymentMethod.code),
                  paidFromCashDrawer: Value(input.paidFromCashDrawer),
                  shiftId: Value(shiftId),
                  notes: Value('Paid on $purchaseNumber'),
                  actorUserId: session.staffUser.id,
                  idempotencyKey: Value('$cleanIdemp:pay_ledger'),
                  createdAt: nowMs,
                ),
              );
        }

        await (_db.update(
          _db.productSuppliers,
        )..where((s) => s.id.equals(sup.id))).write(
          ProductSuppliersCompanion(
            currentPayablePaisa: Value(runningSupBal),
            updatedAt: Value(nowMs),
          ),
        );

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: store.id,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'PURCHASE_RECEIVED',
          entityType: 'purchase',
          entityId: purchaseId,
          afterMap: <String, Object?>{
            'purchase_id': purchaseId,
            'purchase_number': purchaseNumber,
            'supplier_id': sup.id,
            'total_paisa': grandTotalPaisa,
            'paid_paisa': input.paidPaisa,
            'due_paisa': duePaisa,
          },
          reason: _trimToNull(input.notes),
          outboxOpType: 'RECEIVE_PURCHASE',
          outboxIdempotencyKey: '$cleanIdemp:pur',
          nowMs: nowMs,
        );
      });

      return (await getPurchaseById(session: session, purchaseId: purchaseId))!;
    });
  }

  Future<PurchaseReturnRecord> createPurchaseReturn({
    required AuthenticatedStaffSession session,
    required PurchaseReturnCreateInput input,
  }) async {
    session.requirePermission(HishabPermission.purchaseViewCreate);
    final cleanReason = input.reason.trim();
    if (cleanReason.isEmpty) {
      throw const ValidationDomainException(
        'Purchase return reason is required',
      );
    }
    final cleanIdemp = _trimToNull(input.idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    if (input.items.isEmpty) {
      throw const ValidationDomainException(
        'Select at least one item to return to supplier',
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String returnId;
      await _db.transaction(() async {
        final existing =
            await (_db.select(_db.purchaseReturns)..where(
                  (r) =>
                      r.businessId.equals(session.business.id) &
                      r.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existing != null) {
          returnId = existing.id;
          return;
        }

        final pur =
            await (_db.select(_db.purchases)..where(
                  (p) =>
                      p.businessId.equals(session.business.id) &
                      p.id.equals(input.purchaseId),
                ))
                .getSingleOrNull();
        if (pur == null) {
          throw const ValidationDomainException('Purchase invoice not found');
        }
        if (!session.canAccessStore(pur.storeId)) {
          throw const PermissionDeniedException(
            HishabPermission.purchaseViewCreate,
            'Staff does not have access to this store purchase',
          );
        }
        final sup = await (_db.select(
          _db.productSuppliers,
        )..where((s) => s.id.equals(pur.supplierId))).getSingle();
        final purItems = await (_db.select(
          _db.purchaseItems,
        )..where((i) => i.purchaseId.equals(pur.id))).get();
        final byId = <String, PurchaseItem>{for (final i in purItems) i.id: i};

        var totalRefundPaisa = 0;
        final retItemComps = <PurchaseReturnItemsCompanion>[];

        for (var idx = 0; idx < input.items.length; idx++) {
          final req = input.items[idx];
          if (req.qtyScaled <= 0) {
            throw const ValidationDomainException(
              'Return quantity must be greater than zero',
            );
          }
          final item = byId[req.purchaseItemId];
          if (item == null) {
            throw const SaleStateException(
              'Item does not belong to this purchase',
            );
          }
          final returnable = item.qtyScaled - item.returnedQtyScaled;
          if (req.qtyScaled > returnable) {
            throw SaleStateException(
              'Return qty exceeds remaining returnable qty for "${item.productNameSnapshot}"',
            );
          }

          final baseReturnScaled = UnitConversionCalculator.convertToBaseScaled(
            inputQtyScaled: req.qtyScaled,
            factorToBaseScaled: item.unitMultiplierScaled,
          );
          final lineRefund = DecimalMoneyMath.divideRoundHalfUp(
            BigInt.from(item.lineTotalPaisa) * BigInt.from(req.qtyScaled),
            BigInt.from(item.qtyScaled),
          );
          totalRefundPaisa += lineRefund;

          final prod = await (_db.select(
            _db.products,
          )..where((p) => p.id.equals(item.productId))).getSingle();
          if (prod.trackInventory && baseReturnScaled > 0) {
            final batchKey = item.batchId ?? '';
            final bal =
                await (_db.select(_db.inventoryBalances)..where(
                      (b) =>
                          b.businessId.equals(session.business.id) &
                          b.storeId.equals(pur.storeId) &
                          b.variantId.equals(item.variantId) &
                          b.batchKey.equals(batchKey),
                    ))
                    .getSingleOrNull();
            final avail = bal == null
                ? 0
                : (bal.onHandQtyScaled - bal.allocatedOfflineQtyScaled);
            if (avail < baseReturnScaled) {
              throw InsufficientStockException(
                'Cannot return "${item.productNameSnapshot}" to supplier: only '
                '${UnitConversionCalculator.formatScaledQty(avail)} unallocated units remain in store',
                availableScaled: avail,
                requestedScaled: baseReturnScaled,
              );
            }
            final updated = await _db.customUpdate(
              '''
              UPDATE inventory_balances
              SET on_hand_qty_scaled = on_hand_qty_scaled - ?,
                  version = version + 1,
                  updated_at = ?
              WHERE id = ? AND (on_hand_qty_scaled - allocated_offline_qty_scaled) >= ?
              ''',
              variables: <Variable<Object>>[
                Variable.withInt(baseReturnScaled),
                Variable.withInt(nowMs),
                Variable.withString(bal!.id),
                Variable.withInt(baseReturnScaled),
              ],
              updates: {_db.inventoryBalances},
            );
            if (updated != 1) {
              throw InsufficientStockException(
                'Concurrent stock conflict returning "${item.productNameSnapshot}"',
                availableScaled: avail,
                requestedScaled: baseReturnScaled,
              );
            }
            final afterBals =
                await (_db.select(_db.inventoryBalances)..where(
                      (b) =>
                          b.businessId.equals(session.business.id) &
                          b.storeId.equals(pur.storeId) &
                          b.variantId.equals(item.variantId),
                    ))
                    .get();
            final totalAfter = afterBals.fold<int>(
              0,
              (s, r) => s + r.onHandQtyScaled,
            );
            await _db
                .into(_db.stockMovements)
                .insert(
                  StockMovementsCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: pur.storeId,
                    deviceId: session.device.id,
                    variantId: item.variantId,
                    batchId: Value(item.batchId),
                    movementType: StockMovementType.purchaseReturnOut.code,
                    qtyDeltaScaled: -baseReturnScaled,
                    unitId: Value(item.unitId),
                    inputQtyScaled: -req.qtyScaled,
                    unitCostPaisa: Value(
                      DecimalMoneyMath.unitCostPerBaseUnit(
                        totalCostPaisa: lineRefund,
                        baseQtyScaled: baseReturnScaled,
                      ),
                    ),
                    balanceAfterScaled: totalAfter,
                    referenceType: const Value('purchase_return'),
                    referenceId: Value(pur.id),
                    reasonNote: Value(
                      'Supplier return ${pur.purchaseNumber}: $cleanReason',
                    ),
                    actorUserId: session.staffUser.id,
                    idempotencyKey: Value('$cleanIdemp:pr$idx'),
                    createdAt: nowMs,
                  ),
                );
          }

          await (_db.update(
            _db.purchaseItems,
          )..where((i) => i.id.equals(item.id))).write(
            PurchaseItemsCompanion(
              returnedQtyScaled: Value(item.returnedQtyScaled + req.qtyScaled),
            ),
          );

          retItemComps.add(
            PurchaseReturnItemsCompanion.insert(
              id: _nextId(),
              businessId: session.business.id,
              purchaseReturnId: '',
              purchaseItemId: item.id,
              variantId: item.variantId,
              batchId: Value(item.batchId),
              qtyScaled: req.qtyScaled,
              baseQtyScaled: baseReturnScaled,
              refundAmountPaisa: lineRefund,
            ),
          );
        }

        final refreshedItems = await (_db.select(
          _db.purchaseItems,
        )..where((i) => i.purchaseId.equals(pur.id))).get();
        final allReturned = refreshedItems.every(
          (i) => i.returnedQtyScaled >= i.qtyScaled,
        );
        await (_db.update(
          _db.purchases,
        )..where((p) => p.id.equals(pur.id))).write(
          PurchasesCompanion(
            status: Value(
              allReturned
                  ? PurchaseStatus.returned.code
                  : PurchaseStatus.partiallyReturned.code,
            ),
            duePaisa: Value(
              (pur.duePaisa - totalRefundPaisa).clamp(0, pur.duePaisa),
            ),
          ),
        );

        String? shiftId;
        if (input.paidToCashDrawer &&
            input.settlementMethod == PosPaymentMethod.cash.code &&
            totalRefundPaisa > 0) {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: pur.storeId,
            deviceId: session.device.id,
          );
          if (openShift == null) {
            throw const SaleStateException(
              'Open a cash shift to receive supplier cash refund into cash drawer',
            );
          }
          shiftId = openShift.id;
          await _applyDrawerInflowTx(
            shift: openShift,
            businessId: session.business.id,
            storeId: pur.storeId,
            amountPaisa: totalRefundPaisa,
            reason: 'Purchase return cash refund (${sup.name})',
            actorUserId: session.staffUser.id,
            nowMs: nowMs,
          );
        }

        returnId = _nextId();
        final retNumber = await _generateNextPurchaseReturnNumberTx(
          businessId: session.business.id,
          nowMs: nowMs,
        );
        await _db
            .into(_db.purchaseReturns)
            .insert(
              PurchaseReturnsCompanion.insert(
                id: returnId,
                businessId: session.business.id,
                storeId: pur.storeId,
                deviceId: session.device.id,
                purchaseId: pur.id,
                supplierId: sup.id,
                shiftId: Value(shiftId),
                returnNumber: retNumber,
                totalRefundPaisa: totalRefundPaisa,
                settlementMethod: input.settlementMethod,
                paidToCashDrawer: Value(input.paidToCashDrawer),
                reason: cleanReason,
                actorUserId: session.staffUser.id,
                idempotencyKey: cleanIdemp,
                createdAt: nowMs,
              ),
            );
        for (final comp in retItemComps) {
          await _db
              .into(_db.purchaseReturnItems)
              .insert(comp.copyWith(purchaseReturnId: Value(returnId)));
        }

        if (input.settlementMethod == 'supplier_credit' &&
            totalRefundPaisa > 0) {
          final newSupBal = sup.currentPayablePaisa - totalRefundPaisa;
          await (_db.update(
            _db.productSuppliers,
          )..where((s) => s.id.equals(sup.id))).write(
            ProductSuppliersCompanion(
              currentPayablePaisa: Value(newSupBal),
              updatedAt: Value(nowMs),
            ),
          );
          await _db
              .into(_db.supplierLedgerEntries)
              .insert(
                SupplierLedgerEntriesCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  storeId: Value(pur.storeId),
                  supplierId: sup.id,
                  entryType: SupplierLedgerEntryType.purchaseReturn.code,
                  amountPaisa: -totalRefundPaisa,
                  balanceAfterPaisa: newSupBal,
                  referenceType: const Value('purchase_return'),
                  referenceId: Value(returnId),
                  paymentMethod: Value(input.settlementMethod),
                  notes: Value('Return $retNumber (${pur.purchaseNumber})'),
                  actorUserId: session.staffUser.id,
                  idempotencyKey: Value('$cleanIdemp:ledger'),
                  createdAt: nowMs,
                ),
              );
        }

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: pur.storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'PURCHASE_RETURNED',
          entityType: 'purchase_return',
          entityId: returnId,
          afterMap: <String, Object?>{
            'purchase_id': pur.id,
            'return_number': retNumber,
            'refund_paisa': totalRefundPaisa,
            'settlement_method': input.settlementMethod,
          },
          reason: cleanReason,
          outboxOpType: 'RETURN_PURCHASE',
          outboxIdempotencyKey: cleanIdemp,
          nowMs: nowMs,
        );
      });

      final retRow = await (_db.select(
        _db.purchaseReturns,
      )..where((r) => r.id.equals(returnId))).getSingle();
      final sup = await (_db.select(
        _db.productSuppliers,
      )..where((s) => s.id.equals(retRow.supplierId))).getSingle();
      return PurchaseReturnRecord(
        id: retRow.id,
        businessId: retRow.businessId,
        storeId: retRow.storeId,
        purchaseId: retRow.purchaseId,
        supplierId: retRow.supplierId,
        supplierName: sup.name,
        returnNumber: retRow.returnNumber,
        totalRefundPaisa: retRow.totalRefundPaisa,
        settlementMethod: retRow.settlementMethod,
        reason: retRow.reason,
        createdAtMs: retRow.createdAt,
      );
    });
  }

  Future<PurchaseRecord?> getPurchaseById({
    required AuthenticatedStaffSession session,
    required String purchaseId,
  }) async {
    session.requirePermission(HishabPermission.purchaseViewCreate);
    final row =
        await (_db.select(_db.purchases)..where(
              (p) =>
                  p.businessId.equals(session.business.id) &
                  p.id.equals(purchaseId),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    if (!session.canAccessStore(row.storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.purchaseViewCreate,
        'Staff does not have access to this store purchase',
      );
    }
    return _hydratePurchase(row);
  }

  Future<List<PurchaseRecord>> listPurchases({
    required AuthenticatedStaffSession session,
    String? storeId,
    String? supplierId,
    int limit = 100,
  }) async {
    session.requirePermission(HishabPermission.purchaseViewCreate);
    final allowedStoreIds = _resolveScopedStoreIds(session, storeId);
    final rows =
        await (_db.select(_db.purchases)
              ..where((p) {
                var pred = p.businessId.equals(session.business.id);
                if (allowedStoreIds != null) {
                  pred = pred & p.storeId.isIn(allowedStoreIds);
                }
                if (supplierId != null) {
                  pred = pred & p.supplierId.equals(supplierId);
                }
                return pred;
              })
              ..orderBy([(p) => OrderingTerm.desc(p.purchasedAt)])
              ..limit(limit))
            .get();
    final out = <PurchaseRecord>[];
    for (final row in rows) {
      out.add(await _hydratePurchase(row));
    }
    return out;
  }

  Future<List<PurchaseReturnRecord>> listPurchaseReturns({
    required AuthenticatedStaffSession session,
    String? storeId,
    int limit = 100,
  }) async {
    session.requirePermission(HishabPermission.purchaseViewCreate);
    final allowedStoreIds = _resolveScopedStoreIds(session, storeId);
    final rows =
        await (_db.select(_db.purchaseReturns)
              ..where((r) {
                var pred = r.businessId.equals(session.business.id);
                if (allowedStoreIds != null) {
                  pred = pred & r.storeId.isIn(allowedStoreIds);
                }
                return pred;
              })
              ..orderBy([(r) => OrderingTerm.desc(r.createdAt)])
              ..limit(limit))
            .get();
    final sups = {
      for (final s in await (_db.select(
        _db.productSuppliers,
      )..where((s) => s.businessId.equals(session.business.id))).get())
        s.id: s,
    };
    return rows
        .map(
          (r) => PurchaseReturnRecord(
            id: r.id,
            businessId: r.businessId,
            storeId: r.storeId,
            purchaseId: r.purchaseId,
            supplierId: r.supplierId,
            supplierName: sups[r.supplierId]?.name ?? 'Supplier',
            returnNumber: r.returnNumber,
            totalRefundPaisa: r.totalRefundPaisa,
            settlementMethod: r.settlementMethod,
            reason: r.reason,
            createdAtMs: r.createdAt,
          ),
        )
        .toList();
  }

  // ---------------------------------------------------------------------------
  // Operating Expenses & Categories (REQ-CRM-004, AC-CRM-004)
  // ---------------------------------------------------------------------------

  Future<List<ExpenseCategoryEntity>> ensureDefaultExpenseCategories(
    String businessId,
  ) async {
    final existing =
        await (_db.select(_db.expenseCategories)
              ..where(
                (c) => c.businessId.equals(businessId) & c.deletedAt.isNull(),
              )
              ..orderBy([(c) => OrderingTerm.asc(c.name)]))
            .get();
    if (existing.isNotEmpty) {
      return existing
          .map(
            (c) => ExpenseCategoryEntity(
              id: c.id,
              businessId: c.businessId,
              name: c.name,
              isSystemDefault: c.isSystemDefault,
            ),
          )
          .toList();
    }

    final nowMs = _clockUtcMs();
    const defaults = <String>[
      'Rent',
      'Utilities',
      'Staff Salaries',
      'Transport & Logistics',
      'Maintenance',
      'Packaging & Supplies',
      'Miscellaneous',
    ];
    await _db.transaction(() async {
      final recheck =
          await (_db.select(_db.expenseCategories)..where(
                (c) => c.businessId.equals(businessId) & c.deletedAt.isNull(),
              ))
              .get();
      if (recheck.isNotEmpty) return;
      for (final name in defaults) {
        await _db
            .into(_db.expenseCategories)
            .insert(
              ExpenseCategoriesCompanion.insert(
                id: _nextId(),
                businessId: businessId,
                name: name,
                isSystemDefault: const Value(true),
                createdAt: nowMs,
              ),
            );
      }
    });

    final seeded =
        await (_db.select(_db.expenseCategories)
              ..where(
                (c) => c.businessId.equals(businessId) & c.deletedAt.isNull(),
              )
              ..orderBy([(c) => OrderingTerm.asc(c.name)]))
            .get();
    return seeded
        .map(
          (c) => ExpenseCategoryEntity(
            id: c.id,
            businessId: c.businessId,
            name: c.name,
            isSystemDefault: c.isSystemDefault,
          ),
        )
        .toList();
  }

  Future<ExpenseCategoryEntity> createExpenseCategory({
    required AuthenticatedStaffSession session,
    required String name,
  }) async {
    session.requirePermission(HishabPermission.expenseManage);
    final cleanName = _trimToNull(name);
    if (cleanName == null) {
      throw const ValidationDomainException(
        'Expense category name is required',
      );
    }
    final nowMs = _clockUtcMs();
    final id = _nextId();
    await _db.transaction(() async {
      await _db
          .into(_db.expenseCategories)
          .insert(
            ExpenseCategoriesCompanion.insert(
              id: id,
              businessId: session.business.id,
              name: cleanName,
              isSystemDefault: const Value(false),
              createdAt: nowMs,
            ),
          );
    });
    return ExpenseCategoryEntity(
      id: id,
      businessId: session.business.id,
      name: cleanName,
      isSystemDefault: false,
    );
  }

  Future<ExpenseEntity> recordExpense({
    required AuthenticatedStaffSession session,
    required String idempotencyKey,
    String? storeId,
    required String categoryId,
    required String title,
    required int amountPaisa,
    PosPaymentMethod paymentMethod = PosPaymentMethod.cash,
    bool paidFromCashDrawer = false,
    String? receiptNote,
    int? incurredAtMs,
  }) async {
    session.requirePermission(HishabPermission.expenseCreate);
    final cleanIdemp = _trimToNull(idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw const ValidationDomainException('Expense title is required');
    }
    if (amountPaisa <= 0) {
      throw const ValidationDomainException(
        'Expense amount must be greater than zero',
      );
    }
    if (paidFromCashDrawer && paymentMethod != PosPaymentMethod.cash) {
      throw const ValidationDomainException(
        'Only Cash expenses can be deducted from the Cash Drawer',
      );
    }

    final targetStoreId = storeId ?? session.activeStore.id;
    if (!session.canAccessStore(targetStoreId)) {
      throw const PermissionDeniedException(
        HishabPermission.expenseCreate,
        'Staff does not have access to record expense for this store',
      );
    }
    final nowMs = incurredAtMs ?? _clockUtcMs();

    return _runSerialized(() async {
      late String expenseId;
      await _db.transaction(() async {
        final existing =
            await (_db.select(_db.expenses)..where(
                  (e) =>
                      e.businessId.equals(session.business.id) &
                      e.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existing != null) {
          expenseId = existing.id;
          return;
        }

        final cat =
            await (_db.select(_db.expenseCategories)..where(
                  (c) =>
                      c.businessId.equals(session.business.id) &
                      c.id.equals(categoryId) &
                      c.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (cat == null) {
          throw const ValidationDomainException('Expense category not found');
        }

        String? shiftId;
        if (paidFromCashDrawer) {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: targetStoreId,
            deviceId: session.device.id,
          );
          if (openShift == null) {
            throw const SaleStateException(
              'Open a cash shift before paying expenses from the cash drawer',
            );
          }
          shiftId = openShift.id;
          await _applyDrawerOutflowTx(
            shift: openShift,
            businessId: session.business.id,
            storeId: targetStoreId,
            amountPaisa: amountPaisa,
            reason: 'Expense (${cat.name}): $cleanTitle',
            actorUserId: session.staffUser.id,
            nowMs: nowMs,
          );
        }

        expenseId = _nextId();
        await _db
            .into(_db.expenses)
            .insert(
              ExpensesCompanion.insert(
                id: expenseId,
                businessId: session.business.id,
                storeId: targetStoreId,
                deviceId: session.device.id,
                shiftId: Value(shiftId),
                categoryId: cat.id,
                title: cleanTitle,
                amountPaisa: amountPaisa,
                paymentMethod: paymentMethod.code,
                paidFromCashDrawer: Value(paidFromCashDrawer),
                receiptNote: Value(_trimToNull(receiptNote)),
                recordedByUserId: session.staffUser.id,
                idempotencyKey: cleanIdemp,
                incurredAt: nowMs,
              ),
            );

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: targetStoreId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'EXPENSE_RECORDED',
          entityType: 'expense',
          entityId: expenseId,
          afterMap: <String, Object?>{
            'expense_id': expenseId,
            'category': cat.name,
            'title': cleanTitle,
            'amount_paisa': amountPaisa,
            'paid_from_cash_drawer': paidFromCashDrawer,
          },
          reason: _trimToNull(receiptNote),
          outboxOpType: 'RECORD_EXPENSE',
          outboxIdempotencyKey: cleanIdemp,
          nowMs: nowMs,
        );
      });

      return (await _hydrateExpenses(
        session: session,
        ids: [expenseId],
      )).single;
    });
  }

  Future<ExpenseEntity> reverseExpense({
    required AuthenticatedStaffSession session,
    required String expenseId,
    required String reason,
  }) async {
    session.requirePermission(HishabPermission.expenseManage);
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw const ValidationDomainException('Reversal reason is required');
    }
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      await _db.transaction(() async {
        final exp =
            await (_db.select(_db.expenses)..where(
                  (e) =>
                      e.businessId.equals(session.business.id) &
                      e.id.equals(expenseId),
                ))
                .getSingleOrNull();
        if (exp == null) {
          throw const ValidationDomainException('Expense not found');
        }
        if (!session.canAccessStore(exp.storeId)) {
          throw const PermissionDeniedException(
            HishabPermission.expenseManage,
            'Staff does not have access to reverse expense for this store',
          );
        }
        if (exp.isReversed) {
          throw const SaleStateException('Expense is already reversed');
        }
        await (_db.update(
          _db.expenses,
        )..where((e) => e.id.equals(exp.id))).write(
          ExpensesCompanion(
            isReversed: const Value(true),
            reversedByUserId: Value(session.staffUser.id),
            reversedReason: Value(cleanReason),
          ),
        );

        if (exp.paidFromCashDrawer && exp.shiftId != null) {
          final shift = await (_db.select(
            _db.cashShifts,
          )..where((s) => s.id.equals(exp.shiftId!))).getSingleOrNull();
          if (shift != null && shift.status == CashShiftStatus.open.code) {
            await _applyDrawerInflowTx(
              shift: shift,
              businessId: session.business.id,
              storeId: exp.storeId,
              amountPaisa: exp.amountPaisa,
              reason: 'Expense reversed: ${exp.title}',
              actorUserId: session.staffUser.id,
              nowMs: nowMs,
            );
          }
        }

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: exp.storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'EXPENSE_REVERSED',
          entityType: 'expense',
          entityId: exp.id,
          beforeMap: <String, Object?>{'amount_paisa': exp.amountPaisa},
          afterMap: const <String, Object?>{'is_reversed': true},
          reason: cleanReason,
          outboxOpType: 'REVERSE_EXPENSE',
          nowMs: nowMs,
        );
      });

      return (await _hydrateExpenses(
        session: session,
        ids: [expenseId],
      )).single;
    });
  }

  Future<List<ExpenseEntity>> listExpenses({
    required AuthenticatedStaffSession session,
    String? storeId,
    bool includeReversed = true,
    int limit = 150,
  }) async {
    if (!session.hasPermission(HishabPermission.expenseManage) &&
        !session.hasPermission(HishabPermission.expenseCreate)) {
      throw const PermissionDeniedException(
        HishabPermission.expenseManage,
        'Role is not permitted to view business expenses',
      );
    }
    final allowedStoreIds = _resolveScopedStoreIds(session, storeId);
    final rows =
        await (_db.select(_db.expenses)
              ..where((e) {
                var pred = e.businessId.equals(session.business.id);
                if (allowedStoreIds != null) {
                  pred = pred & e.storeId.isIn(allowedStoreIds);
                }
                if (!includeReversed) pred = pred & e.isReversed.equals(false);
                return pred;
              })
              ..orderBy([(e) => OrderingTerm.desc(e.incurredAt)])
              ..limit(limit))
            .get();
    return _hydrateExpenses(
      session: session,
      ids: rows.map((e) => e.id).toList(),
    );
  }

  // ---------------------------------------------------------------------------
  // Physical Stock Audits / Stocktake & Variance Accounting
  // ---------------------------------------------------------------------------

  Future<StockAuditRecord> createAndPostStockAudit({
    required AuthenticatedStaffSession session,
    required String idempotencyKey,
    required String storeId,
    required List<StockAuditCountLineInput> lines,
    String? notes,
  }) async {
    session.requirePermission(HishabPermission.inventoryAdjust);
    final cleanIdemp = _trimToNull(idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    if (lines.isEmpty) {
      throw const ValidationDomainException(
        'Stock audit must include at least one counted line',
      );
    }
    if (!session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user cannot audit this store',
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String auditId;
      await _db.transaction(() async {
        final existing =
            await (_db.select(_db.stockAudits)..where(
                  (a) =>
                      a.businessId.equals(session.business.id) &
                      a.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existing != null) {
          auditId = existing.id;
          return;
        }

        final store = await (_db.select(
          _db.stores,
        )..where((s) => s.id.equals(storeId))).getSingle();
        auditId = _nextId();
        final auditNumber = await _generateNextAuditNumberTx(
          businessId: session.business.id,
          storeCode: store.code,
          nowMs: nowMs,
        );

        var totalVarQty = 0;
        var totalVarCost = 0;
        final itemComps = <StockAuditItemsCompanion>[];

        for (var idx = 0; idx < lines.length; idx++) {
          final line = lines[idx];
          if (line.countedQtyScaled < 0) {
            throw const ValidationDomainException(
              'Counted physical quantity cannot be negative',
            );
          }

          final variant =
              await (_db.select(_db.productVariants)..where(
                    (v) =>
                        v.businessId.equals(session.business.id) &
                        v.id.equals(line.variantId),
                  ))
                  .getSingleOrNull();
          if (variant == null) {
            throw const ValidationDomainException('Variant not found');
          }
          final product = await (_db.select(
            _db.products,
          )..where((p) => p.id.equals(variant.productId))).getSingle();

          final batchKey = line.batchId ?? '';
          final bal =
              await (_db.select(_db.inventoryBalances)..where(
                    (b) =>
                        b.businessId.equals(session.business.id) &
                        b.storeId.equals(storeId) &
                        b.variantId.equals(variant.id) &
                        b.batchKey.equals(batchKey),
                  ))
                  .getSingleOrNull();

          final systemQty = bal?.onHandQtyScaled ?? 0;
          final allocQty = bal?.allocatedOfflineQtyScaled ?? 0;
          if (line.countedQtyScaled < allocQty) {
            throw InsufficientStockException(
              'Counted qty for "${product.name}" cannot fall below offline allocated reserve '
              '(${UnitConversionCalculator.formatScaledQty(allocQty)})',
              availableScaled: systemQty - allocQty,
              requestedScaled: systemQty - line.countedQtyScaled,
            );
          }

          final varianceQty = line.countedQtyScaled - systemQty;
          final unitCost = (bal?.avgCostPaisa ?? 0) > 0
              ? bal!.avgCostPaisa
              : variant.purchasePricePaisa;
          final varianceCost = DecimalMoneyMath.lineValuePaisa(
            qtyScaled: varianceQty,
            unitAmountPaisa: unitCost,
          );

          totalVarQty += varianceQty;
          totalVarCost += varianceCost;

          String? batchNumber;
          if (line.batchId != null) {
            final bRow = await (_db.select(
              _db.productBatches,
            )..where((b) => b.id.equals(line.batchId!))).getSingleOrNull();
            batchNumber = bRow?.batchNumber;
          }

          if (varianceQty != 0) {
            if (bal == null) {
              await _db
                  .into(_db.inventoryBalances)
                  .insert(
                    InventoryBalancesCompanion.insert(
                      id: _nextId(),
                      businessId: session.business.id,
                      storeId: storeId,
                      variantId: variant.id,
                      batchId: Value(line.batchId),
                      batchKey: Value(batchKey),
                      onHandQtyScaled: Value(line.countedQtyScaled),
                      avgCostPaisa: Value(unitCost),
                      version: const Value(1),
                      updatedAt: nowMs,
                    ),
                  );
            } else {
              await (_db.update(
                _db.inventoryBalances,
              )..where((b) => b.id.equals(bal.id))).write(
                InventoryBalancesCompanion(
                  onHandQtyScaled: Value(line.countedQtyScaled),
                  version: Value(bal.version + 1),
                  updatedAt: Value(nowMs),
                ),
              );
            }

            final afterBals =
                await (_db.select(_db.inventoryBalances)..where(
                      (b) =>
                          b.businessId.equals(session.business.id) &
                          b.storeId.equals(storeId) &
                          b.variantId.equals(variant.id),
                    ))
                    .get();
            final totalAfter = afterBals.fold<int>(
              0,
              (s, r) => s + r.onHandQtyScaled,
            );

            await _db
                .into(_db.stockMovements)
                .insert(
                  StockMovementsCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: storeId,
                    deviceId: session.device.id,
                    variantId: variant.id,
                    batchId: Value(line.batchId),
                    movementType: varianceQty > 0
                        ? StockMovementType.adjustmentIn.code
                        : StockMovementType.adjustmentOut.code,
                    qtyDeltaScaled: varianceQty,
                    unitId: Value(product.baseUnitId),
                    inputQtyScaled: varianceQty,
                    unitCostPaisa: Value(unitCost),
                    balanceAfterScaled: totalAfter,
                    reasonCode: Value(StockAdjustmentReason.stockAudit.code),
                    reasonNote: Value(
                      _trimToNull(line.notes) ?? 'Stock Audit $auditNumber',
                    ),
                    referenceType: const Value('stock_audit'),
                    referenceId: Value(auditId),
                    actorUserId: session.staffUser.id,
                    idempotencyKey: Value('$cleanIdemp:a$idx'),
                    createdAt: nowMs,
                  ),
                );
          }

          itemComps.add(
            StockAuditItemsCompanion.insert(
              id: _nextId(),
              businessId: session.business.id,
              stockAuditId: auditId,
              productId: product.id,
              variantId: variant.id,
              batchId: Value(line.batchId),
              batchNumber: Value(batchNumber),
              systemQtyScaled: systemQty,
              countedQtyScaled: line.countedQtyScaled,
              varianceQtyScaled: varianceQty,
              unitCostPaisa: Value(unitCost),
              varianceCostPaisa: Value(varianceCost),
              notes: Value(_trimToNull(line.notes)),
            ),
          );
        }

        await _db
            .into(_db.stockAudits)
            .insert(
              StockAuditsCompanion.insert(
                id: auditId,
                businessId: session.business.id,
                storeId: storeId,
                deviceId: session.device.id,
                auditNumber: auditNumber,
                status: Value(StockAuditStatus.posted.code),
                notes: Value(_trimToNull(notes)),
                totalVarianceQtyScaled: Value(totalVarQty),
                totalVarianceCostPaisa: Value(totalVarCost),
                conductedByUserId: session.staffUser.id,
                idempotencyKey: cleanIdemp,
                createdAt: nowMs,
                postedAt: Value(nowMs),
              ),
            );
        for (final comp in itemComps) {
          await _db.into(_db.stockAuditItems).insert(comp);
        }

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'STOCK_AUDIT_POSTED',
          entityType: 'stock_audit',
          entityId: auditId,
          afterMap: <String, Object?>{
            'audit_id': auditId,
            'audit_number': auditNumber,
            'variance_qty_scaled': totalVarQty,
            'variance_cost_paisa': totalVarCost,
          },
          reason: _trimToNull(notes),
          outboxOpType: 'COMMIT_STOCK_AUDIT',
          outboxIdempotencyKey: '$cleanIdemp:audit',
          nowMs: nowMs,
        );
      });

      return (await listStockAudits(
        session: session,
        storeId: storeId,
      )).firstWhere((a) => a.id == auditId);
    });
  }

  Future<List<StockAuditRecord>> listStockAudits({
    required AuthenticatedStaffSession session,
    String? storeId,
    int limit = 50,
  }) async {
    session.requirePermission(HishabPermission.inventoryViewStock);
    final allowedStoreIds = _resolveScopedStoreIds(session, storeId);
    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);
    final rows =
        await (_db.select(_db.stockAudits)
              ..where((a) {
                var pred = a.businessId.equals(session.business.id);
                if (allowedStoreIds != null) {
                  pred = pred & a.storeId.isIn(allowedStoreIds);
                }
                return pred;
              })
              ..orderBy([(a) => OrderingTerm.desc(a.createdAt)])
              ..limit(limit))
            .get();
    final stores = {
      for (final s in await (_db.select(
        _db.stores,
      )..where((s) => s.businessId.equals(session.business.id))).get())
        s.id: s,
    };
    final users = {
      for (final u in await (_db.select(
        _db.staffUsers,
      )..where((u) => u.businessId.equals(session.business.id))).get())
        u.id: u,
    };
    final variants = {
      for (final v in await (_db.select(
        _db.productVariants,
      )..where((v) => v.businessId.equals(session.business.id))).get())
        v.id: v,
    };
    final products = {
      for (final p in await (_db.select(
        _db.products,
      )..where((p) => p.businessId.equals(session.business.id))).get())
        p.id: p,
    };

    final out = <StockAuditRecord>[];
    for (final a in rows) {
      final itemRows = await (_db.select(
        _db.stockAuditItems,
      )..where((i) => i.stockAuditId.equals(a.id))).get();
      out.add(
        StockAuditRecord(
          id: a.id,
          businessId: a.businessId,
          storeId: a.storeId,
          storeName: stores[a.storeId]?.name ?? a.storeId,
          auditNumber: a.auditNumber,
          status: StockAuditStatus.fromCode(a.status),
          notes: a.notes,
          totalVarianceQtyScaled: a.totalVarianceQtyScaled,
          totalVarianceCostPaisa: canViewCost ? a.totalVarianceCostPaisa : null,
          conductedByUserId: a.conductedByUserId,
          conductedByName: users[a.conductedByUserId]?.fullName,
          createdAtMs: a.createdAt,
          postedAtMs: a.postedAt,
          items: itemRows.map((i) {
            final v = variants[i.variantId];
            final p = products[i.productId];
            return StockAuditItemEntity(
              id: i.id,
              productId: i.productId,
              variantId: i.variantId,
              productName: p?.name ?? 'Product',
              variantName: v?.variantName ?? 'Default',
              sku: v?.sku ?? '',
              batchId: i.batchId,
              batchNumber: i.batchNumber,
              systemQtyScaled: i.systemQtyScaled,
              countedQtyScaled: i.countedQtyScaled,
              varianceQtyScaled: i.varianceQtyScaled,
              unitCostPaisa: canViewCost ? i.unitCostPaisa : null,
              varianceCostPaisa: canViewCost ? i.varianceCostPaisa : null,
              notes: i.notes,
            );
          }).toList(),
        ),
      );
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Payment History, Cash Reconciliation & Historical-Cost P&L Reporting
  // ---------------------------------------------------------------------------

  Future<List<PaymentHistoryEntry>> listPaymentHistory({
    required AuthenticatedStaffSession session,
    String? storeId,
    PosPaymentMethod? methodFilter,
    PaymentHistoryCategory? categoryFilter,
    int limit = 200,
  }) async {
    final allowedStoreIds = _resolveScopedStoreIds(session, storeId);
    final canFullSalesOps =
        session.hasPermission(HishabPermission.reportSalesOperational) ||
        session.hasPermission(HishabPermission.reportProfitMargin);
    final canViewSales =
        canFullSalesOps ||
        session.hasPermission(HishabPermission.posSaleCreate);
    final canViewCustDue = session.hasPermission(
      HishabPermission.customerDueCollect,
    );
    final canViewPurchases =
        session.hasPermission(HishabPermission.purchaseViewCreate) ||
        session.hasPermission(HishabPermission.supplierManage);
    final canViewExpenses =
        session.hasPermission(HishabPermission.expenseManage) ||
        session.hasPermission(HishabPermission.expenseCreate);

    final entries = <PaymentHistoryEntry>[];

    if (canViewSales &&
        (categoryFilter == null ||
            categoryFilter == PaymentHistoryCategory.salePayment ||
            categoryFilter == PaymentHistoryCategory.saleRefund)) {
      final sales =
          await (_db.select(_db.sales)..where((s) {
                var pred =
                    s.businessId.equals(session.business.id) &
                    s.syncState.equals(SaleSyncState.rejected.code).not();
                if (allowedStoreIds != null) {
                  pred = pred & s.storeId.isIn(allowedStoreIds);
                }
                if (!canFullSalesOps) {
                  pred = pred & s.cashierUserId.equals(session.staffUser.id);
                }
                return pred;
              }))
              .get();
      final saleMap = {for (final s in sales) s.id: s};

      if (categoryFilter == null ||
          categoryFilter == PaymentHistoryCategory.salePayment) {
        final payments = await (_db.select(
          _db.salePayments,
        )..where((p) => p.businessId.equals(session.business.id))).get();
        for (final p in payments) {
          final sale = saleMap[p.saleId];
          if (sale == null) continue;
          final method = PosPaymentMethod.fromCode(p.paymentMethod);
          if (method == PosPaymentMethod.customerDue) continue;
          if (methodFilter != null && method != methodFilter) continue;
          entries.add(
            PaymentHistoryEntry(
              id: p.id,
              category: PaymentHistoryCategory.salePayment,
              method: method,
              amountPaisa: p.amountPaisa,
              isInflow: true,
              partyName: sale.customerNameSnapshot ?? 'Walk-in Customer',
              referenceLabel: sale.invoiceNumber,
              storeId: sale.storeId,
              transactionRef: p.transactionRef,
              paidFromOrToCashDrawer: method == PosPaymentMethod.cash,
              occurredAtMs: p.receivedAt,
            ),
          );
        }
      }

      if (categoryFilter == null ||
          categoryFilter == PaymentHistoryCategory.saleRefund) {
        final returns =
            await (_db.select(_db.saleReturns)..where((r) {
                  var pred = r.businessId.equals(session.business.id);
                  if (allowedStoreIds != null) {
                    pred = pred & r.storeId.isIn(allowedStoreIds);
                  }
                  if (!canFullSalesOps) {
                    pred = pred & r.cashierUserId.equals(session.staffUser.id);
                  }
                  return pred;
                }))
                .get();
        for (final r in returns) {
          if (r.totalRefundPaisa <= 0 ||
              r.refundMethod == 'none' ||
              r.refundMethod == 'customer_due_credit') {
            continue;
          }
          final method = PosPaymentMethod.fromCode(r.refundMethod);
          if (methodFilter != null && method != methodFilter) continue;
          entries.add(
            PaymentHistoryEntry(
              id: r.id,
              category: PaymentHistoryCategory.saleRefund,
              method: method,
              amountPaisa: r.totalRefundPaisa,
              isInflow: false,
              partyName: saleMap[r.saleId]?.customerNameSnapshot ?? 'Customer',
              referenceLabel: r.returnNumber,
              storeId: r.storeId,
              notes: r.reason,
              paidFromOrToCashDrawer: method == PosPaymentMethod.cash,
              occurredAtMs: r.createdAt,
            ),
          );
        }
      }
    }

    if (canViewCustDue &&
        (categoryFilter == null ||
            categoryFilter == PaymentHistoryCategory.customerDueCollection)) {
      final custs = {
        for (final c in await (_db.select(
          _db.customers,
        )..where((c) => c.businessId.equals(session.business.id))).get())
          c.id: c,
      };
      final ledgers =
          await (_db.select(_db.customerLedgerEntries)..where((e) {
                var pred =
                    e.businessId.equals(session.business.id) &
                    e.entryType.equals(CustomerLedgerEntryType.duePayment.code);
                if (allowedStoreIds != null) {
                  pred = pred & e.storeId.isIn(allowedStoreIds);
                }
                if (!canFullSalesOps) {
                  pred = pred & e.actorUserId.equals(session.staffUser.id);
                }
                return pred;
              }))
              .get();
      for (final e in ledgers) {
        final method = PosPaymentMethod.fromCode(e.paymentMethod ?? 'cash');
        if (methodFilter != null && method != methodFilter) continue;
        entries.add(
          PaymentHistoryEntry(
            id: e.id,
            category: PaymentHistoryCategory.customerDueCollection,
            method: method,
            amountPaisa: -e.amountPaisa,
            isInflow: true,
            partyName: custs[e.customerId]?.name ?? 'Customer',
            referenceLabel: 'Due Collection',
            storeId: e.storeId ?? session.activeStore.id,
            notes: e.notes,
            paidFromOrToCashDrawer: method == PosPaymentMethod.cash,
            occurredAtMs: e.createdAt,
          ),
        );
      }
    }

    if (canViewPurchases) {
      final sups = {
        for (final s in await (_db.select(
          _db.productSuppliers,
        )..where((s) => s.businessId.equals(session.business.id))).get())
          s.id: s,
      };
      final purchases = {
        for (final p
            in await (_db.select(_db.purchases)..where((p) {
                  var pred = p.businessId.equals(session.business.id);
                  if (allowedStoreIds != null) {
                    pred = pred & p.storeId.isIn(allowedStoreIds);
                  }
                  return pred;
                }))
                .get())
          p.id: p,
      };

      if (categoryFilter == null ||
          categoryFilter == PaymentHistoryCategory.purchasePayment ||
          categoryFilter == PaymentHistoryCategory.supplierPayment) {
        final supLedger =
            await (_db.select(_db.supplierLedgerEntries)..where((e) {
                  var pred =
                      e.businessId.equals(session.business.id) &
                      e.entryType.equals(
                        SupplierLedgerEntryType.supplierPayment.code,
                      );
                  if (allowedStoreIds != null) {
                    pred = pred & e.storeId.isIn(allowedStoreIds);
                  }
                  return pred;
                }))
                .get();
        for (final e in supLedger) {
          final isPurInit =
              e.referenceType == 'purchase' &&
              (e.notes?.startsWith('Paid on ') ?? false);
          final cat = isPurInit
              ? PaymentHistoryCategory.purchasePayment
              : PaymentHistoryCategory.supplierPayment;
          if (categoryFilter != null && categoryFilter != cat) continue;
          final method = PosPaymentMethod.fromCode(e.paymentMethod ?? 'cash');
          if (methodFilter != null && method != methodFilter) continue;
          entries.add(
            PaymentHistoryEntry(
              id: e.id,
              category: cat,
              method: method,
              amountPaisa: -e.amountPaisa,
              isInflow: false,
              partyName: sups[e.supplierId]?.name ?? 'Supplier',
              referenceLabel:
                  e.referenceId != null && purchases[e.referenceId!] != null
                  ? purchases[e.referenceId!]!.purchaseNumber
                  : 'Supplier Settlement',
              storeId: e.storeId ?? session.activeStore.id,
              notes: e.notes,
              paidFromOrToCashDrawer: e.paidFromCashDrawer,
              occurredAtMs: e.createdAt,
            ),
          );
        }
      }

      if (categoryFilter == null ||
          categoryFilter == PaymentHistoryCategory.purchaseReturnRefund) {
        final prRows =
            await (_db.select(_db.purchaseReturns)..where((r) {
                  var pred = r.businessId.equals(session.business.id);
                  if (allowedStoreIds != null) {
                    pred = pred & r.storeId.isIn(allowedStoreIds);
                  }
                  return pred;
                }))
                .get();
        for (final r in prRows) {
          if (r.settlementMethod == 'supplier_credit' ||
              r.totalRefundPaisa <= 0) {
            continue;
          }
          final method = PosPaymentMethod.fromCode(r.settlementMethod);
          if (methodFilter != null && method != methodFilter) continue;
          entries.add(
            PaymentHistoryEntry(
              id: r.id,
              category: PaymentHistoryCategory.purchaseReturnRefund,
              method: method,
              amountPaisa: r.totalRefundPaisa,
              isInflow: true,
              partyName: sups[r.supplierId]?.name ?? 'Supplier',
              referenceLabel: r.returnNumber,
              storeId: r.storeId,
              notes: r.reason,
              paidFromOrToCashDrawer: r.paidToCashDrawer,
              occurredAtMs: r.createdAt,
            ),
          );
        }
      }
    }

    if (canViewExpenses &&
        (categoryFilter == null ||
            categoryFilter == PaymentHistoryCategory.expenseOutflow)) {
      final exps =
          await (_db.select(_db.expenses)..where((e) {
                var pred =
                    e.businessId.equals(session.business.id) &
                    e.isReversed.equals(false);
                if (allowedStoreIds != null) {
                  pred = pred & e.storeId.isIn(allowedStoreIds);
                }
                return pred;
              }))
              .get();
      final cats = {
        for (final c in await ensureDefaultExpenseCategories(
          session.business.id,
        ))
          c.id: c.name,
      };
      for (final e in exps) {
        final method = PosPaymentMethod.fromCode(e.paymentMethod);
        if (methodFilter != null && method != methodFilter) continue;
        entries.add(
          PaymentHistoryEntry(
            id: e.id,
            category: PaymentHistoryCategory.expenseOutflow,
            method: method,
            amountPaisa: e.amountPaisa,
            isInflow: false,
            partyName: cats[e.categoryId] ?? 'Expense',
            referenceLabel: e.title,
            storeId: e.storeId,
            notes: e.receiptNote,
            paidFromOrToCashDrawer: e.paidFromCashDrawer,
            occurredAtMs: e.incurredAt,
          ),
        );
      }
    }

    entries.sort((a, b) => b.occurredAtMs.compareTo(a.occurredAtMs));
    return entries.take(limit).toList();
  }

  Future<CashShiftReconciliationSummary> getShiftReconciliation({
    required AuthenticatedStaffSession session,
    required String shiftId,
  }) async {
    final shiftRow =
        await (_db.select(_db.cashShifts)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.id.equals(shiftId),
            ))
            .getSingleOrNull();
    if (shiftRow == null) {
      throw const ValidationDomainException('Cash shift not found');
    }
    if (!session.canAccessStore(shiftRow.storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store shift',
      );
    }
    if (shiftRow.openedByUserId != session.staffUser.id &&
        !session.hasPermission(HishabPermission.posShiftViewAll)) {
      throw const PermissionDeniedException(
        HishabPermission.posShiftViewAll,
        'Only managers/admins can inspect other cashiers\' shift reconciliations',
      );
    }

    final endMs = shiftRow.closedAt ?? _clockUtcMs();
    final salesInShift =
        await (_db.select(_db.sales)..where(
              (s) =>
                  s.shiftId.equals(shiftRow.id) &
                  s.syncState.equals(SaleSyncState.rejected.code).not(),
            ))
            .get();
    final nonCashTotals = <PosPaymentMethod, int>{};
    var totalSalesValue = 0;

    for (final s in salesInShift) {
      if (s.status != SaleStatus.voided.code) {
        totalSalesValue += s.totalPaisa;
      }
      final pays = await (_db.select(
        _db.salePayments,
      )..where((p) => p.saleId.equals(s.id))).get();
      for (final p in pays) {
        final m = PosPaymentMethod.fromCode(p.paymentMethod);
        if (m != PosPaymentMethod.cash) {
          nonCashTotals[m] = (nonCashTotals[m] ?? 0) + p.amountPaisa;
        }
      }
    }

    final cashDueEntries =
        await (_db.select(_db.customerLedgerEntries)..where(
              (e) =>
                  e.businessId.equals(session.business.id) &
                  e.storeId.equals(shiftRow.storeId) &
                  e.entryType.equals(CustomerLedgerEntryType.duePayment.code) &
                  e.paymentMethod.equals(PosPaymentMethod.cash.code) &
                  e.createdAt.isBiggerOrEqualValue(shiftRow.openedAt) &
                  e.createdAt.isSmallerOrEqualValue(endMs),
            ))
            .get();
    final cashDueCollected = cashDueEntries.fold<int>(
      0,
      (sum, e) => sum + (-e.amountPaisa),
    );

    final shiftExps =
        await (_db.select(_db.expenses)..where(
              (e) =>
                  e.businessId.equals(session.business.id) &
                  e.shiftId.equals(shiftRow.id) &
                  e.paidFromCashDrawer.equals(true) &
                  e.isReversed.equals(false),
            ))
            .get();
    final cashExpenses = shiftExps.fold<int>(
      0,
      (sum, e) => sum + e.amountPaisa,
    );

    final shiftSupEntries =
        await (_db.select(_db.supplierLedgerEntries)..where(
              (e) =>
                  e.businessId.equals(session.business.id) &
                  e.shiftId.equals(shiftRow.id) &
                  e.entryType.equals(
                    SupplierLedgerEntryType.supplierPayment.code,
                  ) &
                  e.paidFromCashDrawer.equals(true),
            ))
            .get();
    final cashSupOutflows = shiftSupEntries.fold<int>(
      0,
      (sum, e) => sum + (-e.amountPaisa),
    );

    final opener = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(shiftRow.openedByUserId))).getSingleOrNull();
    final closer = shiftRow.closedByUserId != null
        ? await (_db.select(_db.staffUsers)
                ..where((u) => u.id.equals(shiftRow.closedByUserId!)))
              .getSingleOrNull()
        : null;

    return CashShiftReconciliationSummary(
      shift: CashShiftEntity(
        id: shiftRow.id,
        businessId: shiftRow.businessId,
        storeId: shiftRow.storeId,
        deviceId: shiftRow.deviceId,
        openedByUserId: shiftRow.openedByUserId,
        openedByName: opener?.fullName,
        closedByUserId: shiftRow.closedByUserId,
        closedByName: closer?.fullName,
        openingCashPaisa: shiftRow.openingCashPaisa,
        cashSalesPaisa: shiftRow.cashSalesPaisa,
        cashRefundsPaisa: shiftRow.cashRefundsPaisa,
        cashInPaisa: shiftRow.cashInPaisa,
        cashOutPaisa: shiftRow.cashOutPaisa,
        expectedCashPaisa: shiftRow.expectedCashPaisa,
        countedCashPaisa: shiftRow.countedCashPaisa,
        variancePaisa: shiftRow.variancePaisa,
        status: CashShiftStatus.fromCode(shiftRow.status),
        notes: shiftRow.notes,
        openedAtMs: shiftRow.openedAt,
        closedAtMs: shiftRow.closedAt,
      ),
      cashDueCollectionsPaisa: cashDueCollected,
      cashExpensesPaisa: cashExpenses,
      cashSupplierOutflowsPaisa: cashSupOutflows,
      nonCashMethodTotalsPaisa: nonCashTotals,
      totalSalesCount: salesInShift.length,
      totalSalesValuePaisa: totalSalesValue,
    );
  }

  /// Explicit Decimal-Safe Historical-Cost Profit & Loss Statement (`REQ-RPT-001`, `REQ-RPT-002`).
  ///
  /// Strictly gated behind `report.profit_margin` and `catalog.view_cost`.
  Future<ProfitAndLossReport> generateProfitAndLossReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    session.requirePermission(HishabPermission.reportProfitMargin);
    session.requirePermission(HishabPermission.catalogViewCost);
    final allowedStoreIds = _resolveScopedStoreIds(session, storeId);

    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    // 1. Sales Revenue (Excl. Tax) & Historical Sale Item COGS
    final sales =
        await (_db.select(_db.sales)..where((s) {
              var pred =
                  s.businessId.equals(session.business.id) &
                  s.soldAt.isBiggerOrEqualValue(startMs) &
                  s.soldAt.isSmallerOrEqualValue(endMs) &
                  s.syncState.equals(SaleSyncState.rejected.code).not();
              if (allowedStoreIds != null) {
                pred = pred & s.storeId.isIn(allowedStoreIds);
              }
              return pred;
            }))
            .get();

    var grossSalesExTax = 0;
    var grossTaxCollected = 0;
    var grossCogs = 0;
    var cashCollectedFromSales = 0;

    for (final s in sales) {
      final exTax = s.taxInclusive
          ? (s.subtotalPaisa - s.discountPaisa - s.taxPaisa)
          : (s.subtotalPaisa - s.discountPaisa);
      grossSalesExTax += exTax;
      grossTaxCollected += s.taxPaisa;

      final items = await (_db.select(
        _db.saleItems,
      )..where((i) => i.saleId.equals(s.id))).get();
      for (final item in items) {
        if (!item.isManualItem) {
          grossCogs += DecimalMoneyMath.lineValuePaisa(
            qtyScaled: item.baseQtyScaled,
            unitAmountPaisa: item.unitCostPaisa,
          );
        }
      }

      final pays = await (_db.select(
        _db.salePayments,
      )..where((p) => p.saleId.equals(s.id))).get();
      for (final p in pays) {
        if (p.paymentMethod == PosPaymentMethod.cash.code) {
          cashCollectedFromSales += p.amountPaisa;
        }
      }
    }

    // 2. Sales Returns & Voids: reverse ex-tax revenue & reverse ONLY restocked/voided COGS
    final returns =
        await (_db.select(_db.saleReturns)..where((r) {
              var pred =
                  r.businessId.equals(session.business.id) &
                  r.createdAt.isBiggerOrEqualValue(startMs) &
                  r.createdAt.isSmallerOrEqualValue(endMs);
              if (allowedStoreIds != null) {
                pred = pred & r.storeId.isIn(allowedStoreIds);
              }
              return pred;
            }))
            .get();

    var salesReturnsExTax = 0;
    var taxRefunded = 0;
    var returnedRestockCogs = 0;

    for (final r in returns) {
      salesReturnsExTax += r.subtotalRefundPaisa;
      taxRefunded += r.taxRefundPaisa;
      final retItems = await (_db.select(
        _db.saleReturnItems,
      )..where((ri) => ri.saleReturnId.equals(r.id))).get();
      for (final ri in retItems) {
        if (ri.restockCondition == ReturnRestockCondition.restock.code) {
          final origItem = await (_db.select(
            _db.saleItems,
          )..where((si) => si.id.equals(ri.saleItemId))).getSingleOrNull();
          if (origItem != null && !origItem.isManualItem) {
            returnedRestockCogs += DecimalMoneyMath.lineValuePaisa(
              qtyScaled: ri.baseQtyScaled,
              unitAmountPaisa: origItem.unitCostPaisa,
            );
          }
        }
      }
    }

    final netRevenue = grossSalesExTax - salesReturnsExTax;
    final netCogs = grossCogs - returnedRestockCogs;
    final grossProfit = netRevenue - netCogs;
    final grossMarginBps = DecimalMoneyMath.ratioBps(
      numeratorPaisa: grossProfit,
      denominatorPaisa: netRevenue,
    );

    // 3. Operating Expenses (active non-reversed)
    final expRows =
        await (_db.select(_db.expenses)..where((e) {
              var pred =
                  e.businessId.equals(session.business.id) &
                  e.isReversed.equals(false) &
                  e.incurredAt.isBiggerOrEqualValue(startMs) &
                  e.incurredAt.isSmallerOrEqualValue(endMs);
              if (allowedStoreIds != null) {
                pred = pred & e.storeId.isIn(allowedStoreIds);
              }
              return pred;
            }))
            .get();
    final expCats = {
      for (final c in await ensureDefaultExpenseCategories(session.business.id))
        c.id: c.name,
    };
    var operatingExpenses = 0;
    final expByCat = <String, int>{};
    for (final e in expRows) {
      operatingExpenses += e.amountPaisa;
      final catName = expCats[e.categoryId] ?? 'Other';
      expByCat[catName] = (expByCat[catName] ?? 0) + e.amountPaisa;
    }

    final operatingNetProfit = grossProfit - operatingExpenses;
    final operatingNetMarginBps = DecimalMoneyMath.ratioBps(
      numeratorPaisa: operatingNetProfit,
      denominatorPaisa: netRevenue,
    );

    // 4. Stock Shrinkage / Damaged / Audit Variances (cost impact)
    final moves =
        await (_db.select(_db.stockMovements)..where((m) {
              var pred =
                  m.businessId.equals(session.business.id) &
                  m.createdAt.isBiggerOrEqualValue(startMs) &
                  m.createdAt.isSmallerOrEqualValue(endMs);
              if (allowedStoreIds != null) {
                pred = pred & m.storeId.isIn(allowedStoreIds);
              }
              return pred;
            }))
            .get();

    var writeOffLoss = 0;
    var auditSurplus = 0;
    for (final m in moves) {
      if (m.reasonCode == StockAdjustmentReason.damage.code ||
          m.reasonCode == StockAdjustmentReason.expired.code ||
          m.reasonCode == StockAdjustmentReason.theftLoss.code) {
        if (m.qtyDeltaScaled < 0) {
          writeOffLoss += DecimalMoneyMath.lineValuePaisa(
            qtyScaled: -m.qtyDeltaScaled,
            unitAmountPaisa: m.unitCostPaisa,
          );
        }
      } else if (m.reasonCode == StockAdjustmentReason.stockAudit.code ||
          m.reasonCode == StockAdjustmentReason.countCorrection.code) {
        final impact = DecimalMoneyMath.lineValuePaisa(
          qtyScaled: m.qtyDeltaScaled,
          unitAmountPaisa: m.unitCostPaisa,
        );
        if (impact < 0) {
          writeOffLoss += -impact;
        } else if (impact > 0) {
          auditSurplus += impact;
        }
      }
    }

    final netProfitAfterWriteOffs =
        operatingNetProfit - writeOffLoss + auditSurplus;

    // 5. Point-in-Time Balance Sheet & Working Capital Totals
    final purchases =
        await (_db.select(_db.purchases)..where((p) {
              var pred =
                  p.businessId.equals(session.business.id) &
                  p.purchasedAt.isBiggerOrEqualValue(startMs) &
                  p.purchasedAt.isSmallerOrEqualValue(endMs);
              if (allowedStoreIds != null) {
                pred = pred & p.storeId.isIn(allowedStoreIds);
              }
              return pred;
            }))
            .get();
    final purchasesTotal = purchases.fold<int>(0, (s, p) => s + p.totalPaisa);

    final custs =
        await (_db.select(_db.customers)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.deletedAt.isNull(),
            ))
            .get();
    final totalReceivable = custs.fold<int>(
      0,
      (s, c) => s + (c.currentBalancePaisa > 0 ? c.currentBalancePaisa : 0),
    );

    final sups =
        await (_db.select(_db.productSuppliers)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .get();
    final totalPayable = sups.fold<int>(
      0,
      (s, sup) =>
          s + (sup.currentPayablePaisa > 0 ? sup.currentPayablePaisa : 0),
    );

    final bals =
        await (_db.select(_db.inventoryBalances)..where((b) {
              var pred = b.businessId.equals(session.business.id);
              if (allowedStoreIds != null) {
                pred = pred & b.storeId.isIn(allowedStoreIds);
              }
              return pred;
            }))
            .get();
    var inventoryValuation = 0;
    for (final b in bals) {
      if (b.onHandQtyScaled > 0) {
        inventoryValuation += DecimalMoneyMath.lineValuePaisa(
          qtyScaled: b.onHandQtyScaled,
          unitAmountPaisa: b.avgCostPaisa,
        );
      }
    }

    return ProfitAndLossReport(
      fromMs: startMs,
      toMs: endMs,
      grossSalesRevenueExTaxPaisa: grossSalesExTax,
      salesReturnsExTaxPaisa: salesReturnsExTax,
      netRevenuePaisa: netRevenue,
      grossCogsPaisa: grossCogs,
      returnedRestockCogsPaisa: returnedRestockCogs,
      netCogsPaisa: netCogs,
      grossProfitPaisa: grossProfit,
      grossMarginBps: grossMarginBps,
      operatingExpensesPaisa: operatingExpenses,
      expensesByCategoryPaisa: expByCat,
      operatingNetProfitPaisa: operatingNetProfit,
      operatingNetMarginBps: operatingNetMarginBps,
      inventoryWriteOffLossPaisa: writeOffLoss,
      inventoryAuditSurplusPaisa: auditSurplus,
      netProfitAfterWriteOffsPaisa: netProfitAfterWriteOffs,
      taxCollectedNetPaisa: grossTaxCollected - taxRefunded,
      salesCount: sales.length,
      returnsCount: returns.length,
      purchasesTotalPaisa: purchasesTotal,
      cashCollectedInflowPaisa: cashCollectedFromSales,
      customerReceivableBalancePaisa: totalReceivable,
      supplierPayableBalancePaisa: totalPayable,
      inventoryCostValuationPaisa: inventoryValuation,
    );
  }

  // ---------------------------------------------------------------------------
  // Internal Atomic Helpers
  // ---------------------------------------------------------------------------

  Future<CashShift?> _findOpenShiftTx({
    required String businessId,
    required String storeId,
    required String deviceId,
  }) {
    return (_db.select(_db.cashShifts)
          ..where(
            (s) =>
                s.businessId.equals(businessId) &
                s.storeId.equals(storeId) &
                s.deviceId.equals(deviceId) &
                s.status.equals(CashShiftStatus.open.code),
          )
          ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<void> _applyDrawerOutflowTx({
    required CashShift shift,
    required String businessId,
    required String storeId,
    required int amountPaisa,
    required String reason,
    required String actorUserId,
    required int nowMs,
  }) async {
    final newCashOut = shift.cashOutPaisa + amountPaisa;
    final newExpected =
        shift.openingCashPaisa +
        shift.cashSalesPaisa +
        shift.cashInPaisa -
        shift.cashRefundsPaisa -
        newCashOut;
    await (_db.update(
      _db.cashShifts,
    )..where((s) => s.id.equals(shift.id))).write(
      CashShiftsCompanion(
        cashOutPaisa: Value(newCashOut),
        expectedCashPaisa: Value(newExpected),
      ),
    );
    await _db
        .into(_db.cashDrawerMovements)
        .insert(
          CashDrawerMovementsCompanion.insert(
            id: _nextId(),
            businessId: businessId,
            storeId: storeId,
            shiftId: shift.id,
            movementType: CashDrawerMovementType.payOut.code,
            amountPaisa: amountPaisa,
            reason: reason,
            actorUserId: actorUserId,
            createdAt: nowMs,
          ),
        );
  }

  Future<void> _applyDrawerInflowTx({
    required CashShift shift,
    required String businessId,
    required String storeId,
    required int amountPaisa,
    required String reason,
    required String actorUserId,
    required int nowMs,
  }) async {
    final newCashIn = shift.cashInPaisa + amountPaisa;
    final newExpected =
        shift.openingCashPaisa +
        shift.cashSalesPaisa +
        newCashIn -
        shift.cashRefundsPaisa -
        shift.cashOutPaisa;
    await (_db.update(
      _db.cashShifts,
    )..where((s) => s.id.equals(shift.id))).write(
      CashShiftsCompanion(
        cashInPaisa: Value(newCashIn),
        expectedCashPaisa: Value(newExpected),
      ),
    );
    await _db
        .into(_db.cashDrawerMovements)
        .insert(
          CashDrawerMovementsCompanion.insert(
            id: _nextId(),
            businessId: businessId,
            storeId: storeId,
            shiftId: shift.id,
            movementType: CashDrawerMovementType.payIn.code,
            amountPaisa: amountPaisa,
            reason: reason,
            actorUserId: actorUserId,
            createdAt: nowMs,
          ),
        );
  }

  Future<int> _resolveUnitMultiplierTx({
    required String businessId,
    required String productId,
    required String? productBaseUnitId,
    required String? inputUnitId,
  }) async {
    if (inputUnitId == null ||
        productBaseUnitId == null ||
        inputUnitId == productBaseUnitId) {
      return ScaledQty.scale;
    }
    final prodConv =
        await (_db.select(_db.productUnitConversions)..where(
              (c) =>
                  c.businessId.equals(businessId) &
                  c.productId.equals(productId) &
                  c.unitId.equals(inputUnitId) &
                  c.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (prodConv != null) {
      return prodConv.factorToBaseScaled;
    }
    final inUnit = await (_db.select(
      _db.measureUnits,
    )..where((u) => u.id.equals(inputUnitId))).getSingleOrNull();
    final baseUnit = await (_db.select(
      _db.measureUnits,
    )..where((u) => u.id.equals(productBaseUnitId))).getSingleOrNull();
    if (inUnit != null && baseUnit != null) {
      if (inUnit.baseUnitId == baseUnit.id) {
        return inUnit.conversionFactorScaled;
      }
      if (baseUnit.baseUnitId == inUnit.id) {
        return DecimalMoneyMath.divideRoundHalfUp(
          BigInt.from(ScaledQty.scale) * BigInt.from(ScaledQty.scale),
          BigInt.from(baseUnit.conversionFactorScaled),
        );
      }
    }
    return ScaledQty.scale;
  }

  Future<String> _generateNextPurchaseNumberTx({
    required String businessId,
    required String storeCode,
    required int nowMs,
  }) async {
    final dateTag = DateFormat(
      'yyyyMMdd',
    ).format(DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true).toLocal());
    final cleanStore = storeCode.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final prefix = 'PUR-$cleanStore-$dateTag-';
    final latest =
        await (_db.select(_db.purchases)
              ..where(
                (p) =>
                    p.businessId.equals(businessId) &
                    p.purchaseNumber.like('$prefix%'),
              )
              ..orderBy([(p) => OrderingTerm.desc(p.purchaseNumber)])
              ..limit(1))
            .getSingleOrNull();
    var seq = 1;
    if (latest != null) {
      seq =
          (int.tryParse(latest.purchaseNumber.substring(prefix.length)) ?? 0) +
          1;
    }
    return '$prefix${seq.toString().padLeft(4, '0')}';
  }

  Future<String> _generateNextPurchaseReturnNumberTx({
    required String businessId,
    required int nowMs,
  }) async {
    final dateTag = DateFormat(
      'yyyyMMdd',
    ).format(DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true).toLocal());
    final prefix = 'PRET-$dateTag-';
    final latest =
        await (_db.select(_db.purchaseReturns)
              ..where(
                (r) =>
                    r.businessId.equals(businessId) &
                    r.returnNumber.like('$prefix%'),
              )
              ..orderBy([(r) => OrderingTerm.desc(r.returnNumber)])
              ..limit(1))
            .getSingleOrNull();
    var seq = 1;
    if (latest != null) {
      seq =
          (int.tryParse(latest.returnNumber.substring(prefix.length)) ?? 0) + 1;
    }
    return '$prefix${seq.toString().padLeft(4, '0')}';
  }

  Future<String> _generateNextAuditNumberTx({
    required String businessId,
    required String storeCode,
    required int nowMs,
  }) async {
    final dateTag = DateFormat(
      'yyyyMMdd',
    ).format(DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true).toLocal());
    final cleanStore = storeCode.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final prefix = 'AUD-$cleanStore-$dateTag-';
    final latest =
        await (_db.select(_db.stockAudits)
              ..where(
                (a) =>
                    a.businessId.equals(businessId) &
                    a.auditNumber.like('$prefix%'),
              )
              ..orderBy([(a) => OrderingTerm.desc(a.auditNumber)])
              ..limit(1))
            .getSingleOrNull();
    var seq = 1;
    if (latest != null) {
      seq =
          (int.tryParse(latest.auditNumber.substring(prefix.length)) ?? 0) + 1;
    }
    return '$prefix${seq.toString().padLeft(4, '0')}';
  }

  Future<PurchaseRecord> _hydratePurchase(Purchase row) async {
    final store = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(row.storeId))).getSingleOrNull();
    final sup = await (_db.select(
      _db.productSuppliers,
    )..where((s) => s.id.equals(row.supplierId))).getSingleOrNull();
    final receiver = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(row.receivedByUserId))).getSingleOrNull();
    final itemRows = await (_db.select(
      _db.purchaseItems,
    )..where((i) => i.purchaseId.equals(row.id))).get();

    return PurchaseRecord(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      storeName: store?.name ?? row.storeId,
      supplierId: row.supplierId,
      supplierName: sup?.name ?? 'Supplier',
      deviceId: row.deviceId,
      shiftId: row.shiftId,
      purchaseNumber: row.purchaseNumber,
      supplierInvoiceNo: row.supplierInvoiceNo,
      status: PurchaseStatus.fromCode(row.status),
      subtotalPaisa: row.subtotalPaisa,
      discountPaisa: row.discountPaisa,
      taxPaisa: row.taxPaisa,
      totalPaisa: row.totalPaisa,
      paidPaisa: row.paidPaisa,
      duePaisa: row.duePaisa,
      receivedByUserId: row.receivedByUserId,
      receivedByName: receiver?.fullName,
      notes: row.notes,
      purchasedAtMs: row.purchasedAt,
      items: itemRows
          .map(
            (i) => PurchaseItemEntity(
              id: i.id,
              purchaseId: i.purchaseId,
              productId: i.productId,
              variantId: i.variantId,
              batchId: i.batchId,
              batchNumber: i.batchNumber,
              expiryDateMs: i.expiryDate,
              unitId: i.unitId,
              unitSymbolSnapshot: i.unitSymbolSnapshot,
              productNameSnapshot: i.productNameSnapshot,
              variantNameSnapshot: i.variantNameSnapshot,
              qtyScaled: i.qtyScaled,
              baseQtyScaled: i.baseQtyScaled,
              unitMultiplierScaled: i.unitMultiplierScaled,
              unitCostPaisa: i.unitCostPaisa,
              discountPaisa: i.discountPaisa,
              taxRateBps: i.taxRateBps,
              taxPaisa: i.taxPaisa,
              lineTotalPaisa: i.lineTotalPaisa,
              returnedQtyScaled: i.returnedQtyScaled,
            ),
          )
          .toList(),
    );
  }

  Future<List<ExpenseEntity>> _hydrateExpenses({
    required AuthenticatedStaffSession session,
    required List<String> ids,
  }) async {
    if (ids.isEmpty) return const <ExpenseEntity>[];
    final rows =
        await (_db.select(_db.expenses)
              ..where((e) => e.id.isIn(ids))
              ..orderBy([(e) => OrderingTerm.desc(e.incurredAt)]))
            .get();
    final stores = {
      for (final s in await (_db.select(
        _db.stores,
      )..where((s) => s.businessId.equals(session.business.id))).get())
        s.id: s,
    };
    final cats = {
      for (final c in await ensureDefaultExpenseCategories(session.business.id))
        c.id: c.name,
    };
    final users = {
      for (final u in await (_db.select(
        _db.staffUsers,
      )..where((u) => u.businessId.equals(session.business.id))).get())
        u.id: u,
    };
    return rows
        .map(
          (e) => ExpenseEntity(
            id: e.id,
            businessId: e.businessId,
            storeId: e.storeId,
            storeName: stores[e.storeId]?.name ?? e.storeId,
            shiftId: e.shiftId,
            categoryId: e.categoryId,
            categoryName: cats[e.categoryId] ?? 'Expense',
            title: e.title,
            amountPaisa: e.amountPaisa,
            paymentMethod: PosPaymentMethod.fromCode(e.paymentMethod),
            paidFromCashDrawer: e.paidFromCashDrawer,
            receiptNote: e.receiptNote,
            recordedByUserId: e.recordedByUserId,
            recordedByName: users[e.recordedByUserId]?.fullName,
            isReversed: e.isReversed,
            reversedReason: e.reversedReason,
            incurredAtMs: e.incurredAt,
          ),
        )
        .toList();
  }

  SupplierEntity _mapSupplier(ProductSupplier row) {
    return SupplierEntity(
      id: row.id,
      businessId: row.businessId,
      name: row.name,
      contactPerson: row.contactPerson,
      phone: row.phone,
      address: row.address,
      taxId: row.taxId,
      currentPayablePaisa: row.currentPayablePaisa,
      createdAtMs: row.createdAt,
      updatedAtMs: row.updatedAt,
    );
  }

  SupplierLedgerEntryEntity _mapSupplierLedgerEntry(SupplierLedgerEntry row) {
    return SupplierLedgerEntryEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      supplierId: row.supplierId,
      entryType: SupplierLedgerEntryType.fromCode(row.entryType),
      amountPaisa: row.amountPaisa,
      balanceAfterPaisa: row.balanceAfterPaisa,
      referenceType: row.referenceType,
      referenceId: row.referenceId,
      paymentMethod: row.paymentMethod,
      notes: row.notes,
      paidFromCashDrawer: row.paidFromCashDrawer,
      shiftId: row.shiftId,
      actorUserId: row.actorUserId,
      createdAtMs: row.createdAt,
    );
  }
}
