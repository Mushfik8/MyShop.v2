import 'catalog_inventory_models.dart';
import 'finance_models.dart';
import 'pos_models.dart';

/// Determines which tailored dashboard workspace is rendered to the active user.
enum DashboardWorkspaceRole {
  owner('owner', 'Owner Dashboard'),
  manager('manager', 'Manager Dashboard'),
  cashier('cashier', 'Cashier Counter Interface');

  const DashboardWorkspaceRole(this.code, this.displayTitle);
  final String code;
  final String displayTitle;
}

/// Velocity classification for Best vs Slow-Moving product analysis.
enum ProductVelocityCategory {
  best('best', 'Best Moving'),
  steady('steady', 'Steady'),
  slow('slow', 'Slow Moving');

  const ProductVelocityCategory(this.code, this.displayName);
  final String code;
  final String displayName;
}

class PaymentMethodSummary {
  const PaymentMethodSummary({
    required this.method,
    required this.inflowPaisa,
    required this.outflowPaisa,
    required this.netPaisa,
    required this.transactionCount,
  });

  final PosPaymentMethod method;
  final int inflowPaisa;
  final int outflowPaisa;
  final int netPaisa;
  final int transactionCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'method': method.code,
    'inflowPaisa': inflowPaisa,
    'outflowPaisa': outflowPaisa,
    'netPaisa': netPaisa,
    'transactionCount': transactionCount,
  };

  factory PaymentMethodSummary.fromJson(Map<String, dynamic> json) {
    return PaymentMethodSummary(
      method: PosPaymentMethod.fromCode(json['method'] as String? ?? 'cash'),
      inflowPaisa: (json['inflowPaisa'] as num?)?.toInt() ?? 0,
      outflowPaisa: (json['outflowPaisa'] as num?)?.toInt() ?? 0,
      netPaisa: (json['netPaisa'] as num?)?.toInt() ?? 0,
      transactionCount: (json['transactionCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class StorePerformanceRow {
  const StorePerformanceRow({
    required this.storeId,
    required this.storeName,
    required this.storeCode,
    required this.salesCount,
    required this.returnsCount,
    required this.grossBilledPaisa,
    required this.netRevenueExTaxPaisa,
    this.cogsPaisa,
    this.grossProfitPaisa,
    this.operatingExpensesPaisa,
    this.netProfitPaisa,
    this.inventoryCostValuationPaisa,
    required this.openShiftsCount,
    required this.lowStockCount,
  });

  final String storeId;
  final String storeName;
  final String storeCode;
  final int salesCount;
  final int returnsCount;
  final int grossBilledPaisa;
  final int netRevenueExTaxPaisa;

  /// Null when caller lacks `catalog.view_cost` / `report.profit_margin`.
  final int? cogsPaisa;
  final int? grossProfitPaisa;
  final int? operatingExpensesPaisa;
  final int? netProfitPaisa;
  final int? inventoryCostValuationPaisa;

  final int openShiftsCount;
  final int lowStockCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'storeId': storeId,
    'storeName': storeName,
    'storeCode': storeCode,
    'salesCount': salesCount,
    'returnsCount': returnsCount,
    'grossBilledPaisa': grossBilledPaisa,
    'netRevenueExTaxPaisa': netRevenueExTaxPaisa,
    'cogsPaisa': cogsPaisa,
    'grossProfitPaisa': grossProfitPaisa,
    'operatingExpensesPaisa': operatingExpensesPaisa,
    'netProfitPaisa': netProfitPaisa,
    'inventoryCostValuationPaisa': inventoryCostValuationPaisa,
    'openShiftsCount': openShiftsCount,
    'lowStockCount': lowStockCount,
  };

  factory StorePerformanceRow.fromJson(Map<String, dynamic> json) {
    return StorePerformanceRow(
      storeId: json['storeId'] as String,
      storeName: json['storeName'] as String,
      storeCode: json['storeCode'] as String,
      salesCount: (json['salesCount'] as num?)?.toInt() ?? 0,
      returnsCount: (json['returnsCount'] as num?)?.toInt() ?? 0,
      grossBilledPaisa: (json['grossBilledPaisa'] as num?)?.toInt() ?? 0,
      netRevenueExTaxPaisa:
          (json['netRevenueExTaxPaisa'] as num?)?.toInt() ?? 0,
      cogsPaisa: (json['cogsPaisa'] as num?)?.toInt(),
      grossProfitPaisa: (json['grossProfitPaisa'] as num?)?.toInt(),
      operatingExpensesPaisa: (json['operatingExpensesPaisa'] as num?)?.toInt(),
      netProfitPaisa: (json['netProfitPaisa'] as num?)?.toInt(),
      inventoryCostValuationPaisa: (json['inventoryCostValuationPaisa'] as num?)
          ?.toInt(),
      openShiftsCount: (json['openShiftsCount'] as num?)?.toInt() ?? 0,
      lowStockCount: (json['lowStockCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ConsolidatedBusinessReport {
  const ConsolidatedBusinessReport({
    required this.fromMs,
    required this.toMs,
    required this.storeCount,
    required this.stores,
    required this.pnl,
    required this.totalSalesCount,
    required this.totalReturnsCount,
    required this.totalPurchasesCount,
    required this.totalPurchasesPaisa,
    required this.totalInventoryCostValuationPaisa,
    required this.paymentBreakdown,
  });

  final int fromMs;
  final int toMs;
  final int storeCount;
  final List<StorePerformanceRow> stores;
  final ProfitAndLossReport pnl;
  final int totalSalesCount;
  final int totalReturnsCount;
  final int totalPurchasesCount;
  final int totalPurchasesPaisa;
  final int totalInventoryCostValuationPaisa;
  final List<PaymentMethodSummary> paymentBreakdown;
}

class ProductPerformanceRow {
  const ProductPerformanceRow({
    required this.productId,
    required this.variantId,
    required this.productName,
    required this.variantName,
    required this.sku,
    required this.categoryName,
    required this.unitSymbol,
    required this.unitsSoldScaled,
    required this.unitsReturnedScaled,
    required this.netUnitsSoldScaled,
    required this.currentOnHandScaled,
    required this.grossSalesExTaxPaisa,
    required this.returnsExTaxPaisa,
    required this.netRevenueExTaxPaisa,
    this.cogsPaisa,
    this.grossProfitPaisa,
    this.marginBps,
    required this.velocityCategory,
  });

  final String productId;
  final String variantId;
  final String productName;
  final String variantName;
  final String sku;
  final String categoryName;
  final String unitSymbol;
  final int unitsSoldScaled;
  final int unitsReturnedScaled;
  final int netUnitsSoldScaled;
  final int currentOnHandScaled;
  final int grossSalesExTaxPaisa;
  final int returnsExTaxPaisa;
  final int netRevenueExTaxPaisa;

  /// Null when caller does not hold `report.profit_margin` + `catalog.view_cost`.
  final int? cogsPaisa;
  final int? grossProfitPaisa;
  final int? marginBps;
  final ProductVelocityCategory velocityCategory;
}

class ProductPerformanceReport {
  const ProductPerformanceReport({
    required this.fromMs,
    required this.toMs,
    required this.storeId,
    required this.totalProductsEvaluated,
    required this.bestMovingProducts,
    required this.slowMovingProducts,
    required this.allProductPerformance,
    required this.totalNetUnitsSoldScaled,
    required this.totalNetRevenueExTaxPaisa,
    this.totalCogsPaisa,
    this.totalGrossProfitPaisa,
    this.manualAndOtherNetRevenueExTaxPaisa = 0,
  });

  final int fromMs;
  final int toMs;
  final String? storeId;
  final int totalProductsEvaluated;
  final List<ProductPerformanceRow> bestMovingProducts;
  final List<ProductPerformanceRow> slowMovingProducts;
  final List<ProductPerformanceRow> allProductPerformance;
  final int totalNetUnitsSoldScaled;
  final int totalNetRevenueExTaxPaisa;
  final int? totalCogsPaisa;
  final int? totalGrossProfitPaisa;
  final int manualAndOtherNetRevenueExTaxPaisa;
}

class CashierSalesBreakdown {
  const CashierSalesBreakdown({
    required this.staffUserId,
    required this.staffName,
    required this.invoicesCount,
    required this.netSalesBilledPaisa,
    required this.collectedPaisa,
    required this.dueCreatedPaisa,
  });

  final String staffUserId;
  final String staffName;
  final int invoicesCount;
  final int netSalesBilledPaisa;
  final int collectedPaisa;
  final int dueCreatedPaisa;
}

class SalesReportRow {
  const SalesReportRow({
    required this.saleId,
    required this.invoiceNumber,
    required this.storeId,
    required this.storeName,
    required this.cashierUserId,
    required this.cashierName,
    required this.customerName,
    required this.status,
    required this.syncState,
    required this.grossExTaxPaisa,
    required this.discountPaisa,
    required this.taxPaisa,
    required this.totalBilledPaisa,
    required this.paidPaisa,
    required this.duePaisa,
    required this.soldAtMs,
  });

  final String saleId;
  final String invoiceNumber;
  final String storeId;
  final String storeName;
  final String cashierUserId;
  final String cashierName;
  final String customerName;
  final SaleStatus status;
  final SaleSyncState syncState;
  final int grossExTaxPaisa;
  final int discountPaisa;
  final int taxPaisa;
  final int totalBilledPaisa;
  final int paidPaisa;
  final int duePaisa;
  final int soldAtMs;
}

class SalesReportSummary {
  const SalesReportSummary({
    required this.fromMs,
    required this.toMs,
    required this.storeId,
    required this.totalInvoices,
    required this.voidedOrReturnedInvoices,
    required this.rejectedSyncedCount,
    required this.grossSalesExTaxPaisa,
    required this.returnsExTaxPaisa,
    required this.netSalesExTaxPaisa,
    required this.totalDiscountPaisa,
    required this.totalTaxCollectedPaisa,
    required this.totalBilledInclTaxPaisa,
    required this.totalCollectedPaisa,
    required this.totalDueCreatedPaisa,
    required this.averageInvoicePaisa,
    required this.paymentMix,
    required this.cashierBreakdown,
    required this.rows,
  });

  final int fromMs;
  final int toMs;
  final String? storeId;
  final int totalInvoices;
  final int voidedOrReturnedInvoices;
  final int rejectedSyncedCount;
  final int grossSalesExTaxPaisa;
  final int returnsExTaxPaisa;
  final int netSalesExTaxPaisa;
  final int totalDiscountPaisa;
  final int totalTaxCollectedPaisa;
  final int totalBilledInclTaxPaisa;
  final int totalCollectedPaisa;
  final int totalDueCreatedPaisa;
  final int averageInvoicePaisa;
  final List<PaymentMethodSummary> paymentMix;
  final List<CashierSalesBreakdown> cashierBreakdown;
  final List<SalesReportRow> rows;
}

class SupplierPurchaseBreakdown {
  const SupplierPurchaseBreakdown({
    required this.supplierId,
    required this.supplierName,
    required this.purchaseCount,
    required this.totalPurchasedPaisa,
    required this.totalPaidPaisa,
    required this.totalDuePaisa,
    required this.returnedPaisa,
  });

  final String supplierId;
  final String supplierName;
  final int purchaseCount;
  final int totalPurchasedPaisa;
  final int totalPaidPaisa;
  final int totalDuePaisa;
  final int returnedPaisa;
}

class PurchaseReportSummary {
  const PurchaseReportSummary({
    required this.fromMs,
    required this.toMs,
    required this.storeId,
    required this.totalPurchasesCount,
    required this.totalPurchaseReturnsCount,
    required this.grossSubtotalPaisa,
    required this.totalDiscountPaisa,
    required this.totalTaxPaisa,
    required this.grossPurchasesTotalPaisa,
    required this.totalReturnsPaisa,
    required this.netPurchasesPaisa,
    required this.totalPaidPaisa,
    required this.totalDueOnPurchasesPaisa,
    required this.supplierBreakdown,
    required this.purchases,
    required this.returns,
  });

  final int fromMs;
  final int toMs;
  final String? storeId;
  final int totalPurchasesCount;
  final int totalPurchaseReturnsCount;
  final int grossSubtotalPaisa;
  final int totalDiscountPaisa;
  final int totalTaxPaisa;
  final int grossPurchasesTotalPaisa;
  final int totalReturnsPaisa;
  final int netPurchasesPaisa;
  final int totalPaidPaisa;
  final int totalDueOnPurchasesPaisa;
  final List<SupplierPurchaseBreakdown> supplierBreakdown;
  final List<PurchaseRecord> purchases;
  final List<PurchaseReturnRecord> returns;
}

class ExpenseCategorySummary {
  const ExpenseCategorySummary({
    required this.categoryId,
    required this.categoryName,
    required this.count,
    required this.totalPaisa,
    required this.cashDrawerPaisa,
    required this.otherMethodsPaisa,
  });

  final String categoryId;
  final String categoryName;
  final int count;
  final int totalPaisa;
  final int cashDrawerPaisa;
  final int otherMethodsPaisa;
}

class ExpenseReportSummary {
  const ExpenseReportSummary({
    required this.fromMs,
    required this.toMs,
    required this.storeId,
    required this.activeExpenseCount,
    required this.reversedExpenseCount,
    required this.totalActiveExpensesPaisa,
    required this.totalReversedExpensesPaisa,
    required this.cashDrawerOutflowPaisa,
    required this.nonDrawerOutflowPaisa,
    required this.byCategory,
    required this.expenses,
  });

  final int fromMs;
  final int toMs;
  final String? storeId;
  final int activeExpenseCount;
  final int reversedExpenseCount;
  final int totalActiveExpensesPaisa;
  final int totalReversedExpensesPaisa;
  final int cashDrawerOutflowPaisa;
  final int nonDrawerOutflowPaisa;
  final List<ExpenseCategorySummary> byCategory;
  final List<ExpenseEntity> expenses;
}

class ShiftVarianceSummary {
  const ShiftVarianceSummary({
    required this.shiftId,
    required this.storeId,
    required this.storeName,
    required this.openedByName,
    required this.status,
    required this.openingCashPaisa,
    required this.expectedCashPaisa,
    this.countedCashPaisa,
    this.variancePaisa,
    required this.openedAtMs,
    this.closedAtMs,
  });

  final String shiftId;
  final String storeId;
  final String storeName;
  final String openedByName;
  final CashShiftStatus status;
  final int openingCashPaisa;
  final int expectedCashPaisa;
  final int? countedCashPaisa;
  final int? variancePaisa;
  final int openedAtMs;
  final int? closedAtMs;
}

class PaymentReconciliationReport {
  const PaymentReconciliationReport({
    required this.fromMs,
    required this.toMs,
    required this.storeId,
    required this.scopedToOwnCashier,
    required this.totalInflowPaisa,
    required this.totalOutflowPaisa,
    required this.netCashFlowPaisa,
    required this.drawerCashInflowPaisa,
    required this.drawerCashOutflowPaisa,
    required this.drawerNetCashPaisa,
    required this.totalShiftExpectedCashPaisa,
    required this.totalShiftCountedCashPaisa,
    required this.totalShiftVariancePaisa,
    required this.byMethod,
    required this.shifts,
    required this.entries,
  });

  final int fromMs;
  final int toMs;
  final String? storeId;
  final bool scopedToOwnCashier;
  final int totalInflowPaisa;
  final int totalOutflowPaisa;
  final int netCashFlowPaisa;
  final int drawerCashInflowPaisa;
  final int drawerCashOutflowPaisa;
  final int drawerNetCashPaisa;
  final int totalShiftExpectedCashPaisa;
  final int totalShiftCountedCashPaisa;
  final int totalShiftVariancePaisa;
  final List<PaymentMethodSummary> byMethod;
  final List<ShiftVarianceSummary> shifts;
  final List<PaymentHistoryEntry> entries;
}

class LowStockExpiryReport {
  const LowStockExpiryReport({
    required this.storeId,
    required this.withinDays,
    required this.lowStockItems,
    required this.expiredItems,
    required this.expiringSoonItems,
    this.lowStockCostValuationPaisa,
    this.expiredStockCostLossPaisa,
  });

  final String? storeId;
  final int withinDays;
  final List<LowStockAlertItem> lowStockItems;
  final List<ExpiryAlertItem> expiredItems;
  final List<ExpiryAlertItem> expiringSoonItems;

  /// Null when caller lacks `catalog.view_cost`.
  final int? lowStockCostValuationPaisa;
  final int? expiredStockCostLossPaisa;
}

class StockDiscrepancyItem {
  const StockDiscrepancyItem({
    required this.sourceType, // 'stock_audit' | 'write_off_adjustment'
    required this.referenceNumber,
    required this.storeId,
    required this.storeName,
    required this.productId,
    required this.variantId,
    required this.productName,
    required this.sku,
    this.batchNumber,
    required this.reasonLabel,
    required this.varianceQtyScaled,
    this.unitCostPaisa,
    this.varianceCostPaisa,
    required this.actorName,
    required this.occurredAtMs,
  });

  final String sourceType;
  final String referenceNumber;
  final String storeId;
  final String storeName;
  final String productId;
  final String variantId;
  final String productName;
  final String sku;
  final String? batchNumber;
  final String reasonLabel;
  final int varianceQtyScaled;

  /// Null when caller lacks `catalog.view_cost`.
  final int? unitCostPaisa;
  final int? varianceCostPaisa;
  final String actorName;
  final int occurredAtMs;
}

class StockDiscrepancyReport {
  const StockDiscrepancyReport({
    required this.fromMs,
    required this.toMs,
    required this.storeId,
    required this.auditsCount,
    required this.writeOffEventsCount,
    required this.totalShortageUnitsScaled,
    required this.totalSurplusUnitsScaled,
    required this.netVarianceUnitsScaled,
    this.totalShortageCostPaisa,
    this.totalSurplusCostPaisa,
    this.netVarianceCostPaisa,
    required this.items,
  });

  final int fromMs;
  final int toMs;
  final String? storeId;
  final int auditsCount;
  final int writeOffEventsCount;
  final int totalShortageUnitsScaled;
  final int totalSurplusUnitsScaled;
  final int netVarianceUnitsScaled;
  final int? totalShortageCostPaisa;
  final int? totalSurplusCostPaisa;
  final int? netVarianceCostPaisa;
  final List<StockDiscrepancyItem> items;
}

class StaffActivityLogEntry {
  const StaffActivityLogEntry({
    required this.id,
    required this.businessId,
    this.storeId,
    this.storeName,
    required this.deviceId,
    this.deviceName,
    required this.actorUserId,
    required this.actorName,
    required this.actorUsername,
    required this.actorRoleName,
    required this.actionCode,
    required this.entityType,
    required this.entityId,
    this.beforeJson,
    this.afterJson,
    this.reason,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String? storeId;
  final String? storeName;
  final String deviceId;
  final String? deviceName;
  final String actorUserId;
  final String actorName;
  final String actorUsername;
  final String actorRoleName;
  final String actionCode;
  final String entityType;
  final String entityId;
  final String? beforeJson;
  final String? afterJson;
  final String? reason;
  final int createdAtMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'businessId': businessId,
    'storeId': storeId,
    'storeName': storeName,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'actorUserId': actorUserId,
    'actorName': actorName,
    'actorUsername': actorUsername,
    'actorRoleName': actorRoleName,
    'actionCode': actionCode,
    'entityType': entityType,
    'entityId': entityId,
    'beforeJson': beforeJson,
    'afterJson': afterJson,
    'reason': reason,
    'createdAtMs': createdAtMs,
  };

  factory StaffActivityLogEntry.fromJson(Map<String, dynamic> json) {
    return StaffActivityLogEntry(
      id: json['id'] as String,
      businessId: json['businessId'] as String,
      storeId: json['storeId'] as String?,
      storeName: json['storeName'] as String?,
      deviceId: json['deviceId'] as String,
      deviceName: json['deviceName'] as String?,
      actorUserId: json['actorUserId'] as String,
      actorName: json['actorName'] as String? ?? 'Unknown',
      actorUsername: json['actorUsername'] as String? ?? '',
      actorRoleName: json['actorRoleName'] as String? ?? 'Staff',
      actionCode: json['actionCode'] as String,
      entityType: json['entityType'] as String,
      entityId: json['entityId'] as String,
      beforeJson: json['beforeJson'] as String?,
      afterJson: json['afterJson'] as String?,
      reason: json['reason'] as String?,
      createdAtMs: (json['createdAtMs'] as num).toInt(),
    );
  }
}

/// Role-scoped real SQLite dashboard snapshot powering Owner Dashboard,
/// Manager Dashboard, and Cashier Interface cleanly without leaking restricted metrics.
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.workspaceRole,
    required this.activeStoreId,
    required this.activeStoreName,
    required this.isConsolidatedAllStores,
    required this.salesCount,
    required this.totalBilledInclTaxPaisa,
    required this.netRevenueExTaxPaisa,
    required this.averageTicketPaisa,
    this.netCogsPaisa,
    this.grossProfitPaisa,
    this.operatingExpensesPaisa,
    this.netProfitPaisa,
    this.customerReceivablePaisa,
    this.supplierPayablePaisa,
    this.inventoryCostValuationPaisa,
    required this.lowStockCount,
    required this.expiryAlertCount,
    required this.pendingSyncOutboxCount,
    required this.unresolvedConflictsCount,
    required this.openShiftsCount,
    this.activeOwnShift,
    required this.paymentMix,
    required this.storeBreakdown,
    required this.bestMovers,
    required this.slowMovers,
    required this.lowStockAlerts,
    required this.expiryAlerts,
    required this.recentSales,
    required this.recentActivity,
  });

  final DashboardWorkspaceRole workspaceRole;
  final String? activeStoreId;
  final String activeStoreName;
  final bool isConsolidatedAllStores;

  final int salesCount;
  final int totalBilledInclTaxPaisa;
  final int netRevenueExTaxPaisa;
  final int averageTicketPaisa;

  /// Owner / cost-permitted financials ONLY — strictly null on Cashier Interface!
  final int? netCogsPaisa;
  final int? grossProfitPaisa;
  final int? operatingExpensesPaisa;
  final int? netProfitPaisa;
  final int? customerReceivablePaisa;
  final int? supplierPayablePaisa;
  final int? inventoryCostValuationPaisa;

  final int lowStockCount;
  final int expiryAlertCount;
  final int pendingSyncOutboxCount;
  final int unresolvedConflictsCount;
  final int openShiftsCount;
  final CashShiftEntity? activeOwnShift;

  final List<PaymentMethodSummary> paymentMix;
  final List<StorePerformanceRow> storeBreakdown;
  final List<ProductPerformanceRow> bestMovers;
  final List<ProductPerformanceRow> slowMovers;
  final List<LowStockAlertItem> lowStockAlerts;
  final List<ExpiryAlertItem> expiryAlerts;
  final List<SalesReportRow> recentSales;
  final List<StaffActivityLogEntry> recentActivity;
}
