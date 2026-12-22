import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_profile.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_transport.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_port.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';

enum GlassesBlePhase { idle, scanning, connecting, connected, retrying, failed }

/// Owns one transport link and one telemetry subscription for the selected peer.
class GlassesBleController extends ChangeNotifier
    implements ObstacleTelemetryPort {
  static const _voiceSource = 'glasses-connection';
  final GlassesBleTransport transport;
  final VoiceFeedbackService? voice;
  final GlassesBleProfile profile;
  final Duration scanDuration;
  final Duration retryDelay;
  final int maxRetries;
  final DateTime Function() _clock;

  final _connection = StreamController<bool>.broadcast(sync: true);
  final _readings = StreamController<ObstacleReading>.broadcast();
  final _peers = <String, GlassesBlePeer>{};
  StreamSubscription<GlassesBlePeer>? _scan;
  StreamSubscription<GlassesBleLink>? _link;
  StreamSubscription<List<int>>? _packets;
  Future<void> _closingLink = Future.value();
  Future<void> _closingScan = Future.value();
  Timer? _scanTimer;
  Timer? _retryTimer;
  int _scanGeneration = 0;
  int _linkGeneration = 0;
  int _attemptGeneration = 0;
  int _retries = 0;
  bool _connected = false;
  bool _disposed = false;
  GlassesBlePeer? _selected;

  GlassesBlePhase phase = GlassesBlePhase.idle;
  String message = 'Find nearby glasses.';
  GlassesDeviceHealth? health;

  GlassesBleController({
    required this.transport,
    this.voice,
    required this.profile,
    this.scanDuration = const Duration(seconds: 8),
    this.retryDelay = const Duration(seconds: 2),
    this.maxRetries = 4,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  Iterable<GlassesBlePeer> get peers => List.unmodifiable(_peers.values);
  GlassesBlePeer? get selected => _selected;

  @override
  bool get isSimulated => transport.isSimulated;

  @override
  Stream<bool> get connectionStatusStream => _connection.stream;

  @override
  Stream<ObstacleReading> get obstacleReadingStream => _readings.stream;

  Future<void> discover() async {
    if (_disposed || _selected != null || phase == GlassesBlePhase.scanning) {
      return;
    }
    final generation = ++_scanGeneration;
    _peers.clear();
    _show(GlassesBlePhase.scanning, 'Searching for glasses…');
    try {
      await _closingScan;
      if (generation != _scanGeneration) return;
      await transport.requestAccess();
      if (generation != _scanGeneration) return;
      _scan = transport.scan().listen(
        (peer) {
          if (generation != _scanGeneration) return;
          if (_peers[peer.id]?.name == peer.name) return;
          _peers[peer.id] = peer;
          notifyListeners();
        },
        onError: (Object error) => _finishScan(generation, error: error),
        onDone: () => _finishScan(generation),
      );
      _scanTimer = Timer(scanDuration, () => _finishScan(generation));
    } on Exception catch (error) {
      _finishScan(generation, error: error);
    }
  }

  void _finishScan(int generation, {Object? error}) {
    if (generation != _scanGeneration) return;
    unawaited(_closeScan());
    if (error != null) {
      _show(
        GlassesBlePhase.failed,
        error is GlassesBleException
            ? error.message
            : 'Bluetooth discovery failed.',
      );
    } else {
      _show(
        GlassesBlePhase.idle,
        _peers.isEmpty
            ? 'No matching glasses found.'
            : 'Select glasses to connect.',
      );
    }
  }

  Future<void> connect(GlassesBlePeer peer) async {
    if (_disposed || !_peers.containsKey(peer.id)) return;
    final generation = ++_linkGeneration;
    _selected = peer;
    _retries = 0;
    _retryTimer?.cancel();
    _show(GlassesBlePhase.connecting, 'Connecting to glasses…');
    await Future.wait([_closeScan(), _closeLink()]);
    if (generation == _linkGeneration) _openLink(peer, generation);
  }

  void _openLink(GlassesBlePeer peer, int generation) {
    final attempt = ++_attemptGeneration;
    try {
      _link = transport
          .connect(peer)
          .listen(
            (state) {
              if (!_isCurrent(generation, attempt)) return;
              switch (state) {
                case GlassesBleLink.connecting:
                  break;
                case GlassesBleLink.connected:
                  _openNotifications(peer, generation, attempt);
                case GlassesBleLink.disconnected:
                  _lostLink(generation, attempt);
              }
            },
            onError: (Object error) => _lostLink(generation, attempt),
            onDone: () => _lostLink(generation, attempt),
          );
    } on Exception {
      _lostLink(generation, attempt);
    }
  }

  bool _isCurrent(int generation, int attempt) =>
      !_disposed &&
      generation == _linkGeneration &&
      attempt == _attemptGeneration;

  void _openNotifications(GlassesBlePeer peer, int generation, int attempt) {
    if (_packets != null) return;
    try {
      _setConnected(true);
      _packets = transport
          .notifications(peer)
          .listen(
            (bytes) {
              if (_isCurrent(generation, attempt)) _handlePacket(bytes);
            },
            onError: (Object error) => _lostLink(generation, attempt),
            onDone: () => _lostLink(generation, attempt),
          );
      _show(GlassesBlePhase.connected, 'Glasses connected.');
      if (!isSimulated) {
        unawaited(
          voice?.enqueue('Glasses connected.', sourceKey: _voiceSource),
        );
      }
    } on Exception {
      _lostLink(generation, attempt);
    }
  }

  void _handlePacket(List<int> bytes) {
    final receivedAt = _clock();
    GlassesDeviceHealth? nextHealth;
    try {
      final packet = profile.parse(bytes, receivedAt, simulated: isSimulated);
      _retries = 0;
      nextHealth = packet.health;
      _readings.add(packet.reading);
    } on FormatException {
      _readings.add(
        ObstacleReading(
          distanceMeters: null,
          level: null,
          receivedAt: receivedAt,
          isSimulated: isSimulated,
        ),
      );
    }

    if (health?.batteryPercent != nextHealth?.batteryPercent ||
        health?.reportedStatus != nextHealth?.reportedStatus) {
      health = nextHealth;
      notifyListeners();
    }
  }

  void _lostLink(int generation, int attempt) {
    if (!_isCurrent(generation, attempt)) return;
    final peer = _selected;
    final closing = _closeLink();
    if (peer == null || generation != _linkGeneration) return;
    if (_retries >= maxRetries) {
      _selected = null;
      _show(
        GlassesBlePhase.failed,
        'Glasses could not reconnect. Find and connect again.',
      );
      return;
    }
    _retries++;
    _retryTimer = Timer(retryDelay * _retries, () async {
      await closing;
      if (generation == _linkGeneration) _openLink(peer, generation);
    });
    _show(GlassesBlePhase.retrying, 'Glasses connection lost. Reconnecting…');
  }

  Future<void> disconnect() async {
    if (_disposed) return;
    _linkGeneration++;
    _selected = null;
    _retryTimer?.cancel();
    final closing = _closeLink();
    _show(GlassesBlePhase.idle, 'Disconnected. Select glasses to connect.');
    await closing;
  }

  Future<void> _closeScan() {
    _scanGeneration++;
    _scanTimer?.cancel();
    final scan = _scan;
    _scan = null;
    return _closingScan = _closingScan.then((_) => _cancel(scan));
  }

  Future<void> _closeLink() {
    _attemptGeneration++;
    final packets = _packets;
    final link = _link;
    _packets = null;
    _link = null;
    health = null;
    voice?.cancelPendingBySource(_voiceSource);
    _closingLink = _closingLink.then((_) async {
      await _cancel(packets);
      await _cancel(link);
    });
    _setConnected(false);
    return _closingLink;
  }

  Future<void> _cancel(StreamSubscription<Object?>? subscription) async {
    try {
      await subscription?.cancel();
    } on Exception catch (error) {
      debugPrint('Bluetooth subscription cleanup failed: $error');
    }
  }

  void _setConnected(bool connected) {
    if (_connected == connected) return;
    _connected = connected;
    _connection.add(connected);
  }

  void _show(GlassesBlePhase next, String text) {
    phase = next;
    message = text;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _linkGeneration++;
    _retryTimer?.cancel();
    unawaited(_closeScan());
    unawaited(_closeLink());
    unawaited(_connection.close());
    unawaited(_readings.close());
    super.dispose();
  }
}
