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
