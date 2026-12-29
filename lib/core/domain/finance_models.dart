import 'pos_models.dart';
import 'value_objects.dart';

/// Decimal-safe monetary and scaled-quantity math backed exclusively by exact
/// integer minor units (`paisa`, 1 BDT = 100 paisa) and [BigInt] intermediate
/// rational arithmetic. Never uses IEEE-754 floating-point binary rounding.
abstract final class DecimalMoneyMath {
  static const int qtyScale = ScaledQty.scale; // 10,000 (0.0001 precision)
  static const int bpsScale = 10000; // 100.00% = 10,000 bps

  static final RegExp _decimalPattern = RegExp(r'^[+-]?(\d+)?(\.\d*)?$');

  /// Parses a human-entered decimal string (e.g. "19.99", "1250.5", "0.005")
  /// into exact integer paisa with half-up rounding and ZERO floating-point drift.
  static int parseDecimalToPaisa(String raw, {bool allowNegative = false}) {
    final trimmed = raw.trim().replaceAll(',', '');
    if (trimmed.isEmpty) {
      return 0;
    }
    if (!_decimalPattern.hasMatch(trimmed) ||
        trimmed == '.' ||
        trimmed == '+' ||
        trimmed == '-' ||
        trimmed == '+.' ||
        trimmed == '-.') {
      throw FormatException('Invalid monetary amount "$raw"');
    }

    final isNegative = trimmed.startsWith('-');
    if (isNegative && !allowNegative) {
      throw FormatException('Amount cannot be negative: "$raw"');
    }

    final unsigned = (trimmed.startsWith('-') || trimmed.startsWith('+'))
        ? trimmed.substring(1)
        : trimmed;
    final dotIdx = unsigned.indexOf('.');
    final wholeStr = dotIdx == -1 ? unsigned : unsigned.substring(0, dotIdx);
    final fracStr = dotIdx == -1 ? '' : unsigned.substring(dotIdx + 1);

    final whole = wholeStr.isEmpty ? BigInt.zero : BigInt.parse(wholeStr);
    final paddedFrac = fracStr.padRight(3, '0');
    final twoDigits = BigInt.parse(paddedFrac.substring(0, 2));
    final thirdDigit = int.parse(paddedFrac.substring(2, 3));

    var minorUnits = (whole * BigInt.from(100)) + twoDigits;
    if (thirdDigit >= 5) {
      minorUnits += BigInt.one;
    }
    if (isNegative) {
      minorUnits = -minorUnits;
    }
    return minorUnits.toInt();
  }

  /// Parses a decimal quantity string into `10,000`-scaled units without floats.
  static int parseDecimalToScaledQty(String raw, {bool allowNegative = false}) {
    final trimmed = raw.trim().replaceAll(',', '');
    if (trimmed.isEmpty) {
      throw const FormatException('Quantity cannot be empty');
    }
    if (!_decimalPattern.hasMatch(trimmed) ||
        trimmed == '.' ||
        trimmed == '+' ||
        trimmed == '-' ||
        trimmed == '+.' ||
        trimmed == '-.') {
      throw FormatException('Invalid quantity "$raw"');
    }
    final isNegative = trimmed.startsWith('-');
    if (isNegative && !allowNegative) {
      throw FormatException('Quantity cannot be negative: "$raw"');
    }
    final unsigned = (trimmed.startsWith('-') || trimmed.startsWith('+'))
        ? trimmed.substring(1)
        : trimmed;
    final dotIdx = unsigned.indexOf('.');
    final wholeStr = dotIdx == -1 ? unsigned : unsigned.substring(0, dotIdx);
    final fracStr = dotIdx == -1 ? '' : unsigned.substring(dotIdx + 1);

    final whole = wholeStr.isEmpty ? BigInt.zero : BigInt.parse(wholeStr);
    final paddedFrac = fracStr.padRight(5, '0');
    final fourDigits = BigInt.parse(paddedFrac.substring(0, 4));
    final fifthDigit = int.parse(paddedFrac.substring(4, 5));

    var scaled = (whole * BigInt.from(qtyScale)) + fourDigits;
    if (fifthDigit >= 5) {
      scaled += BigInt.one;
    }
    if (isNegative) {
      scaled = -scaled;
    }
    return scaled.toInt();
  }

  /// Exact half-up integer division `numerator / denominator` via [BigInt].
  static int divideRoundHalfUp(BigInt numerator, BigInt denominator) {
    if (denominator == BigInt.zero) {
      throw ArgumentError.value(
        denominator,
        'denominator',
        'Cannot divide by zero',
      );
    }
    final negative =
        (numerator.isNegative && !denominator.isNegative) ||
        (!numerator.isNegative && denominator.isNegative);
    final absNum = numerator.abs();
    final absDen = denominator.abs();
    final quotient = (absNum + (absDen ~/ BigInt.two)) ~/ absDen;
    return negative ? -quotient.toInt() : quotient.toInt();
  }

  /// Computes `round((qtyScaled * unitAmountPaisa) / 10000)` using [BigInt].
  static int lineValuePaisa({
    required int qtyScaled,
    required int unitAmountPaisa,
  }) {
    if (qtyScaled == 0 || unitAmountPaisa == 0) {
      return 0;
    }
    return divideRoundHalfUp(
      BigInt.from(qtyScaled) * BigInt.from(unitAmountPaisa),
      BigInt.from(qtyScale),
    );
  }

  /// Computes unit cost per 1 base unit from total cost & scaled base quantity:
  /// `round((totalCostPaisa * 10000) / baseQtyScaled)`.
  static int unitCostPerBaseUnit({
    required int totalCostPaisa,
    required int baseQtyScaled,
  }) {
    if (baseQtyScaled <= 0) {
      return 0;
    }
    return divideRoundHalfUp(
      BigInt.from(totalCostPaisa) * BigInt.from(qtyScale),
      BigInt.from(baseQtyScaled),
    );
  }

  /// Computes `round((basePaisa * rateBps) / 10000)` using [BigInt].
  static int applyRateBps({required int basePaisa, required int rateBps}) {
    if (basePaisa == 0 || rateBps == 0) {
      return 0;
    }
    return divideRoundHalfUp(
      BigInt.from(basePaisa) * BigInt.from(rateBps),
      BigInt.from(bpsScale),
    );
  }

  /// Perpetual Inventory **Moving Weighted Average Cost (MWAC)**:
  /// `newAvgCost = round((existingQty * existingAvgCost + intakeQty * intakeUnitCost) / (existingQty + intakeQty))`.
  /// When prior stock is zero or negative, resets cleanly to `intakeUnitCost`.
  /// Historical sales cost snapshots remain untouched on `sale_items`.
  static int movingWeightedAvgCostPaisa({
    required int existingQtyScaled,
    required int existingAvgCostPaisa,
    required int intakeQtyScaled,
    required int intakeUnitCostPaisa,
  }) {
    if (intakeQtyScaled <= 0) {
      return existingAvgCostPaisa;
    }
    if (existingQtyScaled <= 0 || existingAvgCostPaisa <= 0) {
      return intakeUnitCostPaisa;
    }
    final newTotalQty =
        BigInt.from(existingQtyScaled) + BigInt.from(intakeQtyScaled);
    if (newTotalQty <= BigInt.zero) {
      return intakeUnitCostPaisa;
    }
    final totalValue =
        (BigInt.from(existingQtyScaled) * BigInt.from(existingAvgCostPaisa)) +
        (BigInt.from(intakeQtyScaled) * BigInt.from(intakeUnitCostPaisa));
    return divideRoundHalfUp(totalValue, newTotalQty);
  }

  /// Allocates an invoice-level integer amount (e.g. bill discount) across lines
  /// proportionally by weight so the sum of allocations equals `totalAmount` down
  /// to the last single paisa.
  static List<int> allocateProportionally({
    required int totalAmountPaisa,
    required List<int> weights,
  }) {
    if (weights.isEmpty) {
      return const <int>[];
    }
    if (totalAmountPaisa == 0) {
      return List<int>.filled(weights.length, 0);
    }
    final totalWeight = weights.fold<BigInt>(
      BigInt.zero,
      (sum, w) => sum + BigInt.from(w < 0 ? 0 : w),
    );
    if (totalWeight == BigInt.zero) {
      return List<int>.filled(weights.length, 0);
    }

    final result = List<int>.filled(weights.length, 0);
    var allocated = 0;
    for (var i = 0; i < weights.length; i++) {
      if (i == weights.length - 1) {
        result[i] = totalAmountPaisa - allocated;
      } else {
        final w = BigInt.from(weights[i] < 0 ? 0 : weights[i]);
        final share = ((BigInt.from(totalAmountPaisa) * w) ~/ totalWeight)
            .toInt();
        result[i] = share;
        allocated += share;
      }
    }
    return result;
  }

  /// Computes margin / markup rate in basis points: `round((num * 10000) / den)`.
  static int ratioBps({
    required int numeratorPaisa,
    required int denominatorPaisa,
  }) {
    if (denominatorPaisa <= 0) {
      return 0;
    }
    return divideRoundHalfUp(
      BigInt.from(numeratorPaisa) * BigInt.from(bpsScale),
      BigInt.from(denominatorPaisa),
    );
  }

  static String formatPaisa(
    int paisa, {
    String symbol = '৳',
    bool showSign = false,
  }) {
    final neg = paisa < 0;
    final absVal = paisa.abs();
    final whole = absVal ~/ 100;
    final frac = (absVal % 100).toString().padLeft(2, '0');
    final prefix = neg ? '-' : (showSign && paisa > 0 ? '+' : '');
    return '$prefix$symbol$whole.$frac';
  }
}

enum SupplierLedgerEntryType {
  purchaseCredit('purchase_credit', 'Purchase Bill'),
  supplierPayment('supplier_payment', 'Supplier Payment'),
  purchaseReturn('purchase_return', 'Purchase Return Credit'),
  openingPayable('opening_payable', 'Opening Payable'),
  manualAdjustment('manual_adjustment', 'Manual Adjustment');

  const SupplierLedgerEntryType(this.code, this.displayName);
  final String code;
  final String displayName;

  static SupplierLedgerEntryType fromCode(String code) {
    return SupplierLedgerEntryType.values.firstWhere(
      (e) => e.code == code,
      orElse: () => SupplierLedgerEntryType.purchaseCredit,
    );
  }
}

enum PurchaseStatus {
  received('received', 'Received'),
  partialPaid('partial_paid', 'Partially Paid'),
  paid('paid', 'Paid'),
  partiallyReturned('partially_returned', 'Partially Returned'),
  returned('returned', 'Returned'),
  cancelled('cancelled', 'Cancelled');

  const PurchaseStatus(this.code, this.displayName);
  final String code;
  final String displayName;

  static PurchaseStatus fromCode(String code) {
    return PurchaseStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => PurchaseStatus.received,
    );
  }
}

enum StockAuditStatus {
  draft('draft', 'Draft'),
  posted('posted', 'Posted');

  const StockAuditStatus(this.code, this.displayName);
  final String code;
  final String displayName;

  static StockAuditStatus fromCode(String code) {
    return StockAuditStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => StockAuditStatus.draft,
    );
  }
}

enum PaymentHistoryCategory {
  salePayment('sale_payment', 'Sale Collection'),
  saleRefund('sale_refund', 'Sale Return / Void Refund'),
  customerDueCollection(
    'customer_due_collection',
    'Customer Due (Baki) Collected',
  ),
  purchasePayment('purchase_payment', 'Purchase Payment'),
  supplierPayment('supplier_payment', 'Supplier Payable Settlement'),
  purchaseReturnRefund('purchase_return_refund', 'Purchase Return Refund'),
  expenseOutflow('expense', 'Operating Expense');

  const PaymentHistoryCategory(this.code, this.displayName);
  final String code;
  final String displayName;

  bool get isInflow =>
      this == PaymentHistoryCategory.salePayment ||
      this == PaymentHistoryCategory.customerDueCollection ||
      this == PaymentHistoryCategory.purchaseReturnRefund;
}

class SupplierEntity {
  const SupplierEntity({
    required this.id,
    required this.businessId,
    required this.name,
    this.contactPerson,
    this.phone,
    this.address,
    this.taxId,
    required this.currentPayablePaisa,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String businessId;
  final String name;
  final String? contactPerson;
  final String? phone;
  final String? address;
  final String? taxId;
  final int currentPayablePaisa;
  final int createdAtMs;
  final int updatedAtMs;
}

class SupplierLedgerEntryEntity {
  const SupplierLedgerEntryEntity({
    required this.id,
    required this.businessId,
    this.storeId,
    required this.supplierId,
    required this.entryType,
    required this.amountPaisa,
    required this.balanceAfterPaisa,
    this.referenceType,
    this.referenceId,
    this.paymentMethod,
    this.notes,
    required this.paidFromCashDrawer,
    this.shiftId,
    required this.actorUserId,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String? storeId;
  final String supplierId;
  final SupplierLedgerEntryType entryType;
  final int amountPaisa;
  final int balanceAfterPaisa;
  final String? referenceType;
  final String? referenceId;
  final String? paymentMethod;
  final String? notes;
  final bool paidFromCashDrawer;
  final String? shiftId;
  final String actorUserId;
  final int createdAtMs;
}

class PurchaseLineInput {
  const PurchaseLineInput({
    required this.variantId,
    required this.qtyScaled,
    this.unitId,
    required this.unitCostPaisa,
    this.discountPaisa = 0,
    this.taxRateBps = 0,
    this.batchNumber,
    this.expiryDateMs,
    this.manufactureDateMs,
    this.updateVariantDefaultCost = true,
  });

  final String variantId;
  final int qtyScaled;
  final String? unitId;
  final int unitCostPaisa;
  final int discountPaisa;
  final int taxRateBps;
  final String? batchNumber;
  final int? expiryDateMs;
  final int? manufactureDateMs;
  final bool updateVariantDefaultCost;
}

class PurchaseCreateInput {
  const PurchaseCreateInput({
    required this.idempotencyKey,
    required this.storeId,
    required this.supplierId,
    required this.items,
    this.supplierInvoiceNo,
    this.billDiscountPaisa = 0,
    this.paidPaisa = 0,
    this.paymentMethod = PosPaymentMethod.cash,
    this.paymentRef,
    this.paidFromCashDrawer = false,
    this.notes,
  });

  final String idempotencyKey;
  final String storeId;
  final String supplierId;
  final List<PurchaseLineInput> items;
  final String? supplierInvoiceNo;
  final int billDiscountPaisa;
  final int paidPaisa;
  final PosPaymentMethod paymentMethod;
  final String? paymentRef;
  final bool paidFromCashDrawer;
  final String? notes;
}

class PurchaseItemEntity {
  const PurchaseItemEntity({
    required this.id,
    required this.purchaseId,
    required this.productId,
    required this.variantId,
    this.batchId,
    this.batchNumber,
    this.expiryDateMs,
    this.unitId,
    required this.unitSymbolSnapshot,
    required this.productNameSnapshot,
    required this.variantNameSnapshot,
    required this.qtyScaled,
    required this.baseQtyScaled,
    required this.unitMultiplierScaled,
    required this.unitCostPaisa,
    required this.discountPaisa,
    required this.taxRateBps,
    required this.taxPaisa,
    required this.lineTotalPaisa,
    required this.returnedQtyScaled,
  });

  final String id;
  final String purchaseId;
  final String productId;
  final String variantId;
  final String? batchId;
  final String? batchNumber;
  final int? expiryDateMs;
  final String? unitId;
  final String unitSymbolSnapshot;
  final String productNameSnapshot;
  final String variantNameSnapshot;
  final int qtyScaled;
  final int baseQtyScaled;
  final int unitMultiplierScaled;
  final int unitCostPaisa;
  final int discountPaisa;
  final int taxRateBps;
  final int taxPaisa;
  final int lineTotalPaisa;
  final int returnedQtyScaled;

  int get returnableQtyScaled => qtyScaled - returnedQtyScaled;
}

class PurchaseRecord {
  const PurchaseRecord({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.storeName,
    required this.supplierId,
    required this.supplierName,
    required this.deviceId,
    this.shiftId,
    required this.purchaseNumber,
    this.supplierInvoiceNo,
    required this.status,
    required this.subtotalPaisa,
    required this.discountPaisa,
    required this.taxPaisa,
    required this.totalPaisa,
    required this.paidPaisa,
    required this.duePaisa,
    required this.receivedByUserId,
    this.receivedByName,
    this.notes,
    required this.purchasedAtMs,
    required this.items,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String storeName;
  final String supplierId;
  final String supplierName;
  final String deviceId;
  final String? shiftId;
  final String purchaseNumber;
  final String? supplierInvoiceNo;
  final PurchaseStatus status;
  final int subtotalPaisa;
  final int discountPaisa;
  final int taxPaisa;
  final int totalPaisa;
  final int paidPaisa;
  final int duePaisa;
  final String receivedByUserId;
  final String? receivedByName;
  final String? notes;
  final int purchasedAtMs;
  final List<PurchaseItemEntity> items;
}

class PurchaseReturnLineInput {
  const PurchaseReturnLineInput({
    required this.purchaseItemId,
    required this.qtyScaled,
  });

  final String purchaseItemId;
  final int qtyScaled;
}

class PurchaseReturnCreateInput {
  const PurchaseReturnCreateInput({
    required this.idempotencyKey,
    required this.purchaseId,
    required this.items,
    required this.settlementMethod,
    this.paidToCashDrawer = false,
    required this.reason,
  });

  final String idempotencyKey;
  final String purchaseId;
  final List<PurchaseReturnLineInput> items;
  final String settlementMethod; // 'supplier_credit' | 'cash' | 'bank_transfer' | 'bkash' | ...
  final bool paidToCashDrawer;
  final String reason;
}

class PurchaseReturnRecord {
  const PurchaseReturnRecord({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.purchaseId,
    required this.supplierId,
    required this.supplierName,
    required this.returnNumber,
    required this.totalRefundPaisa,
    required this.settlementMethod,
    required this.reason,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String purchaseId;
  final String supplierId;
  final String supplierName;
  final String returnNumber;
  final int totalRefundPaisa;
  final String settlementMethod;
  final String reason;
  final int createdAtMs;
}

class ExpenseCategoryEntity {
  const ExpenseCategoryEntity({
    required this.id,
    required this.businessId,
    required this.name,
    required this.isSystemDefault,
  });

  final String id;
  final String businessId;
  final String name;
  final bool isSystemDefault;
}

class ExpenseEntity {
  const ExpenseEntity({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.storeName,
    this.shiftId,
    required this.categoryId,
    required this.categoryName,
    required this.title,
    required this.amountPaisa,
    required this.paymentMethod,
    required this.paidFromCashDrawer,
    this.receiptNote,
    required this.recordedByUserId,
    this.recordedByName,
    required this.isReversed,
    this.reversedReason,
    required this.incurredAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String storeName;
  final String? shiftId;
  final String categoryId;
  final String categoryName;
  final String title;
  final int amountPaisa;
  final PosPaymentMethod paymentMethod;
  final bool paidFromCashDrawer;
  final String? receiptNote;
  final String recordedByUserId;
  final String? recordedByName;
  final bool isReversed;
  final String? reversedReason;
  final int incurredAtMs;
}

class StockAuditCountLineInput {
  const StockAuditCountLineInput({
    required this.variantId,
    this.batchId,
    required this.countedQtyScaled,
    this.notes,
  });

  final String variantId;
  final String? batchId;
  final int countedQtyScaled;
  final String? notes;
}

class StockAuditItemEntity {
  const StockAuditItemEntity({
    required this.id,
    required this.productId,
    required this.variantId,
    required this.productName,
    required this.variantName,
    required this.sku,
    this.batchId,
    this.batchNumber,
    required this.systemQtyScaled,
    required this.countedQtyScaled,
    required this.varianceQtyScaled,
    this.unitCostPaisa,
    this.varianceCostPaisa,
    this.notes,
  });

  final String id;
  final String productId;
  final String variantId;
  final String productName;
  final String variantName;
  final String sku;
  final String? batchId;
  final String? batchNumber;
  final int systemQtyScaled;
  final int countedQtyScaled;
  final int varianceQtyScaled;

  /// Null when user does not hold `catalog.view_cost`.
  final int? unitCostPaisa;

  /// Null when user does not hold `catalog.view_cost`.
  final int? varianceCostPaisa;
  final String? notes;
}

class StockAuditRecord {
  const StockAuditRecord({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.storeName,
    required this.auditNumber,
    required this.status,
    this.notes,
    required this.totalVarianceQtyScaled,
    this.totalVarianceCostPaisa,
    required this.conductedByUserId,
    this.conductedByName,
    required this.createdAtMs,
    this.postedAtMs,
    required this.items,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String storeName;
  final String auditNumber;
  final StockAuditStatus status;
  final String? notes;
  final int totalVarianceQtyScaled;

  /// Null when user does not hold `catalog.view_cost`.
  final int? totalVarianceCostPaisa;
  final String conductedByUserId;
  final String? conductedByName;
  final int createdAtMs;
  final int? postedAtMs;
  final List<StockAuditItemEntity> items;
}

class PaymentHistoryEntry {
  const PaymentHistoryEntry({
    required this.id,
    required this.category,
    required this.method,
    required this.amountPaisa,
    required this.isInflow,
    required this.partyName,
    required this.referenceLabel,
    required this.storeId,
    this.transactionRef,
    this.notes,
    required this.paidFromOrToCashDrawer,
    required this.occurredAtMs,
  });

  final String id;
  final PaymentHistoryCategory category;
  final PosPaymentMethod method;
  final int amountPaisa;
  final bool isInflow;
  final String partyName;
  final String referenceLabel;
  final String storeId;
  final String? transactionRef;
  final String? notes;
  final bool paidFromOrToCashDrawer;
  final int occurredAtMs;
}

class CashShiftReconciliationSummary {
  const CashShiftReconciliationSummary({
    required this.shift,
    required this.cashDueCollectionsPaisa,
    required this.cashExpensesPaisa,
    required this.cashSupplierOutflowsPaisa,
    required this.nonCashMethodTotalsPaisa,
    required this.totalSalesCount,
    required this.totalSalesValuePaisa,
  });

  final CashShiftEntity shift;
  final int cashDueCollectionsPaisa;
  final int cashExpensesPaisa;
  final int cashSupplierOutflowsPaisa;
  final Map<PosPaymentMethod, int> nonCashMethodTotalsPaisa;
  final int totalSalesCount;
  final int totalSalesValuePaisa;
}

/// Complete, explicitly separated Profit & Loss Statement over a time range.
///
/// Formulas:
/// - `grossSalesRevenueExTaxPaisa = SUM(saleExTax)` for all sales created in period.
/// - `salesReturnsExTaxPaisa = SUM(sale_return.subtotalRefundPaisa)` in period.
/// - `netRevenuePaisa = grossSalesRevenueExTaxPaisa - salesReturnsExTaxPaisa`.
/// - `grossCogsPaisa = SUM(sale_items: lineValuePaisa(baseQtyScaled, historicalUnitCostPaisa))`.
/// - `returnedRestockCogsPaisa = SUM(restocked or voided return_items: lineValuePaisa(baseQtyScaled, originalSaleItem.unitCostPaisa))`.
/// - `netCogsPaisa = grossCogsPaisa - returnedRestockCogsPaisa` (never altered by later purchase price changes!).
/// - `grossProfitPaisa = netRevenuePaisa - netCogsPaisa`.
/// - `operatingExpensesPaisa = SUM(active non-reversed expenses.amountPaisa)`.
/// - `operatingNetProfitPaisa = grossProfitPaisa - operatingExpensesPaisa`.
/// - `inventoryWriteOffLossPaisa` = cost of damaged/expired/theft write-offs & audit losses;
///   `inventoryAuditSurplusPaisa` = cost of positive audit count surpluses.
/// - `netProfitAfterWriteOffsPaisa = operatingNetProfitPaisa - inventoryWriteOffLossPaisa + inventoryAuditSurplusPaisa`.
class ProfitAndLossReport {
  const ProfitAndLossReport({
    required this.fromMs,
    required this.toMs,
    required this.grossSalesRevenueExTaxPaisa,
    required this.salesReturnsExTaxPaisa,
    required this.netRevenuePaisa,
    required this.grossCogsPaisa,
    required this.returnedRestockCogsPaisa,
    required this.netCogsPaisa,
    required this.grossProfitPaisa,
    required this.grossMarginBps,
    required this.operatingExpensesPaisa,
    required this.expensesByCategoryPaisa,
    required this.operatingNetProfitPaisa,
    required this.operatingNetMarginBps,
    required this.inventoryWriteOffLossPaisa,
    required this.inventoryAuditSurplusPaisa,
    required this.netProfitAfterWriteOffsPaisa,
    required this.taxCollectedNetPaisa,
    required this.salesCount,
    required this.returnsCount,
    required this.purchasesTotalPaisa,
    required this.cashCollectedInflowPaisa,
    required this.customerReceivableBalancePaisa,
    required this.supplierPayableBalancePaisa,
    required this.inventoryCostValuationPaisa,
  });

  final int fromMs;
  final int toMs;
  final int grossSalesRevenueExTaxPaisa;
  final int salesReturnsExTaxPaisa;
  final int netRevenuePaisa;
  final int grossCogsPaisa;
  final int returnedRestockCogsPaisa;
  final int netCogsPaisa;
  final int grossProfitPaisa;
  final int grossMarginBps;
  final int operatingExpensesPaisa;
  final Map<String, int> expensesByCategoryPaisa;
  final int operatingNetProfitPaisa;
  final int operatingNetMarginBps;
  final int inventoryWriteOffLossPaisa;
  final int inventoryAuditSurplusPaisa;
  final int netProfitAfterWriteOffsPaisa;
  final int taxCollectedNetPaisa;
  final int salesCount;
  final int returnsCount;
  final int purchasesTotalPaisa;
  final int cashCollectedInflowPaisa;
  final int customerReceivableBalancePaisa;
  final int supplierPayableBalancePaisa;
  final int inventoryCostValuationPaisa;
}
