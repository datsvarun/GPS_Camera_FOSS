import 'package:flutter_map/flutter_map.dart';

import '../models/basemap.dart';

const String _userAgent = 'com.antigravity.gpscamera.gps_camera';

/// Resolves a stored basemap id to a usable source.
///
/// Total by design: a settings blob can reference a custom basemap the user
/// has since deleted, and a blank map is a worse outcome than a default one.
Basemap resolveBasemap(String id, List<Basemap> customBasemaps) {
  return basemapById(id, customBasemaps) ??
      kBuiltInBasemaps.firstWhere(
        (b) => b.id == kDefaultBasemapId,
        // Guards against a future edit removing/renaming the default id from
        // kBuiltInBasemaps: fall back to the first built-in rather than
        // throwing, so this function stays total as documented.
        orElse: () => kBuiltInBasemaps.first,
      );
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
