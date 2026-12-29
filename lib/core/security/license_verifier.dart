import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../domain/licensing_models.dart';

/// Signed `.hbflic` payload envelope verified offline with Ed25519.
class SignedLicenseEnvelope {
  const SignedLicenseEnvelope({
    required this.payloadCanonicalJson,
    required this.signatureBase64Url,
  });

  final String payloadCanonicalJson;
  final String signatureBase64Url;

  String encodeTokenString() {
    final payloadB64 = base64UrlEncode(utf8.encode(payloadCanonicalJson));
    return 'HBFLIC1.$payloadB64.$signatureBase64Url';
  }

  static SignedLicenseEnvelope? tryParseTokenString(String token) {
    final trimmed = token.trim();
    final parts = trimmed.split('.');
    if (parts.length != 3 || parts[0] != 'HBFLIC1') {
      return null;
    }
    try {
      final payloadJson = utf8.decode(base64Url.decode(parts[1]));
      return SignedLicenseEnvelope(
        payloadCanonicalJson: payloadJson,
        signatureBase64Url: parts[2],
      );
    } on FormatException {
      return null;
    }
  }
}

/// Verifies offline commercial software licenses using Ed25519.
class HishabLicenseVerifier {
  HishabLicenseVerifier({List<int>? vendorPublicKeyBytes})
    : _publicKeyBytes =
          vendorPublicKeyBytes ?? resolveDefaultVendorPublicKeyBytes();

  /// Compile-time override passed via:
  /// `--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=<base64url-32-bytes>`
  static const String _compileTimePublicKeyB64 = String.fromEnvironment(
    'HISHABFLOW_VENDOR_PUBKEY_B64',
  );

  /// Fallback development verification key bytes (32 bytes) when
  /// `HISHABFLOW_VENDOR_PUBKEY_B64` is not supplied at build time or via DI.
  static const List<int> defaultVendorPublicKeyBytes = <int>[
    0x48,
    0x69,
    0x73,
    0x68,
    0x61,
    0x62,
    0x46,
    0x6c,
    0x6f,
    0x77,
    0x56,
    0x31,
    0x45,
    0x64,
    0x32,
    0x35,
    0x35,
    0x31,
    0x39,
    0x50,
    0x75,
    0x62,
    0x6c,
    0x69,
    0x63,
    0x4b,
    0x65,
    0x79,
    0x32,
    0x30,
    0x32,
    0x36,
  ];

  static bool get hasCompileTimeVendorKey =>
      _compileTimePublicKeyB64.trim().isNotEmpty;

  static List<int> resolveDefaultVendorPublicKeyBytes() {
    final encoded = _compileTimePublicKeyB64.trim();
    if (encoded.isEmpty) {
      return defaultVendorPublicKeyBytes;
    }
    try {
      final decoded = base64Url.decode(base64Url.normalize(encoded));
      if (decoded.length == 32) {
        return decoded;
      }
    } on FormatException {
      // Fall back safely if malformed base64url is passed at build time.
    }
    return defaultVendorPublicKeyBytes;
  }

  final List<int> _publicKeyBytes;
  final Ed25519 _ed25519 = Ed25519();

  static String canonicalPayloadJson(LicenseClaims claims) {
    return jsonEncode(claims.toCanonicalMap());
  }

  /// Signs a payload with a vendor private key (used in unit tests & provisioning tools).
  static Future<SignedLicenseEnvelope> signClaims({
    required LicenseClaims claims,
    required SimpleKeyPair privateKeyPair,
  }) async {
    final ed25519 = Ed25519();
    final canonical = canonicalPayloadJson(claims);
    final signature = await ed25519.sign(
      utf8.encode(canonical),
      keyPair: privateKeyPair,
    );
    return SignedLicenseEnvelope(
      payloadCanonicalJson: canonical,
      signatureBase64Url: base64UrlEncode(signature.bytes),
    );
  }

  Future<LicenseEvaluation> verifyEnvelope({
    required SignedLicenseEnvelope envelope,
    required String expectedBusinessId,
    required int nowUtcMs,
    bool clockTampered = false,
  }) async {
    final LicenseClaims claims;
    try {
      final decoded =
          jsonDecode(envelope.payloadCanonicalJson) as Map<String, dynamic>;
      claims = LicenseClaims.fromMap(decoded);
    } on Object catch (error) {
      return LicenseEvaluation(
        status: LicenseStatus.invalidSignature,
        claims: _invalidFallbackClaims(expectedBusinessId, nowUtcMs),
        evaluatedAtMs: nowUtcMs,
        message: 'Malformed license payload: $error',
      );
    }

    // Re-serialize canonically so field reordering or injection fails signature.
    final canonical = canonicalPayloadJson(claims);
    if (canonical != envelope.payloadCanonicalJson) {
      return LicenseEvaluation(
        status: LicenseStatus.invalidSignature,
        claims: claims,
        evaluatedAtMs: nowUtcMs,
        message: 'Non-canonical license payload rejected',
      );
    }

    final List<int> sigBytes;
    try {
      sigBytes = base64Url.decode(envelope.signatureBase64Url);
    } on FormatException {
      return LicenseEvaluation(
        status: LicenseStatus.invalidSignature,
        claims: claims,
        evaluatedAtMs: nowUtcMs,
        message: 'Malformed license signature encoding',
      );
    }

    final signature = Signature(
      sigBytes,
      publicKey: SimplePublicKey(_publicKeyBytes, type: KeyPairType.ed25519),
    );

    final validSig = await _ed25519.verify(
      utf8.encode(canonical),
      signature: signature,
    );
    if (!validSig) {
      return LicenseEvaluation(
        status: LicenseStatus.invalidSignature,
        claims: claims,
        evaluatedAtMs: nowUtcMs,
        message: 'Ed25519 signature verification failed',
      );
    }

    if (claims.businessId != '*' && claims.businessId != expectedBusinessId) {
      return LicenseEvaluation(
        status: LicenseStatus.businessMismatch,
        claims: claims,
        evaluatedAtMs: nowUtcMs,
        message: 'License is bound to another business ID',
      );
    }

    if (clockTampered) {
      return LicenseEvaluation(
        status: LicenseStatus.clockTampered,
        claims: claims,
        evaluatedAtMs: nowUtcMs,
        message: 'System clock rollback detected. Read & backup export remain active.',
      );
    }

    final expiresAt = claims.expiresAtMs;
    if (expiresAt != null && nowUtcMs > expiresAt) {
      final graceEndMs = expiresAt + (claims.graceDays * 24 * 60 * 60 * 1000);
      if (nowUtcMs <= graceEndMs) {
        return LicenseEvaluation(
          status: LicenseStatus.gracePeriod,
          claims: claims,
          evaluatedAtMs: nowUtcMs,
          message: 'License in offline grace period; please renew soon.',
        );
      }
      return LicenseEvaluation(
        status: LicenseStatus.expiredReadOnly,
        claims: claims,
        evaluatedAtMs: nowUtcMs,
        message: 'License expired beyond grace period. All business data & exports remain accessible.',
      );
    }

    return LicenseEvaluation(
      status: LicenseStatus.active,
      claims: claims,
      evaluatedAtMs: nowUtcMs,
    );
  }

  /// Evaluates a built-in local trial entitlement created during first-run
  /// offline onboarding before commercial key activation.
  LicenseEvaluation evaluateLocalTrial({
    required LicenseClaims trialClaims,
    required int nowUtcMs,
    bool clockTampered = false,
  }) {
    if (clockTampered) {
      return LicenseEvaluation(
        status: LicenseStatus.clockTampered,
        claims: trialClaims,
        evaluatedAtMs: nowUtcMs,
        message: 'System clock rollback detected.',
      );
    }
    final expiresAt = trialClaims.expiresAtMs;
    if (expiresAt != null && nowUtcMs > expiresAt) {
      final graceEndMs =
          expiresAt + (trialClaims.graceDays * 24 * 60 * 60 * 1000);
      if (nowUtcMs <= graceEndMs) {
        return LicenseEvaluation(
          status: LicenseStatus.gracePeriod,
          claims: trialClaims,
          evaluatedAtMs: nowUtcMs,
          message: 'Local trial in grace period.',
        );
      }
      return LicenseEvaluation(
        status: LicenseStatus.expiredReadOnly,
        claims: trialClaims,
        evaluatedAtMs: nowUtcMs,
        message: 'Local trial expired. Data viewing and backup export remain fully accessible.',
      );
    }
    return LicenseEvaluation(
      status: LicenseStatus.active,
      claims: trialClaims,
      evaluatedAtMs: nowUtcMs,
    );
  }

  LicenseClaims _invalidFallbackClaims(String businessId, int nowUtcMs) {
    return LicenseClaims(
      licenseId: 'invalid',
      customerName: 'Unverified',
      businessId: businessId,
      tier: LicenseTier.trial,
      maxStores: 1,
      maxDevices: 1,
      issuedAtMs: nowUtcMs,
      expiresAtMs: nowUtcMs,
    );
  }
}
