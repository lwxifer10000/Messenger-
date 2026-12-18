import tempfile
import unittest
from pathlib import Path

from release_inventory import resolved_modules


class RuntimeDependencies(unittest.TestCase):
    def read(self, graph):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder) / "runtime.txt"
            report.write_text("fullReleaseRuntimeClasspath - Runtime classpath\n" + graph + "\nBUILD SUCCESSFUL\n")
            return resolved_modules(report)

    def test_selected_versions_and_repeated_nodes(self):
        graph = """+--- org.test:core:1 -> 2
|    +--- project :example
|    +--- org.test:bom:1 (c)
|    +--- org.test:core:2 (*)
+--- org.test:alias:3 -> org.test:android:4"""
        self.assertEqual(self.read(graph), [("org.test:android", "4"), ("org.test:core", "2")])

    def test_unresolved_empty_or_inconsistent_fails(self):
        for graph in ["", "+--- org.test:a:2 FAILED", "+--- a:b:1\n+--- a:b:2", "+--- a:b:1.+"]:
            with self.subTest(graph=graph), self.assertRaises(ValueError):
                self.read(graph)


if __name__ == "__main__":
    unittest.main()
