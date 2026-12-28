"""Checks a built StressMonitor.app before it goes anywhere near TestFlight.

    python3 scripts/verify_bundle.py path/to/StressMonitor.app [--entitlements | --signed] [--build N]

Always checked: the iPhone widgets, the Watch app and its complication are
embedded where iOS expects them, all bundle IDs share one prefix, the Watch points back at the
iPhone app, the App Group matches, Health usage strings and the app icon are
present, and the entitlement files ask for HealthKit and background delivery.
With --entitlements, the entitlements actually signed into each binary are
checked too, with the App Group resolved. --signed (an exported app) also
checks that one team signed all four for distribution.
"""

import plistlib
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
problems: list[str] = []


def check(condition: bool, message: str) -> None:
    print(("  ok    " if condition else "  FAIL  ") + message)
    if not condition:
        problems.append(message)


def info(bundle: Path) -> dict:
    with open(bundle / "Info.plist", "rb") as f:
        return plistlib.load(f)


def source_entitlements(path: str) -> dict:
    with open(ROOT / path, "rb") as f:
        return plistlib.load(f)


def signed_entitlements(bundle: Path) -> dict:
    out = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)],
        capture_output=True, check=True,
    ).stdout
    return plistlib.loads(out) if out.strip() else {}


def main() -> None:
    argv = sys.argv[1:]
    expected_build = None
    if "--build" in argv:
        i = argv.index("--build")
        expected_build = argv[i + 1]
        del argv[i:i + 2]
    args = [a for a in argv if not a.startswith("--")]
    signed = "--signed" in argv
    entitlements = signed or "--entitlements" in argv
    if len(args) != 1:
        sys.exit(__doc__)
    phone = Path(args[0])
    watch = phone / "Watch" / "StressMonitorWatch.app"
    widget = watch / "PlugIns" / "StressMonitorWatchWidgets.appex"

    home = phone / "PlugIns" / "StressMonitorWidgets.appex"

    print("Embedding")
    check(phone.is_dir(), f"iPhone app exists: {phone}")
    check(watch.is_dir(), "Watch app embedded at StressMonitor.app/Watch/StressMonitorWatch.app")
    check(widget.is_dir(), "Complication embedded at StressMonitorWatch.app/PlugIns/StressMonitorWatchWidgets.appex")
    check(home.is_dir(), "iPhone widgets embedded at StressMonitor.app/PlugIns/StressMonitorWidgets.appex")
    if problems:
        finish()

    p, w, x, h = info(phone), info(watch), info(widget), info(home)
    app_id = p["CFBundleIdentifier"]
    group = p.get("AppGroupID", "")

    print("Identity")
    print(f"        iPhone   {app_id}")
    print(f"        Watch    {w['CFBundleIdentifier']}")
    print(f"        Widgets  {x['CFBundleIdentifier']}")
    print(f"        iPhone widgets {h['CFBundleIdentifier']}")
    print(f"        Group    {group}")
    check("$(" not in app_id + group, "build settings were expanded")
    check("com.example" not in app_id + group, "no com.example placeholder left")
    check(w["CFBundleIdentifier"] == app_id + ".watchkitapp", "Watch ID = iPhone ID + .watchkitapp")
    check(x["CFBundleIdentifier"] == app_id + ".watchkitapp.widgets", "Widgets ID = Watch ID + .widgets")
    check(h["CFBundleIdentifier"] == app_id + ".widgets", "iPhone widgets ID = iPhone ID + .widgets")
    check(w.get("WKCompanionAppBundleIdentifier") == app_id, "Watch WKCompanionAppBundleIdentifier = iPhone ID")
    check(w.get("WKApplication") is True, "Watch is a single-target watchOS app (WKApplication)")
    check(group == "group." + app_id, "App Group = group. + iPhone ID")
    check(w.get("AppGroupID") == group and x.get("AppGroupID") == group and h.get("AppGroupID") == group, "Watch and widgets read the same App Group")
    versions = {(d.get("CFBundleShortVersionString"), d.get("CFBundleVersion")) for d in (p, w, x, h)}
    check(len(versions) == 1, f"same version and build in all four: {sorted(versions)}")
    check("$(" not in str(versions), "version and build come from MARKETING_VERSION / CURRENT_PROJECT_VERSION")
    if expected_build is not None:
        check(p.get("CFBundleVersion") == expected_build, f"build number is {expected_build}")

    print("Info.plist")
    for name, d in (("iPhone", p), ("Watch", w)):
        check(bool(d.get("NSHealthShareUsageDescription")), f"{name} has NSHealthShareUsageDescription")
        check(bool(d.get("NSHealthUpdateUsageDescription")), f"{name} has NSHealthUpdateUsageDescription")
    check(p.get("ITSAppUsesNonExemptEncryption") is False, "export compliance answered (ITSAppUsesNonExemptEncryption = NO)")
    check("healthkit" in p.get("UIRequiredDeviceCapabilities", []), "iPhone requires the healthkit capability")
    check(bool(list(phone.glob("AppIcon*.png"))) or (phone / "Assets.car").exists(), "iPhone app icon compiled")
    check((watch / "Assets.car").exists(), "Watch app icon compiled")

    print("Entitlement files")
    ep = source_entitlements("StressMonitor/StressMonitor.entitlements")
    ew = source_entitlements("StressMonitorWatch/StressMonitorWatch.entitlements")
    ex = source_entitlements("StressMonitorWatchWidgets/StressMonitorWatchWidgets.entitlements")
    eh = source_entitlements("StressMonitorWidgets/StressMonitorWidgets.entitlements")
    for name, e in (("iPhone", ep), ("Watch", ew)):
        check(e.get("com.apple.developer.healthkit") is True, f"{name}: HealthKit")
        check(e.get("com.apple.developer.healthkit.background-delivery") is True, f"{name}: HealthKit background delivery")
    for name, e in (("iPhone", ep), ("iPhone widgets", eh), ("Watch", ew), ("Widgets", ex)):
        check(e.get("com.apple.security.application-groups") == ["$(APP_GROUP_ID)"], f"{name}: App Group from APP_GROUP_ID")

    if entitlements:
        print("Signed entitlements")
        sp, sw, sx, sh = (signed_entitlements(b) for b in (phone, watch, widget, home))
        for name, e in (("iPhone", sp), ("Watch", sw)):
            check(e.get("com.apple.developer.healthkit") is True, f"{name}: HealthKit signed in")
            check(e.get("com.apple.developer.healthkit.background-delivery") is True, f"{name}: background delivery signed in")
        for name, e in (("iPhone", sp), ("iPhone widgets", sh), ("Watch", sw), ("Widgets", sx)):
            check(e.get("com.apple.security.application-groups") == [group], f"{name}: App Group {group} signed in")
    if signed:
        print("Distribution signature")
        teams = {e.get("com.apple.developer.team-identifier") for e in (sp, sw, sx, sh)}
        check(len(teams) == 1 and None not in teams, f"one team signs all four: {teams}")
        check(sp.get("get-task-allow") is not True, "not a debug-signed build (get-task-allow off)")

    finish()


def finish() -> None:
    print(f"\n{len(problems)} problem(s)")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
