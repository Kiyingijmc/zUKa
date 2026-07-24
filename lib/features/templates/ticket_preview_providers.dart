import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'template_providers.dart';
import 'template_repository.dart';

/// The active ZUKA `ticket_preview` templates, keyed by their `tier_class`
/// (`ordinary|vip|table|vendor`). The binding is platform-administered and there is
/// exactly one active template per class (T1 unique index), so this is a plain map.
///
/// `autoDispose`: the catalog can change between opens; re-resolved on entry. A load
/// failure or a missing class simply yields no preview (the plain tier row still shows).
final ticketPreviewTemplatesProvider =
    FutureProvider.autoDispose<Map<String, ResourceTemplate>>((ref) async {
  final list = await ref
      .watch(templateRepositoryProvider)
      .listTemplates('ticket_preview');
  return {
    for (final t in list)
      if (t.spec.tierClass != null) t.spec.tierClass!: t,
  };
});
