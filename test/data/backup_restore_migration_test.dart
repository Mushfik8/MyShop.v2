import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/finance_models.dart';
import 'package:hishabflow/core/domain/licensing_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/license_verifier.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/backup_restore_repository.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/finance_purchasing_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

Future<Map<String, List<String>>> _inspectSchemaColumns(AppDatabase db) async {
  final tableRows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name ASC;",
      )
      .get();
  final out = <String, List<String>>{};
  for (final row in tableRows) {
    final name = row.read<String>('name');
    final colRows = await db.customSelect('PRAGMA table_info("$name");').get();
    out[name] = colRows
        .map((c) => '${c.read<String>('name')}:${c.read<String>('type')}')
        .toList();
  }
  return out;
}

void _seedLegacyV1Schema(sqlite.Database rawDb) {
  rawDb.execute('''
    CREATE TABLE businesses (
      id TEXT NOT NULL PRIMARY KEY,
      name TEXT NOT NULL,
      legal_name TEXT NULL,
      categories_json TEXT NOT NULL,
      currency_code TEXT NOT NULL DEFAULT 'BDT',
      bin_vat_number TEXT NULL,
      owner_user_id TEXT NOT NULL,
      deployment_mode TEXT NOT NULL DEFAULT 'local_only',
      cloud_provider_type TEXT NULL,
      cloud_endpoint_url TEXT NULL,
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
      VALUES ('biz-v1', 'Legacy V1 Mart', '["grocery"]', 'user-v1', 1000, 1000);
    PRAGMA user_version = 1;
  ''');
}

/// Downgrades a clean v6 SQLite database file into an exact historical schema
/// snapshot (v2, v3, v4, or v5) so `AppDatabase`'s real `onUpgrade` paths
/// run cleanly without hand-written schema drift.
void _prepareHistoricalSnapshotFromV6({
  required File file,
  required int targetVersion,
}) {
  final raw = sqlite.sqlite3.open(file.path);
  try {
    raw.execute('PRAGMA foreign_keys = OFF;');

    if (targetVersion < 6) {
      for (final table in const [
        'server_event_log',
        'server_idempotency_log',
        'sync_conflicts',
      ]) {
        raw.execute('DROP TABLE IF EXISTS "$table";');
      }
      for (final col in const [
        'expected_versions_json',
        'lease_token',
        'client_timestamp_ms',
      ]) {
        raw.execute('ALTER TABLE sync_outbox DROP COLUMN "$col";');
      }
      for (final col in const [
        'last_attempted_sync_at',
        'estimated_clock_offset_ms',
        'last_sync_error',
        'connection_mode',
      ]) {
        raw.execute('ALTER TABLE sync_checkpoints DROP COLUMN "$col";');
      }
    }

    if (targetVersion < 5) {
      for (final table in const [
        'stock_audit_items',
        'stock_audits',
        'expenses',
        'expense_categories',
        'purchase_return_items',
        'purchase_returns',
        'purchase_payments',
        'purchase_items',
        'purchases',
        'supplier_ledger_entries',
      ]) {
        raw.execute('DROP TABLE IF EXISTS "$table";');
      }
    }

    if (targetVersion < 4) {
      for (final table in const [
        'held_carts',
        'sale_return_items',
        'sale_returns',
        'sale_payments',
        'sale_items',
        'sales',
        'cash_drawer_movements',
        'cash_shifts',
        'customer_ledger_entries',
        'customers',
        'offline_stock_allocations',
      ]) {
        raw.execute('DROP TABLE IF EXISTS "$table";');
      }
    }

    if (targetVersion < 3) {
      for (final table in const [
        'stock_movements',
        'inventory_balances',
        'product_batches',
        'product_store_assignments',
        'product_unit_conversions',
        'product_barcodes',
        'product_variants',
        'product_suppliers',
        'measure_units',
        'product_brands',
        'product_categories',
      ]) {
        raw.execute('DROP TABLE IF EXISTS "$table";');
      }
      for (final col in const [
        'brand_id',
        'category_id',
        'supplier_id',
        'base_unit_id',
        'generic_name',
        'vertical_type',
        'track_inventory',
        'track_batch_expiry',
        'low_stock_threshold_scaled',
        'image_path',
        'description',
      ]) {
        raw.execute('ALTER TABLE products DROP COLUMN "$col";');
      }
      raw.execute('''
        INSERT INTO businesses (id, name, categories_json, owner_user_id, created_at, updated_at)
          VALUES ('biz-v2', 'Legacy V2 Traders', '["grocery"]', 'user-v2', 2000, 2000);
      ''');
      raw.execute('''
        INSERT INTO products (id, business_id, name, sku, selling_price_paisa, is_active, created_at, updated_at)
          VALUES ('prod-v2', 'biz-v2', 'Legacy Sugar 1kg', 'SUG-V2', 14000, 1, 2000, 2000);
      ''');
    } else if (targetVersion == 3) {
      raw.execute('''
        INSERT INTO businesses (id, name, categories_json, owner_user_id, created_at, updated_at)
          VALUES ('biz-v3', 'Legacy V3 Pharma', '["pharmacy"]', 'user-v3', 3000, 3000);
      ''');
    } else if (targetVersion == 4) {
      raw.execute('''
        INSERT INTO businesses (id, name, categories_json, owner_user_id, created_at, updated_at)
          VALUES ('biz-v4', 'Legacy V4 Super', '["grocery"]', 'user-v4', 4000, 4000);
      ''');
    } else if (targetVersion == 5) {
      raw.execute('''
        INSERT INTO businesses (id, name, categories_json, owner_user_id, created_at, updated_at)
          VALUES ('biz-v5', 'Legacy V5 Wholesale', '["fashion"]', 'user-v5', 5000, 5000);
      ''');
    }

    raw.execute('PRAGMA user_version = $targetVersion;');
  } finally {
    raw.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Database Migrations & Constraints Audit', () {
    test('All historical schemas v1, v2, v3, v4, and v5 migrate cleanly to v6 with full table/column parity', () async {
      final freshV6 = AppDatabase.inMemory();
      addTearDown(freshV6.close);
      final expectedSchema = await _inspectSchemaColumns(freshV6);
      expect(expectedSchema.keys.length, 48);

      // 0. Explicit legacy v1 -> v6 upgrade check
      final v1Db = AppDatabase(
        NativeDatabase.memory(setup: _seedLegacyV1Schema),
      );
      final v1UpgradedSchema = await _inspectSchemaColumns(v1Db);
      final v1Ver = await v1Db.customSelect('PRAGMA user_version;').getSingle();
      expect(v1Ver.read<int>('user_version'), 6);
      expect(v1UpgradedSchema.keys.toList(), expectedSchema.keys.toList());
      for (final table in expectedSchema.keys) {
        expect(
          v1UpgradedSchema[table]!.toSet(),
          expectedSchema[table]!.toSet(),
          reason: 'Table "$table" column parity mismatch upgrading v1 -> v6',
        );
      }
      final preservedV1Biz = await v1Db
          .customSelect("SELECT name FROM businesses WHERE id = 'biz-v1';")
          .getSingle();
      expect(preservedV1Biz.read<String>('name'), 'Legacy V1 Mart');
      await v1Db.close();

      final tempDir = Directory.systemTemp.createTempSync('hishab_mig_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      // 1. Test v2->v6 (including v2 product backfill into product_variants), v3->v6, v4->v6, v5->v6
      for (final fromVer in const [2, 3, 4, 5]) {
        final dbFile = File('${tempDir.path}/hist_v$fromVer.sqlite');
        final seedDb = AppDatabase.openAtFile(dbFile);
        await seedDb
            .customSelect(
              "SELECT count(*) AS c FROM sqlite_master WHERE type = 'table';",
            )
            .getSingle();
        await seedDb.close();

        _prepareHistoricalSnapshotFromV6(file: dbFile, targetVersion: fromVer);

        final upgradedDb = AppDatabase.openAtFile(dbFile);
        final actualSchema = await _inspectSchemaColumns(upgradedDb);
        final userVersionRow = await upgradedDb
            .customSelect('PRAGMA user_version;')
            .getSingle();
        expect(userVersionRow.read<int>('user_version'), 6);
        expect(actualSchema.keys.toList(), expectedSchema.keys.toList());
        for (final table in expectedSchema.keys) {
          expect(
            actualSchema[table]!.toSet(),
            expectedSchema[table]!.toSet(),
            reason:
                'Table "$table" column parity mismatch upgrading v$fromVer -> v6',
          );
        }

        if (fromVer == 2) {
          final backfilledVariant = await upgradedDb
              .customSelect(
                "SELECT id, sku, selling_price_paisa, variant_name FROM product_variants WHERE product_id = 'prod-v2';",
              )
              .getSingleOrNull();
          expect(backfilledVariant, isNotNull);
          expect(backfilledVariant!.read<String>('id'), 'prod-v2-default');
          expect(backfilledVariant.read<String>('sku'), 'SUG-V2');
          expect(backfilledVariant.read<int>('selling_price_paisa'), 14000);
          expect(backfilledVariant.read<String>('variant_name'), 'Default');
        } else {
          final preservedBiz = await upgradedDb
              .customSelect(
                "SELECT id FROM businesses WHERE id = 'biz-v$fromVer';",
              )
              .getSingleOrNull();
          expect(preservedBiz, isNotNull);
        }
        await upgradedDb.close();
      }
    });

    test('SQLite enforces PRAGMA foreign_keys = ON, UNIQUE constraints, and negative-stock rejection on WAL disk DB', () async {
      final tempDir = Directory.systemTemp.createTempSync('hishab_con_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final db = AppDatabase.openAtFile(
        File('${tempDir.path}/constraints.sqlite'),
      );
      addTearDown(db.close);

      final fkRow = await db.customSelect('PRAGMA foreign_keys;').getSingle();
      expect(fkRow.read<int>('foreign_keys'), 1);

      final jmRow = await db.customSelect('PRAGMA journal_mode;').getSingle();
      expect(jmRow.read<String>('journal_mode').toLowerCase(), 'wal');

      // Direct FK violation: store referencing nonexistent business
      await expectLater(
        db.customStatement('''
            INSERT INTO stores (id, business_id, name, code, created_at, updated_at)
            VALUES ('st-orphan', 'no-such-biz', 'Ghost Store', 'GH-1', 1000, 1000);
          '''),
        throwsA(isA<Object>()),
      );

      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
      );
      final owner = await authRepo.createBusinessOnboarding(
        businessName: 'Constraint Shop',
        categories: [BusinessCategory.grocery],
        storeName: 'Main',
        storeCode: 'MN-01',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Owner',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
      );

      // Duplicate store code in same business fails UNIQUE(business_id, code)
      await expectLater(
        db.customStatement('''
            INSERT INTO stores (id, business_id, name, code, created_at, updated_at)
            VALUES ('st-dup', '${owner.business.id}', 'Main Duplicate', 'MN-01', 1000, 1000);
          '''),
        throwsA(isA<Object>()),
      );

      final catalogRepo = CatalogInventoryRepository(db: db);
      final posRepo = PosRepository(db: db);
      final units = await catalogRepo.listUnits(owner);
      final pcs = units.firstWhere((u) => u.symbol == 'pcs');

      final prod = await catalogRepo.upsertProduct(
        session: owner,
        input: ProductWriteInput(
          name: 'Tea Pack',
          categoryName: 'Grocery',
          baseUnitId: pcs.id,
          assignedStoreIds: [owner.activeStore.id],
          variants: const [
            ProductVariantInput(
              sku: 'TEA-1',
              variantName: '200g',
              purchasePricePaisa: 10000,
              sellingPricePaisa: 14000,
            ),
          ],
        ),
      );
      await catalogRepo.adjustStock(
        session: owner,
        storeId: owner.activeStore.id,
        variantId: prod.primaryVariant.id,
        inputQtyDeltaScaled: 2 * ScaledQty.scale,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Opening stock',
      );

      // Negative stock invariant under strict mode: selling 3 pcs with 2 pcs on-hand fails cleanly
      await expectLater(
        posRepo.commitSale(
          session: owner,
          input: SaleCheckoutInput(
            idempotencyKey: 'neg-stock-1',
            lines: [
              CartLineDraft(
                lineKey: 'l1',
                productId: prod.id,
                variantId: prod.primaryVariant.id,
                unitId: pcs.id,
                unitSymbol: 'pcs',
                productName: prod.name,
                qtyScaled: 3 * ScaledQty.scale,
                unitPricePaisa: 14000,
                originalUnitPricePaisa: 14000,
              ),
            ],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 42000,
              ),
            ],
          ),
        ),
        throwsA(isA<PosStockPolicyException>()),
      );

      // Tampering with audit row is cryptographically detected by verifyDeviceAuditIntegrity
      expect(
        (await authRepo.verifyDeviceAuditIntegrity(owner)).isValid,
        isTrue,
      );
      await db.customStatement(
        "UPDATE audit_logs SET after_json = '{\"tampered\":true}' WHERE business_id = ?;",
        [owner.business.id],
      );
      final brokenAudit = await authRepo.verifyDeviceAuditIntegrity(owner);
      expect(brokenAudit.isValid, isFalse);
    });
  });

  group('Encrypted Backup, Restore & Multi-Business Isolation Audit', () {
    test('Encrypted WAL disk Backup & Restore enforces checksum/AES-GCM/FK atomicity, expired-license access, and exact historical financials', () async {
      final tempDir = Directory.systemTemp.createTempSync('hishab_bak_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final db = AppDatabase.openAtFile(File('${tempDir.path}/bak.sqlite'));
      addTearDown(db.close);

      var nowMs = 1798500000000;
      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final writer = LedgerAuditOutboxWriter(db: db);
      final vendorKp = await Ed25519().newKeyPair();
      final vendorPub = await vendorKp.extractPublicKey();
      final authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        licenseVerifier: HishabLicenseVerifier(
          vendorPublicKeyBytes: vendorPub.bytes,
        ),
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final catalogRepo = CatalogInventoryRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final posRepo = PosRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final financeRepo = FinancePurchasingRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final backupRepo = BackupRestoreRepository(
        db: db,
        vaultService: vault,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );

      // Business A (Multi-store + full financial history)
      final ownerA = await authRepo.createBusinessOnboarding(
        businessName: 'Padma Grocers Ltd',
        categories: [BusinessCategory.grocery],
        storeName: 'Banani Branch',
        storeCode: 'BAN-1',
        offlineStockMode: OfflineStockMode.strict,
        additionalStores: const [
          OnboardingStoreInput(
            name: 'Mirpur Branch',
            code: 'MIR-2',
            offlineStockMode: OfflineStockMode.allocated,
          ),
        ],
        ownerFullName: 'Tariqul Islam',
        ownerUsername: 'owner_a',
        ownerPassword: 'password123',
        ownerPin: '1111',
      );

      final rolesA = await authRepo.listRoles(ownerA);
      final cashierRoleA = rolesA.firstWhere((r) => r.code == 'cashier');
      final managerRoleA = rolesA.firstWhere((r) => r.code == 'manager');

      await authRepo.createStaffUser(
        session: ownerA,
        fullName: 'Rafi Cashier',
        username: 'rafi_cashier',
        password: 'password123',
        roleId: cashierRoleA.id,
        storeIds: [ownerA.accessibleStores[0].id],
      );
      await authRepo.createStaffUser(
        session: ownerA,
        fullName: 'Mina Manager',
        username: 'mina_mgr',
        password: 'password123',
        roleId: managerRoleA.id,
        storeIds: [ownerA.accessibleStores[0].id],
      );
      final cashierA = await authRepo.authenticateWithPassword(
        businessId: ownerA.business.id,
        username: 'rafi_cashier',
        password: 'password123',
      );
      final managerA = await authRepo.authenticateWithPassword(
        businessId: ownerA.business.id,
        username: 'mina_mgr',
        password: 'password123',
      );

      // Business B (must remain untouched when Business A restores!)
      final ownerB = await authRepo.createBusinessOnboarding(
        businessName: 'Karnaphuli Electronics',
        categories: [BusinessCategory.electronics],
        storeName: 'Chattogram Hub',
        storeCode: 'CTG-1',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Farhan Biz B',
        ownerUsername: 'owner_b',
        ownerPassword: 'password123',
      );

      final unitsA = await catalogRepo.listUnits(ownerA);
      final pcsA = unitsA.firstWhere((u) => u.symbol == 'pcs');

      final oil = await catalogRepo.upsertProduct(
        session: ownerA,
        input: ProductWriteInput(
          name: 'Soybean Oil 1L',
          categoryName: 'Cooking',
          baseUnitId: pcsA.id,
          assignedStoreIds: [
            ownerA.accessibleStores[0].id,
            ownerA.accessibleStores[1].id,
          ],
          variants: const [
            ProductVariantInput(
              sku: 'OIL-1L',
              variantName: 'Bottle',
              purchasePricePaisa: 0,
              sellingPricePaisa: 18500,
            ),
          ],
        ),
      );

      final supA = await financeRepo.upsertSupplier(
        session: ownerA,
        name: 'Meghna Edible Oil Co',
        phone: '01811111111',
      );

      final purchase1 = await financeRepo.createPurchase(
        session: ownerA,
        input: PurchaseCreateInput(
          idempotencyKey: 'pur-bak-1',
          storeId: ownerA.accessibleStores[0].id,
          supplierId: supA.id,
          items: [
            PurchaseLineInput(
              variantId: oil.primaryVariant.id,
              qtyScaled: 20 * ScaledQty.scale,
              unitCostPaisa: 15000, // 150.00 cost
            ),
          ],
          paidPaisa: 200000,
        ),
      );

      final custA = await posRepo.upsertCustomer(
        session: ownerA,
        name: 'Karim Store Customer',
        phone: '01755555555',
        creditLimitPaisa: 100000,
      );

      final shiftA = await posRepo.openCashShift(
        session: ownerA,
        openingCashPaisa: 50000,
      );

      // Sale 1: 5 bottles @ 185 = 925.00 BDT (600.00 Cash + 325.00 Due), COGS = 5*150 = 750.00
      final sale1 = await posRepo.commitSale(
        session: ownerA,
        input: SaleCheckoutInput(
          idempotencyKey: 'sale-bak-1',
          customerId: custA.id,
          lines: [
            CartLineDraft(
              lineKey: 'oil-line',
              productId: oil.id,
              variantId: oil.primaryVariant.id,
              unitId: pcsA.id,
              unitSymbol: 'pcs',
              productName: oil.name,
              qtyScaled: 5 * ScaledQty.scale,
              unitPricePaisa: 18500,
              originalUnitPricePaisa: 18500,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 60000),
            SalePaymentInput(
              method: PosPaymentMethod.customerDue,
              amountPaisa: 32500,
            ),
          ],
        ),
      );

      // Later higher purchase price (must NOT alter Sale 1's 150.00 historical unitCost)
      await financeRepo.createPurchase(
        session: ownerA,
        input: PurchaseCreateInput(
          idempotencyKey: 'pur-bak-2',
          storeId: ownerA.accessibleStores[0].id,
          supplierId: supA.id,
          items: [
            PurchaseLineInput(
              variantId: oil.primaryVariant.id,
              qtyScaled: 15 * ScaledQty.scale,
              unitCostPaisa: 17000,
            ),
          ],
        ),
      );

      // Operating expense + Purchase return + Held cart + Stock audit
      final expCats = await financeRepo.ensureDefaultExpenseCategories(
        ownerA.business.id,
      );
      await financeRepo.recordExpense(
        session: ownerA,
        idempotencyKey: 'exp-bak-1',
        storeId: ownerA.accessibleStores[0].id,
        categoryId: expCats.first.id,
        title: 'Shop Rent',
        amountPaisa: 25000,
        paidFromCashDrawer: true,
      );
      await financeRepo.createPurchaseReturn(
        session: ownerA,
        input: PurchaseReturnCreateInput(
          idempotencyKey: 'pret-bak-1',
          purchaseId: purchase1.id,
          settlementMethod: 'supplier_credit',
          reason: 'Damaged caps',
          items: [
            PurchaseReturnLineInput(
              purchaseItemId: purchase1.items.single.id,
              qtyScaled: 2 * ScaledQty.scale,
            ),
          ],
        ),
      );
      await posRepo.holdCart(
        session: ownerA,
        label: 'Hold Table 4',
        payload: HeldCartPayload(
          lines: [
            CartLineDraft(
              lineKey: 'held-oil',
              productId: oil.id,
              variantId: oil.primaryVariant.id,
              unitId: pcsA.id,
              unitSymbol: 'pcs',
              productName: oil.name,
              qtyScaled: 1 * ScaledQty.scale,
              unitPricePaisa: 18500,
              originalUnitPricePaisa: 18500,
            ),
          ],
        ),
      );

      // Create Business B data to verify strict isolation during restore
      final unitsB = await catalogRepo.listUnits(ownerB);
      final pcsB = unitsB.firstWhere((u) => u.symbol == 'pcs');
      final tvB = await catalogRepo.upsertProduct(
        session: ownerB,
        input: ProductWriteInput(
          name: 'Smart TV 43"',
          categoryName: 'TV',
          baseUnitId: pcsB.id,
          assignedStoreIds: [ownerB.activeStore.id],
          variants: const [
            ProductVariantInput(
              sku: 'TV-43',
              variantName: 'Std',
              purchasePricePaisa: 2500000,
              sellingPricePaisa: 3200000,
            ),
          ],
        ),
      );
      await catalogRepo.adjustStock(
        session: ownerB,
        storeId: ownerB.activeStore.id,
        variantId: tvB.primaryVariant.id,
        inputQtyDeltaScaled: 4 * ScaledQty.scale,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Opening stock',
      );

      final preBackupPnlA = await financeRepo.generateProfitAndLossReport(
        session: ownerA,
      );
      expect(preBackupPnlA.grossSalesRevenueExTaxPaisa, 92500);
      expect(preBackupPnlA.grossCogsPaisa, 75000);
      expect(preBackupPnlA.operatingExpensesPaisa, 25000);

      // 1. RBAC checks: Cashier & Manager cannot export/restore backups
      await expectLater(
        backupRepo.exportEncryptedBackupJson(
          session: cashierA,
          passphrase: 'secret',
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        backupRepo.exportEncryptedBackupJson(
          session: managerA,
          passphrase: 'secret',
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // 2. Expired-license offline Data Ownership Guarantee: owner can STILL export backup
      final expiredLicClaims = LicenseClaims(
        licenseId: 'lic-exp-1',
        customerName: 'Padma Grocers Ltd',
        businessId: ownerA.business.id,
        tier: LicenseTier.multiStore,
        maxStores: 3,
        maxDevices: 5,
        issuedAtMs: nowMs - 86400000 * 60,
        expiresAtMs: nowMs - 86400000 * 30,
        graceDays: 7,
      );
      final expiredEnv = await HishabLicenseVerifier.signClaims(
        claims: expiredLicClaims,
        privateKeyPair: vendorKp,
      );
      await authRepo.activateLicenseToken(
        session: ownerA,
        tokenString: expiredEnv.encodeTokenString(),
      );
      final licEval = await authRepo.evaluateBusinessLicense(
        ownerA.business.id,
      );
      expect(licEval.status, LicenseStatus.expiredReadOnly);

      final bakFile = File('${tempDir.path}/padma_backup.hbfbak');
      await backupRepo.exportEncryptedBackupToFile(
        session: ownerA,
        destinationFile: bakFile,
        passphrase: 'StrongBackupPass#2026',
      );
      expect(bakFile.existsSync(), isTrue);
      final rawEnvelope = bakFile.readAsStringSync();
      expect(rawEnvelope.contains('Padma Grocers Ltd'), isFalse);

      // Device-vault (no passphrase) backup also works
      final vaultEnvelope = await backupRepo.exportEncryptedBackupJson(
        session: ownerA,
      );
      final vaultVerified = await backupRepo.verifyBackupJson(
        rawEnvelope: vaultEnvelope,
      );
      expect(vaultVerified.manifest.businessId, ownerA.business.id);

      // 3. Reject wrong passphrase, tampered ciphertext & cross-business restore
      await expectLater(
        backupRepo.verifyBackupJson(
          rawEnvelope: rawEnvelope,
          passphrase: 'WrongPassword',
        ),
        throwsA(isA<ValidationDomainException>()),
      );

      final tamperedMap = jsonDecode(rawEnvelope) as Map<String, dynamic>;
      final cBytes = base64Decode(tamperedMap['cipherB64'] as String);
      cBytes[0] = cBytes[0] ^ 0xFF;
      tamperedMap['cipherB64'] = base64Encode(cBytes);
      await expectLater(
        backupRepo.restoreBackupFromJson(
          session: ownerA,
          rawEnvelope: jsonEncode(tamperedMap),
          passphrase: 'StrongBackupPass#2026',
        ),
        throwsA(isA<ValidationDomainException>()),
      );

      await expectLater(
        backupRepo.restoreBackupFromJson(
          session: ownerB,
          rawEnvelope: rawEnvelope,
          passphrase: 'StrongBackupPass#2026',
        ),
        throwsA(isA<ValidationDomainException>()),
      );

      // Construct validly-encrypted envelopes with (a) corrupted SHA-256 checksum,
      // (b) unsupported future schemaVersion 999, and (c) broken FK reference ->
      // all must reject while leaving live Business A sales completely intact!
      Future<String> sealCustomOuter({
        required Map<String, Object?> outer,
        required String pass,
      }) async {
        final salt = List<int>.filled(16, 7);
        final nonce = List<int>.filled(12, 9);
        final pbkdf2 = Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 10000,
          bits: 256,
        );
        final key = await pbkdf2.deriveKeyFromPassword(
          password: pass,
          nonce: salt,
        );
        final box = await AesGcm.with256bits().encrypt(
          utf8.encode(jsonEncode(outer)),
          secretKey: key,
          nonce: nonce,
        );
        return jsonEncode(<String, Object?>{
          'magic': BackupRestoreRepository.formatMagic,
          'keyMode': 'passphrase_pbkdf2',
          'saltB64': base64Encode(salt),
          'nonceB64': base64Encode(box.nonce),
          'cipherB64': base64Encode(box.cipherText),
          'macB64': base64Encode(box.mac.bytes),
        });
      }

      final badDigestEnv = await sealCustomOuter(
        outer: <String, Object?>{'sha256Digest': '0' * 64, 'payloadJson': '{}'},
        pass: 'StrongBackupPass#2026',
      );
      await expectLater(
        backupRepo.verifyBackupJson(
          rawEnvelope: badDigestEnv,
          passphrase: 'StrongBackupPass#2026',
        ),
        throwsA(isA<ValidationDomainException>()),
      );

      final badVerified = await backupRepo.verifyBackupJson(
        rawEnvelope: rawEnvelope,
        passphrase: 'StrongBackupPass#2026',
      );
      expect(badVerified.manifest.businessName, 'Padma Grocers Ltd');

      Future<String> sealBody(Map<String, Object?> bodyMap) async {
        final bodyJson = jsonEncode(bodyMap);
        final hash = await Sha256().hash(utf8.encode(bodyJson));
        final hex = hash.bytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        return sealCustomOuter(
          outer: <String, Object?>{
            'sha256Digest': hex,
            'payloadJson': bodyJson,
          },
          pass: 'StrongBackupPass#2026',
        );
      }

      final futureBody = <String, Object?>{
        'formatVersion': BackupRestoreRepository.formatMagic,
        'schemaVersion': 999,
        'businessId': ownerA.business.id,
        'businessName': ownerA.business.name,
        'exportedAtMs': nowMs,
        'exportedByUserId': ownerA.staffUser.id,
        'rowCounts': badVerified.manifest.rowCounts,
        'tables': badVerified.tables,
      };
      await expectLater(
        backupRepo.verifyBackupJson(
          rawEnvelope: await sealBody(futureBody),
          passphrase: 'StrongBackupPass#2026',
        ),
        throwsA(isA<ValidationDomainException>()),
      );

      // Broken FK: restore with zero `stores` rows while `sales` references `store_id` -> TX MUST roll back atomically!
      final fkBrokenTables = Map<String, List<Map<String, Object?>>>.from(
        badVerified.tables,
      )..['stores'] = const [];
      final fkBrokenCounts = Map<String, int>.from(
        badVerified.manifest.rowCounts,
      )..['stores'] = 0;
      final fkBrokenEnv = await sealBody(<String, Object?>{
        'formatVersion': BackupRestoreRepository.formatMagic,
        'schemaVersion': db.schemaVersion,
        'businessId': ownerA.business.id,
        'businessName': ownerA.business.name,
        'exportedAtMs': nowMs,
        'exportedByUserId': ownerA.staffUser.id,
        'rowCounts': fkBrokenCounts,
        'tables': fkBrokenTables,
      });
      await expectLater(
        backupRepo.restoreBackupFromJson(
          session: ownerA,
          rawEnvelope: fkBrokenEnv,
          passphrase: 'StrongBackupPass#2026',
        ),
        throwsA(isA<Object>()),
      );
      // Pre-existing live Business A sale still exists because failed restore rolled back atomically!
      expect(
        await posRepo.getSaleById(session: ownerA, saleId: sale1.sale.id),
        isNotNull,
      );

      // 4. Simulate data loss/corruption on Business A, then restore atomically from encrypted file

      await db.customStatement(
        "UPDATE customers SET name = 'CORRUPTED CUSTOMER', current_balance_paisa = 0 WHERE business_id = ?;",
        [ownerA.business.id],
      );
      await db.customStatement(
        'DELETE FROM sale_payments WHERE business_id = ?;',
        [ownerA.business.id],
      );
      await db.customStatement(
        'DELETE FROM sale_items WHERE business_id = ?;',
        [ownerA.business.id],
      );
      await db.customStatement(
        'DELETE FROM customer_ledger_entries WHERE business_id = ?;',
        [ownerA.business.id],
      );
      await db.customStatement('DELETE FROM sales WHERE business_id = ?;', [
        ownerA.business.id,
      ]);

      final outcome = await backupRepo.restoreBackupFromFile(
        session: ownerA,
        backupFile: bakFile,
        passphrase: 'StrongBackupPass#2026',
      );
      expect(outcome.restoredRowCount, greaterThan(0));
      expect(outcome.manifest.businessId, ownerA.business.id);

      // Verify full restoration of Sale 1, Customer Due, Stock, Historical P&L, Audit Chain
      final restoredSale = await posRepo.getSaleById(
        session: ownerA,
        saleId: sale1.sale.id,
      );
      expect(restoredSale, isNotNull);
      expect(restoredSale!.cogsTotalPaisa, 75000);
      expect(restoredSale.items.single.unitCostPaisa, 15000);

      final restoredCusts = await posRepo.listCustomers(session: ownerA);
      expect(restoredCusts.single.name, 'Karim Store Customer');
      expect(restoredCusts.single.currentBalancePaisa, 32500);

      final restoredOil = await catalogRepo.getProductById(
        session: ownerA,
        productId: oil.id,
      );
      // 20 bought - 5 sold + 15 bought - 2 purchase return = 28 pcs
      expect(
        restoredOil!.totalOnHandForStore(ownerA.accessibleStores[0].id),
        28 * ScaledQty.scale,
      );

      final postRestorePnlA = await financeRepo.generateProfitAndLossReport(
        session: ownerA,
      );
      expect(
        postRestorePnlA.grossSalesRevenueExTaxPaisa,
        preBackupPnlA.grossSalesRevenueExTaxPaisa,
      );
      expect(postRestorePnlA.grossCogsPaisa, preBackupPnlA.grossCogsPaisa);
      expect(
        postRestorePnlA.operatingExpensesPaisa,
        preBackupPnlA.operatingExpensesPaisa,
      );
      expect(shiftA.id, isNotEmpty);

      expect(
        (await authRepo.verifyDeviceAuditIntegrity(ownerA)).isValid,
        isTrue,
      );

      // Verify Business B remained completely intact!
      final bizBProducts = await catalogRepo.listProducts(session: ownerB);
      expect(bizBProducts.single.name, 'Smart TV 43"');
      expect(
        bizBProducts.single.totalOnHandForStore(ownerB.activeStore.id),
        4 * ScaledQty.scale,
      );
    });
  });

  group('Hardened Cross-Store Isolation & Multi-Cash Split Regression', () {
    test('Multi-cash split tenders clamp cash drawer increment to exact sale due (excluding customer change)', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      var nowMs = 1798500000000;
      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final writer = LedgerAuditOutboxWriter(db: db);
      final authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final catalogRepo = CatalogInventoryRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final posRepo = PosRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );

      final owner = await authRepo.createBusinessOnboarding(
        businessName: 'Split Cash Shop',
        categories: [BusinessCategory.grocery],
        storeName: 'Main Store',
        storeCode: 'SC-1',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Owner',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
      );
      final units = await catalogRepo.listUnits(owner);
      final pcs = units.firstWhere((u) => u.symbol == 'pcs');
      final item = await catalogRepo.upsertProduct(
        session: owner,
        input: ProductWriteInput(
          name: 'Coffee Tin',
          categoryName: 'Beverage',
          baseUnitId: pcs.id,
          assignedStoreIds: [owner.activeStore.id],
          variants: const [
            ProductVariantInput(
              sku: 'COF-1',
              variantName: '200g',
              purchasePricePaisa: 30000,
              sellingPricePaisa: 40000,
            ),
          ],
        ),
      );
      await catalogRepo.adjustStock(
        session: owner,
        storeId: owner.activeStore.id,
        variantId: item.primaryVariant.id,
        inputQtyDeltaScaled: 5 * ScaledQty.scale,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Opening stock',
      );

      final shift = await posRepo.openCashShift(
        session: owner,
        openingCashPaisa: 10000, // 100.00 float
      );

      // Customer pays with two separate cash lines: 300.00 + 200.00 = 500.00 on 400.00 total.
      // Change = 100.00. Expected cash in drawer MUST be 100.00 + 400.00 = 500.00 (50000 paisa), NOT 60000!
      final saleRes = await posRepo.commitSale(
        session: owner,
        input: SaleCheckoutInput(
          idempotencyKey: 'split-cash-clamp',
          lines: [
            CartLineDraft(
              lineKey: 'c1',
              productId: item.id,
              variantId: item.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: item.name,
              qtyScaled: 1 * ScaledQty.scale,
              unitPricePaisa: 40000,
              originalUnitPricePaisa: 40000,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 30000),
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 20000),
          ],
        ),
      );
      expect(saleRes.sale.totalPaisa, 40000);
      expect(saleRes.sale.changeGivenPaisa, 10000);

      final activeShift = await posRepo.getActiveOpenShift(owner);
      expect(activeShift!.id, shift.id);
      expect(activeShift.expectedCashPaisa, 50000);
    });

    test('Cross-store & Cashier repository isolation guards block unauthorized Store-2 & sibling-cashier mutations and reads', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      var nowMs = 1798500000000;
      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final writer = LedgerAuditOutboxWriter(db: db);
      final authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final catalogRepo = CatalogInventoryRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final posRepo = PosRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final financeRepo = FinancePurchasingRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );

      final owner = await authRepo.createBusinessOnboarding(
        businessName: 'Dual Store Isolation Co',
        categories: [BusinessCategory.grocery],
        storeName: 'Store One',
        storeCode: 'S1',
        offlineStockMode: OfflineStockMode.strict,
        additionalStores: const [
          OnboardingStoreInput(
            name: 'Store Two',
            code: 'S2',
            offlineStockMode: OfflineStockMode.allocated,
          ),
        ],
        ownerFullName: 'Owner',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
      );
      final store1 = owner.accessibleStores[0];
      final store2 = owner.accessibleStores[1];
      final roles = await authRepo.listRoles(owner);
      final managerRole = roles.firstWhere((r) => r.code == 'manager');
      final cashierRole = roles.firstWhere((r) => r.code == 'cashier');

      await authRepo.createStaffUser(
        session: owner,
        fullName: 'Store1 Manager',
        username: 'mgr_s1',
        password: 'password123',
        roleId: managerRole.id,
        storeIds: [store1.id],
      );
      await authRepo.createStaffUser(
        session: owner,
        fullName: 'Cashier Alpha',
        username: 'cash_a',
        password: 'password123',
        roleId: cashierRole.id,
        storeIds: [store1.id],
      );

      final mgrS1 = await authRepo.authenticateWithPassword(
        businessId: owner.business.id,
        username: 'mgr_s1',
        password: 'password123',
      );
      final cashA = await authRepo.authenticateWithPassword(
        businessId: owner.business.id,
        username: 'cash_a',
        password: 'password123',
      );

      // Seed Store 2 data as Owner using a dedicated Store 2 vault device
      final vaultS2 = LocalSecurityVaultService(InMemorySecureVault());
      final authRepoS2 = TenancyAuthRepository(
        db: db,
        vaultService: vaultS2,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
        clockUtcMs: () => nowMs++,
      );
      final ownerS2Init = await authRepoS2.authenticateWithPassword(
        businessId: owner.business.id,
        username: 'owner',
        password: 'password123',
      );
      final ownerS2 = await authRepoS2.switchActiveStore(
        session: ownerS2Init,
        storeId: store2.id,
      );
      await authRepo.registerOrUpdateDevice(
        session: ownerS2,
        deviceId: ownerS2.device.id,
        deviceName: 'Store 2 POS',
        storeId: store2.id,
      );

      final units = await catalogRepo.listUnits(owner);
      final pcs = units.firstWhere((u) => u.symbol == 'pcs');
      final item = await catalogRepo.upsertProduct(
        session: owner,
        input: ProductWriteInput(
          name: 'Milk Powder',
          categoryName: 'Dairy',
          baseUnitId: pcs.id,
          assignedStoreIds: [store1.id, store2.id],
          variants: const [
            ProductVariantInput(
              sku: 'MILK-1',
              variantName: '400g',
              purchasePricePaisa: 30000,
              sellingPricePaisa: 42000,
            ),
          ],
        ),
      );
      await catalogRepo.adjustStock(
        session: owner,
        storeId: store1.id,
        variantId: item.primaryVariant.id,
        inputQtyDeltaScaled: 10 * ScaledQty.scale,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Opening stock',
      );
      await catalogRepo.adjustStock(
        session: owner,
        storeId: store2.id,
        variantId: item.primaryVariant.id,
        inputQtyDeltaScaled: 10 * ScaledQty.scale,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Opening stock',
      );

      final sup = await financeRepo.upsertSupplier(
        session: owner,
        name: 'Dairy Supplier',
      );
      final purS2 = await financeRepo.createPurchase(
        session: ownerS2,
        input: PurchaseCreateInput(
          idempotencyKey: 'pur-s2-iso',
          storeId: store2.id,
          supplierId: sup.id,
          items: [
            PurchaseLineInput(
              variantId: item.primaryVariant.id,
              qtyScaled: 5 * ScaledQty.scale,
              unitCostPaisa: 30000,
            ),
          ],
        ),
      );
      final expCats = await financeRepo.ensureDefaultExpenseCategories(
        owner.business.id,
      );
      final expS2 = await financeRepo.recordExpense(
        session: ownerS2,
        idempotencyKey: 'exp-s2-iso',
        storeId: store2.id,
        categoryId: expCats.first.id,
        title: 'S2 Utilities',
        amountPaisa: 9000,
      );
      final shiftS2 = await posRepo.openCashShift(
        session: ownerS2,
        openingCashPaisa: 20000,
      );
      final heldS2 = await posRepo.holdCart(
        session: ownerS2,
        label: 'S2 Held',
        payload: HeldCartPayload(
          lines: [
            CartLineDraft(
              lineKey: 'held-s2',
              productId: item.id,
              variantId: item.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: item.name,
              qtyScaled: 1 * ScaledQty.scale,
              unitPricePaisa: 42000,
              originalUnitPricePaisa: 42000,
            ),
          ],
        ),
      );
      final saleS2 = await posRepo.commitSale(
        session: ownerS2,
        input: SaleCheckoutInput(
          idempotencyKey: 'sale-s2-iso',
          lines: [
            CartLineDraft(
              lineKey: 'm1',
              productId: item.id,
              variantId: item.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: item.name,
              qtyScaled: 1 * ScaledQty.scale,
              unitPricePaisa: 42000,
              originalUnitPricePaisa: 42000,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 42000),
          ],
        ),
      );
      // Owner Sale in Store 1 (Cashier Alpha did NOT ring it!)
      await posRepo.commitSale(
        session: owner,
        input: SaleCheckoutInput(
          idempotencyKey: 'sale-s1-owner-iso',
          lines: [
            CartLineDraft(
              lineKey: 'm2',
              productId: item.id,
              variantId: item.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: item.name,
              qtyScaled: 1 * ScaledQty.scale,
              unitPricePaisa: 42000,
              originalUnitPricePaisa: 42000,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 42000),
          ],
        ),
      );

      // Assert Store 1 Manager cannot mutate OR inspect Store 2 resources directly
      await expectLater(
        posRepo.grantOfflineAllocation(
          session: mgrS1,
          storeId: store2.id,
          deviceId: ownerS2.device.id,
          variantId: item.primaryVariant.id,
          allocatedQtyScaled: 2 * ScaledQty.scale,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        posRepo.listOfflineAllocations(session: mgrS1, storeId: store2.id),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        posRepo.deleteHeldCart(session: mgrS1, heldCartId: heldS2.id),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        posRepo.recordCashDrawerMovement(
          session: mgrS1,
          shiftId: shiftS2.id,
          type: CashDrawerMovementType.payIn,
          amountPaisa: 1000,
          reason: 'Probe',
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        posRepo.closeCashShift(
          session: mgrS1,
          shiftId: shiftS2.id,
          countedCashPaisa: 62000,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        posRepo.voidSale(
          session: mgrS1,
          input: SaleVoidInput(
            idempotencyKey: 'void-probe',
            saleId: saleS2.sale.id,
            reason: 'Cross store probe',
          ),
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        posRepo.processSaleReturn(
          session: mgrS1,
          input: SaleReturnInput(
            idempotencyKey: 'ret-probe',
            saleId: saleS2.sale.id,
            refundMethod: 'cash',
            reason: 'Cross store probe',
            items: [
              SaleReturnLineInput(
                saleItemId: saleS2.sale.items.single.id,
                qtyScaled: 1 * ScaledQty.scale,
              ),
            ],
          ),
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        financeRepo.getPurchaseById(session: mgrS1, purchaseId: purS2.id),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        financeRepo.createPurchaseReturn(
          session: mgrS1,
          input: PurchaseReturnCreateInput(
            idempotencyKey: 'pret-probe',
            purchaseId: purS2.id,
            settlementMethod: 'supplier_credit',
            reason: 'Cross store probe',
            items: [
              PurchaseReturnLineInput(
                purchaseItemId: purS2.items.single.id,
                qtyScaled: 1 * ScaledQty.scale,
              ),
            ],
          ),
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        financeRepo.recordExpense(
          session: mgrS1,
          idempotencyKey: 'exp-probe',
          storeId: store2.id,
          categoryId: expCats.first.id,
          title: 'Unauthorized S2 Exp',
          amountPaisa: 500,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        financeRepo.reverseExpense(
          session: mgrS1,
          expenseId: expS2.id,
          reason: 'Cross store probe',
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        authRepo.updateStoreOfflineMode(
          session: mgrS1,
          storeId: store2.id,
          mode: OfflineStockMode.strict,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        authRepo.updateStore(
          session: mgrS1,
          storeId: store2.id,
          name: 'Hijacked',
          code: 'S2',
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        authRepo.revokeDevice(
          session: mgrS1,
          targetDeviceId: ownerS2.device.id,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Manager without store.manage cannot list devices, AND a store-scoped role holding store.manage excludes Store 2 devices
      await expectLater(
        authRepo.listDevices(mgrS1),
        throwsA(isA<PermissionDeniedException>()),
      );

      final s1StoreMgrRole = await authRepo.createCustomRole(
        session: owner,
        name: 'Branch Admin S1',
        maxDiscountBps: 500,
        permissions: [
          HishabPermission.storeManage,
          HishabPermission.posShiftManage,
        ],
      );
      await authRepo.createStaffUser(
        session: owner,
        fullName: 'S1 Branch Admin',
        username: 'admin_s1',
        password: 'password123',
        roleId: s1StoreMgrRole.id,
        storeIds: [store1.id],
      );
      final adminS1 = await authRepo.authenticateWithPassword(
        businessId: owner.business.id,
        username: 'admin_s1',
        password: 'password123',
      );
      final adminDevices = await authRepo.listDevices(adminS1);
      expect(adminDevices.any((d) => d.id == ownerS2.device.id), isFalse);

      // Cashier Alpha listPaymentHistory in Store 1 must NOT leak Owner's Store 1 sale or any Store 2 expenses/purchases
      final cashierHistory = await financeRepo.listPaymentHistory(
        session: cashA,
      );
      expect(cashierHistory, isEmpty);
    });
  });
}
