import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design_system/design_system.dart';
import '../../core/state/app_session_provider.dart';
import '../../features/auth/presentation/business_onboarding_screen.dart';
import '../../features/auth/presentation/staff_login_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/inventory/presentation/inventory_workspace_screen.dart';
import '../../features/placeholders/presentation/foundation_placeholder_screen.dart';
import '../../features/pos/presentation/pos_workspace_screen.dart';
import '../../features/settings/presentation/settings_workspace_screen.dart';
import '../shell/hishab_app_shell.dart';
import 'app_routes.dart';

class _AuthBootSplashScreen extends ConsumerWidget {
  const _AuthBootSplashScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionState = ref.watch(appSessionProvider);
    final colors = context.hishabColors;

    return Scaffold(
      backgroundColor: colors.canvas,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(HishabSpacing.lg),
          child: sessionState.initError != null
              ? ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: HishabErrorState(
                    title: 'Encrypted database initialization failed',
                    message: sessionState.initError!,
                    retryLabel: 'Retry',
                    onRetry: () =>
                        ref.read(appSessionProvider.notifier).retryBootstrap(),
                  ),
                )
              : const SizedBox(
                  width: 360,
                  child: HishabLoadingState(
                    message: 'Unlocking encrypted local vault & SQLite...',
                  ),
                ),
        ),
      ),
    );
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final authNotifier = ValueNotifier<AppAuthPhase>(
    ref.read(appSessionProvider).phase,
  );
  ref.listen<AppAuthPhase>(
    appSessionProvider.select((s) => s.phase),
    (prev, next) => authNotifier.value = next,
  );
  ref.onDispose(authNotifier.dispose);

  return GoRouter(
    initialLocation: AppRoutes.dashboard,
    refreshListenable: authNotifier,
    redirect: (context, state) {
      final sessionState = ref.read(appSessionProvider);
      final loc = state.matchedLocation;

      if (sessionState.phase == AppAuthPhase.initializing) {
        return loc == '/boot' ? null : '/boot';
      }
      if (sessionState.phase == AppAuthPhase.needsOnboarding) {
        return loc == AppRoutes.onboarding ? null : AppRoutes.onboarding;
      }
      if (sessionState.phase == AppAuthPhase.needsLogin) {
        if (loc == AppRoutes.login || loc == AppRoutes.onboarding) {
          return null;
        }
        return AppRoutes.login;
      }
      if (sessionState.phase == AppAuthPhase.authenticated &&
          (loc == '/boot' ||
              loc == AppRoutes.login ||
              loc == AppRoutes.onboarding)) {
        return AppRoutes.dashboard;
      }
      return null;
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/boot',
        builder: (context, state) => const _AuthBootSplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.onboarding,
        builder: (context, state) => const BusinessOnboardingScreen(),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const StaffLoginScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return HishabAppShell(navigationShell: navigationShell);
        },
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.dashboard,
                builder: (context, state) => const DashboardScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.pos,
                builder: (context, state) => const PosWorkspaceScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.inventory,
                builder: (context, state) => const InventoryWorkspaceScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.parties,
                builder: (context, state) => const FoundationPlaceholderScreen(
                  section: FoundationSection.parties,
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.reports,
                builder: (context, state) => const FoundationPlaceholderScreen(
                  section: FoundationSection.reports,
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.settings,
                builder: (context, state) => const SettingsWorkspaceScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
