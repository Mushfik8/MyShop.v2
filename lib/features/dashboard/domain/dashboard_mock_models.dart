import 'package:material_ui/material_ui.dart';

enum MockStoreId { dhanmondi, mirpur, chattogram }

enum DashboardPreviewMode { data, loading, empty, error }

enum MockSyncBadgeKind { localOnly, pendingSync, confirmed, conflict }

@immutable
class MockPaymentShare {
  const MockPaymentShare({
    required this.channelKey,
    required this.amountBdt,
    required this.ratio,
  });

  final String channelKey;
  final double amountBdt;
  final double ratio;
}

@immutable
class MockTransactionRow {
  const MockTransactionRow({
    required this.invoiceNo,
    required this.customerName,
    required this.storeName,
    required this.methodKey,
    required this.amountBdt,
    required this.syncStatus,
    required this.timeLabel,
  });

  final String invoiceNo;
  final String customerName;
  final String storeName;
  final String methodKey;
  final double amountBdt;
  final MockSyncBadgeKind syncStatus;
  final String timeLabel;
}

@immutable
class MockStockAlertRow {
  const MockStockAlertRow({
    required this.sku,
    required this.productName,
    required this.categoryKey,
    required this.onHandLabel,
    required this.thresholdLabel,
    required this.isCritical,
  });

  final String sku;
  final String productName;
  final String categoryKey;
  final String onHandLabel;
  final String thresholdLabel;
  final bool isCritical;
}

@immutable
class MockDashboardData {
  const MockDashboardData({
    required this.storeId,
    required this.todaySalesBdt,
    required this.invoiceCount,
    required this.lowStockCount,
    required this.pendingDueBdt,
    required this.paymentMix,
    required this.recentTransactions,
    required this.stockAlerts,
  });

  final MockStoreId storeId;
  final double todaySalesBdt;
  final int invoiceCount;
  final int lowStockCount;
  final double pendingDueBdt;
  final List<MockPaymentShare> paymentMix;
  final List<MockTransactionRow> recentTransactions;
  final List<MockStockAlertRow> stockAlerts;
}
