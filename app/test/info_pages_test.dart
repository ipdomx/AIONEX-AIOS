import 'package:aionex/src/app.dart';
import 'package:aionex/src/core/auth/session_store.dart';
import 'package:aionex/src/core/providers.dart';
import 'package:aionex/src/core/router/app_router.dart';
import 'package:aionex/src/core/security/device_security.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

Map<String, Object?> portal({bool aboutSections = true}) => {
      'configuration': {
        'pages': {
          'about': {
            'sections': aboutSections
                ? [
                    {
                      'id': 'about-principles',
                      'type': 'features',
                      'enabled': true,
                      'order': 20,
                      'content': {
                        'title': {'en': 'Built around control and evidence', 'ar': 'مبني حول التحكم'},
                        'items': [
                          {'title': {'en': 'Security first'}, 'copy': {'en': 'Permissions and audit logs.'}},
                        ],
                      },
                    },
                    {
                      'id': 'about-hero',
                      'type': 'rich-text',
                      'enabled': true,
                      'order': 10,
                      'content': {'title': {'en': 'An operating system for governed AI delivery'}},
                    },
                  ]
                : <Object>[],
          },
          'privacy': {'sections': <Object>[]},
          'terms': {'sections': <Object>[]},
        },
        'contact': {
          'support_email': 'support@example.com',
          'sales_email': '',
          'phone': '+971 4 000 0000',
          'whatsapp_url': 'http://insecure.example.com',
          'address': {'en': 'Dubai, UAE'},
          'social_links': {'linkedin': 'https://linkedin.com/company/x', 'bad': 'javascript:alert(1)'},
        },
      },
    };

Future<ProviderContainer> start(WidgetTester tester, {bool signedIn = false, bool aboutSections = true}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'aionex.locale': 'en'});
  final preferences = await SharedPreferences.getInstance();
  final store = MemorySessionStore(refreshToken: signedIn ? 'saved' : null);
  final adapter = FakeAdapter((request) async {
    final path = request.uri.path.replaceFirst('/api/v1', '');
    return switch (path) {
      '/auth/refresh' => signedIn ? jsonBody(200, grantJson()) : jsonBody(401, {'detail': 'no session'}),
      '/auth/me' => signedIn ? jsonBody(200, userJson()) : jsonBody(401, {'detail': 'no session'}),
      '/portal/published' => jsonBody(200, portal(aboutSections: aboutSections)),
      '/settings' => jsonBody(200, {
          'id': 'u1',
          'email': 'ahmed@example.com',
          'name': 'Ahmed',
          'role': 'Free User',
          'organization': {'id': 'o1', 'name': 'Personal', 'plan': 'Free'},
          'permissions': <String>[],
          'mfa': {'enabled': false, 'backup_codes_remaining': 0},
          'passkeys': <Object>[],
          'preferences': <String, Object>{},
        }),
      '/social/meta/data-deletion/status' => request.uri.queryParameters['code'] == 'ABC123def'
          ? jsonBody(200, {
              'kind': 'deletion',
              'status': 'completed',
              'requested_at': '2026-11-20T10:00:00Z',
              'completed_at': '2026-11-20T10:05:00Z',
              'connections_revoked': 1,
              'accounts_cleared': 2,
              'conversations_deleted': 3,
            })
          : jsonBody(404, {'detail': 'not found'}),
      _ => jsonBody(404, {'detail': 'not found'}),
    };
  });
  final container = ProviderContainer(
    retry: retryOnlyNetworkErrors,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      sessionStoreProvider.overrideWithValue(store),
      apiClientProvider.overrideWithValue(fakeClient(adapter, store)),
      deviceIntegrityProvider.overrideWith((ref) async => DeviceIntegrity.unknown),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const AionexApp()));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('signed out: terms and privacy open from the sign-in screen, with the Meta deletion page', (tester) async {
    await start(tester);
    expect(find.byKey(const Key('login-terms')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('login-terms')));
    await tester.tap(find.byKey(const Key('login-terms')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('legal-terms')), findsOneWidget);
    expect(find.text('Terms of use'), findsWidgets);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('login-privacy')));
    await tester.tap(find.byKey(const Key('login-privacy')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('legal-data-deletion')), 300,
        scrollable: find.byType(Scrollable).hitTestable().first);
    await tester.tap(find.byKey(const Key('legal-data-deletion')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deletion-page')), findsOneWidget);
  });

  testWidgets('the deletion status shows the counts in the right places', (tester) async {
    final container = await start(tester);
    container.read(routerProvider).go('/info/data-deletion?code=ABC123def');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('deletion-result')), 300,
        scrollable: find.byType(Scrollable).hitTestable().first);
    expect(
      find.textContaining('Grants revoked: 1 · Accounts disconnected: 2 · Conversations deleted: 3'),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(const Key('deletion-code')), 'bad code!');
    await tester.tap(find.byKey(const Key('deletion-check')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deletion-error')), findsOneWidget);
  });

  testWidgets('about uses the owner sections in order; contact shows only safe published links', (tester) async {
    final container = await start(tester);
    container.read(routerProvider).go('/info/about');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('about-configured')), findsOneWidget);
    final hero = tester.getTopLeft(find.text('An operating system for governed AI delivery')).dy;
    final features = tester.getTopLeft(find.text('Built around control and evidence')).dy;
    expect(hero, lessThan(features));
    expect(find.text('Security first'), findsOneWidget);

    container.read(routerProvider).go('/info/contact');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contact-support-email')), findsOneWidget);
    expect(find.byKey(const Key('contact-phone')), findsOneWidget);
    expect(find.text('Dubai, UAE'), findsOneWidget);
    expect(find.byKey(const Key('contact-social-linkedin')), findsOneWidget);
    // Not https: never offered.
    expect(find.byKey(const Key('contact-whatsapp')), findsNothing);
    expect(find.byKey(const Key('contact-social-bad')), findsNothing);
    expect(find.byKey(const Key('contact-sign-in')), findsOneWidget);
  });

  testWidgets('without owner sections the built-in about text shows; licences load from the app', (tester) async {
    final container = await start(tester, aboutSections: false);
    container.read(routerProvider).go('/info/about');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('about-configured')), findsNothing);

    container.read(routerProvider).go('/info/license/triposr');
    await tester.pumpAndSettle();
    expect(find.textContaining('MIT License'), findsOneWidget);
  });

  testWidgets('signed in: the profile links to the pages and contact opens support', (tester) async {
    final container = await start(tester, signedIn: true);
    container.read(routerProvider).go('/profile');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('info-contact')), 300,
        scrollable: find.byType(Scrollable).hitTestable().first);
    await tester.tap(find.byKey(const Key('info-contact')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contact-page')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('contact-open-support')));
    expect(find.byKey(const Key('contact-open-support')), findsOneWidget);
  });
}
