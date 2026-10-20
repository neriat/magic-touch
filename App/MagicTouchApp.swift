import AppKit
import SwiftUI
import os

/// The app entry point: the menu-bar agent (docs/07 §0) and, since G1, the rule editor window
/// (docs/07 §3), which opens from the menu and never at launch.
@main
struct MagicTouchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var coordinator: AppCoordinator

    init() {
        SingleInstance.quitIfAnotherIsRunning()
        let coordinator = AppCoordinator()
        coordinator.start()
        AppDelegate.coordinator = coordinator
        _coordinator = State(initialValue: coordinator)
    }

    var body: some Scene {
        MenuBarExtra(
            isInserted: Binding(
                get: { coordinator.showsMenuBarIcon }, set: { coordinator.setShowsMenuBarIcon($0) })
        ) {
            MenuBarMenu()
                .environment(coordinator)
        } label: {
            MenuBarIcon(coordinator: coordinator)
        }
        .menuBarExtraStyle(.menu)

        // The main window opens from the menu, or at launch when the menu-bar icon is hidden.
        Window("Magic Touch", id: "main") {
            MainWindow()
                .environment(coordinator.editor)
                .environment(coordinator)
        }
        .defaultSize(width: 1100, height: 720)
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(coordinator.showsWindowAtLaunch ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        .commands { EditorCommands(coordinator: coordinator) }

        // The onboarding wizard (docs/07 §7): first launch, or Help ▸ Show Onboarding.
        Window("Welcome to Magic Touch", id: "onboarding") {
            OnboardingView()
                .environment(coordinator.editor)
                .environment(coordinator)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(coordinator.showsOnboardingAtLaunch ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        // Help ▸ Gesture Cheat Sheet.
        Window("Gesture Cheat Sheet", id: "cheatsheet") {
            CheatSheetView()
                .environment(coordinator.editor)
                .onAppear { WindowPolicy.windowOpened() }
                .onDisappear { WindowPolicy.windowClosed() }
        }
        .defaultSize(width: 760, height: 560)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// The menu-bar icon (docs/07 §0.1).
struct MenuBarIcon: View {
    let coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let runtime = coordinator.runtime
        let active = runtime.isEnabled && !runtime.isPaused
        // Template images from Assets.xcassets, built by brand/scripts/build_icons.py
        let image = coordinator.isFlashing ? "MenuBarFired" : (active ? "MenuBarIdle" : "MenuBarPaused")
        HStack(spacing: 1) {
            Image(image)
            if !runtime.issues.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 7))
            }
        }
        .accessibilityLabel(Text("Magic Touch"))
        .onAppear { coordinator.openWindowAction = openWindow }
    }
}

/// One Magic Touch at a time (docs/09 §9): a second copy activates the first and quits.
enum SingleInstance {
    @MainActor
    static func quitIfAnotherIsRunning() {
        guard !CommandLine.arguments.contains("--uitest"), let bundleID = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != me && !$0.isTerminated }
        guard let other = others.first else { return }
        let path = other.bundleURL?.path ?? "?"
        Log.app.notice("Already running (pid \(other.processIdentifier), \(path, privacy: .public)); quitting")
        other.activate()
        exit(0)
    }
}

/// Receives `magictouch://` URLs.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var coordinator: AppCoordinator?

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls { AppDelegate.coordinator?.open(url) }
        }
    }

    /// Opening the app again (Finder, Spotlight) while it runs shows the main window: the way
    /// back when the menu-bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            guard !flag else { return }
            AppDelegate.coordinator?.openWindow("main")
        }
        return true
    }
}

/// Loggers for the app target (subsystem `com.magictouch.app`).
enum Log {
    /// App lifecycle and window management.
    static let app = Logger(subsystem: "com.magictouch.app", category: "app")
}
