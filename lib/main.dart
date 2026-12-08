import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'models/overlay_settings.dart';
import 'screens/camera_screen.dart';
import 'services/location_service.dart';
import 'services/settings_service.dart';

Future<void> main() async {
  // Ensure Flutter engine bindings are initialized prior to setting up platform channels
  WidgetsFlutterBinding.ensureInitialized();
  final initialSettings = await SettingsService.load();
  runApp(GPSCameraApp(settingsNotifier: ValueNotifier(initialSettings)));
}

class GPSCameraApp extends StatelessWidget {
  final ValueNotifier<OverlaySettings> settingsNotifier;

  const GPSCameraApp({super.key, required this.settingsNotifier});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GPS Camera',
      debugShowCheckedModeBanner: false,
      // Default to a simple, readable Material Light theme
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.light,
          primary: Colors.indigo,
          secondary: Colors.blueAccent,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8F9FA),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          elevation: 1,
        ),
      ),
      home: ValueListenableBuilder<OverlaySettings>(
        valueListenable: settingsNotifier,
        builder: (context, settings, _) {
          return PermissionGate(settingsNotifier: settingsNotifier);
        },
      ),
    );
  }
}

class PermissionGate extends StatefulWidget {
  final ValueNotifier<OverlaySettings> settingsNotifier;

  const PermissionGate({super.key, required this.settingsNotifier});

  @override
  State<PermissionGate> createState() => _PermissionGateState();
}

class _PermissionGateState extends State<PermissionGate> {
  bool _checkingPermissions = true;
  bool _hasLocationPermission = false;

  @override
  void initState() {
    super.initState();
    _checkInitialPermissions();
  }

  /// Initial check to bypass permission onboarding if already granted
  Future<void> _checkInitialPermissions() async {
    final permissionStatus = await Geolocator.checkPermission();
    final hasLocation = permissionStatus == LocationPermission.always ||
        permissionStatus == LocationPermission.whileInUse;

    setState(() {
      _hasLocationPermission = hasLocation;
      _checkingPermissions = false;
    });
  }

  /// Trigger GPS permission flow
  Future<void> _requestPermissions() async {
    setState(() {
      _checkingPermissions = true;
    });

    final granted = await LocationService.handleLocationPermission();
    
    setState(() {
      _hasLocationPermission = granted;
      _checkingPermissions = false;
    });

    if (granted) {
      _goToCamera();
    } else {
      _showPermissionDeniedDialog();
    }
  }

  void _goToCamera() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (context) => _buildCameraScreen()),
    );
  }

  Widget _buildCameraScreen() {
    return ValueListenableBuilder<OverlaySettings>(
      valueListenable: widget.settingsNotifier,
      builder: (context, settings, _) {
        return CameraScreen(
          settings: settings,
          onSettingsChanged: (updated) =>
              widget.settingsNotifier.value = updated,
        );
      },
    );
  }

  void _showPermissionDeniedDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Permissions Required'),
          content: const Text(
            'GPS Camera needs location telemetry and camera access to overlay geotags on your captures. Please enable them in your device settings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingPermissions) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: Colors.indigo),
        ),
      );
    }

    if (_hasLocationPermission) {
      // Bypasses gate directly to Camera Viewfinder
      return _buildCameraScreen();
    }

    // Permission Onboarding Landing Screen (Material Light)
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              // Icon branding
              const Center(
                child: Icon(
                  Icons.add_location_alt_outlined,
                  size: 100,
                  color: Colors.indigo,
                ),
              ),
              const SizedBox(height: 32),
              // App Title
              const Text(
                'Welcome to GPS Camera',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: Colors.black,
                  fontFamily: 'Roboto',
                ),
              ),
              const SizedBox(height: 12),
              // Description
              Text(
                'A simple, clean tool to shoot high-resolution photos and permanently stamp them with real-time GPS coordinates, altitudes, and postal addresses.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey[600],
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 40),
              // Checklist features
              _buildFeatureTile(
                icon: Icons.camera_alt,
                title: 'High-Res Camera capturing',
                subtitle: 'Takes sharp, full-resolution photos.',
              ),
              _buildFeatureTile(
                icon: Icons.my_location,
                title: 'Real-time GPS Overlays',
                subtitle: 'Extracts exact coordinates, speed, and addresses.',
              ),
              _buildFeatureTile(
                icon: Icons.map_outlined,
                title: 'Interactive Geo-Gallery',
                subtitle: 'Visualizes your travel memories on open maps.',
              ),
              const Spacer(),
              // Button to prompt grant
              ElevatedButton(
                onPressed: _requestPermissions,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 2,
                ),
                child: const Text(
                  'GET STARTED',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeatureTile({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.indigo.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: Colors.indigo, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey[500],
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
