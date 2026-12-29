import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/domain/catalog_inventory_models.dart';
import '../../core/domain/pos_models.dart';
import '../../core/domain/sync_models.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/domain/value_objects.dart';
import '../local/database/app_database.dart';

class _ServerRejectException implements Exception {
  const _ServerRejectException({
    required this.conflictType,
    required this.reason,
    this.snapshots = const <ServerStockSnapshot>[],
  });

  final SyncConflictType conflictType;
  final String reason;
  final List<ServerStockSnapshot> snapshots;
}

/// Durable, SQLite-backed Authoritative Cloud Sync Server.
///
/// Enforces:
/// - Strict serialization & SQLite transaction atomicity
/// - Per-business idempotency ledger ([ServerIdempotencyLog])
/// - Monotonic server sequence event log ([ServerEventLog])
/// - Optimistic concurrency (`expected_base_version`) rejecting stale adjustments
///   without Last-Write-Wins overwrites
/// - Atomic conditional stock validation & offline allocation epoch accounting
/// - Server-authoritative timestamps ignoring skewed client wall clocks
class CloudSyncAuthorityServer {
  CloudSyncAuthorityServer({
    required AppDatabase serverDb,
    int Function()? clockUtcMs,
    Uuid? uuid,
  }) : _db = serverDb,
       _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch),
       _uuid = uuid ?? const Uuid();

  final AppDatabase _db;
  int Function() _clockUtcMs;
  final Uuid _uuid;

  Future<void> _writeTail = Future<void>.value();

  AppDatabase get serverDb => _db;
  int get currentServerTimeMs => _clockUtcMs();

  /// Allows integration tests to adjust or simulate server clock jumps.
  set clockUtcMs(int Function() fn) => _clockUtcMs = fn;

  Future<T> _runSerialized<T>(Future<T> Function() action) async {
    final prev = _writeTail;
    final gate = Completer<void>();
    _writeTail = gate.future;
    await prev;
    try {
      return await action();
    } finally {
      gate.complete();
    }
  }

  Future<int> getLatestServerSeq(String businessId) async {
    final row =
        await (_db.select(_db.serverEventLog)
              ..where((e) => e.businessId.equals(businessId))
              ..orderBy([(e) => OrderingTerm.desc(e.serverSeq)])
              ..limit(1))
            .getSingleOrNull();
    return row?.serverSeq ?? 0;
  }

  Future<int> _nextServerSeqTx(String businessId) async {
    final row =
        await (_db.select(_db.serverEventLog)
              ..where((e) => e.businessId.equals(businessId))
              ..orderBy([(e) => OrderingTerm.desc(e.serverSeq)])
              ..limit(1))
            .getSingleOrNull();
    return (row?.serverSeq ?? 0) + 1;
  }

  /// Registers or updates a terminal device on the authoritative server DB,
  /// enforcing license device quotas and rejecting revoked terminals.
  Future<DeviceEntity> registerOrHeartbeatDevice({
    required String businessId,
    required String deviceId,
    required String storeId,
    required String deviceName,
    required DevicePlatform platform,
    String? fingerprintHash,
  }) async {
    final cleanId = deviceId.trim();
    final cleanName = deviceName.trim();
    if (cleanId.isEmpty || cleanName.isEmpty) {
      throw const SyncTransportException(
        'Device ID and device name are required',
        isRetryable: false,
        statusCode: 400,
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      await _db.transaction(() async {
        final existing =
            await (_db.select(_db.devices)..where(
                  (d) => d.id.equals(cleanId) & d.businessId.equals(businessId),
                ))
                .getSingleOrNull();

        if (existing != null) {
          if (existing.isRevoked) {
            throw const SyncTransportException(
              'Device has been revoked on server',
              isRetryable: false,
              statusCode: 403,
            );
          }
          await (_db.update(
            _db.devices,
          )..where((d) => d.id.equals(cleanId))).write(
            DevicesCompanion(
              deviceName: Value(cleanName),
              storeId: Value(storeId),
              platform: Value(platform.code),
              lastSeenAt: Value(nowMs),
              updatedAt: Value(nowMs),
            ),
          );
          return;
        }

        final license =
            await (_db.select(_db.licenseEntitlements)
                  ..where((l) => l.businessId.equals(businessId))
                  ..orderBy([(l) => OrderingTerm.desc(l.verifiedAt)])
                  ..limit(1))
                .getSingleOrNull();
        final activeDevices =
            await (_db.select(_db.devices)..where(
                  (d) =>
                      d.businessId.equals(businessId) &
                      d.isRevoked.equals(false),
                ))
                .get();
        if (license != null && activeDevices.length >= license.maxDevices) {
          throw SyncTransportException(
            'Server license permits at most ${license.maxDevices} active device(s)',
            isRetryable: false,
            statusCode: 403,
          );
        }

        await _db
            .into(_db.devices)
            .insert(
              DevicesCompanion.insert(
                id: cleanId,
                businessId: businessId,
                storeId: storeId,
                deviceName: cleanName,
                platform: platform.code,
                deviceFingerprintHash:
                    fingerprintHash?.trim().isNotEmpty == true
                    ? fingerprintHash!.trim()
                    : cleanId,
                lastSeenAt: Value(nowMs),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
      });

      final row = await (_db.select(
        _db.devices,
      )..where((d) => d.id.equals(cleanId))).getSingle();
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
    });
  }

  /// Atomically reserves a per-device offline quota epoch against server balance.
  Future<
    ({
      OfflineStockAllocationEntity allocation,
      int serverTimeMs,
      int latestServerSeq,
    })
  >
  requestOfflineAllocation({
    required String businessId,
    required String storeId,
    required String deviceId,
    required String variantId,
    String? batchId,
    required int requestedQtyScaled,
    required String grantedByUserId,
    int? expiresAtMs,
  }) async {
    if (requestedQtyScaled <= 0) {
      throw const SyncTransportException(
        'Allocation quantity must be greater than zero',
        isRetryable: false,
        statusCode: 400,
      );
    }

    final nowMs = _clockUtcMs();
    return _runSerialized(() async {
      late String allocId;
      late int seq;
      await _db.transaction(() async {
        final dev =
            await (_db.select(_db.devices)..where(
                  (d) =>
                      d.id.equals(deviceId) & d.businessId.equals(businessId),
                ))
                .getSingleOrNull();
        if (dev == null || dev.isRevoked) {
          throw const SyncTransportException(
            'Registered active device required before allocating offline stock',
            isRetryable: false,
            statusCode: 403,
          );
        }

        final batchKey = batchId ?? '';
        final bal =
            await (_db.select(_db.inventoryBalances)..where(
                  (b) =>
                      b.businessId.equals(businessId) &
                      b.storeId.equals(storeId) &
                      b.variantId.equals(variantId) &
                      b.batchKey.equals(batchKey),
                ))
                .getSingleOrNull();
        if (bal == null) {
          throw const SyncTransportException(
            'Inventory balance does not exist on server for allocation',
            isRetryable: false,
            statusCode: 409,
          );
        }

        // Reclaim prior active allocations held by THIS device for this store+variant+batch
        final priorAllocs =
            await (_db.select(_db.offlineStockAllocations)..where(
                  (a) =>
                      a.businessId.equals(businessId) &
                      a.storeId.equals(storeId) &
                      a.deviceId.equals(deviceId) &
                      a.variantId.equals(variantId) &
                      a.batchKey.equals(batchKey) &
                      a.status.equals('active'),
                ))
                .get();
        var releasedQty = 0;
        for (final prior in priorAllocs) {
          releasedQty += (prior.allocatedQtyScaled - prior.consumedQtyScaled);
          await (_db.update(
            _db.offlineStockAllocations,
          )..where((a) => a.id.equals(prior.id))).write(
            OfflineStockAllocationsCompanion(
              status: const Value('reclaimed'),
              updatedAt: Value(nowMs),
            ),
          );
        }

        final otherDevicesAllocated =
            (bal.allocatedOfflineQtyScaled - releasedQty).clamp(
              0,
              bal.onHandQtyScaled,
            );
        final availableToAllocate = bal.onHandQtyScaled - otherDevicesAllocated;
        if (availableToAllocate < requestedQtyScaled) {
          throw SyncTransportException(
            'Server stock exhausted for allocation: available '
            '${UnitConversionCalculator.formatScaledQty(availableToAllocate)}, '
            'requested ${UnitConversionCalculator.formatScaledQty(requestedQtyScaled)}',
            isRetryable: false,
            statusCode: 409,
          );
        }

        final nextTotalAllocated = otherDevicesAllocated + requestedQtyScaled;
        await (_db.update(
          _db.inventoryBalances,
        )..where((b) => b.id.equals(bal.id))).write(
          InventoryBalancesCompanion(
            allocatedOfflineQtyScaled: Value(nextTotalAllocated),
            version: Value(bal.version + 1),
            updatedAt: Value(nowMs),
          ),
        );

        allocId = _uuid.v7();
        final epochId = _uuid.v7();
        await _db
            .into(_db.offlineStockAllocations)
            .insert(
              OfflineStockAllocationsCompanion.insert(
                id: allocId,
                businessId: businessId,
                storeId: storeId,
                deviceId: deviceId,
                variantId: variantId,
                batchId: Value(batchId),
                batchKey: Value(batchKey),
                allocationEpochId: epochId,
                allocatedQtyScaled: requestedQtyScaled,
                consumedQtyScaled: const Value(0),
                status: const Value('active'),
                grantedByUserId: grantedByUserId,
                expiresAt: Value(expiresAtMs),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );

        seq = await _nextServerSeqTx(businessId);
        await _db
            .into(_db.serverEventLog)
            .insert(
              ServerEventLogCompanion.insert(
                id: _uuid.v7(),
                businessId: businessId,
                serverSeq: seq,
                storeId: Value(storeId),
                sourceDeviceId: deviceId,
                operationType: 'ALLOCATE_STOCK',
                entityType: 'offline_stock_allocation',
                entityId: allocId,
                idempotencyKey: 'alloc:$epochId',
                payloadJson: jsonEncode(<String, Object?>{
                  'id': allocId,
                  'store_id': storeId,
                  'target_device_id': deviceId,
                  'variant_id': variantId,
                  'batch_id': batchId,
                  'allocation_epoch_id': epochId,
                  'allocated_qty_scaled': requestedQtyScaled,
                  'expires_at_ms': expiresAtMs,
                }),
                serverCreatedAt: nowMs,
              ),
            );
      });

      final row = await (_db.select(
        _db.offlineStockAllocations,
      )..where((a) => a.id.equals(allocId))).getSingle();
      return (
        allocation: OfflineStockAllocationEntity(
          id: row.id,
          businessId: row.businessId,
          storeId: row.storeId,
          deviceId: row.deviceId,
          variantId: row.variantId,
          batchId: row.batchId,
          allocationEpochId: row.allocationEpochId,
          allocatedQtyScaled: row.allocatedQtyScaled,
          consumedQtyScaled: row.consumedQtyScaled,
          status: row.status,
          grantedByUserId: row.grantedByUserId,
          expiresAtMs: row.expiresAt,
          createdAtMs: row.createdAt,
          updatedAtMs: row.updatedAt,
        ),
        serverTimeMs: nowMs,
        latestServerSeq: seq,
      );
    });
  }

  /// Processes a client outbox batch idempotently & atomically per item.
  Future<SyncPushBatchResponse> processPushBatch(
    SyncPushBatchRequest request,
  ) async {
    return _runSerialized(() async {
      final serverNow = _clockUtcMs();
      final ordered = List<SyncOutboxItemEntity>.from(request.items)
        ..sort((a, b) => a.localSeq.compareTo(b.localSeq));

      final devRow =
          await (_db.select(_db.devices)..where(
                (d) =>
                    d.id.equals(request.deviceId) &
                    d.businessId.equals(request.businessId),
              ))
              .getSingleOrNull();
      if (devRow != null) {
        await (_db.update(_db.devices)..where((d) => d.id.equals(devRow.id)))
            .write(DevicesCompanion(lastSeenAt: Value(serverNow)));
      }

      final acks = <SyncPushAck>[];
      for (final item in ordered) {
        final ack = await _processSinglePushItem(
          businessId: request.businessId,
          deviceId: request.deviceId,
          deviceRow: devRow,
          item: item,
          serverNow: serverNow,
        );
        acks.add(ack);
      }

      final latestSeq = await getLatestServerSeq(request.businessId);
      return SyncPushBatchResponse(
        serverTimeMs: serverNow,
        latestServerSeq: latestSeq,
        acks: acks,
      );
    });
  }

  Future<SyncPushAck> _processSinglePushItem({
    required String businessId,
    required String deviceId,
    required Device? deviceRow,
    required SyncOutboxItemEntity item,
    required int serverNow,
  }) async {
    // 1. Idempotency check FIRST: exact key returns cached ACK with zero side effects!
    final existingIdemp =
        await (_db.select(_db.serverIdempotencyLog)..where(
              (l) =>
                  l.businessId.equals(businessId) &
                  l.idempotencyKey.equals(item.idempotencyKey),
            ))
            .getSingleOrNull();
    if (existingIdemp != null) {
      final cached = SyncPushAck.fromJson(
        (jsonDecode(existingIdemp.responseJson) as Map).cast<String, dynamic>(),
      );
      return SyncPushAck(
        outboxId: item.id,
        idempotencyKey: cached.idempotencyKey,
        accepted: cached.accepted,
        status: cached.status,
        serverSeq: cached.serverSeq,
        serverTimeMs: cached.serverTimeMs,
        conflictType: cached.conflictType,
        rejectionReason: cached.rejectionReason,
        authoritativeSnapshots: cached.authoritativeSnapshots,
        wasIdempotentReplay: true,
      );
    }

    // 2. Reject revoked or unregistered terminal devices
    if (deviceRow != null && deviceRow.isRevoked) {
      return _persistRejectedIdempotentAck(
        businessId: businessId,
        deviceId: deviceId,
        item: item,
        conflictType: SyncConflictType.deviceRevoked,
        reason: 'Terminal device "$deviceId" has been revoked',
        snapshots: const <ServerStockSnapshot>[],
        serverNow: serverNow,
      );
    }

    // 3. Apply atomically against authoritative server DB
    try {
      late SyncPushAck ack;
      await _db.transaction(() async {
        // Double-check inside TX in case of concurrent save
        final innerIdemp =
            await (_db.select(_db.serverIdempotencyLog)..where(
                  (l) =>
                      l.businessId.equals(businessId) &
                      l.idempotencyKey.equals(item.idempotencyKey),
                ))
                .getSingleOrNull();
        if (innerIdemp != null) {
          final cached = SyncPushAck.fromJson(
            (jsonDecode(innerIdemp.responseJson) as Map)
                .cast<String, dynamic>(),
          );
          ack = SyncPushAck(
            outboxId: item.id,
            idempotencyKey: cached.idempotencyKey,
            accepted: cached.accepted,
            status: cached.status,
            serverSeq: cached.serverSeq,
            serverTimeMs: cached.serverTimeMs,
            conflictType: cached.conflictType,
            rejectionReason: cached.rejectionReason,
            authoritativeSnapshots: cached.authoritativeSnapshots,
            wasIdempotentReplay: true,
          );
          return;
        }

        final affectedSnapshots = await _applyAuthorizedMutationTx(
          businessId: businessId,
          deviceId: deviceId,
          item: item,
          serverNow: serverNow,
        );

        final seq = await _nextServerSeqTx(businessId);
        await _db
            .into(_db.serverEventLog)
            .insert(
              ServerEventLogCompanion.insert(
                id: _uuid.v7(),
                businessId: businessId,
                serverSeq: seq,
                storeId: Value(item.payload['store_id'] as String?),
                sourceDeviceId: deviceId,
                operationType: item.operationType,
                entityType: item.entityType,
                entityId: item.entityId,
                idempotencyKey: item.idempotencyKey,
                payloadJson: jsonEncode(item.payload),
                serverCreatedAt: serverNow,
              ),
            );

        ack = SyncPushAck(
          outboxId: item.id,
          idempotencyKey: item.idempotencyKey,
          accepted: true,
          status: SyncOutboxStatus.acked,
          serverSeq: seq,
          serverTimeMs: serverNow,
          authoritativeSnapshots: affectedSnapshots,
          wasIdempotentReplay: false,
        );

        await _db
            .into(_db.serverIdempotencyLog)
            .insert(
              ServerIdempotencyLogCompanion.insert(
                id: _uuid.v7(),
                businessId: businessId,
                deviceId: deviceId,
                idempotencyKey: item.idempotencyKey,
                operationType: item.operationType,
                entityType: item.entityType,
                entityId: item.entityId,
                serverSeq: seq,
                status: SyncOutboxStatus.acked.code,
                responseJson: jsonEncode(ack.toJson()),
                createdAt: serverNow,
              ),
            );
      });
      return ack;
    } on _ServerRejectException catch (rej) {
      // TX rolled back automatically; record durable rejection + authoritative state!
      return _persistRejectedIdempotentAck(
        businessId: businessId,
        deviceId: deviceId,
        item: item,
        conflictType: rej.conflictType,
        reason: rej.reason,
        snapshots: rej.snapshots,
        serverNow: serverNow,
      );
    }
  }

  Future<SyncPushAck> _persistRejectedIdempotentAck({
    required String businessId,
    required String deviceId,
    required SyncOutboxItemEntity item,
    required SyncConflictType conflictType,
    required String reason,
    required List<ServerStockSnapshot> snapshots,
    required int serverNow,
  }) async {
    final latestSeq = await getLatestServerSeq(businessId);
    final ack = SyncPushAck(
      outboxId: item.id,
      idempotencyKey: item.idempotencyKey,
      accepted: false,
      status: SyncOutboxStatus.rejected,
      serverSeq: latestSeq,
      serverTimeMs: serverNow,
      conflictType: conflictType,
      rejectionReason: reason,
      authoritativeSnapshots: snapshots,
      wasIdempotentReplay: false,
    );

    await _db
        .into(_db.serverIdempotencyLog)
        .insertOnConflictUpdate(
          ServerIdempotencyLogCompanion.insert(
            id: _uuid.v7(),
            businessId: businessId,
            deviceId: deviceId,
            idempotencyKey: item.idempotencyKey,
            operationType: item.operationType,
            entityType: item.entityType,
            entityId: item.entityId,
            serverSeq: latestSeq,
            status: SyncOutboxStatus.rejected.code,
            responseJson: jsonEncode(ack.toJson()),
            createdAt: serverNow,
          ),
        );
    return ack;
  }

  Future<List<ServerStockSnapshot>> _applyAuthorizedMutationTx({
    required String businessId,
    required String deviceId,
    required SyncOutboxItemEntity item,
    required int serverNow,
  }) async {
    final p = item.payload;
    switch (item.operationType) {
      case 'COMMIT_SALE':
        return _applyCommitSaleTx(
          businessId: businessId,
          deviceId: deviceId,
          item: item,
          payload: p,
          serverNow: serverNow,
        );
      case 'COMMIT_STOCK_MOVEMENT':
        return _applyStockMovementTx(
          businessId: businessId,
          deviceId: deviceId,
          item: item,
          payload: p,
          serverNow: serverNow,
        );
      case 'VOID_SALE':
      case 'COMMIT_SALE_RETURN':
        return _applySaleReturnOrVoidTx(
          businessId: businessId,
          deviceId: deviceId,
          payload: p,
          isVoid: item.operationType == 'VOID_SALE',
          serverNow: serverNow,
        );
      case 'RECEIVE_PURCHASE':
        return _loadSnapshotsForStore(
          businessId: businessId,
          storeId: p['store_id'] as String?,
        );
      default:
        return const <ServerStockSnapshot>[];
    }
  }

  Future<List<ServerStockSnapshot>> _applyCommitSaleTx({
    required String businessId,
    required String deviceId,
    required SyncOutboxItemEntity item,
    required Map<String, Object?> payload,
    required int serverNow,
  }) async {
    final storeId = payload['store_id'] as String?;
    final rawItems = (payload['items'] as List?) ?? const [];
    final stockModeUsed =
        payload['stock_mode_used'] as String? ?? 'online_atomic';
    final saleAllocEpochId = payload['allocation_epoch_id'] as String?;
    final snapshots = <ServerStockSnapshot>[];
    final touchedVariantIds = <String>{};

    if (storeId == null || rawItems.isEmpty) {
      return const <ServerStockSnapshot>[];
    }

    for (final rawLine in rawItems) {
      final line = (rawLine as Map).cast<String, dynamic>();
      final isManual = line['is_manual_item'] as bool? ?? false;
      final trackInv = line['track_inventory'] as bool? ?? true;
      final variantId = line['variant_id'] as String?;
      if (isManual || !trackInv || variantId == null) {
        continue;
      }

      touchedVariantIds.add(variantId);
      final baseQtyNeeded = (line['base_qty_scaled'] as num?)?.toInt() ?? 0;
      if (baseQtyNeeded <= 0) continue;

      final batchId = line['batch_id'] as String?;
      final batchKey = (line['batch_key'] as String?) ?? (batchId ?? '');
      final lineEpochId =
          (line['allocation_epoch_id'] as String?) ?? saleAllocEpochId;
      final prodName = line['product_name'] as String? ?? variantId;

      if (stockModeUsed == SaleStockModeUsed.allocatedOffline.code &&
          lineEpochId != null) {
        final alloc =
            await (_db.select(_db.offlineStockAllocations)..where(
                  (a) =>
                      a.businessId.equals(businessId) &
                      a.storeId.equals(storeId) &
                      a.deviceId.equals(deviceId) &
                      a.variantId.equals(variantId) &
                      a.allocationEpochId.equals(lineEpochId),
                ))
                .getSingleOrNull();

        final currentSnaps = await _loadSnapshotsForVariant(
          businessId: businessId,
          storeId: storeId,
          variantId: variantId,
        );

        if (alloc == null) {
          throw _ServerRejectException(
            conflictType: SyncConflictType.allocationEpochMismatch,
            reason:
                'Unknown or revoked allocation epoch "$lineEpochId" for "$prodName"',
            snapshots: currentSnaps,
          );
        }
        if (alloc.status != 'active') {
          throw _ServerRejectException(
            conflictType: SyncConflictType.allocationEpochMismatch,
            reason:
                'Allocation epoch "$lineEpochId" is ${alloc.status} for "$prodName"',
            snapshots: currentSnaps,
          );
        }
        // Server clock decides allocation expiry cleanly (never client skewed clock!)
        if (alloc.expiresAt != null && alloc.expiresAt! <= serverNow) {
          throw _ServerRejectException(
            conflictType: SyncConflictType.allocationExpired,
            reason:
                'Offline stock allocation expired on server at ${alloc.expiresAt} (server time: $serverNow) for "$prodName"',
            snapshots: currentSnaps,
          );
        }
        final remainingQuota =
            alloc.allocatedQtyScaled - alloc.consumedQtyScaled;
        if (remainingQuota < baseQtyNeeded) {
          throw _ServerRejectException(
            conflictType: SyncConflictType.allocationExhausted,
            reason:
                'Offline allocation exhausted for "$prodName": remaining '
                '${UnitConversionCalculator.formatScaledQty(remainingQuota)}, '
                'requested ${UnitConversionCalculator.formatScaledQty(baseQtyNeeded)}',
            snapshots: currentSnaps,
          );
        }

        final bal =
            await (_db.select(_db.inventoryBalances)..where(
                  (b) =>
                      b.businessId.equals(businessId) &
                      b.storeId.equals(storeId) &
                      b.variantId.equals(variantId) &
                      b.batchKey.equals(alloc.batchKey),
                ))
                .getSingleOrNull();
        if (bal == null || bal.onHandQtyScaled < baseQtyNeeded) {
          throw _ServerRejectException(
            conflictType: SyncConflictType.insufficientStock,
            reason: 'Server balance insufficient for allocated "$prodName"',
            snapshots: currentSnaps,
          );
        }

        await (_db.update(
          _db.offlineStockAllocations,
        )..where((a) => a.id.equals(alloc.id))).write(
          OfflineStockAllocationsCompanion(
            consumedQtyScaled: Value(alloc.consumedQtyScaled + baseQtyNeeded),
            updatedAt: Value(serverNow),
          ),
        );

        await _db.customUpdate(
          '''
          UPDATE inventory_balances
          SET on_hand_qty_scaled = on_hand_qty_scaled - ?,
              allocated_offline_qty_scaled = MAX(0, allocated_offline_qty_scaled - ?),
              version = version + 1,
              updated_at = ?
          WHERE id = ? AND on_hand_qty_scaled >= ?
          ''',
          variables: <Variable<Object>>[
            Variable.withInt(baseQtyNeeded),
            Variable.withInt(baseQtyNeeded),
            Variable.withInt(serverNow),
            Variable.withString(bal.id),
            Variable.withInt(baseQtyNeeded),
          ],
          updates: {_db.inventoryBalances},
        );
      } else {
        // Atomic server-side stock deduction respecting reserved offline allocations!
        final bal =
            await (_db.select(_db.inventoryBalances)..where(
                  (b) =>
                      b.businessId.equals(businessId) &
                      b.storeId.equals(storeId) &
                      b.variantId.equals(variantId) &
                      b.batchKey.equals(batchKey),
                ))
                .getSingleOrNull();

        final currentSnaps = await _loadSnapshotsForVariant(
          businessId: businessId,
          storeId: storeId,
          variantId: variantId,
        );
        final avail = bal == null
            ? 0
            : (bal.onHandQtyScaled - bal.allocatedOfflineQtyScaled);
        if (bal == null || avail < baseQtyNeeded) {
          throw _ServerRejectException(
            conflictType: SyncConflictType.insufficientStock,
            reason:
                'Insufficient server stock for "$prodName" (available: '
                '${UnitConversionCalculator.formatScaledQty(avail > 0 ? avail : 0)}, '
                'requested: ${UnitConversionCalculator.formatScaledQty(baseQtyNeeded)})',
            snapshots: currentSnaps,
          );
        }

        final updatedCount = await _db.customUpdate(
          '''
          UPDATE inventory_balances
          SET on_hand_qty_scaled = on_hand_qty_scaled - ?,
              version = version + 1,
              updated_at = ?
          WHERE id = ?
            AND (on_hand_qty_scaled - allocated_offline_qty_scaled) >= ?
          ''',
          variables: <Variable<Object>>[
            Variable.withInt(baseQtyNeeded),
            Variable.withInt(serverNow),
            Variable.withString(bal.id),
            Variable.withInt(baseQtyNeeded),
          ],
          updates: {_db.inventoryBalances},
        );
        if (updatedCount != 1) {
          throw _ServerRejectException(
            conflictType: SyncConflictType.insufficientStock,
            reason:
                'Atomic stock conflict for "$prodName": concurrent checkout consumed available stock',
            snapshots: currentSnaps,
          );
        }
      }
    }

    // Persist confirmed Sale row on server DB (if not already present) so server reports & audit match!
    final saleId = payload['sale_id'] as String? ?? item.entityId;
    final existingSale = await (_db.select(
      _db.sales,
    )..where((s) => s.id.equals(saleId))).getSingleOrNull();
    if (existingSale == null) {
      await _db
          .into(_db.sales)
          .insert(
            SalesCompanion.insert(
              id: saleId,
              businessId: businessId,
              storeId: storeId,
              deviceId: deviceId,
              cashierUserId: payload['cashier_user_id'] as String? ?? deviceId,
              customerId: Value(payload['customer_id'] as String?),
              customerNameSnapshot: Value(
                payload['customer_name_snapshot'] as String?,
              ),
              invoiceNumber:
                  payload['invoice_number'] as String? ?? 'SRV-$saleId',
              status: Value(SaleStatus.completed.code),
              stockModeUsed: stockModeUsed,
              syncState: Value(SaleSyncState.confirmedCloud.code),
              allocationEpochId: Value(saleAllocEpochId),
              subtotalPaisa: (payload['subtotal_paisa'] as num?)?.toInt() ?? 0,
              discountPaisa: Value(
                (payload['discount_paisa'] as num?)?.toInt() ?? 0,
              ),
              taxPaisa: Value((payload['tax_paisa'] as num?)?.toInt() ?? 0),
              taxInclusive: Value(payload['tax_inclusive'] as bool? ?? false),
              roundingPaisa: Value(
                (payload['rounding_paisa'] as num?)?.toInt() ?? 0,
              ),
              totalPaisa: (payload['total_paisa'] as num?)?.toInt() ?? 0,
              paidPaisa: (payload['paid_paisa'] as num?)?.toInt() ?? 0,
              duePaisa: Value((payload['due_paisa'] as num?)?.toInt() ?? 0),
              changeGivenPaisa: Value(
                (payload['change_given_paisa'] as num?)?.toInt() ?? 0,
              ),
              cogsTotalPaisa: Value(
                (payload['cogs_total_paisa'] as num?)?.toInt() ?? 0,
              ),
              idempotencyKey:
                  payload['idempotency_key'] as String? ?? item.idempotencyKey,
              soldAt: (payload['sold_at_ms'] as num?)?.toInt() ?? serverNow,
              cloudConfirmedAt: Value(serverNow),
            ),
          );
    }

    for (final vId in touchedVariantIds) {
      snapshots.addAll(
        await _loadSnapshotsForVariant(
          businessId: businessId,
          storeId: storeId,
          variantId: vId,
        ),
      );
    }
    return snapshots;
  }

  Future<List<ServerStockSnapshot>> _applyStockMovementTx({
    required String businessId,
    required String deviceId,
    required SyncOutboxItemEntity item,
    required Map<String, Object?> payload,
    required int serverNow,
  }) async {
    final storeId = payload['store_id'] as String?;
    final variantId = payload['variant_id'] as String?;
    final batchId = payload['batch_id'] as String?;
    final batchKey = (payload['batch_key'] as String?) ?? (batchId ?? '');
    final delta = (payload['qty_delta_scaled'] as num?)?.toInt() ?? 0;
    if (storeId == null || variantId == null || delta == 0) {
      return const <ServerStockSnapshot>[];
    }

    final expectedVersion =
        (payload['expected_base_version'] as num?)?.toInt() ??
        item.expectedVersions['$storeId|$variantId|$batchKey'] ??
        0;

    final existingBal =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(businessId) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variantId) &
                  b.batchKey.equals(batchKey),
            ))
            .getSingleOrNull();
    final serverVersion = existingBal?.version ?? 0;
    final currentSnaps = await _loadSnapshotsForVariant(
      businessId: businessId,
      storeId: storeId,
      variantId: variantId,
    );

    // STRICT ANTI-LWW OPTIMISTIC CONCURRENCY CONTROL:
    // If another device modified this balance since the client read it,
    // NEVER blindly overwrite or double-adjust! Reject explicitly with conflict.
    if (expectedVersion != serverVersion) {
      throw _ServerRejectException(
        conflictType: SyncConflictType.versionMismatch,
        reason:
            'Conflicting stock adjustment rejected: device expected balance version '
            '$expectedVersion, server is at version $serverVersion '
            '(server on-hand: ${UnitConversionCalculator.formatScaledQty(existingBal?.onHandQtyScaled ?? 0)})',
        snapshots: currentSnaps,
      );
    }

    final currentOnHand = existingBal?.onHandQtyScaled ?? 0;
    final currentAlloc = existingBal?.allocatedOfflineQtyScaled ?? 0;
    final newOnHand = currentOnHand + delta;
    if (newOnHand < 0 || newOnHand < currentAlloc) {
      throw _ServerRejectException(
        conflictType: SyncConflictType.insufficientStock,
        reason:
            'Adjustment delta leads to negative or below-allocated stock on server '
            '(server on-hand: ${UnitConversionCalculator.formatScaledQty(currentOnHand)}, '
            'allocated: ${UnitConversionCalculator.formatScaledQty(currentAlloc)})',
        snapshots: currentSnaps,
      );
    }

    if (existingBal == null) {
      await _db
          .into(_db.inventoryBalances)
          .insert(
            InventoryBalancesCompanion.insert(
              id: _uuid.v7(),
              businessId: businessId,
              storeId: storeId,
              variantId: variantId,
              batchId: Value(batchId),
              batchKey: Value(batchKey),
              onHandQtyScaled: Value(newOnHand),
              allocatedOfflineQtyScaled: const Value(0),
              avgCostPaisa: Value(
                (payload['unit_cost_paisa'] as num?)?.toInt() ?? 0,
              ),
              version: const Value(1),
              updatedAt: serverNow,
            ),
          );
    } else {
      await (_db.update(
        _db.inventoryBalances,
      )..where((b) => b.id.equals(existingBal.id))).write(
        InventoryBalancesCompanion(
          onHandQtyScaled: Value(newOnHand),
          version: Value(existingBal.version + 1),
          updatedAt: Value(serverNow),
        ),
      );
    }

    return _loadSnapshotsForVariant(
      businessId: businessId,
      storeId: storeId,
      variantId: variantId,
    );
  }

  Future<List<ServerStockSnapshot>> _applySaleReturnOrVoidTx({
    required String businessId,
    required String deviceId,
    required Map<String, Object?> payload,
    required bool isVoid,
    required int serverNow,
  }) async {
    final storeId = payload['store_id'] as String?;
    final rawItems = (payload['items'] as List?) ?? const [];
    final allocEpochId = payload['allocation_epoch_id'] as String?;
    final stockModeUsed = payload['stock_mode_used'] as String?;
    if (storeId == null || rawItems.isEmpty) {
      return const <ServerStockSnapshot>[];
    }

    final touchedVariants = <String>{};
    for (final rawLine in rawItems) {
      final line = (rawLine as Map).cast<String, dynamic>();
      final isManual = line['is_manual_item'] as bool? ?? false;
      final variantId = line['variant_id'] as String?;
      final condition = isVoid
          ? ReturnRestockCondition.restock.code
          : (line['restock_condition'] as String? ?? 'restock');
      if (isManual ||
          variantId == null ||
          condition != ReturnRestockCondition.restock.code) {
        continue;
      }

      final baseQty = (line['base_qty_scaled'] as num?)?.toInt() ?? 0;
      if (baseQty <= 0) continue;
      touchedVariants.add(variantId);

      final batchId = line['batch_id'] as String?;
      final batchKey = (line['batch_key'] as String?) ?? (batchId ?? '');
      var restoredAlloc = 0;

      if (isVoid &&
          stockModeUsed == SaleStockModeUsed.allocatedOffline.code &&
          allocEpochId != null) {
        final allocRow =
            await (_db.select(_db.offlineStockAllocations)..where(
                  (a) =>
                      a.businessId.equals(businessId) &
                      a.storeId.equals(storeId) &
                      a.deviceId.equals(deviceId) &
                      a.variantId.equals(variantId) &
                      a.allocationEpochId.equals(allocEpochId) &
                      a.status.equals('active'),
                ))
                .getSingleOrNull();
        if (allocRow != null) {
          final dec = allocRow.consumedQtyScaled >= baseQty
              ? baseQty
              : allocRow.consumedQtyScaled;
          if (dec > 0) {
            await (_db.update(
              _db.offlineStockAllocations,
            )..where((a) => a.id.equals(allocRow.id))).write(
              OfflineStockAllocationsCompanion(
                consumedQtyScaled: Value(allocRow.consumedQtyScaled - dec),
                updatedAt: Value(serverNow),
              ),
            );
            restoredAlloc = dec;
          }
        }
      }

      final bal =
          await (_db.select(_db.inventoryBalances)..where(
                (b) =>
                    b.businessId.equals(businessId) &
                    b.storeId.equals(storeId) &
                    b.variantId.equals(variantId) &
                    b.batchKey.equals(batchKey),
              ))
              .getSingleOrNull();
      if (bal != null) {
        await (_db.update(
          _db.inventoryBalances,
        )..where((b) => b.id.equals(bal.id))).write(
          InventoryBalancesCompanion(
            onHandQtyScaled: Value(bal.onHandQtyScaled + baseQty),
            allocatedOfflineQtyScaled: Value(
              bal.allocatedOfflineQtyScaled + restoredAlloc,
            ),
            version: Value(bal.version + 1),
            updatedAt: Value(serverNow),
          ),
        );
      }
    }

    final out = <ServerStockSnapshot>[];
    for (final vId in touchedVariants) {
      out.addAll(
        await _loadSnapshotsForVariant(
          businessId: businessId,
          storeId: storeId,
          variantId: vId,
        ),
      );
    }
    return out;
  }

  /// Pulls ordered server events after [afterServerSeq] along with authoritative
  /// store inventory snapshots and active device allocations.
  Future<SyncPullResponse> pullEvents({
    required String businessId,
    required String deviceId,
    required int afterServerSeq,
    String? storeId,
  }) async {
    final serverNow = _clockUtcMs();
    final dev =
        await (_db.select(_db.devices)..where(
              (d) => d.id.equals(deviceId) & d.businessId.equals(businessId),
            ))
            .getSingleOrNull();
    if (dev != null && dev.isRevoked) {
      throw const SyncTransportException(
        'Device has been revoked on server',
        isRetryable: false,
        statusCode: 403,
      );
    }

    final eventRows =
        await (_db.select(_db.serverEventLog)
              ..where((e) {
                var pred =
                    e.businessId.equals(businessId) &
                    e.serverSeq.isBiggerThanValue(afterServerSeq);
                if (storeId != null) {
                  pred =
                      pred & (e.storeId.equals(storeId) | e.storeId.isNull());
                }
                return pred;
              })
              ..orderBy([(e) => OrderingTerm.asc(e.serverSeq)]))
            .get();

    final latestSeq = await getLatestServerSeq(businessId);
    final snaps = await _loadSnapshotsForStore(
      businessId: businessId,
      storeId: storeId,
    );
    final allocRows =
        await (_db.select(_db.offlineStockAllocations)..where(
              (a) =>
                  a.businessId.equals(businessId) &
                  a.deviceId.equals(deviceId) &
                  a.status.equals('active'),
            ))
            .get();

    return SyncPullResponse(
      latestServerSeq: latestSeq,
      serverTimeMs: serverNow,
      events: eventRows
          .map(
            (r) => SyncServerEventEntity(
              id: r.id,
              businessId: r.businessId,
              serverSeq: r.serverSeq,
              storeId: r.storeId,
              sourceDeviceId: r.sourceDeviceId,
              operationType: r.operationType,
              entityType: r.entityType,
              entityId: r.entityId,
              idempotencyKey: r.idempotencyKey,
              payloadJson: r.payloadJson,
              serverCreatedAtMs: r.serverCreatedAt,
            ),
          )
          .toList(),
      authoritativeStock: snaps,
      activeAllocations: allocRows
          .map(
            (a) => OfflineStockAllocationEntity(
              id: a.id,
              businessId: a.businessId,
              storeId: a.storeId,
              deviceId: a.deviceId,
              variantId: a.variantId,
              batchId: a.batchId,
              allocationEpochId: a.allocationEpochId,
              allocatedQtyScaled: a.allocatedQtyScaled,
              consumedQtyScaled: a.consumedQtyScaled,
              status: a.status,
              grantedByUserId: a.grantedByUserId,
              expiresAtMs: a.expiresAt,
              createdAtMs: a.createdAt,
              updatedAtMs: a.updatedAt,
            ),
          )
          .toList(),
    );
  }

  Future<List<ServerStockSnapshot>> _loadSnapshotsForVariant({
    required String businessId,
    required String storeId,
    required String variantId,
  }) async {
    final rows =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(businessId) &
                  b.storeId.equals(storeId) &
                  b.variantId.equals(variantId),
            ))
            .get();
    return rows.map(_mapSnap).toList();
  }

  Future<List<ServerStockSnapshot>> _loadSnapshotsForStore({
    required String businessId,
    String? storeId,
  }) async {
    final rows =
        await (_db.select(_db.inventoryBalances)..where((b) {
              var pred = b.businessId.equals(businessId);
              if (storeId != null) {
                pred = pred & b.storeId.equals(storeId);
              }
              return pred;
            }))
            .get();
    return rows.map(_mapSnap).toList();
  }

  ServerStockSnapshot _mapSnap(InventoryBalance b) {
    return ServerStockSnapshot(
      storeId: b.storeId,
      variantId: b.variantId,
      batchId: b.batchId,
      batchKey: b.batchKey,
      onHandQtyScaled: b.onHandQtyScaled,
      allocatedOfflineQtyScaled: b.allocatedOfflineQtyScaled,
      avgCostPaisa: b.avgCostPaisa,
      version: b.version,
      updatedAtMs: b.updatedAt,
    );
  }
}
