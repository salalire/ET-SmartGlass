import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/camera/services/glasses_capture.dart';

class CameraScreen extends StatefulWidget {
  final CameraImageSource? glassesCamera;

  const CameraScreen({super.key, this.glassesCamera});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  File? _snapshot;
  String? _error;
  bool _capturing = false;

  @override
  void dispose() {
    unawaited(releaseGlassesImage(widget.glassesCamera, _snapshot));
    super.dispose();
  }

  Future<void> _capture() async {
    final camera = widget.glassesCamera;
    if (camera == null || _capturing) return;
    unawaited(releaseGlassesImage(camera, _snapshot));
    setState(() {
      _snapshot = null;
      _error = null;
      _capturing = true;
    });

    try {
      final image = await captureGlassesImage(camera, (message) {
        if (mounted) setState(() => _error = message);
      });
      if (!mounted) {
        await releaseGlassesImage(camera, image);
        return;
      }
      setState(() => _snapshot = image);
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(title: const Text('Camera')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.glassesCamera == null)
              const Text(
                'Set a local glasses camera address to capture a still.',
              )
            else
              ElevatedButton.icon(
                onPressed: _capturing ? null : _capture,
                icon: const Icon(Icons.camera_alt),
                label: Text(_capturing ? 'Capturing…' : 'Capture from glasses'),
              ),
            if (_error case final error?)
              Semantics(liveRegion: true, child: Text(error)),
            if (snapshot != null)
              Image.file(snapshot, semanticLabel: 'Glasses camera still'),
          ],
        ),
      ),
    );
  }
}
