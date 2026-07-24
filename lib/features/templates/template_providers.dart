import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import 'template_repository.dart';

/// The template catalog + binding surface (ADR-037).
final templateRepositoryProvider = Provider<TemplateRepository>(
  (ref) => TemplateRepository(
    ref.watch(rpcClientProvider),
    ref.watch(supabaseClientProvider),
  ),
);

/// The ZUKA-authored templates for one surface, e.g. `'poster'`.
///
/// `autoDispose` + `family`: the picker is a live point-in-time surface (the
/// catalog can gain a style between opens), re-resolved on entry and torn down on
/// exit — the same discipline as the poster editor's controller.
final resourceTemplatesProvider =
    FutureProvider.autoDispose.family<List<ResourceTemplate>, String>(
  (ref, resourceType) =>
      ref.watch(templateRepositoryProvider).listTemplates(resourceType),
);

/// Convenience alias for the only surface T1 ships.
final posterTemplatesProvider = resourceTemplatesProvider('poster');
