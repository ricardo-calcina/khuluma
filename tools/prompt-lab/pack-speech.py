#!/usr/bin/env python3
"""Stage a lossless Speech-v1 on the same APFS volume. Never installs it.

Run with SOURCE alone for a physical file-data audit, or SOURCE NEW_DIRECTORY
for a verified copy. Keep the source for rollback. Finder, du and archives
can count shared extents repeatedly. Ordinary copies may lose the sharing.
The daemon still checks its own pins and opens independent regular files.
"""
import argparse
import ctypes
import fcntl
import hashlib
import os
from pathlib import Path
import stat
import struct
import subprocess
import sys
import tempfile

# Each group names a base followed by its alternate compiled shapes.
GROUPS = (
    ("align-438", "align-224", "align-112"),
    ("verify-64-438", "verify-32-224", "verify-32-112"),
    ("Parakeet-Ultra/Encoder", "u-native63", "u-native126"),
    ("Parakeet-Ultra/Preprocessor", "u-front63", "u-front126"),
)
BLOCK = 4096
F_LOG2PHYS_EXT = 65
FSOPT_ATTR_CMN_EXTENDED = 0x20
ATTR_CMNEXT_PRIVATESIZE = 0x08
CLONE_NOFOLLOW_ANY = 0x08
RENAME_EXCL = 4
LIBC = ctypes.CDLL(None, use_errno=True)


def weight(name):
    return Path(name + ".mlmodelc/weights/weight.bin")


def inventory(root):
    if root.resolve(strict=True) != root or not root.is_dir():
        raise ValueError(f"Expected a real directory: {root}")
    files = []
    for directory, folders, names in os.walk(root, onerror=raise_error):
        for name in folders + names:
            path = Path(directory) / name
            mode = path.lstat().st_mode
            if stat.S_ISREG(mode):
                files.append(path.relative_to(root))
            elif not stat.S_ISDIR(mode):
                raise ValueError(f"Refusing link or special file: {path}")
    return sorted(files)


def raise_error(error):
    raise error


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.digest()


def clone(source, destination):
    # clonefile(2) fails instead of silently copying across volumes.
    if LIBC.clonefile(os.fsencode(source), os.fsencode(destination), CLONE_NOFOLLOW_ANY):
        raise OSError(ctypes.get_errno(), "clonefile failed", str(source))


def patch(original, output):
    """Avoid buffered writes spanning unchanged pages in the clone."""
    if original.stat().st_size != output.stat().st_size:
        raise ValueError(f"Different weight lengths: {original}")
    with original.open("rb") as src, output.open("r+b", buffering=0) as dst:
        offset = 0
        while chunk := src.read(1024 * 1024):
            base = os.pread(dst.fileno(), len(chunk), offset)
            if chunk != base:
                for start in range(0, len(chunk), BLOCK):
                    data = chunk[start:start + BLOCK]
                    if data != base[start:start + BLOCK]:
                        if os.pwrite(dst.fileno(), data, offset + start) != len(data):
                            raise OSError("Short weight write")
            offset += len(chunk)
        os.fsync(dst.fileno())


def private_bytes(path):
    # getattrlist reports allocation exclusive to this file, including the
    # effect of other clones outside this directory. Inspect BEFORE staging.
    attrs = struct.pack("=HHIIIII", 5, 0, 0, 0, 0, 0, ATTR_CMNEXT_PRIVATESIZE)
    result = ctypes.create_string_buffer(12)
    if LIBC.getattrlist(os.fsencode(path), attrs, result, len(result), FSOPT_ATTR_CMN_EXTENDED):
        raise OSError(ctypes.get_errno(), "getattrlist failed", str(path))
    length, size = struct.unpack("=IQ", result.raw)
    if length != len(result):
        raise ValueError(f"No APFS private size for {path}")
    return size


def ranges(path):
    # Darwin F_LOG2PHYS_EXT returns the device offset and contiguous bytes.
    # Refuse sparse/compressed/unmappable files instead of guessing from du.
    with path.open("rb") as file:
        info = os.fstat(file.fileno())
        offset = 0
        while offset < info.st_size:
            request = struct.pack("=Iqq", 0, info.st_size - offset, offset)
            _, length, start = struct.unpack("=Iqq", fcntl.fcntl(file, F_LOG2PHYS_EXT, request))
            if length <= 0 or start < 0 or start % BLOCK:
                raise ValueError(f"Cannot map {path}")
            size = (length + BLOCK - 1) // BLOCK * BLOCK
            yield start, start + size
            offset += size
        if offset != info.st_blocks * 512:
            raise ValueError(f"Unexpected allocation: {path}")


def unique(extents):
    end = total = 0
    for start, stop in sorted(extents):
        total += max(0, stop - max(end, start))
        end = max(end, stop)
    return total


def audit(root, files, *, original=None):
    # Union per family counts a shared block once, even for partial clones.
    # Clones outside the tree may still retain these blocks after a swap.
    sizes = {}
    for family in ("Nano", "Ultra"):
        entries = [root / p for p in files
                   if p.parts[0].startswith(("Parakeet-Ultra", "u-")) == (family == "Ultra")]
        logical = sum(p.stat().st_size for p in entries)
        spans = [span for p in entries for span in ranges(p)]
        physical = unique(spans)
        private = sum(private_bytes(p) for p in entries if p.name == "weight.bin")
        sizes[family] = physical
        print(f"{family}: {len(entries)} files, {logical:,} logical, {physical:,} unique data bytes, "
              f"{private:,} private weight bytes")
        if original is not None:
            # Both trees are on the same volume (clonefile succeeded).
            old = [span for p in entries for span in ranges(original / p.relative_to(root))]
            extra = unique(old + spans) - unique(old)
            print(f"  Added while retaining original: {extra:,} data bytes")
    return sizes


def stage(source, destination):
    files = inventory(source)
    bases = {weight(other): weight(group[0]) for group in GROUPS for other in group[1:]}
    required = set(bases) | set(bases.values())
    if not required.issubset(files):
        raise ValueError(f"Missing weights: {required.difference(files)}")
    if destination.exists() or destination.is_symlink() or destination.is_relative_to(source):
        raise ValueError("Choose a new destination outside the source")
    before = audit(source, files)
    stage_dir = Path(tempfile.mkdtemp(prefix=".speech-", dir=destination.parent))
    try:
        for path in files:
            target = stage_dir / path
            target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            clone(source / bases.get(path, path), target)
            if path in bases:
                patch(source / path, target)
                os.chmod(target, stat.S_IMODE((source / path).stat().st_mode))
            if digest(target) != digest(source / path):
                raise ValueError(f"SHA-256 mismatch: {path}")
        if inventory(stage_dir) != files or inventory(source) != files:
            raise ValueError("File list changed")
        after = audit(stage_dir, files, original=source)
        if any(after[k] > before[k] for k in before):
            raise ValueError("Staging would increase physical size")
        # RENAME_EXCL prevents replacing even an empty directory on a race.
        if LIBC.renamex_np(os.fsencode(stage_dir), os.fsencode(destination), RENAME_EXCL):
            raise OSError(ctypes.get_errno(), "Could not publish stage", str(destination))
    except BaseException:
        if stage_dir.exists() and subprocess.run(["/usr/bin/trash", str(stage_dir)]).returncode:
            print(f"Incomplete private stage at {stage_dir}", file=sys.stderr)
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path, nargs="?")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Requires macOS and APFS")
    root = args.source.absolute()
    if args.destination:
        stage(root, args.destination.parent.resolve(strict=True) / args.destination.name)
    else:
        audit(root, inventory(root))
