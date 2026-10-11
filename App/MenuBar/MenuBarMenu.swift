import SwiftUI

/// The contents of the menu-bar extra (docs/07 §9.1).
///
/// M0 ships only "Open Magic Touch…" and "Quit Magic Touch". The other items arrive with
/// the features they control.
struct MenuBarMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open Magic Touch…") {
            Log.app.info("Opening the main window from the menu bar")
            NSApp.activate()
            openWindow(id: WindowID.main)
        }
        .keyboardShortcut("o")

        Divider()

        Button("Quit Magic Touch") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
