import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../organiser/organiser_providers.dart';
import 'bucket_credential_source.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause — build_runner is
// unusable in this WSL2 env, same as the other feature providers).

/// The credential seam, injected. **This is the one line that changes when
/// `get_bucket_credential()` lands**: swap [UnbuiltBucketCredentialSource] for a
/// repository that calls the RPC through `ZukaRpcClient`. Nothing above it —
/// the state machine, the QR widget, the screen's five states — moves.
///
/// Tests override this to prove both halves: a fulfilled source renders a real
/// code, an unfulfilled one degrades honestly rather than drawing a fake.
final bucketCredentialSourceProvider = Provider<BucketCredentialSource>(
  (ref) => const UnbuiltBucketCredentialSource(),
);

/// The presented credential for the caller's own bucket.
///
/// `autoDispose` on purpose: a credential is a live, rotating thing and must not
/// outlive the screen showing it in memory. It takes no arguments and can only
/// ever resolve the caller's own bucket (the RPC binds identity via
/// `auth.uid()`), so there is no id to pass and no one else's bucket to ask for.
/// Shape-checked on the way through ([assertWellFormedBucketCredential]) so a
/// malformed server string can never reach the painter — it degrades into the
/// same honest not-available state as no credential at all.
///
/// **Identity-scoped.** It watches [organiserSessionProvider] for the same reason
/// `myTicketsListProvider` does: a credential belongs to exactly one Person, and
/// a sign-out → sign-in while this provider still has a listener must recompute
/// rather than serve the previous Person's string from cache. `autoDispose`
/// makes that window narrow; watching the session closes it (RF037-5).
final bucketCredentialProvider =
    FutureProvider.autoDispose<ValidatedBucketCredential>(
  (ref) async {
    // Awaited, not read: on a cold open the person id may not have resolved yet,
    // and the credential is only ever the *current* Person's.
    final personId = await ref.watch(organiserSessionProvider.future);
    // Never call the `authenticated`-only credential source for an anon caller.
    // A null-Person read would `42501` server-side and escalate to a
    // `Sentry.captureException` on EVERY anon read (`zuka_rpc_client.dart`) — an
    // anon-triggerable flood from a provider whose whole job is one string. Its
    // sibling `myTicketsListProvider` guards the identical way, and this composes
    // with the screen's signed-out state: a signed-out holder is shown the
    // sign-in path, never a silent failed credential fetch (RF037-E).
    if (personId == null) {
      throw const BucketCredentialUnavailable('signed out');
    }
    return assertWellFormedBucketCredential(
      await ref.watch(bucketCredentialSourceProvider).fetch(),
    );
  },
);
