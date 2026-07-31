import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'auth_repository.dart';
import 'forgot_password_screen.dart';
import 'organiser_providers.dart';
import 'sign_up_screen.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/zuka_button.dart';

/// §5A — organiser sign-IN. Email + password, one primary button, a secondary
/// route to self-serve sign-UP (§5D, F003), and a reset-by-code escape hatch
/// (§5A-R, F036). Owns its own submit state so the button spins and the banner
/// shows on THIS screen; on success the session provider flips and the host gate
/// routes on.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;
  bool _offline = false;

  /// Set when §5A-R pops having actually changed the password. A success banner,
  /// not an error one — it shares the slot but never the tone.
  String? _success;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref
          .read(organiserSessionProvider.notifier)
          .signIn(_email.text, _password.text);
      // On success the host gate replaces this screen — nothing more to do.
    } on AuthFailure catch (e) {
      _showError(e.userMessage, e.isNetwork);
    } on ZukaRpcException catch (e) {
      // Confirm-then-provision: sign-in reached `register_person` (first confirmed
      // sign-in) and it was rejected or dropped — surface its mapped copy.
      _showError(e.userMessage, e.isNetwork);
    }
  }

  void _showError(String message, bool offline) {
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _error = message;
      _offline = offline;
      _success = null; // a fresh failure retires the stale confirmation
    });
  }

  /// §5A-R (F036). The reset flow signs its own recovery session out on success,
  /// so the user lands back here and signs in with the password they just chose
  /// — which is also how they find out it took.
  Future<void> _openReset() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const ForgotPasswordScreen()),
    );
    if (!mounted || done != ForgotPasswordScreen.resetCompleted) return;
    setState(() {
      _error = null;
      _success = 'Password changed. Sign in with your new one.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: ZukaSpacing.lg),
              Image.asset(
                'assets/brand/png/zuka-mark-512-transparent.png',
                height: 72,
                // A missing asset must never crash the sign-in screen.
                errorBuilder: (_, _, _) => Text(
                  'ZUKA',
                  textAlign: TextAlign.center,
                  style: ZukaTypography.display.copyWith(color: ZukaColors.ink5),
                ),
              ),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                'Sign in to host on ZUKA.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.xl),
              FormBannerSlot(
                banner: _error != null
                    ? FormBanner(
                        key: const ValueKey('error'),
                        message: _error!,
                        offline: _offline,
                      )
                    : _success != null
                        ? FormBanner.success(
                            key: const ValueKey('success'),
                            message: _success!,
                          )
                        : null,
              ),
              ZukaTextField(
                label: 'Email',
                controller: _email,
                hint: 'you@example.com',
                enabled: !_submitting,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: ZukaSpacing.md),
              ZukaTextField(
                label: 'Password',
                controller: _password,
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
              // Sits with the password field it rescues, not down in the
              // secondary-link stack — a locked-out organiser looks here.
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _submitting ? null : _openReset,
                  child: Text(
                    'Forgot password?',
                    style:
                        ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                  ),
                ),
              ),
              const SizedBox(height: ZukaSpacing.md),
              ZukaButton(
                label: 'Sign in',
                loading: _submitting,
                onPressed: _submit,
              ),
              const SizedBox(height: ZukaSpacing.md),
              // F003 §5D — self-serve sign-up. Pushed on top; on success it flips
              // the session and pops to reveal the Go-Live flow (this gate rebuilds).
              TextButton(
                onPressed: _submitting
                    ? null
                    : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SignUpScreen(),
                          ),
                        ),
                child: Text(
                  'New here? Create an account',
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
