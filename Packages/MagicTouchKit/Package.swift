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
                "MagicTouchUI",
            ]
        ),
        .executable(name: "mtdump", targets: ["mtdump"]),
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
        .target(
            name: "MagicTouchUI",
            dependencies: [
                "TouchCore", "GestureEngine", "ConfigModel", "ConfigStore", "ActionKit", "SystemIntegration",
            ],
            swiftSettings: swiftSettings
        ),
        // Test support: the TouchScript DSL and EngineHarness (docs/11 §2). Not in the product.
        .target(
            name: "EngineTestSupport", dependencies: ["TouchCore", "GestureEngine", "ConfigModel"],
            swiftSettings: swiftSettings),
        .executableTarget(name: "mtdump", dependencies: ["MTSBridge", "TouchCore"], swiftSettings: swiftSettings),
        .testTarget(name: "TouchCoreTests", dependencies: ["TouchCore"], swiftSettings: swiftSettings),
        .testTarget(
            name: "MTSBridgeTests", dependencies: ["MTSBridge", "CMultitouch", "TouchCore"],
            swiftSettings: swiftSettings),
        .testTarget(
            name: "MagicTouchUIKitTests", dependencies: ["MagicTouchUI", "TouchCore"], swiftSettings: swiftSettings),
        .testTarget(
            name: "GestureEngineTests",
            dependencies: ["GestureEngine", "EngineTestSupport", "ConfigModel", "TouchCore"],
            resources: [.copy("../Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(name: "ConfigTests", dependencies: ["ConfigModel", "ConfigStore"], swiftSettings: swiftSettings),
        .testTarget(name: "ActionKitTests", dependencies: ["ActionKit"], swiftSettings: swiftSettings),
    ],
    swiftLanguageModes: [.v6]
)
