import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../core/auth/session_controller.dart';
import '../../core/providers.dart';
import '../../widgets/notice.dart';

Map<String, Object?> _map(Object? v) => v is Map ? v.cast<String, Object?>() : const {};
List<Map<String, Object?>> _rows(Object? v) =>
    v is List ? [for (final r in v) if (r is Map) r.cast<String, Object?>()] : const [];

/// A localized value from the Owner's portal settings ({"ar": ..., "en": ...} or a plain string).
String pick(Object? value, String language) {
  if (value is String) return value;
  final text = _map(value);
  final chosen = text[language] ?? text['en'];
  return chosen is String ? chosen : (text.values.whereType<String>().firstOrNull ?? '');
}

/// The Owner's published portal settings (/portal/published), the same source the website used.
final portalConfigProvider = FutureProvider.autoDispose<Map<String, Object?>>((ref) async {
  final json = await ref.watch(apiClientProvider).getJson('/portal/published', auth: false);
  return _map(json['configuration']);
});

/// Sections the Owner configured for a page (rich-text and features), in order. Empty means "use the built-in text".
List<Map<String, Object?>> configuredSections(Map<String, Object?>? config, String page) {
  final sections = _rows(_map(_map(config?['pages'])[page])['sections'])
      .where((s) => s['enabled'] != false && (s['type'] == 'rich-text' || s['type'] == 'features'))
      .toList()
    ..sort((a, b) => ((a['order'] as num?) ?? 0).compareTo((b['order'] as num?) ?? 0));
  return sections;
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: theme.textTheme.titleMedium),
        if (body.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(body, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
        ],
      ]),
    );
  }
}

class _PortalSections extends StatelessWidget {
  const _PortalSections({super.key, required this.sections});
  final List<Map<String, Object?>> sections;

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final s in sections)
        Builder(builder: (context) {
          final c = _map(s['content']);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 20),
            if (pick(c['eyebrow'], language).isNotEmpty) Text(pick(c['eyebrow'], language), style: theme.textTheme.labelLarge),
            if (pick(c['title'], language).isNotEmpty) Text(pick(c['title'], language), style: theme.textTheme.titleLarge),
            for (final key in const ['body', 'description'])
              if (pick(c[key], language).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(pick(c[key], language), style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
                ),
            for (final item in _rows(c['items']))
              _Section(title: pick(item['title'], language), body: pick(item['copy'] ?? item['description'], language)),
          ]);
        }),
    ]);
  }
}

Scaffold _page(BuildContext context, String title, List<Widget> children, {Key? key}) => Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(key: key, padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: children),
    );

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final sections = configuredSections(ref.watch(portalConfigProvider).value, 'about');
    return _page(context, l.about_eyebrow, key: const Key('about-page'), [
      Text(l.about_title, style: theme.textTheme.headlineSmall),
      const SizedBox(height: 8),
      Text(l.about_description, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
      if (sections.isNotEmpty)
        _PortalSections(key: const Key('about-configured'), sections: sections)
      else ...[
        _Section(title: l.about_missionTitle, body: l.about_missionCopy),
        _Section(title: l.about_visionTitle, body: l.about_visionCopy),
        _Section(title: l.about_principlesTitle, body: ''),
        _Section(title: l.about_principle1Title, body: l.about_principle1Copy),
        _Section(title: l.about_principle2Title, body: l.about_principle2Copy),
        _Section(title: l.about_principle3Title, body: l.about_principle3Copy),
        _Section(title: l.about_principle4Title, body: l.about_principle4Copy),
        _Section(title: l.about_scopeTitle, body: l.about_scopeCopy),
      ],
    ]);
  }
}

/// Contact details the Owner published, and private support through the in-app tickets.
class ContactPage extends ConsumerWidget {
  const ContactPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final contact = _map(ref.watch(portalConfigProvider).value?['contact']);
    final signedIn = ref.watch(sessionProvider).value is SignedIn;
    String s(String key) => (contact[key] is String ? contact[key]! as String : '').trim();
    final address = pick(contact['address'], language).trim();
    final social = {
      for (final e in _map(contact['social_links']).entries)
        if (e.value is String && Uri.tryParse(e.value! as String)?.scheme == 'https') e.key: e.value! as String,
    };
    Widget link(Key key, IconData icon, String text, Uri uri) => ListTile(
          key: key,
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(text, textDirection: TextDirection.ltr),
          onTap: () => launchUrl(uri, mode: LaunchMode.externalApplication),
        );
    final whatsapp = Uri.tryParse(s('whatsapp_url'));
    return _page(context, l.contact_eyebrow, key: const Key('contact-page'), [
      Text(l.contact_title, style: theme.textTheme.headlineSmall),
      const SizedBox(height: 8),
      Text(l.contact_description, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
      const SizedBox(height: 12),
      if (s('support_email').isNotEmpty)
        link(const Key('contact-support-email'), Icons.mail_outline, s('support_email'),
            Uri(scheme: 'mailto', path: s('support_email'))),
      if (s('sales_email').isNotEmpty && s('sales_email') != s('support_email'))
        link(const Key('contact-sales-email'), Icons.mail_outline, s('sales_email'), Uri(scheme: 'mailto', path: s('sales_email'))),
      if (s('phone').isNotEmpty)
        link(const Key('contact-phone'), Icons.phone_outlined, s('phone'),
            Uri(scheme: 'tel', path: s('phone').replaceAll(RegExp(r'[^+0-9]'), ''))),
      if (whatsapp != null && whatsapp.scheme == 'https') link(const Key('contact-whatsapp'), Icons.chat_outlined, 'WhatsApp', whatsapp),
      if (address.isNotEmpty)
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.place_outlined), title: Text(address)),
      for (final e in social.entries) link(Key('contact-social-${e.key}'), Icons.open_in_new, e.key, Uri.parse(e.value)),
      const SizedBox(height: 12),
      Notice(text: '${l.contact_privateChannel}. ${l.contact_privacyNotice}'),
      const SizedBox(height: 12),
      Text(l.contact_formTitle, style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      if (signedIn)
        FilledButton.icon(
          key: const Key('contact-open-support'),
          onPressed: () => context.go('/support'),
          icon: const Icon(Icons.support_agent),
          label: Text(l.contact_send),
        )
      else ...[
        Text(l.contact_signInRequired),
        const SizedBox(height: 8),
        OutlinedButton(key: const Key('contact-sign-in'), onPressed: () => context.go('/login'), child: Text(l.contact_signIn)),
      ],
    ]);
  }
}

class LegalPage extends ConsumerWidget {
  const LegalPage({super.key, required this.kind});

  /// terms or privacy
  final String kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final terms = kind == 'terms';
    final sections = configuredSections(ref.watch(portalConfigProvider).value, kind);
    final builtIn = terms
        ? [
            (l.legal_terms1Title, l.legal_terms1Copy),
            (l.legal_terms2Title, l.legal_terms2Copy),
            (l.legal_terms3Title, l.legal_terms3Copy),
            (l.legal_terms4Title, l.legal_terms4Copy),
            (l.legal_terms5Title, l.legal_terms5Copy),
            (l.legal_terms6Title, l.legal_terms6Copy),
          ]
        : [
            (l.legal_privacy1Title, l.legal_privacy1Copy),
            (l.legal_privacy2Title, l.legal_privacy2Copy),
            (l.legal_privacy3Title, l.legal_privacy3Copy),
            (l.legal_privacy4Title, l.legal_privacy4Copy),
          ];
    return _page(context, terms ? l.legal_termsTitle : l.legal_privacyTitle, key: Key('legal-$kind'), [
      if (sections.isNotEmpty)
        _PortalSections(sections: sections)
      else ...[
        Text(l.legal_effective, style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Text(terms ? l.legal_termsIntro : l.legal_privacyIntro, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
        for (final (title, body) in builtIn) _Section(title: title, body: body),
      ],
      // Meta (Facebook / Instagram) data use and deletion are always on the privacy notice (Meta App Review).
      if (!terms) ...[
        _Section(title: l.legal_privacy5Title, body: l.legal_privacy5Copy),
        _Section(title: l.legal_privacy6Title, body: l.legal_privacy6Copy),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('legal-data-deletion'),
            onPressed: () => context.push('/info/data-deletion'),
            child: Text(l.legal_dataDeletionLink),
          ),
        ),
      ],
      if (terms) ...[
        const SizedBox(height: 16),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('legal-hunyuan'),
            onPressed: () => context.push('/info/license/hunyuan'),
            child: Text(l.legal_hunyuanLicense),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('legal-triposr'),
            onPressed: () => context.push('/info/license/triposr'),
            child: Text(l.legal_triposrLicense),
          ),
        ),
      ],
    ]);
  }
}

/// Third-party model licences, bundled with the app (they used to be files on the website).
class LicensePage extends StatelessWidget {
  const LicensePage({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hunyuan = name == 'hunyuan';
    final asset = hunyuan ? 'assets/legal/tencent-hunyuan-3d-2.1-license.txt' : 'assets/legal/triposr-mit-license.txt';
    return Scaffold(
      appBar: AppBar(title: Text(hunyuan ? l.legal_hunyuanLicense : l.legal_triposrLicense)),
      body: FutureBuilder<String>(
        future: rootBundle.loadString(asset),
        builder: (context, snapshot) => snapshot.hasData
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(snapshot.data!, key: const Key('license-text'), textDirection: TextDirection.ltr),
              )
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

/// How to remove Facebook / Instagram data, and the status of a deletion request (Meta's callback code).
class DataDeletionPage extends ConsumerStatefulWidget {
  const DataDeletionPage({super.key, this.code});
  final String? code;

  @override
  ConsumerState<DataDeletionPage> createState() => _DataDeletionPageState();
}

class _DataDeletionPageState extends ConsumerState<DataDeletionPage> {
  late final _code = TextEditingController(text: widget.code ?? '');
  Map<String, Object?>? _result;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if ((widget.code ?? '').isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final l = AppLocalizations.of(context);
    final code = _code.text.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{6,32}$').hasMatch(code)) {
      setState(() => _error = l.dataDeletion_status_invalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final json = await ref
          .read(apiClientProvider)
          .getJson('/social/meta/data-deletion/status', query: {'code': code}, auth: false);
      if (mounted) setState(() => _result = json);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = error is ApiException && error.statusCode == 404
            ? l.dataDeletion_status_notFound
            : l.dataDeletion_status_error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final format = DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).add_Hm();
    String date(Object? v) {
      final d = v is String ? DateTime.tryParse(v) : null;
      return d == null ? '' : format.format(d.toLocal());
    }

    final r = _result;
    return _page(context, l.dataDeletion_title, key: const Key('deletion-page'), [
      Text(l.dataDeletion_eyebrow, style: theme.textTheme.labelLarge),
      const SizedBox(height: 8),
      Text(l.dataDeletion_intro, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
      _Section(title: l.dataDeletion_whatTitle, body: l.dataDeletion_whatCopy),
      _Section(
        title: l.dataDeletion_stepsTitle,
        body: [l.dataDeletion_step1, l.dataDeletion_step2, l.dataDeletion_step3, l.dataDeletion_step4]
            .asMap()
            .entries
            .map((e) => '${e.key + 1}. ${e.value}')
            .join('\n'),
      ),
      _Section(title: l.dataDeletion_contactTitle, body: l.dataDeletion_contactCopy),
      const SizedBox(height: 20),
      Text(l.dataDeletion_status_title, style: theme.textTheme.titleMedium),
      Text(l.dataDeletion_status_intro, style: theme.textTheme.bodySmall),
      const SizedBox(height: 8),
      TextField(
        key: const Key('deletion-code'),
        controller: _code,
        enabled: !_busy,
        autocorrect: false,
        textDirection: TextDirection.ltr,
        inputFormatters: [LengthLimitingTextInputFormatter(32)],
        decoration: InputDecoration(labelText: l.dataDeletion_status_codeLabel),
      ),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('deletion-check'),
        onPressed: _busy ? null : _check,
        child: Text(l.dataDeletion_status_check),
      ),
      if (_error != null) ...[
        const SizedBox(height: 8),
        Notice(key: const Key('deletion-error'), text: _error!, tone: NoticeTone.error),
      ],
      if (r != null) ...[
        const SizedBox(height: 12),
        Card(
          key: const Key('deletion-result'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                '${r['kind'] == 'deletion' ? l.dataDeletion_status_kindDeletion : l.dataDeletion_status_kindDeauthorize} · '
                '${r['status'] == 'completed' ? l.dataDeletion_status_completed : l.dataDeletion_status_received}',
                style: theme.textTheme.titleSmall,
              ),
              if (date(r['requested_at']).isNotEmpty) Text(l.dataDeletion_status_requestedAt(date(r['requested_at']))),
              if (date(r['completed_at']).isNotEmpty) Text(l.dataDeletion_status_completedAt(date(r['completed_at']))),
              // Generated placeholders are alphabetical: (accounts, connections, conversations).
              Text(l.dataDeletion_status_counts(
                '${r['accounts_cleared'] ?? 0}',
                '${r['connections_revoked'] ?? 0}',
                '${r['conversations_deleted'] ?? 0}',
              )),
            ]),
          ),
        ),
      ],
    ]);
  }
}
