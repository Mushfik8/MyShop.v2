import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/sync_models.dart';
import 'package:hishabflow/core/domain/tenancy_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/finance_purchasing_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:hishabflow/data/sync/cloud_sync_authority_server.dart';
import 'package:hishabflow/data/sync/local_sync_engine.dart';
import 'package:hishabflow/data/sync/sync_transport.dart';

class _DeviceNode {
  _DeviceNode({
    required this.db,
    required this.vault,
    required this.authRepo,
    required this.catalogRepo,
    required this.posRepo,
    required this.financeRepo,
    required this.syncEngine,
    required this.session,
    required this.file,
  });

  final AppDatabase db;
  final InMemorySecureVault vault;
  final TenancyAuthRepository authRepo;
  final CatalogInventoryRepository catalogRepo;
  final PosRepository posRepo;
  final FinancePurchasingRepository financeRepo;
  final LocalSyncEngine syncEngine;
  final AuthenticatedStaffSession session;
  final File file;
}

class _SyncTestCluster {
  _SyncTestCluster({
    required this.tempDir,
    required this.serverFile,
    required this.serverDb,
    required this.server,
    required this.deviceA,
    required this.deviceB,
    required this.product,
    required this.customer,
  });

  final Directory tempDir;
  final File serverFile;
  AppDatabase serverDb;
  CloudSyncAuthorityServer server;
  final _DeviceNode deviceA;
  final _DeviceNode deviceB;
  final ProductAggregate product;
  final CustomerEntity customer;

  Future<void> dispose() async {
    await deviceA.db.close();
    await deviceB.db.close();
    await serverDb.close();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } on Object catch (_) {}
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    HttpOverrides.global = null;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  Future<_SyncTestCluster> createCluster({
    int initialStockPcs = 10,
    OfflineStockMode stockMode = OfflineStockMode.strict,
    int initialTimeMs = 1798500000000,
    int Function()? clockA,
    int Function()? clockB,
    int Function()? serverClock,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('hishab_sync_test_');
    final templateFile = File('${tempDir.path}/template.sqlite');
    final serverFile = File('${tempDir.path}/server.sqlite');
    final devAFile = File('${tempDir.path}/device_a.sqlite');
    final devBFile = File('${tempDir.path}/device_b.sqlite');

    var seedNow = initialTimeMs - 100000;
    final tplDb = AppDatabase.openAtFile(templateFile);
    final tplVault = InMemorySecureVault();
    await tplVault.write('hishabflow.device_install_id.v1', 'dev-seed');
    final tplSecVault = LocalSecurityVaultService(tplVault);
    final tplWriter = LedgerAuditOutboxWriter(db: tplDb);
    final tplAuth = TenancyAuthRepository(
      db: tplDb,
      vaultService: tplSecVault,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
      ledgerWriter: tplWriter,
      clockUtcMs: () => seedNow++,
    );
    final tplCat = CatalogInventoryRepository(
      db: tplDb,
      ledgerWriter: tplWriter,
      clockUtcMs: () => seedNow++,
    );
    final tplPos = PosRepository(
      db: tplDb,
      ledgerWriter: tplWriter,
      clockUtcMs: () => seedNow++,
    );

    final owner = await tplAuth.createBusinessOnboarding(
      businessName: 'Padma Sync Mart',
      categories: [BusinessCategory.grocery],
      storeName: 'Motijheel Main',
      storeCode: 'MTJ01',
      offlineStockMode: stockMode,
      ownerFullName: 'Kamrul Hasan',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );
    await tplAuth.updateBusinessDeploymentMode(
      session: owner,
      mode: DeploymentMode.cloudSynced,
      cloudEndpointUrl: 'http://127.0.0.1:0',
    );

    final units = await tplCat.listUnits(owner);
    final pcs = units.firstWhere((u) => u.symbol == 'pcs');

    final product = await tplCat.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Napa Extra 500mg',
        categoryName: 'Pharmacy',
        baseUnitId: pcs.id,
        verticalType: ProductVerticalType.general,
        trackInventory: true,
        lowStockThresholdScaled: 2 * ScaledQty.scale,
        assignedStoreIds: [owner.activeStore.id],
        variants: [
          ProductVariantInput(
            sku: 'MED-NAPA',
            variantName: 'Default',
            purchasePricePaisa: 1800, // 18.00 cost
            sellingPricePaisa: 2500, // 25.00 sell
            initialStockByStoreScaled: {
              owner.activeStore.id: initialStockPcs * ScaledQty.scale,
            },
          ),
        ],
      ),
    );

    final customer = await tplPos.upsertCustomer(
      session: owner,
      name: 'Rahim Traders',
      phone: '01712345678',
      creditLimitPaisa: 500000,
    );

    // Clear bootstrap outbox rows so devices start with clean sync queues
    await tplDb.delete(tplDb.syncOutbox).go();
    await tplDb.delete(tplDb.devices).go();
    await tplDb.close();

    templateFile.copySync(serverFile.path);
    templateFile.copySync(devAFile.path);
    templateFile.copySync(devBFile.path);

    var sNow = initialTimeMs;
    final srvClockFn = serverClock ?? (() => sNow++);
    final serverDb = AppDatabase.openAtFile(serverFile);
    final server = CloudSyncAuthorityServer(
      serverDb: serverDb,
      clockUtcMs: srvClockFn,
    );

    Future<_DeviceNode> openNode({
      required File dbFile,
      required String deviceId,
      required String deviceName,
      required int Function() clockFn,
    }) async {
      final db = AppDatabase.openAtFile(dbFile);
      final vault = InMemorySecureVault();
      await vault.write('hishabflow.device_install_id.v1', deviceId);
      final secVault = LocalSecurityVaultService(vault);
      final writer = LedgerAuditOutboxWriter(db: db);
      final auth = TenancyAuthRepository(
        db: db,
        vaultService: secVault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
        clockUtcMs: clockFn,
      );
      final cat = CatalogInventoryRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: clockFn,
      );
      final pos = PosRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: clockFn,
      );
      final fin = FinancePurchasingRepository(
        db: db,
        ledgerWriter: writer,
        clockUtcMs: clockFn,
      );

      final biz = (await auth.listBusinesses()).first;
      final session = await auth.authenticateWithPassword(
        businessId: biz.id,
        username: 'owner',
        password: 'password123',
      );
      await auth.registerOrUpdateDevice(
        session: session,
        deviceId: deviceId,
        deviceName: deviceName,
        storeId: session.activeStore.id,
      );
      // Clear local registration outbox op so scenario tests start with 0 queued ops
      await db.delete(db.syncOutbox).go();

      final engine = LocalSyncEngine(
        db: db,
        transport: DirectSyncTransport(server),
        clockUtcMs: clockFn,
      );
      await engine.registerCurrentDeviceWithServer(session: session);

      return _DeviceNode(
        db: db,
        vault: vault,
        authRepo: auth,
        catalogRepo: cat,
        posRepo: pos,
        financeRepo: fin,
        syncEngine: engine,
        session: session,
        file: dbFile,
      );
    }

    var aNow = initialTimeMs;
    var bNow = initialTimeMs;
    final devA = await openNode(
      dbFile: devAFile,
      deviceId: 'dev-pos-a',
      deviceName: 'Counter A (Windows)',
      clockFn: clockA ?? (() => aNow++),
    );
    final devB = await openNode(
      dbFile: devBFile,
      deviceId: 'dev-pos-b',
      deviceName: 'Counter B (Android)',
      clockFn: clockB ?? (() => bNow++),
    );

    return _SyncTestCluster(
      tempDir: tempDir,
      serverFile: serverFile,
      serverDb: serverDb,
      server: server,
      deviceA: devA,
      deviceB: devB,
      product: product,
      customer: customer,
    );
  }

  CartLineDraft makeNapaLine(ProductAggregate p, int pcsQty) {
    return CartLineDraft(
      lineKey: 'napa_${pcsQty}_${p.id}',
      productId: p.id,
      variantId: p.primaryVariant.id,
      unitId: p.baseUnit?.id,
      unitSymbol: 'pcs',
      productName: p.name,
      qtyScaled: pcsQty * ScaledQty.scale,
      unitPricePaisa: 2500,
      originalUnitPricePaisa: 2500,
    );
  }

  test('1. Two devices selling simultaneously converge cleanly via atomic server validation and multi-device reconciliation', () async {
    final cluster = await createCluster(initialStockPcs: 10);
    addTearDown(cluster.dispose);

    final devA = cluster.deviceA;
    final devB = cluster.deviceB;
    final storeId = devA.session.activeStore.id;

    // Device A sells 4 pcs, Device B sells 3 pcs before syncing
    final saleA = await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'sim-sale-a',
        lines: [makeNapaLine(cluster.product, 4)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 10000),
        ],
      ),
    );
    final saleB = await devB.posRepo.commitSale(
      session: devB.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'sim-sale-b',
        lines: [makeNapaLine(cluster.product, 3)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
        ],
      ),
    );
    expect(saleA.sale.syncState, SaleSyncState.pendingSync);
    expect(saleB.sale.syncState, SaleSyncState.pendingSync);

    // Concurrent sync! Server processes atomically: 10 - 4 - 3 = 3 remaining
    final results = await Future.wait([
      devA.syncEngine.syncNow(session: devA.session),
      devB.syncEngine.syncNow(session: devB.session),
    ]);
    expect(results[0].confirmedCount, 1);
    expect(results[1].confirmedCount, 1);
    expect(results[0].rejectedCount, 0);
    expect(results[1].rejectedCount, 0);

    // Final pull so Device A also sees Device B's sale if it pushed first
    await devA.syncEngine.syncNow(session: devA.session);
    await devB.syncEngine.syncNow(session: devB.session);

    final prodA = await devA.catalogRepo.getProductById(
      session: devA.session,
      productId: cluster.product.id,
    );
    final prodB = await devB.catalogRepo.getProductById(
      session: devB.session,
      productId: cluster.product.id,
    );
    expect(prodA!.totalOnHandForStore(storeId), 3 * ScaledQty.scale);
    expect(prodB!.totalOnHandForStore(storeId), 3 * ScaledQty.scale);

    // Reports on BOTH devices reflect all 7 units (175.00 revenue, 126.00 COGS, 49.00 GP)
    final pnlA = await devA.financeRepo.generateProfitAndLossReport(
      session: devA.session,
      storeId: storeId,
    );
    final pnlB = await devB.financeRepo.generateProfitAndLossReport(
      session: devB.session,
      storeId: storeId,
    );
    expect(pnlA.netRevenuePaisa, 17500);
    expect(pnlA.netCogsPaisa, 12600);
    expect(pnlA.grossProfitPaisa, 4900);
    expect(pnlB.netRevenuePaisa, 17500);
    expect(pnlB.grossProfitPaisa, 4900);

    expect(
      (await devA.syncEngine.verifyLocalIntegrity(devA.session)).isFullyHealthy,
      isTrue,
    );
    expect(
      (await devB.syncEngine.verifyLocalIntegrity(devB.session)).isFullyHealthy,
      isTrue,
    );
  });

  test('2. Internet disconnecting during a sale: Strict blocks/parks cleanly; Allocated queues pending confirmation and uploads on reconnect', () async {
    // Part A: Strict mode blocks offline checkout cleanly & supports parking cart
    final strictCluster = await createCluster(
      initialStockPcs: 10,
      stockMode: OfflineStockMode.strict,
    );
    addTearDown(strictCluster.dispose);

    final strictA = strictCluster.deviceA;
    final faultTransport = FaultInjectingSyncTransport(
      DirectSyncTransport(strictCluster.server),
    );
    strictA.syncEngine.transport = faultTransport;

    // Internet disconnects
    faultTransport.isConnected = false;
    await expectLater(
      () => strictA.posRepo.commitSale(
        session: strictA.session,
        input: SaleCheckoutInput(
          idempotencyKey: 'strict-offline-fail',
          isOnline: false,
          lines: [makeNapaLine(strictCluster.product, 2)],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
          ],
        ),
      ),
      throwsA(
        predicate<PosStockPolicyException>(
          (e) =>
              e.code == StockPolicyViolationCode.strictOfflineBlocked &&
              e.canParkCart,
        ),
      ),
    );

    // Cashier parks cart while offline, then connectivity returns and finalizes sale
    final parked = await strictA.posRepo.holdCart(
      session: strictA.session,
      label: 'Strict Offline Customer',
      payload: HeldCartPayload(lines: [makeNapaLine(strictCluster.product, 2)]),
    );
    faultTransport.isConnected = true;
    final finalized = await strictA.posRepo.commitSale(
      session: strictA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'strict-reconnect-complete',
        isOnline: true,
        heldCartIdToDelete: parked.id,
        lines: [makeNapaLine(strictCluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
        ],
      ),
    );
    final resStrict = await strictA.syncEngine.syncNow(
      session: strictA.session,
    );
    expect(resStrict.confirmedCount, 1);
    final afterStrict = await strictA.posRepo.getSaleById(
      session: strictA.session,
      saleId: finalized.sale.id,
    );
    expect(afterStrict!.syncState, SaleSyncState.confirmedCloud);

    // Part B: Allocated mode queues offline sale as Pending Sync & confirms when internet returns
    final allocCluster = await createCluster(
      initialStockPcs: 10,
      stockMode: OfflineStockMode.allocated,
    );
    addTearDown(allocCluster.dispose);
    final allocA = allocCluster.deviceA;
    final allocTransport = FaultInjectingSyncTransport(
      DirectSyncTransport(allocCluster.server),
    );
    allocA.syncEngine.transport = allocTransport;

    await allocA.syncEngine.requestOfflineAllocationFromServer(
      session: allocA.session,
      storeId: allocA.session.activeStore.id,
      targetDeviceId: allocA.session.device.id,
      variantId: allocCluster.product.primaryVariant.id,
      requestedQtyScaled: 5 * ScaledQty.scale,
    );

    allocTransport.isConnected = false;
    final offlineSale = await allocA.posRepo.commitSale(
      session: allocA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'alloc-offline-sale',
        isOnline: false,
        lines: [makeNapaLine(allocCluster.product, 3)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
        ],
      ),
    );
    expect(offlineSale.sale.syncState, SaleSyncState.pendingSync);
    var overview = await allocA.syncEngine.getSyncOverview(
      session: allocA.session,
      isOnline: false,
    );
    expect(overview.connectionStatus, SyncConnectionStatus.offline);
    expect(overview.totalUnsyncedQueueCount, 1);

    // Reconnect -> uploads, validates allocation, marks Confirmed Cloud
    allocTransport.isConnected = true;
    final syncRes = await allocA.syncEngine.syncNow(
      session: allocA.session,
      isOnline: true,
    );
    expect(syncRes.confirmedCount, 1);
    final syncedSale = await allocA.posRepo.getSaleById(
      session: allocA.session,
      saleId: offlineSale.sale.id,
    );
    expect(syncedSale!.syncState, SaleSyncState.confirmedCloud);
    expect(syncedSale.cloudConfirmedAtMs, isNotNull);

    overview = await allocA.syncEngine.getSyncOverview(
      session: allocA.session,
      isOnline: true,
    );
    expect(overview.totalUnsyncedQueueCount, 0);
    expect(overview.lastSuccessfulSyncAtMs, isNotNull);
  });

  test('3. Application closing mid-synchronization recovers interrupted in-flight queue without duplicate server deduction', () async {
    final cluster = await createCluster(initialStockPcs: 10);
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;
    final storeId = devA.session.activeStore.id;

    final sale = await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'crash-mid-sync-sale',
        lines: [makeNapaLine(cluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
        ],
      ),
    );

    final faultTransport = FaultInjectingSyncTransport(
      DirectSyncTransport(cluster.server),
    );
    faultTransport.throwAfterPushCommitOnce = StateError(
      'Simulated abrupt process kill after server commit',
    );
    devA.syncEngine.transport = faultTransport;

    // Sync crashes right after server processed batch, before client persisted ACKs
    await expectLater(
      () => devA.syncEngine.syncNow(session: devA.session),
      throwsStateError,
    );

    // Verify outbox item remained in_flight on disk, while server stock already dropped to 8
    final inFlightBeforeRestart = await (devA.db.select(
      devA.db.syncOutbox,
    )..where((o) => o.status.equals('in_flight'))).get();
    expect(inFlightBeforeRestart.length, 1);

    // Close DB simulating process termination, then reopen persistent DB file
    await devA.db.close();
    final reopenedDb = AppDatabase.openAtFile(devA.file);
    addTearDown(() async {
      // Guarded close if devA.db was already closed by test
      await reopenedDb.close();
    });

    final secVault = LocalSecurityVaultService(devA.vault);
    final writer = LedgerAuditOutboxWriter(db: reopenedDb);
    final authReborn = TenancyAuthRepository(
      db: reopenedDb,
      vaultService: secVault,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
      ledgerWriter: writer,
    );
    final posReborn = PosRepository(db: reopenedDb, ledgerWriter: writer);
    final engineReborn = LocalSyncEngine(
      db: reopenedDb,
      transport: DirectSyncTransport(cluster.server),
    );
    final rebornSession = await authReborn.authenticateWithPassword(
      businessId: devA.session.business.id,
      username: 'owner',
      password: 'password123',
    );

    // Re-run sync after restart: recovers in_flight, hits ServerIdempotencyLog replay (no double deduction!)
    final res = await engineReborn.syncNow(session: rebornSession);
    expect(res.recoveredInFlightCount, 1);
    expect(res.confirmedCount, 1);

    final saleAfterReborn = await posReborn.getSaleById(
      session: rebornSession,
      saleId: sale.sale.id,
    );
    expect(saleAfterReborn!.syncState, SaleSyncState.confirmedCloud);

    // Pull onto Device B: verify stock was deducted ONLY ONCE (10 - 2 = 8, NOT 6!)
    await cluster.deviceB.syncEngine.syncNow(session: cluster.deviceB.session);
    final prodB = await cluster.deviceB.catalogRepo.getProductById(
      session: cluster.deviceB.session,
      productId: cluster.product.id,
    );
    expect(prodB!.totalOnHandForStore(storeId), 8 * ScaledQty.scale);
  });

  test('4. Repeated upload of the same transaction is idempotent on server and never double-deducts stock', () async {
    final cluster = await createCluster(initialStockPcs: 10);
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;
    final storeId = devA.session.activeStore.id;

    await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'repeat-sale-1',
        lines: [makeNapaLine(cluster.product, 3)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
        ],
      ),
    );

    final outboxRows = await (devA.db.select(devA.db.syncOutbox)).get();
    final item = (await devA.syncEngine.listOutboxItems(session: devA.session))
        .single;

    final req = SyncPushBatchRequest(
      businessId: devA.session.business.id,
      deviceId: devA.session.device.id,
      clientLocalTimeMs: 1798500001000,
      items: [item],
    );

    final r1 = await cluster.server.processPushBatch(req);
    final r2 = await cluster.server.processPushBatch(req);
    final r3 = await cluster.server.processPushBatch(req);

    expect(r1.acks.single.accepted, isTrue);
    expect(r1.acks.single.wasIdempotentReplay, isFalse);
    expect(r2.acks.single.accepted, isTrue);
    expect(r2.acks.single.wasIdempotentReplay, isTrue);
    expect(r2.acks.single.serverSeq, r1.acks.single.serverSeq);
    expect(r3.acks.single.wasIdempotentReplay, isTrue);

    final srvEvents = await (cluster.serverDb.select(
      cluster.serverDb.serverEventLog,
    )..where((e) => e.idempotencyKey.equals(item.idempotencyKey))).get();
    expect(srvEvents.length, 1);

    final pull = await cluster.server.pullEvents(
      businessId: devA.session.business.id,
      deviceId: devA.session.device.id,
      afterServerSeq: 0,
      storeId: storeId,
    );
    expect(
      pull.authoritativeStock
          .firstWhere((s) => s.variantId == cluster.product.primaryVariant.id)
          .onHandQtyScaled,
      7 * ScaledQty.scale, // 10 - 3 = 7 ONCE (never 1!)
    );
    expect(outboxRows.length, 1);
  });

  test('5. Two devices selling the last available items: first confirms, second is rejected cleanly without LWW overwrite, preserves original record, reconciles stock & due, and updates reports', () async {
    final cluster = await createCluster(initialStockPcs: 3);
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;
    final devB = cluster.deviceB;
    final storeId = devA.session.activeStore.id;

    // Both sell 2 pcs out of 3 simultaneously!
    final saleA = await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'last-item-a',
        lines: [makeNapaLine(cluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
        ],
      ),
    );
    final saleB = await devB.posRepo.commitSale(
      session: devB.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'last-item-b',
        customerId: cluster.customer.id,
        allowPartialDue: true,
        lines: [makeNapaLine(cluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 2000),
        ], // 20.00 cash + 30.00 due (3000 paisa)
      ),
    );

    // Device A syncs first -> succeeds (3 -> 1 left)
    final resA = await devA.syncEngine.syncNow(session: devA.session);
    expect(resA.confirmedCount, 1);

    // Device B syncs second -> Server atomically sees only 1 left (< 2 requested) -> REJECTED!
    final resB = await devB.syncEngine.syncNow(session: devB.session);
    expect(resB.confirmedCount, 0);
    expect(resB.rejectedCount, 1);

    // Verify Device B preserved original sale row as Rejected (NOT overwritten/deleted!)
    final saleBAfter = await devB.posRepo.getSaleById(
      session: devB.session,
      saleId: saleB.sale.id,
    );
    expect(saleBAfter, isNotNull);
    expect(saleBAfter!.syncState, SaleSyncState.rejected);
    expect(saleBAfter.totalPaisa, 5000);

    // Verify explicit conflict record logged with reason & server snapshot
    final conflictsB = await devB.syncEngine.listConflicts(
      session: devB.session,
    );
    expect(conflictsB.length, 1);
    expect(conflictsB.single.conflictType, SyncConflictType.insufficientStock);
    expect(conflictsB.single.reason, contains('Insufficient server stock'));

    // Verify Device B reconciled stock cleanly to 1 pc (server authority!)
    final prodB = await devB.catalogRepo.getProductById(
      session: devB.session,
      productId: cluster.product.id,
    );
    expect(prodB!.totalOnHandForStore(storeId), 1 * ScaledQty.scale);

    // Verify Customer Baki due on Device B (3000 paisa) was reversed cleanly!
    final custsB = await devB.posRepo.listCustomers(session: devB.session);
    expect(
      custsB.firstWhere((c) => c.id == cluster.customer.id).currentBalancePaisa,
      0,
    );

    // Verify Reports on Device B reflect ONLY confirmed sale A (2 pcs = 50.00 revenue), NOT rejected sale B!
    final pnlB = await devB.financeRepo.generateProfitAndLossReport(
      session: devB.session,
      storeId: storeId,
    );
    expect(pnlB.netRevenuePaisa, 5000);
    expect(pnlB.netCogsPaisa, 3600);
    expect(pnlB.grossProfitPaisa, 1400);
    expect(saleA.sale.id, isNotEmpty);
    expect(
      (await devB.syncEngine.verifyLocalIntegrity(devB.session)).isFullyHealthy,
      isTrue,
    );
  });

  test('6. Stock allocation exhaustion enforced both locally offline and atomically on server without encroaching on unallocated pool or sibling devices', () async {
    final cluster = await createCluster(
      initialStockPcs: 10,
      stockMode: OfflineStockMode.allocated,
    );
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;
    final devB = cluster.deviceB;
    final storeId = devA.session.activeStore.id;
    final varId = cluster.product.primaryVariant.id;

    // Grant Epoch 1 = 4 pcs to Dev A, Epoch 2 = 4 pcs to Dev B -> 2 pcs remain in unallocated online pool
    final allocA = await devA.syncEngine.requestOfflineAllocationFromServer(
      session: devA.session,
      storeId: storeId,
      targetDeviceId: devA.session.device.id,
      variantId: varId,
      requestedQtyScaled: 4 * ScaledQty.scale,
    );
    await devB.syncEngine.requestOfflineAllocationFromServer(
      session: devB.session,
      storeId: storeId,
      targetDeviceId: devB.session.device.id,
      variantId: varId,
      requestedQtyScaled: 4 * ScaledQty.scale,
    );
    await devA.syncEngine.syncNow(session: devA.session);

    // Online check: only 2 unallocated left, trying 3 fails!
    await expectLater(
      () => devA.posRepo.commitSale(
        session: devA.session,
        input: SaleCheckoutInput(
          idempotencyKey: 'online-over-pool',
          isOnline: true,
          lines: [makeNapaLine(cluster.product, 3)],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
          ],
        ),
      ),
      throwsA(isA<PosStockPolicyException>()),
    );

    // Offline on Dev A: sells 3 pcs (1 quota left)
    await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'alloc-exhaust-1',
        isOnline: false,
        lines: [makeNapaLine(cluster.product, 3)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
        ],
      ),
    );

    // Offline selling 2 more fails cleanly with allocationExceeded
    await expectLater(
      () => devA.posRepo.commitSale(
        session: devA.session,
        input: SaleCheckoutInput(
          idempotencyKey: 'alloc-exhaust-over',
          isOnline: false,
          lines: [makeNapaLine(cluster.product, 2)],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
          ],
        ),
      ),
      throwsA(
        predicate<PosStockPolicyException>(
          (e) => e.code == StockPolicyViolationCode.allocationExceeded,
        ),
      ),
    );

    // Sells final 1 unit (4/4 consumed), then 1 more fails cleanly
    await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'alloc-exhaust-last',
        isOnline: false,
        lines: [makeNapaLine(cluster.product, 1)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 2500),
        ],
      ),
    );
    await expectLater(
      () => devA.posRepo.commitSale(
        session: devA.session,
        input: SaleCheckoutInput(
          idempotencyKey: 'alloc-exhaust-5th',
          isOnline: false,
          lines: [makeNapaLine(cluster.product, 1)],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 2500),
          ],
        ),
      ),
      throwsA(isA<PosStockPolicyException>()),
    );

    // Upload all 4 sold from Dev A -> server confirms all 4!
    final resA = await devA.syncEngine.syncNow(session: devA.session);
    expect(resA.confirmedCount, 2);

    // Even if a buggy/crafted outbox op attempts to push a 5th unit referencing Epoch 1 on Server:
    final craftedItem = SyncOutboxItemEntity(
      id: 'crafted-over-alloc',
      businessId: devA.session.business.id,
      deviceId: devA.session.device.id,
      localSeq: 999,
      operationType: 'COMMIT_SALE',
      entityType: 'sale',
      entityId: 'crafted-sale',
      idempotencyKey: 'crafted-alloc-exhaust',
      payload: <String, Object?>{
        'sale_id': 'crafted-sale',
        'store_id': storeId,
        'stock_mode_used': SaleStockModeUsed.allocatedOffline.code,
        'allocation_epoch_id': allocA.allocationEpochId,
        'items': [
          <String, Object?>{
            'variant_id': varId,
            'base_qty_scaled': 1 * ScaledQty.scale,
            'is_manual_item': false,
            'track_inventory': true,
            'allocation_epoch_id': allocA.allocationEpochId,
          },
        ],
      },
      status: SyncOutboxStatus.pending,
      attemptCount: 0,
      nextRetryAtMs: 0,
      createdAtMs: 1798500000000,
    );
    final pushResp = await cluster.server.processPushBatch(
      SyncPushBatchRequest(
        businessId: devA.session.business.id,
        deviceId: devA.session.device.id,
        clientLocalTimeMs: 1798500000000,
        items: [craftedItem],
      ),
    );
    expect(pushResp.acks.single.accepted, isFalse);
    expect(
      pushResp.acks.single.conflictType,
      SyncConflictType.allocationExhausted,
    );
  });

  test('7. Network timeout triggers exponential backoff schedule and recovers cleanly without data loss', () async {
    var fakeClock = 1798500000000;
    final cluster = await createCluster(
      initialStockPcs: 10,
      clockA: () => fakeClock,
      serverClock: () => fakeClock,
    );
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;

    final faultTransport = FaultInjectingSyncTransport(
      DirectSyncTransport(cluster.server),
    );
    faultTransport.simulateTimeout = true;
    devA.syncEngine.transport = faultTransport;

    final sale = await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'timeout-retry-sale',
        lines: [makeNapaLine(cluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
        ],
      ),
    );

    // Attempt #1 -> times out -> retryWait with attemptCount = 1 (~2000ms backoff)
    final res1 = await devA.syncEngine.syncNow(session: devA.session);
    expect(res1.hadTransientFailure, isTrue);
    var item = (await devA.syncEngine.listOutboxItems(session: devA.session))
        .single;
    expect(item.status, SyncOutboxStatus.retryWait);
    expect(item.attemptCount, 1);
    final firstNextRetry = item.nextRetryAtMs;
    expect(firstNextRetry, greaterThanOrEqualTo(fakeClock + 2000));
    expect(firstNextRetry, lessThanOrEqualTo(fakeClock + 2300));

    // Attempt before backoff expires -> skips push cleanly
    fakeClock += 500;
    final skipped = await devA.syncEngine.syncNow(session: devA.session);
    expect(skipped.pushedCount, 0);

    // Advance past attempt 1 backoff & timeout again -> attempt 2 exponential backoff (~4000ms)
    fakeClock = firstNextRetry + 10;
    final res2 = await devA.syncEngine.syncNow(session: devA.session);
    expect(res2.hadTransientFailure, isTrue);
    item = (await devA.syncEngine.listOutboxItems(session: devA.session))
        .single;
    expect(item.attemptCount, 2);
    expect(
      item.nextRetryAtMs - (firstNextRetry + 10),
      greaterThanOrEqualTo(4000),
    );

    // Network recovers -> sync after backoff succeeds & clears error
    fakeClock = item.nextRetryAtMs + 10;
    faultTransport.simulateTimeout = false;
    final recovered = await devA.syncEngine.syncNow(session: devA.session);
    expect(recovered.hadTransientFailure, isFalse);
    expect(recovered.confirmedCount, 1);

    final saleAfter = await devA.posRepo.getSaleById(
      session: devA.session,
      saleId: sale.sale.id,
    );
    expect(saleAfter!.syncState, SaleSyncState.confirmedCloud);
    final overview = await devA.syncEngine.getSyncOverview(
      session: devA.session,
      isOnline: true,
    );
    expect(overview.lastError, isNull);
    expect(overview.lastSuccessfulSyncAtMs, isNotNull);
  });

  test('8. Server restart preserves durable server state, idempotency log, and allows pending/retried HTTP sync recovery', () async {
    final cluster = await createCluster(initialStockPcs: 10);
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;
    final devB = cluster.deviceB;
    final storeId = devA.session.activeStore.id;

    // Start real HTTP loopback server bound to port 0
    var httpSrv = HttpLoopbackSyncServer(cluster.server);
    await httpSrv.start();
    final httpClientA = HttpSyncTransportClient(baseUri: httpSrv.baseUri);
    final httpClientB = HttpSyncTransportClient(baseUri: httpSrv.baseUri);
    addTearDown(() async {
      httpClientA.close();
      httpClientB.close();
      await httpSrv.stop();
    });

    devA.syncEngine.transport = httpClientA;
    devB.syncEngine.transport = httpClientB;

    // Sale #1 synced cleanly over HTTP
    await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'http-before-restart-1',
        lines: [makeNapaLine(cluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
        ],
      ),
    );
    final resBefore = await devA.syncEngine.syncNow(session: devA.session);
    expect(resBefore.confirmedCount, 1);

    // STOP HTTP Server & close server SQLite DB completely!
    await httpSrv.stop(force: true);
    await cluster.serverDb.close();

    // Sale #2 attempted while server is down -> queued in retryWait!
    await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'http-while-restarting-2',
        lines: [makeNapaLine(cluster.product, 3)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
        ],
      ),
    );
    final downRes = await devA.syncEngine.syncNow(session: devA.session);
    expect(downRes.hadTransientFailure, isTrue);

    // RESTART Server on persistent serverDb file + new HTTP port!
    cluster.serverDb = AppDatabase.openAtFile(cluster.serverFile);
    cluster.server = CloudSyncAuthorityServer(serverDb: cluster.serverDb);
    httpSrv = HttpLoopbackSyncServer(cluster.server);
    await httpSrv.start();
    httpClientA.baseUri = httpSrv.baseUri;
    httpClientB.baseUri = httpSrv.baseUri;

    // Retrying Sale #2 succeeds immediately; AND re-uploading Sale #1 idempotencyKey hits persistent ServerIdempotencyLog!
    final afterRestart = await devA.syncEngine.syncNow(
      session: devA.session,
      forceRetryImmediately: true,
    );
    expect(afterRestart.hadTransientFailure, isFalse);
    expect(afterRestart.confirmedCount, 1);

    final sale1Item = (await devA.syncEngine.listOutboxItems(
      session: devA.session,
    )).last; // earliest created item (Sale #1)
    final dupCheck = await httpClientA.pushBatch(
      SyncPushBatchRequest(
        businessId: devA.session.business.id,
        deviceId: devA.session.device.id,
        clientLocalTimeMs: 1798500005000,
        items: [sale1Item],
      ),
    );
    expect(dupCheck.acks.single.wasIdempotentReplay, isTrue);

    // Device B pulls over restarted HTTP server -> sees exact remaining stock 10 - 2 - 3 = 5 pcs
    await devB.syncEngine.syncNow(session: devB.session);
    final prodB = await devB.catalogRepo.getProductById(
      session: devB.session,
      productId: cluster.product.id,
    );
    expect(prodB!.totalOnHandForStore(storeId), 5 * ScaledQty.scale);
  });

  test('9. Conflicting stock adjustments reject stale writes via optimistic version checks without Last-Write-Wins overwrites', () async {
    final cluster = await createCluster(initialStockPcs: 20);
    addTearDown(cluster.dispose);
    final devA = cluster.deviceA;
    final devB = cluster.deviceB;
    final storeId = devA.session.activeStore.id;
    final varId = cluster.product.primaryVariant.id;

    // Offline: both devices start at version = 1 (onHand = 20 pcs).
    // Manager B records -3 pcs (broken), Manager A records -5 pcs (physical count shrinkage).
    await devB.catalogRepo.adjustStock(
      session: devB.session,
      storeId: storeId,
      variantId: varId,
      inputQtyDeltaScaled: -3 * ScaledQty.scale,
      reason: StockAdjustmentReason.damage,
      reasonNote: 'Damaged cartons found on Device B',
      idempotencyKey: 'adj-b-1',
    );
    await devA.catalogRepo.adjustStock(
      session: devA.session,
      storeId: storeId,
      variantId: varId,
      inputQtyDeltaScaled: -5 * ScaledQty.scale,
      reason: StockAdjustmentReason.countCorrection,
      reasonNote: 'Cycle count adjustment on Device A',
      idempotencyKey: 'adj-a-1',
    );

    // Device B syncs first -> succeeds (version 1 -> 2, server onHand = 17)
    final resB = await devB.syncEngine.syncNow(session: devB.session);
    expect(resB.confirmedCount, 1);

    // Device A syncs second with expectedBaseVersion = 1 -> REJECTED! Never overwrites!
    final resA = await devA.syncEngine.syncNow(session: devA.session);
    expect(resA.confirmedCount, 0);
    expect(resA.rejectedCount, 1);

    final conflicts = await devA.syncEngine.listConflicts(
      session: devA.session,
    );
    expect(conflicts.length, 1);
    expect(conflicts.single.conflictType, SyncConflictType.versionMismatch);
    expect(conflicts.single.reason, contains('expected balance version 1'));

    // Device A's original adjustment movement row & audit log were preserved!
    final movesA = await devA.catalogRepo.listStockMovements(
      session: devA.session,
      storeId: storeId,
    );
    expect(
      movesA.any((m) => m.reasonNote == 'Cycle count adjustment on Device A'),
      isTrue,
    );

    // Device A's balance reconciled to authoritative server 17 pcs (NEVER 15 or 12!)
    final prodA = await devA.catalogRepo.getProductById(
      session: devA.session,
      productId: cluster.product.id,
    );
    expect(prodA!.totalOnHandForStore(storeId), 17 * ScaledQty.scale);
    expect(
      (await devA.syncEngine.verifyLocalIntegrity(devA.session)).isFullyHealthy,
      isTrue,
    );

    // Acknowledge conflict cleanly
    await devA.syncEngine.acknowledgeConflict(
      session: devA.session,
      conflictId: conflicts.single.id,
      note: 'Verified physical shelf matches 17 units',
    );
    final unresolvedAfter = await devA.syncEngine.listConflicts(
      session: devA.session,
      unresolvedOnly: true,
    );
    expect(unresolvedAfter, isEmpty);
  });

  test('10. Device clock differences (+3h fast vs -2d slow) preserve server sequence ordering, detect clock skew, and enforce server allocation expiry', () async {
    const serverT0 = 1798500000000;
    const threeHoursMs = 3 * 60 * 60 * 1000;
    const twoDaysMs = 2 * 24 * 60 * 60 * 1000;
    var serverTime = serverT0;
    var devBElapsed = 0;

    final cluster = await createCluster(
      initialStockPcs: 10,
      stockMode: OfflineStockMode.allocated,
      initialTimeMs: serverT0,
      clockA: () => serverT0 + threeHoursMs,
      clockB: () => (serverT0 + devBElapsed) - twoDaysMs,
      serverClock: () => serverTime,
    );
    addTearDown(cluster.dispose);

    final devA = cluster.deviceA;
    final devB = cluster.deviceB;
    final storeId = devA.session.activeStore.id;
    final varId = cluster.product.primaryVariant.id;

    // Device B (2 days slow) sells first and syncs at serverT0 + 1000;
    // Device A (3 hours fast) sells second and syncs at serverT0 + 2000.
    await devB.syncEngine.requestOfflineAllocationFromServer(
      session: devB.session,
      storeId: storeId,
      targetDeviceId: devB.session.device.id,
      variantId: varId,
      requestedQtyScaled: 5 * ScaledQty.scale,
      expiresAtMs: serverT0 + 60000, // expires in 60s server time!
    );
    await devA.syncEngine.requestOfflineAllocationFromServer(
      session: devA.session,
      storeId: storeId,
      targetDeviceId: devA.session.device.id,
      variantId: varId,
      requestedQtyScaled: 5 * ScaledQty.scale,
    );

    final saleB = await devB.posRepo.commitSale(
      session: devB.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'clock-sale-b',
        isOnline: false,
        lines: [makeNapaLine(cluster.product, 2)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
        ],
      ),
    );
    serverTime = serverT0 + 1000;
    await devB.syncEngine.syncNow(session: devB.session);

    final saleA = await devA.posRepo.commitSale(
      session: devA.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'clock-sale-a',
        isOnline: false,
        lines: [makeNapaLine(cluster.product, 3)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7500),
        ],
      ),
    );
    serverTime = serverT0 + 2000;
    await devA.syncEngine.syncNow(session: devA.session);

    // Verify both devices recorded exact clock skew offsets (~ +2d on B, ~ -3h on A)
    final ovA = await devA.syncEngine.getSyncOverview(
      session: devA.session,
      isOnline: true,
    );
    final ovB = await devB.syncEngine.getSyncOverview(
      session: devB.session,
      isOnline: true,
    );
    expect(ovA.isClockSkewed, isTrue);
    expect(ovB.isClockSkewed, isTrue);
    expect(ovA.estimatedClockOffsetMs, closeTo(-threeHoursMs, 5000));
    expect(ovB.estimatedClockOffsetMs, closeTo(twoDaysMs, 5000));

    // Verify server sequence ordering places Sale B before Sale A despite A's +3h future clock!
    final saleEvents =
        await (cluster.serverDb.select(cluster.serverDb.serverEventLog)
              ..where((e) => e.operationType.equals('COMMIT_SALE'))
              ..orderBy([(e) => OrderingTerm.asc(e.serverSeq)]))
            .get();
    expect(saleEvents.map((e) => e.entityId).toList(), [
      saleB.sale.id,
      saleA.sale.id,
    ]);

    // Case 10A: Server advances past expiry (T0 + 65s) while B's frozen offline clock
    // still tries committing an item -> Server rejects as allocationExpired!
    serverTime = serverT0 + 65000;
    final staleClockSale = await devB.posRepo.commitSale(
      session: devB.session,
      input: SaleCheckoutInput(
        idempotencyKey: 'clock-expired-push',
        isOnline: false,
        lines: [makeNapaLine(cluster.product, 1)],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 2500),
        ],
      ),
    );
    final expSync = await devB.syncEngine.syncNow(session: devB.session);
    expect(expSync.rejectedCount, 1);
    final staleAfter = await devB.posRepo.getSaleById(
      session: devB.session,
      saleId: staleClockSale.sale.id,
    );
    expect(staleAfter!.syncState, SaleSyncState.rejected);
    final conflicts = await devB.syncEngine.listConflicts(
      session: devB.session,
    );
    expect(
      conflicts.any(
        (c) => c.conflictType == SyncConflictType.allocationExpired,
      ),
      isTrue,
    );

    // Case 10B: Once devB's skewed clock ticks +65s forward (raw clock STILL 2 days in the past!),
    // local clock-offset adjustment ALSO rejects expired allocation right at checkout!
    devBElapsed = 65000;
    await expectLater(
      () => devB.posRepo.commitSale(
        session: devB.session,
        input: SaleCheckoutInput(
          idempotencyKey: 'clock-expired-local',
          isOnline: false,
          lines: [makeNapaLine(cluster.product, 1)],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 2500),
          ],
        ),
      ),
      throwsA(isA<PosStockPolicyException>()),
    );
  });
}
