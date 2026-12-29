import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/app/app.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/core/state/app_database_provider.dart';
import 'package:hishabflow/core/state/app_provider_observer.dart';
import 'package:hishabflow/core/state/app_session_provider.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _loadAppFontsForTest() async {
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

  final lucideData = rootBundle.load(
    'packages/lucide_icons_flutter/assets/lucide.ttf',
  );
  final lucideLoader = FontLoader('packages/lucide_icons_flutter/Lucide')
    ..addFont(lucideData);
  await lucideLoader.load();
}

Future<void> _captureViewportScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String fileName,
) async {
  final outDir = Directory('build/visual_review');
  if (!outDir.existsSync()) {
    outDir.createSync(recursive: true);
  }
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData != null) {
      final bytes = byteData.buffer.asUint8List();
      File('${outDir.path}/$fileName').writeAsBytesSync(bytes);
    }
    image.dispose();
  });
}

Future<void> _pumpAuthenticatedHishabFlow(
  WidgetTester tester, {
  required Size logicalSize,
  GlobalKey? captureKey,
}) async {
  tester.view.physicalSize = logicalSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  late AppDatabase db;
  late TenancyAuthRepository repo;

  await tester.runAsync(() async {
    db = AppDatabase.inMemory();
    final vault = LocalSecurityVaultService(InMemorySecureVault());
    repo = TenancyAuthRepository(
      db: db,
      vaultService: vault,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
    );
    await repo.createBusinessOnboarding(
      businessName: 'Mayer Doa Retail',
      categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
      storeName: 'Dhanmondi Flagship',
      storeCode: 'DHN-01',
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Kamrul Hasan',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );
  });

  final container = ProviderContainer(
    observers: const <ProviderObserver>[AppProviderObserver()],
    overrides: [
      appDatabaseProvider.overrideWith((ref) async => db),
      tenancyAuthRepositoryProvider.overrideWith((ref) async => repo),
    ],
  );

  addTearDown(() async {
    container.dispose();
    await db.close();
  });

  await tester.runAsync(() async {
    await container.read(tenancyAuthRepositoryProvider.future);
    await container
        .read(appSessionProvider.notifier)
        .signInWithPin(
          businessId: (await repo.listBusinesses()).first.id,
          staffUserId: (await repo.listStaffForLogin(
            (await repo.listBusinesses()).first.id,
          )).first.id,
          pin: '1234',
        );
  });

  await tester.pumpWidget(
    RepaintBoundary(
      key: captureKey,
      child: UncontrolledProviderScope(
        container: container,
        child: const HishabFlowApp(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(_loadAppFontsForTest);

  testWidgets(
    'Small phone (320x640) renders NavigationBar, cards, and zero overflow',
    (tester) async {
      final key = GlobalKey();
      await _pumpAuthenticatedHishabFlow(
        tester,
        logicalSize: const Size(320, 640),
        captureKey: key,
      );

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.textContaining('Owner Dashboard'), findsOneWidget);
      expect(find.text('Net Sales (Ex-Tax)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _captureViewportScreenshot(
        tester,
        key,
        '01_small_phone_320x640.png',
      );

      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -1100),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _captureViewportScreenshot(
        tester,
        key,
        '07_small_phone_cards_320x640.png',
      );
    },
  );

  testWidgets(
    'Large phone (412x915) supports More sheet navigation and BottomSheet form',
    (tester) async {
      final key = GlobalKey();
      await _pumpAuthenticatedHishabFlow(
        tester,
        logicalSize: const Size(412, 915),
        captureKey: key,
      );

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Validate Product Form'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Product Name is required'), findsOneWidget);
      expect(find.text('SKU code is required'), findsOneWidget);
      expect(find.text('Phone number is required'), findsOneWidget);
      expect(find.text('Amount is required'), findsOneWidget);
      await _captureViewportScreenshot(
        tester,
        key,
        '02_phone_validation_sheet_412x915.png',
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      expect(find.text('Reports & Financial Statements'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Tablet (800x1280) renders NavigationRail and sortable data table',
    (tester) async {
      final key = GlobalKey();
      await _pumpAuthenticatedHishabFlow(
        tester,
        logicalSize: const Size(800, 1280),
        captureKey: key,
      );

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.textContaining('Owner Dashboard'), findsOneWidget);
      expect(find.text('No sales recorded yet'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _captureViewportScreenshot(tester, key, '03_tablet_800x1280.png');
    },
  );

  testWidgets(
    'Small desktop (1100x760) renders collapsible sidebar and toggles width',
    (tester) async {
      final key = GlobalKey();
      await _pumpAuthenticatedHishabFlow(
        tester,
        logicalSize: const Size(1100, 760),
        captureKey: key,
      );

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Collapse sidebar'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Collapse sidebar'));
      await tester.pumpAndSettle();
      expect(find.text('Collapse sidebar'), findsNothing);
      expect(find.byIcon(LucideIcons.panelLeftOpen), findsOneWidget);
      await _captureViewportScreenshot(
        tester,
        key,
        '04_small_desktop_collapsed_1100x760.png',
      );
    },
  );

  testWidgets(
    'Large desktop (1440x900) supports Bangla toggle, states, and Dialog',
    (tester) async {
      final key = GlobalKey();
      await _pumpAuthenticatedHishabFlow(
        tester,
        logicalSize: const Size(1440, 900),
        captureKey: key,
      );

      expect(find.text('HishabFlow'), findsOneWidget);
      expect(find.textContaining('Owner Dashboard'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _captureViewportScreenshot(
        tester,
        key,
        '05_large_desktop_1440x900.png',
      );

      await tester.tap(find.text('বাংলা'));
      await tester.pumpAndSettle();
      expect(find.text('হিসাবফ্লো'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _captureViewportScreenshot(
        tester,
        key,
        '06_large_desktop_bangla_1440x900.png',
      );

      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Empty'));
      await tester.pumpAndSettle();
      expect(find.text('No dashboard activity yet'), findsOneWidget);

      await tester.tap(find.text('Error'));
      await tester.pumpAndSettle();
      expect(find.text('Unable to load dashboard preview'), findsOneWidget);

      await tester.tap(find.text('Try Again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Owner Dashboard'), findsOneWidget);

      await tester.tap(find.text('Validate Product Form'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm Modal'));
      await tester.pumpAndSettle();
      expect(find.text('Reset Mock Preview?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );
}
