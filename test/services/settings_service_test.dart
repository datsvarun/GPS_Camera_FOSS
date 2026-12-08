import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/basemap.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('load returns defaults when nothing has been saved', () async {
    final settings = await SettingsService.load();
    expect(settings.basemapId, kDefaultBasemapId);
  });

  test('save then load round-trips the settings', () async {
    const original = OverlaySettings(
      basemapId: 'carto-dark',
      showAddress: false,
      fontScale: 1.75,
    );

    await SettingsService.save(original);
    final restored = await SettingsService.load();

    expect(restored.basemapId, 'carto-dark');
    expect(restored.showAddress, isFalse);
    expect(restored.fontScale, 1.75);
  });

  test('load returns defaults when the stored value is corrupt', () async {
    SharedPreferences.setMockInitialValues({
      'overlay_settings': '{ this is not json',
    });

    final settings = await SettingsService.load();
    expect(settings.basemapId, kDefaultBasemapId);
  });
}
