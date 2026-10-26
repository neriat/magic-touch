import ConfigModel
import Foundation
import Testing
import TouchScript

@testable import MTCtlCore

// MARK: - Arguments

@Test func argumentsParseFlagsOptionsAndPositionals() throws {
    let parsed = try ParsedArguments.parse(
        ["3-finger tap", "--zone", "Left Edge", "--execute", "--at=0.2,0.3"], flags: ["execute", "json"],
        options: ["zone", "at"], maxPositionals: 1)
    #expect(parsed.positionals == ["3-finger tap"])
    #expect(parsed.has("execute") && !parsed.has("json"))
    #expect(parsed.value("zone") == "Left Edge")
    #expect(parsed.value("at") == "0.2,0.3")
}

@Test func argumentErrorsAreClear() {
    #expect(throws: CommandFailure("unknown option --bogus")) {
        try ParsedArguments.parse(["--bogus"], flags: [], options: [], maxPositionals: 0)
    }
    #expect(throws: CommandFailure("--zone needs a value")) {
        try ParsedArguments.parse(["--zone"], flags: [], options: ["zone"], maxPositionals: 0)
    }
    #expect(throws: CommandFailure("unexpected argument(s): b")) {
        try ParsedArguments.parse(["a", "b"], flags: [], options: [], maxPositionals: 1)
    }
    #expect(throws: CommandFailure("--json does not take a value")) {
        try ParsedArguments.parse(["--json=1"], flags: ["json"], options: [], maxPositionals: 0)
    }
}

@Test func durationsAndPointsParse() throws {
    #expect(try ParsedArguments.duration("2s") == 2)
    #expect(try ParsedArguments.duration("30ms") == 0.03)
    #expect(try ParsedArguments.duration("1.5") == 1.5)
    #expect(try ParsedArguments.duration("1m") == 60)
    #expect(throws: CommandFailure.self) { try ParsedArguments.duration("soon") }
    let point = try ParsedArguments.point("0.25, 0.75")
    #expect(point.0 == 0.25 && point.1 == 0.75)
    #expect(throws: CommandFailure.self) { try ParsedArguments.point("1.5,0") }
}

// MARK: - Gesture phrases

@Test func phrasesParse() throws {
    #expect(try GesturePhrase(parsing: "3-finger tap") == GesturePhrase(fingers: 3, motion: .tap))
    #expect(try GesturePhrase(parsing: "2 fingers double-tap").motion == .doubleTap)
    #expect(try GesturePhrase(parsing: "2-finger double tap").motion == .doubleTap)
    #expect(try GesturePhrase(parsing: "1-finger long-press").motion == .longPress)
    #expect(try GesturePhrase(parsing: "3-finger click") == GesturePhrase(fingers: 3, motion: .click))
    #expect(try GesturePhrase(parsing: "2-finger double click").motion == .doubleClick)
    #expect(try GesturePhrase(parsing: "2 fingers double-click").motion == .doubleClick)
    #expect(try GesturePhrase(parsing: "1-finger long click").motion == .longClick)
    #expect(try GesturePhrase(parsing: "1-finger longclick").motion == .longClick)
    #expect(GesturePhrase(fingers: 2, motion: .doubleClick).summary == "2-finger double click")
    #expect(try GesturePhrase(parsing: "4-finger swipe up").motion == .swipe(.up))
    #expect(try GesturePhrase(parsing: "4-Finger Swipe Up-Left").motion == .swipe(.upLeft))
    #expect(try GesturePhrase(parsing: "3-finger swipe downright").motion == .swipe(.downRight))
    #expect(
        try GesturePhrase(parsing: "2-finger edge-swipe from right going left").motion
            == .edgeSwipe(edge: .right, direction: .left))
    #expect(
        try GesturePhrase(parsing: "2-finger edge-swipe from bottom").motion
            == .edgeSwipe(edge: .bottom, direction: .up))
    #expect(try GesturePhrase(parsing: "2-finger slide up 25%").motion == .slide(.up, distance: 0.25))
    #expect(try GesturePhrase(parsing: "2-finger pinch out") == GesturePhrase(fingers: 2, motion: .pinch(.outward)))
    #expect(try GesturePhrase(parsing: "pinch in") == GesturePhrase(fingers: 2, motion: .pinch(.inward)))
    #expect(try GesturePhrase(parsing: "2-finger rotate cw 45").motion == .rotate(.clockwise, degrees: 45))
    #expect(try GesturePhrase(parsing: "rotate ccw").motion == .rotate(.counterClockwise, degrees: 45))
    #expect(try GesturePhrase(parsing: "tip-tap right") == GesturePhrase(fingers: 2, motion: .tipTap(.right)))
    #expect(try GesturePhrase(parsing: "3-finger tip-tap left") == GesturePhrase(fingers: 3, motion: .tipTap(.left)))
    #expect(try GesturePhrase(parsing: "tip-tap left").summary == "2-finger tip-tap left")
    #expect(try GesturePhrase(parsing: "rotate cw 30").summary == "2-finger rotate cw 30")
}

@Test func phraseFramesForPinchRotateAndTipTap() throws {
    let pinch = try GesturePhrase(parsing: "pinch out").script().frames()
    let first = try #require(pinch.first?.touches)
    let last = try #require(pinch.dropLast().last?.touches)
    let startGap = abs(first[1].position.x - first[0].position.x)
    let endGap = abs(last[1].position.x - last[0].position.x)
    #expect(abs(endGap / startGap - 1.4) < 0.01)

    let tipTap = try GesturePhrase(parsing: "tip-tap right").script(start: (0.4, 0.5)).frames()
    #expect(tipTap.first?.touches.count == 1)
    #expect(tipTap.map(\.touches.count).max() == 2)
    let tapper = try #require(tipTap.first { $0.touches.count == 2 }?.touches.last)
    #expect(tapper.position.x > 0.5)

    let held = try GesturePhrase(parsing: "2-finger slide up 25%").script(options: .init(holdMs: 500)).frames()
    let plain = try GesturePhrase(parsing: "2-finger slide up 25%").script().frames()
    #expect(held.count == plain.count + 60)
}

@Test(arguments: [
    "tap", "6-finger tap", "3-finger", "3-finger wiggle", "4-finger swipe", "4-finger swipe sideways",
    "3-finger tap now", "2-finger pinch sideways", "2-finger edge-swipe from middle", "2-finger slide up 300%",
    "1-finger tip-tap left", "tip-tap up", "rotate cw 400", "1-finger pinch in",
])
func badPhrasesFail(_ phrase: String) {
    #expect(throws: GesturePhrase.ParseError.self) { try GesturePhrase(parsing: phrase) }
}

@Test func phraseFramesFollowTheSpec() throws {
    let tap = try GesturePhrase(parsing: "3-finger tap").script().frames()
    #expect(tap.first?.touches.count == 3)
    #expect(tap.last?.touches.isEmpty == true)
    let duration = (tap.last?.timestamp ?? 0) - (tap.first?.timestamp ?? 0)
    #expect(duration > 0.07 && duration < 0.11)

    let swipe = try GesturePhrase(parsing: "4-finger swipe up").script(start: (0.5, 0.3)).frames()
    let first = try #require(swipe.first?.touches.first?.position.y)
    let moved = try #require(swipe.dropLast().last?.touches.first?.position.y)
    #expect(abs(Double(moved - first) - 0.30) < 0.01)

    let edge = try GesturePhrase(parsing: "2-finger edge-swipe from right going left").script().frames()
    #expect(edge.first?.touches.allSatisfy { $0.position.x > 0.98 } == true)

    let staggered = try GesturePhrase(parsing: "3-finger tap").script(options: .init(staggerMs: 30)).frames()
    #expect(staggered.first?.touches.count == 1)
}

// MARK: - simulate options and actions

@Test func simulateOptionsParse() throws {
    let options = try SimulateCommand.parse([
        "2-finger swipe up", "--zone", "Left Edge", "--config", "x.json", "--frontmost", "com.apple.Safari",
        "--jitter", "0.003", "--stagger", "30ms", "--device", "magicTrackpad", "--execute", "--json",
    ])
    #expect(options.phrase == GesturePhrase(fingers: 2, motion: .swipe(.up)))
    #expect(options.zone == "Left Edge" && options.configPath == "x.json" && options.frontmost == "com.apple.Safari")
    #expect(options.jitter == 0.003 && options.staggerMs == 30 && options.device == .magicTrackpad)
    #expect(options.execute && options.json)
    #expect(throws: CommandFailure.self) {
        try SimulateCommand.parse(["3-finger tap", "--at", "0.5,0.5", "--zone", "x"])
    }
    #expect(throws: CommandFailure.self) { try SimulateCommand.parse([]) }
    #expect(try SimulateCommand.parse(["1-finger long click", "--press", "900ms"]).pressMs == 900)
    #expect(throws: CommandFailure.self) { try SimulateCommand.parse(["3-finger tap", "--press", "100ms"]) }
}

@Test func clickPhrasesPressAndRelease() throws {
    let script = try GesturePhrase(parsing: "3-finger double click").script()
    #expect(script.buttonEvents().map(\.phase) == [.down, .up, .down, .up])
    let inputs = script.inputs()
    #expect(inputs.map(\.timestamp) == inputs.map(\.timestamp).sorted())
    let long = try GesturePhrase(parsing: "1-finger long click").script(options: .init(pressMs: 900))
    let held = (long.buttonEvents().last?.timestamp ?? 0) - (long.buttonEvents().first?.timestamp ?? 0)
    #expect(abs(held - 0.9) < 0.01)
}

@Test func debugRequestCarriesThePressTime() throws {
    let request = DebugSimulationRequest(
        phrase: GesturePhrase(fingers: 3, motion: .click), start: SIMD2(0.5, 0.5), holdMs: 1500, device: .builtIn16,
        configPath: "/tmp/x.json", pressMs: 120)
    let url = try #require(request.url)
    #expect(DebugSimulationRequest(url: url) == request)
    #expect(request.inputs().contains { if case .button = $0 { true } else { false } })
}

@Test func simulateStartsAtTheZoneCenter() throws {
    let zone = Zone.preset(.leftEdge)
    var options = try SimulateCommand.parse(["2-finger swipe up", "--zone", "left edge"])
    let start = try SimulateCommand.startPoint(options, zones: [zone])
    #expect(abs(start.0 - 0.1) < 1e-9 && abs(start.1 - 0.5) < 1e-9)
    options.zone = "topLeft"
    let corner = try SimulateCommand.startPoint(options, zones: [])
    #expect(abs(corner.0 - 0.125) < 1e-9 && abs(corner.1 - 0.875) < 1e-9)
    options.zone = "Nowhere"
    #expect(throws: CommandFailure.self) { try SimulateCommand.startPoint(options, zones: [zone]) }
}

@Test func runActionParsesConfigStyleActions() throws {
    #expect(
        try RunActionCommand.parseAction(#"{"type":"keyShortcut","keys":"cmd+w"}"#)
            == .keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W"))
    #expect(
        try RunActionCommand.parseAction(#"{"type":"mouseClick","button":"middle"}"#)
            == .mouseClick(button: .middle, count: 1, modifiers: []))
    #expect(throws: CommandFailure.self) { try RunActionCommand.parseAction(#"{"type":"mouseClick"}"#) }
    #expect(throws: CommandFailure.self) { try RunActionCommand.parseAction("nope") }
    #expect(RunActionCommand.requiresAccessibility(.window(command: .leftHalf)))
    #expect(!RunActionCommand.requiresAccessibility(.system(command: .missionControl)))
    #expect(!RunActionCommand.requiresAccessibility(.openApp(bundleID: "x", toggle: false)))
}

@Test func validateReportsBrokenConfigsWithExitCodeTwo() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mt-ctl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let good = folder.appending(path: "good.json")
    let bad = folder.appending(path: "bad.json")
    try Data(#"{"schemaVersion": 1, "rules": []}"#.utf8).write(to: good)
    let badJSON =
        #"{"schemaVersion": 1, "rules": [{"name": "X", "trigger": {"fingers": 9, "gesture": "tap"}, "#
        + #""action": "none"}]}"#
    try Data(badJSON.utf8).write(to: bad)
    #expect(await MTCtl.run(["validate", good.path, "--json"]) == 0)
    #expect(await MTCtl.run(["validate", bad.path, "--json"]) == 2)
    #expect(await MTCtl.run(["validate", folder.appending(path: "missing.json").path]) == 1)
    #expect(await MTCtl.run(["bogus"]) == 1)
}

// MARK: - doctor --export (docs/09 §10)

@Test func exportRedactsScriptSourcesAtAnyDepth() throws {
    let config = """
        {"schemaVersion": 1, "rules": [
          {"name": "Shell", "trigger": {"fingers": 1, "gesture": "longPress"},
           "action": {"type": "shell", "command": "echo secret-token"}},
          {"name": "Seq", "trigger": {"fingers": 2, "gesture": "longPress"},
           "action": {"type": "sequence", "steps": [
             {"type": "appleScript", "source": "display dialog \\"hidden\\""},
             {"type": "keyShortcut", "keys": "cmd+w"}]}}
        ]}
        """
    let redacted = String(bytes: DiagnosticsExport.redactingScripts(in: Data(config.utf8)), encoding: .utf8) ?? ""
    #expect(!redacted.contains("secret-token"))
    #expect(!redacted.contains("hidden"))
    #expect(redacted.contains("<redacted: 17 characters>"))
    #expect(redacted.contains("cmd+w"))
    #expect(redacted.contains("\"Seq\""))
    let broken = String(bytes: DiagnosticsExport.redactingScripts(in: Data("{ nope".utf8)), encoding: .utf8) ?? ""
    #expect(broken.contains("not valid JSON"))
}

@Test func exportRedactsScriptOutputInTheStatusFile() throws {
    let status = #"{"recentTriggers": [{"ruleName": "Shell", "output": "secret", "details": ["shell exit 0"]}]}"#
    let redacted = String(bytes: DiagnosticsExport.redactingOutputs(in: Data(status.utf8)), encoding: .utf8) ?? ""
    #expect(!redacted.contains("\"secret\""))
    #expect(redacted.contains("shell exit 0"))
}

@Test func exportDestinationAddsZipOrAFileName() throws {
    #expect(DiagnosticsExport.destinationURL(for: "/tmp/bundle.zip").path == "/tmp/bundle.zip")
    #expect(DiagnosticsExport.destinationURL(for: "/tmp/nonexistent-bundle-\(UUID())").pathExtension == "zip")
    let folder = DiagnosticsExport.destinationURL(for: FileManager.default.temporaryDirectory.path)
    #expect(folder.lastPathComponent.hasPrefix("MagicTouch-Diagnostics-"))
}

@Test func exportWritesAZipWithTheReport() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mt-export-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let config = folder.appending(path: "config.json")
    try Data(#"{"schemaVersion": 1, "rules": []}"#.utf8).write(to: config)
    let zip = folder.appending(path: "out.zip")
    let checks = [DoctorCheck(id: "macos", status: .ok, title: "macOS", detail: "26")]
    let request = DiagnosticsExport.Request(path: zip.path, configURL: config, logHours: 0.01, json: true)
    let code = try await DiagnosticsExport.run(request, checks: checks)
    #expect(code == .success)
    #expect(FileManager.default.fileExists(atPath: zip.path))
}

@Test func doctorExplainsTheLostSystemGesturesBug() {
    let note = DoctorChecks.systemGesturesNote
    #expect(note.status == .info)
    #expect(note.detail.contains("1.0.1"))
    #expect(note.detail.contains("restart"))
}

@Test func dumpOffersTheLegacyStopSwitchOnlyInDebugBuilds() {
    #if DEBUG
        #expect(DumpCommand.dumpFlags.contains("legacy-stop"))
    #else
        #expect(!DumpCommand.dumpFlags.contains("legacy-stop"))
    #endif
    // Semantic version; the exact value is set by scripts/bump-version.sh.
    #expect(MTCtl.version.wholeMatch(of: /\d+\.\d+\.\d+/) != nil)
}
