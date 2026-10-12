import Darwin
import Foundation

/// The app that runs mtctl (Terminal, iTerm, VS Code, …). macOS attributes mtctl's posted events
/// to it, so it needs the Accessibility grant (docs/13 §7).
enum TerminalApp {
    /// The name of the nearest ancestor process that lives in an app bundle.
    static var name: String? {
        var pid = getppid()
        for _ in 0..<32 where pid > 1 {
            if let path = executablePath(of: pid), let range = path.range(of: ".app/Contents/MacOS/") {
                let bundle = path[..<range.lowerBound]
                return bundle.split(separator: "/").last.map(String.init)
            }
            pid = parent(of: pid)
        }
        return nil
    }

    /// The doctor and `--execute` message for a missing grant.
    static func accessibilityHint() -> String {
        let app = name.map { "\"\($0)\"" } ?? "your terminal app"
        return "Accessibility not granted to \(app) — mtctl can't post events. Open System Settings ▸ "
            + "Privacy & Security ▸ Accessibility and enable \(name ?? "it")"
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return (String(bytes: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, encoding: .utf8) ?? "")
    }

    private static func parent(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }
}
