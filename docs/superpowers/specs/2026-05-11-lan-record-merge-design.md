# LAN Record Merge Design

Date: 2026-05-11

## Goal

Add local-network record merge to both macOS and Windows KeyStats. A user should be able to open Settings, discover other KeyStats devices on the same LAN, select a device, request its records, and merge the approved records into the local device using the existing `Merge` import behavior.

The feature is peer-to-peer and local-only. It does not add cloud sync, accounts, background automatic merging, or remote overwrite.

## Acceptance Criteria

- macOS and Windows can advertise themselves on the LAN when the feature is enabled.
- macOS and Windows can discover peer devices running compatible KeyStats builds on the same LAN.
- A requester can select a discovered device and send a merge request.
- The receiving device shows a clear confirmation dialog with requester name, platform, and request time.
- If accepted, the receiving device sends a versioned stats export payload to the requester.
- The requester imports the received payload with `Merge` mode only, then refreshes UI and shows success/failure feedback.
- If denied, expired, incompatible, or interrupted, neither device mutates stats.
- No typed content, raw input stream, mouse positions, or document/window content is transmitted.
- The protocol works between macOS to macOS, Windows to Windows, macOS to Windows, and Windows to macOS.

## Harness Analysis

### Existing Data Contract

Both platforms already have a versioned JSON export/import contract:

- macOS: `StatsManager.exportStatsData()` and `StatsManager.importStatsData(from:mode:)`
- Windows: `StatsManager.ExportStatsData()` and `StatsManager.ImportStatsData(byte[] data, ImportMode mode)`
- Current export payload version: `1`
- Existing import modes: `Overwrite`, `Merge`

The LAN feature should not invent another stats schema. It should transmit the same export JSON bytes and call the existing merge import path.

### Existing UI Entry Points

- macOS: `SettingsViewController` already has import/export/reset/calibration actions.
- Windows: `SettingsWindow` already has import/export actions and calls `App.CurrentApp.ImportData()` / `ExportData()`.

Add a new "LAN Merge" entry near existing import/export controls on both platforms.

### Existing Localization

- macOS strings live in `KeyStats/en.lproj/Localizable.strings` and `KeyStats/zh-Hans.lproj/Localizable.strings`.
- Windows strings live in `KeyStats.Windows/KeyStats/Properties/Strings.resx`, `Strings.zh-Hans.resx`, and `Strings.cs`.

All visible copy must be added to both English and Simplified Chinese files.

### Existing Analytics

Both AGENTS guides require analytics for new pages/actions. Use stable cross-platform names:

- `pageview`: `lan_merge`
- `click`: `open_lan_merge`, `lan_merge_refresh_devices`, `lan_merge_request`, `lan_merge_accept`, `lan_merge_deny`, `lan_merge_cancel`
- event: `lan_merge_completed`, `lan_merge_failed`

Do not include IP address, hostname, device ID, or exported stats payload in analytics properties.

## Architecture

Use a lightweight peer-to-peer LAN protocol with two layers:

1. UDP multicast discovery on a fixed port.
2. HTTP over TCP on a dynamically chosen local port for request/response transfer.

Reasoning:

- Works on macOS and Windows without requiring Bonjour as a new platform dependency.
- Keeps discovery payload small and stats transfer on a simple request/response protocol.
- Allows one implementation shape on both platforms.
- Avoids remote mutation: only the requester mutates local stats after receiving an approved export payload.

### Service Lifecycle

Each platform owns a `LanMergeService` singleton-like service:

- Starts advertising/listening only when LAN merge UI opens, or when a "Allow LAN Merge Requests" setting is enabled.
- Stops network listeners on app exit.
- Exposes discovered devices to the UI.
- Emits incoming merge requests to UI confirmation handlers.
- Calls existing export/import methods but does not own stats merge logic.

Recommended default: advertise/listen while the LAN Merge window is open, with an optional setting to allow background requests later. This minimizes firewall prompts and unexpected network exposure.

## Frontend SDD

### Proposal

Add a LAN Merge window/panel to Settings on both macOS and Windows.

Entry point:

- macOS Settings: add a button near Import Data / Export Data: "LAN Merge".
- Windows Settings: add a button/card near "Data Import / Export": "LAN Merge".

The window shows:

- A discoverable status indicator for this device.
- A device list with device name, platform, app version, last seen time, and compatibility state.
- Refresh and request buttons.
- Request progress and result state.
- Empty/error states for no devices, network unavailable, firewall blocked, incompatible version, request denied, request timeout, and merge failure.

In-scope:

- Manual discovery refresh.
- Pull remote records into this device via `Merge`.
- Incoming request confirmation dialog.
- One active outgoing request at a time.
- One active incoming request prompt at a time.

Out-of-scope for first implementation:

- Cloud/account sync.
- Automatic periodic merging.
- Remote overwrite.
- Bidirectional one-click sync.
- Conflict detection beyond existing merge/add semantics.
- Cross-subnet discovery.

### Spec

#### State Model

```text
LanMergeViewState
- localDeviceName: String
- isAdvertising: Bool
- isListening: Bool
- devices: [LanMergeDeviceViewModel]
- selectedDeviceId: String?
- outgoingRequestState: idle | requesting | waitingForApproval | downloading | merging | succeeded | failed
- errorMessage: String?
```

```text
LanMergeDeviceViewModel
- deviceId: String
- displayName: String
- platform: macOS | Windows
- appVersion: String
- protocolVersion: Int
- exportVersion: Int
- host: String
- port: Int
- lastSeenAt: Date
- isCompatible: Bool
- compatibilityMessage: String?
```

#### User Flow

1. User opens Settings and clicks LAN Merge.
2. App starts `LanMergeService`, sends discovery probes, and listens for peer announcements.
3. Device list updates as announcements arrive.
4. User selects a compatible device and clicks "Request Merge".
5. Requester sends `POST /v1/merge-requests`.
6. Receiver shows a modal confirmation.
7. If receiver accepts, requester downloads the export payload from the response and calls import with merge mode.
8. Requester shows success with device name and imported date range summary if available.

#### Incoming Request Dialog

Show:

- Requester display name
- Requester platform
- Requester app version
- Message: requester wants to merge this device's KeyStats records into their device
- Buttons: Allow Once, Deny

The dialog must make clear that accepting sends aggregate statistics only, and does not grant ongoing access.

#### Display Rules

- Hide this device from the peer list by comparing stable `deviceId`.
- Mark incompatible devices disabled when `protocolVersion` or `exportVersion` is unsupported.
- Remove devices not seen for 15 seconds.
- Disable Request button unless a compatible device is selected and no request is active.

## Backend SDD

In this feature, "backend" means the local peer-to-peer service embedded in each desktop app.

### Proposal

Create a platform-local LAN merge service on macOS and Windows with the same protocol behavior:

- Advertise device availability over UDP multicast.
- Serve HTTP endpoints on `127.0.0.1` and LAN interfaces, bound to a random available port.
- Validate incoming request schema.
- Prompt the local user before exporting stats.
- Return existing export payload bytes only after confirmation.
- Never accept remote stats import or overwrite requests.

### Service Components

macOS:

- `KeyStats/LanMerge/LanMergeService.swift`
- `KeyStats/LanMerge/LanDiscoveryService.swift`
- `KeyStats/LanMerge/LanMergeHTTPServer.swift`
- `KeyStats/LanMerge/LanMergeModels.swift`
- `KeyStats/LanMergeWindowController.swift`
- `KeyStats/LanMergeViewController.swift`

Windows:

- `KeyStats/Services/LanMergeService.cs`
- `KeyStats/Services/LanDiscoveryService.cs`
- `KeyStats/Services/LanMergeHttpServer.cs`
- `KeyStats/Models/LanMergeModels.cs`
- `KeyStats/Views/LanMergeWindow.xaml`
- `KeyStats/Views/LanMergeWindow.xaml.cs`
- optional `KeyStats/ViewModels/LanMergeViewModel.cs`

### Protocol

#### Constants

```text
protocolName = "keystats-lan-merge"
protocolVersion = 1
statsExportVersion = 1
udpMulticastGroup = 239.255.42.88
udpPort = 44888
httpPathPrefix = /v1
deviceTtlSeconds = 15
requestTimeoutSeconds = 60
maxPayloadBytes = 10_485_760
```

The multicast group is administratively scoped. If the chosen port conflicts during implementation, update both platforms and this spec together.

#### Discovery Announcement

Sent via UDP multicast periodically while discovery is active and immediately on refresh.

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

- `deviceId` must be a locally persisted random UUID, not a hardware serial number, MAC address, username hash, or machine SID.
- `displayName` should default to computer name but be user-editable later if needed.
- Receiver uses the UDP source address plus `httpPort` as the HTTP endpoint. Do not trust a host field from the packet.
- Ignore packets where `deviceId` equals local device ID.

#### Request Export For Merge

```http
POST /v1/merge-requests
Content-Type: application/json
```

Request:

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

Response on accept:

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

Response on denial:

```json
{
  "status": "denied",
  "requestId": "uuid-v4",
  "message": "Request denied"
}
```

Response on unsupported version:

```json
{
  "status": "unsupported",
  "requestId": "uuid-v4",
  "message": "Unsupported LAN merge protocol version"
}
```

Validation:

- `requestedImportMode` must be exactly `merge`.
- `protocolVersion` must be supported.
- `requestId` and `requesterDeviceId` must be valid UUID strings.
- `requesterDisplayName` max 80 characters after trimming.
- Reject response payloads over `maxPayloadBytes`.
- Incoming requests expire after `requestTimeoutSeconds`.

### Security And Privacy

- First version is "same LAN with explicit receiver approval", not encrypted pairing.
- No request may trigger remote import or overwrite on the receiver.
- No persistent trust is granted by accepting once.
- Do not expose the HTTP server outside active LAN merge lifecycle unless the user enables background requests.
- Do not log export payload content.
- Keep diagnostics to request IDs, state transitions, and non-sensitive errors.

Future hardening options:

- Pairing code shown on both devices before transfer.
- Per-request HMAC with a short code.
- TLS with pinned ephemeral keys.
- Remembered trusted devices.

## Contract

| Area | Field / Endpoint | UI expectation | Service definition | Notes |
| --- | --- | --- | --- | --- |
| Discovery | UDP `keystats.announce` | Populate peer list | JSON announcement to multicast group | Source IP is authoritative host |
| Discovery | `deviceId` | Hide local device, dedupe list | Persisted random UUID | Not hardware-derived |
| Discovery | `platform` | Show platform badge | `macOS` or `Windows` | Exact strings |
| Discovery | `exportVersion` | Compatibility badge | Must support `1` | Existing stats export version |
| Endpoint | `POST /v1/merge-requests` | Called when user requests merge | Prompts receiver then returns export data | Long-poll style until approval/deny/timeout |
| Request | `requestedImportMode` | Always `merge` | Reject anything else | Remote overwrite is out of scope |
| Response | `status` | Drives success/error UI | `accepted`, `denied`, `unsupported`, `error` | Required |
| Response | `exportPayloadBase64` | Decode and import with merge | Existing export JSON bytes encoded as base64 | Present only when accepted |
| Error | timeout | Show request timeout | HTTP 408 or JSON `error` | No mutation |
| Error | payload too large | Show data too large | HTTP 413 or JSON `error` | No mutation |

## Open Questions

- Should the first release include a short pairing code, or is explicit receiver approval enough?
- Should devices advertise only while the LAN Merge window is open, or should Settings include an "Allow LAN requests in background" switch in the first release?
- Should a successful pull offer a second action, "Send my merged records back", to help make both devices consistent?
- Should Windows firewall guidance be shown inline if UDP/TCP listener setup fails?

The implementation can proceed with the default assumptions in this design if these questions are not answered: no pairing code, advertise only while window is open, pull-only merge, and show generic network/firewall error text.

## Validation Plan

1. Frontend mock validation:
   - Empty device list.
   - One compatible macOS device.
   - One compatible Windows device.
   - Incompatible export version.
   - Request denied.
   - Request timeout.
   - Successful merge.

2. Backend independent validation:
   - Unit-test JSON encode/decode for discovery and request/response models on both platforms.
   - Unit-test compatibility checks and stale device eviction.
   - Unit-test max payload rejection.

3. Contract validation:
   - Run macOS requester against Windows responder and Windows requester against macOS responder.
   - Verify field names are identical and camelCase.
   - Verify export payload bytes import through existing `Merge` path.

4. Integration validation:
   - Same-machine two-process test where feasible.
   - Two-device same LAN test for macOS to Windows, Windows to macOS, macOS to macOS, and Windows to Windows.
   - Deny/timeout tests confirm neither side mutates stats.

5. Regression validation:
   - Existing file import/export still works.
   - `swift test` still passes.
   - Windows manual validation confirms import/export, tray stats, and settings window still work.
