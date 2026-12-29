import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../core/state/sync_providers.dart';
import '../data/mock_dashboard_repository.dart';
import '../domain/dashboard_mock_models.dart';

final mockDashboardRepositoryProvider = Provider<MockDashboardRepository>(
  (ref) => const MockDashboardRepository(),
);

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

class DashboardFilterState {
  const DashboardFilterState({
    this.previewMode = DashboardPreviewMode.data,
    this.searchQuery = '',
  });

  final DashboardPreviewMode previewMode;
  final String searchQuery;

  DashboardFilterState copyWith({
    DashboardPreviewMode? previewMode,
    String? searchQuery,
  }) {
    return DashboardFilterState(
      previewMode: previewMode ?? this.previewMode,
      searchQuery: searchQuery ?? this.searchQuery,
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
}

final dashboardFilterProvider =
    NotifierProvider<DashboardFilterNotifier, DashboardFilterState>(
      DashboardFilterNotifier.new,
    );

class DashboardController extends AsyncNotifier<MockDashboardData> {
  MockStoreId _mapActiveStoreToMock(String? storeCode) {
    final upper = (storeCode ?? '').toUpperCase();
    if (upper.contains('MRP') || upper.contains('MIRPUR')) {
      return MockStoreId.mirpur;
    }
    if (upper.contains('CTG') || upper.contains('CHAT')) {
      return MockStoreId.chattogram;
    }
    return MockStoreId.dhanmondi;
  }

  @override
  Future<MockDashboardData> build() async {
    final storeCode = ref.watch(
      appSessionProvider.select(
        (session) => session.activeSession?.activeStore.code,
      ),
    );
    final mockStoreId = _mapActiveStoreToMock(storeCode);
    final previewMode = ref.watch(
      dashboardFilterProvider.select((filter) => filter.previewMode),
    );

    if (previewMode == DashboardPreviewMode.error) {
      throw StateError('Simulated dashboard error state');
    }

    final repo = ref.watch(mockDashboardRepositoryProvider);
    final data = await repo.fetchMockSummary(storeId: mockStoreId);

    if (previewMode == DashboardPreviewMode.empty) {
      return MockDashboardData(
        storeId: mockStoreId,
        todaySalesBdt: 0,
        invoiceCount: 0,
        lowStockCount: 0,
        pendingDueBdt: 0,
        paymentMix: const <MockPaymentShare>[],
        recentTransactions: const <MockTransactionRow>[],
        stockAlerts: const <MockStockAlertRow>[],
      );
    }

    return data;
  }

  Future<void> reload() async {
    ref
        .read(dashboardFilterProvider.notifier)
        .setPreviewMode(DashboardPreviewMode.data);
    state = const AsyncLoading<MockDashboardData>();
    final storeCode = ref
        .read(appSessionProvider)
        .activeSession
        ?.activeStore
        .code;
    final mockStoreId = _mapActiveStoreToMock(storeCode);
    final repo = ref.read(mockDashboardRepositoryProvider);
    state = await AsyncValue.guard<MockDashboardData>(
      () => repo.fetchMockSummary(
        storeId: mockStoreId,
        delay: const Duration(milliseconds: 220),
      ),
    );
  }
}

final dashboardControllerProvider =
    AsyncNotifierProvider<DashboardController, MockDashboardData>(
      DashboardController.new,
    );
