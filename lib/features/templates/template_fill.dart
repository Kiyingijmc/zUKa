import 'template_spec.dart';

/// The bounded user edits for one `gathering_resource` (ADR-037 Model B).
/// Only slots the spec marks `editable` are ever honoured — see [resolveSlot].
class TemplateFill {
  const TemplateFill(this.values);
  final Map<String, String> values;

  static TemplateFill fromJson(Map<String, dynamic> j) => TemplateFill({
        for (final e in j.entries)
          if (e.value is String) e.key: e.value as String,
      });

  Map<String, dynamic> toJson() => values;
}

/// Resolve one slot's display value: `spec ⊕ fill ⊕ data`.
///
/// THE INVARIANT (ADR-037 §3, Model B): a slot that is not `editable` — or that is
/// `locked` — takes its value from gathering [data] ONLY. No user fill can override
/// it. `locked` wins over a contradictory `editable: true`, so a malformed or
/// hostile spec cannot prise open a structurally locked region.
///
/// This function is the SINGLE enforcement point for that brand-law invariant;
/// renderers must never read `fill` directly.
String? resolveSlot(
  TemplateSpec spec,
  TemplateFill fill,
  Map<String, String?> data,
  String slotId,
) {
  final slot = spec.slotById(slotId);
  if (slot == null) return null;

  final source = slot.source ?? '';
  final dataKey = source.contains('|') ? source.split('|').last : source;

  String? value;
  if (slot.editable && !slot.locked) {
    value = fill.values[slotId];
  }
  value ??= data[dataKey];
  if (value == null) return null;

  final max = slot.maxLen;
  if (max != null && value.length > max) value = value.substring(0, max);
  return value;
}
