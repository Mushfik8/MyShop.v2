import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';

import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/security/secure_vault_port.dart';
import '../database/app_database.dart';
import 'ledger_audit_outbox_writer.dart';
import 'tenancy_auth_repository.dart';

class BackupManifestSummary {
  const BackupManifestSummary({
    required this.formatVersion,
    required this.schemaVersion,
    required this.businessId,
    required this.businessName,
    required this.exportedAtMs,
    required this.exportedByUserId,
    required this.sha256Digest,
    required this.rowCounts,
  });

  final String formatVersion;
  final int schemaVersion;
  final String businessId;
  final String businessName;
  final int exportedAtMs;
  final String exportedByUserId;
  final String sha256Digest;
  final Map<String, int> rowCounts;

  int get totalRows => rowCounts.values.fold<int>(0, (sum, n) => sum + n);
}

class VerifiedBackupPayload {
  const VerifiedBackupPayload({required this.manifest, required this.tables});

  final BackupManifestSummary manifest;
  final Map<String, List<Map<String, Object?>>> tables;
}

class RestoreOutcome {
  const RestoreOutcome({
    required this.manifest,
    required this.restoredTableCount,
    required this.restoredRowCount,
  });

  final BackupManifestSummary manifest;
  final int restoredTableCount;
  final int restoredRowCount;
}

/// Encrypted, integrity-verified local Backup & Restore engine scoped per
/// business. Operates offline regardless of license expiry so owners retain
/// permanent access to export and restore their business records.
class BackupRestoreRepository {
  BackupRestoreRepository({
    required AppDatabase db,
    required this._vaultService,
    LedgerAuditOutboxWriter? ledgerWriter,
    int Function()? clockUtcMs,
  }) : _db = db,
       _ledgerWriter = ledgerWriter ?? LedgerAuditOutboxWriter(db: db),
       _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  static const String formatMagic = 'HBFBAK1';

  /// Topological parent-to-child order matching SQLite foreign keys across all
  /// business-scoped tables so restore works cleanly with PRAGMA foreign_keys = ON.
  static const List<String> _topologicalBusinessTables = <String>[
    'businesses',
    'stores',
    'devices',
    'business_settings',
    'license_entitlements',
    'roles',
    'role_permissions',
    'staff_users',
    'staff_store_assignments',
    'product_categories',
    'product_brands',
    'measure_units',
    'product_suppliers',
    'products',
    'product_variants',
    'product_barcodes',
    'product_unit_conversions',
    'product_store_assignments',
    'product_batches',
    'inventory_balances',
    'stock_movements',
    'offline_stock_allocations',
    'customers',
    'cash_shifts',
    'cash_drawer_movements',
    'sales',
    'sale_items',
    'sale_payments',
    'sale_returns',
    'sale_return_items',
    'held_carts',
    'customer_ledger_entries',
    'expense_categories',
    'expenses',
    'purchases',
    'purchase_items',
    'purchase_payments',
    'purchase_returns',
    'purchase_return_items',
    'supplier_ledger_entries',
    'stock_audits',
    'stock_audit_items',
    'audit_logs',
    'sync_outbox',
    'sync_checkpoints',
    'sync_conflicts',
  ];

  final AppDatabase _db;
  final LocalSecurityVaultService _vaultService;
  final LedgerAuditOutboxWriter _ledgerWriter;
  final int Function() _clockUtcMs;

  final AesGcm _aesGcm = AesGcm.with256bits();
  final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 10000,
    bits: 256,
  );
  final Sha256 _sha256 = Sha256();

  Future<String> _sha256Hex(String input) async {
    final hash = await _sha256.hash(utf8.encode(input));
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<String> exportEncryptedBackupJson({
    required AuthenticatedStaffSession session,
    String? passphrase,
  }) async {
    session.requirePermission(HishabPermission.backupCreateRestore);
    final nowMs = _clockUtcMs();
    final bizId = session.business.id;

    final tablesDump = <String, List<Map<String, Object?>>>{};
    final rowCounts = <String, int>{};

    // Flush pending WAL frames BEFORE opening the export transaction (SQLite
    // disallows wal_checkpoint inside an active write transaction with code 6).
    await _db.customStatement('PRAGMA wal_checkpoint(PASSIVE);');

    await _db.transaction(() async {
      for (final table in _topologicalBusinessTables) {
        final whereCol = table == 'businesses' ? 'id' : 'business_id';
        final rows = await _db
            .customSelect(
              'SELECT * FROM "$table" WHERE $whereCol = ?',
              variables: <Variable<Object>>[Variable.withString(bizId)],
            )
            .get();
        final list = rows
            .map((r) => Map<String, Object?>.from(r.data))
            .toList();
        tablesDump[table] = list;
        rowCounts[table] = list.length;
      }

      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: bizId,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'BACKUP_CREATED',
        entityType: 'backup',
        entityId: '$bizId:$nowMs',
        afterMap: <String, Object?>{
          'schema_version': _db.schemaVersion,
          'table_count': tablesDump.length,
          'total_rows': rowCounts.values.fold<int>(0, (s, n) => s + n),
          'passphrase_protected':
              passphrase != null && passphrase.trim().isNotEmpty,
        },
        outboxOpType: null,
        nowMs: nowMs,
      );
    });

    final bodyMap = <String, Object?>{
      'formatVersion': formatMagic,
      'schemaVersion': _db.schemaVersion,
      'businessId': bizId,
      'businessName': session.business.name,
      'exportedAtMs': nowMs,
      'exportedByUserId': session.staffUser.id,
      'rowCounts': rowCounts,
      'tables': tablesDump,
    };
    final bodyJson = jsonEncode(bodyMap);
    final digest = await _sha256Hex(bodyJson);

    final outerPlain = jsonEncode(<String, Object?>{
      'sha256Digest': digest,
      'payloadJson': bodyJson,
    });

    final rng = Random.secure();
    final salt = List<int>.generate(16, (_) => rng.nextInt(256));
    final key = await _deriveBackupKey(salt: salt, passphrase: passphrase);
    final nonce = List<int>.generate(12, (_) => rng.nextInt(256));
    final secretBox = await _aesGcm.encrypt(
      utf8.encode(outerPlain),
      secretKey: key,
      nonce: nonce,
    );

    return jsonEncode(<String, Object?>{
      'magic': formatMagic,
      'keyMode': (passphrase != null && passphrase.trim().isNotEmpty)
          ? 'passphrase_pbkdf2'
          : 'device_vault',
      'saltB64': base64Encode(salt),
      'nonceB64': base64Encode(secretBox.nonce),
      'cipherB64': base64Encode(secretBox.cipherText),
      'macB64': base64Encode(secretBox.mac.bytes),
    });
  }

  Future<File> exportEncryptedBackupToFile({
    required AuthenticatedStaffSession session,
    required File destinationFile,
    String? passphrase,
  }) async {
    final encoded = await exportEncryptedBackupJson(
      session: session,
      passphrase: passphrase,
    );
    if (!destinationFile.parent.existsSync()) {
      destinationFile.parent.createSync(recursive: true);
    }
    await destinationFile.writeAsString(encoded, flush: true);
    return destinationFile;
  }

  Future<VerifiedBackupPayload> verifyBackupJson({
    required String rawEnvelope,
    String? passphrase,
  }) async {
    final Map<String, dynamic> env;
    try {
      final decoded = jsonDecode(rawEnvelope);
      if (decoded is! Map<String, dynamic>) {
        throw const ValidationDomainException('Invalid backup envelope format');
      }
      env = decoded;
    } on ValidationDomainException {
      rethrow;
    } on Object {
      throw const ValidationDomainException('Backup file is not valid JSON');
    }

    if (env['magic'] != formatMagic) {
      throw const ValidationDomainException(
        'Unsupported backup format: missing HBFBAK1 header',
      );
    }

    final keyMode = env['keyMode'] as String? ?? 'device_vault';
    if (keyMode == 'passphrase_pbkdf2' &&
        (passphrase == null || passphrase.trim().isEmpty)) {
      throw const ValidationDomainException(
        'Backup passphrase is required to decrypt this archive',
      );
    }

    final List<int> decryptedBytes;
    try {
      final salt = base64Decode(env['saltB64'] as String);
      final nonce = base64Decode(env['nonceB64'] as String);
      final cipher = base64Decode(env['cipherB64'] as String);
      final mac = Mac(base64Decode(env['macB64'] as String));
      final key = await _deriveBackupKey(
        salt: salt,
        passphrase: keyMode == 'passphrase_pbkdf2' ? passphrase : null,
      );
      decryptedBytes = await _aesGcm.decrypt(
        SecretBox(cipher, nonce: nonce, mac: mac),
        secretKey: key,
      );
    } on SecretBoxAuthenticationError {
      throw const ValidationDomainException(
        'Backup decryption failed: wrong passphrase/key or tampered archive',
      );
    } on Object catch (e) {
      throw ValidationDomainException('Backup payload corrupted: $e');
    }

    final Map<String, dynamic> outer;
    try {
      outer = jsonDecode(utf8.decode(decryptedBytes)) as Map<String, dynamic>;
    } on Object {
      throw const ValidationDomainException(
        'Decrypted backup payload is malformed',
      );
    }

    final digest = outer['sha256Digest'] as String?;
    final bodyJson = outer['payloadJson'] as String?;
    if (digest == null || bodyJson == null) {
      throw const ValidationDomainException('Backup checksum metadata missing');
    }
    final recomputed = await _sha256Hex(bodyJson);
    if (recomputed != digest) {
      throw const ValidationDomainException(
        'Backup checksum mismatch: archive integrity check failed',
      );
    }

    final body = jsonDecode(bodyJson) as Map<String, dynamic>;
    if (body['formatVersion'] != formatMagic) {
      throw const ValidationDomainException('Invalid inner backup version');
    }
    final schemaVersion = (body['schemaVersion'] as num?)?.toInt() ?? 0;
    if (schemaVersion <= 0 || schemaVersion > _db.schemaVersion) {
      throw ValidationDomainException(
        'Incompatible backup schema v$schemaVersion (app supports <= v${_db.schemaVersion})',
      );
    }

    final rawCounts = (body['rowCounts'] as Map).cast<String, dynamic>();
    final rowCounts = <String, int>{
      for (final e in rawCounts.entries) e.key: (e.value as num).toInt(),
    };
    final rawTables = (body['tables'] as Map).cast<String, dynamic>();
    final allowedTables = _topologicalBusinessTables.toSet();
    final parsedTables = <String, List<Map<String, Object?>>>{};
    for (final e in rawTables.entries) {
      if (!allowedTables.contains(e.key)) {
        throw ValidationDomainException(
          'Unexpected table "${e.key}" in backup payload',
        );
      }
      final list = (e.value as List)
          .map((r) => (r as Map).cast<String, Object?>())
          .toList();
      if (rowCounts[e.key] != list.length) {
        throw ValidationDomainException(
          'Backup row-count mismatch on table "${e.key}"',
        );
      }
      parsedTables[e.key] = list;
    }

    final bizRows = parsedTables['businesses'] ?? const [];
    if (bizRows.length != 1) {
      throw const ValidationDomainException(
        'Backup archive must contain exactly one business root record',
      );
    }

    return VerifiedBackupPayload(
      manifest: BackupManifestSummary(
        formatVersion: formatMagic,
        schemaVersion: schemaVersion,
        businessId: body['businessId'] as String,
        businessName: body['businessName'] as String? ?? 'Unknown',
        exportedAtMs: (body['exportedAtMs'] as num).toInt(),
        exportedByUserId: body['exportedByUserId'] as String? ?? '',
        sha256Digest: digest,
        rowCounts: rowCounts,
      ),
      tables: parsedTables,
    );
  }

  Future<RestoreOutcome> restoreBackupFromJson({
    required AuthenticatedStaffSession session,
    required String rawEnvelope,
    String? passphrase,
    bool allowDifferentBusiness = false,
  }) async {
    session.requirePermission(HishabPermission.backupCreateRestore);
    final verified = await verifyBackupJson(
      rawEnvelope: rawEnvelope,
      passphrase: passphrase,
    );
    final targetBizId = verified.manifest.businessId;
    if (!allowDifferentBusiness && targetBizId != session.business.id) {
      throw ValidationDomainException(
        'Backup belongs to business "${verified.manifest.businessName}" ($targetBizId), '
        'not active business ${session.business.id}',
      );
    }

    final nowMs = _clockUtcMs();
    var restoredTables = 0;
    var restoredRows = 0;

    await _db.transaction(() async {
      // Verify FK constraints on every row inside the single atomic TX!
      for (final table in _topologicalBusinessTables.reversed) {
        final whereCol = table == 'businesses' ? 'id' : 'business_id';
        await _db.customStatement(
          'DELETE FROM "$table" WHERE $whereCol = ?',
          <Object>[targetBizId],
        );
      }

      for (final table in _topologicalBusinessTables) {
        final rows = verified.tables[table];
        if (rows == null || rows.isEmpty) continue;
        restoredTables++;
        for (final row in rows) {
          final cols = row.keys.toList();
          for (final c in cols) {
            if (!RegExp(r'^[a-z0-9_]+$').hasMatch(c)) {
              throw ValidationDomainException(
                'Invalid column identifier "$c" in backup',
              );
            }
          }
          final quotedCols = cols.map((c) => '"$c"').join(', ');
          final placeholders = List.filled(cols.length, '?').join(', ');
          final vars = cols.map((c) => _toVariable(row[c])).toList();
          await _db.customInsert(
            'INSERT INTO "$table" ($quotedCols) VALUES ($placeholders)',
            variables: vars,
          );
          restoredRows++;
        }
      }

      await _ledgerWriter.appendAuditAndOutboxTx(
        businessId: targetBizId,
        storeId: session.activeStore.id,
        deviceId: session.device.id,
        actorUserId: session.staffUser.id,
        actionCode: 'BACKUP_RESTORED',
        entityType: 'backup',
        entityId: '$targetBizId:${verified.manifest.exportedAtMs}',
        afterMap: <String, Object?>{
          'source_digest': verified.manifest.sha256Digest,
          'restored_tables': restoredTables,
          'restored_rows': restoredRows,
        },
        outboxOpType: null,
        nowMs: nowMs,
      );
    });

    return RestoreOutcome(
      manifest: verified.manifest,
      restoredTableCount: restoredTables,
      restoredRowCount: restoredRows,
    );
  }

  Future<RestoreOutcome> restoreBackupFromFile({
    required AuthenticatedStaffSession session,
    required File backupFile,
    String? passphrase,
    bool allowDifferentBusiness = false,
  }) async {
    if (!backupFile.existsSync()) {
      throw const ValidationDomainException('Backup file does not exist');
    }
    final raw = await backupFile.readAsString();
    return restoreBackupFromJson(
      session: session,
      rawEnvelope: raw,
      passphrase: passphrase,
      allowDifferentBusiness: allowDifferentBusiness,
    );
  }

  Future<SecretKey> _deriveBackupKey({
    required List<int> salt,
    String? passphrase,
  }) async {
    if (passphrase != null && passphrase.trim().isNotEmpty) {
      return _pbkdf2.deriveKeyFromPassword(
        password: passphrase.trim(),
        nonce: salt,
      );
    }
    final vaultHex = await _vaultService.getOrCreateDatabaseKeyHex();
    return _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(vaultHex)),
      nonce: salt,
    );
  }

  Variable<Object> _toVariable(Object? value) {
    if (value == null) return const Variable<Object>(null);
    if (value is int) return Variable<int>(value);
    if (value is num) return Variable<double>(value.toDouble());
    if (value is bool) return Variable<bool>(value);
    return Variable<String>(value.toString());
  }
}
