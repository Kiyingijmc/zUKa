import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/env.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/features/discovery/city_pulse_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';

/// Proof #2, end-to-end in ONE frame: renders the REAL zero-login feed (real
/// anon RPCs → real local DB, no fake data, no override) on the -d linux device
/// and captures it. This is the live-data-on-device artifact.
///
///   flutter test integration_test/city_pulse_live_shot_test.dart \
///     -d linux --dart-define-from-file=env/local.json
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('render the LIVE zero-login feed → PNG (real anon data)',
      (tester) async {
    if (!Env.isConfigured) {
      markTestSkipped('needs --dart-define-from-file=env/local.json');
      return;
    }
    zukaReduceMotion = true;
    await _loadFonts();
    await Supabase.initialize(
      url: Env.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: Env.supabaseAnonKey,
    );
    tester.view.physicalSize = const Size(1080, 2280);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    // Force the REAL load (anon RPCs, no session) before pumping the tree.
    await tester.runAsync(
      () => container.read(cityPulseControllerProvider.future),
    );

    final key = GlobalKey();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(key: key, child: const CityPulseScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The real anon feed must have rendered a Live Now band.
    expect(find.text('Live Now'), findsOneWidget);

    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = File('docs/sessions/artifacts/F001_city_pulse_live.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(png!.buffer.asUint8List());
    // ignore: avoid_print
    print('WROTE ${out.absolute.path} (${out.lengthSync()} bytes)');
    expect(out.existsSync(), isTrue);
  });
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final p in paths) {
      loader.addFont(File(p).readAsBytes().then((b) => b.buffer.asByteData()));
    }
    await loader.load();
  }

  await load('SpaceGrotesk', ['fonts/SpaceGrotesk-VariableFont_wght.ttf']);
  await load('Inter', ['fonts/Inter-VariableFont.ttf']);
  await load('SpaceMono',
      ['fonts/SpaceMono-Regular.ttf', 'fonts/SpaceMono-Bold.ttf']);
}
