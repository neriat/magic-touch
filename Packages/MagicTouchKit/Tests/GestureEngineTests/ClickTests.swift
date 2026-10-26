import ConfigModel
import EngineTestSupport
import GestureEngine
import Testing
import TouchCore
import TouchScript

@Suite("Click")
struct ClickTests {
    let click = Harness.rule("3-finger click", fingers: 3, gesture: .click)
    let doubleClick = Harness.rule("3-finger double click", fingers: 3, gesture: .doubleClick)
    let longClick = Harness.rule("3-finger long click", fingers: 3, gesture: .longClick(repeatIntervalMs: nil))

    @Test func recognizedAtRelease() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.1).press().wait(0.1)
        let pressedOnly = await run(script, rules: [click], drain: 0)
        #expect(pressedOnly.events.isEmpty)
        let result = await run(script.release().wait(0.03).up(), rules: [click])
        #expect(result.summaries == ["3-finger click"])
        let fired = result.events.first?.timestamp ?? 0
        let released = script.release().buttonEvents().last?.timestamp ?? 0
        #expect(abs(fired - released) < 0.001)
    }

    @Test func fingersMayStayDownAfterTheRelease() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.05).press().wait(0.08).release()
            .wait(0.6).up()
        let result = await run(script, rules: [click])
        #expect(result.summaries == ["3-finger click"])
    }

    @Test func everyPressFiresAgain() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.05).press().wait(0.08).release()
            .wait(0.4).press().wait(0.08).release().wait(0.05).up()
        #expect(await run(script, rules: [click]).summaries == ["3-finger click", "3-finger click"])
    }

    @Test func heldTooLongFails() async {
        let result = await run(TouchScript().click(fingers: 3, at: (0.5, 0.5), hold: 0.7), rules: [click])
        #expect(result.events.isEmpty)
        guard case .tooSlow(_, let limit) = result.failures(of: "3-finger click").first else {
            Issue.record("expected tooSlow, got \(result.failures(of: "3-finger click"))")
            return
        }
        #expect(limit == 0.5)
    }

    @Test func clickDragFails() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.05).press().move(by: (0.06, 0), over: 0.1)
            .release().up()
        let result = await run(script, rules: [click])
        #expect(result.events.isEmpty)
        let failure = result.failures(of: "3-finger click").first
        guard case .movedTooMuch(let actual, let limit) = failure else {
            Issue.record("expected movedTooMuch, got \(String(describing: failure))")
            return
        }
        #expect(actual > 0.03 && limit == 0.03)
    }

    @Test func movementBeforeThePressDoesNotCount() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).move(by: (0.02, 0), over: 0.05).wait(0.05)
            .press().wait(0.08).release().up()
        #expect(await run(script, rules: [click]).summaries == ["3-finger click"])
    }

    @Test func countIsTakenAtThePress() async {
        let result = await run(TouchScript().click(fingers: 2, at: (0.5, 0.5)), rules: [click])
        #expect(result.events.isEmpty)
    }

    @Test func pressRightAfterLandingSettlesAtOnce() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.02).press().wait(0.08).release().up()
        #expect(await run(script, rules: [click]).summaries == ["3-finger click"])
    }

    @Test func noPressFailsWithNotClicked() async {
        let result = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [click])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "3-finger click") == [.notClicked])
    }

    @Test func pressWithoutSessionIsIgnored() async {
        // Tap to click posts its click after the fingers lifted: not a press.
        let script = TouchScript().tap(fingers: 3, at: (0.5, 0.5)).wait(0.02).press().wait(0.01).release()
        let tap = Harness.rule("3-finger tap", fingers: 3, gesture: .tap)
        let result = await run(script, rules: [tap, click])
        #expect(result.summaries == ["3-finger tap"])
        #expect(!result.diagnosticKinds.contains { if case .pressed = $0 { true } else { false } })
    }

    @Test func pressFailsTaps() async {
        let tap = Harness.rule("3-finger tap", fingers: 3, gesture: .tap)
        let result = await run(TouchScript().click(fingers: 3, at: (0.5, 0.5)), rules: [tap])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "3-finger tap") == [.clicked])
    }

    @Test func tapAndClickOnTheSameFingersSplit() async {
        let tap = Harness.rule("3-finger tap", fingers: 3, gesture: .tap)
        let tapped = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [tap, click])
        #expect(tapped.summaries == ["3-finger tap"])
        #expect(
            await run(TouchScript().click(fingers: 3, at: (0.5, 0.5)), rules: [tap, click]).summaries == [
                "3-finger click"
            ])
    }

    @Test func zone() async {
        let zoned = Harness.rule("corner click", fingers: 1, gesture: .click, zone: TestZones.topLeft)
        let inside = await run(TouchScript().click(fingers: 1, at: (0.1, 0.9)), rules: [zoned])
        #expect(inside.summaries == ["corner click"])
        let outside = await run(TouchScript().click(fingers: 1, at: (0.5, 0.5)), rules: [zoned])
        #expect(outside.events.isEmpty)
    }

    @Test func secondaryClickCountsAsAPress() async {
        let two = Harness.rule("2-finger click", fingers: 2, gesture: .click)
        let result = await run(TouchScript().click(fingers: 2, at: (0.5, 0.5), button: .secondary), rules: [two])
        #expect(result.summaries == ["2-finger click"])
    }
}

@Suite("Double-click")
struct DoubleClickTests {
    let click = Harness.rule("click", fingers: 3, gesture: .click)
    let doubleClick = Harness.rule("double click", fingers: 3, gesture: .doubleClick)

    @Test func twoPressesInOneSession() async {
        let result = await run(TouchScript().doubleClick(fingers: 3, at: (0.5, 0.5)), rules: [doubleClick])
        #expect(result.summaries == ["double click"])
    }

    @Test func twoPressesAcrossTwoSessions() async {
        let script = TouchScript().click(fingers: 3, at: (0.5, 0.5)).wait(0.1).click(fingers: 3, at: (0.5, 0.5))
        #expect(await run(script, rules: [doubleClick]).summaries == ["double click"])
    }

    @Test func secondPressTooLateGivesASingleClick() async {
        let script = TouchScript().doubleClick(fingers: 3, at: (0.5, 0.5), gap: 0.5)
        let result = await run(script, rules: [click, doubleClick])
        #expect(result.summaries == ["click", "click"])
        #expect(result.failures(of: "double click").contains { if case .tooSlow = $0 { true } else { false } })
    }

    @Test func singleClickWaitsForAPossibleDoubleClick() async {
        let single = await run(TouchScript().click(fingers: 3, at: (0.5, 0.5)), rules: [click, doubleClick])
        #expect(single.summaries == ["click"])
        let released = TouchScript().click(fingers: 3, at: (0.5, 0.5)).buttonEvents().last?.timestamp ?? 0
        let fired = single.events.first?.timestamp ?? 0
        #expect(fired >= released + 0.35 - 0.02)

        let double = await run(TouchScript().doubleClick(fingers: 3, at: (0.5, 0.5)), rules: [click, doubleClick])
        #expect(double.summaries == ["double click"])
    }

    @Test func singleClickAcrossSessionsIsDeferredThenFires() async {
        let script = TouchScript().click(fingers: 3, at: (0.5, 0.5))
        let result = await run(script, rules: [click, doubleClick])
        #expect(result.summaries == ["click"])
        #expect(result.diagnosticKinds.contains { if case .deferred = $0 { true } else { false } })
    }
}

@Suite("Long click")
struct LongClickTests {
    let longClick = Harness.rule(
        "long click", fingers: 1, gesture: .longClick(repeatIntervalMs: nil), zone: TestZones.topLeft)

    @Test func recognizedWhileHeld() async {
        let script = TouchScript().down(fingers: 1, at: (0.1, 0.9)).wait(0.05).press().wait(0.6)
        let result = await run(script, rules: [longClick], drain: 0)
        #expect(result.summaries == ["long click"])
    }

    @Test func earlyReleaseFails() async {
        let result = await run(TouchScript().click(fingers: 1, at: (0.1, 0.9), hold: 0.2), rules: [longClick])
        #expect(result.events.isEmpty)
        guard case .tooShort(_, let needed, .seconds) = result.failures(of: "long click").first else {
            Issue.record("expected tooShort, got \(result.failures(of: "long click"))")
            return
        }
        #expect(needed == 0.5)
    }

    @Test func repeatsWhileHeld() async {
        let repeating = Harness.rule(
            "repeat", fingers: 1, gesture: .longClick(repeatIntervalMs: 100), zone: TestZones.topLeft)
        let script = TouchScript().click(fingers: 1, at: (0.1, 0.9), hold: 0.85)
        let result = await run(script, rules: [repeating])
        #expect(result.summaries == Array(repeating: "repeat", count: 4))
    }

    @Test func clickAndLongClickNeverFireForTheSamePress() async {
        let click = Harness.rule("click", fingers: 1, gesture: .click, zone: TestZones.topLeft)
        let short = await run(TouchScript().click(fingers: 1, at: (0.1, 0.9), hold: 0.1), rules: [click, longClick])
        #expect(short.summaries == ["click"])
        let long = await run(TouchScript().click(fingers: 1, at: (0.1, 0.9), hold: 0.7), rules: [click, longClick])
        #expect(long.summaries == ["long click"])
    }
}

@Suite("Click arming")
struct ClickArmingTests {
    let click = Harness.rule("3-finger click", fingers: 3, gesture: .click)
    let swipe = Harness.rule("3-finger swipe up", fingers: 3, gesture: .swipe(direction: .up))

    @Test func armedOnlyWhileAClickRuleCouldUseAPress() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.1)
        let armed = await run(script, rules: [click], drain: 0)
        #expect(armed.claimTimeline.last?.claim.clickArmed == true)
        let twoFingers = await run(TouchScript().down(fingers: 2, at: (0.5, 0.5)).wait(0.1), rules: [click], drain: 0)
        #expect(twoFingers.claimTimeline.last?.claim.clickArmed == false)
        let ended = await run(script.up(), rules: [click], drain: 0)
        #expect(ended.claimTimeline.last?.claim.clickArmed == false)
    }

    @Test func armedRightAfterLandingBeforeTheCountSettles() async {
        let result = await run(TouchScript().down(fingers: 3, at: (0.5, 0.5)), rules: [click], drain: 0)
        #expect(result.claimTimeline.last?.claim.clickArmed == true)
    }

    @Test func notArmedOnceAnotherRuleWon() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.05).move(by: (0, 0.2), over: 0.15)
        let result = await run(script, rules: [click, swipe], drain: 0)
        #expect(result.summaries == ["3-finger swipe up"])
        #expect(result.claimTimeline.last?.claim.clickArmed == false)
        #expect(result.failures(of: "3-finger click").contains(where: lostToHigherPriority))
    }

    @Test func awaitingClickDoesNotHoldBackOthers() async {
        let zoned = Harness.rule("click in center", fingers: 3, gesture: .click, zone: TestZones.center)
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.45)).wait(0.05).move(by: (0, 0.2), over: 0.15)
        let result = await run(script, rules: [zoned, swipe], drain: 0)
        #expect(result.summaries == ["3-finger swipe up"])
    }

    @Test func pressClaimsClicksScrollAndGestures() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.05).press().wait(0.08)
        let result = await run(script, rules: [click, swipe], drain: 0)
        let claim = result.claimTimeline.last?.claim
        #expect(claim?.claimed == true && claim?.suppressClicks == true)
        #expect(claim?.suppressScroll == true && claim?.suppressGestures == true)
        #expect(result.failures(of: "3-finger swipe up").contains(where: lostToHigherPriority))
    }

    @Test func noClaimWithoutAClickRule() async {
        let tap = Harness.rule("3-finger tap", fingers: 3, gesture: .tap)
        let result = await run(TouchScript().click(fingers: 3, at: (0.5, 0.5)), rules: [tap, swipe])
        #expect(result.claims.allSatisfy { !$0.suppressClicks })
        #expect(result.claimTimeline.allSatisfy { !$0.claim.clickArmed })
    }

    @Test func ignoredAfterTypingIsNotArmed() async {
        var settings = Settings()
        settings.ignoreAfterTypingMs = 300
        let result = await run(
            TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.1), rules: [click], settings: settings,
            context: EngineContext(lastKeyDown: 99.9), drain: 0)
        #expect(result.claimTimeline.last?.claim.clickArmed == false)
    }
}

/// Whether a failure is `lostToHigherPriority`.
private func lostToHigherPriority(_ reason: FailReason) -> Bool {
    if case .lostToHigherPriority = reason { return true }
    return false
}
