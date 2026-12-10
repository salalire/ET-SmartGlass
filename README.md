# ET-SmartGlass
### AI-Assisted Smart Glasses for People with Visual Impairments in Ethiopia

---

## Project Overview

ET-SmartGlass is an interdisciplinary engineering project that aims to develop affordable, AI-assisted smart glasses to support people with visual impairments in Ethiopia.

The system combines camera technology, distance sensors, a microcontroller, and a smartphone application to help users understand their surroundings, identify objects, detect nearby obstacles, and navigate their environment.

The smartphone application acts as the central software component, connecting the smart glasses hardware with AI services, voice interaction, and GPS-based navigation.

The project brings together students from Software, Electrical, Electromechanical, Mechanical, Civil, and Mining Engineering to develop an integrated assistive technology solution.

---

## Key Features

| Feature | Description |
|---|---|
| AI Scene Description | Uses camera images and AI to describe the user's surroundings. |
| Object Recognition | Identifies objects and relevant elements in captured images. |
| Text Recognition (OCR) | Extracts and reads visible text, such as signs, menus, and documents. |
| Obstacle Detection | Uses distance sensors to detect nearby obstacles. |
| Voice Interaction | Allows users to interact with the application using spoken commands. |
| GPS Navigation | Provides location-based pedestrian navigation and spoken directions. |
| Audio Feedback | Communicates AI descriptions, recognized text, and navigation instructions. |
| Vibration Alerts | Provides immediate physical warnings when nearby obstacles are detected. |

---

## System Architecture

ET-SmartGlass consists of three major components:

### 1. Smart Glasses Hardware

The hardware component is responsible for capturing environmental information and detecting nearby obstacles.

Its proposed components include:

- Camera module for image capture.
- ESP32-CAM or another compatible camera arrangement.
- Distance sensors for obstacle detection.
- ESP32-based microcontroller for sensor processing and hardware control.
- Vibration motor for physical warnings.

### 2. Mobile Application

The mobile application serves as the main interface between the user, smart glasses, and backend services.

Its responsibilities include:

- Retrieving images from the camera.
- Communicating with the hardware through Bluetooth.
- Sending images to the backend for AI processing.
- Providing voice interaction and spoken responses.
- Managing GPS-based pedestrian navigation.
- Presenting information through accessible interfaces.

### 3. Backend and AI Services

The backend handles communication between the mobile application and external AI services.

Its responsibilities include:

- Receiving and validating image requests.
- Processing AI-related requests.
- Communicating with vision-capable AI services.
- Returning structured responses.
- Managing API credentials and request errors.

### High-Level Architecture

```text
                  SMART GLASSES
                         |
             +-----------+-----------+
             |                       |
           Camera                  Sensors
             |                       |
         ESP32-CAM              ESP32 Controller
             |                       |
          Wi-Fi                     BLE
             |                       |
             +-----------+-----------+
                         |
                         v
                FLUTTER MOBILE APP
                         |
             +-----------+-----------+
             |           |           |
           Camera     Bluetooth     GPS
             |           |           |
             v           v           v
          Image       Sensor       Navigation
         Handling    Processing     Services
             |
             v
                 INTERNET CONNECTION
                         |
                         v
                   FASTAPI BACKEND
                         |
                         v
                  VISION AI SERVICE
                         |
                         v
                    AI RESPONSE
                         |
                         v
                FLUTTER MOBILE APP
                         |
                         v
                  AUDIO FEEDBACK
                         |
                         v
                        USER