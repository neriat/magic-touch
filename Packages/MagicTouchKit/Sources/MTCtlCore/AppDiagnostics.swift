import Foundation
import MagicTouchRuntime

/// The app's Settings ▸ Advanced ▸ Export Diagnostics… (docs/07 §6): the same zip as
/// `mtctl doctor --export` (docs/09 §10), built from the running app's own status. It never
/// opens a trackpad: the touch check of `mtctl doctor` is left out, and the devices come from
/// the status (the runtime's device manager).
public enum AppDiagnostics {
    /// Why the export failed.
    public struct Failure: Error, CustomStringConvertible {
        /// What went wrong.
        public var description: String
    }

    /// Writes the diagnostics zip to `destination` (a `.zip` path or a folder) and returns the
    /// zip's URL. AppleScript and shell sources are redacted unless `includeScripts`.
    @MainActor
    public static func export(
        to destination: URL, configURL: URL, status: RuntimeStatus?, includeScripts: Bool = false
    ) async throws -> URL {
        var checks: [DoctorCheck] = []
        checks += DoctorChecks.system()
        checks += DoctorChecks.app(status)
        checks += DoctorChecks.permissions(status)
        checks += DoctorChecks.config(configURL)
        checks += DoctorChecks.misc(status)
        checks += DoctorChecks.profilesAndSystem(status, configURL: configURL)
        let request = DiagnosticsExport.Request(
            path: destination.path, configURL: configURL, includeScripts: includeScripts)
        let found = checks
        return try await Task.detached { try write(request, checks: found) }.value
    }

    /// Collects the files and zips them (off the main thread: the unified log takes a while).
    nonisolated private static func write(_ request: DiagnosticsExport.Request, checks: [DoctorCheck]) throws -> URL {
        let zipURL = DiagnosticsExport.destinationURL(for: request.path)
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appending(path: "magictouch-export-\(UUID().uuidString)")
        let bundle = folder.appending(path: zipURL.deletingPathExtension().lastPathComponent)
        defer { try? fileManager.removeItem(at: folder) }
        _ = try DiagnosticsExport.collect(request, checks: checks, into: bundle)
        try? fileManager.removeItem(at: zipURL)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = [
            "-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--keepParent", bundle.path, zipURL.path,
        ]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw Failure(description: "ditto failed to create \(zipURL.path)") }
        return zipURL
    }
}
