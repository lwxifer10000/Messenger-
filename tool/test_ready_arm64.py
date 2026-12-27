import unittest
from unittest.mock import patch
import ready_arm64 as ci


class CandidateTest(unittest.TestCase):
    def setUp(self):
        self.run1 = dict(id=1, head_sha='abc', head_branch='build/messenger-x',
                         head_repository={'full_name': ci.REPO},
                         status='completed', conclusion='success')

    def check(self, *runs, artifact_id=1):
        with patch.object(ci, 'api', return_value={'workflow_runs': runs}), \
             patch.object(ci, 'candidate', return_value={'workflow_run': {'id': artifact_id}}):
            return ci.ready('build/messenger-x', 'abc')

    def test_exact(self):
        self.assertTrue(self.check(self.run1))
        for key in ('head_sha', 'head_branch', 'status'):
            self.assertIsNone(self.check(dict(self.run1, **{key: 'other'})))

    def test_stale(self):
        with self.assertRaises(RuntimeError):
            self.check(self.run1, artifact_id=9)
        with self.assertRaises(RuntimeError):
            self.check(self.run1, dict(self.run1, id=2, conclusion='cancelled'))

    def test_missing_tests(self):
        with patch.object(ci, 'green', side_effect=[1, None]):
            self.assertIsNone(ci.ready('build/messenger-x', 'abc'))
