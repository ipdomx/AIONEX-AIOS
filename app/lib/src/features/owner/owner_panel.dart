import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_exception.dart';
import '../../widgets/notice.dart';
import 'owner_form.dart';
import 'owner_session.dart';

typedef PanelRow = Map<String, Object?>;
typedef PanelLabel = String Function(AppLocalizations l);

/// One owner command: a form (or a policy editor) and the request it sends.
///
/// [path] may hold `{key}` placeholders, filled (URL-encoded) from the row the
/// command runs on; `{_key}` is the row's key when a section lists a map.
@immutable
class PanelCommand {
  const PanelCommand(
    this.id,
    this.label, {
    required this.method,
    required this.path,
    this.fields,
    this.body,
    this.confirm = false,
    this.when,
    this.result,
    this.prefetch,
  }) : policy = null;

  /// Edits every scalar of the object [policy] returns (booleans, numbers, text,
  /// lists of text, one level of nested objects) and sends what changed.
  const PanelCommand.policy(
    this.id,
    this.label, {
    required this.method,
    required this.path,
    required PanelRow Function(PanelRow row, PanelRow snapshot) this.policy,
    this.body,
    this.when,
    this.prefetch,
  })  : fields = null,
        confirm = false,
        result = null;

  final String id;
  final PanelLabel label;
  final String method;
  final String path;
  final List<OwnerField> Function(AppLocalizations l, PanelRow row)? fields;

  /// The JSON body from the form values (or, for a policy, the changed values),
  /// the row and the whole snapshot. Defaults to the typed form values.
  final Object? Function(Map<String, Object?> values, PanelRow row, PanelRow snapshot)? body;
  final bool confirm;
  final bool Function(PanelRow row)? when;

  /// A value from the answer to show once in a copyable box (a code, a summary).
  final String? Function(PanelRow answer)? result;
  final PanelRow Function(PanelRow row, PanelRow snapshot)? policy;

  /// A GET whose answer replaces the row before the form opens (e.g. a finance record).
  final String? prefetch;

  bool visible(PanelRow row) => when?.call(row) ?? true;
}

/// One block of a panel: a list (or a map of objects) or a group of values.
@immutable
class PanelSection {
  const PanelSection(
    this.title, {
    this.path,
    this.list = false,
    this.keyPath = const [],
    this.titleKeys = const ['name', 'title', 'email', 'event_type', 'operation', 'id'],
    this.commands = const [],
  });
  final PanelLabel title;

  /// Its own GET; null reads [keyPath] from the panel's snapshot.
  final String? path;

  /// The GET answers a JSON array (read as `items`).
  final bool list;
  final List<String> keyPath;
  final List<String> titleKeys;
  final List<PanelCommand> commands;
}

/// An owner console page described as data: the snapshot GET, its sections and
/// commands. Pages that are lists, values and forms on the web share this one screen.
@immutable
class OwnerPanel {
  const OwnerPanel(
    this.id,
    this.icon,
    this.title, {
    required this.path,
    this.list = false,
    this.sections = const [],
    this.commands = const [],
  });
  final String id;
  final IconData icon;
  final PanelLabel title;
  final String path;

  /// The snapshot GET answers a JSON array (read as `items`).
  final bool list;
  final List<PanelSection> sections;
  final List<PanelCommand> commands;
}

/// The value at [keyPath] inside [json].
Object? panelAt(Object? json, List<String> keyPath) {
  var value = json;
  for (final key in keyPath) {
    value = value is Map<String, Object?> ? value[key] : null;
  }
  return value;
}

String panelScalar(Object? value) => switch (value) {
      null => '',
      final List<Object?> list => list.map(panelScalar).join(', '),
      _ => '$value',
    };

bool _isScalar(Object? v) =>
    v == null || v is String || v is num || v is bool || (v is List<Object?> && v.every((e) => e is String || e is num));

/// The section's rows: list entries, or a map's object values tagged with `_key`.
List<PanelRow> panelRows(Object? value) {
  if (value is List<Object?>) return [for (final r in value) if (r is Map<String, Object?>) r];
  if (value is Map<String, Object?> && value.isNotEmpty && value.values.every((v) => v is Map<String, Object?>)) {
    return [for (final e in value.entries) {'_key': e.key, ...(e.value! as Map<String, Object?>)}];
  }
  return const [];
}

/// Fills `{key}` placeholders from [row].
String panelPath(String template, PanelRow row) => template.replaceAllMapped(
      RegExp(r'\{([a-z_]+)\}'),
      (m) => Uri.encodeComponent(panelScalar(row[m[1]!])),
    );

class PanelRepository {
  PanelRepository(this._api);
  final ApiClient _api;

  /// A GET that answers a list is wrapped as `{"items": [...]}`.
  Future<PanelRow> load(String path, {bool list = false}) => _api.getAny(path);

  Future<PanelRow> send(String method, String path, Object? body) async {
    final payload = body ?? const <String, Object?>{};
    return switch (method) {
      'GET' => load(path),
      'PUT' => _api.putJson(path, body: payload),
      'PATCH' => _api.patchJson(path, body: payload),
      'DELETE' => _api.deleteJson(path),
      _ => _api.postJson(path, body: payload, retry: false),
    };
  }
}

final panelRepositoryProvider = Provider<PanelRepository>((ref) => PanelRepository(ref.watch(ownerApiClientProvider)));

/// (path, answers a list)
final panelDataProvider = FutureProvider.autoDispose.family<PanelRow, (String, bool)>(
  (ref, request) => ref.watch(panelRepositoryProvider).load(request.$1, list: request.$2),
);

/// The form fields for a policy object, flattening one level of nesting as `parent.child`.
List<OwnerField> policyFields(PanelRow policy) {
  final fields = <OwnerField>[];
  void add(String key, Object? value) {
    if (key == 'version' || key.endsWith('_at')) return;
    switch (value) {
      case final bool b:
        fields.add(OwnerField(key, key, kind: OwnerFieldKind.toggle, initial: '$b'));
      case final int n:
        fields.add(OwnerField(key, key, kind: OwnerFieldKind.integer, initial: '$n', min: -1000000000));
      case final double n:
        fields.add(OwnerField(key, key, kind: OwnerFieldKind.decimal, initial: '$n'));
      case final String s:
        fields.add(OwnerField(key, key, optional: true, initial: s));
      case final List<Object?> list when list.every((e) => e is String):
        fields.add(OwnerField(key, '$key (a, b, c)', optional: true, initial: list.join(', ')));
      case null:
        fields.add(OwnerField(key, key, optional: true));
    }
  }

  for (final e in policy.entries) {
    if (e.value is Map<String, Object?>) {
      for (final inner in (e.value! as Map<String, Object?>).entries) {
        if (_isScalar(inner.value)) add('${e.key}.${inner.key}', inner.value);
      }
    } else {
      add(e.key, e.value);
    }
  }
  return fields;
}

/// The typed value of one policy field, by the original value's type.
Object? policyValue(Object? original, String text) => switch (original) {
      bool() => text == 'true',
      int() => int.parse(text),
      double() => double.parse(text),
      List<Object?>() => [for (final s in text.split(',')) if (s.trim().isNotEmpty) s.trim()],
      _ => text.isEmpty ? null : text,
    };

/// The changed policy values, re-nested (a changed nested value sends its whole parent).
PanelRow policyChanges(PanelRow policy, Map<String, String> values) {
  final changed = <String, Object?>{};
  for (final e in values.entries) {
    final dot = e.key.indexOf('.');
    if (dot < 0) {
      final next = policyValue(policy[e.key], e.value);
      if (panelScalar(next) != panelScalar(policy[e.key])) changed[e.key] = next;
    } else {
      final parent = e.key.substring(0, dot);
      final child = e.key.substring(dot + 1);
      final original = policy[parent] is Map<String, Object?> ? policy[parent]! as Map<String, Object?> : <String, Object?>{};
      final next = policyValue(original[child], e.value);
      if (panelScalar(next) != panelScalar(original[child])) {
        final merged = changed[parent] is Map<String, Object?>
            ? changed[parent]! as Map<String, Object?>
            : Map<String, Object?>.of(original);
        merged[child] = next;
        changed[parent] = merged;
      }
    }
  }
  return changed;
}

/// Form values typed by their field kinds; empty optional fields are left out.
PanelRow typedValues(List<OwnerField> fields, Map<String, String> values) => {
      for (final f in fields)
        if (values[f.id] != null && (values[f.id]!.isNotEmpty || f.kind == OwnerFieldKind.multi))
          f.id: switch (f.kind) {
            OwnerFieldKind.integer => int.parse(values[f.id]!),
            OwnerFieldKind.decimal => double.parse(values[f.id]!),
            OwnerFieldKind.toggle => values[f.id] == 'true',
            OwnerFieldKind.multi => [for (final s in values[f.id]!.split(',')) if (s.isNotEmpty) s],
            OwnerFieldKind.date => DateTime.parse(values[f.id]!).toUtc().toIso8601String(),
            _ => values[f.id],
          },
    };

class OwnerPanelPage extends ConsumerStatefulWidget {
  const OwnerPanelPage({super.key, required this.panel});
  final OwnerPanel panel;

  @override
  ConsumerState<OwnerPanelPage> createState() => _OwnerPanelPageState();
}

class _OwnerPanelPageState extends ConsumerState<OwnerPanelPage> {
  bool _busy = false;
  String _query = '';

  /// Rows that contain the search text in any of their values.
  bool _matches(PanelRow row) {
    if (_query.isEmpty) return true;
    final needle = _query.toLowerCase();
    return row.values.any((v) => _isScalar(v) && panelScalar(v).toLowerCase().contains(needle));
  }

  (String, bool) get _main => (widget.panel.path, widget.panel.list);

  void _reload() {
    ref.invalidate(panelDataProvider(_main));
    for (final s in widget.panel.sections) {
      if (s.path != null) ref.invalidate(panelDataProvider((s.path!, s.list)));
    }
  }

  Future<void> _run(PanelCommand command, PanelRow row, PanelRow snapshot) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(panelRepositoryProvider);
    var source = row;
    if (command.prefetch != null) {
      try {
        final fetched = await repo.load(panelPath(command.prefetch!, row));
        source = fetched.length == 1 && fetched['items'] is List<Object?>
            ? {...row, '_options': fetched['items']}
            : {...row, ...fetched};
      } on ApiException catch (error) {
        messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionFailed(error.message))));
        return;
      }
      if (!mounted) return;
    }
    final policy = command.policy?.call(source, snapshot);
    final fields = policy != null ? policyFields(policy) : (command.fields?.call(l, source) ?? const <OwnerField>[]);
    Map<String, String>? values = const {};
    if (fields.isNotEmpty || command.confirm) {
      values = await showDialog<Map<String, String>>(
        context: context,
        builder: (context) => OwnerFormDialog(
          title: command.label(l),
          fields: fields,
          message: fields.isEmpty ? l.app_ownerConfirm(command.label(l), _title(row, const ['name', 'title', 'id'])) : null,
          confirm: command.label(l),
        ),
      );
    }
    if (values == null || !mounted) return;
    final Map<String, Object?> typed = policy != null ? policyChanges(policy, values) : typedValues(fields, values);
    if (policy != null && typed.isEmpty) return;
    final body = command.body != null ? command.body!(typed, source, snapshot) : typed;
    setState(() => _busy = true);
    try {
      final answer = await repo.send(command.method, panelPath(command.path, source), body);
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionDone)));
      final shown = command.result?.call(answer);
      if (shown != null && shown.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(command.label(l)),
            content: SelectableText(shown, key: const Key('panel-result')),
            actions: [
              TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: shown)), child: Text(l.app_ownerBillingCopy)),
              FilledButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).okButtonLabel)),
            ],
          ),
        );
      }
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(l.app_ownerActionFailed(error.message))));
    } finally {
      _reload();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A row's identity for keys: its id-like field, else its map key, else its index.
  static String _rowId(PanelRow row, int index) {
    for (final k in const ['id', 'request_id', 'capability_id', 'user_id', '_key']) {
      final v = panelScalar(row[k]);
      if (v.isNotEmpty) return v;
    }
    return '$index';
  }

  static String _title(PanelRow row, List<String> keys) {
    for (final k in keys) {
      final v = panelScalar(row[k]);
      if (v.isNotEmpty) return v;
    }
    return panelScalar(row['_key']);
  }

  Widget _buttons(List<PanelCommand> commands, PanelRow row, PanelRow snapshot, String scope) => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final c in commands)
            if (c.visible(row))
              OutlinedButton(
                key: Key('panel-$scope-${c.id}'),
                onPressed: _busy ? null : () => _run(c, row, snapshot),
                child: Text(c.label(AppLocalizations.of(context))),
              ),
        ],
      );

  Widget _values(PanelRow map) {
    final lines = <String>[
      for (final e in map.entries)
        if (_isScalar(e.value) && e.key != '_key')
          '${e.key}: ${panelScalar(e.value)}'
        else if (e.value is Map<String, Object?>)
          for (final inner in (e.value! as Map<String, Object?>).entries)
            if (_isScalar(inner.value)) '${e.key}.${inner.key}: ${panelScalar(inner.value)}',
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(line, style: Theme.of(context).textTheme.bodySmall),
        ),
    ]);
  }

  Widget _section(PanelSection section, PanelRow snapshot) {
    final l = AppLocalizations.of(context);
    Widget body(PanelRow source) {
      final value = section.path == null ? panelAt(snapshot, section.keyPath) : (section.keyPath.isEmpty ? (source['items'] ?? source) : panelAt(source, section.keyPath));
      final all = panelRows(value);
      final rows = all.where(_matches).toList();
      if (all.isEmpty && value is Map<String, Object?> && value.isNotEmpty) {
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _values(value),
              if (section.commands.isNotEmpty) ...[const SizedBox(height: 8), _buttons(section.commands, value, snapshot, 'v')],
            ]),
          ),
        );
      }
      if (rows.isEmpty) return Padding(padding: const EdgeInsets.all(12), child: Text(l.app_ownerEmpty));
      return Column(children: [
        for (final (i, row) in rows.indexed)
          Card(
            key: Key('panel-row-${_rowId(row, i)}'),
            child: ExpansionTile(
              title: Text(_title(row, section.titleKeys)),
              subtitle: row['status'] == null && row['state'] == null
                  ? null
                  : Text(panelScalar(row['status'] ?? row['state'])),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _values(row),
                if (section.commands.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buttons(section.commands, row, snapshot, _rowId(row, i)),
                ],
              ],
            ),
          ),
      ]);
    }

    final Widget content;
    if (section.path == null) {
      content = body(snapshot);
    } else {
      content = ref.watch(panelDataProvider((section.path!, section.list))).when(
            loading: () => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
            error: (_, _) => Notice(text: l.app_ownerLoadError, tone: NoticeTone.error),
            data: body,
          );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
        child: Text(section.title(l), style: Theme.of(context).textTheme.titleMedium),
      ),
      content,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final panel = widget.panel;
    return Scaffold(
      appBar: AppBar(title: Text(panel.title(l))),
      body: ref.watch(panelDataProvider(_main)).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => ListView(children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Notice(key: const Key('owner-panel-error'), text: l.app_ownerLoadError, tone: NoticeTone.error),
              ),
              Center(child: TextButton(onPressed: _reload, child: Text(l.app_retry))),
            ]),
            data: (snapshot) => RefreshIndicator(
              onRefresh: () async => _reload(),
              child: ListView(
                key: Key('owner-panel-${panel.id}'),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                children: [
                  TextField(
                    key: const Key('panel-search'),
                    decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l.app_ownerPanelSearch),
                    onChanged: (value) => setState(() => _query = value.trim()),
                  ),
                  const SizedBox(height: 8),
                  if (panel.commands.isNotEmpty) _buttons(panel.commands, snapshot, snapshot, 'top'),
                  for (final section in panel.sections) _section(section, snapshot),
                ],
              ),
            ),
          ),
    );
  }
}
