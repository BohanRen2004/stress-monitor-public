#if DEBUG
import Foundation
import StressCore

/// Two weeks of synthetic sleep, heart rate and HRV for the Simulator.
enum TodayDemo {
    static func make(now: Date, calendar: Calendar) -> (sleep: [SleepSegment], heartRate: [HeartRateSample],
                                                        hrv: [HRVSample], restingHR: [RestingHRSample]) {
        let today = calendar.startOfDay(for: now)
        var sleep: [SleepSegment] = []
        var heartRate: [HeartRateSample] = []
        var hrv: [HRVSample] = []
        var restingHR: [RestingHRSample] = []
        // Seeded: the same numbers on every launch, as in DemoData.
        var random = DiagnosticsDemo.Generator(seed: 42)

        for offset in 0..<30 {
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            let short = offset % 5 == 1 // an occasional short night
            let bedtime = day.addingTimeInterval(-(short ? 0.5 : 1.25) * 3600)

            // Repeating ~90-minute cycles: core, deep, core, REM, a brief wake.
            var cursor = bedtime
            let wake = day.addingTimeInterval((short ? 5.5 : 6.75) * 3600)
            let cycle: [(SleepStage, Double)] = [(.core, 25), (.deep, 20), (.core, 20), (.rem, 22), (.awake, 3)]
            outer: while cursor < wake {
                for (stage, minutes) in cycle {
                    let end = min(cursor.addingTimeInterval(minutes * 60), wake)
                    sleep.append(SleepSegment(start: cursor, end: end, stage: stage))
                    cursor = end
                    if cursor >= wake { break outer }
                }
            }

            let nightly = (short ? 38.0 : 52.0) * exp(random.next(in: -0.12...0.12))
            hrv.append(HRVSample(date: day.addingTimeInterval(3 * 3600), sdnnMs: nightly))
            // Waking readings run lower than the night's and vary more.
            for hour in [10.0, 15.0, 20.0] {
                let date = day.addingTimeInterval(hour * 3600)
                let sdnn = nightly * 0.8 * exp(random.next(in: -0.2...0.2))
                if date <= now { hrv.append(HRVSample(date: date, sdnnMs: sdnn)) }
            }
            let resting = short ? 64 : random.next(in: 56...60)
            restingHR.append(RestingHRSample(date: day.addingTimeInterval(8 * 3600), bpm: resting))

            // Heart rate every 5 minutes while awake, with a morning run every other day.
            guard offset < 15 else { continue }
            let end = offset == 0 ? now : day.addingTimeInterval(23 * 3600)
            var time = day.addingTimeInterval(7 * 3600)
            while time < end {
                let hour = time.timeIntervalSince(day) / 3600
                let running = offset % 2 == 0 && hour >= 7.25 && hour < 8
                let bpm = running ? random.next(in: 145...165) : random.next(in: 62...88)
                heartRate.append(HeartRateSample(date: time, bpm: bpm))
                time.addTimeInterval(running ? 60 : 300)
            }
        }
        return (sleep, heartRate, hrv, restingHR)
    }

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
