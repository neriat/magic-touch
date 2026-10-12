import AppKit
import IOKit
import TouchCore
import os

/// Watches the OS events that affect multitouch devices and the engine (docs/03 §5, docs/09 §6):
/// IOKit hot-plug of `AppleMultitouchDevice` services, system sleep and wake, fast user
/// switching and screen lock.
///
/// It only reports events; ``DeviceManager`` and the runtime decide what to do.
@MainActor
public final class DeviceEventMonitor {
    /// An OS event relevant to the devices.
    public enum Event: Sendable, Equatable {
        /// A multitouch device appeared or disappeared.
        case devicesChanged
        /// The system is about to sleep.
        case willSleep
        /// The system woke up.
        case didWake
        /// Another user's session became active (fast user switching).
        case sessionDidResignActive
        /// This user's session became active again.
        case sessionDidBecomeActive
        /// The screen locked.
        case screenLocked
        /// The screen unlocked.
        case screenUnlocked
    }

    /// The distributed notifications of screen lock and unlock.
    static let screenLockedName = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlockedName = Notification.Name("com.apple.screenIsUnlocked")

    /// The IOKit class of multitouch devices.
    static let serviceClass = "AppleMultitouchDevice"

    private let handler: @MainActor (Event) -> Void
    private var notifyPort: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var observers: [any NSObjectProtocol] = []
    private var distributedObservers: [any NSObjectProtocol] = []
    private let logger = Logger(subsystem: "com.magictouch.app", category: "devices")

    /// Creates a monitor that calls `handler` on the main actor.
    public init(handler: @escaping @MainActor (Event) -> Void) {
        self.handler = handler
    }

    /// A monitor that forwards events to `manager`.
    public static func forwarding(to manager: DeviceManager) -> DeviceEventMonitor {
        DeviceEventMonitor { [weak manager] event in
            switch event {
            case .devicesChanged: manager?.devicesDidChange()
            case .willSleep: manager?.systemWillSleep()
            case .didWake: manager?.systemDidWake()
            default: break
            }
        }
    }

    /// Starts watching. Idempotent.
    public func start() {
        guard notifyPort == nil else { return }
        startHotPlug()
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            observe(workspace, NSWorkspace.willSleepNotification, .willSleep),
            observe(workspace, NSWorkspace.didWakeNotification, .didWake),
            observe(workspace, NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive),
        ]
        let distributed = DistributedNotificationCenter.default()
        distributedObservers = [
            observe(distributed, Self.screenLockedName, .screenLocked),
            observe(distributed, Self.screenUnlockedName, .screenUnlocked),
        ]
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: Event)
        -> any NSObjectProtocol
    {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handler(event) }
        }
    }

    /// Stops watching. Call before releasing the monitor.
    public func stop() {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers = []
        for observer in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        distributedObservers = []
        for iterator in iterators {
            IOObjectRelease(iterator)
        }
        iterators = []
        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
        }
        notifyPort = nil
    }

    private func startHotPlug() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            logger.error("IONotificationPortCreate failed; hot-plug is not watched")
            return
        }
        IONotificationPortSetDispatchQueue(port, .main)
        notifyPort = port
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            // IOServiceAddMatchingNotification consumes the matching dictionary.
            let status = IOServiceAddMatchingNotification(
                port, type, IOServiceMatching(Self.serviceClass), deviceEventCallback, refcon, &iterator
            )
            guard status == KERN_SUCCESS else {
                logger.error("IOServiceAddMatchingNotification(\(type, privacy: .public)) failed: \(status)")
                continue
            }
            // Draining the iterator arms the notification; the existing devices are not news.
            Self.drain(iterator)
            iterators.append(iterator)
        }
    }

    fileprivate nonisolated static func drain(_ iterator: io_iterator_t) {
        var service = IOIteratorNext(iterator)
        while service != 0 {
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    fileprivate func deviceSetChanged() {
        logger.info("Multitouch device added or removed")
        handler(.devicesChanged)
    }
}

/// IOKit matching callback. Runs on the main queue (see `IONotificationPortSetDispatchQueue`).
private func deviceEventCallback(_ refcon: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
    DeviceEventMonitor.drain(iterator)
    guard let refcon else { return }
    let monitor = Unmanaged<DeviceEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated {
        monitor.deviceSetChanged()
    }
}
