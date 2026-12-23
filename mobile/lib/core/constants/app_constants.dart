/// Application-wide constants for ET-SmartGlass.
class AppConstants {
  AppConstants._();

  // App info
  static const String appName = 'ET-SmartGlass';
  static const String appVersion = '1.0.0';

  // Backend API base URL — configurable via --dart-define=API_BASE_URL=...
  // Emulator: http://10.0.2.2:8000 | ADB reverse: http://127.0.0.1:8000 | LAN: http://<HOST_LAN_IP>:8000
  static const String defaultDevBaseUrl = 'https://et-smartglass-api.onrender.com';
  static const String adbReverseBaseUrl = 'http://127.0.0.1:8000';
  static const String backendBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: defaultDevBaseUrl,
  );
  static const bool useMockAi = bool.fromEnvironment(
    'USE_MOCK_AI',
    defaultValue: false,
  );
  static const String apiVersion = '/api/v1';

  // Endpoint paths (aligned with FastAPI backend Phase 2.6)
  static const String healthEndpoint = '$apiVersion/health';
  static const String describeEndpoint = '$apiVersion/ai/describe';
  static const String askEndpoint = '$apiVersion/ai/ask';

  // HTTP timeouts (milliseconds)
  // Backend AI timeout is 90s; Dio receiveTimeout is 95s so server 504s arrive cleanly.
  static const int connectTimeoutMs = 10000;
  static const int sendTimeoutMs = 20000;
  static const int receiveTimeoutMs = 95000;

  // Input & image constraints (aligned with backend validation defaults)
  static const int maxImageSizeBytes = 5 * 1024 * 1024; // 5 MB
  static const int targetImageWidth = 1280;
  static const int imageQuality = 85;
  static const int maxQuestionLength = 500;
  static const String defaultLanguage = 'en';

  // Backend rate-limit reference (Free Tier)
  static const int rateLimitPerMinute = 5;
  static const int rateLimitPerDay = 20;
  static const int duplicateCooldownSeconds = 5;

  // Camera device (ESP32-CAM) — placeholder until Abdurahman & hardware team confirm
  static const String cameraDeviceIp = '<CAMERA_LOCAL_IP>';
  static const String cameraSnapshotPath = '/<CAPTURE_ENDPOINT>';

  // SQLite database
  static const String dbName = 'et_smartglass.db';
  static const int dbVersion = 1;

  // SQLite table names
  static const String tableHistory = 'history';
  static const String tablePreferences = 'preferences';

  // Preference keys
  static const String prefTtsSpeed = 'tts_speed';
  static const String prefTtsPitch = 'tts_pitch';
  static const String prefHighContrast = 'high_contrast';
  static const String prefSaveHistory = 'save_history';
}
