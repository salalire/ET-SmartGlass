class GlassesBlePeer {
  final String id;
  final String name;

  const GlassesBlePeer(this.id, this.name);
}

enum GlassesBleLink { connecting, connected, disconnected }

class GlassesBleException implements Exception {
  final String message;

  const GlassesBleException(this.message);
}

abstract interface class GlassesBleTransport {
  bool get isSimulated;
  Future<void> requestAccess();
  Stream<GlassesBlePeer> scan();

  /// Cancelling the link subscription disconnects the physical device.
  Stream<GlassesBleLink> connect(GlassesBlePeer peer);
  Stream<List<int>> notifications(GlassesBlePeer peer);
}
