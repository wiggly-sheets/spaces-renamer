import SwiftUI

/// One renameable Space in a grid. Merges the fork's full-screen indicator and
/// focus tracking with the app's manual-profile editing behavior.
struct SpaceCell: View {
  @Environment(PreferencesStore.self) private var preferences
  let space: ManagedSpace
  var displayName: String? = nil
  @State private var draft = ""
  @State private var lastSyncedDraft = ""
  @State private var syncedProfileID: UUID?
  @FocusState private var focused: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text("\(space.index)")
          .font(.headline)
          .foregroundStyle(space.isCurrent ? Color.accentColor : Color.secondary)
        // The snapshot cannot distinguish true full-screen Spaces; use the
        // presence of apps as the heuristic.
        if !space.appNames.isEmpty {
          Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.caption)
            .foregroundStyle(.secondary)
            .help("Full-screen app")
        }
        Spacer()
        if let sourceDescription {
          Text(sourceDescription)
            .lineLimit(1)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      TextField("Unnamed", text: $draft)
        .textFieldStyle(.roundedBorder)
        .disabled(preferences.namingMode != .manual)
        .accessibilityLabel(accessibilityName)
        .focused($focused, equals: space.id)
        .onSubmit { saveDraft() }
    }
    .padding(12)
    .settingsCard(cornerRadius: 10)
    .contextMenu {
      if preferences.namingMode == .manual {
        Button("Edit Name") { focused = space.id }
      }
    }
    .onAppear { syncDraft() }
    .onChange(of: preferences.activeProfileID) { _, _ in syncDraftIfNotFocused() }
    .onChange(of: preferences.namingMode) { _, _ in syncDraftIfNotFocused() }
    .onChange(of: space) { _, _ in syncDraftIfNotFocused() }
    .onDisappear { saveDraft() }
    .id(space.id)
  }

  private func syncDraft() {
    draft = preferences.name(for: space.id)
    lastSyncedDraft = draft
    syncedProfileID = preferences.activeProfileID
  }

  /// Only a dirty draft ever saves. A clean draft is already stored (or
  /// came from generated mode), and the stored value may have moved
  /// externally since the sync, e.g. via the config file; rewriting it
  /// would silently revert that edit. A dirty draft survives a profile
  /// switch untouched; it still belongs to the profile it was synced
  /// from, so save it there, never into whichever profile is active now.
  private func saveDraft() {
    guard preferences.namingMode == .manual, draft != lastSyncedDraft, let syncedProfileID else { return }
    preferences.applyNames([space.id: draft], toProfile: syncedProfileID)
    lastSyncedDraft = draft
  }

  private func syncDraftIfNotFocused() {
    guard focused != space.id else { return }
    // Unfocused is not clean: a draft Tab moved away from still holds an
    // unsaved edit. Only overwrite drafts that match the last sync.
    guard draft == lastSyncedDraft else { return }
    syncDraft()
  }

  private var accessibilityName: String {
    "Name for Space \(space.index)" + (displayName.map { " on \($0)" } ?? "")
  }

  private var sourceDescription: String? {
    switch preferences.namingMode {
    case .manual:
      return nil
    case .applications:
      return space.appNames.isEmpty ? nil : space.appNames.prefix(2).joined(separator: ", ")
    case .yabaiLabels:
      return space.yabaiLabel
    }
  }
}