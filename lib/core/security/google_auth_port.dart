import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'secure_vault_port.dart';

class GoogleAccountProfile {
  const GoogleAccountProfile({
    required this.subjectId,
    required this.email,
    this.displayName,
    this.idToken,
  });

  final String subjectId;
  final String email;
  final String? displayName;
  final String? idToken;
}

class GoogleAuthException implements Exception {
  const GoogleAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Cross-platform Google Sign-In port:
/// - Android & iOS use native Credential Manager / ASWebAuthenticationSession via google_sign_in v7.
/// - Windows Desktop uses OAuth 2.0 + PKCE with a localhost loopback redirect + url_launcher.
abstract interface class GoogleAuthPort {
  bool get isSupportedOnCurrentPlatform;
  Future<GoogleAccountProfile?> signIn({String? desktopClientIdOverride});
  Future<void> signOut();
}

class PlatformGoogleAuthAdapter implements GoogleAuthPort {
  PlatformGoogleAuthAdapter({
    required this._vault,
    http.Client? httpClient,
    String? mobileServerClientId,
    String? desktopClientId,
  }) : _httpClient = httpClient ?? http.Client(),
       _mobileServerClientId =
           mobileServerClientId ??
           const String.fromEnvironment('HISHAB_GOOGLE_SERVER_CLIENT_ID'),
       _desktopClientId =
           desktopClientId ??
           const String.fromEnvironment('HISHAB_GOOGLE_DESKTOP_CLIENT_ID');

  static const String _desktopClientIdVaultKey =
      'hishabflow.google_desktop_client_id.v1';
  static const String _cachedProfileVaultKey =
      'hishabflow.google_connected_profile.v1';

  final SecureVaultPort _vault;
  final http.Client _httpClient;
  final String _mobileServerClientId;
  final String _desktopClientId;
  bool _mobileInitialized = false;

  @override
  bool get isSupportedOnCurrentPlatform =>
      Platform.isAndroid || Platform.isIOS || Platform.isWindows;

  @override
  Future<GoogleAccountProfile?> signIn({
    String? desktopClientIdOverride,
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      return _signInMobile();
    }
    if (Platform.isWindows) {
      return _signInWindowsLoopback(
        desktopClientIdOverride: desktopClientIdOverride,
      );
    }
    throw const GoogleAuthException(
      'Google Sign-In is not configured for this platform.',
    );
  }

  @override
  Future<void> signOut() async {
    if (Platform.isAndroid || Platform.isIOS) {
      if (_mobileInitialized) {
        await GoogleSignIn.instance.signOut();
      }
    }
    await _vault.delete(_cachedProfileVaultKey);
  }

  Future<GoogleAccountProfile?> _signInMobile() async {
    final gsi = GoogleSignIn.instance;
    if (!_mobileInitialized) {
      await gsi.initialize(
        serverClientId: _mobileServerClientId.isEmpty
            ? null
            : _mobileServerClientId,
      );
      _mobileInitialized = true;
    }
    if (!gsi.supportsAuthenticate()) {
      throw const GoogleAuthException(
        'Native Google Sign-In is unavailable on this device.',
      );
    }
    try {
      final account = await gsi.authenticate(
        scopeHint: const <String>['email', 'profile'],
      );
      final profile = GoogleAccountProfile(
        subjectId: account.id,
        email: account.email,
        displayName: account.displayName,
        idToken: account.authentication.idToken,
      );
      await _persistProfile(profile);
      return profile;
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        return null;
      }
      throw GoogleAuthException(
        error.description ?? 'Google Sign-In failed (${error.code.name})',
      );
    }
  }

  Future<GoogleAccountProfile?> _signInWindowsLoopback({
    String? desktopClientIdOverride,
  }) async {
    var clientId = (desktopClientIdOverride ?? '').trim();
    if (clientId.isEmpty) {
      clientId = (_desktopClientId).trim();
    }
    if (clientId.isEmpty) {
      clientId = (await _vault.read(_desktopClientIdVaultKey) ?? '').trim();
    }
    if (clientId.isEmpty) {
      throw const GoogleAuthException(
        'Desktop Google OAuth Client ID is not configured yet. '
        'Enter your Google Cloud Desktop OAuth Client ID or continue in Local-Only mode.',
      );
    }
    if (desktopClientIdOverride != null &&
        desktopClientIdOverride.trim().isNotEmpty) {
      await _vault.write(_desktopClientIdVaultKey, clientId);
    }

    final verifierBytes = List<int>.generate(
      32,
      (_) => Random.secure().nextInt(256),
    );
    final codeVerifier = base64UrlEncode(verifierBytes).replaceAll('=', '');
    final challengeDigest = await Sha256().hash(utf8.encode(codeVerifier));
    final codeChallenge = base64UrlEncode(challengeDigest.bytes)
        .replaceAll('=', '');
    final stateToken = base64UrlEncode(
      List<int>.generate(16, (_) => Random.secure().nextInt(256)),
    ).replaceAll('=', '');

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirectUri = 'http://127.0.0.1:${server.port}/oauth2redirect';
      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': 'openid email profile',
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
        'state': stateToken,
      });

      final launched = await launchUrl(
        authUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw const GoogleAuthException(
          'Unable to launch system browser for Google Sign-In.',
        );
      }

      final request = await server.first.timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw const GoogleAuthException(
          'Google Sign-In timed out waiting for browser redirect.',
        ),
      );

      final params = request.uri.queryParameters;
      final error = params['error'];
      final code = params['code'];
      final returnedState = params['state'];

      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(
          error == null && code != null
              ? '<html><body><h3>HishabFlow Google Sign-In Complete</h3><p>You may close this browser tab and return to HishabFlow.</p></body></html>'
              : '<html><body><h3>Google Sign-In Cancelled or Failed</h3><p>Please return to HishabFlow.</p></body></html>',
        );
      await request.response.close();

      if (error != null) {
        if (error == 'access_denied') {
          return null;
        }
        throw GoogleAuthException('Google OAuth returned error: $error');
      }
      if (code == null || returnedState != stateToken) {
        throw const GoogleAuthException('Invalid OAuth callback state.');
      }

      final tokenResponse = await _httpClient.post(
        Uri.https('oauth2.googleapis.com', '/token'),
        body: <String, String>{
          'client_id': clientId,
          'code': code,
          'code_verifier': codeVerifier,
          'grant_type': 'authorization_code',
          'redirect_uri': redirectUri,
        },
      );

      if (tokenResponse.statusCode != 200) {
        throw GoogleAuthException(
          'OAuth token exchange failed (${tokenResponse.statusCode})',
        );
      }

      final tokenJson = jsonDecode(tokenResponse.body) as Map<String, dynamic>;
      final accessToken = tokenJson['access_token'] as String?;
      final idToken = tokenJson['id_token'] as String?;
      if (accessToken == null) {
        throw const GoogleAuthException('Missing access_token in response.');
      }

      final userInfoResp = await _httpClient.get(
        Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
        headers: <String, String>{'Authorization': 'Bearer $accessToken'},
      );
      if (userInfoResp.statusCode != 200) {
        throw GoogleAuthException(
          'Failed to fetch Google profile (${userInfoResp.statusCode})',
        );
      }
      final userJson = jsonDecode(userInfoResp.body) as Map<String, dynamic>;
      final sub = userJson['sub'] as String?;
      final email = userJson['email'] as String?;
      if (sub == null || email == null) {
        throw const GoogleAuthException(
          'Google user profile is missing subject or email.',
        );
      }

      final profile = GoogleAccountProfile(
        subjectId: sub,
        email: email,
        displayName: userJson['name'] as String?,
        idToken: idToken,
      );
      await _persistProfile(profile);
      return profile;
    } finally {
      await server.close(force: true);
    }
  }

  Future<void> _persistProfile(GoogleAccountProfile profile) async {
    await _vault.write(
      _cachedProfileVaultKey,
      jsonEncode(<String, Object?>{
        'sub': profile.subjectId,
        'email': profile.email,
        'name': profile.displayName,
      }),
    );
  }
}

/// Deterministic mock adapter used in automated unit and widget tests.
class FakeGoogleAuthAdapter implements GoogleAuthPort {
  FakeGoogleAuthAdapter({this.profileToReturn, this.errorToThrow});

  GoogleAccountProfile? profileToReturn;
  Object? errorToThrow;
  bool signedOut = false;

  @override
  bool get isSupportedOnCurrentPlatform => true;

  @override
  Future<GoogleAccountProfile?> signIn({
    String? desktopClientIdOverride,
  }) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return profileToReturn;
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
  }
}
