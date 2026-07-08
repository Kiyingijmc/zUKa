import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'auth_repository.dart';
import 'organiser_providers.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/zuka_button.dart';

/// §5A — minimal organiser sign-IN (A-minimal). Email + password, one primary
/// button. No sign-up, no reset, no provisioning UI this pass (founder mandate).
/// Owns its own submit state so the button spins and the banner shows on THIS
/// screen; on success the session provider flips and the host gate routes on.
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
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.userMessage;
        _offline = e.isNetwork;
      });
    }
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
              if (_error != null)
                FormBanner(message: _error!, offline: _offline),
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
              const SizedBox(height: ZukaSpacing.xl),
              ZukaButton(
                label: 'Sign in',
                loading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
