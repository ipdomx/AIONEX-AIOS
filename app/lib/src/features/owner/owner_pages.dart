import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/auth/models.dart';
import '../../widgets/brand_header.dart';
import '../../widgets/notice.dart';
import 'owner_resources.dart';
import 'owner_session.dart';

/// Owner mode's front door: Cloudflare Access first, then the owner account,
/// then the console. Reached from a long press on the logo of the sign-in screen.
class OwnerGatePage extends ConsumerWidget {
  const OwnerGatePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final state = ref.watch(ownerProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.app_ownerConsoleTitle),
        actions: [
          if (state.value is OwnerSignedIn)
            IconButton(
              key: const Key('owner-sign-out'),
              tooltip: l.app_ownerSignOut,
              icon: const Icon(Icons.logout),
              onPressed: () => ref.read(ownerProvider.notifier).signOut(),
            ),
        ],
      ),
      body: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _AccessStep(error: error),
        data: (value) => switch (value) {
          OwnerNeedsAccess() => const _AccessStep(),
          OwnerNeedsSignIn() => const _OwnerSignIn(),
          OwnerSignedIn(:final owner) => OwnerHome(owner: owner),
        },
      ),
    );
  }
}

class _AccessStep extends ConsumerStatefulWidget {
  const _AccessStep({this.error});
  final Object? error;

  @override
  ConsumerState<_AccessStep> createState() => _AccessStepState();
}

class _AccessStepState extends ConsumerState<_AccessStep> {
  bool _waiting = false;
  bool _failed = false;

  Future<void> _go() async {
    setState(() {
      _waiting = true;
      _failed = false;
    });
    try {
      await ref.read(ownerProvider.notifier).signInToAccess();
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _waiting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return FormColumn(children: [
      const Center(child: BrandMark(size: 72)),
      const SizedBox(height: 20),
      Text(l.app_ownerAccessIntro, textAlign: TextAlign.center),
      const SizedBox(height: 24),
      FilledButton.icon(
        key: const Key('owner-access'),
        onPressed: _waiting ? null : _go,
        icon: const Icon(Icons.shield_outlined),
        label: Text(l.app_ownerAccessButton),
      ),
      if (_waiting) ...[
        const SizedBox(height: 16),
        Text(l.app_ownerAccessWaiting, key: const Key('owner-access-waiting'), textAlign: TextAlign.center),
      ],
      if (_failed || widget.error != null) ...[
        const SizedBox(height: 16),
        Notice(key: const Key('owner-access-failed'), text: l.app_ownerAccessFailed, tone: NoticeTone.error),
      ],
    ]);
  }
}

class _OwnerSignIn extends ConsumerStatefulWidget {
  const _OwnerSignIn();

  @override
  ConsumerState<_OwnerSignIn> createState() => _OwnerSignInState();
}

class _OwnerSignInState extends ConsumerState<_OwnerSignIn> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  MfaChallenge? _challenge;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final owner = ref.read(ownerProvider.notifier);
    try {
      if (_challenge case final challenge?) {
        await owner.verifyMfa(challenge, _code.text.trim());
      } else {
        final outcome = await owner.signIn(_email.text, _password.text);
        if (outcome is LoginNeedsMfa && mounted) setState(() => _challenge = outcome.challenge);
      }
    } on NotOwnerException {
      if (mounted) setState(() => _error = l.app_ownerNotOwner);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) setState(() => _error = l.app_ownerLoadError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final mfa = _challenge != null;
    return FormColumn(children: [
      const Center(child: BrandMark(size: 64)),
      const SizedBox(height: 16),
      Text(l.app_ownerSignInIntro, textAlign: TextAlign.center),
      const SizedBox(height: 20),
      if (!mfa) ...[
        TextField(
          key: const Key('owner-email'),
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.username],
          decoration: InputDecoration(labelText: l.auth_email),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('owner-password'),
          controller: _password,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: InputDecoration(labelText: l.auth_password),
        ),
      ] else
        TextField(
          key: const Key('owner-mfa'),
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(labelText: l.auth_mfaCode),
        ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('owner-sign-in'),
        onPressed: _busy ? null : _submit,
        child: Text(mfa ? l.auth_verifyMfa : l.auth_signIn),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Notice(key: const Key('owner-sign-in-error'), text: _error!, tone: NoticeTone.error),
      ],
    ]);
  }
}

/// The console's sections, with a search box since there are many.
class OwnerHome extends StatefulWidget {
  const OwnerHome({super.key, required this.owner});
  final AppUser owner;

  @override
  State<OwnerHome> createState() => _OwnerHomeState();
}

class _OwnerHomeState extends State<OwnerHome> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final needle = _query.toLowerCase();
    final domains = ownerDomains.where((d) => needle.isEmpty || d.title(l).toLowerCase().contains(needle) || d.id.contains(needle));
    return ListView(
      key: const Key('owner-home'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const BrandMark(size: 40),
          title: Text(widget.owner.name),
          subtitle: Text(widget.owner.email),
        ),
        TextField(
          key: const Key('owner-home-search'),
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l.app_ownerPanelSearch),
          onChanged: (value) => setState(() => _query = value.trim()),
        ),
        const Divider(),
        for (final domain in domains)
          ListTile(
            key: Key('owner-domain-${domain.id}'),
            leading: Icon(domain.icon),
            title: Text(domain.title(l)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(ownerDomainScreens[domain.id] ?? '/owner/r/${domain.id}'),
          ),
      ],
    );
  }
}

/// One owner resource collection: items, their fields and the allowed commands.
class OwnerResourcePage extends ConsumerStatefulWidget {
  const OwnerResourcePage({super.key, required this.domainId});
  final String domainId;

  @override
  ConsumerState<OwnerResourcePage> createState() => _OwnerResourcePageState();
}

class _OwnerResourcePageState extends ConsumerState<OwnerResourcePage> {
  bool _busy = false;
  String _query = '';

  bool _matches(OwnerItem item) {
    if (_query.isEmpty) return true;
    final needle = _query.toLowerCase();
    return item.title.toLowerCase().contains(needle) ||
        (item.status ?? '').toLowerCase().contains(needle) ||
        item.fields.any((f) => f.value.toLowerCase().contains(needle));
  }

  Future<void> _run(OwnerDomain domain, OwnerItem item, OwnerAction action) async {
    final l = AppLocalizations.of(context);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => _ConfirmAction(message: l.app_ownerConfirm(action.label(l), item.title), action: action),
    );
    if (text == null || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(ownerResourcesRepositoryProvider).act(domain.id, item.id, action.id, reason: text);
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionDone)));
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionFailed(error.message))));
    } finally {
      ref.invalidate(ownerResourcesProvider(domain.id));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final domain = ownerDomainById(widget.domainId);
    final data = ref.watch(ownerResourcesProvider(widget.domainId));
    return Scaffold(
      appBar: AppBar(title: Text(domain?.title(l) ?? widget.domainId)),
      body: domain == null
          ? Center(child: Text(l.app_ownerEmpty))
          : RefreshIndicator(
              onRefresh: () => ref.refresh(ownerResourcesProvider(widget.domainId).future),
              child: data.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, _) => ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Notice(key: const Key('owner-resources-error'), text: l.app_ownerLoadError, tone: NoticeTone.error),
                  ),
                ]),
                data: (collection) => ListView(
                  key: Key('owner-resources-${domain.id}'),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                  children: [
                    if (collection.generatedAt != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                        child: Text(
                          l.app_ownerUpdated(DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
                              .add_Hm()
                              .format(collection.generatedAt!.toLocal())),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    TextField(
                      key: const Key('owner-resources-search'),
                      decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l.app_ownerPanelSearch),
                      onChanged: (value) => setState(() => _query = value.trim()),
                    ),
                    if (collection.items.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(l.app_ownerEmpty)),
                    for (final item in collection.items.where(_matches))
                      Card(
                        key: Key('owner-item-${item.id}'),
                        child: ExpansionTile(
                          title: Text(item.title),
                          subtitle: item.status == null ? null : Text(item.status!),
                          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final field in item.fields)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Text('${field.key}: ${field.value}', style: Theme.of(context).textTheme.bodySmall),
                              ),
                            if (domain.actions.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(spacing: 8, runSpacing: 4, children: [
                                for (final action in domain.actions)
                                  OutlinedButton(
                                    key: Key('owner-action-${item.id}-${action.id}'),
                                    onPressed: _busy ? null : () => _run(domain, item, action),
                                    child: Text(action.label(l)),
                                  ),
                              ]),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Confirms a command; returns the optional reason, or null when cancelled.
class _ConfirmAction extends StatefulWidget {
  const _ConfirmAction({required this.message, required this.action});
  final String message;
  final OwnerAction action;

  @override
  State<_ConfirmAction> createState() => _ConfirmActionState();
}

class _ConfirmActionState extends State<_ConfirmAction> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.message),
        if (widget.action.asksReason) ...[
          const SizedBox(height: 12),
          TextField(key: const Key('owner-reason'), controller: _reason, decoration: InputDecoration(labelText: l.app_ownerReason)),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        FilledButton(
          key: const Key('owner-confirm'),
          onPressed: () => Navigator.pop(context, _reason.text.trim()),
          child: Text(widget.action.label(l)),
        ),
      ],
    );
  }
}
