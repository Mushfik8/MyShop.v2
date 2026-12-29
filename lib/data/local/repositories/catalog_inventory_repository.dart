import 'package:drift/drift.dart';

import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../database/app_database.dart';
import 'ledger_audit_outbox_writer.dart';
import 'tenancy_auth_repository.dart';

class CatalogInventoryRepository {
  CatalogInventoryRepository({
    required this._db,
    LedgerAuditOutboxWriter? ledgerWriter,
    int Function()? clockUtcMs,
  }) : _ledgerWriter = ledgerWriter ?? LedgerAuditOutboxWriter(db: _db),
       _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  final AppDatabase _db;
  final LedgerAuditOutboxWriter _ledgerWriter;
  final int Function() _clockUtcMs;

  String _nextId() => _ledgerWriter.nextId();

  String? _trimToNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Ensures standard Bangladesh retail units exist for [businessId] without
  /// overwriting user-defined custom units or conversions.
  Future<List<MeasureUnitEntity>> ensureDefaultUnits(
    String businessId, {
    int? nowMsOverride,
  }) async {
    final existing = await _loadUnitsForBusiness(businessId);
    if (existing.isNotEmpty) {
      return existing;
    }

    final nowMs = nowMsOverride ?? _clockUtcMs();
    await _db.transaction(() async {
      final recheck = await _loadUnitsForBusiness(businessId);
      if (recheck.isNotEmpty) {
        return;
      }

      final pcsId = _nextId();
      final kgId = _nextId();
      final gId = _nextId();
      final litreId = _nextId();
      final mlId = _nextId();
      final dozenId = _nextId();
      final stripId = _nextId();
      final boxId = _nextId();

      final presets = <MeasureUnitsCompanion>[
        MeasureUnitsCompanion.insert(
          id: pcsId,
          businessId: businessId,
          name: 'Piece',
          symbol: 'pcs',
          isFractional: const Value(false),
          isSystemDefault: const Value(true),
          conversionFactorScaled: const Value(ScaledQty.scale),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: kgId,
          businessId: businessId,
          name: 'Kilogram',
          symbol: 'kg',
          isFractional: const Value(true),
          isSystemDefault: const Value(true),
          conversionFactorScaled: const Value(ScaledQty.scale),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: gId,
          businessId: businessId,
          name: 'Gram',
          symbol: 'g',
          isFractional: const Value(true),
          isSystemDefault: const Value(true),
          baseUnitId: Value(kgId),
          conversionFactorScaled: const Value(10), // 1 g = 0.001 kg
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: litreId,
          businessId: businessId,
          name: 'Litre',
          symbol: 'L',
          isFractional: const Value(true),
          isSystemDefault: const Value(true),
          conversionFactorScaled: const Value(ScaledQty.scale),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: mlId,
          businessId: businessId,
          name: 'Millilitre',
          symbol: 'ml',
          isFractional: const Value(true),
          isSystemDefault: const Value(true),
          baseUnitId: Value(litreId),
          conversionFactorScaled: const Value(10), // 1 ml = 0.001 L
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: dozenId,
          businessId: businessId,
          name: 'Dozen',
          symbol: 'doz',
          isFractional: const Value(false),
          isSystemDefault: const Value(true),
          baseUnitId: Value(pcsId),
          conversionFactorScaled: const Value(12 * ScaledQty.scale),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: stripId,
          businessId: businessId,
          name: 'Strip',
          symbol: 'strip',
          isFractional: const Value(false),
          isSystemDefault: const Value(true),
          conversionFactorScaled: const Value(ScaledQty.scale),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        MeasureUnitsCompanion.insert(
          id: boxId,
          businessId: businessId,
          name: 'Box',
          symbol: 'box',
          isFractional: const Value(false),
          isSystemDefault: const Value(true),
          conversionFactorScaled: const Value(ScaledQty.scale),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      ];

      for (final preset in presets) {
        await _db.into(_db.measureUnits).insert(preset);
      }
    });

    return _loadUnitsForBusiness(businessId);
  }

  Future<List<MeasureUnitEntity>> listUnits(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    return ensureDefaultUnits(session.business.id);
  }

  Future<MeasureUnitEntity> createCustomUnit({
    required AuthenticatedStaffSession session,
    required String name,
    required String symbol,
    bool isFractional = false,
    String? baseUnitId,
    int conversionFactorScaled = ScaledQty.scale,
  }) async {
    session.requirePermission(HishabPermission.catalogManage);
    final normalizedName = name.trim();
    final normalizedSymbol = symbol.trim();
    if (normalizedName.isEmpty || normalizedSymbol.isEmpty) {
      throw const ValidationDomainException(
        'Unit name and symbol are required',
      );
    }
    if (conversionFactorScaled <= 0) {
      throw const ValidationDomainException(
        'Unit conversion factor must be greater than zero',
      );
    }

    final existing = await ensureDefaultUnits(session.business.id);
    if (existing.any(
      (u) =>
          u.name.toLowerCase() == normalizedName.toLowerCase() ||
          u.symbol.toLowerCase() == normalizedSymbol.toLowerCase(),
    )) {
      throw ValidationDomainException(
        'Unit "$normalizedName ($normalizedSymbol)" already exists',
      );
    }
    if (baseUnitId != null && !existing.any((u) => u.id == baseUnitId)) {
      throw const ValidationDomainException(
        'Base unit not found in this business',
      );
    }

    final nowMs = _clockUtcMs();
    final unitId = _nextId();
    await _db.transaction(() async {
      await _db
          .into(_db.measureUnits)
          .insert(
            MeasureUnitsCompanion.insert(
              id: unitId,
              businessId: session.business.id,
              name: normalizedName,
              symbol: normalizedSymbol,
              isFractional: Value(isFractional),
              isSystemDefault: const Value(false),
              baseUnitId: Value(baseUnitId),
              conversionFactorScaled: Value(conversionFactorScaled),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'CUSTOM_UNIT_CREATED',
        entityType: 'measure_unit',
        entityId: unitId,
        afterMap: <String, Object?>{
          'name': normalizedName,
          'symbol': normalizedSymbol,
          'base_unit_id': baseUnitId,
          'conversion_factor_scaled': conversionFactorScaled,
        },
        outboxOpType: 'UPSERT_MEASURE_UNIT',
        nowMs: nowMs,
      );
    });

    return MeasureUnitEntity(
      id: unitId,
      businessId: session.business.id,
      name: normalizedName,
      symbol: normalizedSymbol,
      isFractional: isFractional,
      isSystemDefault: false,
      baseUnitId: baseUnitId,
      conversionFactorScaled: conversionFactorScaled,
    );
  }

  Future<List<CategoryEntity>> listCategories(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    final rows =
        await (_db.select(_db.productCategories)
              ..where(
                (c) =>
                    c.businessId.equals(session.business.id) &
                    c.deletedAt.isNull(),
              )
              ..orderBy([
                (c) => OrderingTerm.asc(c.sortOrder),
                (c) => OrderingTerm.asc(c.name),
              ]))
            .get();
    return rows.map(_mapCategory).toList();
  }

  Future<CategoryEntity> createCategory({
    required AuthenticatedStaffSession session,
    required String name,
    String? parentId,
  }) async {
    session.requirePermission(HishabPermission.catalogManage);
    final normalized = name.trim();
    if (normalized.isEmpty) {
      throw const ValidationDomainException('Category name is required');
    }
    final nowMs = _clockUtcMs();
    late CategoryEntity created;
    await _db.transaction(() async {
      created = await _resolveOrCreateCategoryTx(
        session: session,
        name: normalized,
        parentId: parentId,
        nowMs: nowMs,
      );
    });
    return created;
  }

  Future<List<BrandEntity>> listBrands(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    final rows =
        await (_db.select(_db.productBrands)
              ..where(
                (b) =>
                    b.businessId.equals(session.business.id) &
                    b.deletedAt.isNull(),
              )
              ..orderBy([(b) => OrderingTerm.asc(b.name)]))
            .get();
    return rows.map(_mapBrand).toList();
  }

  Future<BrandEntity> createBrand({
    required AuthenticatedStaffSession session,
    required String name,
  }) async {
    session.requirePermission(HishabPermission.catalogManage);
    final normalized = name.trim();
    if (normalized.isEmpty) {
      throw const ValidationDomainException('Brand name is required');
    }
    final nowMs = _clockUtcMs();
    late BrandEntity created;
    await _db.transaction(() async {
      created = await _resolveOrCreateBrandTx(
        session: session,
        name: normalized,
        nowMs: nowMs,
      );
    });
    return created;
  }

  Future<List<SupplierSummary>> listSuppliers(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    final rows =
        await (_db.select(_db.productSuppliers)
              ..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.deletedAt.isNull(),
              )
              ..orderBy([(s) => OrderingTerm.asc(s.name)]))
            .get();
    return rows.map(_mapSupplier).toList();
  }

  Future<SupplierSummary> createSupplier({
    required AuthenticatedStaffSession session,
    required String name,
    String? contactPerson,
    String? phone,
    String? address,
  }) async {
    if (!session.hasPermission(HishabPermission.supplierManage) &&
        !session.hasPermission(HishabPermission.catalogManage)) {
      throw const PermissionDeniedException(HishabPermission.supplierManage);
    }
    final normalized = name.trim();
    if (normalized.isEmpty) {
      throw const ValidationDomainException('Supplier name is required');
    }
    final nowMs = _clockUtcMs();
    late SupplierSummary created;
    await _db.transaction(() async {
      created = await _resolveOrCreateSupplierTx(
        session: session,
        name: normalized,
        contactPerson: contactPerson,
        phone: phone,
        address: address,
        nowMs: nowMs,
      );
    });
    return created;
  }

  Future<ProductAggregate> upsertProduct({
    required AuthenticatedStaffSession session,
    required ProductWriteInput input,
  }) async {
    session.requirePermission(HishabPermission.catalogManage);
    final normalizedName = input.name.trim();
    if (normalizedName.isEmpty) {
      throw const ValidationDomainException('Product name is required');
    }
    if (input.variants.isEmpty) {
      throw const ValidationDomainException(
        'At least one product variant/pricing entry is required',
      );
    }
    if (input.lowStockThresholdScaled < 0) {
      throw const ValidationDomainException(
        'Minimum stock threshold cannot be negative',
      );
    }
    if (input.assignedStoreIds.isEmpty) {
      throw const ValidationDomainException(
        'Assign product to at least one store',
      );
    }

    final businessStores =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .get();
    final validStoreIds = businessStores.map((s) => s.id).toSet();
    final assignedStoreSet = input.assignedStoreIds.toSet();
    for (final sId in assignedStoreSet) {
      if (!validStoreIds.contains(sId)) {
        throw const ValidationDomainException(
          'Invalid store assignment for this business',
        );
      }
    }

    final units = await ensureDefaultUnits(session.business.id);
    final unitsById = <String, MeasureUnitEntity>{
      for (final u in units) u.id: u,
    };

    // Validate variants, SKUs, barcodes, and initial pharmacy batch integrity.
    final seenSkus = <String>{};
    final seenBarcodes = <String>{};
    final isCreate = input.existingProductId == null;
    for (final variant in input.variants) {
      final sku = variant.sku.trim().toUpperCase();
      if (sku.isEmpty) {
        throw const ValidationDomainException('Variant SKU is required');
      }
      if (!seenSkus.add(sku)) {
        throw ValidationDomainException('Duplicate SKU "$sku" inside product');
      }
      if (variant.variantName.trim().isEmpty) {
        throw const ValidationDomainException('Variant name is required');
      }
      if (variant.purchasePricePaisa < 0 || variant.sellingPricePaisa < 0) {
        throw const ValidationDomainException(
          'Purchase and selling prices cannot be negative',
        );
      }

      for (final bc in variant.barcodes) {
        final normalizedBc = bc.value.trim();
        if (normalizedBc.isEmpty) {
          throw const ValidationDomainException(
            'Barcode alias cannot be blank',
          );
        }
        if (!seenBarcodes.add(normalizedBc)) {
          throw ValidationDomainException(
            'Duplicate barcode "$normalizedBc" within the same product',
          );
        }
      }

      if (isCreate && variant.initialStockByStoreScaled.isNotEmpty) {
        for (final entry in variant.initialStockByStoreScaled.entries) {
          if (!assignedStoreSet.contains(entry.key)) {
            throw const ValidationDomainException(
              'Initial stock store must be included in store assignments',
            );
          }
          if (entry.value < 0) {
            throw const ValidationDomainException(
              'Initial quantity cannot be negative',
            );
          }
          if (entry.value > 0 &&
              input.trackBatchExpiry &&
              _trimToNull(variant.initialBatchNumber) == null) {
            throw const ValidationDomainException(
              'Batch number is required for opening stock on batch/expiry-tracked pharmacy items',
            );
          }
        }
      }
    }

    // Check database uniqueness scoped strictly to session.business.id.
    for (final sku in seenSkus) {
      final conflictingVariant =
          await (_db.select(_db.productVariants)..where(
                (v) =>
                    v.businessId.equals(session.business.id) &
                    v.sku.equals(sku) &
                    (input.existingProductId != null
                        ? v.productId.isNotValue(input.existingProductId!)
                        : const Constant(true)) &
                    v.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (conflictingVariant != null) {
        throw ValidationDomainException(
          'SKU "$sku" already exists in this business',
        );
      }
    }

    for (final barcodeVal in seenBarcodes) {
      final conflictingBarcode =
          await (_db.select(_db.productBarcodes)..where(
                (b) =>
                    b.businessId.equals(session.business.id) &
                    b.barcodeValue.equals(barcodeVal) &
                    (input.existingProductId != null
                        ? b.productId.isNotValue(input.existingProductId!)
                        : const Constant(true)) &
                    b.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (conflictingBarcode != null) {
        throw ValidationDomainException(
          'Barcode "$barcodeVal" is already assigned to another product',
        );
      }
    }

    for (final conv in input.unitConversions) {
      if (!unitsById.containsKey(conv.unitId)) {
        throw const ValidationDomainException(
          'Unknown unit in conversion rule',
        );
      }
      if (conv.factorToBaseScaled <= 0) {
        throw const ValidationDomainException(
          'Conversion factor must be positive',
        );
      }
    }

    final nowMs = _clockUtcMs();
    final productId = input.existingProductId ?? _nextId();
    final primaryVariantInput = input.variants.first;
    final primarySku = primaryVariantInput.sku.trim().toUpperCase();

    await _db.transaction(() async {
      String? brandId;
      if (_trimToNull(input.brandName) != null) {
        final brand = await _resolveOrCreateBrandTx(
          session: session,
          name: input.brandName!,
          nowMs: nowMs,
        );
        brandId = brand.id;
      }

      String? categoryId;
      if (_trimToNull(input.categoryName) != null) {
        final category = await _resolveOrCreateCategoryTx(
          session: session,
          name: input.categoryName!,
          nowMs: nowMs,
        );
        categoryId = category.id;
      }

      String? supplierId;
      if (_trimToNull(input.supplierName) != null) {
        final supplier = await _resolveOrCreateSupplierTx(
          session: session,
          name: input.supplierName!,
          nowMs: nowMs,
        );
        supplierId = supplier.id;
      }

      final resolvedUnit = await _resolveOrCreateUnitTx(
        session: session,
        unitId: input.baseUnitId,
        unitName: input.baseUnitName,
        unitSymbol: input.baseUnitSymbol,
        nowMs: nowMs,
      );

      if (isCreate) {
        await _db
            .into(_db.products)
            .insert(
              ProductsCompanion.insert(
                id: productId,
                businessId: session.business.id,
                name: normalizedName,
                sku: primarySku,
                brandId: Value(brandId),
                categoryId: Value(categoryId),
                supplierId: Value(supplierId),
                baseUnitId: Value(resolvedUnit.id),
                genericName: Value(_trimToNull(input.genericName)),
                verticalType: Value(input.verticalType.code),
                trackInventory: Value(input.trackInventory),
                trackBatchExpiry: Value(input.trackBatchExpiry),
                lowStockThresholdScaled: Value(input.lowStockThresholdScaled),
                sellingPricePaisa: primaryVariantInput.sellingPricePaisa,
                imagePath: Value(_trimToNull(input.imagePath)),
                description: Value(_trimToNull(input.description)),
                isActive: Value(input.isActive),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      } else {
        await (_db.update(_db.products)..where(
              (p) =>
                  p.id.equals(productId) &
                  p.businessId.equals(session.business.id),
            ))
            .write(
              ProductsCompanion(
                name: Value(normalizedName),
                sku: Value(primarySku),
                brandId: Value(brandId),
                categoryId: Value(categoryId),
                supplierId: Value(supplierId),
                baseUnitId: Value(resolvedUnit.id),
                genericName: Value(_trimToNull(input.genericName)),
                verticalType: Value(input.verticalType.code),
                trackInventory: Value(input.trackInventory),
                trackBatchExpiry: Value(input.trackBatchExpiry),
                lowStockThresholdScaled: Value(input.lowStockThresholdScaled),
                sellingPricePaisa: Value(primaryVariantInput.sellingPricePaisa),
                imagePath: Value(_trimToNull(input.imagePath)),
                description: Value(_trimToNull(input.description)),
                isActive: Value(input.isActive),
                updatedAt: Value(nowMs),
              ),
            );
      }

      // Synchronize variants
      final existingVariants =
          await (_db.select(_db.productVariants)..where(
                (v) =>
                    v.businessId.equals(session.business.id) &
                    v.productId.equals(productId) &
                    v.deletedAt.isNull(),
              ))
              .get();
      final existingVariantsById = <String, ProductVariant>{
        for (final v in existingVariants) v.id: v,
      };
      final existingVariantsBySku = <String, ProductVariant>{
        for (final v in existingVariants) v.sku: v,
      };
      final keptVariantIds = <String>{};

      // Clear active barcodes for this product before re-inserting clean alias set.
      await (_db.update(_db.productBarcodes)..where(
            (b) =>
                b.businessId.equals(session.business.id) &
                b.productId.equals(productId) &
                b.deletedAt.isNull(),
          ))
          .write(ProductBarcodesCompanion(deletedAt: Value(nowMs)));

      for (final vInput in input.variants) {
        final vSku = vInput.sku.trim().toUpperCase();
        final matched =
            (vInput.id != null ? existingVariantsById[vInput.id] : null) ??
            existingVariantsBySku[vSku];
        final variantId = matched?.id ?? _nextId();
        keptVariantIds.add(variantId);

        if (matched == null) {
          await _db
              .into(_db.productVariants)
              .insert(
                ProductVariantsCompanion.insert(
                  id: variantId,
                  businessId: session.business.id,
                  productId: productId,
                  sku: vSku,
                  variantName: vInput.variantName.trim(),
                  attributesJson: Value(_trimToNull(vInput.attributesJson)),
                  purchasePricePaisa: Value(vInput.purchasePricePaisa),
                  sellingPricePaisa: vInput.sellingPricePaisa,
                  isActive: Value(vInput.isActive && input.isActive),
                  createdAt: nowMs,
                  updatedAt: nowMs,
                ),
              );
        } else {
          await (_db.update(
            _db.productVariants,
          )..where((v) => v.id.equals(variantId))).write(
            ProductVariantsCompanion(
              sku: Value(vSku),
              variantName: Value(vInput.variantName.trim()),
              attributesJson: Value(_trimToNull(vInput.attributesJson)),
              purchasePricePaisa: Value(vInput.purchasePricePaisa),
              sellingPricePaisa: Value(vInput.sellingPricePaisa),
              isActive: Value(vInput.isActive && input.isActive),
              updatedAt: Value(nowMs),
            ),
          );
        }

        // Insert barcodes (0 or more aliases allowed — manual products have none!)
        for (var i = 0; i < vInput.barcodes.length; i++) {
          final bc = vInput.barcodes[i];
          final codeVal = bc.value.trim();
          final sym = bc.symbology ?? BarcodeClassifier.classify(codeVal);
          await _db
              .into(_db.productBarcodes)
              .insert(
                ProductBarcodesCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  productId: productId,
                  variantId: variantId,
                  barcodeValue: codeVal,
                  barcodeType: Value(sym.code),
                  isPrimary: Value(bc.isPrimary || i == 0),
                  createdAt: nowMs,
                ),
              );
        }

        // Apply initial stock on create per assigned store cleanly inside TX.
        if (isCreate && input.trackInventory) {
          for (final entry in vInput.initialStockByStoreScaled.entries) {
            if (entry.value > 0) {
              await _applyStockDeltaTx(
                session: session,
                storeId: entry.key,
                productId: productId,
                variantId: variantId,
                movementType: StockMovementType.opening,
                baseDeltaScaled: entry.value,
                unitId: resolvedUnit.id,
                inputQtyScaled: entry.value,
                unitCostPaisa: vInput.purchasePricePaisa,
                sellingPricePaisa: vInput.sellingPricePaisa,
                trackBatchExpiry: input.trackBatchExpiry,
                batchNumber: _trimToNull(vInput.initialBatchNumber),
                expiryDateMs: vInput.initialExpiryDateMs,
                reasonCode: StockAdjustmentReason.openingStock.code,
                reasonNote: 'Initial product setup opening balance',
                nowMs: nowMs,
              );
            }
          }
        }
      }

      // Soft-delete removed variants that are no longer referenced in balances
      for (final old in existingVariants) {
        if (!keptVariantIds.contains(old.id)) {
          final nonZeroBal =
              await (_db.select(_db.inventoryBalances)..where(
                    (b) =>
                        b.variantId.equals(old.id) &
                        b.onHandQtyScaled.isBiggerThanValue(0),
                  ))
                  .get();
          if (nonZeroBal.isNotEmpty) {
            throw ValidationDomainException(
              'Cannot remove variant "${old.variantName}" while it holds stock',
            );
          }
          await (_db.update(
            _db.productVariants,
          )..where((v) => v.id.equals(old.id))).write(
            ProductVariantsCompanion(
              isActive: const Value(false),
              deletedAt: Value(nowMs),
              updatedAt: Value(nowMs),
            ),
          );
        }
      }

      // Synchronize product-specific unit conversions
      await (_db.delete(_db.productUnitConversions)..where(
            (c) =>
                c.businessId.equals(session.business.id) &
                c.productId.equals(productId),
          ))
          .go();
      for (final conv in input.unitConversions) {
        if (conv.unitId == resolvedUnit.id) {
          continue;
        }
        await _db
            .into(_db.productUnitConversions)
            .insert(
              ProductUnitConversionsCompanion.insert(
                id: _nextId(),
                businessId: session.business.id,
                productId: productId,
                unitId: conv.unitId,
                factorToBaseScaled: conv.factorToBaseScaled,
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      }

      // Synchronize store assignments across all business stores
      for (final store in businessStores) {
        final isAssigned = assignedStoreSet.contains(store.id);
        final existingAssign =
            await (_db.select(_db.productStoreAssignments)..where(
                  (a) =>
                      a.businessId.equals(session.business.id) &
                      a.productId.equals(productId) &
                      a.storeId.equals(store.id),
                ))
                .getSingleOrNull();
        if (existingAssign == null) {
          await _db
              .into(_db.productStoreAssignments)
              .insert(
                ProductStoreAssignmentsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  productId: productId,
                  storeId: store.id,
                  isAssigned: Value(isAssigned),
                  createdAt: nowMs,
                  updatedAt: nowMs,
                ),
              );
        } else {
          await (_db.update(
            _db.productStoreAssignments,
          )..where((a) => a.id.equals(existingAssign.id))).write(
            ProductStoreAssignmentsCompanion(
              isAssigned: Value(isAssigned),
              updatedAt: Value(nowMs),
            ),
          );
        }
      }

      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: isCreate ? 'PRODUCT_CREATED' : 'PRODUCT_UPDATED',
        entityType: 'product',
        entityId: productId,
        afterMap: <String, Object?>{
          'name': normalizedName,
          'primary_sku': primarySku,
          'vertical_type': input.verticalType.code,
          'variant_count': input.variants.length,
          'barcode_count': seenBarcodes.length,
          'assigned_stores': assignedStoreSet.toList(),
          'is_active': input.isActive,
        },
        outboxOpType: 'UPSERT_PRODUCT',
        nowMs: nowMs,
      );
    });

    final loaded = await getProductById(session: session, productId: productId);
    if (loaded == null) {
      throw const ValidationDomainException('Failed to reload saved product');
    }
    return loaded;
  }

  Future<void> setProductActiveStatus({
    required AuthenticatedStaffSession session,
    required String productId,
    required bool isActive,
  }) async {
    session.requirePermission(HishabPermission.catalogManage);
    final product =
        await (_db.select(_db.products)..where(
              (p) =>
                  p.id.equals(productId) &
                  p.businessId.equals(session.business.id) &
                  p.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (product == null) {
      throw const ValidationDomainException('Product not found');
    }
    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.products,
      )..where((p) => p.id.equals(productId))).write(
        ProductsCompanion(isActive: Value(isActive), updatedAt: Value(nowMs)),
      );
      await (_db.update(
            _db.productVariants,
          )..where((v) => v.productId.equals(productId) & v.deletedAt.isNull()))
          .write(
            ProductVariantsCompanion(
              isActive: Value(isActive),
              updatedAt: Value(nowMs),
            ),
          );
      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'PRODUCT_STATUS_CHANGED',
        entityType: 'product',
        entityId: productId,
        beforeMap: <String, Object?>{'is_active': product.isActive},
        afterMap: <String, Object?>{'is_active': isActive},
        outboxOpType: 'UPSERT_PRODUCT',
        nowMs: nowMs,
      );
    });
  }

  Future<ProductBarcodeEntity> addBarcodeAlias({
    required AuthenticatedStaffSession session,
    required String variantId,
    required String barcodeValue,
    BarcodeSymbology? symbology,
    bool isPrimary = false,
  }) async {
    if (!session.hasPermission(HishabPermission.catalogManage) &&
        !session.hasPermission(HishabPermission.catalogQuickBarcodeLink)) {
      throw const PermissionDeniedException(
        HishabPermission.catalogQuickBarcodeLink,
      );
    }
    final normalized = barcodeValue.trim();
    if (normalized.isEmpty) {
      throw const ValidationDomainException('Barcode cannot be empty');
    }

    final variant =
        await (_db.select(_db.productVariants)..where(
              (v) =>
                  v.id.equals(variantId) &
                  v.businessId.equals(session.business.id) &
                  v.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (variant == null) {
      throw const ValidationDomainException('Product variant not found');
    }

    final conflict =
        await (_db.select(_db.productBarcodes)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.barcodeValue.equals(normalized) &
                  b.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (conflict != null) {
      throw ValidationDomainException(
        'Barcode "$normalized" is already linked to a product in this business',
      );
    }

    final nowMs = _clockUtcMs();
    final barcodeId = _nextId();
    final resolvedSymbology =
        symbology ?? BarcodeClassifier.classify(normalized);

    await _db.transaction(() async {
      await _db
          .into(_db.productBarcodes)
          .insert(
            ProductBarcodesCompanion.insert(
              id: barcodeId,
              businessId: session.business.id,
              productId: variant.productId,
              variantId: variant.id,
              barcodeValue: normalized,
              barcodeType: Value(resolvedSymbology.code),
              isPrimary: Value(isPrimary),
              createdAt: nowMs,
            ),
          );

      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'BARCODE_ALIAS_LINKED',
        entityType: 'product_barcode',
        entityId: barcodeId,
        afterMap: <String, Object?>{
          'variant_id': variant.id,
          'barcode_value': normalized,
          'barcode_type': resolvedSymbology.code,
        },
        outboxOpType: 'UPSERT_PRODUCT_BARCODE',
        nowMs: nowMs,
      );
    });

    return ProductBarcodeEntity(
      id: barcodeId,
      businessId: session.business.id,
      productId: variant.productId,
      variantId: variant.id,
      barcodeValue: normalized,
      symbology: resolvedSymbology,
      isPrimary: isPrimary,
    );
  }

  Future<BarcodeLookupResult?> lookupByBarcode({
    required AuthenticatedStaffSession session,
    required String barcode,
    String? storeId,
  }) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    final normalized = barcode.trim();
    if (normalized.isEmpty) {
      return null;
    }

    final targetStoreId = storeId ?? session.activeStore.id;
    final bcRow =
        await (_db.select(_db.productBarcodes)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.barcodeValue.equals(normalized) &
                  b.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (bcRow == null) {
      return null;
    }

    final product = await getProductById(
      session: session,
      productId: bcRow.productId,
    );
    if (product == null) {
      return null;
    }
    final variant = product.variants.firstWhere(
      (v) => v.id == bcRow.variantId,
      orElse: () => product.variants.first,
    );
    final storeSummary = product.storeStocks
        .where((s) => s.storeId == targetStoreId)
        .firstOrNull;
    final variantBatches =
        storeSummary?.batches
            .where((b) => b.variantId == variant.id)
            .toList() ??
        const <ProductBatchBalanceEntity>[];

    return BarcodeLookupResult(
      product: product,
      variant: variant,
      matchedBarcode: ProductBarcodeEntity(
        id: bcRow.id,
        businessId: bcRow.businessId,
        productId: bcRow.productId,
        variantId: bcRow.variantId,
        barcodeValue: bcRow.barcodeValue,
        symbology: BarcodeSymbology.fromCode(bcRow.barcodeType),
        isPrimary: bcRow.isPrimary,
      ),
      storeOnHandScaled: storeSummary?.onHandQtyScaled ?? 0,
      batches: variantBatches,
    );
  }

  /// Adjusts inventory at store level inside an atomic transaction with
  /// mandatory reasons, unit conversion resolution, and batch/expiry validation.
  Future<StockAdjustmentResult> adjustStock({
    required AuthenticatedStaffSession session,
    required String storeId,
    required String variantId,
    required int inputQtyDeltaScaled,
    String? inputUnitId,
    required StockAdjustmentReason reason,
    required String reasonNote,
    String? batchNumber,
    int? expiryDateMs,
    int? manufactureDateMs,
    int? unitCostPaisa,
    int? sellingPricePaisa,
    String? idempotencyKey,
  }) async {
    session.requirePermission(HishabPermission.inventoryAdjust);
    if (inputQtyDeltaScaled == 0) {
      throw const ValidationDomainException(
        'Quantity adjustment cannot be zero',
      );
    }
    final trimmedNote = reasonNote.trim();
    if (trimmedNote.isEmpty) {
      throw const ValidationDomainException(
        'A descriptive adjustment reason is required',
      );
    }
    if (inputQtyDeltaScaled > 0 && !reason.allowsIncrease) {
      throw ValidationDomainException(
        'Reason "${reason.displayName}" is only valid for stock deductions',
      );
    }
    if (inputQtyDeltaScaled < 0 && !reason.allowsDecrease) {
      throw ValidationDomainException(
        'Reason "${reason.displayName}" is only valid for stock additions',
      );
    }
    if (!session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store',
      );
    }

    final storeRow =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.id.equals(storeId) &
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (storeRow == null) {
      throw const ValidationDomainException('Store not found in this business');
    }

    final variantRow =
        await (_db.select(_db.productVariants)..where(
              (v) =>
                  v.id.equals(variantId) &
                  v.businessId.equals(session.business.id) &
                  v.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (variantRow == null) {
      throw const ValidationDomainException('Product variant not found');
    }

    final productRow =
        await (_db.select(_db.products)..where(
              (p) =>
                  p.id.equals(variantRow.productId) &
                  p.businessId.equals(session.business.id) &
                  p.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (productRow == null) {
      throw const ValidationDomainException('Product not found');
    }
    if (!productRow.trackInventory) {
      throw const ValidationDomainException(
        'Stock tracking is disabled for this service/non-stock item',
      );
    }

    // Ensure store assignment is honored.
    final assignments =
        await (_db.select(_db.productStoreAssignments)..where(
              (a) =>
                  a.businessId.equals(session.business.id) &
                  a.productId.equals(productRow.id),
            ))
            .get();
    final targetAssign = assignments
        .where((a) => a.storeId == storeId)
        .firstOrNull;
    if (assignments.isNotEmpty &&
        (targetAssign == null || !targetAssign.isAssigned)) {
      throw ValidationDomainException(
        'Product "${productRow.name}" is not assigned to ${storeRow.name}',
      );
    }

    final normalizedIdemp = _trimToNull(idempotencyKey);
    if (normalizedIdemp != null) {
      final existingMove =
          await (_db.select(_db.stockMovements)..where(
                (m) =>
                    m.businessId.equals(session.business.id) &
                    m.idempotencyKey.equals(normalizedIdemp),
              ))
              .getSingleOrNull();
      if (existingMove != null) {
        return StockAdjustmentResult(
          movement: await _hydrateSingleMovement(
            session: session,
            row: existingMove,
          ),
          newStoreOnHandScaled: existingMove.balanceAfterScaled,
        );
      }
    }

    final factorScaled = await _resolveUnitConversionFactor(
      businessId: session.business.id,
      productId: productRow.id,
      productBaseUnitId: productRow.baseUnitId,
      inputUnitId: inputUnitId,
    );
    final baseDeltaScaled = UnitConversionCalculator.convertToBaseScaled(
      inputQtyScaled: inputQtyDeltaScaled,
      factorToBaseScaled: factorScaled,
    );
    if (baseDeltaScaled == 0) {
      throw const ValidationDomainException(
        'Converted quantity rounds to zero in base units',
      );
    }

    final normalizedBatch = _trimToNull(batchNumber);
    if (productRow.trackBatchExpiry && normalizedBatch == null) {
      throw const ValidationDomainException(
        'Batch number is required for batch/expiry-tracked pharmacy stock adjustments',
      );
    }

    final nowMs = _clockUtcMs();
    late StockMovementEntity movementEntity;
    late int newTotalStoreOnHand;
    ProductBatchBalanceEntity? batchBalance;

    await _db.transaction(() async {
      final movementType = baseDeltaScaled > 0
          ? (reason == StockAdjustmentReason.openingStock
                ? StockMovementType.opening
                : StockMovementType.adjustmentIn)
          : StockMovementType.adjustmentOut;

      final outcome = await _applyStockDeltaTx(
        session: session,
        storeId: storeId,
        productId: productRow.id,
        variantId: variantRow.id,
        movementType: movementType,
        baseDeltaScaled: baseDeltaScaled,
        unitId: inputUnitId ?? productRow.baseUnitId,
        inputQtyScaled: inputQtyDeltaScaled,
        unitCostPaisa: unitCostPaisa ?? variantRow.purchasePricePaisa,
        sellingPricePaisa: sellingPricePaisa ?? variantRow.sellingPricePaisa,
        trackBatchExpiry: productRow.trackBatchExpiry,
        batchNumber: normalizedBatch,
        expiryDateMs: expiryDateMs,
        manufactureDateMs: manufactureDateMs,
        reasonCode: reason.code,
        reasonNote: trimmedNote,
        idempotencyKey: normalizedIdemp,
        nowMs: nowMs,
      );
      movementEntity = outcome.movement;
      newTotalStoreOnHand = outcome.newStoreOnHandScaled;
      batchBalance = outcome.batchBalance;
    });

    return StockAdjustmentResult(
      movement: movementEntity,
      newStoreOnHandScaled: newTotalStoreOnHand,
      batchBalance: batchBalance,
    );
  }

  /// Transfers stock atomically between two stores inside a single SQLite TX.
  Future<(StockMovementEntity, StockMovementEntity)>
  transferStockBetweenStores({
    required AuthenticatedStaffSession session,
    required String fromStoreId,
    required String toStoreId,
    required String variantId,
    required int inputQtyScaled,
    String? inputUnitId,
    String? batchNumber,
    String? note,
  }) async {
    session.requirePermission(HishabPermission.inventoryTransfer);
    if (fromStoreId == toStoreId) {
      throw const ValidationDomainException(
        'Source and destination stores must be different',
      );
    }
    if (inputQtyScaled <= 0) {
      throw const ValidationDomainException(
        'Transfer quantity must be greater than zero',
      );
    }
    if (!session.canAccessStore(fromStoreId) ||
        !session.canAccessStore(toStoreId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user cannot access both transfer stores',
      );
    }

    final variantRow =
        await (_db.select(_db.productVariants)..where(
              (v) =>
                  v.id.equals(variantId) &
                  v.businessId.equals(session.business.id) &
                  v.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (variantRow == null) {
      throw const ValidationDomainException('Product variant not found');
    }
    final productRow =
        await (_db.select(_db.products)..where(
              (p) =>
                  p.id.equals(variantRow.productId) &
                  p.businessId.equals(session.business.id) &
                  p.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (productRow == null || !productRow.trackInventory) {
      throw const ValidationDomainException(
        'Inventory transfer requires a stock-tracked product',
      );
    }

    final normalizedBatch = _trimToNull(batchNumber);
    if (productRow.trackBatchExpiry && normalizedBatch == null) {
      throw const ValidationDomainException(
        'Select a batch number when transferring batch-tracked stock',
      );
    }

    final factorScaled = await _resolveUnitConversionFactor(
      businessId: session.business.id,
      productId: productRow.id,
      productBaseUnitId: productRow.baseUnitId,
      inputUnitId: inputUnitId,
    );
    final baseQtyScaled = UnitConversionCalculator.convertToBaseScaled(
      inputQtyScaled: inputQtyScaled,
      factorToBaseScaled: factorScaled,
    );
    final nowMs = _clockUtcMs();
    final transferRefId = _nextId();
    final effectiveNote = _trimToNull(note) ?? 'Inter-store stock transfer';

    late StockMovementEntity outMove;
    late StockMovementEntity inMove;

    await _db.transaction(() async {
      // Ensure destination store assignment exists cleanly.
      final destAssign =
          await (_db.select(_db.productStoreAssignments)..where(
                (a) =>
                    a.businessId.equals(session.business.id) &
                    a.productId.equals(productRow.id) &
                    a.storeId.equals(toStoreId),
              ))
              .getSingleOrNull();
      if (destAssign == null) {
        await _db
            .into(_db.productStoreAssignments)
            .insert(
              ProductStoreAssignmentsCompanion.insert(
                id: _nextId(),
                businessId: session.business.id,
                productId: productRow.id,
                storeId: toStoreId,
                isAssigned: const Value(true),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      } else if (!destAssign.isAssigned) {
        await (_db.update(
          _db.productStoreAssignments,
        )..where((a) => a.id.equals(destAssign.id))).write(
          ProductStoreAssignmentsCompanion(
            isAssigned: const Value(true),
            updatedAt: Value(nowMs),
          ),
        );
      }

      int? sourceExpiryMs;
      int? sourceMfgMs;
      if (normalizedBatch != null) {
        final srcBatch =
            await (_db.select(_db.productBatches)..where(
                  (b) =>
                      b.businessId.equals(session.business.id) &
                      b.storeId.equals(fromStoreId) &
                      b.variantId.equals(variantRow.id) &
                      b.batchNumber.equals(normalizedBatch),
                ))
                .getSingleOrNull();
        sourceExpiryMs = srcBatch?.expiryDate;
        sourceMfgMs = srcBatch?.manufactureDate;
      }

      final outRes = await _applyStockDeltaTx(
        session: session,
        storeId: fromStoreId,
        productId: productRow.id,
        variantId: variantRow.id,
        movementType: StockMovementType.transferOut,
        baseDeltaScaled: -baseQtyScaled,
        unitId: inputUnitId ?? productRow.baseUnitId,
        inputQtyScaled: -inputQtyScaled,
        unitCostPaisa: variantRow.purchasePricePaisa,
        trackBatchExpiry: productRow.trackBatchExpiry,
        batchNumber: normalizedBatch,
        reasonCode: StockAdjustmentReason.transfer.code,
        reasonNote: effectiveNote,
        referenceType: 'stock_transfer',
        referenceId: transferRefId,
        nowMs: nowMs,
      );

      final inRes = await _applyStockDeltaTx(
        session: session,
        storeId: toStoreId,
        productId: productRow.id,
        variantId: variantRow.id,
        movementType: StockMovementType.transferIn,
        baseDeltaScaled: baseQtyScaled,
        unitId: inputUnitId ?? productRow.baseUnitId,
        inputQtyScaled: inputQtyScaled,
        unitCostPaisa: variantRow.purchasePricePaisa,
        sellingPricePaisa: variantRow.sellingPricePaisa,
        trackBatchExpiry: productRow.trackBatchExpiry,
        batchNumber: normalizedBatch,
        expiryDateMs: sourceExpiryMs,
        manufactureDateMs: sourceMfgMs,
        reasonCode: StockAdjustmentReason.transfer.code,
        reasonNote: effectiveNote,
        referenceType: 'stock_transfer',
        referenceId: transferRefId,
        nowMs: nowMs,
      );

      outMove = outRes.movement;
      inMove = inRes.movement;
    });

    return (outMove, inMove);
  }

  Future<ProductAggregate?> getProductById({
    required AuthenticatedStaffSession session,
    required String productId,
  }) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    final all = await listProducts(session: session);
    for (final p in all) {
      if (p.id == productId) {
        return p;
      }
    }
    return null;
  }

  Future<List<ProductAggregate>> listProducts({
    required AuthenticatedStaffSession session,
    String? storeId,
    String? searchQuery,
    String? categoryId,
    String? supplierId,
    ProductVerticalType? verticalType,
    bool activeOnly = false,
    bool lowStockOnly = false,
  }) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    if (storeId != null && !session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store',
      );
    }
    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);
    final canViewStock = session.hasPermission(
      HishabPermission.inventoryViewStock,
    );

    final productRows =
        await (_db.select(_db.products)
              ..where((p) {
                var cond =
                    p.businessId.equals(session.business.id) &
                    p.deletedAt.isNull();
                if (activeOnly) {
                  cond = cond & p.isActive.equals(true);
                }
                if (categoryId != null) {
                  cond = cond & p.categoryId.equals(categoryId);
                }
                if (supplierId != null) {
                  cond = cond & p.supplierId.equals(supplierId);
                }
                if (verticalType != null) {
                  cond = cond & p.verticalType.equals(verticalType.code);
                }
                return cond;
              })
              ..orderBy([(p) => OrderingTerm.asc(p.name)]))
            .get();

    if (productRows.isEmpty) {
      return const <ProductAggregate>[];
    }

    final categories = {
      for (final c in await (_db.select(
        _db.productCategories,
      )..where((c) => c.businessId.equals(session.business.id))).get())
        c.id: _mapCategory(c),
    };
    final brands = {
      for (final b in await (_db.select(
        _db.productBrands,
      )..where((b) => b.businessId.equals(session.business.id))).get())
        b.id: _mapBrand(b),
    };
    final suppliers = {
      for (final s in await (_db.select(
        _db.productSuppliers,
      )..where((s) => s.businessId.equals(session.business.id))).get())
        s.id: _mapSupplier(s),
    };
    final units = {
      for (final u in await ensureDefaultUnits(session.business.id)) u.id: u,
    };

    final stores =
        await (_db.select(_db.stores)
              ..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.deletedAt.isNull(),
              )
              ..orderBy([
                (s) => OrderingTerm.desc(s.isDefault),
                (s) => OrderingTerm.asc(s.createdAt),
              ]))
            .get();
    final accessibleStores = stores
        .where((s) => session.canAccessStore(s.id))
        .toList();

    final variants =
        await (_db.select(_db.productVariants)
              ..where(
                (v) =>
                    v.businessId.equals(session.business.id) &
                    v.deletedAt.isNull(),
              )
              ..orderBy([(v) => OrderingTerm.asc(v.createdAt)]))
            .get();
    final barcodes =
        await (_db.select(_db.productBarcodes)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.deletedAt.isNull(),
            ))
            .get();
    final conversions =
        await (_db.select(_db.productUnitConversions)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.deletedAt.isNull(),
            ))
            .get();
    final assignments = await (_db.select(
      _db.productStoreAssignments,
    )..where((a) => a.businessId.equals(session.business.id))).get();

    final balances = canViewStock
        ? await (_db.select(
            _db.inventoryBalances,
          )..where((b) => b.businessId.equals(session.business.id))).get()
        : const <InventoryBalance>[];
    final batches = canViewStock
        ? await (_db.select(
            _db.productBatches,
          )..where((b) => b.businessId.equals(session.business.id))).get()
        : const <ProductBatche>[];

    final variantsByProduct = <String, List<ProductVariant>>{};
    for (final v in variants) {
      variantsByProduct.putIfAbsent(v.productId, () => []).add(v);
    }
    final barcodesByProduct = <String, List<ProductBarcodeEntity>>{};
    for (final b in barcodes) {
      barcodesByProduct
          .putIfAbsent(b.productId, () => [])
          .add(
            ProductBarcodeEntity(
              id: b.id,
              businessId: b.businessId,
              productId: b.productId,
              variantId: b.variantId,
              barcodeValue: b.barcodeValue,
              symbology: BarcodeSymbology.fromCode(b.barcodeType),
              isPrimary: b.isPrimary,
            ),
          );
    }
    final conversionsByProduct = <String, List<ProductUnitConversionEntity>>{};
    for (final c in conversions) {
      final u = units[c.unitId];
      if (u != null) {
        conversionsByProduct
            .putIfAbsent(c.productId, () => [])
            .add(
              ProductUnitConversionEntity(
                id: c.id,
                businessId: c.businessId,
                productId: c.productId,
                unitId: c.unitId,
                unitName: u.name,
                unitSymbol: u.symbol,
                factorToBaseScaled: c.factorToBaseScaled,
              ),
            );
      }
    }
    final assignsByProduct = <String, List<ProductStoreAssignment>>{};
    for (final a in assignments) {
      assignsByProduct.putIfAbsent(a.productId, () => []).add(a);
    }
    final batchesById = <String, ProductBatche>{
      for (final b in batches) b.id: b,
    };

    final balancesByStoreVariant = <String, List<InventoryBalance>>{};
    for (final bal in balances) {
      final key = '${bal.storeId}::${bal.variantId}';
      balancesByStoreVariant.putIfAbsent(key, () => []).add(bal);
    }

    final normalizedQuery = searchQuery?.trim().toLowerCase() ?? '';
    final results = <ProductAggregate>[];

    for (final pRow in productRows) {
      final pVariantsRaw = variantsByProduct[pRow.id] ?? const [];
      final pVariantEntities = pVariantsRaw.isNotEmpty
          ? pVariantsRaw
                .map(
                  (v) => ProductVariantEntity(
                    id: v.id,
                    businessId: v.businessId,
                    productId: v.productId,
                    sku: v.sku,
                    variantName: v.variantName,
                    attributesJson: v.attributesJson,
                    purchasePricePaisa: canViewCost
                        ? v.purchasePricePaisa
                        : null,
                    sellingPricePaisa: v.sellingPricePaisa,
                    isActive: v.isActive,
                  ),
                )
                .toList()
          : <ProductVariantEntity>[
              ProductVariantEntity(
                id: '${pRow.id}-default',
                businessId: pRow.businessId,
                productId: pRow.id,
                sku: pRow.sku,
                variantName: 'Default',
                purchasePricePaisa: canViewCost ? 0 : null,
                sellingPricePaisa: pRow.sellingPricePaisa,
                isActive: pRow.isActive,
              ),
            ];

      final pBarcodes =
          barcodesByProduct[pRow.id] ?? const <ProductBarcodeEntity>[];
      final pAssigns = assignsByProduct[pRow.id] ?? const [];
      final assignMap = <String, ProductStoreAssignment>{
        for (final a in pAssigns) a.storeId: a,
      };

      final assignedIds = pAssigns.isEmpty
          ? accessibleStores.map((s) => s.id).toList()
          : pAssigns.where((a) => a.isAssigned).map((a) => a.storeId).toList();

      final storeStockList = <ProductStoreStockSummary>[];
      for (final store in accessibleStores) {
        final assign = assignMap[store.id];
        final isAssigned = pAssigns.isEmpty
            ? true
            : (assign?.isAssigned ?? false);

        var storeOnHand = 0;
        var storeAlloc = 0;
        int? avgCost = canViewCost ? 0 : null;
        final batchEntities = <ProductBatchBalanceEntity>[];

        for (final v in pVariantEntities) {
          final rows =
              balancesByStoreVariant['${store.id}::${v.id}'] ?? const [];
          for (final bal in rows) {
            storeOnHand += bal.onHandQtyScaled;
            storeAlloc += bal.allocatedOfflineQtyScaled;
            if (canViewCost && bal.avgCostPaisa > 0) {
              avgCost = bal.avgCostPaisa;
            }
            if (bal.batchId != null) {
              final batchRow = batchesById[bal.batchId!];
              if (batchRow != null) {
                batchEntities.add(
                  ProductBatchBalanceEntity(
                    batchId: batchRow.id,
                    storeId: batchRow.storeId,
                    variantId: batchRow.variantId,
                    batchNumber: batchRow.batchNumber,
                    manufactureDateMs: batchRow.manufactureDate,
                    expiryDateMs: batchRow.expiryDate,
                    purchasePricePaisa: canViewCost
                        ? batchRow.purchasePricePaisa
                        : null,
                    sellingPricePaisa: batchRow.sellingPricePaisa,
                    onHandQtyScaled: bal.onHandQtyScaled,
                  ),
                );
              }
            }
          }
        }

        batchEntities.sort((a, b) {
          final aExp = a.expiryDateMs ?? 0x7FFFFFFFFFFFFFFF;
          final bExp = b.expiryDateMs ?? 0x7FFFFFFFFFFFFFFF;
          return aExp.compareTo(bExp);
        });

        storeStockList.add(
          ProductStoreStockSummary(
            storeId: store.id,
            storeName: store.name,
            storeCode: store.code,
            isAssigned: isAssigned,
            onHandQtyScaled: storeOnHand,
            allocatedOfflineQtyScaled: storeAlloc,
            minStockOverrideScaled: assign?.minStockOverrideScaled,
            avgCostPaisa: avgCost,
            batches: batchEntities,
          ),
        );
      }

      final brand = pRow.brandId != null ? brands[pRow.brandId!] : null;
      final category = pRow.categoryId != null
          ? categories[pRow.categoryId!]
          : null;
      final supplier = pRow.supplierId != null
          ? suppliers[pRow.supplierId!]
          : null;
      final baseUnit = pRow.baseUnitId != null ? units[pRow.baseUnitId!] : null;

      final aggregate = ProductAggregate(
        id: pRow.id,
        businessId: pRow.businessId,
        name: pRow.name,
        primarySku: pRow.sku,
        brand: brand,
        category: category,
        supplier: supplier,
        baseUnit: baseUnit,
        genericName: pRow.genericName,
        verticalType: ProductVerticalType.fromCode(pRow.verticalType),
        trackInventory: pRow.trackInventory,
        trackBatchExpiry: pRow.trackBatchExpiry,
        lowStockThresholdScaled: pRow.lowStockThresholdScaled,
        imagePath: pRow.imagePath,
        description: pRow.description,
        isActive: pRow.isActive,
        variants: pVariantEntities,
        barcodes: pBarcodes,
        unitConversions:
            conversionsByProduct[pRow.id] ??
            const <ProductUnitConversionEntity>[],
        assignedStoreIds: assignedIds,
        storeStocks: storeStockList,
        createdAtMs: pRow.createdAt,
        updatedAtMs: pRow.updatedAt,
      );

      if (storeId != null && !aggregate.assignedStoreIds.contains(storeId)) {
        continue;
      }
      if (lowStockOnly &&
          !aggregate.isLowStockForStore(storeId ?? session.activeStore.id)) {
        continue;
      }
      if (normalizedQuery.isNotEmpty) {
        final haystack = <String>[
          aggregate.name.toLowerCase(),
          aggregate.primarySku.toLowerCase(),
          if (aggregate.genericName != null)
            aggregate.genericName!.toLowerCase(),
          if (aggregate.brand != null) aggregate.brand!.name.toLowerCase(),
          if (aggregate.category != null)
            aggregate.category!.name.toLowerCase(),
          ...aggregate.variants.map((v) => v.sku.toLowerCase()),
          ...aggregate.variants.map((v) => v.variantName.toLowerCase()),
          ...aggregate.barcodes.map((b) => b.barcodeValue.toLowerCase()),
        ];
        if (!haystack.any((h) => h.contains(normalizedQuery))) {
          continue;
        }
      }

      results.add(aggregate);
    }

    return results;
  }

  Future<List<StockMovementEntity>> listStockMovements({
    required AuthenticatedStaffSession session,
    String? storeId,
    String? variantId,
    int limit = 100,
  }) async {
    session.requirePermission(HishabPermission.inventoryViewStock);
    if (storeId != null && !session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store',
      );
    }
    final rows =
        await (_db.select(_db.stockMovements)
              ..where((m) {
                var cond = m.businessId.equals(session.business.id);
                if (storeId != null) {
                  cond = cond & m.storeId.equals(storeId);
                }
                if (variantId != null) {
                  cond = cond & m.variantId.equals(variantId);
                }
                return cond;
              })
              ..orderBy([
                (m) => OrderingTerm.desc(m.createdAt),
                (m) => OrderingTerm(
                  expression: const CustomExpression<int>('rowid'),
                  mode: OrderingMode.desc,
                ),
              ])
              ..limit(limit))
            .get();

    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);
    final stores = {
      for (final s in await (_db.select(
        _db.stores,
      )..where((s) => s.businessId.equals(session.business.id))).get())
        s.id: s,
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
    final batches = {
      for (final b in await (_db.select(
        _db.productBatches,
      )..where((b) => b.businessId.equals(session.business.id))).get())
        b.id: b,
    };
    final units = {
      for (final u in await ensureDefaultUnits(session.business.id)) u.id: u,
    };
    final users = {
      for (final u in await (_db.select(
        _db.staffUsers,
      )..where((u) => u.businessId.equals(session.business.id))).get())
        u.id: u,
    };

    return rows.where((m) => session.canAccessStore(m.storeId)).map((m) {
      final v = variants[m.variantId];
      final p = v != null ? products[v.productId] : null;
      final s = stores[m.storeId];
      final b = m.batchId != null ? batches[m.batchId!] : null;
      final u = m.unitId != null ? units[m.unitId!] : null;
      final actor = users[m.actorUserId];
      return StockMovementEntity(
        id: m.id,
        businessId: m.businessId,
        storeId: m.storeId,
        storeName: s?.name ?? m.storeId,
        deviceId: m.deviceId,
        productId: p?.id ?? '',
        productName: p?.name ?? 'Product',
        variantId: m.variantId,
        variantName: v?.variantName ?? 'Default',
        sku: v?.sku ?? '',
        batchId: m.batchId,
        batchNumber: b?.batchNumber,
        movementType: StockMovementType.fromCode(m.movementType),
        qtyDeltaScaled: m.qtyDeltaScaled,
        unitSymbol: u?.symbol,
        inputQtyScaled: m.inputQtyScaled,
        unitCostPaisa: canViewCost ? m.unitCostPaisa : null,
        balanceAfterScaled: m.balanceAfterScaled,
        reasonCode: m.reasonCode,
        reasonNote: m.reasonNote,
        actorUserId: m.actorUserId,
        actorName: actor?.fullName,
        createdAtMs: m.createdAt,
      );
    }).toList();
  }

  Future<List<LowStockAlertItem>> listLowStockAlerts({
    required AuthenticatedStaffSession session,
    String? storeId,
  }) async {
    session.requirePermission(HishabPermission.inventoryViewStock);
    if (storeId != null && !session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store',
      );
    }
    final products = await listProducts(
      session: session,
      storeId: storeId,
      activeOnly: true,
    );
    final alerts = <LowStockAlertItem>[];

    for (final p in products) {
      if (!p.trackInventory) continue;
      for (final s in p.storeStocks) {
        if (storeId != null && s.storeId != storeId) continue;
        if (!s.isAssigned) continue;
        final threshold = s.minStockOverrideScaled ?? p.lowStockThresholdScaled;
        if (threshold > 0 && s.onHandQtyScaled <= threshold) {
          alerts.add(
            LowStockAlertItem(
              productId: p.id,
              productName: p.name,
              primarySku: p.primarySku,
              storeId: s.storeId,
              storeName: s.storeName,
              unitSymbol: p.baseUnit?.symbol ?? 'pcs',
              onHandQtyScaled: s.onHandQtyScaled,
              minStockThresholdScaled: threshold,
              supplierName: p.supplier?.name,
            ),
          );
        }
      }
    }
    return alerts;
  }

  Future<List<ExpiryAlertItem>> listExpiryAlerts({
    required AuthenticatedStaffSession session,
    String? storeId,
    int withinDays = 30,
  }) async {
    session.requirePermission(HishabPermission.inventoryViewStock);
    if (storeId != null && !session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user does not have access to this store',
      );
    }
    final nowMs = _clockUtcMs();
    final cutoffMs = nowMs + (withinDays * Duration.millisecondsPerDay);
    final products = await listProducts(session: session, storeId: storeId);
    final alerts = <ExpiryAlertItem>[];

    for (final p in products) {
      if (!p.trackBatchExpiry || !p.isActive) continue;
      for (final s in p.storeStocks) {
        if (storeId != null && s.storeId != storeId) continue;
        for (final batch in s.batches) {
          if (batch.onHandQtyScaled <= 0 || batch.expiryDateMs == null) {
            continue;
          }
          if (batch.expiryDateMs! <= cutoffMs) {
            final v = p.variants.firstWhere(
              (vr) => vr.id == batch.variantId,
              orElse: () => p.variants.first,
            );
            final daysLeft =
                ((batch.expiryDateMs! - nowMs) / Duration.millisecondsPerDay)
                    .floor();
            alerts.add(
              ExpiryAlertItem(
                productId: p.id,
                productName: p.name,
                genericName: p.genericName,
                variantId: v.id,
                variantName: v.variantName,
                sku: v.sku,
                storeId: s.storeId,
                storeName: s.storeName,
                batchId: batch.batchId,
                batchNumber: batch.batchNumber,
                expiryDateMs: batch.expiryDateMs!,
                onHandQtyScaled: batch.onHandQtyScaled,
                unitSymbol: p.baseUnit?.symbol ?? 'pcs',
                isExpired: batch.expiryDateMs! <= nowMs,
                daysRemaining: daysLeft,
              ),
            );
          }
        }
      }
    }
    alerts.sort((a, b) => a.expiryDateMs.compareTo(b.expiryDateMs));
    return alerts;
  }

  Future<StockAdjustmentResult> _applyStockDeltaTx({
    required AuthenticatedStaffSession session,
    required String storeId,
    required String productId,
    required String variantId,
    required StockMovementType movementType,
    required int baseDeltaScaled,
    required String? unitId,
    required int inputQtyScaled,
    required int unitCostPaisa,
    int? sellingPricePaisa,
    required bool trackBatchExpiry,
    String? batchNumber,
    int? expiryDateMs,
    int? manufactureDateMs,
    String? reasonCode,
    String? reasonNote,
    String? referenceType,
    String? referenceId,
    String? idempotencyKey,
    required int nowMs,
  }) async {
    String? batchId;
    ProductBatchBalanceEntity? resultingBatch;
    if (trackBatchExpiry && batchNumber != null) {
      final existingBatch =
          await (_db.select(_db.productBatches)..where(
                (b) =>
                    b.businessId.equals(session.business.id) &
                    b.storeId.equals(storeId) &
                    b.variantId.equals(variantId) &
                    b.batchNumber.equals(batchNumber),
              ))
              .getSingleOrNull();

      if (existingBatch == null) {
        if (baseDeltaScaled < 0) {
          throw InsufficientStockException(
            'Batch "$batchNumber" has no available stock in this store',
            availableScaled: 0,
            requestedScaled: -baseDeltaScaled,
          );
        }
        batchId = _nextId();
        await _db
            .into(_db.productBatches)
            .insert(
              ProductBatchesCompanion.insert(
                id: batchId,
                businessId: session.business.id,
                storeId: storeId,
                variantId: variantId,
                batchNumber: batchNumber,
                manufactureDate: Value(manufactureDateMs),
                expiryDate: Value(expiryDateMs),
                purchasePricePaisa: Value(unitCostPaisa),
                sellingPricePaisa: Value(sellingPricePaisa),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      } else {
        batchId = existingBatch.id;
        if (expiryDateMs != null && existingBatch.expiryDate == null) {
          await (_db.update(
            _db.productBatches,
          )..where((b) => b.id.equals(batchId!))).write(
            ProductBatchesCompanion(
              expiryDate: Value(expiryDateMs),
              updatedAt: Value(nowMs),
            ),
          );
        }
      }
    }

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

    final baseVersionBefore = existingBal?.version ?? 0;
    final balanceKey = '$storeId|$variantId|$batchKey';
    final currentOnHand = existingBal?.onHandQtyScaled ?? 0;
    final currentAlloc = existingBal?.allocatedOfflineQtyScaled ?? 0;
    final newOnHand = currentOnHand + baseDeltaScaled;

    if (newOnHand < 0) {
      throw InsufficientStockException(
        'Insufficient stock for adjustment (available: '
        '${UnitConversionCalculator.formatScaledQty(currentOnHand)}, '
        'requested deduction: '
        '${UnitConversionCalculator.formatScaledQty(-baseDeltaScaled)})',
        availableScaled: currentOnHand,
        requestedScaled: -baseDeltaScaled,
      );
    }
    if (newOnHand < currentAlloc) {
      throw InsufficientStockException(
        'Cannot reduce stock below offline allocated reserve '
        '(${UnitConversionCalculator.formatScaledQty(currentAlloc)})',
        availableScaled: currentOnHand - currentAlloc,
        requestedScaled: -baseDeltaScaled,
      );
    }

    final newAvgCost = (baseDeltaScaled > 0 && unitCostPaisa > 0)
        ? (currentOnHand <= 0
              ? unitCostPaisa
              : (((currentOnHand *
                                (existingBal?.avgCostPaisa ?? unitCostPaisa)) +
                            (baseDeltaScaled * unitCostPaisa)) /
                        newOnHand)
                    .round())
        : (existingBal?.avgCostPaisa ?? unitCostPaisa);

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
              onHandQtyScaled: Value(newOnHand),
              allocatedOfflineQtyScaled: const Value(0),
              avgCostPaisa: Value(newAvgCost),
              version: const Value(1),
              updatedAt: nowMs,
            ),
          );
    } else {
      await (_db.update(
        _db.inventoryBalances,
      )..where((b) => b.id.equals(existingBal.id))).write(
        InventoryBalancesCompanion(
          onHandQtyScaled: Value(newOnHand),
          avgCostPaisa: Value(newAvgCost),
          version: Value(existingBal.version + 1),
          updatedAt: Value(nowMs),
        ),
      );
    }

    final allStoreVariantBals =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variantId),
            ))
            .get();
    final totalStoreOnHand = allStoreVariantBals.fold<int>(
      0,
      (sum, row) => sum + row.onHandQtyScaled,
    );

    final movementId = _nextId();
    await _db
        .into(_db.stockMovements)
        .insert(
          StockMovementsCompanion.insert(
            id: movementId,
            businessId: session.business.id,
            storeId: storeId,
            deviceId: session.device.id,
            variantId: variantId,
            batchId: Value(batchId),
            movementType: movementType.code,
            qtyDeltaScaled: baseDeltaScaled,
            unitId: Value(unitId),
            inputQtyScaled: inputQtyScaled,
            unitCostPaisa: Value(unitCostPaisa),
            balanceAfterScaled: totalStoreOnHand,
            reasonCode: Value(reasonCode),
            reasonNote: Value(reasonNote),
            referenceType: Value(referenceType),
            referenceId: Value(referenceId),
            actorUserId: session.staffUser.id,
            idempotencyKey: Value(idempotencyKey),
            createdAt: nowMs,
          ),
        );

    await _ledgerWriter.appendAuditAndOutboxTx(
      businessId: session.business.id,
      storeId: storeId,
      deviceId: session.device.id,
      actorUserId: session.staffUser.id,
      actionCode: 'STOCK_ADJUSTED',
      entityType: 'stock_movement',
      entityId: movementId,
      beforeMap: <String, Object?>{'balance_scaled': currentOnHand},
      afterMap: <String, Object?>{
        'variant_id': variantId,
        'batch_id': batchId,
        'movement_type': movementType.code,
        'qty_delta_scaled': baseDeltaScaled,
        'balance_after_scaled': totalStoreOnHand,
      },
      reason: reasonNote,
      outboxOpType: 'COMMIT_STOCK_MOVEMENT',
      outboxIdempotencyKey: idempotencyKey != null
          ? '$idempotencyKey:outbox'
          : null,
      expectedVersionsMap: <String, int>{balanceKey: baseVersionBefore},
      outboxPayloadMap: <String, Object?>{
        'movement_id': movementId,
        'store_id': storeId,
        'product_id': productId,
        'variant_id': variantId,
        'batch_id': batchId,
        'batch_key': batchKey,
        'batch_number': batchNumber,
        'expiry_date_ms': expiryDateMs,
        'manufacture_date_ms': manufactureDateMs,
        'movement_type': movementType.code,
        'qty_delta_scaled': baseDeltaScaled,
        'unit_id': unitId,
        'input_qty_scaled': inputQtyScaled,
        'unit_cost_paisa': unitCostPaisa,
        'reason_code': reasonCode,
        'reason_note': reasonNote,
        'reference_type': referenceType,
        'reference_id': referenceId,
        'expected_base_version': baseVersionBefore,
        'balance_key': balanceKey,
        'balance_after_scaled': totalStoreOnHand,
      },
      nowMs: nowMs,
    );

    if (batchId != null) {
      final batchRow = await (_db.select(
        _db.productBatches,
      )..where((b) => b.id.equals(batchId!))).getSingle();
      resultingBatch = ProductBatchBalanceEntity(
        batchId: batchRow.id,
        storeId: batchRow.storeId,
        variantId: batchRow.variantId,
        batchNumber: batchRow.batchNumber,
        manufactureDateMs: batchRow.manufactureDate,
        expiryDateMs: batchRow.expiryDate,
        purchasePricePaisa:
            session.hasPermission(HishabPermission.catalogViewCost)
            ? batchRow.purchasePricePaisa
            : null,
        sellingPricePaisa: batchRow.sellingPricePaisa,
        onHandQtyScaled: newOnHand,
      );
    }

    final moveRow = await (_db.select(
      _db.stockMovements,
    )..where((m) => m.id.equals(movementId))).getSingle();
    final moveEntity = await _hydrateSingleMovement(
      session: session,
      row: moveRow,
    );

    return StockAdjustmentResult(
      movement: moveEntity,
      newStoreOnHandScaled: totalStoreOnHand,
      batchBalance: resultingBatch,
    );
  }

  Future<int> _resolveUnitConversionFactor({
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

    // 1. Product-specific conversion (e.g. 1 Box = 10 Strips for this medicine)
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

    // 2. Unit-level conversion (e.g. 1 Dozen = 12 pcs, or 1 g = 0.001 kg)
    final units = await ensureDefaultUnits(businessId);
    final byId = <String, MeasureUnitEntity>{for (final u in units) u.id: u};
    final inUnit = byId[inputUnitId];
    final baseUnit = byId[productBaseUnitId];
    if (inUnit == null || baseUnit == null) {
      throw const ValidationDomainException('Unit not found');
    }

    if (inUnit.baseUnitId == baseUnit.id) {
      return inUnit.conversionFactorScaled;
    }
    if (baseUnit.baseUnitId == inUnit.id) {
      return ((ScaledQty.scale * ScaledQty.scale) /
              baseUnit.conversionFactorScaled)
          .round();
    }
    // 2-hop share via common parent unit (e.g. g -> kg vs Box -> kg)
    if (inUnit.baseUnitId != null && inUnit.baseUnitId == baseUnit.baseUnitId) {
      return ((inUnit.conversionFactorScaled * ScaledQty.scale) /
              baseUnit.conversionFactorScaled)
          .round();
    }

    throw ValidationDomainException(
      'No conversion rule defined between ${inUnit.symbol} and ${baseUnit.symbol}',
    );
  }

  Future<StockMovementEntity> _hydrateSingleMovement({
    required AuthenticatedStaffSession session,
    required StockMovement row,
  }) async {
    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);
    final store = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(row.storeId))).getSingleOrNull();
    final variant = await (_db.select(
      _db.productVariants,
    )..where((v) => v.id.equals(row.variantId))).getSingleOrNull();
    final product = variant != null
        ? await (_db.select(
            _db.products,
          )..where((p) => p.id.equals(variant.productId))).getSingleOrNull()
        : null;
    final batch = row.batchId != null
        ? await (_db.select(
            _db.productBatches,
          )..where((b) => b.id.equals(row.batchId!))).getSingleOrNull()
        : null;
    final unit = row.unitId != null
        ? await (_db.select(
            _db.measureUnits,
          )..where((u) => u.id.equals(row.unitId!))).getSingleOrNull()
        : null;

    return StockMovementEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      storeName: store?.name ?? row.storeId,
      deviceId: row.deviceId,
      productId: product?.id ?? '',
      productName: product?.name ?? 'Product',
      variantId: row.variantId,
      variantName: variant?.variantName ?? 'Default',
      sku: variant?.sku ?? '',
      batchId: row.batchId,
      batchNumber: batch?.batchNumber,
      movementType: StockMovementType.fromCode(row.movementType),
      qtyDeltaScaled: row.qtyDeltaScaled,
      unitSymbol: unit?.symbol,
      inputQtyScaled: row.inputQtyScaled,
      unitCostPaisa: canViewCost ? row.unitCostPaisa : null,
      balanceAfterScaled: row.balanceAfterScaled,
      reasonCode: row.reasonCode,
      reasonNote: row.reasonNote,
      actorUserId: row.actorUserId,
      actorName: session.staffUser.fullName,
      createdAtMs: row.createdAt,
    );
  }

  Future<List<MeasureUnitEntity>> _loadUnitsForBusiness(
    String businessId,
  ) async {
    final rows =
        await (_db.select(_db.measureUnits)
              ..where(
                (u) => u.businessId.equals(businessId) & u.deletedAt.isNull(),
              )
              ..orderBy([
                (u) => OrderingTerm.desc(u.isSystemDefault),
                (u) => OrderingTerm.asc(u.name),
              ]))
            .get();
    return rows.map(_mapUnit).toList();
  }

  Future<MeasureUnitEntity> _resolveOrCreateUnitTx({
    required AuthenticatedStaffSession session,
    String? unitId,
    String? unitName,
    String? unitSymbol,
    required int nowMs,
  }) async {
    final units = await _loadUnitsForBusiness(session.business.id);
    if (unitId != null) {
      final found = units.where((u) => u.id == unitId).firstOrNull;
      if (found == null) {
        throw const ValidationDomainException('Selected unit not found');
      }
      return found;
    }
    final cleanName = _trimToNull(unitName);
    final cleanSymbol = _trimToNull(unitSymbol);
    if (cleanName == null && cleanSymbol == null) {
      return units.firstWhere(
        (u) => u.symbol.toLowerCase() == 'pcs',
        orElse: () => units.first,
      );
    }

    final existing = units.where((u) {
      if (cleanSymbol != null &&
          u.symbol.toLowerCase() == cleanSymbol.toLowerCase()) {
        return true;
      }
      if (cleanName != null &&
          u.name.toLowerCase() == cleanName.toLowerCase()) {
        return true;
      }
      return false;
    }).firstOrNull;
    if (existing != null) {
      return existing;
    }

    final newId = _nextId();
    final finalName = cleanName ?? cleanSymbol!;
    final finalSymbol = cleanSymbol ?? cleanName!;
    await _db
        .into(_db.measureUnits)
        .insert(
          MeasureUnitsCompanion.insert(
            id: newId,
            businessId: session.business.id,
            name: finalName,
            symbol: finalSymbol,
            isFractional: const Value(true),
            isSystemDefault: const Value(false),
            conversionFactorScaled: const Value(ScaledQty.scale),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    return MeasureUnitEntity(
      id: newId,
      businessId: session.business.id,
      name: finalName,
      symbol: finalSymbol,
      isFractional: true,
      isSystemDefault: false,
    );
  }

  Future<CategoryEntity> _resolveOrCreateCategoryTx({
    required AuthenticatedStaffSession session,
    required String name,
    String? parentId,
    required int nowMs,
  }) async {
    final normalized = name.trim();
    final existing =
        await (_db.select(_db.productCategories)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.deletedAt.isNull(),
            ))
            .get();
    final match = existing
        .where((c) => c.name.toLowerCase() == normalized.toLowerCase())
        .firstOrNull;
    if (match != null) {
      return _mapCategory(match);
    }
    final id = _nextId();
    await _db
        .into(_db.productCategories)
        .insert(
          ProductCategoriesCompanion.insert(
            id: id,
            businessId: session.business.id,
            parentId: Value(parentId),
            name: normalized,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    return CategoryEntity(
      id: id,
      businessId: session.business.id,
      parentId: parentId,
      name: normalized,
    );
  }

  Future<BrandEntity> _resolveOrCreateBrandTx({
    required AuthenticatedStaffSession session,
    required String name,
    required int nowMs,
  }) async {
    final normalized = name.trim();
    final existing =
        await (_db.select(_db.productBrands)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.deletedAt.isNull(),
            ))
            .get();
    final match = existing
        .where((b) => b.name.toLowerCase() == normalized.toLowerCase())
        .firstOrNull;
    if (match != null) {
      return _mapBrand(match);
    }
    final id = _nextId();
    await _db
        .into(_db.productBrands)
        .insert(
          ProductBrandsCompanion.insert(
            id: id,
            businessId: session.business.id,
            name: normalized,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    return BrandEntity(
      id: id,
      businessId: session.business.id,
      name: normalized,
    );
  }

  Future<SupplierSummary> _resolveOrCreateSupplierTx({
    required AuthenticatedStaffSession session,
    required String name,
    String? contactPerson,
    String? phone,
    String? address,
    required int nowMs,
  }) async {
    final normalized = name.trim();
    final existing =
        await (_db.select(_db.productSuppliers)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .get();
    final match = existing
        .where((s) => s.name.toLowerCase() == normalized.toLowerCase())
        .firstOrNull;
    if (match != null) {
      return _mapSupplier(match);
    }
    final id = _nextId();
    await _db
        .into(_db.productSuppliers)
        .insert(
          ProductSuppliersCompanion.insert(
            id: id,
            businessId: session.business.id,
            name: normalized,
            contactPerson: Value(_trimToNull(contactPerson)),
            phone: Value(_trimToNull(phone)),
            address: Value(_trimToNull(address)),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    return SupplierSummary(
      id: id,
      businessId: session.business.id,
      name: normalized,
      contactPerson: _trimToNull(contactPerson),
      phone: _trimToNull(phone),
      address: _trimToNull(address),
    );
  }

  CategoryEntity _mapCategory(ProductCategory row) => CategoryEntity(
    id: row.id,
    businessId: row.businessId,
    parentId: row.parentId,
    name: row.name,
    sortOrder: row.sortOrder,
  );

  BrandEntity _mapBrand(ProductBrand row) =>
      BrandEntity(id: row.id, businessId: row.businessId, name: row.name);

  SupplierSummary _mapSupplier(ProductSupplier row) => SupplierSummary(
    id: row.id,
    businessId: row.businessId,
    name: row.name,
    contactPerson: row.contactPerson,
    phone: row.phone,
    address: row.address,
  );

  MeasureUnitEntity _mapUnit(MeasureUnit row) => MeasureUnitEntity(
    id: row.id,
    businessId: row.businessId,
    name: row.name,
    symbol: row.symbol,
    isFractional: row.isFractional,
    isSystemDefault: row.isSystemDefault,
    baseUnitId: row.baseUnitId,
    conversionFactorScaled: row.conversionFactorScaled,
  );
}
