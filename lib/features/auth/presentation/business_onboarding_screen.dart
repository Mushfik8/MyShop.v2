import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../app/router/app_routes.dart';
import '../../../core/design_system/design_system.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/security/google_auth_port.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../data/local/repositories/tenancy_auth_repository.dart';

class BusinessOnboardingScreen extends ConsumerStatefulWidget {
  const BusinessOnboardingScreen({super.key});

  @override
  ConsumerState<BusinessOnboardingScreen> createState() =>
      _BusinessOnboardingScreenState();
}

class _BusinessOnboardingScreenState
    extends ConsumerState<BusinessOnboardingScreen> {
  final _formKey = GlobalKey<FormState>();
  final String _submissionIdempotencyKey = const Uuid().v7();

  final _businessNameCtrl = TextEditingController();
  final _legalNameCtrl = TextEditingController();
  final _binCtrl = TextEditingController();
  final _businessPhoneCtrl = TextEditingController();
  final _businessEmailCtrl = TextEditingController();
  final _businessAddressCtrl = TextEditingController();
  final _storeNameCtrl = TextEditingController();
  final _storeCodeCtrl = TextEditingController();
  final _storePhoneCtrl = TextEditingController();
  final _storeAddressCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _deviceNameCtrl = TextEditingController();

  final Set<BusinessCategory> _selectedCategories = <BusinessCategory>{
    BusinessCategory.grocery,
  };
  String _currencyCode = RegionalCurrency.bdt.code;
  String? _selectedLocaleCode;
  bool _skipStoreDetails = false;
  OfflineStockMode _stockMode = OfflineStockMode.strict;
  GoogleAccountProfile? _linkedGoogleAccount;
  final List<InitialStaffInput> _initialStaff = <InitialStaffInput>[];
  final List<OnboardingStoreInput> _additionalStores = <OnboardingStoreInput>[];
  bool _submitting = false;
  bool _connectingGoogle = false;
  String? _errorMessage;

  @override
  void dispose() {
    _businessNameCtrl.dispose();
    _legalNameCtrl.dispose();
    _binCtrl.dispose();
    _businessPhoneCtrl.dispose();
    _businessEmailCtrl.dispose();
    _businessAddressCtrl.dispose();
    _storeNameCtrl.dispose();
    _storeCodeCtrl.dispose();
    _storePhoneCtrl.dispose();
    _storeAddressCtrl.dispose();
    _ownerNameCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _pinCtrl.dispose();
    _deviceNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _connectGoogleAccount() async {
    if (_connectingGoogle) {
      return;
    }
    setState(() {
      _connectingGoogle = true;
      _errorMessage = null;
    });
    try {
      final profile = await ref
          .read(appSessionProvider.notifier)
          .promptGoogleSignIn();
      if (!mounted) {
        return;
      }
      if (profile != null) {
        setState(() {
          _linkedGoogleAccount = profile;
          if (_businessEmailCtrl.text.trim().isEmpty) {
            _businessEmailCtrl.text = profile.email;
          }
          if (_ownerNameCtrl.text.trim().isEmpty &&
              (profile.displayName?.trim().isNotEmpty ?? false)) {
            _ownerNameCtrl.text = profile.displayName!.trim();
          }
          if (_usernameCtrl.text.trim().isEmpty) {
            final localPart = profile.email.split('@').first;
            final cleaned = localPart.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
            if (cleaned.length >= 3) {
              _usernameCtrl.text = cleaned.toLowerCase();
            }
          }
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _connectingGoogle = false);
      }
    }
  }

  Future<void> _openAddAdditionalBranchModal() async {
    final added = await showHishabAdaptiveSheetOrDialog<OnboardingStoreInput>(
      context: context,
      title: 'Add Another Branch (Optional)',
      bodyBuilder: (_) => const _AddAdditionalStoreModalBody(),
    );
    if (added != null && mounted) {
      setState(() => _additionalStores.add(added));
    }
  }

  Future<void> _openAddInitialStaffModal() async {
    final added = await showHishabAdaptiveSheetOrDialog<InitialStaffInput>(
      context: context,
      title: AppLocalizations.of(context).actionAddInitialStaff,
      bodyBuilder: (_) => const _AddInitialStaffModalBody(),
    );
    if (added != null && mounted) {
      setState(() => _initialStaff.add(added));
    }
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    setState(() => _errorMessage = null);
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (_selectedCategories.isEmpty) {
      setState(() => _errorMessage = 'Select at least one retail category.');
      return;
    }

    setState(() => _submitting = true);
    try {
      final sessionLocale =
          _selectedLocaleCode ??
          ref.read(appSessionProvider).locale.languageCode;
      await ref
          .read(appSessionProvider.notifier)
          .completeOnboarding(
            businessName: _businessNameCtrl.text,
            legalName: _legalNameCtrl.text.trim().isEmpty
                ? null
                : _legalNameCtrl.text,
            binVatNumber: _binCtrl.text.trim().isEmpty ? null : _binCtrl.text,
            businessPhone: _businessPhoneCtrl.text.trim().isEmpty
                ? null
                : _businessPhoneCtrl.text,
            businessEmail: _businessEmailCtrl.text.trim().isEmpty
                ? null
                : _businessEmailCtrl.text,
            businessAddress: _businessAddressCtrl.text.trim().isEmpty
                ? null
                : _businessAddressCtrl.text,
            categories: _selectedCategories.toList(),
            currencyCode: _currencyCode,
            defaultLocale: sessionLocale,
            storeName: _skipStoreDetails || _storeNameCtrl.text.trim().isEmpty
                ? null
                : _storeNameCtrl.text,
            storeCode: _skipStoreDetails || _storeCodeCtrl.text.trim().isEmpty
                ? null
                : _storeCodeCtrl.text,
            storePhone: _skipStoreDetails || _storePhoneCtrl.text.trim().isEmpty
                ? null
                : _storePhoneCtrl.text,
            storeAddress:
                _skipStoreDetails || _storeAddressCtrl.text.trim().isEmpty
                ? null
                : _storeAddressCtrl.text,
            offlineStockMode: _stockMode,
            additionalStores: _additionalStores,
            ownerFullName: _ownerNameCtrl.text,
            ownerUsername: _usernameCtrl.text,
            ownerPassword: _passwordCtrl.text,
            ownerPin: _pinCtrl.text.trim().isEmpty
                ? null
                : _pinCtrl.text.trim(),
            deviceName: _deviceNameCtrl.text.trim().isEmpty
                ? null
                : _deviceNameCtrl.text,
            idempotencyKey: _submissionIdempotencyKey,
            linkedGoogleAccount: _linkedGoogleAccount,
            initialStaff: _initialStaff,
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
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final sessionState = ref.watch(appSessionProvider);
    final hasExistingBusinesses = sessionState.businesses.isNotEmpty;
    final activeLocaleCode =
        _selectedLocaleCode ?? sessionState.locale.languageCode;
    final pad = HishabBreakpoints.pagePadding(
      HishabBreakpoints.tierOf(context),
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(
        titleSpacing: HishabSpacing.md,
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
          if (hasExistingBusinesses)
            Padding(
              padding: const EdgeInsets.only(right: HishabSpacing.xs),
              child: HishabGhostButton(
                label: l10n.loginActionSignIn,
                compact: true,
                onPressed: () => context.go(AppRoutes.login),
              ),
            ),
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
              constraints: const BoxConstraints(maxWidth: 720),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.onboardingTitle,
                      style: HishabTypography.pageTitle,
                    ),
                    const SizedBox(height: HishabSpacing.xxs),
                    Text(
                      l10n.onboardingSubtitle,
                      style: HishabTypography.bodyCompact.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.md),
                    if (_errorMessage != null) ...[
                      HishabCard(
                        borderColor: colors.error,
                        padding: const EdgeInsets.all(HishabSpacing.sm),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.circleAlert,
                              size: 18,
                              color: colors.error,
                            ),
                            const SizedBox(width: HishabSpacing.xs),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: HishabTypography.bodyCompact.copyWith(
                                  color: colors.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: HishabSpacing.md),
                    ],
                    HishabCard(
                      child: Wrap(
                        spacing: HishabSpacing.sm,
                        runSpacing: HishabSpacing.sm,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n.onboardingGoogleConnectTitle,
                                  style: HishabTypography.sectionHeader,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _linkedGoogleAccount != null
                                      ? 'Connected: ${_linkedGoogleAccount!.email}'
                                      : l10n.onboardingGoogleConnectSubtitle,
                                  style: HishabTypography.captionMeta,
                                ),
                              ],
                            ),
                          ),
                          if (_linkedGoogleAccount == null)
                            HishabSecondaryButton(
                              label: l10n.actionConnectGoogle,
                              icon: LucideIcons.userCheck,
                              compact: true,
                              isLoading: _connectingGoogle,
                              onPressed: _connectGoogleAccount,
                            )
                          else
                            HishabSecondaryButton(
                              label: l10n.actionDisconnect,
                              icon: LucideIcons.unlink,
                              compact: true,
                              onPressed: () =>
                                  setState(() => _linkedGoogleAccount = null),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.md),
                    HishabCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.onboardingStepBusiness,
                            style: HishabTypography.sectionHeader,
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabTextField(
                            label: l10n.fieldBusinessName,
                            hintText: 'e.g. Mayer Doa Super Shop',
                            controller: _businessNameCtrl,
                            validator: HishabValidators.requiredText(
                              'Business name is required',
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 520;
                              final legalField = HishabTextField(
                                label: l10n.fieldLegalName,
                                controller: _legalNameCtrl,
                              );
                              final binField = HishabTextField(
                                label: l10n.fieldBinNumber,
                                controller: _binCtrl,
                                tabularNumbers: true,
                              );
                              if (wide) {
                                return Row(
                                  children: [
                                    Expanded(child: legalField),
                                    const SizedBox(width: HishabSpacing.sm),
                                    Expanded(child: binField),
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  legalField,
                                  const SizedBox(height: HishabSpacing.sm),
                                  binField,
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 520;
                              final phoneField = HishabTextField(
                                label: l10n.fieldBusinessPhoneOptional,
                                hintText: '01XXXXXXXXX',
                                controller: _businessPhoneCtrl,
                                keyboardType: TextInputType.phone,
                                tabularNumbers: true,
                              );
                              final emailField = HishabTextField(
                                label: l10n.fieldBusinessEmailOptional,
                                hintText: 'owner@shop.com',
                                controller: _businessEmailCtrl,
                                keyboardType: TextInputType.emailAddress,
                              );
                              if (wide) {
                                return Row(
                                  children: [
                                    Expanded(child: phoneField),
                                    const SizedBox(width: HishabSpacing.sm),
                                    Expanded(child: emailField),
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  phoneField,
                                  const SizedBox(height: HishabSpacing.sm),
                                  emailField,
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabTextField(
                            label: l10n.fieldBusinessAddressOptional,
                            hintText: 'e.g. House 14, Dhanmondi, Dhaka',
                            controller: _businessAddressCtrl,
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 520;
                              final currencyDropdown =
                                  HishabDropdownField<String>(
                                    label: l10n.fieldCurrency,
                                    value: _currencyCode,
                                    items: [
                                      for (final c in RegionalCurrency.values)
                                        DropdownMenuItem<String>(
                                          value: c.code,
                                          child: Text(c.displayName),
                                        ),
                                    ],
                                    onChanged: (val) {
                                      if (val != null) {
                                        setState(() => _currencyCode = val);
                                      }
                                    },
                                  );
                              final localeDropdown =
                                  HishabDropdownField<String>(
                                    label: l10n.fieldLanguage,
                                    value: activeLocaleCode == 'bn'
                                        ? 'bn'
                                        : 'en',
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
                                    onChanged: (val) {
                                      if (val != null) {
                                        setState(
                                          () => _selectedLocaleCode = val,
                                        );
                                        ref
                                            .read(appSessionProvider.notifier)
                                            .setLocale(Locale(val));
                                      }
                                    },
                                  );
                              if (wide) {
                                return Row(
                                  children: [
                                    Expanded(child: currencyDropdown),
                                    const SizedBox(width: HishabSpacing.sm),
                                    Expanded(child: localeDropdown),
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  currencyDropdown,
                                  const SizedBox(height: HishabSpacing.sm),
                                  localeDropdown,
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          Text(
                            l10n.fieldCategoriesLabel,
                            style: HishabTypography.captionMeta.copyWith(
                              color: colors.textDark,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.xs),
                          Wrap(
                            spacing: HishabSpacing.xs,
                            runSpacing: HishabSpacing.xs,
                            children: [
                              for (final cat in BusinessCategory.values)
                                FilterChip(
                                  label: Text(cat.displayName),
                                  selected: _selectedCategories.contains(cat),
                                  selectedColor: colors.primaryTint,
                                  onSelected: (selected) {
                                    setState(() {
                                      if (selected) {
                                        _selectedCategories.add(cat);
                                      } else if (_selectedCategories.length >
                                          1) {
                                        _selectedCategories.remove(cat);
                                      }
                                    });
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.md),
                    HishabCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.onboardingStepStore,
                            style: HishabTypography.sectionHeader,
                          ),
                          const SizedBox(height: HishabSpacing.xs),
                          Material(
                            type: MaterialType.transparency,
                            child: CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              value: _skipStoreDetails,
                              title: Text(
                                l10n.fieldSkipStoreDetails,
                                style: HishabTypography.bodyCompact,
                              ),
                              onChanged: (checked) => setState(
                                () => _skipStoreDetails = checked ?? false,
                              ),
                            ),
                          ),
                          if (!_skipStoreDetails) ...[
                            const SizedBox(height: HishabSpacing.xs),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final wide = constraints.maxWidth >= 520;
                                final nameField = HishabTextField(
                                  label: l10n.fieldStoreNameOptional,
                                  hintText: 'Main Store',
                                  controller: _storeNameCtrl,
                                );
                                final codeField = HishabTextField(
                                  label: l10n.fieldStoreCodeOptional,
                                  hintText: 'MAIN-01',
                                  controller: _storeCodeCtrl,
                                  validator: (value) {
                                    final t = value?.trim() ?? '';
                                    if (t.isEmpty) {
                                      return null;
                                    }
                                    return HishabValidators.skuCode()(t);
                                  },
                                );
                                if (wide) {
                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(flex: 2, child: nameField),
                                      const SizedBox(width: HishabSpacing.sm),
                                      Expanded(child: codeField),
                                    ],
                                  );
                                }
                                return Column(
                                  children: [
                                    nameField,
                                    const SizedBox(height: HishabSpacing.sm),
                                    codeField,
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: HishabSpacing.sm),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final wide = constraints.maxWidth >= 520;
                                final phoneField = HishabTextField(
                                  label: l10n.fieldStorePhoneOptional,
                                  controller: _storePhoneCtrl,
                                  keyboardType: TextInputType.phone,
                                  tabularNumbers: true,
                                );
                                final addressField = HishabTextField(
                                  label: l10n.fieldStoreAddressOptional,
                                  controller: _storeAddressCtrl,
                                );
                                if (wide) {
                                  return Row(
                                    children: [
                                      Expanded(child: phoneField),
                                      const SizedBox(width: HishabSpacing.sm),
                                      Expanded(child: addressField),
                                    ],
                                  );
                                }
                                return Column(
                                  children: [
                                    phoneField,
                                    const SizedBox(height: HishabSpacing.sm),
                                    addressField,
                                  ],
                                );
                              },
                            ),
                          ],
                          if (_additionalStores.isNotEmpty) ...[
                            const SizedBox(height: HishabSpacing.sm),
                            for (int i = 0; i < _additionalStores.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: HishabSpacing.xs,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: HishabSpacing.sm,
                                    vertical: HishabSpacing.xs,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(
                                      HishabRadius.sm,
                                    ),
                                    border: Border.all(
                                      color: colors.borderSubtle,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${_additionalStores[i].name ?? 'Branch ${i + 2}'}'
                                          ' (${(_additionalStores[i].code ?? 'BR-${(i + 2).toString().padLeft(2, '0')}').toUpperCase()})',
                                          style: HishabTypography.bodyCompact,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          LucideIcons.trash2,
                                          size: 16,
                                        ),
                                        tooltip: 'Remove branch',
                                        onPressed: () => setState(
                                          () => _additionalStores.removeAt(i),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                          if (_additionalStores.length < 4) ...[
                            const SizedBox(height: HishabSpacing.xs),
                            HishabSecondaryButton(
                              label: 'Add Another Branch (Optional)',
                              icon: LucideIcons.plus,
                              compact: true,
                              onPressed: _openAddAdditionalBranchModal,
                            ),
                          ],
                          const SizedBox(height: HishabSpacing.md),
                          Text(
                            l10n.fieldOfflineStockMode,
                            style: HishabTypography.captionMeta.copyWith(
                              color: colors.textDark,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.xs),
                          _StockModeOptionCard(
                            title: l10n.stockModeStrictTitle,
                            description: l10n.stockModeStrictDesc,
                            selected: _stockMode == OfflineStockMode.strict,
                            onTap: () => setState(
                              () => _stockMode = OfflineStockMode.strict,
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.xs),
                          _StockModeOptionCard(
                            title: l10n.stockModeAllocatedTitle,
                            description: l10n.stockModeAllocatedDesc,
                            selected: _stockMode == OfflineStockMode.allocated,
                            onTap: () => setState(
                              () => _stockMode = OfflineStockMode.allocated,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.md),
                    HishabCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.onboardingStepOwner,
                            style: HishabTypography.sectionHeader,
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabTextField(
                            label: l10n.fieldFullName,
                            hintText: 'e.g. Kamrul Hasan',
                            controller: _ownerNameCtrl,
                            validator: HishabValidators.requiredText(
                              'Owner full name is required',
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabTextField(
                            label: l10n.fieldUsername,
                            hintText: 'e.g. owner',
                            controller: _usernameCtrl,
                            validator: HishabValidators.minLength(
                              3,
                              'Username must be at least 3 characters',
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          TextFormField(
                            controller: _passwordCtrl,
                            obscureText: true,
                            validator: HishabValidators.minLength(
                              6,
                              'Password must be at least 6 characters',
                            ),
                            decoration: InputDecoration(
                              labelText: l10n.fieldPassword,
                            ),
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabTextField(
                            label: l10n.fieldPinOptional,
                            hintText: '1234',
                            controller: _pinCtrl,
                            keyboardType: TextInputType.number,
                            tabularNumbers: true,
                            validator: (value) {
                              final t = value?.trim() ?? '';
                              if (t.isNotEmpty &&
                                  !RegExp(r'^\d{4,6}$').hasMatch(t)) {
                                return 'PIN must be 4 to 6 digits';
                              }
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.md),
                    HishabCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.onboardingStepStaffDevice,
                            style: HishabTypography.sectionHeader,
                          ),
                          const SizedBox(height: HishabSpacing.sm),
                          HishabTextField(
                            label: l10n.fieldDeviceNameOptional,
                            hintText: 'e.g. Front Counter Register 1',
                            controller: _deviceNameCtrl,
                          ),
                          const SizedBox(height: HishabSpacing.md),
                          Wrap(
                            spacing: HishabSpacing.sm,
                            runSpacing: HishabSpacing.xs,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 420,
                                ),
                                child: Text(
                                  _initialStaff.isEmpty
                                      ? l10n.onboardingOwnerOnlyHint
                                      : '${_initialStaff.length} staff member(s) queued for creation',
                                  style: HishabTypography.captionMeta,
                                ),
                              ),
                              HishabSecondaryButton(
                                label: l10n.actionAddInitialStaff,
                                icon: LucideIcons.userPlus,
                                compact: true,
                                onPressed: _openAddInitialStaffModal,
                              ),
                            ],
                          ),
                          if (_initialStaff.isNotEmpty) ...[
                            const SizedBox(height: HishabSpacing.sm),
                            for (int i = 0; i < _initialStaff.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: HishabSpacing.xs,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: HishabSpacing.sm,
                                    vertical: HishabSpacing.xs,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(
                                      HishabRadius.sm,
                                    ),
                                    border: Border.all(
                                      color: colors.borderSubtle,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${_initialStaff[i].fullName} (${_initialStaff[i].username}) · ${_initialStaff[i].roleCode.defaultDisplayName}',
                                          style: HishabTypography.bodyCompact,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          LucideIcons.trash2,
                                          size: 16,
                                        ),
                                        tooltip: 'Remove staff',
                                        onPressed: () => setState(
                                          () => _initialStaff.removeAt(i),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: HishabSpacing.lg),
                    HishabPrimaryButton(
                      label: l10n.actionCreateBusiness,
                      icon: LucideIcons.shieldCheck,
                      isExpanded: true,
                      isLoading: _submitting,
                      onPressed: _submit,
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

class _AddAdditionalStoreModalBody extends StatefulWidget {
  const _AddAdditionalStoreModalBody();

  @override
  State<_AddAdditionalStoreModalBody> createState() =>
      _AddAdditionalStoreModalBodyState();
}

class _AddAdditionalStoreModalBodyState
    extends State<_AddAdditionalStoreModalBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  OfflineStockMode _stockMode = OfflineStockMode.strict;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HishabTextField(
            label: 'Branch Name (Optional)',
            hintText: 'e.g. Mirpur Branch',
            controller: _nameCtrl,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Branch Code (Optional)',
            hintText: 'e.g. BR-02',
            controller: _codeCtrl,
            validator: (v) {
              final t = v?.trim() ?? '';
              return t.isEmpty ? null : HishabValidators.skuCode()(t);
            },
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Phone (Optional)',
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            tabularNumbers: true,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Address (Optional)',
            controller: _addressCtrl,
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
                onPressed: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Add Branch',
                onPressed: () {
                  if (!(_formKey.currentState?.validate() ?? false)) {
                    return;
                  }
                  Navigator.of(context).pop(
                    OnboardingStoreInput(
                      name: _nameCtrl.text,
                      code: _codeCtrl.text,
                      phone: _phoneCtrl.text,
                      address: _addressCtrl.text,
                      offlineStockMode: _stockMode,
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddInitialStaffModalBody extends StatefulWidget {
  const _AddInitialStaffModalBody();

  @override
  State<_AddInitialStaffModalBody> createState() =>
      _AddInitialStaffModalBodyState();
}

class _AddInitialStaffModalBodyState extends State<_AddInitialStaffModalBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  SystemRoleCode _roleCode = SystemRoleCode.cashier;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
            validator: (v) {
              final t = v?.trim() ?? '';
              if (t.isNotEmpty && !RegExp(r'^\d{4,6}$').hasMatch(t)) {
                return 'PIN must be 4 to 6 digits';
              }
              return null;
            },
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<SystemRoleCode>(
            label: 'Role',
            value: _roleCode,
            items: const [
              DropdownMenuItem(
                value: SystemRoleCode.cashier,
                child: Text('Cashier'),
              ),
              DropdownMenuItem(
                value: SystemRoleCode.manager,
                child: Text('Manager'),
              ),
              DropdownMenuItem(
                value: SystemRoleCode.admin,
                child: Text('Admin'),
              ),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() => _roleCode = v);
              }
            },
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
                label: 'Add Staff',
                onPressed: () {
                  if (!(_formKey.currentState?.validate() ?? false)) {
                    return;
                  }
                  Navigator.of(context).pop(
                    InitialStaffInput(
                      fullName: _nameCtrl.text,
                      username: _userCtrl.text,
                      password: _passCtrl.text,
                      pin: _pinCtrl.text.trim().isEmpty
                          ? null
                          : _pinCtrl.text.trim(),
                      roleCode: _roleCode,
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StockModeOptionCard extends StatelessWidget {
  const _StockModeOptionCard({
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(HishabRadius.sm),
      child: Container(
        padding: const EdgeInsets.all(HishabSpacing.sm),
        decoration: BoxDecoration(
          color: selected ? colors.primaryTint : colors.surfaceSubtle,
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          border: Border.all(
            color: selected ? colors.primary : colors.borderSubtle,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected ? LucideIcons.circleCheck : LucideIcons.circleAlert,
              size: 18,
              color: selected ? colors.primary : colors.textMuted,
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: HishabTypography.bodyStrong.copyWith(
                      color: selected ? colors.primary : colors.textDark,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(description, style: HishabTypography.captionMeta),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
