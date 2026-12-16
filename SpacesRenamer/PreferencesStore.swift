import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement

extension Notification.Name {
  static let spacesRenamerPreferencesChanged = Notification.Name("SpacesRenamerPreferencesChanged")
}

struct SpaceProfile: Codable, Identifiable, Hashable {
  var id: UUID
  var name: String
  var names: [String: String]

  init(id: UUID = UUID(), name: String, names: [String: String] = [:]) {
    self.id = id
    self.name = name
    self.names = names
  }
}

struct HotkeyPreference: Codable, Hashable {
  var keyCode: UInt32 = 15 // R
  var command = false
  var option = true
  var control = true
  var shift = false

  var carbonModifiers: UInt32 {
    (command ? UInt32(cmdKey) : 0)
      | (option ? UInt32(optionKey) : 0)
      | (control ? UInt32(controlKey) : 0)
      | (shift ? UInt32(shiftKey) : 0)
  }
}

enum NamingMode: String, Codable, CaseIterable, Identifiable {
  case manual
  case applications
  case yabaiLabels

  var id: Self { self }

  var title: String {
    switch self {
    case .manual: return "Manual Profiles"
    case .applications: return "Apps in Space"
    case .yabaiLabels: return "yabai Space Labels"
    }
  }

  var summary: String {
    switch self {
    case .manual: return "Names use the active profile."
    case .applications: return "Names follow the real app windows in each Space."
    case .yabaiLabels: return "Names follow labels reported by yabai."
    }
  }
}

enum EmptySpaceStyle: String, Codable, CaseIterable, Identifiable {
  case desktop
  case empty
  case blank

  var id: Self { self }

  var title: String {
    switch self {
    case .desktop: return "Desktop number"
    case .empty: return "Empty"
    case .blank: return "Blank"
    }
  }
}

enum MenuBarDisplayMode: String, Codable, CaseIterable, Identifiable {
  case icon
  case spaceName
  case spaceNumberAndName

  var id: Self { self }

  var title: String {
    switch self {
    case .icon: return "Icon"
    case .spaceName: return "Current Space name"
    case .spaceNumberAndName: return "Space number and name"
    }
  }
}

private struct StoredPreferences: Codable {
  var profiles: [SpaceProfile]
  var activeProfileID: UUID
  var automaticNaming: Bool?
  var namingMode: NamingMode?
  var hotkey: HotkeyPreference
  var showMenuBarIcon: Bool?
  var menuBarDisplayMode: MenuBarDisplayMode?
  var showDuplicateApplications: Bool?
  var showEmptySpaces: Bool?
  var emptySpaceStyle: EmptySpaceStyle?
  var emptySpaceStyles: [String: EmptySpaceStyle]?
  var showSpaceChangeHUD: Bool?
  var automaticInjectionEnabled: Bool?
  var injectionConsentGranted: Bool?
}

@MainActor
@Observable
final class PreferencesStore {
  private(set) var profiles: [SpaceProfile]
  private(set) var activeProfileID: UUID
  private(set) var namingMode: NamingMode
  private(set) var hotkey: HotkeyPreference
  private(set) var showMenuBarIcon: Bool
  private(set) var menuBarDisplayMode: MenuBarDisplayMode
  private(set) var showDuplicateApplications: Bool
  private(set) var emptySpaceStyles: [NamingMode: EmptySpaceStyle]
  private(set) var showSpaceChangeHUD: Bool
  private(set) var automaticInjectionEnabled: Bool
  private(set) var injectionConsentGranted: Bool?
  private(set) var loginItemEnabled: Bool = false
  var lastError: String?

  private let fileURL: URL
  private let publishesToDockDomain: Bool
  private let dockDomain: String
  private var lastGeneratedNames: [String: String] = [:]

  convenience init() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("SpacesRenamer", isDirectory: true)
    try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    self.init(
      fileURL: support.appendingPathComponent("preferences.json"),
      publishesToDockDomain: NativeAppManagement.publishesToDockNames
    )
  }

  /// Test seam: points persistence at `fileURL` and selects whether names
  /// publish into the live `com.apple.dock` preference domain. Production
  /// publishes only when `NativeAppManagement.publishesToDockNames` is true:
  /// the copy installed in an Applications folder, or any copy started with
  /// `-publishDockNames YES`.
  init(fileURL: URL, publishesToDockDomain: Bool, dockDomain: String = Paths.dockDomain) {
    self.fileURL = fileURL
    self.publishesToDockDomain = publishesToDockDomain
    self.dockDomain = dockDomain

    if
      let data = try? Data(contentsOf: fileURL),
      let stored = try? JSONDecoder().decode(StoredPreferences.self, from: data),
      !stored.profiles.isEmpty
    {
      let normalizedProfiles = Self.normalizedProfiles(stored.profiles)
      profiles = normalizedProfiles
      activeProfileID = normalizedProfiles.contains(where: { $0.id == stored.activeProfileID })
        ? stored.activeProfileID
        : normalizedProfiles[0].id
      namingMode = stored.namingMode
        ?? ((stored.automaticNaming ?? false) ? .applications : .manual)
      hotkey = stored.hotkey
      showMenuBarIcon = stored.showMenuBarIcon ?? true
      menuBarDisplayMode = stored.menuBarDisplayMode ?? .icon
      showDuplicateApplications = stored.showDuplicateApplications ?? false
      let legacyStyle = stored.emptySpaceStyle
        ?? ((stored.showEmptySpaces ?? false) ? .empty : .desktop)
      var loadedStyles: [NamingMode: EmptySpaceStyle] = [:]
      for mode in NamingMode.allCases {
        loadedStyles[mode] = stored.emptySpaceStyles?[mode.rawValue] ?? legacyStyle
      }
      emptySpaceStyles = loadedStyles
      showSpaceChangeHUD = stored.showSpaceChangeHUD ?? true
      automaticInjectionEnabled = stored.automaticInjectionEnabled ?? false
      injectionConsentGranted = stored.injectionConsentGranted
    } else {
      let work = SpaceProfile(name: "Work")
      let home = SpaceProfile(name: "Home")
      profiles = [work, home]
      activeProfileID = work.id
      namingMode = .manual
      hotkey = HotkeyPreference()
      showMenuBarIcon = true
      menuBarDisplayMode = .icon
      showDuplicateApplications = false
      emptySpaceStyles = Dictionary(
        uniqueKeysWithValues: NamingMode.allCases.map { ($0, EmptySpaceStyle.desktop) }
      )
      showSpaceChangeHUD = true
      automaticInjectionEnabled = false
      injectionConsentGranted = nil
    }
    refreshLoginItemStatus()
    persist()
  }

  var activeProfile: SpaceProfile {
    profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
  }

  var emptySpaceStyle: EmptySpaceStyle {
    emptySpaceStyle(for: namingMode)
  }

  func emptySpaceStyle(for mode: NamingMode) -> EmptySpaceStyle {
    emptySpaceStyles[mode] ?? .desktop
  }

  func activateProfile(_ id: UUID) {
    guard profiles.contains(where: { $0.id == id }) else { return }
    activeProfileID = id
    persistAndNotify()
  }

  func addProfile(named requestedName: String = "New Profile") {
    let base = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = uniqueProfileName(base.isEmpty ? "New Profile" : base)
    let profile = SpaceProfile(name: name)
    profiles.append(profile)
    activeProfileID = profile.id
    persistAndNotify()
  }

  func deleteProfile(_ id: UUID) {
    guard profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
    profiles.remove(at: index)
    if activeProfileID == id {
      activeProfileID = profiles[min(index, profiles.count - 1)].id
    }
    persistAndNotify()
  }

  /// Undo seam for profile deletion: reinserts a deleted profile at its
  /// original index (clamped) and restores it as active when it was active.
  /// A profile whose id already exists is ignored, so a double undo is safe.
  func restoreProfile(_ profile: SpaceProfile, at index: Int, activate: Bool) {
    guard !profiles.contains(where: { $0.id == profile.id }) else { return }
    var restored = profile
    restored.name = uniqueProfileName(restored.name, excluding: restored.id)
    profiles.insert(restored, at: max(0, min(index, profiles.count)))
    if activate {
      activeProfileID = restored.id
    }
    persistAndNotify()
  }

  func renameProfile(_ id: UUID, to requestedName: String) {
    guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
    let trimmed = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    profiles[index].name = uniqueProfileName(trimmed, excluding: id)
    persistAndNotify()
  }

  func name(for spaceID: String) -> String {
    if namingMode == .manual, let manual = activeProfile.names[spaceID] {
      return manual
    }
    if let generated = lastGeneratedNames[spaceID] {
      return generated
    }
    return activeProfile.names[spaceID] ?? ""
  }

  func hasGeneratedName(for spaceID: String) -> Bool {
    lastGeneratedNames.index(forKey: spaceID) != nil
  }

  func setName(_ name: String, for spaceID: String) {
    applyNames([spaceID: name], toProfile: activeProfileID)
  }

  func applyNames(_ names: [String: String], toProfile profileID: UUID) {
    guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
    var updatedNames = profiles[index].names
    for (spaceID, name) in names {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        updatedNames.removeValue(forKey: spaceID)
      } else {
        updatedNames[spaceID] = trimmed
      }
    }
    guard updatedNames != profiles[index].names else { return }
    profiles[index].names = updatedNames
    persistAndNotify()
  }

  func setNamingMode(_ mode: NamingMode) {
    namingMode = mode
    persistAndNotify()
  }

  func setShowMenuBarIcon(_ visible: Bool) {
    showMenuBarIcon = visible
    persistAndNotify()
  }

  func setMenuBarDisplayMode(_ mode: MenuBarDisplayMode) {
    menuBarDisplayMode = mode
    persistAndNotify()
  }

  func setShowDuplicateApplications(_ enabled: Bool) {
    showDuplicateApplications = enabled
    persistAndNotify()
  }

  func setEmptySpaceStyle(_ style: EmptySpaceStyle, for mode: NamingMode) {
    guard emptySpaceStyle(for: mode) != style else { return }
    emptySpaceStyles[mode] = style
    persistAndNotify()
  }

  func setShowSpaceChangeHUD(_ enabled: Bool) {
    showSpaceChangeHUD = enabled
    persistAndNotify()
  }

  func setAutomaticInjectionEnabled(_ enabled: Bool) {
    automaticInjectionEnabled = enabled
    persistAndNotify()
  }

  func setInjectionConsent(_ granted: Bool) {
    injectionConsentGranted = granted
    automaticInjectionEnabled = granted
    persistAndNotify()
  }

  func applyGeneratedNames(from snapshot: [DisplaySpaces]) {
    let generated = Self.generatedNames(
      from: snapshot,
      namingMode: namingMode,
      emptySpaceStyle: emptySpaceStyle,
      namedSpaceIDs: Set(activeProfile.names.keys)
    )
    guard generated != lastGeneratedNames else { return }
    lastGeneratedNames = generated
    persistAndNotify()
  }

  /// Pure formatting: maps a Space snapshot to generated names for the given
  /// naming mode. Manual never generates app or yabai names. With an empty
  /// strategy other than `.desktop`, a Space that has no standard user
  /// windows and no profile name gets "Empty" or a blank title instead of
  /// falling back to "Desktop N".
  nonisolated static func generatedNames(
    from snapshot: [DisplaySpaces],
    namingMode: NamingMode,
    emptySpaceStyle: EmptySpaceStyle = .desktop,
    namedSpaceIDs: Set<String> = []
  ) -> [String: String] {
    var generated: [String: String] = [:]
    for space in snapshot.flatMap(\.spaces) {
      switch namingMode {
      case .manual:
        break
      case .applications:
        if !space.appNames.isEmpty {
          generated[space.id] = space.appNames.prefix(3).joined(separator: " · ")
          continue
        }
      case .yabaiLabels:
        if let label = space.yabaiLabel, !label.isEmpty {
          generated[space.id] = label
          continue
        }
      }
      if emptySpaceStyle != .desktop, space.hasWindows == false, !namedSpaceIDs.contains(space.id) {
        generated[space.id] = emptySpaceStyle == .empty ? "Empty" : ""
      }
    }
    return generated
  }

  func updateHotkey(_ newValue: HotkeyPreference) {
    hotkey = newValue
    persistAndNotify()
  }

  func applyConfiguration(
    namingMode configuredNamingMode: NamingMode?,
    showMenuBarIcon configuredShowMenuBarIcon: Bool?,
    menuBarDisplayMode configuredMenuBarDisplayMode: MenuBarDisplayMode?,
    showDuplicateApplications configuredShowDuplicateApplications: Bool?,
    emptySpaceStyles configuredEmptySpaceStyles: [NamingMode: EmptySpaceStyle],
    hotkey configuredHotkey: HotkeyPreference?,
    activeProfileID configuredActiveProfileID: UUID?,
    namesByProfileID: [UUID: [String: String]]
  ) {
    var changed = false

    if let configuredNamingMode, configuredNamingMode != namingMode {
      namingMode = configuredNamingMode
      changed = true
    }
    if let configuredShowMenuBarIcon, configuredShowMenuBarIcon != showMenuBarIcon {
      showMenuBarIcon = configuredShowMenuBarIcon
      changed = true
    }
    if let configuredMenuBarDisplayMode, configuredMenuBarDisplayMode != menuBarDisplayMode {
      menuBarDisplayMode = configuredMenuBarDisplayMode
      changed = true
    }
    if let configuredShowDuplicateApplications,
       configuredShowDuplicateApplications != showDuplicateApplications {
      showDuplicateApplications = configuredShowDuplicateApplications
      changed = true
    }
    for (mode, style) in configuredEmptySpaceStyles where emptySpaceStyle(for: mode) != style {
      emptySpaceStyles[mode] = style
      changed = true
    }
    if let configuredHotkey, configuredHotkey != hotkey {
      hotkey = configuredHotkey
      changed = true
    }
    if let configuredActiveProfileID,
       configuredActiveProfileID != activeProfileID,
       profiles.contains(where: { $0.id == configuredActiveProfileID }) {
      activeProfileID = configuredActiveProfileID
      changed = true
    }

    for index in profiles.indices {
      guard let configuredNames = namesByProfileID[profiles[index].id] else { continue }
      var updatedNames = profiles[index].names
      for (spaceID, name) in configuredNames {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
          updatedNames.removeValue(forKey: spaceID)
        } else {
          updatedNames[spaceID] = trimmed
        }
      }
      if updatedNames != profiles[index].names {
        profiles[index].names = updatedNames
        changed = true
      }
    }

    if changed { persistAndNotify() }
  }

  @discardableResult
  func setLoginItemEnabled(_ enabled: Bool) -> Bool {
    do {
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      refreshLoginItemStatus()
      lastError = loginItemEnabled == enabled
        ? nil
        : "macOS did not apply the Launch at Login change. Check System Settings → General → Login Items."
    } catch {
      lastError = error.localizedDescription
      refreshLoginItemStatus()
    }
    return loginItemEnabled == enabled
  }

  func refreshLoginItemStatus() {
    loginItemEnabled = SMAppService.mainApp.status == .enabled
  }

  private func uniqueProfileName(_ base: String, excluding excludedID: UUID? = nil) -> String {
    ProfileNamePolicy.uniqueName(
      base,
      existingNames: profiles.compactMap { profile in
        profile.id == excludedID ? nil : profile.name
      }
    )
  }

  private static func normalizedProfiles(_ storedProfiles: [SpaceProfile]) -> [SpaceProfile] {
    let names = ProfileNamePolicy.normalizedNames(storedProfiles.map(\.name))
    return zip(storedProfiles, names).map { profile, name in
      var normalized = profile
      normalized.name = name
      return normalized
    }
  }

  private func persistAndNotify() {
    persist()
    NotificationCenter.default.post(name: .spacesRenamerPreferencesChanged, object: self)
  }

  private func persist() {
    let stored = StoredPreferences(
      profiles: profiles,
      activeProfileID: activeProfileID,
      automaticNaming: namingMode == .applications,
      namingMode: namingMode,
      hotkey: hotkey,
      showMenuBarIcon: showMenuBarIcon,
      menuBarDisplayMode: menuBarDisplayMode,
      showDuplicateApplications: showDuplicateApplications,
      showEmptySpaces: emptySpaceStyle == .empty,
      emptySpaceStyle: emptySpaceStyle,
      emptySpaceStyles: Dictionary(
        uniqueKeysWithValues: NamingMode.allCases.map {
          ($0.rawValue, emptySpaceStyle(for: $0))
        }
      ),
      showSpaceChangeHUD: showSpaceChangeHUD,
      automaticInjectionEnabled: automaticInjectionEnabled,
      injectionConsentGranted: injectionConsentGranted
    )
    if let data = try? JSONEncoder().encode(stored) {
      try? data.write(to: fileURL, options: .atomic)
    }

    // Live preference-domain names for the injected Dock bundle.
    if publishesToDockDomain {
      let displayedNames = namingMode == .manual
        ? lastGeneratedNames.merging(activeProfile.names) { _, manual in manual }
        : activeProfile.names.merging(lastGeneratedNames) { _, generated in generated }
      let dockDefaults = UserDefaults(suiteName: dockDomain)
      let published = dockDefaults?.dictionary(forKey: Paths.namesKey) as? [String: String]
      // Only a changed mapping needs a write and a refresh: any other preference change
      // (a toggle, a hotkey) leaves the bar as it is, so the hook keeps its cached names.
      if published != displayedNames {
        dockDefaults?.set(displayedNames, forKey: Paths.namesKey)
        // Refreshes a bar that is already on screen instead of waiting for the host to retitle it.
        notifyPost(Paths.namesChangedNotification)
      }
    }
  }
}

enum NativeAppManagement {
  /// True when the bundle sits inside `/Applications` or `~/Applications`.
  /// Both count as installed: the system folder holds a Homebrew install, and
  /// the user folder holds a local `make run` install. The check is
  /// component-wise, so `/Applications-old` is not an Applications folder.
  static func isInApplications(
    path: String,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> Bool {
    let candidate = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
    let folders = [
      URL(fileURLWithPath: "/Applications", isDirectory: true),
      homeDirectory.appendingPathComponent("Applications", isDirectory: true),
    ]
    return folders.contains { folder in
      let folderComponents = folder.standardizedFileURL.pathComponents
      return candidate.count > folderComponents.count
        && Array(candidate.prefix(folderComponents.count)) == folderComponents
    }
  }

  static var isInApplicationsFolder: Bool {
    isInApplications(path: Bundle.main.bundleURL.path)
  }

  /// Live `com.apple.dock` writes belong to the installed copy only, so a
  /// staging build cannot clobber the Dock's Space names. A staging build that
  /// must drive the real hook opts in with `-publishDockNames YES`.
  static var publishesToDockNames: Bool {
    isInApplicationsFolder || UserDefaults.standard.bool(forKey: "publishDockNames")
  }

  /// Returns true when a copy outside an Applications folder is being launched
  /// and this process will terminate. Callers must stop onboarding in that case.
  static func promptToMoveIfNeeded() -> Bool {
    guard !isInApplicationsFolder, !UserDefaults.standard.bool(forKey: "declinedMoveToApplications") else {
      return false
    }
    let alert = NSAlert()
    alert.messageText = "Move Spaces Renamer to Applications?"
    alert.informativeText = "Keeping the app in Applications makes launch at login and updates more reliable."
    alert.addButton(withTitle: "Move to Applications")
    alert.addButton(withTitle: "Not Now")
    if alert.runModal() == .alertFirstButtonReturn {
      return moveToApplications()
    } else {
      UserDefaults.standard.set(true, forKey: "declinedMoveToApplications")
      return false
    }
  }

  @discardableResult
  static func moveToApplications() -> Bool {
    guard !isInApplicationsFolder else { return false }
    let destination = URL(fileURLWithPath: "/Applications").appendingPathComponent(Bundle.main.bundleURL.lastPathComponent)
    do {
      guard !FileManager.default.fileExists(atPath: destination.path) else {
        throw CocoaError(.fileWriteFileExists)
      }
      try FileManager.default.copyItem(at: Bundle.main.bundleURL, to: destination)
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = true
      NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, error in
        if let error {
          presentError(error)
        } else {
          NSApp.terminate(nil)
        }
      }
      return true
    } catch {
      presentError(error)
      return false
    }
  }

  private static func presentError(_ error: Error) {
    DispatchQueue.main.async {
      let alert = NSAlert(error: error)
      alert.informativeText += "\nMove the app to an Applications folder in Finder, then reopen it."
      alert.runModal()
    }
  }
}
