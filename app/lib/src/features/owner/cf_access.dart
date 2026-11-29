import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pinenacl/x25519.dart';
import 'package:url_launcher/url_launcher.dart';

/// The owner console host: nginx's private control-plane listener (8081), which
/// sets `X-AIOS-Auth-Channel: private`, behind Cloudflare Access.
final ownerConsoleHost = Uri.parse('https://gabarot.vip-e.net');

/// The Cloudflare Access login could not finish (closed, timed out, or refused).
class AccessLoginFailed implements Exception {
  const AccessLoginFailed(this.reason);
  final String reason;
  @override
  String toString() => 'AccessLoginFailed($reason)';
}

/// A Cloudflare Access application token (a JWT) and when it stops working.
@immutable
class AccessToken {
  const AccessToken(this.value, this.expiresAt);
  final String value;
  final DateTime expiresAt;

  /// A minute of margin so a call never leaves with a token about to expire.
  bool get valid => DateTime.now().isBefore(expiresAt.subtract(const Duration(minutes: 1)));

  static DateTime expiryOf(String jwt) {
    final parts = jwt.split('.');
    if (parts.length != 3) throw const FormatException('Not a JWT');
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map<String, Object?>;
    final exp = payload['exp'];
    if (exp is! num) throw const FormatException('No exp');
    return DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000);
  }
}

/// Signs the owner in to Cloudflare Access the way `cloudflared access login`
/// does, so the app passes the same first layer as the browser: no service token
/// lives inside the app.
///
/// 1. A fresh NaCl box key pair; its public key names the transfer.
/// 2. The Access login page opens in the browser (`/cdn-cgi/access/cli`).
/// 3. After the owner signs in, Cloudflare seals the app token to that public
///    key and the app collects it from `login.cloudflareaccess.org/transfer/…`.
/// 4. Every owner-console request carries it as `cf-access-token`.
class CloudflareAccess {
  CloudflareAccess({
    Dio? http,
    FlutterSecureStorage? storage,
    Future<bool> Function(Uri url)? openBrowser,
    Duration pollInterval = const Duration(seconds: 2),
    int pollAttempts = 150,
  })  : _http = http ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 70),
              followRedirects: false,
              validateStatus: (_) => true,
              responseType: ResponseType.plain,
            )),
        _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: true),
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            ),
        _openBrowser = openBrowser ?? ((url) => launchUrl(url, mode: LaunchMode.inAppBrowserView)),
        _pollInterval = pollInterval,
        _pollAttempts = pollAttempts;

  static const _key = 'aionex.owner.cf_access_token';
  static const transferStore = 'https://login.cloudflareaccess.org/transfer/';

  final Dio _http;
  final FlutterSecureStorage _storage;
  final Future<bool> Function(Uri url) _openBrowser;
  final Duration _pollInterval;
  final int _pollAttempts;
  AccessToken? _token;

  /// The current token, or null when Access needs a new sign-in.
  Future<AccessToken?> current() async {
    if (_token?.valid ?? false) return _token;
    try {
      final saved = await _storage.read(key: _key);
      if (saved == null) return null;
      final token = AccessToken(saved, AccessToken.expiryOf(saved));
      if (!token.valid) {
        await forget();
        return null;
      }
      return _token = token;
    } on Object {
      return null;
    }
  }

  /// Header for owner-console calls (empty when not signed in to Access).
  Map<String, String> header() => _token?.valid ?? false ? {'cf-access-token': _token!.value} : const {};

  Future<void> forget() async {
    _token = null;
    try {
      await _storage.delete(key: _key);
    } on Object {
      // Nothing to protect if the entry cannot be read either.
    }
  }

  /// The Access application's audience tag, read from the login redirect.
  Future<String> audience() async {
    final response = await _http.getUri<String>(ownerConsoleHost);
    final location = response.headers.value('location');
    final aud = location == null ? null : Uri.tryParse(location)?.queryParameters['kid'];
    if (aud == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(aud)) {
      throw const AccessLoginFailed('no-access-redirect');
    }
    return aud;
  }

  /// The login URL for a transfer named by [publicKey] (cloudflared's buildRequestURL).
  static Uri loginUrl(String aud, String publicKey) {
    final query = {'token': publicKey, 'aud': aud};
    final redirect = ownerConsoleHost.replace(queryParameters: query);
    return ownerConsoleHost.replace(path: '/cdn-cgi/access/cli', queryParameters: {
      ...query,
      'redirect_url': redirect.toString(),
      'send_org_token': 'true',
      'edge_token_transfer': 'true',
      'close_interstitial': 'true',
    });
  }

  /// Opens the Access login and waits for the sealed token.
  Future<AccessToken> signIn() async {
    final aud = await audience();
    final secret = PrivateKey.generate();
    final publicKey = base64Url.encode(secret.publicKey.asTypedList);
    if (!await _openBrowser(loginUrl(aud, publicKey))) throw const AccessLoginFailed('browser');
    for (var i = 0; i < _pollAttempts; i++) {
      final response = await _http.get<String>('$transferStore$publicKey');
      final status = response.statusCode ?? 0;
      if (status >= 500) throw AccessLoginFailed('transfer-$status');
      final body = response.data ?? '';
      final sender = response.headers.value('service-public-key');
      if (status == 200 && body.trim().isNotEmpty && sender != null) {
        final token = open(secret, body.trim(), sender);
        await _storage.write(key: _key, value: token.value);
        return _token = token;
      }
      await Future<void>.delayed(_pollInterval);
    }
    throw const AccessLoginFailed('timeout');
  }

  /// Decrypts the transfer service's answer: base64 of nonce(24) + box, from [senderKey].
  static AccessToken open(PrivateKey secret, String body, String senderKey) {
    final sealed = base64.decode(body);
    if (sealed.length <= 24) throw const AccessLoginFailed('short');
    final box = Box(myPrivateKey: secret, theirPublicKey: PublicKey(base64Url.decode(senderKey)));
    final plain = box.decrypt(EncryptedMessage.fromList(Uint8List.fromList(sealed)));
    final json = jsonDecode(utf8.decode(plain));
    final app = json is Map ? json['app_token'] : null;
    if (app is! String || app.isEmpty) throw const AccessLoginFailed('no-app-token');
    return AccessToken(app, AccessToken.expiryOf(app));
  }
}

final cloudflareAccessProvider = Provider<CloudflareAccess>((ref) => CloudflareAccess());
