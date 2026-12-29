import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/domain/licensing_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/security/audit_hash_chain.dart';
import '../../../core/security/google_auth_port.dart';
import '../../../core/security/license_verifier.dart';
import '../../../core/security/password_hasher.dart';
import '../../../core/security/secure_vault_port.dart';
import '../database/app_database.dart';
import 'ledger_audit_outbox_writer.dart';

class AuthFailedException implements Exception {
  const AuthFailedException(this.message, {this.lockedUntilMs});

  final String message;
  final int? lockedUntilMs;

  @override
  String toString() => message;
}

class LicenseLimitException implements Exception {
  const LicenseLimitException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ValidationDomainException implements Exception {
  const ValidationDomainException(this.message);

  final String message;

  @override
  String toString() => message;
}

class StaffLoginCandidate {
  const StaffLoginCandidate({
    required this.id,
    required this.businessId,
    required this.fullName,
    required this.username,
    required this.roleName,
    required this.roleCode,
    required this.hasPin,
    this.pinLockedUntilMs,
    this.googleEmail,
  });

  final String id;
  final String businessId;
  final String fullName;
  final String username;
  final String roleName;
  final String roleCode;
  final bool hasPin;
  final int? pinLockedUntilMs;
  final String? googleEmail;
}

class OnboardingStoreInput {
  const OnboardingStoreInput({
    this.name,
    this.code,
    this.address,
    this.phone,
    this.offlineStockMode = OfflineStockMode.strict,
  });

  final String? name;
  final String? code;
  final String? address;
  final String? phone;
  final OfflineStockMode offlineStockMode;
}

class InitialStaffInput {
  const InitialStaffInput({
    required this.fullName,
    required this.username,
    required this.password,
    this.pin,
    this.phone,
    this.email,
    this.roleCode = SystemRoleCode.cashier,
    this.canAccessAllStores = false,
  });

  final String fullName;
  final String username;
  final String password;
  final String? pin;
  final String? phone;
  final String? email;
  final SystemRoleCode roleCode;
  final bool canAccessAllStores;
}

class GoogleLinkedBusinessAccount {
  const GoogleLinkedBusinessAccount({
    required this.business,
    required this.staffUser,
    required this.roleName,
    required this.roleCode,
  });

  final BusinessEntity business;
  final StaffUserEntity staffUser;
  final String roleName;
  final String roleCode;
}

class TenancyAuthRepository {
  TenancyAuthRepository({
    required this._db,
    required this._vaultService,
    PasswordHasher? passwordHasher,
    AuditHashChainService? auditHashChain,
    HishabLicenseVerifier? licenseVerifier,
    LedgerAuditOutboxWriter? ledgerWriter,
    int Function()? clockUtcMs,
  }) : _passwordHasher = passwordHasher ?? PasswordHasher(),
       _auditHashChain = auditHashChain ?? AuditHashChainService(),
       _licenseVerifier = licenseVerifier ?? HishabLicenseVerifier(),
       _ledgerWriter =
           ledgerWriter ??
           LedgerAuditOutboxWriter(db: _db, auditHashChain: auditHashChain),
       _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  final AppDatabase _db;
  final LocalSecurityVaultService _vaultService;
  final PasswordHasher _passwordHasher;
  final AuditHashChainService _auditHashChain;
  final HishabLicenseVerifier _licenseVerifier;
  final LedgerAuditOutboxWriter _ledgerWriter;
  final int Function() _clockUtcMs;
  final Uuid _uuid = const Uuid();

  DevicePlatform get _currentPlatform {
    if (Platform.isWindows) {
      return DevicePlatform.windows;
    }
    if (Platform.isIOS) {
      return DevicePlatform.ios;
    }
    return DevicePlatform.android;
  }

  String _nextId() => _uuid.v7();

  String? _trimToNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String _normalizeLocale(String locale) => locale == 'bn' ? 'bn' : 'en';

  Future<List<BusinessEntity>> listBusinesses() async {
    final rows = await (_db.select(
      _db.businesses,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    return rows.map(_mapBusiness).toList();
  }

  Future<List<StaffLoginCandidate>> listStaffForLogin(String businessId) async {
    final query =
        _db.select(_db.staffUsers).join([
            innerJoin(_db.roles, _db.roles.id.equalsExp(_db.staffUsers.roleId)),
          ])
          ..where(
            _db.staffUsers.businessId.equals(businessId) &
                _db.staffUsers.deletedAt.isNull() &
                _db.staffUsers.isActive.equals(true),
          )
          ..orderBy([OrderingTerm.asc(_db.staffUsers.fullName)]);

    final rows = await query.get();
    return rows.map((row) {
      final user = row.readTable(_db.staffUsers);
      final role = row.readTable(_db.roles);
      return StaffLoginCandidate(
        id: user.id,
        businessId: user.businessId,
        fullName: user.fullName,
        username: user.username,
        roleName: role.name,
        roleCode: role.code,
        hasPin: user.pinHash != null && user.pinHash!.isNotEmpty,
        pinLockedUntilMs: user.pinLockedUntil,
        googleEmail: user.googleEmail,
      );
    }).toList();
  }

  Future<List<GoogleLinkedBusinessAccount>> listBusinessesForGoogleSubject(
    String googleSubjectId,
  ) async {
    final normalizedSub = googleSubjectId.trim();
    if (normalizedSub.isEmpty) {
      return const <GoogleLinkedBusinessAccount>[];
    }
    final query =
        _db.select(_db.staffUsers).join([
            innerJoin(
              _db.businesses,
              _db.businesses.id.equalsExp(_db.staffUsers.businessId),
            ),
            innerJoin(_db.roles, _db.roles.id.equalsExp(_db.staffUsers.roleId)),
          ])
          ..where(
            _db.staffUsers.cloudAuthUid.equals(normalizedSub) &
                _db.staffUsers.deletedAt.isNull() &
                _db.staffUsers.isActive.equals(true),
          )
          ..orderBy([OrderingTerm.asc(_db.businesses.createdAt)]);

    final rows = await query.get();
    final results = <GoogleLinkedBusinessAccount>[];
    for (final row in rows) {
      final userRow = row.readTable(_db.staffUsers);
      final bizRow = row.readTable(_db.businesses);
      final roleRow = row.readTable(_db.roles);
      final assigns = await (_db.select(
        _db.staffStoreAssignments,
      )..where((a) => a.staffUserId.equals(userRow.id))).get();
      results.add(
        GoogleLinkedBusinessAccount(
          business: _mapBusiness(bizRow),
          staffUser: _mapStaffUser(
            userRow,
            assigns.map((a) => a.storeId).toList(),
          ),
          roleName: roleRow.name,
          roleCode: roleRow.code,
        ),
      );
    }
    return results;
  }

  Future<AuthenticatedStaffSession> createBusinessOnboarding({
    required String businessName,
    String? legalName,
    String? binVatNumber,
    String? businessPhone,
    String? businessEmail,
    String? businessAddress,
    required List<BusinessCategory> categories,
    String currencyCode = 'BDT',
    String defaultLocale = 'en',
    String? storeName,
    String? storeCode,
    String? storeAddress,
    String? storePhone,
    required OfflineStockMode offlineStockMode,
    List<OnboardingStoreInput> additionalStores =
        const <OnboardingStoreInput>[],
    required String ownerFullName,
    required String ownerUsername,
    String? ownerPhone,
    String? ownerEmail,
    required String ownerPassword,
    String? ownerPin,
    String? deviceName,
    String? idempotencyKey,
    GoogleAccountProfile? linkedGoogleAccount,
    List<InitialStaffInput> initialStaff = const <InitialStaffInput>[],
    int trialMaxStores = 5,
    int trialMaxDevices = 5,
  }) async {
    final normalizedBusinessName = businessName.trim();
    if (normalizedBusinessName.isEmpty) {
      throw const ValidationDomainException('Business name is required');
    }
    if (categories.isEmpty) {
      throw const ValidationDomainException(
        'Select at least one business category',
      );
    }
    final normalizedOwnerName = ownerFullName.trim();
    if (normalizedOwnerName.isEmpty) {
      throw const ValidationDomainException('Owner full name is required');
    }
    final normalizedOwnerUsername = ownerUsername.trim().toLowerCase();
    if (normalizedOwnerUsername.isEmpty) {
      throw const ValidationDomainException('Owner username is required');
    }
    if (ownerPassword.trim().length < 6) {
      throw const ValidationDomainException(
        'Owner password must be at least 6 characters',
      );
    }
    if (ownerPin != null &&
        ownerPin.isNotEmpty &&
        !RegExp(r'^\d{4,6}$').hasMatch(ownerPin)) {
      throw const ValidationDomainException('PIN must be 4 to 6 digits');
    }

    final seenUsernames = <String>{normalizedOwnerUsername};
    for (final staff in initialStaff) {
      if (staff.roleCode == SystemRoleCode.owner) {
        throw const ValidationDomainException(
          'Only one Business Owner account can be created during setup',
        );
      }
      if (staff.fullName.trim().isEmpty) {
        throw const ValidationDomainException('Staff full name is required');
      }
      final staffUsername = staff.username.trim().toLowerCase();
      if (staffUsername.isEmpty) {
        throw const ValidationDomainException('Staff username is required');
      }
      if (!seenUsernames.add(staffUsername)) {
        throw ValidationDomainException(
          'Duplicate username "$staffUsername" in onboarding setup',
        );
      }
      if (staff.password.trim().length < 6) {
        throw const ValidationDomainException(
          'Staff password must be at least 6 characters',
        );
      }
      if (staff.pin != null &&
          staff.pin!.isNotEmpty &&
          !RegExp(r'^\d{4,6}$').hasMatch(staff.pin!)) {
        throw const ValidationDomainException(
          'Staff PIN must be 4 to 6 digits',
        );
      }
    }

    final totalStoreCount = 1 + additionalStores.length;
    if (totalStoreCount > trialMaxStores) {
      throw LicenseLimitException(
        'Initial setup allows at most $trialMaxStores store(s).',
      );
    }

    final normalizedIdempotencyKey = _trimToNull(idempotencyKey);
    final deviceId = await _vaultService.getOrCreateDeviceInstallId(_nextId);

    // Fast-path idempotency return before expensive key derivation on retries.
    if (normalizedIdempotencyKey != null) {
      final existing =
          await (_db.select(_db.businesses)..where(
                (b) =>
                    b.onboardingIdempotencyKey.equals(normalizedIdempotencyKey),
              ))
              .getSingleOrNull();
      if (existing != null) {
        return _hydrateSession(
          businessId: existing.id,
          staffUserId: existing.ownerUserId,
          deviceId: deviceId,
        );
      }
    }

    final effectiveStoreName = _trimToNull(storeName) ?? 'Main Store';
    final effectiveStoreCode = (_trimToNull(storeCode) ?? 'MAIN-01')
        .toUpperCase();
    final effectiveCurrency = RegionalCurrency.fromCode(currencyCode).code;
    final effectiveLocale = _normalizeLocale(defaultLocale);

    final preparedStores =
        <
          ({
            String id,
            String name,
            String code,
            String? address,
            String? phone,
            OfflineStockMode mode,
            bool isDefault,
          })
        >[
          (
            id: _nextId(),
            name: effectiveStoreName,
            code: effectiveStoreCode,
            address: _trimToNull(storeAddress),
            phone: _trimToNull(storePhone),
            mode: offlineStockMode,
            isDefault: true,
          ),
        ];

    final usedStoreCodes = <String>{effectiveStoreCode};
    for (var i = 0; i < additionalStores.length; i++) {
      final spec = additionalStores[i];
      final branchNum = i + 2;
      final branchName = _trimToNull(spec.name) ?? 'Branch $branchNum';
      final branchCode =
          (_trimToNull(spec.code) ??
                  'BR-${branchNum.toString().padLeft(2, '0')}')
              .toUpperCase();
      if (!usedStoreCodes.add(branchCode)) {
        throw ValidationDomainException(
          'Duplicate store code "$branchCode" in onboarding setup',
        );
      }
      preparedStores.add((
        id: _nextId(),
        name: branchName,
        code: branchCode,
        address: _trimToNull(spec.address),
        phone: _trimToNull(spec.phone),
        mode: spec.offlineStockMode,
        isDefault: false,
      ));
    }

    final nowMs = _clockUtcMs();
    final businessId = _nextId();
    final primaryStoreId = preparedStores.first.id;
    final ownerUserId = _nextId();
    final passwordHash = await _passwordHasher.hashSecret(ownerPassword);
    final pinHash = (ownerPin != null && ownerPin.isNotEmpty)
        ? await _passwordHasher.hashSecret(ownerPin, iterations: 60000)
        : null;

    final preparedStaff =
        <
          ({
            String id,
            InitialStaffInput input,
            String passwordHash,
            String? pinHash,
          })
        >[];
    for (final s in initialStaff) {
      preparedStaff.add((
        id: _nextId(),
        input: s,
        passwordHash: await _passwordHasher.hashSecret(s.password),
        pinHash: (s.pin != null && s.pin!.isNotEmpty)
            ? await _passwordHasher.hashSecret(s.pin!, iterations: 60000)
            : null,
      ));
    }

    final ownerRoleId = _nextId();
    final adminRoleId = _nextId();
    final managerRoleId = _nextId();
    final cashierRoleId = _nextId();
    final roleIdsByCode = <SystemRoleCode, String>{
      SystemRoleCode.owner: ownerRoleId,
      SystemRoleCode.admin: adminRoleId,
      SystemRoleCode.manager: managerRoleId,
      SystemRoleCode.cashier: cashierRoleId,
    };

    final trialExpiresMs = nowMs + (30 * 24 * 60 * 60 * 1000);
    final trialClaims = LicenseClaims(
      licenseId: _nextId(),
      customerName: normalizedBusinessName,
      businessId: businessId,
      tier: LicenseTier.trial,
      maxStores: trialMaxStores,
      maxDevices: trialMaxDevices,
      issuedAtMs: nowMs,
      expiresAtMs: trialExpiresMs,
      graceDays: 14,
    );

    String resolvedBusinessId = businessId;
    String resolvedOwnerId = ownerUserId;
    String resolvedStoreId = primaryStoreId;
    var replayedExisting = false;

    await _db.transaction(() async {
      // Atomic idempotency check inside the serialized transaction prevents
      // concurrent retry races from inserting duplicate businesses.
      if (normalizedIdempotencyKey != null) {
        final existingInTx =
            await (_db.select(_db.businesses)..where(
                  (b) => b.onboardingIdempotencyKey.equals(
                    normalizedIdempotencyKey,
                  ),
                ))
                .getSingleOrNull();
        if (existingInTx != null) {
          resolvedBusinessId = existingInTx.id;
          resolvedOwnerId = existingInTx.ownerUserId;
          final defaultStore =
              await (_db.select(_db.stores)
                    ..where((s) => s.businessId.equals(existingInTx.id))
                    ..orderBy([(s) => OrderingTerm.asc(s.createdAt)])
                    ..limit(1))
                  .getSingleOrNull();
          if (defaultStore != null) {
            resolvedStoreId = defaultStore.id;
          }
          replayedExisting = true;
          return;
        }
      }

      await _db
          .into(_db.businesses)
          .insert(
            BusinessesCompanion.insert(
              id: businessId,
              name: normalizedBusinessName,
              legalName: Value(_trimToNull(legalName)),
              categoriesJson: jsonEncode(
                categories.map((c) => c.code).toList(),
              ),
              currencyCode: Value(effectiveCurrency),
              defaultLocale: Value(effectiveLocale),
              binVatNumber: Value(_trimToNull(binVatNumber)),
              phone: Value(_trimToNull(businessPhone)),
              email: Value(_trimToNull(businessEmail)),
              address: Value(_trimToNull(businessAddress)),
              ownerUserId: ownerUserId,
              deploymentMode: const Value('local_only'),
              onboardingIdempotencyKey: Value(normalizedIdempotencyKey),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      for (final storeSpec in preparedStores) {
        await _db
            .into(_db.stores)
            .insert(
              StoresCompanion.insert(
                id: storeSpec.id,
                businessId: businessId,
                name: storeSpec.name,
                code: storeSpec.code,
                address: Value(storeSpec.address),
                phone: Value(storeSpec.phone),
                offlineStockMode: Value(storeSpec.mode.code),
                isDefault: Value(storeSpec.isDefault),
                isActive: const Value(true),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      }

      await _db
          .into(_db.devices)
          .insertOnConflictUpdate(
            DevicesCompanion.insert(
              id: deviceId,
              businessId: businessId,
              storeId: primaryStoreId,
              deviceName:
                  _trimToNull(deviceName) ??
                  'Primary ${_currentPlatform.code.toUpperCase()} Terminal',
              platform: _currentPlatform.code,
              deviceFingerprintHash: deviceId,
              lastSeenAt: Value(nowMs),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      final roleTemplates = <(String, SystemRoleCode, int)>[
        (ownerRoleId, SystemRoleCode.owner, 10000),
        (adminRoleId, SystemRoleCode.admin, 10000),
        (managerRoleId, SystemRoleCode.manager, 2500),
        (cashierRoleId, SystemRoleCode.cashier, 500),
      ];

      for (final (roleId, sysRole, maxDisc) in roleTemplates) {
        await _db
            .into(_db.roles)
            .insert(
              RolesCompanion.insert(
                id: roleId,
                businessId: businessId,
                code: sysRole.code,
                name: sysRole.defaultDisplayName,
                isSystem: const Value(true),
                maxDiscountBps: Value(maxDisc),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
        for (final permKey in RolePermissionDefaults.forSystemRole(sysRole)) {
          await _db
              .into(_db.rolePermissions)
              .insert(
                RolePermissionsCompanion.insert(
                  id: _nextId(),
                  businessId: businessId,
                  roleId: roleId,
                  permissionKey: permKey,
                ),
              );
        }
      }

      await _db
          .into(_db.staffUsers)
          .insert(
            StaffUsersCompanion.insert(
              id: ownerUserId,
              businessId: businessId,
              fullName: normalizedOwnerName,
              username: normalizedOwnerUsername,
              phone: Value(
                _trimToNull(ownerPhone) ?? _trimToNull(businessPhone),
              ),
              email: Value(
                _trimToNull(ownerEmail) ??
                    _trimToNull(businessEmail) ??
                    _trimToNull(linkedGoogleAccount?.email),
              ),
              cloudAuthUid: Value(_trimToNull(linkedGoogleAccount?.subjectId)),
              googleEmail: Value(
                _trimToNull(linkedGoogleAccount?.email)?.toLowerCase(),
              ),
              passwordHash: passwordHash,
              pinHash: Value(pinHash),
              roleId: ownerRoleId,
              canAccessAllStores: const Value(true),
              isActive: const Value(true),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      for (final storeSpec in preparedStores) {
        await _db
            .into(_db.staffStoreAssignments)
            .insert(
              StaffStoreAssignmentsCompanion.insert(
                id: _nextId(),
                businessId: businessId,
                staffUserId: ownerUserId,
                storeId: storeSpec.id,
              ),
            );
      }

      for (final s in preparedStaff) {
        final targetRoleId = roleIdsByCode[s.input.roleCode] ?? cashierRoleId;
        await _db
            .into(_db.staffUsers)
            .insert(
              StaffUsersCompanion.insert(
                id: s.id,
                businessId: businessId,
                fullName: s.input.fullName.trim(),
                username: s.input.username.trim().toLowerCase(),
                phone: Value(_trimToNull(s.input.phone)),
                email: Value(_trimToNull(s.input.email)),
                passwordHash: s.passwordHash,
                pinHash: Value(s.pinHash),
                roleId: targetRoleId,
                canAccessAllStores: Value(s.input.canAccessAllStores),
                isActive: const Value(true),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
        await _db
            .into(_db.staffStoreAssignments)
            .insert(
              StaffStoreAssignmentsCompanion.insert(
                id: _nextId(),
                businessId: businessId,
                staffUserId: s.id,
                storeId: primaryStoreId,
              ),
            );
      }

      await _db
          .into(_db.licenseEntitlements)
          .insert(
            LicenseEntitlementsCompanion.insert(
              id: trialClaims.licenseId,
              businessId: businessId,
              tier: trialClaims.tier.code,
              maxStores: trialClaims.maxStores,
              maxDevices: trialClaims.maxDevices,
              issuedAt: trialClaims.issuedAtMs,
              expiresAt: Value(trialClaims.expiresAtMs),
              graceUntil: Value(
                trialExpiresMs + (trialClaims.graceDays * 24 * 60 * 60 * 1000),
              ),
              signedPayload: HishabLicenseVerifier.canonicalPayloadJson(
                trialClaims,
              ),
              signatureEd25519: 'LOCAL_TRIAL',
              verifiedAt: nowMs,
            ),
          );

      await _appendAuditAndOutboxTx(
        businessId: businessId,
        storeId: primaryStoreId,
        deviceId: deviceId,
        actorUserId: ownerUserId,
        actionCode: 'BUSINESS_ONBOARDED',
        entityType: 'business',
        entityId: businessId,
        afterMap: <String, Object?>{
          'business_name': normalizedBusinessName,
          'store_code': effectiveStoreCode,
          'store_count': preparedStores.length,
          'currency_code': effectiveCurrency,
          'default_locale': effectiveLocale,
          'categories': categories.map((c) => c.code).toList(),
          'google_linked': linkedGoogleAccount != null,
          'initial_staff_count': preparedStaff.length,
        },
        outboxOpType: 'CREATE_BUSINESS_BOOTSTRAP',
        nowMs: nowMs,
      );
    });

    await _vaultService.checkAndRecordClockMs(nowMs);
    return _hydrateSession(
      businessId: resolvedBusinessId,
      staffUserId: resolvedOwnerId,
      preferredStoreId: replayedExisting ? null : resolvedStoreId,
      deviceId: deviceId,
    );
  }

  Future<AuthenticatedStaffSession> authenticateWithPassword({
    required String businessId,
    required String username,
    required String password,
    String? preferredStoreId,
  }) async {
    final nowMs = _clockUtcMs();
    final deviceId = await _vaultService.getOrCreateDeviceInstallId(_nextId);
    final normalized = username.trim().toLowerCase();

    final user =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.businessId.equals(businessId) &
                  u.username.equals(normalized) &
                  u.deletedAt.isNull(),
            ))
            .getSingleOrNull();

    if (user == null || !user.isActive) {
      throw const AuthFailedException('Invalid username or inactive account');
    }

    if (PinLockoutPolicy.isLocked(user.pinLockedUntil, nowMs)) {
      throw AuthFailedException(
        'Account temporarily locked after failed attempts',
        lockedUntilMs: user.pinLockedUntil,
      );
    }

    final ok = await _passwordHasher.verifySecret(password, user.passwordHash);
    if (!ok) {
      await _recordFailedAttempt(
        user: user,
        deviceId: deviceId,
        nowMs: nowMs,
        method: 'password',
      );
    }

    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(user.id))).write(
        StaffUsersCompanion(
          pinFailedAttempts: const Value(0),
          pinLockedUntil: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );
      await _appendAuditAndOutboxTx(
        businessId: businessId,
        storeId: preferredStoreId,
        deviceId: deviceId,
        actorUserId: user.id,
        actionCode: 'LOGIN_SUCCESS',
        entityType: 'staff_user',
        entityId: user.id,
        afterMap: <String, Object?>{'method': 'password'},
        nowMs: nowMs,
      );
    });

    await _vaultService.checkAndRecordClockMs(nowMs);
    return _hydrateSession(
      businessId: businessId,
      staffUserId: user.id,
      preferredStoreId: preferredStoreId,
      deviceId: deviceId,
    );
  }

  Future<AuthenticatedStaffSession> authenticateWithPin({
    required String businessId,
    required String staffUserId,
    required String pin,
    String? preferredStoreId,
  }) async {
    final nowMs = _clockUtcMs();
    final deviceId = await _vaultService.getOrCreateDeviceInstallId(_nextId);

    final user =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.id.equals(staffUserId) &
                  u.businessId.equals(businessId) &
                  u.deletedAt.isNull(),
            ))
            .getSingleOrNull();

    if (user == null || !user.isActive || user.pinHash == null) {
      throw const AuthFailedException('PIN login is not available for user');
    }

    if (PinLockoutPolicy.isLocked(user.pinLockedUntil, nowMs)) {
      throw AuthFailedException(
        'PIN entry locked due to repeated failures',
        lockedUntilMs: user.pinLockedUntil,
      );
    }

    final ok = await _passwordHasher.verifySecret(pin, user.pinHash!);
    if (!ok) {
      await _recordFailedAttempt(
        user: user,
        deviceId: deviceId,
        nowMs: nowMs,
        method: 'pin',
      );
    }

    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(user.id))).write(
        StaffUsersCompanion(
          pinFailedAttempts: const Value(0),
          pinLockedUntil: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );
      await _appendAuditAndOutboxTx(
        businessId: businessId,
        storeId: preferredStoreId,
        deviceId: deviceId,
        actorUserId: user.id,
        actionCode: 'PIN_SWITCH_SUCCESS',
        entityType: 'staff_user',
        entityId: user.id,
        afterMap: <String, Object?>{'method': 'pin'},
        nowMs: nowMs,
      );
    });

    await _vaultService.checkAndRecordClockMs(nowMs);
    return _hydrateSession(
      businessId: businessId,
      staffUserId: user.id,
      preferredStoreId: preferredStoreId,
      deviceId: deviceId,
    );
  }

  Future<AuthenticatedStaffSession> authenticateWithGoogle({
    required GoogleAccountProfile profile,
    String? businessId,
    String? preferredStoreId,
  }) async {
    final nowMs = _clockUtcMs();
    final deviceId = await _vaultService.getOrCreateDeviceInstallId(_nextId);

    final matches =
        await (_db.select(_db.staffUsers)
              ..where(
                (u) =>
                    u.cloudAuthUid.equals(profile.subjectId) &
                    (businessId != null
                        ? u.businessId.equals(businessId)
                        : const Constant(true)) &
                    u.deletedAt.isNull() &
                    u.isActive.equals(true),
              )
              ..orderBy([(u) => OrderingTerm.asc(u.createdAt)]))
            .get();

    if (matches.isEmpty) {
      throw const AuthFailedException(
        'No active business account is linked to this Google account.',
      );
    }
    if (matches.length > 1 && businessId == null) {
      throw const ValidationDomainException(
        'Select which business to open with this Google account.',
      );
    }

    final user = matches.first;
    final normalizedGoogleEmail = profile.email.trim().toLowerCase();

    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(user.id))).write(
        StaffUsersCompanion(
          googleEmail: Value(normalizedGoogleEmail),
          updatedAt: Value(nowMs),
        ),
      );
      await _appendAuditAndOutboxTx(
        businessId: user.businessId,
        storeId: preferredStoreId,
        deviceId: deviceId,
        actorUserId: user.id,
        actionCode: 'LOGIN_SUCCESS',
        entityType: 'staff_user',
        entityId: user.id,
        afterMap: <String, Object?>{
          'method': 'google',
          'email': normalizedGoogleEmail,
        },
        nowMs: nowMs,
      );
    });

    await _vaultService.checkAndRecordClockMs(nowMs);
    return _hydrateSession(
      businessId: user.businessId,
      staffUserId: user.id,
      preferredStoreId: preferredStoreId,
      deviceId: deviceId,
    );
  }

  Future<AuthenticatedStaffSession> linkGoogleAccount({
    required AuthenticatedStaffSession session,
    required GoogleAccountProfile profile,
  }) async {
    final nowMs = _clockUtcMs();
    final normalizedEmail = profile.email.trim().toLowerCase();
    final subject = profile.subjectId.trim();
    if (subject.isEmpty) {
      throw const ValidationDomainException('Google subject ID is missing');
    }

    final existingOther =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.businessId.equals(session.business.id) &
                  u.cloudAuthUid.equals(subject) &
                  u.id.isNotValue(session.staffUser.id) &
                  u.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (existingOther != null) {
      throw const ValidationDomainException(
        'This Google account is already linked to another staff member in this business.',
      );
    }

    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(session.staffUser.id))).write(
        StaffUsersCompanion(
          cloudAuthUid: Value(subject),
          googleEmail: Value(normalizedEmail),
          email: Value(_trimToNull(session.staffUser.email) ?? normalizedEmail),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'GOOGLE_ACCOUNT_LINKED',
        entityType: 'staff_user',
        entityId: session.staffUser.id,
        afterMap: <String, Object?>{'google_email': normalizedEmail},
        outboxOpType: 'UPSERT_STAFF_USER',
        nowMs: nowMs,
      );
    });

    return _hydrateSession(
      businessId: session.business.id,
      staffUserId: session.staffUser.id,
      preferredStoreId: session.activeStore.id,
      deviceId: session.device.id,
    );
  }

  Future<AuthenticatedStaffSession> unlinkGoogleAccount({
    required AuthenticatedStaffSession session,
  }) async {
    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(session.staffUser.id))).write(
        StaffUsersCompanion(
          cloudAuthUid: const Value(null),
          googleEmail: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'GOOGLE_ACCOUNT_UNLINKED',
        entityType: 'staff_user',
        entityId: session.staffUser.id,
        beforeMap: <String, Object?>{
          'google_email': session.staffUser.googleEmail,
        },
        outboxOpType: 'UPSERT_STAFF_USER',
        nowMs: nowMs,
      );
    });

    return _hydrateSession(
      businessId: session.business.id,
      staffUserId: session.staffUser.id,
      preferredStoreId: session.activeStore.id,
      deviceId: session.device.id,
    );
  }

  /// Validates a Manager/Admin/Owner secret for a single restricted action
  /// without permanently elevating the currently signed-in Cashier session.
  Future<StaffUserEntity> verifySupervisorOverride({
    required AuthenticatedStaffSession currentSession,
    required String supervisorUsername,
    required String secretPinOrPassword,
    required String requiredPermission,
    required String reason,
  }) async {
    if (reason.trim().isEmpty) {
      throw const ValidationDomainException('Override reason is required');
    }
    final nowMs = _clockUtcMs();
    final normalized = supervisorUsername.trim().toLowerCase();

    final supervisor =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.businessId.equals(currentSession.business.id) &
                  u.username.equals(normalized) &
                  u.deletedAt.isNull() &
                  u.isActive.equals(true),
            ))
            .getSingleOrNull();

    if (supervisor == null) {
      throw const AuthFailedException('Supervisor account not found');
    }

    final rolePerms = await (_db.select(
      _db.rolePermissions,
    )..where((rp) => rp.roleId.equals(supervisor.roleId))).get();
    final permSet = rolePerms.map((e) => e.permissionKey).toSet();
    if (!permSet.contains(requiredPermission)) {
      throw PermissionDeniedException(
        requiredPermission,
        'Supervisor does not hold $requiredPermission',
      );
    }

    var verified = false;
    if (supervisor.pinHash != null) {
      verified = await _passwordHasher.verifySecret(
        secretPinOrPassword,
        supervisor.pinHash!,
      );
    }
    if (!verified) {
      verified = await _passwordHasher.verifySecret(
        secretPinOrPassword,
        supervisor.passwordHash,
      );
    }

    if (!verified) {
      await _db.transaction(() async {
        await _appendAuditAndOutboxTx(
          businessId: currentSession.business.id,
          storeId: currentSession.activeStore.id,
          deviceId: currentSession.device.id,
          actorUserId: currentSession.staffUser.id,
          actionCode: 'SUPERVISOR_OVERRIDE_FAILED',
          entityType: 'staff_user',
          entityId: supervisor.id,
          reason: reason,
          nowMs: nowMs,
        );
      });
      throw const AuthFailedException('Invalid supervisor credentials');
    }

    await _db.transaction(() async {
      await _appendAuditAndOutboxTx(
        businessId: currentSession.business.id,
        storeId: currentSession.activeStore.id,
        deviceId: currentSession.device.id,
        actorUserId: currentSession.staffUser.id,
        actionCode: 'SUPERVISOR_OVERRIDE_APPROVED',
        entityType: 'permission',
        entityId: requiredPermission,
        afterMap: <String, Object?>{
          'approved_by_user_id': supervisor.id,
          'approved_by_username': supervisor.username,
          'permission': requiredPermission,
        },
        reason: reason.trim(),
        nowMs: nowMs,
      );
    });

    final assigned = await (_db.select(
      _db.staffStoreAssignments,
    )..where((a) => a.staffUserId.equals(supervisor.id))).get();
    return _mapStaffUser(supervisor, assigned.map((e) => e.storeId).toList());
  }

  Future<List<StoreEntity>> listStores(
    AuthenticatedStaffSession session,
  ) async {
    final rows =
        await (_db.select(_db.stores)
              ..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.deletedAt.isNull(),
              )
              ..orderBy([
                (s) => OrderingTerm.desc(s.isDefault),
                (s) => OrderingTerm.asc(s.createdAt),
                (s) => OrderingTerm(
                  expression: const CustomExpression<int>('rowid'),
                  mode: OrderingMode.asc,
                ),
              ]))
            .get();
    final mapped = rows.map(_mapStore).toList();
    return mapped.where((s) => session.canAccessStore(s.id)).toList();
  }

  Future<StoreEntity> createStore({
    required AuthenticatedStaffSession session,
    required String name,
    required String code,
    String? address,
    String? phone,
    OfflineStockMode offlineStockMode = OfflineStockMode.strict,
  }) async {
    session.requirePermission(HishabPermission.storeManage);

    final existingStores =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .get();
    final licenseEval = await evaluateBusinessLicense(session.business.id);
    if (!licenseEval.canAddStore(existingStores.length)) {
      throw LicenseLimitException(
        'Current license tier (${licenseEval.claims.tier.displayName}) allows at most '
        '${licenseEval.claims.maxStores} store(s). Upgrade license to add more branches.',
      );
    }

    final normalizedCode = code.trim().toUpperCase();
    if (existingStores.any((s) => s.code == normalizedCode)) {
      throw ValidationDomainException(
        'Store code "$normalizedCode" already exists',
      );
    }

    final nowMs = _clockUtcMs();
    final storeId = _nextId();
    late StoreEntity created;

    await _db.transaction(() async {
      await _db
          .into(_db.stores)
          .insert(
            StoresCompanion.insert(
              id: storeId,
              businessId: session.business.id,
              name: name.trim(),
              code: normalizedCode,
              address: Value(address?.trim()),
              phone: Value(phone?.trim()),
              offlineStockMode: Value(offlineStockMode.code),
              isDefault: const Value(false),
              isActive: const Value(true),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: storeId,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'STORE_CREATED',
        entityType: 'store',
        entityId: storeId,
        afterMap: <String, Object?>{
          'name': name.trim(),
          'code': normalizedCode,
          'offline_stock_mode': offlineStockMode.code,
        },
        outboxOpType: 'UPSERT_STORE',
        nowMs: nowMs,
      );
    });

    final row = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(storeId))).getSingle();
    created = _mapStore(row);
    return created;
  }

  Future<void> updateStoreOfflineMode({
    required AuthenticatedStaffSession session,
    required String storeId,
    required OfflineStockMode mode,
  }) async {
    session.requirePermission(HishabPermission.storeManage);
    if (!session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff is not assigned to manage this store',
      );
    }
    final nowMs = _clockUtcMs();

    final current =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.id.equals(storeId) &
                  s.businessId.equals(session.business.id),
            ))
            .getSingle();

    await _db.transaction(() async {
      await (_db.update(_db.stores)..where((s) => s.id.equals(storeId))).write(
        StoresCompanion(
          offlineStockMode: Value(mode.code),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: storeId,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'STORE_STOCK_MODE_CHANGED',
        entityType: 'store',
        entityId: storeId,
        beforeMap: <String, Object?>{
          'offline_stock_mode': current.offlineStockMode,
        },
        afterMap: <String, Object?>{'offline_stock_mode': mode.code},
        outboxOpType: 'UPSERT_STORE',
        nowMs: nowMs,
      );
    });
  }

  Future<StoreEntity> updateStore({
    required AuthenticatedStaffSession session,
    required String storeId,
    required String name,
    required String code,
    String? address,
    String? phone,
    OfflineStockMode? offlineStockMode,
    bool? isActive,
  }) async {
    session.requirePermission(HishabPermission.storeManage);
    if (!session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff is not assigned to manage this store',
      );
    }
    final cleanName = name.trim();
    final normalizedCode = code.trim().toUpperCase();
    if (cleanName.isEmpty || normalizedCode.isEmpty) {
      throw const ValidationDomainException('Store name and code are required');
    }

    final existing =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.id.equals(storeId) &
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (existing == null) {
      throw const ValidationDomainException('Store not found');
    }

    final allStores =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .get();
    if (allStores.any((s) => s.id != storeId && s.code == normalizedCode)) {
      throw ValidationDomainException(
        'Store code "$normalizedCode" already exists',
      );
    }

    final nextActive = isActive ?? existing.isActive;
    if (!nextActive && existing.isDefault) {
      throw const ValidationDomainException(
        'Default flagship store cannot be deactivated',
      );
    }
    if (!nextActive &&
        allStores.where((s) => s.id != storeId && s.isActive).isEmpty) {
      throw const ValidationDomainException(
        'At least one active store is required',
      );
    }

    final nextMode =
        (offlineStockMode ??
                OfflineStockMode.fromCode(existing.offlineStockMode))
            .code;
    final nowMs = _clockUtcMs();

    await _db.transaction(() async {
      await (_db.update(_db.stores)..where((s) => s.id.equals(storeId))).write(
        StoresCompanion(
          name: Value(cleanName),
          code: Value(normalizedCode),
          address: Value(_trimToNull(address)),
          phone: Value(_trimToNull(phone)),
          offlineStockMode: Value(nextMode),
          isActive: Value(nextActive),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: storeId,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'STORE_UPDATED',
        entityType: 'store',
        entityId: storeId,
        beforeMap: <String, Object?>{
          'name': existing.name,
          'code': existing.code,
          'offline_stock_mode': existing.offlineStockMode,
          'is_active': existing.isActive,
        },
        afterMap: <String, Object?>{
          'name': cleanName,
          'code': normalizedCode,
          'offline_stock_mode': nextMode,
          'is_active': nextActive,
        },
        outboxOpType: 'UPSERT_STORE',
        nowMs: nowMs,
      );
    });

    final updated = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(storeId))).getSingle();
    return _mapStore(updated);
  }

  Future<BusinessEntity> updateBusinessProfile({
    required AuthenticatedStaffSession session,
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
    session.requirePermission(HishabPermission.businessSettingsManage);
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw const ValidationDomainException('Business name is required');
    }
    if (categories.isEmpty) {
      throw const ValidationDomainException(
        'Select at least one business category',
      );
    }

    final effectiveCurrency = RegionalCurrency.fromCode(currencyCode).code;
    final effectiveLocale = _normalizeLocale(defaultLocale);
    final nowMs = _clockUtcMs();

    await _db.transaction(() async {
      await (_db.update(
        _db.businesses,
      )..where((b) => b.id.equals(session.business.id))).write(
        BusinessesCompanion(
          name: Value(normalizedName),
          legalName: Value(_trimToNull(legalName)),
          binVatNumber: Value(_trimToNull(binVatNumber)),
          phone: Value(_trimToNull(phone)),
          email: Value(_trimToNull(email)),
          address: Value(_trimToNull(address)),
          categoriesJson: Value(
            jsonEncode(categories.map((c) => c.code).toList()),
          ),
          currencyCode: Value(effectiveCurrency),
          defaultLocale: Value(effectiveLocale),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'BUSINESS_PROFILE_UPDATED',
        entityType: 'business',
        entityId: session.business.id,
        beforeMap: <String, Object?>{
          'name': session.business.name,
          'currency_code': session.business.currencyCode,
          'default_locale': session.business.defaultLocale,
          'categories': session.business.categories.map((c) => c.code).toList(),
        },
        afterMap: <String, Object?>{
          'name': normalizedName,
          'currency_code': effectiveCurrency,
          'default_locale': effectiveLocale,
          'phone': _trimToNull(phone),
          'email': _trimToNull(email),
          'address': _trimToNull(address),
          'categories': categories.map((c) => c.code).toList(),
        },
        outboxOpType: 'UPSERT_BUSINESS',
        nowMs: nowMs,
      );
    });

    final updated = await (_db.select(
      _db.businesses,
    )..where((b) => b.id.equals(session.business.id))).getSingle();
    return _mapBusiness(updated);
  }

  Future<List<DeviceEntity>> listDevices(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.storeManage);
    final rows =
        await (_db.select(_db.devices)
              ..where((d) => d.businessId.equals(session.business.id))
              ..orderBy([(d) => OrderingTerm.asc(d.createdAt)]))
            .get();
    return rows
        .where((d) => session.canAccessStore(d.storeId))
        .map(_mapDevice)
        .toList();
  }

  Future<DeviceEntity> registerOrUpdateDevice({
    required AuthenticatedStaffSession session,
    required String deviceId,
    required String deviceName,
    String? storeId,
  }) async {
    session.requirePermission(HishabPermission.storeManage);
    final normalizedName = deviceName.trim();
    if (normalizedName.isEmpty) {
      throw const ValidationDomainException('Device name is required');
    }

    final existing =
        await (_db.select(_db.devices)..where(
              (d) =>
                  d.id.equals(deviceId) &
                  d.businessId.equals(session.business.id),
            ))
            .getSingleOrNull();
    if (existing == null) {
      throw const ValidationDomainException(
        'Device not found in this business',
      );
    }

    final targetStoreId = storeId ?? existing.storeId;
    if (!session.canAccessStore(existing.storeId) ||
        !session.canAccessStore(targetStoreId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff cannot update devices on unassigned stores',
      );
    }
    final storeExists =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.id.equals(targetStoreId) &
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (storeExists == null) {
      throw const ValidationDomainException(
        'Assigned store not found in this business',
      );
    }

    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.devices,
      )..where((d) => d.id.equals(deviceId))).write(
        DevicesCompanion(
          deviceName: Value(normalizedName),
          storeId: Value(targetStoreId),
          lastSeenAt: Value(nowMs),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: targetStoreId,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'DEVICE_UPDATED',
        entityType: 'device',
        entityId: deviceId,
        beforeMap: <String, Object?>{
          'device_name': existing.deviceName,
          'store_id': existing.storeId,
        },
        afterMap: <String, Object?>{
          'device_name': normalizedName,
          'store_id': targetStoreId,
        },
        outboxOpType: 'UPSERT_DEVICE',
        nowMs: nowMs,
      );
    });

    final updated = await (_db.select(
      _db.devices,
    )..where((d) => d.id.equals(deviceId))).getSingle();
    return _mapDevice(updated);
  }

  Future<void> revokeDevice({
    required AuthenticatedStaffSession session,
    required String targetDeviceId,
  }) async {
    session.requirePermission(HishabPermission.storeManage);
    if (targetDeviceId == session.device.id) {
      throw const ValidationDomainException(
        'Cannot revoke the currently active terminal device',
      );
    }

    final target =
        await (_db.select(_db.devices)..where(
              (d) =>
                  d.id.equals(targetDeviceId) &
                  d.businessId.equals(session.business.id),
            ))
            .getSingleOrNull();
    if (target == null) {
      throw const ValidationDomainException(
        'Device not found in this business',
      );
    }
    if (!session.canAccessStore(target.storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff cannot revoke devices on unassigned stores',
      );
    }

    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.devices,
      )..where((d) => d.id.equals(targetDeviceId))).write(
        DevicesCompanion(isRevoked: const Value(true), updatedAt: Value(nowMs)),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: target.storeId,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'DEVICE_REVOKED',
        entityType: 'device',
        entityId: targetDeviceId,
        beforeMap: <String, Object?>{'is_revoked': target.isRevoked},
        afterMap: const <String, Object?>{'is_revoked': true},
        outboxOpType: 'UPSERT_DEVICE',
        nowMs: nowMs,
      );
    });
  }

  Future<ProductCatalogEntry> createProductItem({
    required AuthenticatedStaffSession session,
    required String name,
    required String sku,
    required int sellingPricePaisa,
  }) async {
    session.requirePermission(HishabPermission.catalogManage);
    final normalizedName = name.trim();
    final normalizedSku = sku.trim().toUpperCase();
    if (normalizedName.isEmpty) {
      throw const ValidationDomainException('Product name is required');
    }
    if (normalizedSku.isEmpty) {
      throw const ValidationDomainException('Product SKU is required');
    }
    if (sellingPricePaisa < 0) {
      throw const ValidationDomainException('Selling price cannot be negative');
    }

    final duplicateSku =
        await (_db.select(_db.products)..where(
              (p) =>
                  p.businessId.equals(session.business.id) &
                  p.sku.equals(normalizedSku) &
                  p.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (duplicateSku != null) {
      throw ValidationDomainException(
        'SKU "$normalizedSku" already exists in this business',
      );
    }

    final nowMs = _clockUtcMs();
    final productId = _nextId();

    await _db.transaction(() async {
      await _db
          .into(_db.products)
          .insert(
            ProductsCompanion.insert(
              id: productId,
              businessId: session.business.id,
              name: normalizedName,
              sku: normalizedSku,
              sellingPricePaisa: sellingPricePaisa,
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'PRODUCT_CREATED',
        entityType: 'product',
        entityId: productId,
        afterMap: <String, Object?>{
          'name': normalizedName,
          'sku': normalizedSku,
          'selling_price_paisa': sellingPricePaisa,
        },
        outboxOpType: 'UPSERT_PRODUCT',
        nowMs: nowMs,
      );
    });

    return ProductCatalogEntry(
      id: productId,
      businessId: session.business.id,
      name: normalizedName,
      sku: normalizedSku,
      sellingPricePaisa: sellingPricePaisa,
      createdAtMs: nowMs,
    );
  }

  Future<List<ProductCatalogEntry>> listProductItems(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.catalogViewSell);
    final rows =
        await (_db.select(_db.products)
              ..where(
                (p) =>
                    p.businessId.equals(session.business.id) &
                    p.deletedAt.isNull() &
                    p.isActive.equals(true),
              )
              ..orderBy([(p) => OrderingTerm.asc(p.name)]))
            .get();

    return rows
        .map(
          (row) => ProductCatalogEntry(
            id: row.id,
            businessId: row.businessId,
            name: row.name,
            sku: row.sku,
            sellingPricePaisa: row.sellingPricePaisa,
            createdAtMs: row.createdAt,
          ),
        )
        .toList();
  }

  Future<void> updateBusinessCategories({
    required AuthenticatedStaffSession session,
    required List<BusinessCategory> categories,
  }) async {
    session.requirePermission(HishabPermission.businessSettingsManage);
    if (categories.isEmpty) {
      throw const ValidationDomainException(
        'Select at least one business category',
      );
    }
    final nowMs = _clockUtcMs();

    await _db.transaction(() async {
      await (_db.update(
        _db.businesses,
      )..where((b) => b.id.equals(session.business.id))).write(
        BusinessesCompanion(
          categoriesJson: Value(
            jsonEncode(categories.map((c) => c.code).toList()),
          ),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'BUSINESS_CATEGORIES_UPDATED',
        entityType: 'business',
        entityId: session.business.id,
        beforeMap: <String, Object?>{
          'categories': session.business.categories.map((c) => c.code).toList(),
        },
        afterMap: <String, Object?>{
          'categories': categories.map((c) => c.code).toList(),
        },
        outboxOpType: 'UPSERT_BUSINESS',
        nowMs: nowMs,
      );
    });
  }

  Future<List<RoleEntity>> listRoles(AuthenticatedStaffSession session) async {
    if (!session.hasPermission(HishabPermission.roleManage) &&
        !session.hasPermission(HishabPermission.staffView) &&
        !session.hasPermission(HishabPermission.staffManage)) {
      throw const PermissionDeniedException(HishabPermission.staffView);
    }
    final roleRows =
        await (_db.select(_db.roles)
              ..where(
                (r) =>
                    r.businessId.equals(session.business.id) &
                    r.deletedAt.isNull(),
              )
              ..orderBy([(r) => OrderingTerm.asc(r.createdAt)]))
            .get();
    final permRows = await (_db.select(
      _db.rolePermissions,
    )..where((rp) => rp.businessId.equals(session.business.id))).get();

    final permsByRole = <String, Set<String>>{};
    for (final rp in permRows) {
      permsByRole
          .putIfAbsent(rp.roleId, () => <String>{})
          .add(rp.permissionKey);
    }

    return roleRows
        .map(
          (r) => RoleEntity(
            id: r.id,
            businessId: r.businessId,
            code: r.code,
            name: r.name,
            isSystem: r.isSystem,
            maxDiscountBps: r.maxDiscountBps,
            permissions: Set<String>.unmodifiable(
              permsByRole[r.id] ?? const <String>{},
            ),
          ),
        )
        .toList();
  }

  Future<RoleEntity> createCustomRole({
    required AuthenticatedStaffSession session,
    required String name,
    required Iterable<String> permissions,
    int maxDiscountBps = 500,
  }) async {
    session.requirePermission(HishabPermission.roleManage);
    final sanitized = RolePermissionDefaults.sanitizeCustomPermissions(
      permissions,
    );
    final nowMs = _clockUtcMs();
    final roleId = _nextId();
    final slug =
        'custom_${name.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}_${roleId.substring(0, 4)}';

    await _db.transaction(() async {
      await _db
          .into(_db.roles)
          .insert(
            RolesCompanion.insert(
              id: roleId,
              businessId: session.business.id,
              code: slug,
              name: name.trim(),
              isSystem: const Value(false),
              maxDiscountBps: Value(maxDiscountBps),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      for (final key in sanitized) {
        await _db
            .into(_db.rolePermissions)
            .insert(
              RolePermissionsCompanion.insert(
                id: _nextId(),
                businessId: session.business.id,
                roleId: roleId,
                permissionKey: key,
              ),
            );
      }

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'CUSTOM_ROLE_CREATED',
        entityType: 'role',
        entityId: roleId,
        afterMap: <String, Object?>{
          'name': name.trim(),
          'permissions': sanitized.toList()..sort(),
        },
        outboxOpType: 'UPSERT_ROLE',
        nowMs: nowMs,
      );
    });

    return RoleEntity(
      id: roleId,
      businessId: session.business.id,
      code: slug,
      name: name.trim(),
      isSystem: false,
      maxDiscountBps: maxDiscountBps,
      permissions: Set<String>.unmodifiable(sanitized),
    );
  }

  Future<void> updateRolePermissions({
    required AuthenticatedStaffSession session,
    required String roleId,
    required Iterable<String> permissions,
  }) async {
    session.requirePermission(HishabPermission.roleManage);
    final role =
        await (_db.select(_db.roles)..where(
              (r) =>
                  r.id.equals(roleId) &
                  r.businessId.equals(session.business.id) &
                  r.deletedAt.isNull(),
            ))
            .getSingle();

    if (role.code == SystemRoleCode.owner.code) {
      throw const ValidationDomainException(
        'Business Owner system role permissions cannot be restricted',
      );
    }

    final sanitized = RolePermissionDefaults.sanitizeCustomPermissions(
      permissions,
    );
    final nowMs = _clockUtcMs();

    await _db.transaction(() async {
      final previous = await (_db.select(
        _db.rolePermissions,
      )..where((rp) => rp.roleId.equals(roleId))).get();

      await (_db.delete(
        _db.rolePermissions,
      )..where((rp) => rp.roleId.equals(roleId))).go();

      for (final key in sanitized) {
        await _db
            .into(_db.rolePermissions)
            .insert(
              RolePermissionsCompanion.insert(
                id: _nextId(),
                businessId: session.business.id,
                roleId: roleId,
                permissionKey: key,
              ),
            );
      }

      await (_db.update(_db.roles)..where((r) => r.id.equals(roleId))).write(
        RolesCompanion(updatedAt: Value(nowMs)),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'ROLE_PERMISSIONS_UPDATED',
        entityType: 'role',
        entityId: roleId,
        beforeMap: <String, Object?>{
          'permissions': previous.map((e) => e.permissionKey).toList()..sort(),
        },
        afterMap: <String, Object?>{'permissions': sanitized.toList()..sort()},
        outboxOpType: 'UPSERT_ROLE',
        nowMs: nowMs,
      );
    });
  }

  Future<List<StaffUserEntity>> listStaffUsers(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.staffView);
    final users =
        await (_db.select(_db.staffUsers)
              ..where(
                (u) =>
                    u.businessId.equals(session.business.id) &
                    u.deletedAt.isNull(),
              )
              ..orderBy([(u) => OrderingTerm.asc(u.fullName)]))
            .get();
    final assignments = await (_db.select(
      _db.staffStoreAssignments,
    )..where((a) => a.businessId.equals(session.business.id))).get();

    final storesByUser = <String, List<String>>{};
    for (final a in assignments) {
      storesByUser.putIfAbsent(a.staffUserId, () => <String>[]).add(a.storeId);
    }

    final allMapped = users
        .map((u) => _mapStaffUser(u, storesByUser[u.id] ?? const <String>[]))
        .toList();

    if (session.role.systemRole == SystemRoleCode.manager) {
      return allMapped
          .where(
            (u) =>
                u.canAccessAllStores ||
                u.assignedStoreIds.contains(session.activeStore.id),
          )
          .toList();
    }
    return allMapped;
  }

  Future<StaffUserEntity> createStaffUser({
    required AuthenticatedStaffSession session,
    required String fullName,
    required String username,
    String? phone,
    String? email,
    required String password,
    String? pin,
    required String roleId,
    required List<String> storeIds,
    bool canAccessAllStores = false,
  }) async {
    session.requirePermission(HishabPermission.staffManage);
    if (password.trim().length < 6) {
      throw const ValidationDomainException(
        'Password must be at least 6 characters',
      );
    }
    if (pin != null && pin.isNotEmpty && !RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      throw const ValidationDomainException('PIN must be 4 to 6 digits');
    }

    final role =
        await (_db.select(_db.roles)..where(
              (r) =>
                  r.id.equals(roleId) &
                  r.businessId.equals(session.business.id) &
                  r.deletedAt.isNull(),
            ))
            .getSingle();

    if (role.code == SystemRoleCode.owner.code &&
        session.role.systemRole != SystemRoleCode.owner) {
      throw const PermissionDeniedException(
        HishabPermission.businessOwnershipTransfer,
        'Only Business Owner can provision an Owner role user',
      );
    }

    final normalizedUsername = username.trim().toLowerCase();
    final duplicate =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.businessId.equals(session.business.id) &
                  u.username.equals(normalizedUsername) &
                  u.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (duplicate != null) {
      throw ValidationDomainException(
        'Username "$normalizedUsername" is already in use',
      );
    }

    final nowMs = _clockUtcMs();
    final userId = _nextId();
    final passwordHash = await _passwordHasher.hashSecret(password);
    final pinHash = (pin != null && pin.isNotEmpty)
        ? await _passwordHasher.hashSecret(pin, iterations: 60000)
        : null;

    final effectiveStores = storeIds.isEmpty
        ? <String>[session.activeStore.id]
        : storeIds;

    await _db.transaction(() async {
      await _db
          .into(_db.staffUsers)
          .insert(
            StaffUsersCompanion.insert(
              id: userId,
              businessId: session.business.id,
              fullName: fullName.trim(),
              username: normalizedUsername,
              phone: Value(phone?.trim()),
              email: Value(email?.trim()),
              passwordHash: passwordHash,
              pinHash: Value(pinHash),
              roleId: roleId,
              canAccessAllStores: Value(canAccessAllStores),
              isActive: const Value(true),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      for (final sId in effectiveStores) {
        await _db
            .into(_db.staffStoreAssignments)
            .insert(
              StaffStoreAssignmentsCompanion.insert(
                id: _nextId(),
                businessId: session.business.id,
                staffUserId: userId,
                storeId: sId,
              ),
            );
      }

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'STAFF_USER_CREATED',
        entityType: 'staff_user',
        entityId: userId,
        afterMap: <String, Object?>{
          'username': normalizedUsername,
          'role_code': role.code,
          'stores': effectiveStores,
        },
        outboxOpType: 'UPSERT_STAFF_USER',
        nowMs: nowMs,
      );
    });

    final created = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(userId))).getSingle();
    return _mapStaffUser(created, effectiveStores);
  }

  Future<StaffUserEntity> updateStaffUser({
    required AuthenticatedStaffSession session,
    required String staffUserId,
    String? fullName,
    String? phone,
    String? email,
    String? roleId,
    List<String>? storeIds,
    bool? canAccessAllStores,
    bool? isActive,
    String? newPassword,
    String? newPin,
    bool clearPinLockout = false,
  }) async {
    session.requirePermission(HishabPermission.staffManage);
    final targetUser =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.id.equals(staffUserId) &
                  u.businessId.equals(session.business.id) &
                  u.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (targetUser == null) {
      throw const ValidationDomainException('Staff user not found');
    }

    final currentRole = await (_db.select(
      _db.roles,
    )..where((r) => r.id.equals(targetUser.roleId))).getSingle();

    if (currentRole.code == SystemRoleCode.owner.code &&
        session.role.systemRole != SystemRoleCode.owner) {
      throw const PermissionDeniedException(
        HishabPermission.businessOwnershipTransfer,
        'Only Business Owner can modify an Owner account',
      );
    }

    late Role nextRole;
    if (roleId != null && roleId != targetUser.roleId) {
      nextRole =
          await (_db.select(_db.roles)..where(
                (r) =>
                    r.id.equals(roleId) &
                    r.businessId.equals(session.business.id) &
                    r.deletedAt.isNull(),
              ))
              .getSingle();
      if ((nextRole.code == SystemRoleCode.owner.code ||
              nextRole.code == SystemRoleCode.admin.code) &&
          session.role.systemRole != SystemRoleCode.owner) {
        throw const PermissionDeniedException(
          HishabPermission.businessOwnershipTransfer,
          'Only Business Owner can assign Owner or Admin roles',
        );
      }
      if (currentRole.code == SystemRoleCode.owner.code &&
          nextRole.code != SystemRoleCode.owner.code) {
        throw const PermissionDeniedException(
          HishabPermission.businessOwnershipTransfer,
          'Use Business Ownership Transfer to reassign the Owner role',
        );
      }
    } else {
      nextRole = currentRole;
    }

    final nextActive = isActive ?? targetUser.isActive;
    if (!nextActive && targetUser.id == session.staffUser.id) {
      throw const ValidationDomainException(
        'Cannot deactivate your currently signed-in account',
      );
    }
    if (!nextActive && currentRole.code == SystemRoleCode.owner.code) {
      throw const ValidationDomainException(
        'Business Owner account cannot be deactivated',
      );
    }

    String? nextPassHash;
    if (newPassword != null && newPassword.trim().isNotEmpty) {
      if (newPassword.trim().length < 6) {
        throw const ValidationDomainException(
          'Password must be at least 6 characters',
        );
      }
      nextPassHash = await _passwordHasher.hashSecret(newPassword.trim());
    }

    String? nextPinHash;
    if (newPin != null && newPin.trim().isNotEmpty) {
      if (!RegExp(r'^\d{4,6}$').hasMatch(newPin.trim())) {
        throw const ValidationDomainException('PIN must be 4 to 6 digits');
      }
      nextPinHash = await _passwordHasher.hashSecret(
        newPin.trim(),
        iterations: 60000,
      );
    }

    final existingAssignRows = await (_db.select(
      _db.staffStoreAssignments,
    )..where((a) => a.staffUserId.equals(targetUser.id))).get();
    final existingStores = existingAssignRows.map((a) => a.storeId).toList();
    final effectiveStores = storeIds == null
        ? existingStores
        : (storeIds.isEmpty ? <String>[session.activeStore.id] : storeIds);

    for (final sId in effectiveStores) {
      if (!session.canAccessStore(sId)) {
        throw PermissionDeniedException(
          HishabPermission.storeManage,
          'Cannot assign store $sId outside your accessible scope',
        );
      }
    }

    final nextAllStores = canAccessAllStores ?? targetUser.canAccessAllStores;
    if (nextAllStores &&
        session.role.systemRole != SystemRoleCode.owner &&
        session.role.systemRole != SystemRoleCode.admin) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Only Owner/Admin can grant unrestricted all-store access',
      );
    }

    final nextName = (fullName ?? targetUser.fullName).trim();
    if (nextName.isEmpty) {
      throw const ValidationDomainException('Full name cannot be empty');
    }

    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(targetUser.id))).write(
        StaffUsersCompanion(
          fullName: Value(nextName),
          phone: phone != null
              ? Value(_trimToNull(phone))
              : const Value.absent(),
          email: email != null
              ? Value(_trimToNull(email))
              : const Value.absent(),
          roleId: Value(nextRole.id),
          canAccessAllStores: Value(nextAllStores),
          isActive: Value(nextActive),
          passwordHash: nextPassHash != null
              ? Value(nextPassHash)
              : const Value.absent(),
          pinHash: nextPinHash != null
              ? Value(nextPinHash)
              : const Value.absent(),
          pinFailedAttempts: clearPinLockout
              ? const Value(0)
              : const Value.absent(),
          pinLockedUntil: clearPinLockout
              ? const Value(null)
              : const Value.absent(),
          updatedAt: Value(nowMs),
        ),
      );

      if (storeIds != null) {
        await (_db.delete(
          _db.staffStoreAssignments,
        )..where((a) => a.staffUserId.equals(targetUser.id))).go();
        for (final sId in effectiveStores.toSet()) {
          await _db
              .into(_db.staffStoreAssignments)
              .insert(
                StaffStoreAssignmentsCompanion.insert(
                  id: _nextId(),
                  businessId: session.business.id,
                  staffUserId: targetUser.id,
                  storeId: sId,
                ),
              );
        }
      }

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'STAFF_USER_UPDATED',
        entityType: 'staff_user',
        entityId: targetUser.id,
        beforeMap: <String, Object?>{
          'full_name': targetUser.fullName,
          'role_code': currentRole.code,
          'is_active': targetUser.isActive,
          'can_access_all_stores': targetUser.canAccessAllStores,
          'stores': existingStores,
        },
        afterMap: <String, Object?>{
          'full_name': nextName,
          'role_code': nextRole.code,
          'is_active': nextActive,
          'can_access_all_stores': nextAllStores,
          'stores': effectiveStores,
          'password_reset': nextPassHash != null,
          'pin_reset': nextPinHash != null,
        },
        outboxOpType: 'UPSERT_STAFF_USER',
        nowMs: nowMs,
      );
    });

    final updated = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(targetUser.id))).getSingle();
    return _mapStaffUser(updated, effectiveStores);
  }

  Future<void> transferBusinessOwnership({
    required AuthenticatedStaffSession session,
    required String targetStaffUserId,
  }) async {
    session.requirePermission(HishabPermission.businessOwnershipTransfer);
    if (targetStaffUserId == session.staffUser.id) {
      throw const ValidationDomainException(
        'Selected staff user is already the Business Owner',
      );
    }

    final targetUser =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.id.equals(targetStaffUserId) &
                  u.businessId.equals(session.business.id) &
                  u.deletedAt.isNull() &
                  u.isActive.equals(true),
            ))
            .getSingleOrNull();
    if (targetUser == null) {
      throw const ValidationDomainException(
        'Target active staff user not found',
      );
    }

    final ownerRole =
        await (_db.select(_db.roles)..where(
              (r) =>
                  r.businessId.equals(session.business.id) &
                  r.code.equals(SystemRoleCode.owner.code),
            ))
            .getSingle();
    final adminRole =
        await (_db.select(_db.roles)..where(
              (r) =>
                  r.businessId.equals(session.business.id) &
                  r.code.equals(SystemRoleCode.admin.code),
            ))
            .getSingle();

    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.businesses,
      )..where((b) => b.id.equals(session.business.id))).write(
        BusinessesCompanion(
          ownerUserId: Value(targetUser.id),
          updatedAt: Value(nowMs),
        ),
      );

      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(targetUser.id))).write(
        StaffUsersCompanion(
          roleId: Value(ownerRole.id),
          canAccessAllStores: const Value(true),
          updatedAt: Value(nowMs),
        ),
      );

      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(session.staffUser.id))).write(
        StaffUsersCompanion(
          roleId: Value(adminRole.id),
          updatedAt: Value(nowMs),
        ),
      );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'OWNERSHIP_TRANSFERRED',
        entityType: 'business',
        entityId: session.business.id,
        beforeMap: <String, Object?>{'owner_user_id': session.staffUser.id},
        afterMap: <String, Object?>{'owner_user_id': targetUser.id},
        outboxOpType: 'TRANSFER_OWNERSHIP',
        nowMs: nowMs,
      );
    });
  }

  Future<LicenseEvaluation> evaluateBusinessLicense(String businessId) async {
    final nowMs = _clockUtcMs();
    final clockTampered = await _vaultService.checkAndRecordClockMs(nowMs);
    final rows =
        await (_db.select(_db.licenseEntitlements)
              ..where((l) => l.businessId.equals(businessId))
              ..orderBy([(l) => OrderingTerm.desc(l.verifiedAt)])
              ..limit(1))
            .get();

    if (rows.isEmpty) {
      final fallback = LicenseClaims(
        licenseId: 'unbound-trial',
        customerName: 'Local Business',
        businessId: businessId,
        tier: LicenseTier.trial,
        maxStores: 1,
        maxDevices: 1,
        issuedAtMs: nowMs,
        expiresAtMs: nowMs + (30 * 24 * 60 * 60 * 1000),
      );
      return _licenseVerifier.evaluateLocalTrial(
        trialClaims: fallback,
        nowUtcMs: nowMs,
        clockTampered: clockTampered,
      );
    }

    final row = rows.first;
    final claims = LicenseClaims.fromMap(
      jsonDecode(row.signedPayload) as Map<String, dynamic>,
    );
    if (row.signatureEd25519 == 'LOCAL_TRIAL') {
      return _licenseVerifier.evaluateLocalTrial(
        trialClaims: claims,
        nowUtcMs: nowMs,
        clockTampered: clockTampered,
      );
    }

    return _licenseVerifier.verifyEnvelope(
      envelope: SignedLicenseEnvelope(
        payloadCanonicalJson: row.signedPayload,
        signatureBase64Url: row.signatureEd25519,
      ),
      expectedBusinessId: businessId,
      nowUtcMs: nowMs,
      clockTampered: clockTampered,
    );
  }

  Future<LicenseEvaluation> activateLicenseToken({
    required AuthenticatedStaffSession session,
    required String tokenString,
  }) async {
    session.requirePermission(HishabPermission.licenseManage);
    final nowMs = _clockUtcMs();
    final clockTampered = await _vaultService.checkAndRecordClockMs(nowMs);
    final envelope = SignedLicenseEnvelope.tryParseTokenString(tokenString);

    if (envelope == null) {
      throw const ValidationDomainException(
        'Invalid license key format. Expected HBFLIC1.<payload>.<signature>',
      );
    }

    final evaluation = await _licenseVerifier.verifyEnvelope(
      envelope: envelope,
      expectedBusinessId: session.business.id,
      nowUtcMs: nowMs,
      clockTampered: clockTampered,
    );

    if (evaluation.status == LicenseStatus.invalidSignature ||
        evaluation.status == LicenseStatus.businessMismatch) {
      await _db.transaction(() async {
        await _appendAuditAndOutboxTx(
          businessId: session.business.id,
          storeId: session.activeStore.id,
          deviceId: session.device.id,
          actorUserId: session.staffUser.id,
          actionCode: 'LICENSE_ACTIVATION_REJECTED',
          entityType: 'license',
          entityId: evaluation.claims.licenseId,
          afterMap: <String, Object?>{'status': evaluation.status.name},
          nowMs: nowMs,
        );
      });
      throw LicenseLimitException(
        evaluation.message ?? 'License signature rejected',
      );
    }

    final claims = evaluation.claims;
    final graceUntil = claims.expiresAtMs != null
        ? claims.expiresAtMs! + (claims.graceDays * 24 * 60 * 60 * 1000)
        : null;

    await _db.transaction(() async {
      await (_db.delete(
        _db.licenseEntitlements,
      )..where((l) => l.businessId.equals(session.business.id))).go();

      await _db
          .into(_db.licenseEntitlements)
          .insert(
            LicenseEntitlementsCompanion.insert(
              id: claims.licenseId,
              businessId: session.business.id,
              tier: claims.tier.code,
              maxStores: claims.maxStores,
              maxDevices: claims.maxDevices,
              issuedAt: claims.issuedAtMs,
              expiresAt: Value(claims.expiresAtMs),
              graceUntil: Value(graceUntil),
              signedPayload: envelope.payloadCanonicalJson,
              signatureEd25519: envelope.signatureBase64Url,
              verifiedAt: nowMs,
            ),
          );

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'LICENSE_ACTIVATED',
        entityType: 'license',
        entityId: claims.licenseId,
        afterMap: <String, Object?>{
          'tier': claims.tier.code,
          'max_stores': claims.maxStores,
          'max_devices': claims.maxDevices,
        },
        nowMs: nowMs,
      );
    });

    return evaluation;
  }

  Future<List<AuditLogEntity>> listAuditLogs(
    AuthenticatedStaffSession session, {
    int limit = 100,
  }) async {
    session.requirePermission(HishabPermission.auditView);
    final query = _db.select(_db.auditLogs)
      ..where((a) {
        final base = a.businessId.equals(session.business.id);
        if (session.role.systemRole == SystemRoleCode.manager) {
          return base &
              (a.storeId.equals(session.activeStore.id) | a.storeId.isNull());
        }
        return base;
      })
      ..orderBy([
        (a) => OrderingTerm.desc(a.createdAt),
        (a) => OrderingTerm(
          expression: const CustomExpression<int>('rowid'),
          mode: OrderingMode.desc,
        ),
      ])
      ..limit(limit);

    final rows = await query.get();
    return rows.map(_mapAuditLog).toList();
  }

  Future<AuditChainVerificationResult> verifyDeviceAuditIntegrity(
    AuthenticatedStaffSession session,
  ) async {
    session.requirePermission(HishabPermission.auditView);
    final rows =
        await (_db.select(_db.auditLogs)
              ..where(
                (a) =>
                    a.businessId.equals(session.business.id) &
                    a.deviceId.equals(session.device.id),
              )
              ..orderBy([
                (a) => OrderingTerm.asc(a.createdAt),
                (a) => OrderingTerm(
                  expression: const CustomExpression<int>('rowid'),
                  mode: OrderingMode.asc,
                ),
              ]))
            .get();
    return _auditHashChain.verifyDeviceChain(rows.map(_mapAuditLog).toList());
  }

  Future<List<SyncOutboxData>> listPendingOutbox(String businessId) {
    return (_db.select(_db.syncOutbox)
          ..where(
            (o) =>
                o.businessId.equals(businessId) &
                o.status.isIn(const ['pending', 'in_flight', 'retry_wait']),
          )
          ..orderBy([(o) => OrderingTerm.asc(o.localSeq)]))
        .get();
  }

  Future<BusinessEntity> updateBusinessDeploymentMode({
    required AuthenticatedStaffSession session,
    required DeploymentMode mode,
    String? cloudEndpointUrl,
  }) async {
    session.requirePermission(HishabPermission.businessSettingsManage);
    final nowMs = _clockUtcMs();
    await _db.transaction(() async {
      await (_db.update(
        _db.businesses,
      )..where((b) => b.id.equals(session.business.id))).write(
        BusinessesCompanion(
          deploymentMode: Value(mode.code),
          cloudEndpointUrl: Value(_trimToNull(cloudEndpointUrl)),
          updatedAt: Value(nowMs),
        ),
      );
      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'BUSINESS_DEPLOYMENT_MODE_UPDATED',
        entityType: 'business',
        entityId: session.business.id,
        beforeMap: <String, Object?>{
          'deployment_mode': session.business.deploymentMode.code,
        },
        afterMap: <String, Object?>{
          'deployment_mode': mode.code,
          'cloud_endpoint_url': _trimToNull(cloudEndpointUrl),
        },
        outboxOpType: 'UPSERT_BUSINESS',
        nowMs: nowMs,
      );
    });
    final updated = await (_db.select(
      _db.businesses,
    )..where((b) => b.id.equals(session.business.id))).getSingle();
    return _mapBusiness(updated);
  }

  Future<DeviceEntity> registerExplicitDevice({
    required AuthenticatedStaffSession session,
    required String deviceId,
    required String storeId,
    required String deviceName,
    required DevicePlatform platform,
    String? fingerprintHash,
  }) async {
    session.requirePermission(HishabPermission.storeManage);
    final cleanId = deviceId.trim();
    final cleanName = deviceName.trim();
    if (cleanId.isEmpty || cleanName.isEmpty) {
      throw const ValidationDomainException(
        'Device ID and device name are required',
      );
    }

    final storeRow =
        await (_db.select(_db.stores)..where(
              (s) =>
                  s.id.equals(storeId) &
                  s.businessId.equals(session.business.id) &
                  s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (storeRow == null) {
      throw const ValidationDomainException(
        'Target store not found in this business',
      );
    }

    final licenseEval = await evaluateBusinessLicense(session.business.id);
    final nowMs = _clockUtcMs();
    final cleanFp = (fingerprintHash?.trim().isNotEmpty ?? false)
        ? fingerprintHash!.trim()
        : cleanId;

    await _db.transaction(() async {
      final existing =
          await (_db.select(_db.devices)..where(
                (d) =>
                    d.id.equals(cleanId) &
                    d.businessId.equals(session.business.id),
              ))
              .getSingleOrNull();
      if (existing == null) {
        final activeDevices =
            await (_db.select(_db.devices)..where(
                  (d) =>
                      d.businessId.equals(session.business.id) &
                      d.isRevoked.equals(false),
                ))
                .get();
        if (activeDevices.length >= licenseEval.claims.maxDevices) {
          throw LicenseLimitException(
            'License permits at most ${licenseEval.claims.maxDevices} active device(s)',
          );
        }
        await _db
            .into(_db.devices)
            .insert(
              DevicesCompanion.insert(
                id: cleanId,
                businessId: session.business.id,
                storeId: storeId,
                deviceName: cleanName,
                platform: platform.code,
                deviceFingerprintHash: cleanFp,
                lastSeenAt: Value(nowMs),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      } else {
        await (_db.update(
          _db.devices,
        )..where((d) => d.id.equals(cleanId))).write(
          DevicesCompanion(
            storeId: Value(storeId),
            deviceName: Value(cleanName),
            platform: Value(platform.code),
            lastSeenAt: Value(nowMs),
            updatedAt: Value(nowMs),
          ),
        );
      }

      await _appendAuditAndOutboxTx(
        businessId: session.business.id,
        storeId: storeId,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'DEVICE_REGISTERED',
        entityType: 'device',
        entityId: cleanId,
        afterMap: <String, Object?>{
          'device_id': cleanId,
          'store_id': storeId,
          'device_name': cleanName,
          'platform': platform.code,
        },
        outboxOpType: 'UPSERT_DEVICE',
        nowMs: nowMs,
      );
    });

    final row = await (_db.select(
      _db.devices,
    )..where((d) => d.id.equals(cleanId))).getSingle();
    return _mapDevice(row);
  }

  Future<AuthenticatedStaffSession> switchActiveStore({
    required AuthenticatedStaffSession session,
    required String storeId,
  }) async {
    if (!session.canAccessStore(storeId)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Staff user is not assigned to this store',
      );
    }
    return _hydrateSession(
      businessId: session.business.id,
      staffUserId: session.staffUser.id,
      preferredStoreId: storeId,
      deviceId: session.device.id,
    );
  }

  Future<Never> _recordFailedAttempt({
    required StaffUser user,
    required String deviceId,
    required int nowMs,
    required String method,
  }) async {
    final nextFailures = user.pinFailedAttempts + 1;
    final lockDur = PinLockoutPolicy.lockoutDurationForFailures(nextFailures);
    final lockedUntil = lockDur > Duration.zero
        ? nowMs + lockDur.inMilliseconds
        : null;

    await _db.transaction(() async {
      await (_db.update(
        _db.staffUsers,
      )..where((u) => u.id.equals(user.id))).write(
        StaffUsersCompanion(
          pinFailedAttempts: Value(nextFailures),
          pinLockedUntil: Value(lockedUntil),
          updatedAt: Value(nowMs),
        ),
      );
      await _appendAuditAndOutboxTx(
        businessId: user.businessId,
        storeId: null,
        deviceId: deviceId,
        actorUserId: user.id,
        actionCode: lockedUntil != null ? 'AUTH_LOCKED_OUT' : 'LOGIN_FAILED',
        entityType: 'staff_user',
        entityId: user.id,
        afterMap: <String, Object?>{
          'method': method,
          'failed_attempts': nextFailures,
          'locked_until_ms': lockedUntil,
        },
        nowMs: nowMs,
      );
    });

    throw AuthFailedException(
      lockedUntil != null
          ? 'Too many failed attempts. Locked for ${lockDur.inSeconds}s.'
          : 'Invalid credentials',
      lockedUntilMs: lockedUntil,
    );
  }

  Future<void> _appendAuditAndOutboxTx({
    required String businessId,
    String? storeId,
    required String deviceId,
    required String actorUserId,
    required String actionCode,
    required String entityType,
    required String entityId,
    Map<String, Object?>? beforeMap,
    Map<String, Object?>? afterMap,
    String? reason,
    String? outboxOpType,
    required int nowMs,
  }) {
    return _ledgerWriter.appendAuditAndOutboxTx(
      businessId: businessId,
      storeId: storeId,
      deviceId: deviceId,
      actorUserId: actorUserId,
      actionCode: actionCode,
      entityType: entityType,
      entityId: entityId,
      beforeMap: beforeMap,
      afterMap: afterMap,
      reason: reason,
      outboxOpType: outboxOpType,
      nowMs: nowMs,
    );
  }

  Future<AuthenticatedStaffSession> _hydrateSession({
    required String businessId,
    required String staffUserId,
    String? preferredStoreId,
    required String deviceId,
  }) async {
    final businessRow = await (_db.select(
      _db.businesses,
    )..where((b) => b.id.equals(businessId))).getSingle();
    final userRow = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(staffUserId))).getSingle();
    final roleRow = await (_db.select(
      _db.roles,
    )..where((r) => r.id.equals(userRow.roleId))).getSingle();
    final permRows = await (_db.select(
      _db.rolePermissions,
    )..where((rp) => rp.roleId.equals(roleRow.id))).get();

    final allStoreRows =
        await (_db.select(_db.stores)
              ..where(
                (s) =>
                    s.businessId.equals(businessId) &
                    s.deletedAt.isNull() &
                    s.isActive.equals(true),
              )
              ..orderBy([
                (s) => OrderingTerm.desc(s.isDefault),
                (s) => OrderingTerm.asc(s.createdAt),
                (s) => OrderingTerm(
                  expression: const CustomExpression<int>('rowid'),
                  mode: OrderingMode.asc,
                ),
              ]))
            .get();
    final assignRows = await (_db.select(
      _db.staffStoreAssignments,
    )..where((a) => a.staffUserId.equals(staffUserId))).get();
    final assignedIds = assignRows.map((a) => a.storeId).toList();

    final sysRole = SystemRoleCode.fromCode(roleRow.code);
    final canAll =
        userRow.canAccessAllStores ||
        sysRole == SystemRoleCode.owner ||
        sysRole == SystemRoleCode.admin;

    final accessibleStores = allStoreRows
        .map(_mapStore)
        .where((s) => canAll || assignedIds.contains(s.id))
        .toList();

    if (accessibleStores.isEmpty) {
      throw const AuthFailedException('No active store assigned to staff user');
    }

    final activeStore = accessibleStores.firstWhere(
      (s) => s.id == preferredStoreId,
      orElse: () => accessibleStores.firstWhere(
        (s) => s.isDefault,
        orElse: () => accessibleStores.first,
      ),
    );

    final existingDevice =
        await (_db.select(_db.devices)..where(
              (d) => d.id.equals(deviceId) & d.businessId.equals(businessId),
            ))
            .getSingleOrNull();

    if (existingDevice != null && existingDevice.isRevoked) {
      throw const AuthFailedException(
        'This terminal device has been revoked by a business administrator.',
      );
    }

    final nowMs = _clockUtcMs();
    final Device deviceRow;
    if (existingDevice == null) {
      final activeDevices =
          await (_db.select(_db.devices)..where(
                (d) =>
                    d.businessId.equals(businessId) & d.isRevoked.equals(false),
              ))
              .get();
      final licenseEval = await evaluateBusinessLicense(businessId);
      if (activeDevices.length >= licenseEval.claims.maxDevices) {
        throw LicenseLimitException(
          'Current license tier (${licenseEval.claims.tier.displayName}) allows at most '
          '${licenseEval.claims.maxDevices} active device(s).',
        );
      }

      await _db
          .into(_db.devices)
          .insert(
            DevicesCompanion.insert(
              id: deviceId,
              businessId: businessId,
              storeId: activeStore.id,
              deviceName: 'Terminal ${_currentPlatform.code.toUpperCase()}',
              platform: _currentPlatform.code,
              deviceFingerprintHash: deviceId,
              lastSeenAt: Value(nowMs),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
      deviceRow = await (_db.select(
        _db.devices,
      )..where((d) => d.id.equals(deviceId))).getSingle();
    } else {
      await (_db.update(
        _db.devices,
      )..where((d) => d.id.equals(deviceId))).write(
        DevicesCompanion(lastSeenAt: Value(nowMs), updatedAt: Value(nowMs)),
      );
      deviceRow = existingDevice;
    }

    return AuthenticatedStaffSession(
      business: _mapBusiness(businessRow),
      activeStore: activeStore,
      device: _mapDevice(deviceRow),
      staffUser: _mapStaffUser(userRow, assignedIds),
      role: RoleEntity(
        id: roleRow.id,
        businessId: roleRow.businessId,
        code: roleRow.code,
        name: roleRow.name,
        isSystem: roleRow.isSystem,
        maxDiscountBps: roleRow.maxDiscountBps,
        permissions: Set<String>.unmodifiable(
          permRows.map((p) => p.permissionKey),
        ),
      ),
      accessibleStores: accessibleStores,
    );
  }

  BusinessEntity _mapBusiness(BusinessesData row) {
    final rawCats = (jsonDecode(row.categoriesJson) as List<dynamic>)
        .cast<String>();
    return BusinessEntity(
      id: row.id,
      name: row.name,
      legalName: row.legalName,
      categories: rawCats.map(BusinessCategory.fromCode).toList(),
      currencyCode: row.currencyCode,
      defaultLocale: row.defaultLocale,
      binVatNumber: row.binVatNumber,
      phone: row.phone,
      email: row.email,
      address: row.address,
      ownerUserId: row.ownerUserId,
      deploymentMode: DeploymentMode.fromCode(row.deploymentMode),
      onboardingIdempotencyKey: row.onboardingIdempotencyKey,
      createdAtMs: row.createdAt,
      updatedAtMs: row.updatedAt,
    );
  }

  DeviceEntity _mapDevice(Device row) {
    return DeviceEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceName: row.deviceName,
      platform: DevicePlatform.fromCode(row.platform),
      fingerprintHash: row.deviceFingerprintHash,
      lastSeenAtMs: row.lastSeenAt,
      isRevoked: row.isRevoked,
      createdAtMs: row.createdAt,
    );
  }

  StoreEntity _mapStore(Store row) {
    return StoreEntity(
      id: row.id,
      businessId: row.businessId,
      name: row.name,
      code: row.code,
      address: row.address,
      phone: row.phone,
      offlineStockMode: OfflineStockMode.fromCode(row.offlineStockMode),
      isDefault: row.isDefault,
      isActive: row.isActive,
      createdAtMs: row.createdAt,
      updatedAtMs: row.updatedAt,
    );
  }

  StaffUserEntity _mapStaffUser(StaffUser row, List<String> assignedIds) {
    return StaffUserEntity(
      id: row.id,
      businessId: row.businessId,
      fullName: row.fullName,
      username: row.username,
      phone: row.phone,
      email: row.email,
      cloudAuthUid: row.cloudAuthUid,
      googleEmail: row.googleEmail,
      roleId: row.roleId,
      hasPin: row.pinHash != null && row.pinHash!.isNotEmpty,
      pinFailedAttempts: row.pinFailedAttempts,
      pinLockedUntilMs: row.pinLockedUntil,
      isActive: row.isActive,
      canAccessAllStores: row.canAccessAllStores,
      assignedStoreIds: assignedIds,
    );
  }

  AuditLogEntity _mapAuditLog(AuditLog row) {
    return AuditLogEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceId: row.deviceId,
      actorUserId: row.actorUserId,
      actionCode: row.actionCode,
      entityType: row.entityType,
      entityId: row.entityId,
      beforeJson: row.beforeJson,
      afterJson: row.afterJson,
      reason: row.reason,
      prevHash: row.prevHash,
      entryHash: row.entryHash,
      createdAtMs: row.createdAt,
    );
  }
}
