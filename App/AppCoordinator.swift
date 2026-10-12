import MTSBridge
import Observation
import SystemIntegration
import TouchCore

/// The composition root (docs/02 §3). Created once by the app and shared with the views
/// through the environment.
///
/// M1 owns touch input only: the device manager (or a fake source in UI tests) and the OS
/// event monitor that drives hot-plug and sleep/wake. The engine, actions and the rest arrive
/// in later milestones.
@MainActor
@Observable
final class AppCoordinator {
    /// Where touch frames come from.
    let touchSource: any TouchSource

    @ObservationIgnored private let deviceMonitor: DeviceEventMonitor?

    /// Creates the coordinator. With `--uitest`, a fake source replaces the hardware.
    init(arguments: [String] = CommandLine.arguments) {
        if arguments.contains("--uitest") {
            touchSource = FakeTouchSource.demo(loops: false, autoplay: false)
            deviceMonitor = nil
        } else {
            let manager = DeviceManager(provider: MultitouchBridge.shared)
            touchSource = manager
            deviceMonitor = DeviceEventMonitor.forwarding(to: manager)
        }
    }

    /// Starts touch input and the OS event monitor.
    func start() {
        Log.app.info("Starting touch input")
        touchSource.start()
        deviceMonitor?.start()
    }
}
