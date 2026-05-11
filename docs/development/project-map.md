# KeyStats Project Map

Last reviewed: 2026-05-11

## Purpose

KeyStats is a privacy-focused keyboard and mouse statistics app for macOS and Windows. It stores aggregate counts, distances, rates, and per-app summaries. It must not store typed content, mouse positions, or raw user input content.

## Repository Layout

- `KeyStats/`: macOS main app, AppKit UI, stats state, import/export, analytics, update flow, settings, and XPC client code.
- `KeyStatsHelper/`: macOS LaunchAgent helper app that owns the accessibility-privileged event tap.
- `KeyStatsTests/`: SwiftPM XCTest coverage for model and pure keyboard-stat logic.
- `KeyStats.Windows/`: Windows WPF implementation.
- `docs/superpowers/`: historical specs and implementation plans for larger feature work.
- `docs/development/lan-merge-protocol.md`: shared macOS/Windows LAN merge protocol reference.
- `scripts/`: release, signing, DMG, and vendored helper scripts.
- `vendor/`: vendored helper metadata such as the helper cdhash.

## macOS Architecture

The current macOS app no longer relies on a main-process `InputMonitor` path. The active event pipeline is:

1. `AppDelegate` initializes analytics, menu bar UI, update management, and the helper pipeline.
2. `HelperSupervisor` copies the bundled `KeyStatsHelper.app` into Application Support when the helper cdhash changed, writes the per-user LaunchAgent plist, and bootstraps launchd.
3. `HelperXPCClient` connects to the helper Mach service and exports `RemoteEventProcessor` as the event sink.
4. `KeyStatsHelper/EventTapController` creates a listen-only `CGEventTap`, samples mouse movement at 30 Hz, classifies button roles, and forwards plist-safe payload dictionaries over XPC.
5. `RemoteEventProcessor` decodes helper payloads, translates keyboard events with `InputEventDecoder`, resolves optional foreground app identity, and calls `StatsManager`.
6. `StatsManager` updates `DailyStats`, history, per-app stats, notification thresholds, input-rate icon tint, KPS/CPS peaks, and UserDefaults persistence.
7. UI controllers subscribe through `menuBarUpdateHandler` or stats update handlers and refresh on the main thread.

## Core Files

- `KeyStats/AppDelegate.swift`: app lifecycle, PostHog setup, helper bootstrap, permission prompt, launch-at-login prompt, analytics helper methods.
- `KeyStats/HelperSupervisor.swift`: helper installation, cdhash comparison, LaunchAgent plist, launchctl bootstrap.
- `KeyStats/HelperXPCClient.swift`: XPC connection state, handshake, monitoring start/stop, permission prompt.
- `KeyStats/RemoteEventProcessor.swift`: payload-to-stats translation and keyboard layout decoding.
- `KeyStats/StatsManager.swift`: central mutable stats state, UserDefaults persistence, import/export, notification thresholds, dynamic icon color, daily reset, mouse calibration.
- `KeyStats/StatsModels.swift`: `DailyStats`, `AllTimeStats`, key normalization, heatmap aggregation, modifier tracking.
- `KeyStats/AppStats.swift`: per-application stats model with legacy `otherClicks` decode compatibility.
- `KeyStats/MenuBarController.swift`: status item, context menu, popover presentation, SwiftUI menu bar status view.
- `KeyStats/SettingsViewController.swift`: settings UI, import/export, reset, notifications, launch at login, dynamic icon color, calibration entry.
- `KeyStatsHelper/HelperXPCListener.swift`: helper-side Mach service, peer validation, single active client, helper protocol implementation.
- `KeyStatsHelper/EventTapController.swift`: accessibility permission checks and CoreGraphics event tap lifecycle.
- `KeyStatsHelper/PayloadBuilder.swift`: raw event payload serialization.
- `KeyStatsHelper/ButtonRoleClassifier.swift`: primary/secondary/back/forward button normalization.
- `KeyStats/UpdateManager.swift`: Sparkle update checks and update analytics.

## Important Data Contracts

- UserDefaults keys in `StatsManager` are durable storage contracts. Preserve backward compatibility when changing them.
- `DailyStats` and `AppStats` include decode compatibility for the legacy `otherClicks` field. New persisted fields should follow this pattern.
- Helper payload field names live in `HelperPayloadFields`; update both helper and main app together.
- XPC protocol compatibility is gated by `HelperLocations.interfaceVersion`; bump it when changing the protocol or payload assumptions.
- Helper identity matters for Accessibility/TCC persistence. Avoid unnecessary helper binary or signing changes because cdhash changes can affect user permission behavior.

## Privacy And Analytics Boundaries

- Allowed: aggregate counts, distances, rates, key names for statistical breakdown/heatmap, app bundle identities when app stats are enabled.
- Not allowed: typed text content, full input streams, mouse position history, or user documents/window content.
- The macOS app uses PostHog. When adding a new page/window/popover, add `pageview`; when adding key entry points/actions, add stable `click` events via `AppDelegate.trackPageView` / `trackClick`.

## Build And Test

Recommended local checks:

```bash
swift test
xcodebuild -project KeyStats.xcodeproj -scheme KeyStats -configuration Debug build
xcodebuild -project KeyStats.xcodeproj -scheme helper -configuration Debug build
```

Current `swift test` status on 2026-05-11: passed, 26 tests. It may require access to SwiftPM and clang caches outside the repository sandbox.

`xcodebuild -list -project KeyStats.xcodeproj` resolves packages and reports:

- Targets: `KeyStats`, `helper`
- Schemes: `KeyStats`, `helper`
- Packages: PostHog `3.37.2`, Sparkle `2.8.1`

Command-line Xcode operations may require network or cached Swift package dependencies.

## Known Drift And Follow-Ups

- Public README project-structure snippets still mention the older direct `InputMonitor` layout; the current implementation uses `KeyStatsHelper` plus XPC.
- `Package.swift` emits SwiftPM warnings for unhandled app files under `KeyStats/` because the test target includes only selected sources and does not explicitly exclude newer app files: `RemoteEventProcessor.swift`, `HelperMigrationPresenter.swift`, `HelperXPCClient.swift`, `HelperSupervisor.swift`, and `KPSDetailView.swift`.
- Main app/helper behavior still needs manual validation for Accessibility permission, LaunchAgent registration, XPC reconnect, menu bar updates, Sparkle updates, and signed release packaging.

## Development Guidance

- For stats model changes, start with `StatsModels.swift`, `AppStats.swift`, and `StatsManager.swift`; add or update `swift test` coverage where possible.
- For event capture changes, change `KeyStatsHelper` payload production and `RemoteEventProcessor` consumption together.
- For UI changes, keep localization in `en.lproj/Localizable.strings` and `zh-Hans.lproj/Localizable.strings` in sync.
- For settings changes, check UserDefaults defaults, persistence behavior, and whether reset/import/export should include the new state.
- For helper changes, verify helper build/sign/cdhash behavior, LaunchAgent registration, and Accessibility permission continuity.
- For release changes, review `scripts/build_dmg.sh`, `scripts/sign_app.sh`, `scripts/release.sh`, and the Sparkle/Homebrew/Scoop publish scripts.
