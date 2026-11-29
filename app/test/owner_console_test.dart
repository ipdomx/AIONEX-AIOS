import 'dart:convert';

import 'package:aionex/src/app.dart';
import 'package:aionex/src/core/api/api_client.dart';
import 'package:aionex/src/core/auth/session_store.dart';
import 'package:aionex/src/core/providers.dart';
import 'package:aionex/src/core/router/app_router.dart';
import 'package:aionex/src/core/security/device_security.dart';
import 'package:aionex/src/features/owner/cf_access.dart';
import 'package:aionex/src/features/owner/owner_session.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinenacl/x25519.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

String jwt(DateTime exp) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part({'exp': exp.millisecondsSinceEpoch ~/ 1000, 'aud': 'x'})}.sig';
}

/// What Cloudflare's transfer service does: seal the tokens to the app's public key.
({String body, String sender}) seal(String receiverPublicKey, Map<String, Object?> payload) {
  final service = PrivateKey.generate();
  final box = Box(myPrivateKey: service, theirPublicKey: PublicKey(base64Url.decode(receiverPublicKey)));
  final sealed = box.encrypt(Uint8List.fromList(utf8.encode(jsonEncode(payload))));
  return (body: base64.encode(sealed.asTypedList), sender: base64Url.encode(service.publicKey.asTypedList));
}

class FakeAccess extends CloudflareAccess {
  FakeAccess({this.signedIn = true}) : super(storage: const FlutterSecureStorage());
  bool signedIn;
  @override
  Future<AccessToken?> current() async => signedIn ? AccessToken('cf-jwt', DateTime.now().add(const Duration(hours: 8))) : null;
  @override
  Map<String, String> header() => signedIn ? {'cf-access-token': 'cf-jwt'} : const {};
  @override
  Future<AccessToken> signIn() async {
    signedIn = true;
    return AccessToken('cf-jwt', DateTime.now().add(const Duration(hours: 8)));
  }

  @override
  Future<void> forget() async => signedIn = false;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the login URL is cloudflared\'s CLI transfer URL for the owner console', () {
    final url = CloudflareAccess.loginUrl('a' * 64, 'PUB');
    expect(url.host, 'gabarot.vip-e.net');
    expect(url.path, '/cdn-cgi/access/cli');
    expect(url.queryParameters['token'], 'PUB');
    expect(url.queryParameters['aud'], 'a' * 64);
    expect(url.queryParameters['send_org_token'], 'true');
    expect(url.queryParameters['edge_token_transfer'], 'true');
    expect(Uri.parse(url.queryParameters['redirect_url']!).queryParameters['token'], 'PUB');
  });

  test('the sealed transfer answer opens only with the app\'s own key', () {
    final mine = PrivateKey.generate();
    final exp = DateTime.now().add(const Duration(hours: 24));
    final sealed = seal(base64Url.encode(mine.publicKey.asTypedList), {'app_token': jwt(exp), 'org_token': 'org'});
    final token = CloudflareAccess.open(mine, sealed.body, sealed.sender);
    expect(token.value, jwt(exp));
    expect(token.valid, isTrue);
    expect(() => CloudflareAccess.open(PrivateKey.generate(), sealed.body, sealed.sender), throwsA(anything));
  });

  test('sign-in reads the audience from the Access redirect, waits for the transfer and keeps the token', () async {
    final opened = <Uri>[];
    var polls = 0;
    final exp = DateTime.now().add(const Duration(hours: 24));
    final http = Dio(BaseOptions(followRedirects: false, validateStatus: (_) => true, responseType: ResponseType.plain));
    http.httpClientAdapter = FakeAdapter((request) async {
      if (request.uri.host == 'gabarot.vip-e.net') {
        return ResponseBody.fromString('', 302, headers: {
          'location': ['https://team.cloudflareaccess.com/cdn-cgi/access/login/gabarot.vip-e.net?kid=${'b' * 64}&meta=x'],
        });
      }
      final key = request.uri.pathSegments.last;
      if (++polls < 3) return ResponseBody.fromString('', 404);
      final sealed = seal(key, {'app_token': jwt(exp), 'org_token': 'org'});
      return ResponseBody.fromString(sealed.body, 200, headers: {'service-public-key': [sealed.sender]});
    });
    final access = CloudflareAccess(
      http: http,
      storage: const FlutterSecureStorage(),
      openBrowser: (url) async {
        opened.add(url);
        return true;
      },
      pollInterval: Duration.zero,
    );
    final token = await access.signIn();
    expect(opened.single.queryParameters['aud'], 'b' * 64);
    expect(polls, 3);
    expect(token.value, jwt(exp));
    expect(access.header(), {'cf-access-token': jwt(exp)});
    expect((await access.current())!.value, jwt(exp));
  });

  test('an expired Access token is dropped, not sent', () async {
    FlutterSecureStorage.setMockInitialValues({'aionex.owner.cf_access_token': jwt(DateTime.now().subtract(const Duration(minutes: 5)))});
    final access = CloudflareAccess(storage: const FlutterSecureStorage());
    expect(await access.current(), isNull);
    expect(access.header(), isEmpty);
  });

  group('owner console screens', () {
    Future<(ProviderContainer, List<RequestOptions>)> start(
      WidgetTester tester, {
      required FakeAccess access,
      String role = 'Super Owner',
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'aionex.locale': 'en'});
      final preferences = await SharedPreferences.getInstance();
      final userStore = MemorySessionStore();
      final ownerStore = MemorySessionStore();
      final seen = <RequestOptions>[];
      var status = 'open';
      final ownerAdapter = FakeAdapter((request) async {
        seen.add(request);
        final path = request.uri.path.replaceFirst('/api/v1', '');
        return switch ((request.method, path)) {
          ('POST', '/auth/login') => jsonBody(200, grantJson(role: role)),
          ('GET', '/auth/me') => jsonBody(200, userJson(role: role)),
          ('GET', '/owner/resources/incidents') => jsonBody(200, {
              'domain': 'incidents',
              'generatedAt': '2026-11-29T10:00:00Z',
              'items': [
                {'id': 'alert-1', 'title': 'API latency', 'status': status, 'severity': 'high'},
              ],
            }),
          ('POST', '/owner/resources/incidents/alert-1/actions') => () {
              status = 'resolved';
              return jsonBody(200, {'domain': 'incidents', 'generatedAt': '2026-11-29T10:01:00Z', 'items': <Object>[]});
            }(),
          _ => jsonBody(404, {'detail': 'not found'}),
        };
      });
      final container = ProviderContainer(
        retry: retryOnlyNetworkErrors,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          sessionStoreProvider.overrideWithValue(userStore),
          apiClientProvider.overrideWithValue(fakeClient(FakeAdapter((r) async => jsonBody(401, {'detail': 'no'})), userStore)),
          deviceIntegrityProvider.overrideWith((ref) async => DeviceIntegrity.unknown),
          cloudflareAccessProvider.overrideWithValue(access),
          ownerSessionStoreProvider.overrideWithValue(ownerStore),
          ownerApiClientProvider.overrideWithValue(ApiClient(
            config: testConfig,
            store: ownerStore,
            adapter: ownerAdapter,
            baseUrl: Uri.parse('https://gabarot.vip-e.net/api/v1'),
            channel: 'private',
            requestHeaders: access.header,
          )),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const AionexApp()));
      await tester.pumpAndSettle();
      return (container, seen);
    }

    testWidgets('a long press on the logo opens owner mode, which asks for Cloudflare Access first', (tester) async {
      await start(tester, access: FakeAccess(signedIn: false));
      await tester.longPress(find.byKey(const Key('login-brand')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('owner-access')), findsOneWidget);
      await tester.tap(find.byKey(const Key('owner-access')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('owner-sign-in')), findsOneWidget);
    });

    testWidgets('the owner signs in on the private channel with the Access token, then acts on a resource', (tester) async {
      final (container, seen) = await start(tester, access: FakeAccess());
      container.read(routerProvider).go('/owner');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('owner-email')), 'owner@vip-e.net');
      await tester.enterText(find.byKey(const Key('owner-password')), 'secret-password');
      await tester.tap(find.byKey(const Key('owner-sign-in')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('owner-home')), findsOneWidget);
      final login = seen.firstWhere((r) => r.uri.path.endsWith('/auth/login'));
      expect(login.uri.host, 'gabarot.vip-e.net');
      expect(login.headers['cf-access-token'], 'cf-jwt');
      expect(login.headers['X-AIOS-Auth-Channel'], 'private');

      await tester.scrollUntilVisible(find.byKey(const Key('owner-domain-incidents')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byKey(const Key('owner-domain-incidents')));
      await tester.pumpAndSettle();
      expect(find.text('API latency'), findsOneWidget);
      await tester.tap(find.text('API latency'));
      await tester.pumpAndSettle();
      expect(find.text('severity: high'), findsOneWidget);
      await tester.tap(find.byKey(const Key('owner-action-alert-1-resolve')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('owner-reason')), 'fixed upstream');
      await tester.tap(find.byKey(const Key('owner-confirm')));
      await tester.pumpAndSettle();
      final action = seen.lastWhere((r) => r.method == 'POST' && r.uri.path.endsWith('/actions'));
      final body = action.data is String ? jsonDecode(action.data as String) : action.data;
      expect(body, {'action': 'resolve', 'payload': {'reason': 'fixed upstream'}});
      expect(action.headers['Authorization'], 'Bearer access-1');
      expect(action.headers['cf-access-token'], 'cf-jwt');
      expect(find.text('Done.'), findsOneWidget);
    });

    testWidgets('an account that is not the Super Owner is refused in owner mode', (tester) async {
      final (container, _) = await start(tester, access: FakeAccess(), role: 'Free User');
      container.read(routerProvider).go('/owner');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('owner-email')), 'user@example.com');
      await tester.enterText(find.byKey(const Key('owner-password')), 'secret-password');
      await tester.tap(find.byKey(const Key('owner-sign-in')));
      await tester.pumpAndSettle();
      expect(find.text('This account is not the platform owner.'), findsOneWidget);
      expect(find.byKey(const Key('owner-home')), findsNothing);
    });
  });
}
