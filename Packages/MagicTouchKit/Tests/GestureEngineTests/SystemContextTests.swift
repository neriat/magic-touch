import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchCore
import TouchScript

@Suite("Profile resolution (M5)")
struct ProfileActivityTests {
    let global = Profile(id: TestZones.uuid(100), name: "Default", scope: .global(exclude: ["com.games.x"]))
    let safari = Profile(id: TestZones.uuid(101), name: "Safari", scope: .apps(include: ["com.apple.Safari"]))
    let games = Profile(id: TestZones.uuid(102), name: "Games", scope: .disableIn(apps: ["com.games.y"]))
    let off = Profile(id: TestZones.uuid(103), name: "Off", enabled: false, scope: .apps(include: ["com.apple.Safari"]))

    private var ruleSet: CompiledRuleSet {
        CompiledRuleSet(config: MagicTouchConfig(profiles: [global, safari, games, off]))
    }

    @Test func appProfilesComeFirstThenGlobal() {
        let activity = ruleSet.profileActivity(frontmost: "com.apple.Safari")
        #expect(activity.active == ["Safari", "Default", "Games"])
        #expect(activity.disabledBy == nil)
        #expect(activity.summary == "Safari, Default, Games")
    }

    @Test func otherAppsOnlySeeGlobalProfiles() {
        #expect(ruleSet.profileActivity(frontmost: "com.apple.TextEdit").active == ["Default", "Games"])
        #expect(ruleSet.profileActivity(frontmost: nil).active == ["Default", "Games"])
    }

    @Test func excludedAppDropsTheGlobalProfile() {
        #expect(ruleSet.profileActivity(frontmost: "com.games.x").active == ["Games"])
    }

    @Test func disableInTurnsEverythingOff() {
        let activity = ruleSet.profileActivity(frontmost: "com.games.y")
        #expect(activity.active.isEmpty)
        #expect(activity.disabledBy == "Games")
        #expect(activity.summary.contains("gestures are off"))
    }

    /// Resolution agrees with the engine: a rule in each profile fires exactly when its profile
    /// is listed as active.
    @Test func resolutionMatchesTheEngine() async {
        let rules = [
            Harness.rule("global", fingers: 3, gesture: .tap, profile: global),
            Harness.rule("safari", fingers: 4, gesture: .tap, profile: safari),
        ]
        for app in ["com.apple.Safari", "com.apple.TextEdit", "com.games.x", "com.games.y"] {
            let active = ruleSet.profileActivity(frontmost: app).active
            let three = await run(
                TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: rules,
                context: EngineContext(frontmostBundleID: app), profiles: [global, safari, games, off])
            let four = await run(
                TouchScript().tap(fingers: 4, at: (0.5, 0.5)), rules: rules,
                context: EngineContext(frontmostBundleID: app), profiles: [global, safari, games, off])
            #expect((three.summaries == ["global"]) == active.contains("Default"), "\(app)")
            #expect((four.summaries == ["safari"]) == active.contains("Safari"), "\(app)")
        }
    }
}

@Suite("Tap to click and click suppression (M5)")
struct TapToClickTests {
    @Test func tapsSuppressClicksOnlyWithTapToClick() async {
        let rule = Harness.rule("2 tap", fingers: 2, gesture: .tap)
        let on = await run(TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: [rule])
        #expect(on.claims.first?.suppressClicks == true)
        let off = await run(
            TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: [rule], context: EngineContext(tapToClick: false))
        #expect(off.summaries == ["2 tap"])
        #expect(off.claims.first?.claimed == true)
        #expect(off.claims.first?.suppressClicks == false)
    }

    @Test func tipTapKeepsScrollSuppressionWithoutTapToClick() async {
        let rule = Harness.rule("tip", fingers: 2, gesture: .tipTap(side: .right))
        let script = TouchScript().down(at: [(0.5, 0.5)]).wait(0.15).down(at: [(0.65, 0.5)]).wait(0.08).lift(count: 1)
            .wait(0.1).up()
        let off = await run(script, rules: [rule], context: EngineContext(tapToClick: false))
        #expect(off.summaries == ["tip"])
        #expect(off.claims.first?.suppressClicks == false)
        #expect(off.claims.first?.suppressScroll == true)
        let on = await run(script, rules: [rule])
        #expect(on.claims.first?.suppressClicks == true)
    }
}

@Suite("Ignore after typing and reset (M5)")
struct TypingAndResetTests {
    /// Runs `script` through an engine whose keyboard cell says a key went down at `keyDown`
    /// (the manual clock is in the frame timebase, like uptime in the app).
    private func run(_ script: TouchScript, keyDown: Double?, windowMs: Int) async -> [GestureEvent] {
        var settings = Settings()
        settings.ignoreAfterTypingMs = windowMs
        let rule = Harness.rule("tap", fingers: 3, gesture: .tap)
        let config = MagicTouchConfig(settings: settings, profiles: [EngineHarness.defaultProfile], rules: [rule])
        let frames = script.frames()
        let clock = ManualClock(start: frames.first?.timestamp ?? 0)
        let cell = KeyActivityCell()
        if let keyDown { cell.record(keyDown) }
        let engine = GestureEngine(clock: clock, autoTick: false, keyActivity: cell)
        await engine.update(ruleSet: CompiledRuleSet(config: config))
        var events: [GestureEvent] = []
        func collect(_ outputs: [EngineOutput]) {
            for case .gesture(let event) in outputs { events.append(event) }
        }
        for frame in frames {
            clock.set(frame.timestamp)
            collect(await engine.process(frame))
        }
        let end = frames.last?.timestamp ?? 0
        for step in 1...60 {
            let time = end + Double(step) * 0.016
            clock.set(time)
            collect(await engine.tick(now: time))
        }
        return events
    }

    @Test func aKeyPressInsideTheWindowIgnoresTheSession() async {
        let script = TouchScript(startTime: 100).tap(fingers: 3, at: (0.5, 0.5))
        #expect(await run(script, keyDown: 99.8, windowMs: 300).isEmpty)
    }

    @Test func aKeyPressBeforeTheWindowDoesNot() async {
        let script = TouchScript(startTime: 100).tap(fingers: 3, at: (0.5, 0.5))
        #expect(await run(script, keyDown: 99.6, windowMs: 300).map(\.ruleName) == ["tap"])
    }

    @Test func offWhenTheWindowIsZero() async {
        let script = TouchScript(startTime: 100).tap(fingers: 3, at: (0.5, 0.5))
        #expect(await run(script, keyDown: 99.95, windowMs: 0).map(\.ruleName) == ["tap"])
        #expect(await run(script, keyDown: nil, windowMs: 300).map(\.ruleName) == ["tap"])
    }

    @Test func keyActivityCellStoresTheLatestPress() {
        let cell = KeyActivityCell()
        #expect(cell.lastKeyDown == nil)
        cell.record(12.5)
        #expect(cell.lastKeyDown == 12.5)
        cell.recordNow()
        #expect((cell.lastKeyDown ?? 0) > 12.5)
    }

    /// Sleep, fast user switching and screen lock reset the engine: the session in progress is
    /// dropped without firing and the claim clears.
    @Test func resetDropsTheSessionAndClearsTheClaim() async {
        let rule = Harness.rule("up", fingers: 4, gesture: .swipe(direction: .up))
        let config = MagicTouchConfig(profiles: [EngineHarness.defaultProfile], rules: [rule])
        let frames = TouchScript().down(fingers: 4, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.2), over: 0.2)
            .frames()
        let clock = ManualClock(start: frames.first?.timestamp ?? 0)
        let engine = GestureEngine(clock: clock, autoTick: false)
        await engine.update(ruleSet: CompiledRuleSet(config: config))
        for frame in frames {
            clock.set(frame.timestamp)
            await engine.process(frame)
        }
        #expect(engine.claimState.load().claimed)
        #expect(await engine.isActive)
        await engine.reset()
        #expect(!engine.claimState.load().claimed)
        #expect(await !engine.isActive)
    }
}
