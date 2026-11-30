import 'dart:convert';

import 'package:aionex/src/app.dart';
import 'package:aionex/src/core/api/api_client.dart';
import 'package:aionex/src/core/auth/session_store.dart';
import 'package:aionex/src/core/providers.dart';
import 'package:aionex/src/core/router/app_router.dart';
import 'package:aionex/src/core/security/device_security.dart';
import 'package:aionex/src/features/owner/cf_access.dart';
import 'package:aionex/src/features/owner/owner_panel.dart';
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



final _responses = <(String, String), Object?>{
  ('GET', '/owner/3d'): {
    'policy': {
      'enabled': true,
      'max_runtime_seconds': 600,
      'daily_spend_limit_usd': 25.5,
      'allowed_plan_codes': ['pro'],
      'service_provider_legal_name': 'IPDOMX',
    },
    'operations': {
      'jobs': {'total': 12, 'failed': 1},
      'spend': {'daily_usd': 3.2},
      'circuit': {'state': 'closed'},
      'provider_circuits': {
        'runpod': {'state': 'closed', 'available': true},
      },
    },
  },
  ('PATCH', '/owner/3d'): {'policy': <String, Object?>{}},
  ('GET', '/owner/identity-media'): {
    'pending_requests': [
      {'request_id': 'req-1', 'user_id': 'u-1', 'user_email': 'a@b.com', 'operation': 'voice_clone', 'review_status': 'pending'},
    ],
    'access': <Object>[],
    'policy': {'real_person': 'consent'},
  },
  ('GET', '/owner/identity-media/users'): {
    'users': [
      {'id': 'u-1', 'email': 'a@b.com', 'name': 'A'},
    ],
  },
  ('GET', '/owner/identity-media/executions/recovery-review'): {'items': <Object>[]},
  ('PUT', '/owner/identity-media/requests/req-1'): {'request_id': 'req-1'},
  ('PUT', '/owner/identity-media/access'): {'user_id': 'u-1'},
  ('GET', '/owner/conversation-governance'): {
    'defaults': {'enabled': true, 'messages_per_day': 100, 'default_agent_id': 'agent-1'},
    'policies': [
      {'scope': 'global', 'identifier': 'default', 'version': 4, 'values': {'messages_per_day': 200}},
    ],
    'users': <Object>[],
    'assistants': <Object>[],
  },
  ('GET', '/owner/conversation-governance/conversations'): <Object>[],
  ('PUT', '/owner/conversation-governance/policies/global/default'): {'version': 5},
  ('GET', '/owner/project-ai/access'): {
    'plan_policies': {
      'free': {'enabled': true, 'max_project_cost_usd': 1.0},
    },
    'user_overrides': <Object>[],
    'users': <Object>[],
    'providers': [
      {'id': 'prov-1', 'type': 'openai', 'status': 'active'},
    ],
  },
  ('GET', '/owner/project-ai/providers/prov-1/finance'): {
    'provider_id': 'prov-1',
    'funded_usd': 50.0,
    'low_balance_threshold_usd': 10.0,
    'critical_balance_threshold_usd': 2.0,
    'enabled': true,
    'balance_amount_private': false,
  },
  ('PUT', '/owner/project-ai/providers/prov-1/finance'): {'provider_id': 'prov-1'},
  ('GET', '/owner/runtime'): {
    'organizations': [
      {'id': 'org-1', 'name': 'Acme', 'status': 'active'},
    ],
    'users': [
      {'id': 'user-9', 'name': 'Sam', 'email': 'sam@acme.com', 'status': 'active'},
    ],
    'projects': <Object>[],
  },
  ('GET', '/owner/resources/access'): {
    'items': [
      {'id': 'role-admin', 'name': 'Admin', 'status': 'active'},
      {'id': 'role-old', 'name': 'Old', 'status': 'suspended'},
    ],
  },
  ('POST', '/owner/operations'): {'ok': true, 'operationId': 'op-1', 'message': 'User created.'},
  ('GET', '/owner/security-integration'): {
    'targets': [
      {'id': 'waf', 'name': 'WAF', 'status': 'warning'},
    ],
  },
  ('POST', '/owner/security-integration/waf/command'): {'targets': <Object>[]},
  ('GET', '/owner/releases'): [
    {'id': 'rc-1', 'version': '1.4.0', 'status': 'ready', 'closed': false},
  ],
  ('POST', '/owner/releases/rc-1/evidence'): {'id': 'ev-1'},
  ('GET', '/tasks'): [
    {'id': 't-1', 'title': 'Ship billing', 'status': 'review', 'priority': 'high'},
  ],
  ('GET', '/projects'): [
    {'id': 'p-1', 'name': 'Launch', 'workspace_id': 'w-1'},
  ],
  ('POST', '/tasks'): {'id': 't-2'},
  ('POST', '/tasks/t-1/transition'): {'id': 't-1', 'status': 'done'},
  ('GET', '/users'): [
    {'id': 'u-5', 'email': 'ops@acme.com', 'name': 'Ops', 'status': 'active'},
  ],
  ('GET', '/teams'): <Object>[],
  ('GET', '/roles'): <Object>[],
  ('GET', '/permissions/catalogue'): [
    {'id': 'projects.read', 'name': 'Read projects'},
    {'id': 'projects.write', 'name': 'Write projects'},
  ],
  ('POST', '/roles'): {'id': 'r-1'},
  ('GET', '/settings'): {'profile': {'email': 'owner@vip-e.net'}},
  ('GET', '/auth/mfa/status'): {'enabled': true},
  ('GET', '/settings/sessions'): <Object>[],
  ('POST', '/settings/password'): {'message': 'ok'},
};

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
  final adapter = FakeAdapter((request) async {
    seen.add(request);
    final path = request.uri.path.replaceFirst('/api/v1', '');
    final answer = _responses[(request.method, path)];
    return answer == null ? jsonBody(404, {'detail': 'not found'}) : jsonBody(200, answer);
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

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('a policy edit sends only what changed, a nested change sends its whole parent', () {
    final policy = <String, Object?>{
      'enabled': true,
      'limit': 5,
      'cost': 1.5,
      'plans': ['free'],
      'gate': {'tls': true, 'max': 2},
    };
    expect(policyChanges(policy, {'enabled': 'true', 'limit': '5', 'cost': '1.5', 'plans': 'free', 'gate.tls': 'true', 'gate.max': '2'}),
        isEmpty);
    expect(policyChanges(policy, {'enabled': 'false', 'limit': '-1', 'plans': 'free, pro', 'gate.max': '3'}), {
      'enabled': false,
      'limit': -1,
      'plans': ['free', 'pro'],
      'gate': {'tls': true, 'max': 3},
    });
    expect(panelPath('/a/{user_id}/{operation}', {'user_id': 'u 1', 'operation': 'x'}), '/a/u%201/x');
    expect(panelRows({'a': {'x': 1}, 'b': {'x': 2}}).map((r) => r['_key']), ['a', 'b']);
  });

  testWidgets('3D: the owner changes one policy value and only that value is sent', (tester) async {
    final seen = await start(tester, '/owner/p/three-d');
    expect(find.byKey(const Key('owner-panel-three-d')), findsOneWidget);
    expect(find.text('total: 12'), findsOneWidget);
    await tester.tap(find.byKey(const Key('panel-top-policy')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billing-field-max_runtime_seconds')), '900');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    final patch = seen.lastWhere((r) => r.method == 'PATCH');
    expect(body(patch), {'max_runtime_seconds': 900});
    expect(patch.headers['X-AIOS-Auth-Channel'], 'private');
  });

  testWidgets('identity media: a request is approved with a note and a user is granted access', (tester) async {
    final seen = await start(tester, '/owner/p/identity-media');
    await tester.tap(find.text('a@b.com').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-req-1-approved')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billing-field-note')), 'consent on file');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/requests/req-1'))),
        {'decision': 'approved', 'review_note': 'consent on file'});

    await tester.scrollUntilVisible(find.byKey(const Key('panel-row-u-1')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('panel-row-u-1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('panel-u-1-grant')));
    await tester.tap(find.byKey(const Key('panel-u-1-grant')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('billing-field-identity_bases-consented_person')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/identity-media/access'))), {
      'user_id': 'u-1',
      'operation': 'voice_clone',
      'allowed': true,
      'identity_bases': ['self', 'consented_person'],
      'subject_scope': 'any',
    });
  });

  testWidgets('conversation limits: the global policy is saved with its expected version', (tester) async {
    final seen = await start(tester, '/owner/p/conversation-governance');
    await tester.tap(find.byKey(const Key('panel-top-global')));
    await tester.pumpAndSettle();
    expect(find.text('200'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('billing-field-messages_per_day')), '300');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'PUT')), {
      'expected_version': 4,
      'values': {'messages_per_day': 300},
    });
  });

  testWidgets('project AI: provider funding is read first, then saved', (tester) async {
    final seen = await start(tester, '/owner/p/project-ai');
    await tester.scrollUntilVisible(find.byKey(const Key('panel-row-prov-1')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('panel-row-prov-1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('panel-prov-1-finance')));
    await tester.tap(find.byKey(const Key('panel-prov-1-finance')));
    await tester.pumpAndSettle();
    expect(seen.where((r) => r.method == 'GET' && r.uri.path.endsWith('/finance')), hasLength(1));
    await tester.enterText(find.byKey(const Key('billing-field-funded_credit_usd')), '75');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'PUT')), {
      'funded_credit_usd': 75.0,
      'low_balance_threshold_usd': 10.0,
      'critical_balance_threshold_usd': 2.0,
      'enabled': true,
      'balance_amount_private': false,
    });
  });

  testWidgets('users: the owner creates a user with a live role and bans another', (tester) async {
    final seen = await start(tester, '/owner/p/operations');
    await tester.tap(find.byKey(const Key('panel-top-create-user')));
    await tester.pumpAndSettle();
    expect(find.text('Old'), findsNothing);
    await tester.enterText(find.byKey(const Key('billing-field-name')), 'Nora');
    await tester.enterText(find.byKey(const Key('billing-field-email')), 'nora@acme.com');
    await tester.enterText(find.byKey(const Key('billing-field-password')), 'short');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Check this value'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('billing-field-password')), 'a-long-passphrase-1');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'POST')), {
      'entity': 'user',
      'operation': 'create',
      'payload': {
        'name': 'Nora',
        'email': 'nora@acme.com',
        'password': 'a-long-passphrase-1',
        'organization_id': 'org-1',
        'role_id': 'role-admin',
      },
    });
    expect(find.text('User created.'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('panel-row-user-9')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('panel-user-9-ban')));
    await tester.tap(find.byKey(const Key('panel-user-9-ban')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billing-field-reason')), 'fraud');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'POST')),
        {'entity': 'user', 'operation': 'ban', 'id': 'user-9', 'payload': {'reason': 'fraud'}});
  });

  testWidgets('search narrows the rows and a per-target command is confirmed then sent', (tester) async {
    final seen = await start(tester, '/owner/p/security-integration');
    await tester.enterText(find.byKey(const Key('panel-search')), 'nothing-matches');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('panel-row-waf')), findsNothing);
    await tester.enterText(find.byKey(const Key('panel-search')), 'waf');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-row-waf')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-waf-acknowledge')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'POST')), {'action': 'acknowledge'});
  });

  testWidgets('release evidence turns the digest list into a map', (tester) async {
    final seen = await start(tester, '/owner/p/release-governance');
    await tester.tap(find.byKey(const Key('panel-row-rc-1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('panel-rc-1-evidence')));
    await tester.tap(find.byKey(const Key('panel-rc-1-evidence')));
    await tester.pumpAndSettle();
    final digest = 'sha256:${'a' * 64}';
    await tester.enterText(find.byKey(const Key('billing-field-commit')), 'abc1234');
    await tester.enterText(find.byKey(const Key('billing-field-digests')), 'backend=$digest');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'POST')), {
      'event': 'deployment',
      'commit': 'abc1234',
      'image_digests': {'backend': digest},
      'validated': true,
    });
  });

  testWidgets('tasks: a task is created against a project and a review is approved', (tester) async {
    final seen = await start(tester, '/owner/p/tasks');
    await tester.tap(find.byKey(const Key('panel-top-create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billing-field-title')), 'Write tests');
    await tester.tap(find.byKey(const Key('billing-field-project_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Launch').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billing-field-tags')), 'qa, app');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.method == 'POST' && r.uri.path.endsWith('/tasks'))), {
      'title': 'Write tests',
      'description': null,
      'priority': 'medium',
      'project_id': 'p-1',
      'workspace_id': 'w-1',
      'tags': ['qa', 'app'],
    });

    await tester.tap(find.byKey(const Key('panel-row-t-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('panel-t-1-start')), findsNothing);
    await tester.tap(find.byKey(const Key('panel-t-1-approve')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/transition'))), {'action': 'approve', 'reason': 'approve'});
  });

  testWidgets('identity: a role is created with permissions picked from the catalogue', (tester) async {
    final seen = await start(tester, '/owner/p/identity');
    await tester.tap(find.byKey(const Key('panel-top-role')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billing-field-name')), 'Reviewer');
    await tester.tap(find.byKey(const Key('billing-field-permissions-projects.read')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/roles') && r.method == 'POST')),
        {'name': 'Reviewer', 'permissions': ['projects.read']});
  });

  testWidgets('my account: the password change keeps both passwords hidden', (tester) async {
    final seen = await start(tester, '/owner/p/my-account');
    await tester.tap(find.byKey(const Key('panel-top-password')));
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(
        find.descendant(of: find.byKey(const Key('billing-field-new_password')), matching: find.byType(EditableText)));
    expect(field.obscureText, isTrue);
    await tester.enterText(find.byKey(const Key('billing-field-current_password')), 'old-passphrase-1');
    await tester.enterText(find.byKey(const Key('billing-field-new_password')), 'new-long-passphrase-2');
    await tester.tap(find.byKey(const Key('billing-submit')));
    await tester.pumpAndSettle();
    expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/settings/password'))),
        {'current_password': 'old-passphrase-1', 'new_password': 'new-long-passphrase-2'});
  });
}
