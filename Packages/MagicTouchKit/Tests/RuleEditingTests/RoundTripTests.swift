import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

/// The repository root, found from this file's path.
private let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

/// The hand-written configs in the repository, and the verbose default config.
private func configs() throws -> [(String, Data)] {
    [
        ("e2e-config.json", try Data(contentsOf: repositoryRoot.appending(path: "scripts/e2e-config.json"))),
        ("user fixture", Data(userConfig.utf8)),
        ("Starter Pack", try StarterPack.data()),
    ]
}

/// For every rule of every config: change it through the editing layer, write, reload. Every
/// other rule keeps its exact text and loads to the same value; the file stays valid.
@Test func editingAnyRuleKeepsEveryOtherRuleIntact() throws {
    for (name, data) in try configs() {
        let before = try EditorSnapshot(data: data)
        for entry in before.entries {
            guard var rule = entry.rule else { continue }
            rule.enabled.toggle()
            rule.trigger.fingers = rule.trigger.fingers == 5 ? 4 : 5
            rule.cooldownMs = 250
            let after = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: before))
            #expect(after.loaded.skippedRules.count == before.loaded.skippedRules.count, "\(name): \(rule.name)")
            for other in before.entries where other.index != entry.index {
                #expect(after.document.ruleText(at: other.index) == before.document.ruleText(at: other.index))
                #expect(after.entries[other.index].rule == other.rule, "\(name): \(other.name)")
            }
            let edited = try #require(after.entries[entry.index].rule)
            #expect(edited.enabled == rule.enabled)
            #expect(edited.trigger == rule.trigger)
            #expect(edited.action == rule.action)
            #expect(after.config.settings == before.config.settings)
            #expect(after.config.profiles == before.config.profiles)
            let text = String(bytes: after.data, encoding: .utf8) ?? ""
            #expect(
                text.contains("\"$schema\"") == (String(bytes: data, encoding: .utf8) ?? "").contains("\"$schema\""))
        }
    }
}
