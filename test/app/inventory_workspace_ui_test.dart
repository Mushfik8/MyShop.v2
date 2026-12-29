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
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<
    (
      ProviderContainer,
      AppDatabase,
      TenancyAuthRepository,
      CatalogInventoryRepository,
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

    await tester.runAsync(() async {
      db = AppDatabase.inMemory();
      final vault = LocalSecurityVaultService(InMemorySecureVault());
      final writer = LedgerAuditOutboxWriter(db: db);
      authRepo = TenancyAuthRepository(
        db: db,
        vaultService: vault,
        passwordHasher: PasswordHasher(defaultIterations: 500),
        ledgerWriter: writer,
      );
      catalogRepo = CatalogInventoryRepository(db: db, ledgerWriter: writer);

      final ownerSession = await authRepo.createBusinessOnboarding(
        businessName: 'Padma Retail & Pharmacy',
        categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
        storeName: 'Dhanmondi Main',
        storeCode: 'DHN-01',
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
    });

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        tenancyAuthRepositoryProvider.overrideWith((ref) async => authRepo),
        catalogInventoryRepositoryProvider.overrideWith(
          (ref) async => catalogRepo,
        ),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.runAsync(() => db.close());
    });

    return (container, db, authRepo, catalogRepo);
  }

  testWidgets(
    'Desktop Inventory workspace: create product, barcode lookup, stock adjustment, alerts, custom unit, and Cashier RBAC',
    (tester) async {
      final (container, _, authRepo, _) = await bootstrapApp(
        tester,
        const Size(1280, 860),
      );

      await tester.runAsync(() async {
        await container.read(tenancyAuthRepositoryProvider.future);
        final biz = (await authRepo.listBusinesses()).first;
        final owner = (await authRepo.listStaffForLogin(biz.id))
            .firstWhere((u) => u.username == 'owner');
        await container
            .read(appSessionProvider.notifier)
            .signInWithPin(
              businessId: biz.id,
              staffUserId: owner.id,
              pin: '1234',
            );
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HishabFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate to Inventory workspace
      await tester.tap(find.text('Inventory'));
      await tester.pumpAndSettle();
      expect(find.text('No products in this view'), findsOneWidget);

      // 1. Add a Pharmacy product without barcodes first via modal
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'e.g. Napa Extra 500mg / Miniket Rice',
        ),
        'Seclo 20mg',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, '0.00').last,
        '60.00',
      );
      await tester.ensureVisible(find.text('Create Product'));
      await tester.tap(find.text('Create Product'));
      await tester.pumpAndSettle();

      expect(find.text('Seclo 20mg'), findsOneWidget);
      expect(find.text('Manual (No Barcode)'), findsOneWidget);

      // 2. Scan unknown barcode -> prompt "Barcode Not Found Locally" -> Link to Existing
      await tester.tap(find.text('Scan / Lookup'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Scan with USB/BT scanner or type EAN / UPC / QR value...',
        ),
        '8901234567893',
      );
      await tester.tap(find.text('Use Barcode'));
      await tester.pumpAndSettle();
      expect(find.text('Barcode Not Found Locally'), findsOneWidget);

      await tester.tap(find.text('Link to Existing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Seclo 20mg').last);
      await tester.pumpAndSettle();
      expect(find.text('8901234567893'), findsWidgets);

      // 3. Adjust stock using Action button with mandatory reason
      await tester.tap(find.byTooltip('Adjust stock').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .first,
        '3',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Explain why stock is changing...'),
        'Initial shelf stock',
      );
      await tester.ensureVisible(find.text('Commit Adjustment'));
      await tester.tap(find.text('Commit Adjustment'));
      await tester.pumpAndSettle();

      // Low Stock alert badge updates (3 <= default threshold 5)
      expect(find.text('Low'), findsOneWidget);

      // 4. Switch to Stock History tab & verify ledger row
      await tester.tap(find.text('Stock History'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Initial shelf stock'), findsOneWidget);

      // 5. Switch to Units & Metadata tab & create custom unit
      await tester.tap(find.text('Units & Metadata'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Custom Unit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'e.g. Sack / Carton'),
        'Carton',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'e.g. sack / ctn'),
        'ctn',
      );
      await tester.tap(find.text('Save Unit'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Carton (ctn)'), findsOneWidget);

      // 6. Lock and sign in as Cashier -> cost, Add Product, and Adjust buttons are strictly hidden
      await tester.tap(find.text('Lock / Switch Staff'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sign In to HishabFlow'), findsOneWidget);
      await tester.tap(find.text('Kamrul Hasan (Business Owner)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nadia Cashier (Cashier)').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, '4–6 Digit Staff PIN'),
        '5678',
      );
      await tester.tap(find.text('Sign In'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Inventory'));
      await tester.pumpAndSettle();
      expect(find.text('Seclo 20mg'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
      expect(find.text('Cost'), findsNothing);
      expect(find.byTooltip('Adjust stock'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Phone viewport (412x915) renders Inventory cards, Excel/CSV modal, and alerts with zero overflow',
    (tester) async {
      final (container, _, authRepo, catalogRepo) = await bootstrapApp(
        tester,
        const Size(412, 915),
      );

      await tester.runAsync(() async {
        await container.read(tenancyAuthRepositoryProvider.future);
        final biz = (await authRepo.listBusinesses()).first;
        final ownerCandidates = await authRepo.listStaffForLogin(biz.id);
        final ownerUser = ownerCandidates.firstWhere(
          (u) => u.username == 'owner',
        );
        await container
            .read(appSessionProvider.notifier)
            .signInWithPin(
              businessId: biz.id,
              staffUserId: ownerUser.id,
              pin: '1234',
            );
        final session = container.read(appSessionProvider).activeSession!;
        await catalogRepo.upsertProduct(
          session: session,
          input: ProductWriteInput(
            name: 'Napa Extra Phone Check',
            verticalType: ProductVerticalType.pharmacy,
            trackBatchExpiry: true,
            lowStockThresholdScaled: ScaledQty.fromDouble(10).scaled,
            assignedStoreIds: [session.activeStore.id],
            variants: [
              ProductVariantInput(
                sku: 'PHM-101',
                variantName: 'Strip',
                purchasePricePaisa: 1500,
                sellingPricePaisa: 2500,
                barcodes: const [BarcodeAliasInput(value: '8901112223339')],
                initialBatchNumber: 'B-EXP-01',
                initialExpiryDateMs: DateTime.now()
                    .toUtc()
                    .add(const Duration(days: 5))
                    .millisecondsSinceEpoch,
                initialStockByStoreScaled: {
                  session.activeStore.id: ScaledQty.fromDouble(4).scaled,
                },
              ),
            ],
          ),
        );
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HishabFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Inventory'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Napa Extra Phone Check'), findsWidgets);

      await tester.tap(find.text('Excel / CSV'));
      await tester.pumpAndSettle();
      expect(find.text('Export CSV'), findsOneWidget);
      expect(find.text('Export Excel (.xlsx)'), findsOneWidget);
      expect(find.text('Import CSV / Excel (.xlsx)'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Low Stock & Expiry (2)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('B-EXP-01'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
