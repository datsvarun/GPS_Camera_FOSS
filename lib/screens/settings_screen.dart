import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/basemap.dart';
import '../models/overlay_settings.dart';
import '../services/settings_service.dart';
import '../utils/coordinate_formatter.dart';
import '../widgets/watermark_card.dart';

/// The full overlay/storage configuration screen.
///
/// Holds a working copy of [OverlaySettings]; every edit is applied to that
/// copy, reported to [onChanged] so the live camera preview updates, and
/// persisted through [SettingsService.save] so the choice survives a
/// restart.
class SettingsScreen extends StatefulWidget {
  final OverlaySettings initialSettings;
  final ValueChanged<OverlaySettings> onChanged;

  const SettingsScreen({
    super.key,
    required this.initialSettings,
    required this.onChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

const List<Color> _kPresetColors = [
  Colors.white,
  Colors.black,
  Colors.red,
  Colors.orange,
  Colors.yellow,
  Colors.green,
  Colors.blue,
  Colors.indigo,
  Colors.purple,
  Colors.grey,
];

const List<String> _kDateTimePresets = [
  'dd/MM/yyyy HH:mm',
  'MM/dd/yyyy hh:mm a',
  'yyyy-MM-dd HH:mm:ss',
  'EEE, d MMM yyyy HH:mm',
];

/// Formats [now] with [pattern], falling back to [kDefaultDateTimePattern]
/// if formatting throws, so a user-supplied pattern can never crash the
/// preview.
///
/// [format] defaults to real `intl` formatting and exists purely so a test
/// can inject a formatter that throws: the `intl` version this project
/// pins never actually throws for hand-typed pattern text (verified by
/// fuzzing thousands of malformed patterns), so there is no real string
/// that exercises the fallback branch through the UI. Injecting a throwing
/// formatter lets the fallback logic itself be verified deterministically.
@visibleForTesting
String formatDateTimeSample(
  String pattern,
  DateTime now, {
  String Function(String pattern, DateTime now) format = _formatWithIntl,
}) {
  try {
    return format(pattern, now);
  } catch (_) {
    return DateFormat(kDefaultDateTimePattern).format(now);
  }
}

String _formatWithIntl(String pattern, DateTime now) =>
    DateFormat(pattern).format(now);

class _SettingsScreenState extends State<SettingsScreen> {
  late OverlaySettings _settings;
  late TextEditingController _patternController;
  late FocusNode _patternFocusNode;

  // Guarantees a unique id even if two custom sources are added within the
  // same millisecond, which would otherwise hand
  // DropdownButtonFormField<String> two items sharing a value and crash.
  int _nextCustomBasemapSeq = 0;

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    _patternController = TextEditingController(text: _settings.dateTimePattern);
    _patternFocusNode = FocusNode();
    // Discrete controls (switches, sliders, swatches, dropdowns) persist the
    // instant they're touched, since each tap is a deliberate, atomic
    // choice. Free-text pattern entry is different: persisting on every
    // keystroke would overwrite a perfectly good saved pattern the moment a
    // user starts retyping it, even if they never finish or back out of the
    // edit. So this field only commits when the user is done editing
    // (submits or moves focus elsewhere); the live sample below still
    // updates on every keystroke so typing still gets feedback.
    _patternFocusNode.addListener(() {
      if (!_patternFocusNode.hasFocus) {
        _commitPattern(_patternController.text);
      }
    });
  }

  @override
  void dispose() {
    _patternController.dispose();
    _patternFocusNode.dispose();
    super.dispose();
  }

  /// Applies [apply] to the working settings, updates local state, notifies
  /// the caller so the live preview reflects the change, and persists it so
  /// the choice survives a restart.
  void _update(OverlaySettings Function(OverlaySettings current) apply) {
    final updated = apply(_settings);
    setState(() => _settings = updated);
    widget.onChanged(updated);
    SettingsService.save(updated);
  }

  void _commitPattern(String value) {
    if (value == _settings.dateTimePattern) return;
    _update((s) => s.copyWith(dateTimePattern: value));
  }

  String _sampleFor(String pattern) => formatDateTimeSample(
        pattern,
        DateTime.now(),
      );

  void _showAddCustomSourceDialog() {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    String? errorText;

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Add custom tile source'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const Key('custom-name'),
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Name'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('custom-url'),
                    controller: urlController,
                    decoration: const InputDecoration(
                      labelText: 'Tile URL template',
                      hintText: 'https://.../{z}/{x}/{y}.png',
                    ),
                  ),
                  if (errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8.0),
                      child: Text(
                        errorText!,
                        style: const TextStyle(color: Colors.red, fontSize: 12),
                      ),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('CANCEL'),
                ),
                TextButton(
                  onPressed: () {
                    final url = urlController.text.trim();
                    if (!isValidTileUrl(url)) {
                      setDialogState(() {
                        errorText =
                            'Must contain {x}, {y} and {z}, and start with http:// or https://';
                      });
                      return;
                    }
                    final name = nameController.text.trim().isEmpty
                        ? 'Custom source'
                        : nameController.text.trim();
                    final newBasemap = Basemap(
                      id: 'custom-${DateTime.now().millisecondsSinceEpoch}-'
                          '${_nextCustomBasemapSeq++}',
                      name: name,
                      category: 'Custom',
                      urlTemplate: url,
                      attribution: 'Custom source',
                      isCustom: true,
                    );
                    Navigator.of(dialogContext).pop();
                    _update((s) => s.copyWith(
                          customBasemaps: [...s.customBasemaps, newBasemap],
                        ));
                  },
                  child: const Text('ADD'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _removeCustomBasemap(Basemap basemap) {
    final remaining =
        _settings.customBasemaps.where((b) => b.id != basemap.id).toList();
    _update((s) => s.copyWith(
          customBasemaps: remaining,
          basemapId:
              s.basemapId == basemap.id ? kDefaultBasemapId : s.basemapId,
        ));
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 24.0, bottom: 8.0),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          fontFamily: 'Roboto',
        ),
      ),
    );
  }

  Widget _colorSwatchRow(int currentArgb, ValueChanged<int> onSelect) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: _kPresetColors.map((color) {
        final argb = color.toARGB32();
        final selected = argb == currentArgb;
        return GestureDetector(
          onTap: () => onSelect(argb),
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.blueAccent : Colors.grey.shade300,
                width: selected ? 3 : 1,
              ),
            ),
            child: CircleAvatar(radius: 14, backgroundColor: color),
          ),
        );
      }).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allBasemaps = [...kBuiltInBasemaps, ..._settings.customBasemaps];
    final previewWidth = MediaQuery.of(context).size.width - 32.0;

    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        title: const Text(
          'Settings',
          style: TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.bold,
            fontFamily: 'Roboto',
          ),
        ),
        iconTheme: const IconThemeData(color: Colors.black),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // 1. Live preview
          Center(
            child: WatermarkCard(
              latitude: 17.424791,
              longitude: 78.434297,
              address: '117, Banjara Hills, Hyderabad, Telangana, 500034, India',
              timestamp: DateTime.now(),
              settings: _settings,
              width: previewWidth,
            ),
          ),

          // 2. Basemap
          _sectionTitle('Basemap'),
          DropdownButtonFormField<String>(
            initialValue: _settings.basemapId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Basemap'),
            items: allBasemaps
                .map((b) => DropdownMenuItem(
                      value: b.id,
                      child: Text(
                        '${b.name} (${b.category})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ))
                .toList(),
            onChanged: (id) {
              if (id != null) _update((s) => s.copyWith(basemapId: id));
            },
          ),
          if (_settings.customBasemaps.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final basemap in _settings.customBasemaps)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(basemap.name),
                subtitle: Text(basemap.urlTemplate,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () => _removeCustomBasemap(basemap),
                ),
              ),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _showAddCustomSourceDialog,
              child: const Text('Add custom tile source'),
            ),
          ),

          // 3. Overlay content
          _sectionTitle('Overlay content'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show mini-map'),
            value: _settings.showMiniMap,
            onChanged: (v) => _update((s) => s.copyWith(showMiniMap: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show address'),
            value: _settings.showAddress,
            onChanged: (v) => _update((s) => s.copyWith(showAddress: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show coordinates'),
            value: _settings.showCoordinates,
            onChanged: (v) => _update((s) => s.copyWith(showCoordinates: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show date/time'),
            value: _settings.showDateTime,
            onChanged: (v) => _update((s) => s.copyWith(showDateTime: v)),
          ),

          // 4. Overlay style
          _sectionTitle('Overlay style'),
          const Text('Background colour'),
          const SizedBox(height: 8),
          _colorSwatchRow(
            _settings.backgroundColor,
            (argb) => _update((s) => s.copyWith(backgroundColor: argb)),
          ),
          const SizedBox(height: 16),
          const Text('Text colour'),
          const SizedBox(height: 8),
          _colorSwatchRow(
            _settings.textColor,
            (argb) => _update((s) => s.copyWith(textColor: argb)),
          ),
          const SizedBox(height: 16),
          const Text('Border colour'),
          const SizedBox(height: 8),
          _colorSwatchRow(
            _settings.borderColor,
            (argb) => _update((s) => s.copyWith(borderColor: argb)),
          ),
          const SizedBox(height: 8),
          Text(
              'Background opacity: ${_settings.backgroundOpacity.toStringAsFixed(2)}'),
          Slider(
            value: _settings.backgroundOpacity,
            min: 0.0,
            max: 1.0,
            label: _settings.backgroundOpacity.toStringAsFixed(2),
            onChanged: (v) =>
                _update((s) => s.copyWith(backgroundOpacity: v)),
          ),
          Text('Border width: ${_settings.borderWidth.toStringAsFixed(1)}'),
          Slider(
            value: _settings.borderWidth,
            min: 0.0,
            max: 12.0,
            label: _settings.borderWidth.toStringAsFixed(1),
            onChanged: (v) => _update((s) => s.copyWith(borderWidth: v)),
          ),
          Text('Font scale: ${_settings.fontScale.toStringAsFixed(2)}'),
          Slider(
            value: _settings.fontScale,
            min: 0.5,
            max: 3.0,
            label: _settings.fontScale.toStringAsFixed(2),
            onChanged: (v) => _update((s) => s.copyWith(fontScale: v)),
          ),

          // 5. Formats
          _sectionTitle('Formats'),
          DropdownButtonFormField<CoordinateFormat>(
            initialValue: _settings.coordinateFormat,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Coordinate format'),
            items: CoordinateFormat.values
                .map((format) => DropdownMenuItem(
                      value: format,
                      child: Text(
                        '${format.label} (${format.example})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ))
                .toList(),
            onChanged: (format) {
              if (format != null) {
                _update((s) => s.copyWith(coordinateFormat: format));
              }
            },
          ),
          const SizedBox(height: 16),
          const Text('Date/time pattern'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _kDateTimePresets.map((preset) {
              final selected = _settings.dateTimePattern == preset;
              return ChoiceChip(
                label: Text(preset),
                selected: selected,
                onSelected: (_) {
                  _patternController.text = preset;
                  _update((s) => s.copyWith(dateTimePattern: preset));
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('custom-pattern'),
            controller: _patternController,
            focusNode: _patternFocusNode,
            decoration: const InputDecoration(
              labelText: 'Custom pattern',
              hintText: 'e.g. dd/MM/yyyy HH:mm',
            ),
            // Live feedback only: the sample below tracks every keystroke via
            // the controller listener, but the setting itself is only
            // committed by _commitPattern on submit or focus loss (see
            // initState), so an abandoned edit never overwrites a working
            // saved pattern.
            onSubmitted: _commitPattern,
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _patternController,
            builder: (context, value, _) =>
                Text('Sample: ${_sampleFor(value.text)}'),
          ),

          // 6. Storage
          _sectionTitle('Storage'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Save to gallery'),
            value: _settings.saveToGallery,
            onChanged: (v) => _update((s) => s.copyWith(saveToGallery: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Also save unwatermarked original'),
            value: _settings.saveOriginalToGallery,
            onChanged: _settings.saveToGallery
                ? (v) => _update((s) => s.copyWith(saveOriginalToGallery: v))
                : null,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
