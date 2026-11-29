import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../widgets/notice.dart';
import 'owner_billing.dart';
import 'owner_ops.dart';

/// Shared loading/error/refresh frame for the owner operations screens.
Widget _frame<T>(
  BuildContext context,
  AsyncValue<T> value,
  Future<void> Function() onRefresh,
  Widget Function(T data) builder,
) {
  final l = AppLocalizations.of(context);
  return value.when(
    loading: () => const Center(child: CircularProgressIndicator()),
    error: (_, _) => ListView(children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Notice(key: const Key('owner-ops-error'), text: l.app_ownerLoadError, tone: NoticeTone.error),
      ),
      Center(child: TextButton(onPressed: onRefresh, child: Text(l.app_retry))),
    ]),
    data: (data) => RefreshIndicator(onRefresh: onRefresh, child: builder(data)),
  );
}

Future<bool> _confirm(BuildContext context, String message, String action) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        FilledButton(key: const Key('owner-ops-confirm'), onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  );
  return ok ?? false;
}

/// Runs a command with the usual "Done." / failure message.
Future<T?> _command<T>(BuildContext context, Future<T> Function() call) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final result = await call();
    messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionDone)));
    return result;
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionFailed(error.message))));
    return null;
  }
}

String _statusLabel(AppLocalizations l, String status) => switch (status) {
      'open' => l.app_ownerSupportOpen,
      'in_progress' => l.app_ownerSupportInProgress,
      'waiting_user' => l.app_ownerSupportWaitingUser,
      'resolved' => l.app_ownerSupportResolved,
      'closed' => l.app_ownerSupportClosed,
      'suspended' => l.app_ownerSupportSuspended,
      'cancelled' => l.app_ownerSupportCancelled,
      _ => status,
    };

// ------------------------------------------------------------- support desk

/// The owner's support inbox (web `/owner/support`).
class OwnerSupportPage extends ConsumerWidget {
  const OwnerSupportPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.app_ownerDomainSupport)),
      body: _frame(
        context,
        ref.watch(ownerSupportProvider),
        () => ref.refresh(ownerSupportProvider.future),
        (requests) => ListView(
          key: const Key('owner-support'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            if (requests.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(l.app_ownerEmpty)),
            for (final request in requests)
              Card(
                child: ListTile(
                  key: Key('support-${request.text('id')}'),
                  title: Text(request.text('subject')),
                  subtitle: Text([
                    _statusLabel(l, request.text('status')),
                    request.text('priority'),
                    request.text('category'),
                    ownerDate(request.text('last_message_at')),
                  ].where((s) => s.isNotEmpty).join(' · ')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/owner/support/${Uri.encodeComponent(request.text('id'))}'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One support conversation: the messages, a reply (to the requester or an
/// internal note), the status commands and deletion.
class OwnerSupportRequestPage extends ConsumerStatefulWidget {
  const OwnerSupportRequestPage({super.key, required this.requestId});
  final String requestId;

  @override
  ConsumerState<OwnerSupportRequestPage> createState() => _OwnerSupportRequestPageState();
}

class _OwnerSupportRequestPageState extends ConsumerState<OwnerSupportRequestPage> {
  final _reply = TextEditingController();
  bool _internal = false;
  bool _busy = false;

  static const _statuses = ['in_progress', 'waiting_user', 'resolved', 'closed', 'suspended', 'cancelled'];

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  OwnerOpsRepository get _repo => ref.read(ownerOpsRepositoryProvider);

  Future<void> _run(Future<Object?> Function() call) async {
    setState(() => _busy = true);
    final done = await _command(context, call);
    ref
      ..invalidate(ownerSupportRequestProvider(widget.requestId))
      ..invalidate(ownerSupportProvider);
    if (!mounted) return;
    setState(() => _busy = false);
    if (done != null && call == _sendReply) _reply.clear();
  }

  Future<Object?> _sendReply() => _repo.reply(widget.requestId, _reply.text.trim(), internal: _internal);

  Future<void> _delete(String subject) async {
    final l = AppLocalizations.of(context);
    if (!await _confirm(context, l.app_ownerConfirm(l.app_ownerSupportDelete, subject), l.app_ownerSupportDelete)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final done = await _command(context, () => _repo.deleteSupportRequest(widget.requestId));
    ref.invalidate(ownerSupportProvider);
    if (!mounted) return;
    setState(() => _busy = false);
    if (done != null) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final value = ref.watch(ownerSupportRequestProvider(widget.requestId));
    return Scaffold(
      appBar: AppBar(title: Text(value.value?.text('subject') ?? l.app_ownerDomainSupport)),
      body: _frame(
        context,
        value,
        () => ref.refresh(ownerSupportRequestProvider(widget.requestId).future),
        (request) => ListView(
          key: const Key('owner-support-request'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            Text(
              [
                _statusLabel(l, request.text('status')),
                request.text('priority'),
                request.text('category'),
                ownerDate(request.text('created_at')),
              ].where((s) => s.isNotEmpty).join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            for (final message in request.rows('messages'))
              Card(
                color: message.text('visibility') == 'internal' ? Theme.of(context).colorScheme.surfaceContainerHighest : null,
                child: ListTile(
                  title: Text(message.text('message')),
                  subtitle: Text([
                    if (message.text('visibility') == 'internal') l.app_ownerSupportInternal,
                    ownerDate(message.text('created_at')),
                  ].join(' · ')),
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('support-reply'),
              controller: _reply,
              minLines: 2,
              maxLines: 6,
              maxLength: 10000,
              decoration: InputDecoration(labelText: l.app_ownerSupportReply),
            ),
            SwitchListTile(
              key: const Key('support-internal'),
              contentPadding: EdgeInsets.zero,
              title: Text(l.app_ownerSupportInternal),
              subtitle: Text(l.app_ownerSupportInternalHint),
              value: _internal,
              onChanged: (on) => setState(() => _internal = on),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(
                key: const Key('support-send'),
                onPressed: _busy ? null : () => _reply.text.trim().isEmpty ? null : _run(_sendReply),
                child: Text(l.app_ownerSupportSend),
              ),
            ),
            const Divider(height: 32),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final status in _statuses)
                if (status != request.text('status'))
                  OutlinedButton(
                    key: Key('support-status-$status'),
                    onPressed: _busy ? null : () => _run(() => _repo.setSupportStatus(widget.requestId, status)),
                    child: Text(_statusLabel(l, status)),
                  ),
              TextButton.icon(
                key: const Key('support-delete'),
                onPressed: _busy ? null : () => _delete(request.text('subject')),
                icon: const Icon(Icons.delete_outline),
                label: Text(l.app_ownerSupportDelete),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------- communications

/// Channel readiness, the delivery queue with retries, and the owner Telegram
/// bot's one-time authentication (web `/owner/communications`).
class OwnerCommunicationsPage extends ConsumerStatefulWidget {
  const OwnerCommunicationsPage({super.key});

  @override
  ConsumerState<OwnerCommunicationsPage> createState() => _OwnerCommunicationsPageState();
}

class _OwnerCommunicationsPageState extends ConsumerState<OwnerCommunicationsPage> {
  bool _busy = false;
  String? _code;

  OwnerOpsRepository get _repo => ref.read(ownerOpsRepositoryProvider);

  Future<T?> _run<T>(Future<T> Function() call) async {
    setState(() => _busy = true);
    final result = await _command(context, call);
    ref.invalidate(ownerCommunicationsProvider);
    if (mounted) setState(() => _busy = false);
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.app_ownerDomainDelivery)),
      body: _frame(
        context,
        ref.watch(ownerCommunicationsProvider),
        () => ref.refresh(ownerCommunicationsProvider.future),
        (data) {
          final byStatus = data.overview.child('by_status');
          final telegram = data.telegram;
          return ListView(
            key: const Key('owner-communications'),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
            children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in byStatus.entries) Chip(label: Text('${e.key}: ${e.value}')),
              ]),
              _heading(context, l.app_ownerCommsChannels),
              for (final channel in data.overview.rows('readiness'))
                Card(
                  child: ListTile(
                    key: Key('channel-${channel.text('id')}'),
                    leading: Icon(channel.flag('ready') ? Icons.check_circle_outline : Icons.error_outline),
                    title: Text(channel.text('name')),
                    subtitle: Text(channel.text('reason')),
                    trailing: Text(channel.flag('ready') ? l.app_ownerBillingConfigured : l.app_ownerBillingNotConfigured),
                  ),
                ),
              _heading(context, l.app_ownerCommsTelegram),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(telegram.flag('session_active')
                        ? l.app_ownerCommsTelegramActive(ownerDate(telegram.text('session_expires_at')))
                        : l.app_ownerCommsTelegramInactive),
                    if (_code != null) ...[
                      const SizedBox(height: 12),
                      SelectableText('/auth $_code',
                          key: const Key('telegram-code'), style: Theme.of(context).textTheme.headlineSmall),
                      const SizedBox(height: 4),
                      Text(l.app_ownerCommsTelegramHint),
                      TextButton.icon(
                        onPressed: () => Clipboard.setData(ClipboardData(text: '/auth $_code')),
                        icon: const Icon(Icons.copy),
                        label: Text(l.app_ownerBillingCopy),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      FilledButton(
                        key: const Key('telegram-challenge'),
                        onPressed: _busy
                            ? null
                            : () async {
                                final challenge = await _run(_repo.telegramChallenge);
                                if (challenge != null && mounted) setState(() => _code = challenge.text('code'));
                              },
                        child: Text(l.app_ownerCommsTelegramCode),
                      ),
                      if (telegram.flag('session_active'))
                        OutlinedButton(
                          key: const Key('telegram-revoke'),
                          onPressed: _busy
                              ? null
                              : () async {
                                  if (!await _confirm(context, l.app_ownerCommsTelegramRevoke, l.app_ownerActionRevoke)) return;
                                  if (!mounted) return;
                                  await _run(_repo.revokeTelegramSession);
                                },
                          child: Text(l.app_ownerCommsTelegramRevoke),
                        ),
                    ]),
                  ]),
                ),
              ),
              _heading(context, l.app_ownerCommsDeliveries),
              if (data.deliveries.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(l.app_ownerEmpty)),
              for (final delivery in data.deliveries)
                Card(
                  child: ListTile(
                    key: Key('delivery-${delivery.text('id')}'),
                    title: Text('${delivery.text('channel')} · ${delivery.text('status')}'),
                    subtitle: Text([
                      l.app_ownerCommsAttempts(delivery.integer('attempt_count'), delivery.integer('max_attempts')),
                      if (delivery.text('error_code').isNotEmpty) delivery.text('error_code'),
                      ownerDate(delivery.text('updated_at')),
                    ].join(' · ')),
                    trailing: const {'dead_letter', 'failed', 'unconfigured'}.contains(delivery.text('status'))
                        ? IconButton(
                            key: Key('delivery-retry-${delivery.text('id')}'),
                            tooltip: l.app_ownerCommsRetry,
                            onPressed: _busy ? null : () => _run(() => _repo.retryDelivery(delivery.text('id'))),
                            icon: const Icon(Icons.replay),
                          )
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

Widget _heading(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );

// --------------------------------------------------------- notification rules

/// Which platform events notify whom, and on which channels (web
/// `/owner/notification-runtime`); each rule can be switched on or off.
class OwnerNotificationRulesPage extends ConsumerStatefulWidget {
  const OwnerNotificationRulesPage({super.key});

  @override
  ConsumerState<OwnerNotificationRulesPage> createState() => _OwnerNotificationRulesPageState();
}

class _OwnerNotificationRulesPageState extends ConsumerState<OwnerNotificationRulesPage> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.app_ownerDomainNotificationRules)),
      body: _frame(
        context,
        ref.watch(ownerNotificationRulesProvider),
        () => ref.refresh(ownerNotificationRulesProvider.future),
        (rules) => ListView(
          key: const Key('owner-notification-rules'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            if (rules.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(l.app_ownerEmpty)),
            for (final rule in rules)
              Card(
                child: SwitchListTile(
                  key: Key('rule-${rule.text('id')}'),
                  title: Text(rule.text('name')),
                  subtitle: Text([
                    rule.text('event'),
                    rule.text('audience'),
                    rule.text('severity'),
                    [for (final c in (rule['channels'] is List ? rule['channels'] as List : const [])) '$c'].join(', '),
                  ].where((s) => s.isNotEmpty).join(' · ')),
                  value: rule.flag('enabled'),
                  onChanged: _busy
                      ? null
                      : (on) async {
                          setState(() => _busy = true);
                          await _command(context, () => ref.read(ownerOpsRepositoryProvider).setRuleEnabled(rule.text('id'), on));
                          ref.invalidate(ownerNotificationRulesProvider);
                          if (mounted) setState(() => _busy = false);
                        },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
