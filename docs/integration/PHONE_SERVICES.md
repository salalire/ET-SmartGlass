# Phone service integration

## Android setup

Build with Android SDK platform 37 to satisfy the GPS and Bluetooth plugin
compile requirements. The app requests microphone, location and Bluetooth
permissions as the corresponding features are used.

## Voice

Use **Voice command** on Home and say Describe, Ask, Read, Navigate or Stop
speech. Ask also has **Dictate question**, which fills the editable field for
review before submission. The installed speech recognizer handles the
recording. The app requests device-local recognition and the recognizer’s
availability depends on the phone and installed language pack.

Description, answer and OCR text share the Android speech queue. Speech Speed
and Speech Pitch are read from saved settings before playback. The driver
selects an installed offline voice for the device language or English, reports
unavailability when neither exists and waits for native completion. Use
**Speak result** to replay and **Stop speech** to cancel. Automatic result
playback is suppressed when Flutter reports accessible navigation, while
manual playback remains available. Navigation and supplementary telemetry
warnings share the queue.

Device evaluation still needs recognizer permission denial, missing language
packs, offline dictation, TalkBack with app playback, Bluetooth earbuds and
interruption on Android. OCR uses its existing Latin-script model. Scene
descriptions still use the existing online API. Fresh offline scene
description requires on-device inference from the AI owners.

## Pedestrian routes

Configure an HTTPS Valhalla `/route` endpoint that covers the test area with
`--dart-define=PEDESTRIAN_ROUTE_URL=<endpoint>`. The app submits the current
location and entered destination to that provider when starting guidance,
with pedestrian costing. Check local walking coverage and applicable usage
limits with the provider. Valhalla accepts explicit pedestrian costing and can
run with regional OpenStreetMap extracts, which makes the same client usable
against a campus or regional self-hosted service and a suitably provisioned
provider. Coverage near the Ethiopian test route remains to be checked.
Provision the service with the relevant walking network and expose its route
endpoint through HTTPS before device testing. No default service or account is
configured.

From `mobile/`, run `flutter test test/features/navigation/walking_navigation_test.dart`.
It replaces GPS and routing with local fixtures, verifies the Valhalla request
contract, and replays a turn, location degradation and recovery without any
provider account.

The route stays in memory so live GPS can continue step progression after a
network loss. Starting a new route requires a provider response. Guidance
pauses when fixes are stale, inaccurate, unavailable or off the active step,
stops obsolete spoken maneuvers, and announces that guidance paused once. It resumes on a trustworthy fix back on the
route. The 25 m accuracy, 45 m off-route and 14 m maneuver proximity values
are prototype settings for supervised field evaluation. A route and GPS fix
do not establish crossing or path safety.

## Device settings

Open **Settings → Device integration** to configure the local IPv4 still URL,
camera timeout (1–60 seconds), BLE profile JSON and HTTPS Valhalla endpoint.
**Apply device settings** validates and saves the entries together. New captures,
BLE sessions and navigation sessions use the saved values immediately. A changed
BLE profile disconnects the old session. Empty fields disable their respective
integration. Omit credentials, query parameters and fragments from URLs.

**Reset to build defaults** restores the current build’s values. The defaults
come from `GLASSES_SNAPSHOT_URL`, `GLASSES_SNAPSHOT_TIMEOUT_SECONDS`,
`GLASSES_BLE_PROFILE` and `PEDESTRIAN_ROUTE_URL`. The camera timeout defaults to
eight seconds. An invalid build option disables that option while other valid
defaults still work. BLE field definitions are in [GATT bring-up](../bluetooth/GATT_BRINGUP.md).
