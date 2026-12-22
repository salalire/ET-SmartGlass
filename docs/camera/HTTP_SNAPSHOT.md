# Glasses camera stills

Join the camera’s Wi-Fi or the agreed local network, then launch the app with
`--dart-define=GLASSES_SNAPSHOT_URL=<local snapshot URL>`. Use the camera’s
confirmed local IPv4 address and capture path. Numeric private, link-local and
loopback addresses are supported. The hardware team still needs to confirm the
address discovery method and the exact URL.

The client issues one GET per capture with cache bypass headers. It rejects
redirects and non-200 responses, bounds data to 5 MB and validates JPEG, PNG or
WebP image bytes before returning a temporary file. The app drops the previous
preview or selection before requesting another still. Each successful request
gives the caller a new file for preview, Describe, Ask or Read.

Android debug builds permit local cleartext HTTP. Release builds retain HTTPS
requirements and require a trusted certificate for the camera URL. The phone’s
camera and gallery remain selectable independently.

Bench verification needs two visibly different scenes, observed response
format and resolution, capture latency, Wi-Fi loss and successful recovery.
Camera hardware performance is pending bench verification.
