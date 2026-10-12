import CMultitouch
import Dispatch
import TouchCore

// The frame callback path (docs/03 §3). Runs on the MultitouchSupport thread.

extension MultitouchBridge {
    fileprivate enum Outcome {
        case deliver(any FrameSink, TouchFrame)
        case failed((@Sendable (String) -> Void)?)
        case ignore
    }

    /// Handles one contact frame. Called on the MultitouchSupport thread, so it does only
    /// O(touches) work under the lock and calls the sink outside it.
    func handleFrame(
        device: MTDeviceRef?,
        touches: UnsafeMutablePointer<MTTouch>?,
        count: Int32,
        timestamp: Double,
        frameNumber: Int32
    ) {
        guard let device else { return }
        let key = UInt(bitPattern: device)
        let buffer = UnsafeBufferPointer(start: touches, count: touches == nil ? 0 : max(0, Int(count)))
        let outcome: Outcome = state.withLock { state in
            guard !state.isDisabled, state.attached[key] != nil else { return .ignore }
            if state.attached[key]?.sanity.verdict == .checking {
                state.attached[key]?.sanity.inspect(buffer)
                if state.attached[key]?.sanity.verdict == .failed {
                    state.isDisabled = true
                    return .failed(state.failureHandler)
                }
            }
            guard let deviceID = state.attached[key]?.device.id,
                let frame = state.attached[key]?.converter.convert(
                    buffer, deviceID: deviceID, timestamp: timestamp, frameNumber: frameNumber
                ),
                let sink = state.attached[key]?.sink
            else { return .ignore }
            return .deliver(sink, frame)
        }
        switch outcome {
        case .deliver(let sink, let frame):
            sink.receive(frame)
        case .failed(let handler):
            // Unregistering from inside the device's own callback can deadlock; hop off the MT thread.
            DispatchQueue.global(qos: .utility).async { [self] in
                logger.error("MTTouch layout sanity check failed; disabling touch input")
                detachAll()  // unregister only; never stop (docs/03 §5.1)
                handler?(LoadError.layoutMismatch.description)
            }
        case .ignore:
            break
        }
    }
}

/// The single C callback registered for every device (docs/03 §3). Must return 0.
func mtFrameCallback(
    _ device: MTDeviceRef?,
    _ touches: UnsafeMutablePointer<MTTouch>?,
    _ count: Int32,
    _ timestamp: Double,
    _ frame: Int32
) -> Int32 {
    MultitouchBridge.shared.handleFrame(
        device: device, touches: touches, count: count, timestamp: timestamp, frameNumber: frame
    )
    return 0
}
