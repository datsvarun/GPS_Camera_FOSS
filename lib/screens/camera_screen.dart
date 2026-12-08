import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:camera/camera.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import '../models/geo_photo.dart';
import '../models/overlay_settings.dart';
import '../services/gallery_service.dart';
import '../services/location_service.dart';
import '../services/storage_service.dart';
import '../services/watermark_service.dart';
import '../widgets/watermark_card.dart';
import 'gallery_screen.dart';
import 'settings_screen.dart';

class CameraScreen extends StatefulWidget {
  final OverlaySettings settings;
  final ValueChanged<OverlaySettings> onSettingsChanged;

  const CameraScreen({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isCapturing = false;

  // Number of Phase B (compositing/storage/gallery) jobs currently running
  // in the background. Purely informational - it drives the small top-bar
  // indicator and never gates the shutter.
  int _backgroundJobCount = 0;

  // Set for the duration of a capture so the on-screen card and the burned-in
  // snapshot show exactly the same instant. Null otherwise, so the viewfinder
  // shows live time the rest of the time.
  DateTime? _captureTimestamp;

  // GPS & Geocoding State
  double _latitude = 0.0;
  double _longitude = 0.0;
  double _altitude = 0.0;
  String _address = 'Acquiring GPS Satellite Connection...';
  
  StreamSubscription<Position>? _positionSubscription;
  final GlobalKey _cardBoundaryKey = GlobalKey();
  final Uuid _uuid = const Uuid();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
    _startLocationService();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraController?.dispose();
    _positionSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final CameraController? cameraController = _cameraController;

    // App state changed (e.g. backgrounded)
    if (cameraController == null || !cameraController.value.isInitialized) {
      return;
    }

    if (state == AppLifecycleState.inactive) {
      cameraController.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _initializeCamera();
    }
  }

  /// Initialize the camera controller
  Future<void> _initializeCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _address = 'No cameras available on this device.';
        });
        return;
      }

      await _setupCameraController();
    } catch (e) {
      _showErrorSnackBar('Camera Error: Failed to initialize camera hardware.');
    }
  }

  Future<void> _setupCameraController() async {
    if (_cameraController != null) {
      await _cameraController!.dispose();
    }

    final controller = CameraController(
      _cameras[_selectedCameraIndex],
      ResolutionPreset.high,
      enableAudio: false, // We don't record audio, avoiding micro-permission prompt
    );

    _cameraController = controller;

    try {
      await controller.initialize();
      if (mounted) {
        setState(() {
          _isCameraInitialized = true;
        });
      }
    } catch (e) {
      if (mounted) {
        _showErrorSnackBar('Camera Error: Permission or hardware locked.');
      }
    }
  }

  /// Start real-time GPS telemetry updates
  Future<void> _startLocationService() async {
    // 1. Check and request location permissions
    final hasPermission = await LocationService.handleLocationPermission();
    if (!hasPermission) {
      if (mounted) {
        setState(() {
          _address = 'GPS Permission Denied. Please enable location permissions in Android Settings.';
        });
      }
      return;
    }

    // 2. Fetch initial quick location
    _fetchQuickLocation();

    // 3. Listen for coordinates changes (updates every 5 meters)
    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen((Position position) async {
      if (mounted) {
        // Reverse-geocode address on coordinates shift
        final detailedAddress = await LocationService.getAddressFromCoordinates(
          position.latitude,
          position.longitude,
        );

        if (mounted) {
          setState(() {
            _latitude = position.latitude;
            _longitude = position.longitude;
            _altitude = position.altitude;
            _address = detailedAddress;
          });
        }
      }
    }, onError: (_) {
      // Gracefully handle stream errors
    });
  }

  Future<void> _fetchQuickLocation() async {
    if (!mounted) return;
    final telemetry = await LocationService.getCurrentTelemetry();
    if (mounted) {
      setState(() {
        _latitude = telemetry.latitude;
        _longitude = telemetry.longitude;
        _altitude = telemetry.altitude;
        _address = telemetry.address;
      });
    }
  }

  /// Toggles camera (front / back)
  Future<void> _toggleCamera() async {
    if (_cameras.length < 2) return;
    setState(() {
      _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
      _isCameraInitialized = false;
    });
    await _setupCameraController();
  }

  /// Capture Photo and Apply Watermark.
  ///
  /// Split into two phases so the shutter releases as soon as possible:
  ///
  /// Phase A (blocking, awaited here): talks to the live camera and widget
  /// tree, so it cannot be deferred. As soon as it produces the photo path
  /// and the card PNG bytes, the shutter is released.
  ///
  /// Phase B (detached, see [_finishCapture]): compositing, storage and the
  /// gallery mirror. None of it depends on live camera/widget state, so it
  /// runs in the background and is never awaited here - that is the whole
  /// point of this split.
  Future<void> _capturePhoto() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized || _isCapturing) {
      return;
    }

    // Ensure we have a valid GPS lock before shooting, or alert the user
    if (_latitude == 0.0 && _longitude == 0.0) {
      _showWarningSnackBar('Still acquiring GPS coordinates. Please wait a moment.');
      return;
    }

    // Captured once and reused for both the burned-in stamp and the stored
    // record, so they can never disagree.
    final capturedAt = DateTime.now();
    // Snapshot the fix alongside the timestamp. Phase B runs detached and the
    // GPS stream keeps updating, so reading _latitude later could stamp the
    // record and EXIF with a different position than the overlay shows.
    final capturedLat = _latitude;
    final capturedLng = _longitude;
    final capturedAlt = _altitude;
    final capturedAddress = _address;

    setState(() {
      _isCapturing = true;
      _captureTimestamp = capturedAt;
    });

    final XFile photo;
    final Uint8List cardBytes;

    try {
      // 1. Shoot base camera picture (saves to a temp file)
      photo = await _cameraController!.takePicture();

      // Wait for the widget tree to actually render _captureTimestamp before
      // snapshotting it below; otherwise the card could still be showing a
      // slightly earlier live timestamp than the one saved to the record.
      await WidgetsBinding.instance.endOfFrame;

      // 2. Take a high-resolution PNG snapshot of the card widget via RepaintBoundary
      final boundary = _cardBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        throw Exception('Render boundary of overlay card not found.');
      }

      // Capture at a high pixel ratio (3.0) to ensure the card is crisp on the photo
      final ui.Image cardImage = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? byteData = await cardImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw Exception('Failed to serialize overlay card.');
      }
      cardBytes = byteData.buffer.asUint8List();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCapturing = false;
          _captureTimestamp = null;
        });
      }
      _showErrorSnackBar('Geotagging failed. Saving standard photo.');
      return;
    }

    // Phase A is done - release the shutter immediately and let the
    // viewfinder go back to showing live time.
    if (mounted) {
      setState(() {
        _isCapturing = false;
        _captureTimestamp = null;
        _backgroundJobCount++;
      });
    } else {
      _backgroundJobCount++;
    }

    // Phase B runs detached: intentionally not awaited so the shutter never
    // waits on compositing/storage/gallery work. Errors are handled entirely
    // inside _finishCapture so none can escape as an unhandled async error.
    unawaited(_finishCapture(
      photo: photo,
      cardBytes: cardBytes,
      capturedAt: capturedAt,
      latitude: capturedLat,
      longitude: capturedLng,
      altitude: capturedAlt,
      address: capturedAddress,
    ));
  }

  /// Phase B of a capture: composite the overlay, persist the record and
  /// mirror to the gallery. Detached from [_capturePhoto], so it can outlive
  /// the screen - every UI touch here is guarded by [mounted], and every
  /// failure is caught so it never reaches the zone's error handler.
  Future<void> _finishCapture({
    required XFile photo,
    required Uint8List cardBytes,
    required DateTime capturedAt,
    required double latitude,
    required double longitude,
    required double altitude,
    required String address,
  }) async {
    try {
      // 3. Composite card onto high-res photo bytes in the background
      final result = await WatermarkService.applyWatermark(
        basePhotoPath: photo.path,
        cardPngBytes: cardBytes,
        keepOriginal:
            widget.settings.saveToGallery && widget.settings.saveOriginalToGallery,
        latitude: latitude,
        longitude: longitude,
        altitude: altitude,
        takenAt: capturedAt,
      );

      // 4. Save photo metadata record. capturedAt was taken once in Phase A
      // and passed in by value, so the stored timestamp always matches the
      // burned-in stamp regardless of how long Phase B takes to run.
      final geoPhoto = GeoPhoto(
        id: _uuid.v4(),
        imagePath: result.watermarkedPath,
        latitude: latitude,
        longitude: longitude,
        altitude: altitude,
        address: address,
        timestamp: capturedAt,
      );

      // Serialized inside StorageService so two overlapping captures can't
      // clobber each other's index entry.
      await StorageService.savePhoto(geoPhoto);

      // 5. Mirror into the device gallery when enabled. A failed gallery
      // write must not look like a lost photo - the photo is already safe
      // in app storage at this point.
      var gallerySaveFailed = false;
      if (widget.settings.saveToGallery) {
        final watermarkedSaved =
            await GalleryService.saveImage(result.watermarkedPath);
        if (!watermarkedSaved) gallerySaveFailed = true;

        if (result.originalPath != null) {
          final originalSaved =
              await GalleryService.saveImage(result.originalPath!);
          if (!originalSaved) gallerySaveFailed = true;
        }
      }

      if (mounted) {
        final message = gallerySaveFailed
            ? 'Photo geotagged and saved successfully! (gallery save failed)'
            : 'Photo geotagged and saved successfully!';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.green[800],
            duration: const Duration(seconds: 2),
            action: SnackBarAction(
              label: 'VIEW',
              textColor: Colors.white,
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => GalleryScreen(settings: widget.settings),
                  ),
                );
              },
            ),
          ),
        );
      }
    } catch (e) {
      // A failure here means the photo may not have been geotagged at all -
      // say so rather than reporting success. _showErrorSnackBar is itself
      // mounted-guarded, since the screen may be gone by now.
      _showErrorSnackBar('Saving photo failed - it may not have been geotagged.');
    } finally {
      if (mounted) {
        setState(() {
          _backgroundJobCount--;
        });
      } else {
        _backgroundJobCount--;
      }
    }
  }

  // Guarded by mounted: both Phase A's failure path and the detached Phase B
  // can reach these after the screen has been popped (user navigated away or
  // backgrounded the app mid-capture).
  void _showErrorSnackBar(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: Colors.red[800],
      ),
    );
  }

  void _showWarningSnackBar(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: Colors.orange[800],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // 1. Camera Viewfinder
            _isCameraInitialized
                ? SizedBox.expand(
                    child: CameraPreview(_cameraController!),
                  )
                : const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(color: Colors.white),
                        SizedBox(height: 16),
                        Text(
                          'Initializing camera hardware...',
                          style: TextStyle(color: Colors.white, fontSize: 16),
                        ),
                      ],
                    ),
                  ),

            // 2. Translucent Controls Bar at Top
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.black54, Colors.transparent],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'GPS Camera',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                        // Unobtrusive indicator for Phase B work (compositing
                        // / storage / gallery) still finishing in the
                        // background. Purely informational - it never
                        // disables the shutter.
                        if (_backgroundJobCount > 0) ...[
                          const SizedBox(width: 12),
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$_backgroundJobCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                    Row(
                      children: [
                        // Refresh Location manually
                        IconButton(
                          icon: const Icon(Icons.gps_fixed, color: Colors.white, size: 28),
                          tooltip: 'Recalibrate GPS',
                          onPressed: _fetchQuickLocation,
                        ),
                        const SizedBox(width: 8),
                        // Toggle Camera Index
                        IconButton(
                          icon: const Icon(Icons.flip_camera_ios, color: Colors.white, size: 28),
                          tooltip: 'Switch Camera',
                          onPressed: _toggleCamera,
                        ),
                        const SizedBox(width: 8),
                        // Overlay & storage settings
                        IconButton(
                          icon: const Icon(Icons.settings, color: Colors.white, size: 28),
                          tooltip: 'Settings',
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => SettingsScreen(
                                  initialSettings: widget.settings,
                                  onChanged: widget.onSettingsChanged,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // 3. Shutter & Overlay Section at Bottom
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Colors.black87],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // A. Viewfinder Overlay Geotag Card
                    // Bound by RepaintBoundary to snapshot it on capture
                    RepaintBoundary(
                      key: _cardBoundaryKey,
                      child: WatermarkCard(
                        latitude: _latitude,
                        longitude: _longitude,
                        address: _address,
                        timestamp: _captureTimestamp ?? DateTime.now(),
                        settings: widget.settings,
                      ),
                    ),
                    const SizedBox(height: 20),

                    // B. Shutter and Navigation Controls
                    Padding(
                      padding: const EdgeInsets.only(bottom: 24.0, left: 24, right: 24),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          // Left: Gallery Button
                          GestureDetector(
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => GalleryScreen(settings: widget.settings),
                                ),
                              );
                            },
                            child: Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.2),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2),
                              ),
                              child: const Icon(
                                Icons.photo_library,
                                color: Colors.white,
                                size: 26,
                              ),
                            ),
                          ),

                          // Center: Shutter Button
                          GestureDetector(
                            onTap: _isCapturing ? null : _capturePhoto,
                            child: Container(
                              width: 80,
                              height: 80,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(4),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.transparent,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.black,
                                    width: _isCapturing ? 6 : 4,
                                  ),
                                ),
                                child: _isCapturing
                                    ? const Padding(
                                        padding: EdgeInsets.all(12.0),
                                        child: CircularProgressIndicator(
                                          color: Colors.black,
                                          strokeWidth: 4,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.camera_alt,
                                        color: Colors.black,
                                        size: 32,
                                      ),
                              ),
                            ),
                          ),

                          // Right: Calibration Telemetry Indicator / Status Light
                          Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: (_latitude != 0.0 || _longitude != 0.0)
                                  ? Colors.green.withValues(alpha: 0.2)
                                  : Colors.red.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: (_latitude != 0.0 || _longitude != 0.0)
                                    ? Colors.green
                                    : Colors.red,
                                width: 2,
                              ),
                            ),
                            child: Icon(
                              (_latitude != 0.0 || _longitude != 0.0)
                                  ? Icons.location_on
                                  : Icons.location_off,
                              color: (_latitude != 0.0 || _longitude != 0.0)
                                  ? Colors.green
                                  : Colors.red,
                              size: 26,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
