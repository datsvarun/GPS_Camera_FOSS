import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/overlay_settings.dart';
import 'watermark_card.dart';

/// Thrown by [OverlayRenderHostState.render] when the mini-map's tiles have
/// not finished loading within [kTileLoadTimeout].
///
/// The caller should treat this as a failure for that one photo (skip it,
/// surface an error) rather than composite a photo with a blank grey map.
class TileLoadTimeoutException implements Exception {
  final String message;

  const TileLoadTimeoutException(this.message);

  @override
  String toString() => 'TileLoadTimeoutException: $message';
}

/// How long [OverlayRenderHostState.render] will wait for mini-map tiles to
/// finish loading before giving up on that photo.
///
/// On the camera screen the map has typically been on screen for a while
/// before the shutter is pressed, so its tiles are already cached; this
/// bound only matters for the offscreen render path used by gallery import,
/// where every photo renders the map fresh.
const Duration kTileLoadTimeout = Duration(seconds: 15);

/// How often [waitForTilesToSettle] re-checks the tile images. Short enough
/// not to add noticeable latency once tiles are already cached, long enough
/// not to busy-loop.
const Duration _tilePollInterval = Duration(milliseconds: 50);

/// Consecutive polls that must all observe every known tile image decoded
/// before the map is treated as settled. A single "all loaded" snapshot can
/// coincide with a tile grid that is still being built out (more tiles about
/// to be inserted), so the state has to hold steady rather than being
/// trusted on one read.
const int _requiredStableChecks = 3;

/// Default implementation of the injectable delay used by
/// [waitForTilesToSettle]. Kept as a named top-level function (rather than a
/// lambda) so it is a valid compile-time constant default parameter value.
Future<void> _defaultTileDelay(Duration duration) =>
    Future<void>.delayed(duration);

/// Polls the render tree under [boundary] until every tile image found has
/// finished decoding — successfully or with an error — or until [timeout]
/// elapses, in which case it throws [TileLoadTimeoutException].
///
/// `flutter_map` has no public "all tiles settled" callback, so this walks
/// the tree looking for [RenderImage] objects — the render object behind the
/// `RawImage` widget `flutter_map` paints each tile with — which is a
/// stable, fully public Flutter API rather than reaching into
/// `flutter_map`'s internals. A tile is "settled" once its
/// [RenderImage.image] is non-null (the decoded frame has arrived).
///
/// [delay] and [now] exist purely so tests can drive this deterministically:
/// a real `Future.delayed` created inside a `testWidgets` body binds to
/// `flutter_test`'s fake-time zone and never fires, and `tester.pump` never
/// advances real `DateTime.now()` — so without this seam, the poll interval,
/// the stability count and the timeout arithmetic are unreachable by any
/// test, not merely awkward to exercise. Production callers should leave
/// both at their defaults.
///
/// The tree walk in [visit] below has no cycle guard or maximum depth: it
/// trusts that a `RenderObject` tree is acyclic and finite, which holds for
/// every tree Flutter itself builds (including `flutter_map`'s). Worth
/// revisiting only if this function is ever pointed at a render tree from an
/// untrusted or non-Flutter-managed source.
@visibleForTesting
Future<void> waitForTilesToSettle(
  RenderRepaintBoundary boundary, {
  Duration timeout = kTileLoadTimeout,
  Future<void> Function(Duration duration) delay = _defaultTileDelay,
  DateTime Function() now = DateTime.now,
}) async {
  final deadline = now().add(timeout);
  var stableChecks = 0;

  while (true) {
    await delay(_tilePollInterval);

    final tileImages = <RenderImage>[];
    void visit(RenderObject object) {
      if (object is RenderImage) tileImages.add(object);
      object.visitChildren(visit);
    }

    boundary.visitChildren(visit);

    final settled =
        tileImages.isNotEmpty && tileImages.every((r) => r.image != null);

    if (settled) {
      stableChecks++;
      if (stableChecks >= _requiredStableChecks) return;
    } else {
      stableChecks = 0;
    }

    if (now().isAfter(deadline)) {
      throw TileLoadTimeoutException(
        'Timed out after ${timeout.inSeconds}s waiting for mini-map tiles '
        'to load.',
      );
    }
  }
}

/// Hosts an off-viewport, always-painted copy of [WatermarkCard] so photos
/// imported from the gallery — which have no live camera preview to snapshot
/// a card from — can still get a burned-in GPS overlay.
///
/// [child] is whatever the caller actually wants visible; the render card is
/// layered alongside it in a [Stack], pushed far outside the viewport so it
/// never affects layout and is never seen by the user.
class OverlayRenderHost extends StatefulWidget {
  final Widget child;

  const OverlayRenderHost({super.key, required this.child});

  @override
  State<OverlayRenderHost> createState() => OverlayRenderHostState();
}

class OverlayRenderHostState extends State<OverlayRenderHost> {
  final GlobalKey _boundaryKey = GlobalKey();

  bool _cardMounted = false;
  double _latitude = 0;
  double _longitude = 0;
  String _address = '';
  DateTime _timestamp = DateTime.now();
  OverlaySettings _settings = const OverlaySettings();
  bool _hasLocation = true;

  // Guards against overlapping renders. All render inputs live on this
  // State's fields and there is a single shared boundary/card, so a second
  // render() starting before the first's toImage() completes would silently
  // overwrite the first's values and repaint the shared card — corrupting
  // one or both snapshots (a photo stamped with another photo's
  // coordinates). Nothing about the current call sites overlaps calls today,
  // but that is exactly the kind of invariant a future change (e.g. an
  // accidental Future.wait over an import batch) could break silently, so it
  // is enforced here instead of merely documented.
  bool _isRendering = false;

  /// Renders a [WatermarkCard] carrying the supplied data to PNG bytes,
  /// without any camera preview or other live widget on screen.
  ///
  /// Steps: mount the card off-viewport with an explicit width so output is
  /// deterministic across devices, wait for it to be laid out and painted,
  /// wait for the mini-map's tiles to settle (only when there is a map to
  /// wait for), snapshot it, then always unmount the card again — a card
  /// left mounted after a failure is exactly what the *next* call to
  /// [render] would snapshot, silently carrying this photo's coordinates
  /// onto the next one.
  ///
  /// [tilePollDelay] and [clock] are forwarded to [waitForTilesToSettle] and
  /// exist only so tests can drive the tile-wait deterministically;
  /// production callers should leave both at their defaults.
  Future<Uint8List> render({
    required double latitude,
    required double longitude,
    required String address,
    required DateTime timestamp,
    required OverlaySettings settings,
    required bool hasLocation,
    @visibleForTesting
    Future<void> Function(Duration duration) tilePollDelay = _defaultTileDelay,
    @visibleForTesting DateTime Function() clock = DateTime.now,
  }) async {
    if (_isRendering) {
      throw StateError(
        'OverlayRenderHostState.render() was called while a previous '
        'render was still in progress. Renders must run one at a time: an '
        'overlapping call would overwrite the in-flight render\'s data on '
        'the shared card before it is snapshotted.',
      );
    }
    _isRendering = true;

    setState(() {
      _cardMounted = true;
      _latitude = latitude;
      _longitude = longitude;
      _address = address;
      _timestamp = timestamp;
      _settings = settings;
      _hasLocation = hasLocation;
    });

    try {
      // Let the frame in which the card was mounted actually build, lay out
      // and paint before we touch its render object.
      await WidgetsBinding.instance.endOfFrame;

      final boundary =
          _boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('Overlay render boundary was not mounted.');
      }

      // Nothing to wait for when there is no mini-map being drawn: a photo
      // with no location, or a settings profile with the map turned off,
      // must not be delayed by a timeout for a map it never renders. This
      // must match WatermarkCard's own decision exactly (see
      // watermarkCardDrawsMiniMap) — showMiniMap && hasLocation alone is not
      // enough, since (0, 0) draws a placeholder icon rather than a map.
      if (watermarkCardDrawsMiniMap(
        settings: settings,
        hasLocation: hasLocation,
        latitude: latitude,
        longitude: longitude,
      )) {
        await waitForTilesToSettle(boundary, delay: tilePollDelay, now: clock);
      }

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode overlay card as PNG.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      _isRendering = false;
      if (mounted) {
        setState(() {
          _cardMounted = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        // Positioned far outside the viewport — deliberately NOT `Offstage`
        // or `Visibility`. `Offstage` widgets are laid out but never
        // painted, and `RenderRepaintBoundary.toImage` throws on a boundary
        // that has never been painted. Pushing the card off to the side
        // keeps it genuinely laid out and painted every frame (so it can be
        // snapshotted) while staying invisible to the user. Do not
        // "simplify" this to `Offstage`/`Visibility` — it will break
        // gallery import silently, since `toImage` fails only when a photo
        // actually goes through this path.
        Positioned(
          left: -10000,
          top: 0,
          child: _cardMounted
              ? RepaintBoundary(
                  key: _boundaryKey,
                  child: WatermarkCard(
                    latitude: _latitude,
                    longitude: _longitude,
                    address: _address,
                    timestamp: _timestamp,
                    settings: _settings,
                    hasLocation: _hasLocation,
                    width: 360,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
