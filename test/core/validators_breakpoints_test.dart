import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/design_system/design_system.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/responsive/hishab_breakpoints.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/core/state/app_database_provider.dart';
import 'package:hishabflow/core/state/app_session_provider.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:hishabflow/features/dashboard/domain/dashboard_mock_models.dart';
import 'package:hishabflow/features/dashboard/presentation/dashboard_controller.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('HishabValidators', () {
    test('requiredText rejects null/whitespace and accepts text', () {
      final validator = HishabValidators.requiredText('Required');
      expect(validator(null), 'Required');
      expect(validator('   '), 'Required');
      expect(validator('Napa Extra'), isNull);
    });

    test('bdMobilePhone validates Bangladesh mobile formats', () {
      final validator = HishabValidators.bdMobilePhone();
      expect(validator('01712345678'), isNull);
      expect(validator('+8801812345678'), isNull);
      expect(validator('8801912-345678'), isNull);
      expect(validator('01212345678'), isNotNull);
      expect(validator('12345'), isNotNull);
    });

    test('positiveAmount validates positive decimal strings', () {
      final validator = HishabValidators.positiveAmount();
      expect(validator(''), isNotNull);
      expect(validator('0'), isNotNull);
      expect(validator('-10'), isNotNull);
      expect(validator('abc'), isNotNull);
      expect(validator('125.50'), isNull);
    });

    test('skuCode validates retail SKU rules', () {
      final validator = HishabValidators.skuCode();
      expect(validator('PHM-1042'), isNull);
      expect(validator('AB'), isNotNull);
      expect(validator('SKU WITH SPACE'), isNotNull);
    });
  });

  group('HishabBreakpoints', () {
    test('classifies all 5 responsive tiers accurately', () {
      expect(HishabBreakpoints.tierForWidth(320), HishabScreenTier.smallPhone);
      expect(HishabBreakpoints.tierForWidth(379), HishabScreenTier.smallPhone);
      expect(HishabBreakpoints.tierForWidth(380), HishabScreenTier.largePhone);
      expect(HishabBreakpoints.tierForWidth(599), HishabScreenTier.largePhone);
      expect(HishabBreakpoints.tierForWidth(600), HishabScreenTier.tablet);
      expect(HishabBreakpoints.tierForWidth(1023), HishabScreenTier.tablet);
      expect(
        HishabBreakpoints.tierForWidth(1024),
        HishabScreenTier.smallDesktop,
      );
      expect(
        HishabBreakpoints.tierForWidth(1365),
        HishabScreenTier.smallDesktop,
      );
      expect(
        HishabBreakpoints.tierForWidth(1366),
        HishabScreenTier.largeDesktop,
      );
      expect(
        HishabBreakpoints.tierForWidth(1920),
        HishabScreenTier.largeDesktop,
      );
    });
  });

  group('Riverpod session and dashboard state', () {
    test(
      'AppSessionNotifier transitions onboarding -> authenticated -> lock',
      () async {
        final db = AppDatabase.inMemory();
        final vault = LocalSecurityVaultService(InMemorySecureVault());
        final repo = TenancyAuthRepository(
          db: db,
          vaultService: vault,
          passwordHasher: PasswordHasher(defaultIterations: 1000),
        );
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => db),
            tenancyAuthRepositoryProvider.overrideWith((ref) async => repo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await db.close();
        });

        await container.read(tenancyAuthRepositoryProvider.future);
        container.read(appSessionProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          container.read(appSessionProvider).phase,
          AppAuthPhase.needsOnboarding,
        );

        await container
            .read(appSessionProvider.notifier)
            .completeOnboarding(
              businessName: 'Dhaka Mart',
              categories: [BusinessCategory.grocery],
              storeName: 'Dhanmondi Flagship',
              storeCode: 'DHN-01',
              offlineStockMode: OfflineStockMode.strict,
              ownerFullName: 'Kamrul Hasan',
              ownerUsername: 'owner',
              ownerPassword: 'password123',
              ownerPin: '1234',
            );

        expect(
          container.read(appSessionProvider).phase,
          AppAuthPhase.authenticated,
        );

        container.read(appSessionProvider.notifier).toggleLocale();
        expect(container.read(appSessionProvider).locale, const Locale('bn'));

        container.read(appSessionProvider.notifier).toggleSidebar();
        expect(container.read(appSessionProvider).isSidebarCollapsed, isTrue);

        await container.read(appSessionProvider.notifier).lockOrSignOut();
        expect(
          container.read(appSessionProvider).phase,
          AppAuthPhase.needsLogin,
        );
      },
    );

    test(
      'DashboardController switches between data, empty, and error',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final initial = await container.read(
          dashboardControllerProvider.future,
        );
        expect(initial.storeId, MockStoreId.dhanmondi);
        expect(initial.todaySalesBdt, 85240.00);

        container
            .read(dashboardFilterProvider.notifier)
            .setPreviewMode(DashboardPreviewMode.empty);
        final emptyData = await container.read(
          dashboardControllerProvider.future,
        );
        expect(emptyData.recentTransactions, isEmpty);

        container
            .read(dashboardFilterProvider.notifier)
            .setPreviewMode(DashboardPreviewMode.error);
        await expectLater(
          container.read(dashboardControllerProvider.future),
          throwsA(isA<StateError>()),
        );
      },
    );
  });
}
