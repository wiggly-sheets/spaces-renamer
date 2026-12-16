# Changelog

## [Unreleased]

### Added

- Empty Spaces can show the native "Desktop N", "Empty", or a blank title. Each naming mode stores its own choice, defaulting to the native title. The config file accepts `empty_space_style` as a fallback plus `empty_space_style_manual`, `empty_space_style_applications`, and `empty_space_style_yabai_labels` (`desktop`, `empty`, or `blank`); legacy `show_empty_spaces` remains supported.
- Desktop numbers now map correctly across multiple displays, and visible Space labels refresh when names change without switching Spaces.
- Settings now use native grouped forms, remember the last section, name the window after the section, and expose the standard Settings item (Cmd-,). The menu-bar popover and Space cards no longer layer Liquid Glass over system glass or content.
- Deleting a profile now offers Undo, restoring the profile, its Space names, its position, and its active state.

### Changed

- The injected Dock bundle now builds as a full Swift Package Manager dynamic library (`make plugin` runs `swift build --arch arm64e`); the Xcode project and `project.yml` are removed. Clang analysis runs over the sources directly.

### Fixed

- Injection now treats a payload left by another version as stale and reinjects the current hook instead of trusting the running one.
- A profile name typed but not submitted is no longer lost when switching profiles, and generated names in the popover stay current when windows change.
- A profile name typed but not submitted is also saved when leaving the Profiles Settings section, a popover name edit is no longer discarded when the Space snapshot refreshes after Tabbing away from the field (and saves to the profile it started in after a profile switch), and profile Undo now survives switching Settings sections and multiple deletions.
- The build version no longer carries a `-dirty` suffix from uncommitted changes, so the injected payload and the app always report the same version.
- Closing the popover or leaving the Spaces Settings section no longer rewrites a Space name from an untouched cell, so edits made in the config file while the cell was open survive.

## [2.0.0] - 2026-11-22

### Added

- The app now ships a layered Icon Composer icon: macOS 26 and 27 render the native Liquid Glass icon in light, dark, and tinted appearances, while `actool` still emits the legacy `.icns` for macOS 14 and 15.

### Changed

- Removed the persistent DYLD/LaunchAgent backend and the injection-method preference. The app now has one injection path: the targeted MIP loader. There is no way to arm a global `DYLD_INSERT_LIBRARIES` for every app.
- MIP activation is now per-user and unprivileged. The app installs only MIP's `loader.dylib` and the renaming bundle under `~/Library/Application Support/SpacesRenamer/mip`, briefly injects that loader into Dock or WindowManager, and leaves no daemon, Mach service, LaunchDaemon, or system directory behind. MIP's name filter still limits the renaming hook to the Spaces-bar host.
- The build follows the shared Makefile vocabulary of the estate: `make` prints the list of the targets, and `build`, `test`, `app`, `dmg`, `release-artifacts`, `release VERSION=x.y.z` and `clean` do the work. `make release` takes the version from the command line, refuses a dirty working tree, a version whose tag already exists and a bundle that reports another version, creates the annotated tag locally and prints the push command. It never pushes.
- The tag is the only source of the version. `MARKETING_VERSION` in the Xcode project is a build setting that the Makefile overrides, and the release workflow passes the version of the tag to the build.
- The checksum file next to the disk image is written by `make release-artifacts` and names the bare asset now: the digest, two spaces, `SpacesRenamer-v<version>.dmg`. `shasum -c` reads it.

### Fixed

- MIP activation now checks the system Library Validation exception before it restarts the host. Diagnostics reports the missing prerequisite and copies the one-time `DisableLibraryValidation` command.
- MIP no longer needs `amfi_get_out_of_my_way` on macOS 27. The old daemon path could not start its ad-hoc `injectd` with a restricted entitlement, and the workaround disabled AMFI system-wide, which broke the JVM. The targeted loader path gets the hook into Dock or WindowManager without changing AMFI or any boot argument.
- macOS 26 and 27 now draw the app with the native Liquid Glass design. The build stamps the macOS 26 SDK floor into `LC_BUILD_VERSION` instead of the 14.0 deployment target, which previously made macOS select the legacy appearance even though the app compiled against the current SDK. Glass surfaces also batch through the native effect container and use the system interaction response on macOS 26+.
- The Injection settings page no longer stretches the Settings window when the Details section is expanded: the details now scroll inside a bounded box.
- The injected hook now runs only in the process that draws the Spaces bar for the running macOS release (Dock up to macOS 26, WindowManager from macOS 27). DYLD injection reaches every process the user launches, so the old check let unrelated apps run the legacy Dock layer path and even write a plugin marker into their own preferences. On macOS 27 the legacy path is disabled entirely; before, it scanned display-width layers in WindowManager without renaming anything.
- The plugin handshake reads only the current release's host domain, and a live marker from another app version is treated as stale. Dock keeps running on macOS 27, so its marker could previously report the hook as active when WindowManager had never loaded it; an update now restages the payload instead of leaving the previous release's hook in place.
- The injected payload reports the same version as the app: the `plugin` target now passes `MARKETING_VERSION`, which was stuck at the project default and made the plugin version (and any staleness check) meaningless.
- First-launch injection consent now waits for the asynchronous setup check, so a missing boot argument or SIP configuration shows the setup notice instead of starting elevation immediately.
- Injection runtime status reports the launchservicesd hook as unknown instead of off when the app cannot read the root-owned process, and a staging build clears a stale Spaces error.

<!-- pre-versioning -->

## 1.1.1 (2026-10-19)

### Changed

- The release is now Apple silicon only: the x86_64 slices were dropped from the app, the Dock hook and the bundled runtime.

### Removed

- The `app-tahoe` and `app-gg` build targets and the `make universal` target are gone; `make app` builds the only app and `make build-all` replaces `make universal`.

## 1.1.0 (2026-10-19)

### Added

- The app now ships its own private MIP runtime: the prebuilt runtime is bundled with the app and installed on demand under `/Library/SpacesRenamer/mip`, so no separate MIP install is needed and a system MIP install stays untouched. The DYLD path remains available as an explicit fallback.
- Settings and Diagnostics now report the state of the injection runtime, and Settings offers a "Remove injection runtime" action that uninstalls the private runtime.
- Diagnostics now shows a "LaunchAgent injector (backup)" check that reports whether the DYLD fallback is armed, so the backup path is visible next to the MIP one.

### Changed

- Only the copy installed in /Applications publishes Space names and the monitor layout into the live `com.apple.dock` preference domain, so staging builds can no longer blank the Dock's Space names. A staging build that must drive the real hook opts in with `-publishDockNames YES`.
- The Injection settings page now explains each injection method in a tooltip next to the method picker and keeps the runtime details behind a collapsed "Details" section, so only the status, the method in use, and the actions stay visible.

### Fixed

- The app no longer crashes at launch on macOS 27: the menu bar label now receives the observed stores it reads, instead of trapping with "No Observable object of type PreferencesStore found".
- Injection now repairs MIP's broken launchservicesd hook. MIP hooks launchservicesd through the one-shot boot job `local.lsdinjector`; when launchservicesd was replaced after that job ran, no process received `mip/loader.dylib`, the bundle was never loaded, and the stale plugin marker kept the app reporting "Renaming off" forever. The injector now probes the real daemon label (`local.injectd`), re-injects the hook into the running launchservicesd, and skips the repair when the hook is already there.
- Injection now reports why it failed instead of only "Renaming off": the injector output and the error message are shown in Settings and in the menu bar popover, and the automatic injection waits for the host to load the bundle before asking for administrator approval, so a login no longer prompts for elevation.
- `make app` no longer ships a stale binary: the app target now compiles a real release build for both architectures before copying the binary into the bundle.
- The release build works on the CI runner again: `make app` builds the app with xcodebuild in a single pass over both architectures, because SwiftPM's own multi-architecture build fails on the runner's toolchain with a duplicate-output-file error.
- A tagged release build no longer reports a `-dirty` version: the version is resolved once, before the build touches tracked files, so `CFBundleShortVersionString` reads the bare tag version.

## 1.0.1 (2026-08-01)

### Changed

- Injection onboarding now runs after the move-to-Applications decision, offers Launch at Login as a recommended first-run choice, and explains that macOS requests administrator approval after Dock and computer restarts.
- Injection Settings now groups “Keep Dock renaming active,” Launch at Login, restart coverage, readiness, and a single Inject Now recovery action.

### Fixed

- Injection health rejects stale payload versions, checks both the boot argument and required SIP configuration, distinguishes cancelled authorization from failure, suppresses repeated prompts for the same Dock PID, and prevents overlapping injection attempts.
- Updating an outdated hook now requires an explicit Dock-restart confirmation before the new bundled payload is injected.

## 1.0.0 (2026-08-01)

### Added

- [Ticket 10] Embed injection stack in app bundle: app bundle now carries full injection stack at build time (injection script, injector executable, payload) at a stable, code-signed-safe location
- [Ticket 11] GUI-driven injection with admin-prompt elevation: Settings → Injection shows health, Dock PID, payload version, and recovery controls; clicking Inject runs the embedded stack via the system password/Touch ID prompt; health reflects the Dock handshake, not just injector exit
- [Ticket 12] Persistent consent flow: first launch asks for consent; a grant persists and enables automatic injection without another app-level consent prompt (the macOS administrator prompt still appears for each privileged run); declining leaves injection off and does not prompt again on every launch
- [Ticket 13] Automatic reinjection: with consent granted, the app keeps itself injected — reinjects on Dock restart and at computer restart via existing launch-at-login; controlled by Settings toggle
- [Ticket 14] Recovery affordances: two-click recovery when app running but injection inactive (e.g., Dock crashed/restarted while automation was off) — re-inject entry in menu bar plus Settings button; inactive state surfaced in menu bar + Settings
- Space renaming in Settings, using the same per-display editor as the menu-bar popover
- An `sr(1)` manual page generated with scdoc and bundled with the app

### Changed

- Injection setup now requires `-arm64e_preview_abi`, treats `amfi_get_out_of_my_way=1` as conditional troubleshooting, documents full and partial SIP configurations, and avoids nested `sudo` when the bundled script is already elevated
- Dock-hook health now distinguishes payload loading from Mission Control verification, and the optimized hook uses a geometrically filtered `CALayer` entry path compatible with macOS 26.6
- Yabai-driven application names now use a bounded event throttle with a trailing convergence pass, so move/resize bursts cannot postpone new-window names until the next Space change; Mission Control entry forces an immediate snapshot
- Generated app bundles, legacy build directories, and Xcode project backup files are excluded or removed from the repository

## 0.9.0 (2026-07-30)

### Added

- CLI tool (`sr`) for status, renamer, settings, profile switching, naming mode, and Space naming commands. Symlinked to `~/.local/bin/sr` on app launch.
- Deeplink URL scheme (`spacesrenamer://`) for integration from browsers, Shortcuts, or any URL opener. Supports all CLI commands plus direct Space naming with URL-encoded names.
- Config file (`~/.config/spacesrenamer/config.toml`) for external profile and settings management. Watched live — no restart needed.
- yabai health check in Settings: runs `yabai -m query --spaces` to confirm yabai is actually responding (replaces unreliable socket path guessing).
- Architecture table in README showing expected slices per artifact.

### Changed

- README reorganized with Usage section covering Menu Bar, CLI Tool, Deeplinks, and Config File.
- yabai status checker simplified to single green/red indicator based on command response.

### Fixed

- CLI `sr status` now triggers a deeplink to write the status file before reading it, so it always returns fresh data.

## 2025-06-10

### Added

- Profiles, live profile switching, settings, a global renamer hotkey, and optional automatic app-based names.
- Native launch-at-login and Applications-folder relocation controls.
- Native shortcut recorder in Settings with live global-hotkey updates.
- A General setting to hide the menu bar icon, with Settings reopened when the running app is launched again.
- A third naming mode that mirrors live yabai Space labels alongside manual profiles and app-based names.
- An opt-in Apps-mode setting that lists each real window separately, including repeated application names.
- A menu bar display setting for the app icon, current Space name, or Space number and name.

### Changed

- Rebuilt the user-facing app in SwiftUI while retaining the proven Dock injection implementation.
- App and Dock injection bundle now build as universal binaries.
- Refreshed app and menu bar artwork.
- Dynamic naming uses yabai's live Space labels or spaces/windows data directly.
- Automatic names now update from debounced yabai window, Space, display, and Mission Control events instead of periodic polling.
- yabai application visibility and Space/display change signals now reconcile dynamic names without polling.
- The injected Dock hook now caches unchanged plist data, discovered text layers, and CoreText measurements; registers observers once; and refreshes only changed Space-label subtrees.

### Fixed

- Ignore yabai placeholder, hidden, minimized, background, and nonstandard window records when generating automatic Space names, using the same standard-root-window test as Spacemap.
- Order automatically generated app names by their windows' on-screen position, left to right and then top to bottom.
- Install the `NSApplicationDelegate` explicitly at startup so menu-bar setup, native move prompting, hotkeys, and settings initialization actually run.
- Avoid Tahoe/Thaw's stale hidden-item record by using the fork's bundle identity, creating the status item after app launch, and deferring the Applications-folder prompt until the item is published.
- Give the Tahoe status item a new persistent identity and use an icon-only SF Symbol.

### Removed

- Removed the unreliable private WindowServer fallback for automatic app detection; automatic naming now clearly requires yabai.
- Removed the retired AppKit storyboard UI, legacy login scripts, LetsMove framework, unused artwork, screenshots, release archive, and MacEnhance cleanup script.
