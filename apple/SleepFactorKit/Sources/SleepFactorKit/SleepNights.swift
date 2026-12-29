import Foundation

/// A sleep sample from Apple Health, free of HealthKit types so it can be tested anywhere.
public struct SleepSample: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case inBed
        case stage(SleepStage)
    }

    public let kind: Kind
    public let start: Date
    public let end: Date
    /// The app or device that recorded it.
    public let source: String

    public init(kind: Kind, start: Date, end: Date, source: String) {
        self.kind = kind
        self.start = start
        self.end = end
        self.source = source
    }

    var stage: SleepStage? {
        if case .stage(let stage) = kind { return stage }
        return nil
    }
}

public struct RecordedNight: Codable, Hashable, Sendable {
    public var night: SleepNight
    public var sessions: [SleepSession]

    public init(night: SleepNight, sessions: [SleepSession]) {
        self.night = night
        self.sessions = sessions
    }
}

public enum SleepNights {
    /// A longer gap than this starts a new session.
    static let sessionGap: TimeInterval = 90 * 60

    /// Turns raw samples into nights.
    ///
    /// A watch, a phone and a third-party app can all record the same night. Adding them together would
    /// count it several times, so each session uses its single best source.
    public static func build(from samples: [SleepSample], calendar: Calendar = .current) -> [RecordedNight] {
        let valid = samples.filter { $0.end > $0.start }
        let staged = valid.filter { $0.stage != nil }
        let inBed = valid.filter { $0.stage == nil }

        var sessions = clusters(of: staged, gap: sessionGap).map { cluster -> SleepSession in
            let best = bestSource(in: cluster)
            let spans = withoutOverlaps(cluster.filter { $0.source == best })
            var start = spans[0].start
            var end = spans.map(\.end).max()!
            for sample in inBed where sample.source == best && sample.start < end && sample.end > start {
                start = min(start, sample.start)
                end = max(end, sample.end)
            }
            let asleep = spans.filter { $0.stage != .awake }.reduce(0) { $0 + $1.minutes }
            return SleepSession(start: start, end: end, totalMinutes: Int(asleep.rounded()), stages: spans)
        }
        sessions.removeAll { $0.totalMinutes == 0 }

        // Some phones only record time in bed. Use it when nothing better covers that time.
        let bedOnly = inBed.filter { sample in
            !staged.contains { $0.start < sample.end && $0.end > sample.start }
        }
        for cluster in clusters(of: bedOnly, gap: 0) {
            let start = cluster[0].start
            let end = cluster.map(\.end).max()!
            sessions.append(SleepSession(
                start: start, end: end, totalMinutes: Int((end.timeIntervalSince(start) / 60).rounded()), stages: []))
        }

        return Dictionary(grouping: sessions) { Day($0.end, calendar: calendar) }
            .map { day, sessions in night(day, sessions.sorted { $0.start < $1.start }) }
            .sorted { $0.night.day < $1.night.day }
    }

    private static func night(_ day: Day, _ sessions: [SleepSession]) -> RecordedNight {
        let spans = sessions.flatMap(\.stages).sorted { $0.start < $1.start }
        func minutes(_ stage: SleepStage) -> Int {
            Int(spans.filter { $0.stage == stage }.reduce(0) { $0 + $1.minutes }.rounded())
        }
        let night = SleepNight(
            day: day,
            total: sessions.reduce(0) { $0 + $1.totalMinutes },
            deep: minutes(.deep),
            light: minutes(.light),
            rem: minutes(.rem),
            awake: minutes(.awake),
            awakenings: spans.filter { $0.stage == .awake }.count,
            source: .healthkit,
            start: sessions.first?.start,
            end: sessions.map(\.end).max(),
            stages: spans
        )
        return RecordedNight(night: night, sessions: sessions)
    }

    private static func clusters(of samples: [SleepSample], gap: TimeInterval) -> [[SleepSample]] {
        var result: [[SleepSample]] = []
        var end = Date.distantPast
        for sample in samples.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if result.isEmpty || sample.start.timeIntervalSince(end) > gap {
                result.append([sample])
                end = sample.end
            } else {
                result[result.count - 1].append(sample)
                end = max(end, sample.end)
            }
        }
        return result
    }

    /// Prefers a source that knows sleep stages, then the one that saw the most sleep.
    private static func bestSource(in cluster: [SleepSample]) -> String {
        let bySource = Dictionary(grouping: cluster, by: \.source)
        func score(_ samples: [SleepSample]) -> (Int, Double) {
            let detailed = samples.contains { $0.stage == .deep || $0.stage == .rem }
            let asleep = withoutOverlaps(samples).filter { $0.stage != .awake }.reduce(0) { $0 + $1.minutes }
            return (detailed ? 1 : 0, asleep)
        }
        return bySource
            .map { (source: $0.key, score: score($0.value)) }
            .max { ($0.score.0, $0.score.1, $1.source) < ($1.score.0, $1.score.1, $0.source) }!
            .source
    }

    private static func withoutOverlaps(_ samples: [SleepSample]) -> [StageSpan] {
        var spans: [StageSpan] = []
        var end = Date.distantPast
        for sample in samples.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            guard let stage = sample.stage, sample.end > end else { continue }
            spans.append(StageSpan(stage: stage, start: max(sample.start, end), end: sample.end))
            end = sample.end
        }
        return spans
    }
}
