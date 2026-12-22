import 'dart:math' as math;

class GeoPoint {
  final double latitude;
  final double longitude;

  GeoPoint(this.latitude, this.longitude) {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180) {
      throw ArgumentError(
        'Latitude must be within ±90 and longitude within ±180.',
      );
    }
  }

  /// Uses local planar offsets for short GPS distances and segment matching.
  (double, double) offsetFrom(GeoPoint origin) {
    const metersPerDegree = 111195.0;
    final lonDelta = (longitude - origin.longitude + 540) % 360 - 180;
    final latitudeRadians = (latitude + origin.latitude) * math.pi / 360;
    return (
      lonDelta * metersPerDegree * math.cos(latitudeRadians),
      (latitude - origin.latitude) * metersPerDegree,
    );
  }

  double distanceTo(GeoPoint other) {
    final (x, y) = offsetFrom(other);
    return math.sqrt(x * x + y * y);
  }
}

class LocationFix {
  final GeoPoint point;
  final double accuracyMeters;
  final DateTime recordedAt;

  const LocationFix(this.point, this.accuracyMeters, this.recordedAt);
}

abstract interface class WalkingLocationSource {
  Future<LocationFix> current();
  Stream<LocationFix> watch();
}

class WalkingLocationException implements Exception {
  final String message;

  const WalkingLocationException(this.message);
}

class WalkingStep {
  final String instruction;
  final List<GeoPoint> geometry;

  WalkingStep(this.instruction, Iterable<GeoPoint> geometry)
    : geometry = List.unmodifiable(geometry) {
    if (instruction.trim().isEmpty || this.geometry.isEmpty) {
      throw ArgumentError('A walking step requires directions and geometry.');
    }
  }

  GeoPoint get end => geometry.last;

  double distanceFrom(GeoPoint point) {
    var closest = point.distanceTo(geometry.first);
    for (var i = 1; i < geometry.length; i++) {
      final (x, y) = geometry[i - 1].offsetFrom(point);
      final (endX, endY) = geometry[i].offsetFrom(point);
      final dx = endX - x;
      final dy = endY - y;
      final segment = dx * dx + dy * dy;
      if (segment == 0) continue;
      final fraction = (-(x * dx + y * dy) / segment).clamp(0.0, 1.0);
      final nearX = x + fraction * dx;
      final nearY = y + fraction * dy;
      closest = math.min(closest, math.sqrt(nearX * nearX + nearY * nearY));
    }
    return closest;
  }
}

abstract interface class PedestrianRouteSource {
  Future<List<WalkingStep>> route(GeoPoint origin, GeoPoint destination);
}
