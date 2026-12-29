import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/reporting_models.dart';
import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../core/state/sync_providers.dart';
import '../../../data/local/repositories/reporting_analytics_repository.dart';
import '../domain/dashboard_mock_models.dart';

final pendingOutboxCountProvider = FutureProvider<int>((ref) async {
  final businessId = ref.watch(
    appSessionProvider.select((s) => s.activeSession?.business.id),
  );
  ref.watch(syncRuntimeProvider);
  if (businessId == null) {
    return 0;
  }
  final repo = await ref.watch(tenancyAuthRepositoryProvider.future);
  final pending = await repo.listPendingOutbox(businessId);
  return pending.length;
});

enum DashboardPeriodPreset {
  allTime('All Time'),
  today('Today'),
  last7Days('Last 7 Days'),
  thisMonth('This Month');

  const DashboardPeriodPreset(this.label);
  final String label;
}

class DashboardFilterState {
  const DashboardFilterState({
    this.previewMode = DashboardPreviewMode.data,
    this.searchQuery = '',
    this.periodPreset = DashboardPeriodPreset.allTime,
    this.selectedStoreId,
    this.consolidatedAllStores = true,
  });

  final DashboardPreviewMode previewMode;
  final String searchQuery;
  final DashboardPeriodPreset periodPreset;
  final String? selectedStoreId;
  final bool consolidatedAllStores;

  DashboardFilterState copyWith({
    DashboardPreviewMode? previewMode,
    String? searchQuery,
    DashboardPeriodPreset? periodPreset,
    String? selectedStoreId,
    bool clearSelectedStore = false,
    bool? consolidatedAllStores,
  }) {
    return DashboardFilterState(
      previewMode: previewMode ?? this.previewMode,
      searchQuery: searchQuery ?? this.searchQuery,
      periodPreset: periodPreset ?? this.periodPreset,
      selectedStoreId: clearSelectedStore
          ? null
          : (selectedStoreId ?? this.selectedStoreId),
      consolidatedAllStores:
          consolidatedAllStores ?? this.consolidatedAllStores,
    );
  }
}

class DashboardFilterNotifier extends Notifier<DashboardFilterState> {
  @override
  DashboardFilterState build() => const DashboardFilterState();

  void setPreviewMode(DashboardPreviewMode mode) {
    state = state.copyWith(previewMode: mode);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setPeriodPreset(DashboardPeriodPreset preset) {
    state = state.copyWith(periodPreset: preset);
  }

  void setStoreScope({String? storeId, required bool consolidatedAll}) {
    if (consolidatedAll) {
      state = state.copyWith(
        clearSelectedStore: true,
        consolidatedAllStores: true,
      );
    } else {
      state = state.copyWith(
        selectedStoreId: storeId,
        consolidatedAllStores: false,
      );
    }
  }
}

final dashboardFilterProvider =
    NotifierProvider<DashboardFilterNotifier, DashboardFilterState>(
      DashboardFilterNotifier.new,
    );

class DashboardController extends AsyncNotifier<DashboardSnapshot> {
  (int? fromMs, int? toMs) _resolveRange(DashboardPeriodPreset preset) {
    final nowLocal = DateTime.now();
    return switch (preset) {
      DashboardPeriodPreset.allTime => (null, null),
      DashboardPeriodPreset.today => (
        DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day,
        ).toUtc().millisecondsSinceEpoch,
        nowLocal.toUtc().millisecondsSinceEpoch,
      ),
      DashboardPeriodPreset.last7Days => (
        nowLocal
            .subtract(const Duration(days: 7))
            .toUtc()
            .millisecondsSinceEpoch,
        nowLocal.toUtc().millisecondsSinceEpoch,
      ),
      DashboardPeriodPreset.thisMonth => (
        DateTime(
          nowLocal.year,
          nowLocal.month,
          1,
        ).toUtc().millisecondsSinceEpoch,
        nowLocal.toUtc().millisecondsSinceEpoch,
      ),
    };
  }

  Future<DashboardSnapshot> _fetchSnapshot() async {
    final session = ref.watch(appSessionProvider).activeSession;
    final filter = ref.watch(dashboardFilterProvider);
    ref.watch(syncRuntimeProvider.select((r) => r.syncRevision));

    if (filter.previewMode == DashboardPreviewMode.error) {
      throw StateError('Simulated dashboard error state');
    }

    if (session == null) {
      return const DashboardSnapshot(
        workspaceRole: DashboardWorkspaceRole.cashier,
        activeStoreId: null,
        activeStoreName: '',
        isConsolidatedAllStores: false,
        salesCount: 0,
        totalBilledInclTaxPaisa: 0,
        netRevenueExTaxPaisa: 0,
        averageTicketPaisa: 0,
        lowStockCount: 0,
        expiryAlertCount: 0,
        pendingSyncOutboxCount: 0,
        unresolvedConflictsCount: 0,
        openShiftsCount: 0,
        paymentMix: [],
        storeBreakdown: [],
        bestMovers: [],
        slowMovers: [],
        lowStockAlerts: [],
        expiryAlerts: [],
        recentSales: [],
        recentActivity: [],
      );
    }

    if (filter.previewMode == DashboardPreviewMode.empty) {
      return DashboardSnapshot(
        workspaceRole: ReportingAnalyticsRepository.resolveWorkspaceRole(
          session,
        ),
        activeStoreId: session.activeStore.id,
        activeStoreName: session.activeStore.name,
        isConsolidatedAllStores: false,
        salesCount: 0,
        totalBilledInclTaxPaisa: 0,
        netRevenueExTaxPaisa: 0,
        averageTicketPaisa: 0,
        lowStockCount: 0,
        expiryAlertCount: 0,
        pendingSyncOutboxCount: 0,
        unresolvedConflictsCount: 0,
        openShiftsCount: 0,
        paymentMix: const [],
        storeBreakdown: const [],
        bestMovers: const [],
        slowMovers: const [],
        lowStockAlerts: const [],
        expiryAlerts: const [],
        recentSales: const [],
        recentActivity: const [],
      );
    }

    final reporting = await ref.watch(
      reportingAnalyticsRepositoryProvider.future,
    );
    final (fromMs, toMs) = _resolveRange(filter.periodPreset);
    final storeId =
        filter.consolidatedAllStores &&
            ReportingAnalyticsRepository.hasBusinessWideStoreScope(session)
        ? null
        : (filter.selectedStoreId ?? session.activeStore.id);

    return reporting.getDashboardSnapshot(
      session: session,
      storeId: storeId,
      fromMs: fromMs,
      toMs: toMs,
    );
  }

  @override
  Future<DashboardSnapshot> build() => _fetchSnapshot();

  Future<void> reload() async {
    ref
        .read(dashboardFilterProvider.notifier)
        .setPreviewMode(DashboardPreviewMode.data);
    ref.invalidateSelf();
  }
}

final dashboardControllerProvider =
    AsyncNotifierProvider<DashboardController, DashboardSnapshot>(
      DashboardController.new,
    );
