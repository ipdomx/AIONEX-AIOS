import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../widgets/notice.dart';
import 'owner_billing.dart';

/// The owner's billing desk, the same as the web console's `/owner/billing`:
/// the money summary, organization accounts, payments and refunds, coupons,
/// taxes, wallets and metered usage, licenses, store product mappings and the
/// payment providers with their webhook ledger and reconciliation.
class OwnerBillingPage extends ConsumerStatefulWidget {
  const OwnerBillingPage({super.key});

  @override
  ConsumerState<OwnerBillingPage> createState() => _OwnerBillingPageState();
}

class _OwnerBillingPageState extends ConsumerState<OwnerBillingPage> {
  bool _busy = false;

  OwnerBillingRepository get _repo => ref.read(ownerBillingRepositoryProvider);

  /// Runs one command, reports it and reloads the overview.
  Future<Map<String, Object?>?> _run(Future<Map<String, Object?>> Function() call) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final result = await call();
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionDone)));
      return result;
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionFailed(error.message))));
      return null;
    } finally {
      ref.invalidate(ownerBillingProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, String>?> _ask(String title, List<_Field> fields, {String? message, String? confirm}) =>
      showDialog<Map<String, String>>(
        context: context,
        builder: (context) => _FormDialog(title: title, fields: fields, message: message, confirm: confirm),
      );

  // ---------------------------------------------------------------- accounts

  Future<void> _changePlan(Map<String, Object?> account, List<Map<String, Object?>> plans, String lang) async {
    final l = AppLocalizations.of(context);
    final values = await _ask(account.text('organization'), [
      _Field('plan', l.app_ownerBillingPlan,
          kind: _Kind.choice,
          initial: account.text('plan'),
          options: {for (final plan in plans) plan.text('code'): _planName(plan, lang)}),
      _Field('seats', l.app_ownerBillingSeatsField, kind: _Kind.integer, initial: account.text('licensed_seats')),
    ]);
    if (values == null) return;
    await _run(() => _repo.updateAccount(account.text('organization_id'),
        planCode: values['plan'] == account.text('plan') ? null : values['plan'],
        seats: int.parse(values['seats']!)));
  }

  Future<void> _toggleAccount(Map<String, Object?> account) async {
    final l = AppLocalizations.of(context);
    final suspended = account.text('status') == 'suspended';
    final label = suspended ? l.app_ownerActionRestore : l.app_ownerActionSuspend;
    final values = await _ask(label, const [], message: l.app_ownerConfirm(label, account.text('organization')), confirm: label);
    if (values == null) return;
    await _run(() => _repo.updateAccount(account.text('organization_id'), action: suspended ? 'restore' : 'suspend'));
  }

  Future<void> _credit(Map<String, Object?> account) async {
    final l = AppLocalizations.of(context);
    final values = await _ask(l.app_ownerBillingCredit, [
      _Field('amount', l.app_ownerBillingAmountMinor, kind: _Kind.integer),
      _Field('description', l.app_ownerBillingDescription),
    ], message: account.text('organization'));
    if (values == null) return;
    await _run(() => _repo.creditWallet(account.text('organization_id'), int.parse(values['amount']!), values['description']!));
  }

  Future<void> _usage(Map<String, Object?> account) async {
    final l = AppLocalizations.of(context);
    final values = await _ask(l.app_ownerBillingUsage, [
      _Field('metric', l.app_ownerBillingMetric, pattern: RegExp(r'^[a-z0-9][a-z0-9._:-]*$')),
      _Field('quantity', l.app_ownerBillingQuantity, kind: _Kind.integer),
    ], message: account.text('organization'));
    if (values == null) return;
    await _run(() => _repo.recordUsage(account.text('organization_id'), values['metric']!, int.parse(values['quantity']!)));
  }

  Future<void> _issueLicense(Map<String, Object?> account) async {
    final l = AppLocalizations.of(context);
    final values = await _ask(l.app_ownerBillingIssueLicense, [
      _Field('seats', l.app_ownerBillingSeatsField, kind: _Kind.integer, initial: account.text('licensed_seats')),
      _Field('expires', l.app_ownerBillingExpires, kind: _Kind.date, optional: true),
    ], message: account.text('organization'));
    if (values == null) return;
    final expires = values['expires']!.isEmpty ? null : DateTime.parse(values['expires']!);
    final result = await _run(() => _repo.issueLicense(account.text('organization_id'), int.parse(values['seats']!), expiresAt: expires));
    final key = result?.text('license_key') ?? '';
    if (key.isEmpty || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.app_ownerBillingLicenseKey),
        content: SelectableText(key, key: const Key('billing-license-key')),
        actions: [
          TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: key)), child: Text(l.app_ownerBillingCopy)),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).okButtonLabel)),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- payments

  Future<void> _settle(Map<String, Object?> tx, bool succeeded) async {
    final l = AppLocalizations.of(context);
    final values = await _ask(succeeded ? l.app_ownerBillingSettle : l.app_ownerBillingFail, [
      _Field('reference', l.app_ownerBillingReference, optional: true),
      _Field('note', l.app_ownerBillingNote, optional: true),
    ], message: ownerMoney(tx.integer('amount_minor'), tx.text('currency')));
    if (values == null) return;
    await _run(() => _repo.settle(tx.text('id'),
        succeeded: succeeded,
        reference: values['reference']!.isEmpty ? null : values['reference'],
        note: values['note']!.isEmpty ? null : values['note']));
  }

  Future<void> _refund(Map<String, Object?> tx) async {
    final l = AppLocalizations.of(context);
    final max = tx.integer('amount_minor');
    final values = await _ask(l.app_ownerBillingRefund, [
      _Field('amount', l.app_ownerBillingAmountMinor, kind: _Kind.integer, initial: '$max', max: max),
      _Field('reason', l.app_ownerReason, minLength: 2),
    ], message: ownerMoney(max, tx.text('currency')));
    if (values == null) return;
    await _run(() => _repo.refund(tx.text('id'), int.parse(values['amount']!), values['reason']!));
  }

  // ------------------------------------------------------- coupons and taxes

  Future<void> _newCoupon() async {
    final l = AppLocalizations.of(context);
    final values = await _ask(l.app_ownerBillingNewCoupon, [
      _Field('code', l.app_ownerBillingCode),
      _Field('type', l.app_ownerBillingDiscountType,
          kind: _Kind.choice,
          initial: 'percent',
          options: {'percent': l.app_ownerBillingPercent, 'fixed': l.app_ownerBillingFixed}),
      _Field('value', l.app_ownerBillingValue, kind: _Kind.decimal),
      _Field('currency', l.app_ownerBillingCurrency, optional: true, pattern: RegExp(r'^[A-Za-z]{3}$')),
      _Field('max', l.app_ownerBillingMaxRedemptions, kind: _Kind.integer, optional: true),
      _Field('expires', l.app_ownerBillingExpires, kind: _Kind.date, optional: true),
    ]);
    if (values == null) return;
    await _run(() => _repo.createCoupon(
          code: values['code']!,
          percent: values['type'] == 'percent',
          value: num.parse(values['value']!),
          currency: values['currency']!.isEmpty ? null : values['currency']!.toUpperCase(),
          maxRedemptions: int.tryParse(values['max']!),
          expiresAt: values['expires']!.isEmpty ? null : DateTime.parse(values['expires']!),
        ));
  }

  Future<void> _saveTax([Map<String, Object?>? current]) async {
    final l = AppLocalizations.of(context);
    final values = await _ask(l.app_ownerBillingSaveTax, [
      _Field('code', l.app_ownerBillingCode, initial: current?.text('code') ?? ''),
      _Field('country', l.app_ownerBillingCountry,
          initial: current?.text('country_code') ?? '', pattern: RegExp(r'^[A-Za-z]{2}$')),
      _Field('percentage', l.app_ownerBillingPercentage, kind: _Kind.decimal, initial: current?.text('percentage') ?? ''),
      _Field('inclusive', l.app_ownerBillingInclusive, kind: _Kind.toggle, initial: '${current?.flag('inclusive') ?? false}'),
    ]);
    if (values == null) return;
    await _run(() => _repo.saveTax(
          code: values['code']!,
          countryCode: values['country']!,
          percentage: double.parse(values['percentage']!),
          inclusive: values['inclusive'] == 'true',
        ));
  }

  // ---------------------------------------------------- licenses and stores

  Future<void> _revoke(Map<String, Object?> license) async {
    final l = AppLocalizations.of(context);
    final label = l.app_ownerActionRevoke;
    final values = await _ask(label, const [], message: l.app_ownerConfirm(label, license.text('key_prefix')), confirm: label);
    if (values == null) return;
    await _run(() => _repo.revokeLicense(license.text('id')));
  }

  Future<void> _newMapping(List<Map<String, Object?>> options) async {
    final l = AppLocalizations.of(context);
    if (options.isEmpty) return;
    final values = await _ask(l.app_ownerBillingNewMapping, [
      _Field('store', l.app_ownerBillingStore,
          kind: _Kind.choice, initial: 'app_store', options: const {'app_store': 'App Store', 'google_play': 'Google Play'}),
      _Field('price', l.app_ownerBillingPeriod, kind: _Kind.choice, initial: _optionId(options.first), options: {
        for (final option in options)
          _optionId(option):
              '${option.text('plan_code')} · ${option.text('period_code')} · ${ownerMoney(option.integer('amount_minor'), option.text('currency'))}',
      }),
      _Field('product', l.app_ownerBillingProductId),
      _Field('base', l.app_ownerBillingBasePlan, optional: true),
      _Field('offer', l.app_ownerBillingOffer, optional: true),
    ]);
    if (values == null) return;
    final [plan, period] = values['price']!.split('|');
    await _run(() => _repo.saveStoreMapping(
          store: values['store']!,
          planCode: plan,
          periodCode: period,
          productId: values['product']!,
          basePlanId: values['base']!.isEmpty ? null : values['base'],
          offerId: values['offer']!.isEmpty ? null : values['offer'],
        ));
  }

  static String _optionId(Map<String, Object?> option) => '${option.text('plan_code')}|${option.text('period_code')}';

  /// An account's plan name: the backend sends it as text or as {lang: name}.
  static String _planLabel(Map<String, Object?> account, String lang) {
    final names = account.child('plan_name');
    if (names.isNotEmpty) return names.text(lang).isNotEmpty ? names.text(lang) : names.text('en');
    return account.text('plan_name').isEmpty ? account.text('plan') : account.text('plan_name');
  }

  static String _planName(Map<String, Object?> plan, String lang) {
    final names = plan.child('name');
    final name = names.text(lang).isNotEmpty ? names.text(lang) : names.text('en');
    return name.isEmpty ? plan.text('code') : name;
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = ref.watch(ownerBillingProvider);
    final tabs = <(String, String)>[
      ('summary', l.app_ownerBillingSummary),
      ('accounts', l.app_ownerBillingAccounts),
      ('payments', l.app_ownerBillingPayments),
      ('coupons', l.app_ownerBillingCoupons),
      ('taxes', l.app_ownerBillingTaxes),
      ('wallets', l.app_ownerBillingWallets),
      ('licenses', l.app_ownerBillingLicenses),
      ('stores', l.app_ownerBillingStores),
      ('providers', l.app_ownerBillingProviders),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.app_ownerDomainBilling),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final (id, label) in tabs) Tab(key: Key('billing-tab-$id'), text: label)],
          ),
        ),
        body: data.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => ListView(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Notice(key: const Key('owner-billing-error'), text: l.app_ownerLoadError, tone: NoticeTone.error),
            ),
            Center(
              child: TextButton(onPressed: () => ref.invalidate(ownerBillingProvider), child: Text(l.app_retry)),
            ),
          ]),
          data: (overview) => TabBarView(
            key: const Key('owner-billing'),
            children: [
              _summary(context, overview),
              _accounts(context, overview),
              _payments(context, overview),
              _coupons(context, overview),
              _taxes(context, overview),
              _wallets(context, overview),
              _licenses(context, overview),
              _stores(context, overview),
              _providers(context, overview),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(List<Widget> children, {Widget? header}) => RefreshIndicator(
        onRefresh: () => ref.refresh(ownerBillingProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            ?header,
            if (children.isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text(AppLocalizations.of(context).app_ownerEmpty)),
            ...children,
          ],
        ),
      );

  Widget _heading(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );

  Widget _addButton(String key, String label, VoidCallback? onPressed) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.icon(
          key: Key(key),
          onPressed: _busy ? null : onPressed,
          icon: const Icon(Icons.add),
          label: Text(label),
        ),
      );

  Widget _row(String key, String title, String subtitle, {List<Widget> actions = const []}) => Card(
        key: Key(key),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: actions),
            ],
          ]),
        ),
      );

  Widget _action(String key, String label, VoidCallback onPressed) =>
      OutlinedButton(key: Key(key), onPressed: _busy ? null : onPressed, child: Text(label));

  String _byCurrency(Map<String, Object?> amounts, int fallback, String currency) {
    if (amounts.isEmpty) return ownerMoney(fallback, currency);
    return [for (final e in amounts.entries) ownerMoney(e.value is num ? (e.value as num).toInt() : 0, e.key)].join(' · ');
  }

  Widget _summary(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    final s = overview.child('summary');
    final currency = s.text('mrr_currency');
    final tiles = <(String, String)>[
      (l.app_ownerBillingGross, _byCurrency(s.child('gross_by_currency'), s.integer('gross_minor'), currency)),
      (l.app_ownerBillingRefunded, _byCurrency(s.child('refunded_by_currency'), s.integer('refunded_minor'), currency)),
      (l.app_ownerBillingMrr, _byCurrency(s.child('mrr_by_currency'), s.integer('mrr_minor'), currency)),
      (l.app_ownerBillingActiveSubs, '${s.integer('active_subscriptions')}'),
      (l.app_ownerBillingTrialing, '${s.integer('trialing_subscriptions')}'),
      (l.app_ownerBillingPastDue, '${s.integer('past_due_subscriptions')}'),
      (l.app_ownerBillingOpenInvoices, '${s.integer('open_invoices')}'),
      (l.app_ownerBillingSucceeded, '${s.integer('successful_transactions')}'),
      (l.app_ownerBillingFailed, '${s.integer('failed_transactions')}'),
      (l.app_ownerBillingActiveAccounts, '${s.integer('active_accounts')}'),
      (l.app_ownerBillingWalletTotal, ownerMoney(s.integer('wallet_balance_minor'), currency)),
      (l.app_ownerBillingUsageTotal, ownerMoney(s.integer('usage_charge_minor'), currency)),
    ];
    return _list([
      for (final (label, value) in tiles)
        Card(child: ListTile(title: Text(label), trailing: Text(value, style: Theme.of(context).textTheme.titleMedium))),
    ]);
  }

  Widget _accounts(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final plans = overview.child('catalog').rows('plans');
    return _list([
      for (final account in overview.rows('accounts'))
        _row(
          'billing-account-${account.text('organization_id')}',
          account.text('organization'),
          [
            account.text('status'),
            _planLabel(account, lang),
            l.app_ownerBillingSeats(account.integer('active_seats'), account.integer('licensed_seats')),
            if (account.flag('protected')) l.app_ownerBillingProtected,
          ].where((s) => s.isNotEmpty).join(' · '),
          actions: [
            _action('billing-plan-${account.text('organization_id')}', l.app_ownerBillingPlan,
                () => _changePlan(account, plans, lang)),
            if (!account.flag('protected') || account.text('status') == 'suspended')
              _action(
                'billing-toggle-${account.text('organization_id')}',
                account.text('status') == 'suspended' ? l.app_ownerActionRestore : l.app_ownerActionSuspend,
                () => _toggleAccount(account),
              ),
            _action('billing-credit-${account.text('organization_id')}', l.app_ownerBillingCredit, () => _credit(account)),
            _action('billing-usage-${account.text('organization_id')}', l.app_ownerBillingUsage, () => _usage(account)),
            _action('billing-license-${account.text('organization_id')}', l.app_ownerBillingIssueLicense,
                () => _issueLicense(account)),
          ],
        ),
    ]);
  }

  Widget _payments(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    const manual = {'manual', 'bank_transfer', 'internal'};
    return _list([
      _heading(context, l.app_ownerBillingTransactions),
      for (final tx in overview.rows('transactions'))
        _row(
          'billing-tx-${tx.text('id')}',
          '${ownerMoney(tx.integer('amount_minor'), tx.text('currency'))} · ${tx.text('type')}',
          [tx.text('provider'), tx.text('status'), _date(tx.text('created_at'))].join(' · '),
          actions: [
            if (tx.text('status') == 'pending' && manual.contains(tx.text('provider'))) ...[
              _action('billing-settle-${tx.text('id')}', l.app_ownerBillingSettle, () => _settle(tx, true)),
              _action('billing-fail-${tx.text('id')}', l.app_ownerBillingFail, () => _settle(tx, false)),
            ],
            if (const {'succeeded', 'partially_refunded'}.contains(tx.text('status')))
              _action('billing-refund-${tx.text('id')}', l.app_ownerBillingRefund, () => _refund(tx)),
          ],
        ),
      _heading(context, l.app_ownerBillingInvoices),
      for (final invoice in overview.rows('invoices'))
        _row(
          'billing-invoice-${invoice.text('id')}',
          '${invoice.text('number')} · ${ownerMoney(invoice.integer('total_minor'), invoice.text('currency'))}',
          [
            invoice.text('provider'),
            invoice.text('status'),
            l.app_ownerBillingInvoiceBreakdown(
              ownerMoney(invoice.integer('discount_minor'), invoice.text('currency')),
              ownerMoney(invoice.integer('amount_paid_minor'), invoice.text('currency')),
              ownerMoney(invoice.integer('amount_refunded_minor'), invoice.text('currency')),
              ownerMoney(invoice.integer('tax_minor'), invoice.text('currency')),
            ),
          ].join(' · '),
        ),
      _heading(context, l.app_ownerBillingRefunds),
      for (final refund in overview.rows('refunds'))
        _row(
          'billing-refund-row-${refund.text('id')}',
          ownerMoney(refund.integer('amount_minor'), refund.text('currency')),
          [refund.text('provider'), refund.text('status'), refund.text('reason'), _date(refund.text('created_at'))].join(' · '),
        ),
    ]);
  }

  Widget _coupons(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    return _list(
      header: _addButton('billing-new-coupon', l.app_ownerBillingNewCoupon, _newCoupon),
      [
        for (final coupon in overview.rows('coupons'))
          _row(
            'billing-coupon-${coupon.text('id')}',
            coupon.text('code'),
            [
              coupon.text('type') == 'percent'
                  ? '${coupon.text('percent_off')}%'
                  : ownerMoney(coupon.integer('amount_off_minor'), coupon.text('currency')),
              l.app_ownerBillingRedeemed(coupon.integer('redeemed_count')),
              if (coupon.text('max_redemptions').isNotEmpty) '/ ${coupon.text('max_redemptions')}',
              if (coupon.text('expires_at').isNotEmpty) _date(coupon.text('expires_at')),
              coupon.flag('active') ? l.app_ownerBillingActive : l.app_ownerBillingInactive,
            ].join(' · '),
          ),
      ],
    );
  }

  Widget _taxes(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    return _list(
      header: _addButton('billing-new-tax', l.app_ownerBillingSaveTax, _saveTax),
      [
        for (final tax in overview.rows('tax_rates'))
          _row(
            'billing-tax-${tax.text('id')}',
            '${tax.text('code')} · ${tax.text('country_code')}',
            [
              '${tax.text('percentage')}%',
              if (tax.flag('inclusive')) l.app_ownerBillingInclusive,
              tax.flag('active') ? l.app_ownerBillingActive : l.app_ownerBillingInactive,
            ].join(' · '),
            actions: [_action('billing-edit-tax-${tax.text('id')}', l.app_ownerBillingEdit, () => _saveTax(tax))],
          ),
      ],
    );
  }

  Widget _wallets(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    return _list([
      for (final wallet in overview.rows('wallets'))
        _row(
          'billing-wallet-${wallet.text('id')}',
          wallet.text('organization'),
          '${ownerMoney(wallet.integer('balance_minor'), wallet.text('currency'))} · ${wallet.text('status')}',
        ),
      _heading(context, l.app_ownerBillingUsageHeading),
      for (final usage in overview.rows('usage'))
        _row(
          'billing-usage-row-${usage.text('id')}',
          '${usage.text('metric')} · ${usage.text('quantity')}',
          [
            usage.text('organization_id'),
            ownerMoney(usage.integer('charge_minor'), usage.text('currency')),
            _date(usage.text('period_start')),
          ].where((s) => s.isNotEmpty).join(' · '),
        ),
    ]);
  }

  Widget _licenses(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    final names = {for (final a in overview.rows('accounts')) a.text('organization_id'): a.text('organization')};
    return _list([
      for (final license in overview.rows('licenses'))
        _row(
          'billing-license-row-${license.text('id')}',
          '${license.text('key_prefix')}…',
          [
            names[license.text('organization_id')] ?? license.text('organization_id'),
            license.text('status'),
            l.app_ownerBillingSeatsCount(license.integer('seats')),
            if (license.text('expires_at').isNotEmpty) _date(license.text('expires_at')),
          ].join(' · '),
          actions: [
            if (license.text('status') == 'active')
              _action('billing-revoke-${license.text('id')}', l.app_ownerActionRevoke, () => _revoke(license)),
          ],
        ),
    ]);
  }

  Widget _stores(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    final stores = overview.child('mobile_stores');
    final readiness = stores.child('readiness');
    return _list(
      header: _addButton('billing-new-mapping', l.app_ownerBillingNewMapping,
          () => _newMapping(stores.rows('catalog_options'))),
      [
        _heading(context, l.app_ownerBillingReadiness),
        for (final entry in readiness.entries)
          _row(
            'billing-store-${entry.key}',
            entry.key == 'app_store' ? 'App Store' : (entry.key == 'google_play' ? 'Google Play' : entry.key),
            [
              for (final e in (entry.value is Map ? (entry.value as Map).cast<String, Object?>() : const <String, Object?>{}).entries)
                if (e.value is! Map && e.value is! List) '${e.key}: ${e.value}',
            ].join(' · '),
          ),
        for (final diagnostic in stores.rows('diagnostics'))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Notice(
              text: diagnostic.text('message'),
              tone: diagnostic.text('severity') == 'error' ? NoticeTone.error : NoticeTone.info,
            ),
          ),
        _heading(context, l.app_ownerBillingMappings),
        for (final mapping in stores.rows('mappings'))
          _row(
            'billing-mapping-${mapping.text('id')}',
            mapping.text('product_id'),
            [
              mapping.text('store'),
              '${mapping.text('plan_code')} · ${mapping.text('period_code')}',
              if (mapping.text('base_plan_id').isNotEmpty) mapping.text('base_plan_id'),
              if (mapping.text('offer_id').isNotEmpty) mapping.text('offer_id'),
              mapping.text('status'),
            ].join(' · '),
            actions: [
              _action(
                'billing-mapping-toggle-${mapping.text('id')}',
                mapping.text('status') == 'active' ? l.app_ownerBillingDisable : l.app_ownerBillingEnable,
                () => _run(() => _repo.setStoreMappingActive(mapping.text('id'), mapping.text('status') != 'active')),
              ),
            ],
          ),
      ],
    );
  }

  Widget _providers(BuildContext context, Map<String, Object?> overview) {
    final l = AppLocalizations.of(context);
    return _list([
      for (final provider in overview.rows('providers'))
        _row(
          'billing-provider-${provider.text('id')}',
          provider.text('id'),
          [
            provider.flag('configured') ? l.app_ownerBillingConfigured : l.app_ownerBillingNotConfigured,
            provider.text('mode'),
          ].where((s) => s.isNotEmpty).join(' · '),
          actions: [
            if (provider.flag('configured'))
              _action('billing-reconcile-${provider.text('id')}', l.app_ownerBillingReconcile,
                  () => _run(() => _repo.reconcile(provider.text('id')))),
          ],
        ),
      _heading(context, l.app_ownerBillingRuns),
      for (final run in overview.rows('reconciliation_runs'))
        _row(
          'billing-run-${run.text('id')}',
          '${run.text('provider')} · ${run.text('status')}',
          [
            _date(run.text('created_at')),
            for (final e in run.child('summary').entries) '${e.key}: ${e.value}',
          ].join(' · '),
        ),
      _heading(context, l.app_ownerBillingWebhooks),
      for (final hook in overview.rows('webhooks'))
        _row(
          'billing-webhook-${hook.text('id')}',
          hook.text('event_type'),
          [hook.text('provider'), hook.text('status'), _date(hook.text('created_at'))].join(' · '),
        ),
    ]);
  }

  static String _date(String iso) {
    final value = DateTime.tryParse(iso);
    if (value == null) return iso;
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}

enum _Kind { text, integer, decimal, date, toggle, choice }

@immutable
class _Field {
  const _Field(
    this.id,
    this.label, {
    this.kind = _Kind.text,
    this.optional = false,
    this.initial = '',
    this.options = const {},
    this.pattern,
    this.max,
    this.minLength = 1,
  });
  final String id;
  final String label;
  final _Kind kind;
  final bool optional;
  final String initial;
  final Map<String, String> options;
  final RegExp? pattern;
  final int? max;
  final int minLength;
}

/// One owner command's form; it returns every field's text, or null when cancelled.
class _FormDialog extends StatefulWidget {
  const _FormDialog({required this.title, required this.fields, this.message, this.confirm});
  final String title;
  final List<_Field> fields;
  final String? message;
  final String? confirm;

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<_FormDialog> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _text = {
    for (final f in widget.fields)
      if (f.kind != _Kind.toggle && f.kind != _Kind.choice) f.id: TextEditingController(text: f.initial),
  };
  late final Map<String, String> _picked = {
    for (final f in widget.fields)
      if (f.kind == _Kind.toggle) f.id: f.initial == 'true' ? 'true' : 'false',
    for (final f in widget.fields)
      if (f.kind == _Kind.choice) f.id: f.options.containsKey(f.initial) ? f.initial : f.options.keys.first,
  };

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _validate(_Field field, String? raw, AppLocalizations l) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return field.optional ? null : l.app_ownerBillingRequired;
    final ok = switch (field.kind) {
      _Kind.integer => (int.tryParse(value) ?? 0) > 0 && (field.max == null || int.parse(value) <= field.max!),
      _Kind.decimal => (double.tryParse(value) ?? -1) >= 0,
      _Kind.date => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) && DateTime.tryParse(value) != null,
      _ => value.length >= field.minLength && (field.pattern?.hasMatch(value) ?? true),
    };
    return ok ? null : l.app_ownerBillingInvalid;
  }

  Widget _input(_Field field, AppLocalizations l) {
    final key = Key('billing-field-${field.id}');
    switch (field.kind) {
      case _Kind.toggle:
        return SwitchListTile(
          key: key,
          contentPadding: EdgeInsets.zero,
          title: Text(field.label),
          value: _picked[field.id] == 'true',
          onChanged: (on) => setState(() => _picked[field.id] = '$on'),
        );
      case _Kind.choice:
        return DropdownButtonFormField<String>(
          key: key,
          initialValue: _picked[field.id],
          isExpanded: true,
          decoration: InputDecoration(labelText: field.label),
          items: [
            for (final e in field.options.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => _picked[field.id] = value ?? _picked[field.id]!),
        );
      case _Kind.text || _Kind.integer || _Kind.decimal || _Kind.date:
        return TextFormField(
          key: key,
          controller: _text[field.id],
          keyboardType: switch (field.kind) {
            _Kind.integer => TextInputType.number,
            _Kind.decimal => const TextInputType.numberWithOptions(decimal: true),
            _Kind.date => TextInputType.datetime,
            _ => TextInputType.text,
          },
          decoration: InputDecoration(labelText: field.label, hintText: field.kind == _Kind.date ? 'YYYY-MM-DD' : null),
          validator: (value) => _validate(field, value, l),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (widget.message != null) Text(widget.message!),
            for (final field in widget.fields) ...[const SizedBox(height: 8), _input(field, l)],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        FilledButton(
          key: const Key('billing-submit'),
          onPressed: () {
            if (!(_form.currentState?.validate() ?? false)) return;
            Navigator.pop(context, {
              for (final e in _text.entries) e.key: e.value.text.trim(),
              ..._picked,
            });
          },
          child: Text(widget.confirm ?? l.app_ownerBillingSave),
        ),
      ],
    );
  }
}
