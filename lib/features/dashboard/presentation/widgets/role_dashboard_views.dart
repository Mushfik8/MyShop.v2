import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/router/app_routes.dart';
import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/finance_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/reporting_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/responsive/hishab_breakpoints.dart';

class RoleDashboardContent extends StatelessWidget {
  const RoleDashboardContent({
    super.key,
    required this.session,
    required this.snapshot,
    required this.currencySymbol,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
  });

  final AuthenticatedStaffSession session;
  final DashboardSnapshot snapshot;
  final String currencySymbol;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;

  @override
  Widget build(BuildContext context) {
    return switch (snapshot.workspaceRole) {
      DashboardWorkspaceRole.owner => _OwnerAndManagerDashboardBody(
        session: session,
        snapshot: snapshot,
        isOwnerView: true,
        currencySymbol: currencySymbol,
        searchController: searchController,
        searchQuery: searchQuery,
        onSearchChanged: onSearchChanged,
      ),
      DashboardWorkspaceRole.manager => _OwnerAndManagerDashboardBody(
        session: session,
        snapshot: snapshot,
        isOwnerView: false,
        currencySymbol: currencySymbol,
        searchController: searchController,
        searchQuery: searchQuery,
        onSearchChanged: onSearchChanged,
      ),
      DashboardWorkspaceRole.cashier => _CashierInterfaceBody(
        session: session,
        snapshot: snapshot,
        currencySymbol: currencySymbol,
        searchController: searchController,
        searchQuery: searchQuery,
        onSearchChanged: onSearchChanged,
      ),
    };
  }
}

class _OwnerAndManagerDashboardBody extends StatelessWidget {
  const _OwnerAndManagerDashboardBody({
    required this.session,
    required this.snapshot,
    required this.isOwnerView,
    required this.currencySymbol,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
  });

  final AuthenticatedStaffSession session;
  final DashboardSnapshot snapshot;
  final bool isOwnerView;
  final String currencySymbol;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;

  String _fmt(int paisa) =>
      DecimalMoneyMath.formatPaisa(paisa, symbol: currencySymbol);

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final hasCostProfit =
        snapshot.grossProfitPaisa != null && snapshot.netProfitPaisa != null;
    final q = searchQuery.trim().toLowerCase();
    final filteredSales = q.isEmpty
        ? snapshot.recentSales
        : snapshot.recentSales
              .where(
                (r) =>
                    r.invoiceNumber.toLowerCase().contains(q) ||
                    r.customerName.toLowerCase().contains(q) ||
                    r.storeName.toLowerCase().contains(q) ||
                    r.cashierName.toLowerCase().contains(q),
              )
              .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          borderColor: colors.primary.withValues(alpha: 0.35),
          child: Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isOwnerView ? LucideIcons.crown : LucideIcons.briefcase,
                    size: 18,
                    color: colors.primary,
                  ),
                  const SizedBox(width: HishabSpacing.xs),
                  Flexible(
                    child: Text(
                      isOwnerView
                          ? (snapshot.isConsolidatedAllStores
                                ? 'Owner Dashboard · Consolidated Business (${snapshot.storeBreakdown.length} Stores)'
                                : 'Owner Dashboard · ${snapshot.activeStoreName}')
                          : 'Manager Dashboard · ${snapshot.activeStoreName}',
                      style: HishabTypography.sectionHeader,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                children: [
                  HishabStatusBadge(
                    label: '${snapshot.openShiftsCount} Open Shift(s)',
                    tone: snapshot.openShiftsCount > 0
                        ? HishabStatusTone.success
                        : HishabStatusTone.neutral,
                  ),
                  if (snapshot.unresolvedConflictsCount > 0)
                    HishabStatusBadge(
                      label: '${snapshot.unresolvedConflictsCount} Conflict(s)',
                      tone: HishabStatusTone.error,
                    ),
                  HishabSecondaryButton(
                    label: 'Full Reports',
                    icon: LucideIcons.chartColumn,
                    compact: true,
                    onPressed: () => GoRouter.of(context).go(AppRoutes.reports),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = HishabBreakpoints.kpiColumnsForWidth(
              constraints.maxWidth,
            );
            const spacing = HishabSpacing.sm;
            final cardWidth =
                (constraints.maxWidth - (spacing * (cols - 1))) / cols;
            final cards = <Widget>[
              _MetricTile(
                label: isOwnerView && snapshot.isConsolidatedAllStores
                    ? 'Consolidated Net Revenue'
                    : 'Net Sales (Ex-Tax)',
                value: _fmt(snapshot.netRevenueExTaxPaisa),
                meta:
                    '${snapshot.salesCount} invoices · Avg ${_fmt(snapshot.averageTicketPaisa)}',
                icon: LucideIcons.wallet,
                accentColor: colors.primary,
                accentBg: colors.primaryTint,
              ),
              if (hasCostProfit) ...[
                _MetricTile(
                  label: 'Gross Profit',
                  value: _fmt(snapshot.grossProfitPaisa!),
                  meta: 'Historical COGS ${_fmt(snapshot.netCogsPaisa ?? 0)}',
                  icon: LucideIcons.trendingUp,
                  accentColor: snapshot.grossProfitPaisa! >= 0
                      ? colors.success
                      : colors.error,
                  accentBg: colors.successTint,
                ),
                _MetricTile(
                  label: 'Net Profit',
                  value: _fmt(snapshot.netProfitPaisa!),
                  meta:
                      'Expenses ${_fmt(snapshot.operatingExpensesPaisa ?? 0)}',
                  icon: LucideIcons.landmark,
                  accentColor: snapshot.netProfitPaisa! >= 0
                      ? colors.success
                      : colors.error,
                  accentBg: colors.primaryTint,
                ),
              ],
              _MetricTile(
                label: 'Stock & Expiry Alerts',
                value: '${snapshot.lowStockCount + snapshot.expiryAlertCount}',
                meta:
                    '${snapshot.lowStockCount} low-stock · ${snapshot.expiryAlertCount} expiry',
                icon: LucideIcons.boxes,
                accentColor: colors.warningText,
                accentBg: colors.warningTint,
              ),
              if (isOwnerView && hasCostProfit)
                _MetricTile(
                  label: 'Receivable / Payable',
                  value: _fmt(snapshot.customerReceivablePaisa ?? 0),
                  meta:
                      'Payable ${_fmt(snapshot.supplierPayablePaisa ?? 0)} · Stock Val ${_fmt(snapshot.inventoryCostValuationPaisa ?? 0)}',
                  icon: LucideIcons.users,
                  accentColor: colors.error,
                  accentBg: colors.errorTint,
                ),
            ];
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final c in cards) SizedBox(width: cardWidth, child: c),
              ],
            );
          },
        ),
        const SizedBox(height: HishabSpacing.md),
        if (snapshot.storeBreakdown.length > 1 ||
            (isOwnerView && snapshot.storeBreakdown.isNotEmpty)) ...[
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isOwnerView
                      ? 'Store-Level Performance Comparison'
                      : 'Assigned Store Performance',
                  style: HishabTypography.sectionHeader,
                ),
                const SizedBox(height: HishabSpacing.sm),
                HishabDataTable<StorePerformanceRow>(
                  items: snapshot.storeBreakdown,
                  mobileCardTitle: (s) => '${s.storeName} (${s.storeCode})',
                  emptyTitle: 'No stores',
                  emptyMessage:
                      'Create stores in Settings to track branch performance.',
                  columns: [
                    HishabColumn<StorePerformanceRow>(
                      label: 'Store',
                      flex: 3,
                      cellBuilder: (_, s) => Text(
                        '${s.storeName} (${s.storeCode})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HishabTypography.bodyCompact.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    HishabColumn<StorePerformanceRow>(
                      label: 'Invoices',
                      flex: 1,
                      numeric: true,
                      cellBuilder: (_, s) => Text(
                        '${s.salesCount}',
                        style: HishabTypography.numericCell,
                      ),
                    ),
                    HishabColumn<StorePerformanceRow>(
                      label: 'Net Sales',
                      flex: 2,
                      numeric: true,
                      cellBuilder: (_, s) => Text(
                        _fmt(s.netRevenueExTaxPaisa),
                        style: HishabTypography.numericCell,
                      ),
                    ),
                    if (hasCostProfit)
                      HishabColumn<StorePerformanceRow>(
                        label: 'Net Profit',
                        flex: 2,
                        numeric: true,
                        cellBuilder: (_, s) => Text(
                          _fmt(s.netProfitPaisa ?? 0),
                          style: HishabTypography.numericCell.copyWith(
                            color: (s.netProfitPaisa ?? 0) >= 0
                                ? colors.success
                                : colors.error,
                          ),
                        ),
                      ),
                    HishabColumn<StorePerformanceRow>(
                      label: 'Low Stock',
                      flex: 1,
                      numeric: true,
                      cellBuilder: (_, s) => Text(
                        '${s.lowStockCount}',
                        style: HishabTypography.numericCell,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final twoCol = constraints.maxWidth >= 820;
            final payCard = _PaymentBreakdownCard(
              title: 'Payment Channels',
              items: snapshot.paymentMix,
              formatPaisa: _fmt,
            );
            final perfCard = _ProductVelocityPreviewCard(
              bestMovers: snapshot.bestMovers,
              slowMovers: snapshot.slowMovers,
              formatPaisa: _fmt,
            );
            if (twoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: payCard),
                  const SizedBox(width: HishabSpacing.md),
                  Expanded(flex: 6, child: perfCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                payCard,
                const SizedBox(height: HishabSpacing.md),
                perfCard,
              ],
            );
          },
        ),
        const SizedBox(height: HishabSpacing.md),
        if (snapshot.lowStockAlerts.isNotEmpty ||
            snapshot.expiryAlerts.isNotEmpty) ...[
          _OperationalStockAlertsCard(
            lowStock: snapshot.lowStockAlerts,
            expiry: snapshot.expiryAlerts,
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        _RecentSalesCard(
          title: 'Recent Sales',
          rows: filteredSales,
          totalCount: snapshot.recentSales.length,
          searchController: searchController,
          onSearchChanged: onSearchChanged,
          formatPaisa: _fmt,
        ),
        if (snapshot.recentActivity.isNotEmpty) ...[
          const SizedBox(height: HishabSpacing.md),
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: HishabSpacing.sm,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Recent Staff Activity',
                      style: HishabTypography.sectionHeader,
                    ),
                    HishabSecondaryButton(
                      label: 'Activity Logs',
                      compact: true,
                      onPressed: () =>
                          GoRouter.of(context)
                              .go('${AppRoutes.reports}?tab=activity'),
                    ),
                  ],
                ),
                const SizedBox(height: HishabSpacing.xs),
                for (final a in snapshot.recentActivity.take(6))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Text(
                            '${a.actorName} (${a.actorRoleName}) · ${a.actionCode}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: HishabTypography.bodyCompact,
                          ),
                        ),
                        const SizedBox(width: HishabSpacing.xs),
                        Flexible(
                          flex: 2,
                          child: Text(
                            a.storeName ?? 'Global',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: HishabTypography.captionMeta,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CashierInterfaceBody extends StatelessWidget {
  const _CashierInterfaceBody({
    required this.session,
    required this.snapshot,
    required this.currencySymbol,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
  });

  final AuthenticatedStaffSession session;
  final DashboardSnapshot snapshot;
  final String currencySymbol;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;

  String _fmt(int paisa) =>
      DecimalMoneyMath.formatPaisa(paisa, symbol: currencySymbol);

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final shift = snapshot.activeOwnShift;
    final q = searchQuery.trim().toLowerCase();
    final filteredSales = q.isEmpty
        ? snapshot.recentSales
        : snapshot.recentSales
              .where(
                (r) =>
                    r.invoiceNumber.toLowerCase().contains(q) ||
                    r.customerName.toLowerCase().contains(q),
              )
              .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        HishabCard(
          child: Wrap(
            spacing: HishabSpacing.md,
            runSpacing: HishabSpacing.sm,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cashier Counter Interface · ${session.activeStore.name}',
                    style: HishabTypography.sectionHeader,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shift == null
                        ? 'No active cash shift open on this terminal.'
                        : 'Shift Open · Expected Drawer Cash ${_fmt(shift.expectedCashPaisa)}',
                    style: HishabTypography.captionMeta.copyWith(
                      color: shift == null
                          ? colors.warningText
                          : colors.success,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                children: [
                  HishabPrimaryButton(
                    label: 'Open POS Checkout',
                    icon: LucideIcons.scanBarcode,
                    compact: true,
                    onPressed: () => GoRouter.of(context).go(AppRoutes.pos),
                  ),
                  HishabSecondaryButton(
                    label: 'My Shift',
                    icon: LucideIcons.calculator,
                    compact: true,
                    onPressed: () => GoRouter.of(context).go(AppRoutes.reports),
                  ),
                  HishabSecondaryButton(
                    label: 'Customer Due',
                    icon: LucideIcons.users,
                    compact: true,
                    onPressed: () => GoRouter.of(context).go(AppRoutes.parties),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = HishabBreakpoints.kpiColumnsForWidth(
              constraints.maxWidth,
            );
            const spacing = HishabSpacing.sm;
            final cardWidth =
                (constraints.maxWidth - (spacing * (cols - 1))) / cols;
            final cards = <Widget>[
              _MetricTile(
                label: 'My Counter Receipts',
                value: '${snapshot.salesCount}',
                meta: 'Own terminal invoices',
                icon: LucideIcons.receipt,
                accentColor: colors.primary,
                accentBg: colors.primaryTint,
              ),
              _MetricTile(
                label: 'My Counter Total',
                value: _fmt(snapshot.totalBilledInclTaxPaisa),
                meta: 'Avg Ticket ${_fmt(snapshot.averageTicketPaisa)}',
                icon: LucideIcons.wallet,
                accentColor: colors.success,
                accentBg: colors.successTint,
              ),
              _MetricTile(
                label: 'Stock Notices',
                value: '${snapshot.lowStockCount + snapshot.expiryAlertCount}',
                meta: 'Quantities & expiry only',
                icon: LucideIcons.boxes,
                accentColor: colors.warningText,
                accentBg: colors.warningTint,
              ),
            ];
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final c in cards) SizedBox(width: cardWidth, child: c),
              ],
            );
          },
        ),
        const SizedBox(height: HishabSpacing.md),
        if (snapshot.lowStockAlerts.isNotEmpty ||
            snapshot.expiryAlerts.isNotEmpty) ...[
          _OperationalStockAlertsCard(
            lowStock: snapshot.lowStockAlerts,
            expiry: snapshot.expiryAlerts,
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        _RecentSalesCard(
          title: 'My Recent Counter Receipts',
          rows: filteredSales,
          totalCount: snapshot.recentSales.length,
          searchController: searchController,
          onSearchChanged: onSearchChanged,
          formatPaisa: _fmt,
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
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
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: accentBg,
                  borderRadius: BorderRadius.circular(HishabRadius.sm),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 16, color: accentColor),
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
          const SizedBox(height: 2),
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

class _PaymentBreakdownCard extends StatelessWidget {
  const _PaymentBreakdownCard({
    required this.title,
    required this.items,
    required this.formatPaisa,
  });

  final String title;
  final List<PaymentMethodSummary> items;
  final String Function(int) formatPaisa;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final total = items.fold<int>(
      0,
      (sum, e) => sum + (e.inflowPaisa > 0 ? e.inflowPaisa : 0),
    );

    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: HishabTypography.sectionHeader),
          const SizedBox(height: HishabSpacing.sm),
          if (items.isEmpty)
            Text(
              'No payments recorded in selected period.',
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            )
          else
            for (var i = 0; i < items.length; i++) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      items[i].method.displayName,
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Text(
                    '${formatPaisa(items[i].inflowPaisa)} (${total > 0 ? ((items[i].inflowPaisa * 100) / total).round() : 0}%)',
                    style: HishabTypography.numericCell,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(HishabRadius.pill),
                child: LinearProgressIndicator(
                  value: total > 0
                      ? (items[i].inflowPaisa / total).clamp(0.0, 1.0)
                      : 0.0,
                  minHeight: 6,
                  backgroundColor: colors.canvas,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
                ),
              ),
              if (i < items.length - 1)
                const SizedBox(height: HishabSpacing.xs),
            ],
        ],
      ),
    );
  }
}

class _ProductVelocityPreviewCard extends StatelessWidget {
  const _ProductVelocityPreviewCard({
    required this.bestMovers,
    required this.slowMovers,
    required this.formatPaisa,
  });

  final List<ProductPerformanceRow> bestMovers;
  final List<ProductPerformanceRow> slowMovers;
  final String Function(int) formatPaisa;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: HishabSpacing.sm,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'Best & Slow-Moving Products',
                style: HishabTypography.sectionHeader,
              ),
              HishabSecondaryButton(
                label: 'Analyze',
                compact: true,
                onPressed: () =>
                    GoRouter.of(context)
                        .go('${AppRoutes.reports}?tab=products'),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.sm),
          if (bestMovers.isEmpty && slowMovers.isEmpty)
            Text(
              'Add products and record sales to rank product velocity.',
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            )
          else ...[
            if (bestMovers.isNotEmpty) ...[
              Text('Top Movers', style: HishabTypography.bodyStrong),
              for (final p in bestMovers.take(3))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HishabTypography.bodyCompact,
                        ),
                      ),
                      Text(
                        '${UnitConversionCalculator.formatScaledQty(p.netUnitsSoldScaled)} ${p.unitSymbol} · ${formatPaisa(p.netRevenueExTaxPaisa)}',
                        style: HishabTypography.numericCell,
                      ),
                    ],
                  ),
                ),
            ],
            if (slowMovers.isNotEmpty) ...[
              const SizedBox(height: HishabSpacing.xs),
              Text(
                'Slow Moving / Stagnant',
                style: HishabTypography.bodyStrong,
              ),
              for (final p in slowMovers.take(3))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HishabTypography.bodyCompact,
                        ),
                      ),
                      Text(
                        'Sold ${UnitConversionCalculator.formatScaledQty(p.netUnitsSoldScaled)} · Stock ${UnitConversionCalculator.formatScaledQty(p.currentOnHandScaled)}',
                        style: HishabTypography.captionMeta.copyWith(
                          color: colors.warningText,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _OperationalStockAlertsCard extends StatelessWidget {
  const _OperationalStockAlertsCard({
    required this.lowStock,
    required this.expiry,
  });

  final List<LowStockAlertItem> lowStock;
  final List<ExpiryAlertItem> expiry;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Low-Stock & Expiry Alerts (${lowStock.length + expiry.length})',
            style: HishabTypography.sectionHeader,
          ),
          const SizedBox(height: HishabSpacing.xs),
          for (final a in lowStock.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${a.productName} (${a.storeName})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.bodyCompact,
                    ),
                  ),
                  HishabStatusBadge(
                    label:
                        '${UnitConversionCalculator.formatScaledQty(a.onHandQtyScaled)} ${a.unitSymbol} (Min ${UnitConversionCalculator.formatScaledQty(a.minStockThresholdScaled)})',
                    tone: HishabStatusTone.warning,
                  ),
                ],
              ),
            ),
          for (final e in expiry.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${e.productName} · Batch ${e.batchNumber}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.bodyCompact,
                    ),
                  ),
                  HishabStatusBadge(
                    label: e.isExpired
                        ? 'EXPIRED (${e.daysRemaining}d)'
                        : 'Expires in ${e.daysRemaining}d',
                    tone: e.isExpired
                        ? HishabStatusTone.error
                        : HishabStatusTone.warning,
                  ),
                ],
              ),
            ),
          if (lowStock.isEmpty && expiry.isEmpty)
            Text(
              'All stock thresholds & batches are healthy.',
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            ),
        ],
      ),
    );
  }
}

class _RecentSalesCard extends StatelessWidget {
  const _RecentSalesCard({
    required this.title,
    required this.rows,
    required this.totalCount,
    required this.searchController,
    required this.onSearchChanged,
    required this.formatPaisa,
  });

  final String title;
  final List<SalesReportRow> rows;
  final int totalCount;
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final String Function(int) formatPaisa;

  @override
  Widget build(BuildContext context) {
    return HishabCard(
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
                  hintText: 'Search invoice, customer, store...',
                  onChanged: onSearchChanged,
                ),
              );
              if (wide) {
                return Row(
                  children: [
                    Expanded(
                      child: Text(title, style: HishabTypography.sectionHeader),
                    ),
                    searchBox,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: HishabTypography.sectionHeader),
                  const SizedBox(height: HishabSpacing.xs),
                  searchBox,
                ],
              );
            },
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDataTable<SalesReportRow>(
            items: rows,
            mobileCardTitle: (r) =>
                '${r.invoiceNumber} · ${DateFormat('MM-dd HH:mm').format(DateTime.fromMillisecondsSinceEpoch(r.soldAtMs))}',
            emptyTitle: 'No sales recorded yet',
            emptyMessage: 'Completed POS sales appear here immediately.',
            footerText: 'Showing ${rows.length} of $totalCount receipts',
            columns: [
              HishabColumn<SalesReportRow>(
                label: 'Invoice',
                flex: 3,
                sortValue: (r) => r.invoiceNumber,
                showInMobileCard: false,
                cellBuilder: (_, r) => Text(
                  r.invoiceNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Customer',
                flex: 3,
                sortValue: (r) => r.customerName,
                cellBuilder: (_, r) => Text(
                  r.customerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.bodyCompact,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Store',
                flex: 2,
                cellBuilder: (_, r) => Text(
                  r.storeName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.captionMeta,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Amount',
                flex: 2,
                numeric: true,
                sortValue: (r) => r.totalBilledPaisa,
                cellBuilder: (_, r) => Text(
                  formatPaisa(r.totalBilledPaisa),
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Sync Status',
                flex: 2,
                cellBuilder: (_, r) => HishabStatusBadge(
                  label: r.syncState.displayName,
                  tone: r.syncState == SaleSyncState.confirmedCloud
                      ? HishabStatusTone.success
                      : (r.syncState == SaleSyncState.rejected
                            ? HishabStatusTone.error
                            : (r.syncState == SaleSyncState.pendingSync
                                  ? HishabStatusTone.warning
                                  : HishabStatusTone.neutral)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
