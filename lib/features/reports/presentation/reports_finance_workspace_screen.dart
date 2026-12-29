import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/finance_models.dart';
import '../../../core/domain/pos_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/reporting_models.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../data/local/repositories/reporting_analytics_repository.dart';
import '../../inventory/presentation/widgets/stock_adjustment_sheet_body.dart';
import '../../inventory/presentation/widgets/stock_transfer_sheet_body.dart';
import '../../pos/presentation/widgets/shift_dialogs.dart';
import 'widgets/advanced_reports_views.dart';
import 'widgets/stock_audit_dialog.dart';

enum _ReportsFinanceTab {
  pnl('Profit & Loss', LucideIcons.trendingUp),
  consolidated('Consolidated Business', LucideIcons.building2),
  sales('Sales Report', LucideIcons.receipt),
  purchases('Purchase Report', LucideIcons.packagePlus),
  products('Product Performance', LucideIcons.barChart3),
  expenses('Expense Report', LucideIcons.walletCards),
  reconciliation('Payment Reconciliation', LucideIcons.arrowLeftRight),
  cashShifts('Cash Reconciliation & Shifts', LucideIcons.calculator),
  lowStockExpiry('Low-Stock & Expiry', LucideIcons.triangleAlert),
  discrepancies('Stock Discrepancies', LucideIcons.scale),
  stockAudits('Stock Audits', LucideIcons.clipboardCheck),
  transfersDamage('Transfers & Damage', LucideIcons.truck),
  activity('Staff Activity Logs', LucideIcons.history);

  const _ReportsFinanceTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _DateRangePreset {
  allTime('All Time'),
  today('Today'),
  last7Days('Last 7 Days'),
  thisMonth('This Month');

  const _DateRangePreset(this.label);
  final String label;
}

class ReportsFinanceWorkspaceScreen extends ConsumerStatefulWidget {
  const ReportsFinanceWorkspaceScreen({super.key, this.initialTabKey});

  final String? initialTabKey;

  @override
  ConsumerState<ReportsFinanceWorkspaceScreen> createState() =>
      _ReportsFinanceWorkspaceScreenState();
}

class _ReportsFinanceWorkspaceScreenState
    extends ConsumerState<ReportsFinanceWorkspaceScreen> {
  _ReportsFinanceTab _activeTab = _ReportsFinanceTab.pnl;
  _DateRangePreset _datePreset = _DateRangePreset.allTime;
  String? _storeFilterId;
  int _expiryWindowDays = 30;
  String? _activityStaffId;
  String _activityQuery = '';
  bool _loading = false;
  String? _error;

  String? _loadedBusinessId;
  String? _loadedStoreId;

  ProfitAndLossReport? _pnl;
  ConsolidatedBusinessReport? _consolidated;
  SalesReportSummary? _salesReport;
  PurchaseReportSummary? _purchaseReport;
  ProductPerformanceReport? _productPerf;
  ExpenseReportSummary? _expenseReport;
  PaymentReconciliationReport? _paymentReconciliation;
  LowStockExpiryReport? _lowStockExpiry;
  StockDiscrepancyReport? _discrepancies;
  List<StaffActivityLogEntry> _activityLogs = const [];
  List<StaffUserEntity> _staffUsers = const [];

  List<CashShiftEntity> _shifts = const [];
  String? _selectedShiftId;
  CashShiftReconciliationSummary? _selectedShiftSummary;
  List<StockAuditRecord> _audits = const [];
  List<ProductAggregate> _products = const [];
  List<MeasureUnitEntity> _units = const [];
  List<StockMovementEntity> _movements = const [];

  @override
  void initState() {
    super.initState();
    _activeTab = _tabFromKey(widget.initialTabKey) ?? _ReportsFinanceTab.pnl;
  }

  @override
  void didUpdateWidget(covariant ReportsFinanceWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabKey != widget.initialTabKey) {
      final target = _tabFromKey(widget.initialTabKey);
      if (target != null) {
        _activeTab = target;
      }
    }
  }

  _ReportsFinanceTab? _tabFromKey(String? key) {
    return switch (key?.toLowerCase()) {
      'pnl' => _ReportsFinanceTab.pnl,
      'consolidated' => _ReportsFinanceTab.consolidated,
      'sales' => _ReportsFinanceTab.sales,
      'purchases' => _ReportsFinanceTab.purchases,
      'products' => _ReportsFinanceTab.products,
      'expenses' => _ReportsFinanceTab.expenses,
      'reconciliation' => _ReportsFinanceTab.reconciliation,
      'cashshifts' => _ReportsFinanceTab.cashShifts,
      'lowstock' || 'lowstockexpiry' => _ReportsFinanceTab.lowStockExpiry,
      'discrepancies' => _ReportsFinanceTab.discrepancies,
      'stockaudits' => _ReportsFinanceTab.stockAudits,
      'transfers' => _ReportsFinanceTab.transfersDamage,
      'activity' => _ReportsFinanceTab.activity,
      _ => null,
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ref.read(appSessionProvider).activeSession;
    if (session != null &&
        (_loadedBusinessId != session.business.id ||
            _loadedStoreId != session.activeStore.id)) {
      _loadedBusinessId = session.business.id;
      _loadedStoreId = session.activeStore.id;
      _storeFilterId ??= session.activeStore.id;
      Future<void>.microtask(_loadAll);
    }
  }

  List<_ReportsFinanceTab> _permittedTabs(AuthenticatedStaffSession s) {
    final canCostProfit =
        s.hasPermission(HishabPermission.reportProfitMargin) &&
        s.hasPermission(HishabPermission.catalogViewCost);
    final wideScope = ReportingAnalyticsRepository.hasBusinessWideStoreScope(s);

    return <_ReportsFinanceTab>[
      if (canCostProfit) _ReportsFinanceTab.pnl,
      if (canCostProfit && wideScope) _ReportsFinanceTab.consolidated,
      if (s.hasPermission(HishabPermission.reportSalesOperational))
        _ReportsFinanceTab.sales,
      if (s.hasPermission(HishabPermission.purchaseViewCreate) &&
          s.hasPermission(HishabPermission.catalogViewCost))
        _ReportsFinanceTab.purchases,
      if (s.hasPermission(HishabPermission.reportSalesOperational))
        _ReportsFinanceTab.products,
      if (s.hasPermission(HishabPermission.expenseManage) ||
          s.hasPermission(HishabPermission.reportProfitMargin))
        _ReportsFinanceTab.expenses,
      if (s.hasPermission(HishabPermission.reportSalesOperational) ||
          s.hasPermission(HishabPermission.reportProfitMargin) ||
          s.hasPermission(HishabPermission.reportShiftOwn))
        _ReportsFinanceTab.reconciliation,
      if (s.hasPermission(HishabPermission.reportShiftOwn) ||
          s.hasPermission(HishabPermission.posShiftManage))
        _ReportsFinanceTab.cashShifts,
      if (s.hasPermission(HishabPermission.inventoryViewStock))
        _ReportsFinanceTab.lowStockExpiry,
      if (s.hasPermission(HishabPermission.inventoryAdjust) ||
          s.hasPermission(HishabPermission.reportSalesOperational))
        _ReportsFinanceTab.discrepancies,
      if (s.hasPermission(HishabPermission.inventoryAdjust) ||
          s.hasPermission(HishabPermission.inventoryViewStock))
        _ReportsFinanceTab.stockAudits,
      if (s.hasPermission(HishabPermission.inventoryTransfer) ||
          s.hasPermission(HishabPermission.inventoryAdjust))
        _ReportsFinanceTab.transfersDamage,
      if (s.hasPermission(HishabPermission.auditView))
        _ReportsFinanceTab.activity,
    ];
  }

  (int? fromMs, int? toMs) _resolvePeriodRange() {
    final nowLocal = DateTime.now();
    return switch (_datePreset) {
      _DateRangePreset.allTime => (null, null),
      _DateRangePreset.today => (
        DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day,
        ).toUtc().millisecondsSinceEpoch,
        nowLocal.toUtc().millisecondsSinceEpoch,
      ),
      _DateRangePreset.last7Days => (
        nowLocal
            .subtract(const Duration(days: 7))
            .toUtc()
            .millisecondsSinceEpoch,
        nowLocal.toUtc().millisecondsSinceEpoch,
      ),
      _DateRangePreset.thisMonth => (
        DateTime(
          nowLocal.year,
          nowLocal.month,
          1,
        ).toUtc().millisecondsSinceEpoch,
        nowLocal.toUtc().millisecondsSinceEpoch,
      ),
    };
  }

  Future<void> _loadAll() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final finRepo = await ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final posRepo = await ref.read(posRepositoryProvider.future);
      final catRepo = await ref.read(catalogInventoryRepositoryProvider.future);
      final rptRepo = await ref.read(
        reportingAnalyticsRepositoryProvider.future,
      );
      final authRepo = await resolveWidgetProviderFuture(
        ref,
        tenancyAuthRepositoryProvider,
      );

      final (fromMs, toMs) = _resolvePeriodRange();
      final canCostProfit =
          session.hasPermission(HishabPermission.reportProfitMargin) &&
          session.hasPermission(HishabPermission.catalogViewCost);
      final wideScope = ReportingAnalyticsRepository.hasBusinessWideStoreScope(
        session,
      );
      final scopedStore = wideScope
          ? _storeFilterId
          : (_storeFilterId ?? session.activeStore.id);

      final pnl = canCostProfit
          ? await finRepo.generateProfitAndLossReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final consolidated = (canCostProfit && wideScope)
          ? await rptRepo.getConsolidatedBusinessReport(
              session: session,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final canOpsSales = session.hasPermission(
        HishabPermission.reportSalesOperational,
      );
      final salesRpt = canOpsSales
          ? await rptRepo.getSalesReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final purchaseRpt =
          (session.hasPermission(HishabPermission.purchaseViewCreate) &&
              session.hasPermission(HishabPermission.catalogViewCost))
          ? await rptRepo.getPurchaseReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final prodPerfRpt = canOpsSales
          ? await rptRepo.getProductPerformanceReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final expenseRpt =
          (session.hasPermission(HishabPermission.expenseManage) ||
              session.hasPermission(HishabPermission.reportProfitMargin))
          ? await rptRepo.getExpenseReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final canRec =
          canOpsSales ||
          session.hasPermission(HishabPermission.reportProfitMargin) ||
          session.hasPermission(HishabPermission.reportShiftOwn);
      final paymentRecRpt = canRec
          ? await rptRepo.getPaymentReconciliationReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final lowExpRpt =
          session.hasPermission(HishabPermission.inventoryViewStock)
          ? await rptRepo.getLowStockExpiryReport(
              session: session,
              storeId: scopedStore,
              withinDays: _expiryWindowDays,
            )
          : null;

      final discRpt =
          (session.hasPermission(HishabPermission.inventoryAdjust) ||
              canOpsSales)
          ? await rptRepo.getStockDiscrepancyReport(
              session: session,
              storeId: scopedStore,
              fromMs: fromMs,
              toMs: toMs,
            )
          : null;

      final actLogs = session.hasPermission(HishabPermission.auditView)
          ? await rptRepo.listStaffActivityLogs(
              session: session,
              storeId: scopedStore,
              staffUserId: _activityStaffId,
              actionFilter: _activityQuery,
              fromMs: fromMs,
              toMs: toMs,
            )
          : const <StaffActivityLogEntry>[];

      final staffList = session.hasPermission(HishabPermission.staffView)
          ? await authRepo.listStaffUsers(session)
          : const <StaffUserEntity>[];

      final canShifts =
          session.hasPermission(HishabPermission.reportShiftOwn) ||
          session.hasPermission(HishabPermission.posShiftManage);
      final shifts = canShifts
          ? await posRepo.listCashShifts(
              session: session,
              storeId: scopedStore ?? session.activeStore.id,
            )
          : const <CashShiftEntity>[];

      String? shiftIdToShow = _selectedShiftId;
      if (shiftIdToShow == null || !shifts.any((s) => s.id == shiftIdToShow)) {
        shiftIdToShow = shifts.firstOrNull?.id;
      }
      CashShiftReconciliationSummary? shiftSummary;
      if (shiftIdToShow != null) {
        shiftSummary = await finRepo.getShiftReconciliation(
          session: session,
          shiftId: shiftIdToShow,
        );
      }

      final canViewStock =
          session.hasPermission(HishabPermission.inventoryViewStock) ||
          session.hasPermission(HishabPermission.inventoryAdjust);
      final audits = canViewStock
          ? await finRepo.listStockAudits(
              session: session,
              storeId: scopedStore,
            )
          : const <StockAuditRecord>[];

      final prods = session.hasPermission(HishabPermission.catalogViewSell)
          ? await catRepo.listProducts(session: session, activeOnly: true)
          : const <ProductAggregate>[];
      final units = session.hasPermission(HishabPermission.catalogViewSell)
          ? await catRepo.listUnits(session)
          : const <MeasureUnitEntity>[];
      final moves = session.hasPermission(HishabPermission.inventoryViewStock)
          ? await catRepo.listStockMovements(
              session: session,
              storeId: scopedStore,
              limit: 80,
            )
          : const <StockMovementEntity>[];

      if (!mounted) return;
      setState(() {
        _pnl = pnl;
        _consolidated = consolidated;
        _salesReport = salesRpt;
        _purchaseReport = purchaseRpt;
        _productPerf = prodPerfRpt;
        _expenseReport = expenseRpt;
        _paymentReconciliation = paymentRecRpt;
        _lowStockExpiry = lowExpRpt;
        _discrepancies = discRpt;
        _activityLogs = actLogs;
        _staffUsers = staffList;
        _shifts = shifts;
        _selectedShiftId = shiftIdToShow;
        _selectedShiftSummary = shiftSummary;
        _audits = audits;
        _products = prods;
        _units = units;
        _movements = moves;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _selectShift(
    AuthenticatedStaffSession session,
    String shiftId,
  ) async {
    try {
      final finRepo = await ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final summary = await finRepo.getShiftReconciliation(
        session: session,
        shiftId: shiftId,
      );
      if (!mounted) return;
      setState(() {
        _selectedShiftId = shiftId;
        _selectedShiftSummary = summary;
      });
    } on Object catch (e) {
      if (mounted) showHishabSnackBar(context, message: '$e', isError: true);
    }
  }

  Future<void> _openDamageWriteOffFlow(
    AuthenticatedStaffSession session,
  ) async {
    if (_products.isEmpty) return;
    ProductAggregate? chosen = _products.first;
    if (_products.length > 1) {
      chosen = await showHishabAdaptiveSheetOrDialog<ProductAggregate>(
        context: context,
        title: 'Select Product for Damage / Loss Write-Off',
        subtitle: 'Choose item to inspect stock and record write-off.',
        desktopMaxWidth: 500,
        bodyBuilder: (modalCtx) => ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: _products.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, idx) {
              final p = _products[idx];
              return ListTile(
                title: Text(p.name),
                subtitle: Text(
                  'SKU: ${p.primarySku} · On Hand: ${UnitConversionCalculator.formatScaledQty(p.totalOnHandForStore(_storeFilterId))}',
                ),
                onTap: () => Navigator.of(modalCtx).pop(p),
              );
            },
          ),
        ),
      );
    }
    if (chosen == null || !mounted) return;
    final adjusted = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: 'Stock Write-Off / Adjustment · ${chosen.name}',
      subtitle: 'Record damaged, expired, or lost goods cleanly.',
      desktopMaxWidth: 540,
      bodyBuilder: (_) => StockAdjustmentSheetBody(
        ref: ref,
        session: session,
        product: chosen!,
        units: _units,
        initialStoreId: _storeFilterId ?? session.activeStore.id,
      ),
    );
    if (adjusted == true) await _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppSessionState>(appSessionProvider, (prev, next) {
      final s = next.activeSession;
      if (s != null &&
          (_loadedBusinessId != s.business.id ||
              _loadedStoreId != s.activeStore.id)) {
        _loadedBusinessId = s.business.id;
        _loadedStoreId = s.activeStore.id;
        _storeFilterId = s.activeStore.id;
        Future<void>.microtask(_loadAll);
      }
    });

    final session = ref.watch(appSessionProvider).activeSession;
    if (session == null) {
      return const HishabLoadingState(message: 'Loading session...');
    }

    final permittedTabs = _permittedTabs(session);
    if (permittedTabs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(HishabSpacing.md),
        child: HishabErrorState(
          title: 'Access Restricted',
          message: 'Your current role does not have permission to view financial or shift reports.',
        ),
      );
    }

    final effectiveTab = permittedTabs.contains(_activeTab)
        ? _activeTab
        : permittedTabs.first;
    final curr = RegionalCurrency.fromCode(session.business.currencyCode);
    final colors = context.hishabColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 700;
        final tabChips = <Widget>[
          for (final tab in permittedTabs)
            ChoiceChip(
              avatar: Icon(
                tab.icon,
                size: 16,
                color: effectiveTab == tab ? colors.primary : colors.textMuted,
              ),
              label: Text(tab.label),
              selected: effectiveTab == tab,
              onSelected: (_) => setState(() => _activeTab = tab),
            ),
        ];

        return Padding(
          padding: EdgeInsets.all(
            isCompact ? HishabSpacing.sm : HishabSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reports & Financial Statements',
                        style: HishabTypography.pageTitle,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        session.hasPermission(
                              HishabPermission.reportProfitMargin,
                            )
                            ? 'Historical Cost P&L, Cash Reconciliation, Shift Closing, Stock Audits & Transfers'
                            : 'Shift Cash Reconciliation & Counter Summary',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: HishabTypography.captionMeta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: isCompact ? 160 : 190,
                        child: HishabDropdownField<String?>(
                          label: 'Store Scope',
                          value: _storeFilterId,
                          items: [
                            if (ReportingAnalyticsRepository.hasBusinessWideStoreScope(
                              session,
                            ))
                              const DropdownMenuItem<String?>(
                                value: null,
                                child: Text(
                                  'All Accessible Stores',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ...session.accessibleStores.map(
                              (s) => DropdownMenuItem<String?>(
                                value: s.id,
                                child: Text(
                                  s.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) {
                            setState(() => _storeFilterId = v);
                            _loadAll();
                          },
                        ),
                      ),
                      if (effectiveTab != _ReportsFinanceTab.cashShifts &&
                          effectiveTab != _ReportsFinanceTab.lowStockExpiry)
                        SizedBox(
                          width: isCompact ? 128 : 160,
                          child: HishabDropdownField<_DateRangePreset>(
                            label: 'Period',
                            value: _datePreset,
                            items: _DateRangePreset.values
                                .map(
                                  (p) => DropdownMenuItem(
                                    value: p,
                                    child: Text(
                                      p.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _datePreset = v);
                                _loadAll();
                              }
                            },
                          ),
                        ),
                      HishabSecondaryButton(
                        label: 'Refresh',
                        icon: LucideIcons.refreshCw,
                        compact: true,
                        onPressed: _loadAll,
                      ),
                    ],
                  ),
                ],
              ),
              SizedBox(height: isCompact ? HishabSpacing.xs : HishabSpacing.sm),
              if (isCompact)
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: tabChips.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: HishabSpacing.xs),
                    itemBuilder: (_, idx) => tabChips[idx],
                  ),
                )
              else
                Wrap(
                  spacing: HishabSpacing.xs,
                  runSpacing: HishabSpacing.xs,
                  children: tabChips,
                ),
              SizedBox(height: isCompact ? HishabSpacing.sm : HishabSpacing.md),
              if (_error != null) ...[
                HishabErrorState(
                  title: 'Report Load Failed',
                  message: _error!,
                  retryLabel: 'Retry',
                  onRetry: _loadAll,
                ),
                const SizedBox(height: HishabSpacing.md),
              ],
              Expanded(
                child: _loading
                    ? const HishabLoadingState(
                        message:
                            'Calculating decimal-safe financial metrics...',
                      )
                    : switch (effectiveTab) {
                        _ReportsFinanceTab.pnl => _buildPnlTab(curr),
                        _ReportsFinanceTab.consolidated =>
                          _consolidated != null
                              ? ConsolidatedBusinessReportView(
                                  report: _consolidated!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Loading consolidated report...',
                                ),
                        _ReportsFinanceTab.sales =>
                          _salesReport != null
                              ? SalesReportView(
                                  report: _salesReport!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Loading sales report...',
                                ),
                        _ReportsFinanceTab.purchases =>
                          _purchaseReport != null
                              ? PurchaseReportView(
                                  report: _purchaseReport!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Loading purchase report...',
                                ),
                        _ReportsFinanceTab.products =>
                          _productPerf != null
                              ? ProductPerformanceReportView(
                                  report: _productPerf!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Analyzing product velocity...',
                                ),
                        _ReportsFinanceTab.expenses =>
                          _expenseReport != null
                              ? ExpenseReportView(
                                  report: _expenseReport!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Loading expense report...',
                                ),
                        _ReportsFinanceTab.reconciliation =>
                          _paymentReconciliation != null
                              ? PaymentReconciliationReportView(
                                  report: _paymentReconciliation!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Reconciling payment methods...',
                                ),
                        _ReportsFinanceTab.cashShifts => _buildCashShiftsTab(
                          session,
                          curr,
                        ),
                        _ReportsFinanceTab.lowStockExpiry =>
                          _lowStockExpiry != null
                              ? LowStockExpiryReportView(
                                  report: _lowStockExpiry!,
                                  currency: curr,
                                  onChangeWindowDays: (days) {
                                    setState(() => _expiryWindowDays = days);
                                    _loadAll();
                                  },
                                )
                              : const HishabLoadingState(
                                  message: 'Checking low stock & expiry...',
                                ),
                        _ReportsFinanceTab.discrepancies =>
                          _discrepancies != null
                              ? StockDiscrepancyReportView(
                                  report: _discrepancies!,
                                  currency: curr,
                                )
                              : const HishabLoadingState(
                                  message: 'Loading stock discrepancies...',
                                ),
                        _ReportsFinanceTab.stockAudits => _buildStockAuditsTab(
                          session,
                          curr,
                        ),
                        _ReportsFinanceTab.transfersDamage =>
                          _buildTransfersDamageTab(session, curr),
                        _ReportsFinanceTab.activity =>
                          StaffActivityLogsReportView(
                            logs: _activityLogs,
                            staffUsers: _staffUsers,
                            selectedStaffId: _activityStaffId,
                            onSelectStaffId: (id) {
                              setState(() => _activityStaffId = id);
                              _loadAll();
                            },
                            onSearchChanged: (q) {
                              _activityQuery = q;
                              _loadAll();
                            },
                          ),
                      },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPnlTab(RegionalCurrency curr) {
    final pnl = _pnl;
    if (pnl == null) {
      return const HishabEmptyState(
        title: 'No P&L Data',
        message: 'Record sales, purchases, and expenses to view statements.',
      );
    }
    final colors = context.hishabColors;

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _FinanceKpiBox(
              label: 'Net Revenue (Ex-Tax)',
              value: DecimalMoneyMath.formatPaisa(
                pnl.netRevenuePaisa,
                symbol: curr.symbol,
              ),
              sub: '${pnl.salesCount} sale(s), ${pnl.returnsCount} return(s)',
              color: colors.primary,
            ),
            _FinanceKpiBox(
              label: 'Historical COGS',
              value: DecimalMoneyMath.formatPaisa(
                pnl.netCogsPaisa,
                symbol: curr.symbol,
              ),
              sub: 'Locked at time of sale',
              color: colors.textDark,
            ),
            _FinanceKpiBox(
              label: 'Gross Profit',
              value: DecimalMoneyMath.formatPaisa(
                pnl.grossProfitPaisa,
                symbol: curr.symbol,
              ),
              sub: 'Margin ${(pnl.grossMarginBps / 100.0).toStringAsFixed(2)}%',
              color: pnl.grossProfitPaisa >= 0 ? colors.success : colors.error,
            ),
            _FinanceKpiBox(
              label: 'Operating Expenses',
              value: DecimalMoneyMath.formatPaisa(
                pnl.operatingExpensesPaisa,
                symbol: curr.symbol,
              ),
              sub: '${pnl.expensesByCategoryPaisa.length} active categories',
              color: colors.warningText,
            ),
            _FinanceKpiBox(
              label: 'Operating Net Profit',
              value: DecimalMoneyMath.formatPaisa(
                pnl.operatingNetProfitPaisa,
                symbol: curr.symbol,
              ),
              sub:
                  'Net Margin ${(pnl.operatingNetMarginBps / 100.0).toStringAsFixed(2)}%',
              color: pnl.operatingNetProfitPaisa >= 0
                  ? colors.success
                  : colors.error,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Income Statement (Decimal-Safe Historical Cost Accounting)',
                    style: HishabTypography.sectionHeader,
                  ),
                  const HishabStatusBadge(
                    label: 'Historical Cost Locked',
                    tone: HishabStatusTone.primary,
                  ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              _StatementLine(
                label: 'Gross Sales Revenue (Ex-Tax)',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.grossSalesRevenueExTaxPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _StatementLine(
                label: 'Less: Sales Returns & Voids (Ex-Tax)',
                amount: DecimalMoneyMath.formatPaisa(
                  -pnl.salesReturnsExTaxPaisa,
                  symbol: curr.symbol,
                ),
              ),
              const Divider(),
              _StatementLine(
                label: 'Net Revenue',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.netRevenuePaisa,
                  symbol: curr.symbol,
                ),
                bold: true,
              ),
              const SizedBox(height: HishabSpacing.sm),
              _StatementLine(
                label: 'Historical Cost of Goods Sold (COGS)',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.grossCogsPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _StatementLine(
                label: 'Less: Restocked Return Historical Cost',
                amount: DecimalMoneyMath.formatPaisa(
                  -pnl.returnedRestockCogsPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _StatementLine(
                label: 'Net COGS',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.netCogsPaisa,
                  symbol: curr.symbol,
                ),
                bold: true,
              ),
              const Divider(),
              _StatementLine(
                label:
                    'Gross Profit (${(pnl.grossMarginBps / 100.0).toStringAsFixed(2)}%)',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.grossProfitPaisa,
                  symbol: curr.symbol,
                ),
                bold: true,
                highlightColor: pnl.grossProfitPaisa >= 0
                    ? colors.success
                    : colors.error,
              ),
              const SizedBox(height: HishabSpacing.sm),
              Text(
                'Operating Expenses by Category',
                style: HishabTypography.bodyStrong,
              ),
              const SizedBox(height: HishabSpacing.xs),
              if (pnl.expensesByCategoryPaisa.isEmpty)
                Text(
                  'No operating expenses recorded in period.',
                  style: HishabTypography.captionMeta.copyWith(
                    color: colors.textMuted,
                  ),
                )
              else
                for (final entry in pnl.expensesByCategoryPaisa.entries)
                  _StatementLine(
                    label: '  • ${entry.key}',
                    amount: DecimalMoneyMath.formatPaisa(
                      entry.value,
                      symbol: curr.symbol,
                    ),
                  ),
              _StatementLine(
                label: 'Less: Total Operating Expenses',
                amount: DecimalMoneyMath.formatPaisa(
                  -pnl.operatingExpensesPaisa,
                  symbol: curr.symbol,
                ),
                bold: true,
              ),
              const Divider(),
              _StatementLine(
                label:
                    'Operating Net Profit (${(pnl.operatingNetMarginBps / 100.0).toStringAsFixed(2)}%)',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.operatingNetProfitPaisa,
                  symbol: curr.symbol,
                ),
                bold: true,
                highlightColor: pnl.operatingNetProfitPaisa >= 0
                    ? colors.success
                    : colors.error,
              ),
              const SizedBox(height: HishabSpacing.sm),
              _StatementLine(
                label: 'Less: Damaged / Expired / Shrinkage & Audit Loss',
                amount: DecimalMoneyMath.formatPaisa(
                  -pnl.inventoryWriteOffLossPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _StatementLine(
                label: 'Plus: Stock Audit Count Surplus',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.inventoryAuditSurplusPaisa,
                  symbol: curr.symbol,
                ),
              ),
              const Divider(),
              _StatementLine(
                label: 'Net Profit After Inventory Adjustments',
                amount: DecimalMoneyMath.formatPaisa(
                  pnl.netProfitAfterWriteOffsPaisa,
                  symbol: curr.symbol,
                ),
                bold: true,
                highlightColor: pnl.netProfitAfterWriteOffsPaisa >= 0
                    ? colors.success
                    : colors.error,
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Wrap(
            spacing: HishabSpacing.lg,
            runSpacing: HishabSpacing.sm,
            children: [
              _MiniStat(
                'Net VAT Liability',
                DecimalMoneyMath.formatPaisa(
                  pnl.taxCollectedNetPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _MiniStat(
                'Purchases In Period',
                DecimalMoneyMath.formatPaisa(
                  pnl.purchasesTotalPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _MiniStat(
                'Cash Collected Inflow',
                DecimalMoneyMath.formatPaisa(
                  pnl.cashCollectedInflowPaisa,
                  symbol: curr.symbol,
                ),
              ),
              _MiniStat(
                'Customer Receivable (Due)',
                DecimalMoneyMath.formatPaisa(
                  pnl.customerReceivableBalancePaisa,
                  symbol: curr.symbol,
                ),
              ),
              _MiniStat(
                'Supplier Payable (Owed)',
                DecimalMoneyMath.formatPaisa(
                  pnl.supplierPayableBalancePaisa,
                  symbol: curr.symbol,
                ),
              ),
              _MiniStat(
                'Current Inventory Cost Valuation',
                DecimalMoneyMath.formatPaisa(
                  pnl.inventoryCostValuationPaisa,
                  symbol: curr.symbol,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCashShiftsTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final openShift = _shifts
        .where(
          (s) =>
              s.status == CashShiftStatus.open &&
              s.deviceId == session.device.id,
        )
        .firstOrNull;
    final summary = _selectedShiftSummary;
    final colors = context.hishabColors;

    return ListView(
      children: [
        HishabCard(
          padding: const EdgeInsets.all(HishabSpacing.md),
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
                    openShift == null
                        ? 'No Cash Shift Open On This Terminal'
                        : 'Active Cash Shift Open',
                    style: HishabTypography.sectionHeader,
                  ),
                  Text(
                    openShift == null
                        ? 'Open a cash shift with your opening drawer float before starting counter operations.'
                        : 'Expected Drawer Cash: ${DecimalMoneyMath.formatPaisa(openShift.expectedCashPaisa, symbol: curr.symbol)}',
                    style: HishabTypography.captionMeta.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                children: [
                  if (openShift == null)
                    HishabPrimaryButton(
                      label: 'Open Shift',
                      icon: LucideIcons.play,
                      onPressed: () async {
                        final res = await showOpenShiftDialog(
                          context: context,
                          ref: ref,
                          session: session,
                        );
                        if (res != null) {
                          _selectedShiftId = res.id;
                          await _loadAll();
                        }
                      },
                    )
                  else ...[
                    HishabSecondaryButton(
                      label: 'Pay In',
                      icon: LucideIcons.plusCircle,
                      compact: true,
                      onPressed: () async {
                        final res = await showDrawerMovementDialog(
                          context: context,
                          ref: ref,
                          session: session,
                          shift: openShift,
                          type: CashDrawerMovementType.payIn,
                        );
                        if (res != null) await _loadAll();
                      },
                    ),
                    HishabSecondaryButton(
                      label: 'Pay Out',
                      icon: LucideIcons.minusCircle,
                      compact: true,
                      onPressed: () async {
                        final res = await showDrawerMovementDialog(
                          context: context,
                          ref: ref,
                          session: session,
                          shift: openShift,
                          type: CashDrawerMovementType.payOut,
                        );
                        if (res != null) await _loadAll();
                      },
                    ),
                    HishabPrimaryButton(
                      label: 'Close & Reconcile Shift',
                      icon: LucideIcons.lock,
                      onPressed: () async {
                        final res = await showCloseShiftDialog(
                          context: context,
                          ref: ref,
                          session: session,
                          shift: openShift,
                        );
                        if (res != null) {
                          _selectedShiftId = res.id;
                          await _loadAll();
                        }
                      },
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        if (summary != null) ...[
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: HishabSpacing.sm,
                  runSpacing: HishabSpacing.xs,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      'Cash Drawer Reconciliation (${summary.shift.status.displayName})',
                      style: HishabTypography.sectionHeader,
                    ),
                    HishabStatusBadge(
                      label: summary.shift.status == CashShiftStatus.open
                          ? 'Open Shift'
                          : (summary.shift.variancePaisa == 0
                                ? 'Exact Match'
                                : (summary.shift.variancePaisa! > 0
                                      ? 'Cash Surplus ${DecimalMoneyMath.formatPaisa(summary.shift.variancePaisa!, symbol: curr.symbol, showSign: true)}'
                                      : 'Cash Shortage ${DecimalMoneyMath.formatPaisa(summary.shift.variancePaisa!, symbol: curr.symbol)}')),
                      tone: summary.shift.status == CashShiftStatus.open
                          ? HishabStatusTone.primary
                          : (summary.shift.variancePaisa == 0
                                ? HishabStatusTone.success
                                : HishabStatusTone.warning),
                    ),
                  ],
                ),
                const SizedBox(height: HishabSpacing.sm),
                _StatementLine(
                  label: 'Opening Cash Float',
                  amount: DecimalMoneyMath.formatPaisa(
                    summary.shift.openingCashPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label:
                      '+ Cash Sales (${summary.totalSalesCount} sales total)',
                  amount: DecimalMoneyMath.formatPaisa(
                    summary.shift.cashSalesPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label: '+ Cash Due Collections (incl. inside Cash In)',
                  amount: DecimalMoneyMath.formatPaisa(
                    summary.cashDueCollectionsPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label: '+ Total Drawer Cash Pay-Ins (incl. Due Collections)',
                  amount: DecimalMoneyMath.formatPaisa(
                    summary.shift.cashInPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label: '- Cash Sale Refunds & Voids',
                  amount: DecimalMoneyMath.formatPaisa(
                    -summary.shift.cashRefundsPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label: '- Cash Expenses (from Drawer)',
                  amount: DecimalMoneyMath.formatPaisa(
                    -summary.cashExpensesPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label: '- Cash Supplier Payments (from Drawer)',
                  amount: DecimalMoneyMath.formatPaisa(
                    -summary.cashSupplierOutflowsPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                _StatementLine(
                  label: '- Total Drawer Cash Pay-Outs (incl. Expenses & Suppliers)',
                  amount: DecimalMoneyMath.formatPaisa(
                    -summary.shift.cashOutPaisa,
                    symbol: curr.symbol,
                  ),
                ),
                const Divider(),
                _StatementLine(
                  label: 'Expected Physical Drawer Cash',
                  amount: DecimalMoneyMath.formatPaisa(
                    summary.shift.expectedCashPaisa,
                    symbol: curr.symbol,
                  ),
                  bold: true,
                ),
                if (summary.shift.countedCashPaisa != null) ...[
                  _StatementLine(
                    label: 'Counted Physical Drawer Cash',
                    amount: DecimalMoneyMath.formatPaisa(
                      summary.shift.countedCashPaisa!,
                      symbol: curr.symbol,
                    ),
                    bold: true,
                  ),
                  _StatementLine(
                    label: 'Closing Over / Short Variance',
                    amount: DecimalMoneyMath.formatPaisa(
                      summary.shift.variancePaisa ?? 0,
                      symbol: curr.symbol,
                      showSign: true,
                    ),
                    bold: true,
                    highlightColor: (summary.shift.variancePaisa ?? 0) == 0
                        ? colors.success
                        : colors.error,
                  ),
                ],
                if (summary.nonCashMethodTotalsPaisa.isNotEmpty) ...[
                  const SizedBox(height: HishabSpacing.sm),
                  Text(
                    'Non-Cash Tender Collections',
                    style: HishabTypography.bodyStrong,
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  for (final entry in summary.nonCashMethodTotalsPaisa.entries)
                    _StatementLine(
                      label: '  • ${entry.key.displayName}',
                      amount: DecimalMoneyMath.formatPaisa(
                        entry.value,
                        symbol: curr.symbol,
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        Text('Shift History', style: HishabTypography.sectionHeader),
        const SizedBox(height: HishabSpacing.xs),
        if (_shifts.isEmpty)
          const HishabEmptyState(
            title: 'No cash shifts recorded',
            message: 'Open a shift above to track drawer balances and sales.',
          )
        else
          for (final sh in _shifts) ...[
            InkWell(
              onTap: () => _selectShift(session, sh.id),
              child: HishabCard(
                padding: const EdgeInsets.all(HishabSpacing.sm),
                borderColor: sh.id == _selectedShiftId ? colors.primary : null,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Opened by ${sh.openedByName ?? sh.openedByUserId} · ${DateFormat('dd MMM, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(sh.openedAtMs, isUtc: true).toLocal())}',
                            style: HishabTypography.bodyStrong,
                          ),
                          Text(
                            'Expected: ${DecimalMoneyMath.formatPaisa(sh.expectedCashPaisa, symbol: curr.symbol)}${sh.countedCashPaisa != null ? ' · Counted: ${DecimalMoneyMath.formatPaisa(sh.countedCashPaisa!, symbol: curr.symbol)}' : ''}',
                            style: HishabTypography.captionMeta.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    HishabStatusBadge(
                      label: sh.status.displayName,
                      tone: sh.status == CashShiftStatus.open
                          ? HishabStatusTone.primary
                          : HishabStatusTone.neutral,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
      ],
    );
  }

  Widget _buildStockAuditsTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final canAdjust = session.hasPermission(HishabPermission.inventoryAdjust);
    final colors = context.hishabColors;

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Physical Stock Audits',
              style: HishabTypography.sectionHeader,
            ),
            if (canAdjust)
              HishabPrimaryButton(
                label: 'New Stock Audit',
                icon: LucideIcons.clipboardCheck,
                onPressed: _products.isEmpty
                    ? null
                    : () async {
                        final res = await showStockAuditDialog(
                          context: context,
                          ref: ref,
                          session: session,
                          products: _products,
                          initialStoreId: _storeFilterId,
                        );
                        if (res != null) await _loadAll();
                      },
              ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        if (_audits.isEmpty)
          const HishabEmptyState(
            title: 'No physical stock audits posted',
            message: 'Count physical store stock to reconcile inventory shrinkage and surpluses with audit logs.',
          )
        else
          for (final audit in _audits) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xxs,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${audit.auditNumber} · ${audit.storeName}',
                        style: HishabTypography.bodyStrong,
                      ),
                      HishabStatusBadge(
                        label:
                            'Var Qty: ${audit.totalVarianceQtyScaled > 0 ? '+' : ''}${UnitConversionCalculator.formatScaledQty(audit.totalVarianceQtyScaled)}',
                        tone: audit.totalVarianceQtyScaled == 0
                            ? HishabStatusTone.success
                            : (audit.totalVarianceQtyScaled > 0
                                  ? HishabStatusTone.primary
                                  : HishabStatusTone.error),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'By ${audit.conductedByName ?? audit.conductedByUserId} · ${audit.items.length} item(s) · ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(audit.createdAtMs, isUtc: true).toLocal())}${audit.totalVarianceCostPaisa != null ? ' · Cost Impact: ${DecimalMoneyMath.formatPaisa(audit.totalVarianceCostPaisa!, symbol: curr.symbol, showSign: true)}' : ''}',
                    style: HishabTypography.captionMeta.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  for (final item in audit.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Wrap(
                        spacing: HishabSpacing.sm,
                        runSpacing: 2,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            '• ${item.productName}${item.batchNumber != null ? ' (${item.batchNumber})' : ''}',
                            style: HishabTypography.bodyCompact,
                          ),
                          Text(
                            'Sys ${UnitConversionCalculator.formatScaledQty(item.systemQtyScaled)} -> Counted ${UnitConversionCalculator.formatScaledQty(item.countedQtyScaled)} (${item.varianceQtyScaled >= 0 ? '+' : ''}${UnitConversionCalculator.formatScaledQty(item.varianceQtyScaled)})',
                            style: HishabTypography.captionMeta.copyWith(
                              color: item.varianceQtyScaled == 0
                                  ? colors.textMuted
                                  : (item.varianceQtyScaled > 0
                                        ? colors.success
                                        : colors.error),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
      ],
    );
  }

  Widget _buildTransfersDamageTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final canTransfer = session.hasPermission(
      HishabPermission.inventoryTransfer,
    );
    final canAdjust = session.hasPermission(HishabPermission.inventoryAdjust);
    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);

    final relevantMoves = _movements.where((m) {
      return m.movementType == StockMovementType.transferIn ||
          m.movementType == StockMovementType.transferOut ||
          m.reasonCode == StockAdjustmentReason.damage.code ||
          m.reasonCode == StockAdjustmentReason.expired.code ||
          m.reasonCode == StockAdjustmentReason.theftLoss.code;
    }).toList();

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            if (canTransfer)
              HishabPrimaryButton(
                label: 'Inter-Store Transfer',
                icon: LucideIcons.arrowLeftRight,
                onPressed: _products.isEmpty
                    ? null
                    : () async {
                        final res = await showHishabAdaptiveSheetOrDialog<bool>(
                          context: context,
                          title: 'Transfer Stock Between Stores',
                          subtitle: 'Deducts from source store and credits destination store atomically.',
                          desktopMaxWidth: 500,
                          bodyBuilder: (_) => StockTransferSheetBody(
                            ref: ref,
                            session: session,
                            products: _products,
                            stores: session.accessibleStores,
                          ),
                        );
                        if (res == true) await _loadAll();
                      },
              ),
            if (canAdjust)
              HishabSecondaryButton(
                label: 'Record Damaged / Expired / Lost Stock',
                icon: LucideIcons.triangleAlert,
                onPressed: _products.isEmpty
                    ? null
                    : () => _openDamageWriteOffFlow(session),
              ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Text(
          'Recent Transfers & Damage Write-Offs',
          style: HishabTypography.sectionHeader,
        ),
        const SizedBox(height: HishabSpacing.xs),
        if (relevantMoves.isEmpty)
          const HishabEmptyState(
            title: 'No transfer or damage movements yet',
            message: 'Inter-store transfers and damaged/expired stock write-offs appear here.',
          )
        else
          for (final m in relevantMoves) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${m.productName} · ${m.movementType.displayName}',
                          style: HishabTypography.bodyStrong,
                        ),
                        Text(
                          '${m.storeName} · Reason: ${m.reasonCode ?? '-'}${m.reasonNote != null ? ' · ${m.reasonNote}' : ''}',
                          style: HishabTypography.captionMeta.copyWith(
                            color: context.hishabColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${m.qtyDeltaScaled > 0 ? '+' : ''}${UnitConversionCalculator.formatScaledQty(m.qtyDeltaScaled)}',
                        style: HishabTypography.numericCell.copyWith(
                          color: m.qtyDeltaScaled >= 0
                              ? context.hishabColors.success
                              : context.hishabColors.error,
                        ),
                      ),
                      if (canViewCost && m.unitCostPaisa != null)
                        Text(
                          'Unit Cost: ${DecimalMoneyMath.formatPaisa(m.unitCostPaisa!, symbol: curr.symbol)}',
                          style: HishabTypography.captionMeta.copyWith(
                            color: context.hishabColors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
      ],
    );
  }
}

class _FinanceKpiBox extends StatelessWidget {
  const _FinanceKpiBox({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
  });

  final String label;
  final String value;
  final String sub;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return SizedBox(
      width: 210,
      child: HishabCard(
        padding: const EdgeInsets.all(HishabSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: HishabTypography.sectionHeader.copyWith(color: color),
            ),
            Text(
              sub,
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatementLine extends StatelessWidget {
  const _StatementLine({
    required this.label,
    required this.amount,
    this.bold = false,
    this.highlightColor,
  });

  final String label;
  final String amount;
  final bool bold;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: bold
                  ? HishabTypography.bodyStrong
                  : HishabTypography.bodyCompact,
            ),
          ),
          Text(
            amount,
            style: HishabTypography.numericCell.copyWith(
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: highlightColor ?? colors.textDark,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: HishabTypography.captionMeta.copyWith(
              color: context.hishabColors.textMuted,
            ),
          ),
          Text(value, style: HishabTypography.bodyStrong),
        ],
      ),
    );
  }
}
