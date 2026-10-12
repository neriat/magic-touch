import ConfigModel
import ConfigStore
import Foundation

/// A conflict as the rule editor shows it, with the fixes it offers (docs/07 §3.2 item 9).
public struct ConflictItem: Identifiable, Hashable, Sendable {
    /// A fix button.
    public enum Fix: Hashable, Sendable {
        /// Turn the other rule off.
        case disableRule(id: UUID, name: String)
        /// Open System Settings ▸ Trackpad to turn a built-in gesture off.
        case openTrackpadSettings
    }

    /// A stable identity.
    public var id: String
    /// How bad it is.
    public var severity: ConfigIssue.Severity
    /// What is wrong, from the point of view of the rule being edited.
    public var message: String
    /// The fixes to offer.
    public var fixes: [Fix]

    /// The conflicts of rule `ruleID`, including the ones reported on the other rule of a pair.
    public static func items(for ruleID: UUID, conflicts: [Conflict], rules: [Rule]) -> [ConflictItem] {
        let names = Dictionary(rules.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var items: [ConflictItem] = []
        for (index, conflict) in conflicts.enumerated() {
            let isSubject = conflict.ruleID == ruleID
            guard isSubject || conflict.otherRuleID == ruleID else { continue }
            var fixes: [Fix] = []
            let otherID = isSubject ? conflict.otherRuleID : conflict.ruleID
            if let otherID, let name = names[otherID], conflict.kind != .tapDoubleTapPair {
                fixes.append(.disableRule(id: otherID, name: name))
            }
            if conflict.kind == .duplicatesBuiltIn { fixes.append(.openTrackpadSettings) }
            let message = isSubject ? conflict.message : "\"\(conflict.ruleName)\" \(conflict.message)"
            items.append(
                ConflictItem(
                    id: "\(index)-\(conflict.kind.rawValue)", severity: conflict.severity, message: message,
                    fixes: fixes))
        }
        return items
    }

    /// The rules that have a conflict worth a badge (errors and warnings).
    public static func flaggedRules(_ conflicts: [Conflict]) -> Set<UUID> {
        var ids: Set<UUID> = []
        for conflict in conflicts where conflict.severity != .info {
            ids.insert(conflict.ruleID)
            if let other = conflict.otherRuleID, conflict.kind == .identicalTrigger { ids.insert(other) }
        }
        return ids
    }
}
