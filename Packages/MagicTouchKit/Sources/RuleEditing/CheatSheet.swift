import ConfigModel
import Foundation

/// The Gesture Cheat Sheet (docs/07 §9.2 Help): every enabled rule as a glyph, a trigger chip and
/// its action, grouped by profile.
public enum CheatSheet {
    /// One rule on the sheet.
    public struct Row: Identifiable, Sendable, Hashable {
        /// The rule's ID.
        public var id: UUID
        /// The rule's name.
        public var name: String
        /// The gesture's SF Symbol.
        public var gestureSymbol: String
        /// The trigger chip, such as "2·↕ Right Edge".
        public var chip: String
        /// A phrase such as "2-finger slide on Right Edge".
        public var trigger: String
        /// The action's SF Symbol.
        public var actionSymbol: String
        /// The action, such as "Volume".
        public var action: String
        /// The rule's zone, or `nil` for the whole pad.
        public var zoneID: UUID?
        /// Whether the rule only logs (dry run).
        public var dryRun: Bool
    }

    /// The rules of one profile.
    public struct Group: Identifiable, Sendable, Hashable {
        /// The profile's ID.
        public var id: UUID
        /// The profile's name.
        public var name: String
        /// Its scope, such as "Only in Safari".
        public var scope: String
        /// Whether the profile is on.
        public var enabled: Bool
        /// Its enabled rules, in file order.
        public var rows: [Row]
    }

    /// The groups for `config`: one per profile that has enabled rules, in profile order (Default
    /// first). `appName` turns bundle IDs into app names.
    public static func groups(
        _ config: MagicTouchConfig, appName: (String) -> String = ProfilePresentation.defaultAppName
    ) -> [Group] {
        let rules = config.rules.filter(\.enabled)
        let ordered =
            config.profiles.filter { ProfileEdits.isDefault($0) }
            + config.profiles.filter { !ProfileEdits.isDefault($0) }
        return ordered.compactMap { profile in
            let rows = rules.filter { $0.profileID == profile.id }.map { row($0, zones: config.zones) }
            guard !rows.isEmpty else { return nil }
            return Group(
                id: profile.id, name: profile.name, scope: ProfilePresentation.summary(profile.scope, appName: appName),
                enabled: profile.enabled, rows: rows)
        }
    }

    /// The row for `rule`.
    public static func row(_ rule: Rule, zones: [Zone]) -> Row {
        let place = RulePresentation.zoneName(rule.trigger.zoneID, zones: zones).map { " on \($0)" } ?? ""
        return Row(
            id: rule.id, name: rule.name, gestureSymbol: RulePresentation.symbol(rule.trigger.gesture),
            chip: RulePresentation.triggerChip(rule.trigger, zones: zones),
            trigger: "\(rule.trigger.fingers)-finger \(RulePresentation.gestureNoun(rule.trigger.gesture))\(place)",
            actionSymbol: RulePresentation.symbol(rule.action), action: RulePresentation.actionLabel(rule.action),
            zoneID: rule.trigger.zoneID, dryRun: rule.dryRun)
    }

    /// The sheet as plain text (for copying or printing).
    public static func text(_ groups: [Group]) -> String {
        groups.map { group in
            let header = "\(group.name) — \(group.scope)\(group.enabled ? "" : " (off)")"
            let lines = group.rows.map {
                "  \($0.chip)  →  \($0.action)   (\($0.name))\($0.dryRun ? " [dry run]" : "")"
            }
            return ([header] + lines).joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }
}
