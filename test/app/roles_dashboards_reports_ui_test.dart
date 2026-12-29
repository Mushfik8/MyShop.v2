import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/app/app.dart';
import 'package:hishabflow/app/router/app_router.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/core/state/app_database_provider.dart';
import 'package:hishabflow/core/state/app_session_provider.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/finance_purchasing_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  Future<
    (ProviderContainer, AppDatabase, TenancyAuthRepository, String, String)
  >
  setupMultiStoreEnv(WidgetTester tester) async {
    late AppDatabase db;
    late TenancyAuthRepository authRepo;
    late CatalogInventoryRepository catRepo;
    late PosRepository posRepo;
    late FinancePurchasingRepository finRepo;
    final memVault = InMemorySecureVault();
    late String storeAId;
    late String storeBId;

    await tester.runAsync(() async {
      db = AppDatabase.inMemory();
      final vault = LocalSecurityVaultService(memVault);
      final writer = LedgerAuditOutboxWriter(db: db);
      authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
      );
      catRepo = CatalogInventoryRepository(db: db, ledgerWriter: writer);
      posRepo = PosRepository(db: db, ledgerWriter: writer);
      finRepo = FinancePurchasingRepository(db: db, ledgerWriter: writer);

      final owner = await authRepo.createBusinessOnboarding(
        businessName: 'Sundarban Super Store',
        categories: [BusinessCategory.grocery],
        storeName: 'Gulshan Branch',
        storeCode: 'GLS01',
        offlineStockMode: OfflineStockMode.strict,
        additionalStores: const [
          OnboardingStoreInput(
            name: 'Uttara Branch',
            code: 'UTR02',
            offlineStockMode: OfflineStockMode.strict,
          ),
        ],
        ownerFullName: 'Kamal Owner',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
        ownerPin: '1234',
      );
      storeAId = owner.accessibleStores[0].id;
      storeBId = owner.accessibleStores[1].id;

      final roles = await authRepo.listRoles(owner);
      final mgrRole = roles.firstWhere((r) => r.code == 'manager');
      final cashRole = roles.firstWhere((r) => r.code == 'cashier');

      await authRepo.createStaffUser(
        session: owner,
        fullName: 'Farhana Manager',
        username: 'farhana',
        password: 'password123',
        pin: '2222',
        roleId: mgrRole.id,
        storeIds: [storeAId],
      );
      await authRepo.createStaffUser(
        session: owner,
        fullName: 'Tareq Cashier',
        username: 'tareq',
        password: 'password123',
        pin: '3333',
        roleId: cashRole.id,
        storeIds: [storeAId],
      );

      final pcs = (await catRepo.listUnits(owner))
          .firstWhere((u) => u.symbol == 'pcs');
      final rice = await catRepo.upsertProduct(
        session: owner,
        input: ProductWriteInput(
          name: 'Miniket Rice 5kg',
          categoryName: 'Grains',
          baseUnitId: pcs.id,
          lowStockThresholdScaled: 4 * ScaledQty.scale,
          assignedStoreIds: [storeAId, storeBId],
          variants: [
            ProductVariantInput(
              sku: 'RICE-5',
              variantName: 'Bag',
              purchasePricePaisa: 30000,
              sellingPricePaisa: 40000,
              initialStockByStoreScaled: {
                storeAId: 10 * ScaledQty.scale,
                storeBId: 10 * ScaledQty.scale,
              },
            ),
          ],
        ),
      );

      await posRepo.commitSale(
        session: owner,
        input: SaleCheckoutInput(
          idempotencyKey: 'ui-role-sale-1',
          lines: [
            CartLineDraft(
              lineKey: 'r1',
              productId: rice.id,
              variantId: rice.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: rice.name,
              qtyScaled: 2 * ScaledQty.scale,
              unitPricePaisa: 40000,
              originalUnitPricePaisa: 40000,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 80000),
          ],
        ),
      );

      final cats = await finRepo.ensureDefaultExpenseCategories(
        owner.business.id,
      );
      await finRepo.recordExpense(
        session: owner,
        idempotencyKey: 'ui-role-exp-1',
        storeId: storeAId,
        categoryId: cats.first.id,
        title: 'Packaging Supplies',
        amountPaisa: 5000,
      );
    });

    final container = ProviderContainer(
      overrides: [
        secureVaultPortProvider.overrideWithValue(memVault),
        appDatabaseProvider.overrideWith((ref) async => db),
        tenancyAuthRepositoryProvider.overrideWith((ref) async => authRepo),
        catalogInventoryRepositoryProvider.overrideWith((ref) async => catRepo),
        posRepositoryProvider.overrideWith((ref) async => posRepo),
        financePurchasingRepositoryProvider.overrideWith(
          (ref) async => finRepo,
        ),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.runAsync(() => db.close());
    });
    return (container, db, authRepo, storeAId, storeBId);
  }

  testWidgets(
    'Windows Desktop Owner manages multi-store, edits staff & permissions, inspects Owner Dashboard and all new Reports',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final (container, _, authRepo, _, _) = await setupMultiStoreEnv(tester);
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

      // 1. Owner Dashboard displays consolidated multi-store metrics (800 rev - 600 COGS = 200 GP - 50 exp = 150 NP)
      expect(find.textContaining('Owner Dashboard'), findsOneWidget);
      expect(find.text('Store-Level Performance Comparison'), findsOneWidget);
      expect(find.textContaining('৳800.00'), findsAtLeastNWidgets(1));
      expect(find.textContaining('৳150.00'), findsAtLeastNWidgets(1));

      Future<void> waitForFinder(Finder finder, {int maxTicks = 60}) async {
        await tester.pump(const Duration(milliseconds: 50));
        for (var i = 0; i < maxTicks; i++) {
          if (finder.evaluate().isNotEmpty &&
              find.byType(Dialog).evaluate().isEmpty &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
      }

      // 2. Settings -> Business & Stores: Edit Store
      await tester.tap(find.text('Settings').first);
      await waitForFinder(find.text('Edit Store'));
      await tester.tap(find.text('Edit Store').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .first,
        'Gulshan Main Store',
      );
      await tester.ensureVisible(find.text('Save Store'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Store'));
      await waitForFinder(find.textContaining('Gulshan Main Store'));
      expect(
        find.textContaining('Gulshan Main Store'),
        findsAtLeastNWidgets(1),
      );

      // 3. Settings -> Staff & Roles: Edit Staff & Edit Role Permissions
      await tester.tap(find.text('Staff & Roles'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit Staff').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .first,
        'Tareq Senior Cashier',
      );
      await tester.ensureVisible(find.text('Update Staff'));
      await tester.tap(find.text('Update Staff'));
      await waitForFinder(find.text('Tareq Senior Cashier'));
      expect(find.text('Tareq Senior Cashier'), findsOneWidget);

      await tester.tap(find.text('Permissions').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save Permissions'));
      await tester.tap(find.text('Save Permissions'));
      await waitForFinder(find.text('Roles & Capabilities (4)'));

      // 4. Reports: check Consolidated Business, Sales Report, Product Performance, Expense Report, Reconciliation, Activity Logs
      await tester.tap(find.text('Reports').first);
      await waitForFinder(find.text('Consolidated Revenue'));
      for (final tabLabel in const [
        'Consolidated Business',
        'Sales Report',
        'Purchase Report',
        'Product Performance',
        'Expense Report',
        'Payment Reconciliation',
        'Low-Stock & Expiry',
        'Stock Discrepancies',
        'Staff Activity Logs',
      ]) {
        await tester.ensureVisible(find.text(tabLabel));
        await tester.tap(find.text(tabLabel));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(find.text('STAFF_USER_UPDATED'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'Tablet Manager sees scoped Manager Dashboard cleanly without cross-store leakage',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      tester.view.physicalSize = const Size(800, 1280);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final (container, _, authRepo, _, _) = await setupMultiStoreEnv(tester);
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
              username: 'farhana',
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

      expect(find.textContaining('Manager Dashboard'), findsOneWidget);
      expect(find.textContaining('Owner Dashboard'), findsNothing);
      expect(find.textContaining('Uttara Branch'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final platformCase in const [
    (TargetPlatform.android, Size(412, 915), 'Android'),
    (TargetPlatform.iOS, Size(390, 844), 'iOS'),
  ]) {
    testWidgets(
      '${platformCase.$3} phone Cashier sees Cashier Interface and hidden routes (/settings, /staff, /reports/pnl, /reports/consolidated) always redirect to Access Restricted',
      (tester) async {
        debugDefaultTargetPlatformOverride = platformCase.$1;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        tester.view.physicalSize = platformCase.$2;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final (container, _, authRepo, _, _) = await setupMultiStoreEnv(tester);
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
                username: 'tareq',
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

        expect(
          find.textContaining('Cashier Counter Interface'),
          findsOneWidget,
        );
        expect(find.text('Gross Profit'), findsNothing);
        expect(find.text('Owner Dashboard'), findsNothing);
        expect(tester.takeException(), isNull);

        // Attempt direct hidden route calls via GoRouter as Cashier
        final router = container.read(appRouterProvider);
        for (final hidden in const [
          '/settings',
          '/staff',
          '/stores',
          '/reports/pnl',
          '/reports/consolidated',
          '/reports/purchases',
          '/reports/expenses',
          '/parties/suppliers',
        ]) {
          router.go(hidden);
          await tester.pumpAndSettle();
          expect(
            find.text('Access Restricted'),
            findsOneWidget,
            reason:
                'Hidden route $hidden must block Cashier on ${platformCase.$3}',
          );
          expect(find.text('Operating Net Profit'), findsNothing);
          expect(tester.takeException(), isNull);
        }

        // Safely return to Cashier Counter Interface
        await tester.tap(find.text('Return to Workspace'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Cashier Counter Interface'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
