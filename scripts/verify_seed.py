"""Checks what the diagnostics mode recorded from the Simulator's HealthKit
store against the samples HealthSeed.swift wrote into it.

    python3 scripts/verify_seed.py path/to/seed [--watch-log path/to/watch-log.json] [--report out.md]

The folder is Documents/seed from the iPhone Simulator's app container after
StressMonitorUITests ran: expected.json (what was written and the context
each HRV reading should get), log.json (the diagnostics log), samples.csv and
events.csv (the CSV export). --watch-log is the file the Watch Simulator sent
over WatchConnectivity. Prints a Markdown report; exits 1 on any failure.
"""

import csv
import json
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

REFERENCE = datetime(2001, 1, 1, tzinfo=timezone.utc)
HEART_RATE_WINDOW = 15 * 60

lines: list[str] = []
failures = 0
checks = 0


def tally(ok: bool) -> None:
    global failures, checks
    checks += 1
    if not ok:
        failures += 1


def check(ok: bool, text: str) -> None:
    tally(ok)
    lines.append(f"- {'✅' if ok else '❌'} {text}")


def note(text: str) -> None:
    lines.append(f"- ℹ️ {text}")


def ref_date(seconds):
    return None if seconds is None else REFERENCE + timedelta(seconds=seconds)


def iso_date(text):
    return None if text is None else datetime.fromisoformat(text.replace("Z", "+00:00"))


def pairs_to_dict(value):
    """Swift encodes [UUID: T] as a flat [key, value, key, value, ...] array."""
    if isinstance(value, dict):
        return value
    return {value[i]: value[i + 1] for i in range(0, len(value), 2)}


def close(a, b, tolerance):
    if a is None or b is None:
        return a is None and b is None
    return abs(a - b) <= tolerance


def seconds(a, b):
    return None if a is None or b is None else (a - b).total_seconds()


def fmt(value, unit=""):
    if value is None:
        return "–"
    if isinstance(value, float):
        return f"{value:.1f}{unit}"
    return f"{value}{unit}"


def main() -> None:
    argv = sys.argv[1:]
    watch_log = watch_send = report_path = None
    if "--watch-log" in argv:
        i = argv.index("--watch-log")
        watch_log = Path(argv[i + 1])
        del argv[i:i + 2]
    if "--watch-send-result" in argv:
        i = argv.index("--watch-send-result")
        watch_send = Path(argv[i + 1])
        del argv[i:i + 2]
    if "--report" in argv:
        i = argv.index("--report")
        report_path = Path(argv[i + 1])
        del argv[i:i + 2]
    if len(argv) != 1:
        sys.exit(__doc__)
    folder = Path(argv[0])

    lines.append("# Diagnostics mode against the Simulator's HealthKit store\n")
    expected_path = folder / "expected.json"
    if not expected_path.exists():
        check(False, f"{expected_path} missing: the seed did not finish (see the UI test log)")
        finish(report_path)
    expected = json.loads(expected_path.read_text())
    log = json.loads((folder / "log.json").read_text())
    samples = {k.upper(): v for k, v in pairs_to_dict(log["samples"]).items()}
    events = log.get("events", [])

    lines.append(f"iOS {expected['osVersion']} Simulator, time zone {expected['timeZone']}, seeded at {expected['now']}.  ")
    lines.append(f"Written: {len(expected['samples'])} HRV SDNN, {expected['heartRates']} heart rate, "
                 f"{expected['restingHeartRates']} resting heart rate, {expected['workouts']} workout samples.  ")
    lines.append(f"RMSSD type on this iOS: {expected['rmssdSupport']}.\n")

    lines.append("## Recording")
    check(log.get("recordingSince") is not None, "recording start time was stored")
    check(log.get("lastManualRefresh") is not None, "manual refresh time was stored")
    check("hrv_sdnn" in log.get("anchors", {}), "HealthKit anchor for SDNN was stored (next read returns only new samples)")
    check("resting_hr" in log.get("anchors", {}), "HealthKit anchor for resting heart rate was stored")
    delivery = {d["metric"]: d for d in log.get("backgroundDelivery", [])}
    check("hrv_sdnn" in delivery, "background delivery was requested for SDNN")
    if "hrv_sdnn" in delivery:
        d = delivery["hrv_sdnn"]
        note(f"background delivery for SDNN: frequency {d['frequency']}, "
             f"{'enabled' if d['success'] else 'failed: ' + str(d.get('error'))} (the Simulator never delivers in the background)")
    for name, status in sorted(expected["permissions"].items()):
        check(status.startswith("Asked"), f"permission for {name}: {status}")

    lines.append("\n## HRV SDNN samples read back")
    sdnn = {k: v for k, v in samples.items() if v["metric"] == "hrv_sdnn"}
    resting = {k: v for k, v in samples.items() if v["metric"] == "resting_hr"}
    check(len(sdnn) == len(expected["samples"]),
          f"{len(sdnn)} SDNN samples recorded, {len(expected['samples'])} written")
    check(len(resting) == expected["restingHeartRates"],
          f"{len(resting)} resting heart rate samples recorded, {expected['restingHeartRates']} written")
    check(not any(v["metric"] == "hrv_rmssd" for v in samples.values()), "no RMSSD sample mixed in")
    for v in list(sdnn.values())[:1]:
        note(f"source: {v['sourceName']} ({v['sourceBundleID']} {v.get('sourceVersion')}), "
             f"product type {v.get('productType')}, OS {v['osVersion']}, device {v.get('deviceName')} / "
             f"{v.get('deviceModel')} / {v.get('deviceHardware')} / {v.get('deviceSoftware')} / {v.get('deviceManufacturer')}")

    lines.append("\n| reading | SDNN | via | nearest HR | Δt HR | resting HR | workout | min after workout | result |")
    lines.append("|---|---|---|---|---|---|---|---|---|")
    for e in expected["samples"]:
        key = e["id"].upper()
        got = sdnn.get(key)
        problems = []
        if got is None:
            problems.append("not recorded")
        else:
            if not close(got["value"], e["value"], 0.01):
                problems.append(f"value {got['value']}")
            if got["unit"] != "ms":
                problems.append(f"unit {got['unit']}")
            if not close(seconds(ref_date(got["start"]), iso_date(e["start"])), 0, 1):
                problems.append("start time")
            if not close(seconds(ref_date(got["end"]), iso_date(e["end"])), 0, 1):
                problems.append("end time")
            if got["sourceBundleID"] != expected["bundleID"]:
                problems.append(f"source {got['sourceBundleID']}")
            if got.get("deviceHardware") != expected["deviceHardware"]:
                problems.append(f"device hardware {got.get('deviceHardware')}")
            want_via = "backfill" if e["phase"] == "history" else "observer_foreground"
            if got["firstSeenVia"] != want_via:
                problems.append(f"first seen via {got['firstSeenVia']}, wanted {want_via}")
            if not close(got.get("nearestHeartRate"), e.get("nearestHeartRate"), 0.01):
                problems.append(f"nearest HR {got.get('nearestHeartRate')}")
            if not close(got.get("heartRateTimeDifference"), e.get("heartRateTimeDifference"), 1):
                problems.append(f"HR Δt {got.get('heartRateTimeDifference')}")
            if not close(got.get("restingHeartRate"), e.get("restingHeartRate"), 0.01):
                problems.append(f"resting {got.get('restingHeartRate')}")
            if got.get("workoutActive") != e["workoutActive"]:
                problems.append(f"workout active {got.get('workoutActive')}")
            if not close(got.get("minutesSinceWorkoutEnd"), e.get("minutesSinceWorkoutEnd"), 0.1):
                problems.append(f"minutes after workout {got.get('minutesSinceWorkoutEnd')}")
        when = iso_date(e["start"]).astimezone().strftime("%m-%d %H:%M")
        lines.append(f"| {when} {e['label']} | {e['value']:.0f} ms | {got['firstSeenVia'] if got else '–'} | "
                     f"{fmt(e.get('nearestHeartRate'))} | {fmt(e.get('heartRateTimeDifference'), ' s')} | "
                     f"{fmt(e.get('restingHeartRate'))} | {'yes' if e['workoutActive'] else 'no'} | "
                     f"{fmt(e.get('minutesSinceWorkoutEnd'))} | {'✅' if not problems else '❌ ' + '; '.join(problems)} |")
        tally(not problems)

    lines.append("\n## Observer callbacks")
    check(len(events) >= 1, f"{len(events)} observer callbacks logged")
    if events:
        check(events[0]["firstAfterLaunch"] is True, "first callback flagged as the one HealthKit runs at start")
        check(all(ev["appState"] == "active" for ev in events), "all callbacks while the app was active (foreground test)")
        check(all(ev["success"] for ev in events), "no callback failed")
    live = [e for e in expected["samples"] if e["phase"] == "live"]
    if live:
        seen = expected.get("liveSeenVia")
        check(seen == "observer_foreground",
              f"sample written while recording was picked up by the observer query: {seen or 'never seen'}"
              + (f", {expected['liveWaitSeconds']:.1f} s after writing" if expected.get("liveWaitSeconds") is not None else ""))
        got = sdnn.get(live[0]["id"].upper())
        if got and got.get("observerCallbackTime") is not None:
            end = ref_date(got["end"])
            callback = ref_date(got["observerCallbackTime"])
            processed = ref_date(got.get("processingTime"))
            note(f"live sample: end → callback {seconds(callback, end):.1f} s, callback → processed "
                 f"{seconds(processed, callback):.2f} s (the sample was written 40 s in the past on purpose)")
            delivering = [ev for ev in events if ev["newSamples"] >= 1 and ev.get("newestSampleEnd") is not None
                          and abs(seconds(ref_date(ev["newestSampleEnd"]), end)) < 1]
            check(len(delivering) >= 1, "a callback event records delivering the live sample")
            if delivering:
                ev = delivering[0]
                check(ev["processingEnd"] is not None and seconds(ref_date(ev["processingEnd"]), ref_date(ev["callbackTime"])) < 30,
                      "that callback finished processing within 30 s")

    lines.append("\n## CSV export")
    with open(folder / "samples.csv", newline="") as f:
        rows = list(csv.DictReader(f))
    check(len(rows) == len(samples), f"samples.csv has {len(rows)} rows for {len(samples)} samples")
    check(rows and len(rows[0]) == 31, f"samples.csv has {len(rows[0]) if rows else 0} columns (31 expected)")
    by_uuid = {r["sample_uuid"].upper(): r for r in rows}
    csv_ok = True
    for e in expected["samples"]:
        r = by_uuid.get(e["id"].upper())
        if r is None:
            csv_ok = False
            continue
        if e.get("nearestHeartRate") is not None and not close(float(r["hr_nearest"] or "nan"), e["nearestHeartRate"], 0.01):
            csv_ok = False
        if e["phase"] == "history" and r["sample_end_to_first_seen"] != "":
            csv_ok = False
        if e["phase"] == "live" and r["sample_end_to_first_seen"] == "":
            csv_ok = False
    check(csv_ok, "every written SDNN sample is in the CSV with its nearest heart rate; latency empty only for backfill")
    with open(folder / "events.csv", newline="") as f:
        event_rows = list(csv.DictReader(f))
    check(len(event_rows) == len(events), f"events.csv has {len(event_rows)} rows for {len(events)} callbacks")

    if watch_log is not None:
        lines.append("\n## Watch → iPhone transfer (WatchConnectivity, Simulator)")
        sent = watch_send.read_text().strip() if watch_send is not None and watch_send.exists() else "(no result written)"
        note(f"Watch side: {sent}")
        if not watch_log.exists():
            # WCSession.transferFile is queued but never delivered between paired
            # Simulators (reachable, no completion). Only a real Watch can show this.
            note("the iPhone did not receive the Watch log: NOT TESTABLE in the Simulator, real devices only")
        else:
            w = json.loads(watch_log.read_text())
            w_samples = pairs_to_dict(w["samples"])
            check(w.get("recordedOn") == "Watch", f"received log is from the Watch ({w.get('recordedOn')})")
            check(len(w_samples) > 0, f"received log holds {len(w_samples)} samples")

    finish(report_path)


def finish(report_path) -> None:
    lines.append(f"\n**{checks - failures} of {checks} checks passed.**")
    text = "\n".join(lines) + "\n"
    print(text)
    if report_path is not None:
        Path(report_path).write_text(text)
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
