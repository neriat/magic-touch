import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import TouchCore
import TouchScript

/// Shared zones for the engine tests.
enum TestZones {
    static let rightEdge = Zone.preset(.rightEdge, id: uuid(1))
    static let leftEdge = Zone.preset(.leftEdge, id: uuid(2))
    static let topLeft = Zone.preset(.topLeft, id: uuid(3))
    static let center = Zone.preset(.center, id: uuid(4))
    static let all = [rightEdge, leftEdge, topLeft, center]

    static func uuid(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "6F1C0000-0000-0000-0000-%012d", value)) ?? UUID()
    }
}

typealias Harness = EngineHarness

/// Runs `script` against `rules` with the shared zones.
func run(
    _ script: TouchScript, rules: [Rule], settings: Settings = Settings(), context: EngineContext = EngineContext(),
    profiles: [Profile] = [EngineHarness.defaultProfile], drain: Double = 1.0
) async -> EngineResult {
    await EngineHarness(rules: rules, zones: TestZones.all, profiles: profiles, settings: settings, context: context)
        .run(script.frames(), drain: drain)
}

/// Threshold overrides built inline.
func overrides(_ body: (inout ThresholdOverrides) -> Void) -> ThresholdOverrides {
    var value = ThresholdOverrides()
    body(&value)
    return value
}

extension EngineResult {
    /// The kinds of the diagnostics, without timestamps.
    var diagnosticKinds: [EngineDiagnostic.Kind] { diagnostics.map(\.kind) }

    /// Whether a rule claimed the session.
    func claimed(_ name: String, early: Bool = false) -> Bool {
        diagnosticKinds.contains {
            if case .claimed(_, let ruleName, let isEarly) = $0 { ruleName == name && isEarly == early } else { false }
        }
    }
}
