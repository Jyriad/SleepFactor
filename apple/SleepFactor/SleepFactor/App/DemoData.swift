#if DEBUG
import Foundation
import SleepFactorKit

/// Ninety made-up days for previews and screenshots.
enum DemoData {
    static func snapshot(today: Day) -> Snapshot {
        var random = Repeatable(state: 7)
        func whole(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &random) }
        func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &random) < p }

        let start = today.adding(-90)
        let created = start.start()
        func habit(_ name: String, _ kind: Habit.Kind, _ order: Int, unit: String? = nil, custom: Bool = true) -> Habit {
            Habit(name: name, kind: kind, unit: unit, isCustom: custom, priority: order,
                  halfLifeHours: name == "Caffeine" ? 5 : nil, thresholdPercent: 5, createdAt: created)
        }
        let exercise = habit("Exercise", .yesNo, 0)
        let caffeine = habit("Caffeine", .drinks, 1, unit: "mg", custom: false)
        let alcohol = habit("Alcohol", .drinks, 2, unit: "ml", custom: false)
        let screens = habit("Screens in bed", .yesNo, 3)
        let meal = habit("Last meal", .time, 4)
        let water = habit("Water", .number, 5, unit: "glasses")
        let steps = habit("Daily Steps", .number, 6, unit: "steps", custom: false)
        let magnesium = habit("Magnesium", .yesNo, 7)

        let names = [("Drip Coffee", 95.0, "cafe"), ("Espresso", 64, "cafe"), ("Black Tea", 47, "cafe"), ("Green Tea", 29, "leaf"), ("Cola", 34, "water"), ("Energy Drink", 150, "flash")]
        let caffeineOptions = names.map { DrinkOption(scope: "caffeine", name: $0.0, drugAmount: $0.1, drugUnit: "mg", icon: $0.2) }
        let alcoholOptions = [("Beer", "beer"), ("Wine", "wine"), ("Liquor", "flask"), ("Cocktail", "wine")]
            .map { DrinkOption(scope: "alcohol", name: $0.0, drugAmount: 12.7, drugUnit: "ml", icon: $0.1) }
        let measures = MorningMeasure.builtIns()

        var snapshot = Snapshot(
            profile: Profile(firstName: "Sam", eveningReminder: ClockTime(hour: 21, minute: 30), morningReminder: ClockTime(hour: 8, minute: 0), onboardedAt: created),
            habits: [exercise, caffeine, alcohol, screens, meal, water, steps, magnesium],
            options: caffeineOptions + alcoholOptions, measures: Array(measures.prefix(2)))
        func log(_ habit: Habit, _ day: Day, _ value: String, _ number: Double? = nil) {
            PendingWrite.saveLogs([HabitLog(habitID: habit.id, day: day, value: value, number: number)]).apply(to: &snapshot)
        }
        func drink(_ option: DrinkOption, _ habit: Habit, _ day: Day, _ hour: Int, _ minute: Int = 0) {
            let sizes = Drinks.servings(for: option, habit: habit, region: .uk)
            let size = sizes.first(where: \.isDefault) ?? sizes[0]
            PendingWrite.saveDrink(Drinks.event(
                option: option, serving: size, habit: habit, region: .uk, time: day.time(hour: hour, minute: minute))).apply(to: &snapshot)
        }

        for offset in 0...90 {
            let day = start.adding(offset)
            let isToday = day == today
            let exercised = chance(0.45), lateCoffee = chance(0.4), drank = chance(0.25), scrolled = chance(0.5)
            log(exercise, day, exercised ? "yes" : "no")
            drink(caffeineOptions[0], caffeine, day, 8, 15)
            if isToday { continue }
            if lateCoffee { drink(caffeineOptions[1], caffeine, day, 16, whole(0...50)) }
            if drank { drink(alcoholOptions[whole(0...1)], alcohol, day, 20) } else {
                PendingWrite.saveDrink(.none(habitID: alcohol.id, day: day)).apply(to: &snapshot)
            }
            log(screens, day, scrolled ? "yes" : "no")
            if chance(0.9) { log(meal, day, ClockTime(hour: whole(18...20), minute: whole(0...3) * 15).text) }
            if chance(0.8) { log(water, day, "\(whole(3...9))", nil) }
            let walked = whole(3000...14000)
            PendingWrite.saveLogs([HabitLog(habitID: steps.id, day: day, value: "\(walked)", number: Double(walked), source: .health)]).apply(to: &snapshot)
            if offset > 84 { log(magnesium, day, chance(0.5) ? "yes" : "no") }

            // The night after this day.
            let deep = whole(50...80) + (exercised ? 19 : 0) - (drank ? 12 : 0)
            let rem = whole(80...115) - (drank ? 18 : 0)
            let light = whole(215...260) - (lateCoffee ? 34 : 0)
            let record = night(day: day.next, bedtime: whole(-75...(-5)) + (scrolled ? 15 : 0), deep: deep, light: light, rem: rem, wakes: whole(1...4) + (drank ? 3 : 0))
            PendingWrite.saveNights([record]).apply(to: &snapshot)
            let feeling = min(10, max(1, whole(5...7) + (exercised ? 1 : 0) - (lateCoffee ? 1 : 0)))
            if day.next != today {
                PendingWrite.saveScore(day.next, measures[0], feeling).apply(to: &snapshot)
                PendingWrite.saveScore(day.next, measures[1], whole(2...8)).apply(to: &snapshot)
            }
        }
        return snapshot
    }

    /// Spreads the minutes over four cycles, so the chart looks like a real night.
    private static func night(day: Day, bedtime: Int, deep: Int, light: Int, rem: Int, wakes: Int) -> RecordedNight {
        var time = day.start().addingTimeInterval(Double(bedtime) * 60)
        var samples: [SleepSample] = []
        func add(_ stage: SleepStage, _ minutes: Double) {
            let end = time.addingTimeInterval((minutes * 60).rounded())
            samples.append(SleepSample(kind: .stage(stage), start: time, end: end, source: "demo"))
            time = end
        }
        let deepShare = [0.45, 0.3, 0.2, 0.05], remShare = [0.1, 0.2, 0.3, 0.4]
        for cycle in 0..<4 {
            add(.light, Double(light) / 8)
            add(.deep, Double(deep) * deepShare[cycle])
            add(.light, Double(light) / 8)
            add(.rem, Double(rem) * remShare[cycle])
            for _ in 0..<(wakes / 4 + (cycle < wakes % 4 ? 1 : 0)) { add(.awake, 5); add(.light, 1) }
        }
        return SleepNights.build(from: samples)[0]
    }

    private struct Repeatable: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
#endif
