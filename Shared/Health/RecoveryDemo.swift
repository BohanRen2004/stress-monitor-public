#if DEBUG
import Foundation
import StressCore

/// A month of synthetic sleep and HRV and two weeks of heart rate for the
/// Simulator, on iPhone and Watch alike.
enum RecoveryDemo {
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
            // An occasional short night, except when all is well.
            let short = offset % 5 == 1 && DemoLaunch.state != "push"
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

            var nightly = (short ? 38.0 : 52.0) * exp(random.next(in: -0.12...0.12))
            if offset == 0, DemoLaunch.state == "rest" { nightly = 30 }
            hrv.append(HRVSample(date: day.addingTimeInterval(3 * 3600), sdnnMs: nightly))
            // Waking readings run lower than the night's and vary more.
            for hour in [10.0, 15.0, 20.0] {
                let date = day.addingTimeInterval(hour * 3600)
                let sdnn = nightly * 0.8 * exp(random.next(in: -0.2...0.2))
                if date <= now { hrv.append(HRVSample(date: date, sdnnMs: sdnn)) }
            }
            let usual = short ? 64 : random.next(in: 56...60)
            let resting = offset == 0 && DemoLaunch.state == "rest" ? 68 : usual
            restingHR.append(RestingHRSample(date: day.addingTimeInterval(8 * 3600), bpm: resting))

            // Heart rate every 5 minutes while awake, with a morning run every other day.
            guard offset < 15 else { continue }
            let end = offset == 0 ? now : day.addingTimeInterval(23 * 3600)
            var time = day.addingTimeInterval(7 * 3600)
            while time < end {
                let hour = time.timeIntervalSince(day) / 3600
                let running = offset % 2 == 0 && hour >= 7.25 && hour < 8
                var bpm = running ? random.next(in: 145...165) : random.next(in: 62...88)
                // Today only a short walk so far, unless the day is to be done.
                if offset == 0, running, DemoLaunch.state != "done" { bpm = hour < 7.4 ? 118 : 84 }
                heartRate.append(HeartRateSample(date: time, bpm: bpm))
                time.addTimeInterval(running ? 60 : 300)
            }
        }
        return (sleep, heartRate, hrv, restingHR)
    }
}
#endif
