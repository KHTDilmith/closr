import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOL = Path(__file__).resolve().parents[1] / 'team_review.py'
HEADER = 'direction,type,entries,needs_attention,recorded_bytes,failed_recipients\r\n'


class TeamReviewTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.first = Path(folder.name) / 'private.csv'
        self.other = Path(folder.name) / 'private2.csv'
        self.first.write_bytes((HEADER + 'sent,file,3,1,4096,2').encode())
        self.other.write_bytes((HEADER + 'received,text,1,0,12,0').encode())
        self.policy = Path(folder.name) / 'limits.json'

    def invoke(self, limits, *inputs):
        self.policy.write_text(json.dumps(limits))
        return subprocess.run([sys.executable, TOOL, '--policy', self.policy, *inputs],
                              capture_output=True, text=True, check=False)

    def test_boundary_and_privacy(self):
        result = self.invoke({'max_attention_percent': 25}, self.first, self.other)
        self.assertEqual(result.returncode, 0)
        self.assertNotIn('private', result.stdout)
        self.assertEqual(json.loads(result.stdout)['recorded_bytes'], 4108)
        self.assertEqual(result.stdout, self.invoke({'max_attention_percent': 25}, self.other, self.first).stdout)

    def test_policy_exit_code(self):
        result = self.invoke({'max_attention_percent': 24, 'max_failed_recipients': 1,
                              'max_recorded_bytes': 4107}, self.first, self.other)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(len(json.loads(result.stdout)['exceeded']), 3)

    def test_invalid_counts_and_columns(self):
        for row in ['sent,file,3,4,0,0', 'sent,file,3,0,-1,0', 'sent,text,1,0,0,0,secret']:
            self.first.write_bytes((HEADER + row).encode())
            self.assertEqual(self.invoke({}, self.first).returncode, 2)

    def test_reject_duplicate_file(self):
        self.assertEqual(self.invoke({}, self.first, self.first).returncode, 2)

    def test_invalid_policy(self):
        for invalid in [{'max_attention_percent': 101}, {'unknown': 1}, {'max_recorded_bytes': True}]:
            self.assertEqual(self.invoke(invalid, self.first).returncode, 2)
