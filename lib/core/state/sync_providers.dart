import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/sync/local_sync_engine.dart';
import '../../data/sync/sync_transport.dart';
import '../domain/sync_models.dart';
import '../domain/value_objects.dart';
import 'app_database_provider.dart';
import 'app_session_provider.dart';

/// Optional overridable transport provider (defaults to null in pure local-only
/// mode unless an HTTP endpoint URL or test server transport is supplied).
final syncTransportProvider = Provider<SyncTransportPort?>((ref) {
  final endpoint = ref.watch(
    appSessionProvider.select((s) => s.activeSession?.business),
  );
  if (endpoint?.deploymentMode == DeploymentMode.cloudSynced) {
    return null;
  }
  return null;
});

final localSyncEngineProvider = FutureProvider<LocalSyncEngine>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final transport = ref.watch(syncTransportProvider);
  return LocalSyncEngine(db: db, transport: transport);
});

/// Reactive connectivity & sync runtime state across POS, Dashboard, Settings, and Reports.
@immutable
class SyncRuntimeState {
  const SyncRuntimeState({
    this.isOnline = true,
    this.isSyncing = false,
    this.syncRevision = 0,
    this.lastRunResult,
    this.lastError,
  });

  final bool isOnline;
  final bool isSyncing;
  final int syncRevision;
  final SyncRunResult? lastRunResult;
  final String? lastError;

  SyncConnectionStatus effectiveStatus(DeviceSyncOverview? overview) {
    if (!isOnline) return SyncConnectionStatus.offline;
    if (isSyncing) return SyncConnectionStatus.syncing;
    if (overview != null &&
        (overview.retryWaitCount > 0 || overview.lastError != null)) {
      return SyncConnectionStatus.errorBackoff;
    }
    return SyncConnectionStatus.online;
  }

  SyncRuntimeState copyWith({
    bool? isOnline,
    bool? isSyncing,
    int? syncRevision,
    SyncRunResult? lastRunResult,
    bool clearLastError = false,
    String? lastError,
  }) {
    return SyncRuntimeState(
      isOnline: isOnline ?? this.isOnline,
      isSyncing: isSyncing ?? this.isSyncing,
      syncRevision: syncRevision ?? this.syncRevision,
      lastRunResult: lastRunResult ?? this.lastRunResult,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}

class SyncRuntimeNotifier extends Notifier<SyncRuntimeState> {
  @override
  SyncRuntimeState build() => const SyncRuntimeState(isOnline: true);

  void setOnline(bool online) {
    state = state.copyWith(
      isOnline: online,
      syncRevision: state.syncRevision + 1,
      clearLastError: online,
    );
  }

  /// Signals downstream outbox/overview/conflict providers to re-query cleanly
  /// after a local transaction without creating Riverpod dependency cycles.
  void notifyLocalOutboxChanged() {
    state = state.copyWith(syncRevision: state.syncRevision + 1);
  }

  Future<SyncRunResult?> syncNow({bool forceRetryImmediately = true}) async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return null;
    if (state.isSyncing) return null;

    state = state.copyWith(isSyncing: true, clearLastError: true);
    try {
      final engine = await resolveRefProviderFuture(
        ref,
        localSyncEngineProvider,
      );
      final result = await engine.syncNow(
        session: session,
        isOnline: state.isOnline,
        forceRetryImmediately: forceRetryImmediately,
      );
      state = state.copyWith(
        isSyncing: false,
        syncRevision: state.syncRevision + 1,
        lastRunResult: result,
        lastError: result.errorMessage,
      );
      return result;
    } on Object catch (e) {
      state = state.copyWith(
        isSyncing: false,
        syncRevision: state.syncRevision + 1,
        lastError: e.toString(),
      );
      return null;
    }
  }
}

final syncRuntimeProvider =
    NotifierProvider<SyncRuntimeNotifier, SyncRuntimeState>(
      SyncRuntimeNotifier.new,
    );

final syncOverviewProvider = FutureProvider<DeviceSyncOverview?>((ref) async {
  final session = ref.watch(appSessionProvider.select((s) => s.activeSession));
  final runtime = ref.watch(syncRuntimeProvider);
  if (session == null) return null;
  final engine = await ref.watch(localSyncEngineProvider.future);
  return engine.getSyncOverview(
    session: session,
    isOnline: runtime.isOnline,
    connectionStatusOverride: runtime.effectiveStatus(null),
  );
});

final syncOutboxListProvider = FutureProvider<List<SyncOutboxItemEntity>>((
  ref,
) async {
  final session = ref.watch(appSessionProvider.select((s) => s.activeSession));
  ref.watch(syncRuntimeProvider);
  if (session == null) return const <SyncOutboxItemEntity>[];
  final engine = await ref.watch(localSyncEngineProvider.future);
  return engine.listOutboxItems(session: session);
});

final syncConflictsProvider = FutureProvider<List<SyncConflictRecordEntity>>((
  ref,
) async {
  final session = ref.watch(appSessionProvider.select((s) => s.activeSession));
  ref.watch(syncRuntimeProvider);
  if (session == null) return const <SyncConflictRecordEntity>[];
  final engine = await ref.watch(localSyncEngineProvider.future);
  return engine.listConflicts(session: session);
});
