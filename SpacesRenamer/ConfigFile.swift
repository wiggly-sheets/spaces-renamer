import Foundation

@MainActor
final class ConfigFile: ObservableObject {
  static let directoryURL: URL = {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/spacesrenamer")
  }()

  static let fileURL: URL = directoryURL.appendingPathComponent("config.toml")

  @Published private(set) var lastReadError: String?
  @Published private(set) var lastWatchError: String?

  private var watcher: ReplacingFileWatcher?
  private let preferences: PreferencesStore

  private static let emptySpaceStyleKeys: [String: NamingMode] = [
    "empty_space_style_manual": .manual,
    "empty_space_style_applications": .applications,
    "empty_space_style_yabai_labels": .yabaiLabels,
  ]

  private struct ParsedSettings {
    var namingMode: NamingMode?
    var showMenuBarIcon: Bool?
    var menuBarDisplayMode: MenuBarDisplayMode?
    var showDuplicateApplications: Bool?
    var emptySpaceStyles: [NamingMode: EmptySpaceStyle] = [:]
    var hotkey: HotkeyPreference?
    var loginItemEnabled: Bool?
    var activeProfileID: UUID?
  }

  init(preferences: PreferencesStore) {
    self.preferences = preferences
    createIfMissing()
    read()
    startWatching()
  }

  var fileExists: Bool {
    FileManager.default.fileExists(atPath: Self.fileURL.path)
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }

  // MARK: - Read & Parse

  func read() {
    guard fileExists else { return }
    do {
      let contents = try String(contentsOf: Self.fileURL, encoding: .utf8)
      let parsed = try TOML.parse(contents)
      let settings = parsedSettings(from: parsed)
      let namesByProfileID = parsedProfileNames(from: parsed)
      preferences.applyConfiguration(
        namingMode: settings.namingMode,
        showMenuBarIcon: settings.showMenuBarIcon,
        menuBarDisplayMode: settings.menuBarDisplayMode,
        showDuplicateApplications: settings.showDuplicateApplications,
        emptySpaceStyles: settings.emptySpaceStyles,
        hotkey: settings.hotkey,
        activeProfileID: settings.activeProfileID,
        namesByProfileID: namesByProfileID
      )
      if let loginItemEnabled = settings.loginItemEnabled,
         loginItemEnabled != preferences.loginItemEnabled {
        preferences.setLoginItemEnabled(loginItemEnabled)
      }
      lastReadError = nil
    } catch {
      lastReadError = error.localizedDescription
    }
  }

  private func parsedSettings(
    from parsed: [String: [String: [String: TOMLValue]]]
  ) -> ParsedSettings {
    guard let settings = parsed["settings"]?[""] else { return ParsedSettings() }
    var result = ParsedSettings()
    var hotkey = preferences.hotkey
    var hasHotkeySetting = false
    var legacyGlobalStyle: EmptySpaceStyle?
    var legacyShowEmptySpaces: Bool?

    for (key, value) in settings {
      switch key {
      case "naming_mode":
        if let s = value.stringValue, let mode = NamingMode(rawValue: s) {
          result.namingMode = mode
        }
      case "show_menu_bar":
        result.showMenuBarIcon = value.boolValue
      case "menu_bar_display":
        if let s = value.stringValue, let mode = MenuBarDisplayMode(rawValue: s) {
          result.menuBarDisplayMode = mode
        }
      case "show_duplicate_apps":
        result.showDuplicateApplications = value.boolValue
      case "empty_space_style":
        if let s = value.stringValue, let style = EmptySpaceStyle(rawValue: s) {
          legacyGlobalStyle = style
        }
      case "show_empty_spaces":
        legacyShowEmptySpaces = value.boolValue
      case "hotkey_key":
        if let i = value.intValue {
          do {
            hotkey.keyCode = try ConfigPolicy.hotkeyKeyCode(from: i)
            hasHotkeySetting = true
          } catch {
            // Skip one bad field rather than discarding every other setting.
            lastReadError = error.localizedDescription
          }
        }
      case "hotkey_ctrl":
        if let b = value.boolValue { hotkey.control = b; hasHotkeySetting = true }
      case "hotkey_opt":
        if let b = value.boolValue { hotkey.option = b; hasHotkeySetting = true }
      case "hotkey_cmd":
        if let b = value.boolValue { hotkey.command = b; hasHotkeySetting = true }
      case "hotkey_shift":
        if let b = value.boolValue { hotkey.shift = b; hasHotkeySetting = true }
      case "login_item":
        result.loginItemEnabled = value.boolValue
      case "active_profile_id":
        if let s = value.stringValue, let uuid = UUID(uuidString: s) {
          result.activeProfileID = uuid
        }
      default:
        if let mode = Self.emptySpaceStyleKeys[key],
           let s = value.stringValue,
           let style = EmptySpaceStyle(rawValue: s) {
          result.emptySpaceStyles[mode] = style
        }
      }
    }
    let fallbackStyle: EmptySpaceStyle? = legacyGlobalStyle
      ?? legacyShowEmptySpaces.map { $0 ? EmptySpaceStyle.empty : EmptySpaceStyle.desktop }
    if let fallbackStyle {
      for mode in NamingMode.allCases where result.emptySpaceStyles[mode] == nil {
        result.emptySpaceStyles[mode] = fallbackStyle
      }
    }
    if hasHotkeySetting { result.hotkey = hotkey }
    return result
  }

  private func parsedProfileNames(
    from parsed: [String: [String: [String: TOMLValue]]]
  ) -> [UUID: [String: String]] {
    guard let configuredProfiles = parsed["profiles"] else { return [:] }
    var namesByProfileID: [UUID: [String: String]] = [:]
    let profileIdentities = preferences.profiles.map {
      ConfigProfileIdentity(id: $0.id, name: $0.name)
    }

    for (profileName, names) in configuredProfiles {
      let profileID = ConfigPolicy.matchingProfileID(
        configuredUUID: names["uuid"]?.stringValue,
        sectionName: profileName,
        profiles: profileIdentities
      )
      guard let profileID else { continue }

      var configuredNames: [String: String] = [:]
      for (spaceID, value) in names where spaceID != "uuid" {
        if let displayName = value.stringValue {
          configuredNames[spaceID] = displayName
        }
      }
      if !configuredNames.isEmpty {
        namesByProfileID[profileID, default: [:]].merge(configuredNames) { _, latest in latest }
      }
    }
    return namesByProfileID
  }

  // MARK: - File Management

  func createIfMissing() {
    guard !fileExists else { return }
    try? FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
    let content = """
    # Spaces Renamer Configuration
    # Managed by the application. Manual edits are merged on save.

    [settings]
    # naming_mode = "manual"
    # show_menu_bar = true
    # menu_bar_display = "icon"
    # show_duplicate_apps = false
    # empty_space_style = "desktop" # fallback: desktop, empty, or blank
    # empty_space_style_manual = "desktop"
    # empty_space_style_applications = "desktop"
    # empty_space_style_yabai_labels = "desktop"
    # hotkey_key = 15
    # hotkey_ctrl = true
    # hotkey_opt = true
    # hotkey_cmd = false
    # hotkey_shift = false
    # login_item = false
    # active_profile_id = ""

    # Profiles are matched by the `uuid` field if present, falling back to
    # section name matching.
    [profiles.Work]
    # uuid = "00000000-0000-0000-0000-000000000000"
    # "space-uuid" = "Display Name"

    """
    try? content.write(to: Self.fileURL, atomically: true, encoding: .utf8)
  }

  // MARK: - Watching

  private func startWatching() {
    lastWatchError = nil
    let watcher = ReplacingFileWatcher(
      fileURL: Self.fileURL,
      onChange: { [weak self] in
        Task { @MainActor in self?.read() }
      },
      onError: { [weak self] message in
        Task { @MainActor in self?.lastWatchError = message }
      }
    )
    self.watcher = watcher
    watcher.start()
  }
}
