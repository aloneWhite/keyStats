# KeyStats LAN Merge Protocol

Last reviewed: 2026-05-11

This file is the shared protocol reference for macOS and Windows LAN record merge. Keep both platform implementations aligned with this document.

## Constants

| Name | Value |
| --- | --- |
| Protocol name | `keystats-lan-merge` |
| Protocol version | `1` |
| Stats export version | `1` |
| UDP multicast group | `239.255.42.88` |
| UDP port | `44888` |
| HTTP path prefix | `/v1` |
| Device TTL | `15` seconds |
| Request timeout | `60` seconds |
| Max response payload | `10_485_760` bytes |

## Lifecycle

- A device advertises and listens while the LAN Merge UI is open.
- Closing the LAN Merge UI stops advertising/listening in v1.
- A device may respond to an incoming request only after explicit local user approval.
- The requester imports accepted data locally with existing `Merge` mode.
- The responder is never remotely mutated.

## Discovery

Devices send UDP multicast announcements:

```json
{
  "type": "keystats.announce",
  "protocol": "keystats-lan-merge",
  "protocolVersion": 1,
  "deviceId": "uuid-v4-or-persisted-random-id",
  "displayName": "Lei's MacBook Pro",
  "platform": "macOS",
  "appVersion": "1.2.3",
  "exportVersion": 1,
  "httpPort": 49152,
  "capabilities": ["merge-export"],
  "sentAt": "2026-05-11T08:00:00Z"
}
```

Rules:

- `deviceId` is a persisted random UUID. Do not derive it from hardware, usernames, MAC addresses, or analytics IDs.
- `platform` is exactly `macOS` or `Windows`.
- Receiver uses the UDP source address plus `httpPort` as the endpoint.
- Ignore announcements from the local `deviceId`.
- Remove devices not seen for `Device TTL`.

## Merge Request

Requester calls:

```http
POST /v1/merge-requests
Content-Type: application/json
```

Request body:

```json
{
  "requestId": "uuid-v4",
  "protocolVersion": 1,
  "requesterDeviceId": "uuid-v4",
  "requesterDisplayName": "Lei's Windows PC",
  "requesterPlatform": "Windows",
  "requesterAppVersion": "1.2.3",
  "requestedImportMode": "merge",
  "requestedAt": "2026-05-11T08:00:00Z"
}
```

Validation:

- `requestId` and `requesterDeviceId` must parse as UUIDs.
- `protocolVersion` must equal `1`.
- `requestedImportMode` must equal `merge`.
- `requesterDisplayName` is trimmed and limited to 80 characters for display.
- Requests expire after `60` seconds.

## Merge Response

Accepted:

```json
{
  "status": "accepted",
  "requestId": "uuid-v4",
  "responderDeviceId": "uuid-v4",
  "responderDisplayName": "Lei's MacBook Pro",
  "exportVersion": 1,
  "exportPayloadBase64": "base64-json-bytes",
  "exportedAt": "2026-05-11T08:00:04Z"
}
```

Denied:

```json
{
  "status": "denied",
  "requestId": "uuid-v4",
  "message": "Request denied"
}
```

Unsupported:

```json
{
  "status": "unsupported",
  "requestId": "uuid-v4",
  "message": "Unsupported LAN merge protocol version"
}
```

Generic error:

```json
{
  "status": "error",
  "requestId": "uuid-v4",
  "message": "Request failed"
}
```

Response rules:

- `exportPayloadBase64` is present only when `status == "accepted"`.
- The decoded export payload must be the existing KeyStats export JSON bytes.
- The requester must reject decoded payloads larger than `Max response payload`.
- The requester must call the existing merge import path:
  - macOS: `StatsManager.shared.importStatsData(from: data, mode: .merge)`
  - Windows: `StatsManager.Instance.ImportStatsData(data, StatsManager.ImportMode.Merge)`

## Analytics

Allowed event names:

- `pageview`: `lan_merge`
- `click`: `open_lan_merge`, `lan_merge_refresh_devices`, `lan_merge_request`, `lan_merge_accept`, `lan_merge_deny`, `lan_merge_cancel`
- event: `lan_merge_completed`, `lan_merge_failed`

Do not send IP address, hostname, device ID, request ID, exported stats payload, or raw network message contents as analytics properties.
