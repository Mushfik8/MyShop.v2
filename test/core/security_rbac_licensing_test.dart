import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/licensing_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/tenancy_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/audit_hash_chain.dart';
import 'package:hishabflow/core/security/license_verifier.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';

void main() {
  group('MoneyPaisa & ScaledQty', () {
    test(
      'performs integer paisa and scaled quantity arithmetic accurately',
      () {
        final a = MoneyPaisa.fromBdt(125.55);
        final b = MoneyPaisa.fromBdt(14.45);
        expect((a + b).paisa, 14000);
        expect((a - b).asBdt, 111.10);

        final q1 = ScaledQty.fromDouble(0.25);
        final q2 = ScaledQty.fromDouble(1.125);
        expect((q1 + q2).scaled, 13750);
        expect((q1 + q2).asDouble, 1.375);
      },
    );
  });

  group('RBAC Defaults & Guardrails', () {
    test('Cashier strictly lacks master edit, cost, stock adjust, profit & settings', () {
      const cashier = RolePermissionDefaults.cashierPermissions;
      expect(cashier.contains(HishabPermission.posSaleCreate), isTrue);
      expect(cashier.contains(HishabPermission.customerDueCollect), isTrue);

      expect(cashier.contains(HishabPermission.catalogManage), isFalse);
      expect(cashier.contains(HishabPermission.catalogViewCost), isFalse);
      expect(cashier.contains(HishabPermission.purchaseViewCreate), isFalse);
      expect(cashier.contains(HishabPermission.inventoryAdjust), isFalse);
      expect(cashier.contains(HishabPermission.reportProfitMargin), isFalse);
      expect(cashier.contains(HishabPermission.staffManage), isFalse);
      expect(cashier.contains(HishabPermission.roleManage), isFalse);
      expect(
        cashier.contains(HishabPermission.businessSettingsManage),
        isFalse,
      );
      expect(cashier.contains(HishabPermission.backupCreateRestore), isFalse);
    });

    test('Custom role sanitization strips business.ownership.transfer', () {
      final sanitized = RolePermissionDefaults.sanitizeCustomPermissions(
        <String>[
          HishabPermission.posSaleCreate,
          HishabPermission.businessOwnershipTransfer,
          'nonexistent.permission',
        ],
      );
      expect(sanitized, <String>{HishabPermission.posSaleCreate});
    });
  });

  group('PasswordHasher & PinLockoutPolicy', () {
    test(
      'hashes and verifies salted secrets and handles wrong secrets',
      () async {
        final hasher = PasswordHasher(defaultIterations: 10000);
        final hash = await hasher.hashSecret('DhakaRetail#2026');
        expect(hash.startsWith('pbkdf2_sha256\$10000\$'), isTrue);
        expect(await hasher.verifySecret('DhakaRetail#2026', hash), isTrue);
        expect(await hasher.verifySecret('wrong-password', hash), isFalse);
      },
    );

    test('applies exponential lockout starting at 5 failures', () {
      expect(PinLockoutPolicy.lockoutDurationForFailures(4), Duration.zero);
      expect(
        PinLockoutPolicy.lockoutDurationForFailures(5),
        const Duration(seconds: 30),
      );
      expect(
        PinLockoutPolicy.lockoutDurationForFailures(6),
        const Duration(minutes: 2),
      );
      expect(
        PinLockoutPolicy.lockoutDurationForFailures(7),
        const Duration(minutes: 10),
      );
    });
  });

  group('AuditHashChainService', () {
    test(
      'verifies intact chain and detects tampering at exact index',
      () async {
        final svc = AuditHashChainService();
        const biz = 'biz-1';
        const dev = 'dev-1';
        const actor = 'user-1';

        final h1 = await svc.computeEntryHash(
          prevHash: AuditHashChainService.genesisHash,
          id: 'aud-1',
          businessId: biz,
          deviceId: dev,
          actorUserId: actor,
          actionCode: 'BUSINESS_ONBOARDED',
          entityType: 'business',
          entityId: biz,
          afterJson: '{"ok":true}',
          createdAtMs: 1000,
        );
        final e1 = AuditLogEntity(
          id: 'aud-1',
          businessId: biz,
          deviceId: dev,
          actorUserId: actor,
          actionCode: 'BUSINESS_ONBOARDED',
          entityType: 'business',
          entityId: biz,
          afterJson: '{"ok":true}',
          prevHash: AuditHashChainService.genesisHash,
          entryHash: h1,
          createdAtMs: 1000,
        );

        final h2 = await svc.computeEntryHash(
          prevHash: h1,
          id: 'aud-2',
          businessId: biz,
          deviceId: dev,
          actorUserId: actor,
          actionCode: 'STORE_CREATED',
          entityType: 'store',
          entityId: 'st-1',
          afterJson: '{"code":"DHK-02"}',
          createdAtMs: 2000,
        );
        final e2 = AuditLogEntity(
          id: 'aud-2',
          businessId: biz,
          deviceId: dev,
          actorUserId: actor,
          actionCode: 'STORE_CREATED',
          entityType: 'store',
          entityId: 'st-1',
          afterJson: '{"code":"DHK-02"}',
          prevHash: h1,
          entryHash: h2,
          createdAtMs: 2000,
        );

        final validRes = await svc.verifyDeviceChain([e1, e2]);
        expect(validRes.isValid, isTrue);
        expect(validRes.checkedCount, 2);

        // Tamper with e1 payload directly
        final tamperedE1 = AuditLogEntity(
          id: e1.id,
          businessId: e1.businessId,
          deviceId: e1.deviceId,
          actorUserId: e1.actorUserId,
          actionCode: e1.actionCode,
          entityType: e1.entityType,
          entityId: e1.entityId,
          afterJson: '{"ok":false}',
          prevHash: e1.prevHash,
          entryHash: e1.entryHash,
          createdAtMs: e1.createdAtMs,
        );
        final brokenRes = await svc.verifyDeviceChain([tamperedE1, e2]);
        expect(brokenRes.isValid, isFalse);
        expect(brokenRes.brokenAtIndex, 0);
        expect(brokenRes.brokenEntryId, 'aud-1');
      },
    );
  });

  group('Ed25519 License Verifier & Clock Tampering', () {
    test('verifies valid signature, rejects tampering, and preserves export on expiry', () async {
      final keyPair = await Ed25519().newKeyPair();
      final pubKey = await keyPair.extractPublicKey();
      final verifier = HishabLicenseVerifier(
        vendorPublicKeyBytes: pubKey.bytes,
      );

      const nowMs = 1798500000000;
      const claims = LicenseClaims(
        licenseId: 'lic-001',
        customerName: 'Green Pharmacy Ltd',
        businessId: 'biz-99',
        tier: LicenseTier.multiStore,
        maxStores: 5,
        maxDevices: 10,
        issuedAtMs: nowMs - 100000,
        expiresAtMs: nowMs + 86400000 * 30,
        graceDays: 14,
      );

      final envelope = await HishabLicenseVerifier.signClaims(
        claims: claims,
        privateKeyPair: keyPair,
      );
      final token = envelope.encodeTokenString();
      final parsed = SignedLicenseEnvelope.tryParseTokenString(token)!;

      // Active valid license
      final active = await verifier.verifyEnvelope(
        envelope: parsed,
        expectedBusinessId: 'biz-99',
        nowUtcMs: nowMs,
      );
      expect(active.status, LicenseStatus.active);
      expect(active.isOperationalWriteAllowed, isTrue);
      expect(active.canAddStore(4), isTrue);
      expect(active.canAddStore(5), isFalse);

      // Tampered payload rejected
      final tampered = SignedLicenseEnvelope(
        payloadCanonicalJson: parsed.payloadCanonicalJson.replaceAll(
          '"max_stores":5',
          '"max_stores":99',
        ),
        signatureBase64Url: parsed.signatureBase64Url,
      );
      final invalid = await verifier.verifyEnvelope(
        envelope: tampered,
        expectedBusinessId: 'biz-99',
        nowUtcMs: nowMs,
      );
      expect(invalid.status, LicenseStatus.invalidSignature);

      // Wrong business rejected
      final wrongBiz = await verifier.verifyEnvelope(
        envelope: parsed,
        expectedBusinessId: 'biz-other',
        nowUtcMs: nowMs,
      );
      expect(wrongBiz.status, LicenseStatus.businessMismatch);

      // Grace period & expired still allow reading & exporting data
      final graceEval = await verifier.verifyEnvelope(
        envelope: parsed,
        expectedBusinessId: 'biz-99',
        nowUtcMs: claims.expiresAtMs! + (5 * 86400000),
      );
      expect(graceEval.status, LicenseStatus.gracePeriod);
      expect(graceEval.canReadAndExportData, isTrue);

      final expiredEval = await verifier.verifyEnvelope(
        envelope: parsed,
        expectedBusinessId: 'biz-99',
        nowUtcMs: claims.expiresAtMs! + (20 * 86400000),
      );
      expect(expiredEval.status, LicenseStatus.expiredReadOnly);
      expect(expiredEval.isOperationalWriteAllowed, isFalse);
      expect(expiredEval.canReadAndExportData, isTrue);
    });

    test(
      'LocalSecurityVaultService detects backward clock jump > 24h',
      () async {
        final vault = LocalSecurityVaultService(InMemorySecureVault());
        final keyHex = await vault.getOrCreateDatabaseKeyHex();
        expect(keyHex.length, 64);

        expect(await vault.checkAndRecordClockMs(1700000000000), isFalse);
        // 25 hours earlier -> clock tampered
        expect(
          await vault.checkAndRecordClockMs(1700000000000 - (25 * 3600 * 1000)),
          isTrue,
        );
      },
    );
  });
}
