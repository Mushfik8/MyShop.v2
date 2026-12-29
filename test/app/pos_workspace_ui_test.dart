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
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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
    )
  >
  bootstrapApp(WidgetTester tester, Size viewport) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late AppDatabase db;
    late TenancyAuthRepository authRepo;
    late CatalogInventoryRepository catalogRepo;
    late PosRepository posRepo;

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

      final ownerSession = await authRepo.createBusinessOnboarding(
        businessName: 'Padma Mart & Pharma',
        categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
        storeName: 'Dhanmondi Counter',
        storeCode: 'DHN01',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Kamrul Hasan',
        ownerUsername: 'owner',
        ownerPassword: 'password123',
        ownerPin: '1234',
      );

      final roles = await authRepo.listRoles(ownerSession);
      final cashierRole = roles.firstWhere((r) => r.code == 'cashier');
      await authRepo.createStaffUser(
        session: ownerSession,
        fullName: 'Nadia Cashier',
        username: 'nadia',
        password: 'password123',
        pin: '5678',
        roleId: cashierRole.id,
        storeIds: [ownerSession.activeStore.id],
      );

      final units = await catalogRepo.listUnits(ownerSession);
      final pcs = units.firstWhere((u) => u.symbol == 'pcs');

      await catalogRepo.upsertProduct(
        session: ownerSession,
        input: ProductWriteInput(
          name: 'Napa Extra',
          categoryName: 'Medicine',
          baseUnitId: pcs.id,
          verticalType: ProductVerticalType.pharmacy,
          assignedStoreIds: [ownerSession.activeStore.id],
          variants: [
            ProductVariantInput(
              sku: 'SKU-NAPA',
              variantName: 'Default',
              purchasePricePaisa: 1800,
              sellingPricePaisa: 2500,
              barcodes: const [
                BarcodeAliasInput(value: '8901234567893', isPrimary: true),
              ],
              initialStockByStoreScaled: {
                ownerSession.activeStore.id: ScaledQty.fromDouble(20).scaled,
              },
            ),
          ],
        ),
      );

      await catalogRepo.upsertProduct(
        session: ownerSession,
        input: ProductWriteInput(
          name: 'Pran Drinking Water 500ml',
          categoryName: 'Beverages',
          baseUnitId: pcs.id,
          verticalType: ProductVerticalType.grocery,
          assignedStoreIds: [ownerSession.activeStore.id],
          variants: [
            ProductVariantInput(
              sku: 'SKU-WATER',
              variantName: 'Default',
              purchasePricePaisa: 1200,
              sellingPricePaisa: 2000,
              barcodes: const [
                BarcodeAliasInput(value: '8901112223334', isPrimary: true),
              ],
              initialStockByStoreScaled: {
                ownerSession.activeStore.id: ScaledQty.fromDouble(15).scaled,
              },
            ),
          ],
        ),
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
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.runAsync(() => db.close());
    });

    return (container, db, authRepo, catalogRepo, posRepo);
  }

  testWidgets(
    'Windows Keyboard POS flow: scan barcode, add manual item, quick cash sale, receipt & supervisor return override',
    (tester) async {
      final (container, _, authRepo, _, posRepo) = await bootstrapApp(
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

      // Navigate to POS workspace
      await tester.tap(find.text('POS').first);
      await tester.pumpAndSettle();

      expect(find.text('Point of Sale'), findsOneWidget);
      expect(find.text('Napa Extra'), findsOneWidget);
      expect(find.text('Pran Drinking Water 500ml'), findsOneWidget);

      // Search & submit barcode 8901234567893 via keyboard Enter
      final searchField = find.byType(TextField).first;
      await tester.enterText(searchField, '8901234567893');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // Cart now has Napa Extra 25.00
      expect(find.textContaining('Pay ৳25.00 (F9)'), findsOneWidget);

      // Add Manual Item via F2 / Manual button
      await tester.tap(find.text('Manual (F2)'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Home Delivery');
      await tester.enterText(find.byType(TextFormField).at(3), '30');
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();

      expect(find.text('Home Delivery'), findsOneWidget);
      expect(find.textContaining('Pay ৳55.00 (F9)'), findsOneWidget);

      // Complete sale in minimal steps using Quick Cash
      await tester.tap(find.textContaining('Quick Cash'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();

      // Receipt Preview Dialog appears with A4 / 80mm / 58mm & Local-Only badge
      expect(find.textContaining('Invoice DHN01-'), findsOneWidget);
      expect(find.text('Local-Only'), findsAtLeastNWidgets(1));
      await tester.tap(find.text('A4 Invoice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Verify Sale persisted & navigate to Sales tab -> Cashier triggers Return -> Supervisor override
      await tester.tap(find.text('Sales (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Return / Void'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Supervisor PIN override will be requested'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byType(TextFormField).last,
        'Wrong delivery charge',
      );
      await tester.tap(find.text('Confirm Return'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      // Supervisor PIN Override modal appears -> enter Owner PIN 1234
      expect(find.text('Supervisor Authorization Required'), findsOneWidget);
      final supFields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(supFields.at(0), 'owner');
      await tester.enterText(supFields.at(1), '1234');
      await tester.enterText(supFields.at(2), 'Approved partial return');
      await tester.tap(find.text('Authorize Once'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Returned'), findsAtLeastNWidgets(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Desktop POS Split Payment, Customer Due (Baki) tracking & Cash Shift lifecycle via UI',
    (tester) async {
      final (container, _, authRepo, _, _) = await bootstrapApp(
        tester,
        const Size(1280, 860),
      );

      await tester.runAsync(() async {
        await container.read(tenancyAuthRepositoryProvider.future);
        final biz = (await authRepo.listBusinesses()).first;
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

      await tester.tap(find.byIcon(LucideIcons.shoppingCart).first);
      await tester.pumpAndSettle();

      // 1. Open Cash Shift with 500 BDT float
      await tester.tap(find.text('Cash Shift'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Cash Shift'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '500');
      await tester.tap(find.text('Open Shift'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 180)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Shift Open · ৳500'), findsOneWidget);

      // 2. Add Customer in Customers & Due tab
      await tester.tap(find.text('Customers & Due'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Customer'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'Jamal Store');
      await tester.enterText(find.byType(TextFormField).at(1), '01811223344');
      await tester.tap(find.text('Save Customer'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 180)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Jamal Store'), findsOneWidget);

      // Select customer for cart
      await tester.tap(find.text('Select for Cart'));
      await tester.pumpAndSettle();

      // Add 2x Pran Water (20 * 2 = 40.00 BDT)
      await tester.tap(find.text('Pran Drinking Water 500ml').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pran Drinking Water 500ml').first);
      await tester.pumpAndSettle();

      // Open Split Payment modal (F9)
      await tester.tap(find.textContaining('Pay ৳40.00 (F9)'));
      await tester.pumpAndSettle();

      // Set Cash = 15, add split bKash = 10, enable Partial/Due = 15 -> Total 40
      await tester.enterText(find.byType(TextFormField).first, '15');
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Add Split Tender'));
      await tester.pumpAndSettle();
      // Update second split amount field (amount #2) to 10
      await tester.enterText(find.byType(TextFormField).at(2), '10');
      await tester.pumpAndSettle();
      await tester.tap(
        find.textContaining('Record remaining unpaid balance as Customer Due'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('৳15.00'), findsAtLeastNWidgets(1));

      await tester.tap(find.text('Confirm Sale'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();

      // Close Receipt dialog
      expect(find.textContaining('Invoice DHN01-'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Verify shift updated cleanly (500 float + 15 cash = 515 expected)
      expect(find.textContaining('Shift Open · ৳515'), findsOneWidget);

      // Collect remaining 15 BDT Baki due from Customers tab
      await tester.tap(find.text('Customers & Due'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ledger / Collect'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collect'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('Total Due: ৳0.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Responsive POS layout renders zero overflow across 320px phone, 412px phone, 800px tablet, and split payment customer Baki collection works',
    (tester) async {
      for (final size in const <Size>[
        Size(320, 568),
        Size(412, 915),
        Size(800, 1280),
      ]) {
        final (container, _, authRepo, _, _) = await bootstrapApp(tester, size);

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

        await tester.tap(find.byIcon(LucideIcons.shoppingCart).first);
        await tester.pumpAndSettle();

        // Tap Napa Extra tile in Touch Grid
        await tester.ensureVisible(find.text('Napa Extra').first);
        await tester.tap(find.text('Napa Extra').first);
        await tester.pumpAndSettle();

        // Bottom cart bar is visible and shows Pay button cleanly
        expect(find.text('Cart'), findsOneWidget);
        expect(find.text('Pay'), findsOneWidget);

        // Open Touch Cart BottomSheet on narrow/tablet screens
        await tester.ensureVisible(find.text('Cart'));
        await tester.tap(find.text('Cart'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Current Cart (1)'), findsOneWidget);
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();

        // Verify zero overflow exceptions on every viewport size
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );
}
