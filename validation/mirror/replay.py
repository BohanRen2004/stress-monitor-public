"""Replays recorded readings through the scoring rules, before and after
app version 0.8, and prints a Markdown report.

    python3 validation/mirror/replay.py SAMPLES.csv [--sleep SLEEP] [--out report.md]
    python3 validation/mirror/replay.py --demo

SAMPLES.csv is the samples file of the diagnostics export (iPhone Settings
tab, tap Version seven times, Developer diagnostics, Export). It holds HRV
and resting heart rate but no sleep, so sleep comes from one of:

  --sleep sleep.csv    columns start, end, stage (ISO 8601 times; stage is a
                       name such as core, deep, rem, awake, inBed, asleep, or
                       HealthKit's number 0 to 5)
  --sleep export.xml   the Health app's own export (profile picture, Export
                       All Health Data); only the sleep records are read
  nothing              sleep is guessed from how densely the Watch wrote
                       readings. The report says so, and shows how much the
                       result moves with the guess.

Health data is personal: keep the input files and the report out of git.

What "before" means here: the pooled baseline (every reading, asleep or
awake, one plain median) and a score for every reading. Both sides use the
heart rate window of version 0.8, so the difference shown is the baseline
change alone. The export has one nearest heart rate sample per reading, which
stands in for the app's mean over the reading; it is used when it lies inside
the reading or within a minute of it.
"""
import argparse
import csv
import math
import statistics
import sys
import tempfile
import xml.etree.ElementTree as ET
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path

from stress_mirror import (DAY, HOUR, HRV, Seg, build_baseline, build_overnight_baseline, day_of, level, merge,
                           night_ending_on, overnight_hrv, score, sleep_sessions, split)

# The app's rule: a reading is left out when it overlaps a workout or the 30 minutes after it.
WORKOUT_RECOVERY_MINUTES = 30.0
# The app's heart rate window: from a minute before the reading to a minute after it.
HEART_RATE_MARGIN = 60.0

# The columns of DiagnosticsCSV.sampleColumns, in order.
SAMPLE_COLUMNS = [
    "timestamp", "metric", "value", "unit", "start", "end", "sample_uuid",
    "source", "source_bundle_id", "source_version", "product_type", "os_version",
    "device", "device_model", "device_hardware", "device_software", "device_manufacturer",
    "hr_nearest", "hr_time_difference", "resting_hr", "workout_active", "minutes_since_workout_end",
    "recorded_on", "first_seen_via", "app_state", "first_seen_time",
    "observer_callback_time", "processing_time",
    "sample_end_to_first_seen", "sample_end_to_callback", "callback_to_processing",
]


# ---------- Reading the files ----------

def parse_time(text):
    """ISO 8601 with an offset, as the export writes it. Returns (seconds since 1970, offset in seconds)."""
    text = text.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    moment = datetime.fromisoformat(text)
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return moment.timestamp(), moment.utcoffset().total_seconds()


def number(text):
    text = (text or "").strip()
    return float(text) if text else None


def load_samples(path):
    """Returns (readings, resting, tz, facts). `readings` are HRV objects with
    workout-affected ones already left out; `resting` is a list of (time, bpm)."""
    sdnn, resting_rows, offsets = {}, {}, Counter()
    context_resting = {}
    facts = Counter()
    with open(path, newline="", encoding="utf-8") as file:
        for row in csv.DictReader(file):
            metric = row.get("metric", "")
            value = number(row.get("value"))
            if not row.get("start") or not row.get("end"):
                continue
            start, offset = parse_time(row["start"])
            end, _ = parse_time(row["end"])
            key = row.get("sample_uuid") or "%s-%s" % (metric, row["start"])
            if metric == "hrv_rmssd":
                facts["rmssd rows"] += 1
            elif metric == "resting_hr" and value:
                resting_rows[key] = (start, value)
            elif metric == "hrv_sdnn" and value and value > 0:
                offsets[offset] += 1
                heart_rate = number(row.get("hr_nearest"))
                difference = number(row.get("hr_time_difference"))
                duration = max(end - start, 0.0)
                if heart_rate is not None and difference is not None \
                        and abs(difference) > duration / 2 + HEART_RATE_MARGIN:
                    heart_rate = None
                since_workout = number(row.get("minutes_since_workout_end"))
                in_workout = (row.get("workout_active") or "").strip().lower() == "true" \
                    or (since_workout is not None and since_workout <= WORKOUT_RECOVERY_MINUTES)
                # The iPhone's log and the Watch's hold the same sample: keep the row that knows more.
                known = sdnn.get(key)
                if known is None or (known[0].hr is None and heart_rate is not None):
                    sdnn[key] = (HRV(start, value, heart_rate, duration), in_workout, row.get("source", ""))
                day_resting = number(row.get("resting_hr"))
                if day_resting:
                    context_resting[day_of(start, offset)] = (start, day_resting)

    if not sdnn:
        raise SystemExit("No hrv_sdnn rows in %s" % path)
    tz = offsets.most_common(1)[0][0]
    rows = sorted(sdnn.values(), key=lambda entry: entry[0].start)
    readings = [reading for reading, in_workout, _ in rows if not in_workout]
    facts["sdnn readings"] = len(rows)
    facts["left out for workouts"] = len(rows) - len(readings)
    facts["with a heart rate"] = sum(1 for r in readings if r.hr is not None)
    for source, count in Counter(source for _, _, source in rows).items():
        facts["source: %s" % (source or "unknown")] = count
    resting = sorted(resting_rows.values())
    if not resting:
        # No resting heart rate rows: fall back to the value written next to each reading.
        resting = sorted(context_resting.values())
        facts["resting heart rate taken from the reading rows"] = 1
    return readings, resting, tz, facts


def stage_name(text):
    """Maps HealthKit's numbers and the usual names to the mirror's stage names."""
    text = str(text).strip()
    by_number = {"0": "inBed", "1": "asleep", "2": "awake", "3": "core", "4": "deep", "5": "rem"}
    if text in by_number:
        return by_number[text]
    lowered = text.lower().replace(" ", "").replace("_", "")
    for needle, stage in (("core", "core"), ("deep", "deep"), ("rem", "rem"), ("awake", "awake"),
                          ("inbed", "inBed"), ("asleep", "asleep"), ("unspecified", "asleep")):
        if needle in lowered:
            return stage
    return None


def load_sleep_csv(path):
    segments = []
    with open(path, newline="", encoding="utf-8") as file:
        reader = csv.DictReader(file)
        names = {name.lower().replace("_", ""): name for name in reader.fieldnames or []}

        def column(*candidates):
            for candidate in candidates:
                if candidate in names:
                    return names[candidate]
            raise SystemExit("%s: no column named %s" % (path, " or ".join(candidates)))

        start_column, end_column = column("start", "startdate"), column("end", "enddate")
        stage_column = column("stage", "value", "sleepstage")
        for row in reader:
            stage = stage_name(row[stage_column])
            if stage is None or not row[start_column] or not row[end_column]:
                continue
            segments.append(Seg(parse_time(row[start_column])[0], parse_time(row[end_column])[0], stage))
    return segments


def load_sleep_health_export(path):
    """Sleep records from the Health app's export.xml, read as a stream: the file can be very large."""
    segments = []
    for _, element in ET.iterparse(path, events=("end",)):
        if element.tag == "Record" and element.get("type") == "HKCategoryTypeIdentifierSleepAnalysis":
            stage = stage_name(element.get("value", ""))
            if stage is not None:
                start = datetime.strptime(element.get("startDate"), "%Y-%m-%d %H:%M:%S %z").timestamp()
                end = datetime.strptime(element.get("endDate"), "%Y-%m-%d %H:%M:%S %z").timestamp()
                segments.append(Seg(start, end, stage))
        element.clear()
    return segments


def load_sleep(path):
    return load_sleep_health_export(path) if str(path).lower().endswith(".xml") else load_sleep_csv(path)


def infer_sleep(readings, min_hours=3.0, max_gap=20 * 60, min_coverage=0.6):
    """A guess for when no sleep records were exported. On watchOS 27 the
    Watch writes a reading about every five minutes while its wearer is
    asleep and only now and then while awake, so a long, dense run of
    readings is taken to be sleep: gaps of at most `max_gap`, at least
    `min_hours` long, readings covering at least `min_coverage` of it."""
    runs, current = [], []
    for reading in sorted(readings, key=lambda r: r.start):
        if current and reading.start - current[-1].end > max_gap:
            runs.append(current)
            current = []
        current.append(reading)
    if current:
        runs.append(current)
    segments = []
    for run in runs:
        start, end = run[0].start, run[-1].end
        covered = sum(e - s for s, e in merge([(r.start, r.end) for r in run]))
        if end - start >= min_hours * HOUR and covered >= min_coverage * (end - start):
            segments.append(Seg(start, end, "asleep"))
    return segments


# ---------- The replay ----------

def summary(values):
    """Count, median, quartiles and the share at each level."""
    if not values:
        return None
    ordered = sorted(values)
    count = len(ordered)
    shares = {name: sum(1 for v in ordered if level(v) == name) / count for name in ("low", "moderate", "high")}
    return dict(count=count, median=statistics.median(ordered), q1=ordered[count // 4], q3=ordered[(3 * count) // 4],
                low=shares["low"], moderate=shares["moderate"], high=shares["high"])


def resting_on(resting, day_start):
    """The day's latest resting heart rate, which is what the app uses by the evening."""
    values = [bpm for moment, bpm in resting if day_start <= moment < day_start + DAY]
    return values[-1] if values else None


def replay(readings, resting, segments, tz):
    """Walks through the recorded days the way the app would have: each day
    is scored against a baseline built from the days before it."""
    sessions = sleep_sessions(segments)
    awake, asleep = split(readings, sessions)
    days = sorted({day_of(r.start, tz) for r in readings})
    result = dict(days=[], sessions=sessions, awake=awake, asleep=asleep, tz=tz,
                  before_awake=[], before_asleep=[], after_awake=[], recovery=[])

    for day in days:
        day_start = day * DAY - tz
        today = lambda r: day_start <= r.start < day_start + DAY  # noqa: E731
        awake_today = [r for r in awake if today(r)]
        asleep_today = [r for r in asleep if today(r)]
        rhr_today = resting_on(resting, day_start)
        pooled = build_baseline(readings, resting, day_start, tz, per_day_votes=False)
        waking = build_baseline(awake, resting, day_start, tz)
        entry = dict(day=day, awake=len(awake_today), asleep=len(asleep_today), pooled=pooled, waking=waking,
                     sleep=[(s, e) for s, e in sessions if day_start <= e < day_start + DAY])
        if pooled is not None:
            entry["before_awake"] = [score(r, rhr_today, pooled) for r in awake_today]
            entry["before_asleep"] = [score(r, rhr_today, pooled) for r in asleep_today]
            result["before_awake"] += entry["before_awake"]
            result["before_asleep"] += entry["before_asleep"]
        if waking is not None:
            entry["after_awake"] = [score(r, rhr_today, waking) for r in awake_today]
            result["after_awake"] += entry["after_awake"]

        # Recovery's HRV part, 55 on a usual night.
        night = night_ending_on(day_start, segments)
        overnight = build_overnight_baseline(asleep, segments, resting, day_start)
        if night is not None:
            during = [r for r in readings if night.start <= r.start <= night.end + HOUR]
            before = after = None
            if pooled is not None and during:
                mean = math.exp(sum(math.log(r.sdnn) for r in during) / len(during))
                before = hrv_part(mean, pooled)
            value = overnight_hrv(asleep, night)
            if overnight is not None and value is not None:
                after = hrv_part(value, overnight)
            entry["night"] = (night, value, before, after)
            if before is not None and after is not None:
                result["recovery"].append((day, before, after))
        entry["overnight"] = overnight
        result["days"].append(entry)

    # Every day against the baselines of the whole recording. Not what the app
    # would have shown on the day, but it uses all the days, the first week too.
    end = (days[-1] + 1) * DAY - tz
    result["final_pooled"] = build_baseline(readings, resting, end, tz, per_day_votes=False)
    result["final_waking"] = build_baseline(awake, resting, end, tz)
    result["final_overnight"] = build_overnight_baseline(asleep, segments, resting, end)
    if result["final_pooled"] is not None and result["final_waking"] is not None:
        def all_days(group, baseline):
            return [score(r, resting_on(resting, day_of(r.start, tz) * DAY - tz), baseline) for r in group]
        result["whole_before_awake"] = all_days(awake, result["final_pooled"])
        result["whole_before_asleep"] = all_days(asleep, result["final_pooled"])
        result["whole_after_awake"] = all_days(awake, result["final_waking"])
        with_heart_rate = [r for r in awake if r.hr is not None]
        if with_heart_rate:
            usual = HRV(0.0, statistics.median(r.sdnn for r in awake),
                        statistics.median(r.hr for r in with_heart_rate), 300.0)
        else:
            usual = HRV(0.0, statistics.median(r.sdnn for r in awake), None, 300.0)
        result["usual"] = (usual, score(usual, None, result["final_pooled"]), score(usual, None, result["final_waking"]))
    return result


def hrv_part(value, baseline):
    return min(max(55 + 20 * (math.log(value) - baseline.ln_median) / baseline.ln_spread, 0.0), 100.0)


# ---------- The report ----------

def clock(moment, tz):
    return (datetime(1970, 1, 1) + timedelta(seconds=moment + tz)).strftime("%H:%M")


def date(day):
    return (datetime(1970, 1, 1) + timedelta(days=day)).strftime("%m-%d")


def baseline_line(name, baseline):
    if baseline is None:
        return "| %s | not enough days | | | |" % name
    heart = "%.1f ± %.1f" % (baseline.hr_median, baseline.hr_spread) if baseline.hr_median is not None else "none"
    resting = "%.1f" % baseline.rhr_median if baseline.rhr_median is not None else "none"
    return "| %s | %.1f ms | %.3f | %s | %s |" % (name, baseline.hrv_median, baseline.ln_spread, heart, resting)


def summary_line(name, values):
    s = summary(values)
    if s is None:
        return "| %s | 0 | | | | | |" % name
    return "| %s | %d | %.0f | %d to %d | %.0f%% | %.0f%% | %.0f%% |" % (
        name, s["count"], s["median"], s["q1"], s["q3"], 100 * s["low"], 100 * s["moderate"], 100 * s["high"])


SCORE_HEADER = ["| Readings | Count | Median score | Middle half | Low | Moderate | High |",
                "|---|---|---|---|---|---|---|"]


def render(result, facts, sleep_note, tz):
    lines = ["# Replay: pooled baseline (before 0.8) against the waking baseline (0.8)", ""]
    readings = len(result["awake"]) + len(result["asleep"])
    days = result["days"]
    lines += ["## The recording", "",
              "- %d days, %s to %s, UTC%+.1f h" % (len(days), date(days[0]["day"]), date(days[-1]["day"]), tz / HOUR),
              "- %d SDNN readings used (%d in the file, %d left out for workouts), %d with a heart rate"
              % (readings, facts["sdnn readings"], facts["left out for workouts"], facts["with a heart rate"]),
              "- %d labelled asleep (%.0f%%), %d awake" % (len(result["asleep"]), 100 * len(result["asleep"]) / readings,
                                                            len(result["awake"])),
              "- Sleep: %s" % sleep_note, ""]

    lines += ["## Baselines at the end of the recording", "",
              "| Baseline | Usual HRV | Spread (ln) | Heart rate during a reading | Resting heart rate |",
              "|---|---|---|---|---|",
              baseline_line("Pooled (before)", result["final_pooled"]),
              baseline_line("Waking (0.8, stress)", result["final_waking"]),
              baseline_line("Overnight (0.8, recovery)", result["final_overnight"]), ""]

    if "usual" in result:
        usual, before, after = result["usual"]
        heart = " at %.0f bpm" % usual.hr if usual.hr is not None else ""
        lines += ["A usual waking reading (the median, SDNN %.0f ms%s) scores **%d (%s) before and %d (%s) with 0.8**."
                  % (usual.sdnn, heart, before, level(before), after, level(after)), ""]

    scored = [d for d in days if "after_awake" in d]
    lines += ["## Scores, day by day as the app would have shown them", "",
              "Each day is scored against the days before it, so the first week only collects (%d of %d days scored)."
              % (len(scored), len(days)), ""] + SCORE_HEADER + [
              summary_line("Waking, before", result["before_awake"]),
              summary_line("Waking, 0.8", result["after_awake"]),
              summary_line("Asleep, before (0.8 does not score them)", result["before_asleep"]), ""]

    if "whole_after_awake" in result:
        lines += ["## Scores, every day against the baseline of the whole recording", "",
                  "Uses all the days, the first week too. The baseline has seen the readings it scores.", ""]
        lines += SCORE_HEADER + [
            summary_line("Waking, before", result["whole_before_awake"]),
            summary_line("Waking, 0.8", result["whole_after_awake"]),
            summary_line("Asleep, before (0.8 does not score them)", result["whole_before_asleep"]), ""]

    lines += ["## Days", "",
              "| Day | Sleep that ended that day | Asleep | Awake | Waking median before | Waking median 0.8 | Recovery HRV part before | 0.8 |",
              "|---|---|---|---|---|---|---|---|"]
    for d in days:
        sleep = ", ".join("%s to %s" % (clock(s, tz), clock(e, tz)) for s, e in d["sleep"]) or "none"
        before = "%.0f" % statistics.median(d["before_awake"]) if d.get("before_awake") else ""
        after = "%.0f" % statistics.median(d["after_awake"]) if d.get("after_awake") else ""
        night = d.get("night")
        part_before = "%.0f" % night[2] if night and night[2] is not None else ""
        part_after = "%.0f" % night[3] if night and night[3] is not None else ""
        lines.append("| %s | %s | %d | %d | %s | %s | %s | %s |"
                     % (date(d["day"]), sleep, d["asleep"], d["awake"], before, after, part_before, part_after))
    lines.append("")
    if result["recovery"]:
        before = [b for _, b, _ in result["recovery"]]
        after = [a for _, _, a in result["recovery"]]
        lines += ["Recovery's HRV part is 55 on a usual night. Before: %.0f to %.0f (mean %.0f). With 0.8: %.0f to %.0f (mean %.0f)."
                  % (min(before), max(before), statistics.mean(before), min(after), max(after), statistics.mean(after)), ""]
    return "\n".join(lines)


def sensitivity(readings, resting, tz):
    """How much the guessed sleep matters: the same replay with shorter and longer minimum runs."""
    lines = ["## How much the sleep guess matters", "",
             "| Shortest run counted as sleep | Asleep | Usual waking HRV | Waking median score, 0.8 | Low | Moderate | High |",
             "|---|---|---|---|---|---|---|"]
    for hours in (2.0, 3.0, 4.0):
        result = replay(readings, resting, infer_sleep(readings, min_hours=hours), tz)
        s = summary(result.get("whole_after_awake", []))
        waking = result["final_waking"]
        if s is None or waking is None:
            lines.append("| %.0f h | %d | | | | | |" % (hours, len(result["asleep"])))
            continue
        lines.append("| %.0f h | %d (%.0f%%) | %.1f ms | %.0f | %.0f%% | %.0f%% | %.0f%% |"
                     % (hours, len(result["asleep"]), 100 * len(result["asleep"]) / len(readings), waking.hrv_median,
                        s["median"], 100 * s["low"], 100 * s["moderate"], 100 * s["high"]))
    return "\n".join(lines + [""])


# ---------- A made-up recording, to check the file handling ----------

def iso(moment, tz):
    zone = timezone(timedelta(seconds=tz))
    return datetime.fromtimestamp(moment, zone).isoformat(timespec="milliseconds")


def write_demo(folder):
    """Writes the synthetic history of simulate.py in the export's format, twice
    over for the newest readings as the Watch's log would."""
    from simulate import TZ, make
    today, readings, segments, resting, truth = make(days=20)
    samples_path, sleep_path = Path(folder) / "samples.csv", Path(folder) / "sleep.csv"
    with open(samples_path, "w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=SAMPLE_COLUMNS, restval="")
        writer.writeheader()
        for index, reading in enumerate(readings):
            row = dict(timestamp=iso(reading.start, TZ), metric="hrv_sdnn", value="%.3f" % reading.sdnn, unit="ms",
                       start=iso(reading.start, TZ), end=iso(reading.end, TZ), sample_uuid="demo-%d" % index,
                       source="Apple Watch", hr_nearest="%.3f" % reading.hr, hr_time_difference="12.000",
                       workout_active="false", recorded_on="iPhone")
            writer.writerow(row)
            if index >= len(readings) - 50:
                writer.writerow(dict(row, recorded_on="Watch", hr_nearest="", hr_time_difference=""))
        for index, (moment, bpm) in enumerate(resting):
            writer.writerow(dict(timestamp=iso(moment, TZ), metric="resting_hr", value="%.3f" % bpm, unit="count/min",
                                 start=iso(moment, TZ), end=iso(moment, TZ), sample_uuid="demo-resting-%d" % index,
                                 recorded_on="iPhone"))
    with open(sleep_path, "w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file)
        writer.writerow(["start", "end", "stage"])
        for segment in segments:
            writer.writerow([iso(segment.start, TZ), iso(segment.end, TZ), segment.stage])
    return samples_path, sleep_path, (today, readings, segments, resting, truth, TZ)


def demo():
    """Round trip through the files, then the two ways of knowing sleep side by side."""
    problems = []
    with tempfile.TemporaryDirectory() as folder:
        samples_path, sleep_path, (today, made, segments, made_resting, truth, made_tz) = write_demo(folder)
        readings, resting, tz, facts = load_samples(samples_path)
        loaded = load_sleep(sleep_path)

    def check(name, got, expected, tolerance=0.0):
        if abs(got - expected) > tolerance:
            problems.append("%s: got %r, expected %r" % (name, got, expected))

    check("readings", len(readings), len(made))
    check("resting heart rate samples", len(resting), len(made_resting))
    check("sleep segments", len(loaded), len(segments))
    check("time zone", tz, made_tz)
    check("readings with a heart rate", facts["with a heart rate"], len(made))
    direct = build_baseline(split(made, sleep_sessions(segments))[0], made_resting, today, made_tz)
    result = replay(readings, resting, loaded, tz)
    through_files = build_baseline(result["awake"], resting, today, tz)
    # The files keep three decimals, hence the tolerance.
    check("waking baseline HRV", through_files.hrv_median, direct.hrv_median, 0.01)
    check("waking baseline heart rate", through_files.hr_median, direct.hr_median, 0.01)

    print(render(result, facts, "from the sleep file (%d segments)" % len(loaded), tz))
    guessed = infer_sleep(readings)
    guess = replay(readings, resting, guessed, tz)
    # The files round times to milliseconds, so match readings by position, not by time.
    really_asleep = {loaded_one.start: truth[made_one.start] for loaded_one, made_one in zip(readings, made)}
    right = sum(1 for r in guess["asleep"] if really_asleep[r.start]) \
        + sum(1 for r in guess["awake"] if not really_asleep[r.start])
    print("Guessing sleep from reading density instead labels %.1f%% of these readings correctly "
          "(%d asleep against %d from the sleep file)." % (100 * right / len(readings), len(guess["asleep"]),
                                                          len(result["asleep"])))
    print()
    print(sensitivity(readings, resting, tz))
    check("share of labels the guess gets right", min(right / len(readings), 0.9), 0.9)
    print("%d problems" % len(problems))
    for problem in problems:
        print("PROBLEM", problem)
    return 1 if problems else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("samples", nargs="?", help="samples CSV from the diagnostics export")
    parser.add_argument("--sleep", help="sleep.csv (start, end, stage) or the Health app's export.xml")
    parser.add_argument("--out", help="write the report here instead of printing it")
    parser.add_argument("--demo", action="store_true", help="run on a made-up recording and check the file handling")
    arguments = parser.parse_args()
    if arguments.demo:
        return demo()
    if not arguments.samples:
        parser.error("give the samples CSV, or --demo")

    readings, resting, tz, facts = load_samples(arguments.samples)
    if arguments.sleep:
        segments = load_sleep(arguments.sleep)
        first, last = readings[0].start, readings[-1].end
        inside = [g for g in segments if g.end > first - DAY and g.start < last + DAY]
        note = "from %s (%d segments in these days)" % (Path(arguments.sleep).name, len(inside))
        report = render(replay(readings, resting, inside, tz), facts, note, tz)
    else:
        note = ("GUESSED from reading density, because no sleep records were given: runs of readings at least "
                "3 hours long with gaps of at most 20 minutes. The app itself uses the sleep records in Health.")
        report = render(replay(readings, resting, infer_sleep(readings), tz), facts, note, tz)
        report += "\n" + sensitivity(readings, resting, tz)
    if arguments.out:
        Path(arguments.out).write_text(report + "\n", encoding="utf-8")
        print("Wrote %s" % arguments.out)
    else:
        print(report)
    return 0


if __name__ == "__main__":
    sys.exit(main())
