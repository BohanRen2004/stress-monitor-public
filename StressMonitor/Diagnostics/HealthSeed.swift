#if DEBUG
import Foundation
import HealthKit
import Observation
import SwiftUI

/// iPhone Simulator test (`-seedHealth YES`, run by StressMonitorUITests):
/// writes a known set of HRV, heart rate, resting heart rate and workout
/// samples into the Simulator's Health store, switches diagnostics recording
/// on so they are read back through the real HealthKit queries, adds one more
/// HRV sample for the observer query to catch, and exports the log, the CSV
/// files and what every sample's context should be to Documents/seed.
/// scripts/verify_seed.py compares the two. Debug builds only.
@MainActor
@Observable
final class HealthSeed {
    static let shared = HealthSeed()

    /// Read by the UI test from the banner: "done" or "failed: …" when finished.
    private(set) var status = "starting"

    struct ExpectedSample: Codable {
        var id: UUID
        var phase: String
        var label: String
        var start: Date
        var end: Date
        var value: Double
        var nearestHeartRate: Double?
        var heartRateTimeDifference: Double?
        var restingHeartRate: Double?
        var workoutActive: Bool
        var minutesSinceWorkoutEnd: Double?
    }

    struct Report: Codable {
        var now: Date
        var timeZone: String
        var osVersion: String
        var rmssdSupport: String
        var backfillDays: Int
        var bundleID: String
        var deviceHardware: String
        var samples: [ExpectedSample]
        var heartRates: Int
        var restingHeartRates: Int
        var workouts: Int
        var liveSeenVia: String?
        var liveWaitSeconds: Double?
        var permissions: [String: String]
    }

    private struct HeartRate {
        var time: Date
        var value: Double
    }

    private let store = HKHealthStore()
    private let sdnn = HKQuantityType(.heartRateVariabilitySDNN)
    private let heartRate = HKQuantityType(.heartRate)
    private let resting = HKQuantityType(.restingHeartRate)
    private let device = HKDevice(
        name: "Seed Watch", manufacturer: "Apple Inc.", model: "Watch", hardwareVersion: "Watch8,1",
        firmwareVersion: nil, softwareVersion: "27.0", localIdentifier: nil, udiDeviceIdentifier: nil
    )
    private let milliseconds = HKUnit.secondUnit(with: .milli)
    private let bpm = HKUnit.count().unitDivided(by: .minute())

    static var outputDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("seed", isDirectory: true)
    }

    func run() async {
        guard status == "starting" else { return }
        do {
            try await seed()
            status = "done"
        } catch {
            status = "failed: \(DiagnosticsRecorder.describe(error))"
        }
    }

    /// On a CI Simulator HealthKit sometimes gives up with "Authorization
    /// session timed out" instead of returning an answer, so ask again. Any other error, or a third timeout, fails the seed.
    private func requestPermission(_ types: Set<HKSampleType>) async throws {
        for attempt in 1...3 {
            status = "waiting for Health permission (attempt \(attempt))"
            do {
                return try await store.requestAuthorization(toShare: types, read: Set(types.map { $0 as HKObjectType }))
            } catch {
                guard attempt < 3, error.localizedDescription.contains("timed out") else { throw error }
                try await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func seed() async throws {
        let recorder = DiagnosticsRecorder.shared
        let now = Date()
        let calendar = Calendar.current

        let types: Set<HKSampleType> = [sdnn, heartRate, resting, HKObjectType.workoutType()]
        try await requestPermission(types)

        // Start from nothing, whatever an earlier run left behind.
        UserDefaults.standard.set(false, forKey: DiagnosticsRecorder.recordingKey)
        await recorder.data.clear()
        try? FileManager.default.removeItem(at: Self.outputDirectory)

        status = "writing history"
        var expected: [ExpectedSample] = []
        var heartRates: [HeartRate] = []
        var restingByDay: [Date: Double] = [:]
        var workouts: [DateInterval] = []
        var toSave: [HKSample] = []
        let startOfToday = calendar.startOfDay(for: now)

        for dayOffset in [2, 1, 0] {
            let day = calendar.date(byAdding: .day, value: -dayOffset, to: startOfToday)!
            let d = Double(dayOffset)
            func at(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

            // One resting heart rate per day, like the Watch writes it.
            restingByDay[day] = 55 + d
            toSave.append(HKQuantitySample(type: resting, quantity: HKQuantity(unit: bpm, doubleValue: 55 + d),
                                           start: day, end: day.addingTimeInterval(60), device: device, metadata: nil))

            // A 30-minute workout in the late afternoon.
            let workout = DateInterval(start: at(17.5), end: at(18))
            if workout.end < now.addingTimeInterval(-120) { workouts.append(workout) }

            // HRV readings with heart rates placed to exercise every context rule:
            // (label, hour, SDNN ms, heart rates as (offset from the reading's midpoint in seconds, bpm))
            let plan: [(String, Double, Double, [(Double, Double)])] = [
                ("night, heart rate after", 2.0, 70 + d, [(120, 56 + d)]),
                ("night, heart rate before", 3.5, 65 + d, [(-300, 54 + d)]),
                ("day, no heart rate within 15 min", 10.0, 45 + d, [(1200, 80)]),
                ("day, two heart rates", 14.0, 48 + d, [(-210, 72), (150, 75)]),
                ("during workout", 17.75, 30 + d, [(0, 120 + d)]),
                ("30 min after workout", 18.5, 40 + d, [(0, 80)]),
                ("150 min after workout", 20.5, 50 + d, [(0, 65)]),
                ("4 h after workout", 22.0, 55 + d, [(0, 60)]),
            ]
            for (label, hour, value, beats) in plan {
                let start = at(hour)
                let end = start.addingTimeInterval(60)
                guard end < now.addingTimeInterval(-120) else { continue }
                let mid = start.addingTimeInterval(30)
                for (offset, bpmValue) in beats where mid.addingTimeInterval(offset) < now.addingTimeInterval(-30) {
                    let time = mid.addingTimeInterval(offset)
                    heartRates.append(HeartRate(time: time, value: bpmValue))
                    toSave.append(HKQuantitySample(type: heartRate, quantity: HKQuantity(unit: bpm, doubleValue: bpmValue),
                                                   start: time, end: time, device: device, metadata: nil))
                }
                let sample = HKQuantitySample(type: sdnn, quantity: HKQuantity(unit: milliseconds, doubleValue: value),
                                              start: start, end: end, device: device, metadata: nil)
                toSave.append(sample)
                expected.append(ExpectedSample(id: sample.uuid, phase: "history", label: label, start: start, end: end,
                                               value: value, workoutActive: false))
            }
        }
        try await store.save(toSave)
        for workout in workouts {
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .walking
            let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: device)
            try await builder.beginCollection(at: workout.start)
            try await builder.endCollection(at: workout.end)
            _ = try await builder.finishWorkout()
        }

        status = "switching recording on"
        try await recorder.startRecording()

        status = "writing a live sample"
        try await Task.sleep(for: .seconds(2))
        let liveNow = Date()
        let liveBeat = HeartRate(time: liveNow.addingTimeInterval(-60), value: 77)
        heartRates.append(liveBeat)
        let live = HKQuantitySample(type: sdnn, quantity: HKQuantity(unit: milliseconds, doubleValue: 61),
                                    start: liveNow.addingTimeInterval(-100), end: liveNow.addingTimeInterval(-40),
                                    device: device, metadata: nil)
        expected.append(ExpectedSample(id: live.uuid, phase: "live", label: "written while recording", start: live.startDate,
                                       end: live.endDate, value: 61, workoutActive: false))
        try await store.save([
            HKQuantitySample(type: heartRate, quantity: HKQuantity(unit: bpm, doubleValue: liveBeat.value),
                             start: liveBeat.time, end: liveBeat.time, device: device, metadata: nil),
            live,
        ])

        status = "waiting for the observer callback"
        let liveID = live.uuid
        var liveSeenVia: String?
        var liveWait: Double?
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            if let seen = await recorder.data.samples(where: { $0.id == liveID }).first {
                liveSeenVia = seen.firstSeenVia.rawValue
                liveWait = seen.firstSeen.timeIntervalSince(liveNow)
                break
            }
        }

        status = "exporting"
        for index in expected.indices {
            apply(context: &expected[index], heartRates: heartRates, restingByDay: restingByDay, workouts: workouts, calendar: calendar)
        }
        let rmssd = switch recorder.rmssdSupport {
        case .osTooOld: "os too old"
        case .typeUnknown: "type unknown"
        case .typeExists: "type exists"
        }
        let permissions = await recorder.permissionRequestStatus()
        let result = Report(
            now: now, timeZone: TimeZone.current.identifier, osVersion: DiagnosticsRecorder.osVersion, rmssdSupport: rmssd,
            backfillDays: DiagnosticsRecorder.backfillDays, bundleID: Bundle.main.bundleIdentifier ?? "",
            deviceHardware: device.hardwareVersion ?? "", samples: expected, heartRates: heartRates.count,
            restingHeartRates: restingByDay.count, workouts: workouts.count, liveSeenVia: liveSeenVia,
            liveWaitSeconds: liveWait, permissions: Dictionary(permissions.map { ($0.name, $0.status) }, uniquingKeysWith: { a, _ in a })
        )
        let log = await recorder.data.snapshot()
        let folder = Self.outputDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(result).write(to: folder.appendingPathComponent("expected.json"), options: .atomic)
        try JSONEncoder().encode(log).write(to: folder.appendingPathComponent("log.json"), options: .atomic)
        try DiagnosticsCSV.samples([log]).write(to: folder.appendingPathComponent("samples.csv"), atomically: true, encoding: .utf8)
        try DiagnosticsCSV.events([log]).write(to: folder.appendingPathComponent("events.csv"), atomically: true, encoding: .utf8)
    }

    /// The context DiagnosticsRecorder should attach, from the seed's own
    /// rules: nearest heart rate within 15 minutes, the day's resting heart
    /// rate, a workout overlapping the reading, and minutes since a workout
    /// that ended within 3 hours before it.
    private func apply(
        context sample: inout ExpectedSample,
        heartRates: [HeartRate],
        restingByDay: [Date: Double],
        workouts: [DateInterval],
        calendar: Calendar
    ) {
        let mid = sample.start.addingTimeInterval(sample.end.timeIntervalSince(sample.start) / 2)
        if let nearest = heartRates.min(by: { abs($0.time.timeIntervalSince(mid)) < abs($1.time.timeIntervalSince(mid)) }),
           abs(nearest.time.timeIntervalSince(mid)) <= DiagnosticsRecorder.heartRateWindow {
            sample.nearestHeartRate = nearest.value
            sample.heartRateTimeDifference = nearest.time.timeIntervalSince(mid)
        }
        sample.restingHeartRate = restingByDay[calendar.startOfDay(for: sample.start)]
        sample.workoutActive = workouts.contains { $0.start <= sample.end && $0.end >= sample.start }
        if let lastEnd = workouts.map(\.end).filter({ $0 <= sample.start }).max(),
           sample.start.timeIntervalSince(lastEnd) <= 3 * 3600 {
            sample.minutesSinceWorkoutEnd = sample.start.timeIntervalSince(lastEnd) / 60
        }
    }
}

/// Shows the seeding progress at the bottom of the screen for the UI test.
struct HealthSeedBanner: View {
    @State private var seed = HealthSeed.shared

    var body: some View {
        Text(verbatim: "seed: " + seed.status)
            .font(.caption2)
            .padding(6)
            .background(.yellow.opacity(0.9), in: RoundedRectangle(cornerRadius: 6))
            .padding(.bottom, 70)
            .accessibilityIdentifier("seedStatus")
            .task { await seed.run() }
    }
}
#endif
