/// Capability keys matching ROLE_PERMISSION_MATRIX.md verbatim.
abstract final class HishabPermission {
  // Business, Stores & Licensing
  static const String businessOwnershipTransfer = 'business.ownership.transfer';
  static const String businessSettingsManage = 'business.settings.manage';
  static const String storeManage = 'store.manage';
  static const String licenseManage = 'license.manage';

  // Staff & Roles
  static const String staffView = 'staff.view';
  static const String staffManage = 'staff.manage';
  static const String roleManage = 'role.manage';

  // Catalog & Pricing
  static const String catalogViewSell = 'catalog.view_sell';
  static const String catalogViewCost = 'catalog.view_cost';
  static const String catalogManage = 'catalog.manage';
  static const String catalogQuickBarcodeLink = 'catalog.quick_barcode_link';

  // Inventory & Offline Stock
  static const String inventoryViewStock = 'inventory.view_stock';
  static const String inventoryAdjust = 'inventory.adjust';
  static const String inventoryTransfer = 'inventory.transfer';
  static const String inventoryOfflineAllocate = 'inventory.offline_allocate';

  // POS & Sales
  static const String posSaleCreate = 'pos.sale.create';
  static const String posSaleHoldResume = 'pos.sale.hold_resume';
  static const String posDiscountApply = 'pos.discount.apply';
  static const String posPriceOverride = 'pos.price.override';
  static const String posSaleReturnVoid = 'pos.sale.return_void';
  static const String posShiftManage = 'pos.shift.manage';
  static const String posShiftViewAll = 'pos.shift.view_all';

  // Customers, Suppliers & Expenses
  static const String customerViewCreate = 'customer.view_create';
  static const String customerDueCollect = 'customer.due_collect';
  static const String customerLedgerAdjust = 'customer.ledger_adjust';
  static const String supplierManage = 'supplier.manage';
  static const String purchaseViewCreate = 'purchase.view_create';
  static const String expenseCreate = 'expense.create';
  static const String expenseManage = 'expense.manage';

  // Reports, Audit, Sync & Backup
  static const String reportShiftOwn = 'report.shift_own';
  static const String reportSalesOperational = 'report.sales_operational';
  static const String reportProfitMargin = 'report.profit_margin';
  static const String auditView = 'audit.view';
  static const String syncConfigure = 'sync.configure';
  static const String syncResolveConflict = 'sync.resolve_conflict';
  static const String backupCreateRestore = 'backup.create_restore';

  static const List<String> all = <String>[
    businessOwnershipTransfer,
    businessSettingsManage,
    storeManage,
    licenseManage,
    staffView,
    staffManage,
    roleManage,
    catalogViewSell,
    catalogViewCost,
    catalogManage,
    catalogQuickBarcodeLink,
    inventoryViewStock,
    inventoryAdjust,
    inventoryTransfer,
    inventoryOfflineAllocate,
    posSaleCreate,
    posSaleHoldResume,
    posDiscountApply,
    posPriceOverride,
    posSaleReturnVoid,
    posShiftManage,
    posShiftViewAll,
    customerViewCreate,
    customerDueCollect,
    customerLedgerAdjust,
    supplierManage,
    purchaseViewCreate,
    expenseCreate,
    expenseManage,
    reportShiftOwn,
    reportSalesOperational,
    reportProfitMargin,
    auditView,
    syncConfigure,
    syncResolveConflict,
    backupCreateRestore,
  ];
}

enum SystemRoleCode {
  owner('owner', 'Business Owner'),
  admin('admin', 'Admin'),
  manager('manager', 'Manager'),
  cashier('cashier', 'Cashier'),
  custom('custom', 'Custom Role');

  const SystemRoleCode(this.code, this.defaultDisplayName);
  final String code;
  final String defaultDisplayName;

  static SystemRoleCode fromCode(String code) {
    return SystemRoleCode.values.firstWhere(
      (r) => r.code == code,
      orElse: () => SystemRoleCode.custom,
    );
  }
}

class PermissionDeniedException implements Exception {
  const PermissionDeniedException(this.permissionKey, [this.message]);

  final String permissionKey;
  final String? message;

  @override
  String toString() =>
      'PermissionDeniedException($permissionKey${message != null ? ': $message' : ''})';
}

abstract final class RolePermissionDefaults {
  static final Set<String> ownerPermissions = Set<String>.unmodifiable(
    HishabPermission.all,
  );

  static final Set<String> adminPermissions = Set<String>.unmodifiable(
    HishabPermission.all.where(
      (p) => p != HishabPermission.businessOwnershipTransfer,
    ),
  );

  static const Set<String> managerPermissions = <String>{
    HishabPermission.staffView,
    HishabPermission.catalogViewSell,
    HishabPermission.catalogViewCost,
    HishabPermission.catalogManage,
    HishabPermission.catalogQuickBarcodeLink,
    HishabPermission.inventoryViewStock,
    HishabPermission.inventoryAdjust,
    HishabPermission.inventoryTransfer,
    HishabPermission.inventoryOfflineAllocate,
    HishabPermission.posSaleCreate,
    HishabPermission.posSaleHoldResume,
    HishabPermission.posDiscountApply,
    HishabPermission.posPriceOverride,
    HishabPermission.posSaleReturnVoid,
    HishabPermission.posShiftManage,
    HishabPermission.posShiftViewAll,
    HishabPermission.customerViewCreate,
    HishabPermission.customerDueCollect,
    HishabPermission.customerLedgerAdjust,
    HishabPermission.supplierManage,
    HishabPermission.purchaseViewCreate,
    HishabPermission.expenseCreate,
    HishabPermission.expenseManage,
    HishabPermission.reportShiftOwn,
    HishabPermission.reportSalesOperational,
    HishabPermission.reportProfitMargin,
    HishabPermission.auditView,
    HishabPermission.syncResolveConflict,
  };

  /// Strictly scoped POS Cashier permissions per ROLE_PERMISSION_MATRIX.md.
  /// Never includes catalog.view_cost, catalog.manage, inventory.adjust,
  /// purchase.view_create, report.profit_margin, staff.manage, role.manage,
  /// or business/sync/backup settings.
  static const Set<String> cashierPermissions = <String>{
    HishabPermission.catalogViewSell,
    HishabPermission.inventoryViewStock,
    HishabPermission.posSaleCreate,
    HishabPermission.posSaleHoldResume,
    HishabPermission.posDiscountApply,
    HishabPermission.posShiftManage,
    HishabPermission.customerViewCreate,
    HishabPermission.customerDueCollect,
    HishabPermission.reportShiftOwn,
  };

  static Set<String> forSystemRole(SystemRoleCode role) {
    return switch (role) {
      SystemRoleCode.owner => ownerPermissions,
      SystemRoleCode.admin => adminPermissions,
      SystemRoleCode.manager => managerPermissions,
      SystemRoleCode.cashier => cashierPermissions,
      SystemRoleCode.custom => cashierPermissions,
    };
  }

  /// Guardrail: custom roles can never hold business ownership transfer rights.
  static Set<String> sanitizeCustomPermissions(Iterable<String> requested) {
    final validSet = HishabPermission.all.toSet();
    return requested
        .where(
          (key) =>
              validSet.contains(key) &&
              key != HishabPermission.businessOwnershipTransfer,
        )
        .toSet();
  }
}
