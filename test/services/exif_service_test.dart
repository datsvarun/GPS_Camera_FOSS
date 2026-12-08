import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:gps_camera/services/exif_service.dart';

Uint8List _jpegWithGeo({
  required double lat,
  required double lng,
  required double alt,
  required DateTime takenAt,
}) {
  final image = img.Image(width: 8, height: 8);
  writeGeoExif(
    image,
    latitude: lat,
    longitude: lng,
    altitude: alt,
    takenAt: takenAt,
  );
  return Uint8List.fromList(img.encodeJpg(image));
}

/// Builds a JPEG with valid GPS data but a raw, possibly malformed EXIF
/// capture-time string, so `_readTakenAt` is exercised through `readGeoExif`
/// with input it did not itself produce.
Uint8List _jpegWithRawDate(String raw, {required DateTime takenAt}) {
  final image = img.Image(width: 8, height: 8);
  writeGeoExif(
    image,
    latitude: 17.4,
    longitude: 78.4,
    altitude: 0,
    takenAt: takenAt,
  );
  image.exif.exifIfd.data[0x9003] = img.IfdValueAscii(raw);
  return Uint8List.fromList(img.encodeJpg(image));
}

// --- Independent, byte-level EXIF/TIFF reader ---------------------------
//
// This deliberately does NOT use `package:image`'s own EXIF parser. Reading
// GPS coordinates back through the same library that wrote them is exactly
// what let a non-conformant encoding (DOUBLE instead of RATIONAL-count-3)
// slip past every other test: `image` happily reads back its own
// non-standard bytes. This parser walks the raw APP1/TIFF structure to
// check what a completely independent reader -- Android's ExifInterface,
// exiftool, Google Photos -- would actually see on the wire.

const int _tiffTypeRational = 5;

class _RawIfdTag {
  final int type;
  final int count;
  const _RawIfdTag(this.type, this.count);
}

int _readUint16(Uint8List b, int offset, bool bigEndian) {
  final b0 = b[offset];
  final b1 = b[offset + 1];
  return bigEndian ? (b0 << 8) | b1 : (b1 << 8) | b0;
}

int _readUint32(Uint8List b, int offset, bool bigEndian) {
  final b0 = b[offset];
  final b1 = b[offset + 1];
  final b2 = b[offset + 2];
  final b3 = b[offset + 3];
  return bigEndian
      ? (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
      : (b3 << 24) | (b2 << 16) | (b1 << 8) | b0;
}

/// Locates GPS tag [gpsTag] inside [jpeg]'s APP1/TIFF/GPS-IFD structure and
/// returns its declared on-the-wire TIFF type and element count, read
/// straight from the 12-byte IFD entry header (offset 2 and 4 within the
/// entry). JPEG marker/length fields are always big-endian regardless of
/// the TIFF byte order used inside the EXIF payload.
_RawIfdTag _readRawGpsTag(Uint8List jpeg, int gpsTag) {
  var offset = 2; // Skip the SOI marker (0xFFD8).
  int? app1Start;
  while (offset < jpeg.length - 1) {
    if (jpeg[offset] != 0xFF) {
      throw StateError('Expected a JPEG marker at offset $offset');
    }
    final marker = jpeg[offset + 1];
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9)) {
      // No length field on these markers.
      if (marker == 0xD9) break; // EOI
      offset += 2;
      continue;
    }
    final length = _readUint16(jpeg, offset + 2, true);
    if (marker == 0xE1) {
      app1Start = offset + 4;
      break;
    }
    if (marker == 0xDA) break; // Start of scan: no more markers follow.
    offset += 2 + length;
  }
  if (app1Start == null) {
    throw StateError('No APP1 (Exif) segment found in the JPEG');
  }

  final exifTag = String.fromCharCodes(jpeg, app1Start, app1Start + 4);
  if (exifTag != 'Exif') {
    throw StateError('APP1 segment does not start with "Exif"');
  }
  final tiffStart = app1Start + 6;

  final byteOrder = String.fromCharCodes(jpeg, tiffStart, tiffStart + 2);
  final bigEndian = byteOrder == 'MM';

  final ifd0Offset = tiffStart + _readUint32(jpeg, tiffStart + 4, bigEndian);
  final ifd0Count = _readUint16(jpeg, ifd0Offset, bigEndian);

  int? gpsIfdOffset;
  for (var i = 0; i < ifd0Count; i++) {
    final entryOffset = ifd0Offset + 2 + i * 12;
    final tag = _readUint16(jpeg, entryOffset, bigEndian);
    if (tag == 0x8825) {
      gpsIfdOffset = tiffStart + _readUint32(jpeg, entryOffset + 8, bigEndian);
      break;
    }
  }
  if (gpsIfdOffset == null) {
    throw StateError('No GPS IFD pointer (tag 0x8825) found in IFD0');
  }

  final gpsCount = _readUint16(jpeg, gpsIfdOffset, bigEndian);
  for (var i = 0; i < gpsCount; i++) {
    final entryOffset = gpsIfdOffset + 2 + i * 12;
    final tag = _readUint16(jpeg, entryOffset, bigEndian);
    if (tag == gpsTag) {
      final type = _readUint16(jpeg, entryOffset + 2, bigEndian);
      final count = _readUint32(jpeg, entryOffset + 4, bigEndian);
      return _RawIfdTag(type, count);
    }
  }
  throw StateError(
    'GPS tag 0x${gpsTag.toRadixString(16)} not found in the GPS IFD',
  );
}

void main() {
  final takenAt = DateTime(2026, 8, 18, 14, 30, 5);

  group('round-trip', () {
    test('northern and eastern hemisphere survives encode/decode', () {
      final bytes = _jpegWithGeo(
        lat: 17.424791,
        lng: 78.434297,
        alt: 525.0,
        takenAt: takenAt,
      );
      final result = readGeoExif(bytes)!;

      expect(result.latitude, closeTo(17.424791, 0.0001));
      expect(result.longitude, closeTo(78.434297, 0.0001));
    });

    test('southern and western hemisphere keeps its negative sign', () {
      final bytes = _jpegWithGeo(
        lat: -33.865143,
        lng: -151.209900,
        alt: 58.0,
        takenAt: takenAt,
      );
      final result = readGeoExif(bytes)!;

      expect(
        result.latitude,
        closeTo(-33.865143, 0.0001),
        reason: 'southern latitude must be negative, not absolute',
      );
      expect(
        result.longitude,
        closeTo(-151.209900, 0.0001),
        reason: 'western longitude must be negative, not absolute',
      );
    });

    test('mixed hemispheres are not confused with each other', () {
      final bytes = _jpegWithGeo(
        lat: -33.865143,
        lng: 151.209900,
        alt: 0.0,
        takenAt: takenAt,
      );
      final result = readGeoExif(bytes)!;

      expect(result.latitude, lessThan(0));
      expect(result.longitude, greaterThan(0));
    });

    test('altitude above sea level round-trips', () {
      final bytes = _jpegWithGeo(
        lat: 17.4,
        lng: 78.4,
        alt: 525.0,
        takenAt: takenAt,
      );
      expect(readGeoExif(bytes)!.altitude, closeTo(525.0, 0.5));
    });

    test('altitude below sea level keeps its negative sign', () {
      final bytes = _jpegWithGeo(
        lat: 31.5,
        lng: 35.5,
        alt: -430.0,
        takenAt: takenAt,
      );
      expect(
        readGeoExif(bytes)!.altitude,
        closeTo(-430.0, 0.5),
        reason: 'GPSAltitudeRef 1 means below sea level',
      );
    });

    test('capture time round-trips', () {
      final bytes = _jpegWithGeo(
        lat: 17.4,
        lng: 78.4,
        alt: 0,
        takenAt: takenAt,
      );
      expect(readGeoExif(bytes)!.takenAt, takenAt);
    });

    test('writing sets orientation to normal', () {
      final image = img.Image(width: 8, height: 8);
      writeGeoExif(
        image,
        latitude: 17.4,
        longitude: 78.4,
        altitude: 0,
        takenAt: takenAt,
      );
      expect(
        image.exif.imageIfd.orientation,
        1,
        reason: 'pixels are already upright; a stale tag rotates them again',
      );
    });
  });

  group('absent or malformed input', () {
    test('returns null for an image with no GPS data', () {
      final image = img.Image(width: 8, height: 8);
      final bytes = Uint8List.fromList(img.encodeJpg(image));
      expect(readGeoExif(bytes), isNull);
    });

    test('returns null rather than throwing on non-image bytes', () {
      expect(readGeoExif(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });

    test('returns null on empty bytes', () {
      expect(readGeoExif(Uint8List(0)), isNull);
    });

    test('treats a missing latitude ref as northern rather than throwing', () {
      final image = img.Image(width: 8, height: 8);
      image.exif.gpsIfd.gpsLatitude = 17.4;
      image.exif.gpsIfd.gpsLongitude = 78.4;
      final bytes = Uint8List.fromList(img.encodeJpg(image));

      final result = readGeoExif(bytes);
      expect(result, isNotNull);
      expect(result!.latitude, greaterThan(0));
    });

    test('ref padded with a trailing NUL byte still resolves to southern '
        'hemisphere', () {
      final image = img.Image(width: 8, height: 8);
      writeGeoExif(
        image,
        latitude: -33.865143,
        longitude: 151.209900,
        altitude: 0,
        takenAt: takenAt,
      );
      final nul = String.fromCharCode(0);
      image.exif.gpsIfd.gpsLatitudeRef = 'S$nul$nul';
      final bytes = Uint8List.fromList(img.encodeJpg(image));

      final result = readGeoExif(bytes);
      expect(result, isNotNull);
      expect(
        result!.latitude,
        lessThan(0),
        reason: 'trailing NUL padding must not defeat the S/W ref check',
      );
    });
  });

  group('malformed capture time', () {
    test('month 13 yields null rather than a rolled-over date', () {
      final bytes = _jpegWithRawDate('2026:13:01 10:00:00', takenAt: takenAt);
      expect(readGeoExif(bytes)!.takenAt, isNull);
    });

    test('the all-zero "unknown date" sentinel yields null', () {
      final bytes = _jpegWithRawDate('0000:00:00 00:00:00', takenAt: takenAt);
      expect(readGeoExif(bytes)!.takenAt, isNull);
    });

    test('day 0 yields null', () {
      final bytes = _jpegWithRawDate('2026:08:00 10:00:00', takenAt: takenAt);
      expect(readGeoExif(bytes)!.takenAt, isNull);
    });

    test('hour 25 yields null', () {
      final bytes = _jpegWithRawDate('2026:08:18 25:00:00', takenAt: takenAt);
      expect(readGeoExif(bytes)!.takenAt, isNull);
    });
  });

  group('EXIF interoperability (verified independently of package:image)', () {
    test('GPSLatitude is written as RATIONAL with count 3', () {
      final bytes = _jpegWithGeo(
        lat: 17.424791,
        lng: 78.434297,
        alt: 525.0,
        takenAt: takenAt,
      );
      final tag = _readRawGpsTag(bytes, 0x0002);
      expect(
        tag.type,
        _tiffTypeRational,
        reason:
            'EXIF requires GPSLatitude to be RATIONAL, not DOUBLE -- '
            'standards-compliant readers ignore a DOUBLE-typed tag',
      );
      expect(
        tag.count,
        3,
        reason:
            'GPSLatitude must be three rationals: degrees, minutes, '
            'seconds',
      );
    });

    test('GPSLongitude is written as RATIONAL with count 3', () {
      final bytes = _jpegWithGeo(
        lat: 17.424791,
        lng: 78.434297,
        alt: 525.0,
        takenAt: takenAt,
      );
      final tag = _readRawGpsTag(bytes, 0x0004);
      expect(
        tag.type,
        _tiffTypeRational,
        reason:
            'EXIF requires GPSLongitude to be RATIONAL, not DOUBLE -- '
            'standards-compliant readers ignore a DOUBLE-typed tag',
      );
      expect(
        tag.count,
        3,
        reason:
            'GPSLongitude must be three rationals: degrees, minutes, '
            'seconds',
      );
    });

    test('round-trip accuracy is far tighter than whole-degree truncation', () {
      final bytes = _jpegWithGeo(
        lat: 17.424791,
        lng: 78.434297,
        alt: 525.0,
        takenAt: takenAt,
      );
      final result = readGeoExif(bytes)!;
      expect(
        result.latitude,
        closeTo(17.424791, 0.00002),
        reason:
            'truncating to whole degrees would be off by ~0.42, not '
            'within 0.00002',
      );
      expect(result.longitude, closeTo(78.434297, 0.00002));
    });

    test('southern and western coordinates round-trip precisely, not just '
        'in sign', () {
      final bytes = _jpegWithGeo(
        lat: -33.865143,
        lng: -151.209900,
        alt: 58.0,
        takenAt: takenAt,
      );
      final result = readGeoExif(bytes)!;
      expect(result.latitude, closeTo(-33.865143, 0.00002));
      expect(result.longitude, closeTo(-151.209900, 0.00002));
    });
  });
}
