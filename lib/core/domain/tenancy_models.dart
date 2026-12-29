import 'rbac_permissions.dart';
import 'value_objects.dart';

class BusinessEntity {
  const BusinessEntity({
    required this.id,
    required this.name,
    this.legalName,
    required this.categories,
    this.currencyCode = 'BDT',
    this.defaultLocale = 'en',
    this.binVatNumber,
    this.phone,
    this.email,
    this.address,
    required this.ownerUserId,
    required this.deploymentMode,
    this.onboardingIdempotencyKey,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String name;
  final String? legalName;
  final List<BusinessCategory> categories;
  final String currencyCode;
  final String defaultLocale;
  final String? binVatNumber;
  final String? phone;
  final String? email;
  final String? address;
  final String ownerUserId;
  final DeploymentMode deploymentMode;
  final String? onboardingIdempotencyKey;
  final int createdAtMs;
  final int updatedAtMs;
}

class StoreEntity {
  const StoreEntity({
    required this.id,
    required this.businessId,
    required this.name,
    required this.code,
    this.address,
    this.phone,
    required this.offlineStockMode,
    required this.isDefault,
    required this.isActive,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String businessId;
  final String name;
  final String code;
  final String? address;
  final String? phone;
  final OfflineStockMode offlineStockMode;
  final bool isDefault;
  final bool isActive;
  final int createdAtMs;
  final int updatedAtMs;
}

class DeviceEntity {
  const DeviceEntity({
    required this.id,
    required this.businessId,
    required this.storeId,
    required this.deviceName,
    required this.platform,
    required this.fingerprintHash,
    this.lastSeenAtMs,
    required this.isRevoked,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String storeId;
  final String deviceName;
  final DevicePlatform platform;
  final String fingerprintHash;
  final int? lastSeenAtMs;
  final bool isRevoked;
  final int createdAtMs;
}

class RoleEntity {
  const RoleEntity({
    required this.id,
    required this.businessId,
    required this.code,
    required this.name,
    required this.isSystem,
    required this.maxDiscountBps,
    required this.permissions,
  });

  final String id;
  final String businessId;
  final String code;
  final String name;
  final bool isSystem;
  final int maxDiscountBps;
  final Set<String> permissions;

  SystemRoleCode get systemRole => SystemRoleCode.fromCode(code);
}

class StaffUserEntity {
  const StaffUserEntity({
    required this.id,
    required this.businessId,
    required this.fullName,
    required this.username,
    this.phone,
    this.email,
    this.cloudAuthUid,
    this.googleEmail,
    required this.roleId,
    required this.hasPin,
    required this.pinFailedAttempts,
    this.pinLockedUntilMs,
    required this.isActive,
    required this.canAccessAllStores,
    required this.assignedStoreIds,
  });

  final String id;
  final String businessId;
  final String fullName;
  final String username;
  final String? phone;
  final String? email;
  final String? cloudAuthUid;
  final String? googleEmail;
  final String roleId;
  final bool hasPin;
  final int pinFailedAttempts;
  final int? pinLockedUntilMs;
  final bool isActive;
  final bool canAccessAllStores;
  final List<String> assignedStoreIds;
}

class ProductCatalogEntry {
  const ProductCatalogEntry({
    required this.id,
    required this.businessId,
    required this.name,
    required this.sku,
    required this.sellingPricePaisa,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String name;
  final String sku;
  final int sellingPricePaisa;
  final int createdAtMs;
}

class AuditLogEntity {
  const AuditLogEntity({
    required this.id,
    required this.businessId,
    this.storeId,
    required this.deviceId,
    required this.actorUserId,
    required this.actionCode,
    required this.entityType,
    required this.entityId,
    this.beforeJson,
    this.afterJson,
    this.reason,
    required this.prevHash,
    required this.entryHash,
    required this.createdAtMs,
  });

  final String id;
  final String businessId;
  final String? storeId;
  final String deviceId;
  final String actorUserId;
  final String actionCode;
  final String entityType;
  final String entityId;
  final String? beforeJson;
  final String? afterJson;
  final String? reason;
  final String prevHash;
  final String entryHash;
  final int createdAtMs;
}

class AuthenticatedStaffSession {
  const AuthenticatedStaffSession({
    required this.business,
    required this.activeStore,
    required this.device,
    required this.staffUser,
    required this.role,
    required this.accessibleStores,
  });

  final BusinessEntity business;
  final StoreEntity activeStore;
  final DeviceEntity device;
  final StaffUserEntity staffUser;
  final RoleEntity role;
  final List<StoreEntity> accessibleStores;

  bool hasPermission(String permissionKey) =>
      role.permissions.contains(permissionKey);

  void requirePermission(String permissionKey) {
    if (!hasPermission(permissionKey)) {
      throw PermissionDeniedException(
        permissionKey,
        'Role "${role.name}" does not hold "$permissionKey"',
      );
    }
  }

  bool canAccessStore(String storeId) {
    if (staffUser.canAccessAllStores ||
        role.systemRole == SystemRoleCode.owner ||
        role.systemRole == SystemRoleCode.admin) {
      return true;
    }
    return staffUser.assignedStoreIds.contains(storeId);
  }
}
