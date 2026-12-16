import XCTest
@testable import SpacesRenamer

final class NameFormattingTests: XCTestCase {
  private func space(
    _ id: String,
    appNames: [String] = [],
    yabaiLabel: String? = nil,
    hasWindows: Bool? = nil
  ) -> ManagedSpace {
    ManagedSpace(
      id: id,
      managedID: Int(id) ?? 0,
      index: 1,
      isCurrent: true,
      appNames: appNames,
      yabaiLabel: yabaiLabel,
      hasWindows: hasWindows
    )
  }

  private func snapshot(_ spaces: [ManagedSpace]) -> [DisplaySpaces] {
    [DisplaySpaces(id: "display-1", name: "Spaces", spaces: spaces)]
  }

  private func generated(
    _ spaces: [ManagedSpace],
    mode: NamingMode,
    emptySpaceStyle: EmptySpaceStyle = .desktop,
    namedSpaceIDs: Set<String> = []
  ) -> [String: String] {
    PreferencesStore.generatedNames(
      from: snapshot(spaces),
      namingMode: mode,
      emptySpaceStyle: emptySpaceStyle,
      namedSpaceIDs: namedSpaceIDs
    )
  }

  func testManualModeGeneratesNothing() {
    XCTAssertTrue(generated([space("s1", appNames: ["Safari"])], mode: .manual).isEmpty)
    XCTAssertTrue(
      PreferencesStore.generatedNames(from: [], namingMode: .manual).isEmpty
    )
  }

  func testManualModeUsesEmptySpaceStyleOnly() {
    XCTAssertEqual(
      generated(
        [space("s1", appNames: ["Safari"], hasWindows: false)],
        mode: .manual,
        emptySpaceStyle: .empty
      ),
      ["s1": "Empty"]
    )
    XCTAssertEqual(
      generated(
        [space("s1", hasWindows: false)],
        mode: .manual,
        emptySpaceStyle: .blank
      ),
      ["s1": ""]
    )
    XCTAssertTrue(
      generated(
        [space("s1", hasWindows: false)],
        mode: .manual,
        emptySpaceStyle: .empty,
        namedSpaceIDs: ["s1"]
      ).isEmpty
    )
  }

  func testApplicationsJoinWithSeparatorAndCapAtThreeNames() {
    let names = generated(
      [space("s1", appNames: ["Code", "Browser", "Mail", "Music"])],
      mode: .applications
    )
    XCTAssertEqual(names["s1"], "Code · Browser · Mail")
  }

  func testApplicationsSkipsSpacesWithoutWindows() {
    let names = generated(
      [space("s1", appNames: ["Safari"]), space("s2"), space("s3", appNames: [])],
      mode: .applications
    )
    XCTAssertEqual(names, ["s1": "Safari"])
  }

  func testApplicationsPassesThroughDuplicateWindows() {
    // The every-window variant keeps duplicates at the filter layer; the
    // formatting layer must not collapse them.
    let names = generated(
      [space("s1", appNames: ["Safari", "Safari"])],
      mode: .applications
    )
    XCTAssertEqual(names["s1"], "Safari · Safari")
  }

  func testYabaiLabelsPassThrough() {
    let names = generated(
      [space("s1", yabaiLabel: "Design"), space("s2", yabaiLabel: "Terminal")],
      mode: .yabaiLabels
    )
    XCTAssertEqual(names, ["s1": "Design", "s2": "Terminal"])
  }

  func testYabaiLabelsSkipEmptyAndMissingLabels() {
    let names = generated(
      [space("s1", yabaiLabel: nil), space("s2", yabaiLabel: "")],
      mode: .yabaiLabels
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testEmptySpaceNamedEmptyWhenEnabled() {
    let names = generated(
      [space("s1", hasWindows: false)],
      mode: .applications,
      emptySpaceStyle: .empty
    )
    XCTAssertEqual(names, ["s1": "Empty"])
  }

  func testEmptySpaceStaysUnnamedWhenDisabled() {
    let names = generated(
      [space("s1", hasWindows: false)],
      mode: .applications
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testUnknownWindowStateNeverNamesEmpty() {
    let names = generated(
      [space("s1", hasWindows: nil)],
      mode: .applications,
      emptySpaceStyle: .empty
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testProfileNameWinsOverEmpty() {
    let names = generated(
      [space("s1", hasWindows: false)],
      mode: .applications,
      emptySpaceStyle: .empty,
      namedSpaceIDs: ["s1"]
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testUnlabeledEmptySpaceNamedEmptyInLabelsMode() {
    let names = generated(
      [space("s1", yabaiLabel: nil, hasWindows: false)],
      mode: .yabaiLabels,
      emptySpaceStyle: .empty
    )
    XCTAssertEqual(names, ["s1": "Empty"])
  }

  func testSpaceWithWindowsIsNotNamedEmptyInLabelsMode() {
    let names = generated(
      [space("s1", hasWindows: true)],
      mode: .yabaiLabels,
      emptySpaceStyle: .empty
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testLabelWinsOverEmpty() {
    let names = generated(
      [space("s1", yabaiLabel: "Work", hasWindows: false)],
      mode: .yabaiLabels,
      emptySpaceStyle: .empty
    )
    XCTAssertEqual(names, ["s1": "Work"])
  }

  func testDockOnlySpaceIsNotEmpty() {
    let names = generated(
      [space("s1", hasWindows: true)],
      mode: .applications,
      emptySpaceStyle: .empty
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testEmptySpaceCanBeBlank() {
    let names = generated(
      [space("s1", hasWindows: false)],
      mode: .applications,
      emptySpaceStyle: .blank
    )
    XCTAssertEqual(names, ["s1": ""])
  }

  func testBlankEmptySpaceInLabelsMode() {
    let names = generated(
      [space("s1", yabaiLabel: nil, hasWindows: false)],
      mode: .yabaiLabels,
      emptySpaceStyle: .blank
    )
    XCTAssertEqual(names, ["s1": ""])
  }

  func testUnknownWindowStateNeverBlanksEmpty() {
    let names = generated(
      [space("s1", hasWindows: nil)],
      mode: .applications,
      emptySpaceStyle: .blank
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testProfileNameWinsOverBlank() {
    let names = generated(
      [space("s1", hasWindows: false)],
      mode: .applications,
      emptySpaceStyle: .blank,
      namedSpaceIDs: ["s1"]
    )
    XCTAssertTrue(names.isEmpty)
  }

  func testLabelWinsOverBlank() {
    let names = generated(
      [space("s1", yabaiLabel: "Work", hasWindows: false)],
      mode: .yabaiLabels,
      emptySpaceStyle: .blank
    )
    XCTAssertEqual(names, ["s1": "Work"])
  }
}
