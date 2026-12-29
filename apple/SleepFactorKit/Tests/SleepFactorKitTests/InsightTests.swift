import Foundation
import Testing
@testable import SleepFactorKit

@Suite struct InsightTests {
    let utc = calendar("UTC")
    let first = Day("2026-04-01")!

    func night(_ day: Day, total: Int, bedtime: String = "23:00") -> SleepNight {
        let clock = ClockTime(bedtime)!
        return SleepNight(day: day, total: total, start: day.previous.time(hour: clock.hour, minute: clock.minute, in: utc))
    }

    @Test func pairsDrinksWithTheNightAfterThem() throws {
        let caffeine = Habit(name: "Caffeine", kind: .drinks, isCustom: false, halfLifeHours: 5, thresholdPercent: 5)
        // Coffee every other evening, and 100 minutes less sleep on the nights that follow it.
        var events: [DrinkEvent] = []
        var nights: [SleepNight] = []
        for offset in 0..<30 {
            let day = first.adding(offset)
            let drank = offset.isMultiple(of: 2)
            events.append(drank
                ? DrinkEvent(habitID: caffeine.id, time: day.time(hour: 20, minute: 0, in: utc), amount: 100, drinkType: "x")
                : .none(habitID: caffeine.id, day: day, calendar: utc))
            nights.append(night(day.next, total: drank ? 340 + offset % 3 : 440 + offset % 3))
        }
        let snapshot = Snapshot(habits: [caffeine], drinks: events, nights: nights)
        let report = try #require(InsightEngine.reports(for: snapshot, today: first.adding(30), calendar: utc).first)
        #expect(report.pairedNights == 30)
        #expect(report.isReady)
        let insight = try #require(report.worthShowing.first { $0.metric == .total })
        #expect(insight.effect == .hurts)
        #expect(insight.confidence == .high)
        #expect(insight.headline == "1h 40m less sleep")
        #expect(insight.condition == "with more caffeine in your body at bedtime")
    }

    @Test func countsADrinkAfterMidnightTowardsThatSameNight() {
        let alcohol = Habit(name: "Alcohol", kind: .drinks, isCustom: false)
        let event = DrinkEvent(habitID: alcohol.id, time: first.time(hour: 0, minute: 30, in: utc), amount: 20, drinkType: "x")
        let sameNight = SleepNight(day: first, total: 300, start: first.time(hour: 1, minute: 30, in: utc))
        let nextNight = night(first.next, total: 400)
        let levels = InsightEngine.bedtimeLevels(
            [event], habit: alcohol, nights: [first: sameNight, first.next: nextNight], calendar: utc)
        #expect(isClose(levels[first]?.value, 20 * pow(0.5, 1.0 / 5)))
        #expect(isClose(levels[first.next]?.value, 0))
    }

    @Test func doesNotTreatAForgottenDayAsZeroDrinks() {
        let caffeine = Habit(name: "Caffeine", kind: .drinks, isCustom: false)
        let events = [DrinkEvent.none(habitID: caffeine.id, day: first, calendar: utc)]
        let levels = InsightEngine.bedtimeLevels(
            events, habit: caffeine,
            nights: [first.next: night(first.next, total: 400), first.adding(2): night(first.adding(2), total: 400)], calendar: utc)
        #expect(levels.keys.sorted() == [first.next])
    }

    @Test func leavesOutExcludedNightsButKeepsThemOnTheChart() throws {
        let habit = Habit(name: "Reading", kind: .yesNo)
        var nights = (0..<4).map { night(first.adding($0 + 1), total: 400 + $0) }
        nights[0].isExcluded = true
        let logs = (0..<4).map { HabitLog(habitID: habit.id, day: first.adding($0), value: "yes") }
        let report = try #require(InsightEngine.reports(
            for: Snapshot(habits: [habit], logs: logs, nights: nights), today: first.adding(9), calendar: utc).first)
        let insight = try #require(report.insights.first { $0.metric == .total })
        #expect(insight.points.count == 4)
        #expect(insight.nightCount == 3)
        #expect(insight.isWorthShowing == false)
        #expect(insight.headline == "No clear pattern yet")
    }

    @Test func needsTenNightsOfYesAndOfNo() throws {
        let habit = Habit(name: "Reading", kind: .yesNo)
        func report(yes: Int, no: Int) throws -> HabitReport {
            let logs = (0..<(yes + no)).map { HabitLog(habitID: habit.id, day: first.adding($0), value: $0 < yes ? "yes" : "no") }
            let nights = (0..<(yes + no)).map { night(first.adding($0 + 1), total: ($0 < yes ? 480 : 400) + $0 % 2) }
            return try #require(InsightEngine.reports(
                for: Snapshot(habits: [habit], logs: logs, nights: nights), today: first.adding(60), calendar: utc).first)
        }
        #expect(try report(yes: 30, no: 9).worthShowing.isEmpty)
        #expect(try report(yes: 30, no: 9).progress == 0.95)
        let ready = try report(yes: 10, no: 10)
        #expect(ready.isReady)
        #expect(ready.worthShowing.first?.headline == "1h 20m more sleep")
        #expect(ready.worthShowing.first?.evidence == "Strong evidence, from 10 nights with it and 10 without")
    }

    @Test func putsTheGoalFirst() throws {
        let habit = Habit(name: "Walk", kind: .yesNo)
        let other = Habit(name: "Bath", kind: .yesNo)
        var logs: [HabitLog] = []
        var nights: [SleepNight] = []
        for offset in 0..<40 {
            let day = first.adding(offset)
            let walked = offset.isMultiple(of: 2)
            let bathed = offset % 4 < 2
            logs.append(HabitLog(habitID: habit.id, day: day, value: walked ? "yes" : "no"))
            logs.append(HabitLog(habitID: other.id, day: day, value: bathed ? "yes" : "no"))
            nights.append(SleepNight(
                day: day.next, total: walked ? 480 + offset % 5 : 400 + offset % 5, awakenings: bathed ? 1 : 5, start: day.time(hour: 23, minute: 0, in: utc)))
        }
        let reports = InsightEngine.reports(
            for: Snapshot(habits: [habit, other], logs: logs, nights: nights), today: first.adding(41), calendar: utc)
        #expect(InsightEngine.highlights(from: reports, goal: .wakeLess, limit: 2).map(\.habit.name) == ["Bath", "Walk"])
        #expect(InsightEngine.highlights(from: reports, goal: .sleepLonger, limit: 1).map(\.habit.name) == ["Walk"])
    }

    @Test func wordsMatchTheDirection() {
        #expect(Insight.change(-2, .awakenings) == "2 fewer awakenings")
        #expect(Insight.change(1, .awakenings) == "1 more awakening")
        #expect(Insight.change(-12, .awake) == "12 min less time awake")
        #expect(Insight.change(18, .rem) == "18 min more REM sleep")
        #expect(Insight.change(1.5, .refreshed) == "Refreshed feeling 1.5 points higher")
        #expect(Insight.change(-1, .dreams) == "Dream strength 1 point lower")
        #expect(Insight.minutes(120) == "2h")
    }
}
