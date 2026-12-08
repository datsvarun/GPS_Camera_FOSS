import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

import '../models/overlay_settings.dart';
import '../utils/coordinate_formatter.dart';
import 'basemap_tile_layer.dart';

/// Whether [WatermarkCard] would actually draw a `FlutterMap` mini-map for
/// the given inputs.
///
/// This is the single source of truth for that decision. It must be used
/// everywhere the decision is needed — for example by
/// `OverlayRenderHostState.render` to decide whether there is a map to wait
/// tiles for — rather than re-deriving the boolean expression in a second
/// place: `showMiniMap` alone is not enough, because at exactly `(0, 0)`
/// (which reads as "no GPS fix" rather than a real location) [WatermarkCard]
/// falls back to a static placeholder icon instead of a live map, and a
/// caller that doesn't account for that would wait forever for tiles that
/// are never drawn.
bool watermarkCardDrawsMiniMap({
  required OverlaySettings settings,
  required bool hasLocation,
  required double latitude,
  required double longitude,
}) {
  return settings.showMiniMap &&
      hasLocation &&
      (latitude != 0.0 || longitude != 0.0);
}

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

  /// Whether a location is known for this photo at all. When `false`, the
  /// coordinates row and mini-map are suppressed regardless of [latitude]
  /// and [longitude] — those fields conflate "unknown" with "the origin"
  /// when this flag isn't consulted, and (0, 0) is a real place in the
  /// Gulf of Guinea.
  final bool hasLocation;

  const WatermarkCard({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.address,
    required this.timestamp,
    required this.settings,
    this.width,
    this.hasLocation = true,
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
    final hasValidGps = watermarkCardDrawsMiniMap(
      settings: settings,
      hasLocation: hasLocation,
      latitude: latitude,
      longitude: longitude,
    );
    final textColor = Color(settings.textColor);
    final borderColor = Color(settings.borderColor);
    final scale = settings.fontScale;

    // Each visible row is collected independently, then joined with
    // dividers. Correctness falls out of the join step structurally: a
    // divider can only ever land between two rows that both exist, so no
    // combination of toggles can produce a leading, trailing, or doubled
    // separator.
    final rows = <Widget>[];

    if (settings.showAddress) {
      rows.add(
        Padding(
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
        ),
      );
    }

    if (settings.showCoordinates && hasLocation) {
      rows.add(
        Text(
          formatCoordinates(latitude, longitude, settings.coordinateFormat),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: 13.0 * scale,
            fontWeight: FontWeight.w600,
            color: textColor,
            letterSpacing: 0.5,
          ),
        ),
      );
    }

    if (settings.showDateTime) {
      rows.add(
        Text(
          _formatTimestamp(),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: 12.0 * scale,
            fontWeight: FontWeight.w500,
            color: textColor,
            letterSpacing: 0.3,
          ),
        ),
      );
    }

    final textLines = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) {
        textLines.add(SizedBox(height: 6.0 * scale));
        textLines.add(
          WatermarkCardDivider(
            color: borderColor,
            thickness: settings.borderWidth,
          ),
        );
        textLines.add(SizedBox(height: 6.0 * scale));
      }
      textLines.add(rows[i]);
    }

    return Container(
      width: width ?? MediaQuery.of(context).size.width * 0.92,
      padding: EdgeInsets.all(12.0 * scale),
      decoration: BoxDecoration(
        color: Color(
          settings.backgroundColor,
        ).withValues(alpha: settings.backgroundOpacity),
        borderRadius: BorderRadius.circular(30.0),
        border: Border.all(color: borderColor, width: settings.borderWidth),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 10.0,
            offset: Offset(0, 5),
          ),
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

/// A thin horizontal rule placed between two adjacent visible rows in the
/// watermark card. Kept as a distinct type (rather than an inline
/// `Container`) so tests can locate exactly the separators via
/// `find.byType`, independent of any other `Container` in the tree.
///
/// Note: reusing [thickness] from `settings.borderWidth` means a border
/// width of 0 also hides these dividers. That coupling is a known, already
/// tracked issue and is intentionally left as-is here.
class WatermarkCardDivider extends StatelessWidget {
  final Color color;
  final double thickness;

  const WatermarkCardDivider({
    super.key,
    required this.color,
    required this.thickness,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: thickness,
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16.0),
      color: color,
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
    final basemap = resolveBasemap(settings.basemapId, settings.customBasemaps);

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
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.none,
                ),
              ),
              children: [
                buildBasemapTileLayer(basemap),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: LatLng(latitude, longitude),
                      width: 30,
                      height: 30,
                      child: const Icon(
                        Icons.location_on,
                        color: Colors.red,
                        size: 24,
                      ),
                    ),
                  ],
                ),
              ],
            )
          : const Center(child: Icon(Icons.map, color: Colors.grey, size: 32)),
    );
  }
}
