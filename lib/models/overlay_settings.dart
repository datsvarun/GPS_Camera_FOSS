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
      final result = <Basemap>[];
      for (final entry in value.whereType<Map>()) {
        // Map<String, dynamic>.from throws a TypeError when a key isn't a
        // String (e.g. {1: 'a'}). Building the map key-by-key lets us drop
        // just the offending keys instead of throwing away decoding
        // entirely or crashing, keeping fromMap total as documented.
        final safeEntry = <String, dynamic>{};
        for (final e in entry.entries) {
          final key = e.key;
          if (key is String) safeEntry[key] = e.value;
        }
        result.add(Basemap.fromMap(safeEntry));
      }
      return result;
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
