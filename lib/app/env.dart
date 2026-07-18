/// Compile-time environment, injected via `--dart-define` /
/// `--dart-define-from-file` (ADR-028 §4). The Supabase URL and anon key are
/// NEVER hardcoded and NEVER committed — even the anon key, which is
/// public-by-design, stays out of source so a real project's key can never be
/// leaked by copy-paste. Three environments (dev/staging/prod) from day one;
/// only dev exists today.
class Env {
  Env._();

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Optional — empty DSN means Sentry runs as a no-op (fine for local dev).
  static const sentryDsn = String.fromEnvironment('SENTRY_DSN');

  /// Mapbox **publishable** token for the map lens (ADR-033 Decision #5) —
  /// URL/app-restricted in the Mapbox console, NOT a secret key. Injected via
  /// `--dart-define`, never hardcoded/committed. Empty (unconfigured dev) → tiles
  /// 404 → blank/grey canvas with pins still functional; discovery never breaks.
  static const mapboxToken = String.fromEnvironment('MAPBOX_TOKEN');

  /// `dev` | `staging` | `prod` — labels crash reports and gates prod-only
  /// behaviour later. Defaults to dev.
  static const environment =
      String.fromEnvironment('ZUKA_ENV', defaultValue: 'dev');

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  /// Human-readable reason the app can't start, or null when configured.
  static String? get misconfigurationReason {
    if (supabaseUrl.isEmpty) {
      return 'SUPABASE_URL is not set. Run with '
          '--dart-define-from-file=env/local.json';
    }
    if (supabaseAnonKey.isEmpty) {
      return 'SUPABASE_ANON_KEY is not set. Run with '
          '--dart-define-from-file=env/local.json';
    }
    return null;
  }
}
