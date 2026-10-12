import ConfigModel
import Foundation
import MagicTouchRuntime
import Testing

/// `settings.logLevel` decides which lines reach the log file (docs/06 §2).
@MainActor
@Suite struct ActivityLogLevelTests {
    @Test func levelsFilterTheFile() throws {
        #expect(ActivityLog.keeps("MISSED", at: .debug))
        #expect(ActivityLog.keeps("FIRED", at: .info))
        #expect(!ActivityLog.keeps("MISSED", at: .notice))
        #expect(!ActivityLog.keeps("STEP", at: .notice))
        #expect(ActivityLog.keeps("FIRED", at: .notice))
        #expect(!ActivityLog.keeps("FIRED", at: .error))
        #expect(ActivityLog.keeps("ISSUE", at: .error))

        let folder = FileManager.default.temporaryDirectory.appending(path: "ActivityLogLevel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "magictouch.log")
        let log = ActivityLog(fileURL: url)
        var echoed: [String] = []
        log.onLine = { echoed.append($0) }
        log.level = .error
        log.write("FIRED", "kept out of the file")
        log.write("CONFIG", "kept in the file")
        let file = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        #expect(!file.contains("kept out"))
        #expect(file.contains("kept in the file"))
        #expect(echoed.count == 2, "Every line still reaches the unified log and listeners")
    }
}
