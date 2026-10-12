import AppKit
import ConfigModel
import ConfigStore
import RuleEditing
import SwiftUI
import SystemIntegration

/// The onboarding wizard (docs/07 §7, Phase 2 G5): Welcome → Accessibility → Input Monitoring →
/// Built-in gestures → Starter Pack → Done. Shown on first launch and from Help ▸ Show Onboarding.
struct OnboardingView: View {
    @Environment(EditorContext.self) private var context
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @State private var flow = OnboardingFlow()
    @State private var system: [SystemGesture] = []
    @State private var choices: [StarterPackChoice] = []

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                page
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(28)
            }
            Divider()
            footer.padding(16)
        }
        .frame(width: 640, height: 540)
        .task { await poll() }
        .onAppear {
            coordinator?.openWindowAction = openWindow
            WindowPolicy.windowOpened()
            readSystemGestures()
        }
        .onDisappear {
            coordinator?.completeOnboarding()
            WindowPolicy.windowClosed()
        }
    }

    @ViewBuilder private var page: some View {
        switch flow.step {
        case .welcome: WelcomePage(zones: context.zones)
        case .accessibility: AccessibilityPage(granted: flow.accessibilityGranted)
        case .inputMonitoring: InputMonitoringPage(granted: flow.inputMonitoringGranted)
        case .builtInGestures: BuiltInGesturesPage(system: system, choices: choices, reread: readSystemGestures)
        case .starterPack: StarterPackPage(choices: $choices)
        case .done: DonePage()
        }
    }

    private var footer: some View {
        HStack {
            ProgressDots(index: flow.progress.index, count: flow.progress.count)
            Spacer()
            if flow.canGoBack {
                Button("Back") { flow.back() }
            }
            if flow.canSkip {
                Button(flow.step == .accessibility ? "Skip for Now" : "Skip") { flow.skip() }
                    .accessibilityIdentifier("onboardingSkip")
            }
            if flow.step == .done {
                Button("Open Magic Touch") {
                    coordinator?.openWindow("main")
                    finish()
                }
                Button("Done") { finish() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("onboardingDone")
            } else {
                Button(flow.step == .starterPack ? "Save and Continue" : "Continue") { next() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!flow.canContinue)
                    .accessibilityIdentifier("onboardingContinue")
            }
        }
    }

    private func next() {
        if flow.step == .starterPack {
            let selected = Set(choices.filter(\.isChecked).map(\.id))
            context.model.applyStarterPack(selected: selected)
        }
        flow.next()
    }

    private func finish() {
        coordinator?.completeOnboarding()
        dismissWindow(id: "onboarding")
    }

    private func readSystemGestures() {
        system = SystemGestureReader.read()
        choices = StarterPack.choices(system: system, existing: context.snapshot?.config)
    }

    /// Polls the permissions every second while the window is open (docs/07 §7 page 3).
    private func poll() async {
        while !Task.isCancelled {
            if let permissions = context.runtime?.permissions {
                permissions.refresh()
                flow.accessibilityGranted = permissions.isAccessibilityGranted
                flow.inputMonitoringGranted = permissions.inputMonitoring == .granted
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

/// ● ● ○ ○ ○ ○
private struct ProgressDots: View {
    let index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { dot in
                Circle()
                    .fill(dot <= index ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(index + 1) of \(count)"))
    }
}

#Preview("Onboarding") {
    OnboardingView()
        .environment(PreviewData.context())
}
