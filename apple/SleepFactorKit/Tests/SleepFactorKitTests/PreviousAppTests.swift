import Foundation
import Testing
@testable import SleepFactorKit

/// Answers saved from the previous app's own code. See `apple/tools/parity-fixtures.mjs`.
struct PreviousApp: Decodable {
    struct Box: Decodable { let min, q1, median, q3, max, mean: Double; let outliers: [Double] }
    struct Line: Decodable { let slope, intercept: Double }
    struct StatisticsCase: Decodable { let x, y: [Double]; let box: Box; let r, rP, groupP: Double; let line: Line }
    struct Result: Decodable {
        let habit: UUID
        let metric: String
        let nights: Int
        let confidence: String
        let p: Double
        let impact: String
        let r, yes, no: Double?
        let yesCount, noCount: Int?
        let shown: Bool
    }
    struct Level: Decodable { let at: Date; let caffeine, alcohol: Double }
    struct Size: Decodable { let id, label: String; let volume: Double; let isDefault: Bool; let amount: Double }
    struct Drink: Decodable { let habit: String; let region: DrinkRegion; let name: String; let drugAmount: Double; let servings: [Size] }

    let timeZone: String
    let statistics: [StatisticsCase]
    let habits: [Habit]
    let logs: [HabitLog]
    let nights: [SleepNight]
    let results: [Result]
    let events: [DrinkEvent]
    let levels: [Level]
    let drinks: [Drink]

    static let shared: PreviousApp = {
        let url = Bundle.module.url(forResource: "previous-app", withExtension: "json", subdirectory: "Fixtures")!
        return try! KitCoding.decoder().decode(PreviousApp.self, from: Data(contentsOf: url))
    }()

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar
    }
}

func isClose(_ a: Double?, _ b: Double?, within tolerance: Double = 1e-9) -> Bool {
    switch (a, b) {
    case (nil, nil): true
    case (let a?, let b?): abs(a - b) <= tolerance * Swift.max(1, abs(b))
    default: false
    }
}

@Suite("Agrees with the previous app")
struct PreviousAppTests {
    let old = PreviousApp.shared

    @Test func statistics() throws {
        #expect(old.statistics.count == 8)
        for example in old.statistics {
            let box = try #require(Statistics.box(example.y))
            #expect(isClose(box.min, example.box.min))
            #expect(isClose(box.q1, example.box.q1))
            #expect(isClose(box.median, example.box.median))
            #expect(isClose(box.q3, example.box.q3))
            #expect(isClose(box.max, example.box.max))
            #expect(isClose(box.mean, example.box.mean))
            #expect(box.outliers == example.box.outliers)
            let r = Statistics.correlation(example.x, example.y)
            #expect(isClose(r, example.r))
            #expect(isClose(Statistics.correlationPValue(r: r, n: example.x.count), example.rP, within: 1e-6))
            #expect(isClose(Statistics.groupDifferencePValue(example.x, example.y), example.groupP))
            let line = try #require(Statistics.regression(example.x, example.y))
            #expect(isClose(line.slope, example.line.slope, within: 1e-7))
            #expect(isClose(line.intercept, example.line.intercept, within: 1e-7))
        }
    }

    @Test func insights() throws {
        let snapshot = Snapshot(habits: old.habits, logs: old.logs, nights: old.nights)
        let lastDay = try #require(old.nights.map(\.day).max())
        let reports = InsightEngine.reports(for: snapshot, today: lastDay, calendar: old.calendar)
        let insights = Dictionary(uniqueKeysWithValues: reports.flatMap(\.insights).map { ($0.id, $0) })

        #expect(old.results.count >= 40)
        #expect(old.results.contains { $0.shown })
        for result in old.results {
            let new = try #require(insights["\(result.habit.uuidString):\(result.metric)"])
            #expect(new.nightCount == result.nights, "\(result)")
            #expect("\(new.confidence)" == result.confidence, "\(result)")
            #expect(isClose(new.pValue, result.p), "\(result)")
            #expect("\(new.impact)" == result.impact, "\(result)")
            switch new.pattern {
            case .groups(let yes, let no, let yesCount, let noCount):
                #expect(isClose(yes?.median, result.yes))
                #expect(isClose(no?.median, result.no))
                #expect(yesCount == result.yesCount)
                #expect(noCount == result.noCount)
                #expect(new.isWorthShowing == result.shown, "\(result)")
            case .trend(let r, _, _):
                #expect(isClose(r, result.r))
                // The new rule is stricter only when the typical nights contradict the trend.
                if new.isWorthShowing { #expect(result.shown) }
                if result.shown, let gap = new.gap, (gap > 0) == (r > 0) { #expect(new.isWorthShowing) }
            }
        }
    }

    @Test func drinkLevels() {
        let caffeine = Habit(name: "Caffeine", kind: .drinks, isCustom: false, halfLifeHours: 5, thresholdPercent: 5)
        let alcohol = Habit(name: "Alcohol", kind: .drinks, isCustom: false, thresholdPercent: 5)
        for level in old.levels {
            #expect(isClose(DrinkLevels.level(of: old.events, at: level.at, habit: caffeine), level.caffeine))
            #expect(isClose(DrinkLevels.level(of: old.events, at: level.at, habit: alcohol), level.alcohol))
        }
    }

    @Test func drinkSizes() {
        #expect(old.drinks.count == 36)
        for drink in old.drinks {
            let habit = Habit(name: drink.habit, kind: .drinks)
            let option = DrinkOption(name: drink.name, drugAmount: drink.drugAmount)
            let sizes = Drinks.servings(for: option, habit: habit, region: drink.region)
            #expect(sizes.map(\.id) == drink.servings.map(\.id))
            #expect(sizes.map(\.label) == drink.servings.map(\.label))
            #expect(sizes.map(\.volumeMl) == drink.servings.map(\.volume))
            #expect(sizes.map(\.isDefault) == drink.servings.map(\.isDefault))
            #expect(sizes.map { Drinks.amount(of: option, serving: $0, habit: habit, region: drink.region) } == drink.servings.map(\.amount))
        }
    }
}
