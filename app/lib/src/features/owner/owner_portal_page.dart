import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../widgets/notice.dart';
import 'owner_billing.dart';
import 'owner_portal.dart';

/// The owner's content editor (web `/owner/portal`) for what the app shows:
/// the pages' sections (About, Terms, Privacy and the rest), the contact
/// details, publishing, resetting the draft and rolling back to a version.
class OwnerPortalPage extends ConsumerStatefulWidget {
  const OwnerPortalPage({super.key});

  @override
  ConsumerState<OwnerPortalPage> createState() => _OwnerPortalPageState();
}

class _OwnerPortalPageState extends ConsumerState<OwnerPortalPage> {
  /// The draft being edited; null until something changes.
  Map<String, Object?>? _edited;
  bool _busy = false;
  String? _locale;

  OwnerPortalRepository get _repo => ref.read(ownerPortalRepositoryProvider);

  String _lang(BuildContext context) {
    final current = Localizations.localeOf(context).languageCode;
    return _locale ?? (portalLocales.contains(current) ? current : 'en');
  }

  Future<bool> _confirm(String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(message),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
            FilledButton(key: const Key('portal-confirm'), onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<bool> _run(Future<Object?> Function() call) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await call();
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionDone)));
      return true;
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionFailed(error.message))));
      return false;
    } finally {
      ref.invalidate(ownerPortalProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final edited = _edited;
    if (edited == null) return;
    if (await _run(() => _repo.saveDraft(edited))) setState(() => _edited = null);
  }

  Future<void> _publish() async {
    final l = AppLocalizations.of(context);
    if (_edited != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.app_ownerPortalSaveFirst)));
      return;
    }
    if (!await _confirm(l.app_ownerPortalPublishConfirm, l.app_ownerPortalPublish)) return;
    await _run(_repo.publish);
  }

  Future<void> _reset() async {
    final l = AppLocalizations.of(context);
    if (!await _confirm(l.app_ownerPortalResetConfirm, l.app_ownerPortalReset)) return;
    if (await _run(_repo.resetDraft)) setState(() => _edited = null);
  }

  Future<void> _rollback(int version) async {
    final l = AppLocalizations.of(context);
    if (!await _confirm(l.app_ownerPortalRollbackConfirm(version), l.app_ownerPortalRollback)) return;
    await _run(() => _repo.rollback(version));
  }

  /// Applies [change] to a working copy of the draft.
  void _edit(Map<String, Object?> draft, void Function(Map<String, Object?> config) change) {
    final config = _edited ?? portalCopy(draft);
    change(config);
    setState(() => _edited = config);
  }

  Future<void> _openSection(Map<String, Object?> draft, String page, int index) async {
    final config = _edited ?? portalCopy(draft);
    final sections = _list(_obj(_obj(config['pages'])[page])['sections']);
    final result = await Navigator.of(context).push<Map<String, Object?>>(MaterialPageRoute(
      builder: (_) => _SectionEditor(
        section: portalCopy(_obj(sections[index])),
        locale: _lang(context),
      ),
    ));
    if (result == null || !mounted) return;
    _edit(draft, (c) {
      final list = _list(_obj(_obj(c['pages'])[page])['sections']);
      if (result['_delete'] == true) {
        list.removeAt(index);
      } else {
        list[index] = result;
      }
    });
  }

  void _addSection(Map<String, Object?> draft, String page) {
    _edit(draft, (c) {
      final list = _list(_obj(_obj(c['pages'])[page])['sections']);
      final order = list.fold<int>(0, (m, s) => max(m, (_obj(s)['order'] as num?)?.toInt() ?? 0));
      list.add({
        'id': newPortalId('app'),
        'type': 'rich-text',
        'enabled': true,
        'order': order + 10,
        'content': {'title': emptyLocalized(), 'body': emptyLocalized()},
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = ref.watch(ownerPortalProvider);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.app_ownerDomainPortal),
          actions: [
            PopupMenuButton<String>(
              key: const Key('portal-menu'),
              enabled: !_busy,
              onSelected: (value) => value == 'publish' ? _publish() : _reset(),
              itemBuilder: (context) => [
                PopupMenuItem(key: const Key('portal-publish'), value: 'publish', child: Text(l.app_ownerPortalPublish)),
                PopupMenuItem(key: const Key('portal-reset'), value: 'reset', child: Text(l.app_ownerPortalReset)),
              ],
            ),
          ],
          bottom: TabBar(tabs: [
            Tab(key: const Key('portal-tab-pages'), text: l.app_ownerPortalPages),
            Tab(key: const Key('portal-tab-contact'), text: l.app_ownerPortalContact),
            Tab(key: const Key('portal-tab-versions'), text: l.app_ownerPortalVersions),
          ]),
        ),
        floatingActionButton: _edited == null
            ? null
            : FloatingActionButton.extended(
                key: const Key('portal-save'),
                onPressed: _busy ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: Text(l.app_ownerPortalSaveDraft),
              ),
        body: data.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => ListView(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Notice(key: const Key('owner-portal-error'), text: l.app_ownerLoadError, tone: NoticeTone.error),
            ),
            Center(child: TextButton(onPressed: () => ref.invalidate(ownerPortalProvider), child: Text(l.app_retry))),
          ]),
          data: (snapshot) {
            final draft = snapshot.child('draft').child('configuration');
            final config = _edited ?? draft;
            return TabBarView(key: const Key('owner-portal'), children: [
              _pages(context, snapshot, draft, config),
              _contact(context, draft, config),
              _versions(context, snapshot),
            ]);
          },
        ),
      ),
    );
  }

  Widget _status(BuildContext context, Map<String, Object?> snapshot) {
    final l = AppLocalizations.of(context);
    final published = snapshot.child('published').child('publication');
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(
        [
          l.app_ownerPortalDraftVersion(snapshot.child('draft').integer('record_version')),
          if (published.isNotEmpty) l.app_ownerPortalPublishedVersion(published.integer('version')),
          if (_edited != null) l.app_ownerPortalUnsaved,
        ].join(' · '),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }

  Widget _pages(BuildContext context, Map<String, Object?> snapshot, Map<String, Object?> draft, Map<String, Object?> config) {
    final l = AppLocalizations.of(context);
    final lang = _lang(context);
    final pages = config.child('pages');
    return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
      _status(context, snapshot),
      for (final entry in pages.entries)
        Card(
          child: ExpansionTile(
            key: Key('portal-page-${entry.key}'),
            title: Text(_text(pages.child(entry.key)['navigation_label'], lang, fallback: entry.key)),
            subtitle: Text('/${pages.child(entry.key).text('slug')}'),
            childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            children: [
              SwitchListTile(
                key: Key('portal-page-enabled-${entry.key}'),
                title: Text(l.app_ownerPortalPageEnabled),
                value: pages.child(entry.key)['enabled'] != false,
                onChanged: _busy ? null : (on) => _edit(draft, (c) => _obj(_obj(c['pages'])[entry.key])['enabled'] = on),
              ),
              for (final (i, section) in pages.child(entry.key).rows('sections').indexed)
                ListTile(
                  key: Key('portal-section-${section.text('id')}'),
                  leading: Icon(section['enabled'] == false ? Icons.visibility_off_outlined : Icons.article_outlined),
                  title: Text(_text(section.child('content')['title'], lang, fallback: section.text('id'))),
                  subtitle: Text(section.text('type')),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _busy ? null : () => _openSection(draft, entry.key, i),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: Key('portal-add-section-${entry.key}'),
                  onPressed: _busy ? null : () => _addSection(draft, entry.key),
                  icon: const Icon(Icons.add),
                  label: Text(l.app_ownerPortalAddSection),
                ),
              ),
            ],
          ),
        ),
    ]);
  }

  Widget _contact(BuildContext context, Map<String, Object?> draft, Map<String, Object?> config) {
    final l = AppLocalizations.of(context);
    final lang = _lang(context);
    final contact = config.child('contact');
    Widget field(String key, String label) => TextFormField(
          key: Key('portal-contact-$key'),
          initialValue: contact.text(key),
          decoration: InputDecoration(labelText: label),
          onChanged: (value) => _edit(draft, (c) => _obj(c['contact'])[key] = value.trim()),
        );
    final address = contact['address'];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
      field('support_email', l.app_ownerPortalSupportEmail),
      field('sales_email', l.app_ownerPortalSalesEmail),
      field('phone', l.app_ownerPortalPhone),
      field('whatsapp_url', l.app_ownerPortalWhatsapp),
      const SizedBox(height: 16),
      _LocaleSelector(value: lang, onChanged: (value) => setState(() => _locale = value)),
      TextFormField(
        key: Key('portal-contact-address-$lang'),
        initialValue: address is String ? address : '${_obj(address)[lang] ?? ''}',
        minLines: 1,
        maxLines: 4,
        decoration: InputDecoration(labelText: l.app_ownerPortalAddress),
        onChanged: (value) => _edit(draft, (c) {
          final contactMap = _obj(c['contact']);
          final current = contactMap['address'];
          final next = isLocalizedText(current) ? Map<String, Object?>.of(_obj(current)) : emptyLocalized();
          next[lang] = value;
          contactMap['address'] = next;
        }),
      ),
    ]);
  }

  Widget _versions(BuildContext context, Map<String, Object?> snapshot) {
    final l = AppLocalizations.of(context);
    final current = snapshot.child('published').child('publication').integer('version');
    return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
      _status(context, snapshot),
      if (snapshot.rows('history').isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(l.app_ownerEmpty)),
      for (final entry in snapshot.rows('history'))
        Card(
          child: ListTile(
            key: Key('portal-version-${entry.integer('version')}'),
            title: Text(l.app_ownerPortalVersion(entry.integer('version'))),
            subtitle: Text(ownerDate(entry.text('published_at'))),
            trailing: entry.integer('version') == current
                ? Text(l.app_ownerPortalLive)
                : OutlinedButton(
                    key: Key('portal-rollback-${entry.integer('version')}'),
                    onPressed: _busy ? null : () => _rollback(entry.integer('version')),
                    child: Text(l.app_ownerPortalRollback),
                  ),
          ),
        ),
    ]);
  }
}

String _text(Object? value, String lang, {String fallback = ''}) {
  if (value is String && value.isNotEmpty) return value;
  if (value is Map) {
    final chosen = value[lang] ?? value['en'];
    if (chosen is String && chosen.isNotEmpty) return chosen;
  }
  return fallback;
}

/// The same mutable JSON map, or an empty one (the draft copy holds plain JSON maps and lists).
Map<String, Object?> _obj(Object? value) => value is Map<String, Object?> ? value : <String, Object?>{};

List<Object?> _list(Object? value) => value is List<Object?> ? value : <Object?>[];

class _LocaleSelector extends StatelessWidget {
  const _LocaleSelector({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DropdownButtonFormField<String>(
          key: const Key('portal-locale'),
          initialValue: value,
          decoration: InputDecoration(labelText: AppLocalizations.of(context).app_ownerPortalLanguage),
          items: [for (final l in portalLocales) DropdownMenuItem(value: l, child: Text(l.toUpperCase()))],
          onChanged: (v) => v == null ? null : onChanged(v),
        ),
      );
}

/// Edits one section's text in every language: plain and per-language fields,
/// and lists of items (features, steps, FAQ…) whose entries can be added or removed.
class _SectionEditor extends StatefulWidget {
  const _SectionEditor({required this.section, required this.locale});
  final Map<String, Object?> section;
  final String locale;

  @override
  State<_SectionEditor> createState() => _SectionEditorState();
}

class _SectionEditorState extends State<_SectionEditor> {
  late final Map<String, Object?> _section = widget.section;
  late String _locale = widget.locale;

  Map<String, Object?> get _content {
    final content = _section['content'];
    if (content is Map<String, Object?>) return content;
    final created = <String, Object?>{};
    _section['content'] = created;
    return created;
  }

  /// Text fields for every editable value in [map]; nested item lists recurse once.
  List<Widget> _fields(Map<String, Object?> map, String path, {bool nested = false}) {
    final l = AppLocalizations.of(context);
    return [
      for (final entry in map.entries)
        if (isLocalizedText(entry.value))
          TextFormField(
            key: Key('portal-field-$path${entry.key}-$_locale'),
            initialValue: '${_obj(entry.value)[_locale] ?? ''}',
            minLines: 1,
            maxLines: 8,
            decoration: InputDecoration(labelText: '${entry.key} · ${_locale.toUpperCase()}'),
            onChanged: (value) => _obj(map[entry.key])[_locale] = value,
          )
        else if (entry.value is String && !entry.key.endsWith('_id'))
          TextFormField(
            key: Key('portal-field-$path${entry.key}'),
            initialValue: entry.value as String,
            decoration: InputDecoration(labelText: entry.key),
            onChanged: (value) => map[entry.key] = value,
          )
        else if (!nested && entry.value is List<Object?> && _list(entry.value).every((i) => i is Map<String, Object?>)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(entry.key, style: Theme.of(context).textTheme.titleSmall),
          ),
          for (final (i, item) in _list(entry.value).indexed)
            Card(
              key: Key('portal-item-${entry.key}-$i'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
                child: Column(children: [
                  ..._fields(_obj(item), '${entry.key}-$i-', nested: true),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: IconButton(
                      key: Key('portal-remove-${entry.key}-$i'),
                      tooltip: l.app_ownerPortalRemoveItem,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _list(entry.value).removeAt(i)),
                    ),
                  ),
                ]),
              ),
            ),
          TextButton.icon(
            key: Key('portal-add-${entry.key}'),
            onPressed: () => setState(() {
              final list = _list(entry.value);
              list.add(list.isEmpty
                  ? {'title': emptyLocalized(), 'copy': emptyLocalized()}
                  : {
                      for (final e in _obj(list.first).entries)
                        e.key: isLocalizedText(e.value)
                            ? emptyLocalized()
                            : (e.key == 'id' ? newPortalId('item') : (e.value is String ? '' : e.value)),
                    });
            }),
            icon: const Icon(Icons.add),
            label: Text(l.app_ownerPortalAddItem),
          ),
        ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('${_section['type']}'),
        actions: [
          IconButton(
            key: const Key('portal-section-delete'),
            tooltip: l.app_ownerPortalDeleteSection,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, Object?>{'_delete': true}),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('portal-section-done'),
        onPressed: () => Navigator.pop(context, _section),
        icon: const Icon(Icons.check),
        label: Text(l.app_ownerPortalApply),
      ),
      body: ListView(
        key: const Key('portal-section-editor'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          SwitchListTile(
            key: const Key('portal-section-enabled'),
            contentPadding: EdgeInsets.zero,
            title: Text(l.app_ownerPortalSectionEnabled),
            value: _section['enabled'] != false,
            onChanged: (on) => setState(() => _section['enabled'] = on),
          ),
          _LocaleSelector(value: _locale, onChanged: (value) => setState(() => _locale = value)),
          ..._fields(_content, ''),
        ],
      ),
    );
  }
}
