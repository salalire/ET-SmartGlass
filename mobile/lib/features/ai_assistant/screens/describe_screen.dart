import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/core/services/api_service.dart';
import 'package:et_smartglass/core/services/database_service.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/camera/services/glasses_capture.dart';
import 'package:et_smartglass/core/utils/image_utils.dart';
import 'package:et_smartglass/models/ai_responses.dart';
import 'package:et_smartglass/widgets/image_source_dialog.dart';
import 'package:et_smartglass/widgets/result_card.dart';
import 'package:et_smartglass/features/voice/widgets/result_speech_actions.dart';

class DescribeScreen extends StatefulWidget {
  final ApiService? apiService;
  final DatabaseService? databaseService;
  final CameraImageSource? glassesCamera;
  final VoiceFeedbackPort? voiceFeedback;
  final Future<File?> Function(ImageSource)? imagePicker;

  const DescribeScreen({
    super.key,
    this.apiService,
    this.databaseService,
    this.glassesCamera,
    this.voiceFeedback,
    this.imagePicker,
  });

  @override
  State<DescribeScreen> createState() => _DescribeScreenState();
}

class _DescribeScreenState extends State<DescribeScreen> {
  ApiService get _api => widget.apiService ?? ApiService.instance;
  DatabaseService get _db => widget.databaseService ?? DatabaseService.instance;

  ValidatedImageFile? _validatedImage;
  File? _ownedGlassesImage;
  DescribeDetailLevel _detailLevel = DescribeDetailLevel.concise;
  String? _result;
  String? _error;
  bool _loading = false;
  bool _capturingGlasses = false;
  CancelToken? _cancelToken;
  DateTime? _cooldownUntil;

  @override
  void dispose() {
    unawaited(releaseGlassesImage(widget.glassesCamera, _ownedGlassesImage));
    _cancelToken?.cancel('Screen disposed');
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    final picker = widget.imagePicker;
    final File? file = picker != null
        ? await picker(source)
        : (source == ImageSource.camera
              ? await ImageUtils.pickFromCamera()
              : await ImageUtils.pickFromGallery());

    await _useImage(file);
  }

  Future<void> _captureGlasses() async {
    final camera = widget.glassesCamera;
    if (camera == null || _capturingGlasses || _loading) return;
    unawaited(releaseGlassesImage(camera, _ownedGlassesImage));
    _ownedGlassesImage = null;
    setState(() {
      _capturingGlasses = true;
      _validatedImage = null;
      _error = null;
      _result = null;
    });
    try {
      final file = await captureGlassesImage(camera, (message) {
        if (mounted) setState(() => _error = message);
      });
      await _useImage(file, fromGlasses: camera);
    } finally {
      if (mounted) setState(() => _capturingGlasses = false);
    }
  }

  Future<void> _useImage(File? file, {CameraImageSource? fromGlasses}) async {
    if (file == null) return;
    if (!mounted) {
      await releaseGlassesImage(fromGlasses, file);
      return;
    }

    final validation = await ImageUtils.validateImageFile(file);
    if (!mounted || !validation.isValid) {
      unawaited(releaseGlassesImage(fromGlasses, file));
      if (!mounted) return;
      setState(() {
        _error = validation.error;
      });
      return;
    }

    unawaited(releaseGlassesImage(widget.glassesCamera, _ownedGlassesImage));
    _ownedGlassesImage = fromGlasses == null ? null : file;
    setState(() {
      _validatedImage = validation.image;
      _result = null;
      _error = null;
      _cooldownUntil = null;
    });
  }

  Future<void> _describe() async {
    final image = _validatedImage;
    if (image == null || _loading) return;

    final now = DateTime.now();
    if (_cooldownUntil != null && now.isBefore(_cooldownUntil!)) {
      final remaining = _cooldownUntil!.difference(now).inSeconds + 1;
      setState(() {
        _error = 'Please wait ${remaining}s before sending another request.';
      });
      return;
    }

    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });

    final result = await _api.describe(
      image: image,
      detailLevel: _detailLevel,
      cancelToken: token,
    );

    if (!mounted) return;

    if (result.isSuccess) {
      final description = result.data!.description;
      await _db.insertHistoryIfEnabled(type: 'describe', result: description);
      if (!mounted) return;
      if (!MediaQuery.accessibleNavigationOf(context)) {
        unawaited(widget.voiceFeedback?.speak(description));
      }
      setState(() {
        _result = description;
        _loading = false;
        _cancelToken = null;
        _cooldownUntil = DateTime.now().add(
          const Duration(seconds: AppConstants.duplicateCooldownSeconds),
        );
      });
    } else {
      final retrySeconds = result.retryAfterSeconds;
      setState(() {
        _error = result.error;
        _loading = false;
        _cancelToken = null;
        if (retrySeconds != null && retrySeconds > 0) {
          _cooldownUntil = DateTime.now().add(Duration(seconds: retrySeconds));
        }
      });
    }
  }

  void _cancelRequest() {
    _cancelToken?.cancel('Cancelled by user');
  }

  @override
  Widget build(BuildContext context) {
    final imageFile = _validatedImage?.file;

    return Scaffold(
      appBar: AppBar(title: const Text('Describe')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                label:
                    'Scene description feature. Take or select a photo to describe your surroundings.',
                child: Text(
                  'Point the camera at your surroundings and get an AI description.',
                  style: Theme.of(context).textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 20),
              if (imageFile != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(imageFile, height: 220, fit: BoxFit.cover),
                ),
                const SizedBox(height: 16),
              ],
              Semantics(
                button: true,
                label: 'Choose image source',
                child: ElevatedButton.icon(
                  onPressed: _loading || _capturingGlasses
                      ? null
                      : () async {
                          final source = await showImageSourceDialog(context);
                          if (source != null) await _pickImage(source);
                        },
                  icon: const Icon(Icons.add_a_photo),
                  label: Text(
                    imageFile == null ? 'Select Image' : 'Change Image',
                  ),
                ),
              ),
              if (widget.glassesCamera != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _loading || _capturingGlasses
                      ? null
                      : _captureGlasses,
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(
                    _capturingGlasses ? 'Capturing…' : 'Capture from glasses',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Semantics(
                label: 'Description detail level',
                child: SegmentedButton<DescribeDetailLevel>(
                  segments: DescribeDetailLevel.values
                      .map(
                        (level) => ButtonSegment<DescribeDetailLevel>(
                          value: level,
                          label: Text(level.label),
                        ),
                      )
                      .toList(),
                  selected: {_detailLevel},
                  onSelectionChanged: _loading
                      ? null
                      : (selection) {
                          setState(() => _detailLevel = selection.first);
                        },
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                button: true,
                label: 'Describe the selected image',
                child: ElevatedButton.icon(
                  onPressed: (imageFile != null && !_loading)
                      ? _describe
                      : null,
                  icon: _loading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.visibility),
                  label: Text(_loading ? 'Describing…' : 'Describe'),
                ),
              ),
              if (_loading) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: _cancelRequest,
                  child: const Text('Cancel Request'),
                ),
              ],
              const SizedBox(height: 24),
              if (_result != null) ResultCard(text: _result!, type: 'describe'),
              if (_result != null && widget.voiceFeedback != null)
                ResultSpeechActions(
                  voice: widget.voiceFeedback!,
                  text: _result!,
                ),
              if (_error != null) ResultCard(text: _error!, type: 'error'),
            ],
          ),
        ),
      ),
    );
  }
}
