import Foundation
import GestureEngine
import TouchCore

/// A readable script that generates touch frames at 120 Hz (docs/11 §2).
///
/// ```swift
/// let frames = TouchScript(device: .builtIn16)
///     .down(fingers: 2, at: (0.90, 0.30), spacing: 0.05)
///     .wait(0.05)
///     .move(by: (0, 0.25), over: 0.30)
///     .up()
///     .frames()
/// ```
///
/// Physical clicks (docs/04 §14) are ``press(button:)`` and ``release()``; a script with
/// presses is read with ``inputs()``, which interleaves the frames and the presses by time.
///
/// Every call returns a new script, so steps chain. Positions are normalized (origin
/// bottom-left). The first frame is at ``startTime``; each step emits frames
/// ``frameInterval`` apart.
public struct TouchScript: Sendable {
    /// A device preset: its aspect ratio and whether it is built in.
    public enum Device: Sendable, Hashable {
        /// A 14-inch MacBook Pro trackpad (about 125 × 77 mm).
        case builtIn14
        /// A 16-inch MacBook Pro trackpad (about 160 × 100 mm).
        case builtIn16
        /// A Magic Trackpad (about 160 × 115 mm).
        case magicTrackpad
        /// Any surface.
        case custom(aspectRatio: Float, isBuiltIn: Bool)

        /// The engine traits of the device.
        public var traits: DeviceTraits {
            switch self {
            case .builtIn14: DeviceTraits(aspectRatio: 124.8 / 76.8, isBuiltIn: true)
            case .builtIn16: DeviceTraits(aspectRatio: 1.6, isBuiltIn: true)
            case .magicTrackpad: DeviceTraits(aspectRatio: 160.0 / 115.0, isBuiltIn: false)
            case .custom(let aspectRatio, let isBuiltIn): DeviceTraits(aspectRatio: aspectRatio, isBuiltIn: isBuiltIn)
            }
        }
    }

    private struct Contact: Sendable {
        var id: Int32
        var position: SIMD2<Double>
        var size: Float
        var majorAxis: Float
        var isHover: Bool
        var isNew = true
        var moved = false
    }

    /// The device preset.
    public let device: Device
    /// The device ID put on every frame.
    public let deviceID: UInt64
    /// The time of the first frame.
    public let startTime: Double
    /// The time between frames (1/120 s).
    public let frameInterval: Double

    private var time: Double
    private var started = false
    private var contacts: [Contact] = []
    private var nextID: Int32 = 1
    private var output: [TouchFrame] = []
    private var buttons: [ButtonEvent] = []
    private var heldButton: ButtonEvent.Button?
    private var staggerInterval: Double = 0
    private var jitterAmplitude: Double = 0
    private var randomState: UInt64 = 0x9E37_79B9_7F4A_7C15

    /// Creates an empty script.
    public init(device: Device = .builtIn16, deviceID: UInt64 = 1, startTime: Double = 100, rate: Double = 120) {
        self.device = device
        self.deviceID = deviceID
        self.startTime = startTime
        self.frameInterval = 1 / rate
        self.time = startTime
    }

    /// The generated frames.
    public func frames() -> [TouchFrame] { output }

    /// The presses and releases.
    public func buttonEvents() -> [ButtonEvent] { buttons }

    /// The frames and the presses and releases, in time order (a press right after the frame
    /// it follows).
    public func inputs() -> [EngineInput] {
        (output.map(EngineInput.frame) + buttons.map(EngineInput.button)).enumerated()
            .sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }
            .map(\.element)
    }

    /// The time of the last emitted frame.
    public var currentTime: Double { time }

    // MARK: - Fingers down

    /// Puts `fingers` fingers down in a horizontal row centred on `point`.
    public func down(fingers: Int, at point: (Double, Double), spacing: Double = 0.05, size: Float = 1) -> TouchScript {
        let offset = Double(fingers - 1) / 2
        let points = (0..<fingers).map { (point.0 + (Double($0) - offset) * spacing, point.1) }
        return down(at: points, size: size)
    }

    /// Puts one finger down at each point. After ``stagger(ms:)`` they land one after another.
    public func down(at points: [(Double, Double)], size: Float = 1) -> TouchScript {
        var script = self
        for (index, point) in points.enumerated() {
            if index > 0 && script.staggerInterval > 0 { script = script.wait(script.staggerInterval) }
            script.addContact(at: point, size: size, majorAxis: 12, hover: false)
            if index == points.count - 1 || script.staggerInterval > 0 { script.emit() }
        }
        script.staggerInterval = 0
        return script
    }

    /// Makes the next ``down(at:size:)`` land the fingers `ms` milliseconds apart.
    public func stagger(ms: Double) -> TouchScript {
        var script = self
        script.staggerInterval = ms / 1000
        return script
    }

    /// Adds a resting palm (a large contact) at `point`.
    public func palm(at point: (Double, Double)) -> TouchScript {
        var script = self
        script.addContact(at: point, size: 2.5, majorAxis: 40, hover: false)
        script.emit()
        return script
    }

    /// Adds a hovering contact at `point`.
    public func hover(at point: (Double, Double)) -> TouchScript {
        var script = self
        script.addContact(at: point, size: 0.5, majorAxis: 10, hover: true)
        script.emit()
        return script
    }

    // MARK: - Time and movement

    /// Holds still for `seconds`, emitting frames.
    public func wait(_ seconds: Double) -> TouchScript {
        var script = self
        for _ in 0..<script.frameCount(seconds) { script.emit(advance: true) }
        return script
    }

    /// Advances time by `seconds` without emitting frames (missed frames).
    public func pause(_ seconds: Double) -> TouchScript {
        var script = self
        script.time += seconds
        return script
    }

    /// Moves every finger (or the ones at `indices`, in landing order) by `delta` over
    /// `seconds`, in equal steps.
    public func move(by delta: (Double, Double), over seconds: Double, fingers indices: [Int]? = nil) -> TouchScript {
        var script = self
        let steps = max(1, script.frameCount(seconds))
        let step = SIMD2(delta.0, delta.1) / Double(steps)
        let selected = Set(indices ?? Array(script.contacts.indices))
        for _ in 0..<steps {
            for index in script.contacts.indices where selected.contains(index) && !script.contacts[index].isHover {
                script.contacts[index].position += step
                script.contacts[index].moved = true
            }
            script.emit(advance: true)
        }
        return script
    }

    /// Spreads every finger away from (factor > 1) or toward (factor < 1) their centroid until
    /// the spread is `factor` times what it was, over `seconds` (a pinch).
    public func scale(by factor: Double, over seconds: Double) -> TouchScript {
        transform(over: seconds) { offset, fraction in offset * (1 + (factor - 1) * fraction) }
    }

    /// Turns every finger around their centroid by `degrees` (counter-clockwise positive, on the
    /// device's true geometry), over `seconds`.
    public func rotate(by degrees: Double, over seconds: Double) -> TouchScript {
        transform(over: seconds) { offset, fraction in
            let angle = degrees * fraction * .pi / 180
            return SIMD2(
                offset.x * cos(angle) - offset.y * sin(angle), offset.x * sin(angle) + offset.y * cos(angle))
        }
    }

    /// Moves the fingers so that, at each step, each one's offset from the start centroid (in
    /// short-axis units) is `body(startOffset, fraction)`.
    private func transform(
        over seconds: Double, _ body: (SIMD2<Double>, Double) -> SIMD2<Double>
    ) -> TouchScript {
        var script = self
        let steps = max(1, script.frameCount(seconds))
        let indices = script.contacts.indices.filter { !script.contacts[$0].isHover }
        guard !indices.isEmpty else { return script }
        let aspect = Double(device.traits.aspectRatio)
        let scale = aspect >= 1 ? SIMD2(aspect, 1) : SIMD2(1, 1 / aspect)
        let centroid =
            indices.map { script.contacts[$0].position }.reduce(SIMD2<Double>.zero, +) / Double(indices.count)
        let offsets = indices.map { (script.contacts[$0].position - centroid) * scale }
        for step in 1...steps {
            let fraction = Double(step) / Double(steps)
            for (offset, index) in zip(offsets, indices) {
                script.contacts[index].position = centroid + body(offset, fraction) / scale
                script.contacts[index].moved = true
            }
            script.emit(advance: true)
        }
        return script
    }

    /// Adds deterministic noise of up to `amplitude` to every following reported position.
    public func jitter(amplitude: Double) -> TouchScript {
        var script = self
        script.jitterAmplitude = amplitude
        return script
    }

    // MARK: - Fingers up

    /// Lifts every contact (`ms` apart, in landing order, with a stagger), then sends the
    /// empty frame that MultitouchSupport sends after the last lift.
    public func up(stagger ms: Double = 0) -> TouchScript {
        var script = self
        if ms > 0 {
            while !script.contacts.isEmpty {
                script = script.lift(count: 1, fromStart: true)
                if !script.contacts.isEmpty { script = script.wait(ms / 1000) }
            }
        } else {
            script.emit(advance: true, ending: Set(script.contacts.map(\.id)))
        }
        script.emit(advance: true)
        return script
    }

    /// Lifts `count` contacts: the last ones to land, or the first ones with `fromStart`.
    public func lift(count: Int, fromStart: Bool = false) -> TouchScript {
        var script = self
        let ids = fromStart ? script.contacts.prefix(count).map(\.id) : script.contacts.suffix(count).map(\.id)
        script.emit(advance: true, ending: Set(ids))
        return script
    }

    /// Down, hold, up: a tap that lasts about `duration`.
    public func tap(fingers: Int, at point: (Double, Double), duration: Double = 0.08, spacing: Double = 0.05)
        -> TouchScript
    {
        down(fingers: fingers, at: point, spacing: spacing).wait(max(0, duration - frameInterval)).up()
    }

    // MARK: - Physical clicks

    /// Presses the pad (a physical click) just after the current frame (docs/04 §14).
    public func press(button: ButtonEvent.Button = .primary) -> TouchScript {
        var script = self
        script.buttons.append(ButtonEvent(timestamp: script.time + Self.buttonOffset, phase: .down, button: button))
        script.heldButton = button
        return script
    }

    /// Releases the pad just after the current frame.
    public func release() -> TouchScript {
        var script = self
        script.buttons.append(
            ButtonEvent(timestamp: script.time + Self.buttonOffset, phase: .up, button: script.heldButton ?? .primary))
        script.heldButton = nil
        return script
    }

    /// Fingers down, a press held for `hold`, the release, fingers up: a physical click.
    public func click(
        fingers: Int, at point: (Double, Double), hold: Double = 0.08, spacing: Double = 0.05,
        button: ButtonEvent.Button = .primary
    ) -> TouchScript {
        down(fingers: fingers, at: point, spacing: spacing).wait(0.05).press(button: button).wait(hold).release()
            .wait(0.03).up()
    }

    /// Fingers down, two clicks `gap` apart (release to press) with the fingers resting, fingers up.
    public func doubleClick(
        fingers: Int, at point: (Double, Double), hold: Double = 0.08, gap: Double = 0.15, spacing: Double = 0.05
    ) -> TouchScript {
        down(fingers: fingers, at: point, spacing: spacing).wait(0.05).press().wait(hold).release().wait(gap)
            .press().wait(hold).release().wait(0.03).up()
    }

    /// Presses land this long after the frame they follow.
    static let buttonOffset = 0.001

    /// Merges the frames of several scripts by timestamp (for device interleaving).
    public static func merge(_ scripts: [TouchScript]) -> [TouchFrame] {
        scripts.flatMap { $0.frames() }.enumerated()
            .sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }
            .map(\.element)
    }

    // MARK: - Frame generation

    private func frameCount(_ seconds: Double) -> Int {
        Int((seconds / frameInterval).rounded())
    }

    private mutating func addContact(at point: (Double, Double), size: Float, majorAxis: Float, hover: Bool) {
        contacts.append(
            Contact(id: nextID, position: SIMD2(point.0, point.1), size: size, majorAxis: majorAxis, isHover: hover))
        nextID += 1
    }

    private mutating func noise() -> Double {
        guard jitterAmplitude > 0 else { return 0 }
        randomState = randomState &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let unit = Double(randomState >> 11) / Double(1 << 53)
        return (unit * 2 - 1) * jitterAmplitude
    }

    /// Emits one frame. With `advance`, time moves forward one interval first (the very first
    /// frame is always at ``startTime``).
    private mutating func emit(advance: Bool = false, ending: Set<Int32> = []) {
        if advance && started { time += frameInterval }
        if !started && !advance { time = max(time, startTime) }
        started = true
        var touches: [TouchPoint] = []
        for index in contacts.indices {
            let contact = contacts[index]
            let phase: TouchPhase
            if contact.isHover {
                phase = .hovering
            } else if ending.contains(contact.id) {
                phase = .ended
            } else if contact.isNew {
                phase = .began
            } else {
                phase = contact.moved ? .moved : .stationary
            }
            let position = SIMD2(Float(contact.position.x + noise()), Float(contact.position.y + noise()))
            touches.append(
                TouchPoint(
                    id: contact.id, phase: phase, position: position, size: contact.size, majorAxis: contact.majorAxis,
                    minorAxis: contact.majorAxis * 0.8))
            contacts[index].isNew = false
            contacts[index].moved = false
        }
        contacts.removeAll { ending.contains($0.id) }
        output.append(
            TouchFrame(deviceID: deviceID, timestamp: time, frameNumber: Int32(output.count), touches: touches))
    }
}
