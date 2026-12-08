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

  factory Basemap.fromMap(Map<String, dynamic> map) {
    // String fields - fall back if absent, null, or wrong type
    final id = map['id'] is String ? map['id'] as String : '';
    final name = map['name'] is String ? map['name'] as String : 'Unnamed';
    final category =
        map['category'] is String ? map['category'] as String : 'Custom';
    final urlTemplate =
        map['urlTemplate'] is String ? map['urlTemplate'] as String : '';
    final attribution =
        map['attribution'] is String ? map['attribution'] as String : '';

    // bool field - fall back if absent, null, or wrong type
    final isCustom = map['isCustom'] is bool ? map['isCustom'] as bool : false;

    // List field - fall back if absent, null, or wrong type; keep only Strings
    List<String> subdomains = const [];
    if (map['subdomains'] is List) {
      final list = map['subdomains'] as List;
      subdomains = list.whereType<String>().toList();
    }

    return Basemap(
      id: id,
      name: name,
      category: category,
      urlTemplate: urlTemplate,
      subdomains: subdomains,
      attribution: attribution,
      isCustom: isCustom,
    );
  }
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
