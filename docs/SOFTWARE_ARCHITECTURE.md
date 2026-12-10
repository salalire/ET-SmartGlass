# ET-SmartGlass — Software Architecture

**Project:** ET-SmartGlass (AASTU — IETP Group 60)  
**Purpose:** Concise architectural overview of the software components, communication boundaries, and online/offline responsibilities.

---

## 1. Overall System Architecture

ET-SmartGlass separates real-time safety-critical hardware control from high-level intelligence, user interaction, and internet-connected AI processing across three tiers:

1. **Smart Glasses Hardware (Managed by Electrical & Electromechanical Engineering):**
   - **ESP32-CAM (or agreed camera module):** Captures environmental images and serves snapshots over local Wi-Fi/HTTP.
   - **ESP32 Microcontroller + Distance Sensors + Vibration Motor:** Performs local obstacle detection and triggers immediate vibration alerts; publishes non-safety-critical telemetry over Bluetooth Low Energy (BLE).
2. **Flutter Android Mobile Application (Software Engineering):**
   - Central hub bridging the user, smart glasses hardware, local device sensors (GPS, microphone, speaker), local persistence (SQLite), and the backend API.
3. **FastAPI Backend & Vision AI Service (Software Engineering):**
   - Stateless/transient-image API gateway that validates and preprocesses images, secures AI credentials, and communicates with an external vision-capable AI API.

```text
+-------------------------------------------------------------------+
|                      SMART GLASSES HARDWARE                       |
|  [Camera / ESP32-CAM]          [Distance Sensors + ESP32 + Motor] |
|     Local Wi-Fi / HTTP                  Local Obstacle Loop       |
|             |                           +--> Vibration Alerts     |
|             |                           +--> BLE Telemetry        |
+-------------|-----------------------------------|-----------------+
              |                                   |
              v (Local Wi-Fi)                     v (BLE)
+-------------------------------------------------------------------+
|                   FLUTTER ANDROID APPLICATION                     |
|  +--------------+  +---------------+  +------------------------+  |
|  | Camera Client|  | BLE Service   |  | Voice (STT/TTS) & GPS  |  |
|  +------+-------+  +-------+-------+  +-----------+------------+  |
|         |                  |                      |               |
|         +------------------+----------------------+               |
|                            |                                      |
|         +------------------v------------------+                   |
|         | Accessible UI, State & SQLite Cache |                   |
|         +------------------+------------------+                   |
+----------------------------|--------------------------------------+
                             | HTTPS / REST (Multipart Image + JSON)
                             v
+-------------------------------------------------------------------+
|                         FASTAPI BACKEND                           |
|  [Validation & Image Prep] -> [AI Provider Adapter]               |
+----------------------------|--------------------------------------+
                             | Server-Side API Key
                             v
+-------------------------------------------------------------------+
|                  EXTERNAL VISION-CAPABLE AI API                   |
+-------------------------------------------------------------------+
```

---

## 2. Flutter Mobile Application (`mobile/`)

The mobile application targets Android smartphones and is structured using a feature-first layout:

- **`core/`:** Shared constants, theme tokens, accessibility helpers, SQLite database utilities, HTTP client configuration, and global error/logging handlers.
- **`features/`:** Self-contained modules for `home`, `camera`, `ai_assistant` (Describe & Ask), `text_reader` (Read/OCR), `navigation`, `voice`, `bluetooth`, and `settings`.
- **`models/` & `widgets/`:** Shared Dart data models (sensor telemetry, AI responses, navigation steps) and reusable TalkBack-friendly UI widgets.

**Key Design Principles:**
- **Accessibility-First UI:** Large touch targets, semantic labels for TalkBack, minimal visual clutter, and consistent audio confirmation.
- **Voice-First Coordination:** A centralized audio feedback manager prevents overlapping speech between AI responses, navigation instructions, and hardware status alerts.
- **Local Persistence (SQLite):** Stores user preferences (speech rate, verbosity, paired device identifiers) and recent AI response history for quick offline replay.

---

## 3. FastAPI Backend (`backend/`)

The Python/FastAPI backend isolates external AI dependencies and credentials from the mobile client:

- **`app/api/routes/`:** Versioned REST endpoints for `health`, `describe`, and `ask` (plus optional `read`/OCR fallback support if needed).
- **`app/schemas/`:** Pydantic models enforcing strict input validation and predictable JSON responses/errors.
- **`app/services/`:** Image validation/preprocessing (MIME check, size cap, resizing/compression) and the Vision AI service adapter.
- **`app/core/`:** Environment-based settings (`API keys`, timeouts, upload limits, rate limits) and centralized exception handling.

**Security & Privacy Boundaries:**
- All AI provider credentials remain strictly on the backend via environment variables.
- Uploaded images are processed transiently in memory without permanent storage unless explicitly required for opt-in debugging.

---

## 4. AI Service Integration

- **Initial Approach:** Uses an existing vision-capable AI API rather than training custom vision models from scratch, accelerating delivery and maintaining high accuracy across diverse Ethiopian indoor/outdoor scenes and text signs.
- **Provider Abstraction:** The backend wraps the AI provider behind a dedicated service interface so prompt tuning, model selection, or provider switching requires no changes to the Flutter client.
- **Mode Specialization:**
  - **Describe (Backend Core AI):** Produces concise, hazard- and context-aware summaries of the user's surroundings.
  - **Ask (Backend Core AI):** Answers a user's spoken question grounded in the captured image.
  - **Read / OCR (Flutter Text Recognition):** Extracts and orders visible text cleanly via the Flutter `text_reader` module (with optional backend Vision AI fallback if needed) for natural Text-to-Speech reading.

---

## 5. Camera Communication

- **Transport:** Local Wi-Fi + HTTP between the smart glasses camera module (e.g., ESP32-CAM) and the smartphone.
- **Flow:** On user request (tap or voice command), the mobile camera service fetches a single still frame from the camera's HTTP snapshot endpoint and passes it to the UI preview and backend upload pipeline.
- **Contract Placeholders (Pending Hardware Confirmation):**
  - Host / Discovery: `<CAMERA_LOCAL_IP_OR_MDNS>`
  - Snapshot Endpoint: `http://<CAMERA_LOCAL_IP_OR_MDNS>/<CAPTURE_ENDPOINT>`
  - Expected Format & Resolution: `<IMAGE_FORMAT>` / `<TARGET_RESOLUTION>`

---

## 6. BLE Communication

- **Transport:** Bluetooth Low Energy (BLE) between the ESP32 sensor controller and the Flutter mobile app.
- **Purpose:** Streams non-safety-critical distance measurements, obstacle warning states, and device health/battery status to the smartphone for optional display or spoken announcements, while managing resilient background reconnection.
- **Contract Placeholders (Pending Hardware Confirmation):**
  - Service UUID: `<BLE_SERVICE_UUID>`
  - Sensor / Status Characteristic UUIDs: `<BLE_SENSOR_CHAR_UUID>`, `<BLE_STATUS_CHAR_UUID>`
  - Payload Schema & Units: `<PAYLOAD_FORMAT>` / `<DISTANCE_UNITS>` / `<WARNING_LEVELS>`

---

## 7. GPS and Voice Services

- **GPS & Pedestrian Navigation:** Uses the smartphone's native GPS receiver paired with a pedestrian routing service suitable for use in Ethiopia. Turn-by-turn steps are delivered via audio prompts and degrade gracefully when GPS accuracy drops or connectivity is limited.
- **Voice Interaction (STT & TTS):**
  - **Speech-to-Text (STT):** Captures voice commands (mode switching, stop audio) and spoken questions for **Ask** mode.
  - **Text-to-Speech (TTS):** Converts AI responses, extracted text, navigation cues, and connection alerts into clear spoken output, coexisting cleanly with Android TalkBack.

---

## 8. Online vs. Offline Responsibilities

| Capability | Offline (No Internet) | Smartphone Disconnected | Primary Component |
|---|---|---|---|
| **Obstacle Detection & Vibration Alerts** | **Fully Operational** | **Fully Operational** | ESP32 Firmware (Hardware) |
| **BLE Sensor Status Streaming** | **Operational** (Local BLE) | N/A | ESP32 + Flutter BLE |
| **Camera Image Capture** | **Operational** (Local Wi-Fi) | N/A | ESP32-CAM + Flutter Camera |
| **TTS Audio Playback & Saved History** | **Operational** (On-device TTS / SQLite) | N/A | Flutter Mobile App |
| **Basic STT Voice Commands** | Dependent on device offline speech pack | N/A | Flutter Voice Service |
| **AI Describe / Ask** | Unavailable (graceful audio notice) | Unavailable | FastAPI + Vision AI API |
| **OCR / Text Reading (Read)** | Operational with on-device Flutter OCR (offline-capable) | N/A | Flutter `text_reader` (+ optional FastAPI) |
| **GPS Route Calculation** | Requires internet (cached/active route can continue via GPS) | Unavailable | Flutter GPS + Routing Service |
