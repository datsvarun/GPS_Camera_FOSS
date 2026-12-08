import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../models/geo_photo.dart';
import '../utils/serial_queue.dart';

class StorageService {
  static const String _indexFileName = 'geophotos_index.json';

  // savePhoto and deletePhoto are both read-modify-write against the same
  // index file. Now that photo captures detach their storage write into the
  // background, two captures can be in flight at once; without serializing
  // these, both could read the same list and the second write would erase
  // the first photo's record. Routing every mutation through this queue
  // ensures only one read-modify-write is in progress at a time.
  static final SerialQueue _indexQueue = SerialQueue();

  /// Get the local file path where the JSON index is stored.
  static Future<File> _getIndexFile() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$_indexFileName');
  }

  /// Load all saved GeoPhotos from the local index.
  static Future<List<GeoPhoto>> loadPhotos() async {
    try {
      final file = await _getIndexFile();
      if (!await file.exists()) {
        return [];
      }

      final jsonString = await file.readAsString();
      if (jsonString.trim().isEmpty) {
        return [];
      }

      final List<dynamic> jsonList = json.decode(jsonString);
      return jsonList.map((item) => GeoPhoto.fromMap(item)).toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp)); // Most recent first
    } catch (e) {
      // Return empty list on corruption or file errors
      return [];
    }
  }

  /// Add a new GeoPhoto to the local index.
  ///
  /// Queued so a save that is already reading/writing the index file always
  /// finishes before the next one starts.
  static Future<void> savePhoto(GeoPhoto photo) {
    return _indexQueue.run(() => _savePhoto(photo));
  }

  static Future<void> _savePhoto(GeoPhoto photo) async {
    try {
      final file = await _getIndexFile();
      final photos = await loadPhotos();

      // Add the new photo to the beginning
      photos.insert(0, photo);

      // Convert to json and save
      final jsonList = photos.map((p) => p.toMap()).toList();
      await file.writeAsString(json.encode(jsonList));
    } catch (_) {}
  }

  /// Delete a GeoPhoto by ID from the index and physically delete its image file.
  ///
  /// Queued for the same reason as [savePhoto]: it is a read-modify-write
  /// against the same index file.
  static Future<void> deletePhoto(String id) {
    return _indexQueue.run(() => _deletePhoto(id));
  }

  static Future<void> _deletePhoto(String id) async {
    try {
      final file = await _getIndexFile();
      final photos = await loadPhotos();

      // Find the photo to remove
      final index = photos.indexWhere((p) => p.id == id);
      if (index != -1) {
        final photo = photos[index];

        // Physically delete the image file from disk
        final imgFile = File(photo.imagePath);
        if (await imgFile.exists()) {
          await imgFile.delete();
        }

        // Remove from list and save updated index
        photos.removeAt(index);
        final jsonList = photos.map((p) => p.toMap()).toList();
        await file.writeAsString(json.encode(jsonList));
      }
    } catch (_) {}
  }
}
