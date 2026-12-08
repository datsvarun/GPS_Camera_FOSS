import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/models/overlay_settings.dart';
import 'package:gps_camera/utils/coordinate_formatter.dart';
import 'package:gps_camera/widgets/watermark_card.dart';

Widget _wrap(Widget child) =>
    MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  const address = '117, Banjara Hills, Hyderabad';
  final timestamp = DateTime(2026, 8, 17, 14, 17);

  testWidgets('shows address, coordinates and timestamp by default',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(showMiniMap: false),
      width: 340,
    )));

    expect(find.text(address), findsOneWidget);
    expect(find.text('17.424791, 78.434297'), findsOneWidget);
    expect(find.text('17/08/2026 14:17'), findsOneWidget);
  });

  testWidgets('hides the address when the toggle is off', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(showMiniMap: false, showAddress: false),
      width: 340,
    )));

    expect(find.text(address), findsNothing);
    expect(find.text('17.424791, 78.434297'), findsOneWidget);
  });

  testWidgets('hides the timestamp when the toggle is off', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(showMiniMap: false, showDateTime: false),
      width: 340,
    )));

    expect(find.text('17/08/2026 14:17'), findsNothing);
  });

  testWidgets('honours the selected coordinate format', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        coordinateFormat: CoordinateFormat.degreesMinutesSeconds,
      ),
      width: 340,
    )));

    expect(find.text('17°25\'29.2"N, 78°26\'03.5"E'), findsOneWidget);
  });

  testWidgets('honours a custom date pattern', (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        dateTimePattern: 'yyyy-MM-dd',
      ),
      width: 340,
    )));

    expect(find.text('2026-08-17'), findsOneWidget);
  });

  testWidgets('falls back to the default pattern when the pattern is invalid',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        dateTimePattern: 'qqqq####invalid',
      ),
      width: 340,
    )));

    // Must render something rather than throwing.
    expect(find.byType(WatermarkCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders without error when every element is hidden',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: address,
      timestamp: timestamp,
      settings: const OverlaySettings(
        showMiniMap: false,
        showAddress: false,
        showCoordinates: false,
        showDateTime: false,
      ),
      width: 340,
    )));

    expect(tester.takeException(), isNull);
  });

  // A divider must appear only *between* two visible rows: never leading,
  // trailing, or doubled. With 3 independently-toggleable rows, the
  // expected count is simply (number of visible rows - 1), floored at 0.
  final dividerCombinations = <(bool, bool, bool, int)>[
    (true, true, true, 2),
    (true, true, false, 1),
    (true, false, true, 1),
    (false, true, true, 1),
    (true, false, false, 0),
    (false, true, false, 0),
    (false, false, true, 0),
    (false, false, false, 0),
  ];

  for (final (showAddress, showCoordinates, showDateTime, expectedDividers)
      in dividerCombinations) {
    testWidgets(
        'renders $expectedDividers divider(s) when showAddress=$showAddress, '
        'showCoordinates=$showCoordinates, showDateTime=$showDateTime',
        (tester) async {
      await tester.pumpWidget(_wrap(WatermarkCard(
        latitude: 17.424791,
        longitude: 78.434297,
        address: address,
        timestamp: timestamp,
        settings: OverlaySettings(
          showMiniMap: false,
          showAddress: showAddress,
          showCoordinates: showCoordinates,
          showDateTime: showDateTime,
        ),
        width: 340,
      )));

      expect(find.byType(WatermarkCardDivider), findsNWidgets(expectedDividers));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('suppresses the coordinates row when there is no location',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 0,
      longitude: 0,
      address: 'Location not available',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: false,
      width: 340,
    )));

    expect(find.text('Location not available'), findsOneWidget);
    expect(find.textContaining('0.000000'), findsNothing,
        reason: '0,0 is a real place in the Gulf of Guinea');
  });

  testWidgets('still shows coordinates when a location is present',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 17.424791,
      longitude: 78.434297,
      address: 'Hyderabad',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      width: 340,
    )));

    expect(find.text('17.424791, 78.434297'), findsOneWidget);
  });

  testWidgets('no-location card joins its remaining rows with one divider',
      (tester) async {
    await tester.pumpWidget(_wrap(WatermarkCard(
      latitude: 0,
      longitude: 0,
      address: 'Location not available',
      timestamp: DateTime(2026, 8, 18, 14, 17),
      settings: const OverlaySettings(showMiniMap: false),
      hasLocation: false,
      width: 340,
    )));

    // address + date/time visible, coordinates suppressed -> exactly one divider
    expect(find.byType(WatermarkCardDivider), findsOneWidget);
  });
}
