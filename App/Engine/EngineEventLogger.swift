import Foundation
import GestureEngine
import os

/// Writes every gesture event and engine diagnostic to the unified log (category `engine`), so
/// recognition can be checked without UI:
///
/// ```
/// log stream --level info --predicate 'subsystem == "com.magictouch.app" AND category == "engine"'
/// ```
enum EngineEventLogger {
    static let logger = Logger(subsystem: "com.magictouch.app", category: "engine")

    /// Logs one engine output. Snapshots are skipped.
    static func log(_ output: EngineOutput) {
        guard let line = line(for: output) else { return }
        logger.info("\(line, privacy: .public)")
    }

    /// The log line for an output, or `nil` for snapshots.
    static func line(for output: EngineOutput) -> String? {
        switch output {
        case .gesture(let event):
            return "recognized: \(event.summary)\(event.dryRun ? " (dry run)" : "")"
        case .diagnostic(let diagnostic):
            return line(for: diagnostic.kind)
        case .snapshot:
            return nil
        }
    }

    private static func line(for kind: EngineDiagnostic.Kind) -> String {
        switch kind {
        case .sessionBegan:
            return "session began"
        case .sessionEnded(let fingers, let duration, let timedOut):
            let milliseconds = Int((duration * 1000).rounded())
            return "session ended: \(fingers) finger(s), \(milliseconds) ms\(timedOut ? ", timed out" : "")"
        case .candidateFailed(_, let ruleName, let reason):
            return "failed: \(ruleName): \(reason.code) (\(reason.summary))"
        case .claimed(_, let ruleName, let early):
            return "claimed: \(ruleName)\(early ? " (early)" : "")"
        case .deferred(_, let ruleName, _):
            return "waiting for possible double-tap: \(ruleName)"
        case .deferralCancelled(_, let ruleName):
            return "dropped for double-tap: \(ruleName)"
        }
    }
}
