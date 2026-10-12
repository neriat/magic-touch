import AppKit
import ConfigModel
import RuleEditing
import SwiftUI

/// The detail column of the Profiles screen (docs/07 §5): name, switch, scope and its app list.
struct ProfileDetailView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        if let profile = context.profiles.first(where: { $0.id == context.selectedProfileID }) {
            ProfileEditor(profile: profile)
                .id(profile.id)
        } else {
            ContentUnavailableView(
                "No Profile Selected", systemImage: "person.2.crop.square.stack",
                description: Text("Profiles group rules by app. Select one, or press ⌥⌘N for a new one."))
        }
    }
}

/// The editor for one profile.
private struct ProfileEditor: View {
    let profile: Profile
    @Environment(EditorContext.self) private var context
    @State private var picking = false
    @State private var newBundleID = ""
    @State private var deleting = false

    var body: some View {
        let isDefault = ProfileEdits.isDefault(profile)
        let activity = ProfilePresentation.activity(of: profile, in: context.profileActivity)
        Form {
            Section {
                CommitTextField(
                    "Name",
                    text: Binding(
                        get: { profile.name },
                        set: { name in
                            if let renamed = context.model.updateProfile(
                                profile.id, ProfileChange(name: name), actionName: "Rename Profile")
                            {
                                context.selectedProfileID = renamed.id
                            }
                        }), identifier: "profileName"
                )
                .disabled(isDefault)
                if isDefault {
                    Text("Rules without a profile belong to Default, so it keeps its name.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Enabled", isOn: change(\.enabled) { ProfileChange(enabled: $0) })
                    .accessibilityIdentifier("profileEnabled")
                LabeledContent("Active now") {
                    Text(activityText(activity)).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker(
                    "Applies",
                    selection: Binding(
                        get: { ProfilePresentation.kind(of: profile.scope) },
                        set: { kind in
                            let apps = ProfilePresentation.apps(of: profile.scope)
                            save(ProfilePresentation.scope(kind, apps: apps), actionName: "Change Scope")
                        })
                ) {
                    ForEach(ProfilePresentation.ScopeKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .accessibilityIdentifier("profileScope")
            } footer: {
                Text(scopeHelp(ProfilePresentation.kind(of: profile.scope)))
            }
            appList
            Section {
                let ruleIDs = context.snapshot.map { ProfileEdits.rules(in: profile.id, snapshot: $0) } ?? []
                Button("\(ruleIDs.count) rule(s) in this profile →") { context.sidebar = .profile(profile.id) }
                    .buttonStyle(.link)
                if !isDefault {
                    Button("Delete Profile…", role: .destructive) { deleting = true }
                        .accessibilityIdentifier("deleteProfile")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(profile.name)
        .sheet(isPresented: $picking) {
            AppPickerSheet { picked in
                if let picked { save(ProfilePresentation.scope(profile.scope, adding: picked), actionName: "Add App") }
                picking = false
            }
        }
        .sheet(isPresented: $deleting) {
            DeleteProfileSheet(profile: profile) { deleting = false }
        }
    }

    private var appList: some View {
        let kind = ProfilePresentation.kind(of: profile.scope)
        let apps = ProfilePresentation.apps(of: profile.scope)
        return Section(kind.appListTitle) {
            if apps.isEmpty {
                Text(kind == .global ? "No exceptions." : "No apps yet.").foregroundStyle(.secondary)
            }
            ForEach(apps, id: \.self) { app in
                HStack {
                    AppIcon(bundleID: app)
                    Text(AppNames.name(app))
                    Spacer()
                    Text(app).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Button {
                        save(ProfilePresentation.scope(profile.scope, removing: app), actionName: "Remove App")
                    } label: {
                        Label("Remove", systemImage: "minus.circle")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Remove \(AppNames.name(app))")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profileApp-\(app)")
            }
            HStack {
                Button("Add App…") { picking = true }
                    .accessibilityIdentifier("addProfileApp")
                TextField(
                    "Bundle ID", text: $newBundleID, prompt: Text("or type a bundle ID, such as com.apple.Safari")
                )
                .labelsHidden()
                .onSubmit(addTyped)
                .accessibilityIdentifier("profileBundleID")
                Button("Add", action: addTyped)
                    .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addTyped() {
        let bundleID = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return }
        save(ProfilePresentation.scope(profile.scope, adding: bundleID), actionName: "Add App")
        newBundleID = ""
    }

    private func save(_ scope: Profile.Scope, actionName: String) {
        context.model.updateProfile(profile.id, ProfileChange(scope: scope), actionName: actionName)
    }

    private func change<Value>(_ keyPath: KeyPath<Profile, Value>, _ make: @escaping (Value) -> ProfileChange)
        -> Binding<Value>
    {
        Binding(
            get: { profile[keyPath: keyPath] },
            set: { context.model.updateProfile(profile.id, make($0)) })
    }

    private func activityText(_ activity: ProfilePresentation.Activity) -> String {
        let app = context.otherApp.map(AppNames.name) ?? String(localized: "the frontmost app")
        return switch activity {
        case .active: String(localized: "Its rules run in \(app)")
        case .blocking: String(localized: "It turns every gesture off in \(app)")
        case .inactive: String(localized: "Not in \(app)")
        case .off: String(localized: "Off")
        }
    }

    private func scopeHelp(_ kind: ProfilePresentation.ScopeKind) -> LocalizedStringKey {
        switch kind {
        case .global: "The rules run in every app except the ones listed."
        case .apps: "The rules run only while one of these apps is in front. They win over global rules."
        case .disableIn: "No Magic Touch gesture runs while one of these apps is in front."
        }
    }
}

#Preview("Profile") {
    let context = PreviewData.context()
    context.selectedProfileID = context.profiles.last?.id
    return ProfileDetailView()
        .environment(context)
        .frame(width: 560, height: 620)
}
