import 'package:flutter/material.dart';

import '../../core/theme/zuka_colors.dart';
import 'deep_link_qr.dart';
import 'template_depth.dart';
import 'template_spec.dart';

/// Renders a `gathering_tier` **as its class ticket** — a 5:2 stub preview
/// (A-21), on-device, on the [ZukaTemplateDepth] foundation. Four classes:
/// `ordinary` · `vip` · `table` · `vendor`. This is a **preview, not a
/// credential**: the QR is a non-scannable placeholder labelled "Open in ZUKA"
/// (the real access QR is Smart-Bucket-only, ADR-036). No coral, ever.
///
/// The ticket slots are all locked/non-editable, so values are read from [data]
/// by known key (`tier_name`, `title`, `meta`, `price`, `priceNote`) rather than
/// the generic editable-slot path. The class + structure come from [spec]
/// (`spec.tierClass`, `spec.structure`); `seatsPerUnit` drives "ADMIT/ADMITS N".
class TicketRenderer extends StatelessWidget {
  const TicketRenderer({
    super.key,
    required this.spec,
    required this.data,
    required this.seatsPerUnit,
    this.serial = 'PRV-0000',
    this.deepLinkUrl,
  });

  final TemplateSpec spec;
  final Map<String, String?> data;
  final int seatsPerUnit;
  final String serial;

  /// The deep-link magnet URL (T3). When present, the stub renders a real scannable
  /// [DeepLinkQr]; when null (a style preview with no gathering) it renders the
  /// non-scannable placeholder. Either way it is a MAGNET, never a credential.
  final String? deepLinkUrl;

  String get _class => spec.tierClass ?? 'ordinary';

  ({Color bg, Color fg, Color sub, Color? gold}) get _palette => switch (_class) {
        'vip' => (bg: ZukaColors.ink0, fg: ZukaColors.ink5, sub: ZukaColors.ink4, gold: ZukaColors.emberGold),
        'table' => (bg: ZukaColors.kampalaForest, fg: ZukaColors.ink5, sub: const Color(0xCCF2EFEA), gold: ZukaColors.emberGold),
        'vendor' => (bg: ZukaColors.ink1, fg: ZukaColors.ink5, sub: ZukaColors.ink4, gold: null),
        _ => (bg: ZukaColors.ink1, fg: ZukaColors.ink5, sub: ZukaColors.ink4, gold: null),
      };

  @override
  Widget build(BuildContext context) {
    final p = _palette;
    final full = ZukaTemplateDepth.resolveTier(context) == DepthTier.full;

    // Contrast guardrail (Constitution §4): the body/sub text must stay readable.
    assert(
      ZukaTemplateDepth.meetsBodyContrast(p.fg, p.bg),
      'ticket class "$_class" fails the 4.5:1 contrast floor.',
    );

    final admitLabel = seatsPerUnit > 1 ? 'ADMITS $seatsPerUnit' : 'ADMIT 1';

    return RepaintBoundary(
      child: AspectRatio(
        aspectRatio: 5 / 2,
        child: ClipPath(
          clipper: _class == 'vip' && full ? _DieCutClipper() : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.bg,
              gradient: full && _class == 'vip'
                  ? const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [ZukaColors.ink1, ZukaColors.ink0],
                    )
                  : null,
              border: full && _class == 'vip'
                  ? Border.all(color: ZukaColors.emberGold.withValues(alpha: 0.6))
                  : Border.all(color: ZukaColors.ink2),
              boxShadow: const [ZukaTemplateDepth.restShadow],
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (full) _classBackdrop(p),
                Row(
                  children: [
                    if (_class == 'table') _seatTickColumn(p, full),
                    if (_class == 'vendor') _vendorBand(),
                    Expanded(child: _content(p, admitLabel, full)),
                    _stub(p),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── class-specific backdrop (ghost letterforms — a cheap second plane) ──────
  Widget _classBackdrop(({Color bg, Color fg, Color sub, Color? gold}) p) {
    final ghost = switch (_class) {
      'vip' => 'VIP',
      'table' => '×$seatsPerUnit',
      _ => null,
    };
    if (ghost == null) return const SizedBox.shrink();
    return Positioned(
      right: 96,
      bottom: _class == 'table' ? -20 : -16,
      child: IgnorePointer(
        child: Text(
          ghost,
          style: TextStyle(
            fontFamily: 'Space Grotesk',
            fontFamilyFallback: const ['Arial Narrow', 'sans-serif'],
            fontSize: _class == 'table' ? 84 : 96,
            height: 1,
            fontWeight: FontWeight.w700,
            letterSpacing: -4,
            color: (p.gold ?? p.fg)
                .withValues(alpha: ZukaTemplateDepth.ghostOpacity),
          ),
        ),
      ),
    );
  }

  Widget _content(
    ({Color bg, Color fg, Color sub, Color? gold}) p,
    String admitLabel,
    bool full,
  ) {
    final isVip = _class == 'vip' && full;
    final tierName = data['tier_name'] ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: isVip
                    ? _foil(tierName)
                    : Text(
                        tierName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Space Mono',
                          fontFamilyFallback: const ['monospace'],
                          fontSize: 12,
                          height: 16 / 12,
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.w500,
                          color: p.sub,
                        ),
                      ),
              ),
              const Spacer(),
              _admitChip(admitLabel, p),
            ],
          ),
          const SizedBox(height: 2),
          Text(data['title'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, height: 20 / 16, fontWeight: FontWeight.w600, color: p.fg)),
          const SizedBox(height: 2),
          Text(data['meta'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontFamily: 'Space Mono', fontFamilyFallback: const ['monospace'],
                  fontSize: 14, height: 20 / 14, color: p.sub)),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  data['price'] ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Space Mono', fontFamilyFallback: const ['monospace'],
                    fontSize: 14, height: 20 / 14, fontFeatures: const [FontFeature.tabularFigures()],
                    color: isVip ? (p.gold ?? p.fg) : p.fg,
                  ),
                ),
              ),
              if ((data['priceNote'] ?? '').isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(data['priceNote']!, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, height: 16 / 12, fontWeight: FontWeight.w500, color: p.sub)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _admitChip(String label, ({Color bg, Color fg, Color sub, Color? gold}) p) {
    final goldChip = _class == 'table' && p.gold != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: goldChip ? p.gold : Colors.transparent,
        border: goldChip ? null : Border.all(color: p.sub),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12, height: 16 / 12, fontWeight: goldChip ? FontWeight.w700 : FontWeight.w500,
          color: goldChip ? ZukaColors.ink0 : p.fg,
        ),
      ),
    );
  }

  /// A metallic-foil wordmark: a static 3-stop gold gradient clipped to the text
  /// (one `saveLayer`). NEVER animated (money/credential surface).
  Widget _foil(String text) => ShaderMask(
        shaderCallback: (r) => const LinearGradient(
          colors: [ZukaColors.emberGold, ZukaColors.ink5, ZukaColors.emberGold],
          stops: [0.0, 0.55, 1.0],
        ).createShader(r),
        blendMode: BlendMode.srcIn,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: 'Space Mono', fontFamilyFallback: ['monospace'],
            fontSize: 14, height: 16 / 14, letterSpacing: 3, fontWeight: FontWeight.w700,
            color: ZukaColors.ink5, // painted over by the shader
          ),
        ),
      );

  // ── table: the gold seat-tick column (one tick per seat) ────────────────────
  Widget _seatTickColumn(({Color bg, Color fg, Color sub, Color? gold}) p, bool full) => Container(
        width: 48,
        decoration: BoxDecoration(
          color: ZukaColors.ink0.withValues(alpha: 0.4),
          border: Border(right: BorderSide(color: ZukaColors.ink5.withValues(alpha: 0.22))),
        ),
        child: Center(
          child: Wrap(
            direction: Axis.vertical,
            spacing: 6,
            children: List.generate(
              seatsPerUnit.clamp(1, 12),
              (_) => Container(width: 8, height: 8, color: p.gold ?? ZukaColors.emberGold),
            ),
          ),
        ),
      );

  // ── vendor: the rotated VENDOR credential band ──────────────────────────────
  Widget _vendorBand() => Container(
        width: 24,
        color: ZukaColors.ink2,
        alignment: Alignment.center,
        child: RotatedBox(
          quarterTurns: 3,
          child: Text('VENDOR',
              style: TextStyle(
                fontFamily: 'Space Mono', fontFamilyFallback: const ['monospace'],
                fontSize: 12, height: 16 / 12, letterSpacing: 2, fontWeight: FontWeight.w700,
                color: ZukaColors.ink5,
              )),
        ),
      );

  // ── the stub: dashed tear + a NON-SCANNABLE QR placeholder + "Open in ZUKA" ──
  Widget _stub(({Color bg, Color fg, Color sub, Color? gold}) p) => Container(
        width: 88,
        decoration: BoxDecoration(
          color: ZukaColors.ink0.withValues(alpha: 0.35),
          border: Border(left: BorderSide(color: p.sub, width: 1, style: BorderStyle.solid)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            deepLinkUrl != null
                ? DeepLinkQr(url: deepLinkUrl!, size: 30, padding: 2)
                : SizedBox(
                    width: 30,
                    height: 30,
                    child: CustomPaint(painter: _PlaceholderQrPainter()),
                  ),
            const SizedBox(height: 3),
            Text('Open in ZUKA', textAlign: TextAlign.center, maxLines: 2,
                style: TextStyle(fontSize: 11, height: 14 / 11, fontWeight: FontWeight.w500, color: p.sub)),
            Text(serial,
                style: TextStyle(
                  fontFamily: 'Space Mono', fontFamilyFallback: const ['monospace'],
                  fontSize: 12, height: 16 / 12,
                  color: _class == 'vip' ? (p.gold ?? p.sub) : p.sub,
                )),
          ],
        ),
      );
}

/// A DETERMINISTIC, NON-SCANNABLE QR stand-in (finder squares + a fixed sparse
/// module set). It is decoration, never a real code — the deep-link magnet is
/// painted by T3; the access credential is Smart-Bucket-only (ADR-036).
class _PlaceholderQrPainter extends CustomPainter {
  static const _dark = ZukaColors.ink0;
  static const _light = ZukaColors.ink5;
  // fixed pseudo-modules (col,row on a 7x7 inner grid) — never derived from data.
  static const _modules = [
    [3, 1], [1, 3], [4, 3], [2, 4], [5, 4], [3, 5], [5, 2], [4, 5],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 7;
    final bg = Paint()..color = _light;
    canvas.drawRect(Offset.zero & size, bg);
    final dark = Paint()..color = _dark;
    void finder(double cx, double cy) {
      canvas.drawRect(Rect.fromLTWH(cx * u, cy * u, 2 * u, 2 * u), dark);
      canvas.drawRect(Rect.fromLTWH((cx + 0.5) * u, (cy + 0.5) * u, u, u), Paint()..color = _light);
    }
    finder(0.3, 0.3);
    finder(4.7, 0.3);
    finder(0.3, 4.7);
    for (final m in _modules) {
      canvas.drawRect(Rect.fromLTWH(m[0] * u, m[1] * u, u * 0.9, u * 0.9), dark);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// VIP die-cut: two clipped corners (top-left, bottom-right), 14px — geometry, not
/// texture. Only applied at `full` fidelity.
class _DieCutClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size s) {
    const c = 14.0;
    return Path()
      ..moveTo(c, 0)
      ..lineTo(s.width, 0)
      ..lineTo(s.width, s.height - c)
      ..lineTo(s.width - c, s.height)
      ..lineTo(0, s.height)
      ..lineTo(0, c)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
