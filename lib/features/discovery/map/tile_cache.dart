import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path_provider/path_provider.dart';

/// One shared client for ALL tile fetches, so HTTP keep-alive is reused across
/// the ~dozen tiles of a viewport instead of a fresh TCP+TLS handshake per tile
/// — the difference is real on 3G (Africa-first). Lives for the app session;
/// never per-tile-closed.
final HttpClient _sharedTileClient = HttpClient()
  ..connectionTimeout = const Duration(seconds: 10);

/// Own thin LRU disk tile cache (ADR-033 Decision #3). ~120 lines of `dart:io`
/// instead of the GPL-licensed `flutter_map_tile_caching` — a hard no for a
/// proprietary app (SOUL red line 7). Read-through: disk → network → write →
/// decode. Offline behaviour falls out naturally — a previously-viewed area
/// renders from disk with no network.
///
/// **Best-effort by design:** every disk operation is wrapped so a cache failure
/// (full disk, permissions, a wedged file) NEVER blocks a tile — it falls
/// through to a plain network fetch. Mirrors the feed's soft-degrade posture.
class TileDiskCache {
  TileDiskCache._();

  /// One shared cache for the app session.
  static final TileDiskCache instance = TileDiskCache._();

  /// ~50MB LRU cap (ADR-033). Kept comfortably small for 2GB devices; the
  /// z11–z17 clamp keeps the working set well under this in practice.
  static const int capBytes = 50 * 1024 * 1024;

  Future<Directory>? _dirFuture;

  Future<Directory> _dir() => _dirFuture ??= _openDir();

  Future<Directory> _openDir() async {
    // Temporary dir: the OS may reclaim it under storage pressure, which is
    // exactly right for a volatile performance cache (ToS-aligned — not a
    // permanent offline copy, ADR-033 Decision #3).
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/zuka_map_tiles');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _fileFor(String key) async =>
      File('${(await _dir()).path}/$key.png');

  /// Cached bytes for `z_x_y`, or null on a miss / any failure. Touches the file
  /// so LRU recency reflects reads, not just writes.
  Future<Uint8List?> read(String key) async {
    try {
      final f = await _fileFor(key);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      if (bytes.isEmpty) return null;
      // Best-effort LRU touch — never awaited, never allowed to throw.
      unawaited(f.setLastModified(DateTime.now()).catchError((_) {}));
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Persists `bytes` under `z_x_y` and evicts oldest tiles if over the cap.
  /// Silent on failure — the tile still renders from the in-flight bytes.
  Future<void> write(String key, Uint8List bytes) async {
    try {
      final f = await _fileFor(key);
      await f.writeAsBytes(bytes, flush: false);
      unawaited(_evict());
    } catch (_) {
      // Cache is best-effort; a write failure is not a tile failure.
    }
  }

  /// Oldest-modified-first eviction until the directory is back under the cap.
  Future<void> _evict() async {
    try {
      final dir = await _dir();
      final entries = <MapEntry<File, FileStat>>[];
      var total = 0;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final st = await e.stat();
        total += st.size;
        entries.add(MapEntry(e, st));
      }
      if (total <= capBytes) return;
      entries.sort((a, b) => a.value.modified.compareTo(b.value.modified));
      for (final e in entries) {
        if (total <= capBytes) break;
        total -= e.value.size;
        try {
          await e.key.delete();
        } catch (_) {/* keep evicting the rest */}
      }
    } catch (_) {/* eviction is best-effort */}
  }
}

/// A `flutter_map` [TileProvider] that serves tiles through [TileDiskCache].
/// Reuses `flutter_map`'s own `getTileUrl` (URL-template substitution) so the
/// Mapbox raster URL and the token stay in the `TileLayer` config.
class ZukaTileProvider extends TileProvider {
  ZukaTileProvider({this.styleNamespace = 'dark-v11', TileDiskCache? cache})
      : _cache = cache ?? TileDiskCache.instance;

  final TileDiskCache _cache;

  /// Prefixes the cache key so tiles of one Mapbox style never collide with (and
  /// serve stale imagery for) another. One style today; this hardens the seam.
  final String styleNamespace;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return ZukaTileImage(
      url: getTileUrl(coordinates, options),
      cacheKey:
          '${styleNamespace}_${coordinates.z}_${coordinates.x}_${coordinates.y}',
      cache: _cache,
    );
  }
}

/// An [ImageProvider] that resolves a single tile: disk first, then a plain
/// `HttpClient` fetch (no `http` dependency added — `dart:io`), writing the
/// result back to disk. A non-200 or a network error throws, which `flutter_map`
/// turns into an error-tile (blank/grey) — pins and the sheet stay functional
/// (ADR-033: Mapbox down never breaks discovery).
class ZukaTileImage extends ImageProvider<ZukaTileImage> {
  ZukaTileImage({
    required this.url,
    required this.cacheKey,
    required this.cache,
  });

  final String url;
  final String cacheKey;
  final TileDiskCache cache;

  @override
  Future<ZukaTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ZukaTileImage>(this);

  @override
  ImageStreamCompleter loadImage(
    ZukaTileImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadCodec(decode),
      scale: 1.0,
      debugLabel: url,
    );
  }

  Future<ui.Codec> _loadCodec(ImageDecoderCallback decode) async {
    final bytes = await _bytes();
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  Future<Uint8List> _bytes() async {
    final cached = await cache.read(cacheKey);
    if (cached != null && cached.isNotEmpty) return cached;
    final fetched = await _fetch();
    await cache.write(cacheKey, fetched);
    return fetched;
  }

  Future<Uint8List> _fetch() async {
    final uri = Uri.parse(url);
    // Shared client (keep-alive) — do NOT close it here; it serves every tile.
    final request = await _sharedTileClient.getUrl(uri);
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw NetworkImageLoadException(statusCode: response.statusCode, uri: uri);
    }
    return await consolidateHttpClientResponseBytes(response);
  }

  @override
  bool operator ==(Object other) =>
      other is ZukaTileImage && other.cacheKey == cacheKey;

  @override
  int get hashCode => cacheKey.hashCode;
}
