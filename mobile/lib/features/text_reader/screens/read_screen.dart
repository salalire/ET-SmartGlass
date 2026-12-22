import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:et_smartglass/core/services/database_service.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/camera/services/glasses_capture.dart';
import 'package:et_smartglass/core/utils/image_utils.dart';
import 'package:et_smartglass/models/ai_responses.dart';
import 'package:et_smartglass/widgets/image_source_dialog.dart';
import 'package:et_smartglass/widgets/result_card.dart';
import 'package:et_smartglass/features/voice/widgets/result_speech_actions.dart';

class ReadScreen extends StatefulWidget {
  final DatabaseService? databaseService;
  final CameraImageSource? glassesCamera;
  final VoiceFeedbackPort? voiceFeedback;
  final Future<File?> Function(ImageSource)? imagePicker;
  final Future<ReadResponse> Function(ValidatedImageFile)? ocrRecognizer;

  const ReadScreen({
    super.key,
    this.databaseService,
    this.glassesCamera,
    this.voiceFeedback,
    this.imagePicker,
    this.ocrRecognizer,
  });

  @override
  State<ReadScreen> createState() => _ReadScreenState();
}

class _ReadScreenState extends State<ReadScreen> {
  DatabaseService get _db => widget.databaseService ?? DatabaseService.instance;

  ValidatedImageFile? _validatedImage;
  File? _ownedGlassesImage;
  String? _extractedText;
  String? _error;
  bool _loading = false;
  bool _capturingGlasses = false;

  TextRecognizer? _recognizer;

  TextRecognizer _getRecognizer() {
    // Google ML Kit v0.13.1 supports Latin, Chinese, Devanagari, Japanese, Korean;
    // Amharic/Ethiopic (Ge'ez) script is not supported by this on-device recognizer.
    return _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
  }

  @override
  void dispose() {
    unawaited(releaseGlassesImage(widget.glassesCamera, _ownedGlassesImage));
    _recognizer?.close();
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
      _extractedText = null;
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
      setState(() => _error = validation.error);
      return;
    }

    unawaited(releaseGlassesImage(widget.glassesCamera, _ownedGlassesImage));
    _ownedGlassesImage = fromGlasses == null ? null : file;
    setState(() {
      _validatedImage = validation.image;
      _extractedText = null;
      _error = null;
    });
  }

  Future<ReadResponse> _runLocalOcr(ValidatedImageFile image) async {
    final customRecognizer = widget.ocrRecognizer;
    if (customRecognizer != null) {
      return customRecognizer(image);
    }
    final stopwatch = Stopwatch()..start();
    final inputImage = InputImage.fromFile(image.file);
    final recognized = await _getRecognizer().processImage(inputImage);
    stopwatch.stop();

    final cleaned = recognized.text.trim();
    return ReadResponse(
      status: 'success',
      extractedText: cleaned,
      hasText: cleaned.isNotEmpty,
      processingTimeMs: stopwatch.elapsedMilliseconds,
    );
  }

  Future<void> _recognizeText() async {
    final image = _validatedImage;
    if (image == null || _loading) return;

    setState(() {
      _loading = true;
      _error = null;
      _extractedText = null;
    });

    try {
      final response = await _runLocalOcr(image);
      if (!mounted) return;

      if (!response.hasText || response.extractedText.isEmpty) {
        setState(() {
          _error = 'No readable text found in the image.';
          _loading = false;
        });
      } else {
        await _db.insertHistoryIfEnabled(
          type: 'read',
          result: response.extractedText,
        );
        if (!mounted) return;
        if (!MediaQuery.accessibleNavigationOf(context)) {
          unawaited(widget.voiceFeedback?.speak(response.extractedText));
        }
        setState(() {
          _extractedText = response.extractedText;
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('ReadScreen OCR error: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Text recognition failed. Please try again.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final imageFile = _validatedImage?.file;

    return Scaffold(
      appBar: AppBar(title: const Text('Read')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                label:
                    'Text reading feature. Take a photo of text to have it read aloud.',
                child: Text(
                  'Point the camera at any text — signs, menus, labels — and extract it offline (Latin script supported).',
                  style: Theme.of(context).textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 24),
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
              const SizedBox(height: 12),
              Semantics(
                button: true,
                label: 'Extract and read text from the image',
                child: ElevatedButton.icon(
                  onPressed: (imageFile != null && !_loading)
                      ? _recognizeText
                      : null,
                  icon: _loading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.text_fields),
                  label: Text(_loading ? 'Reading…' : 'Read Text'),
                ),
              ),
              const SizedBox(height: 24),
              if (_extractedText != null)
                ResultCard(text: _extractedText!, type: 'read'),
              if (_extractedText != null && widget.voiceFeedback != null)
                ResultSpeechActions(
                  voice: widget.voiceFeedback!,
                  text: _extractedText!,
                ),
              if (_error != null) ResultCard(text: _error!, type: 'error'),
            ],
          ),
        ),
      ),
    );
  }
}
