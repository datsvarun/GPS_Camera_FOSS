import 'package:shared_preferences/shared_preferences.dart';

import '../models/overlay_settings.dart';

/// Persists [OverlaySettings] as a single JSON blob.
///
/// One key rather than one key per field, so adding a setting never needs a
/// migration: absent keys already fall back to their defaults.
class SettingsService {
  static const String _key = 'overlay_settings';

  static Future<OverlaySettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_key);
      if (stored == null || stored.isEmpty) return const OverlaySettings();
      return OverlaySettings.fromJson(stored);
    } catch (_) {
      return const OverlaySettings();
    }
  }

  static Future<void> save(OverlaySettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, settings.toJson());
  }
}
