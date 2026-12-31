import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = Path(__file__).resolve().parent / "macos-ui" / "check-autotype.py"
SECOND = 1_000_000_000


class AutoTypeEvidenceTests(unittest.TestCase):
    baseline = [
        (0, "focus", "B", 0),
        (1, "input", "B", 1),
        (3, "input", "B", 3),
    ]
    trial = [
        (0, "vault-open", "-", 0),
        (0, "focus", "B", 0),
        (1, "input", "B", 1),
        (2, "screen-locked", "-", 0),
        (2, "focus", "-", 0),
        (4, "screen-unlocked", "-", 0),
        (5, "vault-locked", "-", 0),
        (6, "vault-open", "-", 0),
        (7, "focus", "B", 0),
        (7, "heartbeat", "-", 0),
        (8, "heartbeat", "-", 0),
        (8, "vault-open", "-", 0),
        (9, "heartbeat", "-", 0),
    ]

    def run_check(self, baseline=None, trial=None):
        with tempfile.TemporaryDirectory() as directory:
            paths = [Path(directory, name) for name in ("baseline.tsv", "trial.tsv")]
            for path, rows in zip(paths, (baseline or self.baseline, trial or self.trial)):
                with path.open("w", encoding="ascii") as trace:
                    trace.write("uptime_ns\tevent\twindow\tcount\n")
                    for time, event, window, count in rows:
                        trace.write(f"{int(time * SECOND)}\t{event}\t{window}\t{count}\n")
            return subprocess.run(
                [sys.executable, CHECKER, *paths, "B", "4"],
                capture_output=True, text=True, check=False,
            )

    def test_accepts_observed_lock_and_full_focused_replay_window(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("1/4", result.stdout)
        self.assertIn("2.000", result.stdout)

    def test_rejects_input_after_lock_and_unexpected_edits(self):
        for event, window, count in (
            ("input", "A", 1), ("input", "B", 1), ("interference", "B", 0),
        ):
            with self.subTest(event=event, window=window):
                result = self.run_check(trial=[*self.trial, (9.1, event, window, count)])
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("input", result.stderr.lower())

    def test_rejects_stalled_or_refocused_input_before_lock(self):
        for prefix, reason in (
            ([(0, "focus", "B", 0), (0.25, "input", "B", 1), (1.5, "vault-open", "-", 0)], "input"),
            ([(0, "vault-open", "-", 0), (0, "focus", "B", 0), (1, "input", "B", 1),
              (1.25, "focus", "-", 0), (1.5, "focus", "B", 0)], "focus"),
        ):
            trial = [*prefix, *self.trial[3:]]
            result = self.run_check(trial=trial)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(reason, result.stderr.lower())

    def test_requires_vault_lock_witness_after_screen_unlock(self):
        trial = [row for row in self.trial if row[1] != "vault-locked"]
        trial.insert(4, (2, "vault-locked", "-", 0))
        result = self.run_check(trial=trial)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("vault", result.stderr.lower())

    def test_requires_exactly_one_screen_lock_then_unlock(self):
        for trial in (
            [row for row in self.trial if row[1] != "screen-locked"],
            [*self.trial, (10, "screen-locked", "-", 0)],
        ):
            result = self.run_check(trial=trial)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("screen lock", result.stderr.lower())

    def test_requires_reopen_before_continuous_focus_and_live_heartbeats(self):
        for title, trial in (
            ("no reopen", [row for row in self.trial if row[0] < 6 or row[1] != "vault-open"]),
            ("short", self.trial[:-1]),
            ("lost focus", [*self.trial[:-1], (8.1, "focus", "-", 0), self.trial[-1]]),
            ("gap in samples", [row for row in self.trial if row[:2] != (8, "heartbeat")]),
            ("stale vault status", [row for row in self.trial if row[:2] != (8, "vault-open")]),
        ):
            with self.subTest(title=title):
                result = self.run_check(trial=trial)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("insufficient", result.stderr.lower())

    def test_requires_complete_baseline_and_monotonic_trace(self):
        result = self.run_check(baseline=self.baseline[:-1])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("baseline", result.stderr.lower())
        result = self.run_check(trial=[*self.trial, (7, "heartbeat", "-", 0)])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("monotonic", result.stderr.lower())
