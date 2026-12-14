"""Turn the WESAD dataset into 60-second HRV readings, like Apple Watch takes.

WESAD (Schmidt et al., ICMI 2018) recorded 15 people in a lab with a chest ECG
through four conditions: baseline, stress (Trier Social Stress Test: public
speaking and mental arithmetic), amusement (funny videos) and meditation.

For each person we detect heartbeats in the chest ECG, split the recording into
60-second windows (Apple Watch's HRV reading is also about one minute of beats)
and write one row per window: subject, start second, condition, SDNN, mean HR.

Usage: python prepare_wesad.py <WESAD folder> <output.csv>
"""

import csv
import pickle
import sys
from pathlib import Path

import neurokit2 as nk
import numpy as np

FS = 700  # chest sensor sampling rate
WINDOW_S = 60
LABELS = {1: "baseline", 2: "stress", 3: "amusement", 4: "meditation"}


def clean_intervals(peaks: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Beat times (s) and RR intervals (ms), dropping implausible or ectopic beats."""
    times = peaks / FS
    rr = np.diff(times) * 1000
    times = times[1:]
    ok = (rr > 300) & (rr < 2000)
    # A beat more than 20 % off the local median is usually a missed or extra peak.
    median = np.array([np.median(rr[max(0, i - 5): i + 6]) for i in range(len(rr))])
    ok &= np.abs(rr - median) < 0.2 * median
    return times[ok], rr[ok]


def windows_for(path: Path):
    with open(path, "rb") as f:
        data = pickle.load(f, encoding="latin1")
    subject = data["subject"]
    ecg = np.asarray(data["signal"]["chest"]["ECG"]).ravel()
    labels = np.asarray(data["label"]).ravel()

    cleaned = nk.ecg_clean(ecg, sampling_rate=FS)
    _, info = nk.ecg_peaks(cleaned, sampling_rate=FS)
    times, rr = clean_intervals(np.asarray(info["ECG_R_Peaks"]))

    total_s = len(ecg) // FS
    for start in range(0, total_s - WINDOW_S + 1, WINDOW_S):
        segment = labels[start * FS:(start + WINDOW_S) * FS]
        values, counts = np.unique(segment, return_counts=True)
        label = int(values[np.argmax(counts)])
        # Only windows that sit fully inside one condition.
        if label not in LABELS or counts.max() < 0.9 * len(segment):
            continue
        in_window = (times >= start) & (times < start + WINDOW_S)
        beats = rr[in_window]
        if len(beats) < 40:
            continue
        yield {
            "subject": subject,
            "start_s": start,
            "condition": LABELS[label],
            "sdnn_ms": round(float(np.std(beats, ddof=1)), 2),
            "mean_hr": round(float(60000 / np.mean(beats)), 1),
            "beats": len(beats),
        }


def main():
    root, out = Path(sys.argv[1]), Path(sys.argv[2])
    files = sorted(root.glob("S*/S*.pkl"), key=lambda p: int(p.stem[1:]))
    if not files:
        sys.exit(f"No S*/S*.pkl files under {root}")
    rows = []
    for path in files:
        subject_rows = list(windows_for(path))
        print(f"{path.stem}: {len(subject_rows)} windows", flush=True)
        rows.extend(subject_rows)
    with open(out, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    print(f"Wrote {len(rows)} windows to {out}")


if __name__ == "__main__":
    main()
