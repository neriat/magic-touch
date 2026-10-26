import ConfigModel
import RuleEditing
import SwiftUI

/// HUD, haptic and sound, each Inherit, On or Off (docs/07 §3.2 item 7).
struct FeedbackSection: View {
    @Binding var feedback: FeedbackOverride?

    var body: some View {
        Section {
            DisclosureGroup("Feedback") {
                choice("HUD", \.hud)
                choice("Haptic", \.haptic)
                choice("Sound", \.sound)
            }
        }
    }

    private func choice(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<FeedbackOverride, Bool?>) -> some View {
        Picker(
            title,
            selection: Binding(
                get: { feedback?[keyPath: keyPath] },
                set: { value in
                    var updated = feedback ?? FeedbackOverride()
                    updated[keyPath: keyPath] = value
                    feedback = updated == FeedbackOverride() ? nil : updated
                })
        ) {
            Text("Inherit").tag(Bool?.none)
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
        .pickerStyle(.segmented)
    }
}

/// Threshold overrides with Reset to global, priority, cooldown and claim early (docs/07 §3.2 item 8).
struct AdvancedSection: View {
    @Binding var rule: Rule
    let commit: () -> Void
    let defaults: Thresholds

    var body: some View {
        Section {
            DisclosureGroup("Advanced") {
                ForEach(ThresholdField.fields(for: rule.trigger.gesture)) { field in
                    ThresholdSlider(field: field, overrides: overrides, defaults: defaults, commit: commit)
                }
                Stepper(
                    value: Binding(
                        get: { rule.priority },
                        set: {
                            rule.priority = $0
                            commit()
                        }), in: -10...10
                ) {
                    LabeledContent("Priority", value: rule.priority.formatted())
                }
                .help("Higher wins when two rules match the same gesture.")
                Stepper(
                    value: Binding(
                        get: { rule.cooldownMs },
                        set: {
                            rule.cooldownMs = $0
                            commit()
                        }), in: 0...10_000,
                    step: 100
                ) {
                    LabeledContent("Cooldown", value: "\(rule.cooldownMs) ms")
                }
                Picker(
                    "Claim early",
                    selection: Binding(
                        get: { rule.trigger.claimEarly },
                        set: {
                            rule.trigger.claimEarly = $0
                            commit()
                        })
                ) {
                    Text("Default").tag(Bool?.none)
                    Text("On").tag(Bool?.some(true))
                    Text("Off").tag(Bool?.some(false))
                }
                .pickerStyle(.segmented)
                .help("Claim the session as soon as the fingers settle, before the gesture is recognized.")
            }
        }
    }

    private var overrides: Binding<ThresholdOverrides> {
        Binding(
            get: { rule.trigger.thresholds ?? ThresholdOverrides() },
            set: { rule.trigger.thresholds = $0 == ThresholdOverrides() ? nil : $0 })
    }
}

/// One threshold that applies to a gesture.
struct ThresholdField: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let keyPath: WritableKeyPath<ThresholdOverrides, Double?>
    let globalKeyPath: KeyPath<Thresholds, Double>
    let range: ClosedRange<Double>
    let unit: Unit

    enum Unit { case seconds, percent, ratio, degrees }

    static var settle: ThresholdField {
        ThresholdField(
            id: "settle", title: "Settle time", keyPath: \.settleTime, globalKeyPath: \.settleTime,
            range: 0.02...0.3, unit: .seconds)
    }

    // swiftlint:disable:next function_body_length
    static func fields(for gesture: ConfigModel.Gesture) -> [ThresholdField] {
        let tapDuration = ThresholdField(
            id: "tapMaxDuration", title: "Longest tap", keyPath: \.tapMaxDuration, globalKeyPath: \.tapMaxDuration,
            range: 0.05...0.6, unit: .seconds)
        let tapMovement = ThresholdField(
            id: "tapMaxMovement", title: "Most movement", keyPath: \.tapMaxMovement, globalKeyPath: \.tapMaxMovement,
            range: 0.005...0.1, unit: .percent)
        switch gesture {
        case .tap, .tipTap: return [settle, tapDuration, tapMovement]
        case .doubleTap:
            return [
                settle, tapDuration, tapMovement,
                ThresholdField(
                    id: "doubleTapInterval", title: "Gap between taps", keyPath: \.doubleTapInterval,
                    globalKeyPath: \.doubleTapInterval, range: 0.1...0.8, unit: .seconds),
            ]
        case .longPress:
            return [
                settle, tapMovement,
                ThresholdField(
                    id: "longPressDuration", title: "Hold for", keyPath: \.longPressDuration,
                    globalKeyPath: \.longPressDuration, range: 0.2...3, unit: .seconds),
            ]
        case .click, .doubleClick, .longClick:
            return clickFields(for: gesture)
        case .swipe, .edgeSwipe:
            var fields = [
                settle,
                ThresholdField(
                    id: "swipeMinDistance", title: "Distance", keyPath: \.swipeMinDistance,
                    globalKeyPath: \.swipeMinDistance, range: 0.03...0.5, unit: .percent),
                ThresholdField(
                    id: "swipeMaxDuration", title: "Longest swipe", keyPath: \.swipeMaxDuration,
                    globalKeyPath: \.swipeMaxDuration, range: 0.1...2, unit: .seconds),
                ThresholdField(
                    id: "swipeDirectionRatio", title: "Straightness", keyPath: \.swipeDirectionRatio,
                    globalKeyPath: \.swipeDirectionRatio, range: 1...5, unit: .ratio),
            ]
            if case .edgeSwipe = gesture {
                fields.append(
                    ThresholdField(
                        id: "edgeWidth", title: "Edge band", keyPath: \.edgeWidth, globalKeyPath: \.edgeWidth,
                        range: 0.01...0.2, unit: .percent))
            }
            return fields
        case .slide:
            return [
                settle,
                ThresholdField(
                    id: "slideActivation", title: "Start after", keyPath: \.slideActivation,
                    globalKeyPath: \.slideActivation, range: 0.005...0.1, unit: .percent),
                ThresholdField(
                    id: "slideStep", title: "Step", keyPath: \.slideStep, globalKeyPath: \.slideStep,
                    range: 0.01...0.2, unit: .percent),
            ]
        case .pinch:
            return [
                settle,
                ThresholdField(
                    id: "pinchMinScale", title: "Spread change", keyPath: \.pinchMinScale,
                    globalKeyPath: \.pinchMinScale, range: 0.05...1, unit: .percent),
            ]
        case .rotate:
            return [
                settle,
                ThresholdField(
                    id: "rotateMinAngleDeg", title: "Angle", keyPath: \.rotateMinAngleDeg,
                    globalKeyPath: \.rotateMinAngleDeg, range: 5...90, unit: .degrees),
            ]
        case .unsupported:
            return [settle]
        }
    }

    /// The click family's thresholds (docs/04 §5.1).
    static func clickFields(for gesture: ConfigModel.Gesture) -> [ThresholdField] {
        let movement = ThresholdField(
            id: "clickMaxMovement", title: "Movement while pressed", keyPath: \.clickMaxMovement,
            globalKeyPath: \.clickMaxMovement, range: 0.005...0.1, unit: .percent)
        let duration = ThresholdField(
            id: "clickMaxDuration", title: "Longest click", keyPath: \.clickMaxDuration,
            globalKeyPath: \.clickMaxDuration, range: 0.1...2, unit: .seconds)
        switch gesture {
        case .doubleClick:
            return [
                settle, duration, movement,
                ThresholdField(
                    id: "doubleClickInterval", title: "Gap between clicks", keyPath: \.doubleClickInterval,
                    globalKeyPath: \.doubleClickInterval, range: 0.1...0.8, unit: .seconds),
            ]
        case .longClick:
            return [
                settle, movement,
                ThresholdField(
                    id: "longClickDuration", title: "Hold for", keyPath: \.longClickDuration,
                    globalKeyPath: \.longClickDuration, range: 0.2...3, unit: .seconds),
            ]
        default:
            return [settle, duration, movement]
        }
    }

    func format(_ value: Double) -> String {
        switch unit {
        case .seconds: "\(Int((value * 1000).rounded())) ms"
        case .percent: value.formatted(.percent.precision(.fractionLength(0...1)))
        case .ratio: value.formatted(.number.precision(.fractionLength(1))) + "×"
        case .degrees: "\(Int(value.rounded()))°"
        }
    }
}

/// A threshold slider: the global value until the user moves it, then an override with
/// "Reset to global".
struct ThresholdSlider: View {
    let field: ThresholdField
    @Binding var overrides: ThresholdOverrides
    let defaults: Thresholds
    let commit: () -> Void
    @State private var value: Double?

    var body: some View {
        let override = overrides[keyPath: field.keyPath]
        let shown = value ?? override ?? defaults[keyPath: field.globalKeyPath]
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(field.title) {
                HStack {
                    Text(field.format(shown)).monospacedDigit()
                        .foregroundStyle(override == nil ? .secondary : .primary)
                    if override != nil {
                        Button("Reset to global") {
                            overrides[keyPath: field.keyPath] = nil
                            commit()
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }
            Slider(
                value: Binding(get: { shown }, set: { value = $0 }), in: field.range,
                onEditingChanged: { editing in
                    guard !editing, let value else { return }
                    overrides[keyPath: field.keyPath] = (value * 1000).rounded() / 1000
                    self.value = nil
                    commit()
                }
            )
            .accessibilityLabel(Text(field.title))
            .accessibilityValue(Text(field.format(shown)))
        }
    }
}

#Preview("Advanced") {
    @Previewable @State var rule = PreviewData.rule("Volume Strip")
    Form {
        FeedbackSection(feedback: $rule.feedback)
        AdvancedSection(rule: $rule, commit: {}, defaults: Thresholds())
    }
    .formStyle(.grouped)
    .frame(width: 480, height: 600)
}
