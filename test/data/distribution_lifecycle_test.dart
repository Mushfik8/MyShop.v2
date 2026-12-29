import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/finance_models.dart';
import 'package:hishabflow/core/domain/licensing_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/hardware/esc_pos_receipt_builder.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Commercial Distribution Lifecycle Verification', () {
    test('Clean install -> persistent WAL DB & vault -> simulated upgrade migration (v5->v6) preserves all business data, device ID, license, and audit chain', () async {
      final installDir = Directory.systemTemp.createTempSync('hishab_inst_');
      addTearDown(() {
        if (installDir.existsSync()) {
          installDir.deleteSync(recursive: true);
        }
      });
      final dbFile = File('${installDir.path}/hishabflow_local_v1.sqlite');
      final persistentVault = InMemorySecureVault();
      final vendorKp = await Ed25519().newKeyPair();
      final vendorPub = await vendorKp.extractPublicKey();
      const clockMs = 1798500000000;

      late String bizId;
      late String store1Id;
      late String prodId;
      late String deviceIdBeforeUpgrade;
      late String saleId;

      // 1. Clean Installation Session
      {
        final db = AppDatabase.openAtFile(dbFile);
        final vault = LocalSecurityVaultService(persistentVault);
        final writer = LedgerAuditOutboxWriter(db: db);
        final authRepo = TenancyAuthRepository(
          db: db,
          vaultService: vault,
          passwordHasher: PasswordHasher(defaultIterations: 1000),
          licenseVerifier: HishabLicenseVerifier(
            vendorPublicKeyBytes: vendorPub.bytes,
          ),
          ledgerWriter: writer,
          clockUtcMs: () => clockMs,
        );
        final catRepo = CatalogInventoryRepository(
          db: db,
          ledgerWriter: writer,
          clockUtcMs: () => clockMs,
        );
        final finRepo = FinancePurchasingRepository(
          db: db,
          ledgerWriter: writer,
          clockUtcMs: () => clockMs,
        );
        final posRepo = PosRepository(
          db: db,
          ledgerWriter: writer,
          clockUtcMs: () => clockMs,
        );

        final owner = await authRepo.createBusinessOnboarding(
          businessName: 'Sonar Bangla Retail',
          categories: [BusinessCategory.grocery],
          storeName: 'Motijheel Main',
          storeCode: 'MTJ-01',
          offlineStockMode: OfflineStockMode.strict,
          ownerFullName: 'Habib Rahman',
          ownerUsername: 'habib',
          ownerPassword: 'password123',
          deviceName: 'Windows Register 1',
        );
        bizId = owner.business.id;
        store1Id = owner.activeStore.id;
        deviceIdBeforeUpgrade = owner.device.id;

        final claims = LicenseClaims(
          licenseId: 'lic-upgrade-keep-1',
          customerName: 'Sonar Bangla Retail',
          businessId: bizId,
          tier: LicenseTier.multiStore,
          maxStores: 4,
          maxDevices: 8,
          issuedAtMs: clockMs,
          expiresAtMs: clockMs + 86400000 * 365,
        );
        final env = await HishabLicenseVerifier.signClaims(
          claims: claims,
          privateKeyPair: vendorKp,
        );
        await authRepo.activateLicenseToken(
          session: owner,
          tokenString: env.encodeTokenString(),
        );

        final pcs = (await catRepo.listUnits(owner))
            .firstWhere((u) => u.symbol == 'pcs');
        final tea = await catRepo.upsertProduct(
          session: owner,
          input: ProductWriteInput(
            name: 'Premium Loose Tea 500g',
            categoryName: 'Tea',
            baseUnitId: pcs.id,
            assignedStoreIds: [store1Id],
            variants: const [
              ProductVariantInput(
                sku: 'TEA-500',
                variantName: 'Pack',
                purchasePricePaisa: 22000,
                sellingPricePaisa: 30000,
              ),
            ],
          ),
        );
        prodId = tea.id;
        final sup = await finRepo.upsertSupplier(
          session: owner,
          name: 'Sylhet Tea Co',
        );
        await finRepo.createPurchase(
          session: owner,
          input: PurchaseCreateInput(
            idempotencyKey: 'inst-pur-1',
            storeId: store1Id,
            supplierId: sup.id,
            items: [
              PurchaseLineInput(
                variantId: tea.primaryVariant.id,
                qtyScaled: 12 * ScaledQty.scale,
                unitCostPaisa: 22000,
              ),
            ],
          ),
        );
        final cust = await posRepo.upsertCustomer(
          session: owner,
          name: 'Karim Traders',
          creditLimitPaisa: 100000,
        );
        final res = await posRepo.commitSale(
          session: owner,
          input: SaleCheckoutInput(
            idempotencyKey: 'inst-sale-1',
            customerId: cust.id,
            lines: [
              CartLineDraft(
                lineKey: 't1',
                productId: tea.id,
                variantId: tea.primaryVariant.id,
                unitId: pcs.id,
                unitSymbol: 'pcs',
                productName: tea.name,
                qtyScaled: 3 * ScaledQty.scale,
                unitPricePaisa: 30000,
                originalUnitPricePaisa: 30000,
              ),
            ],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 60000,
              ),
              SalePaymentInput(
                method: PosPaymentMethod.customerDue,
                amountPaisa: 30000,
              ),
            ],
          ),
        );
        saleId = res.sale.id;
        await db.close();
      }

      // 2. Simulate Upgrade From Older Installed DB Revision (v5 -> v6) Preserving Live Rows
      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        raw.execute('PRAGMA foreign_keys = OFF;');
        for (final t in const [
          'server_event_log',
          'server_idempotency_log',
          'sync_conflicts',
        ]) {
          raw.execute('DROP TABLE IF EXISTS "$t";');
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
        raw.execute('PRAGMA user_version = 5;');
      } finally {
        raw.close();
      }

      // 3. Open Upgraded v6 Binary Against Preserved Persistent Storage & Vault
      final upgradedDb = AppDatabase.openAtFile(dbFile);
      addTearDown(upgradedDb.close);

      final vault2 = LocalSecurityVaultService(persistentVault);
      final writer2 = LedgerAuditOutboxWriter(db: upgradedDb);
      final authRepo2 = TenancyAuthRepository(
        db: upgradedDb,
        vaultService: vault2,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        licenseVerifier: HishabLicenseVerifier(
          vendorPublicKeyBytes: vendorPub.bytes,
        ),
        ledgerWriter: writer2,
        clockUtcMs: () => clockMs + 5000,
      );
      final catRepo2 = CatalogInventoryRepository(
        db: upgradedDb,
        ledgerWriter: writer2,
        clockUtcMs: () => clockMs + 5000,
      );
      final posRepo2 = PosRepository(
        db: upgradedDb,
        ledgerWriter: writer2,
        clockUtcMs: () => clockMs + 5000,
      );
      final backupRepo2 = BackupRestoreRepository(
        db: upgradedDb,
        vaultService: vault2,
        ledgerWriter: writer2,
        clockUtcMs: () => clockMs + 5000,
      );

      final reAuthed = await authRepo2.authenticateWithPassword(
        businessId: bizId,
        username: 'habib',
        password: 'password123',
      );

      // Device identity, license tier, inventory balance, historical sale, customer due & audit chain preserved
      expect(reAuthed.device.id, deviceIdBeforeUpgrade);
      final lic = await authRepo2.evaluateBusinessLicense(bizId);
      expect(lic.status, LicenseStatus.active);
      expect(lic.claims.tier, LicenseTier.multiStore);
      expect(lic.claims.maxStores, 4);

      final teaReloaded = await catRepo2.getProductById(
        session: reAuthed,
        productId: prodId,
      );
      expect(teaReloaded!.totalOnHandForStore(store1Id), 9 * ScaledQty.scale);

      final saleReloaded = await posRepo2.getSaleById(
        session: reAuthed,
        saleId: saleId,
      );
      expect(saleReloaded!.cogsTotalPaisa, 66000);

      final custsReloaded = await posRepo2.listCustomers(session: reAuthed);
      expect(custsReloaded.single.currentBalancePaisa, 30000);

      expect(
        (await authRepo2.verifyDeviceAuditIntegrity(reAuthed)).isValid,
        isTrue,
      );

      // Post-upgrade backup still exports cleanly
      final archiveJson = await backupRepo2.exportEncryptedBackupJson(
        session: reAuthed,
        passphrase: 'UpgradeBackupPass123',
      );
      final verified = await backupRepo2.verifyBackupJson(
        rawEnvelope: archiveJson,
        passphrase: 'UpgradeBackupPass123',
      );
      expect(verified.manifest.businessName, 'Sonar Bangla Retail');
    });

    test('TCP port 9100 LAN thermal printer streaming transmits valid ESC/POS init, receipt body, cash drawer kick, and cut bytes', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final writer = LedgerAuditOutboxWriter(db: db);
      final authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
      );
      final catRepo = CatalogInventoryRepository(db: db, ledgerWriter: writer);
      final posRepo = PosRepository(db: db, ledgerWriter: writer);

      final owner = await authRepo.createBusinessOnboarding(
        businessName: 'Thermal Socket Mart',
        categories: [BusinessCategory.grocery],
        storeName: 'Dhanmondi',
        storeCode: 'DHN1',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Owner',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
      );
      final pcs = (await catRepo.listUnits(owner))
          .firstWhere((u) => u.symbol == 'pcs');
      final item = await catRepo.upsertProduct(
        session: owner,
        input: ProductWriteInput(
          name: 'Juice 250ml',
          categoryName: 'Drinks',
          baseUnitId: pcs.id,
          assignedStoreIds: [owner.activeStore.id],
          variants: const [
            ProductVariantInput(
              sku: 'JUC-1',
              variantName: 'Pack',
              purchasePricePaisa: 2000,
              sellingPricePaisa: 3500,
            ),
          ],
        ),
      );
      await catRepo.adjustStock(
        session: owner,
        storeId: owner.activeStore.id,
        variantId: item.primaryVariant.id,
        inputQtyDeltaScaled: 5 * ScaledQty.scale,
        reason: StockAdjustmentReason.openingStock,
        reasonNote: 'Opening',
      );
      final saleRes = await posRepo.commitSale(
        session: owner,
        input: SaleCheckoutInput(
          idempotencyKey: 'escpos-tcp-sale',
          lines: [
            CartLineDraft(
              lineKey: 'j1',
              productId: item.id,
              variantId: item.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: item.name,
              qtyScaled: 2 * ScaledQty.scale,
              unitPricePaisa: 3500,
              originalUnitPricePaisa: 3500,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7000),
          ],
        ),
      );

      final escBytes = EscPosReceiptBuilder.buildSaleReceipt(
        business: owner.business,
        store: owner.activeStore,
        sale: saleRes.sale,
        paperWidth: EscPosPaperWidth.mm80,
        kickCashDrawer: true,
      );

      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final receivedCompleter = Completer<Uint8List>();
      server.listen((Socket client) async {
        final collected = BytesBuilder(copy: false);
        await for (final chunk in client) {
          collected.add(chunk);
        }
        await client.close();
        if (!receivedCompleter.isCompleted) {
          receivedCompleter.complete(collected.takeBytes());
        }
      });

      await EscPosReceiptBuilder.sendToNetworkPrinter(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        bytes: escBytes,
      );

      final wireBytes = await receivedCompleter.future.timeout(
        const Duration(seconds: 3),
      );
      expect(wireBytes, equals(escBytes));
      // ESC @ init header
      expect(wireBytes.sublist(0, 2), <int>[0x1B, 0x40]);
      // Contains drawer kick pulse ESC p 0 25 250 and feed+cut GS V B 3
      final asciiPreview = String.fromCharCodes(wireBytes);
      expect(asciiPreview, contains('THERMAL SOCKET MART'));
      expect(asciiPreview, contains('Juice 250ml'));
      expect(wireBytes.sublist(wireBytes.length - 9), <int>[
        0x1B,
        0x70,
        0x00,
        0x19,
        0xFA,
        0x1D,
        0x56,
        0x42,
        0x03,
      ]);
    });

    test('HishabLicenseVerifier compile-time resolution and keypair signing flow enforce strict Ed25519 verification', () async {
      expect(
        HishabLicenseVerifier.resolveDefaultVendorPublicKeyBytes().length,
        32,
      );

      final kp = await Ed25519().newKeyPair();
      final pub = await kp.extractPublicKey();
      const claims = LicenseClaims(
        licenseId: 'COM-101',
        customerName: 'Commercial Store',
        businessId: '*',
        tier: LicenseTier.enterprise,
        maxStores: 20,
        maxDevices: 50,
        issuedAtMs: 1798500000000,
        expiresAtMs: 1798500000000 + 86400000 * 365,
      );
      final token = (await HishabLicenseVerifier.signClaims(
        claims: claims,
        privateKeyPair: kp,
      )).encodeTokenString();

      final parsed = SignedLicenseEnvelope.tryParseTokenString(token);
      expect(parsed, isNotNull);

      final verifier = HishabLicenseVerifier(vendorPublicKeyBytes: pub.bytes);
      final okEval = await verifier.verifyEnvelope(
        envelope: parsed!,
        expectedBusinessId: 'any-biz',
        nowUtcMs: 1798500001000,
      );
      expect(okEval.status, LicenseStatus.active);
      expect(okEval.claims.tier, LicenseTier.enterprise);

      final fallbackVerifier = HishabLicenseVerifier();
      final rejectedByWrongKey = await fallbackVerifier.verifyEnvelope(
        envelope: parsed,
        expectedBusinessId: 'any-biz',
        nowUtcMs: 1798500001000,
      );
      expect(rejectedByWrongKey.status, LicenseStatus.invalidSignature);
    });
  });
}
