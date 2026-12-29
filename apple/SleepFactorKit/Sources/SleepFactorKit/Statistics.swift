import Foundation

/// The same formulas as the previous app's `utils/statistics.js`, so results stay comparable.
public enum Statistics {
    public struct Box: Hashable, Sendable {
        public let min: Double
        public let q1: Double
        public let median: Double
        public let q3: Double
        public let max: Double
        public let mean: Double
        public let outliers: [Double]
    }

    public static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    public static func median(_ values: [Double]) -> Double? {
        medianOfSorted(values.sorted()[...])
    }

    private static func medianOfSorted(_ sorted: ArraySlice<Double>) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.startIndex + sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The upper of the two middle values when the count is even. The previous app splits numeric
    /// habits into "low" and "high" nights this way.
    static func upperMedian(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    /// Quartiles are the medians of the lower and upper halves, leaving out the middle value of an odd count.
    public static func box(_ values: [Double]) -> Box? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let half = sorted.count / 2
        let middle = medianOfSorted(sorted[...])!
        let q1 = medianOfSorted(sorted[..<half]) ?? middle
        let q3 = medianOfSorted(sorted[(sorted.count - half)...]) ?? middle
        let reach = 1.5 * (q3 - q1)
        return Box(
            min: Swift.max(sorted[0], q1 - reach),
            q1: q1,
            median: middle,
            q3: q3,
            max: Swift.min(sorted[sorted.count - 1], q3 + reach),
            mean: mean(values),
            outliers: sorted.filter { $0 < q1 - reach || $0 > q3 + reach }
        )
    }

    /// Pearson's r, or 0 when either side does not vary.
    public static func correlation(_ x: [Double], _ y: [Double]) -> Double {
        guard x.count == y.count, x.count >= 2 else { return 0 }
        let n = Double(x.count)
        let sumX = x.reduce(0, +)
        let sumY = y.reduce(0, +)
        let sumXY = zip(x, y).reduce(0) { $0 + $1.0 * $1.1 }
        let sumX2 = x.reduce(0) { $0 + $1 * $1 }
        let sumY2 = y.reduce(0) { $0 + $1 * $1 }
        let spread = (n * sumX2 - sumX * sumX) * (n * sumY2 - sumY * sumY)
        guard spread > 0 else { return 0 }
        return (n * sumXY - sumX * sumY) / spread.squareRoot()
    }

    public static func regression(_ x: [Double], _ y: [Double]) -> (slope: Double, intercept: Double)? {
        guard x.count == y.count, x.count >= 2 else { return nil }
        let meanX = mean(x)
        let meanY = mean(y)
        let spread = x.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard spread > 0 else { return nil }
        let slope = zip(x, y).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / spread
        return (slope, meanY - slope * meanX)
    }

    /// Two-sided p-value for r, using the normal distribution in place of Student's t.
    public static func correlationPValue(r: Double, n: Int) -> Double {
        guard r != 0, n >= 3, abs(r) <= 1 else { return 1 }
        let t = r * (Double(n - 2) / (1 - r * r)).squareRoot()
        return 2 * (1 - normalCDF(abs(t)))
    }

    /// Welch's test for two group means, using the normal distribution in place of Student's t.
    public static func groupDifferencePValue(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count >= 2, b.count >= 2 else { return 1 }
        let meanA = mean(a)
        let meanB = mean(b)
        func variance(_ values: [Double], _ mean: Double) -> Double {
            values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
        }
        let error = (variance(a, meanA) / Double(a.count) + variance(b, meanB) / Double(b.count)).squareRoot()
        guard error > 0 else { return meanA == meanB ? 1 : 0 }
        return 2 * (1 - normalCDF(abs((meanA - meanB) / error)))
    }

    static func normalCDF(_ x: Double) -> Double {
        let z = abs(x) / 2.0.squareRoot()
        let t = 1 / (1 + 0.3275911 * z)
        let poly = ((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592
        let erf = 1 - poly * t * exp(-z * z)
        return 0.5 * (1 + (x < 0 ? -erf : erf))
    }

    /// Values outside 1.5 interquartile ranges, using interpolated percentiles. Needs four values.
    public static func outlierBounds(_ values: [Double], multiplier: Double = 1.5) -> ClosedRange<Double>? {
        guard values.count >= 4 else { return nil }
        let sorted = values.sorted()
        func percentile(_ p: Double) -> Double {
            let index = p * Double(sorted.count - 1)
            let lower = Int(index.rounded(.down))
            let upper = Int(index.rounded(.up))
            return sorted[lower] + (sorted[upper] - sorted[lower]) * (index - Double(lower))
        }
        let q1 = percentile(0.25)
        let q3 = percentile(0.75)
        return (q1 - multiplier * (q3 - q1))...(q3 + multiplier * (q3 - q1))
    }
}

/// JavaScript's `Math.round`: halves go up, also for negative numbers.
func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }
func roundToTenth(_ value: Double) -> Double { jsRound(value * 10) / 10 }
