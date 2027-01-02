import 'package:aionex/src/app.dart';
import 'package:aionex/src/core/api/api_client.dart';
import 'package:aionex/src/core/auth/session_store.dart';
import 'package:aionex/src/core/providers.dart';
import 'package:aionex/src/core/router/app_router.dart';
import 'package:aionex/src/core/security/device_security.dart';
import 'package:aionex/src/features/studio/identity_media_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

Map<String, Object?> caps({bool entitled = true, int used = 0, Map<String, Object?>? owner}) => {
      'worker_live': true,
      'provider_configured': true,
      'plan_entitled': entitled,
      'daily_limit': 5,
      'used_today': used,
      'operations': [
        {'operation': 'talking_head', 'runtime_ready': true, 'acceptance_pending': false, 'owner_override': owner},
        {'operation': 'voice_transform', 'runtime_ready': true, 'acceptance_pending': true},
      ],
    };

Future<ProviderContainer> start(
  WidgetTester tester,
  Handler handler, {
  List<String>? picked,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'aionex.locale': 'en'});
  final preferences = await SharedPreferences.getInstance();
  final store = MemorySessionStore(refreshToken: 'saved');
  final container = ProviderContainer(
    retry: retryOnlyNetworkErrors,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      sessionStoreProvider.overrideWithValue(store),
      apiClientProvider.overrideWithValue(fakeClient(FakeAdapter(handler), store)),
      deviceIntegrityProvider.overrideWith((ref) async => DeviceIntegrity.unknown),
      identityFilePickerProvider.overrideWithValue((kind) async {
        picked?.add(kind);
        return UploadPart(bytes: const [1, 2, 3], filename: 'face.png', mediaType: 'image/png');
      }),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const AionexApp()));
  await tester.pumpAndSettle();
  container.read(routerProvider).go('/studio/identity-media');
  await tester.pumpAndSettle();
  return container;
}

/// Moves the form list itself (a drag can land on a multi-line field and scroll that instead).
Future<void> reveal(WidgetTester tester, Finder finder) async {
  final list = find.descendant(of: find.byKey(const Key('identity-list')), matching: find.byType(Scrollable)).first;
  final position = tester.state<ScrollableState>(list).position;
  var offset = 0.0;
  while (finder.evaluate().isEmpty && offset < position.maxScrollExtent) {
    offset = (offset + 200).clamp(0, position.maxScrollExtent);
    position.jumpTo(offset);
    await tester.pump();
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

ResponseBody common(String path, Map<String, Object?> capabilities) => switch (path) {
      '/studio/identity-media/capabilities' => jsonBody(200, capabilities),
      '/studio/identity-media/access-requests' => jsonBody(200, {'requests': <Object>[]}),
      '/studio/identity-media/executions' => jsonBody(200, {'executions': <Object>[]}),
      _ => jsonBody(404, {'detail': 'not found'}),
    };

void main() {
  testWidgets('without the Business plan only the plan notice shows', (tester) async {
    await start(tester, (request) async {
      final path = request.uri.path.replaceFirst('/api/v1', '');
      if (path == '/auth/refresh') return jsonBody(200, grantJson());
      if (path == '/auth/me') return jsonBody(200, userJson());
      return common(path, caps(entitled: false));
    });
    expect(find.byKey(const Key('identity-plan')), findsOneWidget);
    expect(find.text('Face and voice media is included in the Business plan.'), findsOneWidget);
    expect(find.byKey(const Key('identity-generate')), findsNothing);
  });

  testWidgets('a fictional talking head needs the image and the disclosure, then uploads as one form',
      (tester) async {
    final picked = <String>[];
    FormData? sent;
    await start(
      tester,
      (request) async {
        final path = request.uri.path.replaceFirst('/api/v1', '');
        if (path == '/auth/refresh') return jsonBody(200, grantJson());
        if (path == '/auth/me') return jsonBody(200, userJson());
        if (request.method == 'POST' && path == '/studio/identity-media/executions') {
          sent = request.data as FormData;
          return jsonBody(202, {
            'execution_id': 'x1',
            'operation': 'talking_head',
            'identity_basis': 'fictional_inspired',
            'subject_reference': 'Original AIONEX persona',
            'status': 'queued',
            'output_ready': false,
          });
        }
        return common(path, caps(used: 2));
      },
      picked: picked,
    );
    expect(find.text('2 of 5 runs in the last 24 hours'), findsOneWidget);

    await reveal(tester, find.byKey(const Key('identity-generate')));
    await tester.tap(find.byKey(const Key('identity-generate')));
    await tester.pumpAndSettle();
    expect(find.text('Accept the synthetic-media disclosure first.'), findsOneWidget);
    expect(sent, isNull);

    await reveal(tester, find.byKey(const Key('identity-file-source_image')));
    await tester.tap(find.byKey(const Key('identity-file-source_image')));
    await tester.pumpAndSettle();
    expect(picked, ['image']);
    await reveal(tester, find.byKey(const Key('identity-disclosure')));
    await tester.tap(find.byKey(const Key('identity-disclosure')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const Key('identity-generate')));
    await tester.tap(find.byKey(const Key('identity-generate')));
    await tester.pumpAndSettle();

    final fields = {for (final e in sent!.fields) e.key: e.value};
    expect(fields['operation'], 'talking_head');
    expect(fields['identity_basis'], 'fictional_inspired');
    expect(fields['synthetic_media_disclosure_accepted'], 'true');
    expect(fields['approved_max_cost_usd'], '5.00');
    expect(fields['claims_real_identity'], 'false');
    expect(fields['idempotency_key'], startsWith('identity-media-talking_head-'));
    expect(fields.containsKey('named_real_person_reference'), isFalse);
    expect(sent!.files.single.key, 'source_image');
    expect(find.text('Identity Media execution queued.'), findsOneWidget);
  });

  testWidgets('at the daily limit the run button is off and says why', (tester) async {
    await start(tester, (request) async {
      final path = request.uri.path.replaceFirst('/api/v1', '');
      if (path == '/auth/refresh') return jsonBody(200, grantJson());
      if (path == '/auth/me') return jsonBody(200, userJson());
      return common(path, caps(used: 5));
    });
    expect(find.byKey(const Key('identity-limit')), findsOneWidget);
    await reveal(tester, find.byKey(const Key('identity-generate')));
    expect(tester.widget<FilledButton>(find.byKey(const Key('identity-generate'))).onPressed, isNull);
  });

  testWidgets('my own identity without an owner grant asks the owner first', (tester) async {
    Object? requested;
    await start(tester, (request) async {
      final path = request.uri.path.replaceFirst('/api/v1', '');
      if (path == '/auth/refresh') return jsonBody(200, grantJson());
      if (path == '/auth/me') return jsonBody(200, userJson());
      if (request.method == 'POST' && path == '/studio/identity-media/access-requests') {
        requested = request.data;
        return jsonBody(201, {'request_id': 'r1'});
      }
      return common(path, caps());
    });
    await tester.tap(find.byKey(const Key('identity-basis')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My own identity').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('identity-subject')), 'Ahmed');
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const Key('identity-generate')));
    expect(tester.widget<FilledButton>(find.byKey(const Key('identity-generate'))).onPressed, isNull);

    await reveal(tester, find.byKey(const Key('identity-request-approval')));
    await tester.tap(find.byKey(const Key('identity-request-approval')));
    await tester.pumpAndSettle();
    final form = requested is Map ? requested! as Map : Uri.splitQueryString(requested.toString());
    expect(form['identity_basis'], 'self');
    expect(form['subject_reference'], 'Ahmed');
    expect(form['operation'], 'talking_head');
  });
}
