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
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

class _Access extends CloudflareAccess {
  _Access() : super(storage: const FlutterSecureStorage());
  @override
  Future<AccessToken?> current() async => AccessToken('cf-jwt', DateTime.now().add(const Duration(hours: 8)));
  @override
  Map<String, String> header() => {'cf-access-token': 'cf-jwt'};
}


void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<List<RequestOptions>> start(WidgetTester tester, String location) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'aionex.locale': 'en'});
    final preferences = await SharedPreferences.getInstance();
    final userStore = MemorySessionStore();
    final ownerStore = MemorySessionStore(accessToken: 'access-1', refreshToken: 'refresh-1');
    final seen = <RequestOptions>[];
    final access = _Access();
    await access.current();
    var status = 'open';
    var ruleEnabled = true;
    final adapter = FakeAdapter((request) async {
      seen.add(request);
      final path = request.uri.path.replaceFirst('/api/v1', '');
      return switch ((request.method, path)) {
        ('GET', '/owner/support/requests') => jsonBody(200, [
            {'id': 'sr-1', 'subject': 'Cannot export', 'status': status, 'priority': 'high', 'category': 'billing', 'last_message_at': '2026-11-28T09:00:00Z'},
          ]),
        ('GET', '/owner/support/requests/sr-1') => jsonBody(200, {
            'id': 'sr-1',
            'subject': 'Cannot export',
            'status': status,
            'priority': 'high',
            'category': 'billing',
            'created_at': '2026-11-28T09:00:00Z',
            'messages': [
              {'id': 'm1', 'visibility': 'requester', 'message': 'The export button fails', 'created_at': '2026-11-28T09:00:00Z'},
            ],
          }),
        ('POST', '/owner/support/requests/sr-1/messages') => jsonBody(201, {'id': 'm2'}),
        ('PATCH', '/owner/support/requests/sr-1') => () {
            status = 'resolved';
            return jsonBody(200, {'id': 'sr-1', 'status': status});
          }(),
        ('DELETE', '/owner/support/requests/sr-1') => jsonBody(200, {'request_id': 'sr-1', 'deleted_messages': 1}),
        ('GET', '/owner/communications/overview') => jsonBody(200, {
            'by_status': {'delivered': 4, 'dead_letter': 1},
            'by_channel': {'email': 5},
            'readiness': [
              {'id': 'telegram', 'name': 'Telegram', 'ready': true, 'reason': 'Bot token present'},
            ],
          }),
        ('GET', '/owner/communications/deliveries') => jsonBody(200, [
            {'id': 'd-1', 'channel': 'email', 'status': 'dead_letter', 'attempt_count': 5, 'max_attempts': 5, 'error_code': 'smtp', 'updated_at': '2026-11-28T09:00:00Z'},
          ]),
        ('POST', '/owner/communications/deliveries/d-1/retry') => jsonBody(200, {'id': 'd-1', 'status': 'queued'}),
        ('GET', '/owner/communications/telegram/security') => jsonBody(200, {'session_active': false}),
        ('POST', '/owner/communications/telegram/auth-challenge') => jsonBody(200, {'code': '482913', 'expires_in_seconds': 300}),
        ('GET', '/owner/notification-rules') => jsonBody(200, [
            {'id': 'rule-1', 'name': 'Payment failed', 'event': 'billing.failed', 'audience': 'owner', 'channels': ['email', 'telegram'], 'enabled': ruleEnabled, 'severity': 'critical'},
          ]),
        ('PATCH', '/owner/notification-rules/rule-1') => () {
            ruleEnabled = false;
            return jsonBody(200, {'id': 'rule-1', 'enabled': false});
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
          adapter: adapter,
          baseUrl: Uri.parse('https://gabarot.vip-e.net/api/v1'),
          channel: 'private',
          requestHeaders: access.header,
        )),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const AionexApp()));
    await tester.pumpAndSettle();
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
    return seen;
  }

  Object? body(RequestOptions r) => r.data is String ? jsonDecode(r.data as String) : r.data;

  testWidgets('the owner answers a support request with an internal note, resolves it and deletes it', (tester) async {
    final seen = await start(tester, '/owner/support');
    expect(find.text('Cannot export'), findsOneWidget);
    await tester.tap(find.byKey(const Key('support-sr-1')));
    await tester.pumpAndSettle();
    expect(find.text('The export button fails'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('support-reply')), 'Checking the export worker');
    await tester.tap(find.byKey(const Key('support-internal')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('support-send')));
    await tester.tap(find.byKey(const Key('support-send')));
    await tester.pumpAndSettle();
    final reply = seen.lastWhere((r) => r.uri.path.endsWith('/messages'));
    expect(body(reply), {'message': 'Checking the export worker', 'visibility': 'internal'});
    expect(reply.headers['cf-access-token'], 'cf-jwt');
    expect(reply.headers['X-AIOS-Auth-Channel'], 'private');

    await tester.ensureVisible(find.byKey(const Key('support-status-resolved')));
    await tester.tap(find.byKey(const Key('support-status-resolved')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'PATCH')), {'status': 'resolved'});
    expect(find.byKey(const Key('support-status-resolved')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('support-delete')));
    await tester.tap(find.byKey(const Key('support-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('owner-ops-confirm')));
    await tester.pumpAndSettle();
    expect(seen.where((r) => r.method == 'DELETE'), hasLength(1));
    expect(find.byKey(const Key('owner-support')), findsOneWidget);
  });

  testWidgets('a dead delivery is retried and a Telegram one-time code is shown', (tester) async {
    final seen = await start(tester, '/owner/communications');
    expect(find.text('Telegram'), findsOneWidget);
    expect(find.text('delivered: 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('telegram-challenge')));
    await tester.pumpAndSettle();
    expect(find.text('/auth 482913'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('delivery-retry-d-1')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('delivery-retry-d-1')));
    await tester.pumpAndSettle();
    expect(seen.where((r) => r.method == 'POST' && r.uri.path.endsWith('/deliveries/d-1/retry')), hasLength(1));
  });

  testWidgets('a notification rule is switched off', (tester) async {
    final seen = await start(tester, '/owner/notification-rules');
    expect(find.text('Payment failed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rule-rule-1')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'PATCH')), {'enabled': false});
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('rule-rule-1'))).value, isFalse);
  });
}
