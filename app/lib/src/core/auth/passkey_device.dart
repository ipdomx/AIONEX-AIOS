import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

/// The person closed the system sheet (or has no passkey on this device).
class PasskeyCancelled implements Exception {
  const PasskeyCancelled();
}

/// The phone's passkey manager: takes the server's WebAuthn options (the JSON the
/// website also gets) and returns the credential JSON the server verifies. On
/// Android the domain link comes from vip-e.net/.well-known/assetlinks.json, on
/// iPhone from apple-app-site-association (webcredentials:vip-e.net).
abstract class PasskeyDevice {
  Future<bool> supported();
  Future<Map<String, Object?>> create(Map<String, Object?> publicKey);
  Future<Map<String, Object?>> use(Map<String, Object?> publicKey);
}

class PlatformPasskeyDevice implements PasskeyDevice {
  PlatformPasskeyDevice([PasskeyAuthenticator? authenticator]) : _authenticator = authenticator ?? PasskeyAuthenticator();

  final PasskeyAuthenticator _authenticator;

  @override
  Future<bool> supported() async {
    if (kIsWeb) return false;
    try {
      final availability = _authenticator.getAvailability();
      return switch (defaultTargetPlatform) {
        TargetPlatform.android => (await availability.android()).hasPasskeySupport,
        TargetPlatform.iOS => (await availability.iOS()).hasPasskeySupport,
        _ => false,
      };
    } on Object {
      return false;
    }
  }

  @override
  Future<Map<String, Object?>> create(Map<String, Object?> publicKey) async {
    try {
      final response = await _authenticator.register(RegisterRequestType.fromJson(publicKey.cast<String, dynamic>()));
      return response.toJson().cast<String, Object?>();
    } on PasskeyAuthCancelledException {
      throw const PasskeyCancelled();
    }
  }

  @override
  Future<Map<String, Object?>> use(Map<String, Object?> publicKey) async {
    try {
      final response = await _authenticator.authenticate(
        AuthenticateRequestType.fromJson(publicKey.cast<String, dynamic>(), preferImmediatelyAvailableCredentials: false),
      );
      return response.toJson().cast<String, Object?>();
    } on PasskeyAuthCancelledException {
      throw const PasskeyCancelled();
    } on NoCredentialsAvailableException {
      throw const PasskeyCancelled();
    }
  }
}

final passkeyDeviceProvider = Provider<PasskeyDevice>((ref) => PlatformPasskeyDevice());

/// Passkeys show only where the phone supports them and the server has them on.
final passkeysAvailableProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (kIsWeb) return false;
  return ref.watch(passkeyDeviceProvider).supported();
});
