import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
import 'package:hishabflow/core/state/app_provider_observer.dart';
import 'package:hishabflow/core/state/app_session_provider.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/backup_restore_repository.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/finance_purchasing_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _loadRealFonts() async {
  final interLoader = FontLoader('Inter')
    ..addFont(rootBundle.load('assets/fonts/Inter-400.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-500.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-600.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-700.ttf'));
  await interLoader.load();

  final notoLoader = FontLoader('NotoSansBengali')
    ..addFont(rootBundle.load('assets/fonts/NotoSansBengali-400.ttf'))
    ..addFont(rootBundle.load('assets/fonts/NotoSansBengali-500.ttf'))
    ..addFont(rootBundle.load('assets/fonts/NotoSansBengali-600.ttf'))
    ..addFont(rootBundle.load('assets/fonts/NotoSansBengali-700.ttf'));
  await notoLoader.load();

  final lucideLoader = FontLoader('packages/lucide_icons_flutter/Lucide')
    ..addFont(
      rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
    );
  await lucideLoader.load();
}

Future<void> _waitUntilIdle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 50));
  for (var i = 0; i < 60; i++) {
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<void> _waitForFinder(WidgetTester tester, Finder finder) async {
  await tester.pump(const Duration(milliseconds: 50));
  for (var i = 0; i < 60; i++) {
    if (finder.evaluate().isNotEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<void> _navigateShellDestination(
  WidgetTester tester,
  String navLabel, {
  IconData? iconFallback,
}) async {
  if (find.byType(NavigationRail).evaluate().isNotEmpty &&
      iconFallback != null) {
    final railIcon = find.descendant(
      of: find.byType(NavigationRail),
      matching: find.byIcon(iconFallback),
    );
    if (railIcon.evaluate().isNotEmpty) {
      await tester.tap(railIcon.first);
      await _waitUntilIdle(tester);
      return;
    }
  }
  final directFinder = find.text(navLabel);
  if (directFinder.evaluate().isEmpty) {
    final moreFinder = find.text('More');
    if (moreFinder.evaluate().isNotEmpty) {
      await tester.tap(moreFinder.first);
      await tester.pumpAndSettle();
    }
  }
  final target = find.text(navLabel).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await _waitUntilIdle(tester);
}

Future<
  ({
    ProviderContainer container,
    AppDatabase db,
    TenancyAuthRepository authRepo,
  })
>
_seedFullQaEnvironment(WidgetTester tester) async {
  late AppDatabase db;
  late TenancyAuthRepository authRepo;
  late CatalogInventoryRepository catRepo;
  late PosRepository posRepo;
  late FinancePurchasingRepository finRepo;
  late BackupRestoreRepository backupRepo;
  final memVault = InMemorySecureVault();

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
    backupRepo = BackupRestoreRepository(
      db: db,
      vaultService: vault,
      ledgerWriter: writer,
    );

    final owner = await authRepo.createBusinessOnboarding(
      businessName: 'Bismillah Flagship Super Center & Pharmacy Limited',
      categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
      storeName:
          'Super Long Flagship Retail Branch Gulshan Circle-2 Dhaka North',
      storeCode: 'GLS01',
      offlineStockMode: OfflineStockMode.strict,
      additionalStores: const [
        OnboardingStoreInput(
          name: 'Uttara Sector-7 Secondary Fulfillment Branch',
          code: 'UTR02',
          offlineStockMode: OfflineStockMode.allocated,
        ),
      ],
      ownerFullName: 'Kamrul Hasan Owner',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );

    final roles = await authRepo.listRoles(owner);
    final cashRole = roles.firstWhere((r) => r.code == 'cashier');
    await authRepo.createStaffUser(
      session: owner,
      fullName: 'Nadia Cashier',
      username: 'nadia',
      password: 'password123',
      pin: '5678',
      roleId: cashRole.id,
      storeIds: [owner.accessibleStores[0].id],
    );

    final pcs = (await catRepo.listUnits(owner))
        .firstWhere((u) => u.symbol == 'pcs');
    final prod = await catRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Pran Drinking Water 500ml Case Pack',
        categoryName: 'Beverages',
        baseUnitId: pcs.id,
        lowStockThresholdScaled: 5 * ScaledQty.scale,
        assignedStoreIds: [
          owner.accessibleStores[0].id,
          owner.accessibleStores[1].id,
        ],
        variants: [
          ProductVariantInput(
            sku: 'WAT-500',
            variantName: 'Bottle 500ml',
            purchasePricePaisa: 1200,
            sellingPricePaisa: 2000,
            initialStockByStoreScaled: {
              owner.accessibleStores[0].id: 24 * ScaledQty.scale,
              owner.accessibleStores[1].id: 12 * ScaledQty.scale,
            },
          ),
        ],
      ),
    );

    await posRepo.commitSale(
      session: owner,
      input: SaleCheckoutInput(
        idempotencyKey: 'qa-seed-sale-1',
        lines: [
          CartLineDraft(
            lineKey: 'w1',
            productId: prod.id,
            variantId: prod.primaryVariant.id,
            unitId: pcs.id,
            unitSymbol: 'pcs',
            productName: prod.name,
            qtyScaled: 2 * ScaledQty.scale,
            unitPricePaisa: 2000,
            originalUnitPricePaisa: 2000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 4000),
        ],
      ),
    );

    final cats = await finRepo.ensureDefaultExpenseCategories(
      owner.business.id,
    );
    await finRepo.recordExpense(
      session: owner,
      idempotencyKey: 'qa-seed-exp-1',
      storeId: owner.activeStore.id,
      categoryId: cats.first.id,
      title: 'Cleaning & Maintenance',
      amountPaisa: 3000,
    );
  });

  final container = ProviderContainer(
    observers: const <ProviderObserver>[AppProviderObserver()],
    overrides: [
      secureVaultPortProvider.overrideWithValue(memVault),
      appDatabaseProvider.overrideWith((ref) async => db),
      tenancyAuthRepositoryProvider.overrideWith((ref) async => authRepo),
      catalogInventoryRepositoryProvider.overrideWith((ref) async => catRepo),
      posRepositoryProvider.overrideWith((ref) async => posRepo),
      financePurchasingRepositoryProvider.overrideWith((ref) async => finRepo),
      backupRestoreRepositoryProvider.overrideWith((ref) async => backupRepo),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.runAsync(() => db.close());
  });
  return (container: container, db: db, authRepo: authRepo);
}

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await _loadRealFonts();
  });

  group('Six Required Device/Window Viewports End-to-End Navigation & Zero-Overflow Audit', () {
    const viewports = <({String label, Size size, TargetPlatform platform})>[
      (
        label: 'Small Android Phone',
        size: Size(320, 640),
        platform: TargetPlatform.android,
      ),
      (
        label: 'Large Android Phone',
        size: Size(412, 915),
        platform: TargetPlatform.android,
      ),
      (
        label: 'iPhone Sized Layout',
        size: Size(390, 844),
        platform: TargetPlatform.iOS,
      ),
      (
        label: 'Tablet',
        size: Size(800, 1280),
        platform: TargetPlatform.android,
      ),
      (
        label: 'Small Windows Window',
        size: Size(1024, 700),
        platform: TargetPlatform.windows,
      ),
      (
        label: 'Large Desktop',
        size: Size(1440, 900),
        platform: TargetPlatform.windows,
      ),
    ];

    for (final vp in viewports) {
      testWidgets(
        '${vp.label} (${vp.size.width.toInt()}x${vp.size.height.toInt()}) renders ALL 6 shell workspaces & Settings Backup/License cleanly with zero overflow',
        (tester) async {
          debugDefaultTargetPlatformOverride = vp.platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);

          tester.view.physicalSize = vp.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final env = await _seedFullQaEnvironment(tester);
          await tester.runAsync(() async {
            await env.container.read(tenancyAuthRepositoryProvider.future);
            final biz = (await env.authRepo.listBusinesses()).first;
            await env.container
                .read(appSessionProvider.notifier)
                .selectLoginBusiness(biz.id);
            await env.container
                .read(appSessionProvider.notifier)
                .signInWithPassword(
                  businessId: biz.id,
                  username: 'owner',
                  password: 'password123',
                );
          });

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: env.container,
              child: const HishabFlowApp(),
            ),
          );
          await _waitUntilIdle(tester);

          // 1. Dashboard renders with zero overflow or runtime exceptions
          expect(find.textContaining('Owner Dashboard'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 2. Traverse all remaining workspaces across this viewport
          final capturedErrors = <String>[];
          final origOnError = FlutterError.onError;
          FlutterError.onError = (details) {
            capturedErrors.add(details.toString());
            origOnError?.call(details);
          };
          addTearDown(() => FlutterError.onError = origOnError);

          for (final nav in const [
            ('POS', LucideIcons.shoppingCart),
            ('Inventory', LucideIcons.package),
            ('Parties', LucideIcons.users),
            ('Reports', LucideIcons.chartColumn),
            ('Settings', LucideIcons.settings),
          ]) {
            await _navigateShellDestination(
              tester,
              nav.$1,
              iconFallback: nav.$2,
            );
            final ex = tester.takeException();
            expect(
              ex,
              isNull,
              reason:
                  'Uncaught exception/overflow on ${nav.$1} at ${vp.label}:\n'
                  '${capturedErrors.join("\n---\n")}',
            );
          }

          // 3. Inside Settings -> inspect License & Local Encrypted Backup controls
          final licenseTab = find.text('License');
          await tester.ensureVisible(licenseTab);
          await tester.pumpAndSettle();
          await tester.tap(licenseTab);
          await _waitUntilIdle(tester);

          expect(find.text('Export Backup (.hbfbak)'), findsOneWidget);
          expect(find.text('Verify & Restore Backup'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group(
    'Keyboard Shortcuts, Dialog Disposal, App Lifecycle & Security Route Audit',
    () {
      testWidgets(
        'Windows Desktop: Keyboard shortcuts (F2/F5), Shift/Hold controller disposal, AppLifecycle resume, Bangla toggle & sidebar collapse work cleanly',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);

          tester.view.physicalSize = const Size(1440, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final env = await _seedFullQaEnvironment(tester);
          await tester.runAsync(() async {
            await env.container.read(tenancyAuthRepositoryProvider.future);
            final biz = (await env.authRepo.listBusinesses()).first;
            await env.container
                .read(appSessionProvider.notifier)
                .selectLoginBusiness(biz.id);
            await env.container
                .read(appSessionProvider.notifier)
                .signInWithPassword(
                  businessId: biz.id,
                  username: 'owner',
                  password: 'password123',
                );
          });

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: env.container,
              child: const HishabFlowApp(),
            ),
          );
          await _waitUntilIdle(tester);

          // Toggle sidebar collapse & expand without any mid-animation RenderFlex overflow
          await tester.tap(find.text('Collapse sidebar'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byTooltip('Expand sidebar'), findsAtLeastNWidgets(1));
          await tester.tap(find.byTooltip('Expand sidebar').first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Toggle language to Bangla and back cleanly
          await tester.tap(find.text('বাংলা').first);
          await _waitUntilIdle(tester);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('English').first);
          await _waitUntilIdle(tester);
          expect(tester.takeException(), isNull);

          // Navigate to POS & test F2 Manual Item keyboard shortcut modal + cancel
          await _navigateShellDestination(tester, 'POS');
          await tester.sendKeyEvent(LogicalKeyboardKey.f2);
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsOneWidget);
          await tester.tap(find.text('Cancel').last);
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing);
          expect(tester.takeException(), isNull);

          // Add item to cart and press F5 to park cart (exercises _HoldCartLabelDialogBody dispose)
          await tester.tap(
            find.text('Pran Drinking Water 500ml Case Pack').first,
          );
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.f5);
          await tester.pumpAndSettle();
          expect(find.text('Hold / Park Cart'), findsOneWidget);
          await tester.enterText(
            find.descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            ),
            'Hold Counter F5',
          );
          await tester.tap(find.text('Park Cart'));
          await _waitForFinder(tester, find.textContaining('Held (1)'));
          expect(find.textContaining('Held (1)'), findsAtLeastNWidgets(1));
          expect(tester.takeException(), isNull);

          // Exercise Open Shift -> Drawer Movement -> Close Shift StatefulWidget dialog disposal
          await tester.tap(find.text('Cash Shift'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Open Cash Shift'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find
                .descendant(
                  of: find.byType(Dialog),
                  matching: find.byType(TextFormField),
                )
                .first,
            '250',
          );
          await tester.tap(find.text('Open Shift'));
          await _waitForFinder(
            tester,
            find.textContaining('Shift Open · ৳250'),
          );
          expect(find.textContaining('Shift Open · ৳250'), findsOneWidget);

          await tester.tap(find.text('Cash In'));
          await tester.pumpAndSettle();
          final payInFields = find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextFormField),
          );
          await tester.enterText(payInFields.at(0), '100');
          await tester.enterText(payInFields.at(1), 'Float top-up');
          await tester.tap(find.text('Record Movement'));
          await _waitForFinder(
            tester,
            find.textContaining('Shift Open · ৳350'),
          );
          expect(find.textContaining('Shift Open · ৳350'), findsOneWidget);

          await tester.tap(find.text('Close Shift'));
          await tester.pumpAndSettle();
          final closeFields = find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextFormField),
          );
          await tester.enterText(closeFields.at(0), '350');
          await tester.enterText(closeFields.at(1), 'Exact count');
          await tester.tap(find.text('Close & Reconcile Shift'));
          await _waitForFinder(tester, find.text('Open Cash Shift'));
          expect(find.text('Open Cash Shift'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Trigger full OS Flutter app lifecycle transition -> paused -> hidden -> inactive -> resumed
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump(const Duration(milliseconds: 20));
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await _waitUntilIdle(tester);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'Small Android Phone (320x640): Cashier blocks hidden Backup/License, Settings & P&L routes cleanly',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);

          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final env = await _seedFullQaEnvironment(tester);
          await tester.runAsync(() async {
            await env.container.read(tenancyAuthRepositoryProvider.future);
            final biz = (await env.authRepo.listBusinesses()).first;
            await env.container
                .read(appSessionProvider.notifier)
                .selectLoginBusiness(biz.id);
            await env.container
                .read(appSessionProvider.notifier)
                .signInWithPassword(
                  businessId: biz.id,
                  username: 'nadia',
                  password: 'password123',
                );
          });

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: env.container,
              child: const HishabFlowApp(),
            ),
          );
          await _waitUntilIdle(tester);

          expect(
            find.textContaining('Cashier Counter Interface'),
            findsOneWidget,
          );
          expect(find.text('Settings'), findsNothing);
          expect(tester.takeException(), isNull);

          final router = env.container.read(appRouterProvider);
          for (final forbidden in const [
            '/settings',
            '/settings?tab=license',
            '/reports/pnl',
            '/reports?tab=pnl',
          ]) {
            router.go(forbidden);
            await tester.pumpAndSettle();
            expect(find.text('Access Restricted'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }

          // Navigate back safely to POS via router / dashboard
          router.go('/pos');
          await _waitUntilIdle(tester);
          expect(find.byTooltip('Add Manual Item'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    },
  );
}
