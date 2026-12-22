import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_controller.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_controller.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_port.dart';
import 'package:et_smartglass/features/bluetooth/widgets/obstacle_alert_banner.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

/// Bluetooth status screen — BLE service owned by Abdurahman Mifta.
/// Displays offline obstacle alert telemetry state without requiring internet.
class BluetoothScreen extends StatefulWidget {
  final ObstacleAlertController? controller;
  final GlassesBleController? ble;

  const BluetoothScreen({super.key, this.controller, this.ble});

  @override
  State<BluetoothScreen> createState() => _BluetoothScreenState();
}

class _BluetoothScreenState extends State<BluetoothScreen> {
  FakeObstacleTelemetrySource? _ownedSource;
  ObstacleAlertController? _ownedController;
  late ObstacleAlertController _activeController;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  void _initController() {
    final injected = widget.controller;
    if (injected != null) {
      _activeController = injected;
      return;
    }
    final source = FakeObstacleTelemetrySource();
    final owned = ObstacleAlertController(telemetryPort: source);
    _ownedSource = source;
    _ownedController = owned;
    _activeController = owned;
  }

  @override
  void didUpdateWidget(covariant BluetoothScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _disposeOwned();
      _initController();
    }
  }

  void _disposeOwned() {
    _ownedController?.dispose();
    _ownedController = null;
    final source = _ownedSource;
    _ownedSource = null;
    if (source != null) {
      unawaited(source.dispose());
    }
  }

  @override
  void dispose() {
    _disposeOwned();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Device Status')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _activeController,
          builder: (context, _) {
            final state = _activeController.state;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ConnectionStatusCard(state: state),
                  const SizedBox(height: 16),
                  if (widget.ble case final ble?) ...[
                    _GlassesConnectionControls(ble: ble),
                    const SizedBox(height: 16),
                  ],
                  ObstacleAlertBanner(state: state),
                  const SizedBox(height: 16),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'The design calls for local alerts on the ESP32 '
                        'controller without phone or internet access. '
                        'BLE GATT telemetry integration is pending finalized '
                        'hardware specifications.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ConnectionStatusCard extends StatelessWidget {
  final ObstacleAlertState state;

  const _ConnectionStatusCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final connected = state.isConnected;
    final icon = connected
        ? Icons.bluetooth_connected
        : Icons.bluetooth_disabled;
    final statusColor = connected
        ? colors.secondary
        : colors.onSurface.withValues(alpha: 0.75);
    final statusLabel = connected
        ? 'Glasses BLE Connected'
        : 'No glasses connected';

    return Semantics(
      label: statusLabel,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, size: 32, color: statusColor),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  statusLabel,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassesConnectionControls extends StatelessWidget {
  final GlassesBleController ble;

  const _GlassesConnectionControls({required this.ble});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ble,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(liveRegion: true, child: Text(ble.message)),
          if (ble.selected == null) ...[
            OutlinedButton(
              onPressed: ble.phase == GlassesBlePhase.scanning
                  ? null
                  : ble.discover,
              child: const Text('Find nearby glasses'),
            ),
            for (final peer in ble.peers)
              OutlinedButton(
                onPressed: () => ble.connect(peer),
                child: Text(
                  'Connect to ${peer.name.isEmpty ? peer.id : peer.name}',
                ),
              ),
          ] else
            OutlinedButton(
              onPressed: ble.disconnect,
              child: const Text('Disconnect glasses'),
            ),
          if (ble.health?.batteryPercent case final battery?)
            Text('Glasses battery $battery%'),
          if (ble.health?.reportedStatus case final status?)
            Text('Glasses status $status'),
        ],
      ),
    );
  }
}
