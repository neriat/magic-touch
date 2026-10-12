import AppKit
import ConfigModel
import GestureEngine
import RuleEditing
import SwiftUI

/// The profile list of the Profiles screen (docs/07 §5): each profile with its switch, its
/// scope and whether it applies to the app in front right now.
struct ProfilesListView: View {
    @Environment(EditorContext.self) private var context
    @State private var deleting: Profile?

    var body: some View {
        @Bindable var context = context
        let activity = context.profileActivity
        List(selection: $context.selectedProfileID) {
            ForEach(context.profiles) { profile in
                ProfileRow(profile: profile, activity: ProfilePresentation.activity(of: profile, in: activity))
                    .tag(profile.id)
                    .contextMenu {
                        Button("Show Rules") { context.sidebar = .profile(profile.id) }
                        if !ProfileEdits.isDefault(profile) {
                            Button("Delete…", role: .destructive) { deleting = profile }
                        }
                    }
            }
        }
        .safeAreaInset(edge: .top) { ActiveNowBanner(activity: activity) }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    context.addProfile()
                } label: {
                    Label("New Profile", systemImage: "plus")
                }
                .help("New Profile (⌥⌘N)")
                .accessibilityIdentifier("addProfile")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
            .disabled(context.snapshot == nil)
        }
        .onDeleteCommand {
            if let profile = context.profiles.first(where: { $0.id == context.selectedProfileID }),
                !ProfileEdits.isDefault(profile)
            {
                deleting = profile
            }
        }
        .sheet(item: $deleting) { profile in
            DeleteProfileSheet(profile: profile) { deleting = nil }
        }
        .navigationTitle("Profiles")
    }
}

/// "Active now in Safari: Safari, Default".
private struct ActiveNowBanner: View {
    let activity: ProfileActivity

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: activity.disabledBy == nil ? "dot.radiowaves.left.and.right" : "nosign")
                .foregroundStyle(activity.disabledBy == nil ? .green : .orange)
                .accessibilityHidden(true)
            if let app = activity.app {
                Text("Active now in \(AppNames.name(app)): \(activity.summary)")
            } else {
                Text("Active now: \(activity.summary)")
            }
        }
        .font(.callout)
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.bar)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activeNow")
    }
}

/// One profile in the list.
private struct ProfileRow: View {
    let profile: Profile
    let activity: ProfilePresentation.Activity
    @Environment(EditorContext.self) private var context

    var body: some View {
        HStack(spacing: 8) {
            Toggle(
                "Enabled",
                isOn: Binding(
                    get: { profile.enabled },
                    set: { context.model.updateProfile(profile.id, ProfileChange(enabled: $0)) })
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                HStack(spacing: 3) {
                    ScopeIcons(scope: profile.scope)
                    Text(ProfilePresentation.summary(profile.scope, appName: AppNames.name))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            ActivityBadge(activity: activity)
        }
        .badge(context.snapshot.map { ProfileEdits.rules(in: profile.id, snapshot: $0).count } ?? 0)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profileRow-\(profile.name)")
    }
}

/// 🌐 for global scopes, else up to three app icons.
struct ScopeIcons: View {
    let scope: Profile.Scope

    var body: some View {
        let apps = ProfilePresentation.apps(of: scope)
        switch scope {
        case .global:
            Image(systemName: "globe").accessibilityHidden(true)
        case .apps, .disableIn:
            if case .disableIn = scope { Image(systemName: "nosign").accessibilityHidden(true) }
            ForEach(apps.prefix(3), id: \.self) { app in
                AppIcon(bundleID: app, size: 14)
            }
        }
    }
}

/// "Active", "Blocking" or nothing.
private struct ActivityBadge: View {
    let activity: ProfilePresentation.Activity

    var body: some View {
        switch activity {
        case .active:
            Text("Active").font(.caption2.weight(.semibold)).foregroundStyle(.green)
        case .blocking:
            Text("Blocking").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
        case .inactive, .off:
            EmptyView()
        }
    }
}

/// Deleting a profile: where its rules go (docs/07 §5).
struct DeleteProfileSheet: View {
    let profile: Profile
    let done: () -> Void
    @Environment(EditorContext.self) private var context
    @State private var target: UUID?
    @State private var deletesRules = false

    var body: some View {
        let rules = context.snapshot.map { ProfileEdits.rules(in: profile.id, snapshot: $0) } ?? []
        let others = context.profiles.filter { $0.id != profile.id }
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete \"\(profile.name)\"?").font(.title2)
            if rules.isEmpty {
                Text("It has no rules.").foregroundStyle(.secondary)
            } else {
                Text("Its rules: \(rules.map(\.name).joined(separator: ", "))").lineLimit(4)
                Picker("Its rules", selection: $deletesRules) {
                    Text("Move them to another profile").tag(false)
                    Text("Delete them too").tag(true)
                }
                .pickerStyle(.radioGroup)
                if !deletesRules {
                    Picker("Move to", selection: $target) {
                        ForEach(others) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .accessibilityIdentifier("moveRulesTo")
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done() }
                    .keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) {
                    let destination = target ?? others.first?.id
                    let reassign: ProfileReassignment =
                        rules.isEmpty
                        ? .refuse : deletesRules ? .deleteRules : destination.map { .profile($0) } ?? .refuse
                    if context.model.deleteProfile(profile.id, reassign: reassign) { context.selectedProfileID = nil }
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("confirmDeleteProfile")
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { target = others.first { ProfileEdits.isDefault($0) }?.id ?? others.first?.id }
    }
}

/// App names and icons by bundle ID, from Launch Services.
enum AppNames {
    @MainActor private static var cache: [String: String] = [:]

    /// The app's display name, or the bundle ID's last part when it isn't installed.
    @MainActor
    static func name(_ bundleID: String) -> String {
        if let cached = cache[bundleID] { return cached }
        let name =
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? ProfilePresentation.defaultAppName(bundleID)
        cache[bundleID] = name
        return name
    }
}

/// An app's icon (a generic one when it isn't installed).
struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 18

    var body: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

#Preview("Profiles list") {
    ProfilesListView()
        .environment(PreviewData.context())
        .frame(width: 320, height: 420)
}
