import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'exif_service.dart';

/// The CPU-bound half of watermarking, run on a background isolate.
///
/// Top-level and pure: it touches no platform channels and captures nothing,
/// which is what makes it safe to hand to [Isolate.run].
Uint8List compositeWithMetadata({
  required Uint8List photoBytes,
  required Uint8List cardBytes,
  required double latitude,
  required double longitude,
  required double altitude,
  required DateTime takenAt,
}) {
  final baseImage = img.decodeImage(photoBytes);
  if (baseImage == null) {
    throw Exception('Failed to decode camera photo.');
  }

  final overlayCard = img.decodePng(cardBytes);
  if (overlayCard == null) {
    throw Exception('Failed to decode overlay card PNG.');
  }

  // Captured before compositing. Image.exif returns the same ExifData
  // instance, not a snapshot, so the camera's own metadata (make, model,
  // exposure, etc.) already survives decode -> composite -> encode without
  // this: compositeImage never touches exif, and encodeJpg writes back
  // whatever baseImage.exif points to. This local is defensive belt-and-
  // braces against a future library version returning a clone instead.
  final sourceExif = baseImage.exif;

  // Span 92% of the photo width, matching the viewfinder proportions.
  final targetCardWidth = (baseImage.width * 0.92).toInt();
  final resizedOverlay = img.copyResize(
    overlayCard,
    width: targetCardWidth,
    interpolation: img.Interpolation.cubic,
  );

  final dstX = (baseImage.width - resizedOverlay.width) ~/ 2;
  final marginBottom = (baseImage.height * 0.03).toInt();
  final dstY = baseImage.height - resizedOverlay.height - marginBottom;

  img.compositeImage(baseImage, resizedOverlay, dstX: dstX, dstY: dstY);

  // Re-assigning here is a no-op today (sourceExif already aliases
  // baseImage.exif), kept only as defensive belt-and-braces per above. The
  // output's correct orientation does not depend on this line or its
  // position relative to writeGeoExif below: writeGeoExif unconditionally
  // sets orientation to 1 as its last step, so that value wins regardless of
  // ordering.
  baseImage.exif = sourceExif;
  writeGeoExif(
    baseImage,
    latitude: latitude,
    longitude: longitude,
    altitude: altitude,
    takenAt: takenAt,
  );

  return Uint8List.fromList(img.encodeJpg(baseImage, quality: 95));
}

class WatermarkService {
  /// Composites the overlay card onto the captured photo and stores the
  /// result in the app's documents directory.
  ///
  /// The pixel work runs on a background isolate so the UI keeps rendering;
  /// doing it inline froze the app for seconds on full-resolution captures.
  ///
  /// Returns the saved path, plus the path of an unwatermarked copy when
  /// [keepOriginal] is set. On failure it falls back to the untouched camera
  /// file rather than losing the capture.
  static Future<({String watermarkedPath, String? originalPath})>
      applyWatermark({
    required String basePhotoPath,
    required Uint8List cardPngBytes,
    bool keepOriginal = false,
    required double latitude,
    required double longitude,
    required double altitude,
    required DateTime takenAt,
  }) async {
    // Tracked outside the try so the catch block knows whether a copy was
    // actually created on disk and needs cleaning up.
    String? originalPath;
    try {
      final photoFile = File(basePhotoPath);
      if (!await photoFile.exists()) {
        throw Exception('Source camera photo does not exist.');
      }
      final photoBytes = await photoFile.readAsBytes();

      // Platform channel: must run here, not inside the isolate.
      final directory = await getApplicationDocumentsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      // Preserve the untouched capture before the temp file is cleaned up.
      if (keepOriginal) {
        originalPath = '${directory.path}/original_$timestamp.jpg';
        await photoFile.copy(originalPath);
      }

      final watermarkedBytes = await Isolate.run(
        () => compositeWithMetadata(
          photoBytes: photoBytes,
          cardBytes: cardPngBytes,
          latitude: latitude,
          longitude: longitude,
          altitude: altitude,
          takenAt: takenAt,
        ),
      );

      final finalPath = '${directory.path}/geophoto_$timestamp.jpg';
      await File(finalPath).writeAsBytes(watermarkedBytes);

      // Reclaim the camera's temporary file.
      try {
        if (await photoFile.exists()) {
          await photoFile.delete();
        }
      } catch (_) {}

      return (watermarkedPath: finalPath, originalPath: originalPath);
    } catch (_) {
      // A copy of the original may already have been written to disk before
      // the failure. Remove it so it doesn't linger as an orphaned file, and
      // so the returned record doesn't claim an original was kept when it
      // was not. Best-effort: a cleanup failure must not mask the original
      // error or escape applyWatermark.
      if (originalPath != null) {
        try {
          final orphan = File(originalPath);
          if (await orphan.exists()) {
            await orphan.delete();
          }
        } catch (_) {}
      }
      // Keep the unmodified photo rather than losing the user's capture.
      return (watermarkedPath: basePhotoPath, originalPath: null);
    }
  }
}
