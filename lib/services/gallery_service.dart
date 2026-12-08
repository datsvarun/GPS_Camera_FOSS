import 'dart:developer' as developer;

import 'package:flutter/services.dart';

/// Writes finished photos into the device's shared gallery.
///
/// This talks directly to a native MediaStore implementation over a
/// platform channel rather than using the `gal` package, because `gal`
/// hardcodes `Environment.DIRECTORY_PICTURES` with no way to redirect it.
/// Photos need to land in `DCIM/<album>` instead, since that's the
/// directory gallery apps treat as the camera roll.
///
/// On Android 10+ the native side goes through MediaStore, which needs no
/// runtime permission. Failures are reported rather than thrown: a photo is
/// already safely stored in the app's own directory by this point, so a
/// gallery write failing must never lose the capture.
class GalleryService {
  static const String _album = 'GPS Camera';

  static const MethodChannel _channel = MethodChannel(
    'com.antigravity.gpscamera.gps_camera/media_store',
  );

  static Future<bool> saveImage(String path) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'saveImageToGallery',
        <String, String>{
          'path': path,
          'album': _album,
        },
      );
      if (result != true) {
        developer.log(
          'Gallery save returned unexpected result: $result',
          name: 'GalleryService',
        );
        return false;
      }
      return true;
    } on PlatformException catch (e) {
      developer.log(
        'Gallery save failed: ${e.code} - ${e.message}',
        name: 'GalleryService',
      );
      return false;
    } catch (e) {
      developer.log(
        'Gallery save failed with unexpected error: $e',
        name: 'GalleryService',
      );
      return false;
    }
  }
}
