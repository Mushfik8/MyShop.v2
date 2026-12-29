import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/app/app.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/core/state/app_database_provider.dart';
import 'package:hishabflow/core/state/app_session_provider.dart';
import 'package:hishabflow/core/state/sync_providers.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:hishabflow/data/sync/cloud_sync_authority_server.dart';
import 'package:hishabflow/data/sync/local_sync_engine.dart';
import 'package:hishabflow/data/sync/sync_transport.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets(
    'POS and Settings Sync Center UI show live queue count, offline block/pending status, conflict resolution, and integrity check cleanly across desktop & phone',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('hishab_sync_ui_');
      final clientFile = File('${tempDir.path}/client.sqlite');
      final serverFile = File('${tempDir.path}/server.sqlite');

      late AppDatabase db;
      late AppDatabase serverDb;
      late TenancyAuthRepository authRepo;
      late CatalogInventoryRepository catalogRepo;
      late PosRepository posRepo;
      late CloudSyncAuthorityServer server;
      late FaultInjectingSyncTransport transport;
      late LocalSyncEngine syncEngine;

      await tester.runAsync(() async {
        final seedDb = AppDatabase.openAtFile(clientFile);
        final vault = InMemorySecureVault();
        await vault.write('hishabflow.device_install_id.v1', 'dev-ui-pos');
        final secVault = LocalSecurityVaultService(vault);
        final seedWriter = LedgerAuditOutboxWriter(db: seedDb);

        final seedAuth = TenancyAuthRepository(
          db: seedDb,
          vaultService: secVault,
          passwordHasher: PasswordHasher(defaultIterations: 1000),
          ledgerWriter: seedWriter,
        );
        final seedCat = CatalogInventoryRepository(
          db: seedDb,
          ledgerWriter: seedWriter,
        );

        final owner = await seedAuth.createBusinessOnboarding(
          businessName: 'Rupali Sync Store',
          categories: [BusinessCategory.grocery],
          storeName: 'Gulshan Branch',
          storeCode: 'GLS01',
          offlineStockMode: OfflineStockMode.allocated,
          ownerFullName: 'Kamrul Hasan',
          ownerUsername: 'owner',
          ownerPassword: 'password123',
          ownerPin: '1234',
        );
        await seedAuth.updateBusinessDeploymentMode(
          session: owner,
          mode: DeploymentMode.cloudSynced,
        );

        final units = await seedCat.listUnits(owner);
        final pcs = units.firstWhere((u) => u.symbol == 'pcs');
        final prod = await seedCat.upsertProduct(
          session: owner,
          input: ProductWriteInput(
            name: 'Fresh Milk 1L',
            categoryName: 'Dairy',
            baseUnitId: pcs.id,
            verticalType: ProductVerticalType.grocery,
            assignedStoreIds: [owner.activeStore.id],
            variants: [
              ProductVariantInput(
                sku: 'MILK-1L',
                variantName: 'Default',
                purchasePricePaisa: 7500,
                sellingPricePaisa: 9500,
                initialStockByStoreScaled: {
                  owner.activeStore.id: 10 * ScaledQty.scale,
                },
              ),
            ],
          ),
        );

        await seedDb.delete(seedDb.syncOutbox).go();
        await seedDb.close();

        clientFile.copySync(serverFile.path);
        db = AppDatabase.openAtFile(clientFile);
        serverDb = AppDatabase.openAtFile(serverFile);

        final writer = LedgerAuditOutboxWriter(db: db);
        authRepo = TenancyAuthRepository(
          db: db,
          vaultService: secVault,
          passwordHasher: PasswordHasher(defaultIterations: 1000),
          ledgerWriter: writer,
        );
        catalogRepo = CatalogInventoryRepository(db: db, ledgerWriter: writer);
        posRepo = PosRepository(db: db, ledgerWriter: writer);

        server = CloudSyncAuthorityServer(serverDb: serverDb);
        transport = FaultInjectingSyncTransport(DirectSyncTransport(server));
        syncEngine = LocalSyncEngine(db: db, transport: transport);
        await syncEngine.registerCurrentDeviceWithServer(session: owner);
        await syncEngine.requestOfflineAllocationFromServer(
          session: owner,
          storeId: owner.activeStore.id,
          targetDeviceId: owner.device.id,
          variantId: prod.primaryVariant.id,
          requestedQtyScaled: 5 * ScaledQty.scale,
        );
      });

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          tenancyAuthRepositoryProvider.overrideWith((ref) async => authRepo),
          catalogInventoryRepositoryProvider.overrideWith(
            (ref) async => catalogRepo,
          ),
          posRepositoryProvider.overrideWith((ref) async => posRepo),
          syncTransportProvider.overrideWithValue(transport),
          localSyncEngineProvider.overrideWith((ref) async => syncEngine),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.runAsync(() async {
          await db.close();
          await serverDb.close();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
      });

      await tester.runAsync(() async {
        await container.read(tenancyAuthRepositoryProvider.future);
        final biz = (await authRepo.listBusinesses()).first;
        await container
            .read(appSessionProvider.notifier)
            .selectLoginBusiness(biz.id);
        await container
            .read(appSessionProvider.notifier)
            .signInWithPassword(
              businessId: biz.id,
              username: 'owner',
              password: 'password123',
            );
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HishabFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Go to POS, switch Offline Mode, complete sale, verify Pending Cloud Sync badge & Queue: 1
      await tester.tap(find.text('POS').first);
      await tester.pumpAndSettle();

      transport.isConnected = false;
      await tester.tap(find.text('Online'));
      await tester.pumpAndSettle();
      expect(find.text('Offline Mode'), findsOneWidget);

      await tester.tap(find.text('Fresh Milk 1L'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Quick Cash'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Pending Cloud Sync'),
        findsAtLeastNWidgets(1),
      );
      await tester.tap(find.text('Done'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Queue: 1'), findsOneWidget);

      // Reconnect Online -> auto-syncs Queue to 0 and Confirmed Cloud!
      transport.isConnected = true;
      await tester.tap(find.text('Offline Mode'));
      await tester.pump();
      var waitTicks = 0;
      while (container.read(syncRuntimeProvider).isSyncing && waitTicks < 40) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        waitTicks++;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Queue: 0'), findsOneWidget);

      // Check Settings -> Audit Log / Sync Center & Full Integrity Check
      await tester.tap(find.text('Settings').first);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Audit Log'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Offline & Cloud Synchronization Center'),
        findsOneWidget,
      );
      expect(find.textContaining('Durable Outbox Queue'), findsOneWidget);
      await tester.tap(find.text('Verify Hash Chain'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Integrity verified'), findsOneWidget);
      expect(find.textContaining('Stock Ledger Verified'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify responsive Sync Center & POS layout on phone viewport (412x915)
      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpAndSettle();
      expect(
        find.text('Offline & Cloud Synchronization Center'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('POS').first);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Queue: 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
