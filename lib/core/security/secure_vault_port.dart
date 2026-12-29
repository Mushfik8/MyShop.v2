import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstraction over OS-backed credential vaults (Windows Credential Manager,
/// Android Keystore, iOS Keychain) with an in-memory implementation for tests.
abstract interface class SecureVaultPort {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureVaultAdapter implements SecureVaultPort {
  FlutterSecureVaultAdapter([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
            aOptions: AndroidOptions(),
          );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemorySecureVault implements SecureVaultPort {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }
}

/// Manages the local SQLite3MC encryption key and anti-clock-tampering watermark
/// strictly inside the OS secure vault.
class LocalSecurityVaultService {
  LocalSecurityVaultService(this._vault);

  static const String _dbKeySlot = 'hishabflow.local_db_key.v1';
  static const String _deviceInstallIdSlot = 'hishabflow.device_install_id.v1';
  static const String _highestUtcSlot = 'hishabflow.highest_seen_utc_ms.v1';

  final SecureVaultPort _vault;

  Future<String> getOrCreateDatabaseKeyHex() async {
    final existing = await _vault.read(_dbKeySlot);
    if (existing != null && existing.length == 64) {
      return existing;
    }
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await _vault.write(_dbKeySlot, hex);
    return hex;
  }

  Future<String> getOrCreateDeviceInstallId(
    String Function() uuidFactory,
  ) async {
    final existing = await _vault.read(_deviceInstallIdSlot);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final created = uuidFactory();
    await _vault.write(_deviceInstallIdSlot, created);
    return created;
  }

  Future<int> readHighestSeenUtcMs() async {
    final raw = await _vault.read(_highestUtcSlot);
    return int.tryParse(raw ?? '') ?? 0;
  }

  /// Records monotonic clock watermark; returns true if the system clock jumped
  /// backward by more than 24 hours relative to the highest observed timestamp.
  Future<bool> checkAndRecordClockMs(int nowUtcMs) async {
    final highest = await readHighestSeenUtcMs();
    const rollbackToleranceMs = 24 * 60 * 60 * 1000;
    if (highest > 0 && nowUtcMs + rollbackToleranceMs < highest) {
      return true;
    }
    if (nowUtcMs > highest) {
      await _vault.write(_highestUtcSlot, nowUtcMs.toString());
    }
    return false;
  }
}
