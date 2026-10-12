import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

@MainActor
@Suite struct RuleEditorModelTests {
    @Test func editsAreSavedThroughTheStoreWithABackup() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let store = ConfigStore(url: file.url)
        store.load()
        let model = RuleEditorModel(store: store)
        var rule = try #require(model.snapshot?.rule(named: "Volume Strip"))
        rule.trigger.fingers = 3
        let id = model.update(rule, replacing: rule.id)
        #expect(id == rule.id)
        #expect(model.lastError == nil)
        #expect(store.snapshot?.config.rules.first { $0.name == "Volume Strip" }?.trigger.fingers == 3)
        #expect(try file.read().contains("\"fingers\": 3"))
        let backups = store.backups()
        #expect(!backups.isEmpty)
        #expect(try backups.contains { try Data(contentsOf: $0) == Data(userConfig.utf8) })
    }

    @Test func invalidEditsAreRefusedAndNotWritten() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let store = ConfigStore(url: file.url)
        let model = RuleEditorModel(store: store)
        var rule = try #require(model.snapshot?.rule(named: "Volume Strip"))
        rule.trigger.fingers = 1
        rule.trigger.gesture = .pinch(direction: .inward, continuous: false)
        #expect(model.update(rule, replacing: rule.id) == nil)
        #expect(model.lastError?.contains("Volume Strip") == true)
        #expect(try file.read() == userConfig)
    }

    @Test func undoAndRedoRestoreTheFile() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        model.setEnabled(false, ruleIDs: [StableID.rule("Middle Click")])
        undo.endUndoGrouping()
        let edited = try file.read()
        #expect(edited != userConfig)
        #expect(undo.canUndo)
        undo.undo()
        #expect(try file.read() == userConfig)
        #expect(model.snapshot?.rule(named: "Middle Click")?.enabled == true)
        undo.redo()
        #expect(try file.read() == edited)
    }

    @Test func undoIsRefusedAfterAnExternalEdit() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        model.setEnabled(false, ruleIDs: [StableID.rule("Middle Click")])
        undo.endUndoGrouping()
        let external = userConfig.replacingOccurrences(of: "keep me", with: "edited by hand")
        try Data(external.utf8).write(to: file.url)
        undo.undo()
        #expect(try file.read() == external)
        #expect(model.lastError?.contains("changed outside") == true)
    }

    @Test func editsStartFromTheFileOnDisk() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        // A hand edit lands after the editor read the file.
        let external = userConfig.replacingOccurrences(of: "keep me", with: "edited by hand")
        try Data(external.utf8).write(to: file.url)
        model.setEnabled(false, ruleIDs: [StableID.rule("Middle Click")])
        let saved = try file.read()
        #expect(saved.contains("edited by hand"))
        #expect(saved.contains(#""enabled": false"#))
        model.refresh()
        #expect(model.snapshot?.rule(named: "Close Tab")?.notes == "edited by hand")
    }

    @Test func newRulesStartInDryRunWithAGeneratedNameThatFollowsEdits() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let id = try #require(model.newRule())
        #expect(model.selection == [.rule(id)])
        var rule = try #require(model.selectedRule)
        #expect(rule.dryRun)
        #expect(rule.name == "3-finger double-tap → Nothing")
        rule.trigger.gesture = .swipe(direction: .up)
        rule.trigger.fingers = 4
        rule.action = .system(command: .missionControl)
        let newID = try #require(model.update(rule, replacing: id))
        #expect(model.selectedRule?.name == "4-finger swipe up → Mission Control")
        #expect(model.selection == [.rule(newID)])
        // A name the user typed is kept.
        var named = try #require(model.selectedRule)
        named.name = "Overview"
        let namedID = try #require(model.update(named, replacing: newID))
        var again = try #require(model.selectedRule)
        again.trigger.fingers = 3
        model.update(again, replacing: namedID)
        #expect(model.selectedRule?.name == "Overview")
        model.goLive(namedID)
        #expect(model.selectedRule?.dryRun == false)
    }

    @Test func aFileThatIsNotJSONCannotBeEdited() throws {
        let file = try TemporaryConfig("{ not json")
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        #expect(model.snapshot == nil)
        #expect(model.fileError?.contains("not valid JSON") == true)
        #expect(model.newRule() == nil)
    }
}
