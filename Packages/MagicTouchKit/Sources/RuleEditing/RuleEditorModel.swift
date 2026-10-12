import ConfigModel
import ConfigStore
import Foundation
import Observation
import os

/// The state behind the rule editor window (docs/07 §3): the file as the editor sees it, the
/// selection and the last error, plus every edit, saved through ``ConfigStore`` with undo.
///
/// Each edit starts from the file as it is on disk right now, so an edit made in a text editor
/// a moment earlier is never lost; the result is validated before it is written, and an edit
/// that would break a rule is refused with a message instead.
@MainActor
@Observable
public final class RuleEditorModel {
    /// The config store that reads and writes `config.json`.
    @ObservationIgnored public let store: ConfigStore
    /// The file as last read, or `nil` when it cannot be used.
    public private(set) var snapshot: EditorSnapshot?
    /// Why the file cannot be edited (not JSON, wrong shape, newer schema).
    public private(set) var fileError: String?
    /// The last edit that was refused, shown inline until the next edit.
    public var lastError: String?
    /// The selected rows.
    public var selection: Set<RuleEntry.ID> = []
    /// The undo manager of the editor window.
    @ObservationIgnored public weak var undoManager: UndoManager?
    /// The built-in gestures, for the Starter Pack.
    @ObservationIgnored public var systemGestures: () -> [SystemGesture] = { [] }

    @ObservationIgnored private let logger = Logger(subsystem: "com.magictouch.app", category: "editor")

    /// Creates a model for the file of `store`.
    public init(store: ConfigStore) {
        self.store = store
        refresh()
    }

    // MARK: Reading

    /// Re-reads the file (after the runtime reloaded it, or on demand).
    public func refresh() {
        do {
            let data = try Data(contentsOf: store.url)
            if let snapshot, snapshot.data == data { return }
            snapshot = try EditorSnapshot(data: data, environment: store.environment)
            fileError = nil
        } catch let error as ConfigDocument.EditError {
            fileError = error.description
        } catch {
            fileError = "cannot read \(store.url.path): \(error.localizedDescription)"
        }
        pruneSelection()
    }

    private func pruneSelection() {
        guard let snapshot else { return }
        let ids = Set(snapshot.entries.map(\.id))
        selection = selection.filter { ids.contains($0) }
    }

    /// The selected rule, when exactly one loaded rule is selected.
    public var selectedRule: Rule? {
        guard selection.count == 1, case .rule(let id) = selection.first else { return nil }
        return snapshot?.entry(for: id)?.rule
    }

    /// The selected loaded rules' IDs.
    public var selectedRuleIDs: Set<UUID> {
        Set(
            selection.compactMap {
                if case .rule(let id) = $0 { return id }
                return nil
            })
    }

    // MARK: Editing

    /// Applies an edit: reads the file, runs `edit`, validates and saves. Returns the snapshot
    /// after the edit, or `nil` (with ``lastError`` set) when it was refused.
    @discardableResult
    public func perform(_ actionName: String, _ edit: (EditorSnapshot) throws -> Data) -> EditorSnapshot? {
        let before: EditorSnapshot
        do {
            before = try EditorSnapshot(data: Data(contentsOf: store.url), environment: store.environment)
        } catch {
            fail("\(actionName): \(Self.message(error))")
            return nil
        }
        let data: Data
        let after: EditorSnapshot
        do {
            data = try edit(before)
            if data == before.data { return before }
            after = try EditorSnapshot(data: data, environment: store.environment)
        } catch {
            fail("\(actionName): \(Self.message(error))")
            return nil
        }
        if let problem = Self.newProblem(before: before, after: after) {
            fail("\(actionName): \(problem)")
            return nil
        }
        guard save(data, expected: before.data, actionName: actionName) else { return nil }
        registerUndo(actionName, restore: before.data, current: data)
        lastError = nil
        snapshot = after
        fileError = nil
        pruneSelection()
        return after
    }

    /// An error message for the user.
    static func message(_ error: any Error) -> String {
        switch error {
        case let error as ConfigDocument.EditError: error.description
        case let error as ConfigStore.ChangedOnDisk: error.description
        default: error.localizedDescription
        }
    }

    /// The first rule that loads before the edit and not after it, or `nil`.
    static func newProblem(before: EditorSnapshot, after: EditorSnapshot) -> String? {
        // A zone or profile the loader would leave out (duplicate name, bad rectangle, …), or
        // settings it would replace with the defaults.
        for (prefix, noun) in [("zones[", "zone"), ("profiles[", "profile"), ("settings", "settings")] {
            let errors = { (snapshot: EditorSnapshot) in
                snapshot.loaded.errors.filter { $0.path.hasPrefix(prefix) }
            }
            let previous = Set(errors(before).map(\.message))
            if let broken = errors(after).first(where: { !previous.contains($0.message) }) {
                return "the \(noun) would be invalid: \(broken.message)"
            }
        }
        let previous = Set(before.loaded.skippedRules.map(\.name))
        guard let broken = after.loaded.skippedRules.first(where: { !previous.contains($0.name) }) else {
            return after.loaded.skippedRules.count > before.loaded.skippedRules.count
                ? "the edit would make a rule invalid" : nil
        }
        return "\"\(broken.name)\" would be invalid: \(broken.message)"
    }

    private func save(_ data: Data, expected: Data, actionName: String) -> Bool {
        do {
            try store.saveEdit(data, expected: expected)
            logger.notice("Saved: \(actionName, privacy: .public)")
            return true
        } catch {
            fail("\(actionName): \(Self.message(error))")
            return false
        }
    }

    private func fail(_ message: String) {
        lastError = message
        logger.error("Edit refused: \(message, privacy: .public)")
    }

    // MARK: Undo

    private func registerUndo(_ actionName: String, restore previous: Data, current: Data) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.restore(previous, expecting: current, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Puts back `data` if the file still holds `expected` (an undo or redo).
    private func restore(_ data: Data, expecting expected: Data, actionName: String) {
        let current = try? Data(contentsOf: store.url)
        guard current == expected else {
            fail("Can't undo \(actionName): config.json changed outside the editor")
            undoManager?.removeAllActions(withTarget: self)
            return
        }
        guard save(data, expected: expected, actionName: actionName) else { return }
        registerUndo(actionName, restore: expected, current: data)
        snapshot = nil
        refresh()
    }
}
