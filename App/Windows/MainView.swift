import MagicTouchUI
import SwiftUI

/// The main window: a sidebar of sections and a detail column (docs/07 §3).
///
/// While the window is open the app uses the `.regular` activation policy, so it gets a
/// Dock icon and a main menu. When the window closes the app goes back to `.accessory`
/// (docs/07 §1).
struct MainView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @State private var selection: SidebarSection? = .rules

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SidebarSection.Group.allCases) { group in
                    Section(group.title) {
                        ForEach(group.sections) { section in
                            Label(section.title, systemImage: section.systemImage)
                                .tag(section)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            switch selection {
            case .playground:
                PlaygroundView(source: coordinator.touchSource)
            case let section?:
                PlaceholderDetailView(section: section)
            case nil:
                ContentUnavailableView("Select a Section", systemImage: "sidebar.left")
            }
        }
        .onAppear {
            Log.app.info("Main window opened")
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
        .onDisappear {
            Log.app.info("Main window closed")
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

/// A stand-in for a section that is built in a later milestone.
struct PlaceholderDetailView: View {
    let section: SidebarSection

    var body: some View {
        ContentUnavailableView {
            Label(section.title, systemImage: section.systemImage)
        } description: {
            Text("This section arrives in a later milestone.")
        }
        .navigationTitle(section.title)
    }
}

#Preview {
    MainView()
        .environment(AppCoordinator(arguments: ["--uitest"]))
}
