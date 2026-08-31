import AppKit
import XCTest
@testable import BeamhookKit

final class TargetShortcutTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "TargetShortcutTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func shortcut(keyCode: UInt16 = 4,
                          modifiers: NSEvent.ModifierFlags = [.command, .shift],
                          label: String = "H") -> TargetShortcut {
        TargetShortcut(keyCode: keyCode,
                       modifiers: UInt64(modifiers.rawValue),
                       keyLabel: label)
    }

    func testAssignmentPersistsPhysicalChordAndNormalizesModifiers() {
        let defaults = makeDefaults()
        let store = TargetShortcutStore(defaults: defaults)
        let noisyFlags: NSEvent.ModifierFlags = [.command, .shift, .capsLock, .numericPad]

        XCTAssertEqual(store.assign(shortcut(modifiers: noisyFlags), to: "helium-youtube"),
                       .saved)

        let loaded = TargetShortcutStore(defaults: defaults).load()["helium-youtube"]
        XCTAssertEqual(loaded?.keyCode, 4)
        XCTAssertEqual(loaded?.keyLabel, "H")
        XCTAssertEqual(loaded, shortcut())
    }

    func testDuplicateChordIsRejectedWithoutReplacingEitherTarget() {
        let store = TargetShortcutStore(defaults: makeDefaults())
        let chord = shortcut()

        XCTAssertEqual(store.assign(chord, to: "spotify"), .saved)
        XCTAssertEqual(store.assign(chord, to: "helium-youtube"),
                       .duplicate(existingTargetID: "spotify"))
        XCTAssertEqual(store.load(), ["spotify": chord])
    }

    func testShortcutRequiresCommandControlOrOptionAndCanBeCleared() {
        let store = TargetShortcutStore(defaults: makeDefaults())
        XCTAssertEqual(store.assign(shortcut(modifiers: [.shift]), to: "spotify"),
                       .invalidModifiers)
        XCTAssertTrue(store.load().isEmpty)

        XCTAssertEqual(store.assign(shortcut(modifiers: [.control]), to: "spotify"), .saved)
        store.remove(targetID: "spotify")
        XCTAssertTrue(store.load().isEmpty)
    }
}
