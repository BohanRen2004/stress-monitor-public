#if DEBUG
import Foundation

/// Made-up diagnostics logs for the Simulator and the diagnostics tests. Same
/// output every time: a seeded generator, and times relative to `now`.
enum DiagnosticsDemo {
    /// The iPhone's log: 7 days of SDNN shaped like a newer Watch (dense while
    /// still at night, sparse in the day), no RMSSD, resting HR once a day and
    /// observer callbacks with realistic delays, one of them failing while locked.
    static func phoneLog(now: Date, calendar: Calendar = .current) -> DiagnosticsLog {
        var random = Generator(seed: 12)
        var log = DiagnosticsLog(recordedOn: "iPhone")
        let startOfToday = calendar.startOfDay(for: now)
        let recordingStart = calendar.date(byAdding: .day, value: -3, to: startOfToday)!.addingTimeInterval(9 * 3600)
        log.recordingSince = recordingStart
        log.lastManualRefresh = now.addingTimeInterval(-20 * 60)

        for dayOffset in (0..<7).reversed() {
            let day = calendar.date(byAdding: .day, value: -dayOffset, to: startOfToday)!
            var time = day.addingTimeInterval(30 * 60)
            while time < min(day.addingTimeInterval(86_400), now.addingTimeInterval(-15 * 60)) {
                let hour = time.timeIntervalSince(day) / 3600
                let asleep = hour < 6.5 || hour > 23
                let end = time.addingTimeInterval(60)
                let backfill = end < recordingStart
                // Mostly still at night: a reading every 5 to 15 minutes.
                // Daytime: every 1 to 3 hours, when the wearer happens to sit still.
                let next = asleep ? random.next(in: 300...900) : random.next(in: 3600...10_800)
                let delay = random.next(in: 120...3000)
                // Never seen after the demo's "now".
                let firstSeen = min(end.addingTimeInterval(backfill ? 0 : delay), now.addingTimeInterval(-30))
                let via: FirstSeenVia = backfill ? .backfill : (random.next(in: 0...1) < 0.8 ? .observerBackground : .observerForeground)
                var sample = Self.sample(
                    id: random.uuid(), metric: .sdnn,
                    value: (asleep ? 62 : 44) * exp(random.next(in: -0.35...0.35)), unit: "ms",
                    start: time, end: end, recordedOn: "iPhone",
                    firstSeen: backfill ? recordingStart : firstSeen, via: via,
                    callback: backfill ? nil : firstSeen.addingTimeInterval(-0.4)
                )
                sample.nearestHeartRate = (asleep ? 54 : 68) + random.next(in: -4...6)
                sample.heartRateTimeDifference = random.next(in: -90...90)
                sample.restingHeartRate = 58
                sample.workoutActive = false
                if !asleep, hour > 18, hour < 19.5 { sample.minutesSinceWorkoutEnd = (hour - 18) * 60 }
                sample.contextComputedAt = firstSeen
                log.samples[sample.id] = sample
                time = time.addingTimeInterval(next)
            }
            do {
                let resting = Self.sample(
                    id: random.uuid(), metric: .restingHeartRate, value: 57 + random.next(in: 0...4), unit: "count/min",
                    start: day, end: day.addingTimeInterval(min(86_399, now.timeIntervalSince(day) - 60)),
                    recordedOn: "iPhone", firstSeen: max(recordingStart, day.addingTimeInterval(9 * 3600)), via: .manual, callback: nil
                )
                log.samples[resting.id] = resting
            }
        }

        // One callback per batch of new samples, plus a few that brought nothing.
        let delivered = log.samples.values
            .filter { $0.metric == .sdnn && $0.firstSeenVia.isObserver }
            .sorted { $0.firstSeen < $1.firstSeen }
        var lastCallback = Date.distantPast
        for sample in delivered where sample.firstSeen.timeIntervalSince(lastCallback) > 10 * 60 {
            let callback = sample.observerCallbackTime ?? sample.firstSeen
            log.events.append(ObserverEvent(
                metric: .sdnn, recordedOn: "iPhone", callbackTime: callback, firstAfterLaunch: random.next(in: 0...1) < 0.3,
                appState: sample.firstSeenVia == .observerBackground ? "background" : "active",
                protectedDataAvailable: true, processingStart: callback.addingTimeInterval(0.05),
                processingEnd: callback.addingTimeInterval(random.next(in: 0.2...1.5)),
                success: true, newSamples: 1 + Int(random.next(in: 0...3)), newestSampleEnd: sample.end
            ))
            lastCallback = sample.firstSeen
        }
        let locked = startOfToday.addingTimeInterval(4 * 3600)
        log.events.append(ObserverEvent(
            metric: .sdnn, recordedOn: "iPhone", callbackTime: locked, firstAfterLaunch: false, appState: "background",
            protectedDataAvailable: false, processingStart: locked.addingTimeInterval(0.05), processingEnd: locked.addingTimeInterval(0.1),
            success: false, error: "com.apple.healthkit 6: Protected health data is inaccessible", newSamples: 0
        ))
        log.events.sort { $0.callbackTime < $1.callbackTime }
        log.backgroundDelivery = [BackgroundDeliveryStatus(metric: .sdnn, frequency: "immediate", requestedAt: recordingStart, success: true)]
        return log
    }

    /// The Watch's log for the same days: the same SDNN samples (same UUIDs),
    /// each seen on the Watch a few minutes before the iPhone saw it.
    static func watchLog(phone: DiagnosticsLog) -> DiagnosticsLog {
        var random = Generator(seed: 34)
        var log = DiagnosticsLog(recordedOn: "Watch", recordingSince: phone.recordingSince)
        for var sample in phone.samples.values where sample.metric == .sdnn {
            sample.recordedOn = "Watch"
            if sample.firstSeenVia.isObserver {
                let seen = min(sample.firstSeen, sample.end.addingTimeInterval(random.next(in: 60...1800)))
                sample.firstSeen = seen
                sample.observerCallbackTime = seen.addingTimeInterval(-0.3)
                sample.processingTime = seen
                sample.firstSeenVia = .observerBackground
                sample.appState = "background"
            }
            log.samples[sample.id] = sample
        }
        log.backgroundDelivery = [BackgroundDeliveryStatus(metric: .sdnn, frequency: "hourly", requestedAt: phone.recordingSince ?? .now, success: true)]
        return log
    }

    static func sample(
        id: UUID, metric: DiagnosticsMetric, value: Double, unit: String, start: Date, end: Date,
        recordedOn: String, firstSeen: Date, via: FirstSeenVia, callback: Date?
    ) -> DiagnosticsSample {
        DiagnosticsSample(
            id: id, metric: metric, value: value, unit: unit, start: start, end: end,
            sourceName: "Apple Watch", sourceBundleID: "com.apple.health.demo", sourceVersion: "27.0",
            productType: "Watch8,1", osVersion: "27.0.0", deviceName: "Apple Watch", deviceModel: "Watch",
            deviceHardware: "Watch8,1", deviceSoftware: "27.0", deviceManufacturer: "Apple Inc.",
            recordedOn: recordedOn, firstSeen: firstSeen, firstSeenVia: via,
            appState: via == .observerForeground ? "active" : "background",
            observerCallbackTime: callback, processingTime: via == .backfill ? firstSeen : firstSeen.addingTimeInterval(0.6)
        )
    }

    /// Small deterministic generator (SplitMix64) so demo data never changes.
    struct Generator {
        private var state: UInt64

        init(seed: UInt64) { state = seed }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func next(in range: ClosedRange<Double>) -> Double {
            let unit = Double(nextUInt64() >> 11) / Double(1 << 53)
            return range.lowerBound + unit * (range.upperBound - range.lowerBound)
        }

        mutating func uuid() -> UUID {
            let a = nextUInt64(), b = nextUInt64()
            let bytes = (0..<8).map { UInt8(truncatingIfNeeded: a >> ($0 * 8)) } + (0..<8).map { UInt8(truncatingIfNeeded: b >> ($0 * 8)) }
            return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                               bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        }
    }
}
#endif
