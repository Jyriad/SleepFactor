import Foundation

/// One night paired with what the person did the day before.
public struct PairedNight: Hashable, Sendable {
    /// 1 or 0 for yes and no, the logged amount, the level at bedtime, or minutes before bed.
    public let habitValue: Double
    public let sleepValue: Double
    public let night: Day
    /// Left out of the result at the person's request, but still shown on charts.
    public let isExcluded: Bool
}

public struct Insight: Hashable, Identifiable, Sendable {
    public enum Confidence: Int, Comparable, Sendable {
        case none, low, medium, high
        public static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Impact: Int, Comparable, Sendable {
        case minimal, small, moderate, large
        public static func < (a: Impact, b: Impact) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Pattern: Hashable, Sendable {
        /// Nights after doing the habit against nights after not doing it.
        case groups(yes: Statistics.Box?, no: Statistics.Box?, yesCount: Int, noCount: Int)
        /// How sleep moves with the amount. `r` is Pearson's correlation.
        case trend(r: Double, lowMedian: Double?, highMedian: Double?)
    }

    public enum Effect: Sendable { case helps, hurts, unclear }

    public let habit: Habit
    public let metric: SleepMetric
    public let pattern: Pattern
    public let points: [PairedNight]
    /// Nights that count towards the result.
    public let nightCount: Int
    public let confidence: Confidence
    public let pValue: Double
    public let impact: Impact

    public var id: String { "\(habit.id.uuidString):\(metric.key)" }

    /// How much higher the metric is with the habit, or with more of it.
    public var gap: Double? {
        switch pattern {
        case .groups(let yes, let no, _, _):
            guard let yes, let no else { return nil }
            return yes.median - no.median
        case .trend(_, let low, let high):
            guard let low, let high else { return nil }
            return high - low
        }
    }

    public var effect: Effect {
        guard confidence > .none else { return .unclear }
        let change: Double
        switch pattern {
        case .groups: change = gap ?? 0
        case .trend(let r, _, _): change = r
        }
        if change == 0 { return .unclear }
        return (change < 0) == metric.lowerIsBetter ? .helps : .hurts
    }

    /// Only patterns that are both unlikely to be chance and big enough to matter are shown.
    public var isWorthShowing: Bool {
        guard confidence >= .medium else { return false }
        switch pattern {
        case .groups:
            return abs(gap ?? 0) >= metric.minimumGap
        case .trend(let r, _, _):
            guard abs(r) >= 0.3 else { return false }
            guard let gap else { return abs(r) >= 0.35 }
            // The typical nights must move the same way as the overall trend, or the headline would contradict it.
            return abs(gap) >= metric.minimumGap && (gap > 0) == (r > 0)
        }
    }

    private var strength: Double {
        switch pattern {
        case .groups: abs(gap ?? 0)
        case .trend(let r, _, _): abs(r)
        }
    }

    /// Better evidence first, then the larger effect.
    public static func isStronger(_ a: Insight, _ b: Insight) -> Bool {
        if a.confidence != b.confidence { return a.confidence > b.confidence }
        if a.impact != b.impact { return a.impact > b.impact }
        if a.pValue != b.pValue { return a.pValue < b.pValue }
        if a.strength != b.strength { return a.strength > b.strength }
        return a.id < b.id
    }
}

/// What is known about one habit so far.
public struct HabitReport: Identifiable, Sendable {
    public let habit: Habit
    /// Every metric with at least one paired night, strongest first.
    public let insights: [Insight]
    public let pairedNights: Int
    public let yesNights: Int
    public let noNights: Int

    public var id: UUID { habit.id }

    public var worthShowing: [Insight] { insights.filter(\.isWorthShowing) }

    /// From 0 to 1, how close this habit is to having enough nights to analyse.
    public var progress: Double {
        let need = Double(InsightEngine.minimumNights)
        if habit.kind == .yesNo {
            return (min(Double(yesNights), need) + min(Double(noNights), need)) / (2 * need)
        }
        return min(Double(pairedNights) / need, 1)
    }

    public var isReady: Bool { progress >= 1 }
}

public enum InsightEngine {
    /// Paired nights needed for an amount, and for each of yes and no.
    public static let minimumNights = 10

    public static func reports(for snapshot: Snapshot, today: Day, calendar: Calendar = .current) -> [HabitReport] {
        let firstDay = today.adding(-731)
        let nights = snapshot.nights.filter { $0.key >= firstDay && $0.key <= today }
        let metrics = SleepMetric.standard + snapshot.morningMeasures.filter { !$0.isStoredOnNight }.map(SleepMetric.measure)
        let logs = Dictionary(grouping: snapshot.logs.values, by: \.habitID)
        let drinks = Dictionary(grouping: snapshot.drinks.values, by: \.habitID)

        return snapshot.habits.values
            .filter { $0.isActive && $0.kind != .text }
            .compactMap { habit in
                let values = habit.kind == .drinks
                    ? bedtimeLevels(drinks[habit.id] ?? [], habit: habit, nights: nights, calendar: calendar)
                    : logValues(logs[habit.id] ?? [], habit: habit, nights: nights, calendar: calendar)
                if habit.isAutomatic && values.isEmpty { return nil }
                let insights = metrics.compactMap { metric in
                    insight(habit: habit, metric: metric, values: values, nights: nights, scores: snapshot.scores)
                }
                let slept = values.filter { nights[$0.key]?.hasSleep == true && !$0.value.isExcluded }
                return HabitReport(
                    habit: habit,
                    insights: insights.sorted(by: Insight.isStronger),
                    pairedNights: slept.count,
                    yesNights: slept.values.filter { $0.value == 1 }.count,
                    noNights: slept.values.filter { $0.value == 0 }.count
                )
            }
            .sorted { $0.habit.name.localizedStandardCompare($1.habit.name) == .orderedAscending }
    }

    /// The strongest pattern for each habit, those that match the goal first.
    public static func highlights(from reports: [HabitReport], goal: SleepGoal, limit: Int) -> [Insight] {
        let goalMetrics = Set(goal.metrics)
        let best = reports.compactMap { report -> Insight? in
            report.worthShowing.first { goalMetrics.contains($0.metric) } ?? report.worthShowing.first
        }
        let matching = best.filter { goalMetrics.contains($0.metric) }.sorted(by: Insight.isStronger)
        let others = best.filter { !goalMetrics.contains($0.metric) }.sorted(by: Insight.isStronger)
        return Array((matching + others).prefix(limit))
    }

    // MARK: Pairing

    struct Value: Sendable {
        let value: Double
        let isExcluded: Bool
    }

    /// Habit values filed under the night that followed. A day's habits affect the sleep someone wakes from the next day.
    static func logValues(
        _ logs: [HabitLog], habit: Habit, nights: [Day: SleepNight], calendar: Calendar
    ) -> [Day: Value] {
        var result: [Day: Value] = [:]
        for log in logs {
            let day = log.day.next
            guard let night = nights[day] else { continue }
            let value: Double
            switch habit.kind {
            case .yesNo:
                value = log.isYes ? 1 : 0
            case .number:
                value = log.amount
            case .time:
                guard let clock = log.value.flatMap(ClockTime.init), let start = night.start else { continue }
                let minutes = start.timeIntervalSince(log.day.time(hour: clock.hour, minute: clock.minute, in: calendar)) / 60
                guard minutes > 0 else { continue }
                value = minutes
            case .drinks, .text:
                continue
            }
            result[day] = Value(value: value, isExcluded: log.isExcluded)
        }
        return result
    }

    /// Caffeine or alcohol left in the body when each night began.
    ///
    /// The previous app compared this level with the night before the drinks. Here it is the night after them.
    /// A night counts only if something was logged for the day before it, so a forgotten day is not taken as
    /// zero drinks.
    static func bedtimeLevels(
        _ events: [DrinkEvent], habit: Habit, nights: [Day: SleepNight], calendar: Calendar
    ) -> [Day: Value] {
        let events = events.sorted { $0.time < $1.time }
        guard !events.isEmpty else { return [:] }
        let loggedDays = Set(events.map { Day($0.time, calendar: calendar) })
        let drinksByDay = Dictionary(grouping: events.filter { !$0.isNone }) { Day($0.time, calendar: calendar) }
        let daysBack = Int((DrinkLevels.lookback(for: habit) / 86_400).rounded(.up)) + 1

        var result: [Day: Value] = [:]
        for (day, night) in nights {
            guard let bedtime = night.start else { continue }
            let afterMidnight = (drinksByDay[day] ?? []).contains { $0.time < bedtime }
            guard loggedDays.contains(day.previous) || afterMidnight else { continue }
            let recent = (0...daysBack).flatMap { drinksByDay[day.adding(-$0)] ?? [] }
            result[day] = Value(value: DrinkLevels.level(of: recent, at: bedtime, habit: habit), isExcluded: false)
        }
        return result
    }

    // MARK: Analysis

    static func insight(
        habit: Habit, metric: SleepMetric, values: [Day: Value], nights: [Day: SleepNight], scores: [ScoreKey: MorningScore]
    ) -> Insight? {
        let points = values.compactMap { day, value -> PairedNight? in
            guard let night = nights[day], let sleep = metric.value(on: night, scores: scores) else { return nil }
            return PairedNight(
                habitValue: value.value, sleepValue: sleep, night: day, isExcluded: value.isExcluded || night.isExcluded)
        }.sorted { $0.night < $1.night }
        return insight(habit: habit, metric: metric, points: points)
    }

    static func insight(habit: Habit, metric: SleepMetric, points: [PairedNight]) -> Insight? {
        let included = points.filter { !$0.isExcluded }
        guard !included.isEmpty else { return nil }

        let pattern: Insight.Pattern
        let p: Double
        let enough: Bool
        let impact: Insight.Impact

        if habit.kind == .yesNo {
            let yes = included.filter { $0.habitValue == 1 }.map(\.sleepValue)
            let no = included.filter { $0.habitValue == 0 }.map(\.sleepValue)
            let yesBox = Statistics.box(yes)
            let noBox = Statistics.box(no)
            pattern = .groups(yes: yesBox, no: noBox, yesCount: yes.count, noCount: no.count)
            p = Statistics.groupDifferencePValue(yes, no)
            enough = yes.count >= minimumNights && no.count >= minimumNights
            impact = switch abs((yesBox?.median ?? 0) - (noBox?.median ?? 0)) {
            case _ where yesBox == nil || noBox == nil: .minimal
            case 20...: .large
            case 10...: .moderate
            case 5...: .small
            default: .minimal
            }
        } else {
            let x = included.map(\.habitValue)
            let y = included.map(\.sleepValue)
            let r = Statistics.correlation(x, y)
            // "Low" and "high" nights either side of the middle amount. When at least half the nights share the
            // largest amount, such as the same coffee every other day, that amount is the high side.
            let middle = Statistics.upperMedian(x)!
            let hasAbove = x.contains { $0 > middle }
            func isHigh(_ value: Double) -> Bool { hasAbove ? value > middle : value >= middle }
            pattern = .trend(
                r: r,
                lowMedian: Statistics.upperMedian(included.filter { !isHigh($0.habitValue) }.map(\.sleepValue)),
                highMedian: Statistics.upperMedian(included.filter { isHigh($0.habitValue) }.map(\.sleepValue))
            )
            p = Statistics.correlationPValue(r: r, n: included.count)
            enough = included.count >= minimumNights
            impact = switch abs(r) {
            case 0.5...: .large
            case 0.3...: .moderate
            case 0.2...: .small
            default: .minimal
            }
        }

        let confidence: Insight.Confidence = !enough ? .none : p < 0.05 ? .high : p < 0.10 ? .medium : p < 0.20 ? .low : .none
        return Insight(
            habit: habit, metric: metric, pattern: pattern, points: points, nightCount: included.count,
            confidence: confidence, pValue: jsRound(p * 1000) / 1000, impact: impact)
    }
}
