import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/utils/coordinate_formatter.dart';

void main() {
  group('formatCoordinates - decimal', () {
    test('formats northern/eastern hemisphere to six places', () {
      expect(
        formatCoordinates(17.424791, 78.434297, CoordinateFormat.decimal),
        '17.424791, 78.434297',
      );
    });

    test('preserves negative sign for southern/western hemisphere', () {
      expect(
        formatCoordinates(-33.865143, -151.209900, CoordinateFormat.decimal),
        '-33.865143, -151.209900',
      );
    });
  });

  group('formatCoordinates - degreesMinutesSeconds', () {
    test('formats northern/eastern hemisphere with N/E suffixes', () {
      expect(
        formatCoordinates(
            17.424791, 78.434297, CoordinateFormat.degreesMinutesSeconds),
        '17°25\'29.2"N, 78°26\'03.5"E',
      );
    });

    test('uses S/W suffixes and drops the negative sign', () {
      expect(
        formatCoordinates(
            -33.865143, -151.209900, CoordinateFormat.degreesMinutesSeconds),
        '33°51\'54.5"S, 151°12\'35.6"W',
      );
    });

    test('handles the equator and prime meridian as N/E', () {
      expect(
        formatCoordinates(0, 0, CoordinateFormat.degreesMinutesSeconds),
        '0°00\'00.0"N, 0°00\'00.0"E',
      );
    });
  });

  group('formatCoordinates - degreesDecimalMinutes', () {
    test('formats with three decimal places of minutes', () {
      expect(
        formatCoordinates(
            17.424791, 78.434297, CoordinateFormat.degreesDecimalMinutes),
        '17°25.487\'N, 78°26.058\'E',
      );
    });

    test('uses S/W suffixes for negative values', () {
      expect(
        formatCoordinates(
            -33.865143, -151.209900, CoordinateFormat.degreesDecimalMinutes),
        '33°51.909\'S, 151°12.594\'W',
      );
    });
  });

  group('rounding carry', () {
    test('does not emit 60 seconds when rounding carries', () {
      // 1.9999999 deg -> 59'59.99964" which rounds to 60.0 naively.
      final result =
          formatCoordinates(1.9999999, 0, CoordinateFormat.degreesMinutesSeconds);
      expect(result, isNot(contains('60.0"')));
      expect(result, startsWith('2°00\'00.0"N'));
    });

    test('does not emit 60 minutes in DDM when rounding carries', () {
      // 1.9999999 deg -> 59.999994' which rounds to 60.000 naively.
      final result = formatCoordinates(
          1.9999999, 0, CoordinateFormat.degreesDecimalMinutes);
      expect(result, '2°00.000\'N, 0°00.000\'E');
      expect(result, isNot(contains('60.000')));
    });
  });

  test('every format has a non-empty label', () {
    for (final format in CoordinateFormat.values) {
      expect(format.label, isNotEmpty);
    }
  });
}
