import 'package:material_ui/material_ui.dart';
import 'package:et_smartglass/features/settings/services/device_runtime.dart';
import 'package:et_smartglass/features/settings/services/device_settings.dart';

class DeviceSettingsScreen extends StatefulWidget {
  final DeviceRuntime runtime;

  const DeviceSettingsScreen({super.key, required this.runtime});

  @override
  State<DeviceSettingsScreen> createState() => _DeviceSettingsScreenState();
}

class _DeviceSettingsScreenState extends State<DeviceSettingsScreen> {
  final _camera = TextEditingController();
  final _timeout = TextEditingController();
  final _ble = TextEditingController();
  final _walking = TextEditingController();
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _readCurrent();
  }

  void _readCurrent() {
    final config = widget.runtime.settings;
    _camera.text = config.cameraEndpoint?.toString() ?? '';
    _timeout.text = '${config.cameraTimeoutSeconds}';
    _ble.text = config.bleDefinition;
    _walking.text = config.walkingEndpoint?.toString() ?? '';
  }

  Future<void> _save({required bool reset}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      if (reset) {
        await widget.runtime.reset();
      } else {
        await widget.runtime.apply(
          DeviceSettings.validate(
            camera: _camera.text,
            timeout: _timeout.text,
            ble: _ble.text,
            walking: _walking.text,
          ),
        );
      }
      if (!mounted) return;
      _readCurrent();
      setState(
        () => _message = reset
            ? 'Build defaults restored.'
            : 'Device settings applied.',
      );
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on Exception {
      if (mounted) {
        setState(() => _message = 'Device settings could not be saved.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _camera.dispose();
    _timeout.dispose();
    _ble.dispose();
    _walking.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Device integration')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _camera,
              enabled: !_saving,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Local camera snapshot URL',
              ),
            ),
            TextField(
              controller: _timeout,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Camera timeout in seconds',
              ),
            ),
            TextField(
              controller: _ble,
              enabled: !_saving,
              minLines: 3,
              maxLines: 8,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Glasses BLE profile JSON',
              ),
            ),
            TextField(
              controller: _walking,
              enabled: !_saving,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'HTTPS Valhalla route URL',
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _saving ? null : () => _save(reset: false),
              child: const Text('Apply device settings'),
            ),
            TextButton(
              onPressed: _saving ? null : () => _save(reset: true),
              child: const Text('Reset to build defaults'),
            ),
            if (_message case final message?)
              Semantics(liveRegion: true, child: Text(message)),
          ],
        ),
      ),
    );
  }
}
