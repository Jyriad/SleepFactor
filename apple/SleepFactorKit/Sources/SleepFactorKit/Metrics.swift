import Foundation

/// Something about a night that a habit might change.
public enum SleepMetric: Hashable, Sendable {
    case total, deep, light, rem, awake, awakenings, refreshed, dreams
    case measure(MorningMeasure)

    public static let standard: [SleepMetric] = [.total, .deep, .light, .rem, .awake, .awakenings, .refreshed, .dreams]

    /// The column or measure this comes from. Stable, so it can be stored.
    public var key: String {
        switch self {
        case .total: "total_sleep_minutes"
        case .deep: "deep_sleep_minutes"
        case .light: "light_sleep_minutes"
        case .rem: "rem_sleep_minutes"
        case .awake: "awake_minutes"
        case .awakenings: "awakenings_count"
        case .refreshed: "tiredness_score"
        case .dreams: "dream_vividness_score"
        case .measure(let measure): "subj_\(measure.id.uuidString.lowercased())"
        }
    }

    public var label: String {
        switch self {
        case .total: "Total sleep"
        case .deep: "Deep sleep"
        case .light: "Light sleep"
        case .rem: "REM sleep"
        case .awake: "Time awake"
        case .awakenings: "Awakenings"
        case .refreshed: "Refreshed feeling"
        case .dreams: "Dream strength"
        case .measure(let measure): measure.label
        }
    }

    public enum Unit: Sendable { case minutes, count, score }

    public var unit: Unit {
        switch self {
        case .total, .deep, .light, .rem, .awake: .minutes
        case .awakenings: .count
        case .refreshed, .dreams, .measure: .score
        }
    }

    public var lowerIsBetter: Bool { self == .awake || self == .awakenings }

    /// The smallest difference worth telling someone about.
    public var minimumGap: Double {
        switch self {
        case .total: 20
        case .deep, .light, .rem: 15
        case .awake: 10
        case .awakenings: 2
        case .refreshed, .dreams, .measure: 1
        }
    }

    public func value(on night: SleepNight, scores: [ScoreKey: MorningScore]) -> Double? {
        let value: Int? = switch self {
        case .total: night.total
        case .deep: night.deep
        case .light: night.light
        case .rem: night.rem
        case .awake: night.awake
        case .awakenings: night.hasSleep ? night.awakenings : nil
        case .refreshed: night.refreshed
        case .dreams: night.dreams
        case .measure(let measure): scores[ScoreKey(day: night.day, measureID: measure.id)]?.score
        }
        return value.map(Double.init)
    }
}

/// What the person most wants from their sleep. It decides which insights come first.
public enum SleepGoal: String, Codable, Sendable, CaseIterable, Identifiable {
    case sleepLonger = "sleep_longer"
    case wakeLess = "wake_less"
    case feelRested = "feel_rested"
    case vividDreams = "vivid_dreams"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sleepLonger: "Sleep longer"
        case .wakeLess: "Wake up less"
        case .feelRested: "Feel more rested"
        case .vividDreams: "More vivid dreams"
        }
    }

    public var metrics: [SleepMetric] {
        switch self {
        case .sleepLonger: [.total, .deep, .rem]
        case .wakeLess: [.awakenings, .awake]
        case .feelRested: [.refreshed, .total]
        case .vividDreams: [.dreams, .rem]
        }
    }
}

/// Habits filled in from Apple Health. The names match rows that existing accounts already have.
public enum HealthMetric: String, Codable, Sendable, CaseIterable {
    case steps = "Daily Steps"
    case activeEnergy = "Active Energy Burned"
    case exercise = "Exercise Duration"
    case restingHeartRate = "Resting Heart Rate"
    case daylight = "Time in Sunlight"

    public var unit: String {
        switch self {
        case .steps: "steps"
        case .activeEnergy: "kcal"
        case .exercise, .daylight: "minutes"
        case .restingHeartRate: "bpm"
        }
    }

    /// Also filled in automatically by the previous app. Kept for their history, but no longer updated.
    static let retired: Set<String> = [
        "Max Heart Rate", "Exercise Intensity Index", "Walking Distance", "Last meal time",
        "Night Body Temperature", "Exercise Time Before Bed", "Bedtime Consistency",
    ]
}

extension Habit {
    /// True for habits the person never fills in by hand.
    public var isAutomatic: Bool {
        !isCustom && (HealthMetric(rawValue: name) != nil || HealthMetric.retired.contains(name))
    }
}
