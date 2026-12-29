import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design_system/design_system.dart';
import '../../core/domain/rbac_permissions.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/state/app_session_provider.dart';

import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../features/auth/presentation/business_onboarding_screen.dart';
import '../../features/auth/presentation/staff_login_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/inventory/presentation/inventory_workspace_screen.dart';
import '../../features/parties/presentation/parties_finance_workspace_screen.dart';
import '../../features/pos/presentation/pos_workspace_screen.dart';
import '../../features/reports/presentation/reports_finance_workspace_screen.dart';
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
      final activeSession = sessionState.activeSession;
      if (sessionState.phase == AppAuthPhase.authenticated &&
          activeSession != null) {
        final decision = RoutePermissionGuard.evaluate(
          activeSession,
          state.uri,
        );
        if (!decision.allowed) {
          return '${AppRoutes.accessDenied}'
              '?from=${Uri.encodeComponent(state.uri.toString())}'
              '&perm=${Uri.encodeComponent(decision.requiredPermission ?? '')}';
        }
        if (decision.redirectLocation != null &&
            decision.redirectLocation != state.uri.toString()) {
          return decision.redirectLocation;
        }
      }
      return null;
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/boot',
        builder: (context, state) => const _AuthBootSplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.accessDenied,
        builder: (context, state) => _AccessDeniedRouteScreen(
          attemptedRoute: state.uri.queryParameters['from'] ?? '',
          requiredPermission: state.uri.queryParameters['perm'] ?? '',
        ),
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
                builder: (context, state) => PartiesFinanceWorkspaceScreen(
                  initialTabKey: state.uri.queryParameters['tab'],
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.reports,
                builder: (context, state) => ReportsFinanceWorkspaceScreen(
                  initialTabKey: state.uri.queryParameters['tab'],
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.settings,
                builder: (context, state) => SettingsWorkspaceScreen(
                  initialTabKey: state.uri.queryParameters['tab'],
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

class RouteAccessDecision {
  const RouteAccessDecision.allow([this.redirectLocation])
    : allowed = true,
      requiredPermission = null;

  const RouteAccessDecision.deny(this.requiredPermission)
    : allowed = false,
      redirectLocation = null;

  final bool allowed;
  final String? requiredPermission;
  final String? redirectLocation;
}

/// Evaluates canonical & hidden/deep routes against live staff permissions so a
/// Cashier or restricted user can NEVER reach owner-only information via URL or UI tampering.
abstract final class RoutePermissionGuard {
  static RouteAccessDecision evaluate(
    AuthenticatedStaffSession session,
    Uri uri,
  ) {
    final path = uri.path.toLowerCase();
    final tab = uri.queryParameters['tab']?.toLowerCase();

    if (path == '/boot' ||
        path == AppRoutes.login ||
        path == AppRoutes.onboarding ||
        path == AppRoutes.accessDenied ||
        path == AppRoutes.dashboard ||
        path == '/') {
      return const RouteAccessDecision.allow();
    }

    if (path == AppRoutes.pos) {
      return session.hasPermission(HishabPermission.posSaleCreate)
          ? const RouteAccessDecision.allow()
          : const RouteAccessDecision.deny(HishabPermission.posSaleCreate);
    }

    if (path == AppRoutes.inventory) {
      return session.hasPermission(HishabPermission.catalogViewSell)
          ? const RouteAccessDecision.allow()
          : const RouteAccessDecision.deny(HishabPermission.catalogViewSell);
    }

    if (path == AppRoutes.settings ||
        path.startsWith('/settings/') ||
        path == '/staff' ||
        path == '/stores' ||
        path == '/roles' ||
        path == '/audit-logs' ||
        path == '/license') {
      final canAnySettings =
          session.hasPermission(HishabPermission.businessSettingsManage) ||
          session.hasPermission(HishabPermission.storeManage) ||
          session.hasPermission(HishabPermission.staffView) ||
          session.hasPermission(HishabPermission.roleManage) ||
          session.hasPermission(HishabPermission.auditView) ||
          session.hasPermission(HishabPermission.licenseManage);
      if (!canAnySettings) {
        return const RouteAccessDecision.deny(
          HishabPermission.businessSettingsManage,
        );
      }
      if (path == '/staff' || path == '/roles') {
        if (!session.hasPermission(HishabPermission.staffView) &&
            !session.hasPermission(HishabPermission.roleManage)) {
          return const RouteAccessDecision.deny(HishabPermission.staffView);
        }
        return const RouteAccessDecision.allow(
          '${AppRoutes.settings}?tab=staff',
        );
      }
      if (path == '/stores') {
        return session.hasPermission(HishabPermission.storeManage)
            ? const RouteAccessDecision.allow(
                '${AppRoutes.settings}?tab=business',
              )
            : const RouteAccessDecision.deny(HishabPermission.storeManage);
      }
      if (path == '/audit-logs') {
        return session.hasPermission(HishabPermission.auditView)
            ? const RouteAccessDecision.allow('${AppRoutes.settings}?tab=audit')
            : const RouteAccessDecision.deny(HishabPermission.auditView);
      }
      return const RouteAccessDecision.allow();
    }

    if (path == AppRoutes.parties || path.startsWith('/parties/')) {
      final sub = path.startsWith('/parties/')
          ? path.substring('/parties/'.length)
          : tab;
      final canBase =
          session.hasPermission(HishabPermission.customerViewCreate) ||
          session.hasPermission(HishabPermission.supplierManage) ||
          session.hasPermission(HishabPermission.purchaseViewCreate) ||
          session.hasPermission(HishabPermission.expenseCreate) ||
          session.hasPermission(HishabPermission.expenseManage);
      if (!canBase) {
        return const RouteAccessDecision.deny(
          HishabPermission.customerViewCreate,
        );
      }
      if (sub == 'suppliers') {
        return session.hasPermission(HishabPermission.supplierManage)
            ? RouteAccessDecision.allow(
                path == AppRoutes.parties
                    ? null
                    : '${AppRoutes.parties}?tab=suppliers',
              )
            : const RouteAccessDecision.deny(HishabPermission.supplierManage);
      }
      if (sub == 'purchases') {
        return session.hasPermission(HishabPermission.purchaseViewCreate)
            ? RouteAccessDecision.allow(
                path == AppRoutes.parties
                    ? null
                    : '${AppRoutes.parties}?tab=purchases',
              )
            : const RouteAccessDecision.deny(
                HishabPermission.purchaseViewCreate,
              );
      }
      if (sub == 'expenses') {
        return (session.hasPermission(HishabPermission.expenseCreate) ||
                session.hasPermission(HishabPermission.expenseManage))
            ? RouteAccessDecision.allow(
                path == AppRoutes.parties
                    ? null
                    : '${AppRoutes.parties}?tab=expenses',
              )
            : const RouteAccessDecision.deny(HishabPermission.expenseManage);
      }
      return const RouteAccessDecision.allow();
    }

    if (path == AppRoutes.reports || path.startsWith('/reports/')) {
      final sub = path.startsWith('/reports/')
          ? path.substring('/reports/'.length)
          : tab;
      final canBase =
          session.hasPermission(HishabPermission.reportProfitMargin) ||
          session.hasPermission(HishabPermission.reportSalesOperational) ||
          session.hasPermission(HishabPermission.reportShiftOwn) ||
          session.hasPermission(HishabPermission.inventoryViewStock) ||
          session.hasPermission(HishabPermission.inventoryAdjust);
      if (!canBase) {
        return const RouteAccessDecision.deny(HishabPermission.reportShiftOwn);
      }
      if (sub == 'pnl' || sub == 'consolidated') {
        return session.hasPermission(HishabPermission.reportProfitMargin)
            ? RouteAccessDecision.allow(
                path == AppRoutes.reports
                    ? null
                    : '${AppRoutes.reports}?tab=$sub',
              )
            : const RouteAccessDecision.deny(
                HishabPermission.reportProfitMargin,
              );
      }
      if (sub == 'purchases') {
        return session.hasPermission(HishabPermission.purchaseViewCreate)
            ? RouteAccessDecision.allow(
                path == AppRoutes.reports
                    ? null
                    : '${AppRoutes.reports}?tab=purchases',
              )
            : const RouteAccessDecision.deny(
                HishabPermission.purchaseViewCreate,
              );
      }
      if (sub == 'expenses') {
        return (session.hasPermission(HishabPermission.expenseManage) ||
                session.hasPermission(HishabPermission.reportProfitMargin))
            ? RouteAccessDecision.allow(
                path == AppRoutes.reports
                    ? null
                    : '${AppRoutes.reports}?tab=expenses',
              )
            : const RouteAccessDecision.deny(HishabPermission.expenseManage);
      }
      if (sub == 'sales' || sub == 'products') {
        return session.hasPermission(HishabPermission.reportSalesOperational)
            ? RouteAccessDecision.allow(
                path == AppRoutes.reports
                    ? null
                    : '${AppRoutes.reports}?tab=$sub',
              )
            : const RouteAccessDecision.deny(
                HishabPermission.reportSalesOperational,
              );
      }
      if (sub == 'discrepancies') {
        return (session.hasPermission(HishabPermission.inventoryAdjust) ||
                session.hasPermission(HishabPermission.reportSalesOperational))
            ? RouteAccessDecision.allow(
                path == AppRoutes.reports
                    ? null
                    : '${AppRoutes.reports}?tab=discrepancies',
              )
            : const RouteAccessDecision.deny(HishabPermission.inventoryAdjust);
      }
      if (sub == 'activity') {
        return session.hasPermission(HishabPermission.auditView)
            ? RouteAccessDecision.allow(
                path == AppRoutes.reports
                    ? null
                    : '${AppRoutes.reports}?tab=activity',
              )
            : const RouteAccessDecision.deny(HishabPermission.auditView);
      }
      return const RouteAccessDecision.allow();
    }

    // Any unknown hidden route is denied cleanly to prevent UI exploration leaks
    return const RouteAccessDecision.deny('route.unknown');
  }
}

class _AccessDeniedRouteScreen extends ConsumerWidget {
  const _AccessDeniedRouteScreen({
    required this.attemptedRoute,
    required this.requiredPermission,
  });

  final String attemptedRoute;
  final String requiredPermission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(appSessionProvider).activeSession;
    final colors = context.hishabColors;

    return Scaffold(
      backgroundColor: colors.canvas,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(HishabSpacing.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: HishabCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.shieldAlert, size: 42, color: colors.error),
                  const SizedBox(height: HishabSpacing.sm),
                  Text('Access Restricted', style: HishabTypography.pageTitle),
                  const SizedBox(height: HishabSpacing.xs),
                  Text(
                    'Role "${session?.role.name ?? 'Staff'}" is not permitted to access '
                    '${attemptedRoute.isEmpty ? 'this route' : attemptedRoute}'
                    '${requiredPermission.isNotEmpty ? ' ($requiredPermission required)' : ''}.',
                    textAlign: TextAlign.center,
                    style: HishabTypography.bodyCompact.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: HishabSpacing.md),
                  HishabPrimaryButton(
                    label: 'Return to Workspace',
                    icon: LucideIcons.arrowLeft,
                    onPressed: () =>
                        GoRouter.of(context).go(AppRoutes.dashboard),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
