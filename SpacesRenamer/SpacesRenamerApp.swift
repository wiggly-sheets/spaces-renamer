import SwiftUI

@main
struct SpacesRenamerApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  var body: some Scene {
    // SceneBuilder on this SDK supports runtime conditionals only via
    // #available, so the MenuBarExtra stays present and the label view
    // goes empty when the item is hidden (a hidden item cannot be clicked,
    // and reopening the app/hotkey opens Settings via appDelegate).
    MenuBarExtra {
      PopoverContent(appDelegate: appDelegate)
        .environment(appDelegate.preferences)
        .environment(appDelegate.spaces)
        .environment(appDelegate.injection)
        .environment(appDelegate.appModel)
    } label: {
      MenuBarLabelView()
        .environment(appDelegate.preferences)
        .environment(appDelegate.spaces)
    }
    .menuBarExtraStyle(.window)
    // Scene-root injection: every system-driven instantiation of this scene's
    // content (hotkey, deeplink, menu-bar navigation) inherits these objects.
    .environment(appDelegate.preferences)
    .environment(appDelegate.spaces)
    .environment(appDelegate.injection)
    .environment(appDelegate.appModel)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("Settings\u{2026}") {
          appDelegate.appModel.openSettings(
            preferences: appDelegate.preferences,
            spaces: appDelegate.spaces,
            injection: appDelegate.injection
          )
        }
        .keyboardShortcut(",", modifiers: .command)
      }
    }
  }
}

/// The menu bar label as its own view so it reads the observed stores directly.
/// SwiftUI re-evaluates the closure whenever `SpaceStore` or `PreferencesStore`
/// changes, so the label follows the active Space, profile, naming mode and
/// display mode without relaunching.
private struct MenuBarLabelView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(SpaceStore.self) private var spaces

  var body: some View {
    if preferences.showMenuBarIcon {
      switch preferences.menuBarDisplayMode {
      case .icon:
        Image(systemName: "rectangle.grid.2x2")
      case .spaceName, .spaceNumberAndName:
        let label = spaces.menuBarLabel(
          for: preferences.menuBarDisplayMode,
          preferences: preferences
        )
        if label.isEmpty {
          Image(systemName: "rectangle.grid.2x2")
        } else {
          Text(label)
        }
      }
    } else {
      EmptyView()
    }
  }
}

/// The menu-bar popover: the rename grid plus the actions formerly in the
/// status item's right-click menu (naming mode, injection, Settings, Quit).
private struct PopoverContent: View {
  let(appDelegate):AppDelegate

  @Environment(PreferencesStore.self) private var preferences
  @Environment(InjectionManager.self) private var injection
  @Environment(AppModel.self) private var appModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      RenamerView()
      Divider()
      footer
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Menu {
          ForEach(NamingMode.allCases) { mode in
            Button {
              preferences.setNamingMode(mode)
            } label: {
              if mode == preferences.namingMode {
                Label(mode.title, systemImage: "checkmark")
              } else {
                Text(mode.title)
              }
            }
          }
        } label: {
          Label(preferences.namingMode.title, systemImage: "wand.and.stars")
        }
        .help("Naming mode")

        Spacer()

        Label(injection.state.title, systemImage: injection.state.symbol)
          .foregroundStyle(injectionTint)
          .help(injection.state.detail)

        Button {
          if injection.state == .active {
            preferences.setAutomaticInjectionEnabled(false)
            injection.deactivate()
          } else {
            preferences.setInjectionConsent(true)
            injection.injectNow()
          }
        } label: {
          Text(injection.state == .active ? "Deactivate" : "Inject Now")
        }
        .disabled(injection.operationInProgress)

        Button {
          appDelegate.quit()
        } label: {
          Image(systemName: "power")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Quit")
        .help("Quit (\u{2318}Q)")
        .keyboardShortcut("q", modifiers: .command)
      }

      if case .error(let message) = injection.state {
        Text(message)
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }

      Toggle("Keep Dock Renaming Active", isOn: Binding(
        get: { preferences.automaticInjectionEnabled },
        set: { enabled in
          if enabled {
            preferences.setInjectionConsent(true)
            if injection.state != .active {
              injection.injectNow()
            }
          } else {
            preferences.setInjectionConsent(false)
            injection.deactivate()
          }
        }
      ))
      .toggleStyle(.switch)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .controlSize(.small)
  }

  private var injectionTint: Color {
    switch injection.state {
    case .active: return .green
    case .error, .unsupported: return .red
    case .prerequisitesMissing: return .orange
    default: return .secondary
    }
  }
}