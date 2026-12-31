"""Fail closed on missing, incomplete, duplicate or skipped Android instrumentation."""
import argparse
from pathlib import Path
import re

RTC_CLASS = "io.github.nahida4479.ripplo.calls.RtcReleaseInstrumentation"
RTC_TEST = "webrtcNativeFactoryCreatesOffer"

REQUIRED = {
    RTC_TEST,
    "reserveCameraProducesRealJpegAndCancels",
    "onionCodecHardwareDiscoveryAndBoundedEnvelope",
    "notificationOnlyRedeemsOnce",
    "authenticatedFileRoundTripWithAndroidProvider",
    "oneGiBSeriesRoundTripWithPartialTail",
    "verifyEightGiBAndReopenAtFinalSlice",
    "sqliteAbortRollsBackEveryFileRowAndHonorsExpectedRevisions",
    "sqliteProbesPreserveOrderAndOwnerAndBackupsOmitDerivedData",
    "galleryOverflowIsExactAcrossPagesAndIndependentBetweenScans",
}


def verify(text, rtc_only=False):
    started, completed, fields = set(), set(), {}
    for line in text.splitlines():
        if line.startswith("INSTRUMENTATION_STATUS: "):
            key, _, value = line.removeprefix("INSTRUMENTATION_STATUS: ").partition("=")
            if key in {"class", "test"}:
                fields[key] = value
        elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
            code = int(line.split(": ", 1)[1])
            test = fields.get("class"), fields.get("test")
            if None in test or code not in (0, 1):
                raise ValueError("Incomplete, skipped or failed Android test")
            if code == 1:
                if test in started:
                    raise ValueError("Duplicate Android test start")
                started.add(test)
            elif test not in started or test in completed:
                raise ValueError("Unexpected Android test completion")
            else:
                completed.add(test)
            fields.clear()
    totals = re.findall(r"^OK \((\d+) tests?\)\s*$", text, re.M)
    codes = re.findall(r"^INSTRUMENTATION_CODE: (-?\d+)\s*$", text, re.M)
    if (totals != [str(len(completed))] or codes != ["-1"] or
            not started or started != completed or
            (completed != {(RTC_CLASS, RTC_TEST)} if rtc_only
             else not REQUIRED <= {name for _, name in completed}) or
            re.search(r"INSTRUMENTATION_FAILED|FAILURES!!!", text)):
        raise ValueError("Incomplete Android instrumentation result")
    return len(completed)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("results", type=Path)
    parser.add_argument("--rtc-only", action="store_true")
    args = parser.parse_args()
    print(f"Verified {verify(args.results.read_text(), args.rtc_only)} completed Android tests")
