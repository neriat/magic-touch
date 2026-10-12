import ConfigModel
import GestureEngine
import MTSBridge
import Observation
import SystemIntegration
import TouchCore

/// The composition root (docs/02 §3). Created once by the app and shared with the views
/// through the environment.
///
/// M2 owns touch input and the gesture engine: frames from the device manager (or a fake source
/// in UI tests) feed the engine, which runs the hard-coded ``TestRuleSet``. Every gesture event
/// and diagnostic is written to the unified log (category `engine`); actions are not executed
/// yet (M3).
@MainActor
@Observable
final class AppCoordinator {
    /// Where touch frames come from.
    let touchSource: any TouchSource
    /// The gesture engine.
    @ObservationIgnored let engine: GestureEngine

    @ObservationIgnored private let deviceMonitor: DeviceEventMonitor?
    @ObservationIgnored private var outputTask: Task<Void, Never>?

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
        engine = GestureEngine()
    }

    /// Starts touch input, the OS event monitor and the engine.
    func start() {
        Log.app.info("Starting touch input and the gesture engine")
        startEngine()
        touchSource.start()
        deviceMonitor?.start()
    }

    private func startEngine() {
        let engine = engine
        let frames = touchSource.hub.frames()
        let context = engineContext()
        outputTask = Task.detached(priority: .utility) {
            await engine.update(ruleSet: CompiledRuleSet(config: TestRuleSet.config))
            await engine.update(context: context)
            await engine.start(frames: frames)
            for await output in engine.outputs {
                EngineEventLogger.log(output)
            }
        }
        observeDevices()
    }

    /// The engine context: global dry run (actions arrive in M3) and the devices' geometry.
    private func engineContext() -> EngineContext {
        var context = EngineContext(dryRun: true)
        for device in touchSource.devices {
            context.devices[device.id] = DeviceTraits(device)
        }
        return context
    }

    /// Pushes the device geometry to the engine whenever the device list changes.
    private func observeDevices() {
        withObservationTracking {
            _ = touchSource.devices
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let context = engineContext()
                let engine = engine
                Task { await engine.update(context: context) }
                observeDevices()
            }
        }
    }
}
