import 'dart:convert';

import 'package:aionex/src/app.dart';
import 'package:aionex/src/core/api/api_client.dart';
import 'package:aionex/src/core/auth/session_store.dart';
import 'package:aionex/src/core/providers.dart';
import 'package:aionex/src/core/router/app_router.dart';
import 'package:aionex/src/core/security/device_security.dart';
import 'package:aionex/src/features/owner/cf_access.dart';
import 'package:aionex/src/features/owner/owner_billing.dart';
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

Map<String, Object?> overview() => {
      'catalog': {
        'default_currency': 'USD',
        'plans': [
          {'code': 'free', 'name': {'en': 'Free', 'ar': 'مجاني'}},
          {'code': 'pro', 'name': {'en': 'Pro', 'ar': 'احترافي'}},
        ],
      },
      'accounts': [
        {
          'id': 'acc-1',
          'organization_id': 'org-1',
          'organization': 'Acme',
          'status': 'active',
          'plan': 'free',
          'plan_name': {'en': 'Free'},
          'licensed_seats': 5,
          'active_seats': 2,
          'protected': false,
        },
      ],
      'transactions': [
        {'id': 'tx-1', 'provider': 'stripe', 'type': 'charge', 'status': 'succeeded', 'amount_minor': 1250, 'currency': 'usd', 'created_at': '2026-11-20T10:00:00Z'},
        {'id': 'tx-2', 'provider': 'manual', 'type': 'charge', 'status': 'pending', 'amount_minor': 900, 'currency': 'usd', 'created_at': '2026-11-21T10:00:00Z'},
      ],
      'invoices': <Object>[],
      'refunds': <Object>[],
      'webhooks': <Object>[],
      'licenses': [
        {'id': 'lic-1', 'organization_id': 'org-1', 'key_prefix': 'AIOS-AB12', 'status': 'active', 'seats': 5},
      ],
      'coupons': <Object>[],
      'tax_rates': <Object>[],
      'wallets': <Object>[],
      'usage': <Object>[],
      'reconciliation_runs': <Object>[],
      'summary': {
        'gross_minor': 1250,
        'gross_by_currency': {'USD': 1250},
        'refunded_minor': 0,
        'mrr_minor': 999,
        'mrr_currency': 'USD',
        'mrr_by_currency': {'USD': 999},
        'active_subscriptions': 3,
      },
      'providers': [
        {'id': 'stripe', 'configured': true, 'mode': 'test'},
      ],
      'mobile_stores': {
        'readiness': {
          'app_store': {'configured': true},
        },
        'mappings': <Object>[],
        'diagnostics': <Object>[],
        'catalog_options': [
          {'plan_code': 'pro', 'period_code': 'monthly', 'currency': 'USD', 'amount_minor': 999},
        ],
      },
    };

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('money is shown from minor units, whole for zero-decimal currencies', () {
    expect(ownerMoney(1250, 'usd'), '12.50 USD');
    expect(ownerMoney(500, 'JPY'), '500 JPY');
  });

  test('every money-moving command carries its own idempotency key', () {
    final a = ownerIdempotencyKey();
    final b = ownerIdempotencyKey();
    expect(a, isNot(b));
    expect(a.length, greaterThanOrEqualTo(12));
  });

  group('owner billing screen', () {
    Future<List<RequestOptions>> start(WidgetTester tester) async {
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
          ('GET', '/billing/owner/overview') => jsonBody(200, overview()),
          ('POST', '/billing/owner/wallet/credit') => jsonBody(200, {'entry_id': 'e1', 'amount_minor': 500, 'balance_after_minor': 500}),
          ('POST', '/billing/owner/refunds') => jsonBody(201, {'id': 'r1', 'status': 'succeeded', 'amount_minor': 1250, 'currency': 'usd'}),
          ('POST', '/billing/owner/licenses') => jsonBody(201, {'id': 'lic-2', 'license_key': 'AIOS-SECRET-KEY-1', 'status': 'active'}),
          ('POST', '/billing/owner/transactions/tx-2/settle') => jsonBody(200, {'id': 'tx-2', 'status': 'succeeded'}),
          ('PATCH', '/billing/owner/accounts/org-1') => jsonBody(200, {'id': 'acc-1'}),
          ('POST', '/billing/owner/coupons') => jsonBody(201, {'id': 'c1', 'code': 'WELCOME'}),
          ('POST', '/billing/mobile-store/owner/mappings') => jsonBody(200, {'id': 'm1'}),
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
      container.read(routerProvider).go('/owner/billing');
      await tester.pumpAndSettle();
      return seen;
    }

    Object? body(RequestOptions r) => r.data is String ? jsonDecode(r.data as String) : r.data;

    Future<void> openTab(WidgetTester tester, String id) async {
      await tester.ensureVisible(find.byKey(Key('billing-tab-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('billing-tab-$id')));
      await tester.pumpAndSettle();
    }

    testWidgets('the summary reads the owner overview on the private channel', (tester) async {
      final seen = await start(tester);
      expect(find.byKey(const Key('owner-billing')), findsOneWidget);
      expect(find.text('12.50 USD'), findsOneWidget);
      expect(find.text('9.99 USD'), findsOneWidget);
      final get = seen.firstWhere((r) => r.uri.path.endsWith('/billing/owner/overview'));
      expect(get.uri.host, 'gabarot.vip-e.net');
      expect(get.headers['cf-access-token'], 'cf-jwt');
      expect(get.headers['X-AIOS-Auth-Channel'], 'private');
    });

    testWidgets('crediting a wallet sends minor units with an idempotency key', (tester) async {
      final seen = await start(tester);
      await openTab(tester, 'accounts');
      expect(find.text('Acme'), findsOneWidget);
      await tester.tap(find.byKey(const Key('billing-credit-org-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Required'), findsNWidgets(2));
      await tester.enterText(find.byKey(const Key('billing-field-amount')), '500');
      await tester.enterText(find.byKey(const Key('billing-field-description')), 'Goodwill credit');
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      final credit = seen.lastWhere((r) => r.uri.path.endsWith('/wallet/credit'));
      expect(body(credit), {'organization_id': 'org-1', 'amount_minor': 500, 'description': 'Goodwill credit'});
      expect(credit.headers['Idempotency-Key'], startsWith('owner-'));
      expect(find.text('Done.'), findsOneWidget);
    });

    testWidgets('changing the plan and seats patches the account', (tester) async {
      final seen = await start(tester);
      await openTab(tester, 'accounts');
      await tester.tap(find.byKey(const Key('billing-plan-org-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing-field-plan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pro').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('billing-field-seats')), '8');
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      final patch = seen.lastWhere((r) => r.method == 'PATCH');
      expect(body(patch), {'plan_code': 'pro', 'seats': 8});
    });

    testWidgets('a license key is shown once after issuing', (tester) async {
      final seen = await start(tester);
      await openTab(tester, 'accounts');
      await tester.tap(find.byKey(const Key('billing-license-org-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/billing/owner/licenses'))),
          {'organization_id': 'org-1', 'seats': 5, 'expires_at': null});
      expect(find.byKey(const Key('billing-license-key')), findsOneWidget);
      expect(find.text('AIOS-SECRET-KEY-1'), findsOneWidget);
    });

    testWidgets('a refund cannot exceed the payment and settles only manual payments', (tester) async {
      final seen = await start(tester);
      await openTab(tester, 'payments');
      expect(find.byKey(const Key('billing-settle-tx-1')), findsNothing);
      expect(find.byKey(const Key('billing-refund-tx-2')), findsNothing);
      await tester.tap(find.byKey(const Key('billing-refund-tx-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('billing-field-amount')), '5000');
      await tester.enterText(find.byKey(const Key('billing-field-reason')), 'duplicate charge');
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Check this value'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('billing-field-amount')), '1250');
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      final refund = seen.lastWhere((r) => r.uri.path.endsWith('/billing/owner/refunds'));
      expect(body(refund), {'transaction_id': 'tx-1', 'amount_minor': 1250, 'reason': 'duplicate charge'});
      expect(refund.headers['Idempotency-Key'], isNotNull);

      await tester.tap(find.byKey(const Key('billing-settle-tx-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/settle'))), {'succeeded': true});
    });

    testWidgets('a coupon and a store product mapping are created from the app', (tester) async {
      final seen = await start(tester);
      await openTab(tester, 'coupons');
      await tester.tap(find.byKey(const Key('billing-new-coupon')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('billing-field-code')), 'WELCOME');
      await tester.enterText(find.byKey(const Key('billing-field-value')), '20');
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/billing/owner/coupons'))),
          {'code': 'WELCOME', 'discount_type': 'percent', 'percent_off': 20});

      await openTab(tester, 'stores');
      await tester.tap(find.byKey(const Key('billing-new-mapping')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('billing-field-product')), 'net.vipe.aionex.pro.monthly');
      await tester.tap(find.byKey(const Key('billing-submit')));
      await tester.pumpAndSettle();
      expect(body(seen.lastWhere((r) => r.uri.path.endsWith('/owner/mappings'))), {
        'store': 'app_store',
        'plan_code': 'pro',
        'period_code': 'monthly',
        'product_id': 'net.vipe.aionex.pro.monthly',
        'active': true,
      });
    });
  });
}
