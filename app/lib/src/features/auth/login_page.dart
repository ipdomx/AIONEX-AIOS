import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/auth/models.dart';
import '../../core/auth/passkey_device.dart';
import '../../core/auth/session_controller.dart';
import '../../core/firebase/firebase_setup.dart';
import '../../core/providers.dart';
import '../../widgets/brand_header.dart';
import '../../widgets/error_text.dart';
import 'register_page.dart';

/// Google / Apple / Facebook buttons: only providers the owner switched on and
/// the phone can run (Firebase configured in this build). None on the web build.
final socialSignInProvidersProvider = FutureProvider.autoDispose<List<SocialProvider>>((ref) async {
  if (kIsWeb) return const [];
  if (!await ref.watch(firebaseReadyProvider.future)) return const [];
  try {
    final all = await ref.watch(authRepositoryProvider).socialProviders();
    final usable = [for (final p in all) if (FirebaseSocialSigner.providerFor(p.firebaseProvider) != null) p];
    // Apple's guideline: on iPhone, Sign in with Apple comes first.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      usable.sort((a, b) => (a.id == 'apple' ? 0 : 1).compareTo(b.id == 'apple' ? 0 : 1));
    }
    return usable;
  } on Object {
    return const [];
  }
});

/// "Sign in with mobile number": Firebase is in this build and phone
/// verification is switched on at the server. None on the web build.
final phoneSignInAvailableProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (kIsWeb) return false;
  if (!await ref.watch(firebaseReadyProvider.future)) return false;
  try {
    final public = await ref.watch(apiClientProvider).getJson('/auth/firebase/phone/public', auth: false);
    return public['enabled'] == true;
  } on Object {
    return false;
  }
});

/// "Sign in with a passkey": the phone supports them and the owner has them on.
final passkeySignInProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (!await ref.watch(passkeysAvailableProvider.future)) return false;
  try {
    return await ref.watch(authRepositoryProvider).passkeysEnabled();
  } on Object {
    return false;
  }
});

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final outcome = await ref.read(sessionProvider.notifier).signIn(_email.text, _password.text);
      if (!mounted) return;
      if (outcome is LoginNeedsMfa) context.go('/login/mfa', extra: outcome.challenge);
    } on Object catch (error) {
      if (mounted) setState(() => _error = describeLoginError(l, error));
    } finally {
      if (mounted) {
        _password.clear();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _social(SocialProvider provider) async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await ref.read(socialSignerProvider).idToken(provider.firebaseProvider);
      final outcome = await ref.read(sessionProvider.notifier).signInWithSocial(token);
      if (!mounted) return;
      if (outcome is LoginNeedsMfa) context.go('/login/mfa', extra: outcome.challenge);
    } on SocialSignInCancelled {
      // Closed the provider sheet: nothing to report.
    } on SocialRegistrationRequired catch (needed) {
      if (mounted) context.go('/login/register', extra: needed.registration);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = error is ApiException && error.failure == ApiFailure.server
            ? l.auth_socialUnavailable
            : error is ApiException || error is OwnerConsoleOnlyException
                ? describeLoginError(l, error)
                : l.auth_socialError);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _passkey() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final outcome = await ref.read(sessionProvider.notifier).signInWithPasskey(ref.read(passkeyDeviceProvider));
      if (!mounted) return;
      if (outcome is LoginNeedsMfa) context.go('/login/mfa', extra: outcome.challenge);
    } on PasskeyCancelled {
      // Closed the system sheet: nothing to report.
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = error is OwnerConsoleOnlyException || (error is ApiException && error.failure != ApiFailure.unauthorized)
            ? describeLoginError(l, error)
            : l.auth_passkeyError);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final passkeys = ref.watch(passkeySignInProvider).value ?? false;
    final phone = ref.watch(phoneSignInAvailableProvider).value ?? false;
    final session = ref.watch(sessionProvider).value;
    final socialProviders = ref.watch(socialSignInProvidersProvider).value ?? const <SocialProvider>[];
    final notice = switch (session) {
      SignedOut(notice: SignOutNotice.expired) => l.app_sessionExpired,
      SignedOut(notice: SignOutNotice.passwordChanged) => l.passwordRecovery_resetSuccess,
      SignedOut(notice: SignOutNotice.mfaDisabled) => l.profile_mfaDisabled,
      SignedOut(notice: SignOutNotice.accountDeleted) => l.app_accountDeleted,
      _ => null,
    };
    return Scaffold(
      body: AutofillGroup(
        child: Form(
          key: _formKey,
          child: FormColumn(
            children: [
              Center(
                // Owner mode: a long press opens its own two-layer gate (Cloudflare Access, then the owner account).
                child: GestureDetector(
                  key: const Key('login-brand'),
                  onLongPress: () => context.push('/owner'),
                  child: const BrandMark(),
                ),
              ),
              const SizedBox(height: 24),
              Text(l.auth_loginTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                l.auth_secureAccess,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 28),
              if (notice != null && _error == null) ...[
                _Banner(key: const Key('login-notice'), text: notice),
                const SizedBox(height: 16),
              ],
              TextFormField(
                key: const Key('login-email'),
                controller: _email,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username, AutofillHints.email],
                autocorrect: false,
                enableSuggestions: false,
                textDirection: TextDirection.ltr,
                inputFormatters: [LengthLimitingTextInputFormatter(254)],
                decoration: InputDecoration(labelText: l.auth_email),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text) ? null : l.auth_email;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const Key('login-password'),
                controller: _password,
                enabled: !_busy,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                textDirection: TextDirection.ltr,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                inputFormatters: [LengthLimitingTextInputFormatter(256)],
                onFieldSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: l.auth_password,
                  suffixIcon: IconButton(
                    tooltip: l.auth_password,
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (value) => (value == null || value.isEmpty) ? l.auth_password : null,
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const Key('forgot-password'),
                  onPressed: _busy ? null : () => context.go('/login/forgot'),
                  child: Text(l.auth_forgotPassword),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                _Banner(key: const Key('login-error'), text: _error!),
              ],
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('login-submit'),
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? l.auth_signingIn : l.auth_signIn),
              ),
              if (passkeys) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('login-passkey'),
                  onPressed: _busy ? null : _passkey,
                  icon: const Icon(Icons.fingerprint),
                  label: Text(l.auth_signInWithPasskey),
                ),
              ],
              if (phone) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('login-phone'),
                  onPressed: _busy ? null : () => context.push('/login/phone'),
                  icon: const Icon(Icons.sms_outlined),
                  label: Text(l.app_signInWithPhone),
                ),
              ],
              if (socialProviders.isNotEmpty) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Expanded(child: Divider()),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(l.auth_socialDivider, style: theme.textTheme.bodySmall),
                    ),
                    const Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 12),
                for (final provider in socialProviders) ...[
                  OutlinedButton.icon(
                    key: Key('social-${provider.id}'),
                    onPressed: _busy ? null : () => _social(provider),
                    icon: Icon(switch (provider.id) {
                      'apple' => Icons.apple,
                      'google' => Icons.g_mobiledata,
                      'facebook' => Icons.facebook,
                      _ => Icons.login,
                    }),
                    label: Text(l.app_continueWith(provider.label)),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
              const SizedBox(height: 8),
              TextButton(
                key: const Key('create-account'),
                onPressed: _busy
                    ? null
                    : () => kIsWeb ? openWebsiteRegistration(context) : context.go('/login/register'),
                child: Text('${l.auth_noAccount} ${l.auth_createAccount}'),
              ),
              Wrap(alignment: WrapAlignment.center, children: [
                TextButton(key: const Key('login-about'), onPressed: () => context.push('/info/about'), child: Text(l.nav_about)),
                TextButton(key: const Key('login-terms'), onPressed: () => context.push('/info/terms'), child: Text(l.footer_terms)),
                TextButton(key: const Key('login-privacy'), onPressed: () => context.push('/info/privacy'), child: Text(l.footer_privacy)),
              ]),
              const SizedBox(height: 12),
              Text(
                l.auth_securityNote,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Text(text, style: TextStyle(color: scheme.onPrimaryContainer)),
        ),
      ),
    );
  }
}
