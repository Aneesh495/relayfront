"""The replay map parser accepts the native arena's whitespace grammar."""
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from verify import replay, revision


class ReplayMapTests(unittest.TestCase):
    def test_blank_lines_do_not_prevent_replay_validation(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = pathlib.Path(tmp)
            arena = d / "switchyard.arena"
            original = (ROOT / "client/content/switchyard.arena").read_text()
            arena.write_text(original.replace("bounds", "\n  \n# bounds follow\n bounds"))
            recording = d / "empty.rfr"
            recording.write_text(f"RFREPLAY 1 switchyard {revision(arena)} drill 10 1\n")
            # The map is valid; the deliberately empty recording is rejected
            # for its missing terminal round, not a map parsing exception.
            with self.assertRaisesRegex(ValueError, "missing completed round"):
                replay(recording, arena)


if __name__ == "__main__":
    unittest.main()
