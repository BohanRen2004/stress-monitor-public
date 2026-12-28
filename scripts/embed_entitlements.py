"""Writes the entitlements into an unsigned archive, so the export keeps them.

    python3 scripts/embed_entitlements.py path/to/StressMonitor.app

The TestFlight workflow archives without signing, because signing at that
point needs a development profile, and Apple only makes one for a team that
has registered a device. The export then signs for distribution, but it takes
the entitlements from the archived binaries. Without this step HealthKit and
the App Group would be silently missing from the uploaded app.
"""

import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def expand(value, group: str):
    if isinstance(value, str):
        return value.replace("$(APP_GROUP_ID)", group)
    if isinstance(value, list):
        return [expand(v, group) for v in value]
    if isinstance(value, dict):
        return {k: expand(v, group) for k, v in value.items()}
    return value


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    phone = Path(sys.argv[1])
    watch = phone / "Watch" / "StressMonitorWatch.app"
    widget = watch / "PlugIns" / "StressMonitorWatchWidgets.appex"
    # Innermost first: signing a bundle seals the bundles inside it.
    for bundle, target in (
        (widget, "StressMonitorWatchWidgets"),
        (watch, "StressMonitorWatch"),
        (phone / "PlugIns" / "StressMonitorWidgets.appex", "StressMonitorWidgets"),
        (phone, "StressMonitor"),
    ):
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        source = plistlib.loads((ROOT / target / f"{target}.entitlements").read_bytes())
        entitlements = expand(source, info["AppGroupID"])
        if "$(" in str(entitlements):
            sys.exit(f"{target}: unexpanded build setting in {entitlements}")
        with tempfile.NamedTemporaryFile(suffix=".plist") as f:
            plistlib.dump(entitlements, f)
            f.flush()
            subprocess.run(
                ["codesign", "--force", "--sign", "-", "--entitlements", f.name, str(bundle)],
                check=True,
            )
        print(f"{target}: {', '.join(sorted(entitlements))}")


if __name__ == "__main__":
    main()
