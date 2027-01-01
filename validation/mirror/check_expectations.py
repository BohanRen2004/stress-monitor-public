"""Recomputes the numbers asserted in
Packages/StressCore/Tests/StressCoreTests/SleepAwareTests.swift with the
Python mirror. Run: python3 validation/mirror/check_expectations.py

The fixtures below are the same as in the Swift tests. Midnight today is time
zero and the calendar is UTC, so `3 * H` is 3 AM today and `day(2)` is
midnight two days ago.
"""
import math
import sys

from stress_mirror import (DAY, HOUR as H, HRV, Baseline, Night, Seg, analyze, build_baseline,
                           build_overnight_baseline, is_affected_by_workout, is_asleep, median, night_ending_on, nightly_hrv,
                           overnight_hrv, report, sleep_sessions, weighted_median, weighted_spread)

failures = 0


def expect(name, got, want, accuracy=None):
    global failures
    good = abs(got - want) <= accuracy if accuracy is not None else got == want
    if not good:
        failures += 1
    print(("ok    " if good else "FAIL  ") + name + (": %r" % (got,) if good else ": got %r, want %r" % (got, want)))


def day(offset):
    return -offset * DAY


def baseline(hrv, spread=0.15, resting_hr=60.0):
    return Baseline(math.log(hrv), spread, resting_hr, None if resting_hr is None else 3.0, None, None, 20, True)


def day_sleeper_history(days):
    """Asleep 5 AM to 2 PM: 18 five-minute readings asleep and 6 awake a day."""
    hrv, sleep = [], []
    for d in range(1, days + 1):
        start = day(d)
        sleep.append(Seg(start + 5 * H, start + 14 * H, "core"))
        for i in range(18):
            hrv.append(HRV(start + 5 * H + 600 + i * 1800, float(55 + (i * 7 + d * 3) % 23),
                           float(50 + (i * 3 + d) % 11), 300.0))
        for i, hour in enumerate([1, 3, 15, 18, 21, 23]):
            hrv.append(HRV(start + hour * H, float(38 + (i * 5 + d * 2) % 25), float(58 + (i * 3 + d * 5) % 17), 300.0))
    return hrv, sleep


def nights(count, value):
    """Asleep 11 PM to 7 AM with one sleeping reading a night."""
    asleep, sleep = [], []
    for d in range(1, count + 1):
        morning = day(d)
        sleep.append(Seg(morning - H, morning + 7 * H, "core"))
        asleep.append(HRV(morning + 600, value, None, 300.0))
    return asleep, sleep


# --- The problem this version fixes
history, sleep = day_sleeper_history(14)
usual = HRV(2 * H, 50.0, 66.0, 300.0)
aware = analyze(history + [usual], [], [], sleep, 2.5 * H)
expect("waking baseline HRV", aware["baseline"].hrv_median, 50, 0.01)
expect("waking baseline spread", aware["baseline"].ln_spread, 0.189526, 0.0001)
expect("waking baseline heart rate", aware["baseline"].hr_median, 66, 0.01)
expect("waking baseline heart rate spread", aware["baseline"].hr_spread, 5.9304, 0.001)
expect("waking baseline days", aware["baseline"].days, 14)
expect("usual waking reading, with sleep records", aware["scores"][-1][1], 30)
pooled = analyze(history + [usual], [], [], [], 2.5 * H)
expect("pooled baseline HRV", pooled["baseline"].hrv_median, 62, 0.01)
expect("pooled baseline heart rate", pooled["baseline"].hr_median, 57, 0.01)
expect("usual waking reading, without sleep records", pooled["scores"][-1][1], 62)
tense = analyze(history + [HRV(2 * H, 36.0, 78.0, 300.0)], [], [], sleep, 2.5 * H)
expect("tense waking reading", tense["scores"][-1][1], 67)

# --- Today
todays = [HRV(1 * H, 50.0, 66.0, 300.0), HRV(6 * H, 70.0, 54.0, 300.0), HRV(9 * H, 72.0, 53.0, 300.0),
          HRV(12 * H, 68.0, 55.0, 300.0), HRV(14.25 * H, 48.0, 68.0, 300.0)]
result = analyze(history + todays, [], [], sleep + [Seg(5 * H, 14 * H, "core")], 15 * H)
expect("today: status", result["status"], "ready")
expect("today: scored readings", [t for t, _ in result["scores"]], [1 * H, 14.25 * H])
expect("today: sleeping readings", result["asleep_today"], 3)
expect("today: sleep", result["today_sleep"], [(5 * H, 14 * H)])

result = analyze(history + [HRV(5.5 * H, 70.0, 54.0, 300.0), HRV(6 * H, 72.0, 53.0, 300.0)], [], [],
                 sleep + [Seg(5 * H, 6.5 * H, "core")], 7 * H)
expect("only sleeping readings: status", result["status"], "noReadingToday")
expect("only sleeping readings: count", result["asleep_today"], 2)
expect("only sleeping readings: sleep", result["today_sleep"], [(5 * H, 6.5 * H)])

night_sleep = [Seg(-1 * H, 6 * H, "core")]
expect("clipped at midnight", analyze([], [], [], night_sleep, 9 * H, baseline(50))["today_sleep"], [(0.0, 6 * H)])
expect("clipped at now", analyze([], [], [], night_sleep, 4 * H, baseline(50))["today_sleep"], [(0.0, 4 * H)])
expect("yesterday's nap", analyze([], [], [], [Seg(-10 * H, -9 * H, "core")], 9 * H, baseline(50))["today_sleep"], [])

result = analyze([HRV(3 * H, 70.0, None, 300.0), HRV(8 * H, 50.0, None, 300.0)], [], [],
                 [Seg(0.0, 6 * H, "core")], 9 * H, baseline(50))
expect("phone baseline: scores", [v for _, v in result["scores"]], [30])

readings, segments = [], []
for d in range(1, 11):
    start = day(d)
    segments.append(Seg(start + H, start + 8 * H, "core"))
    readings.append(HRV(start + 3 * H, 65.0, None, 300.0))
    if d <= 3:
        readings.append(HRV(start + 15 * H, 48.0, None, 300.0))
expect("collecting counts waking days", analyze(readings, [], [], segments, 12 * H)["status"], ("collecting", 3, 7))

# --- Sleep sessions
segments = [Seg(14 * H, 14.5 * H, "core"), Seg(-1 * H, 2 * H, "core"), Seg(2 * H, 2.25 * H, "awake"),
            Seg(2.25 * H, 4 * H, "deep"), Seg(4.75 * H, 6 * H, "rem"), Seg(-2 * H, 7 * H, "inBed"),
            Seg(9 * H, 9 * H, "core"), Seg(10 * H, 9.5 * H, "core")]
expect("sessions", sleep_sessions(segments), [(-1 * H, 4 * H), (4.75 * H, 6 * H), (14 * H, 14.5 * H)])
segments = [Seg(-3 * H, 7 * H, "asleep"), Seg(-1 * H, 3 * H, "core"), Seg(14 * H, 15 * H, "asleep")]
expect("staged sleep wins", sleep_sessions(segments), [(-1 * H, 3 * H), (14 * H, 15 * H)])

# --- Asleep or awake
one = [(0.0, 6 * H)]
for seconds, want in ((-300, True), (-180, True), (-150, True), (-120, False), (60, False)):
    expect("reading %d s from waking" % seconds, is_asleep(HRV(6 * H + seconds, 60.0, None, 300.0), one), want)
for seconds, want in ((120, True), (180, False)):
    expect("reading %d s before sleep" % seconds, is_asleep(HRV(-seconds, 60.0, None, 300.0), one), want)
for hour, want in ((0, True), (3, True), (6, False), (-0.5, False), (7, False)):
    expect("instant at %s h" % hour, is_asleep(HRV(hour * H, 60.0, None, 0.0), one), want)
two = [(0.0, 1 * H), (1 * H + 120, 2 * H)]
expect("overlap across two sessions", is_asleep(HRV(1 * H - 120, 60.0, None, 300.0), two), True)
expect("afternoon reading", is_asleep(HRV(15 * H, 45.0, None, 300.0), two), False)

# --- One vote per day
def equal(values, weight):
    return [(v, weight) for v in values]


expect("weighted median, 3 values", weighted_median(equal([3, 1, 2], 1)), 2)
expect("weighted median, 4 values", weighted_median(equal([4, 1, 3, 2], 1)), 2.5)
expect("weighted median, thirds", weighted_median(equal([6, 1, 5, 2, 4, 3], 1.0 / 3)), 3.5)
expect("weighted median, zero weights", weighted_median(equal([1, 2], 0)), None)
expect("weighted spread, constant", weighted_spread(equal([5, 5, 5], 1)), 0)
expect("weighted spread, outlier", weighted_spread(equal([1, 2, 3, 4, 100], 0.2)), 1.4826, 0.0001)
entries = [(10.0, 1.0 / 9)] * 9 + [(50.0, 1.0), (60.0, 1.0)]
expect("weighted median follows the weights", weighted_median(entries), 50)
expect("plain median of the same values", median([v for v, _ in entries]), 10)

dense = [HRV(day(d) + 15 * H, 50.0, 60.0) for d in range(1, 10)]
dense += [HRV(day(10) + 8 * H + i * 300, 20.0, 90.0, 300.0) for i in range(100)]
built = build_baseline(dense, [], 0.0)
expect("dense day: HRV", built.hrv_median, 50, 0.001)
expect("dense day: spread", built.ln_spread, 0.10, 0.0001)
expect("dense day: heart rate", built.hr_median, 60, 0.001)
expect("dense day: heart rate spread", built.hr_spread, 3, 0.0001)
expect("dense day: days", built.days, 10)
expect("dense day: plain median for comparison", build_baseline(dense, [], 0.0, per_day_votes=False).hrv_median, 20, 0.001)

# --- Readings have a length
workout = [(10 * H, 11 * H)]
for seconds, want in ((9 * H + 54 * 60, False), (9 * H + 57 * 60, True), (11.5 * H, True), (11.5 * H + 60, False)):
    expect("workout, reading at %d s" % seconds, is_affected_by_workout(HRV(seconds, 50.0, None, 300.0), workout), want)
start = 15 * H
heart_rate = [(start - 90, 200), (start - 30, 66), (start + 150, 70), (start + 330, 74), (start + 400, 200)]
inside = [bpm for t, bpm in heart_rate if start - 60 <= t <= start + 300 + 60]
expect("heart rate around a five-minute reading", sum(inside) / len(inside), 70, 0.001)

# --- Overnight baseline
night = Night(-1 * H, 6 * H, 7 * H)
asleep = [HRV(2 * H, 40.0, None, 300.0), HRV(4 * H, 90.0, None, 300.0), HRV(14 * H, 20.0, None, 300.0),
          HRV(-20 * H, 20.0, None, 300.0)]
expect("overnight HRV", overnight_hrv(asleep, night), 60, 0.001)
expect("overnight HRV without readings", overnight_hrv([], night), None)

asleep, segments = nights(6, 60.0)
expect("six nights", build_overnight_baseline(asleep, segments, [], 0.0), None)
asleep, segments = nights(10, 60.0)
built = build_overnight_baseline(asleep, segments, [(day(1) + 8 * H, 58.0)], 0.0)
expect("ten nights: HRV", built.hrv_median, 60, 0.001)
expect("ten nights: spread", built.ln_spread, 0.08, 0.0001)
expect("ten nights: nights", built.days, 10)
expect("ten nights: calibrated", built.calibrated, False)
expect("ten nights: resting heart rate", built.rhr_median, 58)
asleep, segments = nights(9, 60.0)
asleep += [HRV(day(5) + 600 + i * 300, 30.0, None, 300.0) for i in range(1, 41)]
built = build_overnight_baseline(asleep, segments, [], 0.0)
expect("one value per night: HRV", built.hrv_median, 60, 0.001)
expect("one value per night: nights", built.days, 9)
asleep, segments = nights(8, 60.0)
segments.append(Seg(-1 * H, 7 * H, "core"))
asleep.append(HRV(3 * H, 20.0, None, 300.0))
built = build_overnight_baseline(asleep, segments, [], 0.0)
expect("last night left out: nights", built.days, 8)
expect("last night left out: HRV", built.hrv_median, 60, 0.001)

# --- Recovery
overnight = baseline(66, 0.08)
night_sleep = [Seg(-1 * H, 7 * H, "core")]
result = report(2, 12 * H, night_sleep,
                [HRV(2 * H, 66.0, None, 300.0), HRV(5 * H, 66.0, None, 300.0), HRV(10 * H, 50.0, None, 300.0)],
                [(8 * H, 60.0)], [], baseline(50), overnight)
expect("ordinary night: recovery", result["today"]["recovery"][0], 64)
expect("ordinary night: HRV used", result["today"]["recovery"][3], 66, 0.001)
expect("ordinary night: stress", result["today"]["average_stress"], 30)
expect("ordinary night: from yesterday", result["from_yesterday"], False)

result = report(2, 12 * H, night_sleep, [HRV(3 * H, 58.0, None, 300.0)], [], [], baseline(50), overnight)
expect("poor night: HRV part", result["today"]["recovery"][1], 22.7, 0.1)
expect("poor night: recovery", result["today"]["recovery"][0], 43)
expect("poor night: stress", result["today"]["average_stress"], None)

result = report(2, 12 * H, [Seg(-1 * H, 7 * H, "asleep")], [HRV(7.5 * H, 50.0, None, 300.0)], [], [],
                baseline(50), overnight)
expect("no sleeping readings: HRV used", result["today"]["recovery"][3], 50, 0.001)
expect("no sleeping readings: recovery", result["today"]["recovery"][0], 67)

result = report(2, 12 * H, night_sleep, [HRV(3 * H, 66.0, None, 300.0), HRV(7.25 * H, 52.0, None, 300.0)], [], [],
                baseline(50), None)
expect("first nights: HRV used", result["today"]["recovery"][3], 52, 0.001)
expect("first nights: recovery", result["today"]["recovery"][0], 71)

old_sleep = [Seg(-49 * H, -41 * H, "core")]
up_late = [HRV(0.5 * H, 45.0, None, 300.0)]
expect("no guess, overnight baseline", report(2, 2 * H, old_sleep, up_late, [], [], baseline(50), overnight)["today"]["recovery"], None)
expect("no guess, no overnight baseline", report(2, 2 * H, old_sleep, up_late, [], [], baseline(50), None)["today"]["recovery"], None)
expect("never records sleep", report(2, 2 * H, [], up_late, [], [], baseline(50), None)["today"]["recovery"] is not None, True)

late_night = Night(1 * H, 8 * H, 7 * H)
expect("reading before bed only", nightly_hrv([HRV(0.5 * H, 45.0)], late_night, 0.0), None)
expect("reading before bed and mid-morning", nightly_hrv([HRV(0.5 * H, 45.0), HRV(10 * H, 52.0)], late_night, 0.0), 52)

result = report(2, 16 * H, [], [HRV(8 * H, 50.0), HRV(15 * H, 30.0)], [], [], baseline(50), None)
expect("no sleep records: recovery", result["today"]["recovery"][0], 55)
expect("no sleep records: from yesterday", result["from_yesterday"], False)


# --- Several sleeps a day, with and without stages
split_sleep = [Seg(-29.5 * H, -26.5 * H, "asleep"), Seg(-20 * H, -16.75 * H, "core"), Seg(-9.25 * H, -6.4 * H, "core"),
               Seg(-6.4 * H, -5.917 * H, "core"), Seg(11 * H, 13.5 * H, "asleep"), Seg(13.7 * H, 15.233 * H, "asleep")]
expect("sleep without stages after a nap", night_ending_on(0.0, split_sleep).asleep / H, 4.033, 0.001)
expect("three sleeps in a day", night_ending_on(-24 * H, split_sleep).asleep / H, 9.583, 0.001)

# --- Before today's sleep
def late_sleeper(now):
    return report(3, now, [Seg(-19 * H, -10 * H, "core")],
                  [HRV(-16 * H, 66.0, None, 300.0), HRV(-4 * H, 50.0, None, 300.0), HRV(1 * H, 50.0, None, 300.0)],
                  [], [], baseline(50), overnight)


result = late_sleeper(2 * H)
expect("2 AM: today's own sleep", result["days"][2]["sleep"], None)
expect("2 AM: today's own recovery", result["days"][2]["recovery"], None)
expect("2 AM: yesterday's recovery", result["days"][1]["recovery"][0], 67)
expect("2 AM: from yesterday", result["from_yesterday"], True)
expect("2 AM: sleep shown ends", result["today"]["sleep"].end, -10 * H)
expect("2 AM: sleep performance", result["today"]["performance"], 1)
expect("2 AM: recovery shown", result["today"]["recovery"], result["days"][1]["recovery"])
expect("2 AM: stress", result["today"]["average_stress"], 30)
result = late_sleeper(11 * H)
expect("11 AM: from yesterday", result["from_yesterday"], False)
expect("11 AM: sleep", result["today"]["sleep"], None)
expect("11 AM: recovery", result["today"]["recovery"], None)

print()
print("%d problems" % failures)
sys.exit(1 if failures else 0)
