import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/auth/models.dart';
import '../../core/auth/session_store.dart';
import '../../core/providers.dart';
import 'cf_access.dart';

/// Owner mode keeps its own session, apart from the app user's: a separate
/// keychain entry, the private channel, and the Cloudflare Access token.
final ownerSessionStoreProvider = Provider<SessionStore>(
  (ref) => kIsWeb ? CookieSessionStore() : SecureSessionStore(refreshKey: 'aionex.owner.refresh_token'),
);

final ownerApiClientProvider = Provider<ApiClient>((ref) {
  final access = ref.watch(cloudflareAccessProvider);
  return ApiClient(
    config: ref.watch(appConfigProvider),
    store: ref.watch(ownerSessionStoreProvider),
    trustedRoots: ref.watch(pinnedRootsProvider),
    baseUrl: ownerConsoleHost.replace(path: '/api/v1'),
    channel: 'private',
    requestHeaders: access.header,
  );
});

final ownerAuthRepositoryProvider =
    Provider<AuthRepository>((ref) => AuthRepository(ref.watch(ownerApiClientProvider), ownerConsole: true));

/// Where owner mode stands: which of the two layers is still missing.
sealed class OwnerState {
  const OwnerState();
}

final class OwnerNeedsAccess extends OwnerState {
  const OwnerNeedsAccess();
}

final class OwnerNeedsSignIn extends OwnerState {
  const OwnerNeedsSignIn();
}

final class OwnerSignedIn extends OwnerState {
  const OwnerSignedIn(this.owner);
  final AppUser owner;
}

class OwnerController extends AsyncNotifier<OwnerState> {
  @override
  Future<OwnerState> build() async {
    final access = await ref.read(cloudflareAccessProvider).current();
    if (access == null) return const OwnerNeedsAccess();
    try {
      final owner = await ref.read(ownerAuthRepositoryProvider).restore();
      return owner == null ? const OwnerNeedsSignIn() : OwnerSignedIn(owner);
    } on NotOwnerException {
      return const OwnerNeedsSignIn();
    }
  }

  /// Layer 1: Cloudflare Access in the browser.
  Future<void> signInToAccess() async {
    await ref.read(cloudflareAccessProvider).signIn();
    ref.invalidateSelf();
    await future;
  }

  /// Layer 2: the Super Owner account (an MFA challenge comes back as [LoginNeedsMfa]).
  Future<LoginOutcome> signIn(String email, String password) async {
    final outcome = await ref.read(ownerAuthRepositoryProvider).login(email, password);
    if (outcome is LoginSucceeded) state = AsyncData(OwnerSignedIn(outcome.user));
    return outcome;
  }

  Future<void> verifyMfa(MfaChallenge challenge, String code) async {
    final owner = await ref.read(ownerAuthRepositoryProvider).completeMfa(challenge, code);
    state = AsyncData(OwnerSignedIn(owner));
  }

  /// Leaves owner mode completely: the owner session and the Access token.
  Future<void> signOut() async {
    await ref.read(ownerAuthRepositoryProvider).logout();
    await ref.read(cloudflareAccessProvider).forget();
    state = const AsyncData(OwnerNeedsAccess());
  }
}

final ownerProvider = AsyncNotifierProvider<OwnerController, OwnerState>(OwnerController.new);
