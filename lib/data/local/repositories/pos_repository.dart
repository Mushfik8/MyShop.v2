import 'dart:async';
import 'dart:math' as math;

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

class PosRepository {
  PosRepository({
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

  /// Serializes transactional POS writes in strict FIFO order so concurrent
  /// checkouts/returns within the same isolate never interleave SQLite work.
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

  PosStockPolicyStatus evaluateStockPolicyStatus(
    AuthenticatedStaffSession session, {
    required bool isOnline,
  }) {
    return PosStockPolicyEvaluator.evaluate(session, isOnline: isOnline);
  }

  // ---------------------------------------------------------------------------
  // Customers & Due (Baki) Ledger
  // ---------------------------------------------------------------------------

  Future<List<CustomerEntity>> listCustomers({
    required AuthenticatedStaffSession session,
    String searchQuery = '',
    bool dueOnly = false,
  }) async {
    session.requirePermission(HishabPermission.customerViewCreate);
    final rows =
        await (_db.select(_db.customers)
              ..where(
                (c) =>
                    c.businessId.equals(session.business.id) &
                    c.deletedAt.isNull(),
              )
              ..orderBy([(c) => OrderingTerm.asc(c.name)]))
            .get();

    final query = searchQuery.trim().toLowerCase();
    return rows
        .where((c) {
          if (dueOnly && c.currentBalancePaisa <= 0) {
            return false;
          }
          if (query.isEmpty) {
            return true;
          }
          return c.name.toLowerCase().contains(query) ||
              (c.phone?.toLowerCase().contains(query) ?? false) ||
              (c.address?.toLowerCase().contains(query) ?? false);
        })
        .map(_mapCustomer)
        .toList();
  }

  Future<CustomerEntity> upsertCustomer({
    required AuthenticatedStaffSession session,
    String? existingId,
    required String name,
    String? phone,
    String? email,
    String? address,
    int creditLimitPaisa = 0,
    int openingDuePaisa = 0,
    String? notes,
  }) async {
    session.requirePermission(HishabPermission.customerViewCreate);
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw const ValidationDomainException('Customer name is required');
    }
    if (creditLimitPaisa < 0) {
      throw const ValidationDomainException('Credit limit cannot be negative');
    }
    if (openingDuePaisa < 0) {
      throw const ValidationDomainException('Opening due cannot be negative');
    }

    final cleanPhone = _trimToNull(phone);
    final cleanEmail = _trimToNull(email);
    final cleanAddress = _trimToNull(address);
    final cleanNotes = _trimToNull(notes);
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String customerId;
      await _db.transaction(() async {
        if (existingId != null) {
          final existing =
              await (_db.select(_db.customers)..where(
                    (c) =>
                        c.businessId.equals(session.business.id) &
                        c.id.equals(existingId) &
                        c.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          if (existing == null) {
            throw const ValidationDomainException('Customer not found');
          }
          customerId = existing.id;
          await (_db.update(
            _db.customers,
          )..where((c) => c.id.equals(customerId))).write(
            CustomersCompanion(
              name: Value(cleanName),
              phone: Value(cleanPhone),
              email: Value(cleanEmail),
              address: Value(cleanAddress),
              creditLimitPaisa: Value(creditLimitPaisa),
              notes: Value(cleanNotes),
              updatedAt: Value(nowMs),
            ),
          );
          await _ledgerWriter.appendAuditAndOutboxTx(
            businessId: session.business.id,
            storeId: session.activeStore.id,
            deviceId: session.device.id,
            actorUserId: session.staffUser.id,
            actionCode: 'CUSTOMER_UPDATED',
            entityType: 'customer',
            entityId: customerId,
            beforeMap: <String, Object?>{
              'name': existing.name,
              'credit_limit_paisa': existing.creditLimitPaisa,
            },
            afterMap: <String, Object?>{
              'name': cleanName,
              'phone': cleanPhone,
              'credit_limit_paisa': creditLimitPaisa,
            },
            outboxOpType: 'UPSERT_CUSTOMER',
            nowMs: nowMs,
          );
        } else {
          customerId = _nextId();
          await _db
              .into(_db.customers)
              .insert(
                CustomersCompanion.insert(
                  id: customerId,
                  businessId: session.business.id,
                  name: cleanName,
                  phone: Value(cleanPhone),
                  email: Value(cleanEmail),
                  address: Value(cleanAddress),
                  creditLimitPaisa: Value(creditLimitPaisa),
                  currentBalancePaisa: Value(openingDuePaisa),
                  notes: Value(cleanNotes),
                  createdAt: nowMs,
                  updatedAt: nowMs,
                ),
              );

          if (openingDuePaisa > 0) {
            await _db
                .into(_db.customerLedgerEntries)
                .insert(
                  CustomerLedgerEntriesCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: Value(session.activeStore.id),
                    customerId: customerId,
                    entryType: CustomerLedgerEntryType.openingDue.code,
                    amountPaisa: openingDuePaisa,
                    balanceAfterPaisa: openingDuePaisa,
                    referenceType: const Value('opening'),
                    notes: const Value('Opening due balance'),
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
            actionCode: 'CUSTOMER_CREATED',
            entityType: 'customer',
            entityId: customerId,
            afterMap: <String, Object?>{
              'id': customerId,
              'name': cleanName,
              'phone': cleanPhone,
              'credit_limit_paisa': creditLimitPaisa,
              'opening_due_paisa': openingDuePaisa,
            },
            outboxOpType: 'UPSERT_CUSTOMER',
            nowMs: nowMs,
          );
        }
      });

      final row = await (_db.select(
        _db.customers,
      )..where((c) => c.id.equals(customerId))).getSingle();
      return _mapCustomer(row);
    });
  }

  Future<CustomerLedgerEntryEntity> collectCustomerDue({
    required AuthenticatedStaffSession session,
    required String customerId,
    required int amountPaisa,
    PosPaymentMethod method = PosPaymentMethod.cash,
    String? notes,
    required String idempotencyKey,
  }) async {
    session.requirePermission(HishabPermission.customerDueCollect);
    if (!session.canAccessStore(session.activeStore.id)) {
      throw const PermissionDeniedException(
        HishabPermission.customerDueCollect,
        'Staff is not assigned to this store',
      );
    }
    if (amountPaisa <= 0) {
      throw const ValidationDomainException(
        'Due collection amount must be greater than zero',
      );
    }
    if (!method.isImmediateTender) {
      throw const ValidationDomainException(
        'Select a valid tender (Cash, bKash, Nagad, Rocket, Card, or Bank)',
      );
    }
    final cleanIdemp = _trimToNull(idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String entryId;
      await _db.transaction(() async {
        final existingIdemp =
            await (_db.select(_db.customerLedgerEntries)..where(
                  (e) =>
                      e.businessId.equals(session.business.id) &
                      e.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existingIdemp != null) {
          entryId = existingIdemp.id;
          return;
        }

        final cust =
            await (_db.select(_db.customers)..where(
                  (c) =>
                      c.businessId.equals(session.business.id) &
                      c.id.equals(customerId) &
                      c.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (cust == null) {
          throw const ValidationDomainException('Customer not found');
        }

        final newBalance = cust.currentBalancePaisa - amountPaisa;
        await (_db.update(
          _db.customers,
        )..where((c) => c.id.equals(customerId))).write(
          CustomersCompanion(
            currentBalancePaisa: Value(newBalance),
            updatedAt: Value(nowMs),
          ),
        );

        entryId = _nextId();
        await _db
            .into(_db.customerLedgerEntries)
            .insert(
              CustomerLedgerEntriesCompanion.insert(
                id: entryId,
                businessId: session.business.id,
                storeId: Value(session.activeStore.id),
                customerId: customerId,
                entryType: CustomerLedgerEntryType.duePayment.code,
                amountPaisa: -amountPaisa,
                balanceAfterPaisa: newBalance,
                referenceType: const Value('collection'),
                paymentMethod: Value(method.code),
                notes: Value(_trimToNull(notes)),
                actorUserId: session.staffUser.id,
                idempotencyKey: Value(cleanIdemp),
                createdAt: nowMs,
              ),
            );

        if (method == PosPaymentMethod.cash) {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: session.activeStore.id,
            deviceId: session.device.id,
          );
          if (openShift != null) {
            final newCashIn = openShift.cashInPaisa + amountPaisa;
            final newExpected =
                openShift.openingCashPaisa +
                openShift.cashSalesPaisa +
                newCashIn -
                openShift.cashRefundsPaisa -
                openShift.cashOutPaisa;
            await (_db.update(
              _db.cashShifts,
            )..where((s) => s.id.equals(openShift.id))).write(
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
                    businessId: session.business.id,
                    storeId: session.activeStore.id,
                    shiftId: openShift.id,
                    movementType: CashDrawerMovementType.payIn.code,
                    amountPaisa: amountPaisa,
                    reason: 'Customer due collection: ${cust.name}',
                    actorUserId: session.staffUser.id,
                    createdAt: nowMs,
                  ),
                );
          }
        }

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: session.activeStore.id,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'CUSTOMER_DUE_COLLECTED',
          entityType: 'customer_ledger',
          entityId: entryId,
          beforeMap: <String, Object?>{
            'customer_id': customerId,
            'balance_paisa': cust.currentBalancePaisa,
          },
          afterMap: <String, Object?>{
            'customer_id': customerId,
            'collected_paisa': amountPaisa,
            'payment_method': method.code,
            'balance_after_paisa': newBalance,
          },
          reason: _trimToNull(notes),
          outboxOpType: 'CUSTOMER_PAYMENT',
          outboxIdempotencyKey: cleanIdemp,
          nowMs: nowMs,
        );
      });

      final row = await (_db.select(
        _db.customerLedgerEntries,
      )..where((e) => e.id.equals(entryId))).getSingle();
      return _mapLedgerEntry(row);
    });
  }

  Future<List<CustomerLedgerEntryEntity>> listCustomerLedger({
    required AuthenticatedStaffSession session,
    required String customerId,
    int limit = 100,
  }) async {
    session.requirePermission(HishabPermission.customerViewCreate);
    final rows =
        await (_db.select(_db.customerLedgerEntries)
              ..where(
                (e) =>
                    e.businessId.equals(session.business.id) &
                    e.customerId.equals(customerId),
              )
              ..orderBy([(e) => OrderingTerm.desc(e.createdAt)])
              ..limit(limit))
            .get();
    return rows.map(_mapLedgerEntry).toList();
  }

  /// Records a manual debit (`deltaPaisa > 0`, increases customer due) or
  /// credit/write-off (`deltaPaisa < 0`, decreases customer due) with audit trail.
  Future<CustomerLedgerEntryEntity> adjustCustomerLedger({
    required AuthenticatedStaffSession session,
    required String customerId,
    required int deltaPaisa,
    required String reason,
    required String idempotencyKey,
  }) async {
    session.requirePermission(HishabPermission.customerLedgerAdjust);
    if (deltaPaisa == 0) {
      throw const ValidationDomainException('Adjustment amount cannot be zero');
    }
    final cleanReason = _trimToNull(reason);
    if (cleanReason == null) {
      throw const ValidationDomainException(
        'Reason is required for customer ledger adjustment',
      );
    }
    final cleanIdemp = _trimToNull(idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String entryId;
      await _db.transaction(() async {
        final existingIdemp =
            await (_db.select(_db.customerLedgerEntries)..where(
                  (e) =>
                      e.businessId.equals(session.business.id) &
                      e.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existingIdemp != null) {
          entryId = existingIdemp.id;
          return;
        }

        final cust =
            await (_db.select(_db.customers)..where(
                  (c) =>
                      c.businessId.equals(session.business.id) &
                      c.id.equals(customerId) &
                      c.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (cust == null) {
          throw const ValidationDomainException('Customer not found');
        }

        final newBalance = cust.currentBalancePaisa + deltaPaisa;
        await (_db.update(
          _db.customers,
        )..where((c) => c.id.equals(customerId))).write(
          CustomersCompanion(
            currentBalancePaisa: Value(newBalance),
            updatedAt: Value(nowMs),
          ),
        );

        entryId = _nextId();
        await _db
            .into(_db.customerLedgerEntries)
            .insert(
              CustomerLedgerEntriesCompanion.insert(
                id: entryId,
                businessId: session.business.id,
                storeId: Value(session.activeStore.id),
                customerId: customerId,
                entryType: CustomerLedgerEntryType.manualAdjustment.code,
                amountPaisa: deltaPaisa,
                balanceAfterPaisa: newBalance,
                referenceType: const Value('manual_adjustment'),
                notes: Value(cleanReason),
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
          actionCode: 'CUSTOMER_LEDGER_ADJUSTED',
          entityType: 'customer_ledger',
          entityId: entryId,
          beforeMap: <String, Object?>{
            'customer_id': customerId,
            'balance_paisa': cust.currentBalancePaisa,
          },
          afterMap: <String, Object?>{
            'customer_id': customerId,
            'delta_paisa': deltaPaisa,
            'balance_after_paisa': newBalance,
          },
          reason: cleanReason,
          outboxOpType: 'CUSTOMER_LEDGER_ADJUSTMENT',
          outboxIdempotencyKey: cleanIdemp,
          nowMs: nowMs,
        );
      });

      final row = await (_db.select(
        _db.customerLedgerEntries,
      )..where((e) => e.id.equals(entryId))).getSingle();
      return _mapLedgerEntry(row);
    });
  }

  // ---------------------------------------------------------------------------
  // Offline Stock Allocations (Allocated Offline Mode - REQ-INV-005)
  // ---------------------------------------------------------------------------

  Future<OfflineStockAllocationEntity> grantOfflineAllocation({
    required AuthenticatedStaffSession session,
    required String storeId,
    required String deviceId,
    required String variantId,
    String? batchId,
    required int allocatedQtyScaled,
    int? expiresAtMs,
  }) async {
    session.requirePermission(HishabPermission.inventoryOfflineAllocate);
    if (!session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.inventoryOfflineAllocate,
        'Staff is not assigned to this store',
      );
    }
    if (allocatedQtyScaled <= 0) {
      throw const ValidationDomainException(
        'Allocation quantity must be greater than zero',
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String allocId;
      await _db.transaction(() async {
        final batchKey = batchId ?? '';
        final bal =
            await (_db.select(_db.inventoryBalances)..where(
                  (b) =>
                      b.businessId.equals(session.business.id) &
                      b.storeId.equals(storeId) &
                      b.variantId.equals(variantId) &
                      b.batchKey.equals(batchKey),
                ))
                .getSingleOrNull();
        if (bal == null) {
          throw const PosStockPolicyException(
            code: StockPolicyViolationCode.insufficientStock,
            message: 'No inventory balance exists for this store variant',
          );
        }

        // Reclaim any prior active allocation for this device+variant before issuing new epoch
        final priorAllocs =
            await (_db.select(_db.offlineStockAllocations)..where(
                  (a) =>
                      a.businessId.equals(session.business.id) &
                      a.storeId.equals(storeId) &
                      a.deviceId.equals(deviceId) &
                      a.variantId.equals(variantId) &
                      a.batchKey.equals(batchKey) &
                      a.status.equals('active'),
                ))
                .get();
        var releasedQty = 0;
        for (final prior in priorAllocs) {
          releasedQty += (prior.allocatedQtyScaled - prior.consumedQtyScaled);
          await (_db.update(
            _db.offlineStockAllocations,
          )..where((a) => a.id.equals(prior.id))).write(
            OfflineStockAllocationsCompanion(
              status: const Value('reclaimed'),
              updatedAt: Value(nowMs),
            ),
          );
        }

        final existingAllocatedWithoutThisDevice =
            (bal.allocatedOfflineQtyScaled - releasedQty).clamp(
              0,
              bal.onHandQtyScaled,
            );
        final availableToAllocate =
            bal.onHandQtyScaled - existingAllocatedWithoutThisDevice;
        if (availableToAllocate < allocatedQtyScaled) {
          throw PosStockPolicyException(
            code: StockPolicyViolationCode.insufficientStock,
            availableScaled: availableToAllocate,
            requestedScaled: allocatedQtyScaled,
            message:
                'Only ${UnitConversionCalculator.formatScaledQty(availableToAllocate)} unallocated units available in store',
          );
        }

        final newAllocatedTotal =
            existingAllocatedWithoutThisDevice + allocatedQtyScaled;
        await (_db.update(
          _db.inventoryBalances,
        )..where((b) => b.id.equals(bal.id))).write(
          InventoryBalancesCompanion(
            allocatedOfflineQtyScaled: Value(newAllocatedTotal),
            version: Value(bal.version + 1),
            updatedAt: Value(nowMs),
          ),
        );

        allocId = _nextId();
        final epochId = _nextId();
        await _db
            .into(_db.offlineStockAllocations)
            .insert(
              OfflineStockAllocationsCompanion.insert(
                id: allocId,
                businessId: session.business.id,
                storeId: storeId,
                deviceId: deviceId,
                variantId: variantId,
                batchId: Value(batchId),
                batchKey: Value(batchKey),
                allocationEpochId: epochId,
                allocatedQtyScaled: allocatedQtyScaled,
                consumedQtyScaled: const Value(0),
                status: const Value('active'),
                grantedByUserId: session.staffUser.id,
                expiresAt: Value(expiresAtMs),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'OFFLINE_STOCK_ALLOCATED',
          entityType: 'offline_stock_allocation',
          entityId: allocId,
          afterMap: <String, Object?>{
            'target_device_id': deviceId,
            'variant_id': variantId,
            'batch_id': batchId,
            'allocation_epoch_id': epochId,
            'allocated_qty_scaled': allocatedQtyScaled,
          },
          outboxOpType: 'ALLOCATE_STOCK',
          nowMs: nowMs,
        );
      });

      final row = await (_db.select(
        _db.offlineStockAllocations,
      )..where((a) => a.id.equals(allocId))).getSingle();
      return _mapAllocation(row);
    });
  }

  Future<List<OfflineStockAllocationEntity>> listOfflineAllocations({
    required AuthenticatedStaffSession session,
    String? storeId,
    String? deviceId,
  }) async {
    if (!session.hasPermission(HishabPermission.inventoryViewStock) &&
        !session.hasPermission(HishabPermission.inventoryOfflineAllocate)) {
      throw const PermissionDeniedException(
        HishabPermission.inventoryViewStock,
      );
    }
    if (storeId != null && !session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.inventoryViewStock,
        'Staff does not have access to requested store',
      );
    }
    final rows =
        await (_db.select(_db.offlineStockAllocations)
              ..where((a) {
                var pred =
                    a.businessId.equals(session.business.id) &
                    a.status.equals('active');
                if (storeId != null) {
                  pred = pred & a.storeId.equals(storeId);
                }
                if (deviceId != null) {
                  pred = pred & a.deviceId.equals(deviceId);
                }
                return pred;
              })
              ..orderBy([(a) => OrderingTerm.desc(a.updatedAt)]))
            .get();
    return rows
        .where((a) => session.canAccessStore(a.storeId))
        .map(_mapAllocation)
        .toList();
  }

  // ---------------------------------------------------------------------------
  // Held / Parked Carts
  // ---------------------------------------------------------------------------

  Future<HeldCartEntity> holdCart({
    required AuthenticatedStaffSession session,
    required String label,
    required HeldCartPayload payload,
  }) async {
    session.requirePermission(HishabPermission.posSaleHoldResume);
    if (payload.lines.isEmpty) {
      throw const ValidationDomainException('Cannot park an empty cart');
    }
    final cleanLabel = _trimToNull(label) ?? 'Parked Cart';
    final pricing = PosPricingCalculator.compute(
      lines: payload.lines,
      cartDiscountKind: payload.cartDiscountKind,
      cartDiscountValue: payload.cartDiscountValue,
      taxInclusive: payload.taxInclusive,
    );
    final nowMs = _clockUtcMs();
    final id = _nextId();

    return _runSerialized(() async {
      await _db.transaction(() async {
        await _db
            .into(_db.heldCarts)
            .insert(
              HeldCartsCompanion.insert(
                id: id,
                businessId: session.business.id,
                storeId: session.activeStore.id,
                deviceId: session.device.id,
                cashierUserId: session.staffUser.id,
                customerId: Value(payload.customerId),
                label: cleanLabel,
                cartJson: payload.toJsonString(),
                itemCount: Value(payload.lines.length),
                totalPaisa: Value(pricing.grandTotalPaisa),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      });
      final row = await (_db.select(
        _db.heldCarts,
      )..where((h) => h.id.equals(id))).getSingle();
      return _mapHeldCart(row);
    });
  }

  Future<List<HeldCartEntity>> listHeldCarts({
    required AuthenticatedStaffSession session,
  }) async {
    session.requirePermission(HishabPermission.posSaleHoldResume);
    final rows =
        await (_db.select(_db.heldCarts)
              ..where(
                (h) =>
                    h.businessId.equals(session.business.id) &
                    h.storeId.equals(session.activeStore.id),
              )
              ..orderBy([(h) => OrderingTerm.desc(h.updatedAt)]))
            .get();
    return rows.map(_mapHeldCart).toList();
  }

  Future<void> deleteHeldCart({
    required AuthenticatedStaffSession session,
    required String heldCartId,
  }) async {
    session.requirePermission(HishabPermission.posSaleHoldResume);
    await _runSerialized(() async {
      final row =
          await (_db.select(_db.heldCarts)..where(
                (h) =>
                    h.businessId.equals(session.business.id) &
                    h.id.equals(heldCartId),
              ))
              .getSingleOrNull();
      if (row == null) return;
      if (!session.canAccessStore(row.storeId)) {
        throw const PermissionDeniedException(
          HishabPermission.posSaleHoldResume,
          'Staff cannot delete held carts belonging to another store',
        );
      }
      await (_db.delete(_db.heldCarts)..where((h) => h.id.equals(row.id))).go();
    });
  }

  // ---------------------------------------------------------------------------
  // Cash Shifts & Drawer Lifecycle (REQ-POS-008)
  // ---------------------------------------------------------------------------

  Future<CashShiftEntity?> getActiveOpenShift(
    AuthenticatedStaffSession session,
  ) async {
    final row = await _findOpenShiftTx(
      businessId: session.business.id,
      storeId: session.activeStore.id,
      deviceId: session.device.id,
    );
    if (row == null) return null;
    return _hydrateShift(row);
  }

  Future<CashShiftEntity> openCashShift({
    required AuthenticatedStaffSession session,
    required int openingCashPaisa,
    String? notes,
  }) async {
    session.requirePermission(HishabPermission.posShiftManage);
    if (openingCashPaisa < 0) {
      throw const ValidationDomainException('Opening float cannot be negative');
    }
    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String shiftId;
      await _db.transaction(() async {
        final existing = await _findOpenShiftTx(
          businessId: session.business.id,
          storeId: session.activeStore.id,
          deviceId: session.device.id,
        );
        if (existing != null) {
          throw const SaleStateException(
            'A cash shift is already open on this terminal',
          );
        }
        shiftId = _nextId();
        await _db
            .into(_db.cashShifts)
            .insert(
              CashShiftsCompanion.insert(
                id: shiftId,
                businessId: session.business.id,
                storeId: session.activeStore.id,
                deviceId: session.device.id,
                openedByUserId: session.staffUser.id,
                openingCashPaisa: Value(openingCashPaisa),
                expectedCashPaisa: Value(openingCashPaisa),
                status: Value(CashShiftStatus.open.code),
                notes: Value(_trimToNull(notes)),
                openedAt: nowMs,
              ),
            );
        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: session.activeStore.id,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'CASH_SHIFT_OPENED',
          entityType: 'cash_shift',
          entityId: shiftId,
          afterMap: <String, Object?>{
            'opening_cash_paisa': openingCashPaisa,
            'store_id': session.activeStore.id,
          },
          reason: _trimToNull(notes),
          outboxOpType: 'OPEN_SHIFT',
          nowMs: nowMs,
        );
      });
      final row = await (_db.select(
        _db.cashShifts,
      )..where((s) => s.id.equals(shiftId))).getSingle();
      return _hydrateShift(row);
    });
  }

  Future<CashShiftEntity> recordCashDrawerMovement({
    required AuthenticatedStaffSession session,
    required String shiftId,
    required CashDrawerMovementType type,
    required int amountPaisa,
    required String reason,
  }) async {
    session.requirePermission(HishabPermission.posShiftManage);
    if (amountPaisa <= 0) {
      throw const ValidationDomainException('Amount must be greater than zero');
    }
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw const ValidationDomainException(
        'A reason is required for cash drawer pay-in/pay-out',
      );
    }
    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      await _db.transaction(() async {
        final shift =
            await (_db.select(_db.cashShifts)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(shiftId) &
                      s.status.equals(CashShiftStatus.open.code),
                ))
                .getSingleOrNull();
        if (shift == null) {
          throw const SaleStateException('Open cash shift not found');
        }
        if (!session.canAccessStore(shift.storeId)) {
          throw const PermissionDeniedException(
            HishabPermission.posShiftManage,
            'Staff does not have access to this store shift',
          );
        }
        final moveId = _nextId();
        await _db
            .into(_db.cashDrawerMovements)
            .insert(
              CashDrawerMovementsCompanion.insert(
                id: moveId,
                businessId: session.business.id,
                storeId: shift.storeId,
                shiftId: shift.id,
                movementType: type.code,
                amountPaisa: amountPaisa,
                reason: cleanReason,
                actorUserId: session.staffUser.id,
                createdAt: nowMs,
              ),
            );
        final newCashIn = type == CashDrawerMovementType.payIn
            ? shift.cashInPaisa + amountPaisa
            : shift.cashInPaisa;
        final newCashOut = type == CashDrawerMovementType.payOut
            ? shift.cashOutPaisa + amountPaisa
            : shift.cashOutPaisa;
        final newExpected =
            shift.openingCashPaisa +
            shift.cashSalesPaisa +
            newCashIn -
            shift.cashRefundsPaisa -
            newCashOut;
        await (_db.update(
          _db.cashShifts,
        )..where((s) => s.id.equals(shift.id))).write(
          CashShiftsCompanion(
            cashInPaisa: Value(newCashIn),
            cashOutPaisa: Value(newCashOut),
            expectedCashPaisa: Value(newExpected),
          ),
        );
        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: shift.storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: type == CashDrawerMovementType.payIn
              ? 'CASH_DRAWER_IN'
              : 'CASH_DRAWER_OUT',
          entityType: 'cash_drawer_movement',
          entityId: moveId,
          afterMap: <String, Object?>{
            'shift_id': shift.id,
            'amount_paisa': amountPaisa,
            'expected_cash_paisa': newExpected,
          },
          reason: cleanReason,
          nowMs: nowMs,
        );
      });
      final updated = await (_db.select(
        _db.cashShifts,
      )..where((s) => s.id.equals(shiftId))).getSingle();
      return _hydrateShift(updated);
    });
  }

  Future<CashShiftEntity> closeCashShift({
    required AuthenticatedStaffSession session,
    required String shiftId,
    required int countedCashPaisa,
    String? notes,
  }) async {
    session.requirePermission(HishabPermission.posShiftManage);
    if (countedCashPaisa < 0) {
      throw const ValidationDomainException('Counted cash cannot be negative');
    }
    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      await _db.transaction(() async {
        final shift =
            await (_db.select(_db.cashShifts)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(shiftId) &
                      s.status.equals(CashShiftStatus.open.code),
                ))
                .getSingleOrNull();
        if (shift == null) {
          throw const SaleStateException('Open cash shift not found');
        }
        if (!session.canAccessStore(shift.storeId)) {
          throw const PermissionDeniedException(
            HishabPermission.posShiftManage,
            'Staff does not have access to this store shift',
          );
        }
        final variance = countedCashPaisa - shift.expectedCashPaisa;
        await (_db.update(
          _db.cashShifts,
        )..where((s) => s.id.equals(shift.id))).write(
          CashShiftsCompanion(
            closedByUserId: Value(session.staffUser.id),
            countedCashPaisa: Value(countedCashPaisa),
            variancePaisa: Value(variance),
            status: Value(CashShiftStatus.closed.code),
            notes: Value(_trimToNull(notes) ?? shift.notes),
            closedAt: Value(nowMs),
          ),
        );
        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: shift.storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'CASH_SHIFT_CLOSED',
          entityType: 'cash_shift',
          entityId: shift.id,
          afterMap: <String, Object?>{
            'expected_cash_paisa': shift.expectedCashPaisa,
            'counted_cash_paisa': countedCashPaisa,
            'variance_paisa': variance,
          },
          reason: _trimToNull(notes),
          outboxOpType: 'CLOSE_SHIFT',
          nowMs: nowMs,
        );
      });
      final closed = await (_db.select(
        _db.cashShifts,
      )..where((s) => s.id.equals(shiftId))).getSingle();
      return _hydrateShift(closed);
    });
  }

  Future<List<CashShiftEntity>> listCashShifts({
    required AuthenticatedStaffSession session,
    String? storeId,
    int limit = 30,
  }) async {
    final targetStoreId = storeId ?? session.activeStore.id;
    if (!session.canAccessStore(targetStoreId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user cannot view shifts for this store',
      );
    }
    final canViewAll = session.hasPermission(HishabPermission.posShiftViewAll);
    final rows =
        await (_db.select(_db.cashShifts)
              ..where((s) {
                var pred =
                    s.businessId.equals(session.business.id) &
                    s.storeId.equals(targetStoreId);
                if (!canViewAll) {
                  pred = pred & s.openedByUserId.equals(session.staffUser.id);
                }
                return pred;
              })
              ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
              ..limit(limit))
            .get();
    final out = <CashShiftEntity>[];
    for (final row in rows) {
      out.add(await _hydrateShift(row));
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Core POS Checkout (Atomic Stock Policy, Split Payment, Baki, Idempotency)
  // ---------------------------------------------------------------------------

  Future<SaleCheckoutResult> commitSale({
    required AuthenticatedStaffSession session,
    required SaleCheckoutInput input,
  }) async {
    session.requirePermission(HishabPermission.posSaleCreate);
    if (!session.canAccessStore(session.activeStore.id)) {
      throw const PermissionDeniedException(
        HishabPermission.posSaleCreate,
        'Staff is not assigned to this store',
      );
    }

    final cleanIdemp = _trimToNull(input.idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException(
        'Checkout idempotency key is required',
      );
    }
    if (input.lines.isEmpty) {
      throw const ValidationDomainException('Cart is empty');
    }

    for (final line in input.lines) {
      if (line.qtyScaled <= 0) {
        throw ValidationDomainException(
          'Quantity must be greater than zero for ${line.productName}',
        );
      }
      if (line.unitPricePaisa < 0) {
        throw ValidationDomainException(
          'Unit price cannot be negative for ${line.productName}',
        );
      }
    }

    for (final p in input.payments) {
      if (p.amountPaisa < 0) {
        throw ValidationDomainException(
          'Payment amount cannot be negative for ${p.method.displayName}',
        );
      }
    }

    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String saleId;
      var idempotentReplay = false;

      await _db.transaction(() async {
        // 1. Idempotency check (guards duplicate clicks/retries/concurrent doubles)
        final existingSale =
            await (_db.select(_db.sales)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existingSale != null) {
          saleId = existingSale.id;
          idempotentReplay = true;
          return;
        }

        final storeRow = await (_db.select(
          _db.stores,
        )..where((s) => s.id.equals(session.activeStore.id))).getSingle();
        final bizRow = await (_db.select(
          _db.businesses,
        )..where((b) => b.id.equals(session.business.id))).getSingle();
        final deployMode = DeploymentMode.fromCode(bizRow.deploymentMode);
        final offlineMode = OfflineStockMode.fromCode(
          storeRow.offlineStockMode,
        );

        // 2. Resolve authoritative catalog metadata & validate price overrides
        final normalizedLines = <CartLineDraft>[];
        final resolvedProductRows = <String, Product>{};
        final resolvedVariantRows = <String, ProductVariant>{};

        for (final line in input.lines) {
          if (line.isManualItem || line.variantId == null) {
            normalizedLines.add(line);
            continue;
          }

          final variant =
              await (_db.select(_db.productVariants)..where(
                    (v) =>
                        v.businessId.equals(session.business.id) &
                        v.id.equals(line.variantId!) &
                        v.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          if (variant == null || !variant.isActive) {
            throw ValidationDomainException(
              'Product variant "${line.productName}" is no longer available',
            );
          }

          final product =
              await (_db.select(_db.products)..where(
                    (p) =>
                        p.businessId.equals(session.business.id) &
                        p.id.equals(variant.productId) &
                        p.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          if (product == null || !product.isActive) {
            throw ValidationDomainException(
              'Product "${line.productName}" is inactive or archived',
            );
          }

          final assignments =
              await (_db.select(_db.productStoreAssignments)..where(
                    (a) =>
                        a.businessId.equals(session.business.id) &
                        a.productId.equals(product.id),
                  ))
                  .get();
          final storeAssign = assignments
              .where((a) => a.storeId == storeRow.id)
              .firstOrNull;
          if (assignments.isNotEmpty &&
              (storeAssign == null || !storeAssign.isAssigned)) {
            throw PosStockPolicyException(
              code: StockPolicyViolationCode.unassignedToStore,
              productName: product.name,
              message:
                  '"${product.name}" is not assigned for sale at ${storeRow.name}',
            );
          }

          final factor = await _resolveUnitMultiplierTx(
            businessId: session.business.id,
            productId: product.id,
            productBaseUnitId: product.baseUnitId,
            inputUnitId: line.unitId,
            fallbackMultiplier: line.unitMultiplierScaled,
          );
          final expectedUnitPrice =
              ((variant.sellingPricePaisa * factor) + (ScaledQty.scale ~/ 2)) ~/
              ScaledQty.scale;

          if (line.unitPricePaisa != expectedUnitPrice) {
            await _assertPermissionOrSupervisorTx(
              session: session,
              requiredPermission: HishabPermission.posPriceOverride,
              supervisorOverrideUserId: input.supervisorOverrideUserId,
              deniedMessage:
                  'Overriding selling price for "${product.name}" requires Supervisor approval',
            );
          }

          resolvedProductRows[product.id] = product;
          resolvedVariantRows[variant.id] = variant;
          normalizedLines.add(
            CartLineDraft(
              lineKey: line.lineKey,
              productId: product.id,
              variantId: variant.id,
              batchId: line.batchId,
              batchNumber: line.batchNumber,
              unitId: line.unitId ?? product.baseUnitId,
              unitSymbol: line.unitSymbol,
              unitMultiplierScaled: factor,
              productName: product.name,
              variantName: variant.variantName,
              sku: variant.sku,
              qtyScaled: line.qtyScaled,
              unitPricePaisa: line.unitPricePaisa,
              originalUnitPricePaisa: expectedUnitPrice,
              discountKind: line.discountKind,
              discountValue: line.discountValue,
              taxRateBps: line.taxRateBps,
              trackInventory: product.trackInventory,
              isManualItem: false,
            ),
          );
        }

        // 3. Pricing & Discount Ceiling Validation
        final pricing = PosPricingCalculator.compute(
          lines: normalizedLines,
          cartDiscountKind: input.cartDiscountKind,
          cartDiscountValue: input.cartDiscountValue,
          cartTaxRateBps: input.cartTaxRateBps,
          taxInclusive: input.taxInclusive,
          roundingPaisa: input.roundingPaisa,
        );

        final approvedDiscountUserId = input.supervisorOverrideUserId;
        if (pricing.totalDiscountPaisa > 0) {
          if (!session.hasPermission(HishabPermission.posDiscountApply) ||
              pricing.effectiveDiscountBps > session.role.maxDiscountBps) {
            if (approvedDiscountUserId == null ||
                approvedDiscountUserId.trim().isEmpty) {
              throw DiscountCapExceededException(
                'Discount ${(pricing.effectiveDiscountBps / 100.0).toStringAsFixed(1)}% exceeds role limit '
                '(${(session.role.maxDiscountBps / 100.0).toStringAsFixed(1)}%). Supervisor PIN override required.',
                requestedBps: pricing.effectiveDiscountBps,
                allowedBps: session.role.maxDiscountBps,
              );
            }
            final (_, supRole) = await _verifySupervisorRoleTx(
              businessId: session.business.id,
              supervisorUserId: approvedDiscountUserId,
              requiredPermission: HishabPermission.posDiscountApply,
            );
            if (pricing.effectiveDiscountBps > supRole.maxDiscountBps) {
              throw DiscountCapExceededException(
                'Discount ${(pricing.effectiveDiscountBps / 100.0).toStringAsFixed(1)}% exceeds supervisor maximum '
                '(${(supRole.maxDiscountBps / 100.0).toStringAsFixed(1)}%).',
                requestedBps: pricing.effectiveDiscountBps,
                allowedBps: supRole.maxDiscountBps,
              );
            }
          }
        }

        // 4. Payment Validation & Due Math
        final activePayments = input.payments
            .where((p) => p.amountPaisa > 0)
            .toList();
        var cashTendered = 0;
        var nonCashImmediate = 0;
        var explicitDueDeclared = 0;
        for (final p in activePayments) {
          if (p.method == PosPaymentMethod.cash) {
            cashTendered += p.amountPaisa;
          } else if (p.method == PosPaymentMethod.customerDue) {
            explicitDueDeclared += p.amountPaisa;
          } else {
            nonCashImmediate += p.amountPaisa;
          }
        }

        if (nonCashImmediate > pricing.grandTotalPaisa) {
          throw PaymentShortfallException(
            'Non-cash tender total cannot exceed invoice total (${(pricing.grandTotalPaisa / 100.0).toStringAsFixed(2)})',
            totalPaisa: pricing.grandTotalPaisa,
            tenderedImmediatePaisa: cashTendered + nonCashImmediate,
            shortfallPaisa: 0,
          );
        }

        final remainingAfterNonCash =
            pricing.grandTotalPaisa - nonCashImmediate;
        final cashApplied = cashTendered >= remainingAfterNonCash
            ? remainingAfterNonCash
            : cashTendered;
        final changeGiven = cashTendered > remainingAfterNonCash
            ? (cashTendered - remainingAfterNonCash)
            : 0;
        final immediatePaidPaisa = nonCashImmediate + cashApplied;
        final computedDuePaisa = pricing.grandTotalPaisa - immediatePaidPaisa;

        if (computedDuePaisa > 0 &&
            !input.allowPartialDue &&
            explicitDueDeclared != computedDuePaisa) {
          throw PaymentShortfallException(
            'Payment shortfall of ${(computedDuePaisa / 100.0).toStringAsFixed(2)}. Collect remaining amount or record Customer Due (Baki).',
            totalPaisa: pricing.grandTotalPaisa,
            tenderedImmediatePaisa: cashTendered + nonCashImmediate,
            shortfallPaisa: computedDuePaisa,
          );
        }

        // Customer validation (required whenever duePaisa > 0)
        Customer? customerRow;
        if (input.customerId != null && input.customerId!.trim().isNotEmpty) {
          customerRow =
              await (_db.select(_db.customers)..where(
                    (c) =>
                        c.businessId.equals(session.business.id) &
                        c.id.equals(input.customerId!) &
                        c.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          if (customerRow == null) {
            throw const ValidationDomainException(
              'Selected customer was not found',
            );
          }
        }
        if (computedDuePaisa > 0 && customerRow == null) {
          throw const ValidationDomainException(
            'Select a customer before creating a partial payment or Due (Baki) sale',
          );
        }
        if (computedDuePaisa > 0 &&
            customerRow != null &&
            customerRow.creditLimitPaisa > 0) {
          final projected = customerRow.currentBalancePaisa + computedDuePaisa;
          if (projected > customerRow.creditLimitPaisa) {
            if (input.supervisorOverrideUserId == null ||
                input.supervisorOverrideUserId!.trim().isEmpty) {
              throw CreditLimitExceededException(
                'Customer "${customerRow.name}" credit limit exceeded '
                '(Projected: ${(projected / 100.0).toStringAsFixed(2)} > Limit: ${(customerRow.creditLimitPaisa / 100.0).toStringAsFixed(2)})',
                customerId: customerRow.id,
                creditLimitPaisa: customerRow.creditLimitPaisa,
                projectedBalancePaisa: projected,
              );
            }
            await _verifySupervisorRoleTx(
              businessId: session.business.id,
              supervisorUserId: input.supervisorOverrideUserId!,
              requiredPermission: HishabPermission.customerLedgerAdjust,
            );
          }
        }

        // 5. Stock Policy Resolution & Atomic Deduction
        final hasTrackedItems = normalizedLines.any(
          (l) => !l.isManualItem && l.trackInventory && l.variantId != null,
        );

        late SaleStockModeUsed stockModeUsed;
        late SaleSyncState syncState;
        String? saleAllocationEpochId;

        if (deployMode == DeploymentMode.localOnly) {
          stockModeUsed = SaleStockModeUsed.localOnly;
          syncState = SaleSyncState.localOnly;
        } else if (input.isOnline) {
          stockModeUsed = SaleStockModeUsed.onlineAtomic;
          syncState = SaleSyncState.pendingSync;
        } else if (offlineMode == OfflineStockMode.strict) {
          if (hasTrackedItems) {
            throw const PosStockPolicyException(
              code: StockPolicyViolationCode.strictOfflineBlocked,
              canParkCart: true,
              message: 'Strict Stock Mode blocks finalizing inventory-tracked sales while offline. Park cart or reconnect to sync stock.',
            );
          }
          stockModeUsed = SaleStockModeUsed.onlineAtomic;
          syncState = SaleSyncState.pendingSync;
        } else {
          stockModeUsed = SaleStockModeUsed.allocatedOffline;
          syncState = SaleSyncState.pendingSync;
        }

        saleId = _nextId();
        final openShift = await _findOpenShiftTx(
          businessId: session.business.id,
          storeId: storeRow.id,
          deviceId: session.device.id,
        );
        final invoiceNumber = await _generateNextInvoiceNumberTx(
          businessId: session.business.id,
          storeCode: storeRow.code,
          deviceId: session.device.id,
          nowMs: nowMs,
        );

        var cogsTotalPaisa = 0;
        final itemRecordsToInsert = <SaleItemsCompanion>[];
        final outboxSaleItems = <Map<String, Object?>>[];
        final expectedVersionsMap = <String, int>{};

        for (var idx = 0; idx < normalizedLines.length; idx++) {
          final line = normalizedLines[idx];
          String? chosenBatchId = line.batchId;
          var lineUnitCostPaisa = 0;
          String? lineAllocEpochId;

          if (!line.isManualItem && line.variantId != null) {
            final variant = resolvedVariantRows[line.variantId!]!;
            final product = resolvedProductRows[line.productId!]!;
            final baseQtyNeeded = line.baseQtyScaled;

            if (line.trackInventory) {
              final preBals =
                  await (_db.select(_db.inventoryBalances)..where(
                        (b) =>
                            b.businessId.equals(session.business.id) &
                            b.storeId.equals(storeRow.id) &
                            b.variantId.equals(variant.id),
                      ))
                      .get();
              for (final b in preBals) {
                expectedVersionsMap['${storeRow.id}|${variant.id}|${b.batchKey}'] ??=
                    b.version;
              }

              if (stockModeUsed == SaleStockModeUsed.allocatedOffline) {
                final (
                  batchUsed,
                  costPaisa,
                  epochUsed,
                ) = await _deductAllocatedOfflineStockTx(
                  session: session,
                  storeId: storeRow.id,
                  product: product,
                  variant: variant,
                  preferredBatchId: line.batchId,
                  baseQtyNeeded: baseQtyNeeded,
                  unitId: line.unitId,
                  inputQtyScaled: line.qtyScaled,
                  saleId: saleId,
                  idempotencyPrefix: '$cleanIdemp:i$idx',
                  nowMs: nowMs,
                );
                chosenBatchId ??= batchUsed;
                lineUnitCostPaisa = costPaisa;
                lineAllocEpochId = epochUsed;
                saleAllocationEpochId ??= epochUsed;
              } else {
                final (batchUsed, costPaisa) = await _deductStoreStockTx(
                  session: session,
                  storeId: storeRow.id,
                  product: product,
                  variant: variant,
                  preferredBatchId: line.batchId,
                  baseQtyNeeded: baseQtyNeeded,
                  unitId: line.unitId,
                  inputQtyScaled: line.qtyScaled,
                  respectOfflineAllocReserve:
                      deployMode == DeploymentMode.cloudSynced ||
                      stockModeUsed == SaleStockModeUsed.onlineAtomic,
                  saleId: saleId,
                  idempotencyPrefix: '$cleanIdemp:i$idx',
                  nowMs: nowMs,
                );
                chosenBatchId ??= batchUsed;
                lineUnitCostPaisa = costPaisa;
              }

              cogsTotalPaisa += DecimalMoneyMath.lineValuePaisa(
                qtyScaled: baseQtyNeeded,
                unitAmountPaisa: lineUnitCostPaisa,
              );
            } else {
              lineUnitCostPaisa = variant.purchasePricePaisa;
            }
          }

          final saleItemId = _nextId();
          itemRecordsToInsert.add(
            SaleItemsCompanion.insert(
              id: saleItemId,
              businessId: session.business.id,
              saleId: saleId,
              productId: Value(line.productId),
              variantId: Value(line.variantId),
              batchId: Value(chosenBatchId),
              unitId: Value(line.unitId),
              unitSymbolSnapshot: Value(line.unitSymbol),
              isManualItem: Value(line.isManualItem),
              skuSnapshot: Value(line.sku),
              productNameSnapshot: line.productName,
              variantNameSnapshot: Value(line.variantName),
              qtyScaled: line.qtyScaled,
              baseQtyScaled: line.baseQtyScaled,
              unitMultiplierScaled: Value(line.unitMultiplierScaled),
              unitPricePaisa: line.unitPricePaisa,
              originalUnitPricePaisa: line.originalUnitPricePaisa,
              unitCostPaisa: Value(lineUnitCostPaisa),
              discountPaisa: Value(pricing.lineDiscountsPaisa[idx]),
              taxRateBps: Value(
                line.taxRateBps > 0 ? line.taxRateBps : input.cartTaxRateBps,
              ),
              taxPaisa: Value(pricing.lineTaxesPaisa[idx]),
              lineTotalPaisa: pricing.lineTotalsPaisa[idx],
              returnedQtyScaled: const Value(0),
            ),
          );
          outboxSaleItems.add(<String, Object?>{
            'sale_item_id': saleItemId,
            'product_id': line.productId,
            'variant_id': line.variantId,
            'batch_id': chosenBatchId,
            'batch_key': chosenBatchId ?? '',
            'unit_id': line.unitId,
            'unit_symbol': line.unitSymbol,
            'is_manual_item': line.isManualItem,
            'track_inventory': line.trackInventory,
            'sku': line.sku,
            'product_name': line.productName,
            'variant_name': line.variantName,
            'qty_scaled': line.qtyScaled,
            'base_qty_scaled': line.baseQtyScaled,
            'unit_multiplier_scaled': line.unitMultiplierScaled,
            'unit_price_paisa': line.unitPricePaisa,
            'original_unit_price_paisa': line.originalUnitPricePaisa,
            'unit_cost_paisa': lineUnitCostPaisa,
            'discount_paisa': pricing.lineDiscountsPaisa[idx],
            'tax_rate_bps': line.taxRateBps > 0
                ? line.taxRateBps
                : input.cartTaxRateBps,
            'tax_paisa': pricing.lineTaxesPaisa[idx],
            'line_total_paisa': pricing.lineTotalsPaisa[idx],
            'allocation_epoch_id': lineAllocEpochId,
          });
        }

        // 6. Persist Sale, SaleItems, SalePayments, Customer Ledger, Shift, Audit & Outbox
        await _db
            .into(_db.sales)
            .insert(
              SalesCompanion.insert(
                id: saleId,
                businessId: session.business.id,
                storeId: storeRow.id,
                deviceId: session.device.id,
                shiftId: Value(openShift?.id),
                cashierUserId: session.staffUser.id,
                discountApprovedByUserId: Value(approvedDiscountUserId),
                customerId: Value(customerRow?.id),
                customerNameSnapshot: Value(customerRow?.name),
                invoiceNumber: invoiceNumber,
                status: Value(SaleStatus.completed.code),
                stockModeUsed: stockModeUsed.code,
                syncState: Value(syncState.code),
                allocationEpochId: Value(saleAllocationEpochId),
                subtotalPaisa: pricing.grossSubtotalPaisa,
                discountPaisa: Value(pricing.totalDiscountPaisa),
                taxPaisa: Value(pricing.taxTotalPaisa),
                taxInclusive: Value(input.taxInclusive),
                roundingPaisa: Value(pricing.roundingPaisa),
                totalPaisa: pricing.grandTotalPaisa,
                paidPaisa: immediatePaidPaisa,
                duePaisa: Value(computedDuePaisa),
                changeGivenPaisa: Value(changeGiven),
                cogsTotalPaisa: Value(cogsTotalPaisa),
                notes: Value(_trimToNull(input.notes)),
                idempotencyKey: cleanIdemp,
                soldAt: nowMs,
              ),
            );

        for (final itemComp in itemRecordsToInsert) {
          await _db.into(_db.saleItems).insert(itemComp);
        }

        // Record net payment slices cleanly (plus tendered amount for Cash change)
        var remainingCashToApply = cashApplied;
        for (final p in activePayments) {
          if (p.method == PosPaymentMethod.customerDue) {
            continue;
          }
          final isCash = p.method == PosPaymentMethod.cash;
          final appliedAmount = isCash
              ? math.min(p.amountPaisa, remainingCashToApply)
              : p.amountPaisa;
          if (isCash) {
            remainingCashToApply -= appliedAmount;
          }
          await _db
              .into(_db.salePayments)
              .insert(
                SalePaymentsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  saleId: saleId,
                  paymentMethod: p.method.code,
                  amountPaisa: appliedAmount,
                  tenderedPaisa: p.amountPaisa,
                  transactionRef: Value(_trimToNull(p.transactionRef)),
                  receivedAt: nowMs,
                ),
              );
        }
        if (computedDuePaisa > 0) {
          await _db
              .into(_db.salePayments)
              .insert(
                SalePaymentsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  saleId: saleId,
                  paymentMethod: PosPaymentMethod.customerDue.code,
                  amountPaisa: computedDuePaisa,
                  tenderedPaisa: computedDuePaisa,
                  receivedAt: nowMs,
                ),
              );

          final newCustBal =
              customerRow!.currentBalancePaisa + computedDuePaisa;
          await (_db.update(
            _db.customers,
          )..where((c) => c.id.equals(customerRow!.id))).write(
            CustomersCompanion(
              currentBalancePaisa: Value(newCustBal),
              updatedAt: Value(nowMs),
            ),
          );
          await _db
              .into(_db.customerLedgerEntries)
              .insert(
                CustomerLedgerEntriesCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  storeId: Value(storeRow.id),
                  customerId: customerRow.id,
                  entryType: CustomerLedgerEntryType.creditSale.code,
                  amountPaisa: computedDuePaisa,
                  balanceAfterPaisa: newCustBal,
                  referenceType: const Value('sale'),
                  referenceId: Value(saleId),
                  paymentMethod: Value(PosPaymentMethod.customerDue.code),
                  notes: Value('Invoice $invoiceNumber'),
                  actorUserId: session.staffUser.id,
                  approvedByUserId: Value(approvedDiscountUserId),
                  idempotencyKey: Value('$cleanIdemp:due'),
                  createdAt: nowMs,
                ),
              );
        }

        if (openShift != null && cashApplied > 0) {
          final newCashSales = openShift.cashSalesPaisa + cashApplied;
          final newExpected =
              openShift.openingCashPaisa +
              newCashSales +
              openShift.cashInPaisa -
              openShift.cashRefundsPaisa -
              openShift.cashOutPaisa;
          await (_db.update(
            _db.cashShifts,
          )..where((s) => s.id.equals(openShift.id))).write(
            CashShiftsCompanion(
              cashSalesPaisa: Value(newCashSales),
              expectedCashPaisa: Value(newExpected),
            ),
          );
        }

        if (input.heldCartIdToDelete != null) {
          await (_db.delete(_db.heldCarts)..where(
                (h) =>
                    h.businessId.equals(session.business.id) &
                    h.id.equals(input.heldCartIdToDelete!),
              ))
              .go();
        }

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: storeRow.id,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'SALE_COMPLETED',
          entityType: 'sale',
          entityId: saleId,
          afterMap: <String, Object?>{
            'sale_id': saleId,
            'invoice_number': invoiceNumber,
            'store_id': storeRow.id,
            'customer_id': customerRow?.id,
            'total_paisa': pricing.grandTotalPaisa,
            'paid_paisa': immediatePaidPaisa,
            'due_paisa': computedDuePaisa,
            'stock_mode_used': stockModeUsed.code,
            'allocation_epoch_id': saleAllocationEpochId,
            'approved_by_user_id': approvedDiscountUserId,
          },
          reason: _trimToNull(input.supervisorOverrideReason),
          outboxOpType: 'COMMIT_SALE',
          outboxIdempotencyKey: '$cleanIdemp:sale',
          expectedVersionsMap: expectedVersionsMap,
          outboxPayloadMap: <String, Object?>{
            'sale_id': saleId,
            'invoice_number': invoiceNumber,
            'store_id': storeRow.id,
            'device_id': session.device.id,
            'cashier_user_id': session.staffUser.id,
            'customer_id': customerRow?.id,
            'customer_name_snapshot': customerRow?.name,
            'subtotal_paisa': pricing.grossSubtotalPaisa,
            'discount_paisa': pricing.totalDiscountPaisa,
            'tax_paisa': pricing.taxTotalPaisa,
            'tax_inclusive': input.taxInclusive,
            'rounding_paisa': pricing.roundingPaisa,
            'total_paisa': pricing.grandTotalPaisa,
            'paid_paisa': immediatePaidPaisa,
            'due_paisa': computedDuePaisa,
            'change_given_paisa': changeGiven,
            'cogs_total_paisa': cogsTotalPaisa,
            'stock_mode_used': stockModeUsed.code,
            'allocation_epoch_id': saleAllocationEpochId,
            'approved_by_user_id': approvedDiscountUserId,
            'sold_at_ms': nowMs,
            'idempotency_key': cleanIdemp,
            'items': outboxSaleItems,
            'payments': [
              for (final p in activePayments)
                <String, Object?>{
                  'method': p.method.code,
                  'amount_paisa': p.amountPaisa,
                  'transaction_ref': _trimToNull(p.transactionRef),
                },
            ],
          },
          nowMs: nowMs,
        );
      });

      final sale = await getSaleById(session: session, saleId: saleId);
      if (sale == null) {
        throw StateError('Persisted sale $saleId could not be reloaded');
      }
      return SaleCheckoutResult(
        sale: sale,
        wasIdempotentReplay: idempotentReplay,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Sale Void & Partial/Full Returns (Compensating Audit & Ledger Records)
  // ---------------------------------------------------------------------------

  Future<SaleReturnRecord> voidSale({
    required AuthenticatedStaffSession session,
    required SaleVoidInput input,
  }) async {
    final cleanReason = input.reason.trim();
    if (cleanReason.isEmpty) {
      throw const ValidationDomainException('Void reason is required');
    }
    final cleanIdemp = _trimToNull(input.idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String returnId;
      await _db.transaction(() async {
        final existingIdemp =
            await (_db.select(_db.saleReturns)..where(
                  (r) =>
                      r.businessId.equals(session.business.id) &
                      r.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existingIdemp != null) {
          returnId = existingIdemp.id;
          return;
        }

        final approverId = await _assertPermissionOrSupervisorTx(
          session: session,
          requiredPermission: HishabPermission.posSaleReturnVoid,
          supervisorOverrideUserId: input.supervisorOverrideUserId,
          deniedMessage: 'Manager PIN override is required to void a sale',
        );

        final sale =
            await (_db.select(_db.sales)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(input.saleId),
                ))
                .getSingleOrNull();
        if (sale == null) {
          throw const SaleStateException('Sale not found');
        }
        if (!session.canAccessStore(sale.storeId)) {
          throw const PermissionDeniedException(
            HishabPermission.posSaleReturnVoid,
            'Staff cannot void sales from an unassigned store',
          );
        }
        if (sale.status == SaleStatus.voided.code) {
          throw const SaleStateException('Sale is already voided');
        }

        final saleItems = await (_db.select(
          _db.saleItems,
        )..where((i) => i.saleId.equals(sale.id))).get();
        if (saleItems.any((i) => i.returnedQtyScaled > 0)) {
          throw const SaleStateException(
            'Cannot void a sale with prior partial returns; process return of remaining items instead',
          );
        }

        returnId = _nextId();
        final returnNumber = await _generateNextReturnNumberTx(
          businessId: session.business.id,
          storeId: sale.storeId,
          deviceId: session.device.id,
          nowMs: nowMs,
        );

        await _db
            .into(_db.saleReturns)
            .insert(
              SaleReturnsCompanion.insert(
                id: returnId,
                businessId: session.business.id,
                storeId: sale.storeId,
                deviceId: session.device.id,
                saleId: sale.id,
                shiftId: Value(sale.shiftId),
                returnNumber: returnNumber,
                returnType: SaleReturnType.voidSale.code,
                subtotalRefundPaisa: sale.taxInclusive
                    ? (sale.subtotalPaisa - sale.discountPaisa - sale.taxPaisa)
                    : (sale.subtotalPaisa - sale.discountPaisa),
                taxRefundPaisa: sale.taxPaisa,
                totalRefundPaisa: sale.paidPaisa,
                refundMethod: sale.paidPaisa > 0 ? input.refundMethod : 'none',
                reason: cleanReason,
                cashierUserId: session.staffUser.id,
                approvedByUserId: Value(approverId ?? session.staffUser.id),
                idempotencyKey: cleanIdemp,
                createdAt: nowMs,
              ),
            );

        for (var idx = 0; idx < saleItems.length; idx++) {
          final item = saleItems[idx];
          await _db
              .into(_db.saleReturnItems)
              .insert(
                SaleReturnItemsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  saleReturnId: returnId,
                  saleItemId: item.id,
                  variantId: Value(item.variantId),
                  batchId: Value(item.batchId),
                  qtyScaled: item.qtyScaled,
                  baseQtyScaled: item.baseQtyScaled,
                  restockCondition: Value(
                    item.isManualItem
                        ? ReturnRestockCondition.noInventory.code
                        : ReturnRestockCondition.restock.code,
                  ),
                  refundAmountPaisa: item.lineTotalPaisa,
                ),
              );

          await (_db.update(
            _db.saleItems,
          )..where((i) => i.id.equals(item.id))).write(
            SaleItemsCompanion(returnedQtyScaled: Value(item.qtyScaled)),
          );

          if (!item.isManualItem &&
              item.variantId != null &&
              item.baseQtyScaled > 0) {
            final prod = item.productId != null
                ? await (_db.select(_db.products)
                        ..where((p) => p.id.equals(item.productId!)))
                      .getSingleOrNull()
                : null;
            if (prod == null || prod.trackInventory) {
              await _restockInventoryTx(
                session: session,
                storeId: sale.storeId,
                variantId: item.variantId!,
                batchId: item.batchId,
                baseQtyToRestore: item.baseQtyScaled,
                unitId: item.unitId,
                inputQtyScaled: item.qtyScaled,
                unitCostPaisa: item.unitCostPaisa,
                movementType: StockMovementType.saleVoidIn,
                referenceType: 'sale_void',
                referenceId: returnId,
                reasonNote: 'Void ${sale.invoiceNumber}: $cleanReason',
                restoreAllocationEpochId:
                    sale.stockModeUsed ==
                        SaleStockModeUsed.allocatedOffline.code
                    ? sale.allocationEpochId
                    : null,
                idempotencyKey: '$cleanIdemp:v$idx',
                nowMs: nowMs,
              );
            }
          }
        }

        if (sale.duePaisa > 0 && sale.customerId != null) {
          final cust = await (_db.select(
            _db.customers,
          )..where((c) => c.id.equals(sale.customerId!))).getSingleOrNull();
          if (cust != null) {
            final newBal = cust.currentBalancePaisa - sale.duePaisa;
            await (_db.update(
              _db.customers,
            )..where((c) => c.id.equals(cust.id))).write(
              CustomersCompanion(
                currentBalancePaisa: Value(newBal),
                updatedAt: Value(nowMs),
              ),
            );
            await _db
                .into(_db.customerLedgerEntries)
                .insert(
                  CustomerLedgerEntriesCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: Value(sale.storeId),
                    customerId: cust.id,
                    entryType: CustomerLedgerEntryType.saleReturnCredit.code,
                    amountPaisa: -sale.duePaisa,
                    balanceAfterPaisa: newBal,
                    referenceType: const Value('sale_void'),
                    referenceId: Value(returnId),
                    paymentMethod: Value(PosPaymentMethod.customerDue.code),
                    notes: Value('Void ${sale.invoiceNumber}: $cleanReason'),
                    actorUserId: session.staffUser.id,
                    approvedByUserId: Value(approverId ?? session.staffUser.id),
                    idempotencyKey: Value('$cleanIdemp:due'),
                    createdAt: nowMs,
                  ),
                );
          }
        }

        if (sale.paidPaisa > 0 && input.refundMethod == 'cash') {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: sale.storeId,
            deviceId: session.device.id,
          );
          if (openShift != null) {
            final newRefunds = openShift.cashRefundsPaisa + sale.paidPaisa;
            final newExpected =
                openShift.openingCashPaisa +
                openShift.cashSalesPaisa +
                openShift.cashInPaisa -
                newRefunds -
                openShift.cashOutPaisa;
            await (_db.update(
              _db.cashShifts,
            )..where((s) => s.id.equals(openShift.id))).write(
              CashShiftsCompanion(
                cashRefundsPaisa: Value(newRefunds),
                expectedCashPaisa: Value(newExpected),
              ),
            );
          }
        }

        await (_db.update(_db.sales)..where((s) => s.id.equals(sale.id))).write(
          SalesCompanion(status: Value(SaleStatus.voided.code)),
        );

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: sale.storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'SALE_VOIDED',
          entityType: 'sale_return',
          entityId: returnId,
          beforeMap: <String, Object?>{
            'sale_id': sale.id,
            'invoice_number': sale.invoiceNumber,
            'previous_status': sale.status,
            'total_paisa': sale.totalPaisa,
          },
          afterMap: <String, Object?>{
            'return_id': returnId,
            'return_number': returnNumber,
            'refund_paisa': sale.paidPaisa,
            'due_reversed_paisa': sale.duePaisa,
            'approved_by_user_id': approverId ?? session.staffUser.id,
          },
          reason: cleanReason,
          outboxOpType: 'VOID_SALE',
          outboxIdempotencyKey: '$cleanIdemp:void',
          outboxPayloadMap: <String, Object?>{
            'sale_id': sale.id,
            'store_id': sale.storeId,
            'return_id': returnId,
            'return_number': returnNumber,
            'customer_id': sale.customerId,
            'refund_paisa': sale.paidPaisa,
            'due_reversed_paisa': sale.duePaisa,
            'refund_method': sale.paidPaisa > 0 ? input.refundMethod : 'none',
            'stock_mode_used': sale.stockModeUsed,
            'allocation_epoch_id': sale.allocationEpochId,
            'reason': cleanReason,
            'items': [
              for (final item in saleItems)
                <String, Object?>{
                  'sale_item_id': item.id,
                  'variant_id': item.variantId,
                  'batch_id': item.batchId,
                  'batch_key': item.batchId ?? '',
                  'base_qty_scaled': item.baseQtyScaled,
                  'unit_cost_paisa': item.unitCostPaisa,
                  'is_manual_item': item.isManualItem,
                },
            ],
          },
          nowMs: nowMs,
        );
      });

      return _hydrateSingleReturn(returnId);
    });
  }

  Future<SaleReturnRecord> processSaleReturn({
    required AuthenticatedStaffSession session,
    required SaleReturnInput input,
  }) async {
    final cleanReason = input.reason.trim();
    if (cleanReason.isEmpty) {
      throw const ValidationDomainException('Return reason is required');
    }
    final cleanIdemp = _trimToNull(input.idempotencyKey);
    if (cleanIdemp == null) {
      throw const ValidationDomainException('Idempotency key is required');
    }
    if (input.items.isEmpty) {
      throw const ValidationDomainException(
        'Select at least one line item to return',
      );
    }
    final nowMs = _clockUtcMs();

    return _runSerialized(() async {
      late String returnId;
      await _db.transaction(() async {
        final existingIdemp =
            await (_db.select(_db.saleReturns)..where(
                  (r) =>
                      r.businessId.equals(session.business.id) &
                      r.idempotencyKey.equals(cleanIdemp),
                ))
                .getSingleOrNull();
        if (existingIdemp != null) {
          returnId = existingIdemp.id;
          return;
        }

        final approverId = await _assertPermissionOrSupervisorTx(
          session: session,
          requiredPermission: HishabPermission.posSaleReturnVoid,
          supervisorOverrideUserId: input.supervisorOverrideUserId,
          deniedMessage:
              'Manager PIN override is required to process a sale return',
        );

        final sale =
            await (_db.select(_db.sales)..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.id.equals(input.saleId),
                ))
                .getSingleOrNull();
        if (sale == null) {
          throw const SaleStateException('Sale not found');
        }
        if (!session.canAccessStore(sale.storeId)) {
          throw const PermissionDeniedException(
            HishabPermission.posSaleReturnVoid,
            'Staff cannot return sales from an unassigned store',
          );
        }
        if (sale.status == SaleStatus.voided.code) {
          throw const SaleStateException('Cannot return a voided sale');
        }

        final saleItems = await (_db.select(
          _db.saleItems,
        )..where((i) => i.saleId.equals(sale.id))).get();
        final byId = <String, SaleItem>{for (final i in saleItems) i.id: i};

        var totalRefundPaisa = 0;
        var totalTaxRefundPaisa = 0;
        final returnItemComps = <SaleReturnItemsCompanion>[];

        for (var idx = 0; idx < input.items.length; idx++) {
          final reqLine = input.items[idx];
          if (reqLine.qtyScaled <= 0) {
            throw const ValidationDomainException(
              'Return quantity must be greater than zero',
            );
          }
          final item = byId[reqLine.saleItemId];
          if (item == null) {
            throw const SaleStateException('Sale item does not belong to sale');
          }
          final returnable = item.qtyScaled - item.returnedQtyScaled;
          if (reqLine.qtyScaled > returnable) {
            throw SaleStateException(
              'Return qty exceeds remaining returnable qty for "${item.productNameSnapshot}"',
            );
          }

          final baseReturnScaled = UnitConversionCalculator.convertToBaseScaled(
            inputQtyScaled: reqLine.qtyScaled,
            factorToBaseScaled: item.unitMultiplierScaled,
          );
          final lineRefund =
              ((item.lineTotalPaisa * reqLine.qtyScaled) / item.qtyScaled)
                  .round();
          final lineTaxRefund =
              ((item.taxPaisa * reqLine.qtyScaled) / item.qtyScaled).round();
          totalRefundPaisa += lineRefund;
          totalTaxRefundPaisa += lineTaxRefund;

          await (_db.update(
            _db.saleItems,
          )..where((i) => i.id.equals(item.id))).write(
            SaleItemsCompanion(
              returnedQtyScaled: Value(
                item.returnedQtyScaled + reqLine.qtyScaled,
              ),
            ),
          );

          final effCondition = item.isManualItem
              ? ReturnRestockCondition.noInventory
              : reqLine.restockCondition;

          if (!item.isManualItem &&
              item.variantId != null &&
              effCondition == ReturnRestockCondition.restock &&
              baseReturnScaled > 0) {
            final prod = item.productId != null
                ? await (_db.select(_db.products)
                        ..where((p) => p.id.equals(item.productId!)))
                      .getSingleOrNull()
                : null;
            if (prod == null || prod.trackInventory) {
              await _restockInventoryTx(
                session: session,
                storeId: sale.storeId,
                variantId: item.variantId!,
                batchId: item.batchId,
                baseQtyToRestore: baseReturnScaled,
                unitId: item.unitId,
                inputQtyScaled: reqLine.qtyScaled,
                unitCostPaisa: item.unitCostPaisa,
                movementType: StockMovementType.saleReturnIn,
                referenceType: 'sale_return',
                referenceId: sale.id,
                reasonNote: 'Return ${sale.invoiceNumber}: $cleanReason',
                restoreAllocationEpochId: null,
                idempotencyKey: '$cleanIdemp:r$idx',
                nowMs: nowMs,
              );
            }
          }

          returnItemComps.add(
            SaleReturnItemsCompanion.insert(
              id: _nextId(),
              businessId: session.business.id,
              saleReturnId: '', // filled below after returnId assigned
              saleItemId: item.id,
              variantId: Value(item.variantId),
              batchId: Value(item.batchId),
              qtyScaled: reqLine.qtyScaled,
              baseQtyScaled: baseReturnScaled,
              restockCondition: Value(effCondition.code),
              refundAmountPaisa: lineRefund,
            ),
          );
        }

        final refreshedItems = await (_db.select(
          _db.saleItems,
        )..where((i) => i.saleId.equals(sale.id))).get();
        final allReturned = refreshedItems.every(
          (i) => i.returnedQtyScaled >= i.qtyScaled,
        );
        final retType = allReturned
            ? SaleReturnType.fullReturn
            : SaleReturnType.partialReturn;

        returnId = _nextId();
        final returnNumber = await _generateNextReturnNumberTx(
          businessId: session.business.id,
          storeId: sale.storeId,
          deviceId: session.device.id,
          nowMs: nowMs,
        );

        await _db
            .into(_db.saleReturns)
            .insert(
              SaleReturnsCompanion.insert(
                id: returnId,
                businessId: session.business.id,
                storeId: sale.storeId,
                deviceId: session.device.id,
                saleId: sale.id,
                shiftId: Value(sale.shiftId),
                returnNumber: returnNumber,
                returnType: retType.code,
                subtotalRefundPaisa: totalRefundPaisa - totalTaxRefundPaisa,
                taxRefundPaisa: totalTaxRefundPaisa,
                totalRefundPaisa: totalRefundPaisa,
                refundMethod: input.refundMethod,
                reason: cleanReason,
                cashierUserId: session.staffUser.id,
                approvedByUserId: Value(approverId ?? session.staffUser.id),
                idempotencyKey: cleanIdemp,
                createdAt: nowMs,
              ),
            );

        for (final c in returnItemComps) {
          await _db
              .into(_db.saleReturnItems)
              .insert(c.copyWith(saleReturnId: Value(returnId)));
        }

        await (_db.update(_db.sales)..where((s) => s.id.equals(sale.id))).write(
          SalesCompanion(
            status: Value(
              allReturned
                  ? SaleStatus.fullyReturned.code
                  : SaleStatus.partiallyReturned.code,
            ),
          ),
        );

        if (input.refundMethod == 'customer_due_credit' &&
            sale.customerId != null &&
            totalRefundPaisa > 0) {
          final cust = await (_db.select(
            _db.customers,
          )..where((c) => c.id.equals(sale.customerId!))).getSingleOrNull();
          if (cust != null) {
            final newBal = cust.currentBalancePaisa - totalRefundPaisa;
            await (_db.update(
              _db.customers,
            )..where((c) => c.id.equals(cust.id))).write(
              CustomersCompanion(
                currentBalancePaisa: Value(newBal),
                updatedAt: Value(nowMs),
              ),
            );
            await _db
                .into(_db.customerLedgerEntries)
                .insert(
                  CustomerLedgerEntriesCompanion.insert(
                    id: _nextId(),
                    businessId: session.business.id,
                    storeId: Value(sale.storeId),
                    customerId: cust.id,
                    entryType: CustomerLedgerEntryType.saleReturnCredit.code,
                    amountPaisa: -totalRefundPaisa,
                    balanceAfterPaisa: newBal,
                    referenceType: const Value('sale_return'),
                    referenceId: Value(returnId),
                    paymentMethod: Value(input.refundMethod),
                    notes: Value(
                      'Return $returnNumber (${sale.invoiceNumber})',
                    ),
                    actorUserId: session.staffUser.id,
                    approvedByUserId: Value(approverId ?? session.staffUser.id),
                    idempotencyKey: Value('$cleanIdemp:due'),
                    createdAt: nowMs,
                  ),
                );
          }
        } else if (input.refundMethod == 'cash' && totalRefundPaisa > 0) {
          final openShift = await _findOpenShiftTx(
            businessId: session.business.id,
            storeId: sale.storeId,
            deviceId: session.device.id,
          );
          if (openShift != null) {
            final newRefunds = openShift.cashRefundsPaisa + totalRefundPaisa;
            final newExpected =
                openShift.openingCashPaisa +
                openShift.cashSalesPaisa +
                openShift.cashInPaisa -
                newRefunds -
                openShift.cashOutPaisa;
            await (_db.update(
              _db.cashShifts,
            )..where((s) => s.id.equals(openShift.id))).write(
              CashShiftsCompanion(
                cashRefundsPaisa: Value(newRefunds),
                expectedCashPaisa: Value(newExpected),
              ),
            );
          }
        }

        await _ledgerWriter.appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: sale.storeId,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'SALE_RETURNED',
          entityType: 'sale_return',
          entityId: returnId,
          afterMap: <String, Object?>{
            'sale_id': sale.id,
            'invoice_number': sale.invoiceNumber,
            'return_id': returnId,
            'return_number': returnNumber,
            'return_type': retType.code,
            'total_refund_paisa': totalRefundPaisa,
            'refund_method': input.refundMethod,
            'approved_by_user_id': approverId ?? session.staffUser.id,
          },
          reason: cleanReason,
          outboxOpType: 'COMMIT_SALE_RETURN',
          outboxIdempotencyKey: '$cleanIdemp:return',
          outboxPayloadMap: <String, Object?>{
            'sale_id': sale.id,
            'store_id': sale.storeId,
            'return_id': returnId,
            'return_number': returnNumber,
            'return_type': retType.code,
            'customer_id': sale.customerId,
            'total_refund_paisa': totalRefundPaisa,
            'refund_method': input.refundMethod,
            'reason': cleanReason,
            'items': [
              for (final c in returnItemComps)
                <String, Object?>{
                  'sale_item_id': c.saleItemId.value,
                  'variant_id': c.variantId.value,
                  'batch_id': c.batchId.value,
                  'batch_key': c.batchId.value ?? '',
                  'base_qty_scaled': c.baseQtyScaled.value,
                  'restock_condition': c.restockCondition.value,
                  'refund_amount_paisa': c.refundAmountPaisa.value,
                },
            ],
          },
          nowMs: nowMs,
        );
      });

      return _hydrateSingleReturn(returnId);
    });
  }

  // ---------------------------------------------------------------------------
  // Sale Queries
  // ---------------------------------------------------------------------------

  Future<SaleRecord?> getSaleById({
    required AuthenticatedStaffSession session,
    required String saleId,
  }) async {
    final row =
        await (_db.select(_db.sales)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.id.equals(saleId),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    if (!session.canAccessStore(row.storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store sale',
      );
    }
    if (!session.hasPermission(HishabPermission.reportSalesOperational) &&
        !session.hasPermission(HishabPermission.posShiftViewAll) &&
        row.cashierUserId != session.staffUser.id) {
      throw const PermissionDeniedException(
        HishabPermission.reportSalesOperational,
        'Cashier can only view their own sales receipts',
      );
    }
    return _hydrateSale(session: session, row: row);
  }

  Future<List<SaleRecord>> listSales({
    required AuthenticatedStaffSession session,
    String? storeId,
    String searchQuery = '',
    SaleStatus? status,
    int limit = 100,
  }) async {
    final targetStoreId = storeId ?? session.activeStore.id;
    if (!session.canAccessStore(targetStoreId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store sales',
      );
    }
    final canViewAllCashiers =
        session.hasPermission(HishabPermission.reportSalesOperational) ||
        session.hasPermission(HishabPermission.posShiftViewAll);
    final rows =
        await (_db.select(_db.sales)
              ..where((s) {
                var pred =
                    s.businessId.equals(session.business.id) &
                    s.storeId.equals(targetStoreId);
                if (!canViewAllCashiers) {
                  pred = pred & s.cashierUserId.equals(session.staffUser.id);
                }
                if (status != null) {
                  pred = pred & s.status.equals(status.code);
                }
                return pred;
              })
              ..orderBy([(s) => OrderingTerm.desc(s.soldAt)])
              ..limit(limit))
            .get();

    final query = searchQuery.trim().toLowerCase();
    final filtered = rows.where((r) {
      if (query.isEmpty) return true;
      return r.invoiceNumber.toLowerCase().contains(query) ||
          (r.customerNameSnapshot?.toLowerCase().contains(query) ?? false);
    });

    final out = <SaleRecord>[];
    for (final row in filtered) {
      out.add(await _hydrateSale(session: session, row: row));
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Internal Atomic Transaction Helpers
  // ---------------------------------------------------------------------------

  Future<String?> _assertPermissionOrSupervisorTx({
    required AuthenticatedStaffSession session,
    required String requiredPermission,
    required String? supervisorOverrideUserId,
    required String deniedMessage,
  }) async {
    if (session.hasPermission(requiredPermission)) {
      return null;
    }
    final supId = _trimToNull(supervisorOverrideUserId);
    if (supId == null) {
      throw PermissionDeniedException(requiredPermission, deniedMessage);
    }
    await _verifySupervisorRoleTx(
      businessId: session.business.id,
      supervisorUserId: supId,
      requiredPermission: requiredPermission,
    );
    return supId;
  }

  Future<(StaffUser, Role)> _verifySupervisorRoleTx({
    required String businessId,
    required String supervisorUserId,
    required String requiredPermission,
  }) async {
    final sup =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.businessId.equals(businessId) &
                  u.id.equals(supervisorUserId) &
                  u.deletedAt.isNull() &
                  u.isActive.equals(true),
            ))
            .getSingleOrNull();
    if (sup == null) {
      throw PermissionDeniedException(
        requiredPermission,
        'Supervisor override user is invalid or inactive',
      );
    }
    final role = await (_db.select(
      _db.roles,
    )..where((r) => r.id.equals(sup.roleId))).getSingle();
    final perms = await (_db.select(
      _db.rolePermissions,
    )..where((rp) => rp.roleId.equals(role.id))).get();
    if (!perms.any((p) => p.permissionKey == requiredPermission)) {
      throw PermissionDeniedException(
        requiredPermission,
        'Supervisor "${sup.fullName}" does not hold "$requiredPermission"',
      );
    }
    return (sup, role);
  }

  Future<int> _resolveUnitMultiplierTx({
    required String businessId,
    required String productId,
    required String? productBaseUnitId,
    required String? inputUnitId,
    required int fallbackMultiplier,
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
        return ((ScaledQty.scale * ScaledQty.scale) /
                baseUnit.conversionFactorScaled)
            .round();
      }
    }
    return fallbackMultiplier > 0 ? fallbackMultiplier : ScaledQty.scale;
  }

  Future<(String? batchId, int unitCostPaisa)> _deductStoreStockTx({
    required AuthenticatedStaffSession session,
    required String storeId,
    required Product product,
    required ProductVariant variant,
    required String? preferredBatchId,
    required int baseQtyNeeded,
    required String? unitId,
    required int inputQtyScaled,
    required bool respectOfflineAllocReserve,
    required String saleId,
    required String idempotencyPrefix,
    required int nowMs,
  }) async {
    final allBals =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variant.id),
            ))
            .get();

    final batchRows =
        await (_db.select(_db.productBatches)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variant.id),
            ))
            .get();
    final batchMap = <String, ProductBatche>{
      for (final b in batchRows) b.id: b,
    };

    final candidates = preferredBatchId != null
        ? allBals.where((b) => b.batchId == preferredBatchId).toList()
        : (List<InventoryBalance>.from(allBals)..sort((a, b) {
            final ba = a.batchId != null ? batchMap[a.batchId!] : null;
            final bb = b.batchId != null ? batchMap[b.batchId!] : null;
            final expA = ba?.expiryDate ?? 9223372036854775807;
            final expB = bb?.expiryDate ?? 9223372036854775807;
            final cmp = expA.compareTo(expB);
            if (cmp != 0) return cmp;
            return a.updatedAt.compareTo(b.updatedAt);
          }));

    final totalAvailable = candidates.fold<int>(0, (sum, row) {
      final avail = respectOfflineAllocReserve
          ? (row.onHandQtyScaled - row.allocatedOfflineQtyScaled)
          : row.onHandQtyScaled;
      return sum + (avail > 0 ? avail : 0);
    });

    if (totalAvailable < baseQtyNeeded) {
      throw PosStockPolicyException(
        code: StockPolicyViolationCode.insufficientStock,
        productName: product.name,
        availableScaled: totalAvailable,
        requestedScaled: baseQtyNeeded,
        message:
            'Insufficient stock for "${product.name}" (available: '
            '${UnitConversionCalculator.formatScaledQty(totalAvailable)}, '
            'requested: ${UnitConversionCalculator.formatScaledQty(baseQtyNeeded)})',
      );
    }

    var remaining = baseQtyNeeded;
    var weightedCostSum = 0;
    String? primaryBatchId;
    var moveIdx = 0;

    for (final bal in candidates) {
      if (remaining <= 0) break;
      final rowAvail = respectOfflineAllocReserve
          ? (bal.onHandQtyScaled - bal.allocatedOfflineQtyScaled)
          : bal.onHandQtyScaled;
      if (rowAvail <= 0) continue;

      final take = rowAvail >= remaining ? remaining : rowAvail;
      final rowCost = bal.avgCostPaisa > 0
          ? bal.avgCostPaisa
          : variant.purchasePricePaisa;

      // Conditional atomic UPDATE guards against any race even outside mutex
      final updatedCount = await _db.customUpdate(
        '''
        UPDATE inventory_balances
        SET on_hand_qty_scaled = on_hand_qty_scaled - ?,
            version = version + 1,
            updated_at = ?
        WHERE id = ?
          AND (on_hand_qty_scaled - ${respectOfflineAllocReserve ? 'allocated_offline_qty_scaled' : '0'}) >= ?
        ''',
        variables: <Variable<Object>>[
          Variable.withInt(take),
          Variable.withInt(nowMs),
          Variable.withString(bal.id),
          Variable.withInt(take),
        ],
        updates: {_db.inventoryBalances},
      );
      if (updatedCount != 1) {
        throw PosStockPolicyException(
          code: StockPolicyViolationCode.insufficientStock,
          productName: product.name,
          availableScaled: totalAvailable,
          requestedScaled: baseQtyNeeded,
          message: 'Concurrent stock conflict for "${product.name}"',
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
        (sum, r) => sum + r.onHandQtyScaled,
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
              batchId: Value(bal.batchId),
              movementType: StockMovementType.saleOut.code,
              qtyDeltaScaled: -take,
              unitId: Value(unitId),
              inputQtyScaled: candidates.length == 1 ? inputQtyScaled : take,
              unitCostPaisa: Value(rowCost),
              balanceAfterScaled: totalAfter,
              referenceType: const Value('sale'),
              referenceId: Value(saleId),
              actorUserId: session.staffUser.id,
              idempotencyKey: Value('$idempotencyPrefix:m$moveIdx'),
              createdAt: nowMs,
            ),
          );

      primaryBatchId ??= bal.batchId;
      weightedCostSum += take * rowCost;
      remaining -= take;
      moveIdx++;
    }

    final avgUnitCost = baseQtyNeeded > 0
        ? (weightedCostSum / baseQtyNeeded).round()
        : variant.purchasePricePaisa;
    return (primaryBatchId, avgUnitCost);
  }

  Future<(String? batchId, int unitCostPaisa, String epochId)>
  _deductAllocatedOfflineStockTx({
    required AuthenticatedStaffSession session,
    required String storeId,
    required Product product,
    required ProductVariant variant,
    required String? preferredBatchId,
    required int baseQtyNeeded,
    required String? unitId,
    required int inputQtyScaled,
    required String saleId,
    required String idempotencyPrefix,
    required int nowMs,
  }) async {
    final rawAllocs =
        await (_db.select(_db.offlineStockAllocations)..where((a) {
              var pred =
                  a.businessId.equals(session.business.id) &
                  a.storeId.equals(storeId) &
                  a.deviceId.equals(session.device.id) &
                  a.variantId.equals(variant.id) &
                  a.status.equals('active');
              if (preferredBatchId != null) {
                pred = pred & a.batchId.equals(preferredBatchId);
              }
              return pred;
            }))
            .get();

    final checkpoint =
        await (_db.select(_db.syncCheckpoints)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.streamName.equals('business'),
            ))
            .getSingleOrNull();
    final correctedNowMs = nowMs + (checkpoint?.estimatedClockOffsetMs ?? 0);

    if (rawAllocs.isEmpty) {
      throw PosStockPolicyException(
        code: StockPolicyViolationCode.allocationRequired,
        productName: product.name,
        availableScaled: 0,
        requestedScaled: baseQtyNeeded,
        message:
            'No offline stock quota allocated to this terminal for "${product.name}"',
      );
    }

    final allocs = rawAllocs
        .where((a) => a.expiresAt == null || a.expiresAt! > correctedNowMs)
        .toList();
    if (allocs.isEmpty) {
      throw PosStockPolicyException(
        code: StockPolicyViolationCode.allocationRequired,
        productName: product.name,
        availableScaled: 0,
        requestedScaled: baseQtyNeeded,
        message:
            'Offline stock allocation for "${product.name}" has expired. Reconnect to refresh allocation.',
      );
    }

    final allocRemaining = allocs.fold<int>(
      0,
      (sum, a) => sum + (a.allocatedQtyScaled - a.consumedQtyScaled),
    );
    if (allocRemaining < baseQtyNeeded) {
      throw PosStockPolicyException(
        code: StockPolicyViolationCode.allocationExceeded,
        productName: product.name,
        availableScaled: allocRemaining,
        requestedScaled: baseQtyNeeded,
        message:
            'Offline quota exceeded for "${product.name}" (remaining quota: '
            '${UnitConversionCalculator.formatScaledQty(allocRemaining)}, '
            'requested: ${UnitConversionCalculator.formatScaledQty(baseQtyNeeded)})',
      );
    }

    var remaining = baseQtyNeeded;
    var weightedCostSum = 0;
    String? primaryBatchId;
    late String primaryEpochId;
    var moveIdx = 0;

    for (final alloc in allocs) {
      if (remaining <= 0) break;
      final remInRow = alloc.allocatedQtyScaled - alloc.consumedQtyScaled;
      if (remInRow <= 0) continue;

      final take = remInRow >= remaining ? remaining : remInRow;
      final updatedAlloc = await _db.customUpdate(
        '''
        UPDATE offline_stock_allocations
        SET consumed_qty_scaled = consumed_qty_scaled + ?,
            updated_at = ?
        WHERE id = ?
          AND status = 'active'
          AND (allocated_qty_scaled - consumed_qty_scaled) >= ?
        ''',
        variables: <Variable<Object>>[
          Variable.withInt(take),
          Variable.withInt(nowMs),
          Variable.withString(alloc.id),
          Variable.withInt(take),
        ],
        updates: {_db.offlineStockAllocations},
      );
      if (updatedAlloc != 1) {
        throw PosStockPolicyException(
          code: StockPolicyViolationCode.allocationExceeded,
          productName: product.name,
          availableScaled: allocRemaining,
          requestedScaled: baseQtyNeeded,
          message: 'Offline allocation quota conflict for "${product.name}"',
        );
      }

      final bal =
          await (_db.select(_db.inventoryBalances)..where(
                (b) =>
                    b.businessId.equals(session.business.id) &
                    b.storeId.equals(storeId) &
                    b.variantId.equals(variant.id) &
                    b.batchKey.equals(alloc.batchKey),
              ))
              .getSingle();

      final rowCost = bal.avgCostPaisa > 0
          ? bal.avgCostPaisa
          : variant.purchasePricePaisa;

      await _db.customUpdate(
        '''
        UPDATE inventory_balances
        SET on_hand_qty_scaled = on_hand_qty_scaled - ?,
            allocated_offline_qty_scaled = MAX(0, allocated_offline_qty_scaled - ?),
            version = version + 1,
            updated_at = ?
        WHERE id = ? AND on_hand_qty_scaled >= ?
        ''',
        variables: <Variable<Object>>[
          Variable.withInt(take),
          Variable.withInt(take),
          Variable.withInt(nowMs),
          Variable.withString(bal.id),
          Variable.withInt(take),
        ],
        updates: {_db.inventoryBalances},
      );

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
        (sum, r) => sum + r.onHandQtyScaled,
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
              batchId: Value(alloc.batchId),
              movementType: StockMovementType.saleOut.code,
              qtyDeltaScaled: -take,
              unitId: Value(unitId),
              inputQtyScaled: allocs.length == 1 ? inputQtyScaled : take,
              unitCostPaisa: Value(rowCost),
              balanceAfterScaled: totalAfter,
              referenceType: const Value('sale'),
              referenceId: Value(saleId),
              actorUserId: session.staffUser.id,
              idempotencyKey: Value('$idempotencyPrefix:a$moveIdx'),
              createdAt: nowMs,
            ),
          );

      primaryBatchId ??= alloc.batchId;
      primaryEpochId = alloc.allocationEpochId;
      weightedCostSum += take * rowCost;
      remaining -= take;
      moveIdx++;
    }

    final avgUnitCost = baseQtyNeeded > 0
        ? (weightedCostSum / baseQtyNeeded).round()
        : variant.purchasePricePaisa;
    return (primaryBatchId, avgUnitCost, primaryEpochId);
  }

  Future<void> _restockInventoryTx({
    required AuthenticatedStaffSession session,
    required String storeId,
    required String variantId,
    required String? batchId,
    required int baseQtyToRestore,
    required String? unitId,
    required int inputQtyScaled,
    required int unitCostPaisa,
    required StockMovementType movementType,
    required String referenceType,
    required String referenceId,
    required String reasonNote,
    required String? restoreAllocationEpochId,
    required String idempotencyKey,
    required int nowMs,
  }) async {
    final batchKey = batchId ?? '';
    final existingBal =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variantId) &
                  b.batchKey.equals(batchKey),
            ))
            .getSingleOrNull();

    var allocRestored = 0;
    if (restoreAllocationEpochId != null) {
      final allocRow =
          await (_db.select(_db.offlineStockAllocations)..where(
                (a) =>
                    a.businessId.equals(session.business.id) &
                    a.storeId.equals(storeId) &
                    a.deviceId.equals(session.device.id) &
                    a.variantId.equals(variantId) &
                    a.allocationEpochId.equals(restoreAllocationEpochId) &
                    a.status.equals('active'),
              ))
              .getSingleOrNull();
      if (allocRow != null) {
        final canRestore = allocRow.consumedQtyScaled >= baseQtyToRestore
            ? baseQtyToRestore
            : allocRow.consumedQtyScaled;
        if (canRestore > 0) {
          await (_db.update(
            _db.offlineStockAllocations,
          )..where((a) => a.id.equals(allocRow.id))).write(
            OfflineStockAllocationsCompanion(
              consumedQtyScaled: Value(allocRow.consumedQtyScaled - canRestore),
              updatedAt: Value(nowMs),
            ),
          );
          allocRestored = canRestore;
        }
      }
    }

    if (existingBal == null) {
      await _db
          .into(_db.inventoryBalances)
          .insert(
            InventoryBalancesCompanion.insert(
              id: _nextId(),
              businessId: session.business.id,
              storeId: storeId,
              variantId: variantId,
              batchId: Value(batchId),
              batchKey: Value(batchKey),
              onHandQtyScaled: Value(baseQtyToRestore),
              allocatedOfflineQtyScaled: Value(allocRestored),
              avgCostPaisa: Value(unitCostPaisa),
              version: const Value(1),
              updatedAt: nowMs,
            ),
          );
    } else {
      final restoredAvgCost = unitCostPaisa > 0 && baseQtyToRestore > 0
          ? DecimalMoneyMath.movingWeightedAvgCostPaisa(
              existingQtyScaled: existingBal.onHandQtyScaled,
              existingAvgCostPaisa: existingBal.avgCostPaisa,
              intakeQtyScaled: baseQtyToRestore,
              intakeUnitCostPaisa: unitCostPaisa,
            )
          : existingBal.avgCostPaisa;
      await (_db.update(
        _db.inventoryBalances,
      )..where((b) => b.id.equals(existingBal.id))).write(
        InventoryBalancesCompanion(
          onHandQtyScaled: Value(
            existingBal.onHandQtyScaled + baseQtyToRestore,
          ),
          allocatedOfflineQtyScaled: Value(
            existingBal.allocatedOfflineQtyScaled + allocRestored,
          ),
          avgCostPaisa: Value(restoredAvgCost),
          version: Value(existingBal.version + 1),
          updatedAt: Value(nowMs),
        ),
      );
    }

    final afterBals =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variantId),
            ))
            .get();
    final totalAfter = afterBals.fold<int>(
      0,
      (sum, r) => sum + r.onHandQtyScaled,
    );

    await _db
        .into(_db.stockMovements)
        .insert(
          StockMovementsCompanion.insert(
            id: _nextId(),
            businessId: session.business.id,
            storeId: storeId,
            deviceId: session.device.id,
            variantId: variantId,
            batchId: Value(batchId),
            movementType: movementType.code,
            qtyDeltaScaled: baseQtyToRestore,
            unitId: Value(unitId),
            inputQtyScaled: inputQtyScaled,
            unitCostPaisa: Value(unitCostPaisa),
            balanceAfterScaled: totalAfter,
            reasonNote: Value(reasonNote),
            referenceType: Value(referenceType),
            referenceId: Value(referenceId),
            actorUserId: session.staffUser.id,
            idempotencyKey: Value(idempotencyKey),
            createdAt: nowMs,
          ),
        );
  }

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

  Future<String> _generateNextInvoiceNumberTx({
    required String businessId,
    required String storeCode,
    required String deviceId,
    required int nowMs,
  }) async {
    final dateTag = DateFormat(
      'yyyyMMdd',
    ).format(DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true).toLocal());
    final cleanStore = storeCode.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final cleanDev = deviceId
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .toUpperCase();
    final shortDev = cleanDev.length <= 4
        ? cleanDev
        : cleanDev.substring(cleanDev.length - 4);
    final prefix = '$cleanStore-$shortDev-$dateTag-';

    final latest =
        await (_db.select(_db.sales)
              ..where(
                (s) =>
                    s.businessId.equals(businessId) &
                    s.invoiceNumber.like('$prefix%'),
              )
              ..orderBy([(s) => OrderingTerm.desc(s.invoiceNumber)])
              ..limit(1))
            .getSingleOrNull();
    var nextSeq = 1;
    if (latest != null) {
      final tail = latest.invoiceNumber.substring(prefix.length);
      nextSeq = (int.tryParse(tail) ?? 0) + 1;
    }
    return '$prefix${nextSeq.toString().padLeft(4, '0')}';
  }

  Future<String> _generateNextReturnNumberTx({
    required String businessId,
    required String storeId,
    required String deviceId,
    required int nowMs,
  }) async {
    final dateTag = DateFormat(
      'yyyyMMdd',
    ).format(DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true).toLocal());
    final prefix = 'RET-$dateTag-';
    final latest =
        await (_db.select(_db.saleReturns)
              ..where(
                (r) =>
                    r.businessId.equals(businessId) &
                    r.returnNumber.like('$prefix%'),
              )
              ..orderBy([(r) => OrderingTerm.desc(r.returnNumber)])
              ..limit(1))
            .getSingleOrNull();
    var nextSeq = 1;
    if (latest != null) {
      final tail = latest.returnNumber.substring(prefix.length);
      nextSeq = (int.tryParse(tail) ?? 0) + 1;
    }
    return '$prefix${nextSeq.toString().padLeft(4, '0')}';
  }

  // ---------------------------------------------------------------------------
  // Entity Hydrators & Mappers
  // ---------------------------------------------------------------------------

  Future<SaleRecord> _hydrateSale({
    required AuthenticatedStaffSession session,
    required Sale row,
  }) async {
    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);
    final store = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(row.storeId))).getSingleOrNull();
    final cashier = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(row.cashierUserId))).getSingleOrNull();
    final items = await (_db.select(
      _db.saleItems,
    )..where((i) => i.saleId.equals(row.id))).get();
    final payments = await (_db.select(
      _db.salePayments,
    )..where((p) => p.saleId.equals(row.id))).get();
    final returnsRows =
        await (_db.select(_db.saleReturns)
              ..where((r) => r.saleId.equals(row.id))
              ..orderBy([(r) => OrderingTerm.desc(r.createdAt)]))
            .get();

    final returns = <SaleReturnRecord>[];
    for (final ret in returnsRows) {
      returns.add(await _hydrateSingleReturn(ret.id));
    }

    return SaleRecord(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      storeName: store?.name ?? row.storeId,
      deviceId: row.deviceId,
      shiftId: row.shiftId,
      cashierUserId: row.cashierUserId,
      cashierName: cashier?.fullName,
      discountApprovedByUserId: row.discountApprovedByUserId,
      customerId: row.customerId,
      customerNameSnapshot: row.customerNameSnapshot,
      invoiceNumber: row.invoiceNumber,
      status: SaleStatus.fromCode(row.status),
      stockModeUsed: SaleStockModeUsed.fromCode(row.stockModeUsed),
      syncState: SaleSyncState.fromCode(row.syncState),
      allocationEpochId: row.allocationEpochId,
      subtotalPaisa: row.subtotalPaisa,
      discountPaisa: row.discountPaisa,
      taxPaisa: row.taxPaisa,
      taxInclusive: row.taxInclusive,
      roundingPaisa: row.roundingPaisa,
      totalPaisa: row.totalPaisa,
      paidPaisa: row.paidPaisa,
      duePaisa: row.duePaisa,
      changeGivenPaisa: row.changeGivenPaisa,
      cogsTotalPaisa: canViewCost ? row.cogsTotalPaisa : null,
      notes: row.notes,
      idempotencyKey: row.idempotencyKey,
      soldAtMs: row.soldAt,
      cloudConfirmedAtMs: row.cloudConfirmedAt,
      items: items
          .map(
            (i) => SaleItemEntity(
              id: i.id,
              saleId: i.saleId,
              productId: i.productId,
              variantId: i.variantId,
              batchId: i.batchId,
              unitId: i.unitId,
              unitSymbolSnapshot: i.unitSymbolSnapshot,
              isManualItem: i.isManualItem,
              skuSnapshot: i.skuSnapshot,
              productNameSnapshot: i.productNameSnapshot,
              variantNameSnapshot: i.variantNameSnapshot,
              qtyScaled: i.qtyScaled,
              baseQtyScaled: i.baseQtyScaled,
              unitMultiplierScaled: i.unitMultiplierScaled,
              unitPricePaisa: i.unitPricePaisa,
              originalUnitPricePaisa: i.originalUnitPricePaisa,
              unitCostPaisa: canViewCost ? i.unitCostPaisa : null,
              discountPaisa: i.discountPaisa,
              taxRateBps: i.taxRateBps,
              taxPaisa: i.taxPaisa,
              lineTotalPaisa: i.lineTotalPaisa,
              returnedQtyScaled: i.returnedQtyScaled,
            ),
          )
          .toList(),
      payments: payments
          .map(
            (p) => SalePaymentEntity(
              id: p.id,
              saleId: p.saleId,
              method: PosPaymentMethod.fromCode(p.paymentMethod),
              amountPaisa: p.amountPaisa,
              tenderedPaisa: p.tenderedPaisa,
              transactionRef: p.transactionRef,
              receivedAtMs: p.receivedAt,
            ),
          )
          .toList(),
      returns: returns,
    );
  }

  Future<SaleReturnRecord> _hydrateSingleReturn(String returnId) async {
    final row = await (_db.select(
      _db.saleReturns,
    )..where((r) => r.id.equals(returnId))).getSingle();
    final itemRows = await (_db.select(
      _db.saleReturnItems,
    )..where((i) => i.saleReturnId.equals(returnId))).get();
    return SaleReturnRecord(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceId: row.deviceId,
      saleId: row.saleId,
      shiftId: row.shiftId,
      returnNumber: row.returnNumber,
      returnType: SaleReturnType.fromCode(row.returnType),
      subtotalRefundPaisa: row.subtotalRefundPaisa,
      taxRefundPaisa: row.taxRefundPaisa,
      totalRefundPaisa: row.totalRefundPaisa,
      refundMethod: row.refundMethod,
      reason: row.reason,
      cashierUserId: row.cashierUserId,
      approvedByUserId: row.approvedByUserId,
      idempotencyKey: row.idempotencyKey,
      createdAtMs: row.createdAt,
      items: itemRows
          .map(
            (i) => SaleReturnItemEntity(
              id: i.id,
              saleReturnId: i.saleReturnId,
              saleItemId: i.saleItemId,
              variantId: i.variantId,
              batchId: i.batchId,
              qtyScaled: i.qtyScaled,
              baseQtyScaled: i.baseQtyScaled,
              restockCondition: ReturnRestockCondition.fromCode(
                i.restockCondition,
              ),
              refundAmountPaisa: i.refundAmountPaisa,
            ),
          )
          .toList(),
    );
  }

  Future<CashShiftEntity> _hydrateShift(CashShift row) async {
    final opener = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(row.openedByUserId))).getSingleOrNull();
    final closer = row.closedByUserId != null
        ? await (_db.select(
            _db.staffUsers,
          )..where((u) => u.id.equals(row.closedByUserId!))).getSingleOrNull()
        : null;
    return CashShiftEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceId: row.deviceId,
      openedByUserId: row.openedByUserId,
      openedByName: opener?.fullName,
      closedByUserId: row.closedByUserId,
      closedByName: closer?.fullName,
      openingCashPaisa: row.openingCashPaisa,
      cashSalesPaisa: row.cashSalesPaisa,
      cashRefundsPaisa: row.cashRefundsPaisa,
      cashInPaisa: row.cashInPaisa,
      cashOutPaisa: row.cashOutPaisa,
      expectedCashPaisa: row.expectedCashPaisa,
      countedCashPaisa: row.countedCashPaisa,
      variancePaisa: row.variancePaisa,
      status: CashShiftStatus.fromCode(row.status),
      notes: row.notes,
      openedAtMs: row.openedAt,
      closedAtMs: row.closedAt,
    );
  }

  CustomerEntity _mapCustomer(Customer row) {
    return CustomerEntity(
      id: row.id,
      businessId: row.businessId,
      name: row.name,
      phone: row.phone,
      email: row.email,
      address: row.address,
      creditLimitPaisa: row.creditLimitPaisa,
      currentBalancePaisa: row.currentBalancePaisa,
      notes: row.notes,
      createdAtMs: row.createdAt,
      updatedAtMs: row.updatedAt,
    );
  }

  CustomerLedgerEntryEntity _mapLedgerEntry(CustomerLedgerEntry row) {
    return CustomerLedgerEntryEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      customerId: row.customerId,
      entryType: CustomerLedgerEntryType.fromCode(row.entryType),
      amountPaisa: row.amountPaisa,
      balanceAfterPaisa: row.balanceAfterPaisa,
      referenceType: row.referenceType,
      referenceId: row.referenceId,
      paymentMethod: row.paymentMethod,
      notes: row.notes,
      actorUserId: row.actorUserId,
      approvedByUserId: row.approvedByUserId,
      createdAtMs: row.createdAt,
    );
  }

  OfflineStockAllocationEntity _mapAllocation(OfflineStockAllocation row) {
    return OfflineStockAllocationEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceId: row.deviceId,
      variantId: row.variantId,
      batchId: row.batchId,
      allocationEpochId: row.allocationEpochId,
      allocatedQtyScaled: row.allocatedQtyScaled,
      consumedQtyScaled: row.consumedQtyScaled,
      status: row.status,
      grantedByUserId: row.grantedByUserId,
      expiresAtMs: row.expiresAt,
      createdAtMs: row.createdAt,
      updatedAtMs: row.updatedAt,
    );
  }

  HeldCartEntity _mapHeldCart(HeldCart row) {
    return HeldCartEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceId: row.deviceId,
      cashierUserId: row.cashierUserId,
      customerId: row.customerId,
      label: row.label,
      payload: HeldCartPayload.fromJsonString(row.cartJson),
      itemCount: row.itemCount,
      totalPaisa: row.totalPaisa,
      createdAtMs: row.createdAt,
      updatedAtMs: row.updatedAt,
    );
  }
}
