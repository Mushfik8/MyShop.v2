import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/local/repositories/tenancy_auth_repository.dart';
import '../domain/licensing_models.dart';
import '../domain/tenancy_models.dart';
import '../domain/value_objects.dart';
import '../security/google_auth_port.dart';
import 'app_database_provider.dart';

enum AppAuthPhase { initializing, needsOnboarding, needsLogin, authenticated }

@immutable
class AppSessionState {
  const AppSessionState({
    required this.phase,
    required this.locale,
    required this.isSidebarCollapsed,
    this.businesses = const <BusinessEntity>[],
    this.selectedBusinessId,
    this.staffCandidates = const <StaffLoginCandidate>[],
    this.activeSession,
    this.activeLicense,
    this.initError,
  });

  final AppAuthPhase phase;
  final Locale locale;
  final bool isSidebarCollapsed;
  final List<BusinessEntity> businesses;
  final String? selectedBusinessId;
  final List<StaffLoginCandidate> staffCandidates;
  final AuthenticatedStaffSession? activeSession;
  final LicenseEvaluation? activeLicense;
  final String? initError;

  AppSessionState copyWith({
    AppAuthPhase? phase,
    Locale? locale,
    bool? isSidebarCollapsed,
    List<BusinessEntity>? businesses,
    String? selectedBusinessId,
    List<StaffLoginCandidate>? staffCandidates,
    AuthenticatedStaffSession? activeSession,
    bool clearActiveSession = false,
    LicenseEvaluation? activeLicense,
    bool clearActiveLicense = false,
    String? initError,
    bool clearInitError = false,
  }) {
    return AppSessionState(
      phase: phase ?? this.phase,
      locale: locale ?? this.locale,
      isSidebarCollapsed: isSidebarCollapsed ?? this.isSidebarCollapsed,
      businesses: businesses ?? this.businesses,
      selectedBusinessId: selectedBusinessId ?? this.selectedBusinessId,
      staffCandidates: staffCandidates ?? this.staffCandidates,
      activeSession: clearActiveSession
          ? null
          : (activeSession ?? this.activeSession),
      activeLicense: clearActiveLicense
          ? null
          : (activeLicense ?? this.activeLicense),
      initError: clearInitError ? null : (initError ?? this.initError),
    );
  }
}

class AppSessionNotifier extends Notifier<AppSessionState> {
  bool _initialized = false;

  @override
  AppSessionState build() {
    ref.listen<AsyncValue<TenancyAuthRepository>>(
      tenancyAuthRepositoryProvider,
      (prev, next) {
        next.whenData((repo) {
          if (!_initialized) {
            _initialized = true;
            Future<void>.microtask(() => _bootstrapFromRepo(repo));
          }
        });
        if (next.hasError) {
          state = state.copyWith(
            phase: AppAuthPhase.initializing,
            initError: next.error.toString(),
          );
        }
      },
      fireImmediately: true,
    );

    return const AppSessionState(
      phase: AppAuthPhase.initializing,
      locale: Locale('en'),
      isSidebarCollapsed: false,
    );
  }

  Future<void> _bootstrapFromRepo(TenancyAuthRepository repo) async {
    try {
      final businesses = await repo.listBusinesses();
      if (businesses.isEmpty) {
        state = state.copyWith(
          phase: AppAuthPhase.needsOnboarding,
          businesses: const <BusinessEntity>[],
          staffCandidates: const <StaffLoginCandidate>[],
          clearActiveSession: true,
          clearActiveLicense: true,
          clearInitError: true,
        );
        return;
      }
      final targetBizId = state.selectedBusinessId ?? businesses.first.id;
      final targetBiz = businesses.firstWhere(
        (b) => b.id == targetBizId,
        orElse: () => businesses.first,
      );
      final staff = await repo.listStaffForLogin(targetBizId);
      state = state.copyWith(
        phase: AppAuthPhase.needsLogin,
        locale: Locale(targetBiz.defaultLocale),
        businesses: businesses,
        selectedBusinessId: targetBizId,
        staffCandidates: staff,
        clearActiveSession: true,
        clearActiveLicense: true,
        clearInitError: true,
      );
    } on Object catch (error) {
      state = state.copyWith(initError: error.toString());
    }
  }

  Future<void> retryBootstrap() async {
    _initialized = false;
    state = state.copyWith(
      phase: AppAuthPhase.initializing,
      clearInitError: true,
    );
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    _initialized = true;
    await _bootstrapFromRepo(repo);
  }

  Future<void> selectLoginBusiness(String businessId) async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final staff = await repo.listStaffForLogin(businessId);
    state = state.copyWith(
      selectedBusinessId: businessId,
      staffCandidates: staff,
    );
  }

  Future<void> _applyAuthenticatedSession(
    TenancyAuthRepository repo,
    AuthenticatedStaffSession session,
  ) async {
    final businesses = await repo.listBusinesses();
    final staff = await repo.listStaffForLogin(session.business.id);
    final license = await repo.evaluateBusinessLicense(session.business.id);
    state = state.copyWith(
      phase: AppAuthPhase.authenticated,
      locale: Locale(session.business.defaultLocale),
      businesses: businesses,
      selectedBusinessId: session.business.id,
      staffCandidates: staff,
      activeSession: session,
      activeLicense: license,
      clearInitError: true,
    );
  }

  Future<void> completeOnboarding({
    required String businessName,
    String? legalName,
    String? binVatNumber,
    String? businessPhone,
    String? businessEmail,
    String? businessAddress,
    required List<BusinessCategory> categories,
    String currencyCode = 'BDT',
    String? defaultLocale,
    String? storeName,
    String? storeCode,
    String? storeAddress,
    String? storePhone,
    required OfflineStockMode offlineStockMode,
    List<OnboardingStoreInput> additionalStores =
        const <OnboardingStoreInput>[],
    required String ownerFullName,
    required String ownerUsername,
    required String ownerPassword,
    String? ownerPin,
    String? deviceName,
    String? idempotencyKey,
    GoogleAccountProfile? linkedGoogleAccount,
    List<InitialStaffInput> initialStaff = const <InitialStaffInput>[],
  }) async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final session = await repo.createBusinessOnboarding(
      businessName: businessName,
      legalName: legalName,
      binVatNumber: binVatNumber,
      businessPhone: businessPhone,
      businessEmail: businessEmail,
      businessAddress: businessAddress,
      categories: categories,
      currencyCode: currencyCode,
      defaultLocale: defaultLocale ?? state.locale.languageCode,
      storeName: storeName,
      storeCode: storeCode,
      storeAddress: storeAddress,
      storePhone: storePhone,
      offlineStockMode: offlineStockMode,
      additionalStores: additionalStores,
      ownerFullName: ownerFullName,
      ownerUsername: ownerUsername,
      ownerPassword: ownerPassword,
      ownerPin: ownerPin,
      deviceName: deviceName,
      idempotencyKey: idempotencyKey,
      linkedGoogleAccount: linkedGoogleAccount,
      initialStaff: initialStaff,
    );
    await _applyAuthenticatedSession(repo, session);
  }

  Future<void> signInWithPassword({
    required String businessId,
    required String username,
    required String password,
  }) async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final session = await repo.authenticateWithPassword(
      businessId: businessId,
      username: username,
      password: password,
    );
    await _applyAuthenticatedSession(repo, session);
  }

  Future<void> signInWithPin({
    required String businessId,
    required String staffUserId,
    required String pin,
  }) async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final session = await repo.authenticateWithPin(
      businessId: businessId,
      staffUserId: staffUserId,
      pin: pin,
    );
    await _applyAuthenticatedSession(repo, session);
  }

  Future<GoogleAccountProfile?> promptGoogleSignIn({
    String? desktopClientIdOverride,
  }) {
    return ref
        .read(googleAuthPortProvider)
        .signIn(desktopClientIdOverride: desktopClientIdOverride);
  }

  Future<List<GoogleLinkedBusinessAccount>> listBusinessesForGoogleProfile(
    GoogleAccountProfile profile,
  ) async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    return repo.listBusinessesForGoogleSubject(profile.subjectId);
  }

  Future<void> signInWithGoogle({
    required GoogleAccountProfile profile,
    String? businessId,
  }) async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final session = await repo.authenticateWithGoogle(
      profile: profile,
      businessId: businessId,
    );
    await _applyAuthenticatedSession(repo, session);
  }

  Future<void> linkGoogleProfile(GoogleAccountProfile profile) async {
    final current = state.activeSession;
    if (current == null) {
      return;
    }
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final updated = await repo.linkGoogleAccount(
      session: current,
      profile: profile,
    );
    await _applyAuthenticatedSession(repo, updated);
  }

  Future<void> unlinkGoogleAccount() async {
    final current = state.activeSession;
    if (current == null) {
      return;
    }
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final updated = await repo.unlinkGoogleAccount(session: current);
    await ref.read(googleAuthPortProvider).signOut();
    await _applyAuthenticatedSession(repo, updated);
  }

  Future<void> updateBusinessProfile({
    required String name,
    String? legalName,
    String? binVatNumber,
    String? phone,
    String? email,
    String? address,
    required List<BusinessCategory> categories,
    required String currencyCode,
    required String defaultLocale,
  }) async {
    final current = state.activeSession;
    if (current == null) {
      return;
    }
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    await repo.updateBusinessProfile(
      session: current,
      name: name,
      legalName: legalName,
      binVatNumber: binVatNumber,
      phone: phone,
      email: email,
      address: address,
      categories: categories,
      currencyCode: currencyCode,
      defaultLocale: defaultLocale,
    );
    await refreshSessionAndLicense();
  }

  Future<void> switchStore(String storeId) async {
    final current = state.activeSession;
    if (current == null || current.activeStore.id == storeId) {
      return;
    }
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final updated = await repo.switchActiveStore(
      session: current,
      storeId: storeId,
    );
    state = state.copyWith(activeSession: updated);
  }

  Future<void> refreshSessionAndLicense() async {
    final current = state.activeSession;
    if (current == null) {
      return;
    }
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final refreshed = await repo.switchActiveStore(
      session: current,
      storeId: current.activeStore.id,
    );
    final businesses = await repo.listBusinesses();
    final staff = await repo.listStaffForLogin(current.business.id);
    final license = await repo.evaluateBusinessLicense(current.business.id);
    state = state.copyWith(
      locale: Locale(refreshed.business.defaultLocale),
      businesses: businesses,
      staffCandidates: staff,
      activeSession: refreshed,
      activeLicense: license,
    );
  }

  Future<void> lockOrSignOut() async {
    final repo = await resolveRefProviderFuture(
      ref,
      tenancyAuthRepositoryProvider,
    );
    final businesses = await repo.listBusinesses();
    final targetBizId = state.selectedBusinessId ?? businesses.firstOrNull?.id;
    final staff = targetBizId != null
        ? await repo.listStaffForLogin(targetBizId)
        : const <StaffLoginCandidate>[];
    state = state.copyWith(
      phase: businesses.isEmpty
          ? AppAuthPhase.needsOnboarding
          : AppAuthPhase.needsLogin,
      businesses: businesses,
      selectedBusinessId: targetBizId,
      staffCandidates: staff,
      clearActiveSession: true,
      clearActiveLicense: true,
    );
  }

  void toggleLocale() {
    final next = state.locale.languageCode == 'en'
        ? const Locale('bn')
        : const Locale('en');
    state = state.copyWith(locale: next);
  }

  void setLocale(Locale locale) {
    state = state.copyWith(locale: locale);
  }

  void toggleSidebar() {
    state = state.copyWith(isSidebarCollapsed: !state.isSidebarCollapsed);
  }
}

final appSessionProvider =
    NotifierProvider<AppSessionNotifier, AppSessionState>(
      AppSessionNotifier.new,
    );
