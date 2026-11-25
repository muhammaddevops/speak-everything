import XCTest
@testable import SpeakText

final class HotkeyStateMachineTests: XCTestCase {
    func testHoldToTalk() {
        var m = HotkeyStateMachine()
        XCTAssertEqual(m.handle(.triggerDown, at: 0).action, .start(handsFree: false))
        XCTAssertEqual(m.handle(.triggerUp, at: 1.2).action, .stop)
        XCTAssertEqual(m.state, .idle)
    }

    func testShortTapIsDiscarded() {
        var m = HotkeyStateMachine()
        _ = m.handle(.triggerDown, at: 0)
        XCTAssertEqual(m.handle(.triggerUp, at: 0.1).action, .discard)
    }

    func testDoubleTapStartsHandsFreeAndTapFinishes() {
        var m = HotkeyStateMachine()
        _ = m.handle(.triggerDown, at: 0)
        _ = m.handle(.triggerUp, at: 0.1)
        XCTAssertEqual(m.handle(.triggerDown, at: 0.3).action, .start(handsFree: true))
        XCTAssertEqual(m.handle(.triggerUp, at: 0.4).action, .none) // still recording
        XCTAssertEqual(m.handle(.otherKey, at: 2).action, .none)    // typing doesn't stop hands-free
        XCTAssertEqual(m.handle(.triggerDown, at: 5).action, .none) // stop happens on release…
        XCTAssertEqual(m.handle(.triggerUp, at: 5.1).action, .stop) // …so the key isn't held while pasting
        XCTAssertEqual(m.state, .idle)
    }

    func testSlowSecondTapIsNotADoubleTap() {
        var m = HotkeyStateMachine()
        _ = m.handle(.triggerDown, at: 0)
        _ = m.handle(.triggerUp, at: 0.1)
        XCTAssertEqual(m.handle(.triggerDown, at: 1.0).action, .start(handsFree: false))
    }

    func testShortcutWithTriggerKeyDiscards() {
        var m = HotkeyStateMachine()
        _ = m.handle(.triggerDown, at: 0)
        XCTAssertEqual(m.handle(.otherKey, at: 0.5).action, .discard)
        XCTAssertEqual(m.handle(.triggerUp, at: 0.8).action, .none)
        // A shortcut must not count as the first half of a double-tap.
        XCTAssertEqual(m.handle(.triggerDown, at: 0.9).action, .start(handsFree: false))
    }

    func testEscapeCancelsAndIsSwallowedOnlyWhileActive() {
        var m = HotkeyStateMachine()
        let idle = m.handle(.escape, at: 0)
        XCTAssertEqual(idle.action, .none)
        XCTAssertFalse(idle.swallow)

        _ = m.handle(.triggerDown, at: 1)
        let active = m.handle(.escape, at: 1.5)
        XCTAssertEqual(active.action, .cancel)
        XCTAssertTrue(active.swallow)
        XCTAssertEqual(m.handle(.triggerUp, at: 2).action, .none)
    }

    func testToggleMode() {
        var m = HotkeyStateMachine(mode: .toggle)
        XCTAssertEqual(m.handle(.triggerDown, at: 0).action, .start(handsFree: true))
        XCTAssertEqual(m.handle(.triggerUp, at: 0.05).action, .none)
        XCTAssertEqual(m.handle(.triggerDown, at: 3).action, .none)
        XCTAssertEqual(m.handle(.triggerUp, at: 3.05).action, .stop)
    }

    func testMenuStartedHandsFree() {
        var m = HotkeyStateMachine()
        m.beginHandsFree()
        XCTAssertEqual(m.handle(.triggerDown, at: 0).action, .none)
        XCTAssertEqual(m.handle(.triggerUp, at: 0.1).action, .stop)
    }
}
