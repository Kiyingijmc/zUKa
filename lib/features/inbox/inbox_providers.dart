import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'inbox_models.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause — build_runner is
// unusable in this WSL2 env, same as every other feature here).

/// **THE production seam.** Today it yields an empty list, so `/inbox` ships an
/// honest empty state and NOT a stub of fake notifications. This is the exact
/// join point the later FCM session plugs into: that session overrides this
/// provider to feed real, device-received items into the very same screen —
/// nothing in `inbox_screen.dart` changes. Tests override it to seed rows.
///
/// Deliberately NO persistence, NO platform channel, NO network here: the model
/// is pure Dart (`inbox_models.dart`) and the transport is a separate, ADR-gated
/// build (`fcm-templates-wiring`).
final inboxSeedProvider = Provider<List<InboxItem>>((ref) => const []);

/// The list the screen watches. It starts from [inboxSeedProvider] and holds the
/// per-session read state: tapping a row flips it to read in place (no backend
/// round-trip — cross-device read sync is out of scope, a later build).
final inboxItemsProvider =
    NotifierProvider<InboxNotifier, List<InboxItem>>(InboxNotifier.new);

class InboxNotifier extends Notifier<List<InboxItem>> {
  @override
  List<InboxItem> build() => ref.watch(inboxSeedProvider);

  /// Flip a single row to read (idempotent — a re-tap on an already-read row is a
  /// no-op). Direction, never a count: this drives the unread gold dot away, it
  /// never decrements a badge (Vol 16).
  void markRead(String id) {
    if (!state.any((i) => i.id == id && !i.isRead)) return;
    state = [
      for (final item in state)
        if (item.id == id) item.copyWith(isRead: true) else item,
    ];
  }
}
