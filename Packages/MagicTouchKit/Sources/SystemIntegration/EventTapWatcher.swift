import AppKit
import CoreGraphics

/// An event seen by ``EventTapWatcher``.
public struct ObservedEvent: Sendable, Hashable, Codable {
    /// The event type name, such as `otherMouseDown`, `keyDown` or `systemDefined`.
    public var type: String
    /// Whether it carries the Magic Touch marker.
    public var marked: Bool
    /// Whether it carries the test marker (`mtctl probe scroll`).
    public var test: Bool = false
    /// Whether the watcher dropped it (swallow mode).
    public var swallowed: Bool
    /// The key code of key events.
    public var keyCode: Int?
    /// The modifier names of key and mouse events, such as `["cmd"]`.
    public var modifiers: [String]
    /// The button number of mouse events.
    public var button: Int?
    /// The click state of mouse events.
    public var clickState: Int?
    /// The NX key type of system-defined media key events.
    public var systemKey: Int?
    /// Whether a system key event is a press (`true`) or release.
    public var systemKeyDown: Bool?
    /// The vertical delta of scroll events (lines or pixels).
    public var scrollDY: Int?

    /// One line for `mtctl watch-events`, such as `otherMouseDown button=2 click=1 [MTCH] swallowed`.
    public var line: String {
        var parts = [type]
        if let keyCode { parts.append("keyCode=\(keyCode)") }
        if let button { parts.append("button=\(button)") }
        if let clickState { parts.append("click=\(clickState)") }
        if let systemKey { parts.append("nxKey=\(systemKey) \(systemKeyDown == true ? "down" : "up")") }
        if let scrollDY { parts.append("dy=\(scrollDY)") }
        if !modifiers.isEmpty { parts.append("flags=\(modifiers.joined(separator: "+"))") }
        if marked { parts.append("[MTCH]") }
        if test { parts.append("[TEST]") }
        if swallowed { parts.append("swallowed") }
        return parts.joined(separator: " ")
    }
}

/// An event tap for `mtctl watch-events` (docs/13 §2): it reports the events Magic Touch posts
/// (found by their marker) and, with `swallow`, drops them so they never reach any app. Events
/// with the test marker (`mtctl probe scroll`) are reported and swallowed the same way.
///
/// The tap sits at the session level, so every event posted to the HID tap passes through it
/// before an app sees it. It runs on the main run loop. Creating it needs Accessibility.
public final class EventTapWatcher: @unchecked Sendable {
    /// Why the tap could not start.
    public struct StartError: Error, CustomStringConvertible {
        /// The message.
        public let description: String
    }

    private let marker: Int64
    private let testMarker: Int64?
    private let all: Bool
    private let swallow: Bool
    private let handler: @Sendable (ObservedEvent) -> Void
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// Creates a watcher.
    ///
    /// - Parameters:
    ///   - marker: The `eventSourceUserData` value of Magic Touch's events.
    ///   - testMarker: The value of the suppression test's scroll events, treated like marked ones.
    ///   - all: Report every event, not only marked ones.
    ///   - swallow: Drop marked events (they are reported, then never delivered).
    ///   - handler: Called on the main thread for each reported event.
    public init(
        marker: Int64, testMarker: Int64? = nil, all: Bool, swallow: Bool,
        handler: @escaping @Sendable (ObservedEvent) -> Void
    ) {
        self.marker = marker
        self.testMarker = testMarker
        self.all = all
        self.swallow = swallow
        self.handler = handler
    }

    /// The event types the watcher listens to.
    static let mask: CGEventMask = {
        let types: [UInt32] = [
            CGEventType.keyDown.rawValue, CGEventType.keyUp.rawValue, CGEventType.leftMouseDown.rawValue,
            CGEventType.leftMouseUp.rawValue, CGEventType.rightMouseDown.rawValue, CGEventType.rightMouseUp.rawValue,
            CGEventType.otherMouseDown.rawValue, CGEventType.otherMouseUp.rawValue, CGEventType.scrollWheel.rawValue,
            14,  // NSSystemDefined (media and brightness keys)
        ]
        return types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
    }()

    /// Installs the tap on the main run loop.
    public func start() throws {
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let watcher = Unmanaged<EventTapWatcher>.fromOpaque(userInfo).takeUnretainedValue()
            return watcher.handle(type: type, event: event)
        }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: Self.mask,
                callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            throw StartError(
                description: "could not create the event tap; grant Accessibility to the terminal app running mtctl")
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
    }

    /// Removes the tap.
    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let userData = event.getIntegerValueField(.eventSourceUserData)
        let marked = userData == marker
        let test = testMarker.map { userData == $0 } ?? false
        guard marked || test || all else { return Unmanaged.passUnretained(event) }
        let drop = (marked || test) && swallow
        var observed = Self.describe(type: type, event: event, marked: marked, swallowed: drop)
        observed.test = test
        handler(observed)
        return drop ? nil : Unmanaged.passUnretained(event)
    }

    static func describe(type: CGEventType, event: CGEvent, marked: Bool, swallowed: Bool) -> ObservedEvent {
        var observed = ObservedEvent(
            type: name(of: type), marked: marked, swallowed: swallowed, modifiers: modifierNames(event.flags))
        switch type {
        case .keyDown, .keyUp:
            observed.keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            observed.button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            observed.clickState = Int(event.getIntegerValueField(.mouseEventClickState))
        case .scrollWheel:
            observed.scrollDY = Int(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        default:
            if type.rawValue == 14, let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 {
                observed.systemKey = (nsEvent.data1 & 0xFFFF_0000) >> 16
                observed.systemKeyDown = ((nsEvent.data1 & 0xFF00) >> 8) == 0xA
                observed.modifiers = []
            }
        }
        return observed
    }

    static func name(of type: CGEventType) -> String {
        switch type {
        case .keyDown: "keyDown"
        case .keyUp: "keyUp"
        case .leftMouseDown: "leftMouseDown"
        case .leftMouseUp: "leftMouseUp"
        case .rightMouseDown: "rightMouseDown"
        case .rightMouseUp: "rightMouseUp"
        case .otherMouseDown: "otherMouseDown"
        case .otherMouseUp: "otherMouseUp"
        case .scrollWheel: "scrollWheel"
        default: type.rawValue == 14 ? "systemDefined" : "type\(type.rawValue)"
        }
    }

    static func modifierNames(_ flags: CGEventFlags) -> [String] {
        var names: [String] = []
        if flags.contains(.maskControl) { names.append("ctrl") }
        if flags.contains(.maskAlternate) { names.append("opt") }
        if flags.contains(.maskShift) { names.append("shift") }
        if flags.contains(.maskCommand) { names.append("cmd") }
        return names
    }
}
