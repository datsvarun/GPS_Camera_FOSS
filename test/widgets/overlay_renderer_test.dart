import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/widgets/overlay_renderer.dart';

// `OverlayRenderHostState.render` awaits `WidgetsBinding.instance.endOfFrame`
// (resolved by an ordinary pumped frame) and then
// `RenderRepaintBoundary.toImage` / `Image.toByteData` (a real asynchronous
// round trip through the engine's raster pipeline). `tester.pump()` alone
// drives the first, but never drives the second to completion under
// `flutter_test` — confirmed by instrumenting `render()` with debugPrint
// before/after each await: `endOfFrame` returned immediately after one
// `pump()`, while `toImage`/`toByteData` only completed once the wait was
// moved inside `tester.runAsync()`. So every render is: pump once for the
// frame, then `runAsync` for the real engine work, bounded by `.timeout` so
// a genuine regression fails fast with a clear message instead of hanging
// for the test runner's default timeout.
Future<Uint8List> _pumpAndRender(
  WidgetTester tester,
  Future<Uint8List> future,
) async {
  await tester.pump();
  final bytes = await tester.runAsync<Uint8List>(
    () => future.timeout(const Duration(seconds: 5)),
  );
  expect(bytes, isNotNull, reason: 'render() did not complete');
  return bytes!;
}

/// A trivial decoded image, used to make a synthetic [RenderImage] report as
/// "loaded" in the [waitForTilesToSettle] unit tests below, without needing
/// any real image codec/network involved.
Future<ui.Image> _makeTestImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint());
  final picture = recorder.endRecording();
  final image = await picture.toImage(1, 1);
  picture.dispose();
  return image;
}

void main() {
  testWidgets('renders a card with no mini-map to PNG bytes', (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(
      MaterialApp(
        home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
      ),
    );

    final future = key.currentState!.render(
      latitude: 17.424791,
      longitude: 78.434297,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: true,
    );
    final bytes = await _pumpAndRender(tester, future);

    expect(bytes, isNotEmpty);
    expect(bytes.sublist(0, 4), [
      0x89,
      0x50,
      0x4E,
      0x47,
    ], reason: 'PNG magic number');
  });

  testWidgets('a no-location render does not wait for tiles', (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(
      MaterialApp(
        home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
      ),
    );

    final future = key.currentState!.render(
      latitude: 0,
      longitude: 0,
      address: 'Location not available',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: true),
      hasLocation: false,
    );
    final bytes = await _pumpAndRender(tester, future);

    expect(bytes, isNotEmpty);
  });

  testWidgets(
    'hasLocation:true at exactly (0, 0) does not wait for tiles either '
    '(WatermarkCard draws a placeholder there, not a map)',
    (tester) async {
      final key = GlobalKey<OverlayRenderHostState>();

      await tester.pumpWidget(
        MaterialApp(
          home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
        ),
      );

      var tilePollDelayCalls = 0;
      final stopwatch = Stopwatch()..start();

      // Before the fix, `render()` gated the tile wait on
      // `showMiniMap && hasLocation` alone, which disagreed with
      // WatermarkCard's own `(lat != 0 || lng != 0)` check: this exact input
      // used to enter waitForTilesToSettle, find zero RenderImage nodes
      // (because no map was ever drawn), and spin for the full
      // kTileLoadTimeout (15s) before throwing TileLoadTimeoutException for a
      // card that had actually rendered fine. After the fix (shared
      // watermarkCardDrawsMiniMap predicate) it must return promptly and must
      // never invoke tilePollDelay at all.
      final future = key.currentState!.render(
        latitude: 0,
        longitude: 0,
        address: 'Location not available',
        timestamp: DateTime(2026, 8, 18, 14, 17),
        settings: const OverlaySettings(showMiniMap: true),
        hasLocation: true,
        tilePollDelay: (duration) {
          tilePollDelayCalls++;
          return Future<void>.delayed(duration);
        },
      );
      final bytes = await _pumpAndRender(tester, future);
      stopwatch.stop();

      expect(bytes, isNotEmpty);
      expect(
        tilePollDelayCalls,
        0,
        reason:
            'no map is drawn at (0, 0), so there is nothing to wait '
            'tiles for',
      );
      expect(
        stopwatch.elapsed,
        lessThan(const Duration(seconds: 1)),
        reason:
            'a mis-gated render used to block for the full '
            '15s kTileLoadTimeout; this must return promptly instead',
      );
    },
  );

  testWidgets(
    'a second overlapping render() fails loudly instead of corrupting '
    'the first',
    (tester) async {
      final key = GlobalKey<OverlayRenderHostState>();

      await tester.pumpWidget(
        MaterialApp(
          home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
        ),
      );

      final first = key.currentState!.render(
        latitude: 17.4,
        longitude: 78.4,
        address: 'First Photo',
        timestamp: DateTime(2026, 8, 18, 14, 17),
        settings: const OverlaySettings(showMiniMap: false),
        hasLocation: true,
      );

      // Started while `first` is still in flight (before it has even reached
      // its first await's continuation) — this must be rejected rather than
      // silently overwriting `first`'s in-progress card with these values.
      final second = key.currentState!.render(
        latitude: 1.0,
        longitude: 2.0,
        address: 'Second Photo',
        timestamp: DateTime(2026, 8, 18, 14, 17),
        settings: const OverlaySettings(showMiniMap: false),
        hasLocation: true,
      );

      await expectLater(second, throwsA(isA<StateError>()));

      // The first render must still complete normally afterwards.
      final bytes = await _pumpAndRender(tester, first);
      expect(bytes, isNotEmpty);
    },
  );

  testWidgets('a render that throws still unmounts the card', (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(
      MaterialApp(
        home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
      ),
    );

    // Forces a failure through the tile-wait seam added for testability,
    // without needing real tiles or the toImage/toByteData round trip: the
    // injected delay rejects immediately, so waitForTilesToSettle throws and
    // render()'s finally block is exercised on a genuine failure rather than
    // only on the happy path.
    final future = key.currentState!.render(
      latitude: 17.4,
      longitude: 78.4,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: true),
      hasLocation: true,
      tilePollDelay: (_) =>
          Future<void>.error(Exception('forced failure for test')),
    );
    // Attach the failure expectation before pumping: the rejection actually
    // happens *during* the pump below (once endOfFrame resolves and
    // waitForTilesToSettle's injected delay rejects), and an error that
    // lands on a Future with no listener yet is reported by the test
    // framework as an uncaught error rather than being delivered here, even
    // though a listener is attached moments later.
    final expectation = expectLater(future, throwsA(isA<Exception>()));

    await tester.pump();
    await expectation;
    await tester.pumpAndSettle();

    expect(
      find.text('Hyderabad'),
      findsNothing,
      reason:
          'a card left mounted after a failed render would be '
          'snapshotted for the next photo',
    );
  });

  testWidgets('the render card is not left mounted afterwards', (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(
      MaterialApp(
        home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
      ),
    );

    final future = key.currentState!.render(
      latitude: 17.4,
      longitude: 78.4,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: true,
    );
    await _pumpAndRender(tester, future);
    await tester.pumpAndSettle();

    expect(
      find.text('Hyderabad'),
      findsNothing,
      reason: 'a stale card would be snapshotted for the next photo',
    );
  });

  // --- waitForTilesToSettle, exercised directly and deterministically ---
  //
  // These do not go through OverlayRenderHost/WatermarkCard/FlutterMap at
  // all: they build a bare RenderRepaintBoundary/RenderImage pair by hand
  // (visitChildren works on an unattached render tree, so no pump/pipeline
  // is needed) and inject a fake clock and an immediate delay. This is the
  // seam added specifically because real tiles never load under
  // flutter_test and Future.delayed/DateTime.now cannot be driven by
  // tester.pump — without it, this function's poll interval, stability
  // count and timeout arithmetic had no coverage at all.
  test('settles once every tile image has decoded and stays stable', () async {
    final renderImage = RenderImage();
    final boundary = RenderRepaintBoundary(child: renderImage);
    final testImage = await _makeTestImage();
    addTearDown(testImage.dispose);

    var pollCount = 0;
    Future<void> fakeDelay(Duration d) async {
      pollCount++;
      if (pollCount == 2) {
        renderImage.image = testImage;
      }
    }

    var clockCalls = 0;
    DateTime fakeNow() =>
        DateTime(2026).add(Duration(milliseconds: 10 * clockCalls++));

    await waitForTilesToSettle(
      boundary,
      timeout: const Duration(seconds: 1),
      delay: fakeDelay,
      now: fakeNow,
    );

    // Image set on poll 2; needs 3 consecutive settled polls (2, 3, 4)
    // before returning.
    expect(pollCount, 4);
  });

  test('throws TileLoadTimeoutException once the fake clock passes the '
      'deadline', () async {
    final renderImage = RenderImage(); // image never set: never settles.
    final boundary = RenderRepaintBoundary(child: renderImage);

    var now = DateTime(2026);
    DateTime fakeNow() => now;
    Future<void> fakeDelay(Duration d) async {
      // Jump straight past the deadline; no real waiting needed for this
      // test to be both fast and deterministic.
      now = now.add(const Duration(seconds: 20));
    }

    await expectLater(
      waitForTilesToSettle(
        boundary,
        timeout: const Duration(seconds: 15),
        delay: fakeDelay,
        now: fakeNow,
      ),
      throwsA(isA<TileLoadTimeoutException>()),
    );
  });
}
