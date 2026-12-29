import 'value_objects.dart';

/// Retail vertical presets tailored for Bangladesh shops.
enum ProductVerticalType {
  general('general', 'General Retail'),
  grocery('grocery', 'Grocery & Super Shop'),
  pharmacy('pharmacy', 'Pharmacy & Healthcare'),
  electronics('electronics', 'Electronics & Gadgets'),
  clothing('clothing', 'Clothing & Apparel'),
  superShop('super_shop', 'Super Shop');

  const ProductVerticalType(this.code, this.displayName);

  final String code;
  final String displayName;

  bool get defaultsToBatchExpiry => this == ProductVerticalType.pharmacy;

  static ProductVerticalType fromCode(String code) {
    return ProductVerticalType.values.firstWhere(
      (v) => v.code == code,
      orElse: () => ProductVerticalType.general,
    );
  }

  static ProductVerticalType fromBusinessCategory(BusinessCategory category) {
    return switch (category) {
      BusinessCategory.grocery => ProductVerticalType.grocery,
      BusinessCategory.pharmacy => ProductVerticalType.pharmacy,
      BusinessCategory.superShop => ProductVerticalType.superShop,
      BusinessCategory.electronics => ProductVerticalType.electronics,
      BusinessCategory.clothing => ProductVerticalType.clothing,
      BusinessCategory.other => ProductVerticalType.general,
    };
  }
}

/// Supported barcode formats across mobile cameras, Windows HID scanners,
/// QR codes, and internal store labels.
enum BarcodeSymbology {
  ean13('ean13', 'EAN-13'),
  ean8('ean8', 'EAN-8'),
  upcA('upc_a', 'UPC-A'),
  upcE('upc_e', 'UPC-E'),
  code128('code128', 'Code 128'),
  qr('qr', 'QR Code'),
  custom('custom', 'Custom / Alias');

  const BarcodeSymbology(this.code, this.displayName);

  final String code;
  final String displayName;

  static BarcodeSymbology fromCode(String code) {
    return BarcodeSymbology.values.firstWhere(
      (s) => s.code == code,
      orElse: () => BarcodeSymbology.custom,
    );
  }
}

/// Classifies and validates GS1/retail barcodes without ever assuming a barcode
/// encodes product name or pricing metadata.
abstract final class BarcodeClassifier {
  static final RegExp _digitsOnly = RegExp(r'^\d+$');
  static final RegExp _asciiPrintable = RegExp(r'^[\x20-\x7E]+$');

  static BarcodeSymbology classify(String rawValue) {
    final trimmed = rawValue.trim();
    if (trimmed.isEmpty) {
      return BarcodeSymbology.custom;
    }
    if (_digitsOnly.hasMatch(trimmed)) {
      if (trimmed.length == 13) {
        return BarcodeSymbology.ean13;
      }
      if (trimmed.length == 12) {
        return BarcodeSymbology.upcA;
      }
      if (trimmed.length == 8) {
        return isValidEanUpcCheckDigit(trimmed)
            ? BarcodeSymbology.ean8
            : BarcodeSymbology.upcE;
      }
      if (trimmed.length == 6 || trimmed.length == 7) {
        return BarcodeSymbology.upcE;
      }
    }
    if (trimmed.contains('://') ||
        trimmed.contains('\n') ||
        trimmed.startsWith('{') ||
        trimmed.length > 24) {
      return BarcodeSymbology.qr;
    }
    if (_asciiPrintable.hasMatch(trimmed) && !trimmed.contains(' ')) {
      return BarcodeSymbology.code128;
    }
    return BarcodeSymbology.custom;
  }

  /// Validates standard modulo-10 GS1 check digits for EAN-13, EAN-8, and UPC-A.
  static bool isValidEanUpcCheckDigit(String numericCode) {
    final code = numericCode.trim();
    if (!_digitsOnly.hasMatch(code)) {
      return false;
    }
    if (code.length != 8 && code.length != 12 && code.length != 13) {
      return false;
    }
    final digits = code.split('').map(int.parse).toList();
    final checkDigit = digits.last;
    final body = digits.sublist(0, digits.length - 1);
    var sum = 0;
    for (var i = 0; i < body.length; i++) {
      final fromRightIndex = body.length - 1 - i;
      final weight = (i % 2 == 0) ? 3 : 1;
      sum += body[fromRightIndex] * weight;
    }
    final expected = (10 - (sum % 10)) % 10;
    return expected == checkDigit;
  }
}

enum StockMovementType {
  opening('opening', 'Opening Stock'),
  adjustmentIn('adjustment_in', 'Stock Addition'),
  adjustmentOut('adjustment_out', 'Stock Deduction'),
  transferIn('transfer_in', 'Transfer In'),
  transferOut('transfer_out', 'Transfer Out'),
  purchaseIn('purchase_in', 'Purchase Intake'),
  saleOut('sale_out', 'Sale Deduction'),
  saleReturnIn('sale_return_in', 'Sale Return'),
  saleVoidIn('sale_void_in', 'Sale Void Reversal'),
  importIn('import_in', 'Spreadsheet Import');

  const StockMovementType(this.code, this.displayName);

  final String code;
  final String displayName;

  static StockMovementType fromCode(String code) {
    return StockMovementType.values.firstWhere(
      (m) => m.code == code,
      orElse: () => StockMovementType.adjustmentIn,
    );
  }
}

/// Mandatory structured reasons for manual stock adjustments and ledger entries.
enum StockAdjustmentReason {
  openingStock('opening_stock', 'Opening Stock Count', true, false),
  restock('restock', 'Manual Restock / Intake', true, false),
  countCorrection('count_correction', 'Physical Count Correction', true, true),
  damage('damage', 'Damaged / Broken Goods', false, true),
  expired('expired', 'Expired Stock Write-Off', false, true),
  theftLoss('theft_loss', 'Theft / Shrinkage Loss', false, true),
  transfer('transfer', 'Inter-Store Stock Transfer', true, true),
  bulkImport('bulk_import', 'Spreadsheet Import', true, false),
  other('other', 'Other Authorized Reason', true, true);

  const StockAdjustmentReason(
    this.code,
    this.displayName,
    this.allowsIncrease,
    this.allowsDecrease,
  );

  final String code;
  final String displayName;
  final bool allowsIncrease;
  final bool allowsDecrease;

  static StockAdjustmentReason fromCode(String code) {
    return StockAdjustmentReason.values.firstWhere(
      (r) => r.code == code,
      orElse: () => StockAdjustmentReason.other,
    );
  }
}

class InsufficientStockException implements Exception {
  const InsufficientStockException(
    this.message, {
    required this.availableScaled,
    required this.requestedScaled,
  });

  final String message;
  final int availableScaled;
  final int requestedScaled;

  @override
  String toString() => message;
}

class CategoryEntity {
  const CategoryEntity({
    required this.id,
    required this.businessId,
    this.parentId,
    required this.name,
    this.sortOrder = 0,
  });

  final String id;
  final String businessId;
  final String? parentId;
  final String name;
  final int sortOrder;
}

class BrandEntity {
  const BrandEntity({
    required this.id,
    required this.businessId,
    required this.name,
  });

  final String id;
  final String businessId;
  final String name;
}

class MeasureUnitEntity {
  const MeasureUnitEntity({
    required this.id,
    required this.businessId,
    required this.name,
    required this.symbol,
    required this.isFractional,
    required this.isSystemDefault,
    this.baseUnitId,
    this.conversionFactorScaled = ScaledQty.scale,
  });

  final String id;
  final String businessId;
  final String name;
  final String symbol;
  final bool isFractional;
  final bool isSystemDefault;
  final String? baseUnitId;
  final int conversionFactorScaled;
}

class ProductUnitConversionEntity {
  const ProductUnitConversionEntity({
    required this.id,
    required this.businessId,
    required this.productId,
    required this.unitId,
    required this.unitName,
    required this.unitSymbol,
    required this.factorToBaseScaled,
  });

  final String id;
  final String businessId;
  final String productId;
  final String unitId;
  final String unitName;
  final String unitSymbol;
  final int factorToBaseScaled;
}

class SupplierSummary {
  const SupplierSummary({
    required this.id,
    required this.businessId,
    required this.name,
    this.contactPerson,
    this.phone,
    this.address,
  });

  final String id;
  final String businessId;
  final String name;
  final String? contactPerson;
  final String? phone;
  final String? address;
}

class ProductBarcodeEntity {
  const ProductBarcodeEntity({
    required this.id,
    required this.businessId,
    required this.productId,
    required this.variantId,
    required this.barcodeValue,
    required this.symbology,
    required this.isPrimary,
  });

  final String id;
  final String businessId;
  final String productId;
  final String variantId;
  final String barcodeValue;
  final BarcodeSymbology symbology;
  final bool isPrimary;
}

class ProductVariantEntity {
  const ProductVariantEntity({
    required this.id,
    required this.businessId,
    required this.productId,
    required this.sku,
    required this.variantName,
    this.attributesJson,
    this.purchasePricePaisa,
    required this.sellingPricePaisa,
    required this.isActive,
  });

  final String id;
  final String businessId;
  final String productId;
  final String sku;
  final String variantName;
  final String? attributesJson;

  /// Null when current role does not hold `catalog.view_cost`.
  final int? purchasePricePaisa;
  final int sellingPricePaisa;
  final bool isActive;
}

class ProductBatchBalanceEntity {
  const ProductBatchBalanceEntity({
    required this.batchId,
    required this.storeId,
    required this.variantId,
    required this.batchNumber,
    this.manufactureDateMs,
    this.expiryDateMs,
    this.purchasePricePaisa,
    this.sellingPricePaisa,
    required this.onHandQtyScaled,
  });

  final String batchId;
  final String storeId;
  final String variantId;
  final String batchNumber;
  final int? manufactureDateMs;
  final int? expiryDateMs;
  final int? purchasePricePaisa;
  final int? sellingPricePaisa;
  final int onHandQtyScaled;

  bool isExpiredAt(int nowUtcMs) =>
      expiryDateMs != null && expiryDateMs! <= nowUtcMs;

  bool isExpiringWithinDays(int nowUtcMs, int days) {
    if (expiryDateMs == null) return false;
    final cutoffMs = nowUtcMs + (days * Duration.millisecondsPerDay);
    return expiryDateMs! <= cutoffMs;
  }
}

class ProductStoreStockSummary {
  const ProductStoreStockSummary({
    required this.storeId,
    required this.storeName,
    required this.storeCode,
    required this.isAssigned,
    required this.onHandQtyScaled,
    required this.allocatedOfflineQtyScaled,
    this.minStockOverrideScaled,
    this.avgCostPaisa,
    this.batches = const <ProductBatchBalanceEntity>[],
  });

  final String storeId;
  final String storeName;
  final String storeCode;
  final bool isAssigned;
  final int onHandQtyScaled;
  final int allocatedOfflineQtyScaled;
  final int? minStockOverrideScaled;
  final int? avgCostPaisa;
  final List<ProductBatchBalanceEntity> batches;

  int get availablePoolScaled => onHandQtyScaled - allocatedOfflineQtyScaled;
}

class ProductAggregate {
  const ProductAggregate({
    required this.id,
    required this.businessId,
    required this.name,
    required this.primarySku,
    this.brand,
    this.category,
    this.supplier,
    this.baseUnit,
    this.genericName,
    required this.verticalType,
    required this.trackInventory,
    required this.trackBatchExpiry,
    required this.lowStockThresholdScaled,
    this.imagePath,
    this.description,
    required this.isActive,
    required this.variants,
    required this.barcodes,
    required this.unitConversions,
    required this.assignedStoreIds,
    required this.storeStocks,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String businessId;
  final String name;
  final String primarySku;
  final BrandEntity? brand;
  final CategoryEntity? category;
  final SupplierSummary? supplier;
  final MeasureUnitEntity? baseUnit;
  final String? genericName;
  final ProductVerticalType verticalType;
  final bool trackInventory;
  final bool trackBatchExpiry;
  final int lowStockThresholdScaled;
  final String? imagePath;
  final String? description;
  final bool isActive;
  final List<ProductVariantEntity> variants;
  final List<ProductBarcodeEntity> barcodes;
  final List<ProductUnitConversionEntity> unitConversions;
  final List<String> assignedStoreIds;
  final List<ProductStoreStockSummary> storeStocks;
  final int createdAtMs;
  final int updatedAtMs;

  ProductVariantEntity get primaryVariant => variants.first;

  int totalOnHandForStore(String? storeId) {
    if (storeId == null) {
      return storeStocks.fold<int>(0, (sum, s) => sum + s.onHandQtyScaled);
    }
    for (final s in storeStocks) {
      if (s.storeId == storeId) {
        return s.onHandQtyScaled;
      }
    }
    return 0;
  }

  int effectiveMinStockForStore(String? storeId) {
    if (storeId != null) {
      for (final s in storeStocks) {
        if (s.storeId == storeId && s.minStockOverrideScaled != null) {
          return s.minStockOverrideScaled!;
        }
      }
    }
    return lowStockThresholdScaled;
  }

  bool isLowStockForStore(String? storeId) {
    if (!trackInventory || !isActive) return false;
    final threshold = effectiveMinStockForStore(storeId);
    if (threshold <= 0) return false;
    return totalOnHandForStore(storeId) <= threshold;
  }
}

class BarcodeLookupResult {
  const BarcodeLookupResult({
    required this.product,
    required this.variant,
    required this.matchedBarcode,
    required this.storeOnHandScaled,
    required this.batches,
  });

  final ProductAggregate product;
  final ProductVariantEntity variant;
  final ProductBarcodeEntity matchedBarcode;
  final int storeOnHandScaled;
  final List<ProductBatchBalanceEntity> batches;
}

class StockMovementEntity {
  const StockMovementEntity({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.storeName,
    required this.deviceId,
    required this.productId,
    required this.productName,
    required this.variantId,
    required this.variantName,
    required this.sku,
    this.batchId,
    this.batchNumber,
    required this.movementType,
    required this.qtyDeltaScaled,
    this.unitSymbol,
    required this.inputQtyScaled,
    this.unitCostPaisa,
    required this.balanceAfterScaled,
    this.reasonCode,
    this.reasonNote,
    required this.actorUserId,
    this.actorName,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String storeName;
  final String deviceId;
  final String productId;
  final String productName;
  final String variantId;
  final String variantName;
  final String sku;
  final String? batchId;
  final String? batchNumber;
  final StockMovementType movementType;
  final int qtyDeltaScaled;
  final String? unitSymbol;
  final int inputQtyScaled;

  /// Null when current role does not hold `catalog.view_cost`.
  final int? unitCostPaisa;
  final int balanceAfterScaled;
  final String? reasonCode;
  final String? reasonNote;
  final String actorUserId;
  final String? actorName;
  final int createdAtMs;
}

class LowStockAlertItem {
  const LowStockAlertItem({
    required this.productId,
    required this.productName,
    required this.primarySku,
    required this.storeId,
    required this.storeName,
    required this.unitSymbol,
    required this.onHandQtyScaled,
    required this.minStockThresholdScaled,
    this.supplierName,
  });

  final String productId;
  final String productName;
  final String primarySku;
  final String storeId;
  final String storeName;
  final String unitSymbol;
  final int onHandQtyScaled;
  final int minStockThresholdScaled;
  final String? supplierName;
}

class ExpiryAlertItem {
  const ExpiryAlertItem({
    required this.productId,
    required this.productName,
    required this.genericName,
    required this.variantId,
    required this.variantName,
    required this.sku,
    required this.storeId,
    required this.storeName,
    required this.batchId,
    required this.batchNumber,
    required this.expiryDateMs,
    required this.onHandQtyScaled,
    required this.unitSymbol,
    required this.isExpired,
    required this.daysRemaining,
  });

  final String productId;
  final String productName;
  final String? genericName;
  final String variantId;
  final String variantName;
  final String sku;
  final String storeId;
  final String storeName;
  final String batchId;
  final String batchNumber;
  final int expiryDateMs;
  final int onHandQtyScaled;
  final String unitSymbol;
  final bool isExpired;
  final int daysRemaining;
}

class StockAdjustmentResult {
  const StockAdjustmentResult({
    required this.movement,
    required this.newStoreOnHandScaled,
    this.batchBalance,
  });

  final StockMovementEntity movement;
  final int newStoreOnHandScaled;
  final ProductBatchBalanceEntity? batchBalance;
}

/// Precision-safe integer scaled unit conversions (`1.0000 = 10000`).
abstract final class UnitConversionCalculator {
  static int convertToBaseScaled({
    required int inputQtyScaled,
    required int factorToBaseScaled,
  }) {
    if (factorToBaseScaled <= 0) {
      throw const FormatException('Unit conversion factor must be > 0');
    }
    if (inputQtyScaled >= 0) {
      return (inputQtyScaled * factorToBaseScaled + (ScaledQty.scale ~/ 2)) ~/
          ScaledQty.scale;
    }
    return -((-inputQtyScaled * factorToBaseScaled + (ScaledQty.scale ~/ 2)) ~/
        ScaledQty.scale);
  }

  static String formatScaledQty(int scaled, {int maxDecimals = 4}) {
    final negative = scaled < 0;
    final absVal = scaled.abs();
    final whole = absVal ~/ ScaledQty.scale;
    final frac = absVal % ScaledQty.scale;
    if (frac == 0) {
      return '${negative ? '-' : ''}$whole';
    }
    var fracStr = frac.toString().padLeft(4, '0');
    if (maxDecimals < 4) {
      fracStr = fracStr.substring(0, maxDecimals);
    }
    fracStr = fracStr.replaceFirst(RegExp(r'0+$'), '');
    if (fracStr.isEmpty) {
      return '${negative ? '-' : ''}$whole';
    }
    return '${negative ? '-' : ''}$whole.$fracStr';
  }

  static int parseQtyToScaled(String raw) {
    final normalized = raw.trim();
    if (normalized.isEmpty) {
      throw const FormatException('Quantity cannot be empty');
    }
    final parsed = double.tryParse(normalized);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      throw FormatException('Invalid quantity "$raw"');
    }
    return ScaledQty.fromDouble(parsed).scaled;
  }

  static int parseMoneyToPaisa(String raw) {
    final normalized = raw.trim();
    if (normalized.isEmpty) {
      return 0;
    }
    final parsed = double.tryParse(normalized);
    if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed < 0) {
      throw FormatException('Invalid price "$raw"');
    }
    return MoneyPaisa.fromBdt(parsed).paisa;
  }
}

class BarcodeAliasInput {
  const BarcodeAliasInput({
    required this.value,
    this.symbology,
    this.isPrimary = false,
  });

  final String value;
  final BarcodeSymbology? symbology;
  final bool isPrimary;
}

class ProductVariantInput {
  const ProductVariantInput({
    this.id,
    required this.sku,
    required this.variantName,
    this.attributesJson,
    required this.purchasePricePaisa,
    required this.sellingPricePaisa,
    this.isActive = true,
    this.barcodes = const <BarcodeAliasInput>[],
    this.initialStockByStoreScaled = const <String, int>{},
    this.initialBatchNumber,
    this.initialExpiryDateMs,
  });

  final String? id;
  final String sku;
  final String variantName;
  final String? attributesJson;
  final int purchasePricePaisa;
  final int sellingPricePaisa;
  final bool isActive;
  final List<BarcodeAliasInput> barcodes;
  final Map<String, int> initialStockByStoreScaled;
  final String? initialBatchNumber;
  final int? initialExpiryDateMs;
}

class ProductUnitConversionInput {
  const ProductUnitConversionInput({
    required this.unitId,
    required this.factorToBaseScaled,
  });

  final String unitId;
  final int factorToBaseScaled;
}

class ProductWriteInput {
  const ProductWriteInput({
    this.existingProductId,
    required this.name,
    this.brandName,
    this.categoryName,
    this.supplierName,
    this.baseUnitId,
    this.baseUnitName,
    this.baseUnitSymbol,
    this.genericName,
    this.verticalType = ProductVerticalType.general,
    this.trackInventory = true,
    this.trackBatchExpiry = false,
    this.lowStockThresholdScaled = 0,
    this.imagePath,
    this.description,
    this.isActive = true,
    required this.variants,
    this.unitConversions = const <ProductUnitConversionInput>[],
    required this.assignedStoreIds,
  });

  final String? existingProductId;
  final String name;
  final String? brandName;
  final String? categoryName;
  final String? supplierName;
  final String? baseUnitId;
  final String? baseUnitName;
  final String? baseUnitSymbol;
  final String? genericName;
  final ProductVerticalType verticalType;
  final bool trackInventory;
  final bool trackBatchExpiry;
  final int lowStockThresholdScaled;
  final String? imagePath;
  final String? description;
  final bool isActive;
  final List<ProductVariantInput> variants;
  final List<ProductUnitConversionInput> unitConversions;
  final List<String> assignedStoreIds;
}
