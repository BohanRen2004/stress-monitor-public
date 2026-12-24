# Diagnostics mode against the Simulator's HealthKit store

iOS 26.5.0 Simulator, time zone GMT, seeded at 2026-12-24T11:25:44Z.  
Written: 20 HRV SDNN, 22 heart rate, 3 resting heart rate, 2 workout samples.  
RMSSD type on this iOS: os too old.

## Recording
- ✅ recording start time was stored
- ✅ manual refresh time was stored
- ✅ HealthKit anchor for SDNN was stored (next read returns only new samples)
- ✅ HealthKit anchor for resting heart rate was stored
- ✅ background delivery was requested for SDNN
- ℹ️ background delivery for SDNN: frequency immediate, enabled (the Simulator never delivers in the background)
- ✅ permission for HRV SDNN: Asked. HealthKit hides whether reading is allowed.
- ✅ permission for Heart rate: Asked. HealthKit hides whether reading is allowed.
- ✅ permission for Resting heart rate: Asked. HealthKit hides whether reading is allowed.
- ✅ permission for Workouts: Asked. HealthKit hides whether reading is allowed.

## HRV SDNN samples read back
- ✅ 20 SDNN samples recorded, 20 written
- ✅ 3 resting heart rate samples recorded, 3 written
- ✅ no RMSSD sample mixed in
- ℹ️ source: StressMonitor (io.github.bohanren2004.stressmonitor 1), product type iPhone18,2, OS 26.5.0, device Seed Watch / Watch / Watch8,1 / 27.0 / Apple Inc.

| reading | SDNN | via | nearest HR | Δt HR | resting HR | workout | min after workout | result |
|---|---|---|---|---|---|---|---|---|
| 12-22 02:00 night, heart rate after | 72 ms | backfill | 58 | 120 s | 57 | no | – | ✅ |
| 12-22 03:30 night, heart rate before | 67 ms | backfill | 56 | -300 s | 57 | no | – | ✅ |
| 12-22 10:00 day, no heart rate within 15 min | 47 ms | backfill | – | – | 57 | no | – | ✅ |
| 12-22 14:00 day, two heart rates | 50 ms | backfill | 75 | 150 s | 57 | no | – | ✅ |
| 12-22 17:45 during workout | 32 ms | backfill | 122 | 0 s | 57 | yes | – | ✅ |
| 12-22 18:30 30 min after workout | 42 ms | backfill | 80 | 0 s | 57 | no | 30 | ✅ |
| 12-22 20:30 150 min after workout | 52 ms | backfill | 65 | 0 s | 57 | no | 150 | ✅ |
| 12-22 22:00 4 h after workout | 57 ms | backfill | 60 | 0 s | 57 | no | – | ✅ |
| 12-23 02:00 night, heart rate after | 71 ms | backfill | 57 | 120 s | 56 | no | – | ✅ |
| 12-23 03:30 night, heart rate before | 66 ms | backfill | 55 | -300 s | 56 | no | – | ✅ |
| 12-23 10:00 day, no heart rate within 15 min | 46 ms | backfill | – | – | 56 | no | – | ✅ |
| 12-23 14:00 day, two heart rates | 49 ms | backfill | 75 | 150 s | 56 | no | – | ✅ |
| 12-23 17:45 during workout | 31 ms | backfill | 121 | 0 s | 56 | yes | – | ✅ |
| 12-23 18:30 30 min after workout | 41 ms | backfill | 80 | 0 s | 56 | no | 30 | ✅ |
| 12-23 20:30 150 min after workout | 51 ms | backfill | 65 | 0 s | 56 | no | 150 | ✅ |
| 12-23 22:00 4 h after workout | 56 ms | backfill | 60 | 0 s | 56 | no | – | ✅ |
| 12-24 02:00 night, heart rate after | 70 ms | backfill | 56 | 120 s | 55 | no | – | ✅ |
| 12-24 03:30 night, heart rate before | 65 ms | backfill | 54 | -300 s | 55 | no | – | ✅ |
| 12-24 10:00 day, no heart rate within 15 min | 45 ms | backfill | – | – | 55 | no | – | ✅ |
| 12-24 11:24 written while recording | 61 ms | observer_foreground | 77 | 10 s | 55 | no | – | ✅ |

## Observer callbacks
- ✅ 2 observer callbacks logged
- ✅ first callback flagged as the one HealthKit runs at start
- ✅ all callbacks while the app was active (foreground test)
- ✅ no callback failed
- ✅ sample written while recording was picked up by the observer query: observer_foreground, 0.0 s after writing
- ℹ️ live sample: end → callback 40.0 s, callback → processed 0.02 s (the sample was written 40 s in the past on purpose)
- ✅ a callback event records delivering the live sample
- ✅ that callback finished processing within 30 s

## CSV export
- ✅ samples.csv has 23 rows for 23 samples
- ✅ samples.csv has 31 columns (31 expected)
- ✅ every written SDNN sample is in the CSV with its nearest heart rate; latency empty only for backfill
- ✅ events.csv has 2 rows for 2 callbacks

## Watch → iPhone transfer (WatchConnectivity, Simulator)
- ℹ️ Watch side: Queued. Open Diagnostics on iPhone in a minute. (activation 2, companion installed true, reachable false, transfer: Sent 11:34:31 AM)
- ℹ️ the iPhone did not receive the Watch log: NOT TESTABLE in the Simulator, real devices only

**43 of 43 checks passed.**
