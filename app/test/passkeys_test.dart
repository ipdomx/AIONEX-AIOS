import 'dart:convert';

import 'package:aionex/src/app.dart';
import 'package:aionex/src/core/auth/passkey_device.dart';
import 'package:aionex/src/core/auth/session_controller.dart';
import 'package:aionex/src/core/auth/session_store.dart';
import 'package:aionex/src/core/providers.dart';
import 'package:aionex/src/core/router/app_router.dart';
import 'package:aionex/src/core/security/device_security.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_deletion_test.dart' show settings;
import 'support/fake_api.dart';

Object? body(RequestOptions request) => request.data is String ? jsonDecode(request.data as String) : request.data;

const options = {
  'ceremony_id': 'c1',
  'public_key': {'challenge': 'Y2hhbGxlbmdl', 'rpId': 'vip-e.net', 'userVerification': 'required'},
};

class FakeDevice implements PasskeyDevice {
  FakeDevice({this.ok = true, this.cancel = false});
  final bool ok;
  final bool cancel;
  final created = <Map<String, Object?>>[];
  final used = <Map<String, Object?>>[];

  @override
  Future<bool> supported() async => ok;

  @override
  Future<Map<String, Object?>> create(Map<String, Object?> publicKey) async {
    if (cancel) throw const PasskeyCancelled();
    created.add(publicKey);
    return {'id': 'cred', 'rawId': 'cred', 'type': 'public-key', 'response': {'clientDataJSON': 'x', 'attestationObject': 'y'}};
  }

  @override
  Future<Map<String, Object?>> use(Map<String, Object?> publicKey) async {
    if (cancel) throw const PasskeyCancelled();
    used.add(publicKey);
    return {'id': 'cred', 'rawId': 'cred', 'type': 'public-key', 'response': {'clientDataJSON': 'x', 'signature': 's'}};
  }
}

Future<ProviderContainer> start(
  WidgetTester tester,
  FakeDevice device,
  Map<String, Object?> sent, {
  bool signedIn = false,
  bool enabled = true,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'aionex.locale': 'en'});
  final preferences = await SharedPreferences.getInstance();
  final store = MemorySessionStore(refreshToken: signedIn ? 'saved' : null);
  final passkeys = <Map<String, Object?>>[
    {'id': 'p1', 'nickname': 'Old phone', 'created_at': '2026-11-01T10:00:00Z'},
  ];
  final adapter = FakeAdapter((request) async {
    final path = request.uri.path.replaceFirst('/api/v1', '');
    return switch ((request.method, path)) {
      ('POST', '/auth/refresh') => signedIn ? jsonBody(200, grantJson()) : jsonBody(401, {'detail': 'no'}),
      ('GET', '/auth/me') => jsonBody(200, userJson()),
      ('GET', '/auth/passkeys/public') => jsonBody(200, {'enabled': enabled, 'rp_id': 'vip-e.net'}),
      ('GET', '/auth/firebase/social/public') => jsonBody(200, {'enabled': false, 'providers': <Object>[]}),
      ('POST', '/auth/passkeys/authentication/options') => jsonBody(200, options),
      ('POST', '/auth/passkeys/authentication/verify') => () {
          sent['login'] = body(request);
          return jsonBody(200, grantJson());
        }(),
      ('GET', '/settings') => jsonBody(200, settings()),
      ('GET', '/settings/sessions') => jsonBody(200, <Object>[]),
      ('GET', '/auth/passkeys') => jsonBody(200, passkeys),
      ('POST', '/auth/passkeys/registration/options') => jsonBody(200, options),
      ('POST', '/auth/passkeys/registration/verify') => () {
          sent['register'] = body(request);
          final row = {'id': 'p2', 'nickname': (body(request)! as Map)['nickname'], 'created_at': '2026-11-29T10:00:00Z'};
          passkeys.insert(0, row);
          return jsonBody(201, row);
        }(),
      ('DELETE', '/auth/passkeys/p1') => () {
          sent['delete'] = true;
          passkeys.removeWhere((p) => p['id'] == 'p1');
          return ResponseBody.fromString('', 204);
        }(),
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
      passkeyDeviceProvider.overrideWithValue(device),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const AionexApp()));
  await tester.pumpAndSettle();
  return container;
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).hitTestable().first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sign in with a passkey: server options to the phone, its answer back, signed in', (tester) async {
    final device = FakeDevice();
    final sent = <String, Object?>{};
    final container = await start(tester, device, sent);
    expect(find.byKey(const Key('login-passkey')), findsOneWidget);

    await tester.tap(find.byKey(const Key('login-passkey')));
    await tester.pumpAndSettle();
    expect(device.used.single['rpId'], 'vip-e.net');
    expect(sent['login'], {
      'ceremony_id': 'c1',
      'credential': {'id': 'cred', 'rawId': 'cred', 'type': 'public-key', 'response': {'clientDataJSON': 'x', 'signature': 's'}},
    });
    expect(container.read(sessionProvider).value, isA<SignedIn>());
  });

  testWidgets('closing the passkey sheet is not an error', (tester) async {
    final sent = <String, Object?>{};
    await start(tester, FakeDevice(cancel: true), sent);
    await tester.tap(find.byKey(const Key('login-passkey')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('login-error')), findsNothing);
    expect(sent['login'], isNull);
  });

  testWidgets('no passkey button when the phone or the server has them off', (tester) async {
    await start(tester, FakeDevice(ok: false), {});
    expect(find.byKey(const Key('login-passkey')), findsNothing);
  });

  testWidgets('no passkey button when the owner switched passkeys off', (tester) async {
    await start(tester, FakeDevice(), {}, enabled: false);
    expect(find.byKey(const Key('login-passkey')), findsNothing);
  });

  testWidgets('account security lists passkeys, adds one with its name and deletes one', (tester) async {
    final device = FakeDevice();
    final sent = <String, Object?>{};
    final container = await start(tester, device, sent, signedIn: true);
    container.read(routerProvider).go('/profile/security');
    await tester.pumpAndSettle();

    await reveal(tester, find.byKey(const Key('passkey-p1')));
    expect(find.text('Old phone'), findsOneWidget);

    await reveal(tester, find.byKey(const Key('passkey-name')));
    await tester.enterText(find.byKey(const Key('passkey-name')), 'Work phone');
    await reveal(tester, find.byKey(const Key('passkey-add')));
    await tester.tap(find.byKey(const Key('passkey-add')));
    await tester.pumpAndSettle();
    expect(device.created.single['challenge'], 'Y2hhbGxlbmdl');
    expect((sent['register']! as Map)['nickname'], 'Work phone');
    expect((sent['register']! as Map)['ceremony_id'], 'c1');
    expect(find.text('Passkey added successfully.'), findsOneWidget);
    expect(find.text('Work phone'), findsOneWidget);

    await reveal(tester, find.byKey(const Key('passkey-delete-p1')));
    await tester.tap(find.byKey(const Key('passkey-delete-p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('passkey-delete-confirm')));
    await tester.pumpAndSettle();
    expect(sent['delete'], isTrue);
    expect(find.text('Old phone'), findsNothing);
  });

  testWidgets('a phone without passkeys says so instead of offering to add one', (tester) async {
    final container = await start(tester, FakeDevice(ok: false), {}, signedIn: true);
    container.read(routerProvider).go('/profile/security');
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const Key('passkey-unsupported')));
    expect(find.byKey(const Key('passkey-add')), findsNothing);
  });
}
