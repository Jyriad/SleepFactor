import Foundation
import HealthKit
import SleepFactorKit

/// Reads sleep and daily activity from Apple Health. It never writes there.
struct HealthReader: Sendable {
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private let store = HKHealthStore()
    private static let sleepType = HKCategoryType(.sleepAnalysis)

    private static func type(_ metric: HealthMetric) -> HKQuantityType {
        switch metric {
        case .steps: HKQuantityType(.stepCount)
        case .activeEnergy: HKQuantityType(.activeEnergyBurned)
        case .exercise: HKQuantityType(.appleExerciseTime)
        case .restingHeartRate: HKQuantityType(.restingHeartRate)
        case .daylight: HKQuantityType(.timeInDaylight)
        }
    }

    private static func unit(_ metric: HealthMetric) -> HKUnit {
        switch metric {
        case .steps: .count()
        case .activeEnergy: .kilocalorie()
        case .exercise, .daylight: .minute()
        case .restingHeartRate: .count().unitDivided(by: .minute())
        }
    }

    /// Shows Apple's permission sheet, once. iOS never tells the app what the person chose.
    func requestAccess() async throws {
        let types = Set<HKObjectType>([Self.sleepType] + HealthMetric.allCases.map { Self.type($0) })
        try await store.requestAuthorization(toShare: [], read: types)
    }

    /// Nights from `firstDay` on. Starts reading a day early, so the first night is never cut short.
    func nights(from firstDay: Day, calendar: Calendar = .current) async throws -> [RecordedNight] {
        let predicate = HKQuery.predicateForSamples(withStart: firstDay.adding(-1).start(in: calendar), end: nil)
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.sleepType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)

        let converted = samples.compactMap { sample -> SleepSample? in
            let kind: SleepSample.Kind
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .inBed: kind = .inBed
            case .asleepDeep: kind = .stage(.deep)
            case .asleepREM: kind = .stage(.rem)
            case .asleepCore, .asleepUnspecified: kind = .stage(.light)
            case .awake: kind = .stage(.awake)
            default: return nil
            }
            return SleepSample(
                kind: kind, start: sample.startDate, end: sample.endDate, source: sample.sourceRevision.source.bundleIdentifier)
        }
        return SleepNights.build(from: converted, calendar: calendar).filter { $0.night.day >= firstDay }
    }

    /// One value for each finished day. Apple Health already merges the watch and the phone here.
    func dailyValues(_ metric: HealthMetric, from firstDay: Day, before today: Day, calendar: Calendar = .current) async throws -> [Day: Double] {
        let start = firstDay.start(in: calendar)
        let end = today.start(in: calendar)
        guard start < end else { return [:] }
        let collection = try await HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: Self.type(metric), predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: metric == .restingHeartRate ? .discreteAverage : .cumulativeSum,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        ).result(for: store)

        var values: [Day: Double] = [:]
        collection.enumerateStatistics(from: start, to: end) { statistics, _ in
            let day = Day(statistics.startDate, calendar: calendar)
            let quantity = metric == .restingHeartRate ? statistics.averageQuantity() : statistics.sumQuantity()
            if day < today, let quantity { values[day] = quantity.doubleValue(for: Self.unit(metric)).rounded() }
        }
        return values
    }
}
