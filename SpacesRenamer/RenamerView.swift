import SwiftUI

struct RenamerView: View {
  @Environment(PreferencesStore.self) private var preferences
  @Environment(SpaceStore.self) private var spaces
  @Environment(InjectionManager.self) private var injection
  @Environment(AppModel.self) private var appModel

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(namingModeSubtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Menu {
          ForEach(Array(preferences.profiles.enumerated()), id: \.element.id) { index, profile in
            Group {
              if index < 9 {
                Button {
                  preferences.activateProfile(profile.id)
                } label: {
                  if profile.id == preferences.activeProfileID {
                    Label(profile.name, systemImage: "checkmark")
                  } else {
                    Text(profile.name)
                  }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
              } else {
                Button {
                  preferences.activateProfile(profile.id)
                } label: {
                  if profile.id == preferences.activeProfileID {
                    Label(profile.name, systemImage: "checkmark")
                  } else {
                    Text(profile.name)
                  }
                }
              }
            }
          }
        } label: {
          Label(preferences.activeProfile.name, systemImage: "person.crop.rectangle.stack")
            .lineLimit(1)
            .frame(maxWidth: 200)
        }
        .help("Switch profile (\u{2318}1-\u{2318}9)")
        Button {
          appModel.openSettings(preferences: preferences, spaces: spaces, injection: injection)
        } label: {
          Image(systemName: "gearshape")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Settings")
        .help("Settings (\u{2318},)")
      }

      if let error = spaces.errorMessage {
        ContentUnavailableView(
          "Spaces unavailable",
          systemImage: "rectangle.3.group",
          description: Text(error)
        )
        .frame(maxWidth: .infinity)
      } else if spaces.snapshot.isEmpty {
        ContentUnavailableView(
          "No Spaces",
          systemImage: "rectangle.3.group",
          description: Text("Spaces will appear here once macOS reports them.")
        )
        .frame(maxWidth: .infinity)
      } else {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          ForEach(spaces.snapshot) { display in
            VStack(alignment: .leading, spacing: 8) {
              if spaces.snapshot.count > 1 {
                Text(display.name)
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.secondary)
              }
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
                ForEach(display.spaces) { space in
                  SpaceCell(space: space, displayName: spaces.snapshot.count > 1 ? display.name : nil)
                }
              }
            }
          }
        }
      }
      // MenuBarExtra .window sizes to fitting size, and a bare ScrollView
      // reports ~zero height there. fixedSize makes it report content height.
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxHeight: 560)
    }
  }
  .padding(20)
    .frame(minWidth: 500)
    .onAppear {
      spaces.refresh(
        for: preferences.namingMode,
        showDuplicateApplications: preferences.showDuplicateApplications,
        showEmptySpaces: preferences.showEmptySpaces
      ) {
        preferences.applyGeneratedNames(from: spaces.snapshot)
      }
    }
  }

  private var namingModeSubtitle: String {
    switch preferences.namingMode {
    case .manual: return "Rename each desktop"
    case .applications: return "Names follow open apps"
    case .yabaiLabels: return "Names follow yabai Space labels"
    }
  }
}
