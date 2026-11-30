import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';

/// How a form field is typed: [multi] is several choices, returned comma-joined;
/// [secret] is hidden text (a password).
enum OwnerFieldKind { text, integer, decimal, date, toggle, choice, multi, secret }

@immutable
class OwnerField {
  const OwnerField(
    this.id,
    this.label, {
    this.kind = OwnerFieldKind.text,
    this.optional = false,
    this.initial = '',
    this.options = const {},
    this.pattern,
    this.max,
    this.minLength = 1,
    this.min = 1,
  });
  final String id;
  final String label;
  final OwnerFieldKind kind;
  final bool optional;
  final String initial;
  final Map<String, String> options;
  final RegExp? pattern;
  final int? max;
  final int minLength;

  /// The smallest whole number accepted (policies allow 0, and -1 for unlimited).
  final int min;
}

/// One owner command's form; it returns every field's text, or null when cancelled.
class OwnerFormDialog extends StatefulWidget {
  const OwnerFormDialog({super.key, required this.title, required this.fields, this.message, this.confirm});
  final String title;
  final List<OwnerField> fields;
  final String? message;
  final String? confirm;

  @override
  State<OwnerFormDialog> createState() => OwnerFormDialogState();
}

class OwnerFormDialogState extends State<OwnerFormDialog> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _text = {
    for (final f in widget.fields)
      if (!const {OwnerFieldKind.toggle, OwnerFieldKind.choice, OwnerFieldKind.multi}.contains(f.kind)) f.id: TextEditingController(text: f.initial),
  };
  late final Map<String, String> _picked = {
    for (final f in widget.fields)
      if (f.kind == OwnerFieldKind.toggle) f.id: f.initial == 'true' ? 'true' : 'false',
    for (final f in widget.fields)
      if (f.kind == OwnerFieldKind.choice) f.id: f.options.containsKey(f.initial) ? f.initial : (f.options.keys.firstOrNull ?? ''),
    for (final f in widget.fields)
      if (f.kind == OwnerFieldKind.multi)
        f.id: f.initial.split(',').map((s) => s.trim()).where(f.options.containsKey).join(','),
  };

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _validate(OwnerField field, String? raw, AppLocalizations l) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return field.optional ? null : l.app_ownerBillingRequired;
    final ok = switch (field.kind) {
      OwnerFieldKind.integer =>
        (int.tryParse(value) ?? field.min - 1) >= field.min && (field.max == null || int.parse(value) <= field.max!),
      OwnerFieldKind.decimal => (double.tryParse(value) ?? -1) >= 0,
      OwnerFieldKind.date => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) && DateTime.tryParse(value) != null,
      _ => value.length >= field.minLength && (field.pattern?.hasMatch(value) ?? true),
    };
    return ok ? null : l.app_ownerBillingInvalid;
  }

  Widget _input(OwnerField field, AppLocalizations l) {
    final key = Key('billing-field-${field.id}');
    switch (field.kind) {
      case OwnerFieldKind.toggle:
        return SwitchListTile(
          key: key,
          contentPadding: EdgeInsets.zero,
          title: Text(field.label),
          value: _picked[field.id] == 'true',
          onChanged: (on) => setState(() => _picked[field.id] = '$on'),
        );
      case OwnerFieldKind.multi:
        final picked = _picked[field.id]!.split(',').where((s) => s.isNotEmpty).toSet();
        return InputDecorator(
          key: key,
          decoration: InputDecoration(labelText: field.label, border: InputBorder.none),
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            for (final e in field.options.entries)
              FilterChip(
                key: Key('billing-field-${field.id}-${e.key}'),
                label: Text(e.value),
                selected: picked.contains(e.key),
                onSelected: (on) => setState(() {
                  on ? picked.add(e.key) : picked.remove(e.key);
                  _picked[field.id] = [for (final o in field.options.keys) if (picked.contains(o)) o].join(',');
                }),
              ),
          ]),
        );
      case OwnerFieldKind.choice:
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
      case OwnerFieldKind.text || OwnerFieldKind.integer || OwnerFieldKind.decimal || OwnerFieldKind.date || OwnerFieldKind.secret:
        return TextFormField(
          key: key,
          controller: _text[field.id],
          obscureText: field.kind == OwnerFieldKind.secret,
          autocorrect: field.kind != OwnerFieldKind.secret,
          enableSuggestions: field.kind != OwnerFieldKind.secret,
          keyboardType: switch (field.kind) {
            OwnerFieldKind.integer => TextInputType.number,
            OwnerFieldKind.decimal => const TextInputType.numberWithOptions(decimal: true),
            OwnerFieldKind.date => TextInputType.datetime,
            _ => TextInputType.text,
          },
          decoration: InputDecoration(labelText: field.label, hintText: field.kind == OwnerFieldKind.date ? 'YYYY-MM-DD' : null),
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
