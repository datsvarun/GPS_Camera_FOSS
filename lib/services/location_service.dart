import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';

class LocationTelemetry {
  final double latitude;
  final double longitude;
  final double altitude;
  final String address;

  LocationTelemetry({
    required this.latitude,
    required this.longitude,
    required this.altitude,
    required this.address,
  });
}

class LocationService {
  /// Check permissions and request if not granted.
  /// Returns true if permission is granted, false otherwise.
  static Future<bool> handleLocationPermission() async {
    bool serviceEnabled;
    LocationPermission permission;

    // Test if location services are enabled.
    serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return false;
    }

    permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return false;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      return false;
    }

    return true;
  }

  /// Get the current position and reverse-geocode it to a readable address.
  static Future<LocationTelemetry> getCurrentTelemetry() async {
    bool hasPermission = await handleLocationPermission();
    if (!hasPermission) {
      return LocationTelemetry(
        latitude: 0.0,
        longitude: 0.0,
        altitude: 0.0,
        address: 'Location permissions denied. Please enable them in settings.',
      );
    }

    try {
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 8),
      );

      String address = await getAddressFromCoordinates(
        position.latitude,
        position.longitude,
      );

      return LocationTelemetry(
        latitude: position.latitude,
        longitude: position.longitude,
        altitude: position.altitude,
        address: address,
      );
    } catch (e) {
      // Fallback in case of timeout or geolocator error, try last known position
      try {
        Position? position = await Geolocator.getLastKnownPosition();
        if (position != null) {
          String address = await getAddressFromCoordinates(
            position.latitude,
            position.longitude,
          );
          return LocationTelemetry(
            latitude: position.latitude,
            longitude: position.longitude,
            altitude: position.altitude,
            address: '$address (Last Known)',
          );
        }
      } catch (_) {}

      return LocationTelemetry(
        latitude: 0.0,
        longitude: 0.0,
        altitude: 0.0,
        address: 'Failed to obtain GPS lock. Ensure location services are enabled.',
      );
    }
  }

  /// Performs reverse geocoding to translate lat/lng into a detailed, readable address.
  static Future<String> getAddressFromCoordinates(double lat, double lng) async {
    try {
      List<Placemark> placemarks = await placemarkFromCoordinates(
        lat,
        lng,
      ).timeout(const Duration(seconds: 5));

      if (placemarks.isNotEmpty) {
        Placemark place = placemarks[0];
        final parts = <String>[];

        if (place.name != null && place.name!.isNotEmpty) {
          parts.add(place.name!);
        }
        if (place.street != null && 
            place.street!.isNotEmpty && 
            place.street != place.name) {
          parts.add(place.street!);
        }
        if (place.subLocality != null && place.subLocality!.isNotEmpty) {
          parts.add(place.subLocality!);
        }
        if (place.locality != null && place.locality!.isNotEmpty) {
          parts.add(place.locality!);
        }
        if (place.subAdministrativeArea != null && 
            place.subAdministrativeArea!.isNotEmpty) {
          parts.add(place.subAdministrativeArea!);
        }
        if (place.administrativeArea != null && 
            place.administrativeArea!.isNotEmpty) {
          parts.add(place.administrativeArea!);
        }
        if (place.postalCode != null && place.postalCode!.isNotEmpty) {
          parts.add(place.postalCode!);
        }
        if (place.country != null && place.country!.isNotEmpty) {
          parts.add(place.country!);
        }

        if (parts.isNotEmpty) {
          return parts.join(', ');
        }
      }
    } catch (_) {
      // Return placeholder when offline or geocoding fails
      return 'Geocoding unavailable (offline/timeout)';
    }

    return 'Unknown Location';
  }
}
