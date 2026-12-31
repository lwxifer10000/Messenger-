"""Offline, aggregate-only review of a single Android logcat capture.

No raw lines, timestamps, PIDs, network handles, socket paths or addresses
are emitted. A denied queue query is not proof of Tor failure.
"""
import argparse
from datetime import datetime
import json
import re

STAMP = re.compile(r"^(\d\d-\d\d \d\d:\d\d:\d\d\.\d{3})\s+(\d+)\s+\d+\s+")
EVENT = re.compile(r"\baudit\(([\d.]+:\d+)\)")
MONITOR = re.compile(r"\bNetworkMonitor: (Start|Stop) monitoring with native observer (\d+)")
LIMIT = 100_000


def audit(lines, since=None):
    if since is not None:
        datetime.strptime(since, "%m-%d %H:%M:%S.%f")
        if not re.fullmatch(r"\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}", since):
            raise ValueError("Use MM-DD HH:MM:SS.mmm")
    events, active = set(), {}
    tor_lines = missing_id = completed = 0
    shortest = longest = None
    limited = False
    for line in lines:
        match = STAMP.match(line)
        if not match or (since is not None and match[1] < since):
            continue
        if ('comm="tor"' in line and "app=org.meshchat.messenger.stable" in line
                and "denied" in line and "ioctlcmd=0x894b" in line.lower()
                and "tclass=tcp_socket" in line and "permissive=0" in line):
            tor_lines += 1
            event = EVENT.search(line)
            if event is None:
                missing_id += 1
            elif len(events) < LIMIT:
                events.add(event[1])
            elif event[1] not in events:
                limited = True
        monitor = MONITOR.search(line)
        if not monitor:
            continue
        key = (match[2], monitor[2])
        try:
            stamp = datetime.strptime("2000-" + match[1], "%Y-%m-%d %H:%M:%S.%f")
        except ValueError:
            continue
        if monitor[1] == "Start":
            if len(active) < LIMIT:
                active[key] = stamp
        elif key in active:
            ms = round((stamp - active.pop(key)).total_seconds() * 1000)
            if ms < 0:
                continue
            completed += 1
            shortest = ms if shortest is None else min(shortest, ms)
            longest = ms if longest is None else max(longest, ms)
    return dict(tor_queue_query_denial_lines=tor_lines,
                tor_unique_denials=len(events),
                tor_denials_without_event_id=missing_id,
                unique_count_is_lower_bound=limited or missing_id > 0,
                webrtc_monitor_completed=completed,
                webrtc_monitor_min_ms=shortest,
                webrtc_monitor_max_ms=longest,
                webrtc_monitor_unmatched_starts=len(active),
                tor_failure_proven=False, media_connected_proven=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log")
    parser.add_argument("--since", help="Only lines at/after MM-DD HH:MM:SS.mmm in this capture")
    args = parser.parse_args()
    with open(args.log, encoding="utf-8", errors="replace") as log:
        print(json.dumps(audit(log, args.since)))


if __name__ == "__main__":
    main()
