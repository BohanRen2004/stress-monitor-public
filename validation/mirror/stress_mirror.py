"""A second implementation of StressCore's scoring rules, in plain Python.

Why it exists: the rules were designed here before they were written in
Swift, and the expected numbers in SleepAwareTests.swift come from this file
(see check_expectations.py). Two implementations that agree are worth more
than one that agrees with itself. It is also the quickest way to try a change
on recorded data (replay.py) without a Mac.

It mirrors Packages/StressCore/Sources/StressCore: Statistics, Sleep
(sleepSessions, split), Baseline (build, buildOvernight), StressScorer,
StressAnalysis, Recovery and DailySummary. Strain and body age are not here.

Times are seconds since 1970. `tz` is the local UTC offset in seconds and
only matters for where a day starts.
"""
import math
from bisect import bisect_right
from dataclasses import dataclass
from typing import Optional

DAY = 86400.0
HOUR = 3600.0


@dataclass(frozen=True)
class HRV:
    """One HRV reading. `duration` is 60 s on older watches, 300 s on watchOS 27."""
    start: float
    sdnn: float
    hr: Optional[float] = None
    duration: float = 60.0

    @property
    def end(self):
        return self.start + self.duration


@dataclass(frozen=True)
class Seg:
    """One sleep segment. Stages: inBed, awake, core, deep, rem, asleep (no stage)."""
    start: float
    end: float
    stage: str


STAGED = {"core", "deep", "rem"}


# ---------- Statistics.swift ----------

def median(values):
    if not values:
        return None
    s = sorted(values)
    m = len(s) // 2
    return (s[m - 1] + s[m]) / 2 if len(s) % 2 == 0 else s[m]


def robust_spread(values):
    m = median(values)
    if m is None:
        return None
    return 1.4826 * median([abs(v - m) for v in values])


def weighted_median(pairs):
    """pairs: (value, weight). Half of the weight lies on either side; when
    the weights split exactly in two, the mean of the two middle values."""
    pairs = sorted((v, w) for v, w in pairs if w > 0)
    if not pairs:
        return None
    total = sum(w for _, w in pairs)
    half = total / 2
    tolerance = total * 1e-9
    running = 0.0
    for i, (v, w) in enumerate(pairs):
        running += w
        if running > half + tolerance:
            return v
        if abs(running - half) <= tolerance:
            return (v + pairs[i + 1][0]) / 2 if i + 1 < len(pairs) else v
    return pairs[-1][0]


def weighted_spread(pairs):
    m = weighted_median(pairs)
    if m is None:
        return None
    return 1.4826 * weighted_median([(abs(v - m), w) for v, w in pairs])


# ---------- Sleep.swift: asleep or awake ----------

def merge(intervals, gap=0.0):
    """Joins (start, end) intervals that overlap or lie no more than `gap` apart."""
    out = []
    for s, e in sorted(intervals):
        if out and s - out[-1][1] <= gap:
            out[-1] = (out[-1][0], max(out[-1][1], e))
        else:
            out.append((s, e))
    return out


def sleep_sessions(segments, bridge=30 * 60):
    """Every stretch of sleep, naps included. Unstaged segments count only
    where no staged segment covers the same time."""
    return merge([(g.start, g.end) for g in trusted_asleep(segments)], gap=bridge)


def trusted_asleep(segments, bridge=30 * 60):
    """SleepAnalyzer.trustedAsleep: an unstaged stretch that overlaps a staged
    one is a second source for the same sleep and is left out."""
    staged = [g for g in segments if g.stage in STAGED and g.end > g.start]
    unstaged = [g for g in segments if g.stage == "asleep" and g.end > g.start]
    covered = merge([(g.start, g.end) for g in staged], gap=bridge)
    doubles = [(s, e) for s, e in merge([(g.start, g.end) for g in unstaged], gap=bridge)
               if any(cs < e and ce > s for cs, ce in covered)]
    return staged + [g for g in unstaged if not any(s <= g.start and e >= g.end for s, e in doubles)]


def is_asleep(reading, sessions):
    """At least half of the reading inside sleep. A reading without a length
    uses its instant, in the half-open interval [start, end)."""
    if reading.duration <= 0:
        return any(s <= reading.start < e for s, e in sessions)
    starts = [s for s, _ in sessions]
    i = max(bisect_right(starts, reading.start) - 1, 0)
    overlap = 0.0
    while i < len(sessions) and sessions[i][0] < reading.end:
        overlap += max(0.0, min(reading.end, sessions[i][1]) - max(reading.start, sessions[i][0]))
        i += 1
    return overlap >= reading.duration / 2


def split(readings, sessions):
    """(awake, asleep). Without sleep sessions every reading is awake."""
    awake, asleep = [], []
    for r in readings:
        (asleep if is_asleep(r, sessions) else awake).append(r)
    return awake, asleep


# ---------- Baseline.swift ----------

@dataclass(frozen=True)
class Baseline:
    ln_median: float
    ln_spread: float
    rhr_median: Optional[float]
    rhr_spread: Optional[float]
    hr_median: Optional[float]
    hr_spread: Optional[float]
    days: int
    calibrated: bool

    @property
    def hrv_median(self):
        return math.exp(self.ln_median)


def day_of(t, tz=0.0):
    return math.floor((t + tz) / DAY)


def start_of_day(t, tz=0.0):
    return day_of(t, tz) * DAY - tz


def _resting(rhr, start, end, min_rhr):
    values = [v for t, v in rhr if start <= t < end]
    m = median(values)
    return (m, None) if m is None else (m, max(robust_spread(values), min_rhr))


def build_baseline(hrv, rhr, end, tz=0.0, window_days=30, min_days=7, calibrated_days=14,
                   min_ln=0.10, min_rhr=2.0, min_hr=3.0, min_hr_count=10, per_day_votes=True):
    """BaselineBuilder.build. Pass waking readings for the stress baseline.
    `per_day_votes=False` gives the plain median used before app version 0.8.
    `rhr` is a list of (time, bpm)."""
    start = end - window_days * DAY
    inside = [r for r in hrv if start <= r.start < end and r.sdnn > 0]
    per_day = {}
    for r in inside:
        per_day[day_of(r.start, tz)] = per_day.get(day_of(r.start, tz), 0) + 1
    if len(per_day) < min_days:
        return None

    def weight(r, counts):
        return 1.0 / counts[day_of(r.start, tz)] if per_day_votes else 1.0

    ln = [(math.log(r.sdnn), weight(r, per_day)) for r in inside]
    rhr_median, rhr_spread = _resting(rhr, start, end, min_rhr)
    with_hr = [r for r in inside if r.hr is not None and r.hr > 0]
    hr_median = hr_spread = None
    if len(with_hr) >= min_hr_count:
        hr_days = {}
        for r in with_hr:
            hr_days[day_of(r.start, tz)] = hr_days.get(day_of(r.start, tz), 0) + 1
        pairs = [(r.hr, weight(r, hr_days)) for r in with_hr]
        hr_median = weighted_median(pairs)
        hr_spread = max(weighted_spread(pairs), min_hr)
    return Baseline(weighted_median(ln), max(weighted_spread(ln), min_ln), rhr_median, rhr_spread,
                    hr_median, hr_spread, len(per_day), len(per_day) >= calibrated_days)


# ---------- StressScorer.swift ----------

def score(reading, rhr_today, baseline, w_hrv=0.5, w_hr=0.3, w_rhr=0.2):
    hrv_z = (math.log(reading.sdnn) - baseline.ln_median) / baseline.ln_spread
    parts = [(w_hrv, -hrv_z)]
    if reading.hr is not None and baseline.hr_median is not None:
        parts.append((w_hr, (reading.hr - baseline.hr_median) / baseline.hr_spread))
    if rhr_today is not None and baseline.rhr_median is not None:
        parts.append((w_rhr, (rhr_today - baseline.rhr_median) / baseline.rhr_spread))
    combined = sum(w * z for w, z in parts) / sum(w for w, _ in parts)
    raw = min(max(30 + 20 * combined, 0.0), 100.0)
    return int(math.floor(raw + 0.5))  # Swift's rounded(): halves away from zero


def level(value):
    return "low" if value < 40 else ("moderate" if value < 70 else "high")


def is_affected_by_workout(reading, workouts, recovery=30 * 60):
    """workouts: (start, end). True when any part of the reading is inside a
    workout or the 30 minutes after it."""
    return any(reading.end >= s and reading.start <= e + recovery for s, e in workouts)


# ---------- StressAnalysis.swift ----------

def analyze(hrv, rhr, workouts, sleep, now, preferred=None, tz=0.0):
    today = start_of_day(now, tz)
    sessions = sleep_sessions(sleep)
    awake, asleep = split([r for r in hrv if not is_affected_by_workout(r, workouts)], sessions)

    def is_today(r):
        return today <= r.start <= now

    today_sleep = [(max(s, today), min(e, now)) for s, e in sessions if min(e, now) > max(s, today)]
    asleep_today = len([r for r in asleep if is_today(r)])
    rhr_today = [v for t, v in sorted(rhr) if today <= t <= now]
    rhr_today = rhr_today[-1] if rhr_today else None
    baseline = preferred or build_baseline(awake, rhr, today, tz)
    if baseline is None:
        days = len({day_of(r.start, tz) for r in awake if r.start < today})
        return dict(status=("collecting", days, 7) if hrv else "noData", baseline=None, scores=[],
                    today_sleep=today_sleep, asleep_today=asleep_today)
    scored = sorted([r for r in awake if is_today(r) and r.sdnn > 0], key=lambda r: r.start)
    scores = [(r.start, score(r, rhr_today, baseline)) for r in scored]
    return dict(status="ready" if scores else "noReadingToday", baseline=baseline, scores=scores,
                today_sleep=today_sleep, asleep_today=asleep_today)


# ---------- Sleep.swift: the main sleep of a day ----------

@dataclass(frozen=True)
class Night:
    start: float
    end: float
    asleep: float


def night_ending_on(day_start, segments, session_gap=3 * HOUR):
    """SleepAnalyzer.night: every sleep that belongs to the day, with the times
    of the longest. One that began at 18:00 or later belongs to the next day,
    any other to the day it ended on. `day_start` is local midnight."""
    def day_of_sleep(s, e):
        start_day, end_day = (day_start + math.floor((t - day_start) / DAY) * DAY for t in (s, e))
        return max(end_day, start_day + DAY) if s - start_day >= 18 * HOUR else end_day

    nearby = [g for g in segments if g.end > day_start - 36 * HOUR and g.start < day_start + 60 * HOUR]
    trusted = trusted_asleep(nearby)
    stretches = [(s, e) for s, e in merge([(g.start, g.end) for g in trusted], gap=30 * 60)
                 if day_of_sleep(s, e) == day_start]
    candidates = [g for g in trusted if any(s <= g.start and e >= g.end for s, e in stretches)]
    if not candidates:
        return None
    sessions, current_end = [], None
    for g in sorted(candidates, key=lambda g: g.start):
        if current_end is not None and g.start - current_end < session_gap:
            sessions[-1].append(g)
            current_end = max(current_end, g.end)
        else:
            sessions.append([g])
            current_end = g.end

    def asleep(session):
        return sum(e - s for s, e in merge([(g.start, g.end) for g in session]))

    best = max(sessions, key=asleep)
    return Night(min(g.start for g in best), max(g.end for g in best), asleep(candidates))


def sleep_need(nights):
    if len(nights) < 3:
        return 8 * HOUR
    return min(max(median([n.asleep for n in nights]), 7 * HOUR), 9 * HOUR)


# ---------- Recovery.swift ----------

def overnight_hrv(asleep, night):
    """Geometric mean of the sleeping readings whose midpoint is inside the night."""
    inside = [r for r in asleep if r.sdnn > 0 and night.start <= r.start + r.duration / 2 <= night.end]
    if not inside:
        return None
    return math.exp(sum(math.log(r.sdnn) for r in inside) / len(inside))


def build_overnight_baseline(asleep, segments, rhr, end, window_days=30, min_days=7,
                             calibrated_days=14, min_ln=0.08, min_rhr=2.0):
    """BaselineBuilder.buildOvernight: one value per night."""
    values = []
    for k in range(1, window_days + 1):
        night = night_ending_on(end - k * DAY, segments)
        value = overnight_hrv(asleep, night) if night is not None else None
        if value is not None:
            values.append(math.log(value))
    if len(values) < min_days:
        return None
    rhr_median, rhr_spread = _resting(rhr, end - window_days * DAY, end, min_rhr)
    return Baseline(median(values), max(robust_spread(values), min_ln), rhr_median, rhr_spread,
                    None, None, len(values), len(values) >= calibrated_days)


def nightly_hrv(samples, night, day_start):
    """RecoveryCalculator.nightlyHRV, the waking estimate."""
    if night is not None:
        during = [r for r in samples if night.start <= r.start <= night.end + HOUR and r.sdnn > 0]
        if during:
            return math.exp(sum(math.log(r.sdnn) for r in during) / len(during))
    earliest = max(day_start, night.start if night is not None else day_start)
    morning = [r for r in samples if earliest <= r.start < day_start + 12 * HOUR and r.sdnn > 0]
    return min(morning, key=lambda r: r.start).sdnn if morning else None


def recovery(nightly, rhr_today, sleep_performance, baseline):
    """(value, hrv part, resting heart rate part)."""
    def clamp(v):
        return min(max(v, 0.0), 100.0)

    hrv_part = clamp(55 + 20 * (math.log(nightly) - baseline.ln_median) / baseline.ln_spread)
    weighted, weights = 0.55 * hrv_part, 0.55
    rhr_part = None
    if rhr_today is not None and baseline.rhr_median is not None:
        rhr_part = clamp(55 - 20 * (rhr_today - baseline.rhr_median) / baseline.rhr_spread)
        weighted += 0.25 * rhr_part
        weights += 0.25
    if sleep_performance is not None:
        weighted += 0.20 * clamp(sleep_performance * 100)
        weights += 0.20
    return int(math.floor(weighted / weights + 0.5)), hrv_part, rhr_part


# ---------- DailySummary.swift ----------

def report(day_count, now, segments, hrv, rhr, workouts, baseline, overnight_baseline=None, tz=0.0,
           last_sleep_limit=20 * HOUR):
    """DailyAnalyzer.report without strain. Each recovery is
    (value, hrv part, resting heart rate part, HRV used)."""
    today = start_of_day(now, tz)
    days = [today - k * DAY for k in reversed(range(day_count))]

    def nights(count):
        found = [night_ending_on(today - k * DAY, segments) for k in range(count)]
        return [n for n in found if n is not None]

    need = sleep_need(nights(14))
    sessions = sleep_sessions(segments)
    awake, asleep = split(hrv, sessions)
    records_sleep = bool(sessions)
    summaries = []
    for d in days:
        day_end = min(d + DAY, now)
        night = night_ending_on(d, segments)
        performance = None if night is None else min(night.asleep / need, 1.0)
        day_rhr = [v for t, v in sorted(rhr) if d <= t < day_end]
        day_rhr = day_rhr[-1] if day_rhr else None
        result = None
        overnight = overnight_hrv(asleep, night) if (overnight_baseline is not None and night is not None) else None
        if overnight is not None:
            result = recovery(overnight, day_rhr, performance, overnight_baseline) + (overnight,)
        elif baseline is not None and (night is not None or not records_sleep):
            waking = nightly_hrv(awake, night, d)
            if waking is not None:
                result = recovery(waking, day_rhr, performance, baseline) + (waking,)
        average = None
        if baseline is not None:
            scores = [score(r, day_rhr, baseline) for r in awake
                      if d <= r.start < day_end and r.sdnn > 0 and not is_affected_by_workout(r, workouts)]
            if scores:
                average = sum(scores) / len(scores)
        summaries.append(dict(day=d, sleep=night, performance=performance, recovery=result, average_stress=average))

    current = dict(summaries[-1])
    from_yesterday = False
    doze = current["sleep"]
    if (doze is None or (doze.end <= today and doze.asleep < 3 * HOUR)) and len(summaries) >= 2:
        previous = summaries[-2]
        if previous["sleep"] is not None and now - previous["sleep"].end < last_sleep_limit:
            current.update(sleep=previous["sleep"], performance=previous["performance"], recovery=previous["recovery"])
            from_yesterday = True
    return dict(days=summaries, today=current, from_yesterday=from_yesterday)
