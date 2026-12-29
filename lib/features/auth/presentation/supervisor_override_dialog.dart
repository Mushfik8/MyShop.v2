import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/state/app_database_provider.dart';

/// Prompts a Manager/Admin/Owner to authorize a single restricted action
/// (e.g. POS void/return) without elevating the active Cashier session.
Future<StaffUserEntity?> showSupervisorOverrideDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession currentSession,
  required String requiredPermission,
  required String actionTitle,
}) {
  return showHishabAdaptiveSheetOrDialog<StaffUserEntity>(
    context: context,
    title: 'Supervisor Authorization Required',
    subtitle: '$actionTitle requires "$requiredPermission".',
    bodyBuilder: (_) => _SupervisorOverrideFormBody(
      ref: ref,
      currentSession: currentSession,
      requiredPermission: requiredPermission,
    ),
  );
}

class _SupervisorOverrideFormBody extends StatefulWidget {
  const _SupervisorOverrideFormBody({
    required this.ref,
    required this.currentSession,
    required this.requiredPermission,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession currentSession;
  final String requiredPermission;

  @override
  State<_SupervisorOverrideFormBody> createState() =>
      _SupervisorOverrideFormBodyState();
}

class _SupervisorOverrideFormBodyState
    extends State<_SupervisorOverrideFormBody> {
  final _formKey = GlobalKey<FormState>();
  final _userCtrl = TextEditingController();
  final _secretCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();
  bool _loading = false;
  String? _errorMsg;

  @override
  void dispose() {
    _userCtrl.dispose();
    _secretCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _loading = true;
      _errorMsg = null;
    });
    try {
      final repo = await resolveWidgetProviderFuture(
        widget.ref,
        tenancyAuthRepositoryProvider,
      );
      final supervisor = await repo.verifySupervisorOverride(
        currentSession: widget.currentSession,
        supervisorUsername: _userCtrl.text,
        secretPinOrPassword: _secretCtrl.text,
        requiredPermission: widget.requiredPermission,
        reason: _reasonCtrl.text,
      );
      if (mounted) {
        Navigator.of(context).pop(supervisor);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _errorMsg = error.toString();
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
          if (_errorMsg != null) ...[
            Text(
              _errorMsg!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Supervisor Username',
            controller: _userCtrl,
            validator: HishabValidators.requiredText(
              'Supervisor username is required',
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
          TextFormField(
            controller: _secretCtrl,
            obscureText: true,
            validator: HishabValidators.requiredText(
              'Supervisor PIN or password is required',
            ),
            decoration: const InputDecoration(
              labelText: 'Supervisor PIN or Password',
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Audit Reason',
            controller: _reasonCtrl,
            validator: HishabValidators.minLength(
              4,
              'Enter a clear audit reason',
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Authorize Once',
                icon: LucideIcons.shieldCheck,
                isLoading: _loading,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
