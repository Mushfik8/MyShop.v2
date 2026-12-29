import 'pos_models.dart';
import 'value_objects.dart';

/// Persistent outbox states in local SQLite (`sync_outbox.status`).
enum SyncOutboxStatus {
  pending('pending', 'Pending Upload'),
  inFlight('in_flight', 'Uploading'),
  retryWait('retry_wait', 'Retry Scheduled'),
  acked('acked', 'Confirmed'),
  rejected('rejected', 'Rejected'),
  conflict('conflict', 'Conflict');

  const SyncOutboxStatus(this.code, this.displayName);

  final String code;
  final String displayName;

  bool get isQueuedOrRetrying =>
      this == SyncOutboxStatus.pending ||
      this == SyncOutboxStatus.inFlight ||
      this == SyncOutboxStatus.retryWait;

  static SyncOutboxStatus fromCode(String code) {
    return SyncOutboxStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => SyncOutboxStatus.pending,
    );
  }
}

/// Machine-readable reason why the authoritative server or pre-sync validator
/// rejected or conflicted a local transaction.
enum SyncConflictType {
  insufficientStock('insufficient_stock', 'Insufficient Server Stock'),
  versionMismatch('version_mismatch', 'Concurrent Stock Version Conflict'),
  allocationExhausted(
    'allocation_exhausted',
    'Offline Stock Allocation Exhausted',
  ),
  allocationExpired('allocation_expired', 'Offline Stock Allocation Expired'),
  allocationEpochMismatch(
    'allocation_epoch_mismatch',
    'Superseded Offline Allocation Epoch',
  ),
  deviceRevoked('device_revoked', 'Device Revoked'),
  clockSkewExcessive('clock_skew_excessive', 'Excessive Clock Skew'),
  duplicateOrInvalid('duplicate_or_invalid', 'Validation Rejected');

  const SyncConflictType(this.code, this.displayName);

  final String code;
  final String displayName;

  static SyncConflictType fromCode(String code) {
    return SyncConflictType.values.firstWhere(
      (c) => c.code == code,
      orElse: () => SyncConflictType.duplicateOrInvalid,
    );
  }
}

enum SyncConflictResolutionStatus {
  unresolved('unresolved', 'Action Required'),
  acknowledged('acknowledged', 'Acknowledged'),
  reconciled('reconciled', 'Auto-Reconciled'),
  resolvedManual('resolved_manual', 'Resolved Manually');

  const SyncConflictResolutionStatus(this.code, this.displayName);

  final String code;
  final String displayName;

  static SyncConflictResolutionStatus fromCode(String code) {
    return SyncConflictResolutionStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => SyncConflictResolutionStatus.unresolved,
    );
  }
}

enum SyncConnectionStatus {
  offline('offline', 'Offline'),
  connecting('connecting', 'Checking Connection'),
  online('online', 'Online & Idle'),
  syncing('syncing', 'Syncing...'),
  errorBackoff('error_backoff', 'Sync Backoff / Retrying');

  const SyncConnectionStatus(this.code, this.displayName);

  final String code;
  final String displayName;
}

/// Exponential backoff with bounded cap and deterministic per-attempt jitter.
abstract final class SyncBackoffPolicy {
  static const int defaultBaseDelayMs = 2000;
  static const int defaultMaxDelayMs = 5 * 60 * 1000; // 5 minutes
  static const int maxClockSkewWarningMs = 5 * 60 * 1000; // 5 minutes

  /// Computes delay in milliseconds for 1-based [attemptNumber] (`1, 2, 3...`).
  static int computeDelayMs({
    required int attemptNumber,
    int baseDelayMs = defaultBaseDelayMs,
    int maxDelayMs = defaultMaxDelayMs,
    int deterministicSeed = 0,
  }) {
    final safeAttempt = attemptNumber < 1 ? 1 : attemptNumber;
    final exp = (safeAttempt - 1).clamp(0, 12);
    final raw = baseDelayMs * (1 << exp);
    final capped = raw > maxDelayMs ? maxDelayMs : raw;
    // Bounded deterministic jitter (+0% .. +15% of capped delay, never exceeds maxDelayMs * 1.15)
    final jitterWindow = (capped * 15) ~/ 100;
    final jitter = jitterWindow > 0
        ? (deterministicSeed.abs() % (jitterWindow + 1))
        : 0;
    return capped + jitter;
  }

  /// Computes absolute UTC timestamp for next retry using current corrected clock.
  static int computeNextRetryAtMs({
    required int nowCorrectedMs,
    required int attemptNumber,
    int baseDelayMs = defaultBaseDelayMs,
    int maxDelayMs = defaultMaxDelayMs,
    int deterministicSeed = 0,
  }) {
    return nowCorrectedMs +
        computeDelayMs(
          attemptNumber: attemptNumber,
          baseDelayMs: baseDelayMs,
          maxDelayMs: maxDelayMs,
          deterministicSeed: deterministicSeed,
        );
  }
}

/// Utilities for estimating server-corrected timestamps despite skewed device clocks.
abstract final class SyncClockHelper {
  static int computeClockOffsetMs({
    required int serverTimeMs,
    required int deviceLocalTimeMs,
  }) {
    return serverTimeMs - deviceLocalTimeMs;
  }

  static int applyClockOffset({
    required int deviceLocalTimeMs,
    required int estimatedClockOffsetMs,
  }) {
    return deviceLocalTimeMs + estimatedClockOffsetMs;
  }

  static bool isSkewExcessive(int estimatedClockOffsetMs) {
    return estimatedClockOffsetMs.abs() >
        SyncBackoffPolicy.maxClockSkewWarningMs;
  }
}

class SyncOutboxItemEntity {
  const SyncOutboxItemEntity({
    required this.id,
    required this.businessId,
    required this.deviceId,
    required this.localSeq,
    required this.operationType,
    required this.entityType,
    required this.entityId,
    required this.idempotencyKey,
    required this.payload,
    this.expectedVersions = const <String, int>{},
    required this.status,
    required this.attemptCount,
    required this.nextRetryAtMs,
    this.lastError,
    this.leaseToken,
    this.clientTimestampMs,
    required this.createdAtMs,
    this.ackedAtMs,
  });

  final String id;
  final String businessId;
  final String deviceId;
  final int localSeq;
  final String operationType;
  final String entityType;
  final String entityId;
  final String idempotencyKey;
  final Map<String, Object?> payload;
  final Map<String, int> expectedVersions;
  final SyncOutboxStatus status;
  final int attemptCount;
  final int nextRetryAtMs;
  final String? lastError;
  final String? leaseToken;
  final int? clientTimestampMs;
  final int createdAtMs;
  final int? ackedAtMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'businessId': businessId,
    'deviceId': deviceId,
    'localSeq': localSeq,
    'operationType': operationType,
    'entityType': entityType,
    'entityId': entityId,
    'idempotencyKey': idempotencyKey,
    'payload': payload,
    'expectedVersions': expectedVersions,
    'status': status.code,
    'attemptCount': attemptCount,
    'nextRetryAtMs': nextRetryAtMs,
    'lastError': lastError,
    'leaseToken': leaseToken,
    'clientTimestampMs': clientTimestampMs,
    'createdAtMs': createdAtMs,
    'ackedAtMs': ackedAtMs,
  };

  factory SyncOutboxItemEntity.fromJson(Map<String, dynamic> json) {
    final rawPayload =
        (json['payload'] as Map?)?.cast<String, Object?>() ??
        const <String, Object?>{};
    final rawVersions =
        (json['expectedVersions'] as Map?) ?? const <String, dynamic>{};
    return SyncOutboxItemEntity(
      id: json['id'] as String,
      businessId: json['businessId'] as String,
      deviceId: json['deviceId'] as String,
      localSeq: (json['localSeq'] as num).toInt(),
      operationType: json['operationType'] as String,
      entityType: json['entityType'] as String,
      entityId: json['entityId'] as String,
      idempotencyKey: json['idempotencyKey'] as String,
      payload: rawPayload,
      expectedVersions: rawVersions.map(
        (k, v) => MapEntry(k.toString(), (v as num).toInt()),
      ),
      status: SyncOutboxStatus.fromCode(json['status'] as String? ?? 'pending'),
      attemptCount: (json['attemptCount'] as num?)?.toInt() ?? 0,
      nextRetryAtMs: (json['nextRetryAtMs'] as num?)?.toInt() ?? 0,
      lastError: json['lastError'] as String?,
      leaseToken: json['leaseToken'] as String?,
      clientTimestampMs: (json['clientTimestampMs'] as num?)?.toInt(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      ackedAtMs: (json['ackedAtMs'] as num?)?.toInt(),
    );
  }
}

class ServerStockSnapshot {
  const ServerStockSnapshot({
    required this.storeId,
    required this.variantId,
    this.batchId,
    required this.batchKey,
    required this.onHandQtyScaled,
    required this.allocatedOfflineQtyScaled,
    required this.avgCostPaisa,
    required this.version,
    required this.updatedAtMs,
  });

  final String storeId;
  final String variantId;
  final String? batchId;
  final String batchKey;
  final int onHandQtyScaled;
  final int allocatedOfflineQtyScaled;
  final int avgCostPaisa;
  final int version;
  final int updatedAtMs;

  int get onlineAvailableScaled => onHandQtyScaled - allocatedOfflineQtyScaled;

  Map<String, Object?> toJson() => <String, Object?>{
    'storeId': storeId,
    'variantId': variantId,
    'batchId': batchId,
    'batchKey': batchKey,
    'onHandQtyScaled': onHandQtyScaled,
    'allocatedOfflineQtyScaled': allocatedOfflineQtyScaled,
    'avgCostPaisa': avgCostPaisa,
    'version': version,
    'updatedAtMs': updatedAtMs,
  };

  factory ServerStockSnapshot.fromJson(Map<String, dynamic> json) {
    return ServerStockSnapshot(
      storeId: json['storeId'] as String,
      variantId: json['variantId'] as String,
      batchId: json['batchId'] as String?,
      batchKey: json['batchKey'] as String? ?? '',
      onHandQtyScaled: (json['onHandQtyScaled'] as num).toInt(),
      allocatedOfflineQtyScaled:
          (json['allocatedOfflineQtyScaled'] as num?)?.toInt() ?? 0,
      avgCostPaisa: (json['avgCostPaisa'] as num?)?.toInt() ?? 0,
      version: (json['version'] as num?)?.toInt() ?? 1,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SyncPushBatchRequest {
  const SyncPushBatchRequest({
    required this.businessId,
    required this.deviceId,
    required this.clientLocalTimeMs,
    required this.items,
  });

  final String businessId;
  final String deviceId;
  final int clientLocalTimeMs;
  final List<SyncOutboxItemEntity> items;

  Map<String, Object?> toJson() => <String, Object?>{
    'businessId': businessId,
    'deviceId': deviceId,
    'clientLocalTimeMs': clientLocalTimeMs,
    'items': [for (final i in items) i.toJson()],
  };

  factory SyncPushBatchRequest.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List?) ?? const [];
    return SyncPushBatchRequest(
      businessId: json['businessId'] as String,
      deviceId: json['deviceId'] as String,
      clientLocalTimeMs: (json['clientLocalTimeMs'] as num).toInt(),
      items: [
        for (final r in rawItems)
          SyncOutboxItemEntity.fromJson((r as Map).cast<String, dynamic>()),
      ],
    );
  }
}

class SyncPushAck {
  const SyncPushAck({
    required this.outboxId,
    required this.idempotencyKey,
    required this.accepted,
    required this.status,
    required this.serverSeq,
    required this.serverTimeMs,
    this.conflictType,
    this.rejectionReason,
    this.authoritativeSnapshots = const <ServerStockSnapshot>[],
    this.wasIdempotentReplay = false,
  });

  final String outboxId;
  final String idempotencyKey;
  final bool accepted;
  final SyncOutboxStatus status;
  final int serverSeq;
  final int serverTimeMs;
  final SyncConflictType? conflictType;
  final String? rejectionReason;
  final List<ServerStockSnapshot> authoritativeSnapshots;
  final bool wasIdempotentReplay;

  Map<String, Object?> toJson() => <String, Object?>{
    'outboxId': outboxId,
    'idempotencyKey': idempotencyKey,
    'accepted': accepted,
    'status': status.code,
    'serverSeq': serverSeq,
    'serverTimeMs': serverTimeMs,
    'conflictType': conflictType?.code,
    'rejectionReason': rejectionReason,
    'authoritativeSnapshots': [
      for (final s in authoritativeSnapshots) s.toJson(),
    ],
    'wasIdempotentReplay': wasIdempotentReplay,
  };

  factory SyncPushAck.fromJson(Map<String, dynamic> json) {
    final snaps = (json['authoritativeSnapshots'] as List?) ?? const [];
    final conflictCode = json['conflictType'] as String?;
    return SyncPushAck(
      outboxId: json['outboxId'] as String,
      idempotencyKey: json['idempotencyKey'] as String,
      accepted: json['accepted'] as bool? ?? false,
      status: SyncOutboxStatus.fromCode(json['status'] as String? ?? 'acked'),
      serverSeq: (json['serverSeq'] as num?)?.toInt() ?? 0,
      serverTimeMs: (json['serverTimeMs'] as num?)?.toInt() ?? 0,
      conflictType: conflictCode != null
          ? SyncConflictType.fromCode(conflictCode)
          : null,
      rejectionReason: json['rejectionReason'] as String?,
      authoritativeSnapshots: [
        for (final s in snaps)
          ServerStockSnapshot.fromJson((s as Map).cast<String, dynamic>()),
      ],
      wasIdempotentReplay: json['wasIdempotentReplay'] as bool? ?? false,
    );
  }
}

class SyncPushBatchResponse {
  const SyncPushBatchResponse({
    required this.serverTimeMs,
    required this.latestServerSeq,
    required this.acks,
  });

  final int serverTimeMs;
  final int latestServerSeq;
  final List<SyncPushAck> acks;

  Map<String, Object?> toJson() => <String, Object?>{
    'serverTimeMs': serverTimeMs,
    'latestServerSeq': latestServerSeq,
    'acks': [for (final a in acks) a.toJson()],
  };

  factory SyncPushBatchResponse.fromJson(Map<String, dynamic> json) {
    final rawAcks = (json['acks'] as List?) ?? const [];
    return SyncPushBatchResponse(
      serverTimeMs: (json['serverTimeMs'] as num).toInt(),
      latestServerSeq: (json['latestServerSeq'] as num).toInt(),
      acks: [
        for (final a in rawAcks)
          SyncPushAck.fromJson((a as Map).cast<String, dynamic>()),
      ],
    );
  }
}

class SyncServerEventEntity {
  const SyncServerEventEntity({
    required this.id,
    required this.businessId,
    required this.serverSeq,
    this.storeId,
    required this.sourceDeviceId,
    required this.operationType,
    required this.entityType,
    required this.entityId,
    required this.idempotencyKey,
    required this.payloadJson,
    required this.serverCreatedAtMs,
  });

  final String id;
  final String businessId;
  final int serverSeq;
  final String? storeId;
  final String sourceDeviceId;
  final String operationType;
  final String entityType;
  final String entityId;
  final String idempotencyKey;
  final String payloadJson;
  final int serverCreatedAtMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'businessId': businessId,
    'serverSeq': serverSeq,
    'storeId': storeId,
    'sourceDeviceId': sourceDeviceId,
    'operationType': operationType,
    'entityType': entityType,
    'entityId': entityId,
    'idempotencyKey': idempotencyKey,
    'payloadJson': payloadJson,
    'serverCreatedAtMs': serverCreatedAtMs,
  };

  factory SyncServerEventEntity.fromJson(Map<String, dynamic> json) {
    return SyncServerEventEntity(
      id: json['id'] as String,
      businessId: json['businessId'] as String,
      serverSeq: (json['serverSeq'] as num).toInt(),
      storeId: json['storeId'] as String?,
      sourceDeviceId: json['sourceDeviceId'] as String,
      operationType: json['operationType'] as String,
      entityType: json['entityType'] as String,
      entityId: json['entityId'] as String,
      idempotencyKey: json['idempotencyKey'] as String,
      payloadJson: json['payloadJson'] as String,
      serverCreatedAtMs: (json['serverCreatedAtMs'] as num).toInt(),
    );
  }
}

class SyncPullResponse {
  const SyncPullResponse({
    required this.latestServerSeq,
    required this.serverTimeMs,
    required this.events,
    required this.authoritativeStock,
    this.activeAllocations = const <OfflineStockAllocationEntity>[],
  });

  final int latestServerSeq;
  final int serverTimeMs;
  final List<SyncServerEventEntity> events;
  final List<ServerStockSnapshot> authoritativeStock;
  final List<OfflineStockAllocationEntity> activeAllocations;

  Map<String, Object?> toJson() => <String, Object?>{
    'latestServerSeq': latestServerSeq,
    'serverTimeMs': serverTimeMs,
    'events': [for (final e in events) e.toJson()],
    'authoritativeStock': [for (final s in authoritativeStock) s.toJson()],
    'activeAllocations': [
      for (final a in activeAllocations)
        <String, Object?>{
          'id': a.id,
          'businessId': a.businessId,
          'storeId': a.storeId,
          'deviceId': a.deviceId,
          'variantId': a.variantId,
          'batchId': a.batchId,
          'allocationEpochId': a.allocationEpochId,
          'allocatedQtyScaled': a.allocatedQtyScaled,
          'consumedQtyScaled': a.consumedQtyScaled,
          'status': a.status,
          'grantedByUserId': a.grantedByUserId,
          'expiresAtMs': a.expiresAtMs,
          'createdAtMs': a.createdAtMs,
          'updatedAtMs': a.updatedAtMs,
        },
    ],
  };

  factory SyncPullResponse.fromJson(Map<String, dynamic> json) {
    final rawEvents = (json['events'] as List?) ?? const [];
    final rawStock = (json['authoritativeStock'] as List?) ?? const [];
    final rawAllocs = (json['activeAllocations'] as List?) ?? const [];
    return SyncPullResponse(
      latestServerSeq: (json['latestServerSeq'] as num).toInt(),
      serverTimeMs: (json['serverTimeMs'] as num).toInt(),
      events: [
        for (final e in rawEvents)
          SyncServerEventEntity.fromJson((e as Map).cast<String, dynamic>()),
      ],
      authoritativeStock: [
        for (final s in rawStock)
          ServerStockSnapshot.fromJson((s as Map).cast<String, dynamic>()),
      ],
      activeAllocations: [
        for (final rawA in rawAllocs)
          () {
            final m = (rawA as Map).cast<String, dynamic>();
            return OfflineStockAllocationEntity(
              id: m['id'] as String,
              businessId: m['businessId'] as String,
              storeId: m['storeId'] as String,
              deviceId: m['deviceId'] as String,
              variantId: m['variantId'] as String,
              batchId: m['batchId'] as String?,
              allocationEpochId: m['allocationEpochId'] as String,
              allocatedQtyScaled: (m['allocatedQtyScaled'] as num).toInt(),
              consumedQtyScaled: (m['consumedQtyScaled'] as num?)?.toInt() ?? 0,
              status: m['status'] as String? ?? 'active',
              grantedByUserId: m['grantedByUserId'] as String,
              expiresAtMs: (m['expiresAtMs'] as num?)?.toInt(),
              createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
              updatedAtMs: (m['updatedAtMs'] as num?)?.toInt() ?? 0,
            );
          }(),
      ],
    );
  }
}

class SyncConflictRecordEntity {
  const SyncConflictRecordEntity({
    required this.id,
    required this.businessId,
    this.storeId,
    required this.deviceId,
    this.outboxId,
    required this.operationType,
    required this.entityType,
    required this.entityId,
    this.idempotencyKey,
    required this.conflictType,
    required this.reason,
    required this.originalPayloadJson,
    this.serverSnapshotJson,
    required this.resolutionStatus,
    this.resolvedByUserId,
    this.resolutionNote,
    this.resolvedAtMs,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String? storeId;
  final String deviceId;
  final String? outboxId;
  final String operationType;
  final String entityType;
  final String entityId;
  final String? idempotencyKey;
  final SyncConflictType conflictType;
  final String reason;
  final String originalPayloadJson;
  final String? serverSnapshotJson;
  final SyncConflictResolutionStatus resolutionStatus;
  final String? resolvedByUserId;
  final String? resolutionNote;
  final int? resolvedAtMs;
  final int createdAtMs;
}

class DeviceSyncOverview {
  const DeviceSyncOverview({
    required this.connectionStatus,
    required this.isOnline,
    required this.deploymentMode,
    required this.pendingCount,
    required this.inFlightCount,
    required this.retryWaitCount,
    required this.rejectedOrConflictCount,
    required this.unresolvedConflictCount,
    this.lastSuccessfulSyncAtMs,
    this.lastAttemptedSyncAtMs,
    required this.lastSyncedServerSeq,
    required this.estimatedClockOffsetMs,
    required this.isClockSkewed,
    this.lastError,
  });

  final SyncConnectionStatus connectionStatus;
  final bool isOnline;
  final DeploymentMode deploymentMode;
  final int pendingCount;
  final int inFlightCount;
  final int retryWaitCount;
  final int rejectedOrConflictCount;
  final int unresolvedConflictCount;
  final int? lastSuccessfulSyncAtMs;
  final int? lastAttemptedSyncAtMs;
  final int lastSyncedServerSeq;
  final int estimatedClockOffsetMs;
  final bool isClockSkewed;
  final String? lastError;

  int get totalUnsyncedQueueCount =>
      pendingCount + inFlightCount + retryWaitCount;
}

class SyncRunResult {
  const SyncRunResult({
    required this.pushedCount,
    required this.confirmedCount,
    required this.rejectedCount,
    required this.reconciledStockCount,
    required this.pulledEventCount,
    required this.recoveredInFlightCount,
    this.serverTimeMs,
    required this.estimatedClockOffsetMs,
    this.hadTransientFailure = false,
    this.errorMessage,
  });

  final int pushedCount;
  final int confirmedCount;
  final int rejectedCount;
  final int reconciledStockCount;
  final int pulledEventCount;
  final int recoveredInFlightCount;
  final int? serverTimeMs;
  final int estimatedClockOffsetMs;
  final bool hadTransientFailure;
  final String? errorMessage;
}

class StockBalanceInvariantMismatch {
  const StockBalanceInvariantMismatch({
    required this.storeId,
    required this.variantId,
    this.batchId,
    required this.balanceOnHandScaled,
    required this.movementsSumScaled,
  });

  final String storeId;
  final String variantId;
  final String? batchId;
  final int balanceOnHandScaled;
  final int movementsSumScaled;
}

class SyncIntegrityReport {
  const SyncIntegrityReport({
    required this.auditChainValid,
    required this.auditChainCheckedCount,
    this.auditChainFailureReason,
    required this.stockLedgerValid,
    required this.checkedBalanceCount,
    this.stockMismatches = const <StockBalanceInvariantMismatch>[],
    required this.outboxMonotonicValid,
    required this.outboxTotalCount,
    required this.pendingCount,
    required this.rejectedCount,
    required this.unresolvedConflictsCount,
    required this.checkedAtMs,
  });

  final bool auditChainValid;
  final int auditChainCheckedCount;
  final String? auditChainFailureReason;
  final bool stockLedgerValid;
  final int checkedBalanceCount;
  final List<StockBalanceInvariantMismatch> stockMismatches;
  final bool outboxMonotonicValid;
  final int outboxTotalCount;
  final int pendingCount;
  final int rejectedCount;
  final int unresolvedConflictsCount;
  final int checkedAtMs;

  bool get isFullyHealthy =>
      auditChainValid && stockLedgerValid && outboxMonotonicValid;
}

/// Transport error thrown by HTTP, socket, timeout, or disconnected sync client.
class SyncTransportException implements Exception {
  const SyncTransportException(
    this.message, {
    this.isRetryable = true,
    this.isTimeout = false,
    this.statusCode,
  });

  final String message;
  final bool isRetryable;
  final bool isTimeout;
  final int? statusCode;

  @override
  String toString() => 'SyncTransportException: $message';
}
