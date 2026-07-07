import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'zuka_rpc_client.dart';

/// The initialised Supabase client (set up in `app/bootstrap.dart` before
/// `runApp`). Exposed as a provider so nothing reaches for the global singleton
/// directly — keeps every dependency in the Riverpod graph, which matters for
/// testability (ADR-028 §1: an AI session picking work up cold reads the
/// explicit provider graph, not implicit globals).
final supabaseClientProvider = Provider<SupabaseClient>(
  (ref) => Supabase.instance.client,
);

/// The single RPC chokepoint. Every screen's providers call RPCs through this,
/// never `supabase.rpc(...)` directly.
final rpcClientProvider = Provider<ZukaRpcClient>(
  (ref) => ZukaRpcClient(ref.watch(supabaseClientProvider)),
);
