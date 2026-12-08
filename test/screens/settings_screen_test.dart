import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/screens/settings_screen.dart';
import 'package:gps_camera/services/settings_service.dart';
import 'package:gps_camera/widgets/watermark_card.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The default 800x600 test surface is shorter than the full settings
  // screen. Scrolling all the way to items near the very end can land them
  // just a few pixels past the visible edge the instant they're built,
  // because WidgetTester.scrollUntilVisible's corrective
  // Scrollable.ensureVisible() call is never followed by its own frame
  // pump. Growing the test surface well past the screen's total content
  // height sidesteps that scrollUntilVisible quirk entirely, without
  // changing how the real ListView behaves for actual users (do NOT
  // "simplify" this away by shrinking the surface back down, or by moving
  // cache/padding tweaks into the production widget).
  void growSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  // The screen's custom-pattern TextField owns its own (horizontal)
  // Scrollable via EditableText, so `find.byType(Scrollable)` is ambiguous
  // once that field is built. scrollUntilVisible needs a single target, so
  // every call below is pointed explicitly at the outer, vertically
  // scrolling ListView.
  final verticalScrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down);

  Future<OverlaySettings?> pumpAndToggle(
      WidgetTester tester, String toggleLabel) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(find.text(toggleLabel), 200,
        scrollable: verticalScrollable);
    await tester.tap(find.text(toggleLabel));
    await tester.pumpAndSettle();

    return latest;
  }

  testWidgets('renders a live preview card', (tester) async {
    growSurface(tester);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(showMiniMap: false),
        onChanged: (_) {},
      ),
    ));

    expect(find.byType(WatermarkCard), findsOneWidget);
  });

  testWidgets('toggling Show address reports the change', (tester) async {
    final latest = await pumpAndToggle(tester, 'Show address');
    expect(latest?.showAddress, isFalse);
  });

  testWidgets('toggling Save to gallery reports the change', (tester) async {
    final latest = await pumpAndToggle(tester, 'Save to gallery');
    expect(latest?.saveToGallery, isFalse);
  });

  testWidgets('rejects a custom tile url missing placeholders',
      (tester) async {
    growSurface(tester);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (_) {},
      ),
    ));

    await tester.scrollUntilVisible(find.text('Add custom tile source'), 200,
        scrollable: verticalScrollable);
    await tester.tap(find.text('Add custom tile source'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('custom-name')), 'Bad');
    await tester.enterText(
        find.byKey(const Key('custom-url')), 'https://e.com/tiles.png');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();

    expect(find.textContaining('{x}'), findsWidgets);
  });

  testWidgets('accepts a valid custom tile url and adds it to customBasemaps',
      (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(find.text('Add custom tile source'), 200,
        scrollable: verticalScrollable);
    await tester.tap(find.text('Add custom tile source'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('custom-name')), 'My Tiles');
    await tester.enterText(find.byKey(const Key('custom-url')),
        'https://example.com/{z}/{x}/{y}.png');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(latest?.customBasemaps, hasLength(1));
    expect(latest!.customBasemaps.single.name, 'My Tiles');
    expect(latest!.customBasemaps.single.urlTemplate,
        'https://example.com/{z}/{x}/{y}.png');
    expect(latest!.customBasemaps.single.isCustom, isTrue);
  });

  testWidgets('adding two custom sources back-to-back yields distinct ids',
      (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    Future<void> addSource(String name, String url) async {
      await tester.scrollUntilVisible(
          find.text('Add custom tile source'), 200,
        scrollable: verticalScrollable);
      await tester.tap(find.text('Add custom tile source'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('custom-name')), name);
      await tester.enterText(find.byKey(const Key('custom-url')), url);
      await tester.tap(find.text('ADD'));
      await tester.pumpAndSettle();
    }

    await addSource('One', 'https://example.com/1/{z}/{x}/{y}.png');
    await addSource('Two', 'https://example.com/2/{z}/{x}/{y}.png');

    expect(latest?.customBasemaps, hasLength(2));
    final ids = latest!.customBasemaps.map((b) => b.id).toSet();
    expect(ids, hasLength(2));
  });

  testWidgets(
      'Also save unwatermarked original is disabled when Save to gallery is off',
      (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(saveToGallery: false),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(
        find.text('Also save unwatermarked original'), 200,
        scrollable: verticalScrollable);

    final tile = tester.widget<SwitchListTile>(find.widgetWithText(
        SwitchListTile, 'Also save unwatermarked original'));
    expect(tile.onChanged, isNull);

    // A disabled SwitchListTile still occupies its spot in the tree, so the
    // tap resolves to a widget that simply doesn't respond to it.
    await tester.tap(find.text('Also save unwatermarked original'),
        warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(latest, isNull);
  });

  // formatDateTimeSample's fallback is what backs the on-screen "Sample:"
  // text (see _sampleFor in settings_screen.dart). The `intl` version this
  // project pins never actually throws for hand-typed pattern text (letters
  // like a/d/m/y are silently reinterpreted as format tokens rather than
  // rejected, verified by fuzzing thousands of malformed patterns), so there
  // is no real string a user could type that would exercise the catch
  // branch through the UI. Injecting a throwing formatter lets the fallback
  // logic itself be verified deterministically, asserting on the exact
  // rendered text rather than merely "no exception was thrown".
  test('formatDateTimeSample falls back to the default pattern when '
      'formatting throws', () {
    final now = DateTime(2026, 3, 4, 5, 6, 7);

    final result = formatDateTimeSample(
      'whatever the user typed',
      now,
      format: (_, _) => throw const FormatException('simulated bad pattern'),
    );

    expect(result, DateFormat(kDefaultDateTimePattern).format(now));
  });

  test('formatDateTimeSample uses the real pattern when formatting succeeds',
      () {
    final now = DateTime(2026, 3, 4, 5, 6, 7);
    expect(formatDateTimeSample('yyyy/MM/dd', now), '2026/03/04');
  });

  testWidgets(
      'typing garbage into the custom pattern field never crashes the screen',
      (tester) async {
    growSurface(tester);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (_) {},
      ),
    ));

    await tester.scrollUntilVisible(
        find.byKey(const Key('custom-pattern')), 200,
        scrollable: verticalScrollable);
    await tester.enterText(find.byKey(const Key('custom-pattern')),
        r"!@#$%^&*()''unterminated{{{");
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Sample:'), findsOneWidget);
  });

  testWidgets(
      'typing a custom pattern without submitting does not overwrite the saved one',
      (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(
        find.byKey(const Key('custom-pattern')), 200,
        scrollable: verticalScrollable);
    await tester.enterText(
        find.byKey(const Key('custom-pattern')), 'yyyy/MM/dd');
    await tester.pump();

    // Abandon the edit: no submit, no focus loss (just tear the widget
    // down), so the partially-typed text must never have been persisted.
    final saved = await SettingsService.load();
    expect(saved.dateTimePattern, kDefaultDateTimePattern);
    expect(latest, isNull);
  });

  testWidgets('submitting a custom pattern commits and persists it',
      (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(
        find.byKey(const Key('custom-pattern')), 200,
        scrollable: verticalScrollable);
    await tester.enterText(
        find.byKey(const Key('custom-pattern')), 'yyyy/MM/dd');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(latest?.dateTimePattern, 'yyyy/MM/dd');
    final saved = await SettingsService.load();
    expect(saved.dateTimePattern, 'yyyy/MM/dd');
  });

  testWidgets('persists a toggle through SettingsService', (tester) async {
    growSurface(tester);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (_) {},
      ),
    ));

    await tester.scrollUntilVisible(find.text('Show address'), 200,
        scrollable: verticalScrollable);
    await tester.tap(find.text('Show address'));
    await tester.pumpAndSettle();

    final saved = await SettingsService.load();
    expect(saved.showAddress, isFalse);
  });

  testWidgets('tapping a text colour swatch writes textColor', (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(find.text('Text colour'), 200,
        scrollable: verticalScrollable);

    final blackSwatches = find.byWidgetPredicate(
        (w) => w is CircleAvatar && w.backgroundColor == Colors.black);
    // One black swatch per colour row: background, text, border.
    expect(blackSwatches, findsNWidgets(3));

    await tester.tap(blackSwatches.at(1));
    await tester.pumpAndSettle();

    expect(latest?.textColor, Colors.black.toARGB32());
  });

  testWidgets('dragging the border width slider writes borderWidth',
      (tester) async {
    growSurface(tester);
    OverlaySettings? latest;

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        initialSettings: const OverlaySettings(),
        onChanged: (s) => latest = s,
      ),
    ));

    await tester.scrollUntilVisible(
        find.text('Border width: 3.0'), 200,
        scrollable: verticalScrollable);

    final slider = tester.widget<Slider>(find.byWidgetPredicate(
        (w) => w is Slider && w.min == 0.0 && w.max == 12.0));
    slider.onChanged!(8.0);
    await tester.pumpAndSettle();

    expect(latest?.borderWidth, 8.0);
  });
}
