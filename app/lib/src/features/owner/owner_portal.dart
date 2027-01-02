import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import 'owner_session.dart';

/// The six languages the portal content is written in (portal_cms.SUPPORTED_LOCALES).
const portalLocales = ['ar', 'en', 'fr', 'de', 'es', 'tr'];

/// The owner's content settings (`/owner/portal`): a draft the owner edits, the
/// published version the app reads from `/portal/published`, and the history.
class OwnerPortalRepository {
  OwnerPortalRepository(this._api);
  final ApiClient _api;

  Future<Map<String, Object?>> snapshot() => _api.getJson('/owner/portal');

  /// Replaces the whole draft; the backend validates it before keeping it.
  Future<Map<String, Object?>> saveDraft(Map<String, Object?> configuration) =>
      _api.putJson('/owner/portal/draft', body: {'configuration': configuration});

  Future<Map<String, Object?>> publish() => _api.postJson('/owner/portal/publish', retry: false);

  Future<Map<String, Object?>> rollback(int version) => _api.postJson('/owner/portal/rollback/$version', retry: false);

  Future<Map<String, Object?>> resetDraft() => _api.postJson('/owner/portal/reset-draft', retry: false);
}

final ownerPortalRepositoryProvider =
    Provider<OwnerPortalRepository>((ref) => OwnerPortalRepository(ref.watch(ownerApiClientProvider)));

final ownerPortalProvider =
    FutureProvider.autoDispose<Map<String, Object?>>((ref) => ref.watch(ownerPortalRepositoryProvider).snapshot());

/// A deep, mutable copy of JSON data.
Map<String, Object?> portalCopy(Map<String, Object?> value) =>
    (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();

/// `{"ar": "...", "en": "..."}`: text written per language.
bool isLocalizedText(Object? value) =>
    value is Map &&
    value.isNotEmpty &&
    value.keys.every((k) => portalLocales.contains(k)) &&
    value.values.every((v) => v is String);

/// A new section id that passes the backend's SAFE_ID rule.
String newPortalId(String prefix) {
  final random = Random.secure();
  return '$prefix-${List.generate(4, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

/// An empty text in every language.
Map<String, Object?> emptyLocalized() => {for (final l in portalLocales) l: ''};
