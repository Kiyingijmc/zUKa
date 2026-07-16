import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/consent_checkbox.dart';
import '../organiser/auth_repository.dart';
import '../organiser/organiser_providers.dart';
import '../organiser/widgets/form_banner.dart';
import '../organiser/widgets/form_fields.dart';
import '../organiser/widgets/zuka_button.dart';

/// Raise the shared account moment (§7.1 THE AUTH MOMENT) as a modal bottom sheet
/// over whatever screen is behind it — the gathering never leaves the background,
/// the armed tap is never lost. Returns **true** iff a Person session was
/// provisioned/resolved (sign-up or sign-in succeeded), so the caller can fire the
/// armed action (the free claim) with **no re-tap**. A dismiss (drag / barrier /
/// close) returns null → the caller leaves its primary still armed.
///
/// This is the ONE identity surface, attendee skin (§5D fields, attendee copy).
/// It reuses the exact same machinery as organiser §5D — `OrganiserSession`
/// (the Person session: its value is `person.id`, not anything organiser-specific)
/// and the idempotent `register_person` chain — never a parallel auth path.
Future<bool?> showAccountSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true, // let the keyboard push the sheet, not cover it
    backgroundColor: ZukaColors.ink1,
    barrierColor: Colors.black54,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => const AccountSheet(),
  );
}

/// The two-mode identity sheet: **create** (display name · email · password ·
/// DPPA consent · marketing) and **sign-in** (email · password), swappable via a
/// link. Both flip the Person session and pop `true` on success. No coral anywhere
/// — coral belongs to `go_live` alone; account creation is neutral (§5D law).
class AccountSheet extends ConsumerStatefulWidget {
  const AccountSheet({super.key});

  @override
  ConsumerState<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<AccountSheet> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  bool _signInMode = false; // false = create (default), true = sign in
  bool _obscure = true;
  bool _consentData = false;
  bool _consentMarketing = false;
  bool _submitting = false;

  String? _nameError;
  String? _emailError;
  String? _passwordError;
  String? _consentError;

  String? _banner;
  bool _bannerOffline = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _swapMode() {
    if (_submitting) return;
    setState(() {
      _signInMode = !_signInMode;
      _banner = null;
      _nameError = _emailError = _passwordError = _consentError = null;
    });
  }

  /// Client validation BEFORE any network call — mirrors §5D exactly. In sign-in
  /// mode name + consent are not collected, so they are never required.
  bool _validate() {
    final name = _name.text.trim();
    final email = _email.text.trim();
    final pw = _password.text;
    final emailOk = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);
    setState(() {
      _nameError =
          (!_signInMode && name.isEmpty) ? 'Tell us who to put on the ticket.' : null;
      _emailError = emailOk ? null : 'Enter a valid email.';
      _passwordError = pw.length < 8 ? 'At least 8 characters.' : null;
      // Consent is REQUIRED to CREATE an account (DPPA). Declining is a clean
      // dead-end — no account, no ticket, no dark pattern. Not asked on sign-in.
      _consentError = (_signInMode || _consentData)
          ? null
          : 'Please agree so we can create your account.';
    });
    return _nameError == null &&
        _emailError == null &&
        _passwordError == null &&
        _consentError == null;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_validate()) return; // field errors surfaced; no network fires
    setState(() {
      _submitting = true;
      _banner = null;
    });
    try {
      final session = ref.read(organiserSessionProvider.notifier);
      if (_signInMode) {
        await session.signIn(_email.text, _password.text);
      } else {
        await session.signUp(
          email: _email.text,
          password: _password.text,
          displayName: _name.text,
          consentData: _consentData,
          consentMarketing: _consentMarketing,
        );
      }
      // Session flipped → a Person now exists. Pop true so the caller fires the
      // armed claim with no re-tap.
      if (mounted) Navigator.of(context).pop(true);
    } on AuthFailure catch (e) {
      _showBanner(e.userMessage, e.isNetwork);
    } on ZukaRpcException catch (e) {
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
    // Pad for the keyboard so fields stay visible on a 2GB device.
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Grab handle — this is a dismissible sheet, not a full screen.
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: ZukaSpacing.md),
                  decoration: BoxDecoration(
                    color: ZukaColors.ink3,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                _signInMode ? 'Welcome back.' : 'One quick account.',
                textAlign: TextAlign.center,
                style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                _signInMode
                    ? 'Sign in to claim your ticket.'
                    : "We'll hold your ticket against it.",
                textAlign: TextAlign.center,
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.lg),
              if (_banner != null)
                FormBanner(message: _banner!, offline: _bannerOffline),
              if (!_signInMode) ...[
                ZukaTextField(
                  label: 'Your name',
                  controller: _name,
                  hint: 'The name on the ticket',
                  error: _nameError,
                  enabled: !_submitting,
                  maxLength: 80,
                ),
                const SizedBox(height: ZukaSpacing.md),
              ],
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
              if (!_signInMode) ...[
                const SizedBox(height: ZukaSpacing.lg),
                ConsentCheckbox(
                  value: _consentData,
                  enabled: !_submitting,
                  label:
                      'I agree ZUKA can process my account data to hold my ticket.',
                  error: _consentError,
                  onChanged: (v) => setState(() {
                    _consentData = v;
                    if (v) _consentError = null;
                  }),
                ),
                const SizedBox(height: ZukaSpacing.sm),
                ConsentCheckbox(
                  value: _consentMarketing,
                  enabled: !_submitting,
                  label: 'Send me occasional ZUKA updates. (optional)',
                  onChanged: (v) => setState(() => _consentMarketing = v),
                ),
              ],
              const SizedBox(height: ZukaSpacing.xl),
              ZukaButton(
                label: _signInMode ? 'Sign in' : 'Create account',
                loading: _submitting,
                onPressed: _submit,
              ),
              const SizedBox(height: ZukaSpacing.sm),
              TextButton(
                onPressed: _submitting ? null : _swapMode,
                child: Text(
                  _signInMode
                      ? 'New here? Create an account'
                      : 'Have an account? Sign in',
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
