import AppKit
import Foundation
import MagicTouchRuntime
import TouchScript

extension SimulateCommand {
    /// `mtctl simulate … --via-app` (docs/13 §9): asks the running **Debug** app to play the
    /// gesture through a second engine (dry run) whose claim its event tap honors, then follows
    /// the app's status file until the simulation finishes. Used by the e2e suppression case.
    enum ViaApp {
        /// How long to wait for the app to pick the request up.
        static let pickUpTimeout = 5.0

        /// The running app's status, if it is a Debug build (Release builds ignore debug URLs).
        static func runningDebugApp() throws(CommandFailure) -> RuntimeStatus {
            guard let status = try? RuntimeStatus.read(), status.isProcessAlive else {
                throw CommandFailure("--via-app needs the Magic Touch app running (make run)")
            }
            if status.process.debugBuild == false {
                throw CommandFailure(
                    "--via-app needs a Debug build of the app; the running copy (\(status.process.bundlePath)) is a "
                        + "Release build (make run, or make install INSTALL_CONFIG=Debug)")
            }
            return status
        }

        @MainActor
        static func run(_ options: Options, start: (Double, Double), configURL: URL) async throws(CommandFailure)
            -> ExitCode
        {
            let status = try runningDebugApp()
            let request = DebugSimulationRequest(
                phrase: options.phrase, start: SIMD2(start.0, start.1), holdMs: options.holdMs, device: options.device,
                configPath: configURL.path, frontmost: options.frontmost, pressMs: options.pressMs)
            guard let url = request.url else { throw CommandFailure("could not build the debug URL") }
            let sentAt = Date()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            // Send it to the running app itself: another copy (an installed release) may be the
            // default handler of magictouch:// URLs.
            let app = URL(fileURLWithPath: status.process.bundlePath)
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
            } catch {
                throw CommandFailure("could not open \(url.absoluteString): \(error.localizedDescription)")
            }
            let duration = request.frames().last.map { $0.timestamp - (request.frames().first?.timestamp ?? 0) } ?? 0
            let deadline = sentAt.addingTimeInterval(pickUpTimeout + duration + 3)
            var last: String?
            var pickedUp = false
            while Date() < deadline {
                try? await Task.sleep(for: .milliseconds(50))
                guard let current = try? RuntimeStatus.read(), current.updatedAt >= sentAt.addingTimeInterval(-1),
                    let state = current.eventTap.debugSimulation
                else { continue }
                if state == "running" || state == "armed" || state == "claimed" { pickedUp = true }
                guard pickedUp, state != last else { continue }
                last = state
                if options.json {
                    Console.json(["event": "appSimulation", "state": state])
                } else {
                    print("app: \(state)")
                }
                if state.hasPrefix("finished") {
                    return state.hasPrefix("finished: 0 ") ? .nothingFired : .success
                }
                if state.hasPrefix("failed") { return .commandError }
            }
            throw CommandFailure(
                pickedUp
                    ? "the app's simulation did not finish in time"
                    : "the app did not pick up \(url.absoluteString) — is it a Debug build (make run)?")
        }
    }
}
