import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

part 'app_database.g.dart';

class Businesses extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get legalName => text().nullable()();
  TextColumn get categoriesJson => text()();
  TextColumn get currencyCode => text().withDefault(const Constant('BDT'))();
  TextColumn get defaultLocale => text().withDefault(const Constant('en'))();
  TextColumn get binVatNumber => text().nullable()();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get ownerUserId => text()();
  TextColumn get deploymentMode =>
      text().withDefault(const Constant('local_only'))();
  TextColumn get cloudProviderType => text().nullable()();
  TextColumn get cloudEndpointUrl => text().nullable()();
  TextColumn get onboardingIdempotencyKey => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Stores extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  TextColumn get code => text()();
  TextColumn get address => text().nullable()();
  TextColumn get phone => text().nullable()();
  TextColumn get offlineStockMode =>
      text().withDefault(const Constant('strict'))();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, code},
  ];
}

class Devices extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceName => text()();
  TextColumn get platform => text()();
  TextColumn get deviceFingerprintHash => text()();
  IntColumn get lastSeenAt => integer().nullable()();
  BoolColumn get isRevoked => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class BusinessSettings extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().nullable().references(Stores, #id)();
  TextColumn get settingKey => text()();
  TextColumn get valueJson => text()();
  IntColumn get updatedAt => integer()();
  TextColumn get updatedBy => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class LicenseEntitlements extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get tier => text()();
  IntColumn get maxStores => integer()();
  IntColumn get maxDevices => integer()();
  IntColumn get issuedAt => integer()();
  IntColumn get expiresAt => integer().nullable()();
  IntColumn get graceUntil => integer().nullable()();
  TextColumn get signedPayload => text()();
  TextColumn get signatureEd25519 => text()();
  IntColumn get verifiedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Roles extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get code => text()();
  TextColumn get name => text()();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  IntColumn get maxDiscountBps => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, code},
  ];
}

class RolePermissions extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get roleId => text().references(Roles, #id)();
  TextColumn get permissionKey => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {roleId, permissionKey},
  ];
}

class StaffUsers extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get fullName => text()();
  TextColumn get username => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get cloudAuthUid => text().nullable()();
  TextColumn get googleEmail => text().nullable()();
  TextColumn get passwordHash => text()();
  TextColumn get pinHash => text().nullable()();
  IntColumn get pinFailedAttempts => integer().withDefault(const Constant(0))();
  IntColumn get pinLockedUntil => integer().nullable()();
  TextColumn get roleId => text().references(Roles, #id)();
  BoolColumn get canAccessAllStores =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, username},
  ];
}

class StaffStoreAssignments extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get staffUserId => text().references(StaffUsers, #id)();
  TextColumn get storeId => text().references(Stores, #id)();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {staffUserId, storeId},
  ];
}

class ProductCategories extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get parentId => text().nullable()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ProductBrands extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class MeasureUnits extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  TextColumn get symbol => text()();
  BoolColumn get isFractional => boolean().withDefault(const Constant(false))();
  BoolColumn get isSystemDefault =>
      boolean().withDefault(const Constant(false))();
  TextColumn get baseUnitId => text().nullable()();
  IntColumn get conversionFactorScaled =>
      integer().withDefault(const Constant(10000))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ProductSuppliers extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  TextColumn get contactPerson => text().nullable()();
  TextColumn get phone => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get taxId => text().nullable()();
  IntColumn get currentPayablePaisa =>
      integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Core product catalog table (v3 expands v2 minimal catalog with multi-vertical
/// metadata, optional images, custom units, and minimum stock alert threshold).
class Products extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  TextColumn get sku => text()();
  TextColumn get brandId => text().nullable()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get supplierId => text().nullable()();
  TextColumn get baseUnitId => text().nullable()();
  TextColumn get genericName => text().nullable()();
  TextColumn get verticalType =>
      text().withDefault(const Constant('general'))();
  BoolColumn get trackInventory =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get trackBatchExpiry =>
      boolean().withDefault(const Constant(false))();
  IntColumn get lowStockThresholdScaled =>
      integer().withDefault(const Constant(0))();
  IntColumn get sellingPricePaisa => integer()();
  TextColumn get imagePath => text().nullable()();
  TextColumn get description => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, sku},
  ];
}

class ProductVariants extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get sku => text()();
  TextColumn get variantName => text()();
  TextColumn get attributesJson => text().nullable()();
  IntColumn get purchasePricePaisa =>
      integer().withDefault(const Constant(0))();
  IntColumn get sellingPricePaisa => integer()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ProductBarcodes extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get barcodeValue => text()();
  TextColumn get barcodeType => text().withDefault(const Constant('custom'))();
  BoolColumn get isPrimary => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ProductUnitConversions extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get unitId => text().references(MeasureUnits, #id)();
  IntColumn get factorToBaseScaled => integer()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {productId, unitId},
  ];
}

class ProductStoreAssignments extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  BoolColumn get isAssigned => boolean().withDefault(const Constant(true))();
  IntColumn get minStockOverrideScaled => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, productId, storeId},
  ];
}

class ProductBatches extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get batchNumber => text()();
  IntColumn get manufactureDate => integer().nullable()();
  IntColumn get expiryDate => integer().nullable()();
  IntColumn get purchasePricePaisa =>
      integer().withDefault(const Constant(0))();
  IntColumn get sellingPricePaisa => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, storeId, variantId, batchNumber},
  ];
}

class InventoryBalances extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get batchId => text().nullable().references(ProductBatches, #id)();
  TextColumn get batchKey => text().withDefault(const Constant(''))();
  IntColumn get onHandQtyScaled => integer().withDefault(const Constant(0))();
  IntColumn get allocatedOfflineQtyScaled =>
      integer().withDefault(const Constant(0))();
  IntColumn get avgCostPaisa => integer().withDefault(const Constant(0))();
  IntColumn get version => integer().withDefault(const Constant(1))();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, storeId, variantId, batchKey},
  ];
}

class StockMovements extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get batchId => text().nullable().references(ProductBatches, #id)();
  TextColumn get movementType => text()();
  IntColumn get qtyDeltaScaled => integer()();
  TextColumn get unitId => text().nullable()();
  IntColumn get inputQtyScaled => integer()();
  IntColumn get unitCostPaisa => integer().withDefault(const Constant(0))();
  IntColumn get balanceAfterScaled => integer()();
  TextColumn get reasonCode => text().nullable()();
  TextColumn get reasonNote => text().nullable()();
  TextColumn get referenceType => text().nullable()();
  TextColumn get referenceId => text().nullable()();
  TextColumn get actorUserId => text()();
  TextColumn get idempotencyKey => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class AuditLogs extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().nullable()();
  TextColumn get deviceId => text()();
  TextColumn get actorUserId => text()();
  TextColumn get actionCode => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get beforeJson => text().nullable()();
  TextColumn get afterJson => text().nullable()();
  TextColumn get reason => text().nullable()();
  TextColumn get prevHash => text()();
  TextColumn get entryHash => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class SyncOutbox extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get deviceId => text()();
  IntColumn get localSeq => integer()();
  TextColumn get operationType => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get idempotencyKey => text().unique()();
  TextColumn get payloadJson => text()();
  TextColumn get expectedVersionsJson => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  IntColumn get nextRetryAt => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  TextColumn get leaseToken => text().nullable()();
  IntColumn get clientTimestampMs => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get ackedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, deviceId, localSeq},
  ];
}

class SyncCheckpoints extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get streamName => text()();
  IntColumn get lastPulledServerSeq =>
      integer().withDefault(const Constant(0))();
  IntColumn get lastSuccessfulSyncAt => integer().nullable()();
  IntColumn get lastAttemptedSyncAt => integer().nullable()();
  IntColumn get estimatedClockOffsetMs =>
      integer().withDefault(const Constant(0))();
  TextColumn get lastSyncError => text().nullable()();
  TextColumn get connectionMode => text().withDefault(const Constant('auto'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, streamName},
  ];
}

class SyncConflicts extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().nullable()();
  TextColumn get deviceId => text()();
  TextColumn get outboxId => text().nullable()();
  TextColumn get operationType => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get idempotencyKey => text().nullable()();
  TextColumn get conflictType => text()();
  TextColumn get reason => text()();
  TextColumn get originalPayloadJson => text()();
  TextColumn get serverSnapshotJson => text().nullable()();
  TextColumn get resolutionStatus =>
      text().withDefault(const Constant('unresolved'))();
  TextColumn get resolvedByUserId => text().nullable()();
  TextColumn get resolutionNote => text().nullable()();
  IntColumn get resolvedAt => integer().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ServerIdempotencyLog extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get deviceId => text()();
  TextColumn get idempotencyKey => text()();
  TextColumn get operationType => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  IntColumn get serverSeq => integer()();
  TextColumn get status => text()();
  TextColumn get responseJson => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, idempotencyKey},
  ];
}

class ServerEventLog extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  IntColumn get serverSeq => integer()();
  TextColumn get storeId => text().nullable()();
  TextColumn get sourceDeviceId => text()();
  TextColumn get operationType => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get idempotencyKey => text()();
  TextColumn get payloadJson => text()();
  IntColumn get serverCreatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, serverSeq},
  ];
}

class OfflineStockAllocations extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text().references(Devices, #id)();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get batchId => text().nullable().references(ProductBatches, #id)();
  TextColumn get batchKey => text().withDefault(const Constant(''))();
  TextColumn get allocationEpochId => text()();
  IntColumn get allocatedQtyScaled => integer()();
  IntColumn get consumedQtyScaled => integer().withDefault(const Constant(0))();
  TextColumn get status => text().withDefault(const Constant('active'))();
  TextColumn get grantedByUserId => text()();
  IntColumn get expiresAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Customers extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  IntColumn get creditLimitPaisa => integer().withDefault(const Constant(0))();
  IntColumn get currentBalancePaisa =>
      integer().withDefault(const Constant(0))();
  TextColumn get notes => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class CustomerLedgerEntries extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().nullable().references(Stores, #id)();
  TextColumn get customerId => text().references(Customers, #id)();
  TextColumn get entryType => text()();
  IntColumn get amountPaisa => integer()();
  IntColumn get balanceAfterPaisa => integer()();
  TextColumn get referenceType => text().nullable()();
  TextColumn get referenceId => text().nullable()();
  TextColumn get paymentMethod => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get actorUserId => text()();
  TextColumn get approvedByUserId => text().nullable()();
  TextColumn get idempotencyKey => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class CashShifts extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get openedByUserId => text()();
  TextColumn get closedByUserId => text().nullable()();
  IntColumn get openingCashPaisa => integer().withDefault(const Constant(0))();
  IntColumn get cashSalesPaisa => integer().withDefault(const Constant(0))();
  IntColumn get cashRefundsPaisa => integer().withDefault(const Constant(0))();
  IntColumn get cashInPaisa => integer().withDefault(const Constant(0))();
  IntColumn get cashOutPaisa => integer().withDefault(const Constant(0))();
  IntColumn get expectedCashPaisa => integer().withDefault(const Constant(0))();
  IntColumn get countedCashPaisa => integer().nullable()();
  IntColumn get variancePaisa => integer().nullable()();
  TextColumn get status => text().withDefault(const Constant('open'))();
  TextColumn get notes => text().nullable()();
  IntColumn get openedAt => integer()();
  IntColumn get closedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class CashDrawerMovements extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get shiftId => text().references(CashShifts, #id)();
  TextColumn get movementType => text()();
  IntColumn get amountPaisa => integer()();
  TextColumn get reason => text()();
  TextColumn get actorUserId => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Sales extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get shiftId => text().nullable().references(CashShifts, #id)();
  TextColumn get cashierUserId => text()();
  TextColumn get discountApprovedByUserId => text().nullable()();
  TextColumn get customerId => text().nullable().references(Customers, #id)();
  TextColumn get customerNameSnapshot => text().nullable()();
  TextColumn get invoiceNumber => text()();
  TextColumn get status => text().withDefault(const Constant('completed'))();
  TextColumn get stockModeUsed => text()();
  TextColumn get syncState =>
      text().withDefault(const Constant('local_only'))();
  TextColumn get allocationEpochId => text().nullable()();
  IntColumn get subtotalPaisa => integer()();
  IntColumn get discountPaisa => integer().withDefault(const Constant(0))();
  IntColumn get taxPaisa => integer().withDefault(const Constant(0))();
  BoolColumn get taxInclusive => boolean().withDefault(const Constant(false))();
  IntColumn get roundingPaisa => integer().withDefault(const Constant(0))();
  IntColumn get totalPaisa => integer()();
  IntColumn get paidPaisa => integer()();
  IntColumn get duePaisa => integer().withDefault(const Constant(0))();
  IntColumn get changeGivenPaisa => integer().withDefault(const Constant(0))();
  IntColumn get cogsTotalPaisa => integer().withDefault(const Constant(0))();
  TextColumn get notes => text().nullable()();
  TextColumn get idempotencyKey => text()();
  IntColumn get soldAt => integer()();
  IntColumn get cloudConfirmedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, invoiceNumber},
    {businessId, idempotencyKey},
  ];
}

class SaleItems extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get productId => text().nullable().references(Products, #id)();
  TextColumn get variantId =>
      text().nullable().references(ProductVariants, #id)();
  TextColumn get batchId => text().nullable().references(ProductBatches, #id)();
  TextColumn get unitId => text().nullable().references(MeasureUnits, #id)();
  TextColumn get unitSymbolSnapshot =>
      text().withDefault(const Constant('pcs'))();
  BoolColumn get isManualItem => boolean().withDefault(const Constant(false))();
  TextColumn get skuSnapshot => text().nullable()();
  TextColumn get productNameSnapshot => text()();
  TextColumn get variantNameSnapshot =>
      text().withDefault(const Constant('Default'))();
  IntColumn get qtyScaled => integer()();
  IntColumn get baseQtyScaled => integer()();
  IntColumn get unitMultiplierScaled =>
      integer().withDefault(const Constant(10000))();
  IntColumn get unitPricePaisa => integer()();
  IntColumn get originalUnitPricePaisa => integer()();
  IntColumn get unitCostPaisa => integer().withDefault(const Constant(0))();
  IntColumn get discountPaisa => integer().withDefault(const Constant(0))();
  IntColumn get taxRateBps => integer().withDefault(const Constant(0))();
  IntColumn get taxPaisa => integer().withDefault(const Constant(0))();
  IntColumn get lineTotalPaisa => integer()();
  IntColumn get returnedQtyScaled => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class SalePayments extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get paymentMethod => text()();
  IntColumn get amountPaisa => integer()();
  IntColumn get tenderedPaisa => integer()();
  TextColumn get transactionRef => text().nullable()();
  IntColumn get receivedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class SaleReturns extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get shiftId => text().nullable().references(CashShifts, #id)();
  TextColumn get returnNumber => text()();
  TextColumn get returnType => text()();
  IntColumn get subtotalRefundPaisa => integer()();
  IntColumn get taxRefundPaisa => integer()();
  IntColumn get totalRefundPaisa => integer()();
  TextColumn get refundMethod => text()();
  TextColumn get reason => text()();
  TextColumn get cashierUserId => text()();
  TextColumn get approvedByUserId => text().nullable()();
  TextColumn get idempotencyKey => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, returnNumber},
    {businessId, idempotencyKey},
  ];
}

class SaleReturnItems extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get saleReturnId => text().references(SaleReturns, #id)();
  TextColumn get saleItemId => text().references(SaleItems, #id)();
  TextColumn get variantId => text().nullable()();
  TextColumn get batchId => text().nullable()();
  IntColumn get qtyScaled => integer()();
  IntColumn get baseQtyScaled => integer()();
  TextColumn get restockCondition =>
      text().withDefault(const Constant('restock'))();
  IntColumn get refundAmountPaisa => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class HeldCarts extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get cashierUserId => text()();
  TextColumn get customerId => text().nullable()();
  TextColumn get label => text()();
  TextColumn get cartJson => text()();
  IntColumn get itemCount => integer().withDefault(const Constant(0))();
  IntColumn get totalPaisa => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class SupplierLedgerEntries extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().nullable().references(Stores, #id)();
  TextColumn get supplierId => text().references(ProductSuppliers, #id)();
  TextColumn get entryType => text()();
  IntColumn get amountPaisa => integer()();
  IntColumn get balanceAfterPaisa => integer()();
  TextColumn get referenceType => text().nullable()();
  TextColumn get referenceId => text().nullable()();
  TextColumn get paymentMethod => text().nullable()();
  TextColumn get notes => text().nullable()();
  BoolColumn get paidFromCashDrawer =>
      boolean().withDefault(const Constant(false))();
  TextColumn get shiftId => text().nullable()();
  TextColumn get actorUserId => text()();
  TextColumn get idempotencyKey => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Purchases extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get supplierId => text().references(ProductSuppliers, #id)();
  TextColumn get deviceId => text()();
  TextColumn get shiftId => text().nullable().references(CashShifts, #id)();
  TextColumn get purchaseNumber => text()();
  TextColumn get supplierInvoiceNo => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('received'))();
  IntColumn get subtotalPaisa => integer()();
  IntColumn get discountPaisa => integer().withDefault(const Constant(0))();
  IntColumn get taxPaisa => integer().withDefault(const Constant(0))();
  IntColumn get totalPaisa => integer()();
  IntColumn get paidPaisa => integer().withDefault(const Constant(0))();
  IntColumn get duePaisa => integer().withDefault(const Constant(0))();
  TextColumn get receivedByUserId => text()();
  TextColumn get notes => text().nullable()();
  TextColumn get idempotencyKey => text()();
  IntColumn get purchasedAt => integer()();
  TextColumn get syncState =>
      text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, purchaseNumber},
    {businessId, idempotencyKey},
  ];
}

class PurchaseItems extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get purchaseId => text().references(Purchases, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get batchId => text().nullable().references(ProductBatches, #id)();
  TextColumn get batchNumber => text().nullable()();
  IntColumn get expiryDate => integer().nullable()();
  TextColumn get unitId => text().nullable().references(MeasureUnits, #id)();
  TextColumn get unitSymbolSnapshot =>
      text().withDefault(const Constant('pcs'))();
  TextColumn get productNameSnapshot => text()();
  TextColumn get variantNameSnapshot =>
      text().withDefault(const Constant('Default'))();
  IntColumn get qtyScaled => integer()();
  IntColumn get baseQtyScaled => integer()();
  IntColumn get unitMultiplierScaled =>
      integer().withDefault(const Constant(10000))();
  IntColumn get unitCostPaisa => integer()();
  IntColumn get discountPaisa => integer().withDefault(const Constant(0))();
  IntColumn get taxRateBps => integer().withDefault(const Constant(0))();
  IntColumn get taxPaisa => integer().withDefault(const Constant(0))();
  IntColumn get lineTotalPaisa => integer()();
  IntColumn get returnedQtyScaled => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class PurchasePayments extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get purchaseId => text().references(Purchases, #id)();
  TextColumn get supplierId => text().references(ProductSuppliers, #id)();
  TextColumn get paymentMethod => text()();
  IntColumn get amountPaisa => integer()();
  TextColumn get transactionRef => text().nullable()();
  BoolColumn get paidFromCashDrawer =>
      boolean().withDefault(const Constant(false))();
  TextColumn get shiftId => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get actorUserId => text()();
  TextColumn get idempotencyKey => text()();
  IntColumn get paidAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, idempotencyKey},
  ];
}

class PurchaseReturns extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get purchaseId => text().references(Purchases, #id)();
  TextColumn get supplierId => text().references(ProductSuppliers, #id)();
  TextColumn get shiftId => text().nullable().references(CashShifts, #id)();
  TextColumn get returnNumber => text()();
  IntColumn get totalRefundPaisa => integer()();
  TextColumn get settlementMethod => text()();
  BoolColumn get paidToCashDrawer =>
      boolean().withDefault(const Constant(false))();
  TextColumn get reason => text()();
  TextColumn get actorUserId => text()();
  TextColumn get idempotencyKey => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, returnNumber},
    {businessId, idempotencyKey},
  ];
}

class PurchaseReturnItems extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get purchaseReturnId => text().references(PurchaseReturns, #id)();
  TextColumn get purchaseItemId => text().references(PurchaseItems, #id)();
  TextColumn get variantId => text()();
  TextColumn get batchId => text().nullable()();
  IntColumn get qtyScaled => integer()();
  IntColumn get baseQtyScaled => integer()();
  IntColumn get refundAmountPaisa => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ExpenseCategories extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get name => text()();
  BoolColumn get isSystemDefault =>
      boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Expenses extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get shiftId => text().nullable().references(CashShifts, #id)();
  TextColumn get categoryId => text().references(ExpenseCategories, #id)();
  TextColumn get title => text()();
  IntColumn get amountPaisa => integer()();
  TextColumn get paymentMethod => text()();
  BoolColumn get paidFromCashDrawer =>
      boolean().withDefault(const Constant(false))();
  TextColumn get receiptNote => text().nullable()();
  TextColumn get recordedByUserId => text()();
  BoolColumn get isReversed => boolean().withDefault(const Constant(false))();
  TextColumn get reversedByUserId => text().nullable()();
  TextColumn get reversedReason => text().nullable()();
  TextColumn get idempotencyKey => text()();
  IntColumn get incurredAt => integer()();
  TextColumn get syncState =>
      text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, idempotencyKey},
  ];
}

class StockAudits extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get storeId => text().references(Stores, #id)();
  TextColumn get deviceId => text()();
  TextColumn get auditNumber => text()();
  TextColumn get status => text().withDefault(const Constant('posted'))();
  TextColumn get notes => text().nullable()();
  IntColumn get totalVarianceQtyScaled =>
      integer().withDefault(const Constant(0))();
  IntColumn get totalVarianceCostPaisa =>
      integer().withDefault(const Constant(0))();
  TextColumn get conductedByUserId => text()();
  TextColumn get idempotencyKey => text()();
  IntColumn get createdAt => integer()();
  IntColumn get postedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {businessId, auditNumber},
    {businessId, idempotencyKey},
  ];
}

class StockAuditItems extends Table {
  TextColumn get id => text()();
  TextColumn get businessId => text().references(Businesses, #id)();
  TextColumn get stockAuditId => text().references(StockAudits, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get variantId => text().references(ProductVariants, #id)();
  TextColumn get batchId => text().nullable()();
  TextColumn get batchNumber => text().nullable()();
  IntColumn get systemQtyScaled => integer()();
  IntColumn get countedQtyScaled => integer()();
  IntColumn get varianceQtyScaled => integer()();
  IntColumn get unitCostPaisa => integer().withDefault(const Constant(0))();
  IntColumn get varianceCostPaisa => integer().withDefault(const Constant(0))();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: <Type>[
    Businesses,
    Stores,
    Devices,
    BusinessSettings,
    LicenseEntitlements,
    Roles,
    RolePermissions,
    StaffUsers,
    StaffStoreAssignments,
    ProductCategories,
    ProductBrands,
    MeasureUnits,
    ProductSuppliers,
    Products,
    ProductVariants,
    ProductBarcodes,
    ProductUnitConversions,
    ProductStoreAssignments,
    ProductBatches,
    InventoryBalances,
    StockMovements,
    AuditLogs,
    SyncOutbox,
    SyncCheckpoints,
    SyncConflicts,
    ServerIdempotencyLog,
    ServerEventLog,
    OfflineStockAllocations,
    Customers,
    CustomerLedgerEntries,
    CashShifts,
    CashDrawerMovements,
    Sales,
    SaleItems,
    SalePayments,
    SaleReturns,
    SaleReturnItems,
    HeldCarts,
    SupplierLedgerEntries,
    Purchases,
    PurchaseItems,
    PurchasePayments,
    PurchaseReturns,
    PurchaseReturnItems,
    ExpenseCategories,
    Expenses,
    StockAudits,
    StockAuditItems,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens an encrypted persistent local SQLite3MultipleCiphers database.
  static Future<AppDatabase> openEncrypted({
    required String encryptionKeyHex,
    String fileName = 'hishabflow_local_v1.sqlite',
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final dbDir = Directory(p.join(supportDir.path, 'db'));
    if (!dbDir.existsSync()) {
      dbDir.createSync(recursive: true);
    }
    final file = File(p.join(dbDir.path, fileName));
    final escapedKey = encryptionKeyHex.replaceAll("'", "''");

    final executor = NativeDatabase.createInBackground(
      file,
      setup: (sqlite.Database rawDb) {
        rawDb.execute("PRAGMA key = '$escapedKey';");
        rawDb.execute('PRAGMA foreign_keys = ON;');
        rawDb.execute('PRAGMA journal_mode = WAL;');
        rawDb.execute('PRAGMA synchronous = NORMAL;');
        rawDb.execute('PRAGMA busy_timeout = 5000;');
      },
    );
    return AppDatabase(executor);
  }

  /// Opens a persistent unencrypted SQLite file at [file] (used by local HTTP sync server & tests).
  static AppDatabase openAtFile(File file) {
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final executor = NativeDatabase(
      file,
      setup: (sqlite.Database rawDb) {
        rawDb.execute('PRAGMA foreign_keys = ON;');
        rawDb.execute('PRAGMA journal_mode = WAL;');
        rawDb.execute('PRAGMA synchronous = NORMAL;');
        rawDb.execute('PRAGMA busy_timeout = 5000;');
      },
    );
    return AppDatabase(executor);
  }

  /// Opens an isolated in-memory database for unit/DAO testing.
  static AppDatabase inMemory({String? encryptionKeyHex}) {
    final executor = NativeDatabase.memory(
      setup: (sqlite.Database rawDb) {
        if (encryptionKeyHex != null && encryptionKeyHex.isNotEmpty) {
          final escapedKey = encryptionKeyHex.replaceAll("'", "''");
          rawDb.execute("PRAGMA key = '$escapedKey';");
        }
        rawDb.execute('PRAGMA foreign_keys = ON;');
      },
    );
    return AppDatabase(executor);
  }

  @override
  int get schemaVersion => 6;

  Future<void> _createSyncIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sync_conflicts_biz ON sync_conflicts (business_id, resolution_status, created_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_server_events_seq ON server_event_log (business_id, server_seq ASC);',
    );
  }

  Future<void> _createFinanceIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_supplier_ledger_sup ON supplier_ledger_entries (business_id, supplier_id, created_at DESC);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_supplier_ledger_idemp ON supplier_ledger_entries (business_id, idempotency_key) WHERE idempotency_key IS NOT NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_purchases_store_date ON purchases (business_id, store_id, purchased_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_purchase_items_pur ON purchase_items (purchase_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_expenses_store_date ON expenses (business_id, store_id, incurred_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_stock_audits_store ON stock_audits (business_id, store_id, created_at DESC);',
    );
  }

  Future<void> _createPosIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_offline_alloc_lookup ON offline_stock_allocations (business_id, store_id, device_id, variant_id, batch_key, status);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_customers_biz ON customers (business_id, name, phone) WHERE deleted_at IS NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_customer_ledger_cust ON customer_ledger_entries (business_id, customer_id, created_at DESC);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_customer_ledger_idemp ON customer_ledger_entries (business_id, idempotency_key) WHERE idempotency_key IS NOT NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_cash_shifts_store_open ON cash_shifts (business_id, store_id, status, opened_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sales_store_date ON sales (business_id, store_id, sold_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sale_items_sale ON sale_items (sale_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sale_payments_sale ON sale_payments (sale_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sale_returns_sale ON sale_returns (business_id, sale_id, created_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_held_carts_store ON held_carts (business_id, store_id, updated_at DESC);',
    );
  }

  Future<void> _createCatalogInventoryIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_products_biz ON products (business_id, name);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_variants_biz_sku ON product_variants (business_id, sku) WHERE deleted_at IS NULL;',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_barcodes_lookup ON product_barcodes (business_id, barcode_value) WHERE deleted_at IS NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_inventory_store_variant ON inventory_balances (business_id, store_id, variant_id, batch_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_batches_expiry ON product_batches (business_id, store_id, expiry_date);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_stock_movements_store_date ON stock_movements (business_id, store_id, created_at DESC);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_stock_movements_idemp ON stock_movements (business_id, idempotency_key) WHERE idempotency_key IS NOT NULL;',
    );
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_audit_chain ON audit_logs (business_id, device_id, created_at ASC);',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_outbox_pending ON sync_outbox (business_id, status, next_retry_at, local_seq);',
      );
      await customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_businesses_idemp ON businesses (onboarding_idempotency_key) WHERE onboarding_idempotency_key IS NOT NULL;',
      );
      await _createCatalogInventoryIndexes();
      await _createPosIndexes();
      await _createFinanceIndexes();
      await _createSyncIndexes();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        await m.addColumn(businesses, businesses.defaultLocale);
        await m.addColumn(businesses, businesses.phone);
        await m.addColumn(businesses, businesses.email);
        await m.addColumn(businesses, businesses.address);
        await m.addColumn(businesses, businesses.onboardingIdempotencyKey);
        await m.addColumn(staffUsers, staffUsers.googleEmail);
        await m.createTable(products);
        await customStatement(
          'CREATE UNIQUE INDEX IF NOT EXISTS idx_businesses_idemp ON businesses (onboarding_idempotency_key) WHERE onboarding_idempotency_key IS NOT NULL;',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_products_biz ON products (business_id, name);',
        );
      }
      if (from < 3) {
        await m.createTable(productCategories);
        await m.createTable(productBrands);
        await m.createTable(measureUnits);
        await m.createTable(productSuppliers);

        // When upgrading from v1 -> v3, `m.createTable(products)` in `from < 2`
        // already created the v3 `products` columns. Inspect PRAGMA table_info
        // so only missing columns are altered in v2 -> v3 upgrades.
        final productColsRows = await customSelect(
          'PRAGMA table_info("products");',
        ).get();
        final existingProductCols = productColsRows
            .map((r) => r.read<String>('name'))
            .toSet();
        final columnsToAdd = <GeneratedColumn>[
          products.brandId,
          products.categoryId,
          products.supplierId,
          products.baseUnitId,
          products.genericName,
          products.verticalType,
          products.trackInventory,
          products.trackBatchExpiry,
          products.lowStockThresholdScaled,
          products.imagePath,
          products.description,
        ];
        for (final column in columnsToAdd) {
          if (!existingProductCols.contains(column.name)) {
            await m.addColumn(products, column);
          }
        }

        await m.createTable(productVariants);
        await m.createTable(productBarcodes);
        await m.createTable(productUnitConversions);
        await m.createTable(productStoreAssignments);
        await m.createTable(productBatches);
        await m.createTable(inventoryBalances);
        await m.createTable(stockMovements);
        await _createCatalogInventoryIndexes();

        // Backfill any pre-existing v2 product rows into a default ProductVariant.
        await customStatement('''
          INSERT OR IGNORE INTO product_variants (
            id, business_id, product_id, sku, variant_name,
            purchase_price_paisa, selling_price_paisa, is_active, created_at, updated_at, deleted_at
          )
          SELECT
            id || '-default', business_id, id, sku, 'Default',
            0, selling_price_paisa, is_active, created_at, updated_at, deleted_at
          FROM products;
        ''');
      }
      if (from < 4) {
        await m.createTable(offlineStockAllocations);
        await m.createTable(customers);
        await m.createTable(customerLedgerEntries);
        await m.createTable(cashShifts);
        await m.createTable(cashDrawerMovements);
        await m.createTable(sales);
        await m.createTable(saleItems);
        await m.createTable(salePayments);
        await m.createTable(saleReturns);
        await m.createTable(saleReturnItems);
        await m.createTable(heldCarts);
        await _createPosIndexes();
      }
      if (from < 5) {
        await m.createTable(supplierLedgerEntries);
        await m.createTable(purchases);
        await m.createTable(purchaseItems);
        await m.createTable(purchasePayments);
        await m.createTable(purchaseReturns);
        await m.createTable(purchaseReturnItems);
        await m.createTable(expenseCategories);
        await m.createTable(expenses);
        await m.createTable(stockAudits);
        await m.createTable(stockAuditItems);
        await _createFinanceIndexes();
      }
      if (from < 6) {
        final outboxColsRows = await customSelect(
          'PRAGMA table_info("sync_outbox");',
        ).get();
        final existingOutboxCols = outboxColsRows
            .map((r) => r.read<String>('name'))
            .toSet();
        if (!existingOutboxCols.contains('expected_versions_json')) {
          await m.addColumn(syncOutbox, syncOutbox.expectedVersionsJson);
        }
        if (!existingOutboxCols.contains('lease_token')) {
          await m.addColumn(syncOutbox, syncOutbox.leaseToken);
        }
        if (!existingOutboxCols.contains('client_timestamp_ms')) {
          await m.addColumn(syncOutbox, syncOutbox.clientTimestampMs);
        }

        final cpColsRows = await customSelect(
          'PRAGMA table_info("sync_checkpoints");',
        ).get();
        final existingCpCols = cpColsRows
            .map((r) => r.read<String>('name'))
            .toSet();
        if (!existingCpCols.contains('last_attempted_sync_at')) {
          await m.addColumn(
            syncCheckpoints,
            syncCheckpoints.lastAttemptedSyncAt,
          );
        }
        if (!existingCpCols.contains('estimated_clock_offset_ms')) {
          await m.addColumn(
            syncCheckpoints,
            syncCheckpoints.estimatedClockOffsetMs,
          );
        }
        if (!existingCpCols.contains('last_sync_error')) {
          await m.addColumn(syncCheckpoints, syncCheckpoints.lastSyncError);
        }
        if (!existingCpCols.contains('connection_mode')) {
          await m.addColumn(syncCheckpoints, syncCheckpoints.connectionMode);
        }

        await m.createTable(syncConflicts);
        await m.createTable(serverIdempotencyLog);
        await m.createTable(serverEventLog);
        await _createSyncIndexes();
      }
    },
    beforeOpen: (OpeningDetails details) async {
      await customStatement('PRAGMA foreign_keys = ON;');
    },
  );
}
