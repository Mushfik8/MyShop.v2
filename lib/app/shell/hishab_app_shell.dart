import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design_system/design_system.dart';
import '../../core/domain/rbac_permissions.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/responsive/hishab_breakpoints.dart';
import '../../core/state/app_session_provider.dart';
import '../../core/state/sync_providers.dart';
import '../router/app_routes.dart';

class _NavItemSpec {
  const _NavItemSpec({
    required this.branchIndex,
    required this.icon,
    required this.labelBuilder,
    required this.isVisibleFor,
  });

  final int branchIndex;
  final IconData icon;
  final String Function(AppLocalizations l10n) labelBuilder;
  final bool Function(AuthenticatedStaffSession? session) isVisibleFor;
}

final List<_NavItemSpec> _allNavItems = <_NavItemSpec>[
  _NavItemSpec(
    branchIndex: 0,
    icon: LucideIcons.layoutDashboard,
    labelBuilder: (l10n) => l10n.navDashboard,
    isVisibleFor: (_) => true,
  ),
  _NavItemSpec(
    branchIndex: 1,
    icon: LucideIcons.shoppingCart,
    labelBuilder: (l10n) => l10n.navPos,
    isVisibleFor: (s) =>
        s == null || s.hasPermission(HishabPermission.posSaleCreate),
  ),
  _NavItemSpec(
    branchIndex: 2,
    icon: LucideIcons.package,
    labelBuilder: (l10n) => l10n.navInventory,
    isVisibleFor: (s) =>
        s == null || s.hasPermission(HishabPermission.catalogViewSell),
  ),
  _NavItemSpec(
    branchIndex: 3,
    icon: LucideIcons.users,
    labelBuilder: (l10n) => l10n.navParties,
    isVisibleFor: (s) =>
        s == null ||
        s.hasPermission(HishabPermission.customerViewCreate) ||
        s.hasPermission(HishabPermission.supplierManage) ||
        s.hasPermission(HishabPermission.purchaseViewCreate) ||
        s.hasPermission(HishabPermission.expenseCreate) ||
        s.hasPermission(HishabPermission.expenseManage),
  ),
  _NavItemSpec(
    branchIndex: 4,
    icon: LucideIcons.chartColumn,
    labelBuilder: (l10n) => l10n.navReports,
    isVisibleFor: (s) =>
        s == null ||
        s.hasPermission(HishabPermission.reportProfitMargin) ||
        s.hasPermission(HishabPermission.reportSalesOperational) ||
        s.hasPermission(HishabPermission.reportShiftOwn) ||
        s.hasPermission(HishabPermission.inventoryAdjust) ||
        s.hasPermission(HishabPermission.auditView),
  ),
  _NavItemSpec(
    branchIndex: 5,
    icon: LucideIcons.settings,
    labelBuilder: (l10n) => l10n.navSettings,
    isVisibleFor: (s) =>
        s == null ||
        s.hasPermission(HishabPermission.businessSettingsManage) ||
        s.hasPermission(HishabPermission.storeManage) ||
        s.hasPermission(HishabPermission.staffView) ||
        s.hasPermission(HishabPermission.roleManage) ||
        s.hasPermission(HishabPermission.auditView) ||
        s.hasPermission(HishabPermission.licenseManage),
  ),
];

/// Adaptive navigation shell rendering:
/// - Bottom NavigationBar + More sheet on phones (<600dp)
/// - NavigationRail on tablets (600..1023dp)
/// - Collapsible Sidebar on desktop (>=1024dp)
class HishabAppShell extends ConsumerStatefulWidget {
  const HishabAppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<HishabAppShell> createState() => _HishabAppShellState();
}

class _HishabAppShellState extends ConsumerState<HishabAppShell>
    with WidgetsBindingObserver {
  bool _tabletRailExtended = false;
  bool _resumingLifecycle = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_handleAppResumed());
    }
  }

  Future<void> _handleAppResumed() async {
    if (_resumingLifecycle || !mounted) return;
    _resumingLifecycle = true;
    try {
      final session = ref.read(appSessionProvider).activeSession;
      if (session != null) {
        await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
        final syncRuntime = ref.read(syncRuntimeProvider);
        if (mounted &&
            syncRuntime.isOnline &&
            ref.read(syncTransportProvider) != null) {
          await ref.read(syncRuntimeProvider.notifier).syncNow();
        }
      }
    } on Object catch (_) {
      // Keep resume non-fatal if background DB/sync isn't initialized yet.
    } finally {
      _resumingLifecycle = false;
    }
  }

  void _goToBranch(int branchIndex) {
    final session = ref.read(appSessionProvider).activeSession;
    final spec = _allNavItems
        .where((i) => i.branchIndex == branchIndex)
        .firstOrNull;
    if (session != null && spec != null && !spec.isVisibleFor(session)) {
      GoRouter.of(context).go(
        '${AppRoutes.accessDenied}?from=${Uri.encodeComponent(spec.labelBuilder(AppLocalizations.of(context)))}',
      );
      return;
    }
    widget.navigationShell.goBranch(
      branchIndex,
      initialLocation: branchIndex == widget.navigationShell.currentIndex,
    );
  }

  Future<void> _openMobileMoreSheet(
    BuildContext context,
    List<_NavItemSpec> visibleItems,
  ) async {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final session = ref.read(appSessionProvider).activeSession;
    final currentBranch = widget.navigationShell.currentIndex;
    final overflowItems = visibleItems.length > 4
        ? visibleItems.sublist(4)
        : const <_NavItemSpec>[];

    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (sheetContext) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            HishabSpacing.md,
            0,
            HishabSpacing.md,
            HishabSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (session != null) ...[
                Text(
                  '${session.business.name} · ${session.staffUser.fullName} (${session.role.name})',
                  style: HishabTypography.bodyStrong,
                ),
                const SizedBox(height: HishabSpacing.xs),
                const Divider(),
                const SizedBox(height: HishabSpacing.xs),
              ],
              for (final item in overflowItems)
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(HishabRadius.sm),
                  ),
                  selected: currentBranch == item.branchIndex,
                  selectedTileColor: colors.primaryTint,
                  leading: Icon(
                    item.icon,
                    size: 20,
                    color: currentBranch == item.branchIndex
                        ? colors.primary
                        : colors.textMuted,
                  ),
                  title: Text(
                    item.labelBuilder(l10n),
                    style: HishabTypography.bodyStrong.copyWith(
                      color: currentBranch == item.branchIndex
                          ? colors.primary
                          : colors.textDark,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _goToBranch(item.branchIndex);
                  },
                ),
              if (session != null && session.accessibleStores.length > 1) ...[
                const SizedBox(height: HishabSpacing.xs),
                const Divider(),
                const SizedBox(height: HishabSpacing.sm),
                Text(
                  l10n.storeSelectorLabel,
                  style: HishabTypography.captionMeta,
                ),
                const SizedBox(height: HishabSpacing.xs),
                Wrap(
                  spacing: HishabSpacing.xs,
                  runSpacing: HishabSpacing.xs,
                  children: [
                    for (final store in session.accessibleStores)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(sheetContext).width - 48,
                        ),
                        child: ChoiceChip(
                          label: Text(
                            store.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          selected: session.activeStore.id == store.id,
                          selectedColor: colors.primaryTint,
                          onSelected: (_) {
                            ref
                                .read(appSessionProvider.notifier)
                                .switchStore(store.id);
                            Navigator.of(sheetContext).pop();
                          },
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: HishabSpacing.sm),
              HishabSecondaryButton(
                label: l10n.navLockSwitchUser,
                icon: LucideIcons.shieldCheck,
                isExpanded: true,
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  ref.read(appSessionProvider.notifier).lockOrSignOut();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tier = HishabBreakpoints.tierOf(context);
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final state = ref.watch(appSessionProvider);
    final session = state.activeSession;
    final visibleItems = _allNavItems
        .where((item) => item.isVisibleFor(session))
        .toList();
    final currentBranch = widget.navigationShell.currentIndex;

    final currentSpec = _allNavItems.firstWhere(
      (i) => i.branchIndex == currentBranch,
      orElse: () => _allNavItems.first,
    );
    final currentTitle = currentSpec.labelBuilder(l10n);

    final isPhone =
        tier == HishabScreenTier.smallPhone ||
        tier == HishabScreenTier.largePhone;
    final isTablet = tier == HishabScreenTier.tablet;

    if (isPhone) {
      final primaryItems = visibleItems.take(4).toList();
      final selectedIdx = primaryItems.indexWhere(
        (item) => item.branchIndex == currentBranch,
      );
      final selectedMobileTab = selectedIdx >= 0
          ? selectedIdx
          : primaryItems.length;

      return Scaffold(
        appBar: _PhoneTopBar(
          title: currentTitle,
          storeName: session?.activeStore.name ?? l10n.appName,
          languageButtonLabel: l10n.languageToggleLabel,
          onToggleLanguage: () =>
              ref.read(appSessionProvider.notifier).toggleLocale(),
          onTapStore: () => _openMobileMoreSheet(context, visibleItems),
        ),
        body: SafeArea(top: false, child: widget.navigationShell),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.borderSubtle)),
          ),
          child: NavigationBar(
            selectedIndex: selectedMobileTab,
            onDestinationSelected: (tabIndex) {
              if (tabIndex >= primaryItems.length) {
                _openMobileMoreSheet(context, visibleItems);
              } else {
                _goToBranch(primaryItems[tabIndex].branchIndex);
              }
            },
            destinations: [
              for (final item in primaryItems)
                NavigationDestination(
                  icon: Icon(item.icon),
                  label: item.labelBuilder(l10n),
                ),
              NavigationDestination(
                icon: const Icon(LucideIcons.ellipsis),
                label: l10n.navMore,
              ),
            ],
          ),
        ),
      );
    }

    final selectedVisibleIndex = visibleItems
        .indexWhere((i) => i.branchIndex == currentBranch)
        .clamp(0, visibleItems.length - 1);

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (isTablet)
              _TabletNavRail(
                items: visibleItems,
                selectedIndex: selectedVisibleIndex,
                extended: _tabletRailExtended,
                l10n: l10n,
                onSelect: (idx) => _goToBranch(visibleItems[idx].branchIndex),
                onToggleExtend: () {
                  setState(() => _tabletRailExtended = !_tabletRailExtended);
                },
              )
            else
              _DesktopCollapsibleSidebar(
                items: visibleItems,
                selectedBranch: currentBranch,
                collapsed: state.isSidebarCollapsed,
                l10n: l10n,
                businessName: session?.business.name ?? l10n.appName,
                onSelectBranch: _goToBranch,
                onLockSwitch: () =>
                    ref.read(appSessionProvider.notifier).lockOrSignOut(),
                onToggleCollapse: () =>
                    ref.read(appSessionProvider.notifier).toggleSidebar(),
              ),
            Expanded(
              child: Column(
                children: [
                  _WideTopBar(
                    pageTitle: currentTitle,
                    session: session,
                    languageLabel: l10n.languageToggleLabel,
                    syncLabel: l10n.syncStatusMock,
                    onSelectStore: (storeId) => ref
                        .read(appSessionProvider.notifier)
                        .switchStore(storeId),
                    onToggleLanguage: () =>
                        ref.read(appSessionProvider.notifier).toggleLocale(),
                    onLockSwitch: () =>
                        ref.read(appSessionProvider.notifier).lockOrSignOut(),
                    compact: isTablet,
                  ),
                  Expanded(child: widget.navigationShell),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.primary,
        borderRadius: BorderRadius.circular(HishabRadius.sm),
      ),
      alignment: Alignment.center,
      child: const Icon(
        LucideIcons.receipt,
        size: 18,
        color: HishabPalette.white,
      ),
    );
  }
}

class _PhoneTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _PhoneTopBar({
    required this.title,
    required this.storeName,
    required this.languageButtonLabel,
    required this.onToggleLanguage,
    required this.onTapStore,
  });

  final String title;
  final String storeName;
  final String languageButtonLabel;
  final VoidCallback onToggleLanguage;
  final VoidCallback onTapStore;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return AppBar(
      titleSpacing: HishabSpacing.sm,
      title: Row(
        children: [
          const _BrandMark(size: 30),
          const SizedBox(width: HishabSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.sectionHeader.copyWith(fontSize: 15),
                ),
                InkWell(
                  onTap: onTapStore,
                  child: Text(
                    storeName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.captionMeta.copyWith(
                      fontSize: 11,
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: HishabSpacing.sm),
          child: HishabSecondaryButton(
            label: languageButtonLabel,
            compact: true,
            onPressed: onToggleLanguage,
          ),
        ),
      ],
    );
  }
}

class _WideTopBar extends StatelessWidget {
  const _WideTopBar({
    required this.pageTitle,
    required this.session,
    required this.languageLabel,
    required this.syncLabel,
    required this.onSelectStore,
    required this.onToggleLanguage,
    required this.onLockSwitch,
    required this.compact,
  });

  final String pageTitle;
  final AuthenticatedStaffSession? session;
  final String languageLabel;
  final String syncLabel;
  final ValueChanged<String> onSelectStore;
  final VoidCallback onToggleLanguage;
  final VoidCallback onLockSwitch;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final activeStore = session?.activeStore;
    final stores = session?.accessibleStores ?? const <StoreEntity>[];

    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: HishabSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              pageTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HishabTypography.pageTitle,
            ),
          ),
          if (!compact && session != null) ...[
            HishabStatusBadge(
              label: session!.business.deploymentMode.code == 'local_only'
                  ? 'Local Encrypted'
                  : syncLabel,
              tone: HishabStatusTone.success,
              icon: LucideIcons.database,
            ),
            const SizedBox(width: HishabSpacing.xs),
            HishabStatusBadge(
              label: '${session!.staffUser.fullName} · ${session!.role.name}',
              tone: HishabStatusTone.primary,
              icon: LucideIcons.shieldCheck,
            ),
            const SizedBox(width: HishabSpacing.sm),
          ],
          if (activeStore != null && stores.isNotEmpty) ...[
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 155 : 210),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(
                  horizontal: HishabSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(HishabRadius.sm),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: activeStore.id,
                    isDense: true,
                    icon: Icon(
                      LucideIcons.store,
                      size: 15,
                      color: colors.textMuted,
                    ),
                    style: HishabTypography.bodyCompact.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    selectedItemBuilder: (ctx) => [
                      for (final store in stores)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: compact ? 105 : 160,
                            ),
                            child: Text(
                              store.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                    items: [
                      for (final store in stores)
                        DropdownMenuItem<String>(
                          value: store.id,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              store.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        onSelectStore(value);
                      }
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: HishabSpacing.xs),
          ],
          if (compact && session != null) ...[
            HishabIconButton(
              icon: LucideIcons.users,
              tooltip: 'Switch Staff / Lock',
              onPressed: onLockSwitch,
            ),
            const SizedBox(width: HishabSpacing.xs),
          ],
          HishabSecondaryButton(
            label: languageLabel,
            icon: LucideIcons.globe,
            compact: true,
            onPressed: onToggleLanguage,
          ),
        ],
      ),
    );
  }
}

class _TabletNavRail extends StatelessWidget {
  const _TabletNavRail({
    required this.items,
    required this.selectedIndex,
    required this.extended,
    required this.l10n,
    required this.onSelect,
    required this.onToggleExtend,
  });

  final List<_NavItemSpec> items;
  final int selectedIndex;
  final bool extended;
  final AppLocalizations l10n;
  final ValueChanged<int> onSelect;
  final VoidCallback onToggleExtend;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(right: BorderSide(color: colors.borderSubtle)),
      ),
      child: NavigationRail(
        extended: extended,
        minWidth: HishabSizes.tabletRailWidth,
        minExtendedWidth: 204,
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelect,
        leading: Padding(
          padding: const EdgeInsets.symmetric(vertical: HishabSpacing.sm),
          child: Column(
            children: [
              const _BrandMark(size: 34),
              const SizedBox(height: HishabSpacing.xs),
              HishabIconButton(
                icon: extended
                    ? LucideIcons.panelLeftClose
                    : LucideIcons.panelLeftOpen,
                tooltip: extended
                    ? l10n.navCollapseSidebar
                    : l10n.navExpandSidebar,
                outlined: false,
                onPressed: onToggleExtend,
              ),
            ],
          ),
        ),
        destinations: [
          for (final item in items)
            NavigationRailDestination(
              icon: Icon(item.icon),
              label: Text(item.labelBuilder(l10n)),
            ),
        ],
      ),
    );
  }
}

class _DesktopCollapsibleSidebar extends StatelessWidget {
  const _DesktopCollapsibleSidebar({
    required this.items,
    required this.selectedBranch,
    required this.collapsed,
    required this.l10n,
    required this.businessName,
    required this.onSelectBranch,
    required this.onLockSwitch,
    required this.onToggleCollapse,
  });

  final List<_NavItemSpec> items;
  final int selectedBranch;
  final bool collapsed;
  final AppLocalizations l10n;
  final String businessName;
  final ValueChanged<int> onSelectBranch;
  final VoidCallback onLockSwitch;
  final VoidCallback onToggleCollapse;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final width = collapsed
        ? HishabSizes.sidebarCollapsedWidth
        : HishabSizes.sidebarExpandedWidth;

    return AnimatedContainer(
      duration: disableAnimations ? Duration.zero : HishabSizes.fastTransition,
      curve: Curves.easeOut,
      width: width,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(right: BorderSide(color: colors.borderSubtle)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showExpanded = !collapsed && constraints.maxWidth >= 140;
          return Column(
            children: [
              Container(
                height: 60,
                padding: EdgeInsets.symmetric(
                  horizontal: showExpanded
                      ? HishabSpacing.md
                      : HishabSpacing.sm,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: colors.borderSubtle),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: showExpanded
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    const _BrandMark(size: 32),
                    if (showExpanded) ...[
                      const SizedBox(width: HishabSpacing.sm),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HishabTypography.sectionHeader,
                            ),
                            Text(
                              businessName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HishabTypography.captionMeta.copyWith(
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(HishabSpacing.xs),
                  children: [
                    for (final item in items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _SidebarNavTile(
                          icon: item.icon,
                          label: item.labelBuilder(l10n),
                          selected: selectedBranch == item.branchIndex,
                          collapsed: !showExpanded,
                          onTap: () => onSelectBranch(item.branchIndex),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(HishabSpacing.xs),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.borderSubtle)),
                ),
                child: Column(
                  children: [
                    _SidebarNavTile(
                      icon: LucideIcons.users,
                      label: l10n.navLockSwitchUser,
                      selected: false,
                      collapsed: !showExpanded,
                      onTap: onLockSwitch,
                    ),
                    const SizedBox(height: 2),
                    _SidebarNavTile(
                      icon: collapsed
                          ? LucideIcons.panelLeftOpen
                          : LucideIcons.panelLeftClose,
                      label: collapsed
                          ? l10n.navExpandSidebar
                          : l10n.navCollapseSidebar,
                      selected: false,
                      collapsed: !showExpanded,
                      onTap: onToggleCollapse,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SidebarNavTile extends StatelessWidget {
  const _SidebarNavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.collapsed,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final tile = Material(
      color: selected ? colors.primaryTint : Colors.transparent,
      borderRadius: BorderRadius.circular(HishabRadius.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HishabRadius.sm),
        child: Container(
          height: 42,
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? 0 : HishabSpacing.sm,
          ),
          alignment: collapsed ? Alignment.center : Alignment.centerLeft,
          child: Row(
            mainAxisAlignment: collapsed
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 19,
                color: selected ? colors.primary : colors.textMuted,
              ),
              if (!collapsed) ...[
                const SizedBox(width: HishabSpacing.sm),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.bodyCompact.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? colors.primary : colors.textDark,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (collapsed) {
      return Tooltip(message: label, child: tile);
    }
    return tile;
  }
}
