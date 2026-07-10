import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'auth_repository.dart';
import 'organiser_providers.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/zuka_button.dart';

/// §5D — self-serve organiser sign-UP (F003). Display name + email + password +
/// DPPA data-processing consent (required) + marketing consent (optional, OFF by
/// default). Maps to Supabase Auth `signUp` → the `register_person` RPC; on success
/// the session provider flips and this pushed screen pops to reveal the Go-Live
/// flow. No coral here — coral is reserved for `go_live`.
class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key});

  @override
  ConsumerState<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends ConsumerState<SignUpScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _consentData = false;
  bool _consentMarketing = false;
  bool _submitting = false;

  // Field-level errors (null = clean).
  String? _nameError;
  String? _emailError;
  String? _passwordError;
  String? _consentError;

  // Banner (auth/RPC/offline).
  String? _banner;
  bool _bannerOffline = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Client validation BEFORE any network call (§5D). Returns true when clean.
  bool _validate() {
    final name = _name.text.trim();
    final email = _email.text.trim();
    final pw = _password.text;
    // A deliberately permissive email shape — the auth server is the real check.
    final emailOk = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);
    setState(() {
      _nameError = name.isEmpty ? 'Tell us who’s hosting.' : null;
      _emailError = emailOk ? null : 'Enter a valid email.';
      _passwordError = pw.length < 8 ? 'At least 8 characters.' : null;
      _consentError =
          _consentData ? null : 'Please agree so we can create your account.';
    });
    return _nameError == null &&
        _emailError == null &&
        _passwordError == null &&
        _consentError == null;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_validate()) return; // the tap surfaced the field errors; no network yet
    setState(() {
      _submitting = true;
      _banner = null;
    });
    try {
      await ref.read(organiserSessionProvider.notifier).signUp(
            email: _email.text,
            password: _password.text,
            displayName: _name.text,
            consentData: _consentData,
            consentMarketing: _consentMarketing,
          );
      // Success: the session flipped → the host gate now renders the Go-Live
      // flow underneath. Pop this pushed screen to reveal it.
      if (mounted) Navigator.of(context).pop();
    } on AuthFailure catch (e) {
      _showBanner(e.userMessage, e.isNetwork);
    } on ZukaRpcException catch (e) {
      // register_person rejection (e.g. 23514) or a network drop after auth.
      _showBanner(e.userMessage, e.isNetwork);
    }
  }

  void _showBanner(String message, bool offline) {
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _banner = message;
      _bannerOffline = offline;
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
              const SizedBox(height: ZukaSpacing.md),
              Text(
                'Host on ZUKA.',
                textAlign: TextAlign.center,
                style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                'Create your organiser account.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.xl),
              if (_banner != null)
                FormBanner(message: _banner!, offline: _bannerOffline),
              ZukaTextField(
                label: 'Display name',
                controller: _name,
                hint: 'Your name, or your venue’s',
                error: _nameError,
                enabled: !_submitting,
                maxLength: 80,
              ),
              const SizedBox(height: ZukaSpacing.md),
              ZukaTextField(
                label: 'Email',
                controller: _email,
                hint: 'you@example.com',
                error: _emailError,
                enabled: !_submitting,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: ZukaSpacing.md),
              ZukaTextField(
                label: 'Password',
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
              const SizedBox(height: ZukaSpacing.lg),
              _ConsentCheckbox(
                value: _consentData,
                enabled: !_submitting,
                label:
                    'I agree ZUKA can process my account data to run my events.',
                error: _consentError,
                onChanged: (v) => setState(() {
                  _consentData = v;
                  if (v) _consentError = null;
                }),
              ),
              const SizedBox(height: ZukaSpacing.sm),
              _ConsentCheckbox(
                value: _consentMarketing,
                enabled: !_submitting,
                label: 'Send me occasional ZUKA updates. (optional)',
                onChanged: (v) => setState(() => _consentMarketing = v),
              ),
              const SizedBox(height: ZukaSpacing.xl),
              ZukaButton(
                label: 'Create account',
                loading: _submitting,
                onPressed: _submit,
              ),
              const SizedBox(height: ZukaSpacing.md),
              TextButton(
                onPressed: _submitting ? null : () => Navigator.of(context).pop(),
                child: Text(
                  'Already have an account? Sign in',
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

/// A DPPA-consent checkbox row (§5D). Screen-local — the tick uses `emberGold`,
/// never coral; the optional/required distinction is carried by copy + the
/// [error] slot (shown only for the required data-processing consent).
class _ConsentCheckbox extends StatelessWidget {
  const _ConsentCheckbox({
    required this.value,
    required this.label,
    required this.onChanged,
    this.enabled = true,
    this.error,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: enabled ? () => onChanged(!value) : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: value,
                  onChanged:
                      enabled ? (v) => onChanged(v ?? false) : null,
                  activeColor: ZukaColors.emberGold,
                  checkColor: ZukaColors.midnight,
                  side: const BorderSide(color: ZukaColors.ink3),
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    label,
                    style: ZukaTypography.caption
                        .copyWith(color: ZukaColors.ink4),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 2),
            child: FieldError(error!),
          ),
      ],
    );
  }
}
