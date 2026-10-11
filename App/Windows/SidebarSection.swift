import SwiftUI

/// The sections listed in the main window's sidebar (docs/07 §3).
enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case rules
    case zones
    case profiles
    case playground
    case trainer
    case settings
    case permissions
    case about

    var id: String { rawValue }

    /// The localized sidebar label.
    var title: LocalizedStringKey {
        switch self {
        case .rules: "Rules"
        case .zones: "Zones"
        case .profiles: "Profiles"
        case .playground: "Playground"
        case .trainer: "Trainer"
        case .settings: "Settings"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    /// The SF Symbol shown next to the label.
    var systemImage: String {
        switch self {
        case .rules: "list.bullet.rectangle"
        case .zones: "square.split.2x2"
        case .profiles: "person.2"
        case .playground: "hand.draw"
        case .trainer: "target"
        case .settings: "gearshape"
        case .permissions: "lock.shield"
        case .about: "info.circle"
        }
    }

    /// The sidebar groups, in display order.
    enum Group: String, CaseIterable, Identifiable {
        case library
        case test
        case app

        var id: String { rawValue }

        /// The localized group header.
        var title: LocalizedStringKey {
            switch self {
            case .library: "Library"
            case .test: "Test"
            case .app: "App"
            }
        }

        /// The sections in this group, in display order.
        var sections: [SidebarSection] {
            switch self {
            case .library: [.rules, .zones, .profiles]
            case .test: [.playground, .trainer]
            case .app: [.settings, .permissions, .about]
            }
        }
    }
}
