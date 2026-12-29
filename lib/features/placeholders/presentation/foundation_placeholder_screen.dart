import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router/app_routes.dart';
import '../../../core/design_system/design_system.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/state/app_session_provider.dart';
import '../../auth/presentation/supervisor_override_dialog.dart';

enum FoundationSection { pos, inventory, parties, reports, settings }

class FoundationPlaceholderScreen extends ConsumerWidget {
  const FoundationPlaceholderScreen({super.key, required this.section});

  final FoundationSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(appSessionProvider).activeSession;
    final pad = HishabBreakpoints.pagePadding(
      HishabBreakpoints.tierOf(context),
    );

    final (title, icon, requiredPerm) = switch (section) {
      FoundationSection.pos => (
        l10n.navPos,
        LucideIcons.shoppingCart,
        HishabPermission.posSaleCreate,
      ),
      FoundationSection.inventory => (
        l10n.navInventory,
        LucideIcons.package,
        HishabPermission.catalogViewSell,
      ),
      FoundationSection.parties => (
        l10n.navParties,
        LucideIcons.users,
        HishabPermission.customerViewCreate,
      ),
      FoundationSection.reports => (
        l10n.navReports,
        LucideIcons.chartColumn,
        HishabPermission.reportSalesOperational,
      ),
      FoundationSection.settings => (
        l10n.navSettings,
        LucideIcons.settings,
        HishabPermission.businessSettingsManage,
      ),
    };

    if (session != null &&
        section == FoundationSection.reports &&
        !session.hasPermission(HishabPermission.reportSalesOperational) &&
        !session.hasPermission(HishabPermission.reportShiftOwn)) {
      return SingleChildScrollView(
        padding: EdgeInsets.all(pad),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: HishabErrorState(
              title: l10n.accessDeniedTitle,
              message: l10n.accessDeniedBody(session.role.name, requiredPerm),
            ),
          ),
        ),
      );
    }

    if (session != null && !session.hasPermission(requiredPerm)) {
      if (section != FoundationSection.reports) {
        return SingleChildScrollView(
          padding: EdgeInsets.all(pad),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: HishabErrorState(
                title: l10n.accessDeniedTitle,
                message: l10n.accessDeniedBody(session.role.name, requiredPerm),
              ),
            ),
          ),
        );
      }
    }

    return SingleChildScrollView(
      padding: EdgeInsets.all(pad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HishabDemoBanner(
                title: l10n.prototypeBannerTitle,
                subtitle: l10n.prototypeBannerSubtitle,
              ),
              const SizedBox(height: HishabSpacing.md),
              HishabEmptyState(
                icon: icon,
                title: l10n.placeholderRouteTitle(title),
                message: l10n.placeholderRouteBody(title),
                actionLabel: l10n.backToDashboard,
                onAction: () => context.go(AppRoutes.dashboard),
              ),
              if (session != null &&
                  section == FoundationSection.pos &&
                  !session.hasPermission(
                    HishabPermission.posSaleReturnVoid,
                  )) ...[
                const SizedBox(height: HishabSpacing.md),
                HishabCard(
                  child: Wrap(
                    spacing: HishabSpacing.sm,
                    runSpacing: HishabSpacing.sm,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'Cashier role restricts sale voids/returns unless supervisor authorizes.',
                      ),
                      HishabSecondaryButton(
                        label: 'Test Supervisor Override',
                        icon: LucideIcons.shieldCheck,
                        compact: true,
                        onPressed: () async {
                          final approvedBy = await showSupervisorOverrideDialog(
                            context: context,
                            ref: ref,
                            currentSession: session,
                            requiredPermission:
                                HishabPermission.posSaleReturnVoid,
                            actionTitle: 'Sale Void / Return',
                          );
                          if (approvedBy != null && context.mounted) {
                            showHishabSnackBar(
                              context,
                              message:
                                  'Single action authorized by ${approvedBy.fullName} (audited).',
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
