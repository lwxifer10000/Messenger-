import unittest
from android_observation import snapshot, compare


class Observation(unittest.TestCase):
    def test_device_metrics(self):
        def read(*cmd):
            return {"battery": "USB powered: true\n Charge counter: 4000000\n level: 90",
                    "package": "versionCode=6777 targetSdk=36\nprivate example",
                    "deviceidle": "IDLE", "/proc/uptime": "125.44 111",
                    "get": "4"}[cmd[1]]
        a = snapshot(read)
        self.assertNotIn("private", str(a))
        self.assertEqual(a["deep_state"], "IDLE")
        b = dict(a, timestamp=a["timestamp"]+7200, uptime_s=7325, charge_uAh=3900000)
        self.assertEqual(compare(a, b)["device_average_mA"], 50)
        self.assertTrue(compare(a, b)["plugged_at_endpoint"])
        for change in (dict(boots=5), dict(version=6778), dict(charge_uAh=None),
                       dict(charge_uAh=4100000), dict(uptime_s=1)):
            with self.assertRaises(ValueError):
                compare(a, dict(b, **change))
