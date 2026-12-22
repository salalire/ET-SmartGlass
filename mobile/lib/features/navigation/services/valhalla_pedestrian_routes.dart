import 'package:dio/dio.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_ports.dart';

/// Valhalla /route client. The request explicitly uses pedestrian costing.
class ValhallaPedestrianRoutes implements PedestrianRouteSource {
  final Uri endpoint;
  final Dio _dio;

  ValhallaPedestrianRoutes(this.endpoint, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              sendTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 12),
              followRedirects: false,
            ),
          ) {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty) {
      throw ArgumentError(
        'Walking routes require a configured HTTPS Valhalla route URL.',
      );
    }
  }

  @override
  Future<List<WalkingStep>> route(GeoPoint origin, GeoPoint destination) async {
    final response = await _dio.postUri<Object?>(
      endpoint,
      data: {
        'locations': [
          {'lat': origin.latitude, 'lon': origin.longitude},
          {'lat': destination.latitude, 'lon': destination.longitude},
        ],
        'costing': 'pedestrian',
        'shape_format': 'polyline6',
        'units': 'kilometers',
        'language': 'en-US',
      },
    );
    return parseSteps(response.data);
  }

  static List<WalkingStep> parseSteps(Object? data) {
    if (data case {'trip': {'status': 0, 'legs': final List<Object?> legs}}) {
      final steps = <WalkingStep>[];
      for (final leg in legs) {
        if (leg case {
          'shape': final String encoded,
          'maneuvers': final List<Object?> maneuvers,
        }) {
          final shape = _decodeShape(encoded);
          for (final maneuver in maneuvers) {
            if (maneuver
                case {
                  'instruction': final String instruction,
                  'begin_shape_index': final int start,
                  'end_shape_index': final int end,
                }
                when start >= 0 &&
                    end >= start &&
                    end < shape.length &&
                    instruction.trim().isNotEmpty) {
              steps.add(
                WalkingStep(instruction, shape.sublist(start, end + 1)),
              );
            } else {
              throw const FormatException('Invalid walking maneuver.');
            }
          }
        } else {
          throw const FormatException('Missing walking route geometry.');
        }
      }
      // Valhalla ends with a zero-length arrival announcement. The controller
      // announces proximity to the destination using the final walking segment.
      if (steps.length > 1 && steps.last.geometry.length == 1) {
        steps.removeLast();
      }
      if (steps.isNotEmpty) return List.unmodifiable(steps);
    }
    throw const FormatException('No usable walking route returned.');
  }

  static List<GeoPoint> _decodeShape(String encoded) {
    var index = 0;
    var latitude = 0;
    var longitude = 0;
    final points = <GeoPoint>[];

    int read() {
      var value = 0;
      for (var shift = 0; shift <= 30 && index < encoded.length; shift += 5) {
        final byte = encoded.codeUnitAt(index++) - 63;
        if (byte < 0 || byte > 63) break;
        value |= (byte & 31) << shift;
        if (byte < 32) return (value & 1) == 0 ? value >> 1 : ~(value >> 1);
      }
      throw const FormatException('Invalid walking route polyline.');
    }

    while (index < encoded.length) {
      latitude += read();
      longitude += read();
      points.add(GeoPoint(latitude / 1e6, longitude / 1e6));
    }
    return points;
  }
}
