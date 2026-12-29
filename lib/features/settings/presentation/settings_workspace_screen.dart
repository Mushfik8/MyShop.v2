import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/licensing_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/reporting_models.dart';
import '../../../core/domain/sync_models.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/security/audit_hash_chain.dart';
import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../core/state/sync_providers.dart';
import 'widgets/staff_store_edit_dialogs.dart';

enum _SettingsTab { business, staffRoles, audit, license }

class SettingsWorkspaceScreen extends ConsumerStatefulWidget {
  const SettingsWorkspaceScreen({super.key, this.initialTabKey});

  final String? initialTabKey;

  @override
  ConsumerState<SettingsWorkspaceScreen> createState() =>
      _SettingsWorkspaceScreenState();
}

class _SettingsWorkspaceScreenState
    extends ConsumerState<SettingsWorkspaceScreen> {
  _SettingsTab _activeTab = _SettingsTab.business;
  bool _loading = false;
  String? _error;

  List<StoreEntity> _stores = const <StoreEntity>[];
  List<DeviceEntity> _devices = const <DeviceEntity>[];
  List<RoleEntity> _roles = const <RoleEntity>[];
  List<StaffUserEntity> _staff = const <StaffUserEntity>[];
  List<AuditLogEntity> _auditLogs = const <AuditLogEntity>[];
  List<StaffActivityLogEntry> _activityLogs = const <StaffActivityLogEntry>[];
  final _activitySearchCtrl = TextEditingController();
  String? _activityStaffFilterId;
  String _activityActionFilter = '';
  AuditChainVerificationResult? _auditVerification;
  SyncIntegrityReport? _fullIntegrityReport;
  LicenseEvaluation? _licenseEval;
  String? _loadedBusinessId;
  bool _googleActionBusy = false;

  @override
  void dispose() {
    _activitySearchCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _activeTab = _tabFromKey(widget.initialTabKey) ?? _SettingsTab.business;
  }

  @override
  void didUpdateWidget(covariant SettingsWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabKey != widget.initialTabKey) {
      final target = _tabFromKey(widget.initialTabKey);
      if (target != null) {
        _activeTab = target;
      }
    }
  }

  _SettingsTab? _tabFromKey(String? key) {
    return switch (key?.toLowerCase()) {
      'business' || 'stores' => _SettingsTab.business,
      'staff' || 'staffroles' || 'roles' => _SettingsTab.staffRoles,
      'audit' || 'activity' => _SettingsTab.audit,
      'license' => _SettingsTab.license,
      _ => null,
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ref.read(appSessionProvider).activeSession;
    if (session != null && _loadedBusinessId != session.business.id) {
      _loadedBusinessId = session.business.id;
      Future<void>.microtask(_loadAll);
    }
  }

  List<_SettingsTab> _permittedTabs(AuthenticatedStaffSession session) {
    final tabs = <_SettingsTab>[];
    if (session.hasPermission(HishabPermission.businessSettingsManage) ||
        session.hasPermission(HishabPermission.storeManage)) {
      tabs.add(_SettingsTab.business);
    }
    if (session.hasPermission(HishabPermission.staffView) ||
        session.hasPermission(HishabPermission.staffManage) ||
        session.hasPermission(HishabPermission.roleManage)) {
      tabs.add(_SettingsTab.staffRoles);
    }
    if (session.hasPermission(HishabPermission.auditView)) {
      tabs.add(_SettingsTab.audit);
    }
    if (session.hasPermission(HishabPermission.licenseManage) ||
        session.hasPermission(HishabPermission.backupCreateRestore)) {
      tabs.add(_SettingsTab.license);
    }
    return tabs;
  }

  Future<void> _loadAll() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final repo = await resolveWidgetProviderFuture(
        ref,
        tenancyAuthRepositoryProvider,
      );
      final stores = await repo.listStores(session);
      final devices = session.hasPermission(HishabPermission.storeManage)
          ? await repo.listDevices(session)
          : const <DeviceEntity>[];
      final roles =
          (session.hasPermission(HishabPermission.roleManage) ||
              session.hasPermission(HishabPermission.staffView) ||
              session.hasPermission(HishabPermission.staffManage))
          ? await repo.listRoles(session)
          : const <RoleEntity>[];
      final staff = session.hasPermission(HishabPermission.staffView)
          ? await repo.listStaffUsers(session)
          : const <StaffUserEntity>[];
      final audits = session.hasPermission(HishabPermission.auditView)
          ? await repo.listAuditLogs(session, limit: 50)
          : const <AuditLogEntity>[];
      final activity = session.hasPermission(HishabPermission.auditView)
          ? await (await resolveWidgetProviderFuture(
              ref,
              reportingAnalyticsRepositoryProvider,
            )).listStaffActivityLogs(
              session: session,
              staffUserId: _activityStaffFilterId,
              actionFilter: _activityActionFilter,
              limit: 100,
            )
          : const <StaffActivityLogEntry>[];
      final license = await repo.evaluateBusinessLicense(session.business.id);

      if (mounted) {
        setState(() {
          _stores = stores;
          _devices = devices;
          _roles = roles;
          _staff = staff;
          _auditLogs = audits;
          _activityLogs = activity;
          _licenseEval = license;
          _loading = false;
        });
      }
    } on Object catch (err) {
      if (mounted) {
        setState(() {
          _error = err.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _openEditBusinessProfileModal(
    AuthenticatedStaffSession session,
  ) async {
    final updated = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).actionEditBusinessProfile,
      bodyBuilder: (_) =>
          _EditBusinessProfileFormBody(ref: ref, business: session.business),
    );
    if ((updated ?? false) && mounted) {
      await _loadAll();
      if (mounted) {
        showHishabSnackBar(context, message: 'Business profile updated.');
      }
    }
  }

  Future<void> _openEditDeviceModal(
    AuthenticatedStaffSession session,
    DeviceEntity device,
  ) async {
    if (_stores.isEmpty) {
      return;
    }
    final updated = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).actionRenameDevice,
      bodyBuilder: (_) => _EditDeviceFormBody(
        ref: ref,
        session: session,
        device: device,
        stores: _stores,
      ),
    );
    if ((updated ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
    }
  }

  Future<void> _connectGoogleFromSettings() async {
    if (_googleActionBusy) {
      return;
    }
    setState(() => _googleActionBusy = true);
    try {
      final notifier = ref.read(appSessionProvider.notifier);
      final profile = await notifier.promptGoogleSignIn();
      if (profile != null) {
        await notifier.linkGoogleProfile(profile);
        await _loadAll();
        if (mounted) {
          showHishabSnackBar(
            context,
            message: 'Linked Google account: ${profile.email}',
          );
        }
      }
    } on Object catch (err) {
      if (mounted) {
        showHishabSnackBar(context, message: err.toString(), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _googleActionBusy = false);
      }
    }
  }

  Future<void> _disconnectGoogleFromSettings() async {
    if (_googleActionBusy) {
      return;
    }
    setState(() => _googleActionBusy = true);
    try {
      await ref.read(appSessionProvider.notifier).unlinkGoogleAccount();
      await _loadAll();
    } on Object catch (err) {
      if (mounted) {
        showHishabSnackBar(context, message: err.toString(), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _googleActionBusy = false);
      }
    }
  }

  Future<void> _openAddStoreModal(AuthenticatedStaffSession session) async {
    final created = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).actionAddStore,
      bodyBuilder: (_) => _AddStoreFormBody(ref: ref, session: session),
    );
    if ((created ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
    }
  }

  Future<void> _openEditStoreModal(
    AuthenticatedStaffSession session,
    StoreEntity store,
  ) async {
    final updated = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: 'Edit Store · ${store.name}',
      bodyBuilder: (_) =>
          EditStoreFormBody(ref: ref, session: session, store: store),
    );
    if ((updated ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
    }
  }

  Future<void> _openEditStaffModal(
    AuthenticatedStaffSession session,
    StaffUserEntity staffUser,
  ) async {
    final updated = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: 'Edit Staff · ${staffUser.fullName}',
      bodyBuilder: (_) => EditStaffFormBody(
        ref: ref,
        session: session,
        staffUser: staffUser,
        roles: _roles,
        stores: _stores,
      ),
    );
    if ((updated ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
    }
  }

  Future<void> _openEditRolePermissionsModal(
    AuthenticatedStaffSession session,
    RoleEntity role,
  ) async {
    final updated = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: 'Edit Permissions · ${role.name}',
      subtitle:
          'Changes enforce immediately on all active staff with this role.',
      bodyBuilder: (_) =>
          EditRolePermissionsFormBody(ref: ref, session: session, role: role),
    );
    if ((updated ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
    }
  }

  Future<void> _openAddStaffModal(AuthenticatedStaffSession session) async {
    final assignableRoles = _roles
        .where(
          (r) =>
              session.role.systemRole == SystemRoleCode.owner ||
              r.code != SystemRoleCode.owner.code,
        )
        .toList();
    if (assignableRoles.isEmpty || _stores.isEmpty) {
      return;
    }

    final created = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).actionAddStaff,
      bodyBuilder: (_) => _AddStaffFormBody(
        ref: ref,
        session: session,
        assignableRoles: assignableRoles,
        stores: _stores,
      ),
    );
    if ((created ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
    }
  }

  Future<void> _openCustomRoleModal(AuthenticatedStaffSession session) async {
    final created = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).actionNewCustomRole,
      subtitle: 'Starts from Cashier baseline. business.ownership.transfer is permanently excluded.',
      bodyBuilder: (_) => _CustomRoleFormBody(ref: ref, session: session),
    );
    if ((created ?? false) && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openLicenseModal(AuthenticatedStaffSession session) async {
    final activated = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).actionActivateLicense,
      subtitle: 'Paste your offline-verifiable Ed25519 HBFLIC1 token.',
      bodyBuilder: (_) => _ActivateLicenseFormBody(ref: ref, session: session),
    );
    if ((activated ?? false) && mounted) {
      await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
      await _loadAll();
      if (mounted) {
        showHishabSnackBar(context, message: 'License activated cleanly.');
      }
    }
  }

  Future<void> _verifyAuditChain(AuthenticatedStaffSession session) async {
    try {
      final repo = await resolveWidgetProviderFuture(
        ref,
        tenancyAuthRepositoryProvider,
      );
      final res = await repo.verifyDeviceAuditIntegrity(session);
      final engine = await resolveWidgetProviderFuture(
        ref,
        localSyncEngineProvider,
      );
      final full = await engine.verifyLocalIntegrity(session);
      if (mounted) {
        setState(() {
          _auditVerification = res;
          _fullIntegrityReport = full;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(appSessionProvider).activeSession;
    final pad = HishabBreakpoints.pagePadding(
      HishabBreakpoints.tierOf(context),
    );

    if (session == null) {
      return const SizedBox.shrink();
    }

    final tabs = _permittedTabs(session);
    if (tabs.isEmpty) {
      return SingleChildScrollView(
        padding: EdgeInsets.all(pad),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: HishabErrorState(
              title: l10n.accessDeniedTitle,
              message: l10n.accessDeniedBody(
                session.role.name,
                HishabPermission.businessSettingsManage,
              ),
            ),
          ),
        ),
      );
    }

    if (!tabs.contains(_activeTab)) {
      _activeTab = tabs.first;
    }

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
              HishabCard(
                padding: const EdgeInsets.all(HishabSpacing.sm),
                child: Wrap(
                  spacing: HishabSpacing.xs,
                  runSpacing: HishabSpacing.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: HishabSpacing.xs,
                      runSpacing: HishabSpacing.xs,
                      children: [
                        for (final tab in tabs)
                          ChoiceChip(
                            label: Text(switch (tab) {
                              _SettingsTab.business => l10n.settingsTabBusiness,
                              _SettingsTab.staffRoles =>
                                l10n.settingsTabStaffRoles,
                              _SettingsTab.audit => l10n.settingsTabAudit,
                              _SettingsTab.license => l10n.settingsTabLicense,
                            }),
                            selected: _activeTab == tab,
                            selectedColor: context.hishabColors.primaryTint,
                            onSelected: (_) => setState(() => _activeTab = tab),
                          ),
                      ],
                    ),
                    HishabSecondaryButton(
                      label: 'Refresh',
                      icon: LucideIcons.refreshCw,
                      compact: true,
                      onPressed: _loadAll,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: HishabSpacing.md),
              if (_loading)
                const HishabLoadingState(
                  message: 'Loading local encrypted settings...',
                )
              else if (_error != null)
                HishabErrorState(
                  title: 'Failed to load settings',
                  message: _error!,
                  retryLabel: l10n.actionRetry,
                  onRetry: _loadAll,
                )
              else
                switch (_activeTab) {
                  _SettingsTab.business => _buildBusinessTab(context, session),
                  _SettingsTab.staffRoles => _buildStaffRolesTab(
                    context,
                    session,
                  ),
                  _SettingsTab.audit => _buildAuditTab(context, session),
                  _SettingsTab.license => _buildLicenseTab(context, session),
                },
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBusinessTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    session.business.name,
                    style: HishabTypography.sectionHeader,
                  ),
                  if (session.hasPermission(
                    HishabPermission.businessSettingsManage,
                  ))
                    HishabSecondaryButton(
                      label: l10n.actionEditBusinessProfile,
                      icon: LucideIcons.pencil,
                      compact: true,
                      onPressed: () => _openEditBusinessProfileModal(session),
                    ),
                ],
              ),
              const SizedBox(height: HishabSpacing.xs),
              Text(
                'Deployment: ${session.business.deploymentMode.code} · '
                'Currency: ${session.business.currencyCode} · '
                'Language: ${session.business.defaultLocale.toUpperCase()}',
                style: HishabTypography.captionMeta,
              ),
              if (session.business.phone != null ||
                  session.business.email != null ||
                  session.business.address != null) ...[
                const SizedBox(height: HishabSpacing.xxs),
                Text(
                  [
                    if (session.business.phone != null) session.business.phone!,
                    if (session.business.email != null) session.business.email!,
                    if (session.business.address != null)
                      session.business.address!,
                  ].join(' · '),
                  style: HishabTypography.captionMeta,
                ),
              ],
              const SizedBox(height: HishabSpacing.sm),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                children: [
                  for (final cat in BusinessCategory.values)
                    FilterChip(
                      label: Text(cat.displayName),
                      selected: session.business.categories.contains(cat),
                      selectedColor: colors.primaryTint,
                      onSelected:
                          session.hasPermission(
                            HishabPermission.businessSettingsManage,
                          )
                          ? (selected) async {
                              try {
                                final updated = Set<BusinessCategory>.from(
                                  session.business.categories,
                                );
                                if (selected) {
                                  updated.add(cat);
                                } else if (updated.length > 1) {
                                  updated.remove(cat);
                                }
                                final repo = await resolveWidgetProviderFuture(
                                  ref,
                                  tenancyAuthRepositoryProvider,
                                );
                                await repo.updateBusinessCategories(
                                  session: session,
                                  categories: updated.toList(),
                                );
                                await ref
                                    .read(appSessionProvider.notifier)
                                    .refreshSessionAndLicense();
                                await _loadAll();
                              } on Object catch (e) {
                                if (mounted) {
                                  showHishabSnackBar(
                                    this.context,
                                    message: '$e',
                                    isError: true,
                                  );
                                }
                              }
                            }
                          : null,
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.sectionConnectedGoogle,
                    style: HishabTypography.sectionHeader,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    session.staffUser.googleEmail ??
                        'Not connected (Local-only authentication)',
                    style: HishabTypography.captionMeta,
                  ),
                ],
              ),
              if (session.staffUser.googleEmail == null)
                HishabSecondaryButton(
                  label: l10n.actionConnectGoogle,
                  icon: LucideIcons.userCheck,
                  compact: true,
                  isLoading: _googleActionBusy,
                  onPressed: _connectGoogleFromSettings,
                )
              else
                HishabSecondaryButton(
                  label: l10n.actionDisconnect,
                  icon: LucideIcons.unlink,
                  compact: true,
                  isLoading: _googleActionBusy,
                  onPressed: _disconnectGoogleFromSettings,
                ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Stores / Branches (${_stores.length})',
                    style: HishabTypography.sectionHeader,
                  ),
                  if (session.hasPermission(HishabPermission.storeManage))
                    HishabPrimaryButton(
                      label: l10n.actionAddStore,
                      icon: LucideIcons.plus,
                      compact: true,
                      onPressed: () => _openAddStoreModal(session),
                    ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              for (int i = 0; i < _stores.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: HishabSpacing.xs,
                  ),
                  child: Wrap(
                    spacing: HishabSpacing.sm,
                    runSpacing: HishabSpacing.xs,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: HishabSpacing.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${_stores[i].name} (${_stores[i].code})',
                                style: HishabTypography.bodyStrong,
                              ),
                              if (_stores[i].isDefault)
                                const HishabStatusBadge(
                                  label: 'Default',
                                  tone: HishabStatusTone.primary,
                                ),
                              if (!_stores[i].isActive)
                                const HishabStatusBadge(
                                  label: 'Inactive',
                                  tone: HishabStatusTone.error,
                                ),
                            ],
                          ),
                          Text(
                            'Stock mode: ${_stores[i].offlineStockMode.code}',
                            style: HishabTypography.captionMeta,
                          ),
                        ],
                      ),
                      if (session.hasPermission(HishabPermission.storeManage))
                        Wrap(
                          spacing: HishabSpacing.xs,
                          children: [
                            HishabSecondaryButton(
                              label: 'Edit Store',
                              icon: LucideIcons.pencil,
                              compact: true,
                              onPressed: () =>
                                  _openEditStoreModal(session, _stores[i]),
                            ),
                            HishabSecondaryButton(
                              label:
                                  _stores[i].offlineStockMode ==
                                      OfflineStockMode.strict
                                  ? 'Switch to Allocated'
                                  : 'Switch to Strict',
                              compact: true,
                              onPressed: () async {
                                try {
                                  final next =
                                      _stores[i].offlineStockMode ==
                                          OfflineStockMode.strict
                                      ? OfflineStockMode.allocated
                                      : OfflineStockMode.strict;
                                  final repo =
                                      await resolveWidgetProviderFuture(
                                        ref,
                                        tenancyAuthRepositoryProvider,
                                      );
                                  await repo.updateStoreOfflineMode(
                                    session: session,
                                    storeId: _stores[i].id,
                                    mode: next,
                                  );
                                  await ref
                                      .read(appSessionProvider.notifier)
                                      .refreshSessionAndLicense();
                                  await _loadAll();
                                } on Object catch (e) {
                                  if (mounted) {
                                    showHishabSnackBar(
                                      this.context,
                                      message: '$e',
                                      isError: true,
                                    );
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                if (i < _stores.length - 1) const Divider(),
              ],
            ],
          ),
        ),
        if (session.hasPermission(HishabPermission.storeManage)) ...[
          const SizedBox(height: HishabSpacing.md),
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${l10n.sectionRegisteredDevices} (${_devices.length})',
                  style: HishabTypography.sectionHeader,
                ),
                const SizedBox(height: HishabSpacing.sm),
                for (int i = 0; i < _devices.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: HishabSpacing.xs,
                    ),
                    child: Wrap(
                      spacing: HishabSpacing.sm,
                      runSpacing: HishabSpacing.xs,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: HishabSpacing.xs,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _devices[i].deviceName,
                                  style: HishabTypography.bodyStrong,
                                ),
                                if (_devices[i].id == session.device.id)
                                  const HishabStatusBadge(
                                    label: 'Current',
                                    tone: HishabStatusTone.primary,
                                  ),
                                if (_devices[i].isRevoked)
                                  const HishabStatusBadge(
                                    label: 'Revoked',
                                    tone: HishabStatusTone.error,
                                  ),
                              ],
                            ),
                            Text(
                              'Platform: ${_devices[i].platform.code.toUpperCase()} · '
                              'Store: ${_stores.where((s) => s.id == _devices[i].storeId).firstOrNull?.name ?? _devices[i].storeId}',
                              style: HishabTypography.captionMeta,
                            ),
                          ],
                        ),
                        if (!_devices[i].isRevoked)
                          Wrap(
                            spacing: HishabSpacing.xs,
                            children: [
                              HishabSecondaryButton(
                                label: l10n.actionRenameDevice,
                                compact: true,
                                onPressed: () =>
                                    _openEditDeviceModal(session, _devices[i]),
                              ),
                              if (_devices[i].id != session.device.id)
                                HishabSecondaryButton(
                                  label: l10n.actionRevokeDevice,
                                  compact: true,
                                  onPressed: () async {
                                    final confirmed = await showHishabConfirmDialog(
                                      context: context,
                                      title: 'Revoke Device?',
                                      message:
                                          'Block "${_devices[i].deviceName}" from signing in to this business?',
                                      confirmLabel: l10n.actionRevokeDevice,
                                      cancelLabel: l10n.actionCancel,
                                      destructive: true,
                                    );
                                    if (confirmed) {
                                      try {
                                        final repo =
                                            await resolveWidgetProviderFuture(
                                              ref,
                                              tenancyAuthRepositoryProvider,
                                            );
                                        await repo.revokeDevice(
                                          session: session,
                                          targetDeviceId: _devices[i].id,
                                        );
                                        await _loadAll();
                                      } on Object catch (e) {
                                        if (mounted) {
                                          showHishabSnackBar(
                                            this.context,
                                            message: '$e',
                                            isError: true,
                                          );
                                        }
                                      }
                                    }
                                  },
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (i < _devices.length - 1) const Divider(),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStaffRolesTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final l10n = AppLocalizations.of(context);
    final rolesById = <String, RoleEntity>{for (final r in _roles) r.id: r};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Staff Members (${_staff.length})',
                    style: HishabTypography.sectionHeader,
                  ),
                  if (session.hasPermission(HishabPermission.staffManage))
                    HishabPrimaryButton(
                      label: l10n.actionAddStaff,
                      icon: LucideIcons.plus,
                      compact: true,
                      onPressed: () => _openAddStaffModal(session),
                    ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              HishabDataTable<StaffUserEntity>(
                items: _staff,
                mobileCardTitle: (u) => u.fullName,
                emptyTitle: 'No staff found',
                emptyMessage: 'Add staff members to grant scoped POS access.',
                columns: [
                  HishabColumn<StaffUserEntity>(
                    label: 'Name',
                    flex: 3,
                    cellBuilder: (_, u) => Text(
                      u.fullName,
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  HishabColumn<StaffUserEntity>(
                    label: 'Username',
                    flex: 2,
                    cellBuilder: (_, u) =>
                        Text(u.username, style: HishabTypography.bodyCompact),
                  ),
                  HishabColumn<StaffUserEntity>(
                    label: 'Role',
                    flex: 2,
                    cellBuilder: (_, u) => HishabStatusBadge(
                      label: rolesById[u.roleId]?.name ?? 'Role',
                      tone: HishabStatusTone.primary,
                    ),
                  ),
                  HishabColumn<StaffUserEntity>(
                    label: 'Stores',
                    flex: 3,
                    cellBuilder: (_, u) {
                      final label = u.canAccessAllStores
                          ? 'All Stores'
                          : u.assignedStoreIds
                                .map(
                                  (id) =>
                                      _stores
                                          .where((s) => s.id == id)
                                          .firstOrNull
                                          ?.code ??
                                      id,
                                )
                                .join(', ');
                      return Text(
                        label.isEmpty ? 'Default' : label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HishabTypography.captionMeta,
                      );
                    },
                  ),
                  HishabColumn<StaffUserEntity>(
                    label: 'Status / PIN',
                    flex: 2,
                    cellBuilder: (_, u) => Wrap(
                      spacing: 4,
                      children: [
                        HishabStatusBadge(
                          label: u.isActive ? 'Active' : 'Disabled',
                          tone: u.isActive
                              ? HishabStatusTone.success
                              : HishabStatusTone.error,
                        ),
                        if (u.hasPin)
                          const HishabStatusBadge(
                            label: 'PIN',
                            tone: HishabStatusTone.neutral,
                          ),
                      ],
                    ),
                  ),
                  if (session.hasPermission(HishabPermission.staffManage))
                    HishabColumn<StaffUserEntity>(
                      label: 'Manage',
                      flex: 2,
                      showInMobileCard: true,
                      cellBuilder: (_, u) => HishabSecondaryButton(
                        label: 'Edit Staff',
                        compact: true,
                        onPressed: () => _openEditStaffModal(session, u),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Roles & Capabilities (${_roles.length})',
                    style: HishabTypography.sectionHeader,
                  ),
                  if (session.hasPermission(HishabPermission.roleManage))
                    HishabSecondaryButton(
                      label: l10n.actionNewCustomRole,
                      icon: LucideIcons.plus,
                      compact: true,
                      onPressed: () => _openCustomRoleModal(session),
                    ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              for (int i = 0; i < _roles.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: HishabSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _roles[i].name,
                              style: HishabTypography.bodyStrong,
                            ),
                            Text(
                              '${_roles[i].permissions.length} permissions · ${_roles[i].isSystem ? 'System role' : 'Custom role'}',
                              style: HishabTypography.captionMeta,
                            ),
                          ],
                        ),
                      ),
                      Wrap(
                        spacing: HishabSpacing.xs,
                        children: [
                          HishabStatusBadge(
                            label: '${_roles[i].permissions.length} caps',
                            tone: HishabStatusTone.neutral,
                          ),
                          if (session.hasPermission(
                                HishabPermission.roleManage,
                              ) &&
                              _roles[i].code != SystemRoleCode.owner.code)
                            HishabSecondaryButton(
                              label: 'Permissions',
                              compact: true,
                              onPressed: () => _openEditRolePermissionsModal(
                                session,
                                _roles[i],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (i < _roles.length - 1) const Divider(),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAuditTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final l10n = AppLocalizations.of(context);
    final verification = _auditVerification;
    final fullIntegrity = _fullIntegrityReport;
    final syncRuntime = ref.watch(syncRuntimeProvider);
    final syncOverview = ref.watch(syncOverviewProvider).value;
    final outboxItems =
        ref.watch(syncOutboxListProvider).value ??
        const <SyncOutboxItemEntity>[];
    final conflicts =
        ref.watch(syncConflictsProvider).value ??
        const <SyncConflictRecordEntity>[];
    final colors = context.hishabColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Offline & Cloud Synchronization Center',
                        style: HishabTypography.sectionHeader,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Durable local queue, idempotency, conflict tracking & multi-device reconciliation.',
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
                      FilterChip(
                        avatar: Icon(
                          syncRuntime.isOnline
                              ? LucideIcons.wifi
                              : LucideIcons.wifiOff,
                          size: 14,
                        ),
                        label: Text(
                          syncRuntime.isOnline ? 'Online' : 'Offline Mode',
                        ),
                        selected: syncRuntime.isOnline,
                        onSelected: (v) async {
                          ref.read(syncRuntimeProvider.notifier).setOnline(v);
                          if (v && ref.read(syncTransportProvider) != null) {
                            await ref
                                .read(syncRuntimeProvider.notifier)
                                .syncNow();
                          }
                        },
                      ),
                      HishabSecondaryButton(
                        label:
                            session.business.deploymentMode ==
                                DeploymentMode.cloudSynced
                            ? 'Switch to Local-Only'
                            : 'Enable Cloud Sync',
                        compact: true,
                        onPressed: () async {
                          try {
                            final repo = await resolveWidgetProviderFuture(
                              ref,
                              tenancyAuthRepositoryProvider,
                            );
                            final nextMode =
                                session.business.deploymentMode ==
                                    DeploymentMode.cloudSynced
                                ? DeploymentMode.localOnly
                                : DeploymentMode.cloudSynced;
                            await repo.updateBusinessDeploymentMode(
                              session: session,
                              mode: nextMode,
                            );
                            await ref
                                .read(appSessionProvider.notifier)
                                .refreshSessionAndLicense();
                            await _loadAll();
                          } on Object catch (e) {
                            if (mounted) {
                              showHishabSnackBar(
                                this.context,
                                message: '$e',
                                isError: true,
                              );
                            }
                          }
                        },
                      ),
                      HishabPrimaryButton(
                        label: 'Sync Now',
                        icon: LucideIcons.cloudUpload,
                        compact: true,
                        isLoading: syncRuntime.isSyncing,
                        onPressed: ref.read(syncTransportProvider) == null
                            ? null
                            : () async {
                                await ref
                                    .read(syncRuntimeProvider.notifier)
                                    .syncNow();
                                await _loadAll();
                              },
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              if (syncOverview != null)
                Wrap(
                  spacing: HishabSpacing.sm,
                  runSpacing: HishabSpacing.xs,
                  children: [
                    HishabStatusBadge(
                      label: 'Pending: ${syncOverview.totalUnsyncedQueueCount}',
                      tone: syncOverview.totalUnsyncedQueueCount > 0
                          ? HishabStatusTone.warning
                          : HishabStatusTone.success,
                    ),
                    HishabStatusBadge(
                      label:
                          'Rejected/Conflict: ${syncOverview.unresolvedConflictCount}',
                      tone: syncOverview.unresolvedConflictCount > 0
                          ? HishabStatusTone.error
                          : HishabStatusTone.neutral,
                    ),
                    HishabStatusBadge(
                      label: 'Server Seq: ${syncOverview.lastSyncedServerSeq}',
                      tone: HishabStatusTone.neutral,
                    ),
                    HishabStatusBadge(
                      label: syncOverview.lastSuccessfulSyncAtMs != null
                          ? 'Last Sync: ${DateFormat('MM-dd HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(syncOverview.lastSuccessfulSyncAtMs!, isUtc: true).toLocal())}'
                          : 'Last Sync: Never',
                      tone: HishabStatusTone.primary,
                    ),
                    HishabStatusBadge(
                      label:
                          'Clock Offset: ${syncOverview.estimatedClockOffsetMs}ms',
                      tone: syncOverview.isClockSkewed
                          ? HishabStatusTone.warning
                          : HishabStatusTone.neutral,
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (conflicts.isNotEmpty) ...[
          const SizedBox(height: HishabSpacing.md),
          HishabCard(
            borderColor: colors.error.withValues(alpha: 0.35),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Conflicts & Rejected Transactions (${conflicts.length})',
                  style: HishabTypography.sectionHeader,
                ),
                const SizedBox(height: HishabSpacing.xs),
                for (final c in conflicts) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${c.operationType} · ${c.conflictType.displayName}',
                              style: HishabTypography.bodyStrong,
                            ),
                            Text(
                              c.reason,
                              style: HishabTypography.captionMeta.copyWith(
                                color: colors.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (c.resolutionStatus ==
                          SyncConflictResolutionStatus.unresolved)
                        HishabSecondaryButton(
                          label: 'Acknowledge',
                          compact: true,
                          onPressed: () async {
                            try {
                              final engine = await resolveWidgetProviderFuture(
                                ref,
                                localSyncEngineProvider,
                              );
                              await engine.acknowledgeConflict(
                                session: session,
                                conflictId: c.id,
                              );
                              ref
                                  .read(syncRuntimeProvider.notifier)
                                  .notifyLocalOutboxChanged();
                            } on Object catch (e) {
                              if (mounted) {
                                showHishabSnackBar(
                                  this.context,
                                  message: '$e',
                                  isError: true,
                                );
                              }
                            }
                          },
                        )
                      else
                        HishabStatusBadge(
                          label: c.resolutionStatus.displayName,
                          tone: HishabStatusTone.neutral,
                        ),
                    ],
                  ),
                  const Divider(),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Durable Outbox Queue (${outboxItems.length})',
                style: HishabTypography.sectionHeader,
              ),
              const SizedBox(height: HishabSpacing.xs),
              if (outboxItems.isEmpty)
                Text('Outbox is empty.', style: HishabTypography.captionMeta)
              else
                for (final item in outboxItems.take(15))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '#${item.localSeq} ${item.operationType} (${item.entityType})',
                            style: HishabTypography.bodyCompact,
                          ),
                        ),
                        HishabStatusBadge(
                          label:
                              '${item.status.displayName}${item.attemptCount > 0 ? ' · Retry ${item.attemptCount}' : ''}',
                          tone: item.status == SyncOutboxStatus.acked
                              ? HishabStatusTone.success
                              : (item.status == SyncOutboxStatus.rejected ||
                                        item.status == SyncOutboxStatus.conflict
                                    ? HishabStatusTone.error
                                    : HishabStatusTone.warning),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Hash-Chained Audit Log (${_auditLogs.length})',
                    style: HishabTypography.sectionHeader,
                  ),
                  HishabPrimaryButton(
                    label: l10n.actionVerifyAuditChain,
                    icon: LucideIcons.shieldCheck,
                    compact: true,
                    onPressed: () => _verifyAuditChain(session),
                  ),
                ],
              ),
              if (verification != null) ...[
                const SizedBox(height: HishabSpacing.sm),
                Wrap(
                  spacing: HishabSpacing.xs,
                  runSpacing: HishabSpacing.xs,
                  children: [
                    HishabStatusBadge(
                      label: verification.isValid
                          ? 'Integrity verified (${verification.checkedCount} chained records)'
                          : 'TAMPER DETECTED: ${verification.failureReason}',
                      tone: verification.isValid
                          ? HishabStatusTone.success
                          : HishabStatusTone.error,
                      icon: verification.isValid
                          ? LucideIcons.circleCheck
                          : LucideIcons.triangleAlert,
                    ),
                    if (fullIntegrity != null)
                      HishabStatusBadge(
                        label: fullIntegrity.stockLedgerValid
                            ? 'Stock Ledger Verified (${fullIntegrity.checkedBalanceCount} balances)'
                            : 'Stock Mismatch (${fullIntegrity.stockMismatches.length})',
                        tone: fullIntegrity.stockLedgerValid
                            ? HishabStatusTone.success
                            : HishabStatusTone.error,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: HishabSpacing.sm),
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                children: [
                  SizedBox(
                    width: 220,
                    child: HishabDropdownField<String?>(
                      label: 'Filter by Staff',
                      value: _activityStaffFilterId,
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Staff Members'),
                        ),
                        ..._staff.map(
                          (u) => DropdownMenuItem<String?>(
                            value: u.id,
                            child: Text(u.fullName),
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        setState(() => _activityStaffFilterId = v);
                        _loadAll();
                      },
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: HishabSearchField(
                      controller: _activitySearchCtrl,
                      hintText: 'Filter action (e.g. SALE, STAFF, DENIED)',
                      onChanged: (val) {
                        _activityActionFilter = val;
                        _loadAll();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              HishabDataTable<StaffActivityLogEntry>(
                items: _activityLogs,
                mobileCardTitle: (a) => '${a.actionCode} · ${a.actorName}',
                emptyTitle: 'No activity events',
                emptyMessage:
                    'Staff activity events appear as actions are recorded.',
                columns: [
                  HishabColumn<StaffActivityLogEntry>(
                    label: 'Staff',
                    flex: 2,
                    cellBuilder: (_, a) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          a.actorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HishabTypography.bodyCompact.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          a.actorRoleName,
                          style: HishabTypography.captionMeta,
                        ),
                      ],
                    ),
                  ),
                  HishabColumn<StaffActivityLogEntry>(
                    label: 'Action',
                    flex: 3,
                    cellBuilder: (_, a) => Text(
                      a.actionCode,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  HishabColumn<StaffActivityLogEntry>(
                    label: 'Store / Entity',
                    flex: 2,
                    cellBuilder: (_, a) => Text(
                      '${a.storeName ?? 'Global'} · ${a.entityType}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HishabTypography.captionMeta,
                    ),
                  ),
                  HishabColumn<StaffActivityLogEntry>(
                    label: 'Time (UTC)',
                    flex: 2,
                    cellBuilder: (_, a) => Text(
                      DateFormat('MM-dd HH:mm:ss').format(
                        DateTime.fromMillisecondsSinceEpoch(
                          a.createdAtMs,
                          isUtc: true,
                        ),
                      ),
                      style: HishabTypography.numericCell,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLicenseTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final l10n = AppLocalizations.of(context);
    final eval = _licenseEval;

    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.sm,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Commercial Software License',
                style: HishabTypography.sectionHeader,
              ),
              HishabPrimaryButton(
                label: l10n.actionActivateLicense,
                icon: LucideIcons.shieldCheck,
                compact: true,
                onPressed: () => _openLicenseModal(session),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.md),
          if (eval != null) ...[
            HishabStatusBadge(
              label:
                  '${eval.claims.tier.displayName} · ${eval.status.name.toUpperCase()}',
              tone: eval.isOperationalWriteAllowed
                  ? HishabStatusTone.success
                  : HishabStatusTone.warning,
            ),
            const SizedBox(height: HishabSpacing.sm),
            Text(
              'Bound Business ID: ${eval.claims.businessId}',
              style: HishabTypography.bodyCompact,
            ),
            Text(
              'Limits: ${eval.claims.maxStores} store(s), ${eval.claims.maxDevices} device(s)',
              style: HishabTypography.bodyCompact,
            ),
            const SizedBox(height: HishabSpacing.sm),
            Text(
              'Data Ownership Guarantee: Reading records, reports, and exporting backups remain permanently accessible offline regardless of license expiry.',
              style: HishabTypography.captionMeta,
            ),
          ],
          if (session.hasPermission(HishabPermission.backupCreateRestore)) ...[
            const SizedBox(height: HishabSpacing.md),
            const Divider(),
            const SizedBox(height: HishabSpacing.sm),
            Text(
              'Encrypted Local Backup & Restore',
              style: HishabTypography.bodyStrong,
            ),
            const SizedBox(height: HishabSpacing.xs),
            Wrap(
              spacing: HishabSpacing.xs,
              runSpacing: HishabSpacing.xs,
              children: [
                HishabSecondaryButton(
                  label: 'Export Backup (.hbfbak)',
                  icon: LucideIcons.download,
                  compact: true,
                  onPressed: () => _openBackupExportFlow(session),
                ),
                HishabSecondaryButton(
                  label: 'Verify & Restore Backup',
                  icon: LucideIcons.upload,
                  compact: true,
                  onPressed: () => _openBackupRestoreFlow(session),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openBackupExportFlow(AuthenticatedStaffSession session) async {
    final pass = await showHishabAdaptiveSheetOrDialog<String>(
      context: context,
      title: 'Export Encrypted Business Backup',
      subtitle:
          'Exports AES-256-GCM encrypted, SHA-256 verified business records.',
      bodyBuilder: (ctx) => _BackupPassphraseFormBody(
        modalCtx: ctx,
        confirmLabel: 'Choose Destination & Export',
      ),
    );
    if (pass == null || !mounted) return;
    try {
      final backupRepo = await resolveWidgetProviderFuture(
        ref,
        backupRestoreRepositoryProvider,
      );
      final encoded = await backupRepo.exportEncryptedBackupJson(
        session: session,
        passphrase: pass.trim().isEmpty ? null : pass.trim(),
      );
      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save HishabFlow Encrypted Backup',
        fileName: 'hishabflow_backup_$stamp.hbfbak',
        bytes: utf8.encode(encoded),
      );
      if (mounted) {
        showHishabSnackBar(
          context,
          message: saved != null
              ? 'Encrypted backup exported cleanly.'
              : 'Backup export cancelled.',
        );
        await _loadAll();
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
    }
  }

  Future<void> _openBackupRestoreFlow(AuthenticatedStaffSession session) async {
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Select HishabFlow Backup (.hbfbak)',
        type: FileType.any,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      final raw = utf8.decode(bytes);
      if (!mounted) return;

      final pass = await showHishabAdaptiveSheetOrDialog<String>(
        context: context,
        title: 'Verify & Restore Backup',
        subtitle: 'Enter backup passphrase if encrypted with one, or leave blank for device vault key. Replaces current business data atomically.',
        bodyBuilder: (ctx) => _BackupPassphraseFormBody(
          modalCtx: ctx,
          confirmLabel: 'Verify & Restore Now',
          destructive: true,
        ),
      );
      if (pass == null || !mounted) return;

      final backupRepo = await resolveWidgetProviderFuture(
        ref,
        backupRestoreRepositoryProvider,
      );
      final outcome = await backupRepo.restoreBackupFromJson(
        session: session,
        rawEnvelope: raw,
        passphrase: pass.trim().isEmpty ? null : pass.trim(),
      );
      if (mounted) {
        await ref.read(appSessionProvider.notifier).refreshSessionAndLicense();
        await _loadAll();
        if (mounted) {
          showHishabSnackBar(
            context,
            message:
                'Restored ${outcome.restoredRowCount} rows across ${outcome.restoredTableCount} tables cleanly.',
          );
        }
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
    }
  }
}

class _AddStoreFormBody extends StatefulWidget {
  const _AddStoreFormBody({required this.ref, required this.session});

  final WidgetRef ref;
  final AuthenticatedStaffSession session;

  @override
  State<_AddStoreFormBody> createState() => _AddStoreFormBodyState();
}

class _AddStoreFormBodyState extends State<_AddStoreFormBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  OfflineStockMode _stockMode = OfflineStockMode.strict;
  bool _submitting = false;
  String? _modalErr;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.createStore(
        session: widget.session,
        name: _nameCtrl.text,
        code: _codeCtrl.text,
        address: _addrCtrl.text,
        offlineStockMode: _stockMode,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalErr = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalErr != null) ...[
            Text(
              _modalErr!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Store Name',
            controller: _nameCtrl,
            validator: HishabValidators.requiredText('Store name required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Branch Code',
            hintText: 'e.g. UTR-02',
            controller: _codeCtrl,
            validator: HishabValidators.skuCode(),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(label: 'Address (Optional)', controller: _addrCtrl),
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<OfflineStockMode>(
            label: 'Offline Stock Policy',
            value: _stockMode,
            items: const [
              DropdownMenuItem(
                value: OfflineStockMode.strict,
                child: Text('Strict Stock Mode'),
              ),
              DropdownMenuItem(
                value: OfflineStockMode.allocated,
                child: Text('Allocated Offline Stock Mode'),
              ),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() => _stockMode = v);
              }
            },
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Create Store',
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddStaffFormBody extends StatefulWidget {
  const _AddStaffFormBody({
    required this.ref,
    required this.session,
    required this.assignableRoles,
    required this.stores,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<RoleEntity> assignableRoles;
  final List<StoreEntity> stores;

  @override
  State<_AddStaffFormBody> createState() => _AddStaffFormBodyState();
}

class _AddStaffFormBodyState extends State<_AddStaffFormBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  late String _selectedRoleId;
  late String _selectedStoreId;
  bool _submitting = false;
  String? _modalErr;

  @override
  void initState() {
    super.initState();
    _selectedRoleId = widget.assignableRoles
        .firstWhere(
          (r) => r.code == SystemRoleCode.cashier.code,
          orElse: () => widget.assignableRoles.first,
        )
        .id;
    _selectedStoreId = widget.session.activeStore.id;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.createStaffUser(
        session: widget.session,
        fullName: _nameCtrl.text,
        username: _userCtrl.text,
        password: _passCtrl.text,
        pin: _pinCtrl.text.trim(),
        roleId: _selectedRoleId,
        storeIds: <String>[_selectedStoreId],
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalErr = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalErr != null) ...[
            Text(
              _modalErr!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Full Name',
            controller: _nameCtrl,
            validator: HishabValidators.requiredText('Full name is required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Username',
            controller: _userCtrl,
            validator: HishabValidators.minLength(3, 'Minimum 3 characters'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          TextFormField(
            controller: _passCtrl,
            obscureText: true,
            validator: HishabValidators.minLength(6, 'Minimum 6 characters'),
            decoration: const InputDecoration(labelText: 'Password'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Fast POS PIN (4–6 digits, optional)',
            controller: _pinCtrl,
            keyboardType: TextInputType.number,
            tabularNumbers: true,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<String>(
            label: 'Role',
            value: _selectedRoleId,
            items: [
              for (final r in widget.assignableRoles)
                DropdownMenuItem(value: r.id, child: Text(r.name)),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() => _selectedRoleId = v);
              }
            },
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<String>(
            label: 'Assigned Store',
            value: _selectedStoreId,
            items: [
              for (final s in widget.stores)
                DropdownMenuItem(value: s.id, child: Text(s.name)),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() => _selectedStoreId = v);
              }
            },
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Save Staff',
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomRoleFormBody extends StatefulWidget {
  const _CustomRoleFormBody({required this.ref, required this.session});

  final WidgetRef ref;
  final AuthenticatedStaffSession session;

  @override
  State<_CustomRoleFormBody> createState() => _CustomRoleFormBodyState();
}

class _CustomRoleFormBodyState extends State<_CustomRoleFormBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final Set<String> _selectedPerms = Set<String>.from(
    RolePermissionDefaults.cashierPermissions,
  );
  bool _submitting = false;
  String? _modalErr;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.createCustomRole(
        session: widget.session,
        name: _nameCtrl.text,
        permissions: _selectedPerms,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalErr = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalErr != null) ...[
            Text(
              _modalErr!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Custom Role Name',
            hintText: 'e.g. Floor Supervisor',
            controller: _nameCtrl,
            validator: HishabValidators.requiredText('Role name required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final perm in HishabPermission.all)
                    if (perm != HishabPermission.businessOwnershipTransfer)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _selectedPerms.contains(perm),
                        title: Text(perm, style: HishabTypography.bodyCompact),
                        onChanged: (checked) {
                          setState(() {
                            if (checked ?? false) {
                              _selectedPerms.add(perm);
                            } else {
                              _selectedPerms.remove(perm);
                            }
                          });
                        },
                      ),
                ],
              ),
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Create Role',
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActivateLicenseFormBody extends StatefulWidget {
  const _ActivateLicenseFormBody({required this.ref, required this.session});

  final WidgetRef ref;
  final AuthenticatedStaffSession session;

  @override
  State<_ActivateLicenseFormBody> createState() =>
      _ActivateLicenseFormBodyState();
}

class _ActivateLicenseFormBodyState extends State<_ActivateLicenseFormBody> {
  final _formKey = GlobalKey<FormState>();
  final _tokenCtrl = TextEditingController();
  bool _submitting = false;
  String? _modalErr;

  @override
  void dispose() {
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.activateLicenseToken(
        session: widget.session,
        tokenString: _tokenCtrl.text,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalErr = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalErr != null) ...[
            Text(
              _modalErr!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Signed License Key',
            hintText: 'HBFLIC1.<payload>.<signature>',
            controller: _tokenCtrl,
            maxLines: 3,
            validator: HishabValidators.requiredText('License key is required'),
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Verify & Activate',
                icon: LucideIcons.shieldCheck,
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditBusinessProfileFormBody extends StatefulWidget {
  const _EditBusinessProfileFormBody({
    required this.ref,
    required this.business,
  });

  final WidgetRef ref;
  final BusinessEntity business;

  @override
  State<_EditBusinessProfileFormBody> createState() =>
      _EditBusinessProfileFormBodyState();
}

class _EditBusinessProfileFormBodyState
    extends State<_EditBusinessProfileFormBody> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _legalCtrl;
  late final TextEditingController _binCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addrCtrl;
  late Set<BusinessCategory> _categories;
  late String _currencyCode;
  late String _localeCode;
  bool _submitting = false;
  String? _modalErr;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.business.name);
    _legalCtrl = TextEditingController(text: widget.business.legalName ?? '');
    _binCtrl = TextEditingController(text: widget.business.binVatNumber ?? '');
    _phoneCtrl = TextEditingController(text: widget.business.phone ?? '');
    _emailCtrl = TextEditingController(text: widget.business.email ?? '');
    _addrCtrl = TextEditingController(text: widget.business.address ?? '');
    _categories = Set<BusinessCategory>.from(widget.business.categories);
    _currencyCode = widget.business.currencyCode;
    _localeCode = widget.business.defaultLocale;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _legalCtrl.dispose();
    _binCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      await widget.ref
          .read(appSessionProvider.notifier)
          .updateBusinessProfile(
            name: _nameCtrl.text,
            legalName: _legalCtrl.text,
            binVatNumber: _binCtrl.text,
            phone: _phoneCtrl.text,
            email: _emailCtrl.text,
            address: _addrCtrl.text,
            categories: _categories.toList(),
            currencyCode: _currencyCode,
            defaultLocale: _localeCode,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalErr = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalErr != null) ...[
            Text(
              _modalErr!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: l10n.fieldBusinessName,
            controller: _nameCtrl,
            validator: HishabValidators.requiredText(
              'Business name is required',
            ),
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(label: l10n.fieldLegalName, controller: _legalCtrl),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: l10n.fieldBinNumber,
            controller: _binCtrl,
            tabularNumbers: true,
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: l10n.fieldBusinessPhoneOptional,
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            tabularNumbers: true,
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: l10n.fieldBusinessEmailOptional,
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: l10n.fieldBusinessAddressOptional,
            controller: _addrCtrl,
          ),
          const SizedBox(height: HishabSpacing.xs),
          LayoutBuilder(
            builder: (context, constraints) {
              final currencyField = HishabDropdownField<String>(
                label: l10n.fieldCurrency,
                value: _currencyCode,
                items: [
                  for (final c in RegionalCurrency.values)
                    DropdownMenuItem<String>(
                      value: c.code,
                      child: Text(c.code, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _currencyCode = v);
                  }
                },
              );
              final localeField = HishabDropdownField<String>(
                label: l10n.fieldLanguage,
                value: _localeCode == 'bn' ? 'bn' : 'en',
                items: [
                  DropdownMenuItem<String>(
                    value: 'en',
                    child: Text(l10n.languageEnglish),
                  ),
                  DropdownMenuItem<String>(
                    value: 'bn',
                    child: Text(l10n.languageBangla),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _localeCode = v);
                  }
                },
              );
              if (constraints.maxWidth >= 340) {
                return Row(
                  children: [
                    Expanded(child: currencyField),
                    const SizedBox(width: HishabSpacing.xs),
                    Expanded(child: localeField),
                  ],
                );
              }
              return Column(
                children: [
                  currencyField,
                  const SizedBox(height: HishabSpacing.xs),
                  localeField,
                ],
              );
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            children: [
              for (final cat in BusinessCategory.values)
                FilterChip(
                  label: Text(cat.displayName),
                  selected: _categories.contains(cat),
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _categories.add(cat);
                      } else if (_categories.length > 1) {
                        _categories.remove(cat);
                      }
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Save Changes',
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditDeviceFormBody extends StatefulWidget {
  const _EditDeviceFormBody({
    required this.ref,
    required this.session,
    required this.device,
    required this.stores,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final DeviceEntity device;
  final List<StoreEntity> stores;

  @override
  State<_EditDeviceFormBody> createState() => _EditDeviceFormBodyState();
}

class _EditDeviceFormBodyState extends State<_EditDeviceFormBody> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late String _storeId;
  bool _submitting = false;
  String? _modalErr;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.device.deviceName);
    _storeId = widget.stores.any((s) => s.id == widget.device.storeId)
        ? widget.device.storeId
        : widget.stores.first.id;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.registerOrUpdateDevice(
        session: widget.session,
        deviceId: widget.device.id,
        deviceName: _nameCtrl.text,
        storeId: _storeId,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalErr = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalErr != null) ...[
            Text(
              _modalErr!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Terminal / Device Name',
            controller: _nameCtrl,
            validator: HishabValidators.requiredText('Device name is required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<String>(
            label: 'Assigned Store',
            value: _storeId,
            items: [
              for (final s in widget.stores)
                DropdownMenuItem(value: s.id, child: Text(s.name)),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() => _storeId = v);
              }
            },
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Save Device',
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BackupPassphraseFormBody extends StatefulWidget {
  const _BackupPassphraseFormBody({
    required this.modalCtx,
    required this.confirmLabel,
    this.destructive = false,
  });

  final BuildContext modalCtx;
  final String confirmLabel;
  final bool destructive;

  @override
  State<_BackupPassphraseFormBody> createState() =>
      _BackupPassphraseFormBodyState();
}

class _BackupPassphraseFormBodyState extends State<_BackupPassphraseFormBody> {
  final _passCtrl = TextEditingController();

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: _passCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Backup Passphrase (Optional)',
            hintText: 'Leave blank to use local hardware vault key',
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(widget.modalCtx).pop(),
            ),
            const SizedBox(width: HishabSpacing.xs),
            if (widget.destructive)
              HishabDangerButton(
                label: widget.confirmLabel,
                icon: LucideIcons.upload,
                onPressed: () =>
                    Navigator.of(widget.modalCtx).pop(_passCtrl.text),
              )
            else
              HishabPrimaryButton(
                label: widget.confirmLabel,
                icon: LucideIcons.download,
                onPressed: () =>
                    Navigator.of(widget.modalCtx).pop(_passCtrl.text),
              ),
          ],
        ),
      ],
    );
  }
}
