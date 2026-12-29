import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/audit_hash_chain.dart';
import '../database/app_database.dart';

/// Shared transactional writer for tamper-evident hash-chained [AuditLogs]
/// and durable [SyncOutbox] commands across all local repositories.
class LedgerAuditOutboxWriter {
  LedgerAuditOutboxWriter({
    required this._db,
    AuditHashChainService? auditHashChain,
    Uuid? uuid,
  }) : _auditHashChain = auditHashChain ?? AuditHashChainService(),
       _uuid = uuid ?? const Uuid();

  final AppDatabase _db;
  final AuditHashChainService _auditHashChain;
  final Uuid _uuid;

  String nextId() => _uuid.v7();

  Future<void> appendAuditAndOutboxTx({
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
    String? outboxIdempotencyKey,
    Map<String, Object?>? outboxPayloadMap,
    Map<String, int>? expectedVersionsMap,
    required int nowMs,
  }) async {
    final prevAuditRows =
        await (_db.select(_db.auditLogs)
              ..where(
                (a) =>
                    a.businessId.equals(businessId) &
                    a.deviceId.equals(deviceId),
              )
              ..orderBy([
                (a) => OrderingTerm.desc(a.createdAt),
                (a) => OrderingTerm(
                  expression: const CustomExpression<int>('rowid'),
                  mode: OrderingMode.desc,
                ),
              ])
              ..limit(1))
            .get();
    final prevHash = prevAuditRows.isEmpty
        ? AuditHashChainService.genesisHash
        : prevAuditRows.first.entryHash;

    final auditId = nextId();
    final beforeJson = beforeMap != null ? jsonEncode(beforeMap) : null;
    final afterJson = afterMap != null ? jsonEncode(afterMap) : null;
    final entryHash = await _auditHashChain.computeEntryHash(
      prevHash: prevHash,
      id: auditId,
      businessId: businessId,
      storeId: storeId,
      deviceId: deviceId,
      actorUserId: actorUserId,
      actionCode: actionCode,
      entityType: entityType,
      entityId: entityId,
      beforeJson: beforeJson,
      afterJson: afterJson,
      reason: reason,
      createdAtMs: nowMs,
    );

    await _db
        .into(_db.auditLogs)
        .insert(
          AuditLogsCompanion.insert(
            id: auditId,
            businessId: businessId,
            storeId: Value(storeId),
            deviceId: deviceId,
            actorUserId: actorUserId,
            actionCode: actionCode,
            entityType: entityType,
            entityId: entityId,
            beforeJson: Value(beforeJson),
            afterJson: Value(afterJson),
            reason: Value(reason),
            prevHash: prevHash,
            entryHash: entryHash,
            createdAt: nowMs,
          ),
        );

    if (outboxOpType != null) {
      final latestOutbox =
          await (_db.select(_db.syncOutbox)
                ..where(
                  (o) =>
                      o.businessId.equals(businessId) &
                      o.deviceId.equals(deviceId),
                )
                ..orderBy([(o) => OrderingTerm.desc(o.localSeq)])
                ..limit(1))
              .get();
      final nextSeq = latestOutbox.isEmpty
          ? 1
          : latestOutbox.first.localSeq + 1;

      await _db
          .into(_db.syncOutbox)
          .insert(
            SyncOutboxCompanion.insert(
              id: nextId(),
              businessId: businessId,
              deviceId: deviceId,
              localSeq: nextSeq,
              operationType: outboxOpType,
              entityType: entityType,
              entityId: entityId,
              idempotencyKey: outboxIdempotencyKey ?? nextId(),
              payloadJson: outboxPayloadMap != null
                  ? jsonEncode(outboxPayloadMap)
                  : (afterJson ?? '{}'),
              expectedVersionsJson: Value(
                expectedVersionsMap != null && expectedVersionsMap.isNotEmpty
                    ? jsonEncode(expectedVersionsMap)
                    : null,
              ),
              clientTimestampMs: Value(nowMs),
              createdAt: nowMs,
            ),
          );
    }
  }
}
