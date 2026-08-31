import XCTest
@testable import Beamhook
import BeamhookKit

final class MediaKeyTapTests: XCTestCase {
    func testRoutingFlagsSupportConcurrentReadersAndWriters() {
        let tap = MediaKeyTap { _ in }

        DispatchQueue.concurrentPerform(iterations: 1_000) { index in
            if index.isMultiple(of: 2) {
                tap.transportKeysHijacked = index.isMultiple(of: 4)
                tap.volumeKeysHijacked = index.isMultiple(of: 6)
            } else {
                _ = tap.transportKeysHijacked
                _ = tap.volumeKeysHijacked
            }
        }

        tap.transportKeysHijacked = true
        tap.volumeKeysHijacked = false
        XCTAssertTrue(tap.transportKeysHijacked)
        XCTAssertFalse(tap.volumeKeysHijacked)
    }

    // MARK: - Passthrough notification

    /// A hardware media-key event as the tap's callback receives it.
    /// Layout matches MediaKeyTap.postNativePlayPause and ev_keymap.h.
    private func mediaKeyEvent(keyCode: Int, isDown: Bool, isRepeat: Bool = false) -> CGEvent {
        let keyFlags = (isDown ? 0xA00 : 0xB00) | (isRepeat ? 0x1 : 0x0)
        let data1 = (keyCode << 16) | keyFlags
        let nsEvent = NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil,
            subtype: Int16(MediaKeyDecoder.systemDefinedMediaKeysSubtype),
            data1: data1, data2: -1)!
        return nsEvent.cgEvent!
    }

    private let systemDefinedType = CGEventType(rawValue: 14)!

    private func keyboardEvent(keyCode: CGKeyCode, isDown: Bool,
                               modifiers: CGEventFlags,
                               isRepeat: Bool = false) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: isDown)!
        event.flags = modifiers
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return event
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    func testPassedThroughPlayPauseDownNotifiesAndKeepsTheEvent() {
        var passedThrough: [MediaKey] = []
        var handled: [MediaKey] = []
        let tap = MediaKeyTap(handler: { handled.append($0) },
                              passthroughHandler: { passedThrough.append($0) })
        tap.transportKeysHijacked = false

        let result = tap.handle(type: systemDefinedType,
                                event: mediaKeyEvent(keyCode: 16, isDown: true))

        XCTAssertNotNil(result, "a passed-through event must continue to macOS")
        drainMainQueue()
        XCTAssertEqual(passedThrough, [.playPause])
        XCTAssertTrue(handled.isEmpty, "a passed-through key is not routed to the target")
    }

    func testHijackedPlayPauseIsSwallowedWithoutPassthroughNotice() {
        var passedThrough: [MediaKey] = []
        var handled: [MediaKey] = []
        let tap = MediaKeyTap(handler: { handled.append($0) },
                              passthroughHandler: { passedThrough.append($0) })
        tap.transportKeysHijacked = true

        let result = tap.handle(type: systemDefinedType,
                                event: mediaKeyEvent(keyCode: 16, isDown: true))

        XCTAssertNil(result, "a hijacked transport key must be swallowed")
        drainMainQueue()
        XCTAssertEqual(handled, [.playPause])
        XCTAssertTrue(passedThrough.isEmpty)
    }

    func testPassedThroughKeyUpAndRepeatDoNotNotify() {
        var passedThrough: [MediaKey] = []
        let tap = MediaKeyTap(handler: { _ in },
                              passthroughHandler: { passedThrough.append($0) })
        tap.transportKeysHijacked = false

        let upResult = tap.handle(type: systemDefinedType,
                                  event: mediaKeyEvent(keyCode: 16, isDown: false))
        let repeatResult = tap.handle(type: systemDefinedType,
                                      event: mediaKeyEvent(keyCode: 16, isDown: true, isRepeat: true))

        XCTAssertNotNil(upResult)
        XCTAssertNotNil(repeatResult)
        drainMainQueue()
        XCTAssertTrue(passedThrough.isEmpty, "only a fresh key-down warrants a notice")
    }

    func testMatchedShortcutSwallowsDownRepeatAndUpButSelectsOnlyOnce() {
        var selectedTargets: [String] = []
        let tap = MediaKeyTap(handler: { _ in }, shortcutHandler: {
            selectedTargets.append($0)
        })
        let shortcut = TargetShortcut(
            keyCode: 4,
            modifiers: CGEventFlags.maskCommand.rawValue | CGEventFlags.maskShift.rawValue,
            keyLabel: "H"
        )
        tap.updateShortcuts(["helium-youtube": shortcut])
        let flags: CGEventFlags = [.maskCommand, .maskShift]

        XCTAssertNil(tap.handle(type: .keyDown,
                                event: keyboardEvent(keyCode: 4, isDown: true,
                                                     modifiers: flags)))
        XCTAssertNil(tap.handle(type: .keyDown,
                                event: keyboardEvent(keyCode: 4, isDown: true,
                                                     modifiers: flags, isRepeat: true)))
        XCTAssertNil(tap.handle(type: .keyUp,
                                event: keyboardEvent(keyCode: 4, isDown: false,
                                                     modifiers: [])))
        drainMainQueue()
        XCTAssertEqual(selectedTargets, ["helium-youtube"])
    }

    func testUnmatchedAndRecordingPausedShortcutsPassThrough() {
        var selectedTargets: [String] = []
        let tap = MediaKeyTap(handler: { _ in }, shortcutHandler: {
            selectedTargets.append($0)
        })
        tap.updateShortcuts([
            "spotify": TargetShortcut(keyCode: 1,
                                      modifiers: CGEventFlags.maskCommand.rawValue,
                                      keyLabel: "S"),
        ])

        let unmatchedEvent = keyboardEvent(keyCode: 2, isDown: true,
                                           modifiers: .maskCommand)
        let unmatched = tap.handle(type: .keyDown, event: unmatchedEvent)
        tap.shortcutsPaused = true
        let pausedEvent = keyboardEvent(keyCode: 1, isDown: true,
                                       modifiers: .maskCommand)
        let paused = tap.handle(type: .keyDown, event: pausedEvent)

        XCTAssertNotNil(unmatched)
        XCTAssertNotNil(paused)
        drainMainQueue()
        XCTAssertTrue(selectedTargets.isEmpty)
    }

    func testOrphanShortcutKeyUpPassesThroughAndDoesNotPoisonTheNextPress() {
        var selectedTargets: [String] = []
        let tap = MediaKeyTap(handler: { _ in }, shortcutHandler: {
            selectedTargets.append($0)
        })
        tap.updateShortcuts([
            "spotify": TargetShortcut(keyCode: 1,
                                      modifiers: CGEventFlags.maskCommand.rawValue,
                                      keyLabel: "S"),
        ])
        let orphanUp = keyboardEvent(keyCode: 1, isDown: false,
                                     modifiers: .maskCommand)
        let nextDown = keyboardEvent(keyCode: 1, isDown: true,
                                     modifiers: .maskCommand)
        let nextUp = keyboardEvent(keyCode: 1, isDown: false, modifiers: [])

        XCTAssertNotNil(tap.handle(type: .keyUp, event: orphanUp))
        XCTAssertNil(tap.handle(type: .keyDown, event: nextDown))
        XCTAssertNil(tap.handle(type: .keyUp, event: nextUp))
        drainMainQueue()
        XCTAssertEqual(selectedTargets, ["spotify"])
    }
}
