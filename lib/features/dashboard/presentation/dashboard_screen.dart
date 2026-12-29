import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/licensing_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/state/app_session_provider.dart';
import '../domain/dashboard_mock_models.dart';
import 'dashboard_controller.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatBdt(double amount) {
    final formatted = NumberFormat('#,##0.##', 'en_US').format(amount);
    return '৳$formatted';
  }

  String _methodLabel(AppLocalizations l10n, String key) {
    return switch (key) {
      'cash' => l10n.paymentCash,
      'bkash' => l10n.paymentBkash,
      'card' => l10n.paymentCard,
      'due' => l10n.paymentDue,
      _ => key,
    };
  }

  String _categoryLabel(AppLocalizations l10n, String key) {
    return switch (key) {
      'pharmacy' => l10n.categoryPharmacy,
      'grocery' => l10n.categoryGrocery,
      'electronics' => l10n.categoryElectronics,
      'clothing' => l10n.categoryClothing,
      _ => key,
    };
  }

  Widget _syncStatusBadge(AppLocalizations l10n, MockSyncBadgeKind kind) {
    return switch (kind) {
      MockSyncBadgeKind.localOnly => HishabStatusBadge(
        label: l10n.statusLocalOnly,
        tone: HishabStatusTone.neutral,
      ),
      MockSyncBadgeKind.pendingSync => HishabStatusBadge(
        label: l10n.statusPendingSync,
        tone: HishabStatusTone.warning,
      ),
      MockSyncBadgeKind.confirmed => HishabStatusBadge(
        label: l10n.statusConfirmed,
        tone: HishabStatusTone.success,
      ),
      MockSyncBadgeKind.conflict => HishabStatusBadge(
        label: l10n.statusConflict,
        tone: HishabStatusTone.error,
      ),
    };
  }

  Future<void> _openFoundationFormCheck(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final saved = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: l10n.formModalTitle,
      subtitle: l10n.formModalSubtitle,
      bodyBuilder: (modalContext) => const _ProductFormValidationBody(),
    );
    if ((saved ?? false) && context.mounted) {
      showHishabSnackBar(context, message: l10n.validationSuccessBanner);
    }
  }

  Future<void> _openResetConfirmDialog(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showHishabConfirmDialog(
      context: context,
      title: l10n.confirmResetTitle,
      message: l10n.confirmResetMessage,
      confirmLabel: l10n.actionReset,
      cancelLabel: l10n.actionCancel,
      destructive: true,
    );
    if (confirmed && context.mounted) {
      _searchController.clear();
      ref.read(dashboardFilterProvider.notifier).setSearchQuery('');
      await ref.read(dashboardControllerProvider.notifier).reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sessionState = ref.watch(appSessionProvider);
    final session = sessionState.activeSession;
    final license = sessionState.activeLicense;
    final outboxAsync = ref.watch(pendingOutboxCountProvider);
    final filter = ref.watch(dashboardFilterProvider);
    final dashboardAsync = ref.watch(dashboardControllerProvider);
    final tier = HishabBreakpoints.tierOf(context);
    final pad = HishabBreakpoints.pagePadding(tier);
    final canViewBusinessFinancials =
        session == null ||
        session.hasPermission(HishabPermission.reportProfitMargin);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: HishabSizes.maxPageContentWidth,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(pad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (session != null) ...[
                _ActiveTenancySummaryCard(
                  session: session,
                  license: license,
                  pendingOutboxCount: outboxAsync.value ?? 0,
                ),
                const SizedBox(height: HishabSpacing.md),
              ],
              HishabDemoBanner(
                title: l10n.prototypeBannerTitle,
                subtitle: l10n.prototypeBannerSubtitle,
              ),
              const SizedBox(height: HishabSpacing.md),
              _DashboardControlToolbar(
                previewMode: filter.previewMode,
                onSelectMode: (mode) => ref
                    .read(dashboardFilterProvider.notifier)
                    .setPreviewMode(mode),
                onOpenFormCheck: () => _openFoundationFormCheck(context),
                onOpenConfirm: () => _openResetConfirmDialog(context),
              ),
              const SizedBox(height: HishabSpacing.md),
              if (filter.previewMode == DashboardPreviewMode.loading)
                HishabLoadingState(message: l10n.loadingDashboardLabel)
              else
                dashboardAsync.when(
                  loading: () =>
                      HishabLoadingState(message: l10n.loadingDashboardLabel),
                  error: (error, _) => HishabErrorState(
                    title: l10n.errorDashboardTitle,
                    message: l10n.errorDashboardMessage,
                    retryLabel: l10n.actionRetry,
                    onRetry: () =>
                        ref.read(dashboardControllerProvider.notifier).reload(),
                  ),
                  data: (data) {
                    if (filter.previewMode == DashboardPreviewMode.empty) {
                      return HishabEmptyState(
                        title: l10n.emptyDashboardTitle,
                        message: l10n.emptyDashboardMessage,
                        icon: LucideIcons.layoutDashboard,
                        actionLabel: l10n.actionRefreshMock,
                        onAction: () => ref
                            .read(dashboardControllerProvider.notifier)
                            .reload(),
                      );
                    }
                    return _DashboardDataContent(
                      data: data,
                      showBusinessFinancials: canViewBusinessFinancials,
                      searchController: _searchController,
                      searchQuery: filter.searchQuery,
                      onSearchChanged: (query) => ref
                          .read(dashboardFilterProvider.notifier)
                          .setSearchQuery(query),
                      formatBdt: _formatBdt,
                      methodLabel: (key) => _methodLabel(l10n, key),
                      categoryLabel: (key) => _categoryLabel(l10n, key),
                      syncBadgeBuilder: (kind) => _syncStatusBadge(l10n, kind),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardControlToolbar extends StatelessWidget {
  const _DashboardControlToolbar({
    required this.previewMode,
    required this.onSelectMode,
    required this.onOpenFormCheck,
    required this.onOpenConfirm,
  });

  final DashboardPreviewMode previewMode;
  final ValueChanged<DashboardPreviewMode> onSelectMode;
  final VoidCallback onOpenFormCheck;
  final VoidCallback onOpenConfirm;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;

    return HishabCard(
      padding: const EdgeInsets.all(HishabSpacing.sm),
      child: Wrap(
        spacing: HishabSpacing.sm,
        runSpacing: HishabSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${l10n.previewStateLabel}:',
                style: HishabTypography.captionMeta.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              for (final mode in DashboardPreviewMode.values)
                ChoiceChip(
                  label: Text(
                    switch (mode) {
                      DashboardPreviewMode.data => l10n.previewStateNormal,
                      DashboardPreviewMode.loading => l10n.previewStateLoading,
                      DashboardPreviewMode.empty => l10n.previewStateEmpty,
                      DashboardPreviewMode.error => l10n.previewStateError,
                    },
                    style: HishabTypography.captionMeta.copyWith(
                      color: previewMode == mode
                          ? colors.primary
                          : colors.textDark,
                      fontWeight: previewMode == mode
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  selected: previewMode == mode,
                  selectedColor: colors.primaryTint,
                  side: BorderSide(
                    color: previewMode == mode
                        ? colors.primary
                        : colors.borderSubtle,
                  ),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onSelectMode(mode),
                ),
            ],
          ),
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            children: [
              HishabSecondaryButton(
                label: l10n.actionSampleDialog,
                icon: LucideIcons.slidersHorizontal,
                compact: true,
                onPressed: onOpenConfirm,
              ),
              HishabPrimaryButton(
                label: l10n.actionQuickProductCheck,
                icon: LucideIcons.plus,
                compact: true,
                onPressed: onOpenFormCheck,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActiveTenancySummaryCard extends StatelessWidget {
  const _ActiveTenancySummaryCard({
    required this.session,
    required this.license,
    required this.pendingOutboxCount,
  });

  final AuthenticatedStaffSession session;
  final LicenseEvaluation? license;
  final int pendingOutboxCount;

  @override
  Widget build(BuildContext context) {
    final cats = session.business.categories
        .map((c) => c.displayName)
        .join(', ');
    return HishabCard(
      child: Wrap(
        spacing: HishabSpacing.md,
        runSpacing: HishabSpacing.xs,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${session.business.name} · ${session.activeStore.name} (${session.activeStore.code})',
                style: HishabTypography.sectionHeader,
              ),
              const SizedBox(height: 2),
              Text(
                'Categories: $cats · Stock policy: ${session.activeStore.offlineStockMode.code}',
                style: HishabTypography.captionMeta,
              ),
            ],
          ),
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            children: [
              HishabStatusBadge(
                label: '${session.staffUser.fullName} (${session.role.name})',
                tone: HishabStatusTone.primary,
                icon: LucideIcons.shieldCheck,
              ),
              if (license != null)
                HishabStatusBadge(
                  label: license!.claims.tier.displayName,
                  tone: license!.isOperationalWriteAllowed
                      ? HishabStatusTone.success
                      : HishabStatusTone.warning,
                ),
              HishabStatusBadge(
                label: 'Outbox: $pendingOutboxCount queued',
                tone: HishabStatusTone.neutral,
                icon: LucideIcons.database,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DashboardDataContent extends StatelessWidget {
  const _DashboardDataContent({
    required this.data,
    required this.showBusinessFinancials,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.formatBdt,
    required this.methodLabel,
    required this.categoryLabel,
    required this.syncBadgeBuilder,
  });

  final MockDashboardData data;
  final bool showBusinessFinancials;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final String Function(double) formatBdt;
  final String Function(String) methodLabel;
  final String Function(String) categoryLabel;
  final Widget Function(MockSyncBadgeKind) syncBadgeBuilder;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;

    final query = searchQuery.trim().toLowerCase();
    final filteredTx = query.isEmpty
        ? data.recentTransactions
        : data.recentTransactions.where((row) {
            return row.invoiceNo.toLowerCase().contains(query) ||
                row.customerName.toLowerCase().contains(query) ||
                row.storeName.toLowerCase().contains(query);
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!showBusinessFinancials) ...[
          HishabCard(
            borderColor: colors.primary.withValues(alpha: 0.35),
            child: Row(
              children: [
                Icon(LucideIcons.shieldCheck, size: 18, color: colors.primary),
                const SizedBox(width: HishabSpacing.sm),
                const Expanded(
                  child: Text(
                    'Business-wide sales, profit, and credit due totals are hidden for Cashier role.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ] else ...[
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = HishabBreakpoints.kpiColumnsForWidth(
                constraints.maxWidth,
              );
              const spacing = HishabSpacing.sm;
              final cardWidth =
                  (constraints.maxWidth - (spacing * (cols - 1))) / cols;

              final cards = <Widget>[
                _KpiMetricCard(
                  label: l10n.kpiTodaySales,
                  value: formatBdt(data.todaySalesBdt),
                  meta: l10n.kpiTrendToday,
                  icon: LucideIcons.wallet,
                  accentColor: colors.primary,
                  accentBg: colors.primaryTint,
                ),
                _KpiMetricCard(
                  label: l10n.kpiInvoicesCount,
                  value: '${data.invoiceCount}',
                  meta: l10n.kpiAvgTicket,
                  icon: LucideIcons.receipt,
                  accentColor: colors.success,
                  accentBg: colors.successTint,
                ),
                _KpiMetricCard(
                  label: l10n.kpiLowStockAlerts,
                  value: '${data.lowStockCount}',
                  meta: l10n.kpiNeedsReorder,
                  icon: LucideIcons.boxes,
                  accentColor: colors.warningText,
                  accentBg: colors.warningTint,
                ),
                _KpiMetricCard(
                  label: l10n.kpiCustomerDue,
                  value: formatBdt(data.pendingDueBdt),
                  meta: l10n.kpiAcrossCustomers,
                  icon: LucideIcons.users,
                  accentColor: colors.error,
                  accentBg: colors.errorTint,
                ),
              ];

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final card in cards)
                    SizedBox(width: cardWidth, child: card),
                ],
              );
            },
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final twoCol =
                showBusinessFinancials && constraints.maxWidth >= 820;
            final paymentCard = _PaymentMixCard(
              title: l10n.sectionPaymentMix,
              items: data.paymentMix,
              methodLabel: methodLabel,
              formatBdt: formatBdt,
            );
            final alertsCard = _StockAlertsCard(
              title: l10n.sectionStockAlerts,
              alerts: data.stockAlerts,
              categoryLabel: categoryLabel,
              minThresholdLabel: l10n.alertMinThreshold,
            );

            if (!showBusinessFinancials) {
              return alertsCard;
            }
            if (twoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: paymentCard),
                  const SizedBox(width: HishabSpacing.md),
                  Expanded(flex: 6, child: alertsCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                paymentCard,
                const SizedBox(height: HishabSpacing.md),
                alertsCard,
              ],
            );
          },
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          padding: const EdgeInsets.all(HishabSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 600;
                  final searchBox = SizedBox(
                    width: wide ? 280 : double.infinity,
                    child: HishabSearchField(
                      controller: searchController,
                      hintText: l10n.searchTransactionsHint,
                      onChanged: onSearchChanged,
                    ),
                  );
                  if (wide) {
                    return Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.sectionRecentSales,
                            style: HishabTypography.sectionHeader,
                          ),
                        ),
                        searchBox,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l10n.sectionRecentSales,
                        style: HishabTypography.sectionHeader,
                      ),
                      const SizedBox(height: HishabSpacing.xs),
                      searchBox,
                    ],
                  );
                },
              ),
              const SizedBox(height: HishabSpacing.sm),
              HishabDataTable<MockTransactionRow>(
                items: filteredTx,
                mobileCardTitle: (row) => '${row.invoiceNo} · ${row.timeLabel}',
                emptyTitle: l10n.emptyDashboardTitle,
                emptyMessage: l10n.emptyDashboardMessage,
                footerText: l10n.tableShowingCount(
                  filteredTx.length,
                  data.recentTransactions.length,
                ),
                columns: <HishabColumn<MockTransactionRow>>[
                  HishabColumn<MockTransactionRow>(
                    label: l10n.colInvoice,
                    flex: 3,
                    sortValue: (row) => row.invoiceNo,
                    showInMobileCard: false,
                    cellBuilder: (_, row) => Text(
                      row.invoiceNo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<MockTransactionRow>(
                    label: l10n.colCustomer,
                    flex: 3,
                    sortValue: (row) => row.customerName,
                    cellBuilder: (_, row) => Text(
                      row.customerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.bodyCompact,
                    ),
                  ),
                  HishabColumn<MockTransactionRow>(
                    label: l10n.colMethod,
                    flex: 2,
                    sortValue: (row) => row.methodKey,
                    cellBuilder: (_, row) => Text(
                      methodLabel(row.methodKey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.bodyCompact,
                    ),
                  ),
                  HishabColumn<MockTransactionRow>(
                    label: l10n.colAmount,
                    flex: 2,
                    numeric: true,
                    sortValue: (row) => row.amountBdt,
                    cellBuilder: (_, row) => Text(
                      formatBdt(row.amountBdt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<MockTransactionRow>(
                    label: l10n.colStatus,
                    flex: 2,
                    sortValue: (row) => row.syncStatus.index,
                    cellBuilder: (_, row) => syncBadgeBuilder(row.syncStatus),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KpiMetricCard extends StatelessWidget {
  const _KpiMetricCard({
    required this.label,
    required this.value,
    required this.meta,
    required this.icon,
    required this.accentColor,
    required this.accentBg,
  });

  final String label;
  final String value;
  final String meta;
  final IconData icon;
  final Color accentColor;
  final Color accentBg;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      padding: const EdgeInsets.all(HishabSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.captionMeta,
                ),
              ),
              const SizedBox(width: HishabSpacing.xs),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accentBg,
                  borderRadius: BorderRadius.circular(HishabRadius.sm),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 17, color: accentColor),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.xs),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HishabTypography.displayTotal,
          ),
          const SizedBox(height: HishabSpacing.xxs),
          Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HishabTypography.captionMeta.copyWith(
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentMixCard extends StatelessWidget {
  const _PaymentMixCard({
    required this.title,
    required this.items,
    required this.methodLabel,
    required this.formatBdt,
  });

  final String title;
  final List<MockPaymentShare> items;
  final String Function(String) methodLabel;
  final String Function(double) formatBdt;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: HishabTypography.sectionHeader),
          const SizedBox(height: HishabSpacing.md),
          for (int i = 0; i < items.length; i++) ...[
            _buildShareRow(colors, items[i]),
            if (i < items.length - 1) const SizedBox(height: HishabSpacing.sm),
          ],
        ],
      ),
    );
  }

  Widget _buildShareRow(HishabColorTokens colors, MockPaymentShare item) {
    final barColor = switch (item.channelKey) {
      'cash' => colors.primary,
      'bkash' => colors.success,
      'card' => colors.textDark,
      _ => colors.warning,
    };
    final pct = (item.ratio * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                methodLabel(item.channelKey),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HishabTypography.bodyCompact.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: HishabSpacing.xs),
            Text(
              '${formatBdt(item.amountBdt)} · $pct%',
              style: HishabTypography.numericCell,
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(HishabRadius.pill),
          child: LinearProgressIndicator(
            value: item.ratio,
            minHeight: 7,
            backgroundColor: colors.canvas,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
      ],
    );
  }
}

class _StockAlertsCard extends StatelessWidget {
  const _StockAlertsCard({
    required this.title,
    required this.alerts,
    required this.categoryLabel,
    required this.minThresholdLabel,
  });

  final String title;
  final List<MockStockAlertRow> alerts;
  final String Function(String) categoryLabel;
  final String Function(String) minThresholdLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: HishabTypography.sectionHeader),
          const SizedBox(height: HishabSpacing.sm),
          for (int i = 0; i < alerts.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: HishabSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          alerts[i].productName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: HishabTypography.bodyCompact.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${alerts[i].sku} · ${categoryLabel(alerts[i].categoryKey)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HishabTypography.captionMeta,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: HishabSpacing.xs),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      HishabStatusBadge(
                        label: alerts[i].onHandLabel,
                        tone: alerts[i].isCritical
                            ? HishabStatusTone.error
                            : HishabStatusTone.warning,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        minThresholdLabel(alerts[i].thresholdLabel),
                        style: HishabTypography.captionMeta.copyWith(
                          fontSize: 11,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (i < alerts.length - 1) const Divider(),
          ],
        ],
      ),
    );
  }
}

class _ProductFormValidationBody extends StatefulWidget {
  const _ProductFormValidationBody();

  @override
  State<_ProductFormValidationBody> createState() =>
      _ProductFormValidationBodyState();
}

class _ProductFormValidationBodyState
    extends State<_ProductFormValidationBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _skuCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  String _selectedCategory = 'pharmacy';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _skuCtrl.dispose();
    _phoneCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HishabTextField(
            label: l10n.fieldProductName,
            hintText: l10n.fieldProductNameHint,
            controller: _nameCtrl,
            prefixIcon: LucideIcons.package,
            validator: HishabValidators.compose([
              HishabValidators.requiredText(
                '${l10n.fieldProductName} is required',
              ),
              HishabValidators.minLength(3, 'Must be at least 3 characters'),
            ]),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: l10n.fieldSku,
            hintText: l10n.fieldSkuHint,
            controller: _skuCtrl,
            validator: HishabValidators.skuCode(),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: l10n.fieldPhone,
            hintText: l10n.fieldPhoneHint,
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            tabularNumbers: true,
            validator: HishabValidators.bdMobilePhone(),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabCurrencyField(
            label: l10n.fieldPrice,
            hintText: l10n.fieldPriceHint,
            controller: _priceCtrl,
            validator: HishabValidators.positiveAmount(),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<String>(
            label: l10n.fieldCategory,
            value: _selectedCategory,
            items: <DropdownMenuItem<String>>[
              DropdownMenuItem(
                value: 'pharmacy',
                child: Text(l10n.categoryPharmacy),
              ),
              DropdownMenuItem(
                value: 'grocery',
                child: Text(l10n.categoryGrocery),
              ),
              DropdownMenuItem(
                value: 'electronics',
                child: Text(l10n.categoryElectronics),
              ),
              DropdownMenuItem(
                value: 'clothing',
                child: Text(l10n.categoryClothing),
              ),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() => _selectedCategory = value);
              }
            },
          ),
          const SizedBox(height: HishabSpacing.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: l10n.actionCancel,
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: l10n.actionSave,
                icon: LucideIcons.check,
                onPressed: () {
                  if (_formKey.currentState?.validate() ?? false) {
                    Navigator.of(context).pop(true);
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
