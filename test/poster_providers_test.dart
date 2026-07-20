import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';
import 'package:zuka/features/organiser/poster/poster_media.dart';
import 'package:zuka/features/organiser/poster/poster_providers.dart';
import 'package:zuka/features/organiser/poster/poster_service.dart';

final _dummy = SupabaseClient('http://localhost', 'k');

/// Records every poster-side call so the controller's orchestration (upload →
/// attach, best-effort orphan cleanup, clear) is provable without a device.
class _FakeRepo extends OrganiserRepository {
  _FakeRepo() : super(ZukaRpcClient(_dummy), _dummy);

  String? existingPath;
  ZukaRpcException? uploadError;
  ZukaRpcException? attachError;
  ZukaRpcException? clearError;

  int uploadCount = 0, attachCount = 0, clearCount = 0;
  final removed = <String>[];
  String uploadedPath = 'g1/uploaded.webp';

  @override
  Future<String?> fetchPosterPath(String gatheringId) async => existingPath;

  @override
  Future<String> uploadPosterBytes({
    required String gatheringId,
    required Uint8List bytes,
    required String ext,
    required String mime,
  }) async {
    uploadCount++;
    if (uploadError != null) throw uploadError!;
    return uploadedPath;
  }

  @override
  Future<String> attachGatheringPoster({
    required String gatheringId,
    required String objectPath,
  }) async {
    attachCount++;
    if (attachError != null) throw attachError!;
    return objectPath;
  }

  @override
  Future<void> clearGatheringPoster(String gatheringId) async {
    clearCount++;
    if (clearError != null) throw clearError!;
  }

  @override
  Future<void> removePosterBytesBestEffort(String objectPath) async {
    removed.add(objectPath);
  }
}

class _FakeService extends PosterService {
  XFile? pickResult;
  PosterCompressionResult? compressResult;

  @override
  Future<XFile?> pick({required ImageSource source}) async => pickResult;

  @override
  Future<PosterCompressionResult?> compressToBudget(XFile file) async =>
      compressResult;
}

PosterCompressionResult _result({int compressed = 74000, int original = 2100000}) =>
    PosterCompressionResult(
      bytes: Uint8List(compressed),
      mimeType: 'image/webp',
      ext: 'webp',
      originalBytes: original,
    );

void main() {
  group('PosterOfferDismissal', () {
    test('dismiss records per-gathering; idempotent', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(posterOfferDismissalProvider.notifier);
      expect(n.isDismissed('g1'), isFalse);
      n.dismiss('g1');
      expect(n.isDismissed('g1'), isTrue);
      expect(c.read(posterOfferDismissalProvider), contains('g1'));
      n.dismiss('g1'); // idempotent — still just the one
      expect(c.read(posterOfferDismissalProvider).length, 1);
      expect(n.isDismissed('g2'), isFalse);
    });
  });

  group('PosterController lifecycle', () {
    late _FakeRepo repo;
    late _FakeService svc;
    late ProviderContainer c;

    setUp(() {
      repo = _FakeRepo();
      svc = _FakeService();
      c = ProviderContainer(overrides: [
        organiserRepositoryProvider.overrideWithValue(repo),
        posterServiceProvider.overrideWithValue(svc),
      ]);
    });
    tearDown(() => c.dispose());

    // Keep the autoDispose family alive across reads (Riverpod autoDispose test
    // trap: a bare read disposes it between reads).
    PosterController hold(PosterKey key) {
      c.listen(posterControllerProvider(key), (_, _) {}, fireImmediately: true);
      return c.read(posterControllerProvider(key).notifier);
    }

    const addKey = (gatheringId: 'g1', discoverable: false);

    test('a cancelled pick returns clean idle — no preview, no error', () async {
      svc.pickResult = null; // user cancelled/denied
      final n = hold(addKey);
      await n.pickFrom(ImageSource.gallery);
      final s = c.read(posterControllerProvider(addKey));
      expect(s.busy, isFalse);
      expect(s.previewing, isFalse);
      expect(s.error, isNull);
      expect(s.overBudget, isFalse);
    });

    test('a photo that cannot compress under budget → overBudget, no upload',
        () async {
      svc.pickResult = XFile.fromData(Uint8List(0), path: 'x.jpg');
      svc.compressResult = null; // ladder exhausted (> 80 KB)
      final n = hold(addKey);
      await n.pickFrom(ImageSource.gallery);
      final s = c.read(posterControllerProvider(addKey));
      expect(s.overBudget, isTrue);
      expect(s.previewing, isFalse);
      expect(repo.uploadCount, 0, reason: 'never upload an over-budget blob');
    });

    test('pick → compress stages a preview with the honest size', () async {
      svc.pickResult = XFile.fromData(Uint8List(0), path: 'x.jpg');
      svc.compressResult = _result(compressed: 74000, original: 2100000);
      final n = hold(addKey);
      await n.pickFrom(ImageSource.gallery);
      final s = c.read(posterControllerProvider(addKey));
      expect(s.previewing, isTrue);
      expect(s.preview!.compressedBytes, 74000);
      expect(s.preview!.originalBytes, 2100000);
      expect(repo.uploadCount, 0, reason: 'no silent upload — awaits confirm');
    });

    test('confirmUpload uploads then attaches, then renders the poster', () async {
      svc.pickResult = XFile.fromData(Uint8List(0), path: 'x.jpg');
      svc.compressResult = _result();
      final n = hold(addKey);
      await n.pickFrom(ImageSource.gallery);
      await n.confirmUpload();
      final s = c.read(posterControllerProvider(addKey));
      expect(repo.uploadCount, 1);
      expect(repo.attachCount, 1);
      expect(s.hasPoster, isTrue);
      expect(s.posterPath, repo.uploadedPath);
      expect(s.previewing, isFalse);
      expect(s.error, isNull);
    });

    test('a HARD attach rejection cleans the uploaded orphan bytes', () async {
      svc.pickResult = XFile.fromData(Uint8List(0), path: 'x.jpg');
      svc.compressResult = _result();
      repo.attachError =
          const ZukaRpcException(userMessage: 'too large', rawCode: 'ZK413');
      final n = hold(addKey);
      await n.pickFrom(ImageSource.gallery);
      await n.confirmUpload();
      final s = c.read(posterControllerProvider(addKey));
      expect(s.error, 'too large');
      expect(s.hasPoster, isFalse);
      expect(repo.removed, contains(repo.uploadedPath),
          reason: 'hard failure definitively did not land → clean the orphan');
    });

    test('a NETWORK attach failure keeps the maybe-referenced bytes (no delete)',
        () async {
      svc.pickResult = XFile.fromData(Uint8List(0), path: 'x.jpg');
      svc.compressResult = _result();
      repo.attachError =
          const ZukaRpcException(userMessage: 'offline', isNetwork: true);
      final n = hold(addKey);
      await n.pickFrom(ImageSource.gallery);
      await n.confirmUpload();
      final s = c.read(posterControllerProvider(addKey));
      expect(s.offline, isTrue);
      expect(repo.removed, isEmpty,
          reason: 'a network failure may have landed — never delete the bytes');
    });

    test('removePoster clears the reference and best-effort deletes the bytes',
        () async {
      repo.existingPath = 'g1/hero.webp';
      const editKey = (gatheringId: 'g1', discoverable: true);
      final n = hold(editKey);
      // Let the initial existing-poster read resolve.
      await Future<void>.delayed(Duration.zero);
      expect(c.read(posterControllerProvider(editKey)).hasPoster, isTrue);
      await n.removePoster();
      final s = c.read(posterControllerProvider(editKey));
      expect(repo.clearCount, 1);
      expect(repo.removed, contains('g1/hero.webp'));
      expect(s.hasPoster, isFalse);
    });
  });
}
