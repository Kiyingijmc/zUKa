import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/forgot_password_screen.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/sign_in_screen.dart';

/// Throwaway client for the fakes — never hits the network (F001/F002 idiom).
/// `autoRefreshToken: false` because the default GoTrueClient starts a periodic
/// refresh timer that outlives the widget tree and trips the pending-timer
/// invariant (the GoTrue-timer-leak class) — same idiom as free_claim_flow_test.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

/// Builds the provider exception the mappers consume. A helper rather than
/// inline construction so the tests never have to care whether gotrue's
/// constructor is const in any given version.
AuthException _providerError(String message, {String? statusCode, String? code}) =>
    AuthException(message, statusCode: statusCode, code: code);

/// Fakes the three §5A-R legs. Deliberately does NOT fake the error MAPPERS —
/// those are static and are exercised for real in the first group below, the
/// RF003B-F1 lesson applied: the non-enumeration guard is the whole point of
/// this feature, so it must not be a thing only the fake believes.
class FakeResetAuth extends AuthRepository {
  FakeResetAuth() : super(_dummy);

  AuthFailure? sendFailure;
  AuthFailure? verifyFailureToThrow;
  AuthFailure? setFailure;

  int sendCount = 0;
  int verifyCount = 0;
  int setCount = 0;
  int discardCount = 0;
  String? lastSentEmail;
  String? lastVerifiedCode;
  String? lastPassword;

  @override
  Future<void> requestPasswordReset(String email) async {
    sendCount++;
    lastSentEmail = email;
    if (sendFailure != null) throw sendFailure!;
  }

  @override
  Future<void> verifyRecoveryCode(String email, String code) async {
    verifyCount++;
    lastVerifiedCode = code;
    if (verifyFailureToThrow != null) throw verifyFailureToThrow!;
  }

  @override
  Future<void> setNewPassword(String password) async {
    setCount++;
    lastPassword = password;
    if (setFailure != null) throw setFailure!;
    // The real method drops the recovery session on success; mirror that so the
    // abandon-path assertions below can tell the two sign-outs apart.
    discardCount++;
  }

  @override
  Future<void> discardRecoverySession() async => discardCount++;

  @override
  Future<String?> resolveCurrentPersonId() async => null; // signed out

  @override
  Future<String?> signIn(String email, String password) async => null;
}

Future<void> _pumpReset(WidgetTester tester, FakeResetAuth auth) {
  return tester.pumpWidget(ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(auth)],
    child: const MaterialApp(home: ForgotPasswordScreen()),
  ));
}

Future<void> _pumpSignIn(WidgetTester tester, FakeResetAuth auth) {
  return tester.pumpWidget(ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(auth)],
    child: const MaterialApp(home: SignInScreen()),
  ));
}

/// The reset step's single input, scoped to the reset screen. Scoping matters:
/// when §5A-R is PUSHED over §5A the sign-in route stays mounted underneath, so
/// a bare `find.byType(TextField).first` grabs sign-in's email field instead.
Finder _resetField() => find.descendant(
      of: find.byType(ForgotPasswordScreen),
      matching: find.byType(TextField),
    );

/// Drive step 1 → the code step.
Future<void> _reachCodeStep(WidgetTester tester) async {
  await tester.enterText(_resetField(), 'ann@example.com');
  await tester.tap(find.text('Send code'));
  await tester.pump();
  await tester.pump();
}

/// Drive step 2 → the new-password step.
Future<void> _reachPasswordStep(WidgetTester tester) async {
  await tester.enterText(_resetField(), '123456');
  await tester.tap(find.text('Check code'));
  await tester.pump();
  await tester.pump();
}

/// Run out any live resend cooldown so no periodic timer outlives the test.
Future<void> _drainCooldown(WidgetTester tester) =>
    tester.pump(AuthRepository.resendCooldown);

void main() {
  // ── The mappers, for real. These are the non-enumeration guard: every branch
  // below decides what a stranger can learn from a failed reset attempt.
  group('AuthRepository reset mappers (§5A-R · no enumeration oracle)', () {
    test('an existence-revealing provider message NEVER reaches the user', () {
      final f = AuthRepository.resetSendFailure(
        _providerError('User not found', statusCode: '404'),
      );
      expect(f.userMessage, 'Couldn’t send the code — try again.');
      expect(f.userMessage.toLowerCase(), isNot(contains('not found')),
          reason: 'raw provider text is exactly the leak this flow prevents');
      expect(f.userMessage.toLowerCase(), isNot(contains('user')));
      expect(f.retryAfter, isNull);
    });

    test('wrong code and EXPIRED code are the same message, byte for byte', () {
      final wrong = AuthRepository.verifyFailure(
        _providerError('Token has invalid format', statusCode: '403'),
      );
      final expired = AuthRepository.verifyFailure(
        _providerError('Email link is invalid or has expired',
            statusCode: '403', code: 'otp_expired'),
      );
      expect(wrong.userMessage, AuthRepository.badCodeMessage);
      expect(expired.userMessage, wrong.userMessage,
          reason: 'splitting these hands an attacker a free oracle');
    });

    test('rate limit → friendly wait carrying the SERVER’s own seconds', () {
      final f = AuthRepository.resetSendFailure(
        _providerError(
          'For security purposes, you can only request this after 47 seconds.',
          statusCode: '429',
        ),
      );
      expect(f.userMessage, 'Too many requests — wait 47s and try again.');
      expect(f.retryAfter, const Duration(seconds: 47));
      expect(f.userMessage, isNot(contains('security purposes')),
          reason: 'friendly copy, not the raw provider sentence');
    });

    test('rate limit with no parseable seconds falls back to the cooldown', () {
      final f = AuthRepository.resetSendFailure(
        _providerError('email rate limit exceeded', statusCode: '429'),
      );
      expect(f.retryAfter, AuthRepository.resendCooldown);
    });

    test('rate limit detected by CODE alone (no 429, no message hint)', () {
      final w = AuthRepository.rateLimitWait(
        _providerError('Request failed', code: 'over_email_send_rate_limit'),
      );
      expect(w, AuthRepository.resendCooldown);
    });

    test('an ordinary failure is not mistaken for a rate limit', () {
      expect(
        AuthRepository.rateLimitWait(
            _providerError('Database error', statusCode: '500')),
        isNull,
      );
    });

    test('same-password is checked BEFORE weak-password', () {
      // GoTrue's same_password message also contains the word "password"; a
      // naive order tells the user to pick a *stronger* one, which is not the
      // complaint and sends them round in circles.
      final f = AuthRepository.newPasswordFailure(
        _providerError(
          'New password should be different from the old password.',
          statusCode: '422',
          code: 'same_password',
        ),
      );
      expect(f.userMessage, 'Pick a password you haven’t used here before.');
    });

    test('weak password gets the strength message', () {
      final f = AuthRepository.newPasswordFailure(
        _providerError('Password should be at least 6 characters',
            statusCode: '422', code: 'weak_password'),
      );
      expect(f.userMessage, 'Pick a stronger password (8+ characters).');
    });

    test('an unrecognised set-password failure stays generic', () {
      final f = AuthRepository.newPasswordFailure(
        _providerError('boom', statusCode: '500'),
      );
      expect(f.userMessage, 'Couldn’t set your new password — try again.');
    });
  });

  group('ForgotPasswordScreen · step 1 (email)', () {
    testWidgets('an unparseable email fires no network at all', (tester) async {
      final auth = FakeResetAuth();
      await _pumpReset(tester, auth);

      await tester.enterText(_resetField(),'not-an-email');
      await tester.tap(find.text('Send code'));
      await tester.pump();

      expect(find.text('Enter a valid email.'), findsOneWidget);
      expect(auth.sendCount, 0);
    });

    testWidgets('sending advances to the code step with the GENERIC copy',
        (tester) async {
      final auth = FakeResetAuth();
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);

      expect(auth.sendCount, 1);
      expect(auth.lastSentEmail, 'ann@example.com');
      expect(find.text('Enter the code we emailed you.'), findsOneWidget);
      // The confirmation is conditional in the ENGLISH ("if that email has…"),
      // never in the code path: there is exactly one string for both outcomes.
      expect(
        find.textContaining('If that email has a ZUKA account'),
        findsOneWidget,
      );
      // Sharpens the above: no copy on this screen asserts the account exists.
      expect(find.textContaining('We’ve sent you'), findsNothing);
      await _drainCooldown(tester);
    });

    testWidgets('offline keeps the user on step 1 with the offline copy',
        (tester) async {
      final auth = FakeResetAuth()
        ..sendFailure = const AuthFailure(
            'You’re offline — reconnect to reset your password.',
            isNetwork: true);
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);

      expect(find.textContaining('You’re offline'), findsOneWidget);
      expect(find.text('We’ll email you a code.'), findsOneWidget,
          reason: 'a failed send must not pretend a code is waiting');
    });
  });

  group('ForgotPasswordScreen · resend cooldown', () {
    testWidgets('resend is disabled with a visible countdown, then re-arms',
        (tester) async {
      final auth = FakeResetAuth();
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);

      final secs = AuthRepository.resendCooldown.inSeconds;
      expect(find.text('Send another code in ${secs}s'), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byType(TextButton)).onPressed,
        isNull,
        reason: 'a live resend during the cooldown would just burn a send',
      );

      // Mid-cooldown it is still dead, and the label counts down for real.
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Send another code in ${secs - 1}s'), findsOneWidget);
      await tester.tap(find.byType(TextButton), warnIfMissed: false);
      await tester.pump();
      expect(auth.sendCount, 1, reason: 'the disabled button sent nothing');

      // Cooldown elapses → the affordance comes back and works.
      await tester.pump(Duration(seconds: secs));
      expect(find.text('Send another code'), findsOneWidget);
      await tester.tap(find.text('Send another code'));
      await tester.pump();
      await tester.pump();
      expect(auth.sendCount, 2);
      expect(find.text('Enter the code we emailed you.'), findsOneWidget,
          reason: 'a resend stays on the code step');
      // The resend armed a fresh cooldown — run it out.
      await _drainCooldown(tester);
    });

    testWidgets('a server rate limit sets the countdown to ITS number',
        (tester) async {
      final auth = FakeResetAuth()
        ..sendFailure = const AuthFailure(
            'Too many requests — wait 30s and try again.',
            retryAfter: Duration(seconds: 30));
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);

      // Stayed on step 1 (the send failed), and the wait is surfaced friendly.
      expect(find.text('Too many requests — wait 30s and try again.'),
          findsOneWidget);
      expect(find.text('We’ll email you a code.'), findsOneWidget);

      // Let the adopted 30s cooldown drain so no timer outlives the test.
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('ForgotPasswordScreen · step 2 (code)', () {
    testWidgets('a rejected code shows ONE generic retryable error, in place',
        (tester) async {
      final auth = FakeResetAuth()
        ..verifyFailureToThrow =
            const AuthFailure(AuthRepository.badCodeMessage);
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);
      await _reachPasswordStep(tester);

      expect(find.text(AuthRepository.badCodeMessage), findsOneWidget);
      expect(find.text('Enter the code we emailed you.'), findsOneWidget,
          reason: 'a bad code must not advance to the password step');
      expect(auth.setCount, 0);

      await _drainCooldown(tester);
    });

    testWidgets('back from the code step returns to email and clears the code',
        (tester) async {
      final auth = FakeResetAuth();
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);
      await tester.enterText(_resetField(),'999999');

      await tester.tap(find.byType(BackButton));
      await tester.pump();

      expect(find.text('We’ll email you a code.'), findsOneWidget);
      await _drainCooldown(tester);
    });
  });

  group('ForgotPasswordScreen · step 3 (new password)', () {
    testWidgets('a short password fires no network', (tester) async {
      final auth = FakeResetAuth();
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);
      await _reachPasswordStep(tester);

      await tester.enterText(_resetField(),'short');
      await tester.tap(find.text('Set new password'));
      await tester.pump();

      expect(find.text('At least 8 characters.'), findsOneWidget);
      expect(auth.setCount, 0);
      await _drainCooldown(tester);
    });

    testWidgets('abandoning a VERIFIED code discards the recovery session',
        (tester) async {
      final auth = FakeResetAuth();
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);
      await _reachPasswordStep(tester);
      expect(auth.discardCount, 0);

      // Walk away with a live recovery session and no new password — the
      // shared-device case this whole code-not-deep-link flow exists for.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();

      expect(auth.discardCount, 1,
          reason: 'a verified-but-abandoned session must not survive on a '
              'shared device');
    });

    testWidgets('a failure at step 3 does NOT count as an abandon',
        (tester) async {
      final auth = FakeResetAuth()
        ..setFailure = const AuthFailure('Couldn’t set your new password — '
            'try again.');
      await _pumpReset(tester, auth);
      await _reachCodeStep(tester);
      await _reachPasswordStep(tester);

      await tester.enterText(_resetField(),'newpassword1');
      await tester.tap(find.text('Set new password'));
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('Couldn’t set your new password'),
          findsOneWidget);
      expect(auth.discardCount, 0, reason: 'still on screen, still retryable');
      await _drainCooldown(tester);
    });
  });

  group('SignInScreen ↔ §5A-R round trip', () {
    testWidgets('the Forgot-password link is present and opens the flow',
        (tester) async {
      final auth = FakeResetAuth();
      await _pumpSignIn(tester, auth);

      expect(find.text('Forgot password?'), findsOneWidget);
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();

      expect(find.text('Reset your password.'), findsOneWidget);
    });

    testWidgets('a completed reset returns to sign-in with a success banner',
        (tester) async {
      final auth = FakeResetAuth();
      await _pumpSignIn(tester, auth);
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();

      await _reachCodeStep(tester);
      await _reachPasswordStep(tester);
      await tester.enterText(_resetField(),'newpassword1');
      await tester.tap(find.text('Set new password'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(auth.setCount, 1);
      expect(auth.lastPassword, 'newpassword1');
      // Back on §5A, told plainly, and asked to prove the new password works.
      expect(find.text('Sign in to host on ZUKA.'), findsOneWidget);
      expect(find.text('Password changed. Sign in with your new one.'),
          findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget,
          reason: 'a confirmation shares the banner slot, never its error tone');
      // The reset signed its own session out — the user really does sign in.
      expect(auth.discardCount, 1);
    });
  });
}
