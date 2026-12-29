import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';

class EditStoreFormBody extends StatefulWidget {
  const EditStoreFormBody({
    super.key,
    required this.ref,
    required this.session,
    required this.store,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final StoreEntity store;

  @override
  State<EditStoreFormBody> createState() => _EditStoreFormBodyState();
}

class _EditStoreFormBodyState extends State<EditStoreFormBody> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _addrCtrl;
  late final TextEditingController _phoneCtrl;
  late OfflineStockMode _stockMode;
  late bool _isActive;
  bool _submitting = false;
  String? _modalErr;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.store.name);
    _codeCtrl = TextEditingController(text: widget.store.code);
    _addrCtrl = TextEditingController(text: widget.store.address ?? '');
    _phoneCtrl = TextEditingController(text: widget.store.phone ?? '');
    _stockMode = widget.store.offlineStockMode;
    _isActive = widget.store.isActive;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _addrCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.updateStore(
        session: widget.session,
        storeId: widget.store.id,
        name: _nameCtrl.text,
        code: _codeCtrl.text,
        address: _addrCtrl.text,
        phone: _phoneCtrl.text,
        offlineStockMode: _stockMode,
        isActive: _isActive,
      );
      if (mounted) Navigator.of(context).pop(true);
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
            validator: HishabValidators.requiredText('Store name is required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Branch Code',
            controller: _codeCtrl,
            validator: HishabValidators.skuCode(),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(label: 'Address (Optional)', controller: _addrCtrl),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Phone (Optional)',
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            tabularNumbers: true,
          ),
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
              if (v != null) setState(() => _stockMode = v);
            },
          ),
          if (!widget.store.isDefault)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Store Active'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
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
                label: 'Save Store',
                icon: LucideIcons.check,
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

class EditStaffFormBody extends StatefulWidget {
  const EditStaffFormBody({
    super.key,
    required this.ref,
    required this.session,
    required this.staffUser,
    required this.roles,
    required this.stores,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final StaffUserEntity staffUser;
  final List<RoleEntity> roles;
  final List<StoreEntity> stores;

  @override
  State<EditStaffFormBody> createState() => _EditStaffFormBodyState();
}

class _EditStaffFormBodyState extends State<EditStaffFormBody> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  final _newPassCtrl = TextEditingController();
  final _newPinCtrl = TextEditingController();

  late String _roleId;
  late Set<String> _assignedStoreIds;
  late bool _allStores;
  late bool _isActive;
  bool _clearPinLockout = false;
  bool _submitting = false;
  String? _modalErr;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.staffUser.fullName);
    _phoneCtrl = TextEditingController(text: widget.staffUser.phone ?? '');
    _roleId = widget.roles.any((r) => r.id == widget.staffUser.roleId)
        ? widget.staffUser.roleId
        : widget.roles.first.id;
    _assignedStoreIds = Set<String>.from(widget.staffUser.assignedStoreIds);
    if (_assignedStoreIds.isEmpty && widget.stores.isNotEmpty) {
      _assignedStoreIds.add(widget.stores.first.id);
    }
    _allStores = widget.staffUser.canAccessAllStores;
    _isActive = widget.staffUser.isActive;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _newPassCtrl.dispose();
    _newPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.updateStaffUser(
        session: widget.session,
        staffUserId: widget.staffUser.id,
        fullName: _nameCtrl.text,
        phone: _phoneCtrl.text,
        roleId: _roleId,
        storeIds: _assignedStoreIds.toList(),
        canAccessAllStores: _allStores,
        isActive: _isActive,
        newPassword: _newPassCtrl.text.trim().isEmpty
            ? null
            : _newPassCtrl.text.trim(),
        newPin: _newPinCtrl.text.trim().isEmpty
            ? null
            : _newPinCtrl.text.trim(),
        clearPinLockout: _clearPinLockout,
      );
      if (mounted) Navigator.of(context).pop(true);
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
    final targetRole = widget.roles
        .where((r) => r.id == widget.staffUser.roleId)
        .firstOrNull;
    final isOwnerUser = targetRole?.code == SystemRoleCode.owner.code;
    final isCallerOwner =
        widget.session.role.systemRole == SystemRoleCode.owner;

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
            validator: HishabValidators.requiredText('Full name required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Phone (Optional)',
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            tabularNumbers: true,
          ),
          const SizedBox(height: HishabSpacing.sm),
          if (!isOwnerUser)
            HishabDropdownField<String>(
              label: 'Assigned Role',
              value: _roleId,
              items: [
                for (final r in widget.roles)
                  if (isCallerOwner ||
                      (r.code != SystemRoleCode.owner.code &&
                          r.code != SystemRoleCode.admin.code))
                    DropdownMenuItem(value: r.id, child: Text(r.name)),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _roleId = v);
              },
            ),
          if (isCallerOwner ||
              widget.session.role.systemRole == SystemRoleCode.admin)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Can Access All Business Stores'),
              value: _allStores,
              onChanged: (v) => setState(() => _allStores = v ?? false),
            ),
          if (!_allStores) ...[
            const SizedBox(height: HishabSpacing.xs),
            Text('Store Assignments', style: HishabTypography.captionMeta),
            for (final st in widget.stores)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${st.name} (${st.code})'),
                value: _assignedStoreIds.contains(st.id),
                onChanged: (v) {
                  setState(() {
                    if (v ?? false) {
                      _assignedStoreIds.add(st.id);
                    } else if (_assignedStoreIds.length > 1) {
                      _assignedStoreIds.remove(st.id);
                    }
                  });
                },
              ),
          ],
          const SizedBox(height: HishabSpacing.xs),
          TextFormField(
            controller: _newPassCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Reset Password (leave blank to keep current)',
            ),
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: 'Reset PIN (4–6 digits, leave blank to keep)',
            controller: _newPinCtrl,
            keyboardType: TextInputType.number,
            tabularNumbers: true,
          ),
          if (!isOwnerUser &&
              widget.staffUser.id != widget.session.staffUser.id)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Account Active'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
          if (widget.staffUser.pinFailedAttempts > 0 ||
              widget.staffUser.pinLockedUntilMs != null)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Clear PIN Lockout / Failed Attempts'),
              value: _clearPinLockout,
              onChanged: (v) => setState(() => _clearPinLockout = v ?? false),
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
                label: 'Update Staff',
                icon: LucideIcons.check,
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

class EditRolePermissionsFormBody extends StatefulWidget {
  const EditRolePermissionsFormBody({
    super.key,
    required this.ref,
    required this.session,
    required this.role,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final RoleEntity role;

  @override
  State<EditRolePermissionsFormBody> createState() =>
      _EditRolePermissionsFormBodyState();
}

class _EditRolePermissionsFormBodyState
    extends State<EditRolePermissionsFormBody> {
  late final Set<String> _selectedPerms;
  bool _submitting = false;
  String? _modalErr;

  @override
  void initState() {
    super.initState();
    _selectedPerms = Set<String>.from(widget.role.permissions);
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _modalErr = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      await repo.updateRolePermissions(
        session: widget.session,
        roleId: widget.role.id,
        permissions: _selectedPerms,
      );
      if (mounted) Navigator.of(context).pop(true);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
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
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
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
              label: 'Save Permissions',
              icon: LucideIcons.shieldCheck,
              isLoading: _submitting,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}
