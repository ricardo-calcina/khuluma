# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["coremltools==9.0", "numpy==2.3.5"]
# ///
"""Exercise the isolated lab exporter. No model or network required by default."""

from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import os
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
SPEC = spec_from_file_location(
    "lab_export", Path(__file__).resolve().parents[1] / "tools/prompt-lab/prepare-fast-nano.py"
)
lab = module_from_spec(SPEC)
SPEC.loader.exec_module(lab)


class Verifier(unittest.TestCase):
    def test_expand_queries_only(self):
        for original, widened in (
            ([1, 1], [1, 16]), ([1, 1, 1024], [1, 16, 1024]),
            ([1, 8, 1, 128], [1, 8, 16, 128]), ([1, 1, 1, 128], [1, 1, 16, 128]),
            ([1, 1, 4, 128], [1, 16, 4, 128]), ([1, 16384], [16, 16384]),
        ):
            self.assertEqual(lab.widen(str(original), 16), widened)
        for dims in ([], [1, -1], [256, 128], [1, 1, 1, 224], [1, 4, 256, 128], [1, 438, 1024]):
            self.assertEqual(lab.widen(str(dims), 64), dims)
        for dims in ("'text'", "(-1,)", "[False, 1]", "[0]", "[2, -1]", "[1, 9999999999]"):
            with self.assertRaises(ValueError):
                lab.widen(dims, 32)

    def test_unknown_builds_fail_before_accessing_weights(self):
        for fn in [lab.decoder, lab.encoder]:
            with self.assertRaises(ValueError):
                fn(123)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            with self.assertRaises(ValueError):
                lab.timing_files(path, bytes(12), b"{}")
            self.assertEqual(list(path.iterdir()), [])

    def test_existing_export_is_read_only_even_on_failure(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            sentinel = path / "Draft.bin"
            sentinel.write_bytes(b"existing local file")
            with patch.object(lab, "FOLDER", path), patch.object(lab, "fetch") as fetch:
                mask = os.umask(0o077)
                try:
                    with self.assertRaises(FileNotFoundError):
                        lab.prepare(None)
                finally:
                    os.umask(mask)
                fetch.assert_not_called()
                self.assertEqual(sentinel.read_bytes(), b"existing local file")
                self.assertEqual(list(path.iterdir()), [sentinel])

    def test_a_truncated_clock_never_replaces_an_existing_one(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            output = path / lab.CLOCK
            output.mkdir()
            broken = output / "model.mil"
            broken.write_bytes(b"incomplete")
            with self.assertRaises(SystemExit):
                lab.prepare_clock(path)
            self.assertEqual(broken.read_bytes(), b"incomplete")
            with self.assertRaises(ValueError):
                lab.clock_weights(broken, output / "weights.bin", {8})
            self.assertFalse((output / "weights.bin").exists())

    @unittest.skipUnless(os.environ.get("KHULUMA_NANO_GRAPH_TESTS") == "1", "requires local pinned Nano")
    def test_local_signatures_keep_all_256_slots_and_the_original_audio_lengths(self):
        def signatures(lines):
            spec, tables = lab.compact.compact_spec(lines, False, preserve_shapes=True)
            self.assertFalse(tables)
            return {
                v.name: list(v.type.multiArrayType.shape)
                for entries in [spec.description.input, spec.description.output] for v in entries
            }

        for n, frames, width in [(1792, 224, 32), (3500, 438, 64)]:
            encoder = signatures(lab.encoder(frames)[0])
            self.assertEqual(encoder["input_features"], [1, 128, n])
            self.assertEqual(encoder["hidden_states"], [1, frames, 1024])
            self.assertEqual(encoder["x_143_cast_fp16"], [1, frames, 768])
            decoder = signatures(lab.decoder(frames)[0])
            self.assertEqual(decoder["encoder_hidden_states"], encoder["hidden_states"])
            self.assertEqual(decoder["attention_mask"], [1, 1, width, 256])
            self.assertEqual(decoder["cross_attention_mask"], [1, 1, 1, frames])
            self.assertEqual(decoder["write_slots"], [1, 1, 256, width])
            self.assertEqual(decoder["keep_slots"], [1, 1, 256, 1])
            self.assertEqual(decoder["logits"], [width, 16384])
            for i in range(4):
                for k in ("k", "v"):
                    name = f"{k}_cache_{i}"
                    self.assertEqual(decoder[name], [1, 4, 256, 128])
                    self.assertEqual(decoder[name + "_out"], decoder[name])


if __name__ == "__main__":
    unittest.main()
