import TouchCore

/// Fake data for SwiftUI previews (docs/10 §9).
@MainActor
public enum PreviewFixtures {
    /// A started source that loops the bundled demo recording.
    public static func demoSource() -> FakeTouchSource {
        let source = FakeTouchSource.demo()
        source.start()
        return source
    }

    /// A source with no devices, as if no trackpad were connected.
    public static func noDeviceSource() -> FakeTouchSource {
        let source = FakeTouchSource(recording: FakeTouchSource.emptyRecording, devices: [], loops: false)
        source.start()
        return source
    }
}
