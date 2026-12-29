import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:hishabflow/core/domain/licensing_models.dart';
import 'package:hishabflow/core/security/license_verifier.dart';

/// Commercial offline Ed25519 vendor keypair & `.hbflic` license provisioning CLI.
///
/// Usage:
///   `dart run tool/provision_license.dart keygen`
///   `dart run tool/provision_license.dart sign --priv=<base64url-private-seed> --business-id=<id-or-*> --customer="Store Owner Name" --tier=multi_store --max-stores=5 --max-devices=10 --days=365`
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    _printUsage();
    exitCode = 64;
    return;
  }

  final cmd = args.first;
  final ed = Ed25519();

  if (cmd == 'keygen') {
    final kp = await ed.newKeyPair();
    final privBytes = await kp.extractPrivateKeyBytes();
    final pub = await kp.extractPublicKey();
    final privB64 = base64UrlEncode(privBytes);
    final pubB64 = base64UrlEncode(pub.bytes);
    stdout.writeln('=== HishabFlow Vendor Ed25519 Keypair ===');
    stdout.writeln(
      'PUBLIC_KEY_B64  (pass via --dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=$pubB64):',
    );
    stdout.writeln(pubB64);
    stdout.writeln('');
    stdout.writeln(
      'PRIVATE_SEED_B64 (KEEP STRICTLY OFFLINE IN HARDWARE VAULT — NEVER COMMIT):',
    );
    stdout.writeln(privB64);
    return;
  }

  if (cmd == 'sign') {
    final kv = <String, String>{};
    for (final a in args.skip(1)) {
      if (a.startsWith('--') && a.contains('=')) {
        final idx = a.indexOf('=');
        kv[a.substring(2, idx)] = a.substring(idx + 1);
      }
    }
    final privB64 = kv['priv'] ?? '';
    final bizId = kv['business-id'] ?? '';
    final customer = kv['customer'] ?? '';
    if (privB64.isEmpty || bizId.isEmpty || customer.isEmpty) {
      _printUsage();
      exitCode = 64;
      return;
    }

    final seedBytes = base64Url.decode(base64Url.normalize(privB64));
    final keyPair = await ed.newKeyPairFromSeed(seedBytes);
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final days = int.tryParse(kv['days'] ?? '365');
    final tier = LicenseTier.fromCode(kv['tier'] ?? 'multi_store');
    final maxStores = int.tryParse(kv['max-stores'] ?? '5') ?? 5;
    final maxDevices = int.tryParse(kv['max-devices'] ?? '10') ?? 10;
    final graceDays = int.tryParse(kv['grace-days'] ?? '14') ?? 14;
    final licenseId = kv['license-id'] ?? 'LIC-$nowMs';

    final claims = LicenseClaims(
      licenseId: licenseId,
      customerName: customer,
      businessId: bizId,
      tier: tier,
      maxStores: maxStores,
      maxDevices: maxDevices,
      issuedAtMs: nowMs,
      expiresAtMs: days == null || days <= 0 ? null : nowMs + (days * 86400000),
      graceDays: graceDays,
    );

    final envelope = await HishabLicenseVerifier.signClaims(
      claims: claims,
      privateKeyPair: keyPair,
    );
    stdout.writeln(envelope.encodeTokenString());
    return;
  }

  _printUsage();
  exitCode = 64;
}

void _printUsage() {
  stderr.writeln(
    'Usage:\n'
    '  dart run tool/provision_license.dart keygen\n'
    '  dart run tool/provision_license.dart sign --priv=<b64> --business-id=<id|*> --customer=<name> [--tier=single_device|multi_store|enterprise] [--max-stores=5] [--max-devices=10] [--days=365]',
  );
}
