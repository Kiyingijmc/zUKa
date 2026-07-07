/// A user-safe RPC failure. Carries the human copy to show, plus the raw
/// SQLSTATE for logging — never surface [rawCode] to the user.
class ZukaRpcException implements Exception {
  const ZukaRpcException({
    required this.userMessage,
    this.rawCode,
    this.isNetwork = false,
  });

  /// Copy safe to render directly to a Person (already mapped through the
  /// Unified Error Language — Part IV).
  final String userMessage;

  /// The raw Postgres/PostgREST SQLSTATE (e.g. `ZK429`, `23505`). For logs and
  /// Sentry only.
  final String? rawCode;

  /// True when the call never reached the backend (no connectivity / socket /
  /// timeout). The offline feed fallback keys off this — a network failure is
  /// "show last view", not "something went wrong".
  final bool isNetwork;

  @override
  String toString() =>
      'ZukaRpcException(code: $rawCode, network: $isNetwork, "$userMessage")';
}
