// swift-tools-version: 6.2
import PackageDescription

/// Settings shared by every Swift target in the package.
let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny")
]

let package = Package(
    name: "MagicTouchKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(
            name: "MagicTouchKit",
            targets: [
                "MTSBridge",
                "TouchCore",
                "GestureEngine",
                "ConfigModel",
                "ConfigStore",
                "ActionKit",
                "SystemIntegration",
                "MagicTouchRuntime",
                "TouchScript",
                "RuleEditing",
                "MTCtlCore",
            ]
        ),
        .executable(name: "mtctl", targets: ["mtctl"]),
    ],
    targets: [
        .target(name: "CMultitouch"),
        .target(name: "MTSBridge", dependencies: ["CMultitouch", "TouchCore"], swiftSettings: swiftSettings),
        .target(name: "TouchCore", resources: [.copy("Resources/Demo.mtrec")], swiftSettings: swiftSettings),
        .target(name: "ConfigModel", swiftSettings: swiftSettings),
        .target(name: "ConfigStore", dependencies: ["ConfigModel"], swiftSettings: swiftSettings),
        .target(name: "GestureEngine", dependencies: ["TouchCore", "ConfigModel"], swiftSettings: swiftSettings),
        .target(name: "ActionKit", dependencies: ["ConfigModel"], swiftSettings: swiftSettings),
        .target(
            name: "SystemIntegration",
            dependencies: ["TouchCore", "ConfigModel"],
            swiftSettings: swiftSettings
        ),
        // The gesture-description DSL (docs/11 §2). A library because `mtctl simulate` uses it.
        .target(
            name: "TouchScript", dependencies: ["TouchCore", "GestureEngine", "ConfigModel"],
            swiftSettings: swiftSettings),
        // The working product without UI (docs/02 §3), shared by the app and mtctl.
        .target(
            name: "MagicTouchRuntime",
            dependencies: [
                "MTSBridge", "TouchCore", "GestureEngine", "ConfigModel", "ConfigStore", "ActionKit",
                "SystemIntegration",
            ],
            swiftSettings: swiftSettings
        ),
        // The rule editor's logic (docs/07 §3, Phase 2 G1): editing config.json in place, rule
        // summaries, conflicts and "Test this rule". The SwiftUI views live in the app target.
        .target(
            name: "RuleEditing",
            dependencies: [
                "ConfigModel", "ConfigStore", "MagicTouchRuntime", "TouchScript", "GestureEngine", "TouchCore",
            ],
            swiftSettings: swiftSettings
        ),
        // Test support: EngineHarness (docs/11 §2). Not in the product.
        .target(
            name: "EngineTestSupport", dependencies: ["TouchCore", "GestureEngine", "ConfigModel", "TouchScript"],
            swiftSettings: swiftSettings),
        // mtctl's commands and argument parsing, as a library so tests can reach them (docs/13).
        .target(
            name: "MTCtlCore",
            dependencies: [
                "MagicTouchRuntime", "TouchScript", "MTSBridge", "CMultitouch", "TouchCore", "GestureEngine",
                "ConfigModel",
                "ConfigStore", "ActionKit", "SystemIntegration",
            ],
            swiftSettings: swiftSettings
        ),
        .executableTarget(name: "mtctl", dependencies: ["MTCtlCore"], swiftSettings: swiftSettings),
        .testTarget(name: "TouchCoreTests", dependencies: ["TouchCore"], swiftSettings: swiftSettings),
        .testTarget(
            name: "MTSBridgeTests", dependencies: ["MTSBridge", "CMultitouch", "TouchCore"],
            swiftSettings: swiftSettings),
        .testTarget(
            name: "GestureEngineTests",
            dependencies: ["GestureEngine", "EngineTestSupport", "TouchScript", "ConfigModel", "TouchCore"],
            resources: [.copy("../Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(name: "ConfigTests", dependencies: ["ConfigModel", "ConfigStore"], swiftSettings: swiftSettings),
        .testTarget(name: "ActionKitTests", dependencies: ["ActionKit", "ConfigModel"], swiftSettings: swiftSettings),
        .testTarget(
            name: "SystemIntegrationTests", dependencies: ["SystemIntegration", "ConfigModel"],
            swiftSettings: swiftSettings),
        .testTarget(
            name: "RuntimeTests",
            dependencies: [
                "MagicTouchRuntime", "TouchScript", "ActionKit", "ConfigModel", "ConfigStore", "GestureEngine",
                "TouchCore", "SystemIntegration",
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "RuleEditingTests",
            dependencies: [
                "RuleEditing", "ConfigModel", "ConfigStore", "MagicTouchRuntime", "TouchScript", "TouchCore",
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "MTCtlTests",
            dependencies: ["MTCtlCore", "TouchScript", "ConfigModel", "GestureEngine", "TouchCore"],
            swiftSettings: swiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
