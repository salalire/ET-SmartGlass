import 'dart:io';

import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/camera/services/glasses_snapshot_client.dart';

/// Adapts camera capture errors to the screen's existing error presentation.
Future<File?> captureGlassesImage(
  CameraImageSource camera,
  void Function(String message) onError,
) async {
  try {
    final image = await camera.captureSnapshot();
    if (image == null) onError('No still was returned by the glasses camera.');
    return image;
  } on GlassesSnapshotException catch (error) {
    onError(error.message);
    return null;
  } on Exception {
    onError('Glasses camera capture failed. Try again.');
    return null;
  }
}

Future<void> releaseGlassesImage(CameraImageSource? camera, File? image) async {
  if (camera is GlassesSnapshotClient && image != null) {
    await camera.release(image);
  }
}
