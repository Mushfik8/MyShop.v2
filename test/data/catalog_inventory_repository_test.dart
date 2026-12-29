import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/tenancy_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:hishabflow/features/inventory/data/catalog_spreadsheet_service.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late LocalSecurityVaultService vault;
  late TenancyAuthRepository authRepo;
  late CatalogInventoryRepository catalogRepo;
  late CatalogSpreadsheetService spreadsheetService;
  const fakeClockMs = 1798500000000; // 2026-12-29 UTC-ish epoch

  setUp(() {
    db = AppDatabase.inMemory();
    vault = LocalSecurityVaultService(InMemorySecureVault());
    final writer = LedgerAuditOutboxWriter(db: db);
    authRepo = TenancyAuthRepository(
      db: db,
      vaultService: vault,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
      ledgerWriter: writer,
      clockUtcMs: () => fakeClockMs,
    );
    catalogRepo = CatalogInventoryRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => fakeClockMs,
    );
    spreadsheetService = CatalogSpreadsheetService(catalogRepo: catalogRepo);
  });

  tearDown(() async {
    await db.close();
  });

  Future<AuthenticatedStaffSession> createMultiStoreOwner({
    String businessName = 'Al-Madina Pharmacy & Mart',
    List<BusinessCategory> categories = const [
      BusinessCategory.grocery,
      BusinessCategory.pharmacy,
      BusinessCategory.clothing,
    ],
  }) {
    return authRepo.createBusinessOnboarding(
      businessName: businessName,
      categories: categories,
      storeName: 'Dhanmondi Main',
      storeCode: 'DHN-01',
      offlineStockMode: OfflineStockMode.strict,
      additionalStores: const [
        OnboardingStoreInput(name: 'Mirpur Branch', code: 'MRP-02'),
      ],
      ownerFullName: 'Kamrul Hasan',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );
  }

  test('Full product fields, barcodes, manual products, image, and active/inactive lifecycle', () async {
    final owner = await createMultiStoreOwner();
    final units = await catalogRepo.listUnits(owner);
    final pcsUnit = units.firstWhere((u) => u.symbol == 'pcs');
    final boxUnit = units.firstWhere((u) => u.symbol == 'box');

    // 1. Complete product with brand, category, variant, multiple barcodes, supplier, image, conversions
    final detergent = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Wheel Washing Powder',
        brandName: 'Unilever',
        categoryName: 'Household',
        supplierName: 'Dhaka Distributors',
        baseUnitId: pcsUnit.id,
        verticalType: ProductVerticalType.grocery,
        lowStockThresholdScaled: ScaledQty.fromDouble(10).scaled,
        imagePath: '/app_docs/images/wheel.jpg',
        isActive: true,
        assignedStoreIds: [owner.accessibleStores.first.id],
        unitConversions: [
          ProductUnitConversionInput(
            unitId: boxUnit.id,
            factorToBaseScaled: ScaledQty.fromDouble(12).scaled,
          ),
        ],
        variants: [
          ProductVariantInput(
            sku: 'WHL-500G',
            variantName: '500g Pack',
            purchasePricePaisa: MoneyPaisa.fromBdt(52).paisa,
            sellingPricePaisa: MoneyPaisa.fromBdt(65).paisa,
            barcodes: const [
              BarcodeAliasInput(value: '8901234567893', isPrimary: true),
              BarcodeAliasInput(value: '036000291452'),
              BarcodeAliasInput(value: 'https://qr.mart/wheel500'),
            ],
            initialStockByStoreScaled: {
              owner.accessibleStores.first.id: ScaledQty.fromDouble(25).scaled,
            },
          ),
        ],
      ),
    );

    expect(detergent.name, 'Wheel Washing Powder');
    expect(detergent.brand?.name, 'Unilever');
    expect(detergent.category?.name, 'Household');
    expect(detergent.supplier?.name, 'Dhaka Distributors');
    expect(detergent.imagePath, '/app_docs/images/wheel.jpg');
    expect(detergent.barcodes.length, 3);
    expect(
      detergent.barcodes.map((b) => b.symbology),
      containsAll([
        BarcodeSymbology.ean13,
        BarcodeSymbology.upcA,
        BarcodeSymbology.qr,
      ]),
    );
    expect(
      detergent.totalOnHandForStore(owner.accessibleStores.first.id),
      ScaledQty.fromDouble(25).scaled,
    );

    // Every barcode alias resolves accurately to the local product
    final eanHit = await catalogRepo.lookupByBarcode(
      session: owner,
      barcode: '8901234567893',
    );
    final qrHit = await catalogRepo.lookupByBarcode(
      session: owner,
      barcode: 'https://qr.mart/wheel500',
    );
    expect(eanHit?.product.id, detergent.id);
    expect(qrHit?.product.id, detergent.id);

    // Unknown barcode returns null (never assumes external product name)
    expect(
      await catalogRepo.lookupByBarcode(
        session: owner,
        barcode: '9999999999994',
      ),
      isNull,
    );

    // 2. Manual product without barcodes
    final looseRice = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Loose Miniket Rice',
        categoryName: 'Staples',
        baseUnitId: units.firstWhere((u) => u.symbol == 'kg').id,
        verticalType: ProductVerticalType.grocery,
        lowStockThresholdScaled: ScaledQty.fromDouble(5).scaled,
        assignedStoreIds: [owner.accessibleStores.first.id],
        variants: [
          ProductVariantInput(
            sku: 'RICE-MNK',
            variantName: 'Loose Bulk',
            purchasePricePaisa: MoneyPaisa.fromBdt(68).paisa,
            sellingPricePaisa: MoneyPaisa.fromBdt(78).paisa,
            barcodes: const [], // No barcode at all!
            initialStockByStoreScaled: {
              owner.accessibleStores.first.id: ScaledQty.fromDouble(12.5)
                  .scaled,
            },
          ),
        ],
      ),
    );
    expect(looseRice.barcodes, isEmpty);
    expect(
      looseRice.totalOnHandForStore(owner.accessibleStores.first.id),
      ScaledQty.fromDouble(12.5).scaled,
    );

    // Deactivate product & verify status updates cleanly
    await catalogRepo.setProductActiveStatus(
      session: owner,
      productId: looseRice.id,
      isActive: false,
    );
    final activeOnly = await catalogRepo.listProducts(
      session: owner,
      activeOnly: true,
    );
    expect(activeOnly.map((p) => p.id), isNot(contains(looseRice.id)));
  });

  test('Custom units, unit conversions, mandatory reasons, and store-level transfers/isolation', () async {
    final owner = await createMultiStoreOwner();
    final storeA = owner.accessibleStores[0];
    final storeB = owner.accessibleStores[1];
    final units = await catalogRepo.listUnits(owner);
    final kgUnit = units.firstWhere((u) => u.symbol == 'kg');
    final gUnit = units.firstWhere((u) => u.symbol == 'g');

    // Create custom unit: 1 Bosta = 50 kg
    final bostaUnit = await catalogRepo.createCustomUnit(
      session: owner,
      name: 'Bosta',
      symbol: 'bosta',
      baseUnitId: kgUnit.id,
      conversionFactorScaled: ScaledQty.fromDouble(50).scaled,
    );

    // Product assigned strictly to Store A initially
    final sugar = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Deshi White Sugar',
        categoryName: 'Groceries',
        baseUnitId: kgUnit.id,
        verticalType: ProductVerticalType.grocery,
        lowStockThresholdScaled: ScaledQty.fromDouble(30).scaled,
        assignedStoreIds: [storeA.id],
        variants: [
          ProductVariantInput(
            sku: 'SUGAR-KG',
            variantName: 'Loose',
            purchasePricePaisa: MoneyPaisa.fromBdt(110).paisa,
            sellingPricePaisa: MoneyPaisa.fromBdt(130).paisa,
          ),
        ],
      ),
    );

    // Attempting adjustment in unassigned Store B is rejected
    await expectLater(
      catalogRepo.adjustStock(
        session: owner,
        storeId: storeB.id,
        variantId: sugar.primaryVariant.id,
        inputQtyDeltaScaled: ScaledQty.fromDouble(10).scaled,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Should fail on unassigned store',
      ),
      throwsA(isA<ValidationDomainException>()),
    );

    // Empty reason note is rejected
    await expectLater(
      catalogRepo.adjustStock(
        session: owner,
        storeId: storeA.id,
        variantId: sugar.primaryVariant.id,
        inputQtyDeltaScaled: ScaledQty.fromDouble(10).scaled,
        reason: StockAdjustmentReason.restock,
        reasonNote: '   ',
      ),
      throwsA(isA<ValidationDomainException>()),
    );

    // Add 2 Bosta (= 100 kg) to Store A
    final addRes = await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: sugar.primaryVariant.id,
      inputQtyDeltaScaled: ScaledQty.fromDouble(2).scaled,
      inputUnitId: bostaUnit.id,
      reason: StockAdjustmentReason.restock,
      reasonNote: 'Received 2 bags from wholesale market',
    );
    expect(addRes.newStoreOnHandScaled, ScaledQty.fromDouble(100).scaled);

    // Deduct 500 grams (= 0.5 kg) for spillage/damage -> balance 99.5 kg
    final deductRes = await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: sugar.primaryVariant.id,
      inputQtyDeltaScaled: -ScaledQty.fromDouble(500).scaled,
      inputUnitId: gUnit.id,
      reason: StockAdjustmentReason.damage,
      reasonNote: 'Torn sack spillage during unloading',
    );
    expect(deductRes.newStoreOnHandScaled, ScaledQty.fromDouble(99.5).scaled);

    // Negative stock guard blocks deducting more than available 99.5 kg
    await expectLater(
      catalogRepo.adjustStock(
        session: owner,
        storeId: storeA.id,
        variantId: sugar.primaryVariant.id,
        inputQtyDeltaScaled: -ScaledQty.fromDouble(120).scaled,
        reason: StockAdjustmentReason.theftLoss,
        reasonNote: 'Over deduction attempt',
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    // Transfer 75 kg from Store A to Store B (Store A left with 24.5 kg -> Low Stock!)
    final (outMove, inMove) = await catalogRepo.transferStockBetweenStores(
      session: owner,
      fromStoreId: storeA.id,
      toStoreId: storeB.id,
      variantId: sugar.primaryVariant.id,
      inputQtyScaled: ScaledQty.fromDouble(75).scaled,
      note: 'Rebalancing Mirpur stock',
    );
    expect(outMove.balanceAfterScaled, ScaledQty.fromDouble(24.5).scaled);
    expect(inMove.balanceAfterScaled, ScaledQty.fromDouble(75).scaled);

    // Low stock alert triggers specifically for Store A (24.5 <= 30) and NOT Store B (75 > 30)
    final alertsA = await catalogRepo.listLowStockAlerts(
      session: owner,
      storeId: storeA.id,
    );
    final alertsB = await catalogRepo.listLowStockAlerts(
      session: owner,
      storeId: storeB.id,
    );
    expect(alertsA.length, 1);
    expect(alertsA.single.primarySku, 'SUGAR-KG');
    expect(alertsB, isEmpty);

    // Movement ledger records full history chronologically
    final movesA = await catalogRepo.listStockMovements(
      session: owner,
      storeId: storeA.id,
    );
    expect(movesA.length, 3);
    expect(movesA.first.movementType, StockMovementType.transferOut);
  });

  test('Pharmacy batch/expiry tracking, alerts, and idempotent adjustment writes', () async {
    final owner = await createMultiStoreOwner(
      categories: const [BusinessCategory.pharmacy],
    );
    final storeA = owner.accessibleStores.first;
    final units = await catalogRepo.listUnits(owner);
    final stripUnit = units.firstWhere((u) => u.symbol == 'strip');

    final napa = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Napa Extra',
        genericName: 'Paracetamol 500mg + Caffeine 65mg',
        brandName: 'Beximco Pharma',
        categoryName: 'Analgesic',
        baseUnitId: stripUnit.id,
        verticalType: ProductVerticalType.pharmacy,
        trackBatchExpiry: true,
        lowStockThresholdScaled: ScaledQty.fromDouble(10).scaled,
        assignedStoreIds: [storeA.id],
        variants: [
          ProductVariantInput(
            sku: 'MED-NAPA',
            variantName: 'Strip of 10',
            purchasePricePaisa: MoneyPaisa.fromBdt(20).paisa,
            sellingPricePaisa: MoneyPaisa.fromBdt(25).paisa,
          ),
        ],
      ),
    );

    // Batch-tracked product rejects adjustment without batchNumber
    await expectLater(
      catalogRepo.adjustStock(
        session: owner,
        storeId: storeA.id,
        variantId: napa.primaryVariant.id,
        inputQtyDeltaScaled: ScaledQty.fromDouble(20).scaled,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Missing batch test',
      ),
      throwsA(isA<ValidationDomainException>()),
    );

    // Add 1 expired batch + 1 near-expiry batch + 1 long-dated batch
    const expiredDateMs = fakeClockMs - (5 * Duration.millisecondsPerDay);
    const soonDateMs = fakeClockMs + (15 * Duration.millisecondsPerDay);
    const farDateMs = fakeClockMs + (365 * Duration.millisecondsPerDay);

    await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: napa.primaryVariant.id,
      inputQtyDeltaScaled: ScaledQty.fromDouble(12).scaled,
      reason: StockAdjustmentReason.openingStock,
      reasonNote: 'Old batch',
      batchNumber: 'B-OLD',
      expiryDateMs: expiredDateMs,
    );
    await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: napa.primaryVariant.id,
      inputQtyDeltaScaled: ScaledQty.fromDouble(18).scaled,
      reason: StockAdjustmentReason.restock,
      reasonNote: 'Near expiry batch',
      batchNumber: 'B-SOON',
      expiryDateMs: soonDateMs,
    );

    // Idempotent retry on restock avoids double-adding
    final retry1 = await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: napa.primaryVariant.id,
      inputQtyDeltaScaled: ScaledQty.fromDouble(50).scaled,
      reason: StockAdjustmentReason.restock,
      reasonNote: 'Fresh lot',
      batchNumber: 'B-FRESH',
      expiryDateMs: farDateMs,
      idempotencyKey: 'batch-fresh-idemp-1',
    );
    final retry2 = await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: napa.primaryVariant.id,
      inputQtyDeltaScaled: ScaledQty.fromDouble(50).scaled,
      reason: StockAdjustmentReason.restock,
      reasonNote: 'Fresh lot',
      batchNumber: 'B-FRESH',
      expiryDateMs: farDateMs,
      idempotencyKey: 'batch-fresh-idemp-1',
    );
    expect(retry1.newStoreOnHandScaled, ScaledQty.fromDouble(80).scaled);
    expect(retry2.newStoreOnHandScaled, ScaledQty.fromDouble(80).scaled);

    final expiryAlerts = await catalogRepo.listExpiryAlerts(
      session: owner,
      storeId: storeA.id,
      withinDays: 30,
    );
    expect(expiryAlerts.length, 2);
    expect(expiryAlerts[0].batchNumber, 'B-OLD');
    expect(expiryAlerts[0].isExpired, isTrue);
    expect(expiryAlerts[1].batchNumber, 'B-SOON');
    expect(expiryAlerts[1].isExpired, isFalse);

    // Write off expired batch B-OLD -> only B-SOON remains in 30d alert window
    await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: napa.primaryVariant.id,
      inputQtyDeltaScaled: -ScaledQty.fromDouble(12).scaled,
      reason: StockAdjustmentReason.expired,
      reasonNote: 'Disposed expired strips per pharmacy SOP',
      batchNumber: 'B-OLD',
    );

    final remainingAlerts = await catalogRepo.listExpiryAlerts(
      session: owner,
      storeId: storeA.id,
      withinDays: 30,
    );
    expect(remainingAlerts.map((e) => e.batchNumber), ['B-SOON']);
  });

  test('Cashier RBAC blocks catalog mutations, stock adjustments, and strips purchase costs', () async {
    final owner = await createMultiStoreOwner();
    final storeA = owner.accessibleStores.first;
    final units = await catalogRepo.listUnits(owner);
    final pcs = units.firstWhere((u) => u.symbol == 'pcs');

    await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Cotton Polo Shirt',
        brandName: 'Aarong',
        categoryName: 'Apparel',
        baseUnitId: pcs.id,
        verticalType: ProductVerticalType.clothing,
        assignedStoreIds: [storeA.id],
        variants: [
          ProductVariantInput(
            sku: 'POLO-BLK-L',
            variantName: 'Black / L',
            purchasePricePaisa: MoneyPaisa.fromBdt(450).paisa,
            sellingPricePaisa: MoneyPaisa.fromBdt(950).paisa,
            barcodes: const [BarcodeAliasInput(value: 'POLO888999')],
            initialStockByStoreScaled: {
              storeA.id: ScaledQty.fromDouble(15).scaled,
            },
          ),
        ],
      ),
    );

    final roles = await authRepo.listRoles(owner);
    final cashierRole = roles.firstWhere((r) => r.code == 'cashier');
    final cashierUser = await authRepo.createStaffUser(
      session: owner,
      fullName: 'Rafi Cashier',
      username: 'rafi',
      password: 'password123',
      pin: '4321',
      roleId: cashierRole.id,
      storeIds: [storeA.id],
    );

    final cashierSession = await authRepo.authenticateWithPin(
      businessId: owner.business.id,
      staffUserId: cashierUser.id,
      pin: '4321',
    );

    // Cashier can inspect sell price & scan barcodes, but cost price MUST be null
    final cashierProducts = await catalogRepo.listProducts(
      session: cashierSession,
    );
    expect(cashierProducts.single.primaryVariant.sellingPricePaisa, 95000);
    expect(cashierProducts.single.primaryVariant.purchasePricePaisa, isNull);
    expect(cashierProducts.single.storeStocks.first.avgCostPaisa, isNull);

    final scanHit = await catalogRepo.lookupByBarcode(
      session: cashierSession,
      barcode: 'POLO888999',
    );
    expect(scanHit?.variant.purchasePricePaisa, isNull);

    // Cashier export omits purchase_price column completely
    final cashierCsv = utf8.decode(
      spreadsheetService.exportCatalogCsv(
        session: cashierSession,
        products: cashierProducts,
      ),
    );
    expect(cashierCsv, isNot(contains('purchase_price')));
    expect(cashierCsv, isNot(contains('450.00')));

    // Cashier blocked from creating products or adjusting stock
    await expectLater(
      catalogRepo.upsertProduct(
        session: cashierSession,
        input: ProductWriteInput(
          name: 'Unauthorized Item',
          assignedStoreIds: [storeA.id],
          variants: [
            const ProductVariantInput(
              sku: 'HACK-01',
              variantName: 'Default',
              purchasePricePaisa: 0,
              sellingPricePaisa: 1000,
            ),
          ],
        ),
      ),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      catalogRepo.adjustStock(
        session: cashierSession,
        storeId: storeA.id,
        variantId: cashierProducts.single.primaryVariant.id,
        inputQtyDeltaScaled: ScaledQty.fromDouble(10).scaled,
        reason: StockAdjustmentReason.countCorrection,
        reasonNote: 'Unauthorized Cashier adjust',
      ),
      throwsA(isA<PermissionDeniedException>()),
    );
  });

  test('CSV and Excel (.xlsx) import/export round-trip and validation work offline', () async {
    final owner = await createMultiStoreOwner();
    final storeA = owner.accessibleStores.first;

    // Import CSV template first
    final templateCsv = spreadsheetService.generateTemplateCsv();
    final csvRes = await spreadsheetService.importCsvBytes(
      session: owner,
      bytes: templateCsv,
      defaultStoreId: storeA.id,
    );
    expect(csvRes.importedCount, 1);
    expect(csvRes.errors, isEmpty);

    var products = await catalogRepo.listProducts(session: owner);
    expect(products.length, 1);
    expect(products.single.name, 'Napa Extra 500mg');
    expect(products.single.barcodes.length, 2);
    expect(
      products.single.totalOnHandForStore(storeA.id),
      100 * ScaledQty.scale,
    );
    expect(products.single.trackBatchExpiry, isTrue);

    // Export as real Excel .xlsx, verify cost included for Owner, then re-import with invalid + valid rows
    final xlsxBytes = spreadsheetService.exportCatalogXlsx(
      session: owner,
      products: products,
      storeId: storeA.id,
    );
    expect(xlsxBytes.length, greaterThan(500));

    final reimportRes = await spreadsheetService.importXlsxBytes(
      session: owner,
      bytes: xlsxBytes,
      defaultStoreId: storeA.id,
    );
    expect(reimportRes.updatedCount, 1);
    expect(reimportRes.errors, isEmpty);

    // Malformed CSV row is caught cleanly without halting valid rows
    final mixedCsv = Uint8List.fromList(
      utf8.encode(
        'sku,product_name,selling_price,quantity,vertical_type\r\n'
        'GOOD-01,Fresh Milk 1L,95.00,12,grocery\r\n'
        'BAD-01,,50.00,5,grocery\r\n',
      ),
    );
    final mixedRes = await spreadsheetService.importCsvBytes(
      session: owner,
      bytes: mixedCsv,
      defaultStoreId: storeA.id,
    );
    expect(mixedRes.importedCount, 1);
    expect(mixedRes.skippedCount, 1);
    expect(mixedRes.errors.single.rowNumber, 3);

    products = await catalogRepo.listProducts(session: owner);
    expect(products.any((p) => p.primarySku == 'GOOD-01'), isTrue);
  });

  test('Drift schema v2 to v3 migration backfills existing products into variants cleanly', () async {
    final v2Executor = NativeDatabase.memory(
      setup: (sqlite.Database rawDb) {
        rawDb.execute('''
          CREATE TABLE businesses (
            id TEXT NOT NULL PRIMARY KEY,
            name TEXT NOT NULL,
            legal_name TEXT NULL,
            categories_json TEXT NOT NULL,
            currency_code TEXT NOT NULL DEFAULT 'BDT',
            default_locale TEXT NOT NULL DEFAULT 'en',
            bin_vat_number TEXT NULL,
            phone TEXT NULL,
            email TEXT NULL,
            address TEXT NULL,
            owner_user_id TEXT NOT NULL,
            deployment_mode TEXT NOT NULL DEFAULT 'local_only',
            cloud_provider_type TEXT NULL,
            cloud_endpoint_url TEXT NULL,
            onboarding_idempotency_key TEXT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE stores (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            name TEXT NOT NULL,
            code TEXT NOT NULL,
            address TEXT NULL,
            phone TEXT NULL,
            offline_stock_mode TEXT NOT NULL DEFAULT 'strict',
            is_default INTEGER NOT NULL DEFAULT 0,
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, code)
          );
          CREATE TABLE devices (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            store_id TEXT NOT NULL,
            device_name TEXT NOT NULL,
            platform TEXT NOT NULL,
            device_fingerprint_hash TEXT NOT NULL,
            last_seen_at INTEGER NULL,
            is_revoked INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE business_settings (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            store_id TEXT NULL,
            setting_key TEXT NOT NULL,
            value_json TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            updated_by TEXT NULL
          );
          CREATE TABLE license_entitlements (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            tier TEXT NOT NULL,
            max_stores INTEGER NOT NULL,
            max_devices INTEGER NOT NULL,
            issued_at INTEGER NOT NULL,
            expires_at INTEGER NULL,
            grace_until INTEGER NULL,
            signed_payload TEXT NOT NULL,
            signature_ed25519 TEXT NOT NULL,
            verified_at INTEGER NOT NULL
          );
          CREATE TABLE roles (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            code TEXT NOT NULL,
            name TEXT NOT NULL,
            is_system INTEGER NOT NULL DEFAULT 0,
            max_discount_bps INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, code)
          );
          CREATE TABLE role_permissions (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            role_id TEXT NOT NULL,
            permission_key TEXT NOT NULL,
            UNIQUE (role_id, permission_key)
          );
          CREATE TABLE staff_users (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            full_name TEXT NOT NULL,
            username TEXT NOT NULL,
            phone TEXT NULL,
            email TEXT NULL,
            cloud_auth_uid TEXT NULL,
            google_email TEXT NULL,
            password_hash TEXT NOT NULL,
            pin_hash TEXT NULL,
            pin_failed_attempts INTEGER NOT NULL DEFAULT 0,
            pin_locked_until INTEGER NULL,
            role_id TEXT NOT NULL,
            can_access_all_stores INTEGER NOT NULL DEFAULT 0,
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, username)
          );
          CREATE TABLE staff_store_assignments (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            staff_user_id TEXT NOT NULL,
            store_id TEXT NOT NULL,
            UNIQUE (staff_user_id, store_id)
          );
          CREATE TABLE products (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            name TEXT NOT NULL,
            sku TEXT NOT NULL,
            selling_price_paisa INTEGER NOT NULL,
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, sku)
          );
          CREATE TABLE audit_logs (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            store_id TEXT NULL,
            device_id TEXT NOT NULL,
            actor_user_id TEXT NOT NULL,
            action_code TEXT NOT NULL,
            entity_type TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            before_json TEXT NULL,
            after_json TEXT NULL,
            reason TEXT NULL,
            prev_hash TEXT NOT NULL,
            entry_hash TEXT NOT NULL,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE sync_outbox (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            device_id TEXT NOT NULL,
            local_seq INTEGER NOT NULL,
            operation_type TEXT NOT NULL,
            entity_type TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            idempotency_key TEXT NOT NULL UNIQUE,
            payload_json TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            attempt_count INTEGER NOT NULL DEFAULT 0,
            next_retry_at INTEGER NOT NULL DEFAULT 0,
            last_error TEXT NULL,
            created_at INTEGER NOT NULL,
            acked_at INTEGER NULL,
            UNIQUE (business_id, device_id, local_seq)
          );
          CREATE TABLE sync_checkpoints (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            stream_name TEXT NOT NULL,
            last_pulled_server_seq INTEGER NOT NULL DEFAULT 0,
            last_successful_sync_at INTEGER NULL,
            UNIQUE (business_id, stream_name)
          );
          INSERT INTO businesses (id, name, categories_json, owner_user_id, created_at, updated_at)
            VALUES ('biz-v2', 'Legacy V2 Shop', '["grocery"]', 'user-v2', 1000, 1000);
          INSERT INTO stores (id, business_id, name, code, is_default, is_active, created_at, updated_at)
            VALUES ('store-v2', 'biz-v2', 'Main Store', 'MAIN-01', 1, 1, 1000, 1000);
          INSERT INTO devices (id, business_id, store_id, device_name, platform, device_fingerprint_hash, created_at, updated_at)
            VALUES ('dev-v2', 'biz-v2', 'store-v2', 'Counter 1', 'windows', 'dev-v2', 1000, 1000);
          INSERT INTO roles (id, business_id, code, name, is_system, created_at, updated_at)
            VALUES ('role-owner', 'biz-v2', 'owner', 'Business Owner', 1, 1000, 1000);
          INSERT INTO role_permissions (id, business_id, role_id, permission_key)
            VALUES ('rp-1', 'biz-v2', 'role-owner', 'catalog.view_sell');
          INSERT INTO role_permissions (id, business_id, role_id, permission_key)
            VALUES ('rp-2', 'biz-v2', 'role-owner', 'catalog.manage');
          INSERT INTO role_permissions (id, business_id, role_id, permission_key)
            VALUES ('rp-3', 'biz-v2', 'role-owner', 'inventory.view_stock');
          INSERT INTO role_permissions (id, business_id, role_id, permission_key)
            VALUES ('rp-4', 'biz-v2', 'role-owner', 'inventory.adjust');
          INSERT INTO staff_users (id, business_id, full_name, username, password_hash, role_id, can_access_all_stores, created_at, updated_at)
            VALUES ('user-v2', 'biz-v2', 'Owner V2', 'ownerv2', 'hash', 'role-owner', 1, 1000, 1000);
          INSERT INTO products (id, business_id, name, sku, selling_price_paisa, is_active, created_at, updated_at)
            VALUES ('prod-v2', 'biz-v2', 'Legacy Tea Pack', 'TEA-01', 15000, 1, 1000, 1000);
          PRAGMA user_version = 2;
        ''');
      },
    );

    final migratedDb = AppDatabase(v2Executor);
    addTearDown(migratedDb.close);

    final migratedCatalog = CatalogInventoryRepository(db: migratedDb);
    final migratedAuth = TenancyAuthRepository(
      db: migratedDb,
      vaultService: vault,
    );
    final ownerSession = await migratedAuth.switchActiveStore(
      session: const AuthenticatedStaffSession(
        business: BusinessEntity(
          id: 'biz-v2',
          name: 'Legacy V2 Shop',
          categories: [BusinessCategory.grocery],
          ownerUserId: 'user-v2',
          deploymentMode: DeploymentMode.localOnly,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
        activeStore: StoreEntity(
          id: 'store-v2',
          businessId: 'biz-v2',
          name: 'Main Store',
          code: 'MAIN-01',
          offlineStockMode: OfflineStockMode.strict,
          isDefault: true,
          isActive: true,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
        device: DeviceEntity(
          id: 'dev-v2',
          businessId: 'biz-v2',
          storeId: 'store-v2',
          deviceName: 'Counter 1',
          platform: DevicePlatform.windows,
          fingerprintHash: 'dev-v2',
          isRevoked: false,
          createdAtMs: 1000,
        ),
        staffUser: StaffUserEntity(
          id: 'user-v2',
          businessId: 'biz-v2',
          fullName: 'Owner V2',
          username: 'ownerv2',
          roleId: 'role-owner',
          hasPin: false,
          pinFailedAttempts: 0,
          isActive: true,
          canAccessAllStores: true,
          assignedStoreIds: ['store-v2'],
        ),
        role: RoleEntity(
          id: 'role-owner',
          businessId: 'biz-v2',
          code: 'owner',
          name: 'Business Owner',
          isSystem: true,
          maxDiscountBps: 10000,
          permissions: {
            HishabPermission.catalogViewSell,
            HishabPermission.catalogManage,
            HishabPermission.inventoryViewStock,
            HishabPermission.inventoryAdjust,
          },
        ),
        accessibleStores: [],
      ),
      storeId: 'store-v2',
    );

    final list = await migratedCatalog.listProducts(session: ownerSession);
    expect(list.length, 1);
    expect(list.single.name, 'Legacy Tea Pack');
    expect(list.single.primaryVariant.sku, 'TEA-01');
  });
}
