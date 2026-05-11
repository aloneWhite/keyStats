# LAN Record Merge Implementation Plan

> **For agentic workers:** Implement task-by-task. Keep macOS and Windows protocol fields aligned with the design spec. Do not start platform UI before the shared protocol models are finalized.

**Goal:** Add LAN discovery and approved record merge to macOS and Windows KeyStats.

**Spec:** `docs/superpowers/specs/2026-05-11-lan-record-merge-design.md`

**Default behavior:** Pull-only merge. The requester discovers a peer, asks for its export payload, and imports the approved payload locally with `Merge` mode. The responder is never remotely mutated.

## Acceptance Criteria

- [ ] Both platforms advertise while the LAN Merge UI is open.
- [ ] Both platforms discover compatible peers on the same LAN.
- [ ] Both platforms can receive and confirm/deny incoming merge requests.
- [ ] Accepted requests transfer existing export JSON bytes and import them with `Merge` mode on the requester.
- [ ] Denied, timed out, incompatible, or failed requests mutate no stats.
- [ ] macOS <-> Windows, Windows <-> macOS, macOS <-> macOS, and Windows <-> Windows flows are manually verified.

## Phase 1: Shared Protocol Contract

### Files

- Create: `docs/development/lan-merge-protocol.md`
- Modify as needed: `docs/development/project-map.md`

### Tasks

- [ ] Create a compact protocol reference from the design spec with constants, JSON schemas, error codes, and examples.
- [ ] Define shared error/status strings exactly: `accepted`, `denied`, `unsupported`, `error`.
- [ ] Define platform strings exactly: `macOS`, `Windows`.
- [ ] Confirm export payload compatibility between macOS and Windows by exporting one sample from each and importing with `Merge` on the other where feasible.
- [ ] Decide whether to include a pairing code in v1. Default: no pairing code, explicit receiver approval only.

### Validation

- [ ] Review macOS and Windows model field names against `docs/development/lan-merge-protocol.md`.
- [ ] Confirm no protocol field contains hardware IDs, usernames as stable IDs, MAC addresses, raw input data, or analytics identifiers.

## Phase 2: macOS LAN Merge Service

### Files

- Create: `KeyStats/LanMerge/LanMergeModels.swift`
- Create: `KeyStats/LanMerge/LanDiscoveryService.swift`
- Create: `KeyStats/LanMerge/LanMergeHTTPServer.swift`
- Create: `KeyStats/LanMerge/LanMergeService.swift`
- Modify: `KeyStats.xcodeproj/project.pbxproj`
- Modify: `KeyStats/AppDelegate.swift` only if lifecycle wiring is required

### Tasks

- [ ] Add Codable models for discovery announcement, merge request, merge response, and discovered device.
- [ ] Add persisted local random `deviceId` in UserDefaults.
- [ ] Implement UDP multicast sender/listener for `keystats.announce`.
- [ ] Implement stale peer eviction after 15 seconds.
- [ ] Implement local HTTP listener with `POST /v1/merge-requests`.
- [ ] Validate incoming request schema, protocol version, and `requestedImportMode == "merge"`.
- [ ] Surface incoming request to the main thread for user confirmation.
- [ ] On accept, call `StatsManager.shared.exportStatsData()` and return base64 export payload.
- [ ] On deny/timeout/error, return structured non-accepted response without exporting data.
- [ ] Dispose sockets/listeners on service stop and app termination.

### Validation

- [ ] Unit-test model encode/decode if models can be included in SwiftPM without AppKit/XPC dependencies.
- [ ] Run `swift test`.
- [ ] Manual same-Mac local listener smoke test if possible.
- [ ] Verify the service does not start during normal app launch unless the LAN Merge UI opens.

## Phase 3: macOS LAN Merge UI

### Files

- Create: `KeyStats/LanMergeWindowController.swift`
- Create: `KeyStats/LanMergeViewController.swift`
- Modify: `KeyStats/SettingsViewController.swift`
- Modify: `KeyStats/en.lproj/Localizable.strings`
- Modify: `KeyStats/zh-Hans.lproj/Localizable.strings`
- Modify: `KeyStats.xcodeproj/project.pbxproj`

### Tasks

- [ ] Add "LAN Merge" button near existing import/export controls.
- [ ] Add LAN Merge window with device list, refresh button, request button, and status/error labels.
- [ ] Show local discoverable/listening state.
- [ ] Disable incompatible devices and show compatibility reason.
- [ ] Wire Refresh to discovery probe.
- [ ] Wire Request Merge to `LanMergeService.requestMerge(from:)`.
- [ ] On accepted response, decode `exportPayloadBase64` and call `StatsManager.shared.importStatsData(from: mode: .merge)`.
- [ ] Add incoming request confirmation dialog.
- [ ] Add success/failure alerts or inline result messages.
- [ ] Add `pageview` and click/event analytics with stable names from the design spec.
- [ ] Add English and Simplified Chinese strings.

### Validation

- [ ] Manual UI check in light and dark mode.
- [ ] Manual denied request flow.
- [ ] Manual timeout/error flow.
- [ ] Manual successful merge from a mock or real peer.

## Phase 4: Windows LAN Merge Service

### Files

- Create: `KeyStats.Windows/KeyStats/Models/LanMergeModels.cs`
- Create: `KeyStats.Windows/KeyStats/Services/LanDiscoveryService.cs`
- Create: `KeyStats.Windows/KeyStats/Services/LanMergeHttpServer.cs`
- Create: `KeyStats.Windows/KeyStats/Services/LanMergeService.cs`
- Modify: `KeyStats.Windows/KeyStats/App.xaml.cs` only if lifecycle wiring is required
- Modify: `KeyStats.Windows/KeyStats/KeyStats.csproj` if explicit compile/resource entries are needed

### Tasks

- [ ] Add C# models with JSON property names matching the spec exactly.
- [ ] Add persisted local random `DeviceId` in `AppSettings` or a dedicated local settings file.
- [ ] Implement UDP multicast sender/listener for `keystats.announce`.
- [ ] Implement stale peer eviction after 15 seconds.
- [ ] Implement local HTTP listener with `POST /v1/merge-requests`.
- [ ] Validate request schema, protocol version, and `RequestedImportMode == "merge"`.
- [ ] Surface incoming request to WPF Dispatcher for confirmation.
- [ ] On accept, call `StatsManager.Instance.ExportStatsData()` and return base64 export payload.
- [ ] On deny/timeout/error, return structured non-accepted response.
- [ ] Dispose sockets/listeners on app exit.
- [ ] Keep hook callbacks untouched; networking must not run inside input hook paths.

### Validation

- [ ] JSON model encode/decode reasoning or focused tests if a test harness is added.
- [ ] Manual service start/stop smoke test.
- [ ] Manual firewall-blocked behavior check on Windows.
- [ ] Confirm normal tray stats still update after service start/stop.

## Phase 5: Windows LAN Merge UI

### Files

- Create: `KeyStats.Windows/KeyStats/Views/LanMergeWindow.xaml`
- Create: `KeyStats.Windows/KeyStats/Views/LanMergeWindow.xaml.cs`
- Optional create: `KeyStats.Windows/KeyStats/ViewModels/LanMergeViewModel.cs`
- Modify: `KeyStats.Windows/KeyStats/Views/SettingsWindow.xaml`
- Modify: `KeyStats.Windows/KeyStats/Views/SettingsWindow.xaml.cs`
- Modify: `KeyStats.Windows/KeyStats/Properties/Strings.resx`
- Modify: `KeyStats.Windows/KeyStats/Properties/Strings.zh-Hans.resx`
- Modify: `KeyStats.Windows/KeyStats/Properties/Strings.cs`

### Tasks

- [ ] Add "LAN Merge" entry near existing data import/export controls.
- [ ] Add LAN Merge window using existing WPF material/theme patterns.
- [ ] Bind discovered devices, selection, refresh, request, and status state.
- [ ] Add incoming request confirmation dialog using existing dialog patterns.
- [ ] On accepted response, decode `ExportPayloadBase64` and call `StatsManager.Instance.ImportStatsData(bytes, StatsManager.ImportMode.Merge)`.
- [ ] Add toast or inline success/failure feedback.
- [ ] Add `pageview` and click/event analytics with stable names from the design spec.
- [ ] Add English and Simplified Chinese resource keys and `Strings.cs` accessors.

### Validation

- [ ] Manual UI check in light and dark mode.
- [ ] Manual denied request flow.
- [ ] Manual timeout/error flow.
- [ ] Manual successful merge from a mock or real peer.

## Phase 6: Cross-Platform Integration

### Tasks

- [ ] macOS requester -> macOS responder.
- [ ] macOS requester -> Windows responder.
- [ ] Windows requester -> macOS responder.
- [ ] Windows requester -> Windows responder.
- [ ] Verify incompatible protocol/export version appears disabled or fails cleanly.
- [ ] Verify repeated merge intentionally adds totals again, matching existing `Merge` semantics and README warning.
- [ ] Verify closing LAN Merge UI stops advertising/listening under the default lifecycle.
- [ ] Verify app exit disposes all sockets/listeners cleanly.

### Validation

- [ ] `swift test`
- [ ] macOS Xcode Debug build for `KeyStats`
- [ ] macOS Xcode Debug build for `helper` if project changes require it
- [ ] Windows manual smoke validation per `KeyStats.Windows/AGENTS.md`
- [ ] Windows build only if requested or if compiler validation is necessary for changed C# signatures/resources

## Implementation Notes

- Reuse existing stats import/export. Do not duplicate merge math in LAN code.
- Keep the first version pull-only. Do not add remote overwrite.
- Do not send analytics properties containing IPs, hostnames, device IDs, request IDs, or payload sizes if they could identify local devices.
- Keep network diagnostics concise and non-sensitive.
- Add all new user-facing copy to both supported languages on both platforms.
- Any protocol constant changed on one platform must be changed on the other platform in the same PR.
