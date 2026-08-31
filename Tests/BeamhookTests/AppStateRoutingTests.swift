import XCTest
@testable import Beamhook

@MainActor
final class AppStateRoutingTests: XCTestCase {
    func testSelectingTheCurrentBrowserDoesNotClearItsWorkingState() {
        let state = AppState()
        state.selectedTargetID = "helium-youtube"
        state.browserMediaInjectionAvailable = true

        state.setTarget("helium-youtube")

        XCTAssertEqual(state.selectedTargetID, "helium-youtube")
        XCTAssertEqual(state.browserMediaInjectionAvailable, true)
    }

    func testValidatedBrowserCanBeReusedUntilARealScanFailure() {
        var validation = BrowserTransportValidation()

        XCTAssertFalse(validation.canReuse(.helium))
        validation.record(true, for: .helium)
        XCTAssertTrue(validation.canReuse(.helium))
        validation.record(false, for: .helium)
        XCTAssertFalse(validation.canReuse(.helium))
    }

    func testUnvalidatedSameBrowserRetryTakesTransportKeysImmediately() {
        let state = AppState()
        state.selectedTargetID = "helium-youtube"
        state.browserMediaInjectionAvailable = false

        state.setTarget("helium-youtube")

        XCTAssertNil(state.browserMediaInjectionAvailable)
        XCTAssertTrue(state.transportKeysHijacked)
    }

    func testBrowserScanFromBeforeSwitchAwayAndBackIsStale() {
        let state = AppState()
        state.selectedTargetID = "helium-youtube"
        state.browserMediaInjectionAvailable = false
        let staleScan = state.playbackTargetContext

        state.selectedTargetID = "spotify"
        state.selectedTargetID = "helium-youtube"

        let accepted = state.acceptBrowserScan(
            BrowserMediaScan(injectionAvailable: true, candidates: []),
            for: .helium,
            context: staleScan,
            browserIsRunning: true
        )

        XCTAssertFalse(accepted)
        XCTAssertEqual(state.browserMediaInjectionAvailable, false)
    }

    func testTransientScanFailureKeepsExplicitRunningBrowserIntercepted() {
        let state = AppState()
        state.selectedTargetID = "helium-youtube"
        let context = state.playbackTargetContext

        XCTAssertTrue(state.acceptBrowserScan(
            BrowserMediaScan(injectionAvailable: false, candidates: []),
            for: .helium,
            context: context,
            browserIsRunning: true
        ))

        XCTAssertEqual(state.browserMediaInjectionAvailable, false)
        XCTAssertTrue(state.transportKeysHijacked)
    }

    func testBrowserNotRunningStillPassesTransportKeysThrough() {
        let state = AppState()
        state.selectedTargetID = "helium-youtube"
        state.browserMediaInjectionAvailable = true

        state.markBrowserNotRunning(.helium)

        XCTAssertEqual(state.browserTargetRunning, false)
        XCTAssertEqual(state.browserMediaInjectionAvailable, false)
        XCTAssertFalse(state.transportKeysHijacked)
    }

    func testBrowserExitDuringScanCannotReenableInterception() {
        let state = AppState()
        state.selectedTargetID = "helium-youtube"
        let context = state.playbackTargetContext

        XCTAssertFalse(state.acceptBrowserScan(
            BrowserMediaScan(injectionAvailable: true, candidates: []),
            for: .helium,
            context: context,
            browserIsRunning: false
        ))

        XCTAssertEqual(state.browserTargetRunning, false)
        XCTAssertEqual(state.browserMediaInjectionAvailable, false)
        XCTAssertFalse(state.transportKeysHijacked)
    }

    func testBrowserTransportGateReopensBeforeBlockedConfirmationFinishes() async {
        let state = AppState()
        let blocker = BrowserCommandBlocker()
        let confirmationStarted = expectation(description: "first confirmation started")
        let secondTransportStarted = expectation(description: "second transport started")
        var executorCalls = 0

        state.enqueueBrowserTransportCommand(
            perform: {
                executorCalls += 1
                return BrowserMediaCommandResult(performed: true, staleCandidate: false)
            },
            completion: { _ in
                confirmationStarted.fulfill()
                await blocker.wait()
            }
        )
        await fulfillment(of: [confirmationStarted])

        state.enqueueBrowserTransportCommand(
            perform: {
                executorCalls += 1
                secondTransportStarted.fulfill()
                return BrowserMediaCommandResult(performed: true, staleCandidate: false)
            },
            completion: { _ in }
        )
        await fulfillment(of: [secondTransportStarted])

        XCTAssertEqual(executorCalls, 2)
        blocker.release()
    }
}

@MainActor
private final class BrowserCommandBlocker {
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
