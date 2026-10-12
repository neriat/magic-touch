import ActionKit
import ConfigModel
import Foundation
import Testing

/// The `adjust` and `stepped` step mapping (docs/05 §2.4) and how continuous steps run.
@Suite("Continuous actions")
@MainActor
struct ContinuousActionTests {
    /// One row of the docs/05 §2.4 table.
    struct Row: Sendable {
        let target: AdjustTarget
        let increase: Action
        let decrease: Action

        init(_ target: AdjustTarget, _ increase: Action, _ decrease: Action) {
            self.target = target
            self.increase = increase
            self.decrease = decrease
        }
    }

    /// One row: target, +1 events, −1 events (as descriptions, so key and system events compare).
    static let table: [Row] = [
        Row(.volume, .systemKey(key: .volumeUp, fine: false), .systemKey(key: .volumeDown, fine: false)),
        Row(.brightness, .systemKey(key: .brightnessUp, fine: false), .systemKey(key: .brightnessDown, fine: false)),
        Row(
            .keyboardBacklight, .systemKey(key: .keyboardBacklightUp, fine: false),
            .systemKey(key: .keyboardBacklightDown, fine: false)
        ),
        Row(
            .zoom, .keyShortcut(keyCode: 24, modifiers: [.cmd], display: "⌘="),
            .keyShortcut(keyCode: 27, modifiers: [.cmd], display: "⌘-")
        ),
        Row(
            .tabs, .keyShortcut(keyCode: 48, modifiers: [.ctrl], display: "⌃⇥"),
            .keyShortcut(keyCode: 48, modifiers: [.ctrl, .shift], display: "⌃⇧⇥")
        ),
        Row(.spaces, .system(command: .nextSpace), .system(command: .previousSpace)),
    ]

    @Test(arguments: 0..<6)
    func stepActionTable(_ index: Int) {
        let row = Self.table[index]
        #expect(ActionDispatcher.stepAction(row.target, increase: true, fine: false) == row.increase)
        #expect(ActionDispatcher.stepAction(row.target, increase: false, fine: false) == row.decrease)
    }

    @Test func fineVolumeUsesQuarterSteps() {
        #expect(
            ActionDispatcher.stepAction(.volume, increase: true, fine: true) == .systemKey(key: .volumeUp, fine: true))
    }

    @Test func stepsRepeatInTheirDirectionAndInvertFlips() async {
        let rig = Rig()
        _ = await rig.dispatcher.run(
            .adjust(target: .brightness, fine: false, invert: false), context: ActionContext(step: 3))
        #expect(
            rig.poster.events
                == Array(repeating: SyntheticEvent.systemKeyPress(.brightnessUp), count: 3).flatMap(\.self))
        rig.poster.reset()
        _ = await rig.dispatcher.run(
            .adjust(target: .volume, fine: true, invert: true), context: ActionContext(step: 1))
        #expect(rig.poster.events == SyntheticEvent.systemKeyPress(.volumeDown, fine: true))
        rig.poster.reset()
        _ = await rig.dispatcher.run(
            .adjust(target: .scrollHorizontal, fine: false, invert: true), context: ActionContext(step: 1))
        #expect(rig.poster.events == [.scroll(vertical: 0, horizontal: -3)])
    }

    @Test func steppedAppliesEachStep() async {
        let rig = Rig()
        let action = Action.stepped(
            increase: .keyShortcut(keyCode: 1, modifiers: [], display: ""),
            decrease: .keyShortcut(keyCode: 2, modifiers: [], display: ""))
        _ = await rig.dispatcher.run(action, context: ActionContext(step: 2))
        #expect(rig.poster.events == SyntheticEvent.keyPress(1) + SyntheticEvent.keyPress(1))
    }

    @Test func continuousStepsSkipTheCooldown() async {
        let rig = Rig()
        var rule = Rule(
            name: "strip", profileID: UUID(),
            trigger: Trigger(fingers: 2, gesture: .slide(axis: .vertical, invert: false)),
            action: .adjust(target: .volume, fine: false, invert: false))
        rule.cooldownMs = 10_000
        for _ in 0..<3 {
            let report = await rig.dispatcher.run(rule: rule, context: ActionContext(step: 1))
            #expect(report.result == .ok)
        }
        #expect(rig.poster.events.count == 6)
        // A discrete trigger still honors it.
        #expect(await rig.dispatcher.run(rule: rule).result == .ok)
        #expect(await rig.dispatcher.run(rule: rule).result == .skipped(.cooldown))
    }
}
