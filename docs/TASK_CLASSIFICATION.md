# ET-SmartGlass — Software Engineering Task Classification

**Project:** ET-SmartGlass (AI-Assisted Smart Glasses for People with Visual Impairments in Ethiopia)  
**Institution:** Addis Ababa Science and Technology University (AASTU)  
**Group:** Integrated Engineering Team Project (IETP) — Group 60  
**Document Purpose:** Software Engineering scope definition, architecture alignment, and task ownership classification.

---

## 1. Introduction

ET-SmartGlass is an interdisciplinary assistive technology project developed by IETP Group 60 at Addis Ababa Science and Technology University (AASTU). It combines smart glasses hardware (camera, distance sensors, ESP32-based controller, and vibration motor) with a smartphone application, backend services, and vision-capable AI to help people with visual impairments understand their surroundings, read text, detect nearby obstacles, and navigate pedestrian routes.

Because ET-SmartGlass spans Electrical, Electromechanical, Mechanical, Civil, Mining, and Software Engineering disciplines, clear boundaries and unambiguous ownership are essential. This document defines the complete Software Engineering scope, establishes individual and shared responsibilities across the three Software Engineering team members, maps cross-module dependencies, and outlines development phases from planning through final demonstration.

**Scope Boundary — Hardware vs. Software:**  
Electrical and Electromechanical Engineering members are primarily responsible for hardware design, electronic assembly, and microcontroller firmware (including sensor polling, local obstacle threshold logic, and immediate vibration motor activation). The Software Engineering team is responsible for the mobile application, backend services, AI API integration, OCR/text reading, local software persistence, voice and navigation services, and software-side communication interfaces with the hardware. Software Engineering coordinates closely with hardware teams on interface contracts but does not implement microcontroller firmware.

---

## 2. Software Engineering Team

The Software Engineering development team consists exclusively of the following three members:

| # | Name | Department | Primary Focus Area |
|---|---|---|---|
| 1 | **Samuel Lire Bachoro** | Software Engineering | Backend & Core AI (FastAPI Architecture, Vision AI Integration, Scene Description, Visual Q&A, Image Processing, Security & Testing) |
| 2 | **Kalkidan Fekadu Alemu** | Software Engineering | Flutter & Text Recognition (Flutter Architecture, Accessible UI, Camera Interface, OCR & Text Reading, Backend Feature Integration) |
| 3 | **Abdurahman Mifta** | Software Engineering | Device Integration & Navigation (BLE Communication, ESP32 Sensor Integration, Voice Interaction, GPS Navigation, Camera-Device Support) |

No permanent team lead is pre-assigned; technical decisions affecting multiple modules are made collaboratively unless the team explicitly agrees otherwise.

---

## 3. Overall Software Responsibilities

The Software Engineering team owns all off-glasses application logic, backend services, and hardware-facing software adapters:

1. **Backend & Core AI Services (Python/FastAPI):**
   - Expose structured REST API endpoints for AI scene description (**Describe**) and image-based question answering (**Ask**), plus optional backend support if needed for complex OCR fallback.
   - Validate, preprocess, and forward captured images to an existing vision-capable AI API.
   - Safeguard AI provider credentials on the server side, enforce request/upload constraints, avoid unnecessary image retention, and normalize AI responses and errors for the mobile app.

2. **Android Mobile Application & Text Recognition (Flutter/Dart):**
   - Provide an accessible, voice-friendly user interface supporting **Describe** (scene understanding), **Ask** (visual question answering), **Read** (OCR/text reading), **Navigation**, **Camera**, and **Device Status/Settings**.
   - Manage application routing, state, local persistence (SQLite), error presentation, and integration with backend REST APIs.
   - Deliver **OCR and text-reading functionality** to extract, format, and present visible text for spoken reading.

3. **Device Integration, Voice & Navigation (Flutter/Dart):**
   - Retrieve images from the glasses' camera subsystem over local Wi-Fi/HTTP and provide a clean retrieval interface to the Camera UI.
   - Connect to the smart glasses' ESP32 sensor controller over Bluetooth Low Energy (BLE) to display device status and receive non-safety-critical distance/warning telemetry.
   - Deliver Speech-to-Text (STT) input, Text-to-Speech (TTS) audio output, and smartphone GPS pedestrian navigation.

4. **Cross-Discipline Software Interfaces & Quality Assurance:**
   - Co-define and document camera HTTP and BLE GATT interface contracts with Electrical and Electromechanical Engineering.
   - Verify offline hardware safety independence (obstacle warnings remain operational without phone or internet connectivity), accessibility compliance, and end-to-end system performance.

---

## 4. Technology Stack

The following proposed technology stack guides initial planning and repository structure. Components may be adjusted collaboratively if hardware compatibility or integration testing reveals constraints.

| Component | Proposed Technology | Primary Software Purpose |
|---|---|---|
| Mobile Application | Flutter | Cross-platform UI framework targeting Android smartphones |
| Mobile Language | Dart | Application logic, state management, OCR integration, and service layers |
| Backend Runtime | Python | Server-side processing and Core AI API orchestration |
| Backend Framework | FastAPI | Typed REST API endpoints, validation, and OpenAPI docs |
| Core AI Integration | Existing vision-capable AI API | Scene description and image-based question answering without custom model training |
| Text Recognition (OCR) | Flutter OCR / Vision Text Service | Extracting readable text from captured images for **Read** mode |
| Camera Communication | Local Wi-Fi / HTTP | Retrieving captured images from the smart glasses camera (e.g., ESP32-CAM) |
| Hardware Communication | Bluetooth Low Energy (BLE) | Receiving sensor readings, warning states, and device status from the ESP32 controller |
| Local Storage | SQLite | Storing local user preferences, recent descriptions/readings, and cached app data |
| Location Services | Smartphone GPS | Acquiring user coordinates for pedestrian routing |
| Voice Input | Speech-to-Text (STT) | Hands-free voice commands and spoken questions for **Ask** mode |
| Voice Output | Text-to-Speech (TTS) | Reading AI descriptions, OCR text, device alerts, and turn-by-turn directions |
| Version Control | Git and GitHub | Collaborative branching, code review, and documentation tracking |

---

## 5. Individual Task Distribution

Every major implementation task has **one clearly identified Primary Owner**. Team members support one another during design reviews, interface alignment, and integration testing.

---

### Developer 1 — Samuel Lire Bachoro (Backend & Core AI)

* **Primary Responsibility:** Backend Architecture, Vision AI Integration, Core AI Features, and API Reliability.
* **Role Description:** Architect, build, secure, and test the FastAPI backend that connects the Flutter application with external vision-capable AI services for scene understanding and visual question answering.

#### Detailed Assigned Tasks

**A. FastAPI Backend Architecture & Development**
- Initialize and structure the FastAPI project inside `backend/` (`app/api/routes/`, `app/core/`, `app/schemas/`, `app/services/`).
- Configure centralized application settings, logging, and environment variable loading.
- Design, document, and implement versioned REST API endpoints (including `health`, `describe`, and `ask`) with Pydantic request/response schemas and OpenAPI/Swagger documentation under `docs/api/`.

**B. Vision AI API Integration**
- Evaluate and integrate the selected existing vision-capable AI API behind a clean service abstraction so provider or model updates do not break mobile contracts.
- Manage API authentication, request construction, response parsing, and normalization into concise, TTS-friendly JSON payloads.

**C. AI Scene Description (`Describe` Mode)**
- Design and implement the scene description pipeline to summarize surroundings, key objects, and relevant spatial context concisely for users with visual impairments.
- Support configurable detail/response formatting aligned with mobile UI and TTS needs.

**D. Image-Based Question Answering (`Ask` Mode)**
- Implement the visual Q&A endpoint and prompt pipeline combining an uploaded image with the user's spoken/text question.
- Ensure direct, accurate, and concise answers grounded in the submitted image.

**E. Image Validation & Processing**
- Validate uploaded image MIME types, dimensions, and maximum file sizes.
- Implement image preprocessing utilities (e.g., orientation correction, compression/resizing, format normalization) to optimize upload latency and Vision AI compatibility.
- Benchmark response latency and output quality across representative indoor, outdoor, and low-light test images.

**F. Backend Security, Error Handling & API Testing**
- Keep all AI provider API keys and secrets strictly on the backend via environment variables (never exposed to the mobile app or committed to Git).
- Enforce upload size/type limits, CORS policies, and basic rate limiting/throttling; process images transiently without unnecessary disk persistence.
- Implement consistent structured HTTP error responses for timeouts, invalid uploads, rate limits, and upstream AI failures.
- Write unit tests for validation, preprocessing, and AI response parsing, plus FastAPI `TestClient` integration tests using mocks and controlled live-API verification runs; document backend setup and `.env.example`.

#### Supporting & Integration Responsibilities
- **Supporting:** Assist Kalkidan with mobile HTTP client integration, multipart image uploads, error-code mapping, and optional backend OCR endpoint support if needed; coordinate with Abdurahman so Core AI outputs format cleanly for TTS playback.
- **Integration:** Own Backend-to-Vision-AI integration and server-side API contract verification with the Flutter mobile client.

#### Expected Deliverables
- Working FastAPI backend foundation in `backend/`.
- Documented REST API endpoints and Pydantic schemas (`docs/api/`).
- Vision AI integration service powering **Describe** and **Ask** modes.
- Image validation and preprocessing utilities.
- Security controls, centralized error handling, and `.env.example` setup docs.
- Automated backend unit and API test suite (`backend/tests/`).

#### Testing Responsibilities
- Unit tests for image validation, preprocessing, schema checks, and AI service wrappers.
- API endpoint tests covering valid requests, malformed/oversized uploads, upstream AI timeouts, and error payloads.
- Latency and payload benchmarking for mobile responsiveness.

#### Dependencies on Other Developers
- Needs expected image format, resolution constraints, and request metadata requirements (e.g., question payload for Ask mode) from **Kalkidan Fekadu Alemu** and **Abdurahman Mifta** (ESP32-CAM image characteristics).

---

### Developer 2 — Kalkidan Fekadu Alemu (Flutter & Text Recognition)

* **Primary Responsibility:** Flutter Application Architecture, Accessible User Interface, OCR & Text Reading, and Backend API Integration.
* **Role Description:** Architect and develop the Flutter Android application, accessible user-facing screens, camera interface, OCR/text-reading functionality, local persistence, and integration with backend REST APIs.

#### Detailed Assigned Tasks

**A. Flutter Application Architecture & Development**
- Initialize and organize the Flutter project inside `mobile/` following the feature-first structure (`core/`, `features/`, `models/`, `widgets/`).
- Establish state management, dependency wiring, routing across all modules (`home`, `camera`, `ai_assistant`, `text_reader`, `navigation`, `voice`, `bluetooth`, `settings`), and shared theme/widget components.
- Implement local SQLite storage for user preferences, saved readings/descriptions, and offline history.

**B. User Interface & Accessibility**
- Prioritize accessible, low-cognitive-load interactions designed for blind and low-vision users.
- Configure TalkBack semantic labels, logical focus order, high-contrast styling, and large touch targets across every screen.
- Coordinate with Abdurahman so UI actions align cleanly with voice commands and TTS audio feedback.

**C. Home Screen & Feature Interfaces**
- Develop the Home screen and primary navigation across **Describe**, **Ask**, **Read**, **Navigation**, and **Settings**.
- Build feature screens for AI responses (Describe/Ask), text reading (Read), device connection/BLE status displays, and user-facing loading/error/offline states.

**D. Camera Interface**
- Develop the mobile camera interface screens, capture triggers, image preview, and state feedback.
- Integrate Abdurahman's camera-device HTTP retrieval service (and smartphone camera fallback if needed during testing) into the Describe, Ask, and Read capture workflows.

**E. OCR & Text-Reading Functionality (`Read` Mode)**
- Own the end-to-end **Read** (text recognition / OCR) feature under `features/text_reader/`.
- Evaluate and implement OCR extraction for visible signs, labels, menus, and documents (using Flutter on-device OCR capabilities for fast/offline reading, with optional backend Vision AI fallback if coordinated with Samuel for difficult scenes).
- Clean, order, and display extracted text cleanly in the UI, persist recent readings locally if enabled, and forward text to Abdurahman's TTS service for spoken playback.

**F. Integration of Flutter Features with Backend APIs**
- Implement the mobile REST HTTP client (`core/services/`) following Samuel's OpenAPI/Markdown contract.
- Connect the **Describe** and **Ask** interfaces (and any optional backend endpoint) to FastAPI, handling multipart image uploads, request timeouts, retries, and user-friendly error/offline messages.

#### Supporting & Integration Responsibilities
- **Supporting:** Review REST API schemas and error formats with Samuel; integrate Abdurahman's BLE telemetry, voice triggers, and GPS navigation views smoothly into the Flutter UI.
- **Integration:** Own Flutter-to-Backend API integration, Camera UI integration with the camera-device retrieval client, and Read-mode OCR-to-TTS integration.

#### Expected Deliverables
- Structured Flutter application in `mobile/` with routing, theme, reusable accessible widgets, and SQLite local persistence.
- Accessible Home, Describe, Ask, Read, Camera, Navigation, Bluetooth status, and Settings interfaces.
- Working OCR and text-reading module (`features/text_reader/`).
- Mobile HTTP client integrated with FastAPI Core AI endpoints.
- Flutter unit, widget, and feature integration tests (`mobile/test/`).

#### Testing Responsibilities
- Unit and widget tests for routing, UI state transitions, OCR text formatting/parsing, SQLite persistence, and API client error handling.
- Accessibility verification with Android TalkBack (semantic labels, focus navigation, contrast).
- Integration testing of Describe/Ask flows against mock and live FastAPI endpoints, plus Read-mode tests on sample text images.

#### Dependencies on Other Developers
- Needs finalized FastAPI endpoint contracts, request/response schemas, and error formats from **Samuel Lire Bachoro**.
- Needs the ESP32-CAM snapshot retrieval service interface from **Abdurahman Mifta** to feed glasses camera frames into the Camera Interface.
- Needs BLE status/sensor streams, STT/TTS services, and GPS navigation data/callbacks from **Abdurahman Mifta**.

---

### Developer 3 — Abdurahman Mifta (Device Integration & Navigation)

* **Primary Responsibility:** Hardware Communication (BLE & Camera-Device Networking), Voice Interaction, and GPS Navigation.
* **Role Description:** Build the mobile-side communication services connecting the Flutter app to the smart glasses hardware (BLE sensors and Wi-Fi camera), and implement voice interaction (STT/TTS) and smartphone GPS navigation.

#### Detailed Assigned Tasks

**A. Bluetooth Low Energy (BLE) Communication**
- Evaluate and select a Flutter BLE library compatible with target Android versions.
- Implement BLE scanning, device discovery, connection management, controlled disconnection, and resilient automatic reconnection.
- Subscribe to ESP32 GATT characteristics and expose connection-state streams for the mobile UI.

**B. ESP32 Sensor Communication & Integration**
- Define Dart sensor data models (distance measurements, warning levels, timestamps, battery/device health status).
- Parse and validate incoming BLE payloads according to the agreed hardware protocol and expose clean sensor/status streams to Kalkidan's UI and the TTS alert queue.
- Coordinate with Electrical and Electromechanical Engineering to finalize the BLE protocol under `docs/bluetooth/`.

> **Critical Safety Boundary:** The ESP32 hardware controller is solely responsible for local distance threshold checks and immediate physical vibration alerts. Software Engineering **must not** implement microcontroller firmware and **must not** make the smartphone app responsible for safety-critical obstacle detection.

**C. Voice Interaction (Speech-to-Text & Text-to-Speech)**
- Evaluate and integrate Flutter Speech-to-Text (STT) and Text-to-Speech (TTS) libraries, considering offline/low-latency behavior.
- Implement voice command recognition (e.g., triggering Describe, Ask, Read, Navigate, or stopping speech) and spoken question capture for **Ask** mode.
- Implement a centralized TTS feedback queue/manager to speak AI descriptions, OCR extracted text, navigation cues, and BLE connection notices without overlapping audio, coexisting cleanly with Android TalkBack.

**D. GPS & Pedestrian Navigation Functionality**
- Evaluate mapping and pedestrian routing services accessible in Ethiopia (considering bandwidth, offline resilience, and API constraints).
- Implement smartphone GPS permission handling, location streaming, and accuracy checks.
- Integrate pedestrian route calculation and turn-by-turn instruction progression delivered via TTS, with graceful fallback on GPS or network loss.

**E. Camera-Device Communication Support**
- Coordinate with the camera hardware team (ESP32-CAM or selected module) to define and document the HTTP capture contract (`docs/camera/`).
- Implement the mobile-side Wi-Fi/HTTP networking service to discover/connect to the camera device and retrieve still image snapshots reliably.
- Provide a clean Dart camera-device service interface for Kalkidan's Camera Interface.

**F. Hardware & Subsystem Integration Testing**
- Write unit tests for BLE payload parsing, sensor models, voice queue logic, and navigation step formatting.
- Execute hardware-in-the-loop tests for BLE reconnection, ESP32 sensor reception, and ESP32-CAM HTTP image retrieval, documenting issues and solutions under `docs/integration/`.

#### Supporting & Integration Responsibilities
- **Supporting:** Provide Kalkidan with clean Dart service APIs and reactive streams for BLE, camera snapshots, STT/TTS, and navigation; share real ESP32-CAM image format/resolution characteristics with Samuel and Kalkidan.
- **Integration:** Own Hardware-to-Mobile integration (BLE sensor telemetry + Wi-Fi camera-device retrieval), Voice-to-App/TTS audio routing, and GPS pedestrian routing integration.

#### Expected Deliverables
- Flutter BLE service (`features/bluetooth/` / `core/services/`).
- Dart sensor models and BLE payload parser (`models/`).
- ESP32-CAM Wi-Fi/HTTP client service (`features/camera/`).
- Voice interaction services: STT command handler and centralized TTS manager (`features/voice/`).
- GPS location and pedestrian navigation service (`features/navigation/`).
- Hardware interface docs (`docs/bluetooth/`, `docs/camera/`) and integration test reports (`docs/integration/`, `mobile/test/`).

#### Testing Responsibilities
- Unit tests for BLE parsers, sensor models, TTS queue prioritization, and navigation state logic.
- Hardware-in-the-loop tests for BLE stability/reconnection and Wi-Fi camera snapshot latency.
- Practical walkthrough tests for GPS routing accuracy, spoken directions, and STT/TTS performance.

#### Dependencies on Other Developers
- Needs finalized BLE GATT service/characteristic UUIDs, payload schema, and warning levels from **Electrical/Electromechanical Engineering** (using placeholders until provided).
- Needs finalized ESP32-CAM HTTP snapshot endpoint, image format, and Wi-Fi/IP discovery mechanism from the **Camera Hardware Team** (using placeholders until provided).
- Needs UI navigation hooks, Read-mode text output, and TalkBack coordination from **Kalkidan Fekadu Alemu**.
- Needs Core AI response schemas and expected latency characteristics from **Samuel Lire Bachoro** to tune TTS playback and voice timeouts.

---

## 6. Shared Responsibilities

The following responsibilities belong jointly to all three Software Engineering members:

### A. Requirements and Architecture
- Review and maintain shared understanding of the IETP Group 60 proposal and software requirements.
- Jointly approve the overall software architecture (`docs/SOFTWARE_ARCHITECTURE.md`), mobile-to-backend API contract, and mobile-to-hardware interface specs.
- Maintain repository organization and agree on Dart and Python coding conventions and linting rules.

### B. Hardware Integration Coordination
All three developers participate in cross-disciplinary reviews with Electrical and Electromechanical Engineering to finalize interface contracts. **Until hardware teams provide final specifications, placeholders must be used—never invent final UUIDs, IP addresses, or binary packet formats.**

**Camera Interface Parameters to Finalize:**
- Camera module model (e.g., ESP32-CAM or confirmed alternative).
- Image format (e.g., JPEG) and target resolution/compression settings.
- HTTP capture/snapshot endpoint path (placeholder: `http://<CAMERA_LOCAL_IP>/<CAPTURE_ENDPOINT>`).
- Local IP discovery / Wi-Fi mode (e.g., ESP32 Access Point vs. smartphone hotspot + mDNS/static IP).
- Connection timeout, concurrent request limits, and power/heat constraints.

**BLE Interface Parameters to Finalize:**
- BLE device advertised name and Service UUID (placeholder: `<BLE_SERVICE_UUID>`).
- Characteristic UUIDs for sensor readings, warning states, and device status (placeholder: `<BLE_SENSOR_CHAR_UUID>`, `<BLE_STATUS_CHAR_UUID>`).
- Payload encoding format (e.g., UTF-8 JSON, CSV string, or compact binary struct).
- Distance measurement units (e.g., centimeters or meters) and update frequency.
- Obstacle warning level enumeration (e.g., Safe / Caution / Danger) aligned with hardware vibration thresholds.
- Device battery/health status fields and expected reconnection behavior.

### C. AI and Mobile End-to-End Integration
All three members collaborate to verify the complete system pipelines:
- **Core AI Pipeline:** Camera frame retrieved by mobile -> uploaded to FastAPI -> processed by Vision AI (Describe/Ask) -> structured text returned to mobile -> displayed visually and spoken via TTS.
- **Text Reading Pipeline:** Camera frame retrieved by mobile -> processed via OCR (`Read` mode) -> cleaned text displayed and spoken via TTS.
- Graceful handling of network loss, camera disconnection, BLE drops, OCR failures, and AI service timeouts.

### D. Testing
All members participate in:
- Unit and component testing within their respective modules.
- Cross-module integration testing (Mobile + Backend, Mobile + Hardware, OCR + TTS, Voice + Navigation).
- Functional and accessibility testing (including TalkBack and eyes-free voice operation).
- Offline verification (confirming local obstacle detection and vibration alerts work with smartphone disconnected or internet unavailable).
- End-to-end system demonstrations.

### E. Git and GitHub Collaboration
- Follow the shared Git workflow documented in `docs/DEVELOPMENT_WORKFLOW.md`.
- Work on scoped feature branches; never push untested breaking changes directly to `main`.
- Conduct peer code reviews via Pull Requests before merging.
- Never commit `.env` files, API keys, certificates, or device-specific credentials.
- Record major architectural decisions in `docs/architecture/`.

---

## 7. Task Ownership Matrix

Ownership designations:
- **Primary:** Single accountable owner responsible for implementation, unit testing, and delivery.
- **Supporting:** Assists with interface alignment, code review, or integration hooks.
- **Shared:** Jointly owned and executed by all three members.

| Task | Samuel Lire Bachoro | Kalkidan Fekadu Alemu | Abdurahman Mifta | Primary Owner |
|---|---|---|---|---|
| Repository Structure & Architecture Docs | Shared | Shared | Shared | Shared (All Members) |
| FastAPI Backend Architecture & Config | Primary | Supporting | — | Samuel Lire Bachoro |
| REST API Endpoints, Error Handling & Docs | Primary | Supporting | — | Samuel Lire Bachoro |
| Vision AI API Integration | Primary | Supporting | Supporting | Samuel Lire Bachoro |
| AI Scene Description (Describe Mode) | Primary | Supporting | Supporting | Samuel Lire Bachoro |
| Image-Based Question Answering (Ask Mode) | Primary | Supporting | Supporting | Samuel Lire Bachoro |
| Image Validation & Processing | Primary | Supporting | Supporting | Samuel Lire Bachoro |
| Backend Security & API Testing | Primary | — | — | Samuel Lire Bachoro |
| Flutter App Architecture, Routing & SQLite | Supporting | Primary | Supporting | Kalkidan Fekadu Alemu |
| Home Screen, Feature UIs & Accessibility | — | Primary | Supporting | Kalkidan Fekadu Alemu |
| Camera Interface (Capture & Preview UI) | — | Primary | Supporting | Kalkidan Fekadu Alemu |
| OCR & Text-Reading Functionality (Read Mode) | Supporting | Primary | Supporting | Kalkidan Fekadu Alemu |
| Flutter-to-Backend API Integration | Supporting | Primary | — | Kalkidan Fekadu Alemu |
| Flutter UI & Feature Testing | — | Primary | Supporting | Kalkidan Fekadu Alemu |
| BLE Discovery, Connection & Reconnection | — | Supporting | Primary | Abdurahman Mifta |
| ESP32 Sensor Data Models & Integration | — | Supporting | Primary | Abdurahman Mifta |
| Voice Interaction (STT & TTS) | Supporting | Supporting | Primary | Abdurahman Mifta |
| GPS & Pedestrian Navigation | — | Supporting | Primary | Abdurahman Mifta |
| Camera-Device Wi-Fi/HTTP Client Support | Supporting | Supporting | Primary | Abdurahman Mifta |
| Hardware & Subsystem Integration Testing | — | Supporting | Primary | Abdurahman Mifta |
| Hardware Interface Spec Coordination | Shared | Shared | Shared | Shared (All Members) |
| End-to-End System & Offline Testing | Shared | Shared | Shared | Shared (All Members) |
| Git Workflow & Peer Code Reviews | Shared | Shared | Shared | Shared (All Members) |

---

## 8. Task Dependencies

### Tasks That Can Proceed Independently (Phase 2)
- **Samuel:** FastAPI project setup, Pydantic schemas, image validation/preprocessing utilities, security middleware, and Vision AI integration tested with sample images and mocks.
- **Kalkidan:** Flutter project setup, theme/accessibility foundation, navigation shell, SQLite setup, UI screens using mock state/data, and initial OCR engine evaluation.
- **Abdurahman:** BLE service scaffolding with mock GATT data, STT/TTS service wrappers, GPS permission/location service, and routing provider evaluation.

### Cross-Developer Dependencies Requiring Coordination

| Dependency | Upstream Provider | Downstream Consumer | Required Alignment |
|---|---|---|---|
| **Backend API Contract** | Samuel Lire Bachoro | Kalkidan Fekadu Alemu | Endpoint URLs, multipart form fields, JSON response schemas, and error codes (`docs/api/`). |
| **Camera Output Specs** | Camera Hardware Team & Abdurahman Mifta | Samuel Lire Bachoro & Kalkidan Fekadu Alemu | Image format, typical resolution/size, and capture latency expectations. |
| **Camera-Device Retrieval Service** | Abdurahman Mifta | Kalkidan Fekadu Alemu | Dart service interface returning captured image bytes/files to Camera UI, OCR, and Core AI flows. |
| **BLE GATT Contract** | Electrical/Electromechanical Teams | Abdurahman Mifta | Final Service UUID, Characteristic UUIDs, packet format, distance units, and warning levels (`docs/bluetooth/`). |
| **Sensor & Status Streams** | Abdurahman Mifta | Kalkidan Fekadu Alemu | Dart models and reactive streams for BLE connection status, distance telemetry, and warning indicators. |
| **OCR Output -> TTS Playback** | Kalkidan Fekadu Alemu | Abdurahman Mifta | Clean extracted text hand-off from Read mode into the centralized TTS playback queue. |
| **Voice & Navigation Interfaces** | Abdurahman Mifta | Kalkidan Fekadu Alemu & Samuel Lire Bachoro | STT command callbacks, Ask-mode spoken question string, navigation UI state, and concise TTS-friendly AI text. |

---

## 9. Development Phases

Work is structured sequentially into five phases. Specific dates and milestones are decided collaboratively by the team rather than assumed upfront.

### Phase 1 — Planning and Repository Setup
- Review IETP Group 60 proposal and software requirements.
- Finalize `docs/SOFTWARE_ARCHITECTURE.md`, `docs/TASK_CLASSIFICATION.md`, and `docs/DEVELOPMENT_WORKFLOW.md`.
- Establish the agreed repository directory structure and `.gitignore`.
- Draft initial API contract placeholders (`docs/api/`) and hardware interface checklists (`docs/camera/`, `docs/bluetooth/`).
- Set up GitHub repository permissions, branch protection rules, and PR conventions.

### Phase 2 — Independent Module Development
- **Samuel:** Initialize FastAPI project, configure settings/secrets structure, implement health endpoint, base schemas, and image validation.
- **Kalkidan:** Initialize Flutter project, configure routing, build accessible core widgets, SQLite layer, initial screen layouts, and evaluate OCR options.
- **Abdurahman:** Prototype BLE service, investigate and wrap STT/TTS libraries, and implement smartphone GPS location access.
- Coordinate with Electrical/Electromechanical teams to gather draft camera and BLE specifications.

### Phase 3 — Core Feature Development
- **Samuel:** Implement Describe and Ask endpoints, integrate vision-capable AI API, add image preprocessing, security controls, and backend unit/mock tests.
- **Kalkidan:** Complete Home, Camera, Describe, Ask, Read, Navigation, and Settings UIs; implement OCR/text-reading functionality, TalkBack semantics, and Flutter HTTP client against mock/dev backend.
- **Abdurahman:** Implement BLE sensor parsing, ESP32-CAM HTTP snapshot client, voice command routing, TTS queue, and pedestrian GPS routing service.

### Phase 4 — Integration
- Connect Flutter Describe and Ask flows to live FastAPI backend and verify end-to-end Core AI behavior.
- Integrate ESP32-CAM Wi-Fi image retrieval with Kalkidan's Camera Interface, OCR (`Read` mode), and backend upload pipeline.
- Integrate live BLE sensor streams from the ESP32 controller into the mobile status UI and optional audio announcements.
- Connect voice commands and TTS feedback across Core AI, OCR text reading, and GPS Navigation modules.
- Verify that hardware-local obstacle detection and vibration alerts operate reliably offline (smartphone disconnected and/or no internet).

### Phase 5 — Testing and Finalization
- Execute unit, integration, and end-to-end functional test plans across all components.
- Perform accessibility evaluations (TalkBack navigation, eyes-free voice workflow, OCR reading clarity).
- Measure end-to-end latency (camera capture -> processing/AI -> TTS playback) and optimize bottlenecks.
- Finalize system documentation, setup guides, and integration test logs.
- Prepare and rehearse the final IETP Group 60 demonstration.

---

## 10. Deliverables

### Samuel Lire Bachoro
- Initialized, structured FastAPI backend (`backend/`).
- REST API endpoints and Pydantic schemas for Health, Describe, and Ask (plus optional OCR fallback if needed).
- Vision AI integration service for scene description and image-based Q&A with timeout/error handling.
- Image validation and preprocessing utilities.
- Security controls (`.env.example`, environment-based secrets, upload limits, rate limiting, transient image handling).
- Backend unit/API test suite (`backend/tests/`) and API documentation (`docs/api/`).

### Kalkidan Fekadu Alemu
- Initialized, structured Flutter application (`mobile/`) with routing, theme, accessible widgets, and SQLite storage.
- Accessible Home, Camera, Describe, Ask, Read, Navigation, Bluetooth status, and Settings screens.
- Working OCR and text-reading module (`features/text_reader/`).
- Flutter HTTP client integrated with FastAPI backend APIs.
- Flutter unit, widget, and feature integration tests (`mobile/test/`).

### Abdurahman Mifta
- Flutter BLE communication service with discovery, connection, and reconnection logic.
- Dart sensor data models and ESP32 BLE packet parser.
- ESP32-CAM Wi-Fi/HTTP snapshot retrieval client supporting the mobile Camera Interface.
- Voice interaction services (STT command handler and centralized TTS feedback manager).
- Smartphone GPS and pedestrian navigation integration with spoken directions.
- Hardware interface documentation (`docs/bluetooth/`, `docs/camera/`) and integration test reports (`docs/integration/`, `mobile/test/`).

### Shared Team Deliverables
- Complete, organized GitHub repository.
- `docs/TASK_CLASSIFICATION.md`, `docs/SOFTWARE_ARCHITECTURE.md`, and `docs/DEVELOPMENT_WORKFLOW.md`.
- Agreed cross-discipline hardware interface specifications.
- End-to-end integration test results and final project demonstration readiness.

---

## 11. Communication and Collaboration

### Internal Software Engineering Coordination
- **Contract-First Alignment:** Before changing any shared API endpoint, Dart data model, or service signature, the primary owner updates the relevant doc or notifies the team before merging.
- **Regular Syncs:** Hold brief, focused coordination check-ins at phase transitions and whenever integrating two modules (e.g., Mobile + Backend, Camera-Device + Camera UI, OCR + TTS).
- **Transparent Blockers:** Flag external dependencies (such as missing hardware specs or API quota limits) early so mock interfaces can be used without stalling development.

### Coordination with Hardware and Other IETP Teams
- **Electrical & Electromechanical Engineering:** Maintain written interface specifications in `docs/bluetooth/` and `docs/camera/`. Any change to BLE UUIDs, payload structures, Wi-Fi SSID/IP behavior, or HTTP capture routes must be documented and tested jointly.
- **Mechanical, Civil, and Mining Engineering:** Share physical usage constraints discovered during software/accessibility testing (e.g., button placement feedback, camera mounting angle affecting OCR/scene framing, or environmental noise affecting STT/TTS) through Group 60 project meetings.

---

## 12. Definition of Done

An assigned software task is considered **Done** only when all of the following criteria are satisfied:

1. **Implemented:** Functionality meets the agreed task requirements and edge cases.
2. **Architecturally Compliant:** Code adheres to the repository structure, coding conventions, and `docs/SOFTWARE_ARCHITECTURE.md` boundaries.
3. **Tested:** Appropriate unit, widget, or integration tests have been written and pass locally.
4. **Integrated:** Required interfaces with dependent modules (UI, Backend, OCR, Hardware services, Voice, or Navigation) work as specified.
5. **Documented:** Relevant API contracts, setup instructions, environment templates, or hardware interface notes are updated.
6. **Reviewed & Merged:** Changes have been reviewed via Pull Request by at least one peer developer and cleanly merged into the target branch without secrets or dead code.

---

## 13. Important Technical Constraints

1. **Firmware Boundary:** Hardware programming, sensor polling firmware, and vibration motor actuation remain primarily the responsibility of Electrical and Electromechanical Engineering.
2. **Offline Safety Independence:** Basic obstacle detection and immediate vibration alerts **must** execute locally on the smart glasses microcontroller without requiring smartphone connectivity, backend availability, or internet access.
3. **Credential Protection:** AI provider API keys and secrets **must** reside exclusively on the FastAPI backend—never embedded in the Flutter APK or committed to version control.
4. **Hardware Interface Verification:** All BLE UUIDs, packet schemas, local Wi-Fi camera IPs, and HTTP endpoints remain placeholders until explicitly confirmed and documented with the hardware teams.
5. **Pragmatic AI Strategy:** Initial Core AI capabilities (Describe and Ask) use an existing vision-capable AI API rather than training custom computer-vision models from scratch.
6. **Accessibility-First Design:** Every mobile user flow must prioritize blind and low-vision usability—supporting screen readers (TalkBack), voice-first commands, clear TTS audio output, and minimal visual complexity.
