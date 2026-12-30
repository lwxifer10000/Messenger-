"""Read-only Android field measurements. No logcat, coordinates or message data.

Take separate snapshots before and after the screen-off interval. Disconnect
USB between samples so the cable does not charge the phone or inhibit Doze.
The charge counter measures the whole phone. Compare with an idle control.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import time


def field(text, label):
    match = re.search(r"^\s*" + re.escape(label) + r":\s*(-?\d+)\s*$", text, re.M)
    return int(match[1]) if match else None


def snapshot(shell, package_name="org.meshchat.messenger.stable"):
    battery = shell("dumpsys", "battery")
    package = shell("dumpsys", "package", package_name)
    memory = shell("dumpsys", "meminfo", package_name)
    pss = re.search(r"TOTAL PSS:\s*(\d+)", memory)
    code = re.search(r"\bversionCode=(\d+)", package)
    if not code:
        raise ValueError("Messenger release package missing")
    idle = shell("dumpsys", "deviceidle", "get", "deep").strip()
    return dict(package=package_name, pss_kib=int(pss[1]) if pss else None,
                timestamp=int(time.time()), version=int(code[1]),
                uptime_s=int(float(shell("cat", "/proc/uptime").split()[0])),
                boots=int(shell("settings", "get", "global", "boot_count")),
                charge_uAh=field(battery, "Charge counter"),
                level=field(battery, "level"), temperature_dC=field(battery, "temperature"),
                plugged=bool(re.search(r"powered:\s*true", battery)),
                deep_state=idle if re.fullmatch("[A-Z_]+", idle) else None)


def compare(a, b):
    seconds = b["uptime_s"] - a["uptime_s"]
    if (a.get("package") != b.get("package") or seconds <= 0 or a["boots"] != b["boots"] or a["version"] != b["version"]
            or abs(b["timestamp"] - a["timestamp"] - seconds) > 30):
        raise ValueError("Incompatible snapshots or reboot")
    x, y = a["charge_uAh"], b["charge_uAh"]
    if x is None or y is None or x <= y or y <= 0:
        raise ValueError("No measurable discharge")
    xmem, ymem = a.get("pss_kib"), b.get("pss_kib")
    return dict(pss_change_kib=ymem-xmem if xmem and ymem else None,
                seconds=seconds, device_mAh=(x-y)/1000,
                device_average_mA=round((x-y)*3.6/seconds, 2),
                plugged_at_endpoint=a["plugged"] or b["plugged"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial")
    parser.add_argument("--original", action="store_true")
    parser.add_argument("--compare", nargs=2, type=Path)
    args = parser.parse_args()
    if args.compare:
        result = compare(*(json.loads(path.read_text()) for path in args.compare))
    else:
        adb = ["adb"] + (["-s", args.serial] if args.serial else [])
        def read(*cmd):
            return subprocess.check_output(adb + ["shell", *cmd], text=True, timeout=20)
        result = snapshot(read, "org.meshchat.messenger") if args.original else snapshot(read)
    print(json.dumps(result))
