import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/domain/rbac_permissions.dart';
import '../../core/domain/sync_models.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/domain/value_objects.dart';
import '../../core/security/password_hasher.dart';
import '../local/database/app_database.dart';
import '../local/repositories/catalog_inventory_repository.dart';
import '../local/repositories/finance_purchasing_repository.dart';
import '../local/repositories/ledger_audit_outbox_writer.dart';
import '../local/repositories/reporting_analytics_repository.dart';
import 'cloud_sync_authority_server.dart';

class ServerLoginResult {
  const ServerLoginResult({
    required this.token,
    required this.businessId,
    required this.staffUserId,
    required this.deviceId,
    required this.username,
    required this.fullName,
    required this.roleCode,
    required this.roleName,
    required this.permissions,
    required this.accessibleStoreIds,
    required this.expiresAtMs,
  });

  final String token;
  final String businessId;
  final String staffUserId;
  final String deviceId;
  final String username;
  final String fullName;
  final String roleCode;
  final String roleName;
  final Set<String> permissions;
  final List<String> accessibleStoreIds;
  final int expiresAtMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'token': token,
    'businessId': businessId,
    'staffUserId': staffUserId,
    'deviceId': deviceId,
    'username': username,
    'fullName': fullName,
    'roleCode': roleCode,
    'roleName': roleName,
    'permissions': permissions.toList()..sort(),
    'accessibleStoreIds': accessibleStoreIds,
    'expiresAtMs': expiresAtMs,
  };

  factory ServerLoginResult.fromJson(Map<String, dynamic> json) {
    return ServerLoginResult(
      token: json['token'] as String,
      businessId: json['businessId'] as String,
      staffUserId: json['staffUserId'] as String,
      deviceId: json['deviceId'] as String,
      username: json['username'] as String,
      fullName: json['fullName'] as String,
      roleCode: json['roleCode'] as String,
      roleName: json['roleName'] as String,
      permissions: ((json['permissions'] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet(),
      accessibleStoreIds: ((json['accessibleStoreIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      expiresAtMs: (json['expiresAtMs'] as num).toInt(),
    );
  }
}

/// Authoritative server-side RBAC, multi-store boundary enforcement, signed
/// session verification, and reporting gateway operating exclusively against
/// the server SQLite database ([CloudSyncAuthorityServer.serverDb]).
///
/// Client UI state or forged client permission flags are NEVER trusted.
class CloudServerRbacGateway {
  CloudServerRbacGateway({
    required CloudSyncAuthorityServer authority,
    PasswordHasher? passwordHasher,
    List<int>? hmacSecretBytes,
    this._tokenTtl = const Duration(hours: 12),
    Uuid? uuid,
  }) : _authority = authority,
       _passwordHasher = passwordHasher ?? PasswordHasher(),
       _secretKey = SecretKey(hmacSecretBytes ?? _generateRandomBytes(32)),
       _uuid = uuid ?? const Uuid(),
       _ledgerWriter = LedgerAuditOutboxWriter(db: authority.serverDb);

  static const String _tokenPrefix = 'HBFSRV1';

  final CloudSyncAuthorityServer _authority;
  final PasswordHasher _passwordHasher;
  final SecretKey _secretKey;
  final Duration _tokenTtl;
  final Uuid _uuid;
  final LedgerAuditOutboxWriter _ledgerWriter;
  final Hmac _hmac = Hmac.sha256();

  static List<int> _generateRandomBytes(int len) {
    final rng = Random.secure();
    return List<int>.generate(len, (_) => rng.nextInt(256));
  }

  AppDatabase get _db => _authority.serverDb;

  ReportingAnalyticsRepository get _reporting => ReportingAnalyticsRepository(
    db: _db,
    catalogRepo: CatalogInventoryRepository(
      db: _db,
      ledgerWriter: _ledgerWriter,
    ),
    financeRepo: FinancePurchasingRepository(
      db: _db,
      ledgerWriter: _ledgerWriter,
    ),
    clockUtcMs: () => _authority.currentServerTimeMs,
  );

  FinancePurchasingRepository get _finance => FinancePurchasingRepository(
    db: _db,
    ledgerWriter: _ledgerWriter,
    clockUtcMs: () => _authority.currentServerTimeMs,
  );

  // ---------------------------------------------------------------------------
  // Cryptographic Server Authentication & Session Hydration
  // ---------------------------------------------------------------------------

  Future<ServerLoginResult> authenticateStaff({
    required String businessId,
    required String username,
    required String secret,
    bool isPin = false,
    required String deviceId,
  }) async {
    final cleanUsername = username.trim().toLowerCase();
    final nowMs = _authority.currentServerTimeMs;

    final userRow =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.businessId.equals(businessId) &
                  u.username.equals(cleanUsername) &
                  u.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (userRow == null || !userRow.isActive) {
      throw const SyncTransportException(
        'Invalid credentials or inactive staff account',
        isRetryable: false,
        statusCode: 401,
      );
    }

    if (userRow.pinLockedUntil != null && userRow.pinLockedUntil! > nowMs) {
      throw const SyncTransportException(
        'Staff account temporarily locked due to failed PIN attempts',
        isRetryable: false,
        statusCode: 423,
      );
    }

    final hashToVerify = isPin ? userRow.pinHash : userRow.passwordHash;
    if (hashToVerify == null ||
        !(await _passwordHasher.verifySecret(secret, hashToVerify))) {
      throw const SyncTransportException(
        'Invalid staff credentials',
        isRetryable: false,
        statusCode: 401,
      );
    }

    final devRow =
        await (_db.select(_db.devices)..where(
              (d) => d.id.equals(deviceId) & d.businessId.equals(businessId),
            ))
            .getSingleOrNull();
    if (devRow == null || devRow.isRevoked) {
      throw const SyncTransportException(
        'Device is unregistered or revoked on server',
        isRetryable: false,
        statusCode: 403,
      );
    }

    final session = await _hydrateServerSession(
      businessId: businessId,
      staffUserId: userRow.id,
      deviceId: deviceId,
    );

    final expiresAtMs = nowMs + _tokenTtl.inMilliseconds;
    final payload = <String, Object?>{
      'sub': userRow.id,
      'biz': businessId,
      'dev': deviceId,
      'iat': nowMs,
      'exp': expiresAtMs,
      'jti': _uuid.v4(),
    };
    final payloadB64 = base64UrlEncode(utf8.encode(jsonEncode(payload)));
    final mac = await _hmac.calculateMac(
      utf8.encode(payloadB64),
      secretKey: _secretKey,
    );
    final sigB64 = base64UrlEncode(mac.bytes);
    final token = '$_tokenPrefix.$payloadB64.$sigB64';

    await _auditServerEvent(
      businessId: businessId,
      storeId: session.activeStore.id,
      deviceId: deviceId,
      actorUserId: userRow.id,
      actionCode: 'SERVER_LOGIN_SUCCEEDED',
      entityType: 'staff_user',
      entityId: userRow.id,
      afterMap: <String, Object?>{
        'role_code': session.role.code,
        'method': isPin ? 'pin' : 'password',
      },
    );

    return ServerLoginResult(
      token: token,
      businessId: businessId,
      staffUserId: session.staffUser.id,
      deviceId: deviceId,
      username: session.staffUser.username,
      fullName: session.staffUser.fullName,
      roleCode: session.role.code,
      roleName: session.role.name,
      permissions: session.role.permissions,
      accessibleStoreIds: session.accessibleStores.map((s) => s.id).toList(),
      expiresAtMs: expiresAtMs,
    );
  }

  /// Verifies token integrity & expiry, reloads LIVE role, permissions & stores
  /// directly from [serverDb], and enforces permission + store authorization.
  Future<AuthenticatedStaffSession> authorizeRequest({
    required String authToken,
    String? requiredPermission,
    List<String> anyOfPermissions = const <String>[],
    String? targetStoreId,
    String? actionName,
  }) async {
    final parts = authToken.trim().split('.');
    if (parts.length != 3 || parts[0] != _tokenPrefix) {
      throw const SyncTransportException(
        'Missing or malformed server session token',
        isRetryable: false,
        statusCode: 401,
      );
    }

    final payloadB64 = parts[1];
    final providedSigB64 = parts[2];
    final expectedMac = await _hmac.calculateMac(
      utf8.encode(payloadB64),
      secretKey: _secretKey,
    );
    List<int> providedBytes;
    try {
      providedBytes = base64Url.decode(providedSigB64);
    } on FormatException {
      throw const SyncTransportException(
        'Invalid token signature encoding',
        isRetryable: false,
        statusCode: 401,
      );
    }

    if (!_constantTimeEquals(expectedMac.bytes, providedBytes)) {
      throw const SyncTransportException(
        'Server session signature verification failed',
        isRetryable: false,
        statusCode: 401,
      );
    }

    final payload = (jsonDecode(
      utf8.decode(base64Url.decode(payloadB64)),
    ) as Map).cast<String, dynamic>();
    final nowMs = _authority.currentServerTimeMs;
    final exp = (payload['exp'] as num?)?.toInt() ?? 0;
    if (exp < nowMs) {
      throw const SyncTransportException(
        'Server session token expired',
        isRetryable: false,
        statusCode: 401,
      );
    }

    final bizId = payload['biz'] as String;
    final staffId = payload['sub'] as String;
    final devId = payload['dev'] as String;

    final session = await _hydrateServerSession(
      businessId: bizId,
      staffUserId: staffId,
      deviceId: devId,
    );

    if (requiredPermission != null &&
        !session.hasPermission(requiredPermission)) {
      await _auditDeniedProbe(
        session: session,
        requiredPerm: requiredPermission,
        targetStoreId: targetStoreId,
        actionName: actionName,
      );
      throw SyncTransportException(
        'Forbidden: Role "${session.role.name}" lacks "$requiredPermission"',
        isRetryable: false,
        statusCode: 403,
      );
    }

    if (anyOfPermissions.isNotEmpty &&
        !anyOfPermissions.any(session.hasPermission)) {
      await _auditDeniedProbe(
        session: session,
        requiredPerm: anyOfPermissions.join(' | '),
        targetStoreId: targetStoreId,
        actionName: actionName,
      );
      throw SyncTransportException(
        'Forbidden: Role "${session.role.name}" lacks required capabilities (${anyOfPermissions.join(', ')})',
        isRetryable: false,
        statusCode: 403,
      );
    }

    if (targetStoreId != null && !session.canAccessStore(targetStoreId)) {
      await _auditDeniedProbe(
        session: session,
        requiredPerm: HishabPermission.storeManage,
        targetStoreId: targetStoreId,
        actionName: actionName,
      );
      throw SyncTransportException(
        'Forbidden: Staff "${session.staffUser.username}" has no access to store $targetStoreId',
        isRetryable: false,
        statusCode: 403,
      );
    }

    return session;
  }

  // ---------------------------------------------------------------------------
  // Server-Authorized Staff, Role & Multi-Store Admin Endpoints
  // ---------------------------------------------------------------------------

  Future<List<Map<String, Object?>>> fetchStaffUsers({
    required String authToken,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.staffView,
      actionName: 'SERVER_STAFF_LIST',
    );
    final users =
        await (_db.select(_db.staffUsers)
              ..where(
                (u) =>
                    u.businessId.equals(session.business.id) &
                    u.deletedAt.isNull(),
              )
              ..orderBy([(u) => OrderingTerm.asc(u.fullName)]))
            .get();
    final assigns = await (_db.select(
      _db.staffStoreAssignments,
    )..where((a) => a.businessId.equals(session.business.id))).get();
    final roles = {
      for (final r in await (_db.select(
        _db.roles,
      )..where((r) => r.businessId.equals(session.business.id))).get())
        r.id: r,
    };

    final storesByUser = <String, List<String>>{};
    for (final a in assigns) {
      storesByUser.putIfAbsent(a.staffUserId, () => <String>[]).add(a.storeId);
    }

    final accessibleSet = session.accessibleStores.map((s) => s.id).toSet();
    final wide = ReportingAnalyticsRepository.hasBusinessWideStoreScope(
      session,
    );

    final out = <Map<String, Object?>>[];
    for (final u in users) {
      final userStores = storesByUser[u.id] ?? const <String>[];
      if (!wide &&
          !u.canAccessAllStores &&
          !userStores.any(accessibleSet.contains)) {
        continue;
      }
      final role = roles[u.roleId];
      out.add(<String, Object?>{
        'id': u.id,
        'fullName': u.fullName,
        'username': u.username,
        'roleId': u.roleId,
        'roleCode': role?.code ?? 'custom',
        'roleName': role?.name ?? 'Staff',
        'isActive': u.isActive,
        'canAccessAllStores': u.canAccessAllStores,
        'assignedStoreIds': userStores,
      });
    }
    return out;
  }

  Future<Map<String, Object?>> saveStaffUser({
    required String authToken,
    String? existingStaffUserId,
    required String fullName,
    String? username,
    String? password,
    String? pin,
    required String roleId,
    required List<String> storeIds,
    bool canAccessAllStores = false,
    bool isActive = true,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.staffManage,
      actionName: 'SERVER_STAFF_SAVE',
    );

    final targetRole =
        await (_db.select(_db.roles)..where(
              (r) =>
                  r.id.equals(roleId) &
                  r.businessId.equals(session.business.id) &
                  r.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (targetRole == null) {
      throw const SyncTransportException(
        'Target role not found',
        isRetryable: false,
        statusCode: 400,
      );
    }

    if ((targetRole.code == SystemRoleCode.owner.code ||
            targetRole.code == SystemRoleCode.admin.code) &&
        session.role.systemRole != SystemRoleCode.owner) {
      await _auditDeniedProbe(
        session: session,
        requiredPerm: HishabPermission.businessOwnershipTransfer,
        actionName: 'SERVER_STAFF_PRIVILEGE_ESCALATION',
      );
      throw const SyncTransportException(
        'Forbidden: Only Business Owner can assign Owner or Admin role',
        isRetryable: false,
        statusCode: 403,
      );
    }

    for (final sId in storeIds) {
      if (!session.canAccessStore(sId)) {
        throw SyncTransportException(
          'Forbidden: Cannot assign store $sId outside your scope',
          isRetryable: false,
          statusCode: 403,
        );
      }
    }

    final nowMs = _authority.currentServerTimeMs;
    final effectiveStores = storeIds.isEmpty
        ? <String>[session.activeStore.id]
        : storeIds.toSet().toList();
    late String staffId;

    if (existingStaffUserId == null) {
      if ((username == null || username.trim().length < 3) ||
          (password == null || password.trim().length < 6)) {
        throw const SyncTransportException(
          'Username (min 3) and password (min 6) required',
          isRetryable: false,
          statusCode: 400,
        );
      }
      final cleanUser = username.trim().toLowerCase();
      final dup =
          await (_db.select(_db.staffUsers)..where(
                (u) =>
                    u.businessId.equals(session.business.id) &
                    u.username.equals(cleanUser) &
                    u.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (dup != null) {
        throw SyncTransportException(
          'Username "$cleanUser" already exists',
          isRetryable: false,
          statusCode: 409,
        );
      }

      staffId = _uuid.v7();
      final passHash = await _passwordHasher.hashSecret(password.trim());
      final pinHash = (pin != null && pin.trim().isNotEmpty)
          ? await _passwordHasher.hashSecret(pin.trim(), iterations: 60000)
          : null;

      await _db.transaction(() async {
        await _db
            .into(_db.staffUsers)
            .insert(
              StaffUsersCompanion.insert(
                id: staffId,
                businessId: session.business.id,
                fullName: fullName.trim(),
                username: cleanUser,
                passwordHash: passHash,
                pinHash: Value(pinHash),
                roleId: targetRole.id,
                canAccessAllStores: Value(canAccessAllStores),
                isActive: Value(isActive),
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            );
        for (final sId in effectiveStores) {
          await _db
              .into(_db.staffStoreAssignments)
              .insert(
                StaffStoreAssignmentsCompanion.insert(
                  id: _uuid.v7(),
                  businessId: session.business.id,
                  staffUserId: staffId,
                  storeId: sId,
                ),
              );
        }
      });
    } else {
      final existing =
          await (_db.select(_db.staffUsers)..where(
                (u) =>
                    u.id.equals(existingStaffUserId) &
                    u.businessId.equals(session.business.id) &
                    u.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (existing == null) {
        throw const SyncTransportException(
          'Staff user not found',
          isRetryable: false,
          statusCode: 404,
        );
      }
      final existingRole = await (_db.select(
        _db.roles,
      )..where((r) => r.id.equals(existing.roleId))).getSingle();
      if (existingRole.code == SystemRoleCode.owner.code &&
          session.role.systemRole != SystemRoleCode.owner) {
        throw const SyncTransportException(
          'Forbidden: Cannot modify Owner account',
          isRetryable: false,
          statusCode: 403,
        );
      }
      staffId = existing.id;
      await _db.transaction(() async {
        await (_db.update(
          _db.staffUsers,
        )..where((u) => u.id.equals(staffId))).write(
          StaffUsersCompanion(
            fullName: Value(fullName.trim()),
            roleId: Value(targetRole.id),
            canAccessAllStores: Value(canAccessAllStores),
            isActive: Value(isActive),
            updatedAt: Value(nowMs),
          ),
        );
        await (_db.delete(
          _db.staffStoreAssignments,
        )..where((a) => a.staffUserId.equals(staffId))).go();
        for (final sId in effectiveStores) {
          await _db
              .into(_db.staffStoreAssignments)
              .insert(
                StaffStoreAssignmentsCompanion.insert(
                  id: _uuid.v7(),
                  businessId: session.business.id,
                  staffUserId: staffId,
                  storeId: sId,
                ),
              );
        }
      });
    }

    await _auditServerEvent(
      businessId: session.business.id,
      storeId: session.activeStore.id,
      deviceId: session.device.id,
      actorUserId: session.staffUser.id,
      actionCode: existingStaffUserId == null
          ? 'SERVER_STAFF_CREATED'
          : 'SERVER_STAFF_UPDATED',
      entityType: 'staff_user',
      entityId: staffId,
      afterMap: <String, Object?>{
        'full_name': fullName.trim(),
        'role_id': targetRole.id,
        'stores': effectiveStores,
      },
    );

    final row = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.id.equals(staffId))).getSingle();
    return <String, Object?>{
      'id': row.id,
      'fullName': row.fullName,
      'username': row.username,
      'roleId': row.roleId,
      'isActive': row.isActive,
      'canAccessAllStores': row.canAccessAllStores,
      'assignedStoreIds': effectiveStores,
    };
  }

  Future<List<Map<String, Object?>>> fetchStores({
    required String authToken,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      actionName: 'SERVER_STORE_LIST',
    );
    return session.accessibleStores
        .map(
          (s) => <String, Object?>{
            'id': s.id,
            'name': s.name,
            'code': s.code,
            'offlineStockMode': s.offlineStockMode.code,
            'isDefault': s.isDefault,
            'isActive': s.isActive,
          },
        )
        .toList();
  }

  Future<Map<String, Object?>> saveStore({
    required String authToken,
    String? existingStoreId,
    required String name,
    required String code,
    String? address,
    String? phone,
    OfflineStockMode offlineStockMode = OfflineStockMode.strict,
    bool isActive = true,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.storeManage,
      actionName: 'SERVER_STORE_SAVE',
    );
    final nowMs = _authority.currentServerTimeMs;
    final cleanName = name.trim();
    final normCode = code.trim().toUpperCase();
    late String storeId;

    if (existingStoreId == null) {
      storeId = _uuid.v7();
      await _db
          .into(_db.stores)
          .insert(
            StoresCompanion.insert(
              id: storeId,
              businessId: session.business.id,
              name: cleanName,
              code: normCode,
              address: Value(address?.trim()),
              phone: Value(phone?.trim()),
              offlineStockMode: Value(offlineStockMode.code),
              isDefault: const Value(false),
              isActive: Value(isActive),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
    } else {
      storeId = existingStoreId;
      await (_db.update(_db.stores)..where(
            (s) =>
                s.id.equals(storeId) & s.businessId.equals(session.business.id),
          ))
          .write(
            StoresCompanion(
              name: Value(cleanName),
              code: Value(normCode),
              address: Value(address?.trim()),
              phone: Value(phone?.trim()),
              offlineStockMode: Value(offlineStockMode.code),
              isActive: Value(isActive),
              updatedAt: Value(nowMs),
            ),
          );
    }

    await _auditServerEvent(
      businessId: session.business.id,
      storeId: storeId,
      deviceId: session.device.id,
      actorUserId: session.staffUser.id,
      actionCode: existingStoreId == null
          ? 'SERVER_STORE_CREATED'
          : 'SERVER_STORE_UPDATED',
      entityType: 'store',
      entityId: storeId,
      afterMap: <String, Object?>{'name': cleanName, 'code': normCode},
    );

    final row = await (_db.select(
      _db.stores,
    )..where((s) => s.id.equals(storeId))).getSingle();
    return <String, Object?>{
      'id': row.id,
      'name': row.name,
      'code': row.code,
      'offlineStockMode': row.offlineStockMode,
      'isDefault': row.isDefault,
      'isActive': row.isActive,
    };
  }

  // ---------------------------------------------------------------------------
  // Server-Authorized Reporting Endpoints (Never Trust Client Claims!)
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> fetchDashboardSummary({
    required String authToken,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      targetStoreId: storeId,
      actionName: 'SERVER_DASHBOARD',
    );
    final snap = await _reporting.getDashboardSnapshot(
      session: session,
      storeId: storeId,
      fromMs: fromMs,
      toMs: toMs,
    );
    return <String, Object?>{
      'workspaceRole': snap.workspaceRole.code,
      'activeStoreId': snap.activeStoreId,
      'activeStoreName': snap.activeStoreName,
      'isConsolidatedAllStores': snap.isConsolidatedAllStores,
      'salesCount': snap.salesCount,
      'totalBilledInclTaxPaisa': snap.totalBilledInclTaxPaisa,
      'netRevenueExTaxPaisa': snap.netRevenueExTaxPaisa,
      'averageTicketPaisa': snap.averageTicketPaisa,
      'netCogsPaisa': snap.netCogsPaisa,
      'grossProfitPaisa': snap.grossProfitPaisa,
      'operatingExpensesPaisa': snap.operatingExpensesPaisa,
      'netProfitPaisa': snap.netProfitPaisa,
      'customerReceivablePaisa': snap.customerReceivablePaisa,
      'supplierPayablePaisa': snap.supplierPayablePaisa,
      'inventoryCostValuationPaisa': snap.inventoryCostValuationPaisa,
      'lowStockCount': snap.lowStockCount,
      'expiryAlertCount': snap.expiryAlertCount,
      'openShiftsCount': snap.openShiftsCount,
      'storeBreakdown': [for (final s in snap.storeBreakdown) s.toJson()],
      'paymentMix': [for (final m in snap.paymentMix) m.toJson()],
    };
  }

  Future<Map<String, Object?>> fetchProfitAndLossReport({
    required String authToken,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.reportProfitMargin,
      targetStoreId: storeId,
      actionName: 'SERVER_REPORT_PNL',
    );
    if (!session.hasPermission(HishabPermission.catalogViewCost)) {
      throw const SyncTransportException(
        'Forbidden: Role lacks catalog.view_cost',
        isRetryable: false,
        statusCode: 403,
      );
    }
    try {
      final pnl = await _finance.generateProfitAndLossReport(
        session: session,
        storeId: storeId,
        fromMs: fromMs,
        toMs: toMs,
      );
      return <String, Object?>{
        'netRevenuePaisa': pnl.netRevenuePaisa,
        'netCogsPaisa': pnl.netCogsPaisa,
        'grossProfitPaisa': pnl.grossProfitPaisa,
        'operatingExpensesPaisa': pnl.operatingExpensesPaisa,
        'operatingNetProfitPaisa': pnl.operatingNetProfitPaisa,
        'netProfitAfterWriteOffsPaisa': pnl.netProfitAfterWriteOffsPaisa,
        'salesCount': pnl.salesCount,
        'returnsCount': pnl.returnsCount,
        'purchasesTotalPaisa': pnl.purchasesTotalPaisa,
        'inventoryCostValuationPaisa': pnl.inventoryCostValuationPaisa,
      };
    } on PermissionDeniedException catch (e) {
      throw SyncTransportException(
        e.toString(),
        isRetryable: false,
        statusCode: 403,
      );
    }
  }

  Future<Map<String, Object?>> fetchConsolidatedReport({
    required String authToken,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.reportProfitMargin,
      actionName: 'SERVER_REPORT_CONSOLIDATED',
    );
    try {
      final rep = await _reporting.getConsolidatedBusinessReport(
        session: session,
        fromMs: fromMs,
        toMs: toMs,
      );
      return <String, Object?>{
        'storeCount': rep.storeCount,
        'totalSalesCount': rep.totalSalesCount,
        'totalReturnsCount': rep.totalReturnsCount,
        'totalPurchasesCount': rep.totalPurchasesCount,
        'totalPurchasesPaisa': rep.totalPurchasesPaisa,
        'totalInventoryCostValuationPaisa':
            rep.totalInventoryCostValuationPaisa,
        'netRevenuePaisa': rep.pnl.netRevenuePaisa,
        'netCogsPaisa': rep.pnl.netCogsPaisa,
        'grossProfitPaisa': rep.pnl.grossProfitPaisa,
        'operatingExpensesPaisa': rep.pnl.operatingExpensesPaisa,
        'netProfitPaisa': rep.pnl.netProfitAfterWriteOffsPaisa,
        'stores': [for (final s in rep.stores) s.toJson()],
      };
    } on PermissionDeniedException catch (e) {
      throw SyncTransportException(
        e.toString(),
        isRetryable: false,
        statusCode: 403,
      );
    }
  }

  Future<Map<String, Object?>> fetchSalesReport({
    required String authToken,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.reportSalesOperational,
      targetStoreId: storeId,
      actionName: 'SERVER_REPORT_SALES',
    );
    final rep = await _reporting.getSalesReport(
      session: session,
      storeId: storeId,
      fromMs: fromMs,
      toMs: toMs,
    );
    return <String, Object?>{
      'totalInvoices': rep.totalInvoices,
      'grossSalesExTaxPaisa': rep.grossSalesExTaxPaisa,
      'returnsExTaxPaisa': rep.returnsExTaxPaisa,
      'netSalesExTaxPaisa': rep.netSalesExTaxPaisa,
      'totalBilledInclTaxPaisa': rep.totalBilledInclTaxPaisa,
      'totalCollectedPaisa': rep.totalCollectedPaisa,
      'totalDueCreatedPaisa': rep.totalDueCreatedPaisa,
    };
  }

  Future<Map<String, Object?>> fetchPurchaseReport({
    required String authToken,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.purchaseViewCreate,
      targetStoreId: storeId,
      actionName: 'SERVER_REPORT_PURCHASES',
    );
    if (!session.hasPermission(HishabPermission.catalogViewCost)) {
      throw const SyncTransportException(
        'Forbidden: Role lacks catalog.view_cost',
        isRetryable: false,
        statusCode: 403,
      );
    }
    final rep = await _reporting.getPurchaseReport(
      session: session,
      storeId: storeId,
      fromMs: fromMs,
      toMs: toMs,
    );
    return <String, Object?>{
      'totalPurchasesCount': rep.totalPurchasesCount,
      'grossPurchasesTotalPaisa': rep.grossPurchasesTotalPaisa,
      'totalReturnsPaisa': rep.totalReturnsPaisa,
      'netPurchasesPaisa': rep.netPurchasesPaisa,
      'totalPaidPaisa': rep.totalPaidPaisa,
      'totalDueOnPurchasesPaisa': rep.totalDueOnPurchasesPaisa,
    };
  }

  Future<Map<String, Object?>> fetchExpenseReport({
    required String authToken,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      anyOfPermissions: const [
        HishabPermission.expenseManage,
        HishabPermission.reportProfitMargin,
      ],
      targetStoreId: storeId,
      actionName: 'SERVER_REPORT_EXPENSES',
    );
    final rep = await _reporting.getExpenseReport(
      session: session,
      storeId: storeId,
      fromMs: fromMs,
      toMs: toMs,
    );
    return <String, Object?>{
      'activeExpenseCount': rep.activeExpenseCount,
      'reversedExpenseCount': rep.reversedExpenseCount,
      'totalActiveExpensesPaisa': rep.totalActiveExpensesPaisa,
      'cashDrawerOutflowPaisa': rep.cashDrawerOutflowPaisa,
    };
  }

  Future<Map<String, Object?>> fetchStockDiscrepancyReport({
    required String authToken,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      anyOfPermissions: const [
        HishabPermission.inventoryAdjust,
        HishabPermission.reportSalesOperational,
      ],
      targetStoreId: storeId,
      actionName: 'SERVER_REPORT_DISCREPANCIES',
    );
    final rep = await _reporting.getStockDiscrepancyReport(
      session: session,
      storeId: storeId,
      fromMs: fromMs,
      toMs: toMs,
    );
    return <String, Object?>{
      'auditsCount': rep.auditsCount,
      'writeOffEventsCount': rep.writeOffEventsCount,
      'totalShortageUnitsScaled': rep.totalShortageUnitsScaled,
      'totalSurplusUnitsScaled': rep.totalSurplusUnitsScaled,
      'netVarianceUnitsScaled': rep.netVarianceUnitsScaled,
      'netVarianceCostPaisa': rep.netVarianceCostPaisa,
    };
  }

  Future<List<Map<String, Object?>>> fetchActivityLogs({
    required String authToken,
    String? storeId,
    String? staffUserId,
    String? actionFilter,
    int limit = 100,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      requiredPermission: HishabPermission.auditView,
      targetStoreId: storeId,
      actionName: 'SERVER_ACTIVITY_LOGS',
    );
    final logs = await _reporting.listStaffActivityLogs(
      session: session,
      storeId: storeId,
      staffUserId: staffUserId,
      actionFilter: actionFilter,
      limit: limit,
    );
    return [for (final l in logs) l.toJson()];
  }

  /// Validates that an actor's server permissions permit every outbox operation
  /// and target store before forwarding to atomic sync processing.
  Future<SyncPushBatchResponse> pushAuthorizedOutbox({
    required String authToken,
    required SyncPushBatchRequest request,
  }) async {
    final session = await authorizeRequest(
      authToken: authToken,
      actionName: 'SERVER_SYNC_PUSH',
    );
    if (session.business.id != request.businessId ||
        session.device.id != request.deviceId) {
      throw const SyncTransportException(
        'Forbidden: Token business/device does not match push batch',
        isRetryable: false,
        statusCode: 403,
      );
    }

    for (final item in request.items) {
      final reqPerm = _requiredPermissionForOutboxOp(item.operationType);
      if (reqPerm != null && !session.hasPermission(reqPerm)) {
        await _auditDeniedProbe(
          session: session,
          requiredPerm: reqPerm,
          targetStoreId: item.payload['store_id'] as String?,
          actionName: 'OUTBOX_${item.operationType}',
        );
        throw SyncTransportException(
          'Forbidden: Role "${session.role.name}" cannot push ${item.operationType} (missing $reqPerm)',
          isRetryable: false,
          statusCode: 403,
        );
      }
      final stId = item.payload['store_id'] as String?;
      if (stId != null && !session.canAccessStore(stId)) {
        throw SyncTransportException(
          'Forbidden: Staff cannot mutate unassigned store $stId',
          isRetryable: false,
          statusCode: 403,
        );
      }
    }
    return _authority.processPushBatch(request);
  }

  String? _requiredPermissionForOutboxOp(String op) {
    return switch (op) {
      'COMMIT_SALE' => HishabPermission.posSaleCreate,
      'VOID_SALE' || 'COMMIT_SALE_RETURN' => HishabPermission.posSaleReturnVoid,
      'COMMIT_STOCK_MOVEMENT' => HishabPermission.inventoryAdjust,
      'CREATE_PURCHASE' ||
      'CREATE_PURCHASE_RETURN' => HishabPermission.purchaseViewCreate,
      'RECORD_EXPENSE' || 'REVERSE_EXPENSE' => HishabPermission.expenseCreate,
      'UPSERT_STAFF_USER' => HishabPermission.staffManage,
      'UPSERT_ROLE' => HishabPermission.roleManage,
      'UPSERT_STORE' => HishabPermission.storeManage,
      'UPSERT_BUSINESS' => HishabPermission.businessSettingsManage,
      'POST_STOCK_AUDIT' => HishabPermission.inventoryAdjust,
      _ => null,
    };
  }

  // ---------------------------------------------------------------------------
  // Internal Hydration & Audit Logging
  // ---------------------------------------------------------------------------

  Future<AuthenticatedStaffSession> _hydrateServerSession({
    required String businessId,
    required String staffUserId,
    required String deviceId,
  }) async {
    final biz = await (_db.select(
      _db.businesses,
    )..where((b) => b.id.equals(businessId))).getSingleOrNull();
    final user =
        await (_db.select(_db.staffUsers)..where(
              (u) =>
                  u.id.equals(staffUserId) &
                  u.businessId.equals(businessId) &
                  u.deletedAt.isNull() &
                  u.isActive.equals(true),
            ))
            .getSingleOrNull();
    final dev =
        await (_db.select(_db.devices)..where(
              (d) =>
                  d.id.equals(deviceId) &
                  d.businessId.equals(businessId) &
                  d.isRevoked.equals(false),
            ))
            .getSingleOrNull();

    if (biz == null || user == null || dev == null) {
      throw const SyncTransportException(
        'Unauthorized: Business, active staff user, or non-revoked device missing',
        isRetryable: false,
        statusCode: 403,
      );
    }

    final roleRow = await (_db.select(
      _db.roles,
    )..where((r) => r.id.equals(user.roleId))).getSingle();
    final permRows = await (_db.select(
      _db.rolePermissions,
    )..where((rp) => rp.roleId.equals(roleRow.id))).get();

    final allStoreRows =
        await (_db.select(_db.stores)
              ..where(
                (s) =>
                    s.businessId.equals(businessId) &
                    s.deletedAt.isNull() &
                    s.isActive.equals(true),
              )
              ..orderBy([
                (s) => OrderingTerm.desc(s.isDefault),
                (s) => OrderingTerm.asc(s.createdAt),
              ]))
            .get();
    final assignRows = await (_db.select(
      _db.staffStoreAssignments,
    )..where((a) => a.staffUserId.equals(user.id))).get();
    final assignedIds = assignRows.map((a) => a.storeId).toList();
    final sysRole = SystemRoleCode.fromCode(roleRow.code);
    final canAll =
        user.canAccessAllStores ||
        sysRole == SystemRoleCode.owner ||
        sysRole == SystemRoleCode.admin;

    final stores = allStoreRows
        .map(
          (s) => StoreEntity(
            id: s.id,
            businessId: s.businessId,
            name: s.name,
            code: s.code,
            address: s.address,
            phone: s.phone,
            offlineStockMode: OfflineStockMode.fromCode(s.offlineStockMode),
            isDefault: s.isDefault,
            isActive: s.isActive,
            createdAtMs: s.createdAt,
            updatedAtMs: s.updatedAt,
          ),
        )
        .where((s) => canAll || assignedIds.contains(s.id))
        .toList();

    if (stores.isEmpty) {
      throw const SyncTransportException(
        'Forbidden: Staff user has no accessible active stores',
        isRetryable: false,
        statusCode: 403,
      );
    }

    final activeStore = stores.firstWhere(
      (s) => s.id == dev.storeId,
      orElse: () => stores.first,
    );

    final cats = (jsonDecode(biz.categoriesJson) as List)
        .map((c) => BusinessCategory.fromCode(c.toString()))
        .toList();

    return AuthenticatedStaffSession(
      business: BusinessEntity(
        id: biz.id,
        name: biz.name,
        legalName: biz.legalName,
        categories: cats,
        currencyCode: biz.currencyCode,
        defaultLocale: biz.defaultLocale,
        binVatNumber: biz.binVatNumber,
        phone: biz.phone,
        email: biz.email,
        address: biz.address,
        ownerUserId: biz.ownerUserId,
        deploymentMode: DeploymentMode.fromCode(biz.deploymentMode),
        onboardingIdempotencyKey: biz.onboardingIdempotencyKey,
        createdAtMs: biz.createdAt,
        updatedAtMs: biz.updatedAt,
      ),
      activeStore: activeStore,
      device: DeviceEntity(
        id: dev.id,
        businessId: dev.businessId,
        storeId: dev.storeId,
        deviceName: dev.deviceName,
        platform: DevicePlatform.fromCode(dev.platform),
        fingerprintHash: dev.deviceFingerprintHash,
        lastSeenAtMs: dev.lastSeenAt,
        isRevoked: dev.isRevoked,
        createdAtMs: dev.createdAt,
      ),
      staffUser: StaffUserEntity(
        id: user.id,
        businessId: user.businessId,
        fullName: user.fullName,
        username: user.username,
        phone: user.phone,
        email: user.email,
        cloudAuthUid: user.cloudAuthUid,
        googleEmail: user.googleEmail,
        roleId: user.roleId,
        hasPin: user.pinHash != null && user.pinHash!.isNotEmpty,
        pinFailedAttempts: user.pinFailedAttempts,
        pinLockedUntilMs: user.pinLockedUntil,
        isActive: user.isActive,
        canAccessAllStores: user.canAccessAllStores,
        assignedStoreIds: assignedIds,
      ),
      role: RoleEntity(
        id: roleRow.id,
        businessId: roleRow.businessId,
        code: roleRow.code,
        name: roleRow.name,
        isSystem: roleRow.isSystem,
        maxDiscountBps: roleRow.maxDiscountBps,
        permissions: Set<String>.unmodifiable(
          permRows.map((e) => e.permissionKey),
        ),
      ),
      accessibleStores: stores,
    );
  }

  Future<void> _auditServerEvent({
    required String businessId,
    String? storeId,
    required String deviceId,
    required String actorUserId,
    required String actionCode,
    required String entityType,
    required String entityId,
    Map<String, Object?>? afterMap,
    String? reason,
  }) async {
    await _db.transaction(() async {
      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: businessId,
        storeId: storeId,
        deviceId: deviceId,
        actorUserId: actorUserId,
        actionCode: actionCode,
        entityType: entityType,
        entityId: entityId,
        afterMap: afterMap,
        reason: reason,
        outboxOpType: null,
        nowMs: _authority.currentServerTimeMs,
      );
    });
  }

  Future<void> _auditDeniedProbe({
    required AuthenticatedStaffSession session,
    required String requiredPerm,
    String? targetStoreId,
    String? actionName,
  }) async {
    await _auditServerEvent(
      businessId: session.business.id,
      storeId: targetStoreId ?? session.activeStore.id,
      deviceId: session.device.id,
      actorUserId: session.staffUser.id,
      actionCode: 'SERVER_ACCESS_DENIED',
      entityType: 'security',
      entityId: actionName ?? requiredPerm,
      afterMap: <String, Object?>{
        'role_code': session.role.code,
        'required_permission': requiredPerm,
        'target_store_id': targetStoreId,
        'action': actionName,
      },
      reason: 'Unauthorized server request blocked (403 Forbidden)',
    );
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
