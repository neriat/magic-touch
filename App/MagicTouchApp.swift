import AppKit
import MagicTouchUI
import SwiftUI
import TouchCore
import os

/// The app entry point: the v1.0 menu-bar agent (docs/07 §0). It has no main window; the only
/// window is the frozen M1 Live View.
@main
struct MagicTouchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var coordinator: AppCoordinator

    init() {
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

        Window("Live View", id: WindowID.liveView) {
            LiveViewWindow(source: coordinator.touchSource)
        }
        .defaultSize(width: 760, height: 560)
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

/// The Live View window: the frozen M1 trackpad mirror. While it is open the app has a Dock
/// icon (docs/07 §0.2).
struct LiveViewWindow: View {
    let source: any TouchSource

    var body: some View {
        PlaygroundView(source: source)
            .onAppear {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate()
            }
            .onDisappear {
                NSApp.setActivationPolicy(.accessory)
            }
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

/// Identifiers of the app's SwiftUI windows.
enum WindowID {
    /// The Live View (the frozen M1 finger view).
    static let liveView = "live-view"
}

/// Loggers for the app target (subsystem `com.magictouch.app`).
enum Log {
    /// App lifecycle and window management.
    static let app = Logger(subsystem: "com.magictouch.app", category: "app")
}
