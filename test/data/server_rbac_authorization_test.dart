import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/app/router/app_router.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/sync_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:hishabflow/data/sync/cloud_server_rbac_gateway.dart';
import 'package:hishabflow/data/sync/cloud_sync_authority_server.dart';
import 'package:hishabflow/data/sync/sync_transport.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    HttpOverrides.global = null;
  });

  test('Server HTTP RBAC & hidden-route authorization enforce 403 on Cashier/unassigned-store probes & block UI tampering', () async {
    final tempDir = Directory.systemTemp.createTempSync('hishab_srv_rbac_');
    final serverFile = File('${tempDir.path}/server.sqlite');
    final clientFile = File('${tempDir.path}/client.sqlite');

    late AppDatabase clientDb;
    late AppDatabase serverDb;
    late CloudSyncAuthorityServer authority;
    late HttpLoopbackSyncServer httpServer;
    late HttpSyncTransportClient httpClient;

    final seedDb = AppDatabase.openAtFile(serverFile);
    final vault = LocalSecurityVaultService(InMemorySecureVault());
    final writer = LedgerAuditOutboxWriter(db: seedDb);
    final seedHasher = PasswordHasher(defaultIterations: 1000);
    final seedAuth = TenancyAuthRepository(
      db: seedDb,
      vaultService: vault,
      passwordHasher: seedHasher,
      ledgerWriter: writer,
    );
    final seedCat = CatalogInventoryRepository(
      db: seedDb,
      ledgerWriter: writer,
    );
    final seedPos = PosRepository(db: seedDb, ledgerWriter: writer);

    final owner = await seedAuth.createBusinessOnboarding(
      businessName: 'Jamuna Hardware Ltd',
      categories: [BusinessCategory.electronics],
      storeName: 'Store Alpha',
      storeCode: 'ALP01',
      offlineStockMode: OfflineStockMode.strict,
      additionalStores: const [
        OnboardingStoreInput(
          name: 'Store Beta',
          code: 'BET02',
          offlineStockMode: OfflineStockMode.strict,
        ),
      ],
      ownerFullName: 'Owner Karim',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );
    final storeA = owner.accessibleStores[0];
    final storeB = owner.accessibleStores[1];
    final roles = await seedAuth.listRoles(owner);
    final mgrRole = roles.firstWhere((r) => r.code == 'manager');
    final cashRole = roles.firstWhere((r) => r.code == 'cashier');

    await seedAuth.createStaffUser(
      session: owner,
      fullName: 'Alpha Manager',
      username: 'mgr_a',
      password: 'password123',
      pin: '2222',
      roleId: mgrRole.id,
      storeIds: [storeA.id],
    );
    await seedAuth.createStaffUser(
      session: owner,
      fullName: 'Alpha Cashier',
      username: 'cash_a',
      password: 'password123',
      pin: '3333',
      roleId: cashRole.id,
      storeIds: [storeA.id],
    );

    final mgrSession = await seedAuth.authenticateWithPassword(
      businessId: owner.business.id,
      username: 'mgr_a',
      password: 'password123',
    );
    final cashSession = await seedAuth.authenticateWithPassword(
      businessId: owner.business.id,
      username: 'cash_a',
      password: 'password123',
    );

    final units = await seedCat.listUnits(owner);
    final pcs = units.firstWhere((u) => u.symbol == 'pcs');
    final item = await seedCat.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Copper Cable Roll',
        categoryName: 'Wiring',
        baseUnitId: pcs.id,
        assignedStoreIds: [storeA.id, storeB.id],
        variants: [
          ProductVariantInput(
            sku: 'CBL-1',
            variantName: 'Default',
            purchasePricePaisa: 8000,
            sellingPricePaisa: 12000,
            initialStockByStoreScaled: {
              storeA.id: 10 * ScaledQty.scale,
              storeB.id: 10 * ScaledQty.scale,
            },
          ),
        ],
      ),
    );

    await seedPos.commitSale(
      session: cashSession,
      input: SaleCheckoutInput(
        idempotencyKey: 'srv-sale-a1',
        lines: [
          CartLineDraft(
            lineKey: 'k1',
            productId: item.id,
            variantId: item.primaryVariant.id,
            unitId: pcs.id,
            unitSymbol: 'pcs',
            productName: item.name,
            qtyScaled: 2 * ScaledQty.scale,
            unitPricePaisa: 12000,
            originalUnitPricePaisa: 12000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 24000),
        ],
      ),
    );
    await seedDb.close();

    serverFile.copySync(clientFile.path);
    serverDb = AppDatabase.openAtFile(serverFile);
    clientDb = AppDatabase.openAtFile(clientFile);

    authority = CloudSyncAuthorityServer(serverDb: serverDb);
    final rbac = CloudServerRbacGateway(
      authority: authority,
      passwordHasher: seedHasher,
    );
    httpServer = HttpLoopbackSyncServer(authority, rbacGateway: rbac);
    await httpServer.start();
    httpClient = HttpSyncTransportClient(baseUri: httpServer.baseUri);

    addTearDown(() async {
      httpClient.close();
      await httpServer.stop();
      await clientDb.close();
      await serverDb.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    // 1. Real HTTP Login for Owner, Manager (Store A), and Cashier (Store A)
    final ownerLogin = await httpClient.authenticateStaffOnServer(
      businessId: owner.business.id,
      username: 'owner',
      secret: 'password123',
      deviceId: owner.device.id,
    );
    final mgrLogin = await httpClient.authenticateStaffOnServer(
      businessId: owner.business.id,
      username: 'mgr_a',
      secret: 'password123',
      deviceId: owner.device.id,
    );
    final cashLogin = await httpClient.authenticateStaffOnServer(
      businessId: owner.business.id,
      username: 'cash_a',
      secret: 'password123',
      deviceId: owner.device.id,
    );

    // 2. Owner succeeds on P&L and Consolidated Business over HTTP
    final ownerPnl = await httpClient.postAuthorizedEndpoint(
      path: '/api/reports/pnl',
      authToken: ownerLogin.token,
    );
    expect(ownerPnl['netRevenuePaisa'], 24000);
    expect(ownerPnl['grossProfitPaisa'], 8000);

    final ownerConsolidated = await httpClient.postAuthorizedEndpoint(
      path: '/api/reports/consolidated',
      authToken: ownerLogin.token,
    );
    expect(ownerConsolidated['storeCount'], 2);

    // 3. Cashier calling ANY Owner/Manager endpoint over real HTTP returns 403 Forbidden!
    final forbiddenCashierEndpoints = <String>[
      '/api/reports/pnl',
      '/api/reports/consolidated',
      '/api/reports/sales',
      '/api/reports/purchases',
      '/api/reports/expenses',
      '/api/reports/discrepancies',
      '/api/staff/list',
      '/api/activity-logs',
    ];
    for (final path in forbiddenCashierEndpoints) {
      await expectLater(
        httpClient.postAuthorizedEndpoint(
          path: path,
          authToken: cashLogin.token,
        ),
        throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
      );
    }

    // Cashier dashboard HTTP endpoint returns strictly cashier scope with null profit/COGS!
    final cashDash = await httpClient.postAuthorizedEndpoint(
      path: '/api/reports/dashboard',
      authToken: cashLogin.token,
    );
    expect(cashDash['workspaceRole'], 'cashier');
    expect(cashDash['netCogsPaisa'], isNull);
    expect(cashDash['grossProfitPaisa'], isNull);
    expect(cashDash['netProfitPaisa'], isNull);
    expect(cashDash['operatingExpensesPaisa'], isNull);
    expect(cashDash['supplierPayablePaisa'], isNull);

    // Cashier attempting to escalate via /api/staff/save or /api/stores/save -> 403
    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/staff/save',
        authToken: cashLogin.token,
        body: {
          'fullName': 'Rogue Owner',
          'username': 'rogue',
          'password': 'password123',
          'roleId': owner.role.id,
          'storeIds': [storeA.id],
        },
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
    );
    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/stores/save',
        authToken: cashLogin.token,
        body: {'name': 'Fake Branch', 'code': 'FAKE1'},
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
    );

    // Cashier pushing unauthorized outbox mutation (ADJUST_STOCK) -> 403
    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/sync/push-authorized',
        authToken: cashLogin.token,
        body: {
          'request': SyncPushBatchRequest(
            businessId: owner.business.id,
            deviceId: owner.device.id,
            clientLocalTimeMs: DateTime.now().toUtc().millisecondsSinceEpoch,
            items: [
              SyncOutboxItemEntity(
                id: 'out-rogue-1',
                businessId: owner.business.id,
                deviceId: owner.device.id,
                localSeq: 99,
                operationType: 'COMMIT_STOCK_MOVEMENT',
                entityType: 'stock_movement',
                entityId: 'mv-rogue',
                idempotencyKey: 'rogue-idemp',
                payload: {'store_id': storeA.id},
                status: SyncOutboxStatus.pending,
                attemptCount: 0,
                nextRetryAtMs: 0,
                createdAtMs: 1,
              ),
            ],
          ).toJson(),
        },
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
    );

    // Manager Store A: allowed on Store A, blocked (403) on Store B, Consolidated, and Staff Save
    final mgrSalesA = await httpClient.postAuthorizedEndpoint(
      path: '/api/reports/sales',
      authToken: mgrLogin.token,
      body: {'storeId': storeA.id},
    );
    expect(mgrSalesA['totalInvoices'], 1);

    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/reports/sales',
        authToken: mgrLogin.token,
        body: {'storeId': storeB.id},
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
    );
    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/reports/consolidated',
        authToken: mgrLogin.token,
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
    );
    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/staff/save',
        authToken: mgrLogin.token,
        body: {
          'fullName': 'Blocked',
          'username': 'blk',
          'password': 'password123',
          'roleId': cashRole.id,
          'storeIds': [storeA.id],
        },
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 403)),
    );

    // Tampered bearer token -> 401
    await expectLater(
      httpClient.postAuthorizedEndpoint(
        path: '/api/reports/pnl',
        authToken: '${cashLogin.token}tampered',
      ),
      throwsA(predicate<SyncTransportException>((e) => e.statusCode == 401)),
    );

    // Security audit log recorded denied probes on server DB
    final ownerActLogs = await httpClient.postAuthorizedEndpoint(
      path: '/api/activity-logs',
      authToken: ownerLogin.token,
      body: {'actionFilter': 'SERVER_ACCESS_DENIED'},
    );
    final deniedItems = (ownerActLogs['items'] as List);
    expect(deniedItems.length, greaterThanOrEqualTo(5));

    // 4. Route-level hidden URL guard blocks Cashier cleanly
    final blockedCashierRoutes = <String>[
      '/settings',
      '/staff',
      '/stores',
      '/roles',
      '/audit-logs',
      '/reports/pnl',
      '/reports/consolidated',
      '/reports/purchases',
      '/reports/expenses',
      '/reports/sales',
      '/reports/products',
      '/reports/discrepancies',
      '/reports/activity',
      '/reports?tab=pnl',
      '/reports?tab=consolidated',
      '/parties/suppliers',
      '/parties/purchases',
      '/parties/expenses',
      '/parties?tab=purchases',
      '/hidden-admin-panel',
    ];
    for (final rawUri in blockedCashierRoutes) {
      final d = RoutePermissionGuard.evaluate(cashSession, Uri.parse(rawUri));
      expect(
        d.allowed,
        isFalse,
        reason: 'Cashier must be blocked from $rawUri',
      );
    }

    // Allowed routes for Cashier: Dashboard, POS, Inventory, Customers, Cash Shift Reconciliation
    expect(
      RoutePermissionGuard.evaluate(
        cashSession,
        Uri.parse('/dashboard'),
      ).allowed,
      isTrue,
    );
    expect(
      RoutePermissionGuard.evaluate(cashSession, Uri.parse('/pos')).allowed,
      isTrue,
    );
    expect(
      RoutePermissionGuard.evaluate(
        cashSession,
        Uri.parse('/inventory'),
      ).allowed,
      isTrue,
    );
    expect(
      RoutePermissionGuard.evaluate(cashSession, Uri.parse('/parties')).allowed,
      isTrue,
    );
    expect(
      RoutePermissionGuard.evaluate(cashSession, Uri.parse('/reports')).allowed,
      isTrue,
    );

    // Manager is blocked from Owner-only /staff, /stores, /settings, /reports/consolidated
    expect(
      RoutePermissionGuard.evaluate(mgrSession, Uri.parse('/stores')).allowed,
      isFalse,
    );
    expect(
      RoutePermissionGuard.evaluate(
        mgrSession,
        Uri.parse('/reports/pnl'),
      ).allowed,
      isTrue,
    );
    expect(
      RoutePermissionGuard.evaluate(mgrSession, Uri.parse('/staff')).allowed,
      isTrue,
    ); // staffView allowed, staffManage blocked on mutations
  });
}
