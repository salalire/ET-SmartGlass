import 'package:geolocator/geolocator.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_ports.dart';

class PhoneWalkingLocation implements WalkingLocationSource {
  const PhoneWalkingLocation();

  Future<void> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const WalkingLocationException(
        'Turn on the phone’s location service.',
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const WalkingLocationException(
        'Allow location in the phone’s app settings.',
      );
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      throw const WalkingLocationException(
        'Location permission is required for walking guidance.',
      );
    }
  }

  LocationFix _fix(Position position) => LocationFix(
    GeoPoint(position.latitude, position.longitude),
    position.accuracy,
    position.timestamp,
  );

  @override
  Future<LocationFix> current() async {
    await _ensurePermission();
    return _fix(
      await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      ),
    );
  }

  @override
  Stream<LocationFix> watch() {
    return Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    ).map(_fix);
  }
}
