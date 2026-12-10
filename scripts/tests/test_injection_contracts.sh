#!/usr/bin/env bash
# Contracts the injection pipeline depends on: the host it loads into, the
# activation prerequisites, the hook's instrumentation, and the publication
# wiring. These moved out of test_settings_contracts.sh when the settings pane
# became Swift; they guard the shell and Swift strings the two halves share.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INJECTOR="$ROOT/injection/injector.sh"
EMBED="$ROOT/scripts/embed-injection.sh"
HOOK="$ROOT/spaces-renamer/spacesRenamer.m"
SPACESBAR="$ROOT/spaces-renamer/SRSpacesBarHook.m"
MANAGER="$ROOT/SpacesRenamer/InjectionManager.swift"
DIAGNOSTICS="$ROOT/SpacesRenamer/DiagnosticsModel.swift"
PREFS="$ROOT/SpacesRenamer/PreferencesStore.swift"
SPACES="$ROOT/SpacesRenamer/SpaceStore.swift"
PATHS="$ROOT/SpacesRenamer/Paths.swift"
APP_DELEGATE="$ROOT/SpacesRenamer/AppDelegate.swift"
SWIFT_INJECTOR="$ROOT/SpacesRenamer/Injector.swift"

pass=0
fail=0

assert_fixed() {
  local description="$1" text="$2" file="$3"
  if grep -F -q -e "$text" "$file"; then
    pass=$((pass + 1))
    echo "ok - $description"
  else
    fail=$((fail + 1))
    echo "FAIL - $description ($file has no '$text')"
  fi
}

assert_absent() {
  local description="$1" text="$2" file="$3"
  if [[ ! -f "$file" ]]; then
    fail=$((fail + 1))
    echo "FAIL - $description (missing file $file)"
    return 0
  fi
  if grep -F -q -e "$text" "$file"; then
    fail=$((fail + 1))
    echo "FAIL - $description ($file still has '$text')"
  else
    pass=$((pass + 1))
    echo "ok - $description"
  fi
}

# --- the host the hook loads into ---------------------------------------------

assert_fixed "the injector picks the host by macOS major version" '-ge 27' "$INJECTOR"
assert_fixed "macOS 27 and later host the bar in WindowManager" 'echo WindowManager' "$INJECTOR"
assert_fixed "macOS 26 and earlier host the bar in Dock" 'else echo Dock' "$INJECTOR"
assert_fixed "the marker is read from WindowManager's own domain" \
  'WindowManager) domain=com.apple.WindowManager' "$INJECTOR"

# --- activation prerequisites --------------------------------------------------

assert_fixed "activation uses a short-lived DYLD window" \
  'DYLD_VAR="DYLD_INSERT_LIBRARIES"' "$INJECTOR"
assert_fixed "the injector knows the arm64e boot argument" \
  'ARM64E_FLAG="-arm64e_preview_abi"' "$INJECTOR"
assert_fixed "the app demands the arm64e boot argument" \
  'let requiredArguments = ["-arm64e_preview_abi"]' "$MANAGER"
assert_fixed "diagnostics reports the arm64e boot argument" \
  'output.contains("-arm64e_preview_abi")' "$DIAGNOSTICS"
assert_fixed "the app demands disabled filesystem protections" \
  '"filesystem protections: disabled"' "$MANAGER"
assert_fixed "diagnostics accepts disabled filesystem protections" \
  '("Filesystem protections", "filesystem protections: disabled")' "$DIAGNOSTICS"
assert_fixed "the app demands disabled debugging restrictions" \
  '"debugging restrictions: disabled"' "$MANAGER"
assert_fixed "the app demands disabled NVRAM protections" \
  '"nvram protections: disabled"' "$MANAGER"
assert_fixed "the app checks for Apple silicon support" \
  'sysctlbyname("hw.optional.arm64"' "$MANAGER"
assert_fixed "automatic injection has a cooldown" \
  'automaticInjectionCooldown: TimeInterval = 30' "$MANAGER"
assert_fixed "elevation runs through the osascript admin prompt" \
  '"/usr/bin/osascript"' "$SWIFT_INJECTOR"
assert_fixed "elevation asks for administrator privileges" \
  'with administrator privileges' "$SWIFT_INJECTOR"

# --- consent is recorded before injection starts -------------------------------

consent_line=$(grep -n -F -m 1 -e 'preferences.setInjectionConsent(granted)' "$APP_DELEGATE" | cut -d: -f1 || true)
inject_line=$(grep -n -F -m 1 -e 'injection.injectNow()' "$APP_DELEGATE" | cut -d: -f1 || true)
if [[ -n "$consent_line" && -n "$inject_line" && $consent_line -lt $inject_line ]]; then
  pass=$((pass + 1))
  echo "ok - injection consent is recorded before injection starts"
else
  fail=$((fail + 1))
  echo "FAIL - injection consent must be recorded before injection starts (consent line '$consent_line', injectNow line '$inject_line' in $APP_DELEGATE)"
fi

# --- the hook's instrumentation and retry -------------------------------------

assert_fixed "the hook emits an os_signpost interval" \
  'os_signpost_interval_begin(log, signpostID, "ApplyNames")' "$HOOK"
assert_fixed "the hook retries a label apply" 'static void scheduleApplyRetry(' "$SPACESBAR"

# --- dock publication wiring ---------------------------------------------------

assert_fixed "names publish only from an installed copy" \
  'publishesToDockDomain: NativeAppManagement.publishesToDockNames' "$PREFS"
assert_fixed "monitors publish only from an installed copy" \
  'publishesToDockDomain: NativeAppManagement.publishesToDockNames' "$SPACES"
assert_fixed "preferences notify the hook after publishing names" \
  'notifyPost(Paths.namesChangedNotification)' "$PREFS"
assert_fixed "spaces notify the hook after publishing names" \
  'notifyPost(Paths.namesChangedNotification)' "$SPACES"
assert_fixed "preferences notify the hook only when published names change" \
  'if published != displayedNames {' "$PREFS"
assert_fixed "spaces notify the hook only when the layout changed" \
  'if changed { notifyPost(Paths.namesChangedNotification) }' "$SPACES"
assert_fixed "the names wire key is pinned" \
  '"SpacesRenamerNames"' "$PATHS"
assert_fixed "the monitors wire key is pinned" \
  '"SpacesRenamerMonitors"' "$PATHS"
assert_fixed "the spans wire key is pinned" \
  '"SpacesRenamerSpansDisplays"' "$PATHS"
assert_fixed "the dock wire domain is pinned" \
  '"com.apple.dock"' "$PATHS"
assert_fixed "the hook names wire key is pinned" \
  '@"SpacesRenamerNames"' "$HOOK"
assert_fixed "the hook monitors wire key is pinned" \
  '@"SpacesRenamerMonitors"' "$HOOK"
assert_fixed "the hook spans wire key is pinned" \
  '@"SpacesRenamerSpansDisplays"' "$HOOK"
assert_fixed "the hook names-changed notification is pinned" \
  '"com.wiggly-sheets.spaces-renamer.names-changed"' "$SPACESBAR"

# --- the legacy layout is gone -------------------------------------------------

assert_absent "the injector carries no dylinject" 'dylinject' "$INJECTOR"
assert_absent "the embed script carries no dylinject" 'dylinject' "$EMBED"
assert_absent "the hook carries no dylinject" 'dylinject' "$HOOK"
assert_absent "the injector carries no agent label" 'AGENT_LABEL' "$INJECTOR"
assert_absent "the injector never lists launch agents" 'launchctl list' "$INJECTOR"
if grep -r -F -q --exclude-dir=.build --exclude-dir=.swiftpm -e 'dylinject' "$ROOT/SpacesRenamer" "$ROOT"/spaces-renamer/SR*.m "$HOOK"; then
  fail=$((fail + 1))
  echo "FAIL - dylinject found in the app or hook sources"
else
  pass=$((pass + 1))
  echo "ok - no dylinject anywhere in the app or hook sources"
fi

if [[ $fail -ne 0 ]]; then
  echo "$fail failed, $pass passed" >&2
  exit 1
fi
echo "$pass passed"
