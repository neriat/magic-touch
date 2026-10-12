import ConfigModel
import ConfigStore
import Foundation
import GestureEngine

/// The profile edits of the Profiles screen (docs/07 §5), saved like rule edits: from the file on
/// disk, validated, backed up, with undo.
extension RuleEditorModel {
    /// Adds a profile and returns it.
    @discardableResult
    public func createProfile(name: String? = nil, scope: Profile.Scope = .global(exclude: [])) -> Profile? {
        var created: String?
        let after = perform("New Profile") { snapshot in
            let result = try ProfileEdits.create(name: name, scope: scope, in: snapshot)
            created = result.name
            return result.data
        }
        guard let after, let created else { return nil }
        return after.config.profiles.first { $0.name == created }
    }

    /// Changes a profile and returns it as saved (a rename can change a name-derived ID).
    @discardableResult
    public func updateProfile(_ profileID: UUID, _ change: ProfileChange, actionName: String = "Edit Profile")
        -> Profile?
    {
        let after = perform(actionName) { try ProfileEdits.update(profileID, change, in: $0) }
        guard let profiles = after?.config.profiles else { return nil }
        if let name = change.name?.trimmingCharacters(in: .whitespacesAndNewlines) {
            return profiles.first { $0.name.lowercased() == name.lowercased() }
        }
        return profiles.first { $0.id == profileID }
    }

    /// Deletes a profile; its rules move to another profile or are deleted. Returns whether it
    /// was deleted.
    @discardableResult
    public func deleteProfile(_ profileID: UUID, reassign: ProfileReassignment) -> Bool {
        perform("Delete Profile") { try ProfileEdits.delete(profileID, reassign: reassign, in: $0) } != nil
    }
}

/// Text for profiles on the Profiles screen, the sidebar and the cheat sheet (docs/07 §5).
public enum ProfilePresentation {
    /// The three kinds of scope the scope picker offers.
    public enum ScopeKind: String, CaseIterable, Identifiable, Sendable {
        /// Every app, with an exclude list.
        case global
        /// Only the listed apps.
        case apps
        /// No gestures at all in the listed apps.
        case disableIn

        /// The kind's ID.
        public var id: String { rawValue }

        /// The picker title.
        public var title: String {
            switch self {
            case .global: "Global (every app)"
            case .apps: "Only in these apps"
            case .disableIn: "Disable all gestures in these apps"
            }
        }

        /// The title of the app list for this kind.
        public var appListTitle: String {
            switch self {
            case .global: "Except in"
            case .apps: "Apps"
            case .disableIn: "No gestures in"
            }
        }
    }

    /// The kind of `scope`.
    public static func kind(of scope: Profile.Scope) -> ScopeKind {
        switch scope {
        case .global: .global
        case .apps: .apps
        case .disableIn: .disableIn
        }
    }

    /// The bundle IDs `scope` lists.
    public static func apps(of scope: Profile.Scope) -> [String] {
        switch scope {
        case .global(let exclude): exclude
        case .apps(let include): include
        case .disableIn(let apps): apps
        }
    }

    /// A scope of `kind` with `apps`.
    public static func scope(_ kind: ScopeKind, apps: [String]) -> Profile.Scope {
        switch kind {
        case .global: .global(exclude: apps)
        case .apps: .apps(include: apps)
        case .disableIn: .disableIn(apps: apps)
        }
    }

    /// `scope` with `bundleID` added (once) or removed.
    public static func scope(_ scope: Profile.Scope, adding bundleID: String? = nil, removing removed: String? = nil)
        -> Profile.Scope
    {
        var apps = apps(of: scope)
        if let removed { apps.removeAll { $0 == removed } }
        if let bundleID {
            let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !apps.contains(trimmed) { apps.append(trimmed) }
        }
        return Self.scope(kind(of: scope), apps: apps)
    }

    /// "Global", "Global, except Safari", "Only in Safari and Mail", "No gestures in Zoom".
    public static func summary(_ scope: Profile.Scope, appName: (String) -> String = defaultAppName) -> String {
        let names = ListFormatter.localizedString(byJoining: apps(of: scope).map(appName))
        switch scope {
        case .global(let exclude): return exclude.isEmpty ? "Global" : "Global, except \(names)"
        case .apps(let include): return include.isEmpty ? "Only in: no apps yet" : "Only in \(names)"
        case .disableIn(let apps): return apps.isEmpty ? "No gestures in: no apps yet" : "No gestures in \(names)"
        }
    }

    /// A readable name for a bundle ID without asking the system: its last component
    /// ("com.apple.Safari" → "Safari").
    public static func defaultAppName(_ bundleID: String) -> String {
        bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// How a profile relates to the frontmost app ("Active now", docs/07 §5).
    public enum Activity: Sendable, Hashable {
        /// Its rules run in the frontmost app.
        case active
        /// It turns every gesture off in the frontmost app.
        case blocking
        /// It does not apply to the frontmost app.
        case inactive
        /// It is turned off.
        case off
    }

    /// The activity of `profile` given the profiles that apply to the frontmost app.
    public static func activity(of profile: Profile, in activity: ProfileActivity) -> Activity {
        guard profile.enabled else { return .off }
        if activity.disabledBy == profile.name { return .blocking }
        return activity.active.contains(profile.name) ? .active : .inactive
    }
}
