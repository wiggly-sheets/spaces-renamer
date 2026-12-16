import AppKit
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
  case general = "General"
  case spaces = "Spaces"
  case profiles = "Profiles"
  case hotkey = "Hotkey"
  case automatic = "Naming"
  case injection = "Injection"
  case diagnostics = "Diagnostics"

  var id: Self { self }
  var icon: String {
    switch self {
    case .general: return "gearshape"
    case .spaces: return "rectangle.3.group"
    case .profiles: return "person.crop.rectangle.stack"
    case .hotkey: return "keyboard"
    case .automatic: return "wand.and.stars"
    case .injection: return "syringe"
    case .diagnostics: return "wrench.and.screwdriver"
    }
  }
}

struct SettingsView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(SpaceStore.self) private var spaces
  @Environment(AppModel.self) private var appModel
  @AppStorage("settingsSection") private var storedSectionRaw = SettingsSection.general.rawValue
  @State private var selection: SettingsSection?

  private var currentSection: SettingsSection {
    selection ?? SettingsSection(rawValue: storedSectionRaw) ?? .general
  }

  var body: some View {
    NavigationSplitView {
      List(SettingsSection.allCases, selection: $selection) { section in
        Label(section.rawValue, systemImage: section.icon)
          .tag(section)
      }
      .listStyle(.sidebar)
      .navigationSplitViewColumnWidth(min: 180, ideal: 190)
    } detail: {
      Group {
        switch currentSection {
        case .general: GeneralSettingsView()
        case .spaces: SpaceSettingsView()
        case .profiles: ProfileSettingsView()
        case .hotkey: HotkeySettingsView()
        case .automatic: AutomaticNamingSettingsView()
        case .injection: InjectionSettingsView()
        case .diagnostics: DiagnosticsView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .onAppear {
      if selection == nil {
        selection = SettingsSection(rawValue: storedSectionRaw) ?? .general
      }
      appModel.settingsWindow?.title = currentSection.rawValue
      // Nothing opens focused: no focus ring or selected text on entry.
      appModel.settingsWindow?.makeFirstResponder(nil)
    }
    .onChange(of: selection) { _, newValue in
      guard let newValue else { return }
      storedSectionRaw = newValue.rawValue
      appModel.settingsWindow?.title = newValue.rawValue
    }
  }
}

private struct InjectionSettingsView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(InjectionManager.self) private var injection
  @State private var showsDetails = false
  @State private var showsRemoveConfirmation = false

  /// Plain-language explanation of the MIP injection path, shown as the
  /// Method section footer so it stays discoverable without hover.
  private static let methodHelp = """
    The app installs its MIP loader in your Application Support folder, then briefly sets DYLD_INSERT_LIBRARIES and restarts Dock or WindowManager. MIP loads the renaming hook only into Dock and WindowManager; no other app sees it. No admin password, no background service, and no boot-argument change. Activate again after a restart of your Mac or of the host.
    """

  var body: some View {
    Form {
      Section {
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: injection.state.symbol)
            .font(.title2)
            .foregroundStyle(statusColor)
          VStack(alignment: .leading, spacing: 4) {
            Text(injection.state.title).font(.headline)
            Text(injection.state.detail)
              .font(.callout)
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
        }
      }

      if let warning = injection.prerequisitesWarning {
        Section {
          Label(warning, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.orange)
        }
      }

      Section {
        LabeledContent("Injection method", value: "MIP loader")
      } footer: {
        Text(Self.methodHelp)
      }

      Section {
        HStack(spacing: 12) {
          Button {
            if injection.state == .active {
              preferences.setAutomaticInjectionEnabled(false)
              injection.deactivate()
            } else {
              preferences.setInjectionConsent(true)
              injection.injectNow()
            }
          } label: {
            Text(injection.state == .active ? "Deactivate" : "Activate")
          }
          .buttonStyle(.borderedProminent)
          .disabled(injection.operationInProgress)

          if injection.runtimeInstalled == true {
            Button(role: .destructive) {
              showsRemoveConfirmation = true
            } label: {
              Label("Remove injection runtime", systemImage: "trash")
            }
            .controlSize(.small)
            .disabled(injection.operationInProgress)
            .help("Removes the private runtime in \(Injector.privateMIPRoot). It stays in the app, so it can be installed again.")
          }
        }
      }

      Section {
        DisclosureGroup("Details", isExpanded: $showsDetails) {
          VStack(alignment: .leading, spacing: 4) {
            Text(injection.runtimeSummary)
              .font(.caption)
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
            if let output = injection.lastInjectorOutput {
              Text("Last injector output: \(output)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
            Text("Requires Apple silicon, the -arm64e_preview_abi boot argument, and disabled or partially disabled SIP.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
      }
    }
    .formStyle(.grouped)
    .confirmationDialog(
      "Remove injection runtime?",
      isPresented: $showsRemoveConfirmation
    ) {
      Button("Remove Runtime", role: .destructive) {
        injection.uninstallMIPRuntime()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This removes the private injection runtime at \(Injector.privateMIPRoot). The runtime stays in the app and can be installed again.")
    }
  }

  private var statusColor: Color {
    switch injection.state {
    case .active: return .green
    case .error, .unsupported: return .red
    case .prerequisitesMissing: return .orange
    default: return .accentColor
    }
  }
}

private struct SpaceSettingsView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(SpaceStore.self) private var spaces

  var body: some View {
    Form {
      Section {
        LabeledContent("Active profile", value: preferences.activeProfile.name)
      } footer: {
        if preferences.namingMode != .manual {
          Text("Switch to Manual Profiles to edit")
        }
      }

      if preferences.namingMode == .manual {
        EmptySpaceTitleSection()
      }

      if let error = spaces.errorMessage {
        Section {
          Label(error, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.red)
        }
      } else if spaces.snapshot.isEmpty {
        Section {
          Text("No Spaces reported yet.")
            .foregroundStyle(.secondary)
        }
      } else {
        ForEach(spaces.snapshot) { display in
          Section {
            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: 190), spacing: 12)],
              spacing: 12
            ) {
              ForEach(display.spaces) { space in
                SpaceCell(space: space, displayName: spaces.snapshot.count > 1 ? display.name : nil)
              }
            }
          } header: {
            if spaces.snapshot.count > 1 {
              Text(display.name)
            }
          }
        }
      }
    }
    .formStyle(.grouped)
    .onAppear {
      spaces.refresh(
        for: preferences.namingMode,
        showDuplicateApplications: preferences.showDuplicateApplications,
        emptySpaceStyle: preferences.emptySpaceStyle
      ) {
        preferences.applyGeneratedNames(from: spaces.snapshot)
      }
    }
  }
}

private struct GeneralSettingsView: View {
  @Environment(PreferencesStore.self) private var preferences

  var body: some View {
    Form {
      Section {
        Toggle("Show menu bar item", isOn: Binding(
          get: { preferences.showMenuBarIcon },
          set: { preferences.setShowMenuBarIcon($0) }
        ))
        .controlSize(.mini)

        Picker("Menu bar display", selection: Binding(
          get: { preferences.menuBarDisplayMode },
          set: { preferences.setMenuBarDisplayMode($0) }
        )) {
          ForEach(MenuBarDisplayMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .pickerStyle(.radioGroup)
        .disabled(!preferences.showMenuBarIcon)
      } footer: {
        Text("If hidden, reopen Spaces Renamer from Applications to show Settings. Show the Spaces Renamer symbol, the current name such as \"Code,\" or its number and name such as \"1. Code.\"")
      }

      Section {
        Toggle("Show Space change HUD", isOn: Binding(
          get: { preferences.showSpaceChangeHUD },
          set: { preferences.setShowSpaceChangeHUD($0) }
        ))
        .controlSize(.mini)
      } footer: {
        Text("Briefly show the current Space's name on every display when you switch Spaces.")
      }

      Section {
        Toggle("Launch Spaces Renamer at login", isOn: Binding(
          get: { preferences.loginItemEnabled },
          set: { preferences.setLoginItemEnabled($0) }
        ))
        .controlSize(.mini)
      }

      Section {
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text(NativeAppManagement.isInApplicationsFolder ? "Installed in Applications" : "App location")
              .font(.headline)
            Text(NativeAppManagement.isInApplicationsFolder
              ? "Spaces Renamer is in the recommended location."
              : "Move the app to an Applications folder for reliable login-item behavior.")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
          Spacer()
          if !NativeAppManagement.isInApplicationsFolder {
            Button("Move to Applications") {
              NativeAppManagement.moveToApplications()
            }
          }
        }
      }

      if let error = preferences.lastError {
        Section {
          Label(error, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.red)
        }
      }
    }
    .formStyle(.grouped)
  }
}

private struct ProfileSettingsView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(AppModel.self) private var appModel
  @State private var selectedProfileID: UUID?
  @State private var editedName = ""

  // Master-list + editor layout: a grouped Form cannot host a selectable
  // list beside its editor, so Profiles keeps this split (documented
  // deviation); every other section is a grouped Form.
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 18) {
        List(selection: $selectedProfileID) {
          ForEach(preferences.profiles) { profile in
            HStack {
              Text(profile.name)
              Spacer()
              if profile.id == preferences.activeProfileID {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(.tint)
              }
            }
            .tag(profile.id)
          }
        }
        .frame(width: 220)
        .frame(minHeight: 260)
        .settingsCard(cornerRadius: 12)

        VStack(alignment: .leading, spacing: 14) {
          TextField("Profile name", text: $editedName)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Profile name")
            .onSubmit { saveSelectedName() }
          Button("Make Active") {
            if let selectedProfileID { preferences.activateProfile(selectedProfileID) }
          }
          .buttonStyle(.borderedProminent)
          .disabled(selectedProfileID == nil || selectedProfileID == preferences.activeProfileID)

          Text("Switching profiles updates the Dock-compatible names file immediately. No app relaunch is needed.")
            .font(.callout)
            .foregroundStyle(.secondary)

          Spacer()

          HStack {
            Button {
              preferences.addProfile()
              selectedProfileID = preferences.activeProfileID
            } label: {
              Label("Add", systemImage: "plus")
            }
            Button(role: .destructive) {
              deleteSelectedProfile()
            } label: {
              Label("Delete", systemImage: "trash")
            }
            .disabled(preferences.profiles.count <= 1 || selectedProfileID == nil)
          }
        }
        .padding(16)
        .settingsCard(cornerRadius: 12)
      }
      .padding(20)

      if let deletion = appModel.profileDeletions.last {
        HStack(spacing: 10) {
          Label("Deleted \"\(deletion.profile.name)\"", systemImage: "trash")
          Spacer()
          Button("Undo") { undoDelete(deletion) }
          Button("Dismiss") { appModel.profileDeletions.removeLast() }
        }
        .padding(12)
        .settingsCard(cornerRadius: 10)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
      }

      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .onAppear {
      selectedProfileID = preferences.activeProfileID
      updateDraftName()
    }
    .onChange(of: selectedProfileID) { oldID, _ in
      // Save the outgoing profile's name edit before loading the new draft,
      // or switching selection would silently discard it.
      if let oldID {
        preferences.renameProfile(oldID, to: editedName)
      }
      updateDraftName()
    }
    // Leaving the section recreates this view; save the pending rename or
    // switching sections would silently discard it.
    .onDisappear { saveSelectedName() }
  }

  private func updateDraftName() {
    editedName = preferences.profiles.first(where: { $0.id == selectedProfileID })?.name ?? ""
  }

  private func saveSelectedName() {
    guard let selectedProfileID else { return }
    preferences.renameProfile(selectedProfileID, to: editedName)
    updateDraftName()
  }

  private func deleteSelectedProfile() {
    guard let selectedProfileID,
          let index = preferences.profiles.firstIndex(where: { $0.id == selectedProfileID })
    else { return }
    var snapshot = preferences.profiles[index]
    let trimmed = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty {
      snapshot.name = trimmed
    }
    appModel.profileDeletions.append(AppModel.ProfileDeletion(
      profile: snapshot,
      index: index,
      wasActive: preferences.activeProfileID == selectedProfileID
    ))
    preferences.deleteProfile(selectedProfileID)
    self.selectedProfileID = preferences.activeProfileID
  }

  private func undoDelete(_ deletion: AppModel.ProfileDeletion) {
    preferences.restoreProfile(deletion.profile, at: deletion.index, activate: deletion.wasActive)
    selectedProfileID = deletion.profile.id
    appModel.profileDeletions.removeLast()
  }
}

private struct HotkeySettingsView: View {
  @Environment(PreferencesStore.self) private var preferences

  var body: some View {
    Form {
      Section {
        LabeledContent("Shortcut") {
          HotkeyRecorder(value: Binding(
            get: { preferences.hotkey },
            set: { preferences.updateHotkey($0) }
          ))
          .frame(width: 220)
        }
      } footer: {
        Text("Click the recorder, then press a shortcut containing at least one modifier. Press Escape to cancel. Changes apply immediately.")
      }

      Section {
        Button("Restore Default") {
          preferences.updateHotkey(HotkeyPreference())
        }
      }
    }
    .formStyle(.grouped)
  }
}

private struct HotkeyRecorder: NSViewRepresentable {
  @Binding var value: HotkeyPreference

  func makeCoordinator() -> Coordinator {
    Coordinator(self)
  }

  func makeNSView(context: Context) -> HotkeyRecorderButton {
    let button = HotkeyRecorderButton()
    button.setAccessibilityLabel("Shortcut recorder")
    button.value = value
    button.onRecord = { context.coordinator.record($0) }
    return button
  }

  func updateNSView(_ button: HotkeyRecorderButton, context: Context) {
    context.coordinator.parent = self
    button.value = value
  }

  final class Coordinator {
    var parent: HotkeyRecorder

    init(_ parent: HotkeyRecorder) {
      self.parent = parent
    }

    func record(_ value: HotkeyPreference) {
      parent.value = value
    }
  }
}

private final class HotkeyRecorderButton: NSButton {
  var value = HotkeyPreference() {
    didSet {
      if !isRecording { title = Self.description(for: value) }
    }
  }
  var onRecord: ((HotkeyPreference) -> Void)?
  var isRecording = false
  var eventMonitor: Any?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    bezelStyle = .rounded
    font = .monospacedSystemFont(ofSize: 13, weight: .medium)
    target = self
    action = #selector(beginRecording)
  }

  required init?(coder: NSCoder) {
    nil
  }

  deinit {
    removeEventMonitor()
  }

  @objc private func beginRecording() {
    isRecording = true
    title = "Type shortcut…"
    window?.makeFirstResponder(self)
    installEventMonitor()
  }

  private func installEventMonitor() {
    removeEventMonitor()
    eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.isRecording else { return event }
      self.capture(event)
      return nil
    }
  }

  private func removeEventMonitor() {
    if let eventMonitor {
      NSEvent.removeMonitor(eventMonitor)
      self.eventMonitor = nil
    }
  }

  private func capture(_ event: NSEvent) {
    if event.keyCode == 53 {
      finishRecording()
      return
    }

    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let hasModifier = flags.contains(.command)
      || flags.contains(.option)
      || flags.contains(.control)
      || flags.contains(.shift)
    guard hasModifier else {
      NSSound.beep()
      title = "Include a modifier"
      return
    }

    let recorded = HotkeyPreference(
      keyCode: UInt32(event.keyCode),
      command: flags.contains(.command),
      option: flags.contains(.option),
      control: flags.contains(.control),
      shift: flags.contains(.shift)
    )
    value = recorded
    onRecord?(recorded)
    finishRecording()
  }

  private func finishRecording() {
    isRecording = false
    removeEventMonitor()
    title = Self.description(for: value)
  }

  private static func description(for value: HotkeyPreference) -> String {
    var result = ""
    if value.control { result += "⌃" }
    if value.option { result += "⌥" }
    if value.shift { result += "⇧" }
    if value.command { result += "⌘" }
    result += keyNames[value.keyCode] ?? "Key \(value.keyCode)"
    return result
  }

  private static let keyNames: [UInt32: String] = [
    0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
    8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
    16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
    23: "5", 24: "=", 25: "9", 26: "7", 27: "−", 28: "8", 29: "0",
    30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
    37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
    44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`",
    51: "⌫", 64: "F17", 79: "F18", 80: "F19", 90: "F20", 96: "F5",
    97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
    105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12",
    113: "F15", 115: "↖", 116: "⇞", 117: "F4", 118: "↘",
    120: "F2", 121: "⇟", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
  ]
}

private struct AutomaticNamingSettingsView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(SpaceStore.self) private var spaces

  var body: some View {
    Form {
      Section {
        Picker("Naming mode", selection: Binding(
          get: { preferences.namingMode },
          set: { preferences.setNamingMode($0) }
        )) {
          ForEach(NamingMode.allCases) { mode in
            VStack(alignment: .leading) {
              Text(mode.title)
              Text(mode.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .tag(mode)
          }
        }
        .pickerStyle(.radioGroup)
      } footer: {
        Text(modeExplanation)
      }

      if preferences.namingMode == .applications {
        Section {
          Toggle("List each window separately", isOn: Binding(
            get: { preferences.showDuplicateApplications },
            set: { preferences.setShowDuplicateApplications($0) }
          ))
          .controlSize(.mini)
        } footer: {
          Text("When enabled, two Safari windows appear as \"Safari \u{00B7} Safari.\" Off by default.")
        }
      }

      if preferences.namingMode != .manual {
        EmptySpaceTitleSection()

        Section {
          YabaiStatusView()
        } header: {
          Text("Yabai")
        }
      }

      Section {
        if preferences.namingMode != .manual {
          if spaces.snapshot.isEmpty {
            Text("No Spaces reported yet.")
              .foregroundStyle(.secondary)
          } else {
            ForEach(spaces.snapshot.flatMap(\.spaces)) { space in
              HStack {
                Text("Space \(space.index)")
                Spacer()
                Text(previewName(for: space))
                  .foregroundStyle(.secondary)
              }
            }
          }
        } else {
          Text("Rename Spaces in the Spaces section or the menu-bar popover.")
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("Preview")
      }
    }
    .formStyle(.grouped)
  }

  private var modeExplanation: String {
    switch preferences.namingMode {
    case .manual:
      return "Names come from the active profile and remain directly editable."
    case .applications:
      return "Up to three real app windows are ordered left to right and joined with a middle dot. Requires yabai."
    case .yabaiLabels:
      return "Names use the live labels returned by `yabai -m query --spaces`. Requires yabai; unlabeled Spaces fall back to the active profile."
    }
  }

  private func previewName(for space: ManagedSpace) -> String {
    let resolved = preferences.name(for: space.id)
    if resolved.isEmpty, preferences.hasGeneratedName(for: space.id) { return "Blank" }
    switch preferences.namingMode {
    case .manual:
      return resolved
    case .applications:
      return resolved.isEmpty ? "No detected apps" : resolved
    case .yabaiLabels:
      return resolved.isEmpty ? "No yabai label" : resolved
    }
  }
}

private struct EmptySpaceTitleSection: View {
  @Environment(PreferencesStore.self) private var preferences

  var body: some View {
    Section {
      Picker("Empty Space title", selection: Binding(
        get: { preferences.emptySpaceStyle },
        set: { preferences.setEmptySpaceStyle($0, for: preferences.namingMode) }
      )) {
        ForEach(EmptySpaceStyle.allCases) { style in
          Text(style.title).tag(style)
        }
      }
      .pickerStyle(.radioGroup)
    } footer: {
      Text("Applies to this naming mode when a Space has no windows and no profile name, instead of the native \"Desktop N.\"")
    }
  }
}

private struct YabaiStatusView: View {
  @State private var yabaiResponding = false
  @State private var checking = true

  var body: some View {
    Group {
      if checking {
        Label("Checking yabai…", systemImage: "clock")
          .foregroundStyle(.secondary)
      } else if yabaiResponding {
        Label("yabai is running", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
          .font(.callout)
      } else {
        VStack(alignment: .leading, spacing: 4) {
          Label("yabai not responding", systemImage: "xmark.circle.fill")
            .foregroundStyle(.red)
            .font(.callout)
          Text("Automatic naming requires yabai. Install or start it: https://github.com/koekeishiya/yabai")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .onAppear { checkYabai() }
  }

  private func checkYabai() {
    checking = true
    DispatchQueue.global(qos: .background).async {
      let ok = Self.pingYabai()
      DispatchQueue.main.async {
        yabaiResponding = ok
        checking = false
      }
    }
  }

  private static func pingYabai() -> Bool {
    guard let path = yabaiPath() else { return false }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = ["-m", "query", "--spaces"]
    process.standardOutput = Pipe()
    process.standardError = Pipe()
    do {
      try process.run()
      process.waitUntilExit()
      return process.terminationStatus == 0
    } catch {
      return false
    }
  }

  private static func yabaiPath() -> String? {
    ["/opt/homebrew/bin/yabai", "/usr/local/bin/yabai"].first {
      FileManager.default.isExecutableFile(atPath: $0)
    }
  }
}
