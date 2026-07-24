import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
import '../vendor/vendor_booths_providers.dart';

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

/// The identity sheet. Signed OUT it is the two-mode auth moment: **create**
/// (display name · email · password · DPPA consent · marketing) and **sign-in**
/// (email · password), swappable via a link — both flip the Person session and
/// pop `true` on success. Signed IN (the ⋯ "Account" door, A-12 frame 8) it is
/// the identity skin: display name · email · joined, [Sign out], and the
/// DPPA-rights row. It reads the session itself, so one sheet serves both. No
/// coral anywhere — coral belongs to `go_live` alone; account is neutral (§5D law).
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
    // The sheet's third skin (A-12 frame 8, F020): when a Person session is
    // already resolved, this is the ⋯ "Account" door — a plain identity row, not
    // the auth moment. It reads the session directly so the SAME sheet serves
    // signed-out (create/sign-in, below) and signed-in without the caller
    // forking. The armed-action callers open it signed-OUT and pop true before
    // this rebuild ever shows, so they never see this skin.
    final signedInPersonId = ref.watch(organiserSessionProvider).valueOrNull;
    if (signedInPersonId != null) return _buildSignedIn(context);
    return _buildAuthForm(context);
  }

  /// The signed-in identity skin (A-12 frame 8): display name · email · joined,
  /// then [Sign out] and the DPPA-rights row. No avatar, no bio, no profile
  /// surface — "identity stays quiet at M0" (A-12 scope). Everything read-only
  /// off the existing session + auth user; nothing new is provisioned here.
  Widget _buildSignedIn(BuildContext context) {
    final auth = ref.read(authRepositoryProvider);
    final user = auth.currentUser;
    // Display name comes from the metadata stashed at sign-up. It is absent for a
    // sign-in-only / legacy account (readPendingRegistration returns null then),
    // so we fall back to honest generic copy rather than inventing a name.
    final displayName =
        auth.readPendingRegistration()?.displayName ?? 'Your account';
    final email = user?.email;
    final joined = _joinedLabel(user?.createdAt);
    final subtitle = <String>[
      if (email != null && email.isNotEmpty) email,
      if (joined != null) 'joined $joined',
    ].join(' · ');

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Grab handle — this is a dismissible sheet, not a full screen.
          Center(
            child: Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(
                top: ZukaSpacing.sm,
                bottom: ZukaSpacing.md,
              ),
              decoration: BoxDecoration(
                color: ZukaColors.ink3,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              ZukaSpacing.lg,
              0,
              ZukaSpacing.lg,
              ZukaSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style:
                      ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: ZukaSpacing.xs),
                  Text(
                    subtitle,
                    style:
                        ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                  ),
                ],
              ],
            ),
          ),
          // Vendor hub door (F032 · C1): the entry to `/vendor` "My events" — the
          // door F009's deep-link-only console lacked. Shown to every signed-in
          // Person; a non-vendor sees the honest empty list, so no gating is
          // needed here. Neutral (no coral — account stays quiet, §5D law).
          ListTile(
            title: Text(
              'My vendor events',
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
            ),
            subtitle: Text(
              "Your stalls at gatherings you're registered for",
              style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3),
            ),
            trailing: const Icon(Icons.chevron_right_rounded,
                color: ZukaColors.ink3),
            onTap: () => _openVendorEvents(context),
          ),
          // Vendor booths door (F035 · A1): the entry to `/vendor/booths` — the
          // durable booth manager. Shown ONLY when the caller has a vendor company
          // with `vendor_status = true` (ADR-035 §5 — durable, auto-granted on
          // first credential issue). A non-vendor sees NO row (never a dead/greyed
          // entry, §17.2). Distinct from "My vendor events" above (per-event C1).
          // While the gate read is loading / errored → hidden (no flicker of a row
          // we can't yet back). Neutral (no coral — account stays quiet, §5D law).
          if (ref.watch(vendorBoothsEntryProvider).valueOrNull ?? false)
            ListTile(
              title: Text(
                'Your vendor booths',
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
              ),
              subtitle: Text(
                'The menus, products, and services you bring to gatherings',
                style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3),
              ),
              trailing: const Icon(Icons.chevron_right_rounded,
                  color: ZukaColors.ink3),
              onTap: () => _openVendorBooths(context),
            ),
          ListTile(
            title: Text(
              'Sign out',
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
            ),
            trailing: const Icon(Icons.chevron_right_rounded,
                color: ZukaColors.ink3),
            onTap: _signOut,
          ),
          ListTile(
            title: Text(
              'Your data (DPPA rights)',
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
            subtitle: Text(
              'See, correct, or delete what ZUKA holds',
              style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3),
            ),
            trailing: const Icon(Icons.chevron_right_rounded,
                color: ZukaColors.ink3),
            onTap: () => _openRights(context),
          ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ),
    );
  }

  /// Sign out via the existing session action, then close the sheet. Pops null
  /// (no armed-action semantics here — this is the ⋯ door, not the auth moment).
  Future<void> _signOut() async {
    await ref.read(organiserSessionProvider.notifier).signOut();
    if (mounted) Navigator.of(context).pop();
  }

  /// Close the sheet, then push the DPPA-rights stub. [GoRouter] is captured
  /// BEFORE the pop (it is not a context, so it survives) — the sheet context is
  /// defunct the moment it pops.
  void _openRights(BuildContext context) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push('/account/rights');
  }

  /// Close the sheet, then push the `/vendor` "My events" list (F032). Same
  /// capture-router-before-pop discipline as [_openRights] — the sheet context is
  /// defunct the moment it pops.
  void _openVendorEvents(BuildContext context) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push('/vendor');
  }

  /// Close the sheet, then push the `/vendor/booths` durable booth manager (F035).
  /// Same capture-router-before-pop discipline as [_openVendorEvents].
  void _openVendorBooths(BuildContext context) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push('/vendor/booths');
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  /// "Month Year" from the auth user's ISO `created_at`, or null if unparseable.
  String? _joinedLabel(String? iso) {
    if (iso == null) return null;
    final dt = DateTime.tryParse(iso);
    if (dt == null) return null;
    return '${_months[dt.month - 1]} ${dt.year}';
  }

  Widget _buildAuthForm(BuildContext context) {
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
