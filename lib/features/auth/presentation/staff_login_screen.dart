import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router/app_routes.dart';
import '../../../core/design_system/design_system.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/state/app_session_provider.dart';

enum _LoginMode { pin, password }

class StaffLoginScreen extends ConsumerStatefulWidget {
  const StaffLoginScreen({super.key});

  @override
  ConsumerState<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends ConsumerState<StaffLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();

  _LoginMode _mode = _LoginMode.pin;
  String? _selectedStaffId;
  bool _submitting = false;
  bool _googleSigningIn = false;
  String? _errorMessage;

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _signInWithGoogle() async {
    if (_submitting || _googleSigningIn) {
      return;
    }
    setState(() {
      _googleSigningIn = true;
      _errorMessage = null;
    });
    try {
      final notifier = ref.read(appSessionProvider.notifier);
      final profile = await notifier.promptGoogleSignIn();
      if (!mounted || profile == null) {
        return;
      }
      final linkedBusinesses = await notifier.listBusinessesForGoogleProfile(
        profile,
      );
      if (!mounted) {
        return;
      }
      if (linkedBusinesses.isEmpty) {
        setState(
          () => _errorMessage =
              'No business account is linked to ${profile.email}. Sign in locally first or create a business.',
        );
        return;
      }
      String? targetBusinessId;
      if (linkedBusinesses.length == 1) {
        targetBusinessId = linkedBusinesses.first.business.id;
      } else {
        targetBusinessId = await showHishabAdaptiveSheetOrDialog<String>(
          context: context,
          title: 'Choose Business Account',
          subtitle: 'Signed in as ${profile.email}',
          bodyBuilder: (dialogCtx) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in linkedBusinesses)
                Padding(
                  padding: const EdgeInsets.only(bottom: HishabSpacing.xs),
                  child: HishabSecondaryButton(
                    label: '${item.business.name} (${item.roleName})',
                    isExpanded: true,
                    onPressed: () =>
                        Navigator.of(dialogCtx).pop(item.business.id),
                  ),
                ),
            ],
          ),
        );
        if (!mounted || targetBusinessId == null) {
          return;
        }
      }
      await notifier.signInWithGoogle(
        profile: profile,
        businessId: targetBusinessId,
      );
      if (mounted) {
        context.go(AppRoutes.dashboard);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _googleSigningIn = false);
      }
    }
  }

  Future<void> _submit() async {
    final sessionState = ref.read(appSessionProvider);
    final businessId =
        sessionState.selectedBusinessId ??
        sessionState.businesses.firstOrNull?.id;
    if (businessId == null) {
      context.go(AppRoutes.onboarding);
      return;
    }

    setState(() => _errorMessage = null);
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() => _submitting = true);
    try {
      final notifier = ref.read(appSessionProvider.notifier);
      if (_mode == _LoginMode.pin) {
        final candidates = sessionState.staffCandidates
            .where((c) => c.hasPin)
            .toList();
        final staffId = _selectedStaffId ?? candidates.firstOrNull?.id;
        if (staffId == null) {
          setState(
            () => _errorMessage =
                'No staff user has a PIN configured. Use Password login.',
          );
          return;
        }
        await notifier.signInWithPin(
          businessId: businessId,
          staffUserId: staffId,
          pin: _pinCtrl.text.trim(),
        );
      } else {
        await notifier.signInWithPassword(
          businessId: businessId,
          username: _usernameCtrl.text,
          password: _passwordCtrl.text,
        );
      }
      if (mounted) {
        context.go(AppRoutes.dashboard);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final state = ref.watch(appSessionProvider);
    final businesses = state.businesses;
    final selectedBusinessId =
        state.selectedBusinessId ?? businesses.firstOrNull?.id;
    final pinCandidates = state.staffCandidates.where((s) => s.hasPin).toList();
    if (_mode == _LoginMode.pin && pinCandidates.isEmpty) {
      _mode = _LoginMode.password;
    }
    final activeStaffId = _selectedStaffId ?? pinCandidates.firstOrNull?.id;
    final pad = HishabBreakpoints.pagePadding(
      HishabBreakpoints.tierOf(context),
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(HishabRadius.sm),
              ),
              alignment: Alignment.center,
              child: const Icon(
                LucideIcons.receipt,
                size: 17,
                color: HishabPalette.white,
              ),
            ),
            const SizedBox(width: HishabSpacing.xs),
            Expanded(
              child: Text(
                l10n.appName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HishabTypography.sectionHeader,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HishabSpacing.sm),
            child: HishabSecondaryButton(
              label: l10n.languageToggleLabel,
              compact: true,
              onPressed: () =>
                  ref.read(appSessionProvider.notifier).toggleLocale(),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(pad),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l10n.loginTitle, style: HishabTypography.pageTitle),
                    const SizedBox(height: HishabSpacing.xxs),
                    Text(
                      l10n.loginSubtitle,
                      style: HishabTypography.bodyCompact.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.md),
                    HishabCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (selectedBusinessId != null)
                            HishabDropdownField<String>(
                              label: l10n.loginSelectBusiness,
                              value: selectedBusinessId,
                              items: [
                                for (final biz in businesses)
                                  DropdownMenuItem<String>(
                                    value: biz.id,
                                    child: Text(biz.name),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() {
                                    _selectedStaffId = null;
                                    _errorMessage = null;
                                  });
                                  ref
                                      .read(appSessionProvider.notifier)
                                      .selectLoginBusiness(value);
                                }
                              },
                            ),
                          const SizedBox(height: HishabSpacing.md),
                          Wrap(
                            spacing: HishabSpacing.xs,
                            children: [
                              if (pinCandidates.isNotEmpty)
                                ChoiceChip(
                                  label: Text(l10n.loginModePin),
                                  selected: _mode == _LoginMode.pin,
                                  selectedColor: colors.primaryTint,
                                  onSelected: (_) => setState(() {
                                    _mode = _LoginMode.pin;
                                    _errorMessage = null;
                                  }),
                                ),
                              ChoiceChip(
                                label: Text(l10n.loginModePassword),
                                selected: _mode == _LoginMode.password,
                                selectedColor: colors.primaryTint,
                                onSelected: (_) => setState(() {
                                  _mode = _LoginMode.password;
                                  _errorMessage = null;
                                }),
                              ),
                            ],
                          ),
                          const SizedBox(height: HishabSpacing.md),
                          if (_errorMessage != null) ...[
                            Container(
                              padding: const EdgeInsets.all(HishabSpacing.sm),
                              decoration: BoxDecoration(
                                color: colors.errorTint,
                                borderRadius: BorderRadius.circular(
                                  HishabRadius.sm,
                                ),
                                border: Border.all(color: colors.error),
                              ),
                              child: Text(
                                _errorMessage!,
                                style: HishabTypography.bodyCompact.copyWith(
                                  color: colors.error,
                                ),
                              ),
                            ),
                            const SizedBox(height: HishabSpacing.sm),
                          ],
                          if (_mode == _LoginMode.pin &&
                              pinCandidates.isNotEmpty) ...[
                            HishabDropdownField<String>(
                              label: 'Staff Member',
                              value: activeStaffId!,
                              items: [
                                for (final s in pinCandidates)
                                  DropdownMenuItem<String>(
                                    value: s.id,
                                    child: Text(
                                      '${s.fullName} (${s.roleName})',
                                    ),
                                  ),
                              ],
                              onChanged: (val) =>
                                  setState(() => _selectedStaffId = val),
                            ),
                            const SizedBox(height: HishabSpacing.sm),
                            TextFormField(
                              controller: _pinCtrl,
                              obscureText: true,
                              keyboardType: TextInputType.number,
                              style: HishabTypography.numericCell.copyWith(
                                fontSize: 16,
                              ),
                              validator: (val) {
                                final t = val?.trim() ?? '';
                                if (!RegExp(r'^\d{4,6}$').hasMatch(t)) {
                                  return 'Enter 4–6 digit PIN';
                                }
                                return null;
                              },
                              decoration: const InputDecoration(
                                labelText: '4–6 Digit Staff PIN',
                              ),
                            ),
                          ] else ...[
                            HishabTextField(
                              label: l10n.fieldUsername,
                              controller: _usernameCtrl,
                              validator: HishabValidators.requiredText(
                                'Username is required',
                              ),
                            ),
                            const SizedBox(height: HishabSpacing.sm),
                            TextFormField(
                              controller: _passwordCtrl,
                              obscureText: true,
                              validator: HishabValidators.requiredText(
                                'Password is required',
                              ),
                              decoration: InputDecoration(
                                labelText: l10n.fieldPassword,
                              ),
                            ),
                          ],
                          const SizedBox(height: HishabSpacing.lg),
                          HishabPrimaryButton(
                            label: l10n.loginActionSignIn,
                            icon: LucideIcons.shieldCheck,
                            isExpanded: true,
                            isLoading: _submitting,
                            onPressed: _submit,
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabSecondaryButton(
                            label: l10n.actionSignInWithGoogle,
                            icon: LucideIcons.globe,
                            isExpanded: true,
                            isLoading: _googleSigningIn,
                            onPressed: _signInWithGoogle,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.sm),
                    HishabGhostButton(
                      label: l10n.loginAddAnotherBusiness,
                      icon: LucideIcons.plus,
                      isExpanded: true,
                      onPressed: () => context.go(AppRoutes.onboarding),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
