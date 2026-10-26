import ConfigModel
import Foundation
import GestureEngine
import TouchCore
import TouchScript

/// Runs frames through a fresh ``GestureEngine`` with a ``ManualClock``, ticking every 16 ms
/// between frames and for a while after the last one, and collects every output (docs/11 §2).
public struct EngineHarness: Sendable {
    /// The profile that ``rule(_:fingers:gesture:zone:mode:priority:profile:thresholds:dryRun:claimEarly:)``
    /// uses by default.
    public static let defaultProfile = Profile(
        id: UUID(uuidString: "A0000000-0000-0000-0000-000000000001") ?? UUID(), name: "Default")

    /// The config the engine runs.
    public var config: MagicTouchConfig
    /// The engine context. Devices default to the script presets for device IDs 1 and 2.
    public var context: EngineContext

    /// Creates a harness for a config.
    public init(config: MagicTouchConfig, context: EngineContext = EngineContext()) {
        self.config = config
        self.context = context
        if self.context.devices.isEmpty {
            self.context.devices = [1: TouchScript.Device.builtIn16.traits, 2: TouchScript.Device.magicTrackpad.traits]
        }
    }

    /// Creates a harness for rules. The profiles default to ``defaultProfile``.
    public init(
        rules: [Rule], zones: [Zone] = [], profiles: [Profile] = [EngineHarness.defaultProfile],
        settings: Settings = Settings(), context: EngineContext = EngineContext()
    ) {
        self.init(
            config: MagicTouchConfig(settings: settings, zones: zones, profiles: profiles, rules: rules),
            context: context)
    }

    /// A rule with no action in ``defaultProfile`` (or `profile`).
    public static func rule(
        _ name: String, fingers: Int, gesture: Gesture, zone: Zone? = nil, mode: ZoneMode = .start,
        priority: Int = 0, profile: Profile = defaultProfile, thresholds: ThresholdOverrides? = nil,
        dryRun: Bool = false, claimEarly: Bool? = nil, enabled: Bool = true
    ) -> Rule {
        Rule(
            name: name, enabled: enabled, dryRun: dryRun, profileID: profile.id, priority: priority,
            trigger: Trigger(
                fingers: fingers, zoneID: zone?.id, zoneMode: mode, gesture: gesture, thresholds: thresholds,
                claimEarly: claimEarly))
    }

    /// Runs `frames` and ticks for `drain` seconds after the last one.
    public func run(_ frames: [TouchFrame], drain: Double = 1.0) async -> EngineResult {
        await run(inputs: frames.map(EngineInput.frame), drain: drain)
    }

    /// Runs a script's frames and presses (``TouchScript/inputs()``) and ticks for `drain`
    /// seconds after the last one.
    public func run(_ script: TouchScript, drain: Double = 1.0) async -> EngineResult {
        await run(inputs: script.inputs(), drain: drain)
    }

    /// Runs frames and presses in order, ticking every 16 ms between them, and ticks for
    /// `drain` seconds after the last one.
    public func run(inputs: [EngineInput], drain: Double = 1.0) async -> EngineResult {
        let clock = ManualClock(start: inputs.first?.timestamp ?? 0)
        let engine = GestureEngine(clock: clock, autoTick: false)
        await engine.update(ruleSet: CompiledRuleSet(config: config))
        await engine.update(context: context)
        var result = EngineResult()
        let tick = EngineHarness.tickInterval
        var last: Double?
        for input in inputs {
            if let start = last {
                var time = start + tick
                while time < input.timestamp - 1e-9 {
                    clock.set(time)
                    result.record(await engine.tick(now: time), claim: engine.claimState.load(), at: time)
                    time += tick
                }
            }
            clock.set(input.timestamp)
            switch input {
            case .frame(let frame):
                result.record(await engine.process(frame), claim: engine.claimState.load(), at: frame.timestamp)
            case .button(let event):
                result.record(await engine.process(event), claim: engine.claimState.load(), at: event.timestamp)
            }
            last = input.timestamp
        }
        if let end = last {
            var time = end + tick
            while time <= end + drain {
                clock.set(time)
                result.record(await engine.tick(now: time), claim: engine.claimState.load(), at: time)
                time += tick
            }
        }
        return result
    }

    /// The harness tick interval (the engine's 16 ms).
    public static let tickInterval = 0.016
}

/// Everything an ``EngineHarness`` run produced.
public struct EngineResult: Sendable {
    /// Every output, in order.
    public var outputs: [EngineOutput] = []
    /// Every distinct claim state seen after a step, in order (starting from the first change).
    public var claims: [ClaimState] = []
    /// The claim state after each step, with the time of that step.
    public var claimTimeline: [(time: Double, claim: ClaimState)] = []

    /// The gesture events.
    public var events: [GestureEvent] {
        outputs.compactMap { if case .gesture(let event) = $0 { event } else { nil } }
    }

    /// The event summaries, such as `["Middle Click"]`.
    public var summaries: [String] { events.map(\.summary) }

    /// The diagnostics.
    public var diagnostics: [EngineDiagnostic] {
        outputs.compactMap { if case .diagnostic(let diagnostic) = $0 { diagnostic } else { nil } }
    }

    /// The snapshots.
    public var snapshots: [EngineSnapshot] {
        outputs.compactMap { if case .snapshot(let snapshot) = $0 { snapshot } else { nil } }
    }

    /// The failure reasons reported for the rule named `name`.
    public func failures(of name: String) -> [FailReason] {
        diagnostics.compactMap {
            if case .candidateFailed(_, let ruleName, let reason) = $0.kind, ruleName == name { reason } else { nil }
        }
    }

    /// The candidate rows of the last snapshot taken while the session was active, by rule name.
    public func lastCandidates() -> [String: CandidateSnapshot] {
        let snapshot = snapshots.last
        return Dictionary(
            (snapshot?.candidates ?? []).map { ($0.ruleName, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The exclusion reasons of the last snapshot, by rule name.
    public func lastExclusions() -> [String: ExclusionReason] {
        Dictionary(
            (snapshots.last?.excluded ?? []).map { ($0.ruleName, $0.reason) }, uniquingKeysWith: { first, _ in first })
    }

    mutating func record(_ produced: [EngineOutput], claim: ClaimState, at time: Double) {
        outputs.append(contentsOf: produced)
        claimTimeline.append((time, claim))
        if claims.last != claim && !(claims.isEmpty && claim == .none) { claims.append(claim) }
    }
}
