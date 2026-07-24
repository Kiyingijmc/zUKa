import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'auth_repository.dart';
import 'organiser_providers.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/zuka_button.dart';

/// §5A-R — organiser password reset by emailed CODE (F036).
///
/// Three steps behind ONE screen (`email → code → new password`), not three
/// pushed routes. The steps share state that must not be lost between them —
/// the email the code was issued for, the resend cooldown, and (after step 2) a
/// live recovery session — and a pushed route stack makes it far too easy to
/// strand a user half-way with a verified code and no way back to it.
///
/// A typed code rather than a deep link, by design: see the §5A-R block in
/// [AuthRepository]. No `liveCoral` anywhere — coral belongs to `go_live` alone.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  /// Popped to [SignInScreen] when the password was actually changed, so it can
  /// raise its confirmation banner.
  static const resetCompleted = true;

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

enum _Step { email, code, password }

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();

  _Step _step = _Step.email;
  bool _obscure = true;
  bool _submitting = false;

  // Field-level errors (null = clean).
  String? _emailError;
  String? _codeError;
  String? _passwordError;

  // Banner slot (auth / rate-limit / offline / the deliberate generic "sent").
  String? _banner;
  bool _bannerOffline = false;

  /// Seconds left before another code may be requested. Driven by [_ticker];
  /// 0 = the resend affordance is live.
  int _cooldown = 0;
  Timer? _ticker;

  /// True once the password was actually changed — so [dispose] knows the
  /// recovery session was already handed over to [AuthRepository.setNewPassword]
  /// and must not be signed out a second time.
  bool _completed = false;

  /// Captured in [initState] so [dispose] can reach it: `ref.read` during
  /// disposal is not a promise worth relying on, and the abandon-path sign-out
  /// below is the one thing that MUST still run then.
  late final AuthRepository _auth;

  @override
  void initState() {
    super.initState();
    _auth = ref.read(authRepositoryProvider);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    // Abandon path: the user verified a code (which minted a real session) and
    // then walked away without setting a password. On a shared device that
    // session is exactly what this flow's code-not-deep-link posture exists to
    // avoid leaving behind. Fire-and-forget — dispose cannot await.
    if (_step == _Step.password && !_completed) {
      unawaited(_auth.discardRecoverySession());
    }
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  // ── cooldown ──────────────────────────────────────────────────────────────

  void _startCooldown(Duration d) {
    _ticker?.cancel();
    setState(() => _cooldown = d.inSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldown--);
      if (_cooldown <= 0) t.cancel();
    });
  }

  // ── step 1 · email ────────────────────────────────────────────────────────

  /// Sends (or re-sends) the code. [advance] is false for a resend, which stays
  /// on the code step.
  Future<void> _send({required bool advance}) async {
    FocusScope.of(context).unfocus();
    final email = _email.text.trim();
    // Deliberately permissive — the auth server is the real check (§5D idiom).
    final emailOk = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);
    if (!emailOk) {
      setState(() => _emailError = 'Enter a valid email.');
      return; // no network on an unparseable address
    }
    setState(() {
      _emailError = null;
      _submitting = true;
      _banner = null;
    });
    try {
      await _auth.requestPasswordReset(email);
      if (!mounted) return;
      // THE non-enumeration line. This copy is shown for a registered and an
      // unregistered email alike — we never learn which, and neither does the
      // person holding the phone. Do not "improve" it into a confirmation that
      // an account exists.
      setState(() {
        _submitting = false;
        _step = advance ? _Step.code : _step;
        _banner = 'If that email has a ZUKA account, we’ve sent it a 6-digit '
            'code. It expires in about an hour.';
        _bannerOffline = false;
      });
      // Started for BOTH outcomes, always the same length — the cooldown is
      // part of what keeps the two cases indistinguishable (see
      // [AuthRepository.resendCooldown]).
      _startCooldown(AuthRepository.resendCooldown);
    } on AuthFailure catch (e) {
      if (!mounted) return;
      _showBanner(e.userMessage, e.isNetwork);
      // A rate limit tells us how long to wait; adopt the server's number.
      // Offline/server errors sent no mail, so they start no cooldown.
      final wait = e.retryAfter;
      if (wait != null) _startCooldown(wait);
    }
  }

  // ── step 2 · code ─────────────────────────────────────────────────────────

  Future<void> _verify() async {
    FocusScope.of(context).unfocus();
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _codeError = 'Enter the code from your email.');
      return;
    }
    setState(() {
      _codeError = null;
      _submitting = true;
      _banner = null;
    });
    try {
      await _auth.verifyRecoveryCode(_email.text, code);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _step = _Step.password;
      });
    } on AuthFailure catch (e) {
      if (!mounted) return;
      // One message for wrong AND expired (see [AuthRepository.badCodeMessage]).
      // It lands as a field error, next to the thing the user can fix.
      if (e.isNetwork) {
        _showBanner(e.userMessage, true);
      } else {
        setState(() {
          _submitting = false;
          _codeError = e.userMessage;
        });
      }
    }
  }

  // ── step 3 · new password ─────────────────────────────────────────────────

  Future<void> _setPassword() async {
    FocusScope.of(context).unfocus();
    if (_password.text.length < 8) {
      setState(() => _passwordError = 'At least 8 characters.');
      return;
    }
    setState(() {
      _passwordError = null;
      _submitting = true;
      _banner = null;
    });
    try {
      await _auth.setNewPassword(_password.text);
      _completed = true; // setNewPassword already dropped the recovery session
      if (!mounted) return;
      Navigator.of(context).pop(ForgotPasswordScreen.resetCompleted);
    } on AuthFailure catch (e) {
      if (!mounted) return;
      _showBanner(e.userMessage, e.isNetwork);
    }
  }

  void _showBanner(String message, bool offline) {
    setState(() {
      _submitting = false;
      _banner = message;
      _bannerOffline = offline;
    });
  }

  /// Back within the flow. From the code step it returns to email (retyping a
  /// mistyped address is the commonest real recovery); from the password step
  /// it does NOT — the code is already spent, so stepping back would offer a
  /// dead action. There, back leaves the flow.
  void _back() {
    if (_step == _Step.code) {
      setState(() {
        _step = _Step.email;
        _banner = null;
        _codeError = null;
        _code.clear();
      });
    } else {
      Navigator.of(context).pop();
    }
  }

  // ── build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        leading: BackButton(onPressed: _submitting ? null : _back),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: ZukaSpacing.md),
              Text(
                'Reset your password.',
                textAlign: TextAlign.center,
                style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                _subtitle,
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.xl),
              if (_banner != null)
                FormBanner(message: _banner!, offline: _bannerOffline),
              ..._stepFields(),
            ],
          ),
        ),
      ),
    );
  }

  String get _subtitle => switch (_step) {
        _Step.email => 'We’ll email you a code.',
        _Step.code => 'Enter the code we emailed you.',
        _Step.password => 'Choose a new password.',
      };

  List<Widget> _stepFields() => switch (_step) {
        _Step.email => [
            ZukaTextField(
              label: 'Email',
              controller: _email,
              hint: 'you@example.com',
              error: _emailError,
              enabled: !_submitting,
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: ZukaSpacing.xl),
            ZukaButton(
              label: 'Send code',
              loading: _submitting,
              onPressed: () => _send(advance: true),
            ),
          ],
        _Step.code => [
            ZukaTextField(
              label: 'Code',
              controller: _code,
              hint: '123456',
              error: _codeError,
              enabled: !_submitting,
              maxLength: 6,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
            const SizedBox(height: ZukaSpacing.xl),
            ZukaButton(
              label: 'Check code',
              loading: _submitting,
              onPressed: _verify,
            ),
            const SizedBox(height: ZukaSpacing.md),
            TextButton(
              // Disabled for the whole cooldown; the countdown is the label, so
              // a dead button is never unexplained.
              onPressed: (_submitting || _cooldown > 0)
                  ? null
                  : () => _send(advance: false),
              child: Text(
                _cooldown > 0
                    ? 'Send another code in ${_cooldown}s'
                    : 'Send another code',
                style: ZukaTypography.caption.copyWith(
                  color: _cooldown > 0 ? ZukaColors.ink3 : ZukaColors.ink4,
                ),
              ),
            ),
          ],
        _Step.password => [
            ZukaTextField(
              label: 'New password',
              controller: _password,
              error: _passwordError,
              obscure: _obscure,
              enabled: !_submitting,
              suffix: IconButton(
                icon: Icon(
                  _obscure ? Icons.visibility_off : Icons.visibility,
                  color: ZukaColors.ink4,
                  size: 20,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            const SizedBox(height: ZukaSpacing.xl),
            ZukaButton(
              label: 'Set new password',
              loading: _submitting,
              onPressed: _setPassword,
            ),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              'You’ll sign in again with your new password.',
              textAlign: TextAlign.center,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
            ),
          ],
      };
}
