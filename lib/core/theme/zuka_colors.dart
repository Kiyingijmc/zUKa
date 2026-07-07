import 'package:flutter/material.dart';

/// Ported verbatim from ZukaBibleV4 Vol 25 Ch 4 ("The Colour System").
/// Do not add new brand colours here without a Vol 25 amendment — this file
/// mirrors the Bible, it doesn't extend it.
///
/// HARD RULE (load-bearing): [liveCoral] means LIVE RIGHT NOW and nothing else.
/// Never decorative, never a "featured" badge, never a success/confirmation
/// colour. A payment success wears [success], not [liveCoral]. This is why
/// colours are named semantic tokens — so a widget cannot violate the rule by
/// reaching for a raw hex value.
class ZukaColors {
  ZukaColors._();

  // Brand — status/energy colours (Vol 25 Ch4 lines 171-178).
  /// LIVE RIGHT NOW. Reserved. Never decorative, never "featured", never a
  /// success/confirmation colour.
  static const liveCoral = Color(0xFFFF4D4D);

  /// Starting soon · primary action · active/energy-rising.
  static const emberGold = Color(0xFFF5A623);

  /// Tonight · scheduled · calm-but-coming.
  static const kampalaForest = Color(0xFF1A3A2A);

  /// Primary background — "the city at 2am".
  static const midnight = Color(0xFF0E0C0A);

  // Neutral ramp — text/surfaces/borders on the Midnight base (Ch4 187-190).
  static const ink0 = Color(0xFF0E0C0A); // base background (== midnight)
  static const ink1 = Color(0xFF1A1815); // raised surface / cards
  static const ink2 = Color(0xFF2A2724); // borders / dividers
  static const ink3 = Color(0xFF6B6863); // secondary text
  static const ink4 = Color(0xFFA8A49E); // tertiary / disabled
  static const ink5 = Color(0xFFF2EFEA); // primary text on dark

  // System colours — deliberately distinct from the brand colours they could
  // be confused with (Ch4 193-196). Do not substitute one for the other.
  /// Confirmations (e.g. "ticket secured") — NOT [kampalaForest].
  static const success = Color(0xFF3A9D5C);

  /// Cautions — NOT [emberGold] (Gold means "energy", not "caution").
  static const warning = Color(0xFFE08A2B);

  /// Failures — NOT [liveCoral] (Coral means "live", not "error").
  static const error = Color(0xFFD64545);

  /// Neutral system messages.
  static const info = Color(0xFF4A90B8);
}
