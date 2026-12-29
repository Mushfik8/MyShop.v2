import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Salted PBKDF2-HMAC-SHA256 credential hashing for offline local staff auth
/// and fast POS cashier PIN switching with constant-time comparison.
class PasswordHasher {
  PasswordHasher({this.defaultIterations = 120000});

  final int defaultIterations;

  Future<String> hashSecret(String secret, {int? iterations}) async {
    final rounds = iterations ?? defaultIterations;
    final rng = Random.secure();
    final salt = List<int>.generate(16, (_) => rng.nextInt(256));
    final derived = await _derive(secret, salt, rounds);
    return 'pbkdf2_sha256\$$rounds\$${base64UrlEncode(salt)}\$${base64UrlEncode(derived)}';
  }

  Future<bool> verifySecret(String secret, String encodedHash) async {
    final parts = encodedHash.split(r'$');
    if (parts.length != 4 || parts[0] != 'pbkdf2_sha256') {
      return false;
    }
    final rounds = int.tryParse(parts[1]);
    if (rounds == null || rounds < 1000) {
      return false;
    }
    final List<int> salt;
    final List<int> expected;
    try {
      salt = base64Url.decode(parts[2]);
      expected = base64Url.decode(parts[3]);
    } on FormatException {
      return false;
    }
    final actual = await _derive(secret, salt, rounds);
    return _constantTimeEquals(actual, expected);
  }

  Future<List<int>> _derive(String secret, List<int> salt, int rounds) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: rounds,
      bits: 256,
    );
    final key = await pbkdf2.deriveKeyFromPassword(
      password: secret,
      nonce: salt,
    );
    return key.extractBytes();
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Lockout policy protecting 4-6 digit POS PINs from brute-force guessing.
abstract final class PinLockoutPolicy {
  static const int maxAttemptsBeforeLock = 5;

  static Duration lockoutDurationForFailures(int failedAttempts) {
    if (failedAttempts < maxAttemptsBeforeLock) {
      return Duration.zero;
    }
    final step = failedAttempts - maxAttemptsBeforeLock;
    if (step == 0) {
      return const Duration(seconds: 30);
    }
    if (step == 1) {
      return const Duration(minutes: 2);
    }
    return const Duration(minutes: 10);
  }

  static bool isLocked(int? lockedUntilMs, int nowUtcMs) {
    return lockedUntilMs != null && nowUtcMs < lockedUntilMs;
  }
}
