import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_exception.dart';
import '../../core/files/file_share.dart';
import '../../widgets/async_view.dart';
import '../../widgets/error_text.dart';
import '../../widgets/notice.dart';
import 'identity_media_repository.dart';

/// image, audio, wav (voice transform), video, evidence.
typedef IdentityFilePicker = Future<UploadPart?> Function(String kind);

String _mediaType(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'wav' => 'audio/wav',
    'mp3' => 'audio/mpeg',
    'm4a' => 'audio/mp4',
    'aac' => 'audio/aac',
    'ogg' => 'audio/ogg',
    'flac' => 'audio/flac',
    'mp4' => 'video/mp4',
    'pdf' => 'application/pdf',
    'txt' => 'text/plain',
    _ => 'application/octet-stream',
  };
}

final identityFilePickerProvider = Provider<IdentityFilePicker>((ref) => (kind) async {
      final extensions = switch (kind) {
        'image' => ['png', 'jpg', 'jpeg', 'webp'],
        'wav' => ['wav'],
        'audio' => ['wav', 'mp3', 'm4a', 'aac', 'ogg', 'flac'],
        'video' => ['mp4'],
        _ => ['pdf', 'png', 'jpg', 'jpeg', 'txt'],
      };
      final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: extensions);
      final file = picked.firstOrNull;
      if (file == null) return null;
      return UploadPart(bytes: await file.xFile.readAsBytes(), filename: file.name, mediaType: _mediaType(file.name));
    });

String operationLabel(AppLocalizations l, String op) => switch (op) {
      'voice_clone' => l.identityMedia_operation_voice_clone,
      'voice_transform' => l.identityMedia_operation_voice_transform,
      'face_reenactment' => l.identityMedia_operation_face_reenactment,
      'talking_head' => l.identityMedia_operation_talking_head,
      'avatar_generation' => l.identityMedia_operation_avatar_generation,
      'lip_sync' => l.identityMedia_operation_lip_sync,
      'face_swap' => l.identityMedia_operation_face_swap,
      _ => op,
    };

String basisLabel(AppLocalizations l, String basis) => switch (basis) {
      'self' => l.identityMedia_basis_self,
      'consented_person' => l.identityMedia_basis_consented_person,
      'licensed_public_figure' => l.identityMedia_basis_licensed_public_figure,
      _ => l.identityMedia_basis_fictional_inspired,
    };

String identityError(AppLocalizations l, Object error, String fallback) {
  if (error is ApiException) {
    if (error.code == 'ENTITLEMENT_REQUIRED') return l.app_identityMediaPlan;
    if (error.code == 'IDENTITY_MEDIA_DAILY_LIMIT') return l.app_identityMediaLimitReached;
    if (error.code == 'IDENTITY_MEDIA_OWNER_APPROVAL_REQUIRED') return l.identityMedia_ownerRequired;
    if (error.code == 'IDENTITY_MEDIA_OPERATION_NOT_ACCEPTED') return l.identityMedia_acceptancePendingNote;
  }
  return describeError(l, error);
}

/// Face and voice media with the same rights gates as the website (Business plan, 5 runs a day).
class IdentityMediaPage extends ConsumerStatefulWidget {
  const IdentityMediaPage({super.key});

  @override
  ConsumerState<IdentityMediaPage> createState() => _IdentityMediaPageState();
}

class _IdentityMediaPageState extends ConsumerState<IdentityMediaPage> {
  String _operation = 'talking_head';
  String _basis = 'fictional_inspired';
  final _subject = TextEditingController(text: 'Original AIONEX persona');
  // Created with the localized default script once the context is ready (never in dispose).
  final _script = TextEditingController();
  bool _scriptSeeded = false;
  final _reason = TextEditingController();
  final _cost = TextEditingController(text: '5.00');
  final Map<String, UploadPart> _files = {};
  bool _selfAttestation = false;
  bool _disclosure = false;
  bool _commercial = false;
  bool _commercialAuthorized = false;
  bool _busy = false;
  String? _error;
  Timer? _poll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_scriptSeeded) {
      _scriptSeeded = true;
      _script.text = AppLocalizations.of(context).identityMedia_defaultScript;
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_subject, _script, _reason, _cost]) {
      c.dispose();
    }
    super.dispose();
  }

  void _reset() {
    _files.clear();
    _selfAttestation = false;
    _disclosure = false;
  }

  Future<void> _pick(String field, String kind) async {
    final file = await ref.read(identityFilePickerProvider)(kind);
    if (file != null && mounted) setState(() => _files[field] = file);
  }

  String _key() {
    final random = Random.secure();
    return 'identity-media-$_operation-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  Future<void> _requestApproval() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_subject.text.trim().isEmpty) {
      setState(() => _error = l.identityMedia_subjectRequired);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(identityMediaRepositoryProvider).requestAccess(
            operation: _operation,
            basis: _basis,
            subject: _subject.text.trim(),
            reason: _reason.text.trim(),
          );
      messenger.showSnackBar(SnackBar(content: Text(l.identityMedia_approvalRequested)));
      ref.invalidate(identityRequestsProvider);
    } on Object catch (error) {
      if (mounted) setState(() => _error = identityError(l, error, l.identityMedia_approvalError));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit(IdentityCapabilities caps) async {
    final l = AppLocalizations.of(context);
    final inputs = identityInputs(_operation);
    final subject = _subject.text.trim();
    final realPerson = _basis != 'fictional_inspired';
    final cost = double.tryParse(_cost.text.trim());
    final problem = subject.isEmpty
        ? l.identityMedia_subjectRequired
        : !_disclosure
            ? l.identityMedia_disclosureRequired
            : inputs.image && !_files.containsKey('source_image')
                ? l.identityMedia_sourceImage
                : inputs.audio && !inputs.audioOptional && !_files.containsKey('source_audio')
                    ? l.identityMedia_sourceAudioRequired
                    : inputs.targetVoice && !_files.containsKey('target_voice_audio')
                        ? l.identityMedia_voiceTransformInputsRequired
                        : inputs.video && !_files.containsKey('source_video')
                            ? l.identityMedia_sourceVideo
                            : _basis == 'self' && !_selfAttestation
                                ? l.identityMedia_selfAttestationRequired
                                : _basis == 'consented_person' && !_files.containsKey('rights_evidence_file')
                                    ? l.identityMedia_consentFileRequired
                                    : _commercial && !_commercialAuthorized
                                        ? l.identityMedia_commercialRequired
                                        : cost == null || cost <= 0 || cost > 25
                                            ? l.identityMedia_costInvalid
                                            : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(identityMediaRepositoryProvider).submit({
        'operation': _operation,
        'identity_basis': _basis,
        'subject_reference': subject,
        'idempotency_key': _key(),
        'synthetic_media_disclosure_accepted': 'true',
        'approved_max_cost_usd': cost!.toStringAsFixed(2),
        'script': _script.text.trim(),
        'estimated_duration_seconds': '10',
        'rights_attestation_accepted': '${_basis == 'self' && _selfAttestation}',
        'commercial_use_requested': '$_commercial',
        'commercial_use_authorized': '$_commercialAuthorized',
        'claims_real_identity': '$realPerson',
        if (realPerson) 'named_real_person_reference': subject,
      }, Map.of(_files));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.identityMedia_queued)));
      setState(_reset);
      ref.invalidate(identityExecutionsProvider);
      ref.invalidate(identityCapabilitiesProvider);
    } on Object catch (error) {
      if (mounted) setState(() => _error = identityError(l, error, l.identityMedia_executionError));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final executions = ref.watch(identityExecutionsProvider);
    // Follow running jobs, as the website does every 4 seconds.
    final running = executions.value?.any((e) => e.active) ?? false;
    if (running && _poll == null) {
      _poll = Timer.periodic(const Duration(seconds: 4), (_) => ref.invalidate(identityExecutionsProvider));
    } else if (!running && _poll != null) {
      _poll?.cancel();
      _poll = null;
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(l.identityMedia_title),
        actions: [
          IconButton(
            tooltip: l.identityMedia_refresh,
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(identityCapabilitiesProvider);
              ref.invalidate(identityRequestsProvider);
              ref.invalidate(identityExecutionsProvider);
            },
          ),
        ],
      ),
      body: AsyncView(
        value: ref.watch(identityCapabilitiesProvider),
        onRetry: () => ref.invalidate(identityCapabilitiesProvider),
        builder: (caps) => _body(l, caps),
      ),
    );
  }

  Widget _body(AppLocalizations l, IdentityCapabilities caps) {
    final theme = Theme.of(context);
    if (!caps.planEntitled) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        EmptyState(
          key: const Key('identity-plan'),
          icon: Icons.workspace_premium_outlined,
          title: l.identityMedia_title,
          message: l.app_identityMediaPlan,
        ),
      ]);
    }
    final op = caps.operation(_operation);
    final realPerson = _basis != 'fictional_inspired';
    final licensed = _basis == 'licensed_public_figure';
    final grantOk = !realPerson || (op?.owner?.covers(_basis, _subject.text) ?? false);
    final runtimeReady = (op?.runtimeReady ?? false) && caps.workerLive && caps.providerConfigured;
    final limitReached = caps.dailyLimit > 0 && caps.usedToday >= caps.dailyLimit;
    final canRun = runtimeReady && !licensed && grantOk && !limitReached && !(op?.acceptancePending ?? false);
    final pending = (ref.watch(identityRequestsProvider).value ?? const <IdentityAccessRequest>[]).any(
      (r) =>
          r.status == 'pending' &&
          r.operation == _operation &&
          r.basis == _basis &&
          r.subject.trim().toLowerCase() == _subject.text.trim().toLowerCase(),
    );
    final inputs = identityInputs(_operation);
    const gap = SizedBox(height: 12);

    Widget fileButton(String field, String kind, String label) => OutlinedButton.icon(
          key: Key('identity-file-$field'),
          onPressed: _busy ? null : () => _pick(field, kind),
          icon: Icon(_files.containsKey(field) ? Icons.check_circle_outline : Icons.upload_file),
          label: Text(_files[field]?.filename ?? label, overflow: TextOverflow.ellipsis),
        );

    return ListView(
      key: const Key('identity-list'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(l.identityMedia_description, style: theme.textTheme.bodySmall),
        gap,
        if (caps.dailyLimit > 0)
          Chip(
            key: const Key('identity-usage'),
            avatar: const Icon(Icons.today_outlined, size: 18),
            // Generated placeholders are alphabetical: (limit, used).
            label: Text(l.app_identityMediaUsage(caps.dailyLimit, caps.usedToday)),
          ),
        if (limitReached) Notice(key: const Key('identity-limit'), text: l.app_identityMediaLimitReached),
        Notice(text: '${l.identityMedia_policyTitle}. ${l.identityMedia_policyCopy}'),
        gap,
        DropdownButtonFormField<String>(
          key: const Key('identity-operation'),
          initialValue: _operation,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.identityMedia_operationLabel),
          items: [
            for (final o in identityOperations)
              DropdownMenuItem(
                value: o,
                child: Text(
                  '${operationLabel(l, o)}'
                  '${(caps.operation(o)?.acceptancePending ?? false) ? ' — ${l.identityMedia_acceptancePending}' : ''}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _busy ? null : (v) => setState(() {
                _operation = v ?? _operation;
                _reset();
              }),
        ),
        gap,
        DropdownButtonFormField<String>(
          key: const Key('identity-basis'),
          initialValue: _basis,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.identityMedia_basisLabel),
          items: [
            for (final b in identityBases)
              DropdownMenuItem(
                value: b,
                child: Text(
                  b == 'licensed_public_figure' ? '${basisLabel(l, b)} — ${l.identityMedia_licensedUnavailable}' : basisLabel(l, b),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _busy ? null : (v) => setState(() {
                _basis = v ?? _basis;
                _reset();
              }),
        ),
        gap,
        TextField(
          key: const Key('identity-subject'),
          controller: _subject,
          enabled: !_busy,
          inputFormatters: [LengthLimitingTextInputFormatter(200)],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: l.identityMedia_subject, hintText: l.identityMedia_subjectPlaceholder),
        ),
        gap,
        Text(
          !runtimeReady
              ? l.identityMedia_runtimePending
              : licensed
                  ? l.identityMedia_licensedPending
                  : realPerson && !grantOk
                      ? l.identityMedia_ownerRequiredCopy
                      : realPerson
                          ? l.identityMedia_ownerGrantedCopy
                          : l.identityMedia_runtimeReady,
          key: const Key('identity-gate'),
          style: theme.textTheme.bodySmall,
        ),
        if (realPerson && !licensed && !grantOk) ...[
          gap,
          TextField(
            key: const Key('identity-reason'),
            controller: _reason,
            enabled: !_busy,
            inputFormatters: [LengthLimitingTextInputFormatter(1000)],
            decoration: InputDecoration(labelText: l.identityMedia_requestReason),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('identity-request-approval'),
            onPressed: _busy || pending ? null : _requestApproval,
            icon: const Icon(Icons.how_to_reg_outlined),
            label: Text(pending ? l.identityMedia_approvalPending : l.identityMedia_requestApproval),
          ),
        ],
        gap,
        TextField(
          key: const Key('identity-script'),
          controller: _script,
          enabled: !_busy,
          minLines: 2,
          maxLines: 6,
          inputFormatters: [LengthLimitingTextInputFormatter(10000)],
          decoration: InputDecoration(labelText: l.identityMedia_script),
        ),
        gap,
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (inputs.image) fileButton('source_image', 'image', l.identityMedia_sourceImage),
          if (inputs.audio)
            fileButton(
              'source_audio',
              _operation == 'voice_transform' ? 'wav' : 'audio',
              inputs.audioOptional ? l.identityMedia_sourceAudioOptional : l.identityMedia_sourceAudioRequired,
            ),
          if (inputs.targetVoice) fileButton('target_voice_audio', 'wav', l.identityMedia_targetVoiceAudioRequired),
          if (inputs.video) fileButton('source_video', 'video', l.identityMedia_sourceVideo),
          if (_basis == 'consented_person') fileButton('rights_evidence_file', 'evidence', l.identityMedia_consentEvidence),
        ]),
        if (_basis == 'self')
          CheckboxListTile(
            key: const Key('identity-self'),
            contentPadding: EdgeInsets.zero,
            value: _selfAttestation,
            onChanged: _busy ? null : (v) => setState(() => _selfAttestation = v ?? false),
            title: Text(l.identityMedia_selfAttestation, style: theme.textTheme.bodySmall),
          ),
        CheckboxListTile(
          key: const Key('identity-commercial'),
          contentPadding: EdgeInsets.zero,
          value: _commercial,
          onChanged: _busy ? null : (v) => setState(() => _commercial = v ?? false),
          title: Text(l.identityMedia_commercialRequested, style: theme.textTheme.bodySmall),
        ),
        if (_commercial)
          CheckboxListTile(
            key: const Key('identity-commercial-ok'),
            contentPadding: EdgeInsets.zero,
            value: _commercialAuthorized,
            onChanged: _busy ? null : (v) => setState(() => _commercialAuthorized = v ?? false),
            title: Text(l.identityMedia_commercialAuthorized, style: theme.textTheme.bodySmall),
          ),
        CheckboxListTile(
          key: const Key('identity-disclosure'),
          contentPadding: EdgeInsets.zero,
          value: _disclosure,
          onChanged: _busy ? null : (v) => setState(() => _disclosure = v ?? false),
          title: Text(l.identityMedia_disclosure, style: theme.textTheme.bodySmall),
        ),
        TextField(
          key: const Key('identity-cost'),
          controller: _cost,
          enabled: !_busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: InputDecoration(labelText: l.identityMedia_costAuthorization, helperText: l.identityMedia_costAuthorizationCopy, helperMaxLines: 3),
        ),
        if (_error != null) ...[
          gap,
          Text(_error!, key: const Key('identity-error'), style: TextStyle(color: theme.colorScheme.error)),
        ],
        gap,
        FilledButton.icon(
          key: const Key('identity-generate'),
          onPressed: _busy || !canRun ? null : () => _submit(caps),
          icon: const Icon(Icons.auto_awesome),
          label: Text(l.identityMedia_generate),
        ),
        const SizedBox(height: 24),
        Text(l.identityMedia_recentTitle, style: theme.textTheme.titleMedium),
        Text(l.identityMedia_recentCopy, style: theme.textTheme.bodySmall),
        AsyncView(
          value: ref.watch(identityExecutionsProvider),
          onRetry: () => ref.invalidate(identityExecutionsProvider),
          builder: (rows) => rows.isEmpty
              ? Padding(padding: const EdgeInsets.only(top: 8), child: Text(l.identityMedia_noExecutions))
              : Column(children: [
                  for (final e in rows)
                    Card(
                      key: Key('identity-execution-${e.id}'),
                      child: ListTile(
                        title: Text('${operationLabel(l, e.operation)} · ${basisLabel(l, e.basis)}'),
                        subtitle: Text([
                          e.subject,
                          '${l.identityMedia_status}: ${e.status}',
                          '${l.identityMedia_cost}: ${e.actualCost == null ? l.identityMedia_costUnknown : '\$${e.actualCost!.toStringAsFixed(2)}'}',
                        ].join('\n')),
                        isThreeLine: true,
                        trailing: e.outputReady
                            ? IconButton(
                                key: Key('identity-download-${e.id}'),
                                tooltip: l.identityMedia_download,
                                icon: const Icon(Icons.download),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  try {
                                    final file = await ref.read(identityMediaRepositoryProvider).download(e);
                                    await ref.read(fileSharerProvider)(file);
                                  } on Object catch (error) {
                                    messenger.showSnackBar(
                                      SnackBar(content: Text(identityError(l, error, l.identityMedia_downloadError))),
                                    );
                                  }
                                },
                              )
                            : e.active
                                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                : null,
                      ),
                    ),
                ]),
        ),
      ],
    );
  }
}
