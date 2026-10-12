import AppKit
import IOKit
import TouchCore
import os

/// Watches the OS events that affect multitouch devices (docs/03 §5, docs/09 §6):
/// IOKit hot-plug of `AppleMultitouchDevice` services, and system sleep and wake.
///
/// It only reports events; ``DeviceManager`` decides what to do (debounce, restart).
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
    }

    /// The IOKit class of multitouch devices.
    static let serviceClass = "AppleMultitouchDevice"

    private let handler: @MainActor (Event) -> Void
    private var notifyPort: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var observers: [any NSObjectProtocol] = []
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
            }
        }
    }

    /// Starts watching. Idempotent.
    public func start() {
        guard notifyPort == nil else { return }
        startHotPlug()
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handler(.willSleep) }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handler(.didWake) }
            },
        ]
    }

    /// Stops watching. Call before releasing the monitor.
    public func stop() {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers = []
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
