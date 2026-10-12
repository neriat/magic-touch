import AppKit
import ConfigModel
import RuleEditing
import SwiftUI
import UniformTypeIdentifiers

/// A monospaced script editor with Run now and the output (docs/07 §3.2). The text is saved
/// when the editor loses focus, or a moment after typing stops.
struct ScriptEditor: View {
    @Environment(EditorContext.self) private var context
    let title: LocalizedStringKey
    @Binding var source: String
    /// The action as it is now (Run now runs it with the text being typed).
    let action: Action
    let rule: Rule

    @State private var text = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var running = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .frame(minHeight: 90, maxHeight: 220)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(.background.secondary, in: .rect(cornerRadius: 6))
                .focused($focused)
                .accessibilityLabel(Text(title))
                .accessibilityIdentifier("scriptSource")
            HStack {
                Button {
                    save()
                    running = true
                    Task {
                        await context.run(withText(action), for: rule)
                        running = false
                    }
                } label: {
                    Label("Run Now", systemImage: "play.fill")
                }
                .disabled(running)
                if running { ProgressView().controlSize(.small) }
            }
            if let output = context.runResults[rule.id] {
                Text(output)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
            }
        }
        .onAppear { text = source }
        .onChange(of: source) { _, new in if !focused { text = new } }
        .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
        .onChange(of: text) { _, _ in scheduleSave() }
        .onDisappear { save() }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func save() {
        saveTask?.cancel()
        if text != source { source = text }
    }

    private func withText(_ action: Action) -> Action {
        switch action {
        case .appleScript: .appleScript(source: text)
        case .shell(_, let shell, let timeout): .shell(command: text, shell: shell, timeoutSec: timeout)
        default: action
        }
    }
}

/// The steps of a sequence: reorder, remove, add (docs/07 §3.2).
struct SequenceEditor: View {
    @Binding var steps: [Action]
    let rule: Rule
    let depth: Int

    var body: some View {
        ForEach(steps.indices, id: \.self) { index in
            HStack(alignment: .top) {
                NestedAction(
                    title: "Step \(index + 1)",
                    action: Binding(get: { steps[safe: index] ?? .none }, set: { steps[index] = $0 }), rule: rule,
                    depth: depth)
                ControlGroup {
                    Button("Move Up", systemImage: "chevron.up") { steps.swapAt(index, index - 1) }
                        .disabled(index == 0)
                    Button("Move Down", systemImage: "chevron.down") { steps.swapAt(index, index + 1) }
                        .disabled(index == steps.count - 1)
                    Button("Remove", systemImage: "minus") { steps.remove(at: index) }
                        .disabled(steps.count == 1)
                }
                .labelStyle(.iconOnly)
                .fixedSize()
            }
        }
        Button("Add Step", systemImage: "plus") {
            steps.append(.keyShortcut(keyCode: 9, modifiers: [.cmd], display: "⌘V"))
        }
        .disabled(steps.count >= 20)
    }
}

/// A searchable list of running and installed apps, plus an Open panel.
struct AppPickerSheet: View {
    let done: (String?) -> Void
    @State private var apps: [AppInfo] = []
    @State private var search = ""
    @State private var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            List(filtered, selection: $selection) { app in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                        .resizable()
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(app.name)
                    if app.running {
                        Text("Running").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .tag(app.bundleID)
            }
            .searchable(text: $search, placement: .toolbar, prompt: Text("Search apps"))
            .overlay { if apps.isEmpty { ProgressView() } }
            HStack {
                Button("Other…") { chooseFile() }
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Choose") { done(selection) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
            .padding()
        }
        .frame(width: 520, height: 460)
        .task { apps = await AppInfo.load() }
    }

    private var filtered: [AppInfo] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return apps }
        return apps.filter { $0.name.lowercased().contains(query) || $0.bundleID.lowercased().contains(query) }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            done(id)
        }
    }
}

/// An app for the picker.
struct AppInfo: Identifiable, Hashable, Sendable {
    var name: String
    var bundleID: String
    var path: String
    var running: Bool
    var id: String { bundleID }

    /// Running apps first, then the apps in the usual folders, by name.
    static func load() async -> [AppInfo] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app -> AppInfo? in
                guard let id = app.bundleIdentifier, let url = app.bundleURL else { return nil }
                return AppInfo(name: app.localizedName ?? id, bundleID: id, path: url.path, running: true)
            }
        let installed = await Task.detached { scanInstalled() }.value
        var seen = Set(running.map(\.bundleID))
        let others = installed.filter { seen.insert($0.bundleID).inserted }
        return running.sorted { $0.name < $1.name } + others.sorted { $0.name < $1.name }
    }

    nonisolated private static func scanInstalled() -> [AppInfo] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = [
            "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
            "\(home)/Applications",
        ]
        var apps: [AppInfo] = []
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            for name in names where name.hasSuffix(".app") {
                let path = "\(folder)/\(name)"
                guard let id = Bundle(path: path)?.bundleIdentifier else { continue }
                apps.append(AppInfo(name: String(name.dropLast(4)), bundleID: id, path: path, running: false))
            }
        }
        return apps
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

#Preview("Script") {
    @Previewable @State var source = "say hello"
    Form {
        ScriptEditor(
            title: "Command", source: $source, action: .shell(command: source, shell: "/bin/zsh", timeoutSec: 10),
            rule: PreviewData.rule("Say Hello"))
    }
    .formStyle(.grouped)
    .environment(PreviewData.context())
    .frame(width: 480, height: 360)
}

#Preview("App picker") {
    AppPickerSheet { _ in }
}
