import AppKit
import ConfigModel
import RuleEditing
import SwiftUI

/// The main window (docs/07 §3): sidebar, rules list and the rule editor.
struct MainWindow: View {
    @Environment(EditorContext.self) private var context
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?

    var body: some View {
        @Bindable var context = context
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } content: {
            Group {
                switch context.sidebar {
                case .zones: ZonesListView()
                case .profiles: ProfilesListView()
                case .settings, .permissions: SettingsPaneList()
                default:
                    RulesListView()
                        .dropDestination(for: URL.self) { urls, _ in
                            guard let url = urls.first(where: { $0.pathExtension == RuleTransfer.fileExtension })
                            else { return false }
                            context.beginImport(url)
                            return true
                        }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 320)
        } detail: {
            Group {
                switch context.sidebar {
                case .zones: ZoneDetailView()
                case .profiles: ProfileDetailView()
                case .settings, .permissions: SettingsDetailView()
                default: DetailView()
                }
            }
            .navigationSplitViewColumnWidth(min: 420, ideal: 560)
        }
        .searchable(text: $context.search, placement: .toolbar, prompt: Text("Search rules"))
        .toolbar { MainToolbar() }
        .safeAreaInset(edge: .bottom) { ErrorBanner() }
        .navigationTitle("Magic Touch")
        .focusedSceneValue(\.editorContext, context)
        .sheet(item: $context.pendingImport) { pending in
            ImportReviewSheet(pending: pending) { context.pendingImport = nil }
        }
        .sheet(isPresented: $context.showsCheatSheet) {
            CheatSheetView(isSheet: true)
        }
        .onAppear {
            context.model.undoManager = undoManager
            context.model.refresh()
            coordinator?.openWindowAction = openWindow
            WindowPolicy.windowOpened()
        }
        .onDisappear { WindowPolicy.windowClosed() }
        .onChange(of: undoManager) { _, manager in context.model.undoManager = manager }
    }
}

/// The toolbar: the global switch, dry run and New Rule (docs/07 §3).
struct MainToolbar: ToolbarContent {
    @Environment(EditorContext.self) private var context

    var body: some ToolbarContent {
        @Bindable var context = context
        ToolbarItemGroup(placement: .navigation) {
            Toggle(isOn: $context.isEnabled) {
                // The menu-bar hand (docs/07 §0.1), so the switch and the status item look the same
                Label("Enabled", image: context.isEnabled ? "MenuBarIdle" : "MenuBarPaused")
            }
            .toggleStyle(.button)
            .help("Turn Magic Touch on or off")
            .accessibilityIdentifier("globalEnabled")
            Toggle(isOn: $context.isDryRun) {
                Label("Dry Run", systemImage: "testtube.2")
            }
            .toggleStyle(.button)
            .help("Recognize gestures without running their actions")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                context.model.newRule(profileID: context.selectedProfileForNewRule)
            } label: {
                Label("New Rule", systemImage: "plus")
            }
            .help("New Rule (⌘N)")
            .disabled(context.snapshot == nil)
            .accessibilityIdentifier("newRule")
        }
    }
}

extension EditorContext {
    /// The profile a new rule goes into: the sidebar's profile, else Default.
    var selectedProfileForNewRule: UUID? {
        if case .profile(let id)? = sidebar { return id }
        return nil
    }
}

/// The last refused edit or the file error, shown under the window content.
struct ErrorBanner: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        if let message = context.model.fileError ?? context.model.lastError {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if context.model.fileError == nil {
                    Button("Dismiss") { context.model.lastError = nil }
                        .buttonStyle(.borderless)
                } else {
                    Button("Open config.json") { NSWorkspace.shared.open(context.model.store.url) }
                        .buttonStyle(.borderless)
                }
            }
            .padding(10)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
            .padding(10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("editorError")
        }
    }
}

/// The sidebar: all rules and each profile (docs/07 §3).
struct SidebarView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        @Bindable var context = context
        List(selection: $context.sidebar) {
            Section("Library") {
                Label("Rules", image: "mt.hand")
                    .badge(context.snapshot?.entries.count ?? 0)
                    .tag(SidebarItem.allRules)
                Label("Zones", systemImage: "rectangle.split.3x1")
                    .badge(context.zones.count)
                    .tag(SidebarItem.zones)
                    .accessibilityIdentifier("sidebarZones")
                Label("Profiles", systemImage: "person.2.crop.square.stack")
                    .badge(context.profiles.count)
                    .tag(SidebarItem.profiles)
                    .accessibilityIdentifier("sidebarProfiles")
            }
            Section("App") {
                Label("Settings", systemImage: "gearshape")
                    .tag(SidebarItem.settings)
                    .accessibilityIdentifier("sidebarSettings")
                Label("Permissions", systemImage: "lock.shield")
                    .badge(context.missingPermissions)
                    .tag(SidebarItem.permissions)
                    .accessibilityIdentifier("sidebarPermissions")
            }
            Section("Rules by Profile") {
                ForEach(context.profiles) { profile in
                    Label(profile.name, systemImage: ProfileStyle.symbol(profile))
                        .badge(context.snapshot?.entries.filter { $0.profileID == profile.id }.count ?? 0)
                        .tag(SidebarItem.profile(profile.id))
                        .foregroundStyle(profile.enabled ? .primary : .secondary)
                        .dropDestination(for: String.self) { items, _ in
                            context.model.move(Set(items.compactMap(UUID.init(uuidString:))), toProfile: profile.id)
                            return true
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            let invalid = context.snapshot?.loaded.skippedRules.count ?? 0
            if invalid > 0 {
                Label("\(invalid) invalid rule(s)", systemImage: "exclamationmark.octagon")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(8)
            }
        }
    }
}

/// Profile glyphs.
enum ProfileStyle {
    static func symbol(_ profile: Profile) -> String {
        switch profile.scope {
        case .global: "globe"
        case .apps: "app.badge"
        case .disableIn: "nosign"
        }
    }
}

/// The detail column: the editor for one rule, a summary for several, or a hint.
struct DetailView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        let model = context.model
        if let rule = model.selectedRule {
            RuleEditorView(rule: rule)
                .id(rule.id)
        } else if model.selection.count > 1 {
            MultipleSelectionView()
        } else if let entry = invalidSelection {
            InvalidRuleView(entry: entry)
        } else {
            ContentUnavailableView(
                "No Rule Selected", image: "mt.hand",
                description: Text("Select a rule to edit it, or press ⌘N for a new one."))
        }
    }

    private var invalidSelection: RuleEntry? {
        guard context.model.selection.count == 1, case .invalid(let index) = context.model.selection.first else {
            return nil
        }
        return context.snapshot?.entries.first { $0.index == index }
    }
}

#Preview("Main window") {
    MainWindow()
        .environment(PreviewData.context())
        .frame(width: 1100, height: 720)
}
