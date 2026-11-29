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



Map<String, Object?> snapshot(int published) => {
      'draft': {
        'record_version': 3,
        'configuration': {
          'schema_version': 1,
          'pages': {
            'about': {
              'slug': 'about',
              'enabled': true,
              'navigation_label': {'en': 'About', 'ar': 'عن الشركة'},
              'sections': [
                {
                  'id': 'about-story',
                  'type': 'rich-text',
                  'enabled': true,
                  'order': 10,
                  'content': {
                    'title': {'en': 'Our story', 'ar': 'قصتنا'},
                    'body': {'en': 'Old body', 'ar': 'نص قديم'},
                    'items': [
                      {'title': {'en': 'One', 'ar': 'واحد'}, 'copy': {'en': 'First', 'ar': 'أول'}},
                    ],
                  },
                },
              ],
            },
          },
          'contact': {'support_email': 'support@vip-e.net', 'sales_email': '', 'phone': '', 'whatsapp_url': '', 'address': {'en': 'Cairo', 'ar': 'القاهرة'}},
        },
      },
      'published': {
        'publication': {'version': published},
      },
      'history': [
        {'version': 2, 'published_at': '2026-11-20T10:00:00Z'},
        {'version': 1, 'published_at': '2026-11-01T10:00:00Z'},
      ],
    };

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('the owner edits a page section and the contact, saves the draft, publishes and rolls back', (tester) async {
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
    final adapter = FakeAdapter((request) async {
      seen.add(request);
      final path = request.uri.path.replaceFirst('/api/v1', '');
      return switch ((request.method, path)) {
        ('GET', '/owner/portal') => jsonBody(200, snapshot(2)),
        ('PUT', '/owner/portal/draft') => jsonBody(200, {'draft': {'record_version': 4}}),
        ('POST', '/owner/portal/publish') => jsonBody(200, {'published': {'record_version': 4}}),
        ('POST', '/owner/portal/rollback/1') => jsonBody(200, {'published': {'record_version': 5}}),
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
    container.read(routerProvider).go('/owner/portal');
    await tester.pumpAndSettle();

    // Publishing with nothing unsaved asks for confirmation.
    await tester.tap(find.byKey(const Key('portal-page-about')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('portal-section-about-story')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('portal-section-editor')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('portal-field-body-en')), 'New body');
    await tester.tap(find.byKey(const Key('portal-add-items')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('portal-field-items-1-title-en')), 'Two');
    await tester.tap(find.byKey(const Key('portal-section-done')));
    await tester.pumpAndSettle();
    expect(find.text('Draft v3 · Published v2 · Unsaved changes'), findsOneWidget);

    await tester.tap(find.byKey(const Key('portal-tab-contact')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('portal-contact-phone')), '+20 100 000 0000');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('portal-save')));
    await tester.pumpAndSettle();
    final put = seen.lastWhere((r) => r.method == 'PUT');
    final sent = (put.data is String ? jsonDecode(put.data as String) : put.data) as Map;
    final config = sent['configuration'] as Map;
    final content = ((((config['pages'] as Map)['about'] as Map)['sections'] as List).first as Map)['content'] as Map;
    expect(content['body'], {'en': 'New body', 'ar': 'نص قديم'});
    expect((content['items'] as List).length, 2);
    expect(((content['items'] as List)[1] as Map)['title'], {'ar': '', 'en': 'Two', 'fr': '', 'de': '', 'es': '', 'tr': ''});
    expect((config['contact'] as Map)['phone'], '+20 100 000 0000');
    expect((config['contact'] as Map)['support_email'], 'support@vip-e.net');
    expect(put.headers['cf-access-token'], 'cf-jwt');
    expect(find.byKey(const Key('portal-save')), findsNothing);

    await tester.tap(find.byKey(const Key('portal-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('portal-publish')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('portal-confirm')));
    await tester.pumpAndSettle();
    expect(seen.where((r) => r.uri.path.endsWith('/owner/portal/publish')), hasLength(1));

    await tester.tap(find.byKey(const Key('portal-tab-versions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('portal-rollback-2')), findsNothing);
    await tester.tap(find.byKey(const Key('portal-rollback-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('portal-confirm')));
    await tester.pumpAndSettle();
    expect(seen.where((r) => r.uri.path.endsWith('/owner/portal/rollback/1')), hasLength(1));
  });
}
