import ActionKit
import ConfigModel
import Foundation
import GestureEngine
import SystemIntegration
import Testing
import TouchCore
import TouchScript

@testable import MagicTouchRuntime

private let stripRules = """
    {"schemaVersion": 1, "rules": [
      {"name": "Volume Strip", "trigger": {"fingers": 2, "zone": "Right Edge",
       "gesture": {"type": "slide", "axis": "vertical"}}, "action": {"type": "adjust", "target": "volume"}},
      {"name": "Zoom", "trigger": {"fingers": 2, "gesture": {"type": "pinch", "direction": "out"}},
       "action": {"type": "keyShortcut", "keys": "cmd+="}}
    ]}
    """

@MainActor
private func runtime(_ folder: URL, poster: RecordingEventPoster, execute: Bool) throws -> MagicTouchRuntime {
    let configURL = folder.appending(path: "config.json")
    try Data(stripRules.utf8).write(to: configURL)
    var services = MagicTouchRuntime.Services.live()
    services.poster = poster
    services.permissions = AlwaysTrusted()
    return MagicTouchRuntime(
        options: .init(
            configURL: configURL, source: .manual, execute: execute, logFileURL: folder.appending(path: "log")),
        services: services)
}

@MainActor
private final class AlwaysTrusted: PermissionReading {
    var isAccessibilityTrusted = true
    var isSecureInputEnabled = false
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mt-continuous-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Test @MainActor func volumeStripPostsOneVolumeKeyPerStep() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let poster = RecordingEventPoster()
    let runtime = try runtime(folder, poster: poster, execute: true)
    var kinds: [String] = []
    await runtime.start()
    runtime.onEvent = { if case .triggered(let record) = $0 { kinds.append(record.kind) } }
    await runtime.play(try GesturePhrase(parsing: "2-finger slide up 25%").script(start: (0.9, 0.4)).frames())
    #expect(kinds == Array(repeating: "step +1", count: 6))
    #expect(poster.events == Array(repeating: SyntheticEvent.systemKeyPress(.volumeUp), count: 6).flatMap(\.self))
    let log = (try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? ""
    #expect(log.contains("ENDED   \"Volume Strip\" +6 step(s) → adjust(volume)"))
    runtime.stop()
}

@Test @MainActor func pinchFiresItsKeyAndSlidingDownSteps() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let poster = RecordingEventPoster()
    let runtime = try runtime(folder, poster: poster, execute: true)
    await runtime.start()
    await runtime.play(try GesturePhrase(parsing: "pinch out").script().frames())
    #expect(poster.events == SyntheticEvent.keyPress(24, modifiers: [.cmd]))
    poster.reset()
    await runtime.play(try GesturePhrase(parsing: "2-finger slide down 10%").script(start: (0.9, 0.6)).frames())
    #expect(poster.events == SyntheticEvent.systemKeyPress(.volumeDown) + SyntheticEvent.systemKeyPress(.volumeDown))
    runtime.stop()
}

@Test @MainActor func debugSimulationPublishesItsClaimAndClearsIt() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let runtime = try runtime(folder, poster: RecordingEventPoster(), execute: false)
    await runtime.start()
    let frames = try GesturePhrase(parsing: "2-finger slide up 10%").script(
        start: (0.9, 0.4), options: .init(holdMs: 100)
    ).frames()
    let cell = runtime.debugClaim
    let watcher = Task.detached {
        var sawScrollClaim = false
        for _ in 0..<200 {
            if SuppressionClaim(packed: cell.loadPacked()).scroll { sawScrollClaim = true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return sawScrollClaim
    }
    let summary = await runtime.runDebugSimulation(
        frames: frames, configURL: folder.appending(path: "config.json"), traits: TouchScript.Device.builtIn16.traits)
    #expect(summary.hasPrefix("finished: "))
    #expect(summary.contains("Volume Strip"))
    #expect(await watcher.value)
    #expect(runtime.debugClaim.load() == .none)
    #expect(runtime.suppressor == nil)  // only the app runs the tap
    runtime.stop()
}

@Test func claimStateAndSuppressionClaimShareTheBitLayout() {
    let states = [
        ClaimState(
            claimed: true, suppressScroll: true, suppressGestures: false, suppressClicks: false, sessionSerial: 9),
        ClaimState(
            claimed: true, suppressScroll: false, suppressGestures: true, suppressClicks: true, sessionSerial: 1),
        ClaimState.none,
    ]
    for state in states {
        let claim = SuppressionClaim(packed: state.packed)
        #expect(claim.claimed == state.claimed && claim.scroll == state.suppressScroll)
        #expect(claim.gestures == state.suppressGestures && claim.clicks == state.suppressClicks)
    }
}

@Test func debugSimulationRequestRoundTrips() throws {
    let request = DebugSimulationRequest(
        phrase: try GesturePhrase(parsing: "2-finger slide up 25%"), start: SIMD2(0.9, 0.5), holdMs: 3000,
        device: .builtIn14, configPath: "/tmp/e2e config.json")
    let url = try #require(request.url)
    #expect(url.absoluteString.hasPrefix("magictouch://debug/simulate?gesture=2-finger%20slide%20up%2025%25"))
    #expect(DebugSimulationRequest(url: url) == request)
    #expect(DebugSimulationRequest(url: try #require(URL(string: "magictouch://debug/simulate?gesture=x"))) == nil)
    #expect(DebugSimulationRequest(url: try #require(URL(string: "magictouch://reload"))) == nil)
    var safari = request
    safari.frontmost = "com.apple.Safari"
    let safariURL = try #require(safari.url)
    #expect(safariURL.absoluteString.hasSuffix("&frontmost=com.apple.Safari"))
    #expect(DebugSimulationRequest(url: safariURL) == safari)
}
