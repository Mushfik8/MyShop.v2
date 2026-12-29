import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/domain/catalog_inventory_models.dart';
import '../../core/domain/pos_models.dart';
import '../../core/domain/rbac_permissions.dart';
import '../../core/domain/sync_models.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/domain/value_objects.dart';
import '../../core/security/audit_hash_chain.dart';
import '../local/database/app_database.dart';
import '../local/repositories/tenancy_auth_repository.dart';
import 'sync_transport.dart';

/// Offline-first synchronization coordinator for each registered POS terminal.
///
/// Handles:
/// - Interrupted `in_flight` lease recovery on boot / after mid-sync crash
/// - Ordered batch upload (`localSeq ASC`) with idempotency keys
/// - Exponential backoff + clock-offset correction on transient failures
/// - Non-destructive rejection handling (`SyncConflicts` + report exclusion +
///   compensating stock/customer reversals preserving original sale & audit rows)
/// - Multi-device event pull & atomic balance snapshot reconciliation
/// - End-to-end local integrity verification (Hash Chain + Stock Ledger + Outbox)
class LocalSyncEngine {
  LocalSyncEngine({
    required this._db,
    this.transport,
    int Function()? clockUtcMs,
    AuditHashChainService? auditHashChain,
    Uuid? uuid,
  }) : _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch),
       _auditHashChain = auditHashChain ?? AuditHashChainService(),
       _uuid = uuid ?? const Uuid();

  final AppDatabase _db;
  SyncTransportPort? transport;
  int Function() _clockUtcMs;
  final AuditHashChainService _auditHashChain;
  final Uuid _uuid;

  Future<void> _syncTail = Future<void>.value();

  set clockUtcMs(int Function() fn) => _clockUtcMs = fn;

  Future<T> _runSerialized<T>(Future<T> Function() action) async {
    final prev = _syncTail;
    final gate = Completer<void>();
    _syncTail = gate.future;
    await prev;
    try {
      return await action();
    } finally {
      gate.complete();
    }
  }

  /// Recovers any `sync_outbox` items left in `in_flight` due to an abrupt app
  /// termination during a previous synchronization attempt.
  Future<int> recoverInterruptedInFlight({
    required String businessId,
    String? deviceId,
  }) async {
    final rows =
        await (_db.select(_db.syncOutbox)..where((o) {
              var pred =
                  o.businessId.equals(businessId) &
                  o.status.equals(SyncOutboxStatus.inFlight.code);
              if (deviceId != null) {
                pred = pred & o.deviceId.equals(deviceId);
              }
              return pred;
            }))
            .get();
    if (rows.isEmpty) return 0;

    await _db.transaction(() async {
      for (final row in rows) {
        await (_db.update(
          _db.syncOutbox,
        )..where((o) => o.id.equals(row.id))).write(
          const SyncOutboxCompanion(
            status: Value('pending'),
            leaseToken: Value(null),
          ),
        );
      }
    });
    return rows.length;
  }

  Future<SyncCheckpoint> _ensureCheckpointTx(String businessId) async {
    final existing =
        await (_db.select(_db.syncCheckpoints)..where(
              (c) =>
                  c.businessId.equals(businessId) &
                  c.streamName.equals('business'),
            ))
            .getSingleOrNull();
    if (existing != null) return existing;

    final id = _uuid.v7();
    await _db
        .into(_db.syncCheckpoints)
        .insert(
          SyncCheckpointsCompanion.insert(
            id: id,
            businessId: businessId,
            streamName: 'business',
          ),
        );
    return (_db.select(
      _db.syncCheckpoints,
    )..where((c) => c.id.equals(id))).getSingle();
  }

  /// Registers the active terminal device on the configured server and updates
  /// clock-offset metadata cleanly.
  Future<DeviceEntity> registerCurrentDeviceWithServer({
    required AuthenticatedStaffSession session,
  }) async {
    final port = transport;
    if (port == null) {
      throw const SyncTransportException(
        'No sync server transport configured',
        isRetryable: false,
      );
    }
    final registered = await port.registerDevice(
      businessId: session.business.id,
      deviceId: session.device.id,
      storeId: session.activeStore.id,
      deviceName: session.device.deviceName,
      platform: session.device.platform,
      fingerprintHash: session.device.fingerprintHash,
    );
    await (_db.update(
      _db.devices,
    )..where((d) => d.id.equals(registered.id))).write(
      DevicesCompanion(
        lastSeenAt: Value(registered.lastSeenAtMs),
        updatedAt: Value(_clockUtcMs()),
      ),
    );
    return registered;
  }

  /// Requests an authoritative offline stock allocation epoch from the server
  /// and mirrors it durably into the local device database.
  Future<OfflineStockAllocationEntity> requestOfflineAllocationFromServer({
    required AuthenticatedStaffSession session,
    required String storeId,
    required String targetDeviceId,
    required String variantId,
    String? batchId,
    required int requestedQtyScaled,
    int? expiresAtMs,
  }) async {
    session.requirePermission(HishabPermission.inventoryOfflineAllocate);
    final port = transport;
    if (port == null) {
      throw const SyncTransportException(
        'Sync server transport required for cloud allocation',
        isRetryable: false,
      );
    }

    final localNow = _clockUtcMs();
    final resp = await port.requestOfflineAllocation(
      businessId: session.business.id,
      storeId: storeId,
      deviceId: targetDeviceId,
      variantId: variantId,
      batchId: batchId,
      requestedQtyScaled: requestedQtyScaled,
      grantedByUserId: session.staffUser.id,
      expiresAtMs: expiresAtMs,
    );

    final offsetMs = SyncClockHelper.computeClockOffsetMs(
      serverTimeMs: resp.serverTimeMs,
      deviceLocalTimeMs: localNow,
    );
    final a = resp.allocation;
    final batchKey = a.batchId ?? '';

    await _db.transaction(() async {
      final cp = await _ensureCheckpointTx(session.business.id);
      await (_db.update(
        _db.syncCheckpoints,
      )..where((c) => c.id.equals(cp.id))).write(
        SyncCheckpointsCompanion(estimatedClockOffsetMs: Value(offsetMs)),
      );

      final priors =
          await (_db.select(_db.offlineStockAllocations)..where(
                (p) =>
                    p.businessId.equals(session.business.id) &
                    p.storeId.equals(storeId) &
                    p.deviceId.equals(targetDeviceId) &
                    p.variantId.equals(variantId) &
                    p.batchKey.equals(batchKey) &
                    p.status.equals('active'),
              ))
              .get();
      var releasedQty = 0;
      for (final p in priors) {
        releasedQty += (p.allocatedQtyScaled - p.consumedQtyScaled);
        await (_db.update(
          _db.offlineStockAllocations,
        )..where((row) => row.id.equals(p.id))).write(
          OfflineStockAllocationsCompanion(
            status: const Value('reclaimed'),
            updatedAt: Value(resp.serverTimeMs),
          ),
        );
      }

      await _db
          .into(_db.offlineStockAllocations)
          .insertOnConflictUpdate(
            OfflineStockAllocationsCompanion.insert(
              id: a.id,
              businessId: a.businessId,
              storeId: a.storeId,
              deviceId: a.deviceId,
              variantId: a.variantId,
              batchId: Value(a.batchId),
              batchKey: Value(batchKey),
              allocationEpochId: a.allocationEpochId,
              allocatedQtyScaled: a.allocatedQtyScaled,
              consumedQtyScaled: Value(a.consumedQtyScaled),
              status: Value(a.status),
              grantedByUserId: a.grantedByUserId,
              expiresAt: Value(a.expiresAtMs),
              createdAt: a.updatedAtMs,
              updatedAt: a.updatedAtMs,
            ),
          );

      final bal =
          await (_db.select(_db.inventoryBalances)..where(
                (b) =>
                    b.businessId.equals(session.business.id) &
                    b.storeId.equals(storeId) &
                    b.variantId.equals(variantId) &
                    b.batchKey.equals(batchKey),
              ))
              .getSingleOrNull();
      if (bal != null) {
        final clampedAlloc = (bal.allocatedOfflineQtyScaled - releasedQty)
            .clamp(0, bal.onHandQtyScaled);
        final nextAlloc = clampedAlloc.toInt() + a.allocatedQtyScaled;
        await (_db.update(
          _db.inventoryBalances,
        )..where((b) => b.id.equals(bal.id))).write(
          InventoryBalancesCompanion(
            allocatedOfflineQtyScaled: Value(nextAlloc),
            updatedAt: Value(resp.serverTimeMs),
          ),
        );
      }
    });

    return a;
  }

  /// Runs a full durable upload -> validate -> conflict/rejection handling ->
  /// server event pull -> inventory & report reconciliation cycle.
  Future<SyncRunResult> syncNow({
    required AuthenticatedStaffSession session,
    bool isOnline = true,
    bool forceRetryImmediately = false,
  }) async {
    return _runSerialized(() async {
      final recovered = await recoverInterruptedInFlight(
        businessId: session.business.id,
        deviceId: session.device.id,
      );

      final cp = await _db.transaction(
        () => _ensureCheckpointTx(session.business.id),
      );
      if (!isOnline || transport == null) {
        return SyncRunResult(
          pushedCount: 0,
          confirmedCount: 0,
          rejectedCount: 0,
          reconciledStockCount: 0,
          pulledEventCount: 0,
          recoveredInFlightCount: recovered,
          estimatedClockOffsetMs: cp.estimatedClockOffsetMs,
          hadTransientFailure: false,
        );
      }

      final port = transport!;
      final localNow = _clockUtcMs();
      final correctedNow = SyncClockHelper.applyClockOffset(
        deviceLocalTimeMs: localNow,
        estimatedClockOffsetMs: cp.estimatedClockOffsetMs,
      );

      // 1. Collect eligible outbox items in strict FIFO localSeq order
      final candidates =
          await (_db.select(_db.syncOutbox)
                ..where(
                  (o) =>
                      o.businessId.equals(session.business.id) &
                      o.deviceId.equals(session.device.id) &
                      o.status.isIn(const ['pending', 'retry_wait']),
                )
                ..orderBy([(o) => OrderingTerm.asc(o.localSeq)]))
              .get();

      final dueRows = candidates.where((row) {
        if (forceRetryImmediately) return true;
        return row.status == SyncOutboxStatus.pending.code ||
            row.nextRetryAt <= correctedNow;
      }).toList();

      var pushedCount = 0;
      var confirmedCount = 0;
      var rejectedCount = 0;
      var reconciledStockCount = 0;
      var latestClockOffset = cp.estimatedClockOffsetMs;
      int? lastServerTime;

      // 2. Upload pending batch with crash-safe in_flight lease
      if (dueRows.isNotEmpty) {
        final leaseToken = _uuid.v7();
        await _db.transaction(() async {
          for (final row in dueRows) {
            await (_db.update(
              _db.syncOutbox,
            )..where((o) => o.id.equals(row.id))).write(
              SyncOutboxCompanion(
                status: Value(SyncOutboxStatus.inFlight.code),
                leaseToken: Value(leaseToken),
              ),
            );
          }
        });

        final req = SyncPushBatchRequest(
          businessId: session.business.id,
          deviceId: session.device.id,
          clientLocalTimeMs: localNow,
          items: dueRows.map(_mapOutboxRow).toList(),
        );

        late SyncPushBatchResponse pushResp;
        try {
          pushResp = await port.pushBatch(req);
        } on SyncTransportException catch (e) {
          await _handlePushFailureTx(
            cpId: cp.id,
            rows: dueRows,
            errorMessage: e.message,
            localNow: localNow,
            correctedNow: correctedNow,
          );
          return SyncRunResult(
            pushedCount: 0,
            confirmedCount: 0,
            rejectedCount: 0,
            reconciledStockCount: 0,
            pulledEventCount: 0,
            recoveredInFlightCount: recovered,
            estimatedClockOffsetMs: latestClockOffset,
            hadTransientFailure: true,
            errorMessage: e.message,
          );
        } on Object catch (e) {
          // Covers simulated app termination/unexpected errors cleanly:
          // Notice if `throwAfterPushCommitOnce` fired, keeping `in_flight` on crash
          // OR marking backoff depends on exception type; for StateError crashes,
          // let caller/next startup recover `in_flight`!
          await (_db.update(
            _db.syncCheckpoints,
          )..where((c) => c.id.equals(cp.id))).write(
            SyncCheckpointsCompanion(
              lastAttemptedSyncAt: Value(localNow),
              lastSyncError: Value(e.toString()),
            ),
          );
          rethrow;
        }

        pushedCount = dueRows.length;
        lastServerTime = pushResp.serverTimeMs;
        latestClockOffset = SyncClockHelper.computeClockOffsetMs(
          serverTimeMs: pushResp.serverTimeMs,
          deviceLocalTimeMs: _clockUtcMs(),
        );

        final rowById = {for (final r in dueRows) r.id: r};
        await _db.transaction(() async {
          for (final ack in pushResp.acks) {
            final row = rowById[ack.outboxId];
            if (row == null) continue;

            if (ack.accepted) {
              confirmedCount++;
              await (_db.update(
                _db.syncOutbox,
              )..where((o) => o.id.equals(row.id))).write(
                SyncOutboxCompanion(
                  status: Value(SyncOutboxStatus.acked.code),
                  ackedAt: Value(ack.serverTimeMs),
                  leaseToken: const Value(null),
                  lastError: const Value(null),
                ),
              );
              if (row.entityType == 'sale') {
                await (_db.update(
                  _db.sales,
                )..where((s) => s.id.equals(row.entityId))).write(
                  SalesCompanion(
                    syncState: Value(SaleSyncState.confirmedCloud.code),
                    cloudConfirmedAt: Value(ack.serverTimeMs),
                  ),
                );
              }
            } else {
              rejectedCount++;
              await (_db.update(
                _db.syncOutbox,
              )..where((o) => o.id.equals(row.id))).write(
                SyncOutboxCompanion(
                  status: Value(SyncOutboxStatus.rejected.code),
                  lastError: Value(ack.rejectionReason),
                  leaseToken: const Value(null),
                ),
              );

              final parsedPayload = _safeDecodeMap(row.payloadJson);
              final storeId = parsedPayload['store_id'] as String?;

              await _db
                  .into(_db.syncConflicts)
                  .insert(
                    SyncConflictsCompanion.insert(
                      id: _uuid.v7(),
                      businessId: session.business.id,
                      storeId: Value(storeId),
                      deviceId: row.deviceId,
                      outboxId: Value(row.id),
                      operationType: row.operationType,
                      entityType: row.entityType,
                      entityId: row.entityId,
                      idempotencyKey: Value(row.idempotencyKey),
                      conflictType:
                          (ack.conflictType ??
                                  SyncConflictType.duplicateOrInvalid)
                              .code,
                      reason:
                          ack.rejectionReason ??
                          'Rejected by server validation',
                      originalPayloadJson: row.payloadJson,
                      serverSnapshotJson: Value(
                        ack.authoritativeSnapshots.isNotEmpty
                            ? jsonEncode([
                                for (final s in ack.authoritativeSnapshots)
                                  s.toJson(),
                              ])
                            : null,
                      ),
                      resolutionStatus: Value(
                        SyncConflictResolutionStatus.unresolved.code,
                      ),
                      createdAt: ack.serverTimeMs,
                    ),
                  );

              // Preserve original entity rows, mark rejected, and reconcile ledgers cleanly!
              if (row.entityType == 'sale') {
                await (_db.update(
                  _db.sales,
                )..where((s) => s.id.equals(row.entityId))).write(
                  SalesCompanion(syncState: Value(SaleSyncState.rejected.code)),
                );
                await _reverseRejectedSaleCustomerDueTx(
                  session: session,
                  saleId: row.entityId,
                  rejectionIdempKey: row.idempotencyKey,
                  reason: ack.rejectionReason ?? 'Sync rejection',
                  nowMs: ack.serverTimeMs,
                );
              }

              if (ack.authoritativeSnapshots.isNotEmpty) {
                reconciledStockCount += await _reconcileBalancesFromSnapshotsTx(
                  session: session,
                  snapshots: ack.authoritativeSnapshots,
                  reconciliationTag: 'rej:${row.id}',
                  reasonNote:
                      'Sync conflict reconciliation (${ack.rejectionReason ?? ack.conflictType?.code ?? 'conflict'})',
                  unAckedLockedKeys: const <String>{},
                  nowMs: ack.serverTimeMs,
                );
              }
            }
          }
        });
      }

      // 3. Pull server delta events & reconcile multi-device inventory snapshots
      late SyncPullResponse pullResp;
      try {
        pullResp = await port.pullEvents(
          businessId: session.business.id,
          deviceId: session.device.id,
          afterServerSeq: cp.lastPulledServerSeq,
        );
      } on SyncTransportException catch (e) {
        await (_db.update(
          _db.syncCheckpoints,
        )..where((c) => c.id.equals(cp.id))).write(
          SyncCheckpointsCompanion(
            lastAttemptedSyncAt: Value(_clockUtcMs()),
            estimatedClockOffsetMs: Value(latestClockOffset),
            lastSyncError: Value(e.message),
          ),
        );
        return SyncRunResult(
          pushedCount: pushedCount,
          confirmedCount: confirmedCount,
          rejectedCount: rejectedCount,
          reconciledStockCount: reconciledStockCount,
          pulledEventCount: 0,
          recoveredInFlightCount: recovered,
          serverTimeMs: lastServerTime,
          estimatedClockOffsetMs: latestClockOffset,
          hadTransientFailure: true,
          errorMessage: e.message,
        );
      }

      lastServerTime = pullResp.serverTimeMs;
      latestClockOffset = SyncClockHelper.computeClockOffsetMs(
        serverTimeMs: pullResp.serverTimeMs,
        deviceLocalTimeMs: _clockUtcMs(),
      );

      // Determine any store|variant|batchKey that still has local queued mutations
      // (retry_wait / pending) so we don't clobber local offline work before it uploads.
      final stillPendingRows =
          await (_db.select(_db.syncOutbox)..where(
                (o) =>
                    o.businessId.equals(session.business.id) &
                    o.deviceId.equals(session.device.id) &
                    o.status.isIn(const ['pending', 'retry_wait']),
              ))
              .get();
      final lockedKeys = _extractTouchedBalanceKeys(stillPendingRows);

      await _db.transaction(() async {
        // Mirror confirmed foreign device sales into local report tables
        for (final evt in pullResp.events) {
          if (evt.sourceDeviceId == session.device.id) continue;
          if (evt.operationType == 'COMMIT_SALE') {
            await _mirrorForeignConfirmedSaleTx(
              businessId: session.business.id,
              event: evt,
            );
          }
        }

        reconciledStockCount += await _reconcileBalancesFromSnapshotsTx(
          session: session,
          snapshots: pullResp.authoritativeStock,
          reconciliationTag:
              'pull:${session.device.id}:${pullResp.latestServerSeq}',
          reasonNote:
              'Multi-device server stock reconciliation (seq ${pullResp.latestServerSeq})',
          unAckedLockedKeys: lockedKeys,
          nowMs: pullResp.serverTimeMs,
        );

        // Sync active device allocations cleanly
        final serverAllocIds = pullResp.activeAllocations
            .map((a) => a.id)
            .toSet();
        final localActives =
            await (_db.select(_db.offlineStockAllocations)..where(
                  (a) =>
                      a.businessId.equals(session.business.id) &
                      a.deviceId.equals(session.device.id) &
                      a.status.equals('active'),
                ))
                .get();
        for (final la in localActives) {
          if (!serverAllocIds.contains(la.id) && lockedKeys.isEmpty) {
            await (_db.update(
              _db.offlineStockAllocations,
            )..where((a) => a.id.equals(la.id))).write(
              OfflineStockAllocationsCompanion(
                status: const Value('reclaimed'),
                updatedAt: Value(pullResp.serverTimeMs),
              ),
            );
          }
        }
        for (final sa in pullResp.activeAllocations) {
          final bKey = sa.batchId ?? '';
          final existingAlloc = await (_db.select(
            _db.offlineStockAllocations,
          )..where((a) => a.id.equals(sa.id))).getSingleOrNull();
          if (existingAlloc == null) {
            await _db
                .into(_db.offlineStockAllocations)
                .insert(
                  OfflineStockAllocationsCompanion.insert(
                    id: sa.id,
                    businessId: sa.businessId,
                    storeId: sa.storeId,
                    deviceId: sa.deviceId,
                    variantId: sa.variantId,
                    batchId: Value(sa.batchId),
                    batchKey: Value(bKey),
                    allocationEpochId: sa.allocationEpochId,
                    allocatedQtyScaled: sa.allocatedQtyScaled,
                    consumedQtyScaled: Value(sa.consumedQtyScaled),
                    status: Value(sa.status),
                    grantedByUserId: sa.grantedByUserId,
                    expiresAt: Value(sa.expiresAtMs),
                    createdAt: sa.updatedAtMs,
                    updatedAt: sa.updatedAtMs,
                  ),
                );
          } else if (lockedKeys.isEmpty) {
            await (_db.update(
              _db.offlineStockAllocations,
            )..where((a) => a.id.equals(sa.id))).write(
              OfflineStockAllocationsCompanion(
                consumedQtyScaled: Value(sa.consumedQtyScaled),
                status: Value(sa.status),
                expiresAt: Value(sa.expiresAtMs),
                updatedAt: Value(sa.updatedAtMs),
              ),
            );
          }
        }

        await (_db.update(
          _db.syncCheckpoints,
        )..where((c) => c.id.equals(cp.id))).write(
          SyncCheckpointsCompanion(
            lastPulledServerSeq: Value(pullResp.latestServerSeq),
            lastSuccessfulSyncAt: Value(pullResp.serverTimeMs),
            lastAttemptedSyncAt: Value(_clockUtcMs()),
            estimatedClockOffsetMs: Value(latestClockOffset),
            lastSyncError: const Value(null),
          ),
        );
      });

      return SyncRunResult(
        pushedCount: pushedCount,
        confirmedCount: confirmedCount,
        rejectedCount: rejectedCount,
        reconciledStockCount: reconciledStockCount,
        pulledEventCount: pullResp.events.length,
        recoveredInFlightCount: recovered,
        serverTimeMs: lastServerTime,
        estimatedClockOffsetMs: latestClockOffset,
        hadTransientFailure: false,
      );
    });
  }

  Future<void> _handlePushFailureTx({
    required String cpId,
    required List<SyncOutboxData> rows,
    required String errorMessage,
    required int localNow,
    required int correctedNow,
  }) async {
    await _db.transaction(() async {
      for (final row in rows) {
        final nextAttempt = row.attemptCount + 1;
        final nextRetry = SyncBackoffPolicy.computeNextRetryAtMs(
          nowCorrectedMs: correctedNow,
          attemptNumber: nextAttempt,
          deterministicSeed: row.localSeq,
        );
        await (_db.update(
          _db.syncOutbox,
        )..where((o) => o.id.equals(row.id))).write(
          SyncOutboxCompanion(
            status: Value(SyncOutboxStatus.retryWait.code),
            attemptCount: Value(nextAttempt),
            nextRetryAt: Value(nextRetry),
            leaseToken: const Value(null),
            lastError: Value(errorMessage),
          ),
        );
      }
      await (_db.update(
        _db.syncCheckpoints,
      )..where((c) => c.id.equals(cpId))).write(
        SyncCheckpointsCompanion(
          lastAttemptedSyncAt: Value(localNow),
          lastSyncError: Value(errorMessage),
        ),
      );
    });
  }

  Future<void> _reverseRejectedSaleCustomerDueTx({
    required AuthenticatedStaffSession session,
    required String saleId,
    required String rejectionIdempKey,
    required String reason,
    required int nowMs,
  }) async {
    final sale = await (_db.select(
      _db.sales,
    )..where((s) => s.id.equals(saleId))).getSingleOrNull();
    if (sale == null || sale.duePaisa <= 0 || sale.customerId == null) {
      return;
    }

    final reversalKey = 'rej:$rejectionIdempKey:due';
    final already =
        await (_db.select(_db.customerLedgerEntries)..where(
              (e) =>
                  e.businessId.equals(session.business.id) &
                  e.idempotencyKey.equals(reversalKey),
            ))
            .getSingleOrNull();
    if (already != null) return;

    final cust = await (_db.select(
      _db.customers,
    )..where((c) => c.id.equals(sale.customerId!))).getSingleOrNull();
    if (cust == null) return;

    final newBal = cust.currentBalancePaisa - sale.duePaisa;
    await (_db.update(_db.customers)..where((c) => c.id.equals(cust.id))).write(
      CustomersCompanion(
        currentBalancePaisa: Value(newBal),
        updatedAt: Value(nowMs),
      ),
    );
    await _db
        .into(_db.customerLedgerEntries)
        .insert(
          CustomerLedgerEntriesCompanion.insert(
            id: _uuid.v7(),
            businessId: session.business.id,
            storeId: Value(sale.storeId),
            customerId: cust.id,
            entryType: CustomerLedgerEntryType.manualAdjustment.code,
            amountPaisa: -sale.duePaisa,
            balanceAfterPaisa: newBal,
            referenceType: const Value('sync_rejection'),
            referenceId: Value(saleId),
            notes: Value(
              'Sync rejection reversal (${sale.invoiceNumber}): $reason',
            ),
            actorUserId: session.staffUser.id,
            idempotencyKey: Value(reversalKey),
            createdAt: nowMs,
          ),
        );
  }

  Future<int> _reconcileBalancesFromSnapshotsTx({
    required AuthenticatedStaffSession session,
    required List<ServerStockSnapshot> snapshots,
    required String reconciliationTag,
    required String reasonNote,
    required Set<String> unAckedLockedKeys,
    required int nowMs,
  }) async {
    var changed = 0;
    for (final snap in snapshots) {
      final balKey = '${snap.storeId}|${snap.variantId}|${snap.batchKey}';
      if (unAckedLockedKeys.contains(balKey)) {
        continue;
      }

      final localBal =
          await (_db.select(_db.inventoryBalances)..where(
                (b) =>
                    b.businessId.equals(session.business.id) &
                    b.storeId.equals(snap.storeId) &
                    b.variantId.equals(snap.variantId) &
                    b.batchKey.equals(snap.batchKey),
              ))
              .getSingleOrNull();

      final localOnHand = localBal?.onHandQtyScaled ?? 0;
      final diff = snap.onHandQtyScaled - localOnHand;
      final metaChanged =
          localBal == null ||
          localBal.version != snap.version ||
          localBal.allocatedOfflineQtyScaled !=
              snap.allocatedOfflineQtyScaled ||
          localBal.avgCostPaisa != snap.avgCostPaisa ||
          diff != 0;

      if (!metaChanged) continue;
      changed++;

      if (localBal == null) {
        await _db
            .into(_db.inventoryBalances)
            .insert(
              InventoryBalancesCompanion.insert(
                id: _uuid.v7(),
                businessId: session.business.id,
                storeId: snap.storeId,
                variantId: snap.variantId,
                batchId: Value(snap.batchId),
                batchKey: Value(snap.batchKey),
                onHandQtyScaled: Value(snap.onHandQtyScaled),
                allocatedOfflineQtyScaled: Value(
                  snap.allocatedOfflineQtyScaled,
                ),
                avgCostPaisa: Value(snap.avgCostPaisa),
                version: Value(snap.version),
                updatedAt: snap.updatedAtMs,
              ),
            );
      } else {
        await (_db.update(
          _db.inventoryBalances,
        )..where((b) => b.id.equals(localBal.id))).write(
          InventoryBalancesCompanion(
            onHandQtyScaled: Value(snap.onHandQtyScaled),
            allocatedOfflineQtyScaled: Value(snap.allocatedOfflineQtyScaled),
            avgCostPaisa: Value(snap.avgCostPaisa),
            version: Value(snap.version),
            updatedAt: Value(snap.updatedAtMs),
          ),
        );
      }

      if (diff != 0) {
        final moveIdemp = '$reconciliationTag:$balKey';
        final existingMove =
            await (_db.select(_db.stockMovements)..where(
                  (m) =>
                      m.businessId.equals(session.business.id) &
                      m.idempotencyKey.equals(moveIdemp),
                ))
                .getSingleOrNull();
        if (existingMove == null) {
          final allStoreVariantBals =
              await (_db.select(_db.inventoryBalances)..where(
                    (b) =>
                        b.businessId.equals(session.business.id) &
                        b.storeId.equals(snap.storeId) &
                        b.variantId.equals(snap.variantId),
                  ))
                  .get();
          final totalStoreOnHand = allStoreVariantBals.fold<int>(
            0,
            (s, r) => s + r.onHandQtyScaled,
          );
          await _db
              .into(_db.stockMovements)
              .insert(
                StockMovementsCompanion.insert(
                  id: _uuid.v7(),
                  businessId: session.business.id,
                  storeId: snap.storeId,
                  deviceId: session.device.id,
                  variantId: snap.variantId,
                  batchId: Value(snap.batchId),
                  movementType: diff > 0
                      ? StockMovementType.adjustmentIn.code
                      : StockMovementType.adjustmentOut.code,
                  qtyDeltaScaled: diff,
                  inputQtyScaled: diff,
                  unitCostPaisa: Value(snap.avgCostPaisa),
                  balanceAfterScaled: totalStoreOnHand,
                  reasonCode: Value(StockAdjustmentReason.countCorrection.code),
                  reasonNote: Value(reasonNote),
                  referenceType: const Value('sync_reconciliation'),
                  referenceId: Value(reconciliationTag),
                  actorUserId: session.staffUser.id,
                  idempotencyKey: Value(moveIdemp),
                  createdAt: nowMs,
                ),
              );
        }
      }
    }
    return changed;
  }

  Future<void> _mirrorForeignConfirmedSaleTx({
    required String businessId,
    required SyncServerEventEntity event,
  }) async {
    final p = _safeDecodeMap(event.payloadJson);
    final saleId = p['sale_id'] as String? ?? event.entityId;
    final storeId = p['store_id'] as String? ?? event.storeId;
    if (storeId == null) return;

    final existingSale = await (_db.select(
      _db.sales,
    )..where((s) => s.id.equals(saleId))).getSingleOrNull();
    if (existingSale != null) return;

    final storeExists = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(storeId))).getSingleOrNull();
    if (storeExists == null) return;

    final customerIdRaw = p['customer_id'] as String?;
    String? validCustId;
    if (customerIdRaw != null) {
      final c = await (_db.select(
        _db.customers,
      )..where((c) => c.id.equals(customerIdRaw))).getSingleOrNull();
      validCustId = c?.id;
    }

    final idempKey = p['idempotency_key'] as String? ?? event.idempotencyKey;
    final dupIdemp =
        await (_db.select(_db.sales)..where(
              (s) =>
                  s.businessId.equals(businessId) &
                  s.idempotencyKey.equals(idempKey),
            ))
            .getSingleOrNull();
    if (dupIdemp != null) return;

    await _db
        .into(_db.sales)
        .insert(
          SalesCompanion.insert(
            id: saleId,
            businessId: businessId,
            storeId: storeId,
            deviceId: event.sourceDeviceId,
            cashierUserId:
                p['cashier_user_id'] as String? ?? event.sourceDeviceId,
            customerId: Value(validCustId),
            customerNameSnapshot: Value(p['customer_name_snapshot'] as String?),
            invoiceNumber: p['invoice_number'] as String? ?? 'SYNC-$saleId',
            status: Value(SaleStatus.completed.code),
            stockModeUsed:
                p['stock_mode_used'] as String? ??
                SaleStockModeUsed.onlineAtomic.code,
            syncState: Value(SaleSyncState.confirmedCloud.code),
            allocationEpochId: Value(p['allocation_epoch_id'] as String?),
            subtotalPaisa: (p['subtotal_paisa'] as num?)?.toInt() ?? 0,
            discountPaisa: Value((p['discount_paisa'] as num?)?.toInt() ?? 0),
            taxPaisa: Value((p['tax_paisa'] as num?)?.toInt() ?? 0),
            taxInclusive: Value(p['tax_inclusive'] as bool? ?? false),
            roundingPaisa: Value((p['rounding_paisa'] as num?)?.toInt() ?? 0),
            totalPaisa: (p['total_paisa'] as num?)?.toInt() ?? 0,
            paidPaisa: (p['paid_paisa'] as num?)?.toInt() ?? 0,
            duePaisa: Value((p['due_paisa'] as num?)?.toInt() ?? 0),
            changeGivenPaisa: Value(
              (p['change_given_paisa'] as num?)?.toInt() ?? 0,
            ),
            cogsTotalPaisa: Value(
              (p['cogs_total_paisa'] as num?)?.toInt() ?? 0,
            ),
            idempotencyKey: idempKey,
            soldAt:
                (p['sold_at_ms'] as num?)?.toInt() ?? event.serverCreatedAtMs,
            cloudConfirmedAt: Value(event.serverCreatedAtMs),
          ),
        );

    final rawItems = (p['items'] as List?) ?? const [];
    for (final rawLine in rawItems) {
      final line = (rawLine as Map).cast<String, dynamic>();
      final itemId = line['sale_item_id'] as String? ?? _uuid.v7();
      final vId = line['variant_id'] as String?;
      final pId = line['product_id'] as String?;
      final bId = line['batch_id'] as String?;
      final uId = line['unit_id'] as String?;
      final validVar = vId != null
          ? (await (_db.select(
              _db.productVariants,
            )..where((v) => v.id.equals(vId))).getSingleOrNull())?.id
          : null;
      final validProd = pId != null
          ? (await (_db.select(
              _db.products,
            )..where((pr) => pr.id.equals(pId))).getSingleOrNull())?.id
          : null;
      final validBatch = bId != null
          ? (await (_db.select(
              _db.productBatches,
            )..where((b) => b.id.equals(bId))).getSingleOrNull())?.id
          : null;
      final validUnit = uId != null
          ? (await (_db.select(
              _db.measureUnits,
            )..where((u) => u.id.equals(uId))).getSingleOrNull())?.id
          : null;

      await _db
          .into(_db.saleItems)
          .insert(
            SaleItemsCompanion.insert(
              id: itemId,
              businessId: businessId,
              saleId: saleId,
              productId: Value(validProd),
              variantId: Value(validVar),
              batchId: Value(validBatch),
              unitId: Value(validUnit),
              unitSymbolSnapshot: Value(
                line['unit_symbol'] as String? ?? 'pcs',
              ),
              isManualItem: Value(line['is_manual_item'] as bool? ?? false),
              skuSnapshot: Value(line['sku'] as String?),
              productNameSnapshot: line['product_name'] as String? ?? 'Item',
              variantNameSnapshot: Value(
                line['variant_name'] as String? ?? 'Default',
              ),
              qtyScaled: (line['qty_scaled'] as num?)?.toInt() ?? 0,
              baseQtyScaled: (line['base_qty_scaled'] as num?)?.toInt() ?? 0,
              unitMultiplierScaled: Value(
                (line['unit_multiplier_scaled'] as num?)?.toInt() ??
                    ScaledQty.scale,
              ),
              unitPricePaisa: (line['unit_price_paisa'] as num?)?.toInt() ?? 0,
              originalUnitPricePaisa:
                  (line['original_unit_price_paisa'] as num?)?.toInt() ?? 0,
              unitCostPaisa: Value(
                (line['unit_cost_paisa'] as num?)?.toInt() ?? 0,
              ),
              discountPaisa: Value(
                (line['discount_paisa'] as num?)?.toInt() ?? 0,
              ),
              taxRateBps: Value((line['tax_rate_bps'] as num?)?.toInt() ?? 0),
              taxPaisa: Value((line['tax_paisa'] as num?)?.toInt() ?? 0),
              lineTotalPaisa: (line['line_total_paisa'] as num?)?.toInt() ?? 0,
            ),
          );
    }

    final rawPays = (p['payments'] as List?) ?? const [];
    for (final rawPay in rawPays) {
      final pay = (rawPay as Map).cast<String, dynamic>();
      final amt = (pay['amount_paisa'] as num?)?.toInt() ?? 0;
      if (amt <= 0) continue;
      await _db
          .into(_db.salePayments)
          .insert(
            SalePaymentsCompanion.insert(
              id: _uuid.v7(),
              businessId: businessId,
              saleId: saleId,
              paymentMethod: pay['method'] as String? ?? 'cash',
              amountPaisa: amt,
              tenderedPaisa: amt,
              transactionRef: Value(pay['transaction_ref'] as String?),
              receivedAt: event.serverCreatedAtMs,
            ),
          );
    }
  }

  Set<String> _extractTouchedBalanceKeys(List<SyncOutboxData> rows) {
    final keys = <String>{};
    for (final r in rows) {
      final p = _safeDecodeMap(r.payloadJson);
      final storeId = p['store_id'] as String?;
      if (storeId != null && p['variant_id'] is String) {
        final vId = p['variant_id'] as String;
        final bKey =
            (p['batch_key'] as String?) ?? (p['batch_id'] as String? ?? '');
        keys.add('$storeId|$vId|$bKey');
      }
      if (storeId != null && p['items'] is List) {
        for (final rawLine in (p['items'] as List)) {
          if (rawLine is Map && rawLine['variant_id'] is String) {
            final vId = rawLine['variant_id'] as String;
            final bKey =
                (rawLine['batch_key'] as String?) ??
                (rawLine['batch_id'] as String? ?? '');
            keys.add('$storeId|$vId|$bKey');
          }
        }
      }
    }
    return keys;
  }

  Future<DeviceSyncOverview> getSyncOverview({
    required AuthenticatedStaffSession session,
    required bool isOnline,
    SyncConnectionStatus? connectionStatusOverride,
  }) async {
    final cp =
        await (_db.select(_db.syncCheckpoints)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.streamName.equals('business'),
            ))
            .getSingleOrNull();

    final rows =
        await (_db.select(_db.syncOutbox)..where(
              (o) =>
                  o.businessId.equals(session.business.id) &
                  o.deviceId.equals(session.device.id),
            ))
            .get();

    var pendingCount = 0;
    var inFlightCount = 0;
    var retryWaitCount = 0;
    var rejectedOrConflictCount = 0;
    for (final r in rows) {
      switch (SyncOutboxStatus.fromCode(r.status)) {
        case SyncOutboxStatus.pending:
          pendingCount++;
        case SyncOutboxStatus.inFlight:
          inFlightCount++;
        case SyncOutboxStatus.retryWait:
          retryWaitCount++;
        case SyncOutboxStatus.rejected:
        case SyncOutboxStatus.conflict:
          rejectedOrConflictCount++;
        case SyncOutboxStatus.acked:
          break;
      }
    }

    final unresolvedConflicts =
        await (_db.select(_db.syncConflicts)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.resolutionStatus.equals(
                    SyncConflictResolutionStatus.unresolved.code,
                  ),
            ))
            .get();

    final offsetMs = cp?.estimatedClockOffsetMs ?? 0;
    final status =
        connectionStatusOverride ??
        (!isOnline
            ? SyncConnectionStatus.offline
            : (retryWaitCount > 0 || (cp?.lastSyncError != null))
            ? SyncConnectionStatus.errorBackoff
            : SyncConnectionStatus.online);

    return DeviceSyncOverview(
      connectionStatus: status,
      isOnline: isOnline,
      deploymentMode: session.business.deploymentMode,
      pendingCount: pendingCount,
      inFlightCount: inFlightCount,
      retryWaitCount: retryWaitCount,
      rejectedOrConflictCount: rejectedOrConflictCount,
      unresolvedConflictCount: unresolvedConflicts.length,
      lastSuccessfulSyncAtMs: cp?.lastSuccessfulSyncAt,
      lastAttemptedSyncAtMs: cp?.lastAttemptedSyncAt,
      lastSyncedServerSeq: cp?.lastPulledServerSeq ?? 0,
      estimatedClockOffsetMs: offsetMs,
      isClockSkewed: SyncClockHelper.isSkewExcessive(offsetMs),
      lastError: cp?.lastSyncError,
    );
  }

  Future<List<SyncOutboxItemEntity>> listOutboxItems({
    required AuthenticatedStaffSession session,
    SyncOutboxStatus? statusFilter,
    int limit = 150,
  }) async {
    final rows =
        await (_db.select(_db.syncOutbox)
              ..where((o) {
                var pred = o.businessId.equals(session.business.id);
                if (statusFilter != null) {
                  pred = pred & o.status.equals(statusFilter.code);
                }
                return pred;
              })
              ..orderBy([
                (o) => OrderingTerm.desc(o.createdAt),
                (o) => OrderingTerm.desc(o.localSeq),
              ])
              ..limit(limit))
            .get();
    return rows.map(_mapOutboxRow).toList();
  }

  Future<List<SyncConflictRecordEntity>> listConflicts({
    required AuthenticatedStaffSession session,
    bool unresolvedOnly = false,
    int limit = 100,
  }) async {
    final rows =
        await (_db.select(_db.syncConflicts)
              ..where((c) {
                var pred = c.businessId.equals(session.business.id);
                if (unresolvedOnly) {
                  pred =
                      pred &
                      c.resolutionStatus.equals(
                        SyncConflictResolutionStatus.unresolved.code,
                      );
                }
                return pred;
              })
              ..orderBy([(c) => OrderingTerm.desc(c.createdAt)])
              ..limit(limit))
            .get();
    return rows
        .map(
          (r) => SyncConflictRecordEntity(
            id: r.id,
            businessId: r.businessId,
            storeId: r.storeId,
            deviceId: r.deviceId,
            outboxId: r.outboxId,
            operationType: r.operationType,
            entityType: r.entityType,
            entityId: r.entityId,
            idempotencyKey: r.idempotencyKey,
            conflictType: SyncConflictType.fromCode(r.conflictType),
            reason: r.reason,
            originalPayloadJson: r.originalPayloadJson,
            serverSnapshotJson: r.serverSnapshotJson,
            resolutionStatus: SyncConflictResolutionStatus.fromCode(
              r.resolutionStatus,
            ),
            resolvedByUserId: r.resolvedByUserId,
            resolutionNote: r.resolutionNote,
            resolvedAtMs: r.resolvedAt,
            createdAtMs: r.createdAt,
          ),
        )
        .toList();
  }

  Future<void> acknowledgeConflict({
    required AuthenticatedStaffSession session,
    required String conflictId,
    String? note,
  }) async {
    session.requirePermission(HishabPermission.inventoryAdjust);
    final row =
        await (_db.select(_db.syncConflicts)..where(
              (c) =>
                  c.id.equals(conflictId) &
                  c.businessId.equals(session.business.id),
            ))
            .getSingleOrNull();
    if (row == null) {
      throw const ValidationDomainException('Conflict record not found');
    }
    final nowMs = _clockUtcMs();
    await (_db.update(
      _db.syncConflicts,
    )..where((c) => c.id.equals(row.id))).write(
      SyncConflictsCompanion(
        resolutionStatus: Value(SyncConflictResolutionStatus.acknowledged.code),
        resolvedByUserId: Value(session.staffUser.id),
        resolutionNote: Value(
          note?.trim().isEmpty == true ? null : note?.trim(),
        ),
        resolvedAt: Value(nowMs),
      ),
    );
  }

  /// Verifies end-to-end cryptographic audit chain + algebraic stock ledger +
  /// sync outbox monotonicity + unresolved conflicts across the local database.
  Future<SyncIntegrityReport> verifyLocalIntegrity(
    AuthenticatedStaffSession session,
  ) async {
    final nowMs = _clockUtcMs();
    final auditRows =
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

    final auditRes = await _auditHashChain.verifyDeviceChain(
      auditRows
          .map(
            (r) => AuditLogEntity(
              id: r.id,
              businessId: r.businessId,
              storeId: r.storeId,
              deviceId: r.deviceId,
              actorUserId: r.actorUserId,
              actionCode: r.actionCode,
              entityType: r.entityType,
              entityId: r.entityId,
              beforeJson: r.beforeJson,
              afterJson: r.afterJson,
              reason: r.reason,
              prevHash: r.prevHash,
              entryHash: r.entryHash,
              createdAtMs: r.createdAt,
            ),
          )
          .toList(),
    );

    final balances = await (_db.select(
      _db.inventoryBalances,
    )..where((b) => b.businessId.equals(session.business.id))).get();
    final movements = await (_db.select(
      _db.stockMovements,
    )..where((m) => m.businessId.equals(session.business.id))).get();

    final sumByKey = <String, int>{};
    for (final m in movements) {
      final key = '${m.storeId}|${m.variantId}|${m.batchId ?? ''}';
      sumByKey[key] = (sumByKey[key] ?? 0) + m.qtyDeltaScaled;
    }

    final mismatches = <StockBalanceInvariantMismatch>[];
    for (final b in balances) {
      final key = '${b.storeId}|${b.variantId}|${b.batchId ?? ''}';
      final mvSum = sumByKey[key] ?? 0;
      if (mvSum != b.onHandQtyScaled) {
        mismatches.add(
          StockBalanceInvariantMismatch(
            storeId: b.storeId,
            variantId: b.variantId,
            batchId: b.batchId,
            balanceOnHandScaled: b.onHandQtyScaled,
            movementsSumScaled: mvSum,
          ),
        );
      }
    }

    final outboxRows =
        await (_db.select(_db.syncOutbox)
              ..where(
                (o) =>
                    o.businessId.equals(session.business.id) &
                    o.deviceId.equals(session.device.id),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.localSeq)]))
            .get();
    var monotonic = true;
    var lastSeq = 0;
    var pendingCount = 0;
    var rejectedCount = 0;
    for (final r in outboxRows) {
      if (r.localSeq <= lastSeq) {
        monotonic = false;
      }
      lastSeq = r.localSeq;
      final st = SyncOutboxStatus.fromCode(r.status);
      if (st.isQueuedOrRetrying) pendingCount++;
      if (st == SyncOutboxStatus.rejected || st == SyncOutboxStatus.conflict) {
        rejectedCount++;
      }
    }

    final unresolvedConflicts =
        await (_db.select(_db.syncConflicts)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.resolutionStatus.equals(
                    SyncConflictResolutionStatus.unresolved.code,
                  ),
            ))
            .get();

    return SyncIntegrityReport(
      auditChainValid: auditRes.isValid,
      auditChainCheckedCount: auditRes.checkedCount,
      auditChainFailureReason: auditRes.failureReason,
      stockLedgerValid: mismatches.isEmpty,
      checkedBalanceCount: balances.length,
      stockMismatches: mismatches,
      outboxMonotonicValid: monotonic,
      outboxTotalCount: outboxRows.length,
      pendingCount: pendingCount,
      rejectedCount: rejectedCount,
      unresolvedConflictsCount: unresolvedConflicts.length,
      checkedAtMs: nowMs,
    );
  }

  SyncOutboxItemEntity _mapOutboxRow(SyncOutboxData row) {
    final rawVers = row.expectedVersionsJson != null
        ? _safeDecodeMap(row.expectedVersionsJson!)
        : const <String, Object?>{};
    return SyncOutboxItemEntity(
      id: row.id,
      businessId: row.businessId,
      deviceId: row.deviceId,
      localSeq: row.localSeq,
      operationType: row.operationType,
      entityType: row.entityType,
      entityId: row.entityId,
      idempotencyKey: row.idempotencyKey,
      payload: _safeDecodeMap(row.payloadJson),
      expectedVersions: rawVers.map(
        (k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0),
      ),
      status: SyncOutboxStatus.fromCode(row.status),
      attemptCount: row.attemptCount,
      nextRetryAtMs: row.nextRetryAt,
      lastError: row.lastError,
      leaseToken: row.leaseToken,
      clientTimestampMs: row.clientTimestampMs,
      createdAtMs: row.createdAt,
      ackedAtMs: row.ackedAt,
    );
  }

  Map<String, Object?> _safeDecodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
    } on Object catch (_) {}
    return const <String, Object?>{};
  }
}
