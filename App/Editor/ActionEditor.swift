import AppKit
import ConfigModel
import RuleEditing
import SwiftUI

/// The action picker, grouped by category, and the fields of the chosen action type
/// (docs/07 §3.2 item 6). Sequences and stepped actions nest editors for their steps.
struct ActionEditor: View {
    @Binding var action: Action
    /// The rule the action belongs to (for "Run now").
    let rule: Rule
    /// How deeply nested this editor is (sequences and stepped actions).
    let depth: Int

    var body: some View {
        Picker(depth == 0 ? "Action" : "Step", selection: kind) {
            ForEach(ActionKind.Category.allCases) { category in
                Section(category.rawValue) {
                    ForEach(category.kinds) { kind in
                        Label(kind.title, systemImage: kind.symbol).tag(Optional(kind))
                    }
                }
            }
            if ActionKind(action) == nil {
                Text("Unsupported (\(action.typeName))").tag(ActionKind?.none)
            }
        }
        .accessibilityIdentifier(depth == 0 ? "actionKind" : "actionKind.\(depth)")
        fields
    }

    private var kind: Binding<ActionKind?> {
        Binding(
            get: { ActionKind(action) },
            set: { kind in
                guard let kind, kind != ActionKind(action) else { return }
                action = kind.defaultAction
            })
    }

    @ViewBuilder private var fields: some View {
        switch action {
        case .none:
            Text("The gesture is recognized and nothing happens — useful to block it.")
                .font(.callout).foregroundStyle(.secondary)
        case .mouseClick(let button, let count, let modifiers):
            Picker(
                "Button",
                selection: Binding(
                    get: { button }, set: { action = .mouseClick(button: $0, count: count, modifiers: modifiers) })
            ) {
                ForEach(MouseButton.allCases, id: \.self) { Text(RulePresentation.title($0.rawValue)).tag($0) }
            }
            Picker(
                "Clicks",
                selection: Binding(
                    get: { count }, set: { action = .mouseClick(button: button, count: $0, modifiers: modifiers) })
            ) {
                Text("Single").tag(1)
                Text("Double").tag(2)
                Text("Triple").tag(3)
            }
            .pickerStyle(.segmented)
            ModifierToggles(
                modifiers: Binding(
                    get: { modifiers }, set: { action = .mouseClick(button: button, count: count, modifiers: $0) }))
        case .keyShortcut(let keyCode, let modifiers, let display):
            ShortcutRecorder(keyCode: keyCode, modifiers: modifiers, display: display) { shortcut in
                action = .keyShortcut(
                    keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, display: shortcut.display)
            }
        case .systemKey(let key, let fine):
            Picker("Key", selection: Binding(get: { key }, set: { action = .systemKey(key: $0, fine: fine) })) {
                ForEach(SystemKey.allCases, id: \.self) { Text(RulePresentation.title($0.rawValue)).tag($0) }
            }
            Toggle("Fine steps (⇧⌥)", isOn: Binding(get: { fine }, set: { action = .systemKey(key: key, fine: $0) }))
        case .adjust(let target, let fine, let invert):
            Picker(
                "Adjust",
                selection: Binding(get: { target }, set: { action = .adjust(target: $0, fine: fine, invert: invert) })
            ) {
                ForEach(AdjustTarget.allCases, id: \.self) { Text(RulePresentation.title($0.rawValue)).tag($0) }
            }
            Toggle(
                "Fine steps",
                isOn: Binding(get: { fine }, set: { action = .adjust(target: target, fine: $0, invert: invert) }))
            Toggle(
                "Invert",
                isOn: Binding(get: { invert }, set: { action = .adjust(target: target, fine: fine, invert: $0) }))
            ContinuousHint(rule: rule)
        case .stepped(let increase, let decrease):
            NestedAction(
                title: "On each step up",
                action: Binding(get: { increase }, set: { action = .stepped(increase: $0, decrease: decrease) }),
                rule: rule, depth: depth)
            NestedAction(
                title: "On each step down",
                action: Binding(get: { decrease }, set: { action = .stepped(increase: increase, decrease: $0) }),
                rule: rule, depth: depth)
            ContinuousHint(rule: rule)
        case .system(let command):
            SystemCommandFields(command: Binding(get: { command }, set: { action = .system(command: $0) }))
        case .openApp(let bundleID, let toggle):
            AppField(bundleID: Binding(get: { bundleID }, set: { action = .openApp(bundleID: $0, toggle: toggle) }))
            Toggle(
                "Hide it when it's already in front",
                isOn: Binding(get: { toggle }, set: { action = .openApp(bundleID: bundleID, toggle: $0) }))
        case .openURL(let url):
            URLField(url: Binding(get: { url }, set: { action = .openURL(url: $0) }))
        case .openFile(let path, let app):
            FileField(path: Binding(get: { path }, set: { action = .openFile(path: $0, withAppBundleID: app) }))
            OptionalAppField(
                bundleID: Binding(get: { app }, set: { action = .openFile(path: path, withAppBundleID: $0) }))
        case .shortcut(let name):
            ShortcutsPicker(name: Binding(get: { name }, set: { action = .shortcut(name: $0) }))
        case .appleScript(let source):
            ScriptEditor(
                title: "AppleScript", source: Binding(get: { source }, set: { action = .appleScript(source: $0) }),
                action: action, rule: rule)
        case .shell(let command, let shell, let timeout):
            ScriptEditor(
                title: "Command",
                source: Binding(
                    get: { command }, set: { action = .shell(command: $0, shell: shell, timeoutSec: timeout) }),
                action: action, rule: rule)
            Picker(
                "Shell",
                selection: Binding(
                    get: { shell }, set: { action = .shell(command: command, shell: $0, timeoutSec: timeout) })
            ) {
                ForEach(Array(Set(["/bin/zsh", "/bin/bash", "/bin/sh", shell])).sorted(), id: \.self) {
                    Text($0).tag($0)
                }
            }
            Stepper(
                value: Binding(
                    get: { timeout }, set: { action = .shell(command: command, shell: shell, timeoutSec: $0) }),
                in: 1...300
            ) {
                LabeledContent("Timeout", value: "\(timeout) s")
            }
        case .window(let command):
            Picker("Window", selection: Binding(get: { command }, set: { action = .window(command: $0) })) {
                ForEach(WindowCommand.allCases, id: \.self) { Text(RulePresentation.title($0.rawValue)).tag($0) }
            }
        case .sequence(let steps, let delayMs):
            SequenceEditor(
                steps: Binding(get: { steps }, set: { action = .sequence(steps: $0, delayMs: delayMs) }), rule: rule,
                depth: depth)
            Stepper(
                value: Binding(get: { delayMs }, set: { action = .sequence(steps: steps, delayMs: $0) }), in: 0...2000,
                step: 10
            ) {
                LabeledContent("Delay between steps", value: "\(delayMs) ms")
            }
        case .unsupported:
            Text("This action needs a newer Magic Touch. It is kept as it is in config.json.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// A nested action editor (stepped actions and sequence steps), type-erased for recursion.
struct NestedAction: View {
    let title: LocalizedStringKey
    @Binding var action: Action
    let rule: Rule
    let depth: Int

    var body: some View {
        DisclosureGroup {
            AnyView(ActionEditor(action: $action, rule: rule, depth: depth + 1))
        } label: {
            Label {
                Text(title).badge(Text(RulePresentation.actionLabel(action)))
            } icon: {
                Image(systemName: RulePresentation.symbol(action))
            }
        }
    }
}

/// Command, Option, Control, Shift and Fn toggles.
struct ModifierToggles: View {
    @Binding var modifiers: [Modifier]

    var body: some View {
        LabeledContent("Modifiers") {
            HStack {
                ForEach(Modifier.displayOrder, id: \.self) { modifier in
                    Toggle(
                        modifier.symbol.trimmingCharacters(in: .whitespaces),
                        isOn: Binding(
                            get: { modifiers.contains(modifier) },
                            set: { on in
                                var set = Set(modifiers)
                                if on { set.insert(modifier) } else { set.remove(modifier) }
                                modifiers = Modifier.displayOrder.filter { set.contains($0) }
                            })
                    )
                    .toggleStyle(.button)
                    .accessibilityLabel(Text(RulePresentation.title(modifier.rawValue)))
                }
            }
        }
    }
}

/// Mission Control, Spaces, screenshots and the other system commands.
struct SystemCommandFields: View {
    @Binding var command: SystemCommand
    private let simple: [SystemCommand] = [
        .missionControl, .appExpose, .showDesktop, .launchpad, .notificationCenter, .spotlight, .nextSpace,
        .previousSpace, .lockScreen, .sleepDisplay, .dictation, .siri, .forceQuitDialog,
    ]

    var body: some View {
        Picker("Command", selection: Binding(get: { kindName }, set: { set($0) })) {
            ForEach(simple, id: \.name) { Text(RulePresentation.systemCommandTitle($0)).tag($0.name) }
            Divider()
            Text("Switch to Space…").tag("switchToSpace")
            Text("Screenshot…").tag("screenshot")
        }
        .accessibilityIdentifier("systemCommand")
        if case .switchToSpace(let space) = command {
            Stepper(value: Binding(get: { space }, set: { command = .switchToSpace($0) }), in: 1...9) {
                LabeledContent("Space", value: "\(space)")
            }
        }
        if case .screenshot(let kind) = command {
            Picker("Kind", selection: Binding(get: { kind }, set: { command = .screenshot($0) })) {
                ForEach(SystemCommand.ScreenshotKind.allCases, id: \.self) {
                    Text(RulePresentation.title($0.rawValue)).tag($0)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var kindName: String { command.name }

    private func set(_ name: String) {
        switch name {
        case "switchToSpace": command = .switchToSpace(1)
        case "screenshot": command = .screenshot(.interactive)
        default: command = simple.first { $0.name == name } ?? command
        }
    }
}

/// A note for continuous actions on a discrete gesture (docs/06 §3).
struct ContinuousHint: View {
    let rule: Rule

    var body: some View {
        let continuous: Bool =
            switch rule.trigger.gesture {
            case .slide: true
            case .pinch(_, let continuous), .rotate(_, let continuous): continuous
            default: false
            }
        if !continuous {
            Label(
                "Adjust and stepped actions step with a slide or a continuous pinch or rotate.",
                systemImage: "info.circle"
            )
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}

#Preview("Actions") {
    @Previewable @State var action: Action = .sequence(
        steps: [.keyShortcut(keyCode: 8, modifiers: [.cmd], display: "⌘C"), .system(command: .missionControl)],
        delayMs: 50)
    Form {
        Section("Action") { ActionEditor(action: $action, rule: PreviewData.rule("Say Hello"), depth: 0) }
    }
    .formStyle(.grouped)
    .environment(PreviewData.context())
    .frame(width: 480, height: 600)
}
