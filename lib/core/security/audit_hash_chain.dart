import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../domain/tenancy_models.dart';

class AuditChainVerificationResult {
  const AuditChainVerificationResult({
    required this.isValid,
    required this.checkedCount,
    this.brokenAtIndex,
    this.brokenEntryId,
    this.failureReason,
  });

  final bool isValid;
  final int checkedCount;
  final int? brokenAtIndex;
  final String? brokenEntryId;
  final String? failureReason;
}

/// Computes and verifies SHA-256 tamper-evident hash chains per device across
/// immutable audit_logs rows.
class AuditHashChainService {
  static const String genesisHash =
      '0000000000000000000000000000000000000000000000000000000000000000';

  final Sha256 _sha256 = Sha256();

  Future<String> computeEntryHash({
    required String prevHash,
    required String id,
    required String businessId,
    String? storeId,
    required String deviceId,
    required String actorUserId,
    required String actionCode,
    required String entityType,
    required String entityId,
    String? beforeJson,
    String? afterJson,
    String? reason,
    required int createdAtMs,
  }) async {
    final canonical = jsonEncode(<String, Object?>{
      'prev_hash': prevHash,
      'id': id,
      'business_id': businessId,
      'store_id': storeId,
      'device_id': deviceId,
      'actor_user_id': actorUserId,
      'action_code': actionCode,
      'entity_type': entityType,
      'entity_id': entityId,
      'before_json': beforeJson,
      'after_json': afterJson,
      'reason': reason,
      'created_at_ms': createdAtMs,
    });
    final digest = await _sha256.hash(utf8.encode(canonical));
    return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Validates an ordered list (oldest -> newest) of audit rows for a single
  /// device. Detects row edits, deletions, or chain splicing.
  Future<AuditChainVerificationResult> verifyDeviceChain(
    List<AuditLogEntity> chronologicalEntries,
  ) async {
    var expectedPrev = genesisHash;
    for (var i = 0; i < chronologicalEntries.length; i++) {
      final entry = chronologicalEntries[i];
      if (entry.prevHash != expectedPrev) {
        return AuditChainVerificationResult(
          isValid: false,
          checkedCount: i + 1,
          brokenAtIndex: i,
          brokenEntryId: entry.id,
          failureReason:
              'Previous hash mismatch at index $i (expected $expectedPrev, got ${entry.prevHash})',
        );
      }
      final recomputed = await computeEntryHash(
        prevHash: entry.prevHash,
        id: entry.id,
        businessId: entry.businessId,
        storeId: entry.storeId,
        deviceId: entry.deviceId,
        actorUserId: entry.actorUserId,
        actionCode: entry.actionCode,
        entityType: entry.entityType,
        entityId: entry.entityId,
        beforeJson: entry.beforeJson,
        afterJson: entry.afterJson,
        reason: entry.reason,
        createdAtMs: entry.createdAtMs,
      );
      if (recomputed != entry.entryHash) {
        return AuditChainVerificationResult(
          isValid: false,
          checkedCount: i + 1,
          brokenAtIndex: i,
          brokenEntryId: entry.id,
          failureReason: 'Payload digest mismatch at index $i (${entry.id})',
        );
      }
      expectedPrev = entry.entryHash;
    }

    return AuditChainVerificationResult(
      isValid: true,
      checkedCount: chronologicalEntries.length,
    );
  }
}
