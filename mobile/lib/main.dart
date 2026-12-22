import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:go_router/go_router.dart';
import 'core/router/app_router.dart';
import 'core/services/database_service.dart';
import 'core/theme/app_theme.dart';
import 'features/settings/services/device_runtime.dart';
import 'features/settings/services/device_settings.dart';
import 'features/voice/services/android_speech_engine.dart';
import 'features/voice/services/speech_input_service.dart';
import 'features/voice/services/voice_feedback_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final highContrastNotifier = ValueNotifier<bool>(false);
  try {
    highContrastNotifier.value = await DatabaseService.instance
        .isHighContrastEnabled();
  } catch (e) {
    debugPrint('Startup preference load skipped: $e');
  }

  final android = !kIsWeb && Platform.isAndroid;
  final voice = android
      ? VoiceFeedbackService(
          engine: AndroidSpeechEngine(
            readPreference: DatabaseService.instance.getPreference,
          ),
        )
      : null;
  final voiceInput = android ? SpeechInputService() : null;

  final runtime = DeviceRuntime(
    defaults: DeviceSettings.buildDefaults(),
    read: DatabaseService.instance.getPreference,
    write: DatabaseService.instance.setPreference,
    android: android,
    supportsCamera: !kIsWeb,
    voice: voice,
  );
  await runtime.load();

  runApp(
    ETSmartGlassApp(
      highContrastNotifier: highContrastNotifier,
      router: createAppRouter(
        highContrastNotifier: highContrastNotifier,
        voice: voice,
        voiceInput: voiceInput,
        deviceRuntime: runtime,
      ),
    ),
  );
}

class ETSmartGlassApp extends StatelessWidget {
  final ValueNotifier<bool>? highContrastNotifier;
  final GoRouter? router;

  const ETSmartGlassApp({super.key, this.highContrastNotifier, this.router});

  @override
  Widget build(BuildContext context) {
    final activeRouter = router ?? appRouter;
    final notifier = highContrastNotifier;

    if (notifier == null) {
      return MaterialApp.router(
        title: 'ET-SmartGlass',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        routerConfig: activeRouter,
      );
    }

    return ValueListenableBuilder<bool>(
      valueListenable: notifier,
      builder: (_, highContrast, _) {
        return MaterialApp.router(
          title: 'ET-SmartGlass',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.themeFor(highContrast: highContrast),
          routerConfig: activeRouter,
        );
      },
    );
  }
}
