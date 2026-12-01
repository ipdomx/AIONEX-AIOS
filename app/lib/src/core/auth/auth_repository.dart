import '../api/api_client.dart';
import '../api/api_exception.dart';
import 'models.dart';
import 'passkey_device.dart';

/// The Super Owner signs in only through the private owner console.
class OwnerConsoleOnlyException implements Exception {
  const OwnerConsoleOnlyException();
}

/// Someone other than the Super Owner tried the owner console.
class NotOwnerException implements Exception {
  const NotOwnerException();
}

/// Sign-in, session restore and sign-out against /api/v1/auth.
///
/// With [ownerConsole] the same calls run on the private control-plane channel
/// and accept only the Super Owner (the public app accepts everyone else).
class AuthRepository {
  AuthRepository(this._api, {this.ownerConsole = false});

  final ApiClient _api;
  final bool ownerConsole;

  void _checkRole(AppUser user) {
    if (ownerConsole && !user.isSuperOwner) throw const NotOwnerException();
    if (!ownerConsole && user.isSuperOwner) throw const OwnerConsoleOnlyException();
  }

  Future<LoginOutcome> login(String email, String password) async {
    final json = await _api.postForm('/auth/login', {'username': email.trim(), 'password': password});
    return _outcome(json);
  }

  /// Providers switched on by the owner. Empty when social sign-in is off.
  Future<List<SocialProvider>> socialProviders() async =>
      SocialProvider.listFromJson(await _api.getJson('/auth/firebase/social/public', auth: false));

  /// Exchange a provider's Firebase ID token for an AIONEX session (or an MFA
  /// challenge). An identity without an account throws
  /// [SocialRegistrationRequired] carrying a one-use sign-up token.
  Future<LoginOutcome> socialSignIn(String idToken) async {
    try {
      final json = await _api.postJson(
        '/auth/firebase/social/session',
        body: {'id_token': idToken},
        auth: false,
        retry: false,
      );
      return _outcome(json);
    } on ApiException catch (error) {
      if (error.code != 'ACCOUNT_REGISTRATION_REQUIRED') rethrow;
    }
    final prepared = await _api.postJson(
      '/auth/firebase/social/registration/prepare',
      body: {'id_token': idToken},
      auth: false,
      retry: false,
    );
    throw SocialRegistrationRequired(SocialRegistration.fromJson(prepared));
  }

  /// Sign in with the mobile number the account registered with: Firebase's
  /// SMS ID token for [phoneNumber]. Throws [PhoneAccountMissing] when no
  /// account uses that number.
  Future<LoginOutcome> phoneSignIn(String idToken, String phoneNumber) async {
    try {
      return _outcome(await _api.postJson(
        '/auth/firebase/phone/session',
        body: {'id_token': idToken, 'phone_number': phoneNumber},
        auth: false,
        retry: false,
      ));
    } on ApiException catch (error) {
      if (error.code == 'ACCOUNT_REGISTRATION_REQUIRED') throw const PhoneAccountMissing();
      rethrow;
    }
  }

  /// Whether the owner has passkeys switched on (GET /auth/passkeys/public).
  Future<bool> passkeysEnabled() async =>
      (await _api.getJson('/auth/passkeys/public', auth: false))['enabled'] == true;

  /// Passkey sign-in: the server's options, the phone's passkey sheet, then the
  /// signed answer back. A passkey is already two factors, so no MFA code follows
  /// (the website's rule too).
  Future<LoginOutcome> passkeySignIn(PasskeyDevice device) async {
    final ceremony = await _api.postJson('/auth/passkeys/authentication/options', body: const {}, auth: false, retry: false);
    final publicKey = ceremony['public_key'];
    final ceremonyId = ceremony['ceremony_id'];
    if (publicKey is! Map || ceremonyId is! String) throw const FormatException('Passkey options are incomplete');
    final credential = await device.use(publicKey.cast<String, Object?>());
    final json = await _api.postJson(
      '/auth/passkeys/authentication/verify',
      body: {'ceremony_id': ceremonyId, 'credential': credential},
      auth: false,
      retry: false,
    );
    return _outcome(json);
  }

  Future<LoginOutcome> _outcome(Map<String, Object?> json) async {
    if (json['mfa_required'] == true) {
      final token = json['challenge_token'];
      if (token is! String || token.isEmpty) throw const FormatException('MFA challenge is incomplete');
      final seconds = json['expires_in'];
      return LoginNeedsMfa(
        MfaChallenge(challengeToken: token, expiresIn: Duration(seconds: seconds is num ? seconds.toInt() : 300)),
      );
    }
    return LoginSucceeded(await _accept(SessionGrant.fromJson(json)));
  }

  Future<RegistrationPolicy> registrationPolicy() async =>
      RegistrationPolicy.fromJson(await _api.getJson('/auth/free-tier/public', auth: false));

  /// Free sign-up; the response is a normal session, so the user is signed in.
  Future<AppUser> register(RegistrationForm form) async {
    final json = await _api.postJson('/auth/register/free', body: form.toJson(), auth: false, retry: false);
    return _accept(SessionGrant.fromJson(json));
  }

  Future<AppUser> completeMfa(MfaChallenge challenge, String code) async {
    final json = await _api.postJson(
      '/auth/mfa/challenge',
      body: {'challenge_token': challenge.challengeToken, 'code': code.trim()},
      auth: false,
      retry: false,
    );
    return _accept(SessionGrant.fromJson(json));
  }

  /// Bring back the previous session on launch, or null when there is none.
  Future<AppUser?> restore() async {
    final store = _api.store;
    if (!store.usesCookies) {
      if (await store.readRefreshToken() == null) return null;
      if (store.accessToken == null && !await _api.refreshSession()) return null;
    }
    try {
      return await currentUser();
    } on ApiException catch (error) {
      if (error.failure == ApiFailure.unauthorized) return null;
      rethrow;
    }
  }

  Future<AppUser> currentUser() async {
    final user = AppUser.fromJson(await _api.getJson('/auth/me'));
    try {
      _checkRole(user);
    } on Object {
      await _api.store.clear();
      rethrow;
    }
    return user;
  }

  /// Revoke the session on the server, then forget it locally whatever happens.
  Future<void> logout() async {
    final store = _api.store;
    final refreshToken = await store.readRefreshToken();
    try {
      await _api.postJson(
        '/auth/logout',
        body: refreshToken == null ? const <String, Object?>{} : {'refresh_token': refreshToken},
        retry: false,
      );
    } on ApiException {
      // Offline or already expired: the local copy is still removed below.
    } finally {
      await store.clear();
    }
  }

  Future<AppUser> _accept(SessionGrant grant) async {
    try {
      _checkRole(grant.user);
    } on Object {
      await _api.store.clear();
      rethrow;
    }
    await _api.store.save(accessToken: grant.accessToken, refreshToken: grant.refreshToken);
    return grant.user;
  }
}

/// No AIONEX account was registered with this mobile number.
class PhoneAccountMissing implements Exception {
  const PhoneAccountMissing();
}
