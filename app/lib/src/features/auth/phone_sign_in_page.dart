import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_exception.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/auth/models.dart';
import '../../core/auth/session_controller.dart';
import '../../core/firebase/firebase_setup.dart';
import '../../widgets/notice.dart';

final _phonePattern = RegExp(r'^\+[1-9][0-9]{7,14}$');

/// Sign in with the mobile number the account was registered with: Firebase
/// sends the SMS, and the backend turns its proof into an AIONEX session.
class PhoneSignInPage extends ConsumerStatefulWidget {
  const PhoneSignInPage({super.key});

  @override
  ConsumerState<PhoneSignInPage> createState() => _PhoneSignInPageState();
}

class _PhoneSignInPageState extends ConsumerState<PhoneSignInPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;
  bool _noAccount = false;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final l = AppLocalizations.of(context);
    final phone = _phone.text.trim();
    if (!_phonePattern.hasMatch(phone)) {
      setState(() => _error = l.register_phoneFormatError);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _noAccount = false;
    });
    try {
      final token = await ref.read(phoneVerifierProvider).sendCode(phone);
      if (!mounted) return;
      if (token != null) {
        // Android read the SMS by itself.
        await _signIn(token);
      } else {
        setState(() => _codeSent = true);
      }
    } on StateError {
      if (mounted) setState(() => _error = l.register_phoneUnavailable);
    } on Object {
      if (mounted) setState(() => _error = l.register_phoneSendError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final l = AppLocalizations.of(context);
    if (_code.text.trim().length < 6) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await ref.read(phoneVerifierProvider).confirmCode(_code.text);
      await _signIn(token);
    } on Object {
      if (mounted) setState(() => _error = l.register_phoneConfirmError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn(String token) async {
    final l = AppLocalizations.of(context);
    try {
      final outcome = await ref.read(sessionProvider.notifier).signInWithPhone(token, _phone.text.trim());
      if (!mounted) return;
      if (outcome is LoginNeedsMfa) context.go('/login/mfa', extra: outcome.challenge);
    } on PhoneAccountMissing {
      if (mounted) {
        setState(() {
          _noAccount = true;
          _error = l.app_phoneNoAccount;
        });
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.app_signInWithPhone)),
      body: ListView(
        key: const Key('phone-sign-in'),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Text(l.app_phoneSignInHint, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 16),
          TextField(
            key: const Key('phone-number'),
            controller: _phone,
            enabled: !_busy && !_codeSent,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[+0-9]'))],
            decoration: InputDecoration(labelText: l.register_phoneNumber, helperText: l.register_phoneRule),
          ),
          if (_codeSent) ...[
            const SizedBox(height: 12),
            TextField(
              key: const Key('phone-code'),
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(labelText: l.register_verificationCode),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Notice(key: const Key('phone-error'), text: _error!, tone: NoticeTone.error),
          ],
          const SizedBox(height: 20),
          FilledButton(
            key: Key(_codeSent ? 'phone-confirm' : 'phone-send'),
            onPressed: _busy ? null : (_codeSent ? _confirm : _send),
            child: Text(_codeSent ? l.register_confirmCode : l.register_sendCode),
          ),
          if (_codeSent)
            TextButton(
              key: const Key('phone-change'),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _codeSent = false;
                        _code.clear();
                        _error = null;
                      }),
              child: Text(l.app_phoneChangeNumber),
            ),
          if (_noAccount)
            OutlinedButton(
              key: const Key('phone-register'),
              onPressed: () => context.go('/login/register'),
              child: Text(l.auth_createAccount),
            ),
        ],
      ),
    );
  }
}
