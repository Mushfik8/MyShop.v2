import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/app/app.dart';
import 'package:hishabflow/core/security/google_auth_port.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/core/state/app_database_provider.dart';
import 'package:hishabflow/core/state/app_provider_observer.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Full Phase 2 UI flow: Onboarding -> Settings (Staff/Audit) -> Cashier Lock & RBAC Guard',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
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
          passwordHasher: PasswordHasher(defaultIterations: 500),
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

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HishabFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Fresh launch lands on Business Onboarding Wizard
      expect(find.text('Set Up Your Retail Business'), findsOneWidget);

      // Select Pharmacy category alongside default Grocery
      await tester.tap(find.text('Pharmacy'));
      await tester.pumpAndSettle();

      // Fill Business, Owner, Password & PIN
      await tester.enterText(
        find.widgetWithText(TextFormField, 'e.g. Mayer Doa Super Shop'),
        'Shapla Retail',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'e.g. Kamrul Hasan'),
        'Owner Hasan',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'e.g. owner'),
        'owner',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password (min 6 chars)'),
        'ownerPass123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, '1234'),
        '9999',
      );

      final createBtn = find.text('Create Business & Sign In');
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      // Authenticated Owner lands on Dashboard with real tenancy summary
      expect(find.textContaining('Shapla Retail'), findsWidgets);
      expect(find.textContaining('Owner Dashboard'), findsOneWidget);
      expect(find.text('Gross Profit'), findsOneWidget);

      // Open Settings -> Staff & Roles -> Create Cashier with PIN
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff & Roles'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Staff Member'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .at(0),
        'Rafi Cashier',
      );
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .at(1),
        'rafi',
      );
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .at(2),
        'cashier123',
      );
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextFormField),
            )
            .at(3),
        '4321',
      );
      await tester.tap(find.text('Save Staff'));
      await tester.pumpAndSettle();

      expect(find.text('Rafi Cashier'), findsOneWidget);

      // Switch to Audit Log tab and verify hash chain integrity
      await tester.tap(find.text('Audit Log'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify Hash Chain'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Integrity verified'), findsOneWidget);

      // Lock session & sign in as Cashier via Fast Staff PIN
      await tester.tap(find.text('Lock / Switch Staff'));
      await tester.pumpAndSettle();
      expect(find.text('Sign In to HishabFlow'), findsOneWidget);

      // Select Rafi Cashier from staff dropdown
      await tester.tap(find.text('Owner Hasan (Business Owner)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rafi Cashier (Cashier)').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, '4–6 Digit Staff PIN'),
        '4321',
      );
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();

      // Cashier RBAC enforcement: Settings hidden & business financials hidden!
      expect(find.text('Settings'), findsNothing);
      expect(
        find.text(
          'Business-wide sales, profit, and credit due totals are hidden for Cashier role.',
        ),
        findsOneWidget,
      );
      expect(find.text('Gross Profit'), findsNothing);
      expect(find.textContaining('Owner Dashboard'), findsNothing);
      expect(find.textContaining('Cashier Counter Interface'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Local-only onboarding skips store name/phone/address, connects Google, and supports Google Sign-In',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late AppDatabase db;
      late TenancyAuthRepository repo;
      const fakeGoogleProfile = GoogleAccountProfile(
        subjectId: 'google-ui-sub-77',
        email: 'owner.ui@gmail.com',
        displayName: 'Nadia Islam',
      );
      final fakeGoogleAdapter = FakeGoogleAuthAdapter(
        profileToReturn: fakeGoogleProfile,
      );

      await tester.runAsync(() async {
        db = AppDatabase.inMemory();
        final vault = LocalSecurityVaultService(InMemorySecureVault());
        repo = TenancyAuthRepository(
          db: db,
          vaultService: vault,
          passwordHasher: PasswordHasher(defaultIterations: 500),
        );
      });

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          tenancyAuthRepositoryProvider.overrideWith((ref) async => repo),
          googleAuthPortProvider.overrideWithValue(fakeGoogleAdapter),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HishabFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Connect optional Google account (pre-fills email, owner name, and username)
      await tester.tap(find.text('Connect Google Account'));
      await tester.pumpAndSettle();
      expect(find.text('Connected: owner.ui@gmail.com'), findsOneWidget);

      final onboardingScroller = find.byType(SingleChildScrollView).first;

      // Select Clothing alongside default Grocery
      final clothingChip = find.text('Clothing & Apparel');
      await tester.drag(onboardingScroller, const Offset(0, -450));
      await tester.pumpAndSettle();
      await tester.tap(clothingChip);
      await tester.pumpAndSettle();

      // Scroll back to Business Name & enter value
      await tester.drag(onboardingScroller, const Offset(0, 350));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'e.g. Mayer Doa Super Shop'),
        'Nadia Boutique',
      );

      // Scroll to store card & skip branch details
      await tester.dragFrom(const Offset(206, 750), const Offset(0, -550));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(206, 750), const Offset(0, -450));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(find.text('Primary Store / Branch Name (Optional)'), findsNothing);

      // Scroll down to owner password & submit
      await tester.dragFrom(const Offset(206, 750), const Offset(0, -550));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password (min 6 chars)'),
        'securePass99',
      );

      await tester.dragFrom(const Offset(206, 750), const Offset(0, -550));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create Business & Sign In'));
      await tester.pumpAndSettle();

      // Authenticated on Dashboard with Main Store & Nadia Boutique
      expect(find.textContaining('Nadia Boutique'), findsWidgets);
      expect(find.textContaining('Main Store'), findsWidgets);

      // Verify Settings (via More menu on phone) shows Profile edit, Google link, and Devices
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Profile'), findsOneWidget);
      expect(find.text('owner.ui@gmail.com'), findsWidgets);

      // Verify Edit Profile modal opens & updates business name cleanly
      await tester.tap(find.text('Edit Profile'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(TextFormField),
            )
            .first,
        'Nadia Boutique & Craft',
      );
      final saveBtn = find.text('Save Changes');
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(find.text('Nadia Boutique & Craft'), findsWidgets);

      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Registered Terminals / Devices'),
        findsOneWidget,
      );

      // Open Lock / Switch Staff from More menu on phone and sign back in with Google
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lock / Switch Staff'));
      await tester.pumpAndSettle();
      expect(find.text('Sign In to HishabFlow'), findsOneWidget);

      await tester.tap(find.text('Sign in with Google'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Nadia Boutique & Craft'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
