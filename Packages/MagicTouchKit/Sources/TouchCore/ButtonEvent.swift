/// A physical press or release of the trackpad (docs/04 §14).
///
/// `MTTouch` carries no button state, so presses come from the event tap (an unmarked mouse
/// down or up) through ``ButtonActivityCell``. Tests, `mtctl simulate` and `mtctl replay` feed
/// them to the engine directly.
public struct ButtonEvent: Sendable, Hashable, Codable {
    /// Down or up.
    public enum Phase: String, Sendable, Hashable, Codable {
        /// The pad was pressed.
        case down
        /// The pad was released.
        case up
    }

    /// Which button the system made of the press.
    public enum Button: String, Sendable, Hashable, Codable {
        /// A left click.
        case primary
        /// A secondary (right) click: two fingers or a corner click.
        case secondary
    }

    /// When it happened, in the frame timebase (seconds).
    public var timestamp: Double
    /// Down or up.
    public var phase: Phase
    /// The button.
    public var button: Button

    /// Creates an event.
    public init(timestamp: Double, phase: Phase, button: Button = .primary) {
        self.timestamp = timestamp
        self.phase = phase
        self.button = button
    }
}

/// An input the engine processes: a touch frame or a press/release (docs/04 §14).
public enum EngineInput: Sendable, Hashable {
    /// A touch frame.
    case frame(TouchFrame)
    /// A physical press or release.
    case button(ButtonEvent)

    /// The input's time (frame timebase).
    public var timestamp: Double {
        switch self {
        case .frame(let frame): frame.timestamp
        case .button(let event): event.timestamp
        }
    }
}
