import ConfigModel
import Testing

@testable import ActionKit

@Suite("FeedbackPolicy")
struct FeedbackPolicyTests {
    @Test(
        "actions that make macOS show its own HUD",
        arguments: [
            (Action.systemKey(key: .volumeUp, fine: false), true),
            (.systemKey(key: .mute, fine: false), true),
            (.systemKey(key: .brightnessDown, fine: true), true),
            (.systemKey(key: .keyboardBacklightUp, fine: false), true),
            (.systemKey(key: .playPause, fine: false), false),
            (.adjust(target: .volume, fine: false, invert: false), true),
            (.adjust(target: .brightness, fine: false, invert: true), true),
            (.adjust(target: .keyboardBacklight, fine: false, invert: false), true),
            (.adjust(target: .scrollVertical, fine: false, invert: false), false),
            (.adjust(target: .zoom, fine: false, invert: false), false),
            (
                .stepped(
                    increase: .systemKey(key: .volumeUp, fine: false),
                    decrease: .systemKey(key: .volumeDown, fine: false)), true
            ),
            (
                .stepped(
                    increase: .systemKey(key: .volumeUp, fine: false),
                    decrease: .mouseClick(button: .left, count: 1, modifiers: [])), false
            ),
            (.sequence(steps: [.systemKey(key: .mute, fine: false)], delayMs: 0), true),
            (.sequence(steps: [], delayMs: 0), false),
            (.mouseClick(button: .middle, count: 1, modifiers: []), false),
            (.none, false),
        ])
    func systemHUD(action: Action, expected: Bool) {
        #expect(FeedbackPolicy.showsSystemHUD(action) == expected)
    }

    private func settings(hud: Bool, haptics: Bool = true, sound: Bool = false) -> Settings {
        var settings = Settings()
        settings.hud.enabled = hud
        settings.haptics = haptics
        settings.sound = sound
        return settings
    }

    private let volume = Action.adjust(target: .volume, fine: false, invert: false)
    private let click = Action.mouseClick(button: .middle, count: 1, modifiers: [])

    @Test("our HUD is skipped by default for actions with a system HUD")
    func skipsRedundantHUD() {
        #expect(FeedbackPolicy.effective(settings: settings(hud: true), override: nil, action: volume).hud == false)
        #expect(FeedbackPolicy.effective(settings: settings(hud: true), override: nil, action: click).hud == true)
        #expect(FeedbackPolicy.effective(settings: settings(hud: false), override: nil, action: click).hud == false)
        #expect(FeedbackPolicy.effective(settings: settings(hud: true), override: nil, action: nil).hud == true)
    }

    @Test("a rule's override wins over the global settings and the system-HUD default")
    func overrideWins() {
        let on = FeedbackOverride(hud: true, haptic: true, sound: true)
        let off = FeedbackOverride(hud: false, haptic: false, sound: false)
        let forced = FeedbackPolicy.effective(
            settings: settings(hud: false, haptics: false), override: on, action: volume)
        #expect(forced == .init(hud: true, haptic: true, sound: true))
        let silenced = FeedbackPolicy.effective(
            settings: settings(hud: true, sound: true), override: off, action: click)
        #expect(silenced == .init(hud: false, haptic: false, sound: false))
    }

    @Test("unset override fields inherit the global settings")
    func partialOverride() {
        let partial = FeedbackOverride(hud: nil, haptic: false, sound: nil)
        let result = FeedbackPolicy.effective(
            settings: settings(hud: true, sound: true), override: partial, action: click)
        #expect(result == .init(hud: true, haptic: false, sound: true))
    }
}
