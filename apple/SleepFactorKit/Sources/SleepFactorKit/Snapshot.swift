import Foundation

public struct LogKey: Codable, Hashable, Sendable {
    public let habitID: UUID
    public let day: Day
    public init(habitID: UUID, day: Day) {
        self.habitID = habitID
        self.day = day
    }
}

public struct ScoreKey: Codable, Hashable, Sendable {
    public let day: Day
    public let measureID: UUID
    public init(day: Day, measureID: UUID) {
        self.day = day
        self.measureID = measureID
    }
}

/// Everything the app knows about one person. Screens read it, and `PendingWrite` is the only way it changes
/// between refreshes.
public struct Snapshot: Codable, Sendable {
    public var profile: Profile
    public var habits: [UUID: Habit]
    public var logs: [LogKey: HabitLog]
    public var drinks: [UUID: DrinkEvent]
    public var options: [UUID: DrinkOption]
    public var nights: [Day: SleepNight]
    public var measures: [UUID: MorningMeasure]
    public var scores: [ScoreKey: MorningScore]

    public init(
        profile: Profile = Profile(), habits: [Habit] = [], logs: [HabitLog] = [], drinks: [DrinkEvent] = [],
        options: [DrinkOption] = [], nights: [SleepNight] = [], measures: [MorningMeasure] = [], scores: [MorningScore] = []
    ) {
        self.profile = profile
        self.habits = Dictionary(habits.map { ($0.id, $0) }) { $1 }
        self.logs = Dictionary(logs.map { (LogKey(habitID: $0.habitID, day: $0.day), $0) }) { $1 }
        self.drinks = Dictionary(drinks.map { ($0.id, $0) }) { $1 }
        self.options = Dictionary(options.map { ($0.id, $0) }) { $1 }
        self.nights = Dictionary(nights.map { ($0.day, $0) }) { $1 }
        self.measures = Dictionary(measures.map { ($0.id, $0) }) { $1 }
        self.scores = Dictionary(scores.map { (ScoreKey(day: $0.day, measureID: $0.measureID), $0) }) { $1 }
    }

    // MARK: Reading

    /// Habits to show in the journal, in the person's order.
    public var journalHabits: [Habit] {
        sorted(habits.values.filter { $0.isActive && !$0.isAutomatic })
    }

    public var automaticHabits: [Habit] {
        sorted(habits.values.filter { $0.isActive && $0.isAutomatic })
    }

    private func sorted(_ habits: [Habit]) -> [Habit] {
        habits.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return ($0.createdAt ?? .distantFuture, $0.name) < ($1.createdAt ?? .distantFuture, $1.name)
        }
    }

    public func log(_ habit: Habit, on day: Day) -> HabitLog? {
        logs[LogKey(habitID: habit.id, day: day)]
    }

    public func drinks(for habit: Habit) -> [DrinkEvent] {
        drinks.values.filter { $0.habitID == habit.id }.sorted { $0.time < $1.time }
    }

    public func drinks(for habit: Habit, on day: Day, calendar: Calendar = .current) -> [DrinkEvent] {
        drinks(for: habit).filter { Day($0.time, calendar: calendar) == day }
    }

    /// The drinks someone can pick for a habit: the built-in ones and their own.
    public func options(for habit: Habit) -> [DrinkOption] {
        let scope = habit.isAlcohol ? "alcohol" : habit.isCaffeine ? "caffeine" : nil
        let usable = options.values.filter { $0.isActive && $0.drugAmount > 0 }.sorted { $0.id.uuidString < $1.id.uuidString }
        // The database may hold one row per region for a built-in drink. Sizes come from the region setting, so one is enough.
        var seen: Set<String> = []
        let builtIn = usable.filter { $0.habitID == nil && scope != nil && $0.scope == scope && seen.insert($0.name).inserted }
        let own = usable.filter { $0.habitID == habit.id }
        return builtIn.sorted { $0.name < $1.name } + own.sorted { $0.name < $1.name }
    }

    public func option(for event: DrinkEvent) -> DrinkOption? {
        event.drinkType.flatMap(UUID.init(uuidString:)).flatMap { options[$0] }
    }

    public var morningMeasures: [MorningMeasure] {
        measures.values.filter(\.isEnabled).sorted { ($0.sortOrder, $0.label) < ($1.sortOrder, $1.label) }
    }

    public func score(_ measure: MorningMeasure, on day: Day) -> Int? {
        switch measure.slug {
        case MorningMeasure.refreshedSlug: nights[day]?.refreshed
        case MorningMeasure.dreamsSlug: nights[day]?.dreams
        default: scores[ScoreKey(day: day, measureID: measure.id)]?.score
        }
    }

    public func isLogged(_ habit: Habit, on day: Day, calendar: Calendar = .current) -> Bool {
        habit.kind == .drinks ? !drinks(for: habit, on: day, calendar: calendar).isEmpty : log(habit, on: day) != nil
    }

    /// Days on which the person logged something themselves.
    public func loggedDays(calendar: Calendar = .current) -> Set<Day> {
        let automatic = Set(habits.values.filter(\.isAutomatic).map(\.id))
        var days = Set(logs.values.filter {
            ($0.source ?? .manual) == .manual && !automatic.contains($0.habitID)
        }.map(\.day))
        days.formUnion(drinks.values.map { Day($0.time, calendar: calendar) })
        return days
    }

    /// Consecutive logged days up to today. Today does not break the streak until it is over.
    public static func streak(_ days: Set<Day>, today: Day) -> Int {
        var day = days.contains(today) ? today : today.previous
        var count = 0
        while days.contains(day) {
            count += 1
            day = day.previous
        }
        return count
    }

    /// The usual time of falling asleep, as an offset from midnight that may be negative (23:00 is -60).
    public func usualBedtimeOffset(before today: Day, calendar: Calendar = .current) -> Int? {
        let recent = nights.values
            .filter { $0.day <= today && $0.day > today.adding(-28) && $0.hasSleep }
            .compactMap { night in night.start.map { $0.timeIntervalSince(night.day.start(in: calendar)) / 60 } }
        guard recent.count >= 3, let median = Statistics.median(recent) else { return nil }
        return Int(median.rounded())
    }

    /// "No" entries for habits that count a silent day as a no. Never today, never before the habit
    /// existed, and at most a month back.
    public func missingDefaultNos(today: Day, calendar: Calendar = .current) -> [HabitLog] {
        habits.values
            .filter { $0.isActive && $0.kind == .yesNo && $0.logsNoByDefault }
            .flatMap { habit -> [HabitLog] in
                guard let created = habit.createdAt else { return [] }
                var day = max(Day(created, calendar: calendar), today.adding(-30))
                var result: [HabitLog] = []
                while day < today {
                    if log(habit, on: day) == nil {
                        result.append(HabitLog(habitID: habit.id, day: day, value: "no", source: .defaultNo))
                    }
                    day = day.next
                }
                return result
            }
            .sorted { ($0.day, $0.habitID.uuidString) < ($1.day, $1.habitID.uuidString) }
    }
}
