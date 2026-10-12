import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

/// "Look up" on a three-finger tap, which the Starter Pack's Middle Click duplicates.
private let lookUp = SystemGesture(
    id: "TrackpadThreeFingerTapGesture", title: "Look up & data detectors", enabled: true, fingers: 3, kind: .tap,
    suppressible: false, settingsPath: "System Settings ▸ Trackpad ▸ Point & Click")

@Suite struct OnboardingFlowTests {
    @Test func accessibilityGatesContinueButCanBeSkipped() {
        var flow = OnboardingFlow()
        #expect(flow.step == .welcome)
        #expect(!flow.canGoBack)
        flow.next()
        #expect(flow.step == .accessibility)
        #expect(!flow.canContinue)
        flow.next()
        #expect(flow.step == .accessibility, "Continue waits for the grant")
        flow.accessibilityGranted = true
        #expect(flow.canContinue)
        #expect(!flow.canSkip, "Nothing to skip once granted")
        flow.next()
        #expect(flow.step == .inputMonitoring)
        #expect(flow.canSkip)
        flow.skip()
        #expect(flow.step == .builtInGestures)
        #expect(flow.skipped == [.inputMonitoring])
        flow.back()
        #expect(flow.step == .inputMonitoring)
        flow.next()
        flow.next()
        #expect(flow.step == .starterPack)
        flow.next()
        #expect(flow.step == .done)
        #expect(!flow.canContinue && !flow.canGoBack)
        flow.next()
        #expect(flow.step == .done)
        #expect(flow.progress.index == 5 && flow.progress.count == 6)
    }

    @Test func accessibilityCanBeLeftForLater() {
        var flow = OnboardingFlow()
        flow.next()
        flow.skip()
        #expect(flow.step == .inputMonitoring)
        #expect(flow.skipped.contains(.accessibility))
        var granted = OnboardingFlow(accessibilityGranted: true, inputMonitoringGranted: true)
        granted.next()
        granted.next()
        #expect(granted.step == .inputMonitoring)
        #expect(!granted.canSkip, "Input Monitoring is already granted: plain Continue")
    }
}

@Suite struct StarterPackChoiceTests {
    @Test func conflictingRulesStartUnchecked() throws {
        let plain = StarterPack.choices(system: [])
        #expect(plain.first { $0.id == "Middle Click" }?.isChecked == true)
        #expect(plain.first { $0.id == "Volume Strip" }?.isChecked == true)
        #expect(plain.first { $0.id == "Mission Control" }?.isChecked == false, "Off by default in the pack")
        #expect(plain.first { $0.id == "Middle Click" }?.conflict == nil)

        let withLookUp = StarterPack.choices(system: [lookUp])
        let middle = try #require(withLookUp.first { $0.id == "Middle Click" })
        #expect(!middle.isChecked)
        #expect(middle.conflict?.contains("Look up") == true)
        #expect(withLookUp.first { $0.id == "Volume Strip" }?.isChecked == true)
    }

    @Test func theFileDecidesWhenItHasTheRule() throws {
        var config = StarterPack.config()
        if let index = config.rules.firstIndex(where: { $0.name == "Mission Control" }) {
            config.rules[index].enabled = true
        }
        let choices = StarterPack.choices(system: [], existing: config)
        #expect(choices.first { $0.id == "Mission Control" }?.isChecked == true)
    }

    @Test func applyingTheChecklistTogglesAndAddsRules() throws {
        // The first-launch file: the whole pack.
        let before = try EditorSnapshot(data: StarterPack.data())
        let data = try RuleEdits.applyStarterPack(selected: ["Volume Strip", "Close Tab"], system: [], in: before)
        let after = try EditorSnapshot(data: data)
        #expect(Set(after.config.rules.filter(\.enabled).map(\.name)) == ["Volume Strip", "Close Tab"])
        #expect(after.config.rules.count == before.config.rules.count)
        // A hand-written file without the pack gets only the checked rules, added.
        let hand = try snapshot(#"{"schemaVersion": 1, "rules": []}"#)
        let added = try EditorSnapshot(
            data: RuleEdits.applyStarterPack(selected: ["Middle Click", "Volume Strip"], system: [], in: hand))
        #expect(added.config.rules.map(\.name) == ["Middle Click", "Volume Strip"])
        #expect(!added.config.rules.contains { !$0.enabled })
        #expect(added.loaded.errors.isEmpty)
        #expect(text(added.data).contains(#""zone": "Right Edge""#))
    }
}

@Suite struct CheatSheetTests {
    @Test func enabledRulesAreGroupedByProfile() throws {
        let config = try snapshot().config
        let groups = CheatSheet.groups(config)
        #expect(groups.map(\.name) == ["Default", "Safari"])
        #expect(groups[0].rows.map(\.name) == ["Middle Click", "Volume Strip"])
        #expect(groups[0].scope == "Global")
        #expect(groups[1].scope == "Only in Safari")
        let strip = groups[0].rows[1]
        #expect(strip.chip == "2·↕ Right Edge")
        #expect(strip.trigger == "2-finger slide on Right Edge")
        #expect(strip.action == "Volume")
        #expect(strip.gestureSymbol == "slider.vertical.3")
        #expect(strip.zoneID != nil)
        #expect(groups[1].rows.map(\.chip) == ["3·↓ Top Edge"])
        let sheet = CheatSheet.text(groups)
        #expect(sheet.contains("Default — Global"))
        #expect(sheet.contains("3·tap  →  Nothing   (Middle Click)"))
    }

    @Test func disabledRulesAndEmptyProfilesAreLeftOut() throws {
        var config = try snapshot().config
        for index in config.rules.indices where config.rules[index].name == "Close Tab" {
            config.rules[index].enabled = false
        }
        config.rules[0].dryRun = true
        let groups = CheatSheet.groups(config)
        #expect(groups.map(\.name) == ["Default"])
        #expect(groups[0].rows.first?.dryRun == true)
        #expect(CheatSheet.text(groups).contains("[dry run]"))
    }
}
