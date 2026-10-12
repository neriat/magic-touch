import ActionKit
import AppKit
import ConfigModel
import ConfigStore
import GestureEngine
import MagicTouchRuntime
import Observation
import RuleEditing
import SwiftUI
import SystemIntegration

/// What the sidebar shows (docs/07 §3).
enum SidebarItem: Hashable {
    /// Every rule, grouped by profile.
    case allRules
    /// The rules of one profile.
    case profile(UUID)
    /// The Zones screen (docs/07 §4).
    case zones
    /// The Profiles screen (docs/07 §5).
    case profiles
    /// Settings (docs/07 §6).
    case settings
    /// Permissions (docs/07 §7), a pane of Settings.
    case permissions
}

/// The panes of Settings (docs/07 §6, §7).
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, feedback, gestures, devices, systemGestures, permissions, advanced

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .feedback: "Feedback"
        case .gestures: "Gestures"
        case .devices: "Devices"
        case .systemGestures: "System Gestures"
        case .permissions: "Permissions"
        case .advanced: "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .feedback: "bell.badge"
        case .gestures: "hand.draw"
        case .devices: "rectangle.and.hand.point.up.left"
        case .systemGestures: "macwindow.and.cursorarrow"
        case .permissions: "lock.shield"
        case .advanced: "wrench.and.screwdriver"
        }
    }
}

/// The rule editor window's state: the editing model plus what comes from the running app
/// (fired rules, conflicts with the built-in gestures, test results, "Run action now").
@MainActor
@Observable
final class EditorContext {
    /// The edits and the file.
    let model: RuleEditorModel
    /// The running app (`nil` in previews).
    @ObservationIgnored let runtime: MagicTouchRuntime?

    /// The search text.
    var search = ""
    /// The sidebar selection.
    var sidebar: SidebarItem? = .allRules
    /// Rules that fired in the last second (the ⚡ badge).
    private(set) var firedRecently: Set<UUID> = []
    /// The last "Test this rule" result per rule.
    var testResults: [UUID: RuleTestOutcome] = [:]
    /// Rules being tested now.
    private(set) var testing: Set<UUID> = []
    /// The last "Run now" result per rule.
    var runResults: [UUID: String] = [:]

    /// The profile selected on the Profiles screen.
    var selectedProfileID: UUID?
    /// The Settings pane shown.
    var settingsPane: SettingsPane = .general
    /// The frontmost app other than Magic Touch ("Active now" on the Profiles screen).
    private(set) var otherApp: String?
    /// The file being imported, waiting for the review sheet (docs/06 §5).
    var pendingImport: PendingImport?
    /// Shows the Gesture Cheat Sheet.
    var showsCheatSheet = false

    @ObservationIgnored private var flashTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var conflictCache: (data: Data, conflicts: [Conflict])?
    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?

    init(model: RuleEditorModel, runtime: MagicTouchRuntime?) {
        self.model = model
        self.runtime = runtime
        model.systemGestures = { [weak runtime] in runtime?.systemGestures ?? SystemGestureReader.read() }
        followOtherApps()
    }

    /// Remembers the last app other than Magic Touch that became frontmost, so the Profiles
    /// screen can say which profiles apply there while the editor itself is in front.
    private func followOtherApps() {
        let me = Bundle.main.bundleIdentifier
        let current = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        otherApp = current == me ? nil : current
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let bundleID, bundleID != me else { return }
                self?.otherApp = bundleID
            }
        }
    }

    /// The profiles that apply to ``otherApp``, resolved like the engine does (docs/04 §8).
    var profileActivity: ProfileActivity {
        guard let config = snapshot?.config else { return ProfileActivity(app: otherApp, active: []) }
        return CompiledRuleSet(config: config).profileActivity(frontmost: otherApp)
    }

    /// Shows the Profiles screen with `profileID` selected.
    func showProfiles(selecting profileID: UUID?) {
        sidebar = .profiles
        if let profileID { selectedProfileID = profileID }
    }

    /// Shows Settings at `pane`.
    func showSettings(_ pane: SettingsPane = .general) {
        settingsPane = pane
        sidebar = pane == .permissions ? .permissions : .settings
    }

    /// Adds a profile and selects it (File ▸ New Profile).
    func addProfile() {
        if let profile = model.createProfile() { showProfiles(selecting: profile.id) }
    }

    /// The current file, if it can be edited.
    var snapshot: EditorSnapshot? { model.snapshot }

    /// The conflicts of the file (docs/04 §9), against the built-in gestures that are on.
    var conflicts: [Conflict] {
        guard let snapshot else { return [] }
        if let cache = conflictCache, cache.data == snapshot.data { return cache.conflicts }
        let conflicts = ConflictAnalyzer.analyze(snapshot.config, systemGestures: runtime?.systemGestures ?? [])
        conflictCache = (snapshot.data, conflicts)
        return conflicts
    }

    /// The rules with a conflict badge.
    var flaggedRules: Set<UUID> { ConflictItem.flaggedRules(conflicts) }

    /// Whether Magic Touch is on (the toolbar switch).
    var isEnabled: Bool {
        get { runtime?.isEnabled ?? true }
        set { runtime?.setEnabled(newValue) }
    }

    /// The menu's dry run (the toolbar switch).
    var isDryRun: Bool {
        get { runtime?.menuDryRun ?? false }
        set { runtime?.setDryRun(newValue) }
    }

    /// Marks a rule as fired for a second (docs/07 §3.1).
    func fired(_ ruleID: UUID) {
        firedRecently.insert(ruleID)
        flashTasks[ruleID]?.cancel()
        flashTasks[ruleID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.firedRecently.remove(ruleID)
        }
    }

    /// Runs "Test this rule" (docs/07 §3.2): the rule's gesture through the engine, dry run.
    func test(_ ruleID: UUID) async {
        guard let snapshot, !testing.contains(ruleID) else { return }
        testing.insert(ruleID)
        defer { testing.remove(ruleID) }
        testResults[ruleID] = await RuleTester.test(ruleID: ruleID, in: snapshot)
    }

    /// Runs an action once, now ("Run action now", and "Run now" for scripts).
    func run(_ action: Action, for rule: Rule) async {
        guard let runtime else {
            runResults[rule.id] = "Not available in previews"
            return
        }
        let context = ActionContext(
            ruleName: rule.name, fingers: rule.trigger.fingers, gesture: rule.trigger.gesture.typeName)
        let report = await runtime.dispatcher.run(action, context: context)
        var lines = [report.result.summary]
        if let output = report.output, !output.isEmpty { lines.append(output) }
        runResults[rule.id] = lines.joined(separator: "\n")
        runtime.activity.write("EDITOR", "Ran \"\(rule.name)\" from the editor → \(report.result.summary)")
    }

    /// Runs a conflict fix.
    func apply(_ fix: ConflictItem.Fix) {
        switch fix {
        case .disableRule(let id, _): model.setEnabled(false, ruleIDs: [id])
        case .openTrackpadSettings: PermissionCenter.openTrackpadSettings()
        }
    }

    // MARK: Zones

    /// The zone selected on the Zones screen.
    var selectedZoneID: UUID?
    /// Shows the 10% grid on the zone canvas.
    var showsZoneGrid = true
    /// Snaps zone edges to the 5% grid and to other zones while drawing.
    var snapsZones = true

    /// The zones of the file: declared ones and the presets rules name.
    var zones: [Zone] { snapshot?.config.zones ?? [] }

    /// Width ÷ height of the trackpad: the built-in one's, else the first one's, else 16:10.
    var padAspectRatio: Double {
        let devices = runtime?.touchSource?.devices ?? []
        let device = devices.first(where: \.isBuiltIn) ?? devices.first
        return PadShape.aspectRatio(surfaceSizeMM: device?.surfaceSizeMM)
    }

    /// Shows the Zones screen with `zoneID` selected ("Edit Zones…").
    func showZones(selecting zoneID: UUID?) {
        sidebar = .zones
        if let zoneID { selectedZoneID = zoneID }
    }

    /// Shows the rules list with `ruleIDs` selected ("Used by N rules →").
    func showRules(_ ruleIDs: [UUID]) {
        sidebar = .allRules
        search = ""
        model.selection = Set(ruleIDs.map { .rule($0) })
    }

    /// Adds a zone with the default rectangle and selects it (+ Add, File ▸ New Zone).
    func addZone() {
        if let zone = model.createZone(rect: ZoneEdits.defaultRect) {
            showZones(selecting: zone.id)
        }
    }

    /// The rows the list shows: filtered by the sidebar and the search text.
    func visibleEntries() -> [RuleEntry] {
        guard let snapshot else { return [] }
        var entries = snapshot.entries
        if case .profile(let id)? = sidebar { entries = entries.filter { $0.profileID == id } }
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return entries }
        let zones = snapshot.config.zones
        return entries.filter { entry in
            var haystack = entry.name
            if let rule = entry.rule {
                haystack += " " + RulePresentation.triggerChip(rule.trigger, zones: zones)
                haystack += " " + RulePresentation.actionLabel(rule.action)
                haystack += " " + RulePresentation.gestureNoun(rule.trigger.gesture)
            }
            return haystack.lowercased().contains(query)
        }
    }

    /// The profiles in file order (Default first).
    var profiles: [Profile] { snapshot?.config.profiles ?? [] }
}

extension EditorContext {
    /// How many required permissions are missing (the sidebar badge): Accessibility.
    var missingPermissions: Int {
        guard let runtime else { return 0 }
        return runtime.permissions.isAccessibilityGranted ? 0 : 1
    }

    /// The settings of the file (defaults when it can't be read).
    var settings: ConfigModel.Settings { snapshot?.config.settings ?? ConfigModel.Settings() }

    /// A binding to one setting that saves when it changes (docs/07 §6).
    func setting<Value: Equatable>(
        _ keyPath: WritableKeyPath<ConfigModel.Settings, Value>, _ actionName: String = "Change Setting"
    )
        -> Binding<Value>
    {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in
                guard value != self.settings[keyPath: keyPath] else { return }
                self.model.updateSettings(actionName) { $0[keyPath: keyPath] = value }
            })
    }
}

extension FocusedValues {
    /// The editor of the focused main window, for the menu commands (docs/07 §9.2).
    @Entry var editorContext: EditorContext?
}
