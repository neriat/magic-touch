import SwiftUI
import os

/// The app entry point: a menu-bar extra plus a single main window (docs/07 §1).
///
/// The app runs as an accessory (`LSUIElement = YES`), so it has no Dock icon until
/// the main window is opened.
@main
struct MagicTouchApp: App {
    @State private var coordinator: AppCoordinator

    init() {
        let coordinator = AppCoordinator()
        coordinator.start()
        _coordinator = State(initialValue: coordinator)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenu()
        } label: {
            Image(systemName: "hand.point.up.left")
                .accessibilityLabel(Text("Magic Touch"))
        }
        .menuBarExtraStyle(.menu)

        Window("Magic Touch", id: WindowID.main) {
            MainView()
                .environment(coordinator)
        }
        .defaultSize(width: 1100, height: 720)
        .windowToolbarStyle(.unified)
    }
}

/// Identifiers of the app's SwiftUI windows.
enum WindowID {
    /// The main window with the sidebar (docs/07 §3).
    static let main = "main"
}

/// Loggers for the app target (subsystem `com.magictouch.app`).
enum Log {
    /// App lifecycle and window management.
    static let app = Logger(subsystem: "com.magictouch.app", category: "app")
}
