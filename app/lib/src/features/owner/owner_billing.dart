import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import 'owner_session.dart';

/// A fresh key for one money-moving command, so a retried tap never runs twice.
String ownerIdempotencyKey() {
  final random = Random.secure();
  return 'owner-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

/// The web console's billing screen (`/billing/owner/*`) on the private channel.
/// The overview stays a JSON map: it is a read-only report the screen walks.
class OwnerBillingRepository {
  OwnerBillingRepository(this._api);
  final ApiClient _api;

  Future<Map<String, Object?>> overview() => _api.getJson('/billing/owner/overview');

  Future<Map<String, Object?>> updateAccount(String organizationId, {String? planCode, int? seats, String? action}) =>
      _api.patchJson('/billing/owner/accounts/${Uri.encodeComponent(organizationId)}', body: {
        'plan_code': ?planCode,
        'seats': ?seats,
        'action': ?action,
      });

  Future<Map<String, Object?>> createCoupon({
    required String code,
    required bool percent,
    required num value,
    String? currency,
    int? maxRedemptions,
    DateTime? expiresAt,
  }) =>
      _api.postJson('/billing/owner/coupons', retry: false, body: {
        'code': code,
        'discount_type': percent ? 'percent' : 'fixed',
        if (percent) 'percent_off': value else 'amount_off_minor': value.toInt(),
        if (!percent) 'currency': ?currency,
        'max_redemptions': ?maxRedemptions,
        if (expiresAt != null) 'expires_at': expiresAt.toUtc().toIso8601String(),
      });

  Future<Map<String, Object?>> saveTax({
    required String code,
    required String countryCode,
    required double percentage,
    required bool inclusive,
  }) =>
      _api.postJson('/billing/owner/taxes', retry: false, body: {
        'code': code,
        'country_code': countryCode.toUpperCase(),
        'percentage': percentage,
        'inclusive': inclusive,
      });

  Future<Map<String, Object?>> creditWallet(String organizationId, int amountMinor, String description) =>
      _api.postJson('/billing/owner/wallet/credit',
          retry: false,
          headers: {'Idempotency-Key': ownerIdempotencyKey()},
          body: {'organization_id': organizationId, 'amount_minor': amountMinor, 'description': description});

  Future<Map<String, Object?>> recordUsage(String organizationId, String metric, int quantity) =>
      _api.postJson('/billing/owner/usage',
          retry: false,
          headers: {'Idempotency-Key': ownerIdempotencyKey()},
          body: {'organization_id': organizationId, 'metric': metric, 'quantity': quantity});

  Future<Map<String, Object?>> settle(String transactionId, {required bool succeeded, String? reference, String? note}) =>
      _api.postJson('/billing/owner/transactions/${Uri.encodeComponent(transactionId)}/settle', retry: false, body: {
        'succeeded': succeeded,
        'external_reference': ?reference,
        'note': ?note,
      });

  Future<Map<String, Object?>> refund(String transactionId, int amountMinor, String reason) =>
      _api.postJson('/billing/owner/refunds',
          retry: false,
          headers: {'Idempotency-Key': ownerIdempotencyKey()},
          body: {'transaction_id': transactionId, 'amount_minor': amountMinor, 'reason': reason});

  /// The answer carries `license_key`, shown to the owner once.
  Future<Map<String, Object?>> issueLicense(String organizationId, int seats, {DateTime? expiresAt}) =>
      _api.postJson('/billing/owner/licenses', retry: false, body: {
        'organization_id': organizationId,
        'seats': seats,
        'expires_at': expiresAt?.toUtc().toIso8601String(),
      });

  Future<Map<String, Object?>> revokeLicense(String licenseId) =>
      _api.postJson('/billing/owner/licenses/${Uri.encodeComponent(licenseId)}/revoke', retry: false);

  Future<Map<String, Object?>> reconcile(String provider) =>
      _api.postJson('/billing/owner/reconcile', retry: false, body: {'provider': provider});

  Future<Map<String, Object?>> saveStoreMapping({
    required String store,
    required String planCode,
    required String periodCode,
    required String productId,
    String? basePlanId,
    String? offerId,
  }) =>
      _api.postJson('/billing/mobile-store/owner/mappings', retry: false, body: {
        'store': store,
        'plan_code': planCode,
        'period_code': periodCode,
        'product_id': productId,
        'base_plan_id': ?basePlanId,
        'offer_id': ?offerId,
        'active': true,
      });

  Future<Map<String, Object?>> setStoreMappingActive(String mappingId, bool active) =>
      _api.patchJson('/billing/mobile-store/owner/mappings/${Uri.encodeComponent(mappingId)}', body: {'active': active});
}

final ownerBillingRepositoryProvider =
    Provider<OwnerBillingRepository>((ref) => OwnerBillingRepository(ref.watch(ownerApiClientProvider)));

final ownerBillingProvider = FutureProvider.autoDispose<Map<String, Object?>>(
  (ref) => ref.watch(ownerBillingRepositoryProvider).overview(),
);

/// Small readers for the overview's loosely typed rows.
extension OwnerJson on Map<String, Object?> {
  String text(String key) => switch (this[key]) { null => '', final String s => s, final v => v.toString() };
  int integer(String key) => switch (this[key]) { final num n => n.toInt(), final String s => int.tryParse(s) ?? 0, _ => 0 };
  bool flag(String key) => this[key] == true;
  Map<String, Object?> child(String key) => switch (this[key]) { final Map<Object?, Object?> m => m.cast<String, Object?>(), _ => const {} };
  List<Map<String, Object?>> rows(String key) => [
        for (final row in (this[key] is List ? this[key] as List : const []))
          if (row is Map) row.cast<String, Object?>(),
      ];
}

/// Minor units as a readable amount: 1250 USD → "12.50 USD".
String ownerMoney(int minor, String currency) {
  const zeroDecimal = {'JPY', 'KRW', 'VND', 'CLP', 'ISK', 'UGX', 'XAF', 'XOF'};
  final code = currency.toUpperCase();
  final amount = zeroDecimal.contains(code) ? minor.toString() : (minor / 100).toStringAsFixed(2);
  return code.isEmpty ? amount : '$amount $code';
}

/// An ISO time as local "YYYY-MM-DD HH:MM" (the raw text when it is not a time).
String ownerDate(String iso) {
  final value = DateTime.tryParse(iso);
  if (value == null) return iso;
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}
