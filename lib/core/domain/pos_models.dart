import 'dart:convert';

import 'catalog_inventory_models.dart';
import 'finance_models.dart';
import 'tenancy_models.dart';
import 'value_objects.dart';

/// Supported POS payment tenders for Bangladesh retail counters.
enum PosPaymentMethod {
  cash('cash', 'Cash'),
  bkash('bkash', 'bKash'),
  nagad('nagad', 'Nagad'),
  rocket('rocket', 'Rocket'),
  card('card', 'Card'),
  bankTransfer('bank_transfer', 'Bank Transfer'),
  customerDue('customer_due', 'Customer Due (Baki)');

  const PosPaymentMethod(this.code, this.displayName);

  final String code;
  final String displayName;

  bool get isImmediateTender => this != PosPaymentMethod.customerDue;
  bool get isMfs =>
      this == PosPaymentMethod.bkash ||
      this == PosPaymentMethod.nagad ||
      this == PosPaymentMethod.rocket;

  static PosPaymentMethod fromCode(String code) {
    return PosPaymentMethod.values.firstWhere(
      (m) => m.code == code,
      orElse: () => PosPaymentMethod.cash,
    );
  }
}

enum SaleStatus {
  completed('completed', 'Completed'),
  voided('voided', 'Voided'),
  partiallyReturned('partially_returned', 'Partially Returned'),
  fullyReturned('fully_returned', 'Returned');

  const SaleStatus(this.code, this.displayName);

  final String code;
  final String displayName;

  static SaleStatus fromCode(String code) {
    return SaleStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => SaleStatus.completed,
    );
  }
}

enum SaleStockModeUsed {
  localOnly('local_only', 'Local-Only'),
  onlineAtomic('online_atomic', 'Online Atomic'),
  allocatedOffline('allocated_offline', 'Allocated Offline');

  const SaleStockModeUsed(this.code, this.displayName);

  final String code;
  final String displayName;

  static SaleStockModeUsed fromCode(String code) {
    return SaleStockModeUsed.values.firstWhere(
      (s) => s.code == code,
      orElse: () => SaleStockModeUsed.localOnly,
    );
  }
}

enum SaleSyncState {
  localOnly('local_only', 'Local-Only'),
  pendingSync('pending_sync', 'Pending Cloud Sync'),
  confirmedCloud('confirmed_cloud', 'Confirmed Cloud'),
  conflict('conflict', 'Conflict / Needs Review'),
  rejected('rejected', 'Rejected');

  const SaleSyncState(this.code, this.displayName);

  final String code;
  final String displayName;

  static SaleSyncState fromCode(String code) {
    return SaleSyncState.values.firstWhere(
      (s) => s.code == code,
      orElse: () => SaleSyncState.localOnly,
    );
  }
}

enum SaleReturnType {
  voidSale('void', 'Void Sale'),
  partialReturn('partial_return', 'Partial Return'),
  fullReturn('full_return', 'Full Return');

  const SaleReturnType(this.code, this.displayName);

  final String code;
  final String displayName;

  static SaleReturnType fromCode(String code) {
    return SaleReturnType.values.firstWhere(
      (t) => t.code == code,
      orElse: () => SaleReturnType.partialReturn,
    );
  }
}

enum ReturnRestockCondition {
  restock('restock', 'Restock to Sellable Inventory'),
  damaged('damaged', 'Damaged / Do Not Restock'),
  noInventory('no_inventory', 'Non-Inventory / Manual Item');

  const ReturnRestockCondition(this.code, this.displayName);

  final String code;
  final String displayName;

  static ReturnRestockCondition fromCode(String code) {
    return ReturnRestockCondition.values.firstWhere(
      (c) => c.code == code,
      orElse: () => ReturnRestockCondition.restock,
    );
  }
}

enum CashShiftStatus {
  open('open', 'Open'),
  closed('closed', 'Closed');

  const CashShiftStatus(this.code, this.displayName);

  final String code;
  final String displayName;

  static CashShiftStatus fromCode(String code) {
    return CashShiftStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => CashShiftStatus.open,
    );
  }
}

enum CashDrawerMovementType {
  payIn('pay_in', 'Cash In'),
  payOut('pay_out', 'Cash Out');

  const CashDrawerMovementType(this.code, this.displayName);

  final String code;
  final String displayName;

  static CashDrawerMovementType fromCode(String code) {
    return CashDrawerMovementType.values.firstWhere(
      (t) => t.code == code,
      orElse: () => CashDrawerMovementType.payIn,
    );
  }
}

enum CustomerLedgerEntryType {
  creditSale('credit_sale', 'Credit Sale (Due Added)'),
  duePayment('due_payment', 'Due Collection'),
  saleReturnCredit('sale_return_credit', 'Sale Return / Void Credit'),
  openingDue('opening_due', 'Opening Balance'),
  manualAdjustment('manual_adjustment', 'Manual Adjustment');

  const CustomerLedgerEntryType(this.code, this.displayName);

  final String code;
  final String displayName;

  static CustomerLedgerEntryType fromCode(String code) {
    return CustomerLedgerEntryType.values.firstWhere(
      (e) => e.code == code,
      orElse: () => CustomerLedgerEntryType.creditSale,
    );
  }
}

enum ReceiptFormat {
  a4('a4', 'A4 Invoice'),
  mm80('mm80', '80mm Thermal'),
  mm58('mm58', '58mm Thermal');

  const ReceiptFormat(this.code, this.displayName);

  final String code;
  final String displayName;
}

enum DiscountKind { fixedPaisa, percentBps }

enum StockPolicyViolationCode {
  strictOfflineBlocked,
  allocationRequired,
  allocationExceeded,
  insufficientStock,
  unassignedToStore,
}

class PosStockPolicyException implements Exception {
  const PosStockPolicyException({
    required this.code,
    required this.message,
    this.productName,
    this.availableScaled = 0,
    this.requestedScaled = 0,
    this.canParkCart = false,
  });

  final StockPolicyViolationCode code;
  final String message;
  final String? productName;
  final int availableScaled;
  final int requestedScaled;
  final bool canParkCart;

  @override
  String toString() => message;
}

class PaymentShortfallException implements Exception {
  const PaymentShortfallException(
    this.message, {
    required this.totalPaisa,
    required this.tenderedImmediatePaisa,
    required this.shortfallPaisa,
  });

  final String message;
  final int totalPaisa;
  final int tenderedImmediatePaisa;
  final int shortfallPaisa;

  @override
  String toString() => message;
}

class DiscountCapExceededException implements Exception {
  const DiscountCapExceededException(
    this.message, {
    required this.requestedBps,
    required this.allowedBps,
  });

  final String message;
  final int requestedBps;
  final int allowedBps;

  @override
  String toString() => message;
}

class CreditLimitExceededException implements Exception {
  const CreditLimitExceededException(
    this.message, {
    required this.customerId,
    required this.creditLimitPaisa,
    required this.projectedBalancePaisa,
  });

  final String message;
  final String customerId;
  final int creditLimitPaisa;
  final int projectedBalancePaisa;

  @override
  String toString() => message;
}

class SaleStateException implements Exception {
  const SaleStateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CustomerEntity {
  const CustomerEntity({
    required this.id,
    required this.businessId,
    required this.name,
    this.phone,
    this.email,
    this.address,
    required this.creditLimitPaisa,
    required this.currentBalancePaisa,
    this.notes,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String businessId;
  final String name;
  final String? phone;
  final String? email;
  final String? address;
  final int creditLimitPaisa;
  final int currentBalancePaisa;
  final String? notes;
  final int createdAtMs;
  final int updatedAtMs;
}

class CustomerLedgerEntryEntity {
  const CustomerLedgerEntryEntity({
    required this.id,
    required this.businessId,
    this.storeId,
    required this.customerId,
    required this.entryType,
    required this.amountPaisa,
    required this.balanceAfterPaisa,
    this.referenceType,
    this.referenceId,
    this.paymentMethod,
    this.notes,
    required this.actorUserId,
    this.approvedByUserId,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String? storeId;
  final String customerId;
  final CustomerLedgerEntryType entryType;
  final int amountPaisa;
  final int balanceAfterPaisa;
  final String? referenceType;
  final String? referenceId;
  final String? paymentMethod;
  final String? notes;
  final String actorUserId;
  final String? approvedByUserId;
  final int createdAtMs;
}

class OfflineStockAllocationEntity {
  const OfflineStockAllocationEntity({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.deviceId,
    required this.variantId,
    this.batchId,
    required this.allocationEpochId,
    required this.allocatedQtyScaled,
    required this.consumedQtyScaled,
    required this.status,
    required this.grantedByUserId,
    this.expiresAtMs,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String deviceId;
  final String variantId;
  final String? batchId;
  final String allocationEpochId;
  final int allocatedQtyScaled;
  final int consumedQtyScaled;
  final String status;
  final String grantedByUserId;
  final int? expiresAtMs;
  final int createdAtMs;
  final int updatedAtMs;

  int get remainingQtyScaled => allocatedQtyScaled - consumedQtyScaled;
}

class CashShiftEntity {
  const CashShiftEntity({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.deviceId,
    required this.openedByUserId,
    this.openedByName,
    this.closedByUserId,
    this.closedByName,
    required this.openingCashPaisa,
    required this.cashSalesPaisa,
    required this.cashRefundsPaisa,
    required this.cashInPaisa,
    required this.cashOutPaisa,
    required this.expectedCashPaisa,
    this.countedCashPaisa,
    this.variancePaisa,
    required this.status,
    this.notes,
    required this.openedAtMs,
    this.closedAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String deviceId;
  final String openedByUserId;
  final String? openedByName;
  final String? closedByUserId;
  final String? closedByName;
  final int openingCashPaisa;
  final int cashSalesPaisa;
  final int cashRefundsPaisa;
  final int cashInPaisa;
  final int cashOutPaisa;
  final int expectedCashPaisa;
  final int? countedCashPaisa;
  final int? variancePaisa;
  final CashShiftStatus status;
  final String? notes;
  final int openedAtMs;
  final int? closedAtMs;
}

class CashDrawerMovementEntity {
  const CashDrawerMovementEntity({
    required this.id,
    required this.shiftId,
    required this.movementType,
    required this.amountPaisa,
    required this.reason,
    required this.actorUserId,
    required this.createdAtMs,
  });

  final String id;
  final String shiftId;
  final CashDrawerMovementType movementType;
  final int amountPaisa;
  final String reason;
  final String actorUserId;
  final int createdAtMs;
}

class CartLineDraft {
  const CartLineDraft({
    required this.lineKey,
    this.productId,
    this.variantId,
    this.batchId,
    this.batchNumber,
    this.unitId,
    this.unitSymbol = 'pcs',
    this.unitMultiplierScaled = ScaledQty.scale,
    required this.productName,
    this.variantName = 'Default',
    this.sku,
    required this.qtyScaled,
    required this.unitPricePaisa,
    required this.originalUnitPricePaisa,
    this.discountKind = DiscountKind.fixedPaisa,
    this.discountValue = 0,
    this.taxRateBps = 0,
    this.trackInventory = true,
    this.isManualItem = false,
  });

  final String lineKey;
  final String? productId;
  final String? variantId;
  final String? batchId;
  final String? batchNumber;
  final String? unitId;
  final String unitSymbol;
  final int unitMultiplierScaled;
  final String productName;
  final String variantName;
  final String? sku;
  final int qtyScaled;
  final int unitPricePaisa;
  final int originalUnitPricePaisa;
  final DiscountKind discountKind;
  final int discountValue;
  final int taxRateBps;
  final bool trackInventory;
  final bool isManualItem;

  int get baseQtyScaled => UnitConversionCalculator.convertToBaseScaled(
    inputQtyScaled: qtyScaled,
    factorToBaseScaled: unitMultiplierScaled,
  );

  int get grossAmountPaisa => DecimalMoneyMath.lineValuePaisa(
    qtyScaled: qtyScaled,
    unitAmountPaisa: unitPricePaisa,
  );

  int computeLineDiscountPaisa() {
    final gross = grossAmountPaisa;
    if (gross <= 0 || discountValue <= 0) {
      return 0;
    }
    final computed = switch (discountKind) {
      DiscountKind.fixedPaisa => discountValue,
      DiscountKind.percentBps => DecimalMoneyMath.applyRateBps(
        basePaisa: gross,
        rateBps: discountValue,
      ),
    };
    return computed > gross ? gross : computed;
  }

  int computeLineTaxPaisa({required bool taxInclusive}) {
    final taxable = grossAmountPaisa - computeLineDiscountPaisa();
    if (taxable <= 0 || taxRateBps <= 0) {
      return 0;
    }
    if (taxInclusive) {
      return DecimalMoneyMath.divideRoundHalfUp(
        BigInt.from(taxable) * BigInt.from(taxRateBps),
        BigInt.from(10000 + taxRateBps),
      );
    }
    return DecimalMoneyMath.applyRateBps(
      basePaisa: taxable,
      rateBps: taxRateBps,
    );
  }

  int computeLineTotalPaisa({required bool taxInclusive}) {
    final afterDiscount = grossAmountPaisa - computeLineDiscountPaisa();
    return taxInclusive
        ? afterDiscount
        : afterDiscount + computeLineTaxPaisa(taxInclusive: false);
  }

  CartLineDraft copyWith({
    String? lineKey,
    String? batchId,
    bool clearBatch = false,
    String? batchNumber,
    String? unitId,
    String? unitSymbol,
    int? unitMultiplierScaled,
    int? qtyScaled,
    int? unitPricePaisa,
    DiscountKind? discountKind,
    int? discountValue,
    int? taxRateBps,
  }) {
    return CartLineDraft(
      lineKey: lineKey ?? this.lineKey,
      productId: productId,
      variantId: variantId,
      batchId: clearBatch ? null : (batchId ?? this.batchId),
      batchNumber: clearBatch ? null : (batchNumber ?? this.batchNumber),
      unitId: unitId ?? this.unitId,
      unitSymbol: unitSymbol ?? this.unitSymbol,
      unitMultiplierScaled: unitMultiplierScaled ?? this.unitMultiplierScaled,
      productName: productName,
      variantName: variantName,
      sku: sku,
      qtyScaled: qtyScaled ?? this.qtyScaled,
      unitPricePaisa: unitPricePaisa ?? this.unitPricePaisa,
      originalUnitPricePaisa: originalUnitPricePaisa,
      discountKind: discountKind ?? this.discountKind,
      discountValue: discountValue ?? this.discountValue,
      taxRateBps: taxRateBps ?? this.taxRateBps,
      trackInventory: trackInventory,
      isManualItem: isManualItem,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'lineKey': lineKey,
    'productId': productId,
    'variantId': variantId,
    'batchId': batchId,
    'batchNumber': batchNumber,
    'unitId': unitId,
    'unitSymbol': unitSymbol,
    'unitMultiplierScaled': unitMultiplierScaled,
    'productName': productName,
    'variantName': variantName,
    'sku': sku,
    'qtyScaled': qtyScaled,
    'unitPricePaisa': unitPricePaisa,
    'originalUnitPricePaisa': originalUnitPricePaisa,
    'discountKind': discountKind.name,
    'discountValue': discountValue,
    'taxRateBps': taxRateBps,
    'trackInventory': trackInventory,
    'isManualItem': isManualItem,
  };

  factory CartLineDraft.fromJson(Map<String, dynamic> json) {
    final kindName = json['discountKind'] as String? ?? 'fixedPaisa';
    return CartLineDraft(
      lineKey: json['lineKey'] as String,
      productId: json['productId'] as String?,
      variantId: json['variantId'] as String?,
      batchId: json['batchId'] as String?,
      batchNumber: json['batchNumber'] as String?,
      unitId: json['unitId'] as String?,
      unitSymbol: json['unitSymbol'] as String? ?? 'pcs',
      unitMultiplierScaled:
          (json['unitMultiplierScaled'] as num?)?.toInt() ?? ScaledQty.scale,
      productName: json['productName'] as String,
      variantName: json['variantName'] as String? ?? 'Default',
      sku: json['sku'] as String?,
      qtyScaled: (json['qtyScaled'] as num).toInt(),
      unitPricePaisa: (json['unitPricePaisa'] as num).toInt(),
      originalUnitPricePaisa:
          (json['originalUnitPricePaisa'] as num?)?.toInt() ??
          (json['unitPricePaisa'] as num).toInt(),
      discountKind: DiscountKind.values.firstWhere(
        (d) => d.name == kindName,
        orElse: () => DiscountKind.fixedPaisa,
      ),
      discountValue: (json['discountValue'] as num?)?.toInt() ?? 0,
      taxRateBps: (json['taxRateBps'] as num?)?.toInt() ?? 0,
      trackInventory: json['trackInventory'] as bool? ?? true,
      isManualItem: json['isManualItem'] as bool? ?? false,
    );
  }
}

class HeldCartPayload {
  const HeldCartPayload({
    required this.lines,
    this.customerId,
    this.customerName,
    this.cartDiscountKind = DiscountKind.fixedPaisa,
    this.cartDiscountValue = 0,
    this.taxInclusive = false,
    this.notes,
  });

  final List<CartLineDraft> lines;
  final String? customerId;
  final String? customerName;
  final DiscountKind cartDiscountKind;
  final int cartDiscountValue;
  final bool taxInclusive;
  final String? notes;

  String toJsonString() => jsonEncode(<String, Object?>{
    'lines': lines.map((e) => e.toJson()).toList(),
    'customerId': customerId,
    'customerName': customerName,
    'cartDiscountKind': cartDiscountKind.name,
    'cartDiscountValue': cartDiscountValue,
    'taxInclusive': taxInclusive,
    'notes': notes,
  });

  factory HeldCartPayload.fromJsonString(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final kindName = decoded['cartDiscountKind'] as String? ?? 'fixedPaisa';
    final rawLines = (decoded['lines'] as List<dynamic>? ?? const <dynamic>[])
        .map((e) => CartLineDraft.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    return HeldCartPayload(
      lines: rawLines,
      customerId: decoded['customerId'] as String?,
      customerName: decoded['customerName'] as String?,
      cartDiscountKind: DiscountKind.values.firstWhere(
        (d) => d.name == kindName,
        orElse: () => DiscountKind.fixedPaisa,
      ),
      cartDiscountValue: (decoded['cartDiscountValue'] as num?)?.toInt() ?? 0,
      taxInclusive: decoded['taxInclusive'] as bool? ?? false,
      notes: decoded['notes'] as String?,
    );
  }
}

class HeldCartEntity {
  const HeldCartEntity({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.deviceId,
    required this.cashierUserId,
    this.customerId,
    required this.label,
    required this.payload,
    required this.itemCount,
    required this.totalPaisa,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String deviceId;
  final String cashierUserId;
  final String? customerId;
  final String label;
  final HeldCartPayload payload;
  final int itemCount;
  final int totalPaisa;
  final int createdAtMs;
  final int updatedAtMs;
}

class PosPricingBreakdown {
  const PosPricingBreakdown({
    required this.grossSubtotalPaisa,
    required this.lineDiscountTotalPaisa,
    required this.cartDiscountPaisa,
    required this.totalDiscountPaisa,
    required this.taxTotalPaisa,
    required this.roundingPaisa,
    required this.grandTotalPaisa,
    required this.effectiveDiscountBps,
    required this.hasPriceOverride,
    required this.lineTotalsPaisa,
    required this.lineDiscountsPaisa,
    required this.lineTaxesPaisa,
  });

  final int grossSubtotalPaisa;
  final int lineDiscountTotalPaisa;
  final int cartDiscountPaisa;
  final int totalDiscountPaisa;
  final int taxTotalPaisa;
  final int roundingPaisa;
  final int grandTotalPaisa;
  final int effectiveDiscountBps;
  final bool hasPriceOverride;
  final List<int> lineTotalsPaisa;
  final List<int> lineDiscountsPaisa;
  final List<int> lineTaxesPaisa;
}

/// Pure-Dart integer-paisa cart and payment pricing engine shared between
/// Flutter POS UI, Drift repository commit validation, and unit tests.
abstract final class PosPricingCalculator {
  static PosPricingBreakdown compute({
    required List<CartLineDraft> lines,
    DiscountKind cartDiscountKind = DiscountKind.fixedPaisa,
    int cartDiscountValue = 0,
    int cartTaxRateBps = 0,
    bool taxInclusive = false,
    int roundingPaisa = 0,
  }) {
    var grossSubtotal = 0;
    var lineDiscountTotal = 0;
    var hasOverride = false;
    final lineDiscounts = <int>[];
    final lineAfterDiscounts = <int>[];

    for (final line in lines) {
      if (line.unitPricePaisa != line.originalUnitPricePaisa &&
          !line.isManualItem) {
        hasOverride = true;
      }
      final gross = line.grossAmountPaisa;
      final disc = line.computeLineDiscountPaisa();
      grossSubtotal += gross;
      lineDiscountTotal += disc;
      lineDiscounts.add(disc);
      lineAfterDiscounts.add(gross - disc);
    }

    final afterLineDiscountsTotal = grossSubtotal - lineDiscountTotal;
    var cartDiscount = 0;
    if (afterLineDiscountsTotal > 0 && cartDiscountValue > 0) {
      cartDiscount = switch (cartDiscountKind) {
        DiscountKind.fixedPaisa => cartDiscountValue,
        DiscountKind.percentBps => DecimalMoneyMath.applyRateBps(
          basePaisa: afterLineDiscountsTotal,
          rateBps: cartDiscountValue,
        ),
      };
      if (cartDiscount > afterLineDiscountsTotal) {
        cartDiscount = afterLineDiscountsTotal;
      }
    }

    final netMerchandiseAfterAllDiscounts =
        afterLineDiscountsTotal - cartDiscount;

    // Distribute cart discount proportionally per line before line tax calc so
    // tax and line totals reconcile down to the single paisa.
    final cartDiscShares = DecimalMoneyMath.allocateProportionally(
      totalAmountPaisa: cartDiscount,
      weights: lineAfterDiscounts,
    );
    final lineTaxes = <int>[];
    final lineTotals = <int>[];
    var totalTax = 0;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lineTaxable = lineAfterDiscounts[i] - cartDiscShares[i];
      final effectiveTaxBps = line.taxRateBps > 0
          ? line.taxRateBps
          : cartTaxRateBps;
      final int taxPaisa;
      if (lineTaxable <= 0 || effectiveTaxBps <= 0) {
        taxPaisa = 0;
      } else if (taxInclusive) {
        taxPaisa = DecimalMoneyMath.divideRoundHalfUp(
          BigInt.from(lineTaxable) * BigInt.from(effectiveTaxBps),
          BigInt.from(10000 + effectiveTaxBps),
        );
      } else {
        taxPaisa = DecimalMoneyMath.applyRateBps(
          basePaisa: lineTaxable,
          rateBps: effectiveTaxBps,
        );
      }
      totalTax += taxPaisa;
      lineTaxes.add(taxPaisa);
      lineTotals.add(taxInclusive ? lineTaxable : (lineTaxable + taxPaisa));
    }

    final grandTotal =
        (taxInclusive
            ? netMerchandiseAfterAllDiscounts
            : netMerchandiseAfterAllDiscounts + totalTax) +
        roundingPaisa;

    final totalDiscount = lineDiscountTotal + cartDiscount;
    final effectiveDiscountBps = DecimalMoneyMath.ratioBps(
      numeratorPaisa: totalDiscount,
      denominatorPaisa: grossSubtotal,
    );

    return PosPricingBreakdown(
      grossSubtotalPaisa: grossSubtotal,
      lineDiscountTotalPaisa: lineDiscountTotal,
      cartDiscountPaisa: cartDiscount,
      totalDiscountPaisa: totalDiscount,
      taxTotalPaisa: totalTax,
      roundingPaisa: roundingPaisa,
      grandTotalPaisa: grandTotal < 0 ? 0 : grandTotal,
      effectiveDiscountBps: effectiveDiscountBps,
      hasPriceOverride: hasOverride,
      lineTotalsPaisa: lineTotals,
      lineDiscountsPaisa: lineDiscounts,
      lineTaxesPaisa: lineTaxes,
    );
  }
}

class SalePaymentInput {
  const SalePaymentInput({
    required this.method,
    required this.amountPaisa,
    this.transactionRef,
  });

  final PosPaymentMethod method;
  final int amountPaisa;
  final String? transactionRef;
}

class SaleCheckoutInput {
  const SaleCheckoutInput({
    required this.idempotencyKey,
    required this.lines,
    required this.payments,
    this.customerId,
    this.cartDiscountKind = DiscountKind.fixedPaisa,
    this.cartDiscountValue = 0,
    this.cartTaxRateBps = 0,
    this.taxInclusive = false,
    this.roundingPaisa = 0,
    this.allowPartialDue = false,
    this.isOnline = true,
    this.notes,
    this.heldCartIdToDelete,
    this.supervisorOverrideUserId,
    this.supervisorOverrideReason,
  });

  final String idempotencyKey;
  final List<CartLineDraft> lines;
  final List<SalePaymentInput> payments;
  final String? customerId;
  final DiscountKind cartDiscountKind;
  final int cartDiscountValue;
  final int cartTaxRateBps;
  final bool taxInclusive;
  final int roundingPaisa;
  final bool allowPartialDue;
  final bool isOnline;
  final String? notes;
  final String? heldCartIdToDelete;
  final String? supervisorOverrideUserId;
  final String? supervisorOverrideReason;
}

class SaleItemEntity {
  const SaleItemEntity({
    required this.id,
    required this.saleId,
    this.productId,
    this.variantId,
    this.batchId,
    this.unitId,
    required this.unitSymbolSnapshot,
    required this.isManualItem,
    this.skuSnapshot,
    required this.productNameSnapshot,
    required this.variantNameSnapshot,
    required this.qtyScaled,
    required this.baseQtyScaled,
    required this.unitMultiplierScaled,
    required this.unitPricePaisa,
    required this.originalUnitPricePaisa,
    this.unitCostPaisa,
    required this.discountPaisa,
    required this.taxRateBps,
    required this.taxPaisa,
    required this.lineTotalPaisa,
    required this.returnedQtyScaled,
  });

  final String id;
  final String saleId;
  final String? productId;
  final String? variantId;
  final String? batchId;
  final String? unitId;
  final String unitSymbolSnapshot;
  final bool isManualItem;
  final String? skuSnapshot;
  final String productNameSnapshot;
  final String variantNameSnapshot;
  final int qtyScaled;
  final int baseQtyScaled;
  final int unitMultiplierScaled;
  final int unitPricePaisa;
  final int originalUnitPricePaisa;

  /// Null when session does not hold `catalog.view_cost`.
  final int? unitCostPaisa;
  final int discountPaisa;
  final int taxRateBps;
  final int taxPaisa;
  final int lineTotalPaisa;
  final int returnedQtyScaled;

  int get returnableQtyScaled => qtyScaled - returnedQtyScaled;
}

class SalePaymentEntity {
  const SalePaymentEntity({
    required this.id,
    required this.saleId,
    required this.method,
    required this.amountPaisa,
    required this.tenderedPaisa,
    this.transactionRef,
    required this.receivedAtMs,
  });

  final String id;
  final String saleId;
  final PosPaymentMethod method;
  final int amountPaisa;
  final int tenderedPaisa;
  final String? transactionRef;
  final int receivedAtMs;
}

class SaleReturnItemEntity {
  const SaleReturnItemEntity({
    required this.id,
    required this.saleReturnId,
    required this.saleItemId,
    this.variantId,
    this.batchId,
    required this.qtyScaled,
    required this.baseQtyScaled,
    required this.restockCondition,
    required this.refundAmountPaisa,
  });

  final String id;
  final String saleReturnId;
  final String saleItemId;
  final String? variantId;
  final String? batchId;
  final int qtyScaled;
  final int baseQtyScaled;
  final ReturnRestockCondition restockCondition;
  final int refundAmountPaisa;
}

class SaleReturnRecord {
  const SaleReturnRecord({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.deviceId,
    required this.saleId,
    this.shiftId,
    required this.returnNumber,
    required this.returnType,
    required this.subtotalRefundPaisa,
    required this.taxRefundPaisa,
    required this.totalRefundPaisa,
    required this.refundMethod,
    required this.reason,
    required this.cashierUserId,
    this.approvedByUserId,
    required this.idempotencyKey,
    required this.createdAtMs,
    required this.items,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String deviceId;
  final String saleId;
  final String? shiftId;
  final String returnNumber;
  final SaleReturnType returnType;
  final int subtotalRefundPaisa;
  final int taxRefundPaisa;
  final int totalRefundPaisa;
  final String refundMethod;
  final String reason;
  final String cashierUserId;
  final String? approvedByUserId;
  final String idempotencyKey;
  final int createdAtMs;
  final List<SaleReturnItemEntity> items;
}

class SaleRecord {
  const SaleRecord({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.storeName,
    required this.deviceId,
    this.shiftId,
    required this.cashierUserId,
    this.cashierName,
    this.discountApprovedByUserId,
    this.customerId,
    this.customerNameSnapshot,
    required this.invoiceNumber,
    required this.status,
    required this.stockModeUsed,
    required this.syncState,
    this.allocationEpochId,
    required this.subtotalPaisa,
    required this.discountPaisa,
    required this.taxPaisa,
    required this.taxInclusive,
    required this.roundingPaisa,
    required this.totalPaisa,
    required this.paidPaisa,
    required this.duePaisa,
    required this.changeGivenPaisa,
    this.cogsTotalPaisa,
    this.notes,
    required this.idempotencyKey,
    required this.soldAtMs,
    this.cloudConfirmedAtMs,
    required this.items,
    required this.payments,
    this.returns = const <SaleReturnRecord>[],
  });

  final String id;
  final String businessId;
  final String storeId;
  final String storeName;
  final String deviceId;
  final String? shiftId;
  final String cashierUserId;
  final String? cashierName;
  final String? discountApprovedByUserId;
  final String? customerId;
  final String? customerNameSnapshot;
  final String invoiceNumber;
  final SaleStatus status;
  final SaleStockModeUsed stockModeUsed;
  final SaleSyncState syncState;
  final String? allocationEpochId;
  final int subtotalPaisa;
  final int discountPaisa;
  final int taxPaisa;
  final bool taxInclusive;
  final int roundingPaisa;
  final int totalPaisa;
  final int paidPaisa;
  final int duePaisa;
  final int changeGivenPaisa;

  /// Null when session does not hold `catalog.view_cost`.
  final int? cogsTotalPaisa;
  final String? notes;
  final String idempotencyKey;
  final int soldAtMs;
  final int? cloudConfirmedAtMs;
  final List<SaleItemEntity> items;
  final List<SalePaymentEntity> payments;
  final List<SaleReturnRecord> returns;
}

class SaleCheckoutResult {
  const SaleCheckoutResult({
    required this.sale,
    required this.wasIdempotentReplay,
  });

  final SaleRecord sale;
  final bool wasIdempotentReplay;
}

class SaleReturnLineInput {
  const SaleReturnLineInput({
    required this.saleItemId,
    required this.qtyScaled,
    this.restockCondition = ReturnRestockCondition.restock,
  });

  final String saleItemId;
  final int qtyScaled;
  final ReturnRestockCondition restockCondition;
}

class SaleReturnInput {
  const SaleReturnInput({
    required this.idempotencyKey,
    required this.saleId,
    required this.items,
    required this.refundMethod,
    required this.reason,
    this.supervisorOverrideUserId,
  });

  final String idempotencyKey;
  final String saleId;
  final List<SaleReturnLineInput> items;
  final String refundMethod;
  final String reason;
  final String? supervisorOverrideUserId;
}

class SaleVoidInput {
  const SaleVoidInput({
    required this.idempotencyKey,
    required this.saleId,
    required this.reason,
    this.refundMethod = 'cash',
    this.supervisorOverrideUserId,
  });

  final String idempotencyKey;
  final String saleId;
  final String reason;
  final String refundMethod;
  final String? supervisorOverrideUserId;
}

class PosStockPolicyStatus {
  const PosStockPolicyStatus({
    required this.deploymentMode,
    required this.offlineStockMode,
    required this.isOnline,
    required this.canCheckoutTrackedItems,
    required this.modeLabel,
    required this.description,
  });

  final DeploymentMode deploymentMode;
  final OfflineStockMode offlineStockMode;
  final bool isOnline;
  final bool canCheckoutTrackedItems;
  final String modeLabel;
  final String description;
}

abstract final class PosStockPolicyEvaluator {
  static PosStockPolicyStatus evaluate(
    AuthenticatedStaffSession session, {
    required bool isOnline,
  }) {
    final deploy = session.business.deploymentMode;
    final stockMode = session.activeStore.offlineStockMode;

    if (deploy == DeploymentMode.localOnly) {
      return const PosStockPolicyStatus(
        deploymentMode: DeploymentMode.localOnly,
        offlineStockMode: OfflineStockMode.strict,
        isOnline: false,
        canCheckoutTrackedItems: true,
        modeLabel: 'Local-Only Register',
        description: 'Local SQLite is authoritative. Sales commit immediately.',
      );
    }

    if (isOnline) {
      return PosStockPolicyStatus(
        deploymentMode: deploy,
        offlineStockMode: stockMode,
        isOnline: true,
        canCheckoutTrackedItems: true,
        modeLabel:
            'Cloud Connected (${stockMode == OfflineStockMode.strict ? 'Strict' : 'Allocated'})',
        description:
            'Validates against store stock and queues confirmed sync records.',
      );
    }

    if (stockMode == OfflineStockMode.strict) {
      return const PosStockPolicyStatus(
        deploymentMode: DeploymentMode.cloudSynced,
        offlineStockMode: OfflineStockMode.strict,
        isOnline: false,
        canCheckoutTrackedItems: false,
        modeLabel: 'Offline · Strict Stock Block',
        description: 'Tracked inventory cannot finalize while offline. Hold/Park cart or connect network.',
      );
    }

    return const PosStockPolicyStatus(
      deploymentMode: DeploymentMode.cloudSynced,
      offlineStockMode: OfflineStockMode.allocated,
      isOnline: false,
      canCheckoutTrackedItems: true,
      modeLabel: 'Offline · Allocated Stock',
      description: 'Deducts from pre-allocated offline device quota only (Pending Cloud Sync).',
    );
  }
}
