import Foundation

/// How much caffeine or alcohol is still in the body, by exponential decay.
public enum DrinkLevels {
    public static let defaultHalfLife = 5.0
    static let caffeineFloor = 5.0

    /// Each drink stops counting once it falls below a share of its own amount (5% unless the habit says otherwise).
    /// A caffeine total under 5 mg counts as none, so there is no endless tail.
    public static func level(of events: [DrinkEvent], at time: Date, habit: Habit) -> Double {
        let halfLife = halfLife(of: habit)
        let threshold = (habit.thresholdPercent ?? 5) / 100
        let total = events.reduce(0.0) { sum, event in
            let hours = time.timeIntervalSince(event.time) / 3600
            guard hours > 0, event.amount > 0 else { return sum }
            let left = event.amount * pow(0.5, hours / halfLife)
            return left >= event.amount * threshold ? sum + left : sum
        }
        return habit.isCaffeine && total < caffeineFloor ? 0 : total
    }

    public static func halfLife(of habit: Habit) -> Double {
        guard let value = habit.halfLifeHours, value > 0 else { return defaultHalfLife }
        return value
    }

    /// How far back a drink can still matter.
    public static func lookback(for habit: Habit) -> TimeInterval {
        let threshold = max(0.001, (habit.thresholdPercent ?? 5) / 100)
        return halfLife(of: habit) * 3600 * max(1, -log2(threshold))
    }

    public struct Point: Hashable, Sendable {
        public let time: Date
        public let level: Double
    }

    /// Samples the curve, adding a point just after each drink so that its rise is sharp.
    public static func curve(
        of events: [DrinkEvent], from start: Date, to end: Date, habit: Habit, step: TimeInterval = 900
    ) -> [Point] {
        guard end > start else { return [] }
        var times = Array(stride(from: start, through: end, by: step))
        for event in events where event.amount > 0 && event.time >= start && event.time < end {
            times.append(event.time)
            times.append(event.time.addingTimeInterval(1))
        }
        return times.sorted().map { Point(time: $0, level: level(of: events, at: $0, habit: habit)) }
    }
}
