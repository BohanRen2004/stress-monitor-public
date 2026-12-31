#if DEBUG
import Foundation
import StressCore

/// Synthetic activity and sleep vitals for the Simulator, next to `RecoveryDemo`.
enum TodayDemo {
    /// Sixty days of steps, daylight and exercise. Today has little of each so
    /// far, and hardly any time outdoors.
    static func activity(now: Date, calendar: Calendar) -> [DailyActivity] {
        let today = calendar.startOfDay(for: now)
        var random = DiagnosticsDemo.Generator(seed: 11)
        return (0..<60).reversed().map { offset in
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            let indoors = !TrendsDemo.isSunny(daysAgo: offset)
            let steps = random.next(in: 4_200...7_400)
            let daylight = indoors ? random.next(in: 4...16) : random.next(in: 28...55)
            let exercise = random.next(in: 14...38)
            if offset == 0 { return DailyActivity(day: day, steps: 3_240, daylightMinutes: 8, exerciseMinutes: 22) }
            return DailyActivity(day: day, steps: steps.rounded(), daylightMinutes: daylight.rounded(), exerciseMinutes: exercise.rounded())
        }
    }

    /// Breathing, blood oxygen, wrist temperature and heart rate during each
    /// demo night. Last night runs 0.5 °C warm, so the card shows a flag.
    static func vitals(now: Date, calendar: Calendar) -> [VitalKind: [VitalPoint]] {
        let today = calendar.startOfDay(for: now)
        var random = DiagnosticsDemo.Generator(seed: 7)
        var points: [VitalKind: [VitalPoint]] = [:]
        for offset in 0..<30 {
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            let short = offset % 5 == 1
            let bedtime = day.addingTimeInterval(-(short ? 0.5 : 1.25) * 3600)
            let wake = day.addingTimeInterval((short ? 5.5 : 6.75) * 3600)
            for hour in [1.0, 3.0, 5.0] {
                let date = day.addingTimeInterval(hour * 3600)
                points[.respiratoryRate, default: []].append(VitalPoint(start: date, value: random.next(in: 14.2...15.2)))
                points[.oxygenSaturation, default: []].append(VitalPoint(start: date, value: random.next(in: 95.5...98)))
                points[.heartRate, default: []].append(VitalPoint(start: date, value: (short ? 56 : 51) + random.next(in: -1.5...1.5)))
            }
            let warm = offset == 0 ? 0.5 : 0
            points[.wristTemperature, default: []].append(
                VitalPoint(start: bedtime, end: wake, value: 35.9 + warm + random.next(in: -0.08...0.08))
            )
        }
        return points
    }
}
#endif
