enum LicenseTier {
  trial('trial', 'Local Trial'),
  singleDevice('single_device', 'Single Device Commercial'),
  multiStore('multi_store', 'Multi-Store Pro'),
  enterprise('enterprise', 'Enterprise Retail');

  const LicenseTier(this.code, this.displayName);
  final String code;
  final String displayName;

  static LicenseTier fromCode(String code) {
    return LicenseTier.values.firstWhere(
      (t) => t.code == code,
      orElse: () => LicenseTier.trial,
    );
  }
}

enum LicenseStatus {
  active,
  gracePeriod,
  expiredReadOnly,
  invalidSignature,
  businessMismatch,
  clockTampered,
}

class LicenseClaims {
  const LicenseClaims({
    required this.licenseId,
    required this.customerName,
    required this.businessId,
    required this.tier,
    required this.maxStores,
    required this.maxDevices,
    required this.issuedAtMs,
    this.expiresAtMs,
    this.graceDays = 14,
  });

  final String licenseId;
  final String customerName;
  final String businessId;
  final LicenseTier tier;
  final int maxStores;
  final int maxDevices;
  final int issuedAtMs;
  final int? expiresAtMs;
  final int graceDays;

  Map<String, Object?> toCanonicalMap() => <String, Object?>{
    'license_id': licenseId,
    'customer_name': customerName,
    'business_id': businessId,
    'tier': tier.code,
    'max_stores': maxStores,
    'max_devices': maxDevices,
    'issued_at_ms': issuedAtMs,
    'expires_at_ms': expiresAtMs,
    'grace_days': graceDays,
  };

  factory LicenseClaims.fromMap(Map<String, dynamic> map) {
    return LicenseClaims(
      licenseId: map['license_id'] as String,
      customerName: map['customer_name'] as String,
      businessId: map['business_id'] as String,
      tier: LicenseTier.fromCode(map['tier'] as String),
      maxStores: (map['max_stores'] as num).toInt(),
      maxDevices: (map['max_devices'] as num).toInt(),
      issuedAtMs: (map['issued_at_ms'] as num).toInt(),
      expiresAtMs: (map['expires_at_ms'] as num?)?.toInt(),
      graceDays: (map['grace_days'] as num?)?.toInt() ?? 14,
    );
  }
}

/// Customer data ownership guarantee: reading, reporting, and exporting backups
/// are NEVER disabled regardless of license expiry.
class LicenseEvaluation {
  const LicenseEvaluation({
    required this.status,
    required this.claims,
    required this.evaluatedAtMs,
    this.message,
  });

  final LicenseStatus status;
  final LicenseClaims claims;
  final int evaluatedAtMs;
  final String? message;

  bool get isOperationalWriteAllowed =>
      status == LicenseStatus.active || status == LicenseStatus.gracePeriod;

  bool get canReadAndExportData => true;

  bool canAddStore(int currentStoreCount) =>
      isOperationalWriteAllowed && currentStoreCount < claims.maxStores;

  bool canAddDevice(int currentDeviceCount) =>
      isOperationalWriteAllowed && currentDeviceCount < claims.maxDevices;
}
