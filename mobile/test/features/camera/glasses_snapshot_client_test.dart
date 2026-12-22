import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:et_smartglass/features/camera/services/glasses_snapshot_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _LocalHttp extends HttpOverrides {}

Future<File> _capture(GlassesSnapshotClient client) =>
    HttpOverrides.runWithHttpOverrides(client.captureSnapshot, _LocalHttp());

Future<List<int>> _pixel(int color) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(ui.Color(color), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(1, 1);
  final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  return data.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late GlassesSnapshotClient client;
  late Uri endpoint;
  late Future<void> Function(HttpRequest) respond;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    endpoint = Uri.parse('http://127.0.0.1:${server.port}/still');
    client = GlassesSnapshotClient(endpoint);
    server.listen((request) => unawaited(respond(request)));
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('returns different stills after a changed scene', () async {
    final firstFrame = await _pixel(0xff0000ff);
    final nextFrame = await _pixel(0xffff0000);
    var requests = 0;
    respond = (request) async {
      expect(request.uri.path, '/still');
      expect(
        request.headers.value(HttpHeaders.cacheControlHeader),
        contains('no-cache'),
      );
      request.response.add(requests++ == 0 ? firstFrame : nextFrame);
      await request.response.close();
    };

    final first = await _capture(client);
    addTearDown(() => first.parent.delete(recursive: true));
    final second = await _capture(client);
    addTearDown(() => second.parent.delete(recursive: true));
    expect(first.path, isNot(second.path));
    expect(await first.readAsBytes(), firstFrame);
    expect(await second.readAsBytes(), nextFrame);
    expect(requests, 2);
  });

  test(
    'rejects malformed, oversized and redirected responses, then recovers',
    () async {
      final frame = await _pixel(0xff00ffff);
      var requestNumber = 0;
      respond = (request) async {
        final response = request.response;
        switch (requestNumber++) {
          case 0:
            response.add([0xFF, 0xD8, 0xFF, 0]);
          case 1:
            response.add(List<int>.filled(6 * 1024 * 1024, 0));
          case 2:
            response.statusCode = HttpStatus.found;
            response.headers.set(HttpHeaders.locationHeader, '/cached');
          default:
            response.add(frame);
        }
        try {
          await response.close();
        } on HttpException {
          // The client can abort an oversized response mid-stream.
        }
      };
      for (final message in ['damaged image', '5 MB', 'did not return']) {
        await expectLater(
          _capture(client),
          throwsA(
            isA<GlassesSnapshotException>().having(
              (e) => e.message,
              'message',
              contains(message),
            ),
          ),
        );
      }
      final image = await _capture(client);
      addTearDown(() => image.parent.delete(recursive: true));
      expect(await image.readAsBytes(), frame);
    },
  );

  test(
    'release removes issued snapshots and preserves unrelated files',
    () async {
      final frame = await _pixel(0xff0000ff);
      respond = (request) async {
        request.response.add(frame);
        await request.response.close();
      };
      final issued = await _capture(client);
      final outside = await Directory.systemTemp.createTemp();
      addTearDown(() => outside.delete(recursive: true));
      final unrelated = await File.fromUri(
        outside.uri.resolve('gallery.jpg'),
      ).writeAsString('keep');
      await client.release(unrelated);
      await client.release(issued);
      await client.release(issued);
      expect(await unrelated.exists(), isTrue);
      expect(await issued.exists(), isFalse);
    },
  );

  test('times out without replaying a previous still', () async {
    respond = (_) async {};
    await expectLater(
      _capture(
        GlassesSnapshotClient(
          endpoint,
          timeout: const Duration(milliseconds: 100),
        ),
      ),
      throwsA(
        isA<GlassesSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('timed out'),
        ),
      ),
    );
  });

  test('requires local numeric IPv4 without credentials', () {
    for (final url in [
      'http://example.com/still',
      'http://8.8.8.8/still',
      'http://user@192.168.1.1/still',
    ]) {
      expect(() => GlassesSnapshotClient(Uri.parse(url)), throwsArgumentError);
    }
  });
}
