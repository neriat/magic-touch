import CoreGraphics
import Foundation
import Synchronization
import TouchCore

/// A listen-only keyboard tap for "ignore after typing" (docs/09 §5).
///
/// Each `keyDown` writes the time into a ``KeyActivityCell``, which the engine reads when a
/// session begins. The tap never changes or drops an event. It runs on its own thread, the
/// callback does one atomic store, and creating it needs Input Monitoring (or Accessibility).
/// Events Magic Touch posts itself (its marker) are ignored, so a key action never makes the
/// next gesture count as "typing".
public final class KeyActivityMonitor: @unchecked Sendable {
    /// The tap state, for the status file.
    public enum State: Sendable, Equatable {
        case notStarted
        case running
        case failed(String)
        case stopped

        /// `notStarted`, `running`, `failed: …`, `stopped`.
        public var description: String {
            switch self {
            case .notStarted: "notStarted"
            case .running: "running"
            case .failed(let reason): "failed: \(reason)"
            case .stopped: "stopped"
            }
        }
    }

    /// Where key presses go.
    public let cell: KeyActivityCell
    private let marker: Int64
    private let stateLock = Mutex<State>(.notStarted)
    nonisolated(unsafe) private var tap: CFMachPort?
    nonisolated(unsafe) private var runLoop: CFRunLoop?
    private var thread: Thread?

    /// Creates a monitor that writes into `cell` and ignores events carrying `marker`.
    public init(cell: KeyActivityCell, marker: Int64) {
        self.cell = cell
        self.marker = marker
    }

    /// The tap state.
    public var state: State { stateLock.withLock { $0 } }

    /// Whether the tap runs.
    public var isRunning: Bool { state == .running }

    /// Creates the tap on its own thread and waits until it runs (or failed).
    @discardableResult
    public func start() -> State {
        if isRunning { return state }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self, self.install() else {
                ready.signal()
                return
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.magictouch.keytap"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
        _ = ready.wait(timeout: .now() + 2)
        return state
    }

    /// Removes the tap.
    public func stop() {
        guard let runLoop else { return }
        let tap = tap
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(runLoop)
        self.runLoop = nil
        self.tap = nil
        thread = nil
        stateLock.withLock { $0 = .stopped }
    }

    private func install() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<KeyActivityMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            monitor.handle(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }
        let mask = CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue)
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
                callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else {
            stateLock.withLock { $0 = .failed("CGEvent.tapCreate returned nil (Input Monitoring missing?)") }
            return false
        }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoop = loop
        stateLock.withLock { $0 = .running }
        return true
    }

    /// O(1): one field read and one atomic store.
    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != marker else { return }
        cell.recordNow()
    }
}
