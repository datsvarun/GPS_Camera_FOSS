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

  group('built-in basemap golden values', () {
    test('openstreetmap has correct url and subdomains', () {
      final osm = kBuiltInBasemaps.firstWhere((b) => b.id == 'openstreetmap');
      expect(osm.urlTemplate, 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png');
      expect(osm.subdomains, ['a', 'b', 'c']);
    });

    test('carto-voyager has correct url and subdomains', () {
      final voyager = kBuiltInBasemaps.firstWhere((b) => b.id == 'carto-voyager');
      expect(voyager.urlTemplate,
          'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png');
      expect(voyager.subdomains, ['a', 'b', 'c']);
    });

    test('carto-light has correct url and subdomains', () {
      final light = kBuiltInBasemaps.firstWhere((b) => b.id == 'carto-light');
      expect(light.urlTemplate,
          'https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}.png');
      expect(light.subdomains, ['a', 'b', 'c']);
    });

    test('carto-dark has correct url and subdomains', () {
      final dark = kBuiltInBasemaps.firstWhere((b) => b.id == 'carto-dark');
      expect(dark.urlTemplate,
          'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png');
      expect(dark.subdomains, ['a', 'b', 'c']);
    });

    test('google-roadmap has correct url and subdomains', () {
      final roadmap = kBuiltInBasemaps.firstWhere((b) => b.id == 'google-roadmap');
      expect(roadmap.urlTemplate, 'https://{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}');
      expect(roadmap.subdomains, ['mt0', 'mt1', 'mt2', 'mt3']);
    });

    test('google-terrain has correct url and subdomains', () {
      final terrain = kBuiltInBasemaps.firstWhere((b) => b.id == 'google-terrain');
      expect(terrain.urlTemplate, 'https://{s}.google.com/vt/lyrs=p&x={x}&y={y}&z={z}');
      expect(terrain.subdomains, ['mt0', 'mt1', 'mt2', 'mt3']);
    });

    test('google-satellite has correct url and subdomains', () {
      final satellite = kBuiltInBasemaps.firstWhere((b) => b.id == 'google-satellite');
      expect(satellite.urlTemplate, 'https://{s}.google.com/vt/lyrs=s&x={x}&y={y}&z={z}');
      expect(satellite.subdomains, ['mt0', 'mt1', 'mt2', 'mt3']);
    });

    test('google-hybrid has correct url and subdomains', () {
      final hybrid = kBuiltInBasemaps.firstWhere((b) => b.id == 'google-hybrid');
      expect(hybrid.urlTemplate, 'https://{s}.google.com/vt/lyrs=y&x={x}&y={y}&z={z}');
      expect(hybrid.subdomains, ['mt0', 'mt1', 'mt2', 'mt3']);
    });

    test('eox-s2cloudless-2025 has correct url and no subdomains', () {
      final eox = kBuiltInBasemaps.firstWhere((b) => b.id == 'eox-s2cloudless-2025');
      expect(eox.urlTemplate,
          'https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2025_3857/default/GoogleMapsCompatible/{z}/{y}/{x}.jpg');
      expect(eox.subdomains, isEmpty);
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

    test('fromMap falls back when String field is wrong type', () {
      final restored = Basemap.fromMap({
        'id': 5,
        'name': true,
        'category': ['list'],
        'urlTemplate': {'nested': 'object'},
        'attribution': 123,
      });

      expect(restored.id, '');
      expect(restored.name, 'Unnamed');
      expect(restored.category, 'Custom');
      expect(restored.urlTemplate, '');
      expect(restored.attribution, '');
    });

    test('fromMap falls back when isCustom is wrong type', () {
      final restored = Basemap.fromMap({
        'id': 'test',
        'name': 'Test',
        'urlTemplate': 'https://e.com/{z}/{x}/{y}.png',
        'isCustom': 'true',
      });

      expect(restored.isCustom, isFalse);
    });

    test('fromMap keeps only String elements in subdomains list', () {
      final restored = Basemap.fromMap({
        'id': 'test',
        'name': 'Test',
        'urlTemplate': 'https://e.com/{z}/{x}/{y}.png',
        'subdomains': ['a', 5, 'b', true, {'nested': 'obj'}, 'c'],
      });

      expect(restored.subdomains, ['a', 'b', 'c']);
    });

    test('fromMap falls back to empty list when subdomains is wrong type', () {
      final restored = Basemap.fromMap({
        'id': 'test',
        'name': 'Test',
        'urlTemplate': 'https://e.com/{z}/{x}/{y}.png',
        'subdomains': 'not-a-list',
      });

      expect(restored.subdomains, isEmpty);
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
