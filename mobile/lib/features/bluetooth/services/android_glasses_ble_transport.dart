import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_profile.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_transport.dart';

class AndroidGlassesBleTransport implements GlassesBleTransport {
  static const _platform = MethodChannel('et_smartglass/android_device');

  final FlutterReactiveBle _ble;
  final Uuid _service;
  final Uuid _characteristic;
  bool _requiresLocation = false;

  AndroidGlassesBleTransport(GlassesBleProfile profile)
    : _ble = FlutterReactiveBle(),
      _service = Uuid.parse(profile.serviceUuid),
      _characteristic = Uuid.parse(profile.characteristicUuid);

  @override
  bool get isSimulated => false;

  @override
  Future<void> requestAccess() async {
    final sdk = await _platform.invokeMethod<int>('sdkInt');
    _requiresLocation = sdk != null && sdk < 31;
    final permissions = _requiresLocation
        ? [Permission.locationWhenInUse]
        : [Permission.bluetoothScan, Permission.bluetoothConnect];
    final results = await permissions.request();
    if (results.values.any((permission) => !permission.isGranted)) {
      throw GlassesBleException(
        _requiresLocation
            ? 'Android requires location permission to discover Bluetooth devices.'
            : 'Allow Nearby Devices access to discover the glasses.',
      );
    }
    final status = await _ble.statusStream
        .timeout(const Duration(seconds: 5))
        .firstWhere((status) => status != BleStatus.unknown);
    switch (status) {
      case BleStatus.ready:
        return;
      case BleStatus.poweredOff:
        throw const GlassesBleException(
          'Turn on Bluetooth to find the glasses.',
        );
      case BleStatus.locationServicesDisabled:
        if (!_requiresLocation) return;
        throw const GlassesBleException(
          'Turn on location services to scan on this version of Android.',
        );
      default:
        throw const GlassesBleException(
          'Bluetooth is unavailable or permission was denied.',
        );
    }
  }

  @override
  Stream<GlassesBlePeer> scan() => _ble
      .scanForDevices(
        withServices: [_service],
        scanMode: ScanMode.lowLatency,
        requireLocationServicesEnabled: _requiresLocation,
      )
      .map((device) => GlassesBlePeer(device.id, device.name));

  @override
  Stream<GlassesBleLink> connect(GlassesBlePeer peer) => _ble
      .connectToDevice(
        id: peer.id,
        servicesWithCharacteristicsToDiscover: {
          _service: [_characteristic],
        },
        connectionTimeout: const Duration(seconds: 10),
      )
      .map(
        (update) => switch (update.connectionState) {
          DeviceConnectionState.connecting => GlassesBleLink.connecting,
          DeviceConnectionState.connected => GlassesBleLink.connected,
          DeviceConnectionState.disconnecting ||
          DeviceConnectionState.disconnected => GlassesBleLink.disconnected,
        },
      );

  @override
  Stream<List<int>> notifications(GlassesBlePeer peer) {
    return _ble.subscribeToCharacteristic(
      QualifiedCharacteristic(
        serviceId: _service,
        characteristicId: _characteristic,
        deviceId: peer.id,
      ),
    );
  }
}
