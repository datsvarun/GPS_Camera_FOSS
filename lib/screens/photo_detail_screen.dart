import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:intl/intl.dart';
import '../models/geo_photo.dart';
import '../models/overlay_settings.dart';
import '../services/storage_service.dart';
import '../widgets/basemap_tile_layer.dart';

class PhotoDetailScreen extends StatelessWidget {
  final GeoPhoto photo;
  final OverlaySettings settings;

  const PhotoDetailScreen({
    super.key,
    required this.photo,
    required this.settings,
  });

  Future<void> _deletePhoto(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Delete Geotagged Photo?'),
          content: const Text(
            'This will permanently delete this image and its georeferenced coordinates from disk.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('DELETE', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      await StorageService.deletePhoto(photo.id);
      if (context.mounted) {
        Navigator.of(context).pop(); // Go back to Gallery
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final formattedDate = DateFormat('EEEE, MMMM d, yyyy - hh:mm a').format(photo.timestamp);
    final latStr = photo.latitude.toStringAsFixed(6);
    final lngStr = photo.longitude.toStringAsFixed(6);
    final altStr = '${photo.altitude.toStringAsFixed(1)} m';
    final basemap =
        resolveBasemap(settings.basemapId, settings.customBasemaps);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        title: const Text(
          'Geotag Details',
          style: TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.bold,
          ),
        ),
        iconTheme: const IconThemeData(color: Colors.black),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            tooltip: 'Delete Photo',
            onPressed: () => _deletePhoto(context),
          ),
        ],
      ),
      body: Column(
        children: [
          // Top Half: Pinch-to-zoom Image Preview
          Expanded(
            flex: 11,
            child: Container(
              color: Colors.grey[100],
              child: Stack(
                alignment: Alignment.center,
                children: [
                  InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 4.0,
                    child: Image.file(
                      File(photo.imagePath),
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) {
                        return const Center(
                          child: Icon(Icons.broken_image, size: 64, color: Colors.grey),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.pinch, color: Colors.white, size: 14),
                          SizedBox(width: 4),
                          Text(
                            'Pinch to Zoom',
                            style: TextStyle(color: Colors.white, fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const Divider(height: 1, thickness: 1),

          // Bottom Half: Telemetry Details & Interactive Map
          Expanded(
            flex: 10,
            child: Row(
              children: [
                // Detailed Map (Takes 60% of bottom half)
                Expanded(
                  flex: 6,
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        right: BorderSide(color: Colors.grey[300]!, width: 1),
                      ),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: FlutterMap(
                            options: MapOptions(
                              initialCenter:
                                  LatLng(photo.latitude, photo.longitude),
                              initialZoom: 15.0,
                              interactionOptions: const InteractionOptions(
                                flags: InteractiveFlag.all,
                              ),
                            ),
                            children: [
                              buildBasemapTileLayer(basemap),
                              MarkerLayer(
                                markers: [
                                  Marker(
                                    point: LatLng(photo.latitude, photo.longitude),
                                    width: 40,
                                    height: 40,
                                    child: const Icon(
                                      Icons.location_on,
                                      color: Colors.red,
                                      size: 36,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        // Attribution: a licensing requirement for the map
                        // sources (OpenStreetMap, EOX, etc), not decoration.
                        Container(
                          width: double.infinity,
                          color: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6.0, vertical: 2.0),
                          child: RichText(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            text: TextSpan(
                              text: basemap.attribution,
                              style: TextStyle(
                                fontSize: 9,
                                color: Colors.grey[600],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Telemetry Details Card (Takes 40% of bottom half)
                Expanded(
                  flex: 4,
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.satellite_alt, size: 16, color: Colors.indigo),
                            SizedBox(width: 6),
                            Text(
                              'GPS Telemetry',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.indigo,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        // Date/Time
                        Text(
                          'TIMESTAMP',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: Colors.grey[600]),
                        ),
                        Text(
                          formattedDate,
                          style: const TextStyle(fontSize: 11, color: Colors.black87, height: 1.2),
                        ),
                        const SizedBox(height: 10),
                        // Coordinates
                        Text(
                          'COORDINATES',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: Colors.grey[600]),
                        ),
                        SelectableText(
                          '$latStr\n$lngStr',
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        // Altitude
                        Text(
                          'ALTITUDE',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: Colors.grey[600]),
                        ),
                        Text(
                          altStr,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black),
                        ),
                        const SizedBox(height: 10),
                        // Full Geocoded Address
                        Text(
                          'ADDRESS',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: Colors.grey[600]),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            child: SelectableText(
                              photo.address,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.black87,
                                height: 1.2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
