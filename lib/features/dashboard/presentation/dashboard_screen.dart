import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/licensing_models.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../data/local/repositories/reporting_analytics_repository.dart';
import '../domain/dashboard_mock_models.dart';
import 'dashboard_controller.dart';
import 'widgets/role_dashboard_views.dart';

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
    final curr = session == null
        ? RegionalCurrency.bdt
        : RegionalCurrency.fromCode(session.business.currencyCode);
    final hasWideScope =
        session != null &&
        ReportingAnalyticsRepository.hasBusinessWideStoreScope(session);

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
              _DashboardControlToolbar(
                session: session,
                hasWideScope: hasWideScope,
                filter: filter,
                onSelectMode: (mode) => ref
                    .read(dashboardFilterProvider.notifier)
                    .setPreviewMode(mode),
                onSelectPeriod: (p) => ref
                    .read(dashboardFilterProvider.notifier)
                    .setPeriodPreset(p),
                onSelectStoreScope: (storeId, consolidated) => ref
                    .read(dashboardFilterProvider.notifier)
                    .setStoreScope(
                      storeId: storeId,
                      consolidatedAll: consolidated,
                    ),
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
                  data: (snapshot) {
                    if (filter.previewMode == DashboardPreviewMode.empty) {
                      return HishabEmptyState(
                        title: l10n.emptyDashboardTitle,
                        message: l10n.emptyDashboardMessage,
                        icon: LucideIcons.layoutDashboard,
                        actionLabel: 'Refresh Dashboard',
                        onAction: () => ref
                            .read(dashboardControllerProvider.notifier)
                            .reload(),
                      );
                    }
                    if (session == null) {
                      return const SizedBox.shrink();
                    }
                    return RoleDashboardContent(
                      session: session,
                      snapshot: snapshot,
                      currencySymbol: curr.symbol,
                      searchController: _searchController,
                      searchQuery: filter.searchQuery,
                      onSearchChanged: (query) => ref
                          .read(dashboardFilterProvider.notifier)
                          .setSearchQuery(query),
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
    required this.session,
    required this.hasWideScope,
    required this.filter,
    required this.onSelectMode,
    required this.onSelectPeriod,
    required this.onSelectStoreScope,
    required this.onOpenFormCheck,
    required this.onOpenConfirm,
  });

  final AuthenticatedStaffSession? session;
  final bool hasWideScope;
  final DashboardFilterState filter;
  final ValueChanged<DashboardPreviewMode> onSelectMode;
  final ValueChanged<DashboardPeriodPreset> onSelectPeriod;
  final void Function(String? storeId, bool consolidated) onSelectStoreScope;
  final VoidCallback onOpenFormCheck;
  final VoidCallback onOpenConfirm;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final storeValue = filter.consolidatedAllStores && hasWideScope
        ? '__ALL__'
        : (filter.selectedStoreId ?? session?.activeStore.id);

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
              if (session != null &&
                  (session!.accessibleStores.length > 1 || hasWideScope))
                SizedBox(
                  width: 195,
                  child: HishabDropdownField<String?>(
                    label: 'Store Scope',
                    value: storeValue,
                    items: [
                      if (hasWideScope)
                        const DropdownMenuItem<String?>(
                          value: '__ALL__',
                          child: Text('All Stores (Consolidated)'),
                        ),
                      for (final st in session!.accessibleStores)
                        DropdownMenuItem<String?>(
                          value: st.id,
                          child: Text(st.name),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == '__ALL__') {
                        onSelectStoreScope(null, true);
                      } else if (v != null) {
                        onSelectStoreScope(v, false);
                      }
                    },
                  ),
                ),
              SizedBox(
                width: 145,
                child: HishabDropdownField<DashboardPeriodPreset>(
                  label: 'Period',
                  value: filter.periodPreset,
                  items: [
                    for (final p in DashboardPeriodPreset.values)
                      DropdownMenuItem(value: p, child: Text(p.label)),
                  ],
                  onChanged: (p) {
                    if (p != null) onSelectPeriod(p);
                  },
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
                      color: filter.previewMode == mode
                          ? colors.primary
                          : colors.textDark,
                      fontWeight: filter.previewMode == mode
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  selected: filter.previewMode == mode,
                  selectedColor: colors.primaryTint,
                  side: BorderSide(
                    color: filter.previewMode == mode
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
