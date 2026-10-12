#if DEBUG
    import Darwin
    import TouchCore

    // DANGEROUS — DEBUG builds only. Reproduces the pre-1.0.1 device handling (an unconditional
    // `MTDeviceStart` on attach, `MTDeviceStop` on detach) so the root cause of "the built-in
    // trackpad lost its system gestures" can be confirmed deliberately (docs/03 §5.1). Used only
    // by `mtctl dump --legacy-stop`. Never call it from the app or from tests.

    extension MultitouchBridge {
        /// DANGEROUS: attaches `device` and calls `MTDeviceStart(ref, 0)` even when this process
        /// started it before. Only for `mtctl dump --legacy-stop`.
        @discardableResult
        public func legacyAttachDANGEROUS(_ device: MTDevice, sink: any FrameSink) -> Bool {
            attach(device, sink: sink, alwaysStart: true)
        }

        /// DANGEROUS: unregisters every callback **and calls `MTDeviceStop`** on each device, as
        /// builds before 1.0.1 did. This can leave a trackpad without system gestures until a
        /// restart (or sleep/wake). Only for `mtctl dump --legacy-stop`.
        public func legacyDetachAllAndStopDANGEROUS() {
            let devices = detach(where: { _ in true })
            typealias StopFunction = @convention(c) (UnsafeMutableRawPointer?) -> Int32
            guard let handle = dlopen(Self.frameworkPath, RTLD_NOW | RTLD_NOLOAD),
                let symbol = dlsym(handle, "MTDeviceStop")
            else {
                logger.error("legacy stop: MTDeviceStop could not be resolved")
                return
            }
            let stop = unsafeBitCast(symbol, to: StopFunction.self)
            for device in devices {
                _ = stop(device.ref)
                logger.warning("LEGACY: called MTDeviceStop on device \(device.id, privacy: .public)")
            }
        }
    }
#endif
