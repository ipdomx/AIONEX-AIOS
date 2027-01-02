import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import 'owner_session.dart';

/// The web console's support desk, delivery queue, owner Telegram security and
/// notification rules (`/owner/support/*`, `/owner/communications/*`,
/// `/owner/notification-rules`), on the private channel.
class OwnerOpsRepository {
  OwnerOpsRepository(this._api);
  final ApiClient _api;

  static List<Map<String, Object?>> _rows(List<Object?> list) => [
        for (final row in list)
          if (row is Map) row.cast<String, Object?>(),
      ];

  // Support desk.
  Future<List<Map<String, Object?>>> supportRequests() async => _rows(await _api.getList('/owner/support/requests'));

  Future<Map<String, Object?>> supportRequest(String id) =>
      _api.getJson('/owner/support/requests/${Uri.encodeComponent(id)}');

  Future<Map<String, Object?>> reply(String id, String message, {bool internal = false}) =>
      _api.postJson('/owner/support/requests/${Uri.encodeComponent(id)}/messages',
          retry: false, body: {'message': message, 'visibility': internal ? 'internal' : 'requester'});

  Future<Map<String, Object?>> setSupportStatus(String id, String status) =>
      _api.patchJson('/owner/support/requests/${Uri.encodeComponent(id)}', body: {'status': status});

  Future<Map<String, Object?>> deleteSupportRequest(String id) =>
      _api.deleteJson('/owner/support/requests/${Uri.encodeComponent(id)}');

  // Communications.
  Future<Map<String, Object?>> communicationsOverview() => _api.getJson('/owner/communications/overview');

  Future<List<Map<String, Object?>>> deliveries() async => _rows(await _api.getList('/owner/communications/deliveries'));

  Future<Map<String, Object?>> retryDelivery(String id) =>
      _api.postJson('/owner/communications/deliveries/${Uri.encodeComponent(id)}/retry', retry: false);

  Future<Map<String, Object?>> telegramSecurity() => _api.getJson('/owner/communications/telegram/security');

  /// A one-time code the owner sends as `/auth CODE` to the private owner bot.
  Future<Map<String, Object?>> telegramChallenge() =>
      _api.postJson('/owner/communications/telegram/auth-challenge', retry: false);

  Future<Map<String, Object?>> revokeTelegramSession() => _api.deleteJson('/owner/communications/telegram/session');

  // Notification rules.
  Future<List<Map<String, Object?>>> notificationRules() async => _rows(await _api.getList('/owner/notification-rules'));

  Future<Map<String, Object?>> setRuleEnabled(String id, bool enabled) =>
      _api.patchJson('/owner/notification-rules/${Uri.encodeComponent(id)}', body: {'enabled': enabled});
}

final ownerOpsRepositoryProvider = Provider<OwnerOpsRepository>((ref) => OwnerOpsRepository(ref.watch(ownerApiClientProvider)));

final ownerSupportProvider =
    FutureProvider.autoDispose<List<Map<String, Object?>>>((ref) => ref.watch(ownerOpsRepositoryProvider).supportRequests());

final ownerSupportRequestProvider = FutureProvider.autoDispose.family<Map<String, Object?>, String>(
  (ref, id) => ref.watch(ownerOpsRepositoryProvider).supportRequest(id),
);

/// Everything the communications screen shows, loaded together like the web page.
typedef OwnerCommunications = ({
  Map<String, Object?> overview,
  List<Map<String, Object?>> deliveries,
  Map<String, Object?> telegram,
});

final ownerCommunicationsProvider = FutureProvider.autoDispose<OwnerCommunications>((ref) async {
  final repo = ref.watch(ownerOpsRepositoryProvider);
  final (overview, deliveries, telegram) =
      await (repo.communicationsOverview(), repo.deliveries(), repo.telegramSecurity()).wait;
  return (overview: overview, deliveries: deliveries, telegram: telegram);
});

final ownerNotificationRulesProvider =
    FutureProvider.autoDispose<List<Map<String, Object?>>>((ref) => ref.watch(ownerOpsRepositoryProvider).notificationRules());
