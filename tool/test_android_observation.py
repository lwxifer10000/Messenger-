import unittest
from android_observation import snapshot, compare


class Observation(unittest.TestCase):
    def test_device_metrics(self):
        def read(*cmd):
            if cmd[1] in ("package", "meminfo"):
                self.assertEqual(cmd[-1], "org.meshchat.messenger.stable")
            return {"meminfo": "TOTAL PSS: 12345  TOTAL RSS: 54321",
                    "battery": "USB powered: true\n Charge counter: 4000000\n level: 90",
                    "package": "versionCode=6777 targetSdk=36\nprivate example",
                    "deviceidle": "IDLE", "/proc/uptime": "125.44 111",
                    "get": "4"}[cmd[1]]
        a = snapshot(read)
        self.assertNotIn("private", str(a))
        self.assertEqual(a["pss_kib"], 12345)
        self.assertEqual(a["deep_state"], "IDLE")
        b = dict(a, timestamp=a["timestamp"]+7200, uptime_s=7325, charge_uAh=3900000)
        self.assertEqual(compare(a, b)["device_average_mA"], 50)
        self.assertTrue(compare(a, b)["plugged_at_endpoint"])
        for change in (dict(package="other"), dict(boots=5), dict(version=6778), dict(charge_uAh=None),
                       dict(charge_uAh=4100000), dict(uptime_s=1)):
            with self.assertRaises(ValueError):
                compare(a, dict(b, **change))

    def sample(self, offset, **values):
        return dict(package="org.meshchat.messenger.stable", version=6833,
                    boots=1, timestamp=100000+offset, uptime_s=500+offset,
                    charge_uAh=4000000-offset*10, level=90,
                    temperature_dC=300, pss_kib=10000, plugged=False,
                    deep_state="IDLE", **values)

    def test_summarize_and_compare(self):
        from android_observation import summarize, compare_sessions
        a = self.sample(0)
        b = dict(self.sample(3600), temperature_dC=345, pss_kib=12000)
        c = dict(self.sample(7200), temperature_dC=320, pss_kib=11000)
        report = summarize([a, b, c])
        self.assertEqual(report["pss_peak_kib"], 12000)
        self.assertEqual(report["pss_change_kib"], 1000)
        self.assertEqual(report["device_temperature_span_dC"], 45)
        self.assertEqual(report["device_average_mA"], 36)
        self.assertNotIn("timestamp", report)
        changed = [dict(x, version=6832, pss_kib=x["pss_kib"]-2000,
                        temperature_dC=x["temperature_dC"]-10) for x in [a,b,c]]
        comparison = compare_sessions(changed, [a,b,c])
        self.assertTrue(comparison["comparable_duration"])
        self.assertEqual(comparison["candidate_minus_baseline"]["pss_peak_kib"], 2000)
        self.assertEqual(comparison["candidate_minus_baseline"]["device_temperature_peak_dC"], 10)

    def test_unreliable_charge_and_noncomparable_sessions(self):
        from android_observation import summarize, compare_sessions
        a, b, c = self.sample(0), self.sample(600), self.sample(1200)
        for middle in (dict(b, plugged=True), dict(b, charge_uAh=None),
                       dict(b, charge_uAh=4100000)):
            self.assertIsNone(summarize([a, middle, c])["device_average_mA"])
        self.assertIsNone(summarize([dict(a, pss_kib=None),
                                     dict(c, pss_kib=None)])["pss_change_kib"])
        self.assertFalse(compare_sessions([a,c], [a,b])["comparable_duration"])
        for bad in ([a], [b,a], [a,dict(b, boots=2)], [a,dict(b, version=6834)],
                    [a,dict(b, timestamp=0)]):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                summarize(bad)
