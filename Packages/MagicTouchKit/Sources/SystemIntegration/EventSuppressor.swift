import CoreGraphics
import Darwin
import Foundation
import Synchronization
import TouchCore

/// The active event tap that swallows the system's handling of touches a rule owns (docs/09 §3).
///
/// - A `.cghidEventTap` at the head (falling back to `.cgSessionEventTap`) on its own thread with
///   its own run loop, so a busy main thread never delays input.
/// - The callback reads the claim with one atomic load (``claimSource``), runs
///   ``SuppressionPolicy`` and bumps atomic counters. No logging, allocation or actor hops.
/// - When macOS disables the tap (timeout or user input), the callback re-enables it and counts it.
/// - It notes when the user is clearly using a trackpad (an unmarked scroll with a phase, or a
///   gesture-family event) in ``lastTrackpadActivity``, for the device watchdog (docs/03 §5).
/// - Creating it needs Accessibility.
public final class EventSuppressor: @unchecked Sendable {
    /// Where the tap sits.
    public enum Level: String, Sendable {
        /// Before the window server routes events (preferred).
        case hid
        /// The session level (fallback).
        case session
    }

    /// The tap state, for the status file and `mtctl doctor`.
    public enum State: Sendable, Equatable {
        case notStarted
        case running(Level)
        case failed(String)
        case stopped

        /// `notStarted`, `running (hid)`, `failed: …`, `stopped`.
        public var description: String {
            switch self {
            case .notStarted: "notStarted"
            case .running(let level): "running (\(level.rawValue) level)"
            case .failed(let reason): "failed: \(reason)"
            case .stopped: "stopped"
            }
        }
    }

    /// The counters, read from any thread.
    public struct Counters: Sendable, Hashable, Codable {
        /// Scroll events swallowed during a claim.
        public var scroll = 0
        /// Momentum scroll events of a suppressed sequence swallowed after the claim.
        public var momentum = 0
        /// Gesture-family events swallowed.
        public var gestures = 0
        /// Mouse down/up events swallowed.
        public var clicks = 0
        /// Scroll events that reached apps in a sequence that was then claimed.
        public var leaked = 0
        /// How often macOS disabled the tap and it was re-enabled.
        public var reenabled = 0

        /// Every swallowed event.
        public var swallowed: Int { scroll + momentum + gestures + clicks }

        /// Creates zero counters.
        public init() {}
    }

    /// The event types the tap listens to (docs/09 §3), including the raw gesture types the
    /// Swift enum lacks.
    public static let mask: CGEventMask = {
        let types: [UInt32] = [
            CGEventType.scrollWheel.rawValue, CGEventType.leftMouseDown.rawValue, CGEventType.leftMouseUp.rawValue,
            CGEventType.rightMouseDown.rawValue, CGEventType.rightMouseUp.rawValue,
            CGEventType.otherMouseDown.rawValue, CGEventType.otherMouseUp.rawValue,
            29, 30, 31, 18, 19, 20, 32, 34,
        ]
        return types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
    }()

    private let marker: Int64
    private let claimSource: @Sendable () -> UInt64
    private let buttonActivity: ButtonActivityCell?
    private let stateLock = Mutex<State>(.notStarted)
    private let scrollCount = Atomic<Int>(0)
    private let momentumCount = Atomic<Int>(0)
    private let gestureCount = Atomic<Int>(0)
    private let clickCount = Atomic<Int>(0)
    private let leakCount = Atomic<Int>(0)
    private let reenableCount = Atomic<Int>(0)
    private let activityNanos = Atomic<UInt64>(0)
    /// Owned by the tap thread only.
    nonisolated(unsafe) private var policy = SuppressionPolicy()
    nonisolated(unsafe) private var tap: CFMachPort?
    nonisolated(unsafe) private var runLoop: CFRunLoop?
    private var thread: Thread?

    /// Creates a suppressor.
    ///
    /// - Parameters:
    ///   - marker: The `eventSourceUserData` of Magic Touch's own events; they always pass.
    ///   - buttonActivity: Where every unmarked left or right mouse down and up is recorded, the
    ///     physical presses of click gestures (docs/04 §14).
    ///   - claimSource: Returns the packed claim (`ClaimState.packed`). Called on every event,
    ///     so it must be one atomic load.
    public init(
        marker: Int64, buttonActivity: ButtonActivityCell? = nil, claimSource: @escaping @Sendable () -> UInt64
    ) {
        self.marker = marker
        self.buttonActivity = buttonActivity
        self.claimSource = claimSource
    }

    /// The tap state.
    public var state: State { stateLock.withLock { $0 } }

    /// Whether the tap is running.
    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    /// A snapshot of the counters.
    public var counters: Counters {
        var counters = Counters()
        counters.scroll = scrollCount.load(ordering: .relaxed)
        counters.momentum = momentumCount.load(ordering: .relaxed)
        counters.gestures = gestureCount.load(ordering: .relaxed)
        counters.clicks = clickCount.load(ordering: .relaxed)
        counters.leaked = leakCount.load(ordering: .relaxed)
        counters.reenabled = reenableCount.load(ordering: .relaxed)
        return counters
    }

    /// When the tap last saw trackpad activity (an unmarked scroll with a phase, or a gesture
    /// event), in `CLOCK_UPTIME_RAW` nanoseconds; 0 before the first one.
    public var lastTrackpadActivity: UInt64 { activityNanos.load(ordering: .relaxed) }

    /// Re-enables the tap if macOS disabled it (checked after wake, docs/09 §6). Returns `true`
    /// when it had to.
    @discardableResult
    public func ensureEnabled() -> Bool {
        guard let tap, isRunning, !CGEvent.tapIsEnabled(tap: tap) else { return false }
        CGEvent.tapEnable(tap: tap, enable: true)
        reenableCount.add(1, ordering: .relaxed)
        return true
    }

    /// Creates the tap on its own thread and waits until it runs (or failed). Returns the state.
    @discardableResult
    public func start() -> State {
        if isRunning { return state }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
            guard self.install() else {
                ready.signal()
                return
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.magictouch.eventtap"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
        _ = ready.wait(timeout: .now() + 2)
        return state
    }

    /// Removes the tap and stops its thread.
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

    /// Runs on the tap thread.
    private func install() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let suppressor = Unmanaged<EventSuppressor>.fromOpaque(userInfo).takeUnretainedValue()
            return suppressor.handle(type: type, event: event)
        }
        let info = Unmanaged.passUnretained(self).toOpaque()
        var level = Level.hid
        var created = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: Self.mask,
            callback: callback, userInfo: info)
        if created == nil {
            level = .session
            created = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: Self.mask, callback: callback, userInfo: info)
        }
        guard let tap = created, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            stateLock.withLock { $0 = .failed("CGEvent.tapCreate returned nil (Accessibility missing?)") }
            return false
        }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoop = loop
        stateLock.withLock { $0 = .running(level) }
        return true
    }

    /// Stamps trackpad activity for the watchdog: one clock read and one atomic store.
    private func noteActivity(_ event: TapEvent) {
        guard event.isTrackpadActivity else { return }
        activityNanos.store(clock_gettime_nsec_np(CLOCK_UPTIME_RAW), ordering: .relaxed)
    }

    /// Records an unmarked left or right down or up for click gestures (docs/04 §14): one clock
    /// read and one atomic store.
    private func notePress(_ event: TapEvent) {
        guard !event.marked, let buttonActivity else { return }
        switch event.kind {
        case .mouseDown(let button) where button < 2:
            buttonActivity.recordNow(.down, button: button == 0 ? .primary : .secondary)
        case .mouseUp(let button) where button < 2:
            buttonActivity.recordNow(.up, button: button == 0 ? .primary : .secondary)
        default:
            break
        }
    }

    /// Runs the callback body on `event` without a tap and returns whether it swallowed it.
    /// For `mtctl bench` only (docs/11 §6); call it from one thread and never on a started
    /// suppressor.
    package func runCallbackBody(type: CGEventType, event: CGEvent) -> Bool {
        handle(type: type, event: event) == nil
    }

    /// The callback body: O(1), no allocation, no logging.
    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            reenableCount.add(1, ordering: .relaxed)
            return Unmanaged.passUnretained(event)
        }
        let raw = type.rawValue
        let kind = TapEvent.kind(rawType: raw)
        let marked = event.getIntegerValueField(.eventSourceUserData) == marker
        var tapEvent = TapEvent(kind: kind, marked: marked)
        if kind == .scroll {
            tapEvent.scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
            tapEvent.momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        }
        noteActivity(tapEvent)
        notePress(tapEvent)
        var leaked = 0
        let outcome = policy.decide(tapEvent, claim: SuppressionClaim(packed: claimSource()), leaked: &leaked)
        if leaked > 0 { leakCount.add(leaked, ordering: .relaxed) }
        switch outcome {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .swallow(let category):
            switch category {
            case .scroll: scrollCount.add(1, ordering: .relaxed)
            case .momentum: momentumCount.add(1, ordering: .relaxed)
            case .gesture: gestureCount.add(1, ordering: .relaxed)
            case .click: clickCount.add(1, ordering: .relaxed)
            }
            return nil
        }
    }
}
