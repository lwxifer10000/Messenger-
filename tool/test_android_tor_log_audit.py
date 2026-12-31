import unittest
from android_tor_log_audit import audit


class TorAudit(unittest.TestCase):
    def test_duplicates_and_monitor_intervals(self):
        def denial(stamp, event, package="org.meshchat.messenger.stable"):
            return (f"12-31 {stamp} 123 123 I auditd : audit(0.0:{event}): denied "
                    f'{{ ioctl }} comm="tor" ioctlcmd=0x894b tclass=tcp_socket permissive=0 app={package}')
        lines = [
            denial("14:00:00.000", 1),
            denial("15:00:00.000", 2),
            denial("15:00:00.001", 2),
            denial("15:00:00.002", 3, "other"),
            denial("15:00:00.003", 4),
            "12-31 15:00:01.000 55 56 I Logging : NetworkMonitor: Start monitoring with native observer 98765",
            "12-31 15:00:04.510 55 56 I Logging : NetworkMonitor: Stop monitoring with native observer 98765",
            "12-31 15:00:05.000 55 56 I Logging : NetworkMonitor: Start monitoring with native observer 98766",
        ]
        report = audit(lines, "12-31 15:00:00.000")
        self.assertEqual(report["tor_queue_query_denial_lines"], 3)
        self.assertEqual(report["tor_unique_denials"], 2)
        self.assertEqual(report["webrtc_monitor_completed"], 1)
        self.assertEqual(report["webrtc_monitor_min_ms"], 3510)
        self.assertEqual(report["webrtc_monitor_unmatched_starts"], 1)
        self.assertFalse(report["tor_failure_proven"])
        self.assertFalse(report["media_connected_proven"])
        self.assertNotIn("98765", str(report))
        self.assertNotIn("15:00", str(report))

    def test_empty_and_malformed(self):
        report = audit(["nonsense"])
        self.assertEqual(report["tor_unique_denials"], 0)
        self.assertIsNone(report["webrtc_monitor_min_ms"])
        with self.assertRaises(ValueError):
            audit([], "invalid")
