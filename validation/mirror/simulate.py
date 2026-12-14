"""Compares the pooled baseline (before app version 0.8) with the waking
baseline on a synthetic history. Run: python3 validation/mirror/simulate.py

The history is shaped like 14 days of real watchOS 27 data from one person:
asleep roughly 05:00 to 14:00, a reading about every five minutes while
asleep (SDNN around 63 ms, heart rate around 55) and clusters of readings
while awake and still (around 51 ms, heart rate around 66). It is made up
from those summary statistics; it is not that person's data. The numbers in
docs/ALGORITHM.md come from the first scenario below.
"""
import math
import random
import statistics

from stress_mirror import (DAY, HOUR, HRV, Seg, build_baseline, build_overnight_baseline, level, night_ending_on,
                           overnight_hrv, score, sleep_sessions, split)

TZ = -6 * HOUR


def make(days=30, seed=7, sleep_recorded=lambda d: True):
    """Returns (local midnight today, readings, sleep segments, resting HR, truth).
    `truth` maps a reading's start to whether it was really taken asleep."""
    rnd = random.Random(seed)
    today = 1_795_000_000 // 86400 * 86400 - TZ
    readings, segments, resting, truth = [], [], [], {}
    for d in range(days, -1, -1):
        day = today - d * DAY
        fell_asleep = day + 5 * HOUR + rnd.uniform(-2400, 2400)
        woke = day + 14 * HOUR + rnd.uniform(-2400, 2400)
        if sleep_recorded(d):
            # 90-minute cycles with a short wake-up at the end of each.
            t = fell_asleep
            while t < woke:
                for stage, minutes in (("core", 25), ("deep", 20), ("core", 20), ("rem", 20), ("awake", rnd.choice([2, 3, 5]))):
                    end = min(t + minutes * 60, woke)
                    segments.append(Seg(t, end, stage))
                    t = end
                    if t >= woke:
                        break
        night_level = rnd.gauss(0, 0.08)
        t = fell_asleep + 600
        while t + 300 <= woke:
            if rnd.random() < 0.72:
                hr = rnd.gauss(55, 4)
                sdnn = 63 * math.exp(night_level + rnd.gauss(0, 0.21) - 0.012 * (hr - 55))
                readings.append(HRV(t, round(sdnn), hr, 300.0))
                truth[t] = True
            t += 300
        # Awake until 05:00 the next day: clusters of back-to-back readings.
        day_level = rnd.gauss(0, 0.08)
        for _ in range(rnd.randint(5, 9)):
            t = rnd.uniform(woke + 900, day + 29 * HOUR - 1800 - HOUR)
            for _ in range(rnd.randint(2, 8)):
                hr = rnd.gauss(66, 10)
                sdnn = 51 * math.exp(day_level + rnd.gauss(0, 0.22) - 0.013 * (hr - 66))
                readings.append(HRV(t, max(round(sdnn), 8), hr, 300.0))
                truth[t] = False
                t += 300 + rnd.choice([0, 0, 0, 30, 300])
        resting.append((day + 16 * HOUR, rnd.gauss(60, 2)))
    readings.sort(key=lambda r: r.start)
    return today, readings, segments, resting, truth


def spread_of(values):
    n = len(values)
    ordered = sorted(values)
    shares = {name: sum(level(v) == name for v in values) / n for name in ("low", "moderate", "high")}
    return ("n=%d median=%.0f quartiles=%d..%d low=%.0f%% moderate=%.0f%% high=%.0f%%" % (
        n, statistics.median(values), ordered[n // 4], ordered[3 * n // 4],
        100 * shares["low"], 100 * shares["moderate"], 100 * shares["high"]))


def compare(label, days=30, seed=7, sleep_recorded=lambda d: True):
    today, readings, segments, resting, truth = make(days, seed, sleep_recorded)
    awake, asleep = split(readings, sleep_sessions(segments))
    right = sum(1 for r in awake if not truth[r.start]) + sum(1 for r in asleep if truth[r.start])
    pooled = build_baseline(readings, resting, today, TZ, per_day_votes=False)
    waking = build_baseline(awake, resting, today, TZ)
    really_awake = [r for r in readings if not truth[r.start]]
    print("--- %s (%d days, seed %d)" % (label, days, seed))
    print("readings %d, labelled asleep %d, labels right %.1f%%" % (len(readings), len(asleep), 100 * right / len(readings)))
    for name, b in (("pooled", pooled), ("waking", waking)):
        print("%s baseline: HRV %.1f ms, ln spread %.3f, heart rate %.1f +/- %.1f"
              % (name, b.hrv_median, b.ln_spread, b.hr_median, b.hr_spread))
    print("waking readings against the pooled baseline:", spread_of([score(r, None, pooled) for r in really_awake]))
    print("waking readings against the waking baseline:", spread_of([score(r, None, waking) for r in really_awake]))
    probe = HRV(0, 47, 66, 300)
    print("SDNN 47 ms at 66 bpm: pooled %d, waking %d" % (score(probe, None, pooled), score(probe, None, waking)))
    print()


def recovery_parts(seed):
    """The HRV part of recovery for the last 14 nights, old rule and new."""
    today, readings, segments, resting, _ = make(30, seed)
    awake, asleep = split(readings, sleep_sessions(segments))
    pooled = build_baseline(readings, resting, today, TZ, per_day_votes=False)
    overnight = build_overnight_baseline(asleep, segments, resting, today)
    old, new = [], []
    for k in range(13, -1, -1):
        night = night_ending_on(today - k * DAY, segments)
        # Before: every reading from falling asleep to an hour after waking, against the pooled baseline.
        during = [r for r in readings if night.start <= r.start <= night.end + HOUR]
        before = math.exp(sum(math.log(r.sdnn) for r in during) / len(during))
        old.append(min(max(55 + 20 * (math.log(before) - pooled.ln_median) / pooled.ln_spread, 0), 100))
        now = overnight_hrv(asleep, night)
        new.append(min(max(55 + 20 * (math.log(now) - overnight.ln_median) / overnight.ln_spread, 0), 100))
    print("seed %d: overnight baseline %.1f ms, ln spread %.3f, %d nights" % (seed, overnight.hrv_median, overnight.ln_spread, overnight.days))
    print("  HRV part before:", " ".join("%3.0f" % v for v in old), "| mean %.0f" % statistics.mean(old))
    print("  HRV part now   :", " ".join("%3.0f" % v for v in new), "| mean %.0f" % statistics.mean(new))


if __name__ == "__main__":
    compare("every sleep recorded")
    compare("every sleep recorded", days=14)
    compare("every sleep recorded", seed=11)
    compare("one sleep in four not recorded", sleep_recorded=lambda d: d % 4 != 0)
    compare("every other sleep not recorded", sleep_recorded=lambda d: d % 2 != 0)
    compare("no sleep recorded at all", sleep_recorded=lambda d: False)
    print("Recovery: the HRV part for 14 nights (55 means a usual night)")
    for seed in (7, 11, 23):
        recovery_parts(seed)
