import AppKit
import ConfigModel
import ConfigStore
import RuleEditing
import SwiftUI
import SystemIntegration

/// Page 1: what Magic Touch does.
struct WelcomePage: View {
    let zones: [Zone]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle(step: .welcome, symbol: "hand.point.up.left")
            Text(
                "Magic Touch lets you add your own trackpad gestures: tap with three fingers for a middle click, "
                    + "slide two fingers along the right edge for volume, swipe in a corner to open an app.")
            TrackpadCanvas(zones: zones.isEmpty ? [Zone.preset(.rightEdge), Zone.preset(.leftEdge)] : zones)
                .frame(maxWidth: 380)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("onboardingCanvas")
            Text(
                "The next pages set up the permissions it needs and the gestures it starts with. "
                    + "You can change everything later in Edit Rules… and Settings."
            )
            .foregroundStyle(.secondary)
        }
    }
}

/// Page 2: Accessibility, polled until it is granted.
struct AccessibilityPage: View {
    let granted: Bool
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle(step: .accessibility, symbol: "accessibility")
            Text(
                "Magic Touch needs Accessibility to click, type, press media keys and move windows for your "
                    + "gestures, and to stop scrolling inside your gesture zones.")
            PermissionBadge(status: granted ? .granted : .missing)
                .font(.headline)
                .accessibilityIdentifier("onboardingAccessibilityStatus")
            if granted {
                Text("All set. Continue when you're ready.")
            } else {
                Text(
                    "1. Click Allow Access and confirm in the dialog, or open System Settings ▸ Privacy & Security "
                        + "▸ Accessibility and turn on Magic Touch.\n2. This page continues by itself once it's on."
                )
                .foregroundStyle(.secondary)
                HStack {
                    Button("Allow Access…") { coordinator?.requestAccessibility() }
                        .disabled(coordinator == nil)
                    Button("Open System Settings") { PermissionCenter.openAccessibilitySettings() }
                }
            }
        }
    }
}

/// Page 3: Input Monitoring (optional).
struct InputMonitoringPage: View {
    let granted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle(step: .inputMonitoring, symbol: "keyboard")
            Text(
                "Optional. With Input Monitoring, Magic Touch can ignore gestures for a moment after you type, so "
                    + "a palm resting on the trackpad doesn't trigger anything. It only notes that a key was pressed, "
                    + "never which one.")
            PermissionBadge(status: granted ? .granted : nil)
            if !granted {
                Text("Turn it on in Settings ▸ Gestures ▸ Typing when you want it, or now:")
                    .foregroundStyle(.secondary)
                Button("Open System Settings") { PermissionCenter.openInputMonitoringSettings() }
            }
        }
    }
}

/// Page 4: the built-in gestures that collide with the Starter Pack.
struct BuiltInGesturesPage: View {
    let system: [SystemGesture]
    let choices: [StarterPackChoice]
    let reread: () -> Void

    var body: some View {
        let clashes = choices.filter { $0.conflict != nil }
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(step: .builtInGestures, symbol: "macwindow.and.cursorarrow")
            if clashes.isEmpty {
                Label(
                    "None of your built-in trackpad gestures collides with the Starter Pack.",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
            } else {
                Text(
                    "These built-in gestures are on and do the same thing as a Starter Pack rule. macOS can't be "
                        + "stopped from running them, so the rules start turned off. To use the rules, turn the "
                        + "built-in gestures off:")
                ForEach(clashes) { choice in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.rule.name).font(.headline)
                        Text(choice.conflict ?? "").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Text(
                "Gestures that are on: "
                    + system.filter(\.enabled).map(\.title).joined(separator: ", ")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            HStack {
                Button("Open Trackpad Settings") { PermissionCenter.openTrackpadSettings() }
                Button("Check Again", action: reread)
            }
        }
    }
}

/// Page 5: which Starter Pack rules to turn on.
struct StarterPackPage: View {
    @Binding var choices: [StarterPackChoice]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle(step: .starterPack, symbol: "checklist")
            Text("Pick the gestures to start with. Rules that collide with a built-in gesture are unchecked.")
            ForEach($choices) { $choice in
                Toggle(isOn: $choice.isChecked) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Image(systemName: RulePresentation.symbol(choice.rule.trigger.gesture))
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(choice.rule.name)
                            Text(RulePresentation.triggerChip(choice.rule.trigger, zones: starterZones))
                                .font(.caption.monospaced())
                                .padding(.horizontal, 5)
                                .background(.quaternary, in: .capsule)
                            Text("→ \(RulePresentation.actionLabel(choice.rule.action))").foregroundStyle(.secondary)
                        }
                        if let conflict = choice.conflict {
                            Text(conflict).font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                .accessibilityIdentifier("starter-\(choice.rule.name)")
            }
        }
    }

    private var starterZones: [Zone] { StarterPack.config().zones }
}

/// Page 6: try a gesture.
struct DonePage: View {
    @Environment(EditorContext.self) private var context
    @State private var appeared = Date()

    var body: some View {
        let fired = context.runtime?.recentTriggers.first { $0.date > appeared }
        VStack(alignment: .leading, spacing: 16) {
            PageTitle(step: .done, symbol: "checkmark.seal")
            Text(
                "Try it: tap the trackpad with three fingers (Middle Click), or slide two fingers up and down "
                    + "along its right edge (Volume Strip).")
            if let fired {
                Label(
                    "\"\(fired.ruleName)\" fired \(fired.dryRun ? "(dry run)" : "")", systemImage: "party.popper.fill"
                )
                .font(.title3)
                .foregroundStyle(.green)
                .accessibilityIdentifier("onboardingFired")
            } else {
                Label("Waiting for a gesture…", systemImage: "hand.tap")
                    .foregroundStyle(.secondary)
            }
            Text(
                "Edit your gestures any time from the menu bar icon ▸ Edit Rules…. Help ▸ Show Onboarding opens this "
                    + "guide again."
            )
            .foregroundStyle(.secondary)
        }
        .onAppear { appeared = Date() }
    }
}

/// A page's icon and title.
private struct PageTitle: View {
    let step: OnboardingStep
    let symbol: String

    var body: some View {
        Label(step.title, systemImage: symbol)
            .font(.largeTitle.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("onboardingTitle")
    }
}

#Preview("Starter Pack page") {
    @Previewable @State var choices = StarterPack.choices(system: [])
    StarterPackPage(choices: $choices)
        .padding()
        .frame(width: 600)
}

#Preview("Built-in gestures page") {
    let lookUp = SystemGesture(
        id: "TrackpadThreeFingerTapGesture", title: "Look up & data detectors", enabled: true, fingers: 3,
        kind: .tap, suppressible: false, settingsPath: "System Settings ▸ Trackpad ▸ Point & Click")
    BuiltInGesturesPage(system: [lookUp], choices: StarterPack.choices(system: [lookUp])) {}
        .padding()
        .frame(width: 600)
}
