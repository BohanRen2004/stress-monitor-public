#if DEBUG
import Foundation
import StressCore

/// Sixty days of hourly readings for the Trends tab in the Simulator. Like
/// watchOS 27, the Watch records HRV often. Weekday mornings run tense, the
/// late evening and weekends calm, and the 30 days before the period were a
/// little more stressed, so the comparison has something to show.
enum TrendsDemo {
    /// Every fourth night is short, and the day after it tenser.
    static func isShortNight(daysAgo: Int) -> Bool { daysAgo % 4 == 2 }
    /// Three days in five are spent partly outdoors, and are calmer.
    static func isSunny(daysAgo: Int) -> Bool { daysAgo % 5 < 3 }

    /// - Parameter dayCount: The first 61 days are the same whatever the count.
    static func make(now: Date, calendar: Calendar, dayCount: Int = 61) -> (hrv: [HRVSample], restingHR: [RestingHRSample], sleep: [SleepSegment]) {
        let today = calendar.startOfDay(for: now)
        var hrv: [HRVSample] = []
        var restingHR: [RestingHRSample] = []
        var sleep: [SleepSegment] = []
        var random = DiagnosticsDemo.Generator(seed: 2026)

        for offset in 0..<dayCount {
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            let workday = !calendar.isDateInWeekend(day)
            let earlier = offset >= 30
            // Asleep from 12:15 AM to 7:30 AM, or only from 2 AM.
            let short = isShortNight(daysAgo: offset)
            sleep.append(SleepSegment(start: day.addingTimeInterval((short ? 2 : 0.25) * 3600), end: day.addingTimeInterval(7.5 * 3600), stage: .core))
            hrv.append(HRVSample(date: day.addingTimeInterval(3 * 3600), sdnnMs: 62 * exp(random.next(in: -0.15...0.15)), heartRate: 54))

            for hour in 8...23 {
                // Some hours have no reading: moving, or the Watch off the wrist.
                if random.next(in: 0...1) < 0.25 { continue }
                var factor = 1.0
                if workday {
                    switch hour {
                    case 9...11: factor = 0.62
                    case 14...16: factor = 0.8
                    case 20...23: factor = 1.12
                    default: break
                    }
                } else {
                    factor = hour >= 10 ? 1.12 : 1.0
                }
                // Today matches the Today tab: calm early, tense in the afternoon.
                if offset == 0 {
                    factor = switch hour {
                    case ..<11: 1.12
                    case 11...13: 0.9
                    default: 0.6
                    }
                }
                if offset > 0, short { factor *= 0.86 }
                if offset > 0, !isSunny(daysAgo: offset) { factor *= 0.95 }
                if earlier { factor *= 0.93 }
                // One rough month further back, for the list of months.
                if (90..<120).contains(offset) { factor *= 0.8 }
                let sdnn = 50 * factor * exp(random.next(in: -0.22...0.22))
                let date = day.addingTimeInterval(Double(hour) * 3600 + 20 * 60)
                guard date <= now else { continue }
                hrv.append(HRVSample(date: date, sdnnMs: sdnn, heartRate: 66 + (50 - sdnn) * 0.5 + random.next(in: -3...3)))
            }
            restingHR.append(RestingHRSample(date: day.addingTimeInterval(9 * 3600),
                                             bpm: (workday ? 60 : 57) + random.next(in: -1.5...1.5)))
        }
        return (hrv, restingHR, sleep)
    }
}
#endif
