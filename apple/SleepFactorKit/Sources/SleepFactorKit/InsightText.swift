import Foundation

/// Plain sentences for insights. They describe what went together, and never claim a cause.
extension Insight {
    /// "32 min more deep sleep"
    public var headline: String {
        guard let gap, isWorthShowing else { return "No clear pattern yet" }
        return Self.change(gap, metric)
    }

    /// "on nights after exercise"
    public var condition: String {
        let name = habit.name
        switch habit.kind {
        case .yesNo: return "on nights after \(name)"
        case .time: return "when \(name) is earlier"
        case .drinks: return "with more \(name.lowercased()) in your body at bedtime"
        case .number, .text: return "on nights after more \(name)"
        }
    }

    public var evidence: String {
        let sureness = switch confidence {
        case .high: "Strong evidence"
        case .medium: "Some evidence"
        case .low: "Weak evidence"
        case .none: "Not enough evidence yet"
        }
        switch pattern {
        case .groups(_, _, let yes, let no):
            return "\(sureness), from \(Self.nights(yes)) with it and \(no) without"
        case .trend:
            return "\(sureness), from \(Self.nights(nightCount))"
        }
    }

    static func nights(_ count: Int) -> String { "\(count) night\(count == 1 ? "" : "s")" }

    static func change(_ gap: Double, _ metric: SleepMetric) -> String {
        let more = gap > 0
        switch metric.unit {
        case .minutes:
            let noun = switch metric {
            case .total: more ? "more sleep" : "less sleep"
            case .awake: more ? "longer awake" : "less time awake"
            default: (more ? "more " : "less ") + (metric == .rem ? "REM sleep" : metric.label.lowercased())
            }
            return "\(minutes(abs(gap))) \(noun)"
        case .count:
            let count = Int(jsRound(abs(gap)))
            return "\(count) \(more ? "more" : "fewer") awakening\(count == 1 ? "" : "s")"
        case .score:
            let points = roundToTenth(abs(gap))
            let text = points == points.rounded() ? String(Int(points)) : String(points)
            return "\(metric.label) \(text) point\(points == 1 ? "" : "s") \(more ? "higher" : "lower")"
        }
    }

    /// "45 min" or "1h 5m"
    public static func minutes(_ value: Double) -> String {
        let total = Int(jsRound(value))
        if total < 60 { return "\(total) min" }
        return total % 60 == 0 ? "\(total / 60)h" : "\(total / 60)h \(total % 60)m"
    }
}
