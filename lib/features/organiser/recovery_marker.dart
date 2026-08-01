import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// A durable note that a password-recovery verification is (or was) in flight.
///
/// **Why this exists at all — and why F038's token-only approach could not.**
/// F038 tried to recognise a recovery-minted session from the access token's
/// `amr` claim (gotrue's `AMRMethod.recovery`). The token says otherwise:
///
/// ```text
///   POST /verify {type: recovery}          amr = [{"method":"otp"}]
///   POST /verify {type: signup}            amr = [{"method":"otp"}]
///   POST /verify {type: magiclink}         amr = [{"method":"otp"}]
///   POST /token?grant_type=password        amr = [{"method":"password"}]
/// ```
///
/// `recovery` never appears — GoTrue's `verifyPost` stamps `models.OTP` for
/// every OTP type — so F038's guard could not fire. And `otp` is stamped
/// identically by signup-confirm and magic-link, so "check for `otp` instead"
/// would sign out every newly-confirmed organiser. The token carries no signal
/// that separates the three. The knowledge only exists app-side, in the one
/// place that knows a recovery verify was started: this file.
///
/// **Provenance of that table (RF039-1): source-read, NOT yet executed.** It
/// comes from reading gotrue-dart and the supabase/auth Go handler, not from a
/// run against a live server — no session since F038 has had Docker up.
/// `tool/probe_gotrue_amr.sh` settles it in one command and is still owed; run
/// it before this ships. Note what does and does not depend on it: this file's
/// design is what makes the guard independent of `amr` in the normal case (the
/// marker holds a session id), so a surprise in the table would only move the
/// SENTINEL fallback branch, not the mechanism.
///
/// **Where it is stored.** The application SUPPORT directory, not the cache
/// directory: the OS may evict a cache under storage pressure, and this must
/// survive exactly the event it exists for — a process kill on a 2GB Android.
/// It is a one-line file, never a database; `path_provider` is already an
/// authorised direct dependency (ADR-033, ACCEPTED 2026-07-18), so this adds no
/// package to the constitutionally-bounded pubspec.
///
/// **Everything here is best-effort and swallows I/O errors.** A marker that
/// cannot be written must not break a password reset, and a marker that cannot
/// be read must not sign anybody out — [read] answering null means "no recovery
/// verify was in flight", which is the fail-OPEN answer.
///
/// **No PII.** The file holds either [inFlightSentinel] or a GoTrue session id.
/// Never an email, a token, or a uid.
class RecoveryMarker {
  /// [directory] is injectable so tests exercise the REAL read/write/clear
  /// against a temp dir instead of a fake that re-implements them and then
  /// believes itself (the RF003B-F1 lesson). Only the *location* is stubbed.
  RecoveryMarker({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;

  /// Deliberately not `.json`, `.txt`, or anything a file browser offers to
  /// open — it is internal app state, and the name says so.
  @visibleForTesting
  static const fileName = 'zuka_recovery_inflight';

  /// Written BEFORE `verifyOTP` goes out, when we cannot yet know which session
  /// (if any) the call will mint. Replaced by that session's id the moment we
  /// do know. Sentinel and session id are distinguishable because a GoTrue
  /// session id is a UUID and this is not one.
  static const inFlightSentinel = 'in-flight';

  Future<File> _file() async => File('${(await _directory()).path}/$fileName');

  /// [value] is [inFlightSentinel] or the recovery session's id.
  Future<void> write(String value) async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      await f.writeAsString(value, flush: true);
    } catch (_) {
      // Best-effort: losing the marker costs the guard, never the reset itself.
    }
  }

  /// The marked value, or null when nothing is armed / it cannot be read.
  Future<String?> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final v = (await f.readAsString()).trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null; // unreadable → nothing in flight → nobody gets signed out
    }
  }

  Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {
      // Best-effort. A stale marker is re-cleared on the next cold start
      // (AuthRepository.discardIncompleteRecoverySession never lets one survive).
    }
  }
}
