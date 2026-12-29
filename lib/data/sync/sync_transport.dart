import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/domain/pos_models.dart';
import '../../core/domain/sync_models.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/domain/value_objects.dart';
import '../../core/security/password_hasher.dart';
import 'cloud_server_rbac_gateway.dart';
import 'cloud_sync_authority_server.dart';

/// Client-to-server transport contract supporting local in-process testing,
/// real loopback/LAN HTTP servers, and deterministic fault injection.
abstract interface class SyncTransportPort {
  Future<int> checkHealthAndServerTime(String businessId);

  Future<DeviceEntity> registerDevice({
    required String businessId,
    required String deviceId,
    required String storeId,
    required String deviceName,
    required DevicePlatform platform,
    String? fingerprintHash,
  });

  Future<
    ({
      OfflineStockAllocationEntity allocation,
      int serverTimeMs,
      int latestServerSeq,
    })
  >
  requestOfflineAllocation({
    required String businessId,
    required String storeId,
    required String deviceId,
    required String variantId,
    String? batchId,
    required int requestedQtyScaled,
    required String grantedByUserId,
    int? expiresAtMs,
  });

  Future<SyncPushBatchResponse> pushBatch(SyncPushBatchRequest request);

  Future<SyncPullResponse> pullEvents({
    required String businessId,
    required String deviceId,
    required int afterServerSeq,
    String? storeId,
  });
}

/// Direct in-process transport connected to a [CloudSyncAuthorityServer].
class DirectSyncTransport implements SyncTransportPort {
  DirectSyncTransport(this.server);

  final CloudSyncAuthorityServer server;

  @override
  Future<int> checkHealthAndServerTime(String businessId) async {
    return server.currentServerTimeMs;
  }

  @override
  Future<DeviceEntity> registerDevice({
    required String businessId,
    required String deviceId,
    required String storeId,
    required String deviceName,
    required DevicePlatform platform,
    String? fingerprintHash,
  }) {
    return server.registerOrHeartbeatDevice(
      businessId: businessId,
      deviceId: deviceId,
      storeId: storeId,
      deviceName: deviceName,
      platform: platform,
      fingerprintHash: fingerprintHash,
    );
  }

  @override
  Future<
    ({
      OfflineStockAllocationEntity allocation,
      int serverTimeMs,
      int latestServerSeq,
    })
  >
  requestOfflineAllocation({
    required String businessId,
    required String storeId,
    required String deviceId,
    required String variantId,
    String? batchId,
    required int requestedQtyScaled,
    required String grantedByUserId,
    int? expiresAtMs,
  }) {
    return server.requestOfflineAllocation(
      businessId: businessId,
      storeId: storeId,
      deviceId: deviceId,
      variantId: variantId,
      batchId: batchId,
      requestedQtyScaled: requestedQtyScaled,
      grantedByUserId: grantedByUserId,
      expiresAtMs: expiresAtMs,
    );
  }

  @override
  Future<SyncPushBatchResponse> pushBatch(SyncPushBatchRequest request) {
    return server.processPushBatch(request);
  }

  @override
  Future<SyncPullResponse> pullEvents({
    required String businessId,
    required String deviceId,
    required int afterServerSeq,
    String? storeId,
  }) {
    return server.pullEvents(
      businessId: businessId,
      deviceId: deviceId,
      afterServerSeq: afterServerSeq,
      storeId: storeId,
    );
  }
}

/// Real loopback `dart:io` HTTP JSON server exposing [CloudSyncAuthorityServer]
/// and server-authorized RBAC endpoints via [CloudServerRbacGateway].
/// Supports clean `stop()` / `start()` restarts over persistent disk SQLite files.
class HttpLoopbackSyncServer {
  HttpLoopbackSyncServer(
    this.authority, {
    CloudServerRbacGateway? rbacGateway,
    PasswordHasher? passwordHasher,
  }) : rbac =
           rbacGateway ??
           CloudServerRbacGateway(
             authority: authority,
             passwordHasher: passwordHasher,
           );

  final CloudSyncAuthorityServer authority;
  final CloudServerRbacGateway rbac;
  HttpServer? _httpServer;

  int get port {
    final s = _httpServer;
    if (s == null) {
      throw StateError('HttpLoopbackSyncServer is not running');
    }
    return s.port;
  }

  Uri get baseUri => Uri.parse('http://127.0.0.1:$port');

  bool get isRunning => _httpServer != null;

  Future<void> start({int port = 0}) async {
    if (_httpServer != null) return;
    _httpServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
      shared: false,
    );
    _httpServer!.listen(_handleRequest);
  }

  Future<void> stop({bool force = true}) async {
    final s = _httpServer;
    _httpServer = null;
    if (s != null) {
      await s.close(force: force);
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/sync/health') {
        await _writeJson(req.response, HttpStatus.ok, <String, Object?>{
          'ok': true,
          'serverTimeMs': authority.currentServerTimeMs,
        });
        return;
      }

      if (req.method == 'POST' && path == '/sync/register-device') {
        final body = await _readJsonBody(req);
        final dev = await authority.registerOrHeartbeatDevice(
          businessId: body['businessId'] as String,
          deviceId: body['deviceId'] as String,
          storeId: body['storeId'] as String,
          deviceName: body['deviceName'] as String,
          platform: DevicePlatform.fromCode(
            body['platform'] as String? ?? 'windows',
          ),
          fingerprintHash: body['fingerprintHash'] as String?,
        );
        await _writeJson(req.response, HttpStatus.ok, <String, Object?>{
          'id': dev.id,
          'businessId': dev.businessId,
          'storeId': dev.storeId,
          'deviceName': dev.deviceName,
          'platform': dev.platform.code,
          'fingerprintHash': dev.fingerprintHash,
          'lastSeenAtMs': dev.lastSeenAtMs,
          'isRevoked': dev.isRevoked,
          'createdAtMs': dev.createdAtMs,
        });
        return;
      }

      if (req.method == 'POST' && path == '/sync/allocate') {
        final body = await _readJsonBody(req);
        final res = await authority.requestOfflineAllocation(
          businessId: body['businessId'] as String,
          storeId: body['storeId'] as String,
          deviceId: body['deviceId'] as String,
          variantId: body['variantId'] as String,
          batchId: body['batchId'] as String?,
          requestedQtyScaled: (body['requestedQtyScaled'] as num).toInt(),
          grantedByUserId: body['grantedByUserId'] as String,
          expiresAtMs: (body['expiresAtMs'] as num?)?.toInt(),
        );
        final a = res.allocation;
        await _writeJson(req.response, HttpStatus.ok, <String, Object?>{
          'serverTimeMs': res.serverTimeMs,
          'latestServerSeq': res.latestServerSeq,
          'allocation': <String, Object?>{
            'id': a.id,
            'businessId': a.businessId,
            'storeId': a.storeId,
            'deviceId': a.deviceId,
            'variantId': a.variantId,
            'batchId': a.batchId,
            'allocationEpochId': a.allocationEpochId,
            'allocatedQtyScaled': a.allocatedQtyScaled,
            'consumedQtyScaled': a.consumedQtyScaled,
            'status': a.status,
            'grantedByUserId': a.grantedByUserId,
            'expiresAtMs': a.expiresAtMs,
            'createdAtMs': a.createdAtMs,
            'updatedAtMs': a.updatedAtMs,
          },
        });
        return;
      }

      if (req.method == 'POST' && path == '/sync/push') {
        final body = await _readJsonBody(req);
        final resp = await authority.processPushBatch(
          SyncPushBatchRequest.fromJson(body),
        );
        await _writeJson(req.response, HttpStatus.ok, resp.toJson());
        return;
      }

      if (req.method == 'POST' && path == '/sync/pull') {
        final body = await _readJsonBody(req);
        final resp = await authority.pullEvents(
          businessId: body['businessId'] as String,
          deviceId: body['deviceId'] as String,
          afterServerSeq: (body['afterServerSeq'] as num).toInt(),
          storeId: body['storeId'] as String?,
        );
        await _writeJson(req.response, HttpStatus.ok, resp.toJson());
        return;
      }

      if (req.method == 'POST' && path == '/api/auth/login') {
        final body = await _readJsonBody(req);
        final login = await rbac.authenticateStaff(
          businessId: body['businessId'] as String,
          username: body['username'] as String,
          secret: body['secret'] as String,
          isPin: body['isPin'] as bool? ?? false,
          deviceId: body['deviceId'] as String,
        );
        await _writeJson(req.response, HttpStatus.ok, login.toJson());
        return;
      }

      if (path.startsWith('/api/')) {
        final body = req.method == 'POST'
            ? await _readJsonBody(req)
            : <String, dynamic>{};
        final token = _extractBearerToken(req, body);

        if (req.method == 'POST' && path == '/api/staff/list') {
          final staff = await rbac.fetchStaffUsers(authToken: token);
          await _writeJson(req.response, HttpStatus.ok, {'items': staff});
          return;
        }
        if (req.method == 'POST' && path == '/api/staff/save') {
          final saved = await rbac.saveStaffUser(
            authToken: token,
            existingStaffUserId: body['existingStaffUserId'] as String?,
            fullName: body['fullName'] as String,
            username: body['username'] as String?,
            password: body['password'] as String?,
            pin: body['pin'] as String?,
            roleId: body['roleId'] as String,
            storeIds: ((body['storeIds'] as List?) ?? const [])
                .map((e) => e.toString())
                .toList(),
            canAccessAllStores: body['canAccessAllStores'] as bool? ?? false,
            isActive: body['isActive'] as bool? ?? true,
          );
          await _writeJson(req.response, HttpStatus.ok, saved);
          return;
        }
        if (req.method == 'POST' && path == '/api/stores/list') {
          final stores = await rbac.fetchStores(authToken: token);
          await _writeJson(req.response, HttpStatus.ok, {'items': stores});
          return;
        }
        if (req.method == 'POST' && path == '/api/stores/save') {
          final saved = await rbac.saveStore(
            authToken: token,
            existingStoreId: body['existingStoreId'] as String?,
            name: body['name'] as String,
            code: body['code'] as String,
            address: body['address'] as String?,
            phone: body['phone'] as String?,
            offlineStockMode: OfflineStockMode.fromCode(
              body['offlineStockMode'] as String? ?? 'strict',
            ),
            isActive: body['isActive'] as bool? ?? true,
          );
          await _writeJson(req.response, HttpStatus.ok, saved);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/dashboard') {
          final data = await rbac.fetchDashboardSummary(
            authToken: token,
            storeId: body['storeId'] as String?,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/pnl') {
          final data = await rbac.fetchProfitAndLossReport(
            authToken: token,
            storeId: body['storeId'] as String?,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/consolidated') {
          final data = await rbac.fetchConsolidatedReport(
            authToken: token,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/sales') {
          final data = await rbac.fetchSalesReport(
            authToken: token,
            storeId: body['storeId'] as String?,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/purchases') {
          final data = await rbac.fetchPurchaseReport(
            authToken: token,
            storeId: body['storeId'] as String?,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/expenses') {
          final data = await rbac.fetchExpenseReport(
            authToken: token,
            storeId: body['storeId'] as String?,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/reports/discrepancies') {
          final data = await rbac.fetchStockDiscrepancyReport(
            authToken: token,
            storeId: body['storeId'] as String?,
            fromMs: (body['fromMs'] as num?)?.toInt(),
            toMs: (body['toMs'] as num?)?.toInt(),
          );
          await _writeJson(req.response, HttpStatus.ok, data);
          return;
        }
        if (req.method == 'POST' && path == '/api/activity-logs') {
          final items = await rbac.fetchActivityLogs(
            authToken: token,
            storeId: body['storeId'] as String?,
            staffUserId: body['staffUserId'] as String?,
            actionFilter: body['actionFilter'] as String?,
            limit: (body['limit'] as num?)?.toInt() ?? 100,
          );
          await _writeJson(req.response, HttpStatus.ok, {'items': items});
          return;
        }
        if (req.method == 'POST' && path == '/api/sync/push-authorized') {
          final resp = await rbac.pushAuthorizedOutbox(
            authToken: token,
            request: SyncPushBatchRequest.fromJson(
              (body['request'] as Map).cast<String, dynamic>(),
            ),
          );
          await _writeJson(req.response, HttpStatus.ok, resp.toJson());
          return;
        }
      }

      await _writeJson(req.response, HttpStatus.notFound, <String, Object?>{
        'error': 'Unknown route $path',
      });
    } on SyncTransportException catch (e) {
      await _writeJson(
        req.response,
        e.statusCode ?? HttpStatus.conflict,
        <String, Object?>{'error': e.message, 'retryable': e.isRetryable},
      );
    } on Object catch (e) {
      await _writeJson(
        req.response,
        HttpStatus.internalServerError,
        <String, Object?>{'error': e.toString(), 'retryable': true},
      );
    }
  }

  String _extractBearerToken(HttpRequest req, Map<String, dynamic> body) {
    final header = req.headers.value(HttpHeaders.authorizationHeader);
    if (header != null && header.toLowerCase().startsWith('bearer ')) {
      return header.substring(7).trim();
    }
    return (body['authToken'] as String?) ?? '';
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
    final text = await utf8.decoder.bind(req).join();
    if (text.trim().isEmpty) return <String, dynamic>{};
    return (jsonDecode(text) as Map).cast<String, dynamic>();
  }

  Future<void> _writeJson(
    HttpResponse res,
    int statusCode,
    Map<String, Object?> json,
  ) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(json));
    await res.close();
  }
}

/// Real HTTP JSON client speaking to [HttpLoopbackSyncServer] or a cloud endpoint.
class HttpSyncTransportClient implements SyncTransportPort {
  HttpSyncTransportClient({
    required this.baseUri,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 5),
  }) : _client = client ?? http.Client();

  Uri baseUri;
  final http.Client _client;
  final Duration requestTimeout;

  void close() => _client.close();

  Future<Map<String, dynamic>> _getJson(String path) async {
    try {
      final resp = await _client
          .get(baseUri.resolve(path))
          .timeout(requestTimeout);
      if (resp.statusCode >= 400) {
        final err = _extractErr(resp.body);
        throw SyncTransportException(
          err,
          isRetryable: resp.statusCode >= 500,
          statusCode: resp.statusCode,
        );
      }
      return (jsonDecode(resp.body) as Map).cast<String, dynamic>();
    } on TimeoutException catch (e) {
      throw SyncTransportException(
        'HTTP GET timeout on $path: ${e.message ?? 'timed out'}',
        isRetryable: true,
        isTimeout: true,
      );
    } on SyncTransportException {
      rethrow;
    } on Object catch (e) {
      throw SyncTransportException(
        'Network error on $path: $e',
        isRetryable: true,
      );
    }
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, Object?> body, {
    String? authToken,
  }) async {
    try {
      final headers = <String, String>{
        'content-type': 'application/json',
        if (authToken != null && authToken.isNotEmpty)
          'authorization': 'Bearer $authToken',
      };
      final resp = await _client
          .post(baseUri.resolve(path), headers: headers, body: jsonEncode(body))
          .timeout(requestTimeout);
      if (resp.statusCode >= 400) {
        final err = _extractErr(resp.body);
        throw SyncTransportException(
          err,
          isRetryable: resp.statusCode >= 500,
          statusCode: resp.statusCode,
        );
      }
      return (jsonDecode(resp.body) as Map).cast<String, dynamic>();
    } on TimeoutException catch (e) {
      throw SyncTransportException(
        'HTTP POST timeout on $path: ${e.message ?? 'timed out'}',
        isRetryable: true,
        isTimeout: true,
      );
    } on SyncTransportException {
      rethrow;
    } on Object catch (e) {
      throw SyncTransportException(
        'Network error on $path: $e',
        isRetryable: true,
      );
    }
  }

  String _extractErr(String body) {
    try {
      final map = jsonDecode(body);
      if (map is Map && map['error'] != null) {
        return map['error'].toString();
      }
    } on Object catch (_) {}
    return body.isEmpty ? 'HTTP error' : body;
  }

  @override
  Future<int> checkHealthAndServerTime(String businessId) async {
    final res = await _getJson('/sync/health');
    return (res['serverTimeMs'] as num).toInt();
  }

  @override
  Future<DeviceEntity> registerDevice({
    required String businessId,
    required String deviceId,
    required String storeId,
    required String deviceName,
    required DevicePlatform platform,
    String? fingerprintHash,
  }) async {
    final res = await _postJson('/sync/register-device', <String, Object?>{
      'businessId': businessId,
      'deviceId': deviceId,
      'storeId': storeId,
      'deviceName': deviceName,
      'platform': platform.code,
      'fingerprintHash': fingerprintHash,
    });
    return DeviceEntity(
      id: res['id'] as String,
      businessId: res['businessId'] as String,
      storeId: res['storeId'] as String,
      deviceName: res['deviceName'] as String,
      platform: DevicePlatform.fromCode(
        res['platform'] as String? ?? 'windows',
      ),
      fingerprintHash: res['fingerprintHash'] as String? ?? deviceId,
      lastSeenAtMs: (res['lastSeenAtMs'] as num?)?.toInt(),
      isRevoked: res['isRevoked'] as bool? ?? false,
      createdAtMs: (res['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<
    ({
      OfflineStockAllocationEntity allocation,
      int serverTimeMs,
      int latestServerSeq,
    })
  >
  requestOfflineAllocation({
    required String businessId,
    required String storeId,
    required String deviceId,
    required String variantId,
    String? batchId,
    required int requestedQtyScaled,
    required String grantedByUserId,
    int? expiresAtMs,
  }) async {
    final res = await _postJson('/sync/allocate', <String, Object?>{
      'businessId': businessId,
      'storeId': storeId,
      'deviceId': deviceId,
      'variantId': variantId,
      'batchId': batchId,
      'requestedQtyScaled': requestedQtyScaled,
      'grantedByUserId': grantedByUserId,
      'expiresAtMs': expiresAtMs,
    });
    final m = (res['allocation'] as Map).cast<String, dynamic>();
    return (
      allocation: OfflineStockAllocationEntity(
        id: m['id'] as String,
        businessId: m['businessId'] as String,
        storeId: m['storeId'] as String,
        deviceId: m['deviceId'] as String,
        variantId: m['variantId'] as String,
        batchId: m['batchId'] as String?,
        allocationEpochId: m['allocationEpochId'] as String,
        allocatedQtyScaled: (m['allocatedQtyScaled'] as num).toInt(),
        consumedQtyScaled: (m['consumedQtyScaled'] as num?)?.toInt() ?? 0,
        status: m['status'] as String? ?? 'active',
        grantedByUserId: m['grantedByUserId'] as String,
        expiresAtMs: (m['expiresAtMs'] as num?)?.toInt(),
        createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
        updatedAtMs: (m['updatedAtMs'] as num?)?.toInt() ?? 0,
      ),
      serverTimeMs: (res['serverTimeMs'] as num).toInt(),
      latestServerSeq: (res['latestServerSeq'] as num).toInt(),
    );
  }

  @override
  Future<SyncPushBatchResponse> pushBatch(SyncPushBatchRequest request) async {
    final res = await _postJson('/sync/push', request.toJson());
    return SyncPushBatchResponse.fromJson(res);
  }

  @override
  Future<SyncPullResponse> pullEvents({
    required String businessId,
    required String deviceId,
    required int afterServerSeq,
    String? storeId,
  }) async {
    final res = await _postJson('/sync/pull', <String, Object?>{
      'businessId': businessId,
      'deviceId': deviceId,
      'afterServerSeq': afterServerSeq,
      'storeId': storeId,
    });
    return SyncPullResponse.fromJson(res);
  }

  Future<ServerLoginResult> authenticateStaffOnServer({
    required String businessId,
    required String username,
    required String secret,
    bool isPin = false,
    required String deviceId,
  }) async {
    final res = await _postJson('/api/auth/login', <String, Object?>{
      'businessId': businessId,
      'username': username,
      'secret': secret,
      'isPin': isPin,
      'deviceId': deviceId,
    });
    return ServerLoginResult.fromJson(res);
  }

  Future<Map<String, dynamic>> postAuthorizedEndpoint({
    required String path,
    required String authToken,
    Map<String, Object?> body = const <String, Object?>{},
  }) {
    return _postJson(path, body, authToken: authToken);
  }
}

/// Programmable decorator around any [SyncTransportPort] for testing disconnections,
/// network timeouts, and mid-synchronization client crashes.
class FaultInjectingSyncTransport implements SyncTransportPort {
  FaultInjectingSyncTransport(this.inner);

  final SyncTransportPort inner;

  bool isConnected = true;
  bool simulateTimeout = false;

  /// One-shot exception thrown AFTER [inner.pushBatch] commits on server,
  /// BEFORE the response returns to the client (simulates app close mid-sync!).
  Object? throwAfterPushCommitOnce;

  void _checkNetwork() {
    if (!isConnected) {
      throw const SyncTransportException(
        'Device is offline / unreachable',
        isRetryable: true,
      );
    }
    if (simulateTimeout) {
      throw const SyncTransportException(
        'Network request timed out awaiting server response',
        isRetryable: true,
        isTimeout: true,
      );
    }
  }

  @override
  Future<int> checkHealthAndServerTime(String businessId) async {
    _checkNetwork();
    return inner.checkHealthAndServerTime(businessId);
  }

  @override
  Future<DeviceEntity> registerDevice({
    required String businessId,
    required String deviceId,
    required String storeId,
    required String deviceName,
    required DevicePlatform platform,
    String? fingerprintHash,
  }) async {
    _checkNetwork();
    return inner.registerDevice(
      businessId: businessId,
      deviceId: deviceId,
      storeId: storeId,
      deviceName: deviceName,
      platform: platform,
      fingerprintHash: fingerprintHash,
    );
  }

  @override
  Future<
    ({
      OfflineStockAllocationEntity allocation,
      int serverTimeMs,
      int latestServerSeq,
    })
  >
  requestOfflineAllocation({
    required String businessId,
    required String storeId,
    required String deviceId,
    required String variantId,
    String? batchId,
    required int requestedQtyScaled,
    required String grantedByUserId,
    int? expiresAtMs,
  }) async {
    _checkNetwork();
    return inner.requestOfflineAllocation(
      businessId: businessId,
      storeId: storeId,
      deviceId: deviceId,
      variantId: variantId,
      batchId: batchId,
      requestedQtyScaled: requestedQtyScaled,
      grantedByUserId: grantedByUserId,
      expiresAtMs: expiresAtMs,
    );
  }

  @override
  Future<SyncPushBatchResponse> pushBatch(SyncPushBatchRequest request) async {
    _checkNetwork();
    final resp = await inner.pushBatch(request);
    final crashErr = throwAfterPushCommitOnce;
    if (crashErr != null) {
      throwAfterPushCommitOnce = null;
      throw crashErr;
    }
    return resp;
  }

  @override
  Future<SyncPullResponse> pullEvents({
    required String businessId,
    required String deviceId,
    required int afterServerSeq,
    String? storeId,
  }) async {
    _checkNetwork();
    return inner.pullEvents(
      businessId: businessId,
      deviceId: deviceId,
      afterServerSeq: afterServerSeq,
      storeId: storeId,
    );
  }
}
