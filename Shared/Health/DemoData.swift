#if DEBUG
import Foundation
import StressCore

/// Fake history for the Simulator: 30 days around 50 ms HRV while awake and
/// higher while asleep, and a today that drifts from normal into elevated
/// stress during the afternoon.
///
/// The numbers come from a seeded generator, so the demo shows the same
/// values on every launch, on iPhone and Watch alike, and screenshots from
/// two runs can be compared.
enum DemoData {
    /// Demo data always pretends it is 5:30 PM today, so the screens look the
    /// same (a full day of readings) whenever the demo is opened.
    static func clock(calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: .now).addingTimeInterval(17.5 * 3600)
    }

    static func make(now: Date, calendar: Calendar) -> (hrv: [HRVSample], restingHR: [RestingHRSample], sleep: [SleepSegment]) {
        let startOfToday = calendar.startOfDay(for: now)
        var hrv: [HRVSample] = []
        var restingHR: [RestingHRSample] = []
        var sleep: [SleepSegment] = []
        var random = DiagnosticsDemo.Generator(seed: 42)

        for dayOffset in 0...30 {
            let day = calendar.date(byAdding: .day, value: -dayOffset, to: startOfToday)!
            // Asleep from 11:30 PM the evening before to 6:45 AM.
            sleep.append(SleepSegment(start: day.addingTimeInterval(-0.5 * 3600), end: day.addingTimeInterval(6.75 * 3600), stage: .core))
            guard dayOffset > 0 else { continue }
            for hour in [2, 8, 14, 20] {
                // The 2 AM reading is taken asleep: higher HRV, lower heart rate.
                let asleep = hour == 2
                let sdnn = (asleep ? 62.0 : 50.0) * exp(random.next(in: -0.2...0.2))
                let heartRate = asleep ? random.next(in: 52...58) : random.next(in: 62...70)
                hrv.append(HRVSample(date: day.addingTimeInterval(Double(hour) * 3600), sdnnMs: sdnn, heartRate: heartRate))
            }
            restingHR.append(RestingHRSample(date: day.addingTimeInterval(9 * 3600), bpm: random.next(in: 57...62)))
        }

        // 1 AM and 4 AM are asleep and not scored. The waking readings start
        // low, turn moderate around midday and high in the afternoon.
        let todayCurve: [(hour: Double, sdnn: Double)] = [
            (1, 64), (4, 61), (7, 55), (9, 52), (11, 47), (13, 41), (15, 33), (17, 35), (19, 41), (21, 46),
        ]
        for point in todayCurve {
            let date = startOfToday.addingTimeInterval(point.hour * 3600)
            // Heart rate climbs as HRV drops, as it does under stress.
            let heartRate = 66 + (50 - point.sdnn) * 0.6
            if date <= now { hrv.append(HRVSample(date: date, sdnnMs: point.sdnn, heartRate: heartRate)) }
        }
        restingHR.append(RestingHRSample(date: startOfToday.addingTimeInterval(6 * 3600), bpm: 62))

        return (hrv, restingHR, sleep)
    }
}
#endif
