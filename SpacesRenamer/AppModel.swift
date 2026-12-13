import AppKit
import SwiftUI

/// Owns the Settings window. Kept out of AppDelegate so the delegate focuses on
/// application behavior; the window is reused (never recreated) across opens.
///
/// Exception (mac-design rule 40): this is a custom `NSWindow`, not a SwiftUI
/// `Settings` scene, because AppDelegate must open Settings programmatically
/// from the global hotkey, the `renamer` deeplink, and app-reopen — entry
/// points a `Settings` scene cannot serve from the delegate in this accessory
/// `MenuBarExtra` app. The window therefore mimics a Settings scene: the
/// title carries the current section, the last section is remembered, and
/// the content uses grouped forms.
@MainActor
@Observable
final class AppModel {
  var settingsWindow: NSWindow?

  /// Deleted-profile snapshots for Undo, newest last. Held here, not in
  /// the Profiles view, so Undo survives switching Settings sections
  /// (which recreates the view and its `@State`).
  struct ProfileDeletion {
    let profile: SpaceProfile
    let index: Int
    let wasActive: Bool
  }
  var profileDeletions: [ProfileDeletion] = []

  func openSettings(preferences: PreferencesStore, spaces: SpaceStore, injection: InjectionManager) {
    if let settingsWindow {
      settingsWindow.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }

    let controller = NSHostingController(
      rootView: SettingsView()
        .environment(preferences)
        .environment(spaces)
        .environment(injection)
        .environment(self)
    )
    let window = NSWindow(contentViewController: controller)
    window.title = UserDefaults.standard.string(forKey: "settingsSection") ?? "General"
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.setContentSize(NSSize(width: 780, height: 520))
    window.minSize = NSSize(width: 680, height: 440)
    window.center()
    window.isReleasedWhenClosed = false
    settingsWindow = window
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}