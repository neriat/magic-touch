import ConfigModel
import SystemIntegration
import Testing

/// The event tap's decision logic (docs/09 §3) as a pure function.
@Suite("SuppressionPolicy")
struct SuppressionPolicyTests {
    static let scrollClaim = SuppressionClaim(claimed: true, scroll: true, gestures: true, clicks: false)
    static let clickClaim = SuppressionClaim(claimed: true, scroll: false, gestures: false, clicks: true)

    static func scroll(_ phase: Int64, momentum: Int64 = 0, marked: Bool = false) -> TapEvent {
        TapEvent(kind: .scroll, marked: marked, scrollPhase: phase, momentumPhase: momentum)
    }

    /// Runs events through a fresh policy and returns the outcomes and the leak count.
    static func run(_ steps: [(TapEvent, SuppressionClaim)]) -> (outcomes: [SuppressionPolicy.Outcome], leaked: Int) {
        var policy = SuppressionPolicy()
        var leaked = 0
        let outcomes = steps.map { policy.decide($0.0, claim: $0.1, leaked: &leaked) }
        return (outcomes, leaked)
    }

    @Test func markedEventsAlwaysPass() {
        let result = Self.run([
            (Self.scroll(2, marked: true), Self.scrollClaim),
            (TapEvent(kind: .mouseDown(button: 2), marked: true), Self.clickClaim),
            (TapEvent(kind: .gesture, marked: true), Self.scrollClaim),
        ])
        #expect(result.outcomes == [.pass, .pass, .pass])
    }

    @Test func scrollIsSwallowedOnlyWhileClaimed() {
        let result = Self.run([
            (Self.scroll(0), .none), (Self.scroll(0), Self.scrollClaim), (Self.scroll(0), Self.scrollClaim),
            (Self.scroll(0), .none),
        ])
        #expect(result.outcomes == [.pass, .swallow(.scroll), .swallow(.scroll), .pass])
        #expect(result.leaked == 0)
    }

    @Test func momentumOfASuppressedSequenceIsSwallowedAfterTheClaimClears() {
        let result = Self.run([
            (Self.scroll(1), Self.scrollClaim), (Self.scroll(2), Self.scrollClaim), (Self.scroll(4), Self.scrollClaim),
            (Self.scroll(0, momentum: 1), .none), (Self.scroll(0, momentum: 2), .none),
            (Self.scroll(0, momentum: 3), .none),
            // The next sequence is the user's own scroll again.
            (Self.scroll(1), .none), (Self.scroll(2), .none), (Self.scroll(0, momentum: 1), .none),
        ])
        #expect(
            result.outcomes == [
                .swallow(.scroll), .swallow(.scroll), .swallow(.scroll), .swallow(.momentum), .swallow(.momentum),
                .swallow(.momentum), .pass, .pass, .pass,
            ])
        #expect(result.leaked == 0)
    }

    @Test func momentumOfAnUnclaimedSequencePasses() {
        let result = Self.run([
            (Self.scroll(1), .none), (Self.scroll(4), .none), (Self.scroll(0, momentum: 1), Self.clickClaim),
        ])
        #expect(result.outcomes == [.pass, .pass, .pass])
    }

    @Test func scrollThatPassedBeforeTheClaimCountsAsLeaked() {
        let result = Self.run([
            (Self.scroll(1), .none), (Self.scroll(2), .none), (Self.scroll(2), Self.scrollClaim),
            (Self.scroll(2), Self.scrollClaim),
            // The app saw the sequence begin, so it gets the end too.
            (Self.scroll(4), Self.scrollClaim),
        ])
        #expect(result.outcomes == [.pass, .pass, .swallow(.scroll), .swallow(.scroll), .pass])
        #expect(result.leaked == 2)
    }

    @Test func leaksAreCountedOncePerSequence() {
        let result = Self.run([
            (Self.scroll(1), .none), (Self.scroll(2), Self.scrollClaim), (Self.scroll(2), .none),
            (Self.scroll(2), Self.scrollClaim), (Self.scroll(4), .none),
            (Self.scroll(1), .none), (Self.scroll(4), .none),
        ])
        #expect(result.leaked == 1)
        #expect(result.outcomes.last == .pass)
    }

    @Test func gesturesFollowTheClaimAndEndsPairWithBegins() {
        let gesturesOnly = SuppressionClaim(claimed: true, scroll: false, gestures: true, clicks: false)
        let result = Self.run([
            (TapEvent(kind: .gesture), gesturesOnly), (TapEvent(kind: .gestureEnd), .none),
            (TapEvent(kind: .gesture), .none), (TapEvent(kind: .gestureEnd), .none),
        ])
        #expect(result.outcomes == [.swallow(.gesture), .swallow(.gesture), .pass, .pass])
    }

    @Test func clicksAreSwallowedInPairs() {
        let result = Self.run([
            (TapEvent(kind: .mouseDown(button: 1)), Self.clickClaim),
            (TapEvent(kind: .mouseUp(button: 1)), .none),  // the up follows its down after the claim
            (TapEvent(kind: .mouseDown(button: 0)), .none),
            (TapEvent(kind: .mouseUp(button: 0)), Self.clickClaim),  // a down that passed keeps its up
        ])
        #expect(result.outcomes == [.swallow(.click), .swallow(.click), .pass, .pass])
    }

    @Test func scrollClaimsDoNotTouchClicks() {
        let result = Self.run([
            (TapEvent(kind: .mouseDown(button: 0)), Self.scrollClaim), (TapEvent(kind: .mouseUp(button: 0)), .none),
        ])
        #expect(result.outcomes == [.pass, .pass])
    }

    @Test func rawTypesMapToKinds() {
        #expect(TapEvent.kind(rawType: 22) == .scroll)
        for raw: UInt32 in [29, 30, 31, 18, 19, 32, 34] { #expect(TapEvent.kind(rawType: raw) == .gesture) }
        #expect(TapEvent.kind(rawType: 20) == .gestureEnd)
        #expect(TapEvent.kind(rawType: 25) == .mouseDown(button: 2))
        #expect(TapEvent.kind(rawType: 4) == .mouseUp(button: 1))
        #expect(TapEvent.kind(rawType: 10) == .other)
    }

    @Test func claimUnpacksTheEngineLayout() {
        let claim = SuppressionClaim(packed: UInt64(7) << 32 | 0b1011)
        #expect(claim == SuppressionClaim(claimed: true, scroll: true, gestures: false, clicks: true))
    }

    @Test func maskIncludesTheRawGestureTypes() {
        for raw: UInt64 in [22, 1, 2, 3, 4, 25, 26, 29, 30, 31, 18, 19, 20, 32, 34] {
            #expect(EventSuppressor.mask & (1 << raw) != 0)
        }
        #expect(EventSuppressor.mask & (1 << 10) == 0)  // keyDown is not tapped
    }
}

@Suite("SystemGestureReader")
struct SystemGestureReaderTests {
    @Test func missingKeysUseTheMacOSDefaults() {
        let gestures = SystemGestureReader.gestures { _ in nil }
        let enabled = Set(gestures.filter(\.enabled).map(\.id))
        #expect(enabled.contains("TrackpadFourFingerVertSwipeGesture"))
        #expect(enabled.contains("TrackpadPinch"))
        #expect(enabled.contains("TrackpadTwoFingerFromRightEdgeSwipeGesture"))
        #expect(!enabled.contains("TrackpadThreeFingerTapGesture"))
        #expect(!enabled.contains("Clicking"))
    }

    @Test func valuesTurnGesturesOnAndOff() {
        let values: [String: Int] = [
            "TrackpadThreeFingerTapGesture": 2, "TrackpadThreeFingerDrag": 1, "TrackpadFourFingerVertSwipeGesture": 0,
            "TrackpadThreeFingerHorizSwipeGesture": 1, "TrackpadTwoFingerFromRightEdgeSwipeGesture": 0,
        ]
        let gestures = Dictionary(
            uniqueKeysWithValues: SystemGestureReader.gestures { values[$0] }.map { ($0.id, $0) })
        #expect(gestures["TrackpadThreeFingerTapGesture"]?.enabled == true)
        #expect(gestures["TrackpadThreeFingerTapGesture"]?.kind == .tap)
        #expect(gestures["TrackpadThreeFingerDrag"]?.enabled == true)
        #expect(gestures["TrackpadFourFingerVertSwipeGesture"]?.enabled == false)
        #expect(gestures["TrackpadThreeFingerHorizSwipeGesture"]?.enabled == true)
        #expect(gestures["TrackpadTwoFingerFromRightEdgeSwipeGesture"]?.enabled == false)
        #expect(gestures["TrackpadPinch"]?.suppressible == true)
        #expect(gestures["TrackpadFourFingerVertSwipeGesture"]?.suppressible == false)
    }

    @Test func tapToClickIsReadFromClicking() {
        let off = SystemGestureReader.gestures { _ in nil }.first { $0.id == "Clicking" }
        #expect(off?.enabled == false)  // macOS default: tap to click off
        let on = SystemGestureReader.gestures { $0 == "Clicking" ? 1 : nil }.first { $0.id == "Clicking" }
        #expect(on?.enabled == true)
    }
}

/// What the device watchdog counts as "the user is using the trackpad" (docs/03 §5).
struct TrackpadActivityTests {
    @Test func trackpadScrollsAndGesturesCount() {
        #expect(TapEvent(kind: .scroll, scrollPhase: 1).isTrackpadActivity)
        #expect(TapEvent(kind: .scroll, scrollPhase: 2).isTrackpadActivity)
        #expect(TapEvent(kind: .gesture).isTrackpadActivity)
        #expect(TapEvent(kind: .gestureEnd).isTrackpadActivity)
    }

    @Test func wheelsMomentumClicksAndOwnEventsDoNot() {
        #expect(!TapEvent(kind: .scroll).isTrackpadActivity)  // a mouse wheel has no phase
        #expect(!TapEvent(kind: .scroll, momentumPhase: 2).isTrackpadActivity)
        #expect(!TapEvent(kind: .mouseDown(button: 0)).isTrackpadActivity)
        #expect(!TapEvent(kind: .gesture, marked: true).isTrackpadActivity)
    }

}

/// Click gestures (docs/04 §14).
extension SuppressionPolicyTests {
    static let armed = SuppressionClaim(claimed: false, scroll: false, gestures: false, clicks: false, clickArmed: true)

    @Test func armedPressIsSwallowedWithItsRelease() {
        let result = Self.run([
            (TapEvent(kind: .mouseDown(button: 0)), Self.armed),
            (TapEvent(kind: .mouseUp(button: 0)), .none),  // the arm may already be gone
            (TapEvent(kind: .mouseDown(button: 1)), Self.armed),
            (TapEvent(kind: .mouseUp(button: 1)), Self.armed),
        ])
        #expect(result.outcomes == [.swallow(.click), .swallow(.click), .swallow(.click), .swallow(.click)])
    }

    @Test func armedLetsOtherButtonsAndMarkedPressesPass() {
        let result = Self.run([
            (TapEvent(kind: .mouseDown(button: 2)), Self.armed),
            (TapEvent(kind: .mouseUp(button: 2)), Self.armed),
            (TapEvent(kind: .mouseDown(button: 0), marked: true), Self.armed),
            (TapEvent(kind: .mouseUp(button: 0), marked: true), Self.armed),
            (Self.scroll(2), Self.armed),
        ])
        #expect(result.outcomes == [.pass, .pass, .pass, .pass, .pass])
    }

    @Test func clickArmedUnpacksFromBit4() {
        #expect(SuppressionClaim(packed: 16).clickArmed)
        #expect(!SuppressionClaim(packed: 16).clicks && !SuppressionClaim(packed: 8).clickArmed)
    }
}
