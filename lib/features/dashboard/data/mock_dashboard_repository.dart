import '../domain/dashboard_mock_models.dart';

/// Deterministic mock fixture repository for the Milestone 1 Dashboard UI
/// foundation. Never connected to production storage or cloud endpoints.
class MockDashboardRepository {
  const MockDashboardRepository();

  Future<MockDashboardData> fetchMockSummary({
    required MockStoreId storeId,
    Duration delay = Duration.zero,
  }) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }

    return switch (storeId) {
      MockStoreId.dhanmondi => const MockDashboardData(
        storeId: MockStoreId.dhanmondi,
        todaySalesBdt: 85240.00,
        invoiceCount: 84,
        lowStockCount: 4,
        pendingDueBdt: 18450.00,
        paymentMix: <MockPaymentShare>[
          MockPaymentShare(
            channelKey: 'cash',
            amountBdt: 46880.00,
            ratio: 0.55,
          ),
          MockPaymentShare(
            channelKey: 'bkash',
            amountBdt: 21310.00,
            ratio: 0.25,
          ),
          MockPaymentShare(
            channelKey: 'card',
            amountBdt: 10230.00,
            ratio: 0.12,
          ),
          MockPaymentShare(channelKey: 'due', amountBdt: 6820.00, ratio: 0.08),
        ],
        recentTransactions: <MockTransactionRow>[
          MockTransactionRow(
            invoiceNo: 'DHN-20261229-0084',
            customerName: 'Rahim Uddin',
            storeName: 'Dhanmondi',
            methodKey: 'bkash',
            amountBdt: 2450.00,
            syncStatus: MockSyncBadgeKind.confirmed,
            timeLabel: '12:42 PM',
          ),
          MockTransactionRow(
            invoiceNo: 'DHN-20261229-0083',
            customerName: 'Walk-in Customer',
            storeName: 'Dhanmondi',
            methodKey: 'cash',
            amountBdt: 680.50,
            syncStatus: MockSyncBadgeKind.localOnly,
            timeLabel: '12:31 PM',
          ),
          MockTransactionRow(
            invoiceNo: 'DHN-20261229-0082',
            customerName: 'Nusrat Jahan',
            storeName: 'Dhanmondi',
            methodKey: 'due',
            amountBdt: 3120.00,
            syncStatus: MockSyncBadgeKind.pendingSync,
            timeLabel: '12:14 PM',
          ),
          MockTransactionRow(
            invoiceNo: 'DHN-20261229-0081',
            customerName: 'Karim Enterprise',
            storeName: 'Dhanmondi',
            methodKey: 'card',
            amountBdt: 5890.00,
            syncStatus: MockSyncBadgeKind.confirmed,
            timeLabel: '11:55 AM',
          ),
          MockTransactionRow(
            invoiceNo: 'DHN-20261229-0080',
            customerName: 'Farhana Akter',
            storeName: 'Dhanmondi',
            methodKey: 'bkash',
            amountBdt: 1140.00,
            syncStatus: MockSyncBadgeKind.conflict,
            timeLabel: '11:28 AM',
          ),
        ],
        stockAlerts: <MockStockAlertRow>[
          MockStockAlertRow(
            sku: 'PHM-1042',
            productName: 'Napa Extra 500mg (10s Strip)',
            categoryKey: 'pharmacy',
            onHandLabel: '6 strips',
            thresholdLabel: '25 strips',
            isCritical: true,
          ),
          MockStockAlertRow(
            sku: 'GRC-0218',
            productName: 'Rupchanda Soyabean Oil 5L',
            categoryKey: 'grocery',
            onHandLabel: '4 jars',
            thresholdLabel: '12 jars',
            isCritical: true,
          ),
          MockStockAlertRow(
            sku: 'ELC-0891',
            productName: 'Anker USB-C 20W Fast Adapter',
            categoryKey: 'electronics',
            onHandLabel: '3 pcs',
            thresholdLabel: '8 pcs',
            isCritical: false,
          ),
          MockStockAlertRow(
            sku: 'CLH-0405',
            productName: 'Aarong Cotton Panjabi (L / White)',
            categoryKey: 'clothing',
            onHandLabel: '5 pcs',
            thresholdLabel: '10 pcs',
            isCritical: false,
          ),
        ],
      ),
      MockStoreId.mirpur => const MockDashboardData(
        storeId: MockStoreId.mirpur,
        todaySalesBdt: 54180.00,
        invoiceCount: 61,
        lowStockCount: 3,
        pendingDueBdt: 11200.00,
        paymentMix: <MockPaymentShare>[
          MockPaymentShare(
            channelKey: 'cash',
            amountBdt: 33590.00,
            ratio: 0.62,
          ),
          MockPaymentShare(
            channelKey: 'bkash',
            amountBdt: 13005.00,
            ratio: 0.24,
          ),
          MockPaymentShare(channelKey: 'card', amountBdt: 4335.00, ratio: 0.08),
          MockPaymentShare(channelKey: 'due', amountBdt: 3250.00, ratio: 0.06),
        ],
        recentTransactions: <MockTransactionRow>[
          MockTransactionRow(
            invoiceNo: 'MRP-20261229-0061',
            customerName: 'Tareq Mahmud',
            storeName: 'Mirpur-10',
            methodKey: 'cash',
            amountBdt: 1420.00,
            syncStatus: MockSyncBadgeKind.pendingSync,
            timeLabel: '12:38 PM',
          ),
          MockTransactionRow(
            invoiceNo: 'MRP-20261229-0060',
            customerName: 'Walk-in Customer',
            storeName: 'Mirpur-10',
            methodKey: 'bkash',
            amountBdt: 920.00,
            syncStatus: MockSyncBadgeKind.confirmed,
            timeLabel: '12:09 PM',
          ),
          MockTransactionRow(
            invoiceNo: 'MRP-20261229-0059',
            customerName: 'Salma Begum',
            storeName: 'Mirpur-10',
            methodKey: 'due',
            amountBdt: 1850.00,
            syncStatus: MockSyncBadgeKind.localOnly,
            timeLabel: '11:46 AM',
          ),
        ],
        stockAlerts: <MockStockAlertRow>[
          MockStockAlertRow(
            sku: 'GRC-0109',
            productName: 'Miniket Rice Premium (25kg Bag)',
            categoryKey: 'grocery',
            onHandLabel: '2 bags',
            thresholdLabel: '10 bags',
            isCritical: true,
          ),
          MockStockAlertRow(
            sku: 'PHM-1104',
            productName: 'Seclo 20mg Capsule (10s Strip)',
            categoryKey: 'pharmacy',
            onHandLabel: '11 strips',
            thresholdLabel: '30 strips',
            isCritical: false,
          ),
        ],
      ),
      MockStoreId.chattogram => const MockDashboardData(
        storeId: MockStoreId.chattogram,
        todaySalesBdt: 67910.00,
        invoiceCount: 52,
        lowStockCount: 2,
        pendingDueBdt: 9400.00,
        paymentMix: <MockPaymentShare>[
          MockPaymentShare(
            channelKey: 'cash',
            amountBdt: 33955.00,
            ratio: 0.50,
          ),
          MockPaymentShare(
            channelKey: 'bkash',
            amountBdt: 20373.00,
            ratio: 0.30,
          ),
          MockPaymentShare(channelKey: 'card', amountBdt: 9507.00, ratio: 0.14),
          MockPaymentShare(channelKey: 'due', amountBdt: 4075.00, ratio: 0.06),
        ],
        recentTransactions: <MockTransactionRow>[
          MockTransactionRow(
            invoiceNo: 'CTG-20261229-0052',
            customerName: 'Jubayer Chowdhury',
            storeName: 'Chattogram',
            methodKey: 'card',
            amountBdt: 4750.00,
            syncStatus: MockSyncBadgeKind.confirmed,
            timeLabel: '12:40 PM',
          ),
          MockTransactionRow(
            invoiceNo: 'CTG-20261229-0051',
            customerName: 'Walk-in Customer',
            storeName: 'Chattogram',
            methodKey: 'cash',
            amountBdt: 830.00,
            syncStatus: MockSyncBadgeKind.confirmed,
            timeLabel: '12:04 PM',
          ),
        ],
        stockAlerts: <MockStockAlertRow>[
          MockStockAlertRow(
            sku: 'ELC-0520',
            productName: 'Logitech M185 Wireless Mouse',
            categoryKey: 'electronics',
            onHandLabel: '2 pcs',
            thresholdLabel: '8 pcs',
            isCritical: true,
          ),
        ],
      ),
    };
  }
}
