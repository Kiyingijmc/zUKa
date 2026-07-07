/// PROPOSED spacing scale — an 8px grid. Vol 25 locks colour and type but does
/// NOT lock a spacing scale, so this is chosen for being "boring and
/// well-supported" (the most common Flutter/Material convention), not a bespoke
/// system. First real use should be flagged to `zuka-designer` for a one-line
/// Vol 25 Ch 4/5 amendment, at which point it graduates out of "proposed".
class ZukaSpacing {
  ZukaSpacing._();
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 32.0;
  static const xxl = 48.0;
}
