# EXIF Metadata and Gallery Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Write real EXIF (including GPS) into captured photos, import existing gallery photos and stamp them with the same overlay, and let a photo be re-saved to the device gallery from the detail screen.

**Architecture:** A single `ExifService` reads and writes geo EXIF and is shared by capture and import. `WatermarkService` stops discarding metadata. An offscreen renderer produces overlay PNGs without a camera preview so the import pipeline can reuse the real `WatermarkCard`. Import is a UI-free service driven by a batch screen.

**Tech Stack:** Flutter 3.44 / Dart 3.12, `image` 4.8.0 (already present, handles EXIF read+write), `image_picker` (new), existing `WatermarkService` / `StorageService` / `GalleryService`.

**Spec:** `docs/superpowers/specs/2026-08-18-exif-and-gallery-import-design.md`

## Global Constraints

- Dart SDK `^3.12.0`; do not raise the floor.
- `flutter analyze` must report ZERO issues project-wide. It is currently clean.
- Do NOT use `Color.value` or `withOpacity` (both deprecated). Use `withValues(alpha: ...)`.
- Do NOT use bare `print`; lints forbid it. Use `debugPrint` or `developer.log`.
- No state-management package. `ValueNotifier` + `ValueListenableBuilder` only.
- Tests mirror `lib/` structure under `test/`.
- Imported photos always save to `DCIM/GPS Camera/`, regardless of the `saveToGallery` setting.
- A photo without GPS must never render `0.000000, 0.000000`. The coordinates row is suppressed entirely.
- Deleting a photo in the app must NOT delete the copy in `DCIM/`.
- `image` 4.8.0 API facts, verified against the installed package: `img.Image.exif` is readable and writable; `encodeJpg` writes `image.exif`; `IfdDirectory.setGpsLocation({latitude, longitude})` sets absolute values plus the `N`/`S` and `E`/`W` refs; `gpsLatitude`/`gpsLongitude` getters return ABSOLUTE values, so the sign must be reapplied from the ref on read; there are NO named altitude accessors, so GPSAltitude is raw tag `0x0006` and GPSAltitudeRef is `0x0005`; `IfdValueRational` and `IfdValueAscii` exist.

---

### Task 1: ExifService — read and write geo EXIF

**Files:**
- Create: `lib/services/exif_service.dart`
- Test: `test/services/exif_service_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `class GeoExif { final double latitude; final double longitude; final double altitude; final DateTime? takenAt; }`; `GeoExif? readGeoExif(Uint8List bytes)`; `void writeGeoExif(img.Image target, {required double latitude, required double longitude, required double altitude, required DateTime takenAt})`.

Reading and writing live in one task because the round-trip test needs both.

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:gps_camera/services/exif_service.dart';

Uint8List _jpegWithGeo({
  required double lat,
  required double lng,
  required double alt,
  required DateTime takenAt,
}) {
  final image = img.Image(width: 8, height: 8);
  writeGeoExif(image,
      latitude: lat, longitude: lng, altitude: alt, takenAt: takenAt);
  return Uint8List.fromList(img.encodeJpg(image));
}

void main() {
  final takenAt = DateTime(2026, 8, 18, 14, 30, 5);

  group('round-trip', () {
    test('northern and eastern hemisphere survives encode/decode', () {
      final bytes = _jpegWithGeo(
          lat: 17.424791, lng: 78.434297, alt: 525.0, takenAt: takenAt);
      final result = readGeoExif(bytes)!;

      expect(result.latitude, closeTo(17.424791, 0.0001));
      expect(result.longitude, closeTo(78.434297, 0.0001));
    });

    test('southern and western hemisphere keeps its negative sign', () {
      final bytes = _jpegWithGeo(
          lat: -33.865143, lng: -151.209900, alt: 58.0, takenAt: takenAt);
      final result = readGeoExif(bytes)!;

      expect(result.latitude, closeTo(-33.865143, 0.0001),
          reason: 'southern latitude must be negative, not absolute');
      expect(result.longitude, closeTo(-151.209900, 0.0001),
          reason: 'western longitude must be negative, not absolute');
    });

    test('mixed hemispheres are not confused with each other', () {
      final bytes = _jpegWithGeo(
          lat: -33.865143, lng: 151.209900, alt: 0.0, takenAt: takenAt);
      final result = readGeoExif(bytes)!;

      expect(result.latitude, lessThan(0));
      expect(result.longitude, greaterThan(0));
    });

    test('altitude above sea level round-trips', () {
      final bytes =
          _jpegWithGeo(lat: 17.4, lng: 78.4, alt: 525.0, takenAt: takenAt);
      expect(readGeoExif(bytes)!.altitude, closeTo(525.0, 0.5));
    });

    test('altitude below sea level keeps its negative sign', () {
      final bytes =
          _jpegWithGeo(lat: 31.5, lng: 35.5, alt: -430.0, takenAt: takenAt);
      expect(readGeoExif(bytes)!.altitude, closeTo(-430.0, 0.5),
          reason: 'GPSAltitudeRef 1 means below sea level');
    });

    test('capture time round-trips', () {
      final bytes =
          _jpegWithGeo(lat: 17.4, lng: 78.4, alt: 0, takenAt: takenAt);
      expect(readGeoExif(bytes)!.takenAt, takenAt);
    });

    test('writing sets orientation to normal', () {
      final image = img.Image(width: 8, height: 8);
      writeGeoExif(image,
          latitude: 17.4, longitude: 78.4, altitude: 0, takenAt: takenAt);
      expect(image.exif.imageIfd.orientation, 1,
          reason: 'pixels are already upright; a stale tag rotates them again');
    });
  });

  group('absent or malformed input', () {
    test('returns null for an image with no GPS data', () {
      final image = img.Image(width: 8, height: 8);
      final bytes = Uint8List.fromList(img.encodeJpg(image));
      expect(readGeoExif(bytes), isNull);
    });

    test('returns null rather than throwing on non-image bytes', () {
      expect(readGeoExif(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });

    test('returns null on empty bytes', () {
      expect(readGeoExif(Uint8List(0)), isNull);
    });

    test('treats a missing latitude ref as northern rather than throwing', () {
      final image = img.Image(width: 8, height: 8);
      image.exif.gpsIfd.gpsLatitude = 17.4;
      image.exif.gpsIfd.gpsLongitude = 78.4;
      final bytes = Uint8List.fromList(img.encodeJpg(image));

      final result = readGeoExif(bytes);
      expect(result, isNotNull);
      expect(result!.latitude, greaterThan(0));
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd "d:/Code/GPS_Camera" && flutter test test/services/exif_service_test.dart`
Expected: FAIL — `Target of URI doesn't exist: 'package:gps_camera/services/exif_service.dart'`

- [ ] **Step 3: Write the implementation**

```dart
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Geo metadata extracted from an image's EXIF.
class GeoExif {
  final double latitude;
  final double longitude;
  final double altitude;
  final DateTime? takenAt;

  const GeoExif({
    required this.latitude,
    required this.longitude,
    required this.altitude,
    this.takenAt,
  });
}

// GPS altitude has no named accessor in image 4.8.0, so the raw tags are used.
const int _kGpsAltitudeRef = 0x0005;
const int _kGpsAltitude = 0x0006;
const int _kDateTimeOriginal = 0x9003;
const int _kDateTime = 0x0132;

/// Reads GPS and capture time from [bytes].
///
/// Returns null when the image carries no usable location. Never throws: the
/// input is arbitrary user-chosen media and may not be an image at all.
GeoExif? readGeoExif(Uint8List bytes) {
  try {
    final image = img.decodeImage(bytes);
    if (image == null) return null;

    final gps = image.exif.gpsIfd;
    final lat = gps.gpsLatitude;
    final lng = gps.gpsLongitude;
    if (lat == null || lng == null) return null;

    // The stored rationals are always positive; the hemisphere lives in a
    // separate ref tag. Ignoring it puts the photo in the wrong hemisphere.
    final latRef = gps.gpsLatitudeRef?.trim().toUpperCase();
    final lngRef = gps.gpsLongitudeRef?.trim().toUpperCase();
    final signedLat = latRef == 'S' ? -lat.abs() : lat.abs();
    final signedLng = lngRef == 'W' ? -lng.abs() : lng.abs();

    final rawAltitude = gps.data[_kGpsAltitude]?.toDouble() ?? 0.0;
    // GPSAltitudeRef 1 means below sea level.
    final belowSeaLevel = (gps.data[_kGpsAltitudeRef]?.toInt() ?? 0) == 1;
    final altitude = belowSeaLevel ? -rawAltitude.abs() : rawAltitude.abs();

    return GeoExif(
      latitude: signedLat,
      longitude: signedLng,
      altitude: altitude,
      takenAt: _readTakenAt(image),
    );
  } catch (_) {
    return null;
  }
}

DateTime? _readTakenAt(img.Image image) {
  final raw = image.exif.exifIfd.data[_kDateTimeOriginal]?.toString() ??
      image.exif.imageIfd.data[_kDateTime]?.toString();
  if (raw == null) return null;
  // EXIF format is 'YYYY:MM:DD HH:MM:SS'.
  final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})')
      .firstMatch(raw.trim());
  if (match == null) return null;
  try {
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6)!),
    );
  } catch (_) {
    return null;
  }
}

/// Writes GPS and capture time onto [target]'s EXIF, ready for encoding.
///
/// Orientation is explicitly reset to 1: the pixels handed to this function are
/// already upright, so carrying a source orientation tag through would make
/// viewers rotate an already-rotated image.
void writeGeoExif(
  img.Image target, {
  required double latitude,
  required double longitude,
  required double altitude,
  required DateTime takenAt,
}) {
  final gps = target.exif.gpsIfd;
  // Sets absolute values plus the N/S and E/W refs.
  gps.setGpsLocation(latitude: latitude, longitude: longitude);
  gps.data[_kGpsAltitude] =
      img.IfdValueRational((altitude.abs() * 100).round(), 100);
  gps.data[_kGpsAltitudeRef] = img.IfdValueByte(altitude < 0 ? 1 : 0);

  final stamp = _formatExifDate(takenAt);
  target.exif.exifIfd.data[_kDateTimeOriginal] = img.IfdValueAscii(stamp);
  target.exif.imageIfd.data[_kDateTime] = img.IfdValueAscii(stamp);

  target.exif.imageIfd.orientation = 1;
}

String _two(int v) => v.toString().padLeft(2, '0');

String _formatExifDate(DateTime d) =>
    '${d.year}:${_two(d.month)}:${_two(d.day)} '
    '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/services/exif_service_test.dart && flutter analyze`
Expected: all PASS, analyzer clean.

If `IfdValueByte` or `IfdValueRational` constructors differ in this package version, read `image-4.8.0/lib/src/exif/ifd_value.dart` and adapt the implementation. Do NOT weaken the assertions to match a broken implementation.

- [ ] **Step 5: Commit**

```bash
git add lib/services/exif_service.dart test/services/exif_service_test.dart
git commit -m "Add ExifService for reading and writing geo EXIF"
```

---

### Task 2: Preserve and write EXIF through compositing

**Files:**
- Modify: `lib/services/watermark_service.dart`
- Test: `test/services/watermark_exif_test.dart`

**Interfaces:**
- Consumes: `writeGeoExif`, `readGeoExif` (Task 1).
- Produces: top-level `Uint8List compositeWithMetadata({required Uint8List photoBytes, required Uint8List cardBytes, required double latitude, required double longitude, required double altitude, required DateTime takenAt})`; and `WatermarkService.applyWatermark({required String basePhotoPath, required Uint8List cardPngBytes, bool keepOriginal = false, required double latitude, required double longitude, required double altitude, required DateTime takenAt})` returning the same record shape as today.

Compositing currently decodes and re-encodes, discarding every EXIF tag the camera wrote. This task stops that loss and adds GPS.

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:gps_camera/services/exif_service.dart';
import 'package:gps_camera/services/watermark_service.dart';

Uint8List _card() =>
    Uint8List.fromList(img.encodePng(img.Image(width: 16, height: 8)));

void main() {
  test('composited output carries the GPS it was given', () {
    final out = compositeWithMetadata(
      photoBytes:
          Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64))),
      cardBytes: _card(),
      latitude: -33.865143,
      longitude: 151.209900,
      altitude: 58.0,
      takenAt: DateTime(2026, 8, 18, 14, 30, 5),
    );

    final geo = readGeoExif(out)!;
    expect(geo.latitude, closeTo(-33.865143, 0.0001));
    expect(geo.longitude, closeTo(151.209900, 0.0001));
    expect(geo.takenAt, DateTime(2026, 8, 18, 14, 30, 5));
  });

  test('metadata already present in the source survives compositing', () {
    final withMake = img.Image(width: 64, height: 64);
    withMake.exif.imageIfd.make = 'TestCam';

    final out = compositeWithMetadata(
      photoBytes: Uint8List.fromList(img.encodeJpg(withMake)),
      cardBytes: _card(),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    expect(img.decodeImage(out)!.exif.imageIfd.make, 'TestCam',
        reason: 're-encoding must not discard the camera own metadata');
  });

  test('output orientation is normal so viewers do not re-rotate', () {
    final out = compositeWithMetadata(
      photoBytes:
          Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64))),
      cardBytes: _card(),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    expect(img.decodeImage(out)!.exif.imageIfd.orientation, 1);
  });

  test('the card is actually composited onto the photo', () {
    final out = compositeWithMetadata(
      photoBytes:
          Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64))),
      cardBytes: _card(),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    final decoded = img.decodeImage(out)!;
    expect(decoded.width, 64);
    expect(decoded.height, 64);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/services/watermark_exif_test.dart`
Expected: FAIL — `compositeWithMetadata` is not defined.

- [ ] **Step 3: Implement**

Rename the existing private `_compositeWatermark` to a public top-level `compositeWithMetadata`, keeping it top-level and capture-free so `Isolate.run` can still take it. It must:

1. decode the photo and the card exactly as today
2. **capture the source image's `exif` before compositing**
3. composite the card exactly as today — same 92% target width, same 3% bottom margin, cubic interpolation, centred horizontally
4. assign the preserved EXIF onto the composited image
5. call `writeGeoExif(...)` with the supplied coordinates and timestamp
6. return `Uint8List.fromList(img.encodeJpg(image, quality: 95))`

Then extend `applyWatermark` with the four new required named parameters and pass them into the isolate call alongside the existing bytes. Keep the record argument pattern the isolate already uses.

Do NOT change the `keepOriginal` behaviour, the copy-before-delete ordering, the orphan cleanup in the catch block, or the returned record shape. All were reviewed and are correct.

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/services/ && flutter analyze lib/services/watermark_service.dart`
Expected: PASS, analyzer clean for that file. `lib/screens/camera_screen.dart` will not compile until Task 8 — expected, which is why the analyzer is scoped here.

- [ ] **Step 5: Commit**

```bash
git add lib/services/watermark_service.dart test/services/watermark_exif_test.dart
git commit -m "Preserve source EXIF through compositing and write GPS

Compositing decoded and re-encoded the JPEG, silently discarding every tag the
camera wrote, so location existed only as burned-in pixels and an index row."
```

---

### Task 3: WatermarkCard gains an explicit no-location state

**Files:**
- Modify: `lib/widgets/watermark_card.dart`
- Modify: `test/widgets/watermark_card_test.dart`

**Interfaces:**
- Consumes: nothing new.
- Produces: `WatermarkCard(..., bool hasLocation = true)`.

The card currently infers "no GPS" from `latitude == 0 && longitude == 0`, conflating unknown with the origin. Import needs to state "no location" explicitly.

- [ ] **Step 1: Write the failing test**

Add to the existing test file, reusing its `_wrap` helper:

```dart
  testWidgets('suppresses the coordinates row when there is no location',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 0,
      longitude: 0,
      address: 'Location not available',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: false,
      width: 340,
    )));

    expect(find.text('Location not available'), findsOneWidget);
    expect(find.textContaining('0.000000'), findsNothing,
        reason: '0,0 is a real place in the Gulf of Guinea');
  });

  testWidgets('still shows coordinates when a location is present',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      width: 340,
    )));

    expect(find.text('17.424791, 78.434297'), findsOneWidget);
  });

  testWidgets('no-location card joins its remaining rows with one divider',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 0,
      longitude: 0,
      address: 'Location not available',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: false,
      width: 340,
    )));

    // address + date/time visible, coordinates suppressed -> exactly one divider
    expect(find.byType(WatermarkCardDivider), findsOneWidget);
  });
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/widgets/watermark_card_test.dart`
Expected: FAIL — `WatermarkCard` has no `hasLocation` parameter.

- [ ] **Step 3: Implement**

Add `final bool hasLocation;` defaulting to `true`. Treat the coordinates row as visible only when `settings.showCoordinates && hasLocation`, and drive the mini-map placeholder from `hasLocation` in addition to the existing valid-GPS check.

Leave the row/divider joining logic untouched. It already joins whatever rows are visible, so suppressing a row drops the correct divider automatically — that is exactly why it was restructured that way.

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/widgets/ && flutter analyze lib/widgets/watermark_card.dart`
Expected: all PASS including the existing 8-combination divider tests, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/watermark_card.dart test/widgets/watermark_card_test.dart
git commit -m "Distinguish unknown location from the origin in WatermarkCard"
```

---

### Task 4: Offscreen overlay renderer

**Files:**
- Create: `lib/widgets/overlay_renderer.dart`
- Test: `test/widgets/overlay_renderer_test.dart`

**Interfaces:**
- Consumes: `WatermarkCard` with `hasLocation` (Task 3), `OverlaySettings`.
- Produces: `class OverlayRenderHost extends StatefulWidget` taking a `child`, with `class OverlayRenderHostState` exposing `Future<Uint8List> render({required double latitude, required double longitude, required String address, required DateTime timestamp, required OverlaySettings settings, required bool hasLocation})`; `const Duration kTileLoadTimeout = Duration(seconds: 15)`; `class TileLoadTimeoutException implements Exception`.

The camera snapshots the card from the live tree. Import has no such widget, so the card is mounted in a `RepaintBoundary` that is genuinely laid out and painted but positioned outside the viewport.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/widgets/overlay_renderer.dart';

void main() {
  testWidgets('renders a card with no mini-map to PNG bytes', (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(MaterialApp(
      home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
    ));

    final future = key.currentState!.render(
      latitude: 17.424791,
      longitude: 78.434297,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: true,
    );
    await tester.pumpAndSettle();
    final bytes = await future;

    expect(bytes, isNotEmpty);
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47],
        reason: 'PNG magic number');
  });

  testWidgets('a no-location render does not wait for tiles', (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(MaterialApp(
      home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
    ));

    final future = key.currentState!.render(
      latitude: 0,
      longitude: 0,
      address: 'Location not available',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: true),
      hasLocation: false,
    );
    await tester.pumpAndSettle();

    expect(await future, isNotEmpty);
  });

  testWidgets('the render card is not left mounted afterwards',
      (tester) async {
    final key = GlobalKey<OverlayRenderHostState>();

    await tester.pumpWidget(MaterialApp(
      home: OverlayRenderHost(key: key, child: const SizedBox.shrink()),
    ));

    final future = key.currentState!.render(
      latitude: 17.4,
      longitude: 78.4,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: true,
    );
    await tester.pumpAndSettle();
    await future;
    await tester.pumpAndSettle();

    expect(find.text('Hyderabad'), findsNothing,
        reason: 'a stale card would be snapshotted for the next photo');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/widgets/overlay_renderer_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Implement**

`OverlayRenderHost` wraps `child` in a `Stack`. Alongside it, place the card being rendered inside a `Positioned` pushed far outside the visible area (for example `left: -10000, top: 0`), wrapped in a `RepaintBoundary` holding a `GlobalKey`.

Off-viewport but NOT `Offstage` matters: `Offstage` widgets are not painted, and `toImage` on an unpainted boundary fails. Do not "simplify" this to `Offstage` or `Visibility`.

`render(...)` must:
1. `setState` to mount the card with the supplied values and an explicit `width: 360` so output is deterministic across devices
2. `await WidgetsBinding.instance.endOfFrame` so it is laid out and painted
3. when `settings.showMiniMap && hasLocation`, wait for tiles; otherwise go straight to the snapshot
4. `boundary.toImage(pixelRatio: 3.0)` then `toByteData(format: ui.ImageByteFormat.png)`
5. complete with the bytes

For tile waiting, poll the mounted `FlutterMap`'s tile-loading state at a short interval until it settles, bounded by `kTileLoadTimeout`. On timeout throw `TileLoadTimeoutException` with a human-readable message; the caller turns it into a per-photo failure rather than stamping a blank map.

Always unmount the card in a `finally`, so a failure cannot leave a stale card mounted for the next photo.

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/widgets/overlay_renderer_test.dart && flutter analyze lib/widgets/overlay_renderer.dart`
Expected: PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/overlay_renderer.dart test/widgets/overlay_renderer_test.dart
git commit -m "Add offscreen overlay renderer for imported photos"
```

---

### Task 5: Import pipeline service

**Files:**
- Create: `lib/services/import_service.dart`
- Test: `test/services/import_service_test.dart`

**Interfaces:**
- Consumes: `readGeoExif` (Task 1).
- Produces: `enum ImportOutcome { imported, importedWithoutLocation, failed }`; `class ImportResult { final String sourcePath; final ImportOutcome outcome; final String? reason; }`; `class OverlayRequest { final String sourcePath; final double latitude; final double longitude; final String address; final DateTime timestamp; final bool hasLocation; }`; `class CompositeRequest { final String sourcePath; final Uint8List cardBytes; final double latitude; final double longitude; final double altitude; final DateTime takenAt; }`; `class ImportService` whose constructor takes injected callbacks `renderOverlay`, `geocode`, `composite`, `persist`, `saveToGallery`, and which exposes `Future<List<ImportResult>> importAll(List<String> paths)`.

Injection is what makes the pipeline testable without a device.

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:gps_camera/services/exif_service.dart';
import 'package:gps_camera/services/import_service.dart';

Future<File> _write(Directory dir, String name, {bool withGps = true}) async {
  final image = img.Image(width: 32, height: 32);
  if (withGps) {
    writeGeoExif(image,
        latitude: 17.4,
        longitude: 78.4,
        altitude: 0,
        takenAt: DateTime(2026, 8, 18));
  }
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(img.encodeJpg(image));
  return f;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('import'));
  tearDown(() => dir.delete(recursive: true));

  ImportService build({List<String> failRenderFor = const []}) => ImportService(
        renderOverlay: (req) async {
          if (failRenderFor.contains(req.sourcePath)) {
            throw Exception('tiles did not load');
          }
          return Uint8List.fromList([1, 2, 3]);
        },
        geocode: (lat, lng) async => 'Somewhere',
        composite: (req) async => '${req.sourcePath}.out.jpg',
        persist: (photo) async {},
        saveToGallery: (path) async => true,
      );

  test('a photo with GPS is imported', () async {
    final file = await _write(dir, 'a.jpg');
    final results = await build().importAll([file.path]);

    expect(results.single.outcome, ImportOutcome.imported);
  });

  test('a photo without GPS still produces an image, flagged', () async {
    final file = await _write(dir, 'b.jpg', withGps: false);
    final results = await build().importAll([file.path]);

    expect(results.single.outcome, ImportOutcome.importedWithoutLocation);
    expect(results.single.reason, 'Location not available');
  });

  test('one failure does not abort the batch', () async {
    final good = await _write(dir, 'good.jpg');
    final bad = await _write(dir, 'bad.jpg');

    final results =
        await build(failRenderFor: [bad.path]).importAll([good.path, bad.path]);

    expect(results, hasLength(2));
    expect(results.firstWhere((r) => r.sourcePath == good.path).outcome,
        ImportOutcome.imported);
    expect(results.firstWhere((r) => r.sourcePath == bad.path).outcome,
        ImportOutcome.failed);
  });

  test('results map one-to-one onto inputs, in order', () async {
    final a = await _write(dir, 'a.jpg');
    final b = await _write(dir, 'b.jpg', withGps: false);

    final results = await build().importAll([a.path, b.path]);

    expect(results.map((r) => r.sourcePath), [a.path, b.path]);
  });

  test('a missing file fails rather than throwing', () async {
    final results = await build().importAll(['${dir.path}/nope.jpg']);

    expect(results.single.outcome, ImportOutcome.failed);
    expect(results.single.reason, isNotNull);
  });

  test('a no-location photo is never geocoded', () async {
    var geocodeCalls = 0;
    final file = await _write(dir, 'c.jpg', withGps: false);

    final service = ImportService(
      renderOverlay: (req) async => Uint8List.fromList([1]),
      geocode: (lat, lng) async {
        geocodeCalls++;
        return 'Somewhere';
      },
      composite: (req) async => 'out.jpg',
      persist: (photo) async {},
      saveToGallery: (path) async => true,
    );
    await service.importAll([file.path]);

    expect(geocodeCalls, 0,
        reason: 'there are no coordinates to reverse-geocode');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/services/import_service_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Implement**

`importAll` processes paths **sequentially** — concurrent rendering would contend over the single offscreen boundary — and returns one `ImportResult` per input, in input order.

Per photo, inside its own try/catch:
1. read the file's bytes; a missing or unreadable file becomes `failed` with the reason
2. `readGeoExif`
3. when null: `hasLocation: false`, address `Location not available`, do NOT geocode, and the outcome is `importedWithoutLocation` with reason `Location not available`
4. otherwise geocode via the injected callback
5. `renderOverlay`, then `composite`
6. build the `GeoPhoto` using the EXIF timestamp, falling back to the file's `lastModified()`
7. `persist`, then `saveToGallery`

A throw anywhere becomes `ImportOutcome.failed` carrying the message, and the loop continues to the next photo.

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/services/import_service_test.dart && flutter analyze lib/services/import_service.dart`
Expected: PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/services/import_service.dart test/services/import_service_test.dart
git commit -m "Add import pipeline with per-photo isolation"
```

---

### Task 6: Re-save to gallery, with duplicate detection

**Files:**
- Modify: `android/app/src/main/kotlin/com/antigravity/gpscamera/gps_camera/MediaStoreSaver.kt`
- Modify: `lib/services/gallery_service.dart`
- Modify: `lib/screens/photo_detail_screen.dart`
- Modify: `test/services/gallery_service_test.dart`

**Interfaces:**
- Consumes: existing `GalleryService.saveImage(String path)`.
- Produces: `GalleryService.isInGallery(String fileName)` returning `Future<bool>`.

The app's private copy and the `DCIM` copy are independent, so a photo deleted from the camera roll can be restored from the app.

- [ ] **Step 1: Write the failing test**

Add to the existing mocked-channel test file, reusing its channel-mocking helper:

```dart
  test('isInGallery invokes the native check with name and album', () async {
    late MethodCall captured;
    mockHandler((call) async {
      captured = call;
      return true;
    });

    final result = await GalleryService.isInGallery('geophoto_1.jpg');

    expect(captured.method, 'isInGallery');
    expect(captured.arguments['name'], 'geophoto_1.jpg');
    expect(captured.arguments['album'], 'GPS Camera');
    expect(result, isTrue);
  });

  test('isInGallery returns false when the entry is absent', () async {
    mockHandler((call) async => false);

    expect(await GalleryService.isInGallery('geophoto_1.jpg'), isFalse);
  });

  test('isInGallery returns false rather than throwing on PlatformException',
      () async {
    mockHandler((call) async => throw PlatformException(code: 'ERR'));

    expect(await GalleryService.isInGallery('geophoto_1.jpg'), isFalse);
  });

  test('isInGallery returns false on an unexpected return type', () async {
    mockHandler((call) async => 'not a bool');

    expect(await GalleryService.isInGallery('geophoto_1.jpg'), isFalse);
  });
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/services/gallery_service_test.dart`
Expected: FAIL — `isInGallery` is not defined.

- [ ] **Step 3: Implement**

Native: add an `isInGallery` method to the existing `MethodChannel` handler. Query `MediaStore.Images.Media` for a row whose `DISPLAY_NAME` equals the given name and whose `RELATIVE_PATH` is `DCIM/<album>/`, returning whether the cursor has any row. Close the cursor. Run it on the same background executor already used for saving, and post the result back on the main thread before calling `result.success(...)` — `MethodChannel.Result` must only be touched from the main thread.

Dart: `GalleryService.isInGallery(String fileName)` invoking that method, returning `false` on any `PlatformException` or unexpected type, logging the reason. It must never throw.

UI: add a **Save to gallery** action to `PhotoDetailScreen`'s app bar. On tap, in this order:
- if the app's private file (`photo.imagePath`) does not exist, report that the photo can no longer be restored and stop — offering a button that cannot work is worse than none
- else if `isInGallery(basename)` is true, report that it is already in the gallery and stop, so pressing it repeatedly cannot create `geophoto_1 (1).jpg` duplicates
- else call `saveImage` and report success or failure explicitly

Every branch must produce visible feedback. This action exists precisely because a previous save failed or was undone, so a silent no-op is the one unacceptable outcome.

- [ ] **Step 4: Run tests, analyzer and build**

Run: `flutter test && flutter analyze && flutter build apk --release`
Expected: full suite passes, analyzer zero issues project-wide, APK builds. The build is what compiles the Kotlin — a Kotlin error surfaces here and nowhere else.

- [ ] **Step 5: Commit**

```bash
git add android/ lib/services/gallery_service.dart lib/screens/photo_detail_screen.dart test/services/gallery_service_test.dart
git commit -m "Add re-save to gallery with duplicate detection"
```

---

### Task 7: Import screen

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/screens/import_screen.dart`
- Modify: `lib/screens/gallery_screen.dart`

**Interfaces:**
- Consumes: `ImportService` (Task 5), `OverlayRenderHost` (Task 4), `OverlaySettings`, `LocationService.getAddressFromCoordinates`, `WatermarkService.applyWatermark` (Task 2), `StorageService.savePhoto`, `GalleryService.saveImage`.
- Produces: `ImportScreen({required OverlaySettings settings})`.

- [ ] **Step 1: Add the dependency**

```bash
flutter pub add image_picker
```

- [ ] **Step 2: Implement**

`ImportScreen` is a `StatefulWidget` whose body is wrapped in an `OverlayRenderHost`, giving the renderer somewhere to paint. It constructs the `ImportService` with the real implementations wired to the injected callback slots:

- `renderOverlay` → the host state's `render(...)`
- `geocode` → `LocationService.getAddressFromCoordinates`
- `composite` → `WatermarkService.applyWatermark`, returning `watermarkedPath`
- `persist` → `StorageService.savePhoto`
- `saveToGallery` → `GalleryService.saveImage`

On open it calls `ImagePicker().pickMultiImage()`. If the user cancels (an empty list), pop straight back rather than showing an empty summary.

While the batch runs, show progress as "n of N". On completion show a summary: the number imported, and for anything not cleanly imported, the file name with its reason — so `Location not available` is visibly distinct from a genuine failure.

Add an **Import from gallery** action to `GalleryScreen`'s app bar that pushes `ImportScreen`, and reload the gallery list when it returns so newly imported photos appear.

- [ ] **Step 3: Verify**

Run: `flutter analyze && flutter test`
Expected: analyzer zero issues project-wide, full suite passes.

- [ ] **Step 4: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/screens/import_screen.dart lib/screens/gallery_screen.dart
git commit -m "Add gallery import screen with batch progress and summary"
```

---

### Task 8: Wire capture through the new EXIF signature, and verify on device

**Files:**
- Modify: `lib/screens/camera_screen.dart`

**Interfaces:**
- Consumes: `applyWatermark`'s extended signature (Task 2).
- Produces: the running app.

- [ ] **Step 1: Implement**

`applyWatermark` now requires `latitude`, `longitude`, `altitude` and `takenAt`. Pass the values already used for the overlay and the `GeoPhoto` record — `_latitude`, `_longitude`, `_altitude`, and the single `capturedAt` — so the burned-in overlay, the stored record, and the EXIF cannot disagree.

Do NOT change the Phase A / Phase B split, the `endOfFrame` ordering before the snapshot, the in-flight counter, or the `mounted` guards. All were reviewed and are correct.

- [ ] **Step 2: Verify**

Run: `flutter analyze && flutter test && flutter build apk --release`
Expected: analyzer zero issues project-wide, full suite passes, APK builds.

- [ ] **Step 3: On-device verification**

These cannot be checked by tests. Report each honestly as verified or not — do not claim any from code inspection.

1. **Shoot a PORTRAIT photo and view it in the device gallery.** It must appear upright. If it is sideways, the orientation tag and the pixel buffer disagree — see the spec's orientation risk.
2. **GPS interoperability — already verified, do NOT re-verify via MediaStore.**

This was settled during Task 1 and needs no repeat device check. For the record:

- GPS is now written as EXIF `RATIONAL` count 3 for tags `0x0002`/`0x0004`, confirmed by
  parsing the raw APP1/TIFF bytes with an independent parser, and matching the encoding
  used by a third-party GPS camera app on the same device.
- **The MediaStore `latitude`/`longitude` columns cannot be used to verify this.** On
  Android 16 they are redacted: a control query showed NO image on the device has a
  non-null latitude, including photos from a shipping GPS camera app whose EXIF was
  confirmed valid by byte-level parsing. A NULL there proves nothing.
- If you want a device-level confirmation anyway, open the photo's details in the
  device gallery and look for a location, or parse the pulled file's bytes. Do not
  reintroduce the MediaStore column query — it produced a false negative once already.

3. Import several photos, including at least one with no location, and confirm the summary distinguishes "Location not available" from a genuine failure.
4. Confirm imported photos appear in `DCIM/GPS Camera/`.
5. Delete a photo from the device gallery, then use **Save to gallery** on its detail screen and confirm it is restored.
6. Press **Save to gallery** twice and confirm no duplicate is created.
7. Import a batch of five or more photos and confirm the UI stays responsive and progress advances.

- [ ] **Step 4: Commit**

```bash
git add lib/screens/camera_screen.dart
git commit -m "Pass capture location and time through to EXIF"
```

---

## Self-Review Notes

Spec coverage:

- A, EXIF on capture — Tasks 1, 2, 8
- B, gallery import — Tasks 1, 3, 4, 5, 7
- C, re-save to gallery — Task 6
- Orientation double-application risk — handled in Task 1 Step 3, asserted in Tasks 1 and 2, verified on device in Task 8 check 1
- Rational-vs-double interop risk — Task 8 check 2, with a stated remedy
- No-location overlay never showing 0,0 — Task 3
- Import always saving to DCIM — Task 5 and Task 7 wiring
- App delete not touching DCIM — unchanged by design; no task alters `deletePhoto`

Deliberate omissions per the spec: no EXIF beyond GPS, timestamp and preserved tags; no video import; no map-based location picker; no symmetric delete.
