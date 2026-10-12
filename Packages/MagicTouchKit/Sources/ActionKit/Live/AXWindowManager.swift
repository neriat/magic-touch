import AppKit
import ApplicationServices
import ConfigModel

/// Moves and resizes the frontmost app's focused window through the Accessibility API
/// (docs/05 §2.8). Needs Accessibility.
@MainActor
public final class AXWindowManager: WindowManager {
    /// Frames before the last move, for `restore` (AX coordinates).
    private var savedFrames: [(window: AXUIElement, frame: CGRect)] = []

    /// Creates the manager.
    public init() {}

    /// Performs `command` on the frontmost app's focused window.
    public func perform(_ command: WindowCommand) throws -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { throw ActionError("no frontmost app") }
        let window = try Self.focusedWindow(pid: app.processIdentifier)
        let name = app.localizedName ?? app.bundleIdentifier ?? "app"
        switch command {
        case .minimize:
            try Self.set(window, kAXMinimizedAttribute, true as CFBoolean)
            return "minimized the \(name) window"
        case .close:
            var button: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &button) == .success,
                let button, CFGetTypeID(button) == AXUIElementGetTypeID()
            else { throw ActionError("the \(name) window has no close button") }
            AXUIElementPerformAction(unsafeDowncast(button, to: AXUIElement.self), kAXPressAction as CFString)
            return "closed the \(name) window"
        case .fullscreenToggle:
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value)
            let isFullScreen = (value as? Bool) ?? false
            try Self.set(window, "AXFullScreen", (!isFullScreen) as CFBoolean)
            return "\(isFullScreen ? "left" : "entered") full screen"
        case .restore:
            guard let index = savedFrames.lastIndex(where: { CFEqual($0.window, window) }) else {
                throw ActionError("no saved frame for this window")
            }
            let frame = savedFrames.remove(at: index).frame
            try Self.setFrame(window, frame)
            return "restored to \(Self.describe(frame))"
        default:
            let current = try Self.frame(of: window)
            let screen = Self.screen(containing: current)
            guard let target = Self.target(command, current: current, screen: screen) else {
                throw ActionError("unsupported window command \(command.rawValue)")
            }
            savedFrames.removeAll { CFEqual($0.window, window) }
            savedFrames.append((window, current))
            if savedFrames.count > 50 { savedFrames.removeFirst() }
            try Self.setFrame(window, target)
            return "\(command.rawValue): \(name) window → \(Self.describe(target))"
        }
    }

    /// The target frame (AX coordinates, top-left origin) for a geometry command.
    public static func target(_ command: WindowCommand, current: CGRect, screen: NSScreen) -> CGRect? {
        let visible = axRect(fromCocoa: screen.visibleFrame)
        switch command {
        case .leftHalf:
            return CGRect(x: visible.minX, y: visible.minY, width: visible.width / 2, height: visible.height)
        case .rightHalf:
            return CGRect(x: visible.midX, y: visible.minY, width: visible.width / 2, height: visible.height)
        case .topHalf: return CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height / 2)
        case .bottomHalf:
            return CGRect(x: visible.minX, y: visible.midY, width: visible.width, height: visible.height / 2)
        case .maximize: return visible
        case .center:
            return CGRect(
                x: visible.midX - current.width / 2, y: visible.midY - current.height / 2, width: current.width,
                height: current.height)
        case .nextDisplay:
            let screens = NSScreen.screens
            guard screens.count > 1, let index = screens.firstIndex(of: screen) else { return current }
            let next = axRect(fromCocoa: screens[(index + 1) % screens.count].visibleFrame)
            let relativeX = (current.minX - visible.minX) / max(visible.width, 1)
            let relativeY = (current.minY - visible.minY) / max(visible.height, 1)
            let width = min(current.width, next.width)
            let height = min(current.height, next.height)
            return CGRect(
                x: next.minX + relativeX * next.width, y: next.minY + relativeY * next.height, width: width,
                height: height)
        case .minimize, .close, .fullscreenToggle, .restore:
            return nil
        }
    }

    /// Converts a Cocoa rect (bottom-left origin of the primary screen) to AX coordinates.
    public static func axRect(fromCocoa rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? rect.maxY
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The screen that contains most of an AX-coordinate rect.
    public static func screen(containing rect: CGRect) -> NSScreen {
        let screens = NSScreen.screens
        let best = screens.max { first, second in
            area(axRect(fromCocoa: first.frame).intersection(rect))
                < area(axRect(fromCocoa: second.frame).intersection(rect))
        }
        return best ?? NSScreen.main ?? screens[0]
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }

    /// The focused (or main) window of `pid`.
    public static func focusedWindow(pid: pid_t) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success, let value,
                CFGetTypeID(value) == AXUIElementGetTypeID()
            {
                return unsafeDowncast(value, to: AXUIElement.self)
            }
        }
        throw ActionError(
            AXIsProcessTrusted() ? "the frontmost app has no focused window" : "Accessibility permission is missing")
    }

    /// The frame of a window in AX coordinates.
    public static func frame(of window: AXUIElement) throws -> CGRect {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
            AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
            let positionValue, let sizeValue, CFGetTypeID(positionValue) == AXValueGetTypeID(),
            CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { throw ActionError("could not read the window frame") }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(unsafeDowncast(positionValue, to: AXValue.self), .cgPoint, &position)
        AXValueGetValue(unsafeDowncast(sizeValue, to: AXValue.self), .cgSize, &size)
        return CGRect(origin: position, size: size)
    }

    private static func setFrame(_ window: AXUIElement, _ frame: CGRect) throws {
        var position = frame.origin
        var size = frame.size
        guard let positionValue = AXValueCreate(.cgPoint, &position), let sizeValue = AXValueCreate(.cgSize, &size)
        else { throw ActionError("could not create AX values") }
        // Size, position, size: a window moving to another screen may be clamped by its old one.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        try set(window, kAXPositionAttribute, positionValue)
        try set(window, kAXSizeAttribute, sizeValue)
    }

    private static func set(_ window: AXUIElement, _ attribute: String, _ value: CFTypeRef) throws {
        let error = AXUIElementSetAttributeValue(window, attribute as CFString, value)
        guard error == .success else { throw ActionError("could not set \(attribute) (AX error \(error.rawValue))") }
    }

    static func describe(_ rect: CGRect) -> String {
        "(\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height)))"
    }
}
