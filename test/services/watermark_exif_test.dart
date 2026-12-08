import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:gps_camera/services/exif_service.dart';
import 'package:gps_camera/services/watermark_service.dart';

Uint8List _card() =>
    Uint8List.fromList(img.encodePng(img.Image(width: 16, height: 8)));

// A distinctive solid colour so compositing it onto the photo is directly
// observable: any pixel inside the card's destination rectangle should turn
// this exact colour, which a plain black photo could never contain.
final _cardColor = img.ColorRgb8(255, 0, 255);

Uint8List _solidCard({required int width, required int height}) {
  final card = img.Image(width: width, height: height);
  img.fill(card, color: _cardColor);
  return Uint8List.fromList(img.encodePng(card));
}

void main() {
  test('composited output carries the GPS it was given', () {
    final out = compositeWithMetadata(
      photoBytes:
          Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64))),
      cardBytes: _card(),
      latitude: -33.865143,
      longitude: 151.209900,
      altitude: 58.0,
      takenAt: DateTime(2026, 8, 18, 14, 30, 5),
    );

    final geo = readGeoExif(out)!;
    expect(geo.latitude, closeTo(-33.865143, 0.0001));
    expect(geo.longitude, closeTo(151.209900, 0.0001));
    expect(geo.takenAt, DateTime(2026, 8, 18, 14, 30, 5));
  });

  test('metadata already present in the source survives compositing', () {
    final withMake = img.Image(width: 64, height: 64);
    withMake.exif.imageIfd.make = 'TestCam';

    final out = compositeWithMetadata(
      photoBytes: Uint8List.fromList(img.encodeJpg(withMake)),
      cardBytes: _card(),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    expect(img.decodeImage(out)!.exif.imageIfd.make, 'TestCam',
        reason: 're-encoding must not discard the camera own metadata');
  });

  test('output orientation is normal so viewers do not re-rotate', () {
    final out = compositeWithMetadata(
      photoBytes:
          Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64))),
      cardBytes: _card(),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    // package:image's decodeImage bakes any EXIF orientation into pixel
    // layout and always clears the tag afterwards, so a freshly decoded
    // image can never report the literal value 1 that writeGeoExif wrote --
    // only null (tag absent) or 1 (tag present but normal) tell a viewer
    // "do not rotate". Anything else (3, 6, 8, ...) would spin the image.
    // Do not tighten this back to `== 1`; that assertion is unobservable
    // through this decoder and will fail even when the output is correct.
    final orientation = img.decodeImage(out)!.exif.imageIfd.orientation;
    expect(orientation == null || orientation == 1, isTrue,
        reason: 'null or 1 both mean "do not rotate" to a viewer; '
            'got $orientation');
  });

  test('compositing introduces no rotation of its own', () {
    final out = compositeWithMetadata(
      photoBytes: Uint8List.fromList(
          img.encodeJpg(img.Image(width: 40, height: 20))),
      cardBytes: _card(),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    // A non-square source makes an accidental 90-degree rotation observable:
    // width and height would swap. This is the property the orientation
    // test above was really reaching for.
    final decoded = img.decodeImage(out)!;
    expect(decoded.width, 40);
    expect(decoded.height, 20);
  });

  test('the card is actually composited onto the photo', () {
    // A plain black 64x64 photo can never contain the card's magenta by
    // accident, so finding it at the expected destination proves compositing
    // actually ran -- this would fail if img.compositeImage were removed,
    // unlike a width/height-only check.
    final out = compositeWithMetadata(
      photoBytes:
          Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64))),
      cardBytes: _solidCard(width: 16, height: 8),
      latitude: 17.4,
      longitude: 78.4,
      altitude: 0,
      takenAt: DateTime(2026, 8, 18),
    );

    final decoded = img.decodeImage(out)!;
    expect(decoded.width, 64);
    expect(decoded.height, 64);

    // Mirrors the destination rectangle math in compositeWithMetadata: 92%
    // width, aspect-preserved resize, 3% bottom margin, horizontal centring.
    const targetCardWidth = 58; // (64 * 0.92).toInt()
    const resizedHeight = 29; // 16:8 aspect resized to width 58
    const dstX = (64 - targetCardWidth) ~/ 2;
    const marginBottom = 1; // (64 * 0.03).toInt()
    const dstY = 64 - resizedHeight - marginBottom;

    // Lossy JPEG re-encoding (quality 95) can shift channel values by a few
    // units, so this allows slack rather than requiring an exact match.
    final samplePixel =
        decoded.getPixel(dstX + targetCardWidth ~/ 2, dstY + resizedHeight ~/ 2);
    expect(samplePixel.r.round(), closeTo(255, 5),
        reason: 'expected the card\'s magenta fill at its destination pixel');
    expect(samplePixel.g.round(), closeTo(0, 5));
    expect(samplePixel.b.round(), closeTo(255, 5));
  });
}
