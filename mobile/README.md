# ET-SmartGlass — Mobile Application

**Developer:** Kalkidan Fekadu Alemu  
**Framework:** Flutter (Dart)  
**Target:** Android

---

## Features

## Prerequisites

- **Flutter SDK**: `3.50.3` (or compatible matching `Dart SDK ^3.12.0`)
- **Android SDK** (for building/running on Android emulator or physical device)
- **FastAPI Backend**: Running from `backend/` (defaults to port `8000`)

## Configuration (`--dart-define`)

No API keys are stored in the Flutter app. Configure backend connectivity at build/run time:

| Target Environment | `--dart-define=API_BASE_URL=...` | Notes |
|---|---|---|
| Home screen | ✅ Done | 5 feature buttons with accessibility labels |
| Describe | ✅ Done | Sends image to backend, auto-speaks result |
| Ask | ✅ Done | Image + question to backend, auto-speaks answer |
| Read (OCR) | ✅ Done | On-device ML Kit OCR, auto-speaks extracted text |
| Settings | ✅ Done | TTS speed/pitch, history toggle, high contrast |
| Camera | 🔲 Phase 4 | Shell ready — waiting for Abdurahman's ESP32-CAM service |
| Bluetooth | 🔲 Phase 4 | Shell ready — waiting for Abdurahman's BLE service |
| Navigation | 🔲 Phase 4 | Shell ready — waiting for Abdurahman's GPS service |
| TTS | ✅ Done | Auto-speaks all AI and OCR results |
| STT | 🔲 Phase 4 | Waiting for Abdurahman's STT service |

---

## Project Structure

```
mobile/
├── lib/
│   ├── core/
│   │   ├── constants/       # App constants, route names
│   │   ├── router/          # GoRouter navigation
│   │   ├── services/        # API, database, TTS services
│   │   ├── theme/           # Accessible dark theme
│   │   └── utils/           # Image utilities
│   ├── features/
│   │   ├── ai_assistant/    # Describe and Ask screens
│   │   ├── bluetooth/       # BLE status screen (shell)
│   │   ├── camera/          # Camera screen (shell)
│   │   ├── home/            # Home screen
│   │   ├── navigation/      # GPS navigation screen (shell)
│   │   ├── settings/        # Settings screen
│   │   ├── text_reader/     # Read / OCR screen
│   │   └── voice/           # Reserved for Abdurahman's STT/TTS
│   ├── models/              # API response models
│   └── widgets/             # Reusable widgets
├── test/
│   ├── services/            # API and database tests
│   ├── utils/               # Image utils tests
│   └── widgets/             # Screen widget tests
└── android/
    └── app/src/main/
        └── AndroidManifest.xml  # All permissions
```

---

## Setup

### Requirements
- Flutter 3.50+ (`flutter --version`)
- Android SDK 36
- Android device or emulator (API 26+)

### Install dependencies
```bash
cd mobile
flutter pub get
```

### Run tests
```bash
flutter test
```
All 49 tests pass without a device or internet connection.

### Run on device
```bash
# Standard
flutter run

# If NDK version mismatch
flutter run --android-skip-build-dependency-validation

# With custom backend URL
flutter run --dart-define=API_BASE_URL=http://192.168.1.x:8000
```

---

## Backend Connection

The app connects to Samuel's FastAPI backend for Describe and Ask features.

| Environment | URL |
|---|---|
| Android Emulator | `http://10.0.2.2:8000` (default) |
| Real device (USB) | `http://127.0.0.1:8000` with ADB reverse |
| Real device (WiFi) | `http://<laptop-ip>:8000` |

Set the URL at build time:
```bash
flutter run --dart-define=API_BASE_URL=http://192.168.1.100:8000
```

---

## Permissions

All Android permissions are declared in `android/app/src/main/AndroidManifest.xml`:

- `INTERNET` — backend API calls
- `CAMERA` — image capture
- `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE` — gallery access
- `BLUETOOTH_*` — ESP32 BLE connection
- `ACCESS_FINE_LOCATION` — GPS navigation
- `RECORD_AUDIO` — Speech-to-Text

---

## Accessibility

- All buttons have `Semantics` labels for TalkBack
- Minimum 64dp button height
- High contrast mode available in Settings
- TTS auto-speaks all AI and OCR results
- Large text throughout (18sp body, 24sp headings)

---

## Tests

```
flutter test
```

| File | Tests |
|---|---|
| `test/widgets/result_card_test.dart` | 5 |
| `test/widgets/home_screen_test.dart` | 5 |
| `test/widgets/ai_screens_test.dart` | 6 |
| `test/services/database_service_test.dart` | 8 |
| `test/services/api_service_test.dart` | 12 |
| `test/utils/image_utils_test.dart` | 8 |
| `test/widget_test.dart` | 1 |
| **Total** | **49** |

---

## Integration Notes for Abdurahman

See `docs/integration/KALKIDAN_INTEGRATION_NOTES.md` for how to plug in BLE, STT, ESP32-CAM, and GPS services into the existing screen shells.
