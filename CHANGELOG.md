# Changelog

## 1.7.13 - 2026-12-27

### Transfer and connection recovery
- Update the remaining queue in one pass after a transfer stops, keeping the window responsive during large failures.
- Reconnect when Android reports a closed MTP session and ignore late storage responses from a previous connection.

## 1.7.12 - 2026-12-18

### Storage and file operations
- Prevent a crash when Android reports unknown storage capacity or free space.
- Keep the window responsive while ejecting a drive from the sidebar.
- Keep delete confirmation tied to the original pane and reject a phone deletion if the connection or storage changed. Refresh the Mac pane when an item has already disappeared.

### Large transfer preparation
- Split large MTP file-existence checks into bounded native requests so large conflict scans stay below the input size limit.

## 1.7.11 - 2026-11-22

### Connection Reporting
- Keep retryable USB setup failures as breadcrumbs while the automatic connection retry is pending, and report only terminal failures to Sentry.

## 1.7.10 - 2026-11-01

### Stability and Download Counts
- Move mounted-volume enumeration and metadata reads off the main thread, and skip overlapping refreshes so slow external volumes cannot freeze the window.
- Defer storage-driven SwiftUI state writes off the synchronous Combine callback stack implicated in a connection-time crash.
- Add a README badge for GitHub release asset downloads and clarify that it does not represent unique users or completed installs.

## 1.7.9 - 2026-10-18

### USB Crash Recovery
- Skip invalid USB address entries reported by macOS during enumeration instead of letting libusb abort the app.
- Build the same pinned, patched USB library for Apple Silicon and Intel, and stop packaging if its installation fails.
- Include libusb debug symbols in Sentry uploads so native failures identify the failing function and source line.

## 1.7.8 - 2026-10-16

### Hang Diagnostics
- Add path-free sidebar operation timings and last known window/connection state to live hang reports, including favorites resolution during sidebar initialization.
- Enable Apple MetricKit diagnostics alongside the existing hang tracker, using Sentry 9.30.1 or later for historical diagnostic version attribution.

## 1.7.7 - 2026-10-14

### MTP Connection Recovery
- Keep an active connection attempt running when Retry is pressed again, and prevent cancelled attempts from changing the next attempt's state.
- Keep native session disposal queued after cancelled initialization, and skip cancelled commands waiting for the native operation queue.
- Cancel pending disconnects when USB reconnects, and ignore stale device-switch fallback results.
- Preserve the native operation phase and payload byte counts in USB failure reports, while closing broken transports even when their errors are wrapped.

## 1.7.6 - 2026-10-10

### Transfer Failures and App Responsiveness
- Stop the transfer queue when the destination runs out of space, keep completed files and cut sources, and show an actionable failure without reconnecting a healthy device.
- Treat full-storage responses as expected user conditions and group other native errors by operation and error type so unrelated failures do not reopen the same Sentry issue.
- Correct native MTP response classification so an invalid object handle is not mistaken for full storage.
- Limit the main window's SwiftUI hosting view to minimum-size measurement to reduce repeated layout work while preserving resizing.

## 1.7.5 - 2026-10-09

### MTP Listing Reliability and Responsiveness
- Track progress during native directory walks so slow scans that continue returning entries do not hit a fixed wall-clock timeout; retain a bounded timeout for stalled operations.
- Skip stale queued directory operations after timeout and arbitrate timeout/completion safely for each native operation.
- Cache file-list status summaries and use content revisions to avoid rescanning large file arrays on unrelated SwiftUI updates.
- Add path-free source-scan breadcrumbs and regression coverage for timeout races, large lists, revision invalidation, and telemetry privacy.

## 1.7.4 - 2026-10-04

### MTP Transfer Reliability
- Recover from a device lock during destination-directory creation with one bounded reconnect and retry, while checking whether the directory was created before retrying.
- Keep completed file transfers untouched when directory recovery runs or fails, and stop the affected transfer cleanly if recovery cannot complete.
- Update aggregate transfer progress incrementally for large queues instead of rescanning every queued item on each progress update.
- Add path-free transfer lifecycle breadcrumbs to Sentry to help diagnose future hangs and transfer failures.

## 1.7.3 - 2026-09-24

### MTP Transfer Reliability
- Keep large-folder MTP transfers alive with activity-based watchdogs and native traversal heartbeats instead of a fixed wall-clock timeout.
- Download MTP files in bounded partial-object transactions so cancellation completes between transactions, preserves the native session, and retries quietly without resetting Android's USB transport.
- Show the active phone's MTP model in the device list and fall back to USB registry names when discovery cannot open it.

## 1.7.2 - 2026-09-24

### MTP Connection and Transfer Reliability
- Reworked USB detection and MTP session ownership into one serialized coordinator with explicit connection states, capped recovery, stale-session cancellation, and structured Terminal diagnostics.
- Added a post-failure recovery for macOS Image Capture daemons that can hold the MTP interface (`ptpcamerad` and `mscamerad-xpc`), using exact-name release and an immediate single retry.
- Selected native MTP devices by the detected USB vendor, product, and serial identity, removed the pre-session device-info probe, and hardened interface/session cleanup.
- Reworked upload packet framing and partial-write handling so SendObject reports payload bytes accurately and handles endpoint-sized packets consistently.
- Drain stale MTP bulk and event data after cancellation, verify the session before reuse, and automatically recover stale startup sessions without manual replug recovery.
- Reduce large-folder upload traffic with bounded batches and per-directory lookup caching, allow slower Android SendObject responses, and automatically reconnect after recoverable native USB timeouts.
- Restored the required USB short-packet terminator for packet-aligned SendObject uploads to prevent final-file hangs on Android devices.
- Added switchable multi-device discovery and fresh-handle Samsung cancellation recovery with bounded automatic reconnect.
- Preserve failed MTP selectors during passive USB discovery, keep the active device stable, and make failed-device retry and handoff bounded.
- Publish transfer cleanup state so device switching re-enables when cancellation or recovery settles.
- Report user-cancelled transfers as cancelled even when native session recovery times out.
- Added invalid local filename rejection and updated support guidance for launch-time detection and transfer failures.
- Use a grid icon for the Applications Finder favorite.
- Preserve the arm64 build while packaging the universal release after the x86_64 clean build.
- Report failed MTP cancellation recovery to Sentry with its native transport details while keeping user cancellations quiet.

## 1.7.1 - 2026-09-14

### MTP Storage and Device Navigation
- Fixed duplicate internal storage reporting on Android devices (e.g., TECNO KI7 and MediaTek chipsets) where duplicate storage endpoints sharing the same underlying volume are now deduplicated.
- Added automatic label disambiguation for distinct storage volumes that report identical descriptions.
- Streamlined sidebar navigation by promoting the connected Android device name directly to the section header and eliminating redundant non-interactive device list items.

### Update Service and Offline Resilience
- Added in-flight request guarding to the updater service to prevent concurrent update checks and button spamming.
- Added disabled button state and an inline progress indicator in Preferences while an update check is active.
- Prevented stacked modal alert dialogs during repeated update check requests.
- Improved update error messaging during offline and timeout conditions with user-friendly guidance.

### Stability and Sentry Error Filtering
- Resolved all production Sentry issues across native USB lifecycles, main-thread performance, and concurrency.
- Offloaded local directory enumeration and conflict detection to background tasks to prevent UI thread hangs during large file transfers.
- Throttled transfer progress updates to 15 Hz to eliminate CoreAnimation / RenderBox render stalls.
- Hardened USB detachment handling and filtered non-actionable disconnects, permission revokes, and user notification denials from error reporting.
- Corrected view hierarchy initialization in AppKit file browser cell views.

### Release Packaging
- Streamlined release packaging to Universal, Intel (x86_64), and Apple Silicon (arm64) DMG bundles.
- Consolidated SHA-256 verification hashes into `latest-mac.yml` and `SHA256SUMS.txt`, eliminating individual `.sha256` file clutter.
- Sentry debug symbols are uploaded directly via `sentry-cli` during CI without publishing debug archives to GitHub Releases.

## 1.7.0 - 2026-08-31

### File browser and drag-and-drop
- Added native drop-target registration and folder highlighting for both collection and table views, allowing files to be dragged and dropped directly into subdirectories.
- Added full interactive support on empty folders: right-click context menus, pane click activation, and drag-and-drop file receiving now work seamlessly on empty directories.
- Preserved native item opacity during drag sessions without leaving dimmed visual ghosts behind in the source grid.
- Overrode `isSelected` in collection item views to bind directly with AppKit's native selection pipeline.
- Restored standard Shift-Click range/interval selection across multiple files from anchor to target across all view modes (List, Icons, Large Icons), matching Finder and Windows Explorer conventions.
- Fixed `Cmd+A` (Select All) to render visual selection highlights on all visible grid items immediately on the first keystroke.
- Implemented `prepareForReuse` on collection items and cell views to eliminate recycled border and selection flicker during fast scrolling.
- Fixed repeated typeahead keypress cycling so only the newly matching item is highlighted instead of stacking selections.

### Clipboard lifecycle and transfer performance
- Fixed clipboard clearing behavior: standard Copy (`Cmd+C`) now keeps items on the clipboard indefinitely for multi-paste across folders; only Cut (`Cmd+X`) consumes and clears the clipboard on paste.
- Offloaded local file copy and move operations to a background thread to prevent UI thread hangs during large file pastes.
- Synchronized the internal clipboard with `NSPasteboard.general`, clearing old system pasteboard contents on every new copy or cut.
- Added automatic clipboard updates on file deletion and file rename to prevent stale references to non-existent paths.
- Automatically cleared device selections and MTP clipboard items on Android device disconnection.

### Navigation and organization controls
- Synchronized pane loading states directly with MTP background scanning to eliminate false "This folder is empty" flashes when entering directories with many files.
- Added an inline Clear button on the active organization banner and a Reset to Defaults action in the organization menu to quickly reset grouping, sorting column/direction, and extension filters.
- Automatically reset active filename search filters and search bar visibility when navigating into subfolders.

## 1.6.9 - 2026-08-20

### Clipboard and transfer UX
- Added Finder-style file Copy and Paste through both keyboard shortcuts and the Edit menu, copying the exact selection from the active pane and pasting into the active pane's current directory.
- Added local-to-local, local-to-MTP, and MTP-to-local clipboard flows while keeping MTP-to-MTP explicitly unsupported and preserving clipboard contents when a request is rejected.
- Added native cancellation signaling through the vendored Kalam/go-mtpx progress callback so Cancel stops the active transfer at the next native USB chunk instead of waiting for the entire current file; native operations remain serialized until cancellation returns.
- Added clear cancellation and retry toasts for drag/drop and Paste attempts while native cancellation is finishing, and kept confirmed cancellation out of Sentry issues.
- Added concise copy confirmation toasts for files, folders, and multiple selected items.

### Search and file-browser behavior
- Fixed direct filename search so non-matching files and folders are both hidden, including a strict no-match result instead of leaving every folder visible.
- Made the search control focus its field immediately when opened and release focus when closed.
- Kept pane activation aligned with the last clicked file pane so Paste uses the intended destination, including clicks on empty pane space.
- Made AppKit browser updates idempotent and stopped redundant selection reloads, preserving native selection, blank-space deselection, keyboard focus, double-click opening, and stable icon-grid highlighting.

### USB detection and reporting
- Stopped auto-detection from selecting the first unrelated USB device; attach events now remain candidates until Kalam discovers an MTP-capable endpoint.
- Registered the active native device identity only after successful initialization, matching vendor, product, and serial data when available so unrelated USB devices cannot suppress Android reconnects.
- Deduplicated attach and detach handling, invalidated stale reconnect work, and preserved the active connection across unrelated device changes.
- Restored immediate launch-time USB scanning, bounded reconnect attempts, and stale-connection cleanup for phones already attached before macMTP opens and for rapid replug sequences.
- Routed lifecycle information and expected no-device conditions to breadcrumbs while retaining actionable native transport failures as Sentry events with redacted context.

### Verification and maintenance
- Added regression coverage for strict search filtering, clipboard selection and routing, cancelled-transfer lifecycle, USB identity matching, Sentry severity filtering, AppKit reload stability, and file-cell layout.
- Verified the native response contract, Swift test suite, shell and plist checks, x86_64 release bundle architecture/signature, and release packaging prerequisites.
- Verified 60 Swift tests, vendored Go compilation, native cancellation exports, and cancellation classification coverage.

### Updater hotfix
- Fixed the API-rate-limit fallback to download the published universal DMG asset and report the HTTP status and redacted URL when an update download fails.

### Crash hotfix
- Removed the custom AppKit host-view coordinate-system override that could trigger a Swift concurrency executor crash during collection-view drag sessions.

## 1.6.8 - 2026-08-08

### MTP reliability
- Vendored the Kalam native adapter and its pinned Go dependency tree into macMTP, including license metadata and native contract checks. Builds and CI are now self-contained.
- Preserved the upstream MTP contracts across the native bridge: empty collections decode as `[]`, successful mutations require `data: true`, native `errorType` values are retained, and create/rename object IDs are available to Swift.
- Added a FIFO native-operation gate and a directory coordinator that serializes refresh, create, rename, and delete work, coalesces identical refreshes, rejects stale results, and keys snapshots by storage, path, and hidden-file visibility.
- Fixed empty-directory loading and refresh failure handling so a failed listing cannot masquerade as a different folder or a false empty directory.
- Made create, rename, and delete publish confirmed native results immediately. macMTP no longer sends an extra directory walk immediately after a mutation, avoiding Android devices that time out and close the USB session during that follow-up request.
- Added trimmed-name validation, listing-first duplicate detection, native fallback checks when a valid listing is unavailable, explicit duplicate conflict messages, and captured mutation destinations that are independent of selection.

### Finder-like file browser
- Replaced custom SwiftUI file-cell interaction with AppKit-backed collection and table views for native pointer-down selection, Command/Shift selection, blank-space deselection, keyboard focus, and double-click-only opening.
- Stabilized icon-grid geometry with fixed cells, reserved icon and label regions, fixed column sizing, two-line names, and selection backgrounds aligned to the cell bounds.
- Added Finder-style typeahead with repeated-letter cycling, multi-character queries, no-match recovery, exact single selection, modal/text-field suppression, and reset behavior after navigation, refresh, clicks, and dialogs.
- Centralized rename and New Folder dialogs with captured destination paths, reliable initial text, duplicate-submit protection, progress state, and dialog-preserving retry errors.
- Added visible organization headers with separator rules, group names, item counts, and explicit summaries for active grouping, sorting direction, and extension filters.

### Transfer and connection behavior
- Fixed transfer progress callback routing and frozen progress states, converted the upstream decimal MB/s callback to bytes per second without changing its units, and prevented invalid-storage transfers from starting.
- Made pause/resume operate at the file boundary: the current file finishes, then the queued transfer waits. Added visible pause feedback and transfer status notifications.
- Preserved clipboard state when a transfer request is rejected because another transfer is active, and routed native transfer failures to the correct completion callback.
- Reworked USB lifecycle handling around the active device identity with interface-settling debounce, immediate verified detach state, connection generations, cancellation of stale connection tasks, and reconnect reporting.

### Reporting, support, and release quality
- Expanded structured Sentry context for native operation, operation phase, error type, retry count, refresh coalescing, conflict classification, reconciliation state, USB events, reconnect results, and session generation while keeping paths and device identifiers redacted.
- Kept expected user/device conditions out of noisy error reports while preserving actionable native and transport failures for diagnosis.
- Added bug and feature issue templates, support-log guidance, native response fixtures, reliability tests, typeahead and grid tests, USB lifecycle tests, and release bundle validation.
- Hardened CI and release packaging with vendored native builds, shell/plist checks, architecture and signature verification, Sentry DSN/symbol validation, artifact checks, and changelog-driven release notes.

## 1.6.7 - 2026-07-29

- Filtered expected MTP device disconnects (`deviceNotConnected` and `no MTP devices found`) from Sentry error logging to eliminate false-positive production crash alerts.

## 1.6.6 - 2026-07-27

- Added ETag HTTP caching (`If-None-Match`), 6-hour background check throttling, and web HEAD redirect fallback to `UpdaterService` for GitHub API rate-limit resilience.
- Ensured updater alert prompts display clean, user-friendly version information and direct download links without technical jargon.

## 1.6.5 - 2026-07-27

- Set anonymous crash and error reporting to enabled by default, maintaining user privacy controls in Preferences.
- Filtered expected hardware and device states (locked phone screen, charging-only mode, USB disconnects) from Sentry error logging to eliminate false-positive production alerts.
- Added clear, actionable user guidance when an Android phone screen is locked or USB mode is set to Charging Only ("No storage found on device. Please unlock your Android phone screen and ensure its USB connection mode is set to 'File Transfer' (MTP), then click Retry.").
- Conducted codebase cleanup by stripping redundant inline comments across all source files.

## 1.6.4 - 2026-07-26

- Added customizable Navigation Sidebar positioning, allowing the sidebar to be docked on either the Left or Right side of the window.
- Removed internal developer "Send Test Report" button from Preferences UI.
- Added direct "Report an Issue / Bug…" action in Preferences for user feedback and issue submission.

## 1.6.3 - 2026-07-26

- Fixed main-thread App Hanging in UpdaterService by converting synchronous runModal alert calls to non-blocking window sheet modals.
- Fixed error handling for GitHub update checks by adding diagnostic logging and clear messaging for HTTP 403 rate limits.
- Fixed file transfer error messages for write permission restrictions (NSCocoaErrorDomain 513).
- Fixed MTP device state recovery on USB disconnection or KalamError.deviceNotConnected.

## 1.6.2 - 2026-07-22

- Added filename-only search, separate extension filtering, and sort/group controls for name, size, type, and modified date.
- Added icon-view grouping by kind, extension, size range, and modified date while keeping folders navigable.
- Fixed status-bar size summaries to count direct files only and avoid recursive MTP folder scans that can spike CPU.
- Fixed MTP directory refresh behavior to avoid recursive root walks that can trigger invalid object handle errors on some Android devices.
- Fixed updater download progress so downloads show determinate progress when possible and only become installable after the artifact is staged.
- Added opt-in Sentry crash/error reporting with path redaction, project validation, test reporting, and dSYM upload support in release packaging.
- Fixed GitHub API update checks by adding the required User-Agent header to UpdaterService requests.
- Added reusable screenshot demo mode and replaced old manual screenshots with generated mock screenshots.
- Added a static Vercel-ready website that mirrors the README without overstating current features.
