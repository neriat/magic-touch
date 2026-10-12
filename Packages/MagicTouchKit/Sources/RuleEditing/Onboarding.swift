import ConfigModel
import ConfigStore
import Foundation

/// A page of the onboarding wizard (docs/07 §7, Phase 2 G5).
public enum OnboardingStep: Int, CaseIterable, Sendable, Comparable, Identifiable {
    /// What Magic Touch does.
    case welcome
    /// Accessibility, polled until it is granted.
    case accessibility
    /// Input Monitoring (optional, for ignore-after-typing).
    case inputMonitoring
    /// The built-in gestures that collide with the Starter Pack.
    case builtInGestures
    /// Which Starter Pack rules to turn on.
    case starterPack
    /// "Try a 3-finger tap".
    case done

    /// The step's ID.
    public var id: Int { rawValue }

    /// Orders steps by position.
    public static func < (lhs: OnboardingStep, rhs: OnboardingStep) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The page title.
    public var title: String {
        switch self {
        case .welcome: "Welcome to Magic Touch"
        case .accessibility: "Allow Accessibility"
        case .inputMonitoring: "Input Monitoring (optional)"
        case .builtInGestures: "Built-in Gestures"
        case .starterPack: "Starter Pack"
        case .done: "You're All Set"
        }
    }
}

/// The wizard's state machine: which page shows, whether Continue is allowed, and what Skip does.
public struct OnboardingFlow: Sendable, Hashable {
    /// The page shown.
    public private(set) var step: OnboardingStep = .welcome
    /// Whether Accessibility is granted (polled by the page).
    public var accessibilityGranted = false
    /// Whether Input Monitoring is granted.
    public var inputMonitoringGranted = false
    /// The pages the user skipped.
    public private(set) var skipped: Set<OnboardingStep> = []

    /// Creates the flow at the first page.
    public init(accessibilityGranted: Bool = false, inputMonitoringGranted: Bool = false) {
        self.accessibilityGranted = accessibilityGranted
        self.inputMonitoringGranted = inputMonitoringGranted
    }

    /// Whether Continue is enabled: Accessibility must be granted to continue from its page
    /// (Skip leaves it for later); every other page can always continue.
    public var canContinue: Bool {
        step == .accessibility ? accessibilityGranted : step != .done
    }

    /// Whether the page offers Skip.
    public var canSkip: Bool {
        switch step {
        case .accessibility: !accessibilityGranted
        case .inputMonitoring: !inputMonitoringGranted
        default: false
        }
    }

    /// Whether the page offers Back.
    public var canGoBack: Bool { step != .welcome && step != .done }

    /// The position for the progress dots (0-based) and the number of pages.
    public var progress: (index: Int, count: Int) { (step.rawValue, OnboardingStep.allCases.count) }

    /// Goes to the next page when Continue is allowed.
    public mutating func next() {
        guard canContinue, let following = OnboardingStep(rawValue: step.rawValue + 1) else { return }
        step = following
    }

    /// Skips an optional page (or Accessibility, for later).
    public mutating func skip() {
        guard canSkip, let following = OnboardingStep(rawValue: step.rawValue + 1) else { return }
        skipped.insert(step)
        step = following
    }

    /// Goes back one page.
    public mutating func back() {
        guard canGoBack, let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        step = previous
    }
}

/// One row of the Starter Pack checklist (docs/07 §7 page 6).
public struct StarterPackChoice: Identifiable, Sendable, Hashable {
    /// The rule's name.
    public var id: String { rule.name }
    /// The Starter Pack rule.
    public var rule: Rule
    /// Why it collides with a built-in gesture that is on, if it does.
    public var conflict: String?
    /// Whether it starts checked.
    public var isChecked: Bool
}

extension StarterPack {
    /// The checklist: every Starter Pack rule, checked like the Starter Pack would turn it on
    /// (rules that duplicate a built-in gesture that is on are unchecked), or as the rule of the
    /// same name in `existing` is.
    public static func choices(system: [SystemGesture], existing: MagicTouchConfig? = nil) -> [StarterPackChoice] {
        let built = build(system: system).config
        return built.rules.map { rule in
            let conflict = ConflictAnalyzer.builtIn(rule, systemGestures: system)
                .first { $0.severity == .warning }?.message
            let current = existing?.rules.first { $0.name.lowercased() == rule.name.lowercased() }
            return StarterPackChoice(rule: rule, conflict: conflict, isChecked: current?.enabled ?? rule.enabled)
        }
    }
}

extension RuleEdits {
    /// Turns the Starter Pack rules in the file on when they are in `selected` and off when they
    /// aren't (by name), and adds the selected ones that are missing (docs/07 §7).
    public static func applyStarterPack(
        selected: Set<String>, system: [SystemGesture], in snapshot: EditorSnapshot
    ) throws(Failure) -> Data {
        let starter = StarterPack.config(system: system)
        let chosen = Set(selected.map { $0.lowercased() })
        var current = snapshot
        var on: Set<UUID> = []
        var off: Set<UUID> = []
        for rule in starter.rules {
            guard let existing = current.config.rules.first(where: { $0.name.lowercased() == rule.name.lowercased() })
            else { continue }
            if chosen.contains(rule.name.lowercased()) { on.insert(existing.id) } else { off.insert(existing.id) }
        }
        var data = try setEnabled(true, ruleIDs: on, in: current)
        current = try EditorSnapshot(data: data)
        data = try setEnabled(false, ruleIDs: off, in: current)
        current = try EditorSnapshot(data: data)
        let taken = Set(current.entries.map { $0.name.lowercased() })
        let missing = starter.rules.filter {
            chosen.contains($0.name.lowercased()) && !taken.contains($0.name.lowercased())
        }
        guard !missing.isEmpty else { return data }
        var writerConfig = current.config
        writerConfig.zones += starter.zones.filter { zone in !writerConfig.zones.contains { $0.id == zone.id } }
        let writer = RuleWriter(config: writerConfig, style: current.style, declaredZoneIDs: current.declaredZoneIDs)
        let defaultProfile =
            current.config.profiles.first { ProfileEdits.isDefault($0) }?.id
            ?? StableID.profile(ConfigLoader.defaultProfileName)
        let objects = missing.map { rule in
            var rule = rule
            rule.enabled = true
            rule.profileID = defaultProfile
            return writer.object(for: rule)
        }
        var document = current.document
        try document.insertRules(objects)
        return document.data
    }
}

extension RuleEditorModel {
    /// Applies the onboarding's Starter Pack checklist.
    @discardableResult
    public func applyStarterPack(selected: Set<String>) -> Bool {
        let system = systemGestures()
        return perform("Starter Pack") {
            try RuleEdits.applyStarterPack(selected: selected, system: system, in: $0)
        } != nil
    }
}
