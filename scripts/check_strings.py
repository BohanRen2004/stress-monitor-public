"""Checks that every tr("...") string in the app has a Simplified Chinese
translation with the same placeholders. Run: python3 scripts/check_strings.py"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ["StressMonitor", "StressMonitorWatch", "StressMonitorWatchWidgets", "StressMonitorWidgets", "Shared"]
# Strings defined in StressCore and translated by the app with tr(value).
CORE_KEYS = {
    "Low", "Moderate", "High",
    "Resting heart rate", "Cardio fitness (VO2 max)", "Daily steps", "Sleep",
    "low heart rate", "high heart rate", "poor recording", "other",
}
STRINGS = ROOT / "Shared/Localization/zh-Hans.lproj/Localizable.strings"


def unescape(s: str) -> str:
    return s.replace('\\"', '"').replace("\\\\", "\\")


keys = set(CORE_KEYS)
for folder in SOURCES:
    for path in (ROOT / folder).rglob("*.swift"):
        for match in re.finditer(r'tr\("((?:[^"\\]|\\.)*)"', path.read_text()):
            keys.add(unescape(match.group(1)))

translations = {
    unescape(k): unescape(v)
    for k, v in re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', STRINGS.read_text(), re.M)
}

problems = []
for key in sorted(keys):
    if key not in translations:
        problems.append(f"missing: {key}")
        continue
    value = translations[key]
    if len(re.findall(r"%@", key)) != len(re.findall(r"%(?:\d\$)?@", value)) or key.count("%%") != value.count("%%"):
        problems.append(f"placeholders differ: {key} -> {value}")
for key in sorted(set(translations) - keys):
    problems.append(f"unused: {key}")

print(f"{len(keys)} strings, {len(problems)} problems")
for problem in problems:
    print("  " + problem)
sys.exit(1 if problems else 0)
