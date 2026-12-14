import Foundation

enum Statistics {
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    /// Median absolute deviation scaled by 1.4826 so it estimates a standard
    /// deviation for normally distributed data, while ignoring outliers.
    static func robustSpread(_ values: [Double]) -> Double? {
        guard let m = median(values) else { return nil }
        guard let mad = median(values.map { abs($0 - m) }) else { return nil }
        return 1.4826 * mad
    }

    /// The value with half of the total weight below it and half above. When
    /// the weights split exactly in two, the mean of the two values in the
    /// middle, so equal weights give the same answer as `median`.
    static func weightedMedian(_ entries: [(value: Double, weight: Double)]) -> Double? {
        let sorted = entries
            .filter { $0.weight > 0 }
            .sorted { ($0.value, $0.weight) < ($1.value, $1.weight) }
        guard !sorted.isEmpty else { return nil }
        let total = sorted.reduce(0.0) { $0 + $1.weight }
        let half = total / 2
        // Weights such as 1/3 do not add up exactly.
        let tolerance = total * 1e-9
        var running = 0.0
        for (index, entry) in sorted.enumerated() {
            running += entry.weight
            if running > half + tolerance { return entry.value }
            if abs(running - half) <= tolerance {
                return index + 1 < sorted.count ? (entry.value + sorted[index + 1].value) / 2 : entry.value
            }
        }
        return sorted[sorted.count - 1].value
    }

    /// `robustSpread` with a weight per value.
    static func weightedRobustSpread(_ entries: [(value: Double, weight: Double)]) -> Double? {
        guard let m = weightedMedian(entries) else { return nil }
        guard let mad = weightedMedian(entries.map { (value: abs($0.value - m), weight: $0.weight) }) else { return nil }
        return 1.4826 * mad
    }
}
