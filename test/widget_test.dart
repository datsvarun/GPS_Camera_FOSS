// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gps_camera/main.dart';
import 'package:gps_camera/models/overlay_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('permission gate smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(
      GPSCameraApp(settingsNotifier: ValueNotifier(const OverlaySettings())),
    );

    // Geolocator.checkPermission() hits an unmocked platform channel in the
    // test environment, so the permission check never resolves and the gate
    // stays on its loading spinner rather than reaching either the
    // onboarding screen or the camera. That is the one thing we can assert
    // here without mocking platform channels.
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
