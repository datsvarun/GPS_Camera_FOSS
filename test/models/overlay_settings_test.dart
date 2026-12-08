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

    test(
        'does not throw when a customBasemaps entry has a non-String key',
        () {
      expect(
        () => OverlaySettings.fromMap({
          'customBasemaps': [
            {1: 'a', 'id': 'bad'},
          ],
        }),
        returnsNormally,
      );

      final settings = OverlaySettings.fromMap({
        'customBasemaps': [
          {1: 'a', 'id': 'bad'},
        ],
      });
      // The non-String key is dropped but the entry itself still decodes
      // (via Basemap.fromMap's own per-field fallbacks), using the
      // String-keyed 'id' that survived.
      expect(settings.customBasemaps.single.id, 'bad');
    });

    test(
        'keeps a valid custom basemap when another entry is malformed', () {
      final settings = OverlaySettings.fromMap({
        'customBasemaps': [
          {
            'id': 'good',
            'name': 'Good',
            'category': 'Custom',
            'urlTemplate': 'https://e.com/{z}/{x}/{y}.png',
            'attribution': 'Me',
            'isCustom': true,
          },
          {1: 'a', 2: 'b'},
        ],
      });

      expect(settings.customBasemaps.length, 2);
      expect(settings.customBasemaps.first.id, 'good');
      expect(settings.customBasemaps.first.urlTemplate,
          'https://e.com/{z}/{x}/{y}.png');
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
