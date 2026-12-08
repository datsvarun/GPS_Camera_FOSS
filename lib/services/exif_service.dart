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
// GPSLatitude/GPSLongitude also need raw-tag access: the package's own
// gpsLatitude/gpsLongitude getters and setGpsLocation() read/write a single
// DOUBLE value, which is not EXIF-conformant (see writeGeoExif below).
const int _kGpsLatitude = 0x0002;
const int _kGpsLongitude = 0x0004;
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
    final latValue = gps.data[_kGpsLatitude];
    final lngValue = gps.data[_kGpsLongitude];
    if (latValue == null || lngValue == null) return null;

    final lat = _readCoordinateMagnitude(latValue);
    final lng = _readCoordinateMagnitude(lngValue);

    // The stored rationals are always positive; the hemisphere lives in a
    // separate ref tag. Ignoring it puts the photo in the wrong hemisphere.
    // Non-conformant writers may pad the ASCII ref with NUL bytes, so those
    // are stripped too -- otherwise the comparison fails silently and the
    // photo defaults to the northern/eastern hemisphere with no error.
    final latRef = _cleanRef(gps.gpsLatitudeRef);
    final lngRef = _cleanRef(gps.gpsLongitudeRef);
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

/// Reads an unsigned coordinate magnitude from a GPSLatitude/GPSLongitude
/// tag value.
///
/// The EXIF-conformant encoding this file writes stores three RATIONALs --
/// degrees, minutes, seconds -- so `value.length >= 3` and the three parts
/// are combined as `deg + min/60 + sec/3600`. `IfdValue.toDouble()` alone
/// only ever returns the first element, so calling it directly here would
/// silently truncate to whole degrees (up to ~60 nautical miles of error).
/// A length-1 fallback is kept so a non-conformant single-DOUBLE value (as
/// produced by `image`'s own `gpsLatitude` setter, or by other writers) is
/// still tolerated rather than misread as "0 degrees, 0 minutes".
double _readCoordinateMagnitude(img.IfdValue value) {
  if (value.length >= 3) {
    final degrees = value.toDouble(0);
    final minutes = value.toDouble(1);
    final seconds = value.toDouble(2);
    return degrees + minutes / 60 + seconds / 3600;
  }
  return value.toDouble(0);
}

String? _cleanRef(String? ref) =>
    ref?.replaceAll(String.fromCharCode(0), '').trim().toUpperCase();

DateTime? _readTakenAt(img.Image image) {
  final raw =
      image.exif.exifIfd.data[_kDateTimeOriginal]?.toString() ??
      image.exif.imageIfd.data[_kDateTime]?.toString();
  if (raw == null) return null;
  // EXIF format is 'YYYY:MM:DD HH:MM:SS'.
  final match = RegExp(
    r'^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})',
  ).firstMatch(raw.trim());
  if (match == null) return null;

  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final second = int.parse(match.group(6)!);

  // DateTime(...) normalizes out-of-range fields instead of throwing (e.g.
  // month 13 silently rolls into next January), so out-of-range values must
  // be rejected here. This also rejects the common "unknown date" sentinel
  // '0000:00:00 00:00:00'.
  if (!_isValidExifDate(
    year: year,
    month: month,
    day: day,
    hour: hour,
    minute: minute,
    second: second,
  )) {
    return null;
  }

  try {
    return DateTime(year, month, day, hour, minute, second);
  } catch (_) {
    return null;
  }
}

bool _isValidExifDate({
  required int year,
  required int month,
  required int day,
  required int hour,
  required int minute,
  required int second,
}) {
  if (month < 1 || month > 12) return false;
  if (day < 1 || day > _daysInMonth(year: year, month: month)) return false;
  if (hour < 0 || hour > 23) return false;
  if (minute < 0 || minute > 59) return false;
  if (second < 0 || second > 59) return false;
  return true;
}

int _daysInMonth({required int year, required int month}) {
  const daysPerMonth = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (month == 2 && _isLeapYear(year)) return 29;
  return daysPerMonth[month - 1];
}

bool _isLeapYear(int year) =>
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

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
  // `IfdDirectory.setGpsLocation()` is deliberately NOT used here: it writes
  // GPSLatitude/GPSLongitude as a single DOUBLE, which is not what the EXIF
  // spec requires (RATIONAL, count 3: degrees/minutes/seconds) and which
  // standards-compliant readers -- Android's ExifInterface, exiftool,
  // Google Photos -- ignore outright. The tags are written explicitly
  // instead, with the sign carried only in the ref, exactly as
  // setGpsLocation itself did for the ref.
  gps.data[_kGpsLatitude] = _degreesMinutesSeconds(latitude.abs());
  gps.data[_kGpsLongitude] = _degreesMinutesSeconds(longitude.abs());
  gps.gpsLatitudeRef = latitude < 0.0 ? 'S' : 'N';
  gps.gpsLongitudeRef = longitude < 0.0 ? 'W' : 'E';

  gps.data[_kGpsAltitude] = img.IfdValueRational(
    (altitude.abs() * 100).round(),
    100,
  );
  // GPSAltitudeRef is a 1-byte EXIF BYTE; IfdByteValue matches that on the
  // wire so other readers see the correctly-typed tag.
  gps.data[_kGpsAltitudeRef] = img.IfdByteValue(altitude < 0 ? 1 : 0);

  final stamp = _formatExifDate(takenAt);
  target.exif.exifIfd.data[_kDateTimeOriginal] = img.IfdValueAscii(stamp);
  target.exif.imageIfd.data[_kDateTime] = img.IfdValueAscii(stamp);

  target.exif.imageIfd.orientation = 1;
}

// The seconds component's RATIONAL denominator. 1e6 resolves to a millionth
// of an arcsecond (~30 picometres at the equator) -- absurdly finer than
// GPS's real-world accuracy (a few metres, i.e. several hundredths of an
// arcsecond) -- while the largest possible numerator (just under
// 60 * 1e6 = 60,000,000) stays far inside EXIF's 32-bit unsigned
// numerator/denominator range. Degrees and minutes are always whole numbers
// for a valid DMS split, so they use denominator 1.
const int _kSecondsDenominator = 1000000;

/// Builds the 3-RATIONAL (degrees, minutes, seconds) EXIF encoding of an
/// absolute (unsigned) coordinate magnitude, per the EXIF spec's
/// GPSLatitude/GPSLongitude format.
img.IfdValueRational _degreesMinutesSeconds(double absoluteDegrees) {
  final degrees = absoluteDegrees.truncate();
  final minutesFull = (absoluteDegrees - degrees) * 60;
  final minutes = minutesFull.truncate();
  final secondsNumerator = ((minutesFull - minutes) * 60 * _kSecondsDenominator)
      .round();

  // `.toRational()` hands back a `Rational` instance without this file ever
  // naming that type: `Rational` is not exported from
  // `package:image/image.dart`, only `IfdValueRational` (and the other
  // `IfdValue*` wrapper types) are.
  final degreesRational = img.IfdValueRational(degrees, 1).toRational();
  final minutesRational = img.IfdValueRational(minutes, 1).toRational();
  final secondsRational = img.IfdValueRational(
    secondsNumerator,
    _kSecondsDenominator,
  ).toRational();

  return img.IfdValueRational.list([
    degreesRational,
    minutesRational,
    secondsRational,
  ]);
}

String _two(int v) => v.toString().padLeft(2, '0');

String _formatExifDate(DateTime d) =>
    '${d.year}:${_two(d.month)}:${_two(d.day)} '
    '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';
