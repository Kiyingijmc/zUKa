import 'package:flutter/material.dart';

/// Ported verbatim from ZukaBibleV4 Vol 25 Ch 5 ("Typography").
/// Sizes are logical pixels (Flutter sp). Body must NEVER render below 16 —
/// that is an accessibility floor ("sized for a 2GB Android at arm's length"),
/// not a style preference. Do not create a smaller "body" variant.
///
/// The Type Trio:
///   Space Grotesk — display · wordmark · headlines · the City Pulse count.
///   Inter         — body · UI · labels · the workhorse.
///   Space Mono    — data · timestamps · counts · codes. Sparingly.
class ZukaTypography {
  ZukaTypography._();

  // Family names must match the `fonts:` families registered in pubspec.yaml.
  static const _spaceGrotesk = 'SpaceGrotesk';
  static const _inter = 'Inter';
  static const _spaceMono = 'SpaceMono';

  static const display = TextStyle(
    fontFamily: _spaceGrotesk, fontSize: 32, height: 38 / 32,
    fontWeight: FontWeight.w700,
  );
  static const h1 = TextStyle(
    fontFamily: _spaceGrotesk, fontSize: 26, height: 32 / 26,
    fontWeight: FontWeight.w600,
  );
  static const h2 = TextStyle(
    fontFamily: _spaceGrotesk, fontSize: 21, height: 28 / 21,
    fontWeight: FontWeight.w600,
  );
  static const h3 = TextStyle(
    fontFamily: _inter, fontSize: 18, height: 24 / 18,
    fontWeight: FontWeight.w600,
  );
  static const body = TextStyle(
    fontFamily: _inter, fontSize: 16, height: 24 / 16,
    fontWeight: FontWeight.w400,
  );
  static const bodyStrong = TextStyle(
    fontFamily: _inter, fontSize: 16, height: 24 / 16,
    fontWeight: FontWeight.w600,
  );
  static const caption = TextStyle(
    fontFamily: _inter, fontSize: 14, height: 20 / 14,
    fontWeight: FontWeight.w400,
  );
  static const micro = TextStyle(
    fontFamily: _inter, fontSize: 12, height: 16 / 12,
    fontWeight: FontWeight.w500,
  );
  static const data = TextStyle(
    fontFamily: _spaceMono, fontSize: 14, height: 20 / 14,
    fontWeight: FontWeight.w400,
  );
}
