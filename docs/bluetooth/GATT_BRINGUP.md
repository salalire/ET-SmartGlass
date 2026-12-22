# Glasses BLE bring-up

The app discovers peripherals advertising the configured service, connects to
a selected peer and listens on one configured notification characteristic.
Loss of the link cancels that subscription and starts bounded reconnect
attempts. A deliberate disconnect stops reconnecting. Every new session waits
for a fresh reading. Device Status shows optional battery and device health
when telemetry supplies them.

The controller and codec have separate interfaces. The current configurable
UTF-8 JSON codec is for fixtures and compatible bring-up firmware. Coordinate
the final service and characteristic UUIDs, field types, units, warning values
and device health semantics with the hardware teams. A different wire format
needs a matching adapter before bench testing. The phone timestamps receipt
and presents the controller’s warning levels. Local threshold checks and
physical vibration are the controller’s responsibility.

For an Android fixture advertising a 128-bit service UUID, pass its matching
profile with `--dart-define=GLASSES_BLE_PROFILE=<JSON>`. Example fixture
profile (UUIDs and fields here belong to the tests):

```json
{
  "service": "ca5696d0-250d-4817-9f6f-b28a66146250",
  "characteristic": "dcb302f1-97c0-4069-af45-b1db8139aaf3",
  "warningField": "proximity",
  "warningCodes": {"ok": "clear", "near": "caution", "close": "danger"},
  "distanceField": "cm",
  "metersPerUnit": 0.01,
  "batteryField": "battery",
  "healthField": "status"
}
```

A fixture notification can contain
`{"proximity":"near","cm":140,"battery":42,"status":"normal"}`.
Distance, battery and status are optional. Missing or invalid warning levels
produce unknown telemetry. Android 12 and newer use Nearby Devices
permissions. Older Android versions require location permission and enabled
location services for scanning.

From `mobile/`, run `flutter test test/features/bluetooth/glasses_ble_test.dart`
to exercise discovery, parsing, link loss and explicit disconnection against
an injected simulated transport. Hardware evaluation still needs observed
connection/reconnect timing and stability during sustained BLE telemetry and
camera capture.
