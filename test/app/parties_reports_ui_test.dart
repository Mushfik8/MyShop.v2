import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/app/app.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/finance_models.dart';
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
    (
      ProviderContainer,
      AppDatabase,
      TenancyAuthRepository,
      CatalogInventoryRepository,
      PosRepository,
      FinancePurchasingRepository,
    )
  >
  bootstrapFinanceApp(WidgetTester tester, Size viewport) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late AppDatabase db;
    late TenancyAuthRepository authRepo;
    late CatalogInventoryRepository catalogRepo;
    late PosRepository posRepo;
    late FinancePurchasingRepository financeRepo;

    await tester.runAsync(() async {
      db = AppDatabase.inMemory();
      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final writer = LedgerAuditOutboxWriter(db: db);
      authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 1000),
        ledgerWriter: writer,
      );
      catalogRepo = CatalogInventoryRepository(db: db, ledgerWriter: writer);
      posRepo = PosRepository(db: db, ledgerWriter: writer);
      financeRepo = FinancePurchasingRepository(db: db, ledgerWriter: writer);

      final owner = await authRepo.createBusinessOnboarding(
        businessName: 'Meghna General Store',
        categories: [BusinessCategory.grocery],
        storeName: 'Motijheel Main',
        storeCode: 'MTJ01',
        offlineStockMode: OfflineStockMode.strict,
        additionalStores: const [
          OnboardingStoreInput(
            name: 'Banani Branch',
            code: 'BNN02',
            offlineStockMode: OfflineStockMode.strict,
          ),
        ],
        ownerFullName: 'Tariqul Islam',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
        ownerPin: '1234',
      );

      final roles = await authRepo.listRoles(owner);
      final cashierRole = roles.firstWhere((r) => r.code == 'cashier');
      await authRepo.createStaffUser(
        session: owner,
        fullName: 'Nadia Cashier',
        username: 'nadia',
        password: 'password123',
        pin: '5678',
        roleId: cashierRole.id,
        storeIds: [owner.activeStore.id],
      );

      final units = await catalogRepo.listUnits(owner);
      final pcs = units.firstWhere((u) => u.symbol == 'pcs');

      final tea = await catalogRepo.upsertProduct(
        session: owner,
        input: ProductWriteInput(
          name: 'Sylhet Black Tea 200g',
          categoryName: 'Beverages',
          baseUnitId: pcs.id,
          verticalType: ProductVerticalType.grocery,
          assignedStoreIds: [
            owner.accessibleStores[0].id,
            owner.accessibleStores[1].id,
          ],
          variants: [
            ProductVariantInput(
              sku: 'TEA-200',
              variantName: 'Default',
              purchasePricePaisa: 12000,
              sellingPricePaisa: 18000, // 180.00 BDT
              initialStockByStoreScaled: {
                owner.accessibleStores[0].id: 20 * ScaledQty.scale,
                owner.accessibleStores[1].id: 5 * ScaledQty.scale,
              },
            ),
          ],
        ),
      );

      // Seed a cash sale (2 pcs @ 180 = 360.00, COGS = 2 * 120 = 240.00, GP = 120.00)
      await posRepo.commitSale(
        session: owner,
        input: SaleCheckoutInput(
          idempotencyKey: 'ui-fin-sale-1',
          lines: [
            CartLineDraft(
              lineKey: 'tea-1',
              productId: tea.id,
              variantId: tea.primaryVariant.id,
              unitId: pcs.id,
              unitSymbol: 'pcs',
              productName: tea.name,
              qtyScaled: 2 * ScaledQty.scale,
              unitPricePaisa: 18000,
              originalUnitPricePaisa: 18000,
            ),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 36000),
          ],
        ),
      );

      final sup = await financeRepo.upsertSupplier(
        session: owner,
        name: 'Bengal Tea Syndicate',
        phone: '01755555555',
        openingPayablePaisa: 50000, // 500.00 payable
      );
      await financeRepo.createPurchase(
        session: owner,
        input: PurchaseCreateInput(
          idempotencyKey: 'ui-fin-pur-1',
          storeId: owner.activeStore.id,
          supplierId: sup.id,
          items: [
            PurchaseLineInput(
              variantId: tea.primaryVariant.id,
              qtyScaled: 5 * ScaledQty.scale,
              unitCostPaisa: 15000,
            ),
          ],
        ),
      );

      final cats = await financeRepo.ensureDefaultExpenseCategories(
        owner.business.id,
      );
      await financeRepo.recordExpense(
        session: owner,
        idempotencyKey: 'ui-fin-exp-1',
        storeId: owner.activeStore.id,
        categoryId: cats.first.id,
        title: 'Generator Fuel',
        amountPaisa: 4000, // 40.00 BDT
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
        financePurchasingRepositoryProvider.overrideWith(
          (ref) async => financeRepo,
        ),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.runAsync(() => db.close());
    });

    return (container, db, authRepo, catalogRepo, posRepo, financeRepo);
  }

  testWidgets(
    'Owner desktop Parties & Reports UI renders Suppliers, Purchases, Expenses, Payment History, Historical Cost P&L, Reconciliation & Audits with zero overflow',
    (tester) async {
      final (container, _, authRepo, _, _, _) = await bootstrapFinanceApp(
        tester,
        const Size(1280, 860),
      );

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

      // 1. Navigate to Parties & Purchasing
      await tester.tap(find.text('Parties').first);
      await tester.pumpAndSettle();

      expect(find.text('Parties, Purchasing & Ledger'), findsOneWidget);

      // Verify Suppliers tab works & create a new supplier
      await tester.tap(find.text('Suppliers'));
      await tester.pumpAndSettle();
      expect(find.text('Bengal Tea Syndicate'), findsOneWidget);
      await tester.tap(find.text('Add Supplier'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'Dhaka Sugar Co',
      );
      await tester.tap(find.text('Save Supplier'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dhaka Sugar Co'), findsOneWidget);

      // Verify Purchases tab
      await tester.tap(find.text('Purchases (GRN)'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Bengal Tea Syndicate'),
        findsAtLeastNWidgets(1),
      );

      // Verify Expenses tab & record a new expense
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('Generator Fuel'), findsOneWidget);

      // Verify Payment History tab
      await tester.tap(find.text('Payment History'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Generator Fuel'), findsAtLeastNWidgets(1));

      // 2. Navigate to Reports & Financial Statements
      await tester.tap(find.text('Reports').first);
      await tester.pumpAndSettle();

      expect(find.text('Reports & Financial Statements'), findsOneWidget);
      // Historical COGS locked at 240.00 despite subsequent purchase @ 150.00!
      // Net Revenue = 360.00, Net COGS = 240.00, Gross Profit = 120.00, Expenses = 40.00, Net Profit = 80.00
      expect(find.text('৳360.00'), findsAtLeastNWidgets(1));
      expect(find.text('৳240.00'), findsAtLeastNWidgets(1));
      expect(find.text('৳120.00'), findsAtLeastNWidgets(1));
      expect(find.text('৳40.00'), findsAtLeastNWidgets(1));
      expect(find.text('৳80.00'), findsAtLeastNWidgets(1));

      // Open Stock Audits tab & post an audit
      await tester.tap(find.text('Stock Audits'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Stock Audit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Post Stock Audit'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Motijheel Main'), findsAtLeastNWidgets(1));

      // Open Cash Reconciliation & Shifts tab
      await tester.tap(find.text('Cash Reconciliation & Shifts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Shift'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '500');
      await tester.tap(find.text('Open Shift').last);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Expected Drawer Cash: ৳500.00'),
        findsOneWidget,
      );

      // Open Transfers & Damage tab
      await tester.tap(find.text('Transfers & Damage'));
      await tester.pumpAndSettle();
      expect(find.text('Inter-Store Transfer'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Cashier phone & desktop RBAC enforcement hides Suppliers, Purchases, Expenses, Profit & Loss and cost figures cleanly',
    (tester) async {
      final (container, _, authRepo, _, _, _) = await bootstrapFinanceApp(
        tester,
        const Size(412, 915),
      );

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
              username: 'nadia',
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

      // Cashier phone bottom NavigationBar has 4 items (Dashboard, POS, Inventory, Parties)
      // while Reports sits inside More sheet. Tap Parties directly first.
      await tester.tap(find.text('Parties'));
      await tester.pumpAndSettle();

      expect(find.text('Customers & Due'), findsOneWidget);
      expect(find.text('Payment History'), findsOneWidget);
      // Restricted tabs MUST NOT exist for Cashiers!
      expect(find.text('Suppliers'), findsNothing);
      expect(find.text('Purchases (GRN)'), findsNothing);
      expect(find.text('Expenses'), findsNothing);
      expect(find.text('Bengal Tea Syndicate'), findsNothing);
      expect(find.text('Generator Fuel'), findsNothing);

      // Open More sheet to navigate to Reports
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();

      expect(find.text('Reports & Financial Statements'), findsOneWidget);
      expect(find.text('Cash Reconciliation & Shifts'), findsOneWidget);
      expect(find.text('Profit & Loss'), findsNothing);
      expect(find.text('Historical COGS'), findsNothing);
      expect(find.text('Operating Net Profit'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
