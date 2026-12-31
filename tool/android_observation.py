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


def summarize(samples):
    """Compare local samples in one uninterrupted device/version session.

    No raw Android output, serial, precise location, or message data is
    retained. Battery temperature and charge refer to the whole device.
    """
    if not 2 <= len(samples) <= 1000:
        raise ValueError("Provide 2–1000 ordered snapshots")
    if any(not isinstance(s, dict) or
           any(type(s.get(key)) is not int or s[key] < 0
               for key in ("timestamp", "uptime_s", "boots", "version"))
           for s in samples):
        raise ValueError("Invalid snapshot metadata")
    a, b = samples[0], samples[-1]
    if a.get("package") not in {"org.meshchat.messenger", "org.meshchat.messenger.stable"}:
        raise ValueError("Unexpected package")
    for x, y in zip(samples, samples[1:]):
        seconds = y["uptime_s"] - x["uptime_s"]
        if (seconds <= 0 or y.get("package") != a["package"]
                or y["boots"] != a["boots"] or y["version"] != a["version"]
                or abs(y["timestamp"] - x["timestamp"] - seconds) > 30):
            raise ValueError("Incompatible snapshots or reboot")
    duration = b["uptime_s"] - a["uptime_s"]

    def numbers(key, low, high):
        return [s[key] for s in samples if type(s.get(key)) is int
                and low <= s[key] <= high]

    memory = numbers("pss_kib", 1, 100_000_000)
    temp = numbers("temperature_dC", -400, 1500)
    levels = numbers("level", 0, 100)
    charge = numbers("charge_uAh", 1, 100_000_000)
    plugged = any(s.get("plugged") is not False for s in samples)
    # A sampled charge increase is evidence that the discharge observation
    # cannot be trusted. Unknown/intermediate values never become zero.
    discharge = (not plugged and len(charge) == len(samples)
                 and all(x >= y for x, y in zip(charge, charge[1:]))
                 and charge[0] > charge[-1])
    return dict(
        package=a["package"], version=a["version"], seconds=duration,
        sample_count=len(samples), plugged_at_sample=plugged,
        pss_peak_kib=max(memory) if memory else None,
        pss_change_kib=(b["pss_kib"] - a["pss_kib"]
                        if type(a.get("pss_kib")) is int and 0 < a["pss_kib"] <= 100_000_000
                        and type(b.get("pss_kib")) is int and 0 < b["pss_kib"] <= 100_000_000
                        else None),
        device_temperature_peak_dC=max(temp) if temp else None,
        device_temperature_span_dC=max(temp)-min(temp) if temp else None,
        device_level_change=(levels[-1]-levels[0] if len(levels) == len(samples) else None),
        device_average_mA=round((charge[0]-charge[-1])*3.6/duration, 2) if discharge else None,
        memory_samples=len(memory), temperature_samples=len(temp),
        deep_idle_samples=sum(s.get("deep_state") == "IDLE" for s in samples),
    )


def compare_sessions(baseline, candidate):
    old, new = summarize(baseline), summarize(candidate)
    if old["package"] != new["package"] or new["version"] < old["version"]:
        raise ValueError("Sessions are not comparable")
    # Use close durations. Same device, workload, ambient conditions and
    # network are still the operator's responsibility; no model/ID is stored.
    comparable = abs(new["seconds"] - old["seconds"]) <= max(30, old["seconds"] * 0.1)
    deltas = {}
    for key in ("pss_peak_kib", "pss_change_kib", "device_temperature_peak_dC",
                "device_average_mA"):
        x, y = old[key], new[key]
        deltas[key] = round(y-x, 2) if comparable and x is not None and y is not None else None
    return dict(baseline=old, candidate=new, comparable_duration=comparable,
                candidate_minus_baseline=deltas,
                same_workload_and_device_required=True)


def read_samples(path):
    value = json.loads(path.read_text())
    if not isinstance(value, list):
        raise ValueError("Expected a JSON array of snapshots")
    return value


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial")
    parser.add_argument("--original", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--compare", nargs=2, type=Path)
    mode.add_argument("--summarize", nargs="+", type=Path,
                      help="Ordered snapshot JSON files from one session")
    mode.add_argument("--compare-sessions", nargs=2, type=Path,
                      help="Two JSON arrays: baseline and candidate session")
    args = parser.parse_args()
    if args.compare:
        result = compare(*(json.loads(path.read_text()) for path in args.compare))
    elif args.summarize:
        result = summarize([json.loads(path.read_text()) for path in args.summarize])
    elif args.compare_sessions:
        result = compare_sessions(*(read_samples(path) for path in args.compare_sessions))
    else:
        adb = ["adb"] + (["-s", args.serial] if args.serial else [])
        def read(*cmd):
            return subprocess.check_output(adb + ["shell", *cmd], text=True, timeout=20)
        result = snapshot(read, "org.meshchat.messenger") if args.original else snapshot(read)
    print(json.dumps(result))
