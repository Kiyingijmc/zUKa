/// The parsed form of a `resource_template.spec` JSONB document (ADR-037).
///
/// Pure Dart on purpose: the locked-slot and painter invariants are provable in
/// plain unit tests with no widget harness. Rendering lives in
/// `template_renderer.dart`.
library;

/// One addressable region of a template.
class TemplateSlot {
  const TemplateSlot({
    required this.id,
    required this.kind,
    required this.editable,
    required this.locked,
    this.source,
    this.painter,
    this.maxLen,
  });

  final String id;

  /// `text` · `image` · `qr` · `brandmark`.
  final String kind;

  /// Whether a user `fill` may supply this slot's value at all.
  final bool editable;

  /// Structurally untouchable (position/size/painter). Implies `!editable`.
  final bool locked;

  /// `fill|gathering.title` — try the fill, else this gathering field.
  final String? source;

  /// QR slots only. MUST be `deeplink`; `credential` is Smart-Bucket-only
  /// (ADR-036) and is never reachable from a template.
  final String? painter;

  final int? maxLen;

  static TemplateSlot fromJson(Map<String, dynamic> j) {
    final kind = j['kind'] as String;
    final painter = j['painter'] as String?;
    if (kind == 'qr' && painter != 'deeplink') {
      throw FormatException(
        'Template QR slot "${j['id']}" declares painter "$painter". Only '
        '"deeplink" is permitted — the credential painter is Smart-Bucket-only '
        '(ADR-036/ADR-037 §5).',
      );
    }
    return TemplateSlot(
      id: j['id'] as String,
      kind: kind,
      editable: j['editable'] as bool? ?? false,
      locked: j['locked'] as bool? ?? false,
      source: j['source'] as String?,
      painter: painter,
      maxLen: j['maxLen'] as int?,
    );
  }
}

/// A whole template design.
class TemplateSpec {
  const TemplateSpec({
    required this.layout,
    required this.palette,
    required this.slots,
    required this.colorSet,
    required this.locked,
    required this.noCoralOnPosters,
    this.tierClass,
    this.structure = const {},
  });

  final String layout;
  final String palette;
  final List<TemplateSlot> slots;
  final List<String> colorSet;
  final List<String> locked;

  /// A-08/A-09 ratified law: a poster advertises the future; coral means live NOW.
  final bool noCoralOnPosters;

  /// A `ticket_preview` template's bound class (`ordinary|vip|table|vendor`); NULL for
  /// posters (ADR-037 decision 9). The binding is enforced server-side.
  final String? tierClass;

  /// Ticket-stub structure hints (stub side, tear, notches, foil, seatTicks, edgeBand, …)
  /// — A-21 §21.7. Empty for posters. The `TicketRenderer` interprets these.
  final Map<String, dynamic> structure;

  TemplateSlot? slotById(String id) {
    for (final s in slots) {
      if (s.id == id) return s;
    }
    return null;
  }

  static TemplateSpec fromJson(Map<String, dynamic> j) => TemplateSpec(
        layout: j['layout'] as String,
        palette: j['palette'] as String? ?? 'midnight',
        slots: ((j['slots'] as List?) ?? const [])
            .map((e) => TemplateSlot.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(growable: false),
        colorSet: ((j['colorSet'] as List?) ?? const []).cast<String>().toList(growable: false),
        locked: ((j['locked'] as List?) ?? const []).cast<String>().toList(growable: false),
        noCoralOnPosters:
            ((j['brandLaw'] as Map?)?['noCoralOnPosters'] as bool?) ?? false,
        tierClass: j['tier_class'] as String?,
        structure: (j['structure'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
}
