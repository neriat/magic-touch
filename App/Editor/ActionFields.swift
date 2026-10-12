import AppKit
import ConfigModel
import ConfigStore
import RuleEditing
import SwiftUI
import UniformTypeIdentifiers

/// The keyboard shortcut recorder (docs/07 §3.2): click, then press the shortcut. The
/// readable `keys` text can be typed instead (the keyboard-only path).
struct ShortcutRecorder: View {
    let keyCode: UInt16
    let modifiers: [Modifier]
    let display: String
    let onChange: (KeyShortcut) -> Void

    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        LabeledContent("Shortcut") {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Type a shortcut…" : (display.isEmpty ? "Key \(keyCode)" : display))
                    .monospaced()
                    .frame(minWidth: 120)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            .accessibilityLabel(Text(recording ? "Recording shortcut" : "Shortcut \(display)"))
            .accessibilityHint(Text("Click, then press the keys"))
            .accessibilityIdentifier("shortcutRecorder")
        }
        CommitTextField("Keys", text: keysText, identifier: "shortcutKeys", prompt: Text("cmd+shift+t"))
        if let message {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }

    private var keysText: Binding<String> {
        Binding(
            get: { KeyShortcutParser.keysString(keyCode: keyCode, modifiers: modifiers) ?? "" },
            set: { text in
                do throws(KeyShortcutParser.ParseError) {
                    onChange(try KeyShortcutParser.parse(text))
                    message = nil
                } catch {
                    message = error.description
                }
            })
    }

    private func start() {
        recording = true
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 && event.modifierFlags.isDisjoint(with: .deviceIndependentFlagsMask) {
                stop()
                return nil
            }
            if let shortcut = ShortcutRecording.shortcut(keyCode: event.keyCode, flags: event.modifierFlags.rawValue) {
                onChange(shortcut)
                message = nil
            } else {
                message = String(localized: "That key can't be used in a shortcut.")
            }
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// An app by bundle ID, with a picker of running and installed apps.
struct AppField: View {
    @Binding var bundleID: String
    @State private var picking = false

    var body: some View {
        LabeledContent("App") {
            HStack {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text(FileManager.default.displayName(atPath: url.path))
                } else {
                    Text(bundleID.isEmpty ? "None" : "Not installed").foregroundStyle(.secondary)
                }
                Button("Choose…") { picking = true }
                    .accessibilityIdentifier("chooseApp")
            }
        }
        .sheet(isPresented: $picking) {
            AppPickerSheet { picked in
                if let picked { bundleID = picked }
                picking = false
            }
        }
        CommitTextField("Bundle ID", text: $bundleID, identifier: "bundleID", prompt: Text("com.apple.Terminal"))
    }
}

/// An optional app (open a file with a specific app).
struct OptionalAppField: View {
    @Binding var bundleID: String?

    var body: some View {
        Toggle(
            "Open with a specific app",
            isOn: Binding(
                get: { bundleID != nil }, set: { bundleID = $0 ? (bundleID ?? "com.apple.TextEdit") : nil }))
        if let current = bundleID {
            AppField(bundleID: Binding(get: { current }, set: { bundleID = $0 }))
        }
    }
}

/// A URL, saved only when it is valid.
struct URLField: View {
    @Binding var url: URL
    @State private var invalid = false

    var body: some View {
        CommitTextField(
            "URL",
            text: Binding(
                get: { url.absoluteString },
                set: { text in
                    let trimmed = text.trimmingCharacters(in: .whitespaces)
                    if let parsed = URL(string: trimmed), parsed.scheme != nil {
                        invalid = false
                        url = parsed
                    } else {
                        invalid = true
                    }
                }), identifier: "url", prompt: Text("https://example.com"))
        if invalid {
            Text("Enter a full URL, such as https://example.com or raycast://…").font(.callout).foregroundStyle(.red)
        }
    }
}

/// A file or folder path with a Choose… panel.
struct FileField: View {
    @Binding var path: String

    var body: some View {
        HStack {
            CommitTextField("Path", text: $path, identifier: "filePath", prompt: Text("~/Downloads"))
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = true
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    path = (url.path as NSString).abbreviatingWithTildeInPath
                }
            }
        }
    }
}

/// A Shortcuts shortcut, picked from `shortcuts list` or typed.
struct ShortcutsPicker: View {
    @Binding var name: String
    @State private var names: [String] = []

    var body: some View {
        HStack {
            CommitTextField("Shortcut", text: $name, identifier: "shortcutName", prompt: Text("Shortcut name"))
            Menu {
                if names.isEmpty { Text("No shortcuts found") }
                ForEach(names, id: \.self) { item in Button(item) { name = item } }
            } label: {
                Image(systemName: "square.2.layers.3d")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(Text("Choose a shortcut"))
        }
        .task { names = await Self.loadNames() }
    }

    /// The names `shortcuts list` prints.
    nonisolated static func loadNames() async -> [String] {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return []
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(bytes: data, encoding: .utf8) ?? ""
            return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }.sorted()
        }.value
    }
}
