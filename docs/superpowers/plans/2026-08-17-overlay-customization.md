# Overlay Customization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the GPS Camera watermark overlay fully user-configurable — basemap, content, style, formats — and save captured photos to the device gallery.

**Architecture:** A single `OverlaySettings` value object persists as JSON in `shared_preferences` and flows down from a `ValueNotifier` in `main.dart` to the camera screen, watermark card, and detail screen. Pure formatting and validation logic lives in `lib/utils/` and `lib/models/` so it is unit-testable without hardware. A shared `BasemapTileLayer` widget centralizes tile-source construction so the mini-map and detail map cannot drift apart.

**Tech Stack:** Flutter 3.44 / Dart 3.12, `flutter_map` 6.x, `shared_preferences` (already a dependency, currently unused), `intl` (already a dependency), `gal` 2.3.3 (new).

## Global Constraints

- Dart SDK `^3.12.0`; do not raise the floor.
- `flutter_lints` is active. Run `flutter analyze` before every commit; it must report zero issues.
- Do not add state-management packages (Provider/Riverpod/Bloc). Use `ValueNotifier` + `ValueListenableBuilder`.
- Colours persist as ARGB `int` (`Color.toARGB32()`), never as strings.
- Every settings field must have a default, and JSON decoding must fall back to that default for absent **or malformed** keys. A settings blob written by an older build must never crash a newer one.
- Custom tile URLs must contain `{x}`, `{y}`, and `{z}`. Reject others.
- UTM and MGRS coordinate formats are out of scope (see spec).
- Do not use `Color.value` (deprecated in current Flutter); use `toARGB32()`.
- Tests live under `test/` mirroring `lib/` structure.

---

### Task 1: Coordinate formatting utilities

**Files:**
- Create: `lib/utils/coordinate_formatter.dart`
- Test: `test/utils/coordinate_formatter_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `enum CoordinateFormat { decimal, degreesDecimalMinutes, degreesMinutesSeconds }` with `String get label`; `String formatCoordinates(double lat, double lng, CoordinateFormat format)`.

- [ ] **Step 1: Write the failing test**

Create `test/utils/coordinate_formatter_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/utils/coordinate_formatter.dart';

void main() {
  group('formatCoordinates - decimal', () {
    test('formats northern/eastern hemisphere to six places', () {
      expect(
        formatCoordinates(17.424791, 78.434297, CoordinateFormat.decimal),
        '17.424791, 78.434297',
      );
    });

    test('preserves negative sign for southern/western hemisphere', () {
      expect(
        formatCoordinates(-33.865143, -151.209900, CoordinateFormat.decimal),
        '-33.865143, -151.209900',
      );
    });
  });

  group('formatCoordinates - degreesMinutesSeconds', () {
    test('formats northern/eastern hemisphere with N/E suffixes', () {
      expect(
        formatCoordinates(
            17.424791, 78.434297, CoordinateFormat.degreesMinutesSeconds),
        '17°25\'29.2"N, 78°26\'03.5"E',
      );
    });

    test('uses S/W suffixes and drops the negative sign', () {
      expect(
        formatCoordinates(
            -33.865143, -151.209900, CoordinateFormat.degreesMinutesSeconds),
        '33°51\'54.5"S, 151°12\'35.6"W',
      );
    });

    test('handles the equator and prime meridian as N/E', () {
      expect(
        formatCoordinates(0, 0, CoordinateFormat.degreesMinutesSeconds),
        '0°00\'00.0"N, 0°00\'00.0"E',
      );
    });
  });

  group('formatCoordinates - degreesDecimalMinutes', () {
    test('formats with three decimal places of minutes', () {
      expect(
        formatCoordinates(
            17.424791, 78.434297, CoordinateFormat.degreesDecimalMinutes),
        '17°25.487\'N, 78°26.058\'E',
      );
    });

    test('uses S/W suffixes for negative values', () {
      expect(
        formatCoordinates(
            -33.865143, -151.209900, CoordinateFormat.degreesDecimalMinutes),
        '33°51.909\'S, 151°12.594\'W',
      );
    });
  });

  group('rounding carry', () {
    test('does not emit 60 seconds when rounding carries', () {
      // 1.9999999 deg -> 59'59.99964" which rounds to 60.0 naively.
      final result =
          formatCoordinates(1.9999999, 0, CoordinateFormat.degreesMinutesSeconds);
      expect(result, isNot(contains('60.0"')));
      expect(result, startsWith('2°00\'00.0"N'));
    });
  });

  test('every format has a non-empty label', () {
    for (final format in CoordinateFormat.values) {
      expect(format.label, isNotEmpty);
    }
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/utils/coordinate_formatter_test.dart`
Expected: FAIL — `Target of URI doesn't exist: 'package:gps_camera/utils/coordinate_formatter.dart'`

- [ ] **Step 3: Write the implementation**

Create `lib/utils/coordinate_formatter.dart`:

```dart
/// How latitude/longitude pairs are rendered on the watermark overlay.
enum CoordinateFormat {
  decimal,
  degreesDecimalMinutes,
  degreesMinutesSeconds;

  String get label => switch (this) {
        CoordinateFormat.decimal => 'Decimal degrees',
        CoordinateFormat.degreesDecimalMinutes => 'Degrees decimal minutes',
        CoordinateFormat.degreesMinutesSeconds => 'Degrees minutes seconds',
      };

  String get example => switch (this) {
        CoordinateFormat.decimal => '17.424791, 78.434297',
        CoordinateFormat.degreesDecimalMinutes => "17°25.487'N, 78°26.058'E",
        CoordinateFormat.degreesMinutesSeconds => '17°25\'29.2"N, 78°26\'03.5"E',
      };
}

String formatCoordinates(double lat, double lng, CoordinateFormat format) {
  switch (format) {
    case CoordinateFormat.decimal:
      return '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}';
    case CoordinateFormat.degreesDecimalMinutes:
      return '${_ddm(lat, isLat: true)}, ${_ddm(lng, isLat: false)}';
    case CoordinateFormat.degreesMinutesSeconds:
      return '${_dms(lat, isLat: true)}, ${_dms(lng, isLat: false)}';
  }
}

String _hemisphere(double value, {required bool isLat}) {
  if (isLat) return value < 0 ? 'S' : 'N';
  return value < 0 ? 'W' : 'E';
}

/// Degrees decimal minutes, e.g. 17°25.487'N
String _ddm(double value, {required bool isLat}) {
  final suffix = _hemisphere(value, isLat: isLat);
  final absolute = value.abs();

  var degrees = absolute.floor();
  var minutes = (absolute - degrees) * 60;

  // Guard the rounding carry: 59.9996' would render as 60.000'.
  if (double.parse(minutes.toStringAsFixed(3)) >= 60) {
    minutes = 0;
    degrees += 1;
  }

  final paddedMinutes = minutes.toStringAsFixed(3).padLeft(6, '0');
  return "$degrees°$paddedMinutes'$suffix";
}

/// Degrees minutes seconds, e.g. 17°25'29.2"N
String _dms(double value, {required bool isLat}) {
  final suffix = _hemisphere(value, isLat: isLat);
  final absolute = value.abs();

  var degrees = absolute.floor();
  var minutes = ((absolute - degrees) * 60).floor();
  var seconds = (absolute - degrees - minutes / 60) * 3600;

  // Rounding can carry seconds to 60 and minutes to 60; normalise upward.
  if (double.parse(seconds.toStringAsFixed(1)) >= 60) {
    seconds = 0;
    minutes += 1;
  }
  if (minutes >= 60) {
    minutes = 0;
    degrees += 1;
  }

  final paddedMinutes = minutes.toString().padLeft(2, '0');
  final paddedSeconds = seconds.toStringAsFixed(1).padLeft(4, '0');
  return '$degrees°$paddedMinutes\'$paddedSeconds"$suffix';
}
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/utils/coordinate_formatter_test.dart && flutter analyze`
Expected: all tests PASS, analyzer reports "No issues found!"

- [ ] **Step 5: Commit**

```bash
git add lib/utils/coordinate_formatter.dart test/utils/coordinate_formatter_test.dart
git commit -m "Add coordinate formatting in decimal, DDM, and DMS"
```

---

### Task 2: Basemap model and built-in sources

**Files:**
- Create: `lib/models/basemap.dart`
- Test: `test/models/basemap_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `class Basemap` with fields `id`, `name`, `category`, `urlTemplate`, `subdomains` (`List<String>`), `attribution`, `isCustom`; `Map<String, dynamic> toMap()`; `factory Basemap.fromMap(Map<String, dynamic>)`; `const List<Basemap> kBuiltInBasemaps`; `bool isValidTileUrl(String)`; `Basemap? basemapById(String id, List<Basemap> customs)`.

- [ ] **Step 1: Write the failing test**

Create `test/models/basemap_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/basemap.dart';

void main() {
  group('isValidTileUrl', () {
    test('accepts a template containing x, y and z placeholders', () {
      expect(isValidTileUrl('https://e.com/{z}/{x}/{y}.png'), isTrue);
    });

    test('accepts placeholders in any order', () {
      expect(isValidTileUrl('https://e.com/vt?x={x}&y={y}&z={z}'), isTrue);
    });

    test('rejects a template missing the z placeholder', () {
      expect(isValidTileUrl('https://e.com/{x}/{y}.png'), isFalse);
    });

    test('rejects a template missing the y placeholder', () {
      expect(isValidTileUrl('https://e.com/{z}/{x}.png'), isFalse);
    });

    test('rejects an empty string', () {
      expect(isValidTileUrl(''), isFalse);
    });

    test('rejects a non-http scheme', () {
      expect(isValidTileUrl('ftp://e.com/{z}/{x}/{y}.png'), isFalse);
    });
  });

  group('kBuiltInBasemaps', () {
    test('every built-in has a unique id', () {
      final ids = kBuiltInBasemaps.map((b) => b.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('every built-in has a valid tile url and attribution', () {
      for (final basemap in kBuiltInBasemaps) {
        expect(isValidTileUrl(basemap.urlTemplate), isTrue,
            reason: '${basemap.id} has an invalid url');
        expect(basemap.attribution, isNotEmpty,
            reason: '${basemap.id} is missing attribution');
      }
    });

    test('any template using {s} also declares subdomains', () {
      for (final basemap in kBuiltInBasemaps) {
        if (basemap.urlTemplate.contains('{s}')) {
          expect(basemap.subdomains, isNotEmpty,
              reason: '${basemap.id} uses {s} but declares no subdomains');
        }
      }
    });

    test('includes openstreetmap as a stable default id', () {
      expect(kBuiltInBasemaps.map((b) => b.id), contains('openstreetmap'));
    });
  });

  group('serialization', () {
    test('round-trips through toMap/fromMap', () {
      const original = Basemap(
        id: 'custom-1',
        name: 'My Tiles',
        category: 'Custom',
        urlTemplate: 'https://e.com/{z}/{x}/{y}.png',
        subdomains: ['a', 'b'],
        attribution: 'Me',
        isCustom: true,
      );

      final restored = Basemap.fromMap(original.toMap());

      expect(restored.id, original.id);
      expect(restored.name, original.name);
      expect(restored.urlTemplate, original.urlTemplate);
      expect(restored.subdomains, original.subdomains);
      expect(restored.isCustom, isTrue);
    });

    test('fromMap tolerates missing optional keys', () {
      final restored = Basemap.fromMap({
        'id': 'x',
        'name': 'X',
        'urlTemplate': 'https://e.com/{z}/{x}/{y}.png',
      });

      expect(restored.subdomains, isEmpty);
      expect(restored.category, isNotEmpty);
      expect(restored.isCustom, isFalse);
    });
  });

  group('basemapById', () {
    test('finds a built-in basemap', () {
      expect(basemapById('openstreetmap', const [])?.name, isNotNull);
    });

    test('finds a custom basemap', () {
      const custom = Basemap(
        id: 'mine',
        name: 'Mine',
        category: 'Custom',
        urlTemplate: 'https://e.com/{z}/{x}/{y}.png',
        attribution: 'Me',
        isCustom: true,
      );
      expect(basemapById('mine', const [custom])?.name, 'Mine');
    });

    test('returns null for an unknown id', () {
      expect(basemapById('nope', const []), isNull);
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/models/basemap_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/models/basemap.dart`:

```dart
import 'package:flutter/foundation.dart';

/// A raster tile source usable by both the overlay mini-map and the detail map.
@immutable
class Basemap {
  final String id;
  final String name;
  final String category;
  final String urlTemplate;
  final List<String> subdomains;
  final String attribution;
  final bool isCustom;

  const Basemap({
    required this.id,
    required this.name,
    required this.category,
    required this.urlTemplate,
    required this.attribution,
    this.subdomains = const [],
    this.isCustom = false,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'category': category,
        'urlTemplate': urlTemplate,
        'subdomains': subdomains,
        'attribution': attribution,
        'isCustom': isCustom,
      };

  factory Basemap.fromMap(Map<String, dynamic> map) => Basemap(
        id: map['id'] as String? ?? '',
        name: map['name'] as String? ?? 'Unnamed',
        category: map['category'] as String? ?? 'Custom',
        urlTemplate: map['urlTemplate'] as String? ?? '',
        subdomains:
            (map['subdomains'] as List?)?.map((e) => e.toString()).toList() ??
                const [],
        attribution: map['attribution'] as String? ?? '',
        isCustom: map['isCustom'] as bool? ?? false,
      );
}

/// A tile template is usable only if it addresses a tile by column, row and
/// zoom. Anything else would silently render an empty map.
bool isValidTileUrl(String url) {
  if (!url.startsWith('http://') && !url.startsWith('https://')) return false;
  return url.contains('{x}') && url.contains('{y}') && url.contains('{z}');
}

const String kDefaultBasemapId = 'openstreetmap';

/// NOTE: the Google entries use undocumented endpoints. Using them outside
/// Google's official Maps SDK violates Google's Terms of Service and they may
/// be rate-limited or withdrawn without notice. They are present at the
/// project owner's explicit request for a personal, non-distributed app and
/// must be removed before any public release. See the design spec.
const List<Basemap> kBuiltInBasemaps = [
  Basemap(
    id: kDefaultBasemapId,
    name: 'OpenStreetMap',
    category: 'Street',
    urlTemplate: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
    subdomains: ['a', 'b', 'c'],
    attribution: '© OpenStreetMap contributors',
  ),
  Basemap(
    id: 'carto-voyager',
    name: 'Carto Voyager',
    category: 'Street',
    urlTemplate:
        'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
    subdomains: ['a', 'b', 'c'],
    attribution: '© OpenStreetMap contributors, © CARTO',
  ),
  Basemap(
    id: 'carto-light',
    name: 'Carto Light',
    category: 'Street',
    urlTemplate: 'https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}.png',
    subdomains: ['a', 'b', 'c'],
    attribution: '© OpenStreetMap contributors, © CARTO',
  ),
  Basemap(
    id: 'carto-dark',
    name: 'Carto Dark',
    category: 'Street',
    urlTemplate: 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png',
    subdomains: ['a', 'b', 'c'],
    attribution: '© OpenStreetMap contributors, © CARTO',
  ),
  Basemap(
    id: 'google-roadmap',
    name: 'Google Roadmap',
    category: 'Street',
    urlTemplate: 'https://{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
    subdomains: ['mt0', 'mt1', 'mt2', 'mt3'],
    attribution: '© Google',
  ),
  Basemap(
    id: 'google-terrain',
    name: 'Google Terrain',
    category: 'Street',
    urlTemplate: 'https://{s}.google.com/vt/lyrs=p&x={x}&y={y}&z={z}',
    subdomains: ['mt0', 'mt1', 'mt2', 'mt3'],
    attribution: '© Google',
  ),
  Basemap(
    id: 'google-satellite',
    name: 'Google Satellite',
    category: 'Imagery',
    urlTemplate: 'https://{s}.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
    subdomains: ['mt0', 'mt1', 'mt2', 'mt3'],
    attribution: '© Google',
  ),
  Basemap(
    id: 'google-hybrid',
    name: 'Google Hybrid',
    category: 'Imagery',
    urlTemplate: 'https://{s}.google.com/vt/lyrs=y&x={x}&y={y}&z={z}',
    subdomains: ['mt0', 'mt1', 'mt2', 'mt3'],
    attribution: '© Google',
  ),
  Basemap(
    id: 'eox-s2cloudless-2025',
    name: 'EOX Sentinel-2 cloudless 2025',
    category: 'Imagery',
    urlTemplate:
        'https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2025_3857/default/GoogleMapsCompatible/{z}/{y}/{x}.jpg',
    attribution: 'Sentinel-2 cloudless © EOX IT Services GmbH',
  ),
];

/// Resolves an id against the built-ins first, then the user's custom sources.
Basemap? basemapById(String id, List<Basemap> customBasemaps) {
  for (final basemap in kBuiltInBasemaps) {
    if (basemap.id == id) return basemap;
  }
  for (final basemap in customBasemaps) {
    if (basemap.id == id) return basemap;
  }
  return null;
}
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/models/basemap_test.dart && flutter analyze`
Expected: all tests PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/models/basemap.dart test/models/basemap_test.dart
git commit -m "Add basemap model with built-in tile sources and URL validation"
```

---

### Task 3: OverlaySettings model

**Files:**
- Create: `lib/models/overlay_settings.dart`
- Test: `test/models/overlay_settings_test.dart`

**Interfaces:**
- Consumes: `CoordinateFormat` (Task 1), `Basemap` / `kDefaultBasemapId` (Task 2).
- Produces: `class OverlaySettings` with a `const OverlaySettings()` default constructor, `copyWith(...)`, `Map<String, dynamic> toMap()`, `factory OverlaySettings.fromMap(Map<String, dynamic>)`, `String toJson()`, `factory OverlaySettings.fromJson(String)`. Fields listed in Step 3.

- [ ] **Step 1: Write the failing test**

Create `test/models/overlay_settings_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/basemap.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/utils/coordinate_formatter.dart';

void main() {
  group('defaults', () {
    test('uses openstreetmap and shows every field', () {
      const settings = OverlaySettings();

      expect(settings.basemapId, kDefaultBasemapId);
      expect(settings.showMiniMap, isTrue);
      expect(settings.showAddress, isTrue);
      expect(settings.showCoordinates, isTrue);
      expect(settings.showDateTime, isTrue);
      expect(settings.customBasemaps, isEmpty);
    });

    test('defaults to a fully opaque card at normal scale', () {
      const settings = OverlaySettings();

      expect(settings.backgroundOpacity, 1.0);
      expect(settings.fontScale, 1.0);
    });

    test('defaults to saving the watermarked photo but not the original', () {
      const settings = OverlaySettings();

      expect(settings.saveToGallery, isTrue);
      expect(settings.saveOriginalToGallery, isFalse);
    });
  });

  group('copyWith', () {
    test('replaces only the named field', () {
      const settings = OverlaySettings();
      final updated = settings.copyWith(showAddress: false, fontScale: 1.5);

      expect(updated.showAddress, isFalse);
      expect(updated.fontScale, 1.5);
      expect(updated.showCoordinates, settings.showCoordinates);
      expect(updated.basemapId, settings.basemapId);
    });
  });

  group('serialization', () {
    test('round-trips every field through JSON', () {
      const custom = Basemap(
        id: 'mine',
        name: 'Mine',
        category: 'Custom',
        urlTemplate: 'https://e.com/{z}/{x}/{y}.png',
        attribution: 'Me',
        isCustom: true,
      );

      const original = OverlaySettings(
        basemapId: 'carto-dark',
        customBasemaps: [custom],
        showMiniMap: false,
        showAddress: false,
        showCoordinates: true,
        showDateTime: true,
        coordinateFormat: CoordinateFormat.degreesMinutesSeconds,
        dateTimePattern: 'yyyy-MM-dd',
        backgroundColor: 0xFF112233,
        backgroundOpacity: 0.5,
        textColor: 0xFFAABBCC,
        borderColor: 0xFF000011,
        borderWidth: 4.5,
        fontScale: 1.25,
        saveToGallery: false,
        saveOriginalToGallery: true,
      );

      final restored = OverlaySettings.fromJson(original.toJson());

      expect(restored.basemapId, 'carto-dark');
      expect(restored.customBasemaps.single.id, 'mine');
      expect(restored.showMiniMap, isFalse);
      expect(restored.coordinateFormat,
          CoordinateFormat.degreesMinutesSeconds);
      expect(restored.dateTimePattern, 'yyyy-MM-dd');
      expect(restored.backgroundColor, 0xFF112233);
      expect(restored.backgroundOpacity, 0.5);
      expect(restored.textColor, 0xFFAABBCC);
      expect(restored.borderColor, 0xFF000011);
      expect(restored.borderWidth, 4.5);
      expect(restored.fontScale, 1.25);
      expect(restored.saveToGallery, isFalse);
      expect(restored.saveOriginalToGallery, isTrue);
    });
  });

  group('tolerating bad stored data', () {
    test('falls back to defaults for an empty map', () {
      final settings = OverlaySettings.fromMap(const {});
      expect(settings.basemapId, kDefaultBasemapId);
      expect(settings.fontScale, 1.0);
    });

    test('falls back to defaults when values have the wrong type', () {
      final settings = OverlaySettings.fromMap(const {
        'showAddress': 'not a bool',
        'fontScale': 'not a number',
        'backgroundColor': 'not an int',
        'customBasemaps': 'not a list',
      });

      expect(settings.showAddress, isTrue);
      expect(settings.fontScale, 1.0);
      expect(settings.backgroundColor, const OverlaySettings().backgroundColor);
      expect(settings.customBasemaps, isEmpty);
    });

    test('falls back to the default format for an unknown format name', () {
      final settings =
          OverlaySettings.fromMap(const {'coordinateFormat': 'klingon'});
      expect(settings.coordinateFormat, CoordinateFormat.decimal);
    });

    test('falls back to defaults for malformed JSON rather than throwing', () {
      final settings = OverlaySettings.fromJson('{not json');
      expect(settings.basemapId, kDefaultBasemapId);
    });

    test('clamps opacity and font scale into their valid ranges', () {
      final tooBig =
          OverlaySettings.fromMap(const {'backgroundOpacity': 5.0, 'fontScale': 99.0});
      final tooSmall =
          OverlaySettings.fromMap(const {'backgroundOpacity': -3.0, 'fontScale': 0.0});

      expect(tooBig.backgroundOpacity, 1.0);
      expect(tooSmall.backgroundOpacity, 0.0);
      expect(tooBig.fontScale, lessThanOrEqualTo(3.0));
      expect(tooSmall.fontScale, greaterThanOrEqualTo(0.5));
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/models/overlay_settings_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/models/overlay_settings.dart`:

```dart
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../utils/coordinate_formatter.dart';
import 'basemap.dart';

const String kDefaultDateTimePattern = 'dd/MM/yyyy HH:mm';

/// Every user-configurable aspect of the watermark overlay and photo storage.
///
/// Decoding is deliberately total: any absent or malformed key falls back to
/// its default so a settings blob written by an older build can never crash a
/// newer one.
@immutable
class OverlaySettings {
  final String basemapId;
  final List<Basemap> customBasemaps;

  // Content toggles
  final bool showMiniMap;
  final bool showAddress;
  final bool showCoordinates;
  final bool showDateTime;

  // Formats
  final CoordinateFormat coordinateFormat;
  final String dateTimePattern;

  // Style (colours stored as ARGB ints)
  final int backgroundColor;
  final double backgroundOpacity;
  final int textColor;
  final int borderColor;
  final double borderWidth;
  final double fontScale;

  // Storage
  final bool saveToGallery;
  final bool saveOriginalToGallery;

  const OverlaySettings({
    this.basemapId = kDefaultBasemapId,
    this.customBasemaps = const [],
    this.showMiniMap = true,
    this.showAddress = true,
    this.showCoordinates = true,
    this.showDateTime = true,
    this.coordinateFormat = CoordinateFormat.decimal,
    this.dateTimePattern = kDefaultDateTimePattern,
    this.backgroundColor = 0xFFFFFFFF,
    this.backgroundOpacity = 1.0,
    this.textColor = 0xFF000000,
    this.borderColor = 0xFF000000,
    this.borderWidth = 3.0,
    this.fontScale = 1.0,
    this.saveToGallery = true,
    this.saveOriginalToGallery = false,
  });

  OverlaySettings copyWith({
    String? basemapId,
    List<Basemap>? customBasemaps,
    bool? showMiniMap,
    bool? showAddress,
    bool? showCoordinates,
    bool? showDateTime,
    CoordinateFormat? coordinateFormat,
    String? dateTimePattern,
    int? backgroundColor,
    double? backgroundOpacity,
    int? textColor,
    int? borderColor,
    double? borderWidth,
    double? fontScale,
    bool? saveToGallery,
    bool? saveOriginalToGallery,
  }) {
    return OverlaySettings(
      basemapId: basemapId ?? this.basemapId,
      customBasemaps: customBasemaps ?? this.customBasemaps,
      showMiniMap: showMiniMap ?? this.showMiniMap,
      showAddress: showAddress ?? this.showAddress,
      showCoordinates: showCoordinates ?? this.showCoordinates,
      showDateTime: showDateTime ?? this.showDateTime,
      coordinateFormat: coordinateFormat ?? this.coordinateFormat,
      dateTimePattern: dateTimePattern ?? this.dateTimePattern,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
      textColor: textColor ?? this.textColor,
      borderColor: borderColor ?? this.borderColor,
      borderWidth: borderWidth ?? this.borderWidth,
      fontScale: fontScale ?? this.fontScale,
      saveToGallery: saveToGallery ?? this.saveToGallery,
      saveOriginalToGallery:
          saveOriginalToGallery ?? this.saveOriginalToGallery,
    );
  }

  Map<String, dynamic> toMap() => {
        'basemapId': basemapId,
        'customBasemaps': customBasemaps.map((b) => b.toMap()).toList(),
        'showMiniMap': showMiniMap,
        'showAddress': showAddress,
        'showCoordinates': showCoordinates,
        'showDateTime': showDateTime,
        'coordinateFormat': coordinateFormat.name,
        'dateTimePattern': dateTimePattern,
        'backgroundColor': backgroundColor,
        'backgroundOpacity': backgroundOpacity,
        'textColor': textColor,
        'borderColor': borderColor,
        'borderWidth': borderWidth,
        'fontScale': fontScale,
        'saveToGallery': saveToGallery,
        'saveOriginalToGallery': saveOriginalToGallery,
      };

  factory OverlaySettings.fromMap(Map<String, dynamic> map) {
    const defaults = OverlaySettings();

    bool boolOr(String key, bool fallback) {
      final value = map[key];
      return value is bool ? value : fallback;
    }

    int intOr(String key, int fallback) {
      final value = map[key];
      return value is int ? value : fallback;
    }

    double doubleOr(String key, double fallback,
        {required double min, required double max}) {
      final value = map[key];
      if (value is! num) return fallback;
      return value.toDouble().clamp(min, max);
    }

    List<Basemap> customBasemaps() {
      final value = map['customBasemaps'];
      if (value is! List) return const [];
      return value
          .whereType<Map>()
          .map((e) => Basemap.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    }

    CoordinateFormat coordinateFormat() {
      final value = map['coordinateFormat'];
      if (value is! String) return defaults.coordinateFormat;
      for (final format in CoordinateFormat.values) {
        if (format.name == value) return format;
      }
      return defaults.coordinateFormat;
    }

    final pattern = map['dateTimePattern'];

    return OverlaySettings(
      basemapId: map['basemapId'] is String
          ? map['basemapId'] as String
          : defaults.basemapId,
      customBasemaps: customBasemaps(),
      showMiniMap: boolOr('showMiniMap', defaults.showMiniMap),
      showAddress: boolOr('showAddress', defaults.showAddress),
      showCoordinates: boolOr('showCoordinates', defaults.showCoordinates),
      showDateTime: boolOr('showDateTime', defaults.showDateTime),
      coordinateFormat: coordinateFormat(),
      dateTimePattern: pattern is String && pattern.isNotEmpty
          ? pattern
          : defaults.dateTimePattern,
      backgroundColor: intOr('backgroundColor', defaults.backgroundColor),
      backgroundOpacity: doubleOr(
          'backgroundOpacity', defaults.backgroundOpacity,
          min: 0.0, max: 1.0),
      textColor: intOr('textColor', defaults.textColor),
      borderColor: intOr('borderColor', defaults.borderColor),
      borderWidth:
          doubleOr('borderWidth', defaults.borderWidth, min: 0.0, max: 12.0),
      fontScale:
          doubleOr('fontScale', defaults.fontScale, min: 0.5, max: 3.0),
      saveToGallery: boolOr('saveToGallery', defaults.saveToGallery),
      saveOriginalToGallery:
          boolOr('saveOriginalToGallery', defaults.saveOriginalToGallery),
    );
  }

  String toJson() => json.encode(toMap());

  /// Never throws: unparseable input yields defaults.
  factory OverlaySettings.fromJson(String source) {
    try {
      final decoded = json.decode(source);
      if (decoded is! Map) return const OverlaySettings();
      return OverlaySettings.fromMap(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const OverlaySettings();
    }
  }
}
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/models/overlay_settings_test.dart && flutter analyze`
Expected: all tests PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/models/overlay_settings.dart test/models/overlay_settings_test.dart
git commit -m "Add OverlaySettings model with total, defaulting deserialization"
```

---

### Task 4: Settings persistence service

**Files:**
- Create: `lib/services/settings_service.dart`
- Test: `test/services/settings_service_test.dart`

**Interfaces:**
- Consumes: `OverlaySettings` (Task 3).
- Produces: `class SettingsService` with `static Future<OverlaySettings> load()` and `static Future<void> save(OverlaySettings)`.

- [ ] **Step 1: Write the failing test**

`shared_preferences` ships an in-memory test backend via `setMockInitialValues`, so no device is needed.

Create `test/services/settings_service_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/basemap.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('load returns defaults when nothing has been saved', () async {
    final settings = await SettingsService.load();
    expect(settings.basemapId, kDefaultBasemapId);
  });

  test('save then load round-trips the settings', () async {
    const original = OverlaySettings(
      basemapId: 'carto-dark',
      showAddress: false,
      fontScale: 1.75,
    );

    await SettingsService.save(original);
    final restored = await SettingsService.load();

    expect(restored.basemapId, 'carto-dark');
    expect(restored.showAddress, isFalse);
    expect(restored.fontScale, 1.75);
  });

  test('load returns defaults when the stored value is corrupt', () async {
    SharedPreferences.setMockInitialValues({
      'overlay_settings': '{ this is not json',
    });

    final settings = await SettingsService.load();
    expect(settings.basemapId, kDefaultBasemapId);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/services/settings_service_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/services/settings_service.dart`:

```dart
import 'package:shared_preferences/shared_preferences.dart';

import '../models/overlay_settings.dart';

/// Persists [OverlaySettings] as a single JSON blob.
///
/// One key rather than one key per field, so adding a setting never needs a
/// migration: absent keys already fall back to their defaults.
class SettingsService {
  static const String _key = 'overlay_settings';

  static Future<OverlaySettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_key);
      if (stored == null || stored.isEmpty) return const OverlaySettings();
      return OverlaySettings.fromJson(stored);
    } catch (_) {
      return const OverlaySettings();
    }
  }

  static Future<void> save(OverlaySettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, settings.toJson());
  }
}
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/services/settings_service_test.dart && flutter analyze`
Expected: all tests PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/services/settings_service.dart test/services/settings_service_test.dart
git commit -m "Add settings persistence backed by shared_preferences"
```

---

### Task 5: Shared basemap tile layer widget

**Files:**
- Create: `lib/widgets/basemap_tile_layer.dart`
- Test: `test/widgets/basemap_tile_layer_test.dart`

**Interfaces:**
- Consumes: `Basemap`, `basemapById`, `kDefaultBasemapId` (Task 2).
- Produces: `TileLayer buildBasemapTileLayer(Basemap basemap)`; `Basemap resolveBasemap(String id, List<Basemap> customBasemaps)` which never returns null (falls back to the OSM default).

Centralizing this keeps the mini-map and the detail map from drifting apart, and is the single place that knows about `{s}` subdomain handling.

- [ ] **Step 1: Write the failing test**

Create `test/widgets/basemap_tile_layer_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/basemap.dart';
import 'package:gps_camera/widgets/basemap_tile_layer.dart';

void main() {
  group('resolveBasemap', () {
    test('resolves a known built-in id', () {
      expect(resolveBasemap('carto-dark', const []).id, 'carto-dark');
    });

    test('falls back to the default for an unknown id', () {
      expect(resolveBasemap('deleted-custom', const []).id, kDefaultBasemapId);
    });

    test('resolves a custom basemap by id', () {
      const custom = Basemap(
        id: 'mine',
        name: 'Mine',
        category: 'Custom',
        urlTemplate: 'https://e.com/{z}/{x}/{y}.png',
        attribution: 'Me',
        isCustom: true,
      );
      expect(resolveBasemap('mine', const [custom]).id, 'mine');
    });
  });

  group('buildBasemapTileLayer', () {
    test('passes through the url template', () {
      final basemap = kBuiltInBasemaps.firstWhere((b) => b.id == 'carto-dark');
      final layer = buildBasemapTileLayer(basemap);
      expect(layer.urlTemplate, basemap.urlTemplate);
    });

    test('supplies subdomains when the template uses {s}', () {
      final osm = kBuiltInBasemaps.firstWhere((b) => b.id == kDefaultBasemapId);
      final layer = buildBasemapTileLayer(osm);
      expect(layer.subdomains, ['a', 'b', 'c']);
    });

    test('supplies an empty subdomain list when the template does not', () {
      final eox = kBuiltInBasemaps
          .firstWhere((b) => b.id == 'eox-s2cloudless-2025');
      final layer = buildBasemapTileLayer(eox);
      expect(layer.subdomains, isEmpty);
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/widgets/basemap_tile_layer_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/widgets/basemap_tile_layer.dart`:

```dart
import 'package:flutter_map/flutter_map.dart';

import '../models/basemap.dart';

const String _userAgent = 'com.antigravity.gpscamera.gps_camera';

/// Resolves a stored basemap id to a usable source.
///
/// Total by design: a settings blob can reference a custom basemap the user
/// has since deleted, and a blank map is a worse outcome than a default one.
Basemap resolveBasemap(String id, List<Basemap> customBasemaps) {
  return basemapById(id, customBasemaps) ??
      kBuiltInBasemaps.firstWhere((b) => b.id == kDefaultBasemapId);
}

/// The single place that turns a [Basemap] into a flutter_map layer, so the
/// overlay mini-map and the detail map cannot diverge.
TileLayer buildBasemapTileLayer(Basemap basemap) {
  return TileLayer(
    urlTemplate: basemap.urlTemplate,
    subdomains: basemap.subdomains,
    userAgentPackageName: _userAgent,
  );
}
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/widgets/basemap_tile_layer_test.dart && flutter analyze`
Expected: all tests PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/basemap_tile_layer.dart test/widgets/basemap_tile_layer_test.dart
git commit -m "Add shared basemap tile layer construction"
```

---

### Task 6: Settings-driven watermark card with timestamp

**Files:**
- Modify: `lib/widgets/watermark_card.dart` (full rewrite)
- Test: `test/widgets/watermark_card_test.dart`

**Interfaces:**
- Consumes: `OverlaySettings` (Task 3), `formatCoordinates`/`CoordinateFormat` (Task 1), `resolveBasemap`/`buildBasemapTileLayer` (Task 5).
- Produces: `WatermarkCard({required double latitude, required double longitude, required String address, required DateTime timestamp, required OverlaySettings settings, double? width})`.

Note the signature change: `showMarker` is gone and `timestamp` and `settings` are now required. Task 8 updates the only caller.

- [ ] **Step 1: Write the failing test**

Create `test/widgets/watermark_card_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/utils/coordinate_formatter.dart';
import 'package:gps_camera/widgets/watermark_card.dart';

Widget _wrap(Widget child) =>
    MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  const address = '117, Banjara Hills, Hyderabad';
  final timestamp = DateTime(2026, 8, 17, 14, 17);

  testWidgets('shows address, coordinates and timestamp by default',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(showMiniMap: false),
      width: 340,
    )));

    expect(find.text(address), findsOneWidget);
    expect(find.text('17.424791, 78.434297'), findsOneWidget);
    expect(find.text('17/08/2026 14:17'), findsOneWidget);
  });

  testWidgets('hides the address when the toggle is off', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(showMiniMap: false, showAddress: false),
      width: 340,
    )));

    expect(find.text(address), findsNothing);
    expect(find.text('17.424791, 78.434297'), findsOneWidget);
  });

  testWidgets('hides the timestamp when the toggle is off', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(showMiniMap: false, showDateTime: false),
      width: 340,
    )));

    expect(find.text('17/08/2026 14:17'), findsNothing);
  });

  testWidgets('honours the selected coordinate format', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        coordinateFormat: CoordinateFormat.degreesMinutesSeconds,
      ),
      width: 340,
    )));

    expect(find.text('17°25\'29.2"N, 78°26\'03.5"E'), findsOneWidget);
  });

  testWidgets('honours a custom date pattern', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        dateTimePattern: 'yyyy-MM-dd',
      ),
      width: 340,
    )));

    expect(find.text('2026-08-17'), findsOneWidget);
  });

  testWidgets('falls back to the default pattern when the pattern is invalid',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        dateTimePattern: 'qqqq####invalid',
      ),
      width: 340,
    )));

    // Must render something rather than throwing.
    expect(find.byType(WatermarkCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders without error when every element is hidden',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        showAddress: false,
        showCoordinates: false,
        showDateTime: false,
      ),
      width: 340,
    )));

    expect(tester.takeException(), isNull);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/widgets/watermark_card_test.dart`
Expected: FAIL — `WatermarkCard` does not accept `timestamp`/`settings`.

- [ ] **Step 3: Rewrite the widget**

Replace the contents of `lib/widgets/watermark_card.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

import '../models/overlay_settings.dart';
import '../utils/coordinate_formatter.dart';
import 'basemap_tile_layer.dart';

/// The geotag card drawn over the viewfinder and burned into the photo.
///
/// Every element is driven by [settings] so the on-screen preview and the
/// composited watermark are guaranteed to match.
class WatermarkCard extends StatelessWidget {
  final double latitude;
  final double longitude;
  final String address;
  final DateTime timestamp;
  final OverlaySettings settings;
  final double? width;

  const WatermarkCard({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.address,
    required this.timestamp,
    required this.settings,
    this.width,
  });

  /// A user-supplied pattern can be invalid; never let that crash a capture.
  String _formatTimestamp() {
    try {
      return DateFormat(settings.dateTimePattern).format(timestamp);
    } catch (_) {
      return DateFormat(kDefaultDateTimePattern).format(timestamp);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasValidGps = latitude != 0.0 || longitude != 0.0;
    final textColor = Color(settings.textColor);
    final borderColor = Color(settings.borderColor);
    final scale = settings.fontScale;

    final textLines = <Widget>[];

    if (settings.showAddress) {
      textLines.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4.0),
        child: Text(
          address,
          textAlign: TextAlign.center,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: 12.0 * scale,
            fontWeight: FontWeight.w500,
            color: textColor,
            height: 1.3,
          ),
        ),
      ));
    }

    if (settings.showAddress &&
        (settings.showCoordinates || settings.showDateTime)) {
      textLines.addAll([
        SizedBox(height: 6.0 * scale),
        Container(
          height: settings.borderWidth,
          width: double.infinity,
          margin: const EdgeInsets.symmetric(horizontal: 16.0),
          color: borderColor,
        ),
        SizedBox(height: 6.0 * scale),
      ]);
    }

    if (settings.showCoordinates) {
      textLines.add(Text(
        formatCoordinates(latitude, longitude, settings.coordinateFormat),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 13.0 * scale,
          fontWeight: FontWeight.w600,
          color: textColor,
          letterSpacing: 0.5,
        ),
      ));
    }

    if (settings.showDateTime) {
      if (settings.showCoordinates) {
        textLines.add(SizedBox(height: 4.0 * scale));
      }
      textLines.add(Text(
        _formatTimestamp(),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 12.0 * scale,
          fontWeight: FontWeight.w500,
          color: textColor,
          letterSpacing: 0.3,
        ),
      ));
    }

    return Container(
      width: width ?? MediaQuery.of(context).size.width * 0.92,
      padding: EdgeInsets.all(12.0 * scale),
      decoration: BoxDecoration(
        color: Color(settings.backgroundColor)
            .withValues(alpha: settings.backgroundOpacity),
        borderRadius: BorderRadius.circular(30.0),
        border: Border.all(color: borderColor, width: settings.borderWidth),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 10.0,
            offset: Offset(0, 5),
          )
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (settings.showMiniMap) ...[
            _MiniMap(
              latitude: latitude,
              longitude: longitude,
              hasValidGps: hasValidGps,
              settings: settings,
              borderColor: borderColor,
              scale: scale,
            ),
            SizedBox(width: 12.0 * scale),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: textLines,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniMap extends StatelessWidget {
  final double latitude;
  final double longitude;
  final bool hasValidGps;
  final OverlaySettings settings;
  final Color borderColor;
  final double scale;

  const _MiniMap({
    required this.latitude,
    required this.longitude,
    required this.hasValidGps,
    required this.settings,
    required this.borderColor,
    required this.scale,
  });

  @override
  Widget build(BuildContext context) {
    final basemap =
        resolveBasemap(settings.basemapId, settings.customBasemaps);

    return Container(
      width: 100 * scale,
      height: 100 * scale,
      decoration: BoxDecoration(
        color: Colors.grey[200],
        borderRadius: BorderRadius.circular(20.0),
        border: Border.all(color: borderColor, width: settings.borderWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: hasValidGps
          ? FlutterMap(
              key: ValueKey('mini-map-${basemap.id}-$latitude-$longitude'),
              options: MapOptions(
                initialCenter: LatLng(latitude, longitude),
                initialZoom: 16.0,
                interactionOptions:
                    const InteractionOptions(flags: InteractiveFlag.none),
              ),
              children: [
                buildBasemapTileLayer(basemap),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: LatLng(latitude, longitude),
                      width: 30,
                      height: 30,
                      child: const Icon(Icons.location_on,
                          color: Colors.red, size: 24),
                    ),
                  ],
                ),
              ],
            )
          : const Center(
              child: Icon(Icons.map, color: Colors.grey, size: 32),
            ),
    );
  }
}
```

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/widgets/watermark_card_test.dart && flutter analyze`
Expected: all tests PASS, analyzer clean. `flutter analyze` will also report the now-broken call site in `camera_screen.dart`; that is expected and is fixed in Task 8. Until then, run `flutter analyze lib/widgets lib/models lib/utils` to scope the check.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/watermark_card.dart test/widgets/watermark_card_test.dart
git commit -m "Make watermark card settings-driven and add timestamp row"
```

---

### Task 7: Gallery save service

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/services/gallery_service.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `class GalleryService` with `static Future<bool> saveImage(String path)` returning success rather than throwing.

There is no unit test here: `gal` is a platform-channel plugin with no in-process fake, so mocking it would only test the mock. It is verified on-device in Task 9.

- [ ] **Step 1: Add the dependency**

```bash
flutter pub add gal
```

Expected: `pubspec.yaml` gains `gal: ^2.3.3`.

- [ ] **Step 2: Write the implementation**

Create `lib/services/gallery_service.dart`:

```dart
import 'package:gal/gal.dart';

/// Writes finished photos into the device's shared gallery.
///
/// On Android 10+ this goes through MediaStore, which needs no runtime
/// permission. Failures are reported rather than thrown: a photo is already
/// safely stored in the app's own directory by this point, so a gallery write
/// failing must never lose the capture.
class GalleryService {
  static const String _album = 'GPS Camera';

  static Future<bool> saveImage(String path) async {
    try {
      await Gal.putImage(path, album: _album);
      return true;
    } catch (_) {
      return false;
    }
  }
}
```

- [ ] **Step 3: Verify it compiles**

Run: `flutter analyze lib/services/gallery_service.dart`
Expected: "No issues found!"

- [ ] **Step 4: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/services/gallery_service.dart
git commit -m "Add gallery save service backed by gal"
```

---

### Task 8: Settings screen

**Files:**
- Create: `lib/screens/settings_screen.dart`
- Test: `test/screens/settings_screen_test.dart`

**Interfaces:**
- Consumes: `OverlaySettings` (Task 3), `SettingsService` (Task 4), `Basemap`/`kBuiltInBasemaps`/`isValidTileUrl` (Task 2), `WatermarkCard` (Task 6), `CoordinateFormat` (Task 1).
- Produces: `SettingsScreen({required OverlaySettings initialSettings, required ValueChanged<OverlaySettings> onChanged})`.

The screen calls `onChanged` on every edit (so the camera updates live) and persists via `SettingsService.save`.

- [ ] **Step 1: Write the failing test**

Create `test/screens/settings_screen_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/screens/settings_screen.dart';
import 'package:gps_camera/widgets/watermark_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<OverlaySettings?> pumpAndToggle(
      WidgetTester tester, String toggleLabel) async {
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(find.text(toggleLabel), 200);
    await tester.tap(find.text(toggleLabel));
    await tester.pumpAndSettle();

    return latest;
  }

  testWidgets('renders a live preview card', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(showMiniMap: false),
        onChanged: (_) {},
      ),
    ));

    expect(find.byType(WatermarkCard), findsOneWidget);
  });

  testWidgets('toggling Show address reports the change', (tester) async {
    final latest = await pumpAndToggle(tester, 'Show address');
    expect(latest?.showAddress, isFalse);
  });

  testWidgets('toggling Save to gallery reports the change', (tester) async {
    final latest = await pumpAndToggle(tester, 'Save to gallery');
    expect(latest?.saveToGallery, isFalse);
  });

  testWidgets('rejects a custom tile url missing placeholders',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (_) {},
      ),
    ));

    await tester.scrollUntilVisible(find.text('Add custom tile source'), 200);
    await tester.tap(find.text('Add custom tile source'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('custom-name')), 'Bad');
    await tester.enterText(
        find.byKey(const Key('custom-url')), 'https://e.com/tiles.png');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();

    expect(find.textContaining('{x}'), findsWidgets);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/screens/settings_screen_test.dart`
Expected: FAIL — URI does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/screens/settings_screen.dart`. Structure it as a `StatefulWidget` holding a working `OverlaySettings`, with a private `_update` helper that applies a `copyWith`, calls `setState`, invokes `widget.onChanged`, and persists through `SettingsService.save`.

Required sections, in order, inside a single scrolling `ListView`:

1. **Live preview** — a `WatermarkCard` with `latitude: 17.424791`, `longitude: 78.434297`, `address: '117, Banjara Hills, Hyderabad, Telangana, 500034, India'`, `timestamp: DateTime.now()`, the working settings, and an explicit `width` so it lays out inside the list.
2. **Basemap** — a `DropdownButtonFormField<String>` listing `kBuiltInBasemaps` plus `settings.customBasemaps`, grouped label text `'${b.name} (${b.category})'`, writing `basemapId`. Below it, a list of custom sources each with a delete `IconButton`, and a `TextButton` labelled exactly `Add custom tile source` opening an `AlertDialog` with two `TextField`s keyed `custom-name` and `custom-url` and a confirm button labelled exactly `ADD`. On confirm, validate with `isValidTileUrl`; when invalid, show inline error text that includes the literal string `Must contain {x}, {y} and {z}` and keep the dialog open. When valid, append a `Basemap` with `isCustom: true`, `category: 'Custom'`, `attribution: 'Custom source'`, and an id of `custom-${DateTime.now().millisecondsSinceEpoch}`.
3. **Overlay content** — four `SwitchListTile`s with titles exactly `Show mini-map`, `Show address`, `Show coordinates`, `Show date/time`.
4. **Overlay style** — colour pickers for background, text, and border. Implement each as a row of preset `Color` swatches (white, black, red, orange, yellow, green, blue, indigo, purple, grey) rendered as tappable `CircleAvatar`s writing `toARGB32()` into the matching field; do not add a colour-picker package. Then `Slider`s: background opacity `0.0–1.0`, border width `0.0–12.0`, font scale `0.5–3.0`, each with a label showing the current value.
5. **Formats** — a `DropdownButtonFormField<CoordinateFormat>` over `CoordinateFormat.values` showing `format.label` and `format.example`; and a date/time section offering preset patterns `dd/MM/yyyy HH:mm`, `MM/dd/yyyy hh:mm a`, `yyyy-MM-dd HH:mm:ss`, `EEE, d MMM yyyy HH:mm`, plus a `TextField` for a custom pattern. Show a live sample of the chosen pattern applied to `DateTime.now()`, falling back to the default pattern inside a `try`/`catch` if the pattern is invalid.
6. **Storage** — two `SwitchListTile`s titled exactly `Save to gallery` and `Also save unwatermarked original`. The second must be disabled (`onChanged: null`) when `saveToGallery` is false, since saving an original without saving anything is meaningless.

Give the `Scaffold` an `AppBar` titled `Settings` matching the app's existing white/black `AppBar` styling.

- [ ] **Step 4: Run tests and analyzer**

Run: `flutter test test/screens/settings_screen_test.dart && flutter analyze lib/screens/settings_screen.dart`
Expected: all tests PASS, analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/screens/settings_screen.dart test/screens/settings_screen_test.dart
git commit -m "Add settings screen with live overlay preview"
```

---

### Task 9: Move watermark compositing off the main isolate

**Files:**
- Modify: `lib/services/watermark_service.dart` (full rewrite)

**Interfaces:**
- Consumes: nothing.
- Produces: `WatermarkService.applyWatermark({required String basePhotoPath, required Uint8List cardPngBytes, bool keepOriginal = false})` returning `Future<({String watermarkedPath, String? originalPath})>`.

**Why this task exists.** The current implementation runs `img.decodeImage`,
`img.copyResize` and `img.encodeJpg` directly in `applyWatermark`, which
executes on the main isolate — the same thread that drives the UI. On a
full-resolution capture this blocks for seconds: the shutter spinner freezes,
taps queue up, and the app appears hung. `Isolate.run` moves the CPU-bound
pixel work to a background isolate so the UI keeps rendering throughout.

Two constraints shape the implementation:

- `getApplicationDocumentsDirectory()` is a platform-channel call and must stay
  on the main isolate. Resolve the path first, then pass the resulting
  `String` into the isolate.
- The closure passed to `Isolate.run` may only capture sendable values.
  `Uint8List` and `String` are sendable; `File` handles and the service class
  are not. Read the bytes on the main isolate and pass those in.

- [ ] **Step 1: Rewrite the service**

Replace the contents of `lib/services/watermark_service.dart`:

```dart
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// The CPU-bound half of watermarking, run on a background isolate.
///
/// Top-level and pure: it touches no platform channels and captures nothing,
/// which is what makes it safe to hand to [Isolate.run].
Uint8List _compositeWatermark(
    ({Uint8List photoBytes, Uint8List cardBytes}) input) {
  final baseImage = img.decodeImage(input.photoBytes);
  if (baseImage == null) {
    throw Exception('Failed to decode camera photo.');
  }

  final overlayCard = img.decodePng(input.cardBytes);
  if (overlayCard == null) {
    throw Exception('Failed to decode overlay card PNG.');
  }

  // Span 92% of the photo width, matching the viewfinder proportions.
  final targetCardWidth = (baseImage.width * 0.92).toInt();
  final resizedOverlay = img.copyResize(
    overlayCard,
    width: targetCardWidth,
    interpolation: img.Interpolation.cubic,
  );

  final dstX = (baseImage.width - resizedOverlay.width) ~/ 2;
  final marginBottom = (baseImage.height * 0.03).toInt();
  final dstY = baseImage.height - resizedOverlay.height - marginBottom;

  img.compositeImage(baseImage, resizedOverlay, dstX: dstX, dstY: dstY);

  return Uint8List.fromList(img.encodeJpg(baseImage, quality: 95));
}

class WatermarkService {
  /// Composites the overlay card onto the captured photo and stores the
  /// result in the app's documents directory.
  ///
  /// The pixel work runs on a background isolate so the UI keeps rendering;
  /// doing it inline froze the app for seconds on full-resolution captures.
  ///
  /// Returns the saved path, plus the path of an unwatermarked copy when
  /// [keepOriginal] is set. On failure it falls back to the untouched camera
  /// file rather than losing the capture.
  static Future<({String watermarkedPath, String? originalPath})>
      applyWatermark({
    required String basePhotoPath,
    required Uint8List cardPngBytes,
    bool keepOriginal = false,
  }) async {
    try {
      final photoFile = File(basePhotoPath);
      if (!await photoFile.exists()) {
        throw Exception('Source camera photo does not exist.');
      }
      final photoBytes = await photoFile.readAsBytes();

      // Platform channel: must run here, not inside the isolate.
      final directory = await getApplicationDocumentsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      // Preserve the untouched capture before the temp file is cleaned up.
      String? originalPath;
      if (keepOriginal) {
        originalPath = '${directory.path}/original_$timestamp.jpg';
        await photoFile.copy(originalPath);
      }

      final watermarkedBytes = await Isolate.run(
        () => _compositeWatermark(
          (photoBytes: photoBytes, cardBytes: cardPngBytes),
        ),
      );

      final finalPath = '${directory.path}/geophoto_$timestamp.jpg';
      await File(finalPath).writeAsBytes(watermarkedBytes);

      // Reclaim the camera's temporary file.
      try {
        if (await photoFile.exists()) {
          await photoFile.delete();
        }
      } catch (_) {}

      return (watermarkedPath: finalPath, originalPath: originalPath);
    } catch (_) {
      // Keep the unmodified photo rather than losing the user's capture.
      return (watermarkedPath: basePhotoPath, originalPath: null);
    }
  }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `flutter analyze lib/services/watermark_service.dart`
Expected: "No issues found!"

The call site in `camera_screen.dart` will not compile until Task 10; that is
expected, which is why this step scopes the analyzer to one file.

- [ ] **Step 3: Commit**

```bash
git add lib/services/watermark_service.dart
git commit -m "Run watermark compositing on a background isolate

Decoding, resizing and re-encoding a full-resolution photo took seconds on
the main isolate, freezing the UI and making the shutter feel unresponsive.
Isolate.run moves the pixel work off the UI thread.

Also add keepOriginal so an unwatermarked copy can be preserved before the
temporary camera file is deleted."
```

---

### Task 10: Wire settings through the app

**Files:**
- Modify: `lib/main.dart`
- Modify: `lib/screens/camera_screen.dart`
- Modify: `lib/screens/photo_detail_screen.dart`
- Modify: `lib/services/watermark_service.dart`
- Modify: `test/widget_test.dart`

**Interfaces:**
- Consumes: everything from Tasks 1–8.
- Produces: the running app.

- [ ] **Step 1: Load settings at startup**

In `lib/main.dart`, make `main()` async, `await SettingsService.load()` after `WidgetsFlutterBinding.ensureInitialized()`, and hold the result in a `ValueNotifier<OverlaySettings>` passed into `GPSCameraApp`. Wrap `home:` in a `ValueListenableBuilder` so settings changes rebuild the tree.

- [ ] **Step 2: Update the camera screen**

In `lib/screens/camera_screen.dart`:

- Accept `OverlaySettings settings` and a `ValueChanged<OverlaySettings> onSettingsChanged` as constructor parameters.
- Add a settings `IconButton` (`Icons.settings`) to the top control row, pushing `SettingsScreen` with `initialSettings: widget.settings` and `onChanged: widget.onSettingsChanged`.
- Pass `timestamp: DateTime.now()` and `settings: widget.settings` to `WatermarkCard`. Capture a single `final capturedAt = DateTime.now();` at the start of `_capturePhoto` and use it for both the card and the `GeoPhoto`, so the burned-in stamp and the stored record cannot disagree.
- Call `WatermarkService.applyWatermark(..., keepOriginal: widget.settings.saveToGallery && widget.settings.saveOriginalToGallery)`.
- After `StorageService.savePhoto`, when `widget.settings.saveToGallery` is true, call `GalleryService.saveImage(result.watermarkedPath)` and, when `result.originalPath != null`, `GalleryService.saveImage(result.originalPath!)`. If either returns false, extend the success snackbar text with `(gallery save failed)` rather than showing a separate error.

**Important — timestamp consistency.** The card is snapshotted from the live
widget tree via `RepaintBoundary`. Because the timestamp now changes every
second, the widget must already be showing `capturedAt` at snapshot time. Add
a `DateTime? _captureTimestamp` field to the state; the card reads
`_captureTimestamp ?? DateTime.now()`. In `_capturePhoto`, assign it inside
`setState`, then `await WidgetsBinding.instance.endOfFrame` before calling
`boundary.toImage`, so the pixels contain exactly the stamp stored in the
record. Clear it back to `null` in the `finally` block so the viewfinder
resumes showing live time.

This costs one frame (~16ms at 60fps) and is imperceptible. The capture path's
real cost is the compositing, which Task 9 moved to a background isolate.

- [ ] **Step 3: Update the detail screen**

In `lib/screens/photo_detail_screen.dart`, accept an `OverlaySettings settings` parameter, replace the hardcoded `TileLayer` with `buildBasemapTileLayer(resolveBasemap(settings.basemapId, settings.customBasemaps))`, and add a `RichText` attribution line below the map showing the resolved basemap's `attribution`. Pass `settings` from `GalleryScreen`, which must also accept it.

- [ ] **Step 4: Fix the existing widget test**

`test/widget_test.dart` constructs `GPSCameraApp()` with no arguments and will no longer compile. Update it to pass a `ValueNotifier<OverlaySettings>(const OverlaySettings())`, and add `TestWidgetsFlutterBinding.ensureInitialized()` plus `SharedPreferences.setMockInitialValues({})` in `setUp`.

- [ ] **Step 5: Run the full suite and analyzer**

Run: `flutter test && flutter analyze`
Expected: every test PASSES, analyzer reports "No issues found!"

- [ ] **Step 6: Build and install on device**

```bash
flutter build apk --release
"$USERPROFILE/AppData/Local/Android/SDK/platform-tools/adb.exe" install -r build/app/outputs/flutter-apk/app-release.apk
```

Expected: `Success`.

- [ ] **Step 7: Verify on device**

These cannot be checked by tests and must be confirmed by hand. Report each one honestly as verified or not — do not claim any of them from code inspection alone:

1. Map tiles render in both the mini-map and the detail map.
2. Switching basemap in settings changes both maps.
3. Adding a custom tile source works; a URL missing `{x}` is rejected.
4. The timestamp on the captured photo matches the timestamp on its detail screen.
5. Captured photos appear in the device gallery under a "GPS Camera" album.
6. With "also save original" on, both a stamped and a clean copy appear.
7. Colour, opacity, border, and font-scale changes appear in the burned-in overlay, not just the preview.
8. Settings survive a full app restart.

**Responsiveness — the explicit acceptance criteria for Task 9:**

9. The shutter's progress spinner keeps animating smoothly for the whole
   capture. A frozen spinner means the compositing is still blocking the UI
   thread.
10. Taps register immediately during a capture — the gallery button responds
    rather than queueing up and firing late.
11. Fire the shutter several times in quick succession without the UI stalling.
12. Confirm with `adb logcat` that no "Skipped N frames! The application may be
    doing too much work on its main thread" warnings appear during capture:

```bash
"$USERPROFILE/AppData/Local/Android/SDK/platform-tools/adb.exe" logcat -c
# take several photos, then:
"$USERPROFILE/AppData/Local/Android/SDK/platform-tools/adb.exe" logcat -d | grep -i "skipped.*frames"
```

Expected: no matches, or only a small count at app startup. A burst of skipped
frames during capture means the isolate offload is not working.

- [ ] **Step 8: Commit**

```bash
git add -A
git commit -m "Wire overlay settings through camera, gallery and detail screens"
```

---

## Self-Review Notes

Checked against the spec:

- Blank map fix — shipped in Phase 1, before this plan.
- Basemap selection incl. Google/Carto/EOX/OSM — Task 2, applied in Tasks 5, 6, 9.
- User-added custom sources with validation — Tasks 2 and 8.
- Gallery save with both toggles — Tasks 7 and 9.
- Timestamp in overlay — Task 6, with the capture-time consistency fix in Task 10.
- Colour/opacity/border/font-scale — Tasks 3, 6, 8.
- Coordinate and date/time formats — Tasks 1, 3, 6, 8.
- Attribution — Task 10 Step 3.
- Settings persistence and defaulting — Tasks 3 and 4.
- Capture responsiveness — Task 9, verified on-device in Task 10 Step 7.

Known deliberate omission: UTM/MGRS, per the spec.
