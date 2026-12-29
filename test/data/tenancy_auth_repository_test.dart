import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/licensing_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/google_auth_port.dart';
import 'package:hishabflow/core/security/license_verifier.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late LocalSecurityVaultService vaultService;
  late TenancyAuthRepository repo;
  late SimpleKeyPair vendorKeyPair;
  var fakeClockMs = 1798500000000;

  setUp(() async {
    db = AppDatabase.inMemory();
    vaultService = LocalSecurityVaultService(InMemorySecureVault());
    vendorKeyPair = await Ed25519().newKeyPair();
    final pub = await vendorKeyPair.extractPublicKey();
    repo = TenancyAuthRepository(
      db: db,
      vaultService: vaultService,
      passwordHasher: PasswordHasher(defaultIterations: 2000),
      licenseVerifier: HishabLicenseVerifier(vendorPublicKeyBytes: pub.bytes),
      clockUtcMs: () => fakeClockMs,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('Onboarding creates isolated business, store, roles, audit chain, and outbox', () async {
    final ownerSession = await repo.createBusinessOnboarding(
      businessName: 'Mayer Doa Super Shop',
      categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
      storeName: 'Dhanmondi Main',
      storeCode: 'DHN-01',
      offlineStockMode: OfflineStockMode.allocated,
      ownerFullName: 'Kamrul Hasan',
      ownerUsername: 'kamrul',
      ownerPassword: 'secret123',
      ownerPin: '1234',
    );

    expect(ownerSession.business.name, 'Mayer Doa Super Shop');
    expect(ownerSession.business.categories.length, 2);
    expect(
      ownerSession.activeStore.offlineStockMode,
      OfflineStockMode.allocated,
    );
    expect(ownerSession.role.systemRole, SystemRoleCode.owner);

    final outbox = await repo.listPendingOutbox(ownerSession.business.id);
    expect(outbox.length, 1);
    expect(outbox.first.operationType, 'CREATE_BUSINESS_BOOTSTRAP');

    final auditCheck = await repo.verifyDeviceAuditIntegrity(ownerSession);
    expect(auditCheck.isValid, isTrue);
    expect(auditCheck.checkedCount, 1);

    // Second independent business has strict tenant isolation
    final bizB = await repo.createBusinessOnboarding(
      businessName: 'Desh Electronics',
      categories: [BusinessCategory.electronics],
      storeName: 'Banani Outlet',
      storeCode: 'BNN-01',
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Tariqul Islam',
      ownerUsername: 'tariq',
      ownerPassword: 'secret123',
    );

    final storesA = await repo.listStores(ownerSession);
    final storesB = await repo.listStores(bizB);
    expect(storesA.map((s) => s.code), ['DHN-01']);
    expect(storesB.map((s) => s.code), ['BNN-01']);
  });

  test('Cashier restrictions, PIN lockout, and supervisor override work end-to-end', () async {
    final ownerSession = await repo.createBusinessOnboarding(
      businessName: 'Care Pharma',
      categories: [BusinessCategory.pharmacy],
      storeName: 'Mirpur Branch',
      storeCode: 'MRP-01',
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Owner Rahman',
      ownerUsername: 'owner',
      ownerPassword: 'ownerPass99',
      ownerPin: '9988',
    );

    final roles = await repo.listRoles(ownerSession);
    final cashierRole = roles.firstWhere((r) => r.code == 'cashier');

    final cashierUser = await repo.createStaffUser(
      session: ownerSession,
      fullName: 'Rafi Cashier',
      username: 'rafi',
      password: 'cashierPass',
      pin: '4321',
      roleId: cashierRole.id,
      storeIds: [ownerSession.activeStore.id],
    );

    // 5 wrong PIN attempts lock out the cashier
    for (var i = 0; i < 4; i++) {
      await expectLater(
        repo.authenticateWithPin(
          businessId: ownerSession.business.id,
          staffUserId: cashierUser.id,
          pin: '0000',
        ),
        throwsA(isA<AuthFailedException>()),
      );
    }
    await expectLater(
      repo.authenticateWithPin(
        businessId: ownerSession.business.id,
        staffUserId: cashierUser.id,
        pin: '0000',
      ),
      throwsA(
        isA<AuthFailedException>().having(
          (e) => e.lockedUntilMs,
          'lockedUntilMs',
          isNotNull,
        ),
      ),
    );

    // Even with correct PIN during lockout window, auth is blocked
    await expectLater(
      repo.authenticateWithPin(
        businessId: ownerSession.business.id,
        staffUserId: cashierUser.id,
        pin: '4321',
      ),
      throwsA(isA<AuthFailedException>()),
    );

    // Advance clock past 30s lockout -> PIN succeeds
    fakeClockMs += 35000;
    final cashierSession = await repo.authenticateWithPin(
      businessId: ownerSession.business.id,
      staffUserId: cashierUser.id,
      pin: '4321',
    );
    expect(cashierSession.role.systemRole, SystemRoleCode.cashier);

    // Cashier blocked from restricted actions
    await expectLater(
      repo.createStore(
        session: cashierSession,
        name: 'Unauthorized Branch',
        code: 'UNAUTH',
      ),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      repo.listAuditLogs(cashierSession),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      repo.createCustomRole(
        session: cashierSession,
        name: 'HackRole',
        permissions: HishabPermission.all,
      ),
      throwsA(isA<PermissionDeniedException>()),
    );

    // Supervisor override authorizes a single return/void check without elevating cashier
    final supervisor = await repo.verifySupervisorOverride(
      currentSession: cashierSession,
      supervisorUsername: 'owner',
      secretPinOrPassword: '9988',
      requiredPermission: HishabPermission.posSaleReturnVoid,
      reason: 'Customer returned unopened strip',
    );
    expect(supervisor.id, ownerSession.staffUser.id);
    expect(
      cashierSession.hasPermission(HishabPermission.posSaleReturnVoid),
      isFalse,
    );
  });

  test(
    'License activation unlocks store cap and audit tampering is detected',
    () async {
      final ownerSession = await repo.createBusinessOnboarding(
        businessName: 'Urban Threads',
        categories: [BusinessCategory.clothing],
        storeName: 'Banani',
        storeCode: 'BNN-01',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Sadia Afrin',
        ownerUsername: 'sadia',
        ownerPassword: 'password123',
        trialMaxStores: 1,
      );

      // Explicit 1-store trial cap blocks creating a second store before activation
      await expectLater(
        repo.createStore(session: ownerSession, name: 'Uttara', code: 'UTR-01'),
        throwsA(isA<LicenseLimitException>()),
      );

      // Activate valid Ed25519 multi-store license
      final claims = LicenseClaims(
        licenseId: 'lic-pro-1',
        customerName: 'Urban Threads',
        businessId: ownerSession.business.id,
        tier: LicenseTier.multiStore,
        maxStores: 3,
        maxDevices: 5,
        issuedAtMs: fakeClockMs,
        expiresAtMs: fakeClockMs + 86400000 * 365,
      );
      final envelope = await HishabLicenseVerifier.signClaims(
        claims: claims,
        privateKeyPair: vendorKeyPair,
      );
      final eval = await repo.activateLicenseToken(
        session: ownerSession,
        tokenString: envelope.encodeTokenString(),
      );
      expect(eval.status, LicenseStatus.active);

      // Now adding second store succeeds
      final secondStore = await repo.createStore(
        session: ownerSession,
        name: 'Uttara',
        code: 'UTR-01',
      );
      expect(secondStore.code, 'UTR-01');

      // Audit chain intact before tampering
      final okAudit = await repo.verifyDeviceAuditIntegrity(ownerSession);
      expect(okAudit.isValid, isTrue);

      // Simulate direct SQLite tampering on one audit log row
      await (db.update(db.auditLogs)
            ..where((a) => a.actionCode.equals('STORE_CREATED')))
          .write(const AuditLogsCompanion(actionCode: Value('STORE_HACKED')));

      final brokenAudit = await repo.verifyDeviceAuditIntegrity(ownerSession);
      expect(brokenAudit.isValid, isFalse);
      expect(brokenAudit.failureReason, contains('Payload digest mismatch'));
    },
  );

  test('Local-only setup works without internet and allows skipping store/contact details', () async {
    final session = await repo.createBusinessOnboarding(
      businessName: 'Corner Kirana',
      categories: [BusinessCategory.grocery],
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Karim Uddin',
      ownerUsername: 'karim',
      ownerPassword: 'offlinePass1',
      // storeName, storeCode, phone, email, and address are intentionally omitted
    );

    expect(session.business.deploymentMode, DeploymentMode.localOnly);
    expect(session.business.phone, isNull);
    expect(session.business.email, isNull);
    expect(session.business.address, isNull);
    expect(session.activeStore.name, 'Main Store');
    expect(session.activeStore.code, 'MAIN-01');
    expect(session.activeStore.phone, isNull);
    expect(session.activeStore.address, isNull);

    // Offline authentication succeeds purely against local encrypted SQLite
    final reAuth = await repo.authenticateWithPassword(
      businessId: session.business.id,
      username: 'karim',
      password: 'offlinePass1',
    );
    expect(reAuth.business.id, session.business.id);
    expect(reAuth.staffUser.googleEmail, isNull);
  });

  test(
    'One user, one business and owner-only setup vs adding staff later',
    () async {
      final ownerSession = await repo.createBusinessOnboarding(
        businessName: 'Solo Pharmacy',
        categories: [BusinessCategory.pharmacy],
        currencyCode: 'BDT',
        defaultLocale: 'bn',
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Dr. Nasrin Akter',
        ownerUsername: 'nasrin',
        ownerPassword: 'passWord99',
        ownerPin: '5678',
      );

      final businesses = await repo.listBusinesses();
      expect(businesses.length, 1);
      expect(businesses.single.defaultLocale, 'bn');

      // Owner with no additional staff
      final initialStaff = await repo.listStaffUsers(ownerSession);
      expect(initialStaff.length, 1);
      expect(initialStaff.single.id, ownerSession.staffUser.id);
      expect(
        await repo.listStaffForLogin(ownerSession.business.id),
        hasLength(1),
      );

      // Owner adds staff later and assigns to default store
      final roles = await repo.listRoles(ownerSession);
      final cashierRole = roles.firstWhere((r) => r.code == 'cashier');
      final cashier = await repo.createStaffUser(
        session: ownerSession,
        fullName: 'Tarek Cashier',
        username: 'tarek',
        password: 'cashierPass1',
        pin: '2233',
        roleId: cashierRole.id,
        storeIds: [ownerSession.activeStore.id],
      );

      final updatedStaff = await repo.listStaffUsers(ownerSession);
      expect(updatedStaff.length, 2);

      final cashierSession = await repo.authenticateWithPin(
        businessId: ownerSession.business.id,
        staffUserId: cashier.id,
        pin: '2233',
      );
      expect(cashierSession.staffUser.username, 'tarek');
      expect(cashierSession.role.systemRole, SystemRoleCode.cashier);
    },
  );

  test('One user, multiple stores across onboarding and flexible post-setup creation', () async {
    final session = await repo.createBusinessOnboarding(
      businessName: 'Multi Branch Apparel',
      categories: [BusinessCategory.clothing, BusinessCategory.other],
      storeName: 'Gulshan Flagship',
      storeCode: 'GLS-01',
      offlineStockMode: OfflineStockMode.allocated,
      additionalStores: const [
        OnboardingStoreInput(
          name: 'Dhanmondi Outlet',
          code: 'DHN-02',
          offlineStockMode: OfflineStockMode.strict,
        ),
        // Skipped branch name/code auto-generates clean branch labels
        OnboardingStoreInput(),
      ],
      ownerFullName: 'Zahirul Haque',
      ownerUsername: 'zahir',
      ownerPassword: 'password123',
      initialStaff: const [
        InitialStaffInput(
          fullName: 'Mina Sales',
          username: 'mina',
          password: 'password123',
          pin: '1122',
          roleCode: SystemRoleCode.cashier,
        ),
      ],
    );

    // Owner also adds a 4th branch later
    final branch4 = await repo.createStore(
      session: session,
      name: 'Uttara Sector 7',
      code: 'UTR-04',
    );

    final stores = await repo.listStores(session);
    expect(stores.map((s) => s.code), ['GLS-01', 'DHN-02', 'BR-03', 'UTR-04']);
    expect(stores[2].name, 'Branch 3');

    final switched = await repo.switchActiveStore(
      session: session,
      storeId: branch4.id,
    );
    expect(switched.activeStore.id, branch4.id);
    expect(switched.activeStore.code, 'UTR-04');
  });

  test('Separate businesses with identical product names remain completely isolated', () async {
    final sessionA = await repo.createBusinessOnboarding(
      businessName: 'Padma Pharma',
      categories: [BusinessCategory.pharmacy],
      storeName: 'Padma Main',
      storeCode: 'PDM-01',
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Owner A',
      ownerUsername: 'ownera',
      ownerPassword: 'passwordA1',
    );

    final sessionB = await repo.createBusinessOnboarding(
      businessName: 'Meghna Meds',
      categories: [BusinessCategory.pharmacy],
      storeName: 'Meghna Main',
      storeCode: 'MGH-01',
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Owner B',
      ownerUsername: 'ownerb',
      ownerPassword: 'passwordB1',
    );

    final prodA = await repo.createProductItem(
      session: sessionA,
      name: 'Napa Extra 500mg',
      sku: 'MED-500',
      sellingPricePaisa: 250,
    );
    final prodB = await repo.createProductItem(
      session: sessionB,
      name: 'Napa Extra 500mg',
      sku: 'MED-500',
      sellingPricePaisa: 300,
    );

    expect(prodA.id, isNot(prodB.id));
    expect(prodA.businessId, sessionA.business.id);
    expect(prodB.businessId, sessionB.business.id);

    final listA = await repo.listProductItems(sessionA);
    final listB = await repo.listProductItems(sessionB);
    expect(listA.length, 1);
    expect(listB.length, 1);
    expect(listA.single.sellingPricePaisa, 250);
    expect(listB.single.sellingPricePaisa, 300);
  });

  test('Onboarding retry idempotency prevents duplicate businesses sequentially and concurrently', () async {
    const idempKey = 'onboard-retry-key-001';

    final first = await repo.createBusinessOnboarding(
      businessName: 'Jamuna Electronics',
      categories: [BusinessCategory.electronics],
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Farid Ahmed',
      ownerUsername: 'farid',
      ownerPassword: 'password123',
      idempotencyKey: idempKey,
    );

    final retry = await repo.createBusinessOnboarding(
      businessName: 'Jamuna Electronics',
      categories: [BusinessCategory.electronics],
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Farid Ahmed',
      ownerUsername: 'farid',
      ownerPassword: 'password123',
      idempotencyKey: idempKey,
    );

    expect(retry.business.id, first.business.id);
    expect(retry.staffUser.id, first.staffUser.id);
    expect(await repo.listBusinesses(), hasLength(1));

    // Also verify parallel race with a fresh key creates strictly one business
    const parallelKey = 'onboard-retry-race-002';
    final results = await Future.wait([
      repo.createBusinessOnboarding(
        businessName: 'Parallel Shop',
        categories: [BusinessCategory.grocery],
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Sumon Mia',
        ownerUsername: 'sumon',
        ownerPassword: 'password123',
        idempotencyKey: parallelKey,
      ),
      repo.createBusinessOnboarding(
        businessName: 'Parallel Shop',
        categories: [BusinessCategory.grocery],
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Sumon Mia',
        ownerUsername: 'sumon',
        ownerPassword: 'password123',
        idempotencyKey: parallelKey,
      ),
    ]);

    expect(results[0].business.id, results[1].business.id);
    expect(await repo.listBusinesses(), hasLength(2));
  });

  test('Google Sign-In link/login, business profile edit, and device registration/revocation work', () async {
    const googleProfile = GoogleAccountProfile(
      subjectId: 'google-sub-9001',
      email: 'Rashed.Owner@gmail.com',
      displayName: 'Rashedul Islam',
    );

    final session = await repo.createBusinessOnboarding(
      businessName: 'Rashed Enterprise',
      categories: [BusinessCategory.grocery],
      currencyCode: 'BDT',
      defaultLocale: 'en',
      offlineStockMode: OfflineStockMode.strict,
      ownerFullName: 'Rashedul Islam',
      ownerUsername: 'rashed',
      ownerPassword: 'password123',
      linkedGoogleAccount: googleProfile,
      deviceName: 'Main Counter PC',
    );

    expect(session.staffUser.cloudAuthUid, 'google-sub-9001');
    expect(session.staffUser.googleEmail, 'rashed.owner@gmail.com');
    expect(session.device.deviceName, 'Main Counter PC');

    // Google authentication matches linked business without password
    final googleBusinesses = await repo.listBusinessesForGoogleSubject(
      'google-sub-9001',
    );
    expect(googleBusinesses.length, 1);
    final googleSession = await repo.authenticateWithGoogle(
      profile: googleProfile,
      businessId: googleBusinesses.single.business.id,
    );
    expect(googleSession.staffUser.id, session.staffUser.id);

    // Edit business profile including contact details, currency, and language
    final updatedProfile = await repo.updateBusinessProfile(
      session: googleSession,
      name: 'Rashed Super Mart',
      legalName: 'Rashed Super Mart Ltd.',
      binVatNumber: '001122334-0101',
      phone: '01711000000',
      email: 'hello@rashedmart.bd',
      address: 'Banani Road 11, Dhaka',
      categories: [BusinessCategory.grocery, BusinessCategory.superShop],
      currencyCode: 'USD',
      defaultLocale: 'bn',
    );
    expect(updatedProfile.name, 'Rashed Super Mart');
    expect(updatedProfile.currencyCode, 'USD');
    expect(updatedProfile.defaultLocale, 'bn');
    expect(updatedProfile.phone, '01711000000');
    expect(updatedProfile.categories.length, 2);

    // Register a secondary device via a second vault & verify revocation blocks login
    final vaultB = LocalSecurityVaultService(InMemorySecureVault());
    final repoOnDeviceB = TenancyAuthRepository(
      db: db,
      vaultService: vaultB,
      passwordHasher: PasswordHasher(defaultIterations: 2000),
      clockUtcMs: () => fakeClockMs,
    );
    final deviceBSession = await repoOnDeviceB.authenticateWithPassword(
      businessId: session.business.id,
      username: 'rashed',
      password: 'password123',
    );
    expect(deviceBSession.device.id, isNot(session.device.id));

    await repo.registerOrUpdateDevice(
      session: session,
      deviceId: deviceBSession.device.id,
      deviceName: 'Floor Tablet 2',
      storeId: session.activeStore.id,
    );
    final devices = await repo.listDevices(session);
    expect(devices.length, 2);
    expect(
      devices.firstWhere((d) => d.id == deviceBSession.device.id).deviceName,
      'Floor Tablet 2',
    );

    await repo.revokeDevice(
      session: session,
      targetDeviceId: deviceBSession.device.id,
    );
    await expectLater(
      repoOnDeviceB.authenticateWithPassword(
        businessId: session.business.id,
        username: 'rashed',
        password: 'password123',
      ),
      throwsA(isA<AuthFailedException>()),
    );
  });

  test('Drift schema v1 to v2 migration succeeds without ALTER TABLE UNIQUE errors', () async {
    final v1SeededExecutor = NativeDatabase.memory(
      setup: (sqlite.Database rawDb) {
        rawDb.execute('''
          CREATE TABLE businesses (
            id TEXT NOT NULL PRIMARY KEY,
            name TEXT NOT NULL,
            legal_name TEXT NULL,
            categories_json TEXT NOT NULL,
            currency_code TEXT NOT NULL DEFAULT 'BDT',
            bin_vat_number TEXT NULL,
            owner_user_id TEXT NOT NULL,
            deployment_mode TEXT NOT NULL DEFAULT 'local_only',
            cloud_provider_type TEXT NULL,
            cloud_endpoint_url TEXT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE stores (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            name TEXT NOT NULL,
            code TEXT NOT NULL,
            address TEXT NULL,
            phone TEXT NULL,
            offline_stock_mode TEXT NOT NULL DEFAULT 'strict',
            is_default INTEGER NOT NULL DEFAULT 0,
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, code)
          );
          CREATE TABLE devices (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            store_id TEXT NOT NULL,
            device_name TEXT NOT NULL,
            platform TEXT NOT NULL,
            device_fingerprint_hash TEXT NOT NULL,
            last_seen_at INTEGER NULL,
            is_revoked INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE business_settings (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            store_id TEXT NULL,
            setting_key TEXT NOT NULL,
            value_json TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            updated_by TEXT NULL
          );
          CREATE TABLE license_entitlements (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            tier TEXT NOT NULL,
            max_stores INTEGER NOT NULL,
            max_devices INTEGER NOT NULL,
            issued_at INTEGER NOT NULL,
            expires_at INTEGER NULL,
            grace_until INTEGER NULL,
            signed_payload TEXT NOT NULL,
            signature_ed25519 TEXT NOT NULL,
            verified_at INTEGER NOT NULL
          );
          CREATE TABLE roles (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            code TEXT NOT NULL,
            name TEXT NOT NULL,
            is_system INTEGER NOT NULL DEFAULT 0,
            max_discount_bps INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, code)
          );
          CREATE TABLE role_permissions (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            role_id TEXT NOT NULL,
            permission_key TEXT NOT NULL,
            UNIQUE (role_id, permission_key)
          );
          CREATE TABLE staff_users (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            full_name TEXT NOT NULL,
            username TEXT NOT NULL,
            phone TEXT NULL,
            email TEXT NULL,
            cloud_auth_uid TEXT NULL,
            password_hash TEXT NOT NULL,
            pin_hash TEXT NULL,
            pin_failed_attempts INTEGER NOT NULL DEFAULT 0,
            pin_locked_until INTEGER NULL,
            role_id TEXT NOT NULL,
            can_access_all_stores INTEGER NOT NULL DEFAULT 0,
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER NULL,
            UNIQUE (business_id, username)
          );
          CREATE TABLE staff_store_assignments (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            staff_user_id TEXT NOT NULL,
            store_id TEXT NOT NULL,
            UNIQUE (staff_user_id, store_id)
          );
          CREATE TABLE audit_logs (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            store_id TEXT NULL,
            device_id TEXT NOT NULL,
            actor_user_id TEXT NOT NULL,
            action_code TEXT NOT NULL,
            entity_type TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            before_json TEXT NULL,
            after_json TEXT NULL,
            reason TEXT NULL,
            prev_hash TEXT NOT NULL,
            entry_hash TEXT NOT NULL,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE sync_outbox (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            device_id TEXT NOT NULL,
            local_seq INTEGER NOT NULL,
            operation_type TEXT NOT NULL,
            entity_type TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            idempotency_key TEXT NOT NULL UNIQUE,
            payload_json TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            attempt_count INTEGER NOT NULL DEFAULT 0,
            next_retry_at INTEGER NOT NULL DEFAULT 0,
            last_error TEXT NULL,
            created_at INTEGER NOT NULL,
            acked_at INTEGER NULL,
            UNIQUE (business_id, device_id, local_seq)
          );
          CREATE TABLE sync_checkpoints (
            id TEXT NOT NULL PRIMARY KEY,
            business_id TEXT NOT NULL,
            stream_name TEXT NOT NULL,
            last_pulled_server_seq INTEGER NOT NULL DEFAULT 0,
            last_successful_sync_at INTEGER NULL,
            UNIQUE (business_id, stream_name)
          );
          INSERT INTO businesses (id, name, categories_json, owner_user_id, created_at, updated_at)
            VALUES ('biz-v1', 'Legacy V1 Mart', '["grocery"]', 'user-v1', 1000, 1000);
          PRAGMA user_version = 1;
        ''');
      },
    );

    final migratedDb = AppDatabase(v1SeededExecutor);
    addTearDown(migratedDb.close);

    final migratedRepo = TenancyAuthRepository(
      db: migratedDb,
      vaultService: vaultService,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
    );

    final migratedBusinesses = await migratedRepo.listBusinesses();
    expect(migratedBusinesses.length, 1);
    expect(migratedBusinesses.single.name, 'Legacy V1 Mart');
    expect(migratedBusinesses.single.defaultLocale, 'en');
    expect(migratedBusinesses.single.phone, isNull);

    // Partial unique index works cleanly after v1->v2 upgrade
    await expectLater(
      migratedRepo.createBusinessOnboarding(
        businessName: 'New V2 Business',
        categories: [BusinessCategory.grocery],
        offlineStockMode: OfflineStockMode.strict,
        ownerFullName: 'Owner V2',
        ownerUsername: 'ownerv2',
        ownerPassword: 'password123',
        idempotencyKey: 'migrated-idemp-key',
      ),
      completes,
    );
  });
}
