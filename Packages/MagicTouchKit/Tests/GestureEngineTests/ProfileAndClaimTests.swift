import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchScript

@Suite("Profiles")
struct ProfileTests {
    let safari = "com.apple.Safari"
    let global = Profile(id: TestZones.uuid(100), name: "Global", scope: .global(exclude: ["com.games.x"]))
    let safariOnly = Profile(id: TestZones.uuid(101), name: "Safari", scope: .apps(include: ["com.apple.Safari"]))
    let noGestures = Profile(id: TestZones.uuid(102), name: "Games", scope: .disableIn(apps: ["com.games.y"]))

    private func tap(_ name: String, in profile: Profile, fingers: Int = 3, enabled: Bool = true) -> Rule {
        Harness.rule(name, fingers: fingers, gesture: .tap, profile: profile, enabled: enabled)
    }

    private func result(_ rules: [Rule], app: String?) async -> EngineResult {
        await run(
            TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: rules,
            context: EngineContext(frontmostBundleID: app), profiles: [global, safariOnly, noGestures])
    }

    @Test func includeList() async {
        let rule = tap("safari tap", in: safariOnly)
        #expect(await result([rule], app: safari).summaries == ["safari tap"])
        let other = await result([rule], app: "com.apple.finder")
        #expect(other.events.isEmpty)
        #expect(other.lastExclusions()["safari tap"] == .profileNotActive(profile: "Safari"))
        #expect(await result([rule], app: nil).events.isEmpty)
    }

    @Test func excludeList() async {
        let rule = tap("global tap", in: global)
        #expect(await result([rule], app: safari).summaries == ["global tap"])
        let excluded = await result([rule], app: "com.games.x")
        #expect(excluded.lastExclusions()["global tap"] == .profileNotActive(profile: "Global"))
    }

    @Test func disableInApps() async {
        let rule = tap("global tap", in: global)
        let blocked = await result([rule], app: "com.games.y")
        #expect(blocked.events.isEmpty)
        #expect(blocked.lastExclusions()["global tap"] == .disabledInApp(bundleID: "com.games.y"))
    }

    @Test func appProfileShadowsAnIdenticalGlobalTrigger() async {
        let globalRule = tap("global tap", in: global)
        let appRule = tap("safari tap", in: safariOnly)
        let inSafari = await result([globalRule, appRule], app: safari)
        #expect(inSafari.summaries == ["safari tap"])
        #expect(inSafari.lastExclusions()["global tap"] == .shadowed(by: appRule.id))
        #expect(await result([globalRule, appRule], app: "com.apple.finder").summaries == ["global tap"])
    }

    @Test func appProfileBeatsGlobalOnScore() async {
        let globalRule = Harness.rule("global double", fingers: 3, gesture: .doubleTap, profile: global)
        let appRule = tap("safari tap", in: safariOnly)
        #expect(await result([globalRule, appRule], app: safari).summaries == ["safari tap"])
    }

    @Test func disabledRulesAndProfiles() async {
        let off = tap("off", in: global, enabled: false)
        var disabledProfile = global
        disabledProfile.enabled = false
        let inDisabled = Harness.rule("in disabled", fingers: 3, gesture: .tap, profile: disabledProfile)
        let result = await run(
            TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [off, inDisabled],
            profiles: [disabledProfile])
        #expect(result.events.isEmpty)
        #expect(result.lastExclusions()["off"] == .ruleDisabled)
        #expect(result.lastExclusions()["in disabled"] == .profileDisabled(profile: "Global"))
    }

    @Test func engineOffOrPaused() async {
        let rule = tap("tap", in: global)
        for context in [EngineContext(enabled: false), EngineContext(paused: true)] {
            let result = await run(
                TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [rule], context: context, profiles: [global])
            #expect(result.events.isEmpty)
            #expect(result.lastExclusions()["tap"] == .engineDisabled)
        }
    }

    @Test func ignoreAfterTyping() async {
        let rule = tap("tap", in: global)
        var settings = Settings()
        settings.ignoreAfterTypingMs = 300
        let typed = await run(
            TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [rule], settings: settings,
            context: EngineContext(lastKeyDown: 99.9), profiles: [global])
        #expect(typed.events.isEmpty)
        #expect(typed.lastExclusions()["tap"] == .ignoredAfterTyping)
        let later = await run(
            TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [rule], settings: settings,
            context: EngineContext(lastKeyDown: 99.0), profiles: [global])
        #expect(later.summaries == ["tap"])
    }

    @Test func missingProfileFallsBackToDefault() async {
        let orphan = Harness.rule("orphan", fingers: 3, gesture: .tap, profile: Profile(name: "Gone"))
        let result = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [orphan], profiles: [])
        #expect(result.summaries == ["orphan"])
    }
}

@Suite("Claims")
struct ClaimTests {
    @Test func swipeClaimsAtRecognition() async {
        let rule = Harness.rule("up", fingers: 4, gesture: .swipe(direction: .up))
        let script = TouchScript().down(fingers: 4, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.2), over: 0.2).up()
        let result = await run(script, rules: [rule])
        let firedAt = result.events.first?.timestamp ?? 0
        let before = result.claimTimeline.filter { $0.time < firedAt }.map(\.claim)
        #expect(before.allSatisfy { !$0.claimed })
        let claim = result.claims.first
        #expect(claim?.claimed == true && claim?.suppressScroll == true && claim?.suppressGestures == true)
        #expect(claim?.suppressClicks == false)
        #expect(result.claimed("up"))
    }

    @Test func claimsClearAHundredMillisecondsAfterTheSession() async {
        let rule = Harness.rule("up", fingers: 4, gesture: .swipe(direction: .up))
        let script = TouchScript().down(fingers: 4, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.2), over: 0.2).up()
        let result = await run(script, rules: [rule])
        let end = script.frames().last.map { $0.timestamp - script.frameInterval } ?? 0
        let claimed = result.claimTimeline.filter(\.claim.claimed).map(\.time)
        #expect(claimed.max().map { $0 < end + 0.1 } == true)
        #expect(claimed.max().map { $0 >= end + 0.08 } == true)
        #expect(result.claims.last?.claimed == false)
    }

    @Test func tapSetsSuppressClicks() async {
        let two = Harness.rule("2 tap", fingers: 2, gesture: .tap)
        let result = await run(TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: [two])
        #expect(result.claims.first?.suppressClicks == true)
        #expect(result.claims.first?.suppressScroll == false)
        let end = result.events.first?.timestamp ?? 0
        let held = result.claimTimeline.filter(\.claim.claimed).map(\.time).max() ?? 0
        #expect(held >= end + 0.13)  // click claims last 150 ms

        let three = Harness.rule("3 tap", fingers: 3, gesture: .tap)
        let threeResult = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [three])
        #expect(threeResult.claims.first?.claimed == true)
        #expect(threeResult.claims.first?.suppressClicks == false)  // a 3-finger tap makes no click
    }

    @Test func claimEarlyClaimsAtSettle() async {
        let rule = Harness.rule("up", fingers: 2, gesture: .swipe(direction: .up), claimEarly: true)
        let script = TouchScript().down(fingers: 2, at: (0.5, 0.3)).wait(0.2).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.claimed("up", early: true))
        #expect(result.claims.first?.suppressScroll == true)
    }

    @Test func packedRoundTrip() {
        let state = ClaimState(
            claimed: true, suppressScroll: false, suppressGestures: true, suppressClicks: true,
            sessionSerial: 0xDEAD_BEEF)
        #expect(ClaimState(packed: state.packed) == state)
        #expect(ClaimState(packed: 0) == .none)
        let cell = ClaimStateCell()
        cell.store(state)
        #expect(cell.load() == state)
    }
}
