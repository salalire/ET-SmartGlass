# Integration Notes — Kalkidan Fekadu Alemu

**For:** Abdurahman Mifta  
**Purpose:** How to plug BLE, TTS, Camera, and GPS services into the Flutter app

---

## Overview

The Flutter app has four screen shells waiting for Abdurahman's services:

| Screen | File | Waiting for |
|---|---|---|
| Camera | `lib/features/camera/screens/camera_screen.dart` | ESP32-CAM HTTP snapshot service |
| Bluetooth | `lib/features/bluetooth/screens/bluetooth_screen.dart` | BLE sensor streams |
| Navigation | `lib/features/navigation/screens/navigation_screen.dart` | GPS pedestrian routing |
| All screens | TTS already implemented | ✅ Done — `TtsService` |

---

## Integration Interfaces

Samuel defined these abstract interfaces in:
`lib/core/services/integration_interfaces.dart`

```dart
// Plug ESP32-CAM HTTP client here
abstract interface class CameraImageSource {
  Future<File?> captureSnapshot();
}

// TTS — already implemented by Kalkidan
abstract interface class VoiceFeedbackPort {
  Future<void> speak(String text);
  Future<void> stop();
}

// STT — implement and pass to AskScreen
abstract interface class VoiceInputPort {
  Future<String?> listenForQuestion();
}

// BLE — implement and pass to BluetoothScreen
abstract interface class HardwareStatusPort {
  Stream<bool> get connectionStatusStream;
}
```

---

## How to Plug In Each Service

### 1. ESP32-CAM Camera Service

Create your service in `lib/features/camera/services/esp32_camera_service.dart`:

```dart
class Esp32CameraService implements CameraImageSource {
  @override
  Future<File?> captureSnapshot() async {
    // Your HTTP retrieval implementation here
  }
}
```

Then update `lib/features/camera/screens/camera_screen.dart` to use it.

---

### 2. BLE Sensor Service

Create your service in `lib/features/bluetooth/services/ble_service.dart`:

```dart
class BleService implements HardwareStatusPort {
  @override
  Stream<bool> get connectionStatusStream {
    // Your BLE connection stream here
  }
}
```

Then update `lib/features/bluetooth/screens/bluetooth_screen.dart` to display:
- Connection status (connected / disconnected)
- Distance sensor readings
- Warning levels (Safe / Caution / Danger)
- Battery status

---

### 3. STT for Ask Screen

The Ask screen has a question text field. Add a microphone button that calls your STT service:

```dart
class SttService implements VoiceInputPort {
  @override
  Future<String?> listenForQuestion() async {
    // Your STT implementation here
  }
}
```

Pass the result into `_questionController.text` in `ask_screen.dart`.

---

### 4. GPS Navigation Service

Create your service in `lib/features/navigation/services/navigation_service.dart` and update `navigation_screen.dart` to display:
- Destination input
- Turn-by-turn directions
- Current GPS location

---

## TTS Service (Already Done)

Kalkidan's TTS service is at `lib/core/services/tts_service.dart`.

**How to use it in your code:**

```dart
// Speak any text
await TtsService.instance.speak('Turn left in 50 metres.');

// Stop speaking
await TtsService.instance.stop();
```

TTS is already wired into:
- Describe screen — auto-speaks AI description
- Ask screen — auto-speaks AI answer
- Read screen — auto-speaks OCR text + Speak/Stop buttons
- Settings screen — speaks "Settings saved" on save

---

## Shared Data Flow

```
Camera frame (Abdurahman) 
  → Kalkidan's Camera UI 
  → ApiService.describe() / ApiService.ask() (Samuel's backend)
  → TtsService.speak(result) (Kalkidan's TTS)

Camera frame (Abdurahman)
  → Kalkidan's Read UI
  → ML Kit OCR (on-device)
  → TtsService.speak(text) (Kalkidan's TTS)

BLE sensor data (Abdurahman)
  → Kalkidan's Bluetooth UI
  → Display distance + warnings

GPS directions (Abdurahman)
  → Kalkidan's Navigation UI
  → TtsService.speak(direction) (Kalkidan's TTS)
```

---

## Contact

Any questions about the Flutter UI or integration interfaces — ask Kalkidan Fekadu Alemu.
