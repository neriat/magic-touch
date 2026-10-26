import CoreGraphics
import Foundation
import Synchronization
import TouchCore

/// A listen-only tap on left and right mouse down/up, for `mtctl listen` and `mtctl dump
/// --record`: physical presses for click gestures when the app's `EventSuppressor` is not the
/// one recording them (docs/04 §14, docs/13 §12).
///
/// Each unmarked down or up writes the time into a ``ButtonActivityCell``. The tap never changes
/// or drops an event, runs on its own thread, and needs Accessibility (or Input Monitoring).
public final class PressMonitor: @unchecked Sendable {
    /// Where presses go.
    public let cell: ButtonActivityCell
    private let marker: Int64
    private let running = Atomic<Bool>(false)
    nonisolated(unsafe) private var tap: CFMachPort?
    nonisolated(unsafe) private var runLoop: CFRunLoop?
    private var thread: Thread?

    /// Creates a monitor that writes into `cell` and ignores events carrying `marker`.
    public init(cell: ButtonActivityCell, marker: Int64) {
        self.cell = cell
        self.marker = marker
    }

    /// Whether the tap runs.
    public var isRunning: Bool { running.load(ordering: .relaxed) }

    /// Creates the tap on its own thread and waits until it runs. Returns whether it does.
    @discardableResult
    public func start() -> Bool {
        if isRunning { return true }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self, self.install() else {
                ready.signal()
                return
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.magictouch.presstap"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
        _ = ready.wait(timeout: .now() + 2)
        return isRunning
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
        running.store(false, ordering: .relaxed)
    }

    private func install() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<PressMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            monitor.handle(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else { return false }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoop = loop
        running.store(true, ordering: .relaxed)
        return true
    }

    /// O(1): one field read and one atomic store.
    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
            guard event.getIntegerValueField(.eventSourceUserData) != marker else { return }
            let phase: ButtonEvent.Phase = type == .leftMouseDown || type == .rightMouseDown ? .down : .up
            cell.recordNow(phase, button: type == .leftMouseDown || type == .leftMouseUp ? .primary : .secondary)
        default:
            break
        }
    }
}
