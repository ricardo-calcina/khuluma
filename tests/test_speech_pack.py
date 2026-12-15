"""Exercise the offline packer on small synthetic files only."""
from importlib.util import module_from_spec, spec_from_file_location
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
SPEC = spec_from_file_location("pack", Path(__file__).resolve().parents[1] / "tools/prompt-lab/pack-speech.py")
pack = module_from_spec(SPEC)
SPEC.loader.exec_module(pack)


class SpeechPackTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name).resolve()
        self.source = root / "source"
        self.output = root / "new"
        for n, group in enumerate(pack.GROUPS):
            data = bytearray([n + 1]) * (256 * 1024 + 3)
            for i, name in enumerate(group):
                path = self.source / pack.weight(name)
                path.parent.mkdir(parents=True)
                if n % 2 == 0:
                    data[4095 + i] = 42
                    data[-1] = i
                path.write_bytes(data)
        (self.source / "lean.bin").write_bytes(b"private")

    def test_union_counts_partial_clones_once(self):
        self.assertEqual(pack.unique([(12, 15), (2, 10), (4, 7), (2, 10), (9, 11)]), 12)

    def test_refuses_bad_paths(self):
        for target in (self.source, self.source / "nested"):
            with self.assertRaises(ValueError):
                pack.stage(self.source, target)
        (self.source / "alias").symlink_to("lean.bin")
        with self.assertRaises(ValueError):
            pack.stage(self.source, self.output)
        self.assertFalse(self.output.exists())

    def test_changed_size_refused(self):
        with self.assertRaises(ValueError):
            pack.patch(self.source / "lean.bin", self.source / pack.weight("align-112"))

    @unittest.skipUnless(sys.platform == "darwin", "requires APFS")
    def test_copy_on_write_and_integrity(self):
        paths = pack.inventory(self.source)
        expected = {p: pack.digest(self.source / p) for p in paths}
        before = pack.audit(self.source, paths)
        pack.stage(self.source, self.output)
        after = pack.audit(self.output, paths)
        self.assertTrue(all(after[k] < before[k] for k in before))
        self.assertEqual(expected, {p: pack.digest(self.output / p) for p in pack.inventory(self.output)})
        changed = pack.weight("verify-32-112")
        with (self.output / changed).open("r+b") as file:
            os.pwrite(file.fileno(), b"!", 2048)
        self.assertNotEqual(pack.digest(self.output / changed), expected[changed])
        self.assertEqual(expected, {p: pack.digest(self.source / p) for p in paths})
        for path in paths:
            if path != changed:
                self.assertEqual(pack.digest(self.output / path), expected[path])
        with self.assertRaises(ValueError):
            pack.stage(self.source, self.output)

    @unittest.skipUnless(sys.platform == "darwin", "requires APFS")
    def test_bad_patch_is_never_published(self):
        with patch.object(pack, "patch"), patch.object(pack.subprocess, "run") as trash:
            trash.return_value.returncode = 0
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                pack.stage(self.source, self.output)
            trash.assert_called_once()
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
