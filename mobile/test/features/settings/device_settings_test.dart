import 'package:et_smartglass/features/settings/services/device_runtime.dart';
import 'package:et_smartglass/features/settings/services/device_settings.dart';
import 'package:flutter_test/flutter_test.dart';

const _profile = '''
{"service":"ca5696d0-250d-4817-9f6f-b28a66146250",
"characteristic":"dcb302f1-97c0-4069-af45-b1db8139aaf3","warningField":"level",
"warningCodes":{"0":"clear","1":"caution","2":"danger"}}
''';

void main() {
  test(
    'validates every inbound setting and ignores invalid build defaults independently',
    () {
      for (final url in [
        'http://8.8.8.8/still',
        'http://192.168.1.2:0/still',
        'http://192.168.1.2:65536/still',
        'http://user@192.168.1.2/still',
        'http://192.168.1.2/still?token=x',
      ]) {
        expect(
          () => DeviceSettings.validate(camera: url),
          throwsFormatException,
        );
      }
      expect(
        () => DeviceSettings.validate(walking: 'http://routes.example/route'),
        throwsFormatException,
      );
      for (final port in [0, 65536]) {
        expect(
          () => DeviceSettings.validate(
            walking: 'https://routes.example:$port/route',
          ),
          throwsFormatException,
        );
      }
      expect(
        () => DeviceSettings.validate(ble: '{"service":"bad"}'),
        throwsFormatException,
      );
      expect(
        () => DeviceSettings.validate(timeout: '61'),
        throwsFormatException,
      );
      final defaults = DeviceSettings.buildDefaults(
        camera: 'bad',
        walking: 'https://routes.example/route',
      );
      expect(defaults.cameraEndpoint, isNull);
      expect(defaults.walkingEndpoint?.host, 'routes.example');
      final configured = DeviceSettings.validate(
        camera: 'http://192.168.1.2/still',
        timeout: '17',
        ble: _profile,
      );
      expect(
        DeviceSettings.decode(configured.encode()).bleProfile?.levels,
        hasLength(3),
      );
    },
  );

  test(
    'applies only after persistence, retains state on a failed write and reloads',
    () async {
      String? persisted;
      var fail = false;
      final defaults = DeviceSettings.buildDefaults(
        camera: 'http://192.168.1.2/still',
      );
      DeviceRuntime runtime() => DeviceRuntime(
        defaults: defaults,
        android: false,
        supportsCamera: true,
        read: (_) async => persisted,
        write: (_, value) async {
          if (fail) throw StateError('storage full');
          persisted = value;
        },
      );
      final session = runtime();
      addTearDown(session.dispose);
      final previous = session.camera;
      final next = DeviceSettings.validate(
        camera: 'https://192.168.1.3/new',
        timeout: '4',
      );
      fail = true;
      await expectLater(session.apply(next), throwsStateError);
      expect(session.camera, same(previous));
      fail = false;
      await session.apply(next);
      expect(session.camera?.timeout, const Duration(seconds: 4));
      expect(session.camera?.endpoint.host, '192.168.1.3');

      final reopened = runtime();
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.settings.encode(), next.encode());
      await reopened.reset();
      expect(reopened.camera?.endpoint.host, '192.168.1.2');
      expect(persisted, 'null');
    },
  );
}
