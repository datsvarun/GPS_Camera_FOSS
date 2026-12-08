import 'dart:convert';

class GeoPhoto {
  final String id;
  final String imagePath;
  final double latitude;
  final double longitude;
  final double altitude;
  final String address;
  final DateTime timestamp;

  GeoPhoto({
    required this.id,
    required this.imagePath,
    required this.latitude,
    required this.longitude,
    required this.altitude,
    required this.address,
    required this.timestamp,
  });

  // Convert to Map for JSON encoding
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'imagePath': imagePath,
      'latitude': latitude,
      'longitude': longitude,
      'altitude': altitude,
      'address': address,
      'timestamp': timestamp.toIso8601String(),
    };
  }

  // Create from Map (decoding from JSON)
  factory GeoPhoto.fromMap(Map<String, dynamic> map) {
    return GeoPhoto(
      id: map['id'] ?? '',
      imagePath: map['imagePath'] ?? '',
      latitude: (map['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (map['longitude'] as num?)?.toDouble() ?? 0.0,
      altitude: (map['altitude'] as num?)?.toDouble() ?? 0.0,
      address: map['address'] ?? '',
      timestamp: map['timestamp'] != null 
          ? DateTime.parse(map['timestamp']) 
          : DateTime.now(),
    );
  }

  String toJson() => json.encode(toMap());

  factory GeoPhoto.fromJson(String source) => GeoPhoto.fromMap(json.decode(source));
}
