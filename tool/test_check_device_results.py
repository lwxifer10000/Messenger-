import unittest
from check_device_results import REQUIRED, RTC_CLASS, RTC_TEST, verify


def results(names=REQUIRED):
    lines = []
    for name in sorted(names):
        for code in (1, 0):
            lines += ["INSTRUMENTATION_STATUS: class=Tests",
                      f"INSTRUMENTATION_STATUS: test={name}",
                      f"INSTRUMENTATION_STATUS_CODE: {code}"]
    return "\n".join(lines + [f"OK ({len(names)} tests)", "INSTRUMENTATION_CODE: -1"])


class DeviceResults(unittest.TestCase):
    def test_complete(self):
        self.assertEqual(verify(results()), len(REQUIRED))

    def test_rtc_release_exact_test(self):
        actual = results({RTC_TEST}).replace("class=Tests", f"class={RTC_CLASS}")
        self.assertEqual(verify(actual, rtc_only=True), 1)
        for bad in (results({RTC_TEST}), results(REQUIRED),
                    actual.replace("INSTRUMENTATION_STATUS_CODE: 0", "INSTRUMENTATION_STATUS_CODE: -2")):
            with self.assertRaises(ValueError):
                verify(bad, rtc_only=True)

    def test_reject_empty_partial_skipped_and_wrong_total(self):
        good = results()
        for bad in ("OK (0 tests)\nINSTRUMENTATION_CODE: -1",
                    results(REQUIRED - {"notificationOnlyRedeemsOnce"}),
                    good.replace("INSTRUMENTATION_STATUS_CODE: 0", "INSTRUMENTATION_STATUS_CODE: -3", 1),
                    good.replace(f"OK ({len(REQUIRED)} tests)", "OK (1 test)"),
                    good.replace("INSTRUMENTATION_CODE: -1", "INSTRUMENTATION_CODE: 0"),
                    good + "\nFAILURES!!!",
                    good.replace("INSTRUMENTATION_STATUS_CODE: 0", "INSTRUMENTATION_STATUS_CODE: 1", 1)):
            with self.subTest(bad=bad[-60:]), self.assertRaises(ValueError):
                verify(bad)
