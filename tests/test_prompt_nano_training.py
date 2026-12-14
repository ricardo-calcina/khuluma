# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["torch==2.15.0", "numpy==2.3.5"]
# ///
"""Local proposal training. Fixtures are synthetic and contain no recorded audio."""

from importlib.util import find_spec, module_from_spec, spec_from_file_location
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
script = Path(__file__).resolve().parents[1] / "tools/prompt-lab/train-draft.py"
spec = spec_from_file_location("nano_training", script)
trainer = module_from_spec(spec)
spec.loader.exec_module(trainer)


def record(token=27, frames=9, start=0):
    header = struct.pack("<iiiii", frames, 1, start, start + frames * 1280, token)
    return header + b"".join(struct.pack("<e", k / 10) * 1024 for k in range(frames))


class TrainingTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.file = self.root / "0.khd"
        self.file.write_bytes(record())
        self.done = self.root / "complete"
        self.done.write_text("1")
        self.output = self.root / "Draft.bin"

    def test_cli_refuses_existing_files_or_links_before_training(self):
        for out in (self.file, self.output):
            if out == self.output:
                out.symlink_to(self.root / "missing")
            run = subprocess.run([sys.executable, "-B", script, self.root, "--output", out],
                                 capture_output=True, text=True)
            self.assertNotEqual(run.returncode, 0)
            self.assertIn("Choose a new output", run.stderr)
            self.assertNotIn(str(self.root), run.stderr + run.stdout)
        self.assertEqual(self.file.read_bytes(), record())
        self.assertFalse((self.root / "missing").exists())

    @unittest.skipUnless(find_spec("numpy"), "Use the training environment for record checks")
    def test_bad_windows_and_unfinished_collections(self):
        data = record()
        for bad in [data[:-1], data + data, record(frames=439), record(token=16384),
                    record(start=4), data[:20] + struct.pack("<e", float("inf")) + data[22:]]:
            self.file.write_bytes(bad)
            with self.assertRaises(ValueError):
                trainer.records([self.root], set())
        self.file.write_bytes(data)
        for count in ["0", "2", "", "bad"]:
            self.done.write_text(count)
            with self.assertRaises(ValueError):
                trainer.records([self.root], set())

    @unittest.skipUnless(find_spec("numpy"), "Use the training environment for record checks")
    def test_renamed_duplicates_and_symlinks_never_cross_splits(self):
        seen = set()
        values = trainer.records([self.root], seen)
        self.assertEqual(values[0][1], [27])
        self.assertEqual(values[0][0].shape, (9, 1024))
        new = self.root / "second"
        new.mkdir()
        (new / "complete").write_text("1")
        (new / "0.khd").write_bytes(record())
        with self.assertRaisesRegex(ValueError, "Repeated recording"):
            trainer.records([new], seen)
        self.file.rename(self.root / "original")
        self.file.symlink_to(self.root / "original")
        with self.assertRaisesRegex(ValueError, "regular feature"):
            trainer.records([self.root], set())

    @unittest.skipUnless(find_spec("numpy") and find_spec("torch"), "Requires the offline training environment")
    def test_tiny_fit_exports_only_numeric_weights_and_training_vocabulary(self):
        training = trainer.records([self.root], set())
        self.file.write_bytes(record(token=31))
        held = trainer.records([self.root], set())
        trainer.fit(training, held, self.output, epochs=1)
        data = self.output.read_bytes()
        self.assertEqual(self.output.stat().st_mode & 0o777, 0o600)
        self.assertEqual(struct.unpack_from("<4sIIIIiii", data), (b"KHD1", 1024, 384, 3, 1, 0, -1, 27))
        weights = 1024 * 2 + 1024 * 384 + 384 * 3 + 384 * 3 * 384 + 384 + 384 * 3 + 3
        self.assertEqual(len(data), 32 + 4 * weights)
        self.assertNotIn(bytes(self.root), data)


if __name__ == "__main__":
    unittest.main()
