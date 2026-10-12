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
        MenuBarExtra {
            MenuBarMenu()
                .environment(coordinator)
        } label: {
            MenuBarIcon(coordinator: coordinator)
        }
        .menuBarExtraStyle(.menu)

        Window("Magic Touch", id: "main") {
            MainWindow()
                .environment(coordinator.editor)
        }
        .defaultSize(width: 1100, height: 720)
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands { EditorCommands(editor: coordinator.editor) }
    }
}

/// The menu-bar icon (docs/07 §0.1).
struct MenuBarIcon: View {
    let coordinator: AppCoordinator

    var body: some View {
        let runtime = coordinator.runtime
        let active = runtime.isEnabled && !runtime.isPaused
        let symbol =
            coordinator.isFlashing ? "hand.point.up.left.fill" : (active ? "hand.point.up.left" : "hand.raised.slash")
        HStack(spacing: 1) {
            Image(systemName: symbol)
            if !runtime.issues.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 7))
            }
        }
        .accessibilityLabel(Text("Magic Touch"))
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
}

/// Loggers for the app target (subsystem `com.magictouch.app`).
enum Log {
    /// App lifecycle and window management.
    static let app = Logger(subsystem: "com.magictouch.app", category: "app")
}
