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

    test('falls back to the default for an empty id', () {
      expect(resolveBasemap('', const []).id, kDefaultBasemapId);
    });

    test('falls back to the default when the custom list is empty', () {
      expect(resolveBasemap('anything', const []).id, kDefaultBasemapId);
    });

    test('never throws across a range of junk ids', () {
      final junkIds = [
        '',
        ' ',
        'unknown',
        'openstreetmap ',
        'OPENSTREETMAP',
        'null',
        '🙂',
        'a' * 500,
      ];
      for (final id in junkIds) {
        expect(() => resolveBasemap(id, const []), returnsNormally);
      }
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
