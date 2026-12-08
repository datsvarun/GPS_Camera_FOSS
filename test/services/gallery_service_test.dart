import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/services/gallery_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'com.antigravity.gpscamera.gps_camera/media_store',
  );

  void setHandler(
    Future<Object?> Function(MethodCall call) handler,
  ) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('invokes saveImageToGallery with the path and album', () async {
    MethodCall? captured;
    setHandler((call) async {
      captured = call;
      return true;
    });

    await GalleryService.saveImage('/tmp/photo.jpg');

    expect(captured, isNotNull);
    expect(captured!.method, 'saveImageToGallery');
    expect(captured!.arguments, <String, String>{
      'path': '/tmp/photo.jpg',
      'album': 'GPS Camera',
    });
  });

  test('returns true when the handler reports success', () async {
    setHandler((call) async => true);

    final result = await GalleryService.saveImage('/tmp/photo.jpg');

    expect(result, isTrue);
  });

  test('returns false when the handler reports failure', () async {
    setHandler((call) async => false);

    final result = await GalleryService.saveImage('/tmp/photo.jpg');

    expect(result, isFalse);
  });

  test('returns false rather than throwing on a PlatformException',
      () async {
    setHandler((call) async {
      throw PlatformException(code: 'INSERT_FAILED', message: 'boom');
    });

    final result = await GalleryService.saveImage('/tmp/photo.jpg');

    expect(result, isFalse);
  });

  test('returns false when the handler returns null', () async {
    setHandler((call) async => null);

    final result = await GalleryService.saveImage('/tmp/photo.jpg');

    expect(result, isFalse);
  });

  test('returns false when the handler returns an unexpected type',
      () async {
    setHandler((call) async => 'not a bool');

    final result = await GalleryService.saveImage('/tmp/photo.jpg');

    expect(result, isFalse);
  });
}
