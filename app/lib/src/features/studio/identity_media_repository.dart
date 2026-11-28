import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/providers.dart';

String _s(Object? v, [String f = '']) => v is String ? v : f;
int _i(Object? v) => v is num ? v.toInt() : 0;
List<String> _strings(Object? v) => v is List ? v.whereType<String>().toList() : const [];
Map<String, Object?> _map(Object? v) => v is Map ? v.cast<String, Object?>() : const {};
List<Map<String, Object?>> _rows(Object? v) =>
    v is List ? [for (final r in v) if (r is Map) r.cast<String, Object?>()] : const [];

const identityOperations = [
  'voice_clone',
  'talking_head',
  'avatar_generation',
  'face_reenactment',
  'lip_sync',
  'voice_transform',
  'face_swap',
];

const identityBases = ['fictional_inspired', 'self', 'consented_person', 'licensed_public_figure'];

/// Which source files an operation needs (the backend's own table).
({bool image, bool audio, bool video, bool targetVoice, bool audioOptional}) identityInputs(String operation) =>
    switch (operation) {
      'voice_clone' => (image: false, audio: true, video: false, targetVoice: false, audioOptional: false),
      'voice_transform' => (image: false, audio: true, video: false, targetVoice: true, audioOptional: false),
      'lip_sync' => (image: false, audio: true, video: true, targetVoice: false, audioOptional: false),
      'face_reenactment' || 'talking_head' || 'avatar_generation' || 'face_swap' =>
        (image: true, audio: true, video: false, targetVoice: false, audioOptional: true),
      _ => (image: false, audio: false, video: false, targetVoice: false, audioOptional: false),
    };

@immutable
class OwnerOverride {
  const OwnerOverride({required this.allowed, required this.bases, required this.subjectScope, this.subjectReference});
  final bool allowed;
  final List<String> bases;
  final String subjectScope;
  final String? subjectReference;

  factory OwnerOverride.fromJson(Map<String, Object?> j) => OwnerOverride(
        allowed: j['allowed'] == true,
        bases: _strings(j['identity_bases']),
        subjectScope: _s(j['subject_scope'], 'exact'),
        subjectReference: j['subject_reference'] as String?,
      );

  /// The website's rule: the grant covers this basis, and any subject or the exact one.
  bool covers(String basis, String subject) {
    if (!allowed || !bases.contains(basis)) return false;
    if (subjectScope == 'any') return true;
    return subject.trim().isNotEmpty && (subjectReference ?? '').trim().toLowerCase() == subject.trim().toLowerCase();
  }
}

@immutable
class IdentityOperation {
  const IdentityOperation({required this.operation, required this.runtimeReady, required this.acceptancePending, this.owner});
  final String operation;
  final bool runtimeReady;
  final bool acceptancePending;
  final OwnerOverride? owner;

  factory IdentityOperation.fromJson(Map<String, Object?> j) => IdentityOperation(
        operation: _s(j['operation']),
        runtimeReady: j['runtime_ready'] == true,
        acceptancePending: j['acceptance_pending'] == true,
        owner: j['owner_override'] is Map ? OwnerOverride.fromJson(_map(j['owner_override'])) : null,
      );
}

@immutable
class IdentityCapabilities {
  const IdentityCapabilities({
    required this.operations,
    required this.workerLive,
    required this.providerConfigured,
    required this.planEntitled,
    required this.dailyLimit,
    required this.usedToday,
  });
  final List<IdentityOperation> operations;
  final bool workerLive;
  final bool providerConfigured;

  /// Business plan (owner decision 2026-11-27); false hides the form behind an upgrade notice.
  final bool planEntitled;
  final int dailyLimit;
  final int usedToday;

  IdentityOperation? operation(String id) => operations.where((o) => o.operation == id).firstOrNull;

  factory IdentityCapabilities.fromJson(Map<String, Object?> j) => IdentityCapabilities(
        operations: [for (final r in _rows(j['operations'])) IdentityOperation.fromJson(r)],
        workerLive: j['worker_live'] == true,
        providerConfigured: j['provider_configured'] == true,
        // An older backend without the field: let the server decide on submit.
        planEntitled: j['plan_entitled'] != false,
        dailyLimit: _i(j['daily_limit']),
        usedToday: _i(j['used_today']),
      );
}

@immutable
class IdentityAccessRequest {
  const IdentityAccessRequest({required this.operation, required this.basis, required this.subject, required this.status});
  final String operation;
  final String basis;
  final String subject;
  final String status;

  factory IdentityAccessRequest.fromJson(Map<String, Object?> j) => IdentityAccessRequest(
        operation: _s(j['operation']),
        basis: _s(j['identity_basis']),
        subject: _s(j['subject_reference']),
        status: _s(j['review_status']),
      );
}

@immutable
class IdentityExecution {
  const IdentityExecution({
    required this.id,
    required this.operation,
    required this.basis,
    required this.subject,
    required this.status,
    required this.outputReady,
    required this.maxCost,
    required this.actualCost,
  });
  final String id;
  final String operation;
  final String basis;
  final String subject;
  final String status;
  final bool outputReady;
  final double maxCost;
  final double? actualCost;

  static const _terminal = {'completed', 'failed', 'cancelled', 'blocked', 'needs_review'};
  bool get active => !_terminal.contains(status);

  factory IdentityExecution.fromJson(Map<String, Object?> j) => IdentityExecution(
        id: _s(j['execution_id']),
        operation: _s(j['operation']),
        basis: _s(j['identity_basis']),
        subject: _s(j['subject_reference']),
        status: _s(j['status']),
        outputReady: j['output_ready'] == true,
        maxCost: (j['max_cost_authorization_usd'] as num?)?.toDouble() ?? 0,
        actualCost: (j['actual_cost_usd'] as num?)?.toDouble(),
      );
}

/// Governed face and voice media, the same routes as vip-frontend/src/lib/identity-media-api.ts.
class IdentityMediaRepository {
  IdentityMediaRepository(this._api);
  final ApiClient _api;
  static const _base = '/studio/identity-media';

  Future<IdentityCapabilities> capabilities() async =>
      IdentityCapabilities.fromJson(await _api.getJson('$_base/capabilities'));

  Future<List<IdentityAccessRequest>> requests() async =>
      [for (final r in _rows((await _api.getJson('$_base/access-requests'))['requests'])) IdentityAccessRequest.fromJson(r)];

  Future<List<IdentityExecution>> executions() async =>
      [for (final r in _rows((await _api.getJson('$_base/executions'))['executions'])) IdentityExecution.fromJson(r)];

  Future<void> requestAccess({
    required String operation,
    required String basis,
    required String subject,
    required String reason,
  }) async =>
      _api.postForm(
        '$_base/access-requests',
        {'operation': operation, 'identity_basis': basis, 'subject_reference': subject, 'reason': reason},
        auth: true,
      );

  Future<IdentityExecution> submit(Map<String, String> fields, Map<String, UploadPart> files) async =>
      IdentityExecution.fromJson(await _api.postMultipartFiles('$_base/executions', fields: fields, files: files));

  Future<DownloadedFile> download(IdentityExecution e) =>
      _api.download('$_base/executions/${Uri.encodeComponent(e.id)}/download', fallbackName: 'identity-media-${e.id}');
}

final identityMediaRepositoryProvider =
    Provider<IdentityMediaRepository>((ref) => IdentityMediaRepository(ref.watch(apiClientProvider)));
final identityCapabilitiesProvider =
    FutureProvider.autoDispose<IdentityCapabilities>((ref) => ref.watch(identityMediaRepositoryProvider).capabilities());
final identityRequestsProvider = FutureProvider.autoDispose<List<IdentityAccessRequest>>(
  (ref) async {
    try {
      return await ref.watch(identityMediaRepositoryProvider).requests();
    } on Object {
      return const <IdentityAccessRequest>[];
    }
  },
);
final identityExecutionsProvider =
    FutureProvider.autoDispose<List<IdentityExecution>>((ref) => ref.watch(identityMediaRepositoryProvider).executions());
