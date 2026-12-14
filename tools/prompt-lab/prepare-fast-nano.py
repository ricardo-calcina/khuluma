# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["coremltools==9.0", "numpy==2.3.5"]
# ///
"""Build the separate lab's English Nano verifier and word timing models.

Read only pinned, public model files. --download requests a tokenizer and
the first 27 MB of Cohere's public checkpoint. The offline form takes the
same files from disk. No access to recordings, personal text or training.
The two original Nano specializations must already be present on the Mac.
"""

import argparse
import ast
import ctypes
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import tempfile
import urllib.request

sys.dont_write_bytecode = True
source = Path(__file__).resolve().parents[1] / "prepare-compact-nano.py"
loader = importlib.util.spec_from_file_location("compact", source)
compact = importlib.util.module_from_spec(loader)
loader.loader.exec_module(compact)

FOLDER = Path.home() / "Library/Application Support/Khuluma Lab/Models/Nano-Fast"
CHECKPOINT = "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano/resolve/6ae4cfe3a74eb329fc34d991e52fc027d0210ff7"
SIZE = 27_006_902
PREFIX = "d27fe5e1c2d5a22d6e34156d2c86021811dc9ca8fcd0575ca659a7dd8d197728"
TOKENIZER = "f8cc0473d6eddf38289a2084c3a12bbf211911ff95819fe5f3ee43c113bb1587"
WIDTH = {224: 32, 438: 64}
GRAPHS = {
    "align-224": ("501e9bc7bb30fdbcc683d1fd622b08fcfd63ce87a6d3985136c93309faec26bc",
                  "3bb3b49be0b4cd5da0c18e714e0c4e3f10df2a3f945fe0f86c26f1d6692c06e1",
                  compact.ENCODER_COMPACT_WEIGHTS),
    "align-438": ("84d39e2b941288a189afcbb753f3b9b9ab1614cefa2ab1c98402eda4333f1044",
                  "a37d1813e34ff5644e6debac9a2dc7b1567b18ab1f6a2c079572cb37956ccd74",
                  compact.ENCODER_WEIGHTS),
    "verify-32-224": ("5c9203bcaa2c78282300b01607176572dea8b90ec3746d3b5c7b35b6218927b1",
                      "157b451a839cf724f3c291c55304b90444c82e765de0e40ac1d55d269b1da5f0", compact.WEIGHTS),
    "verify-64-438": ("593e59b2eaf319d2e379f3f39ee535375a2290d38bcac29f8e4f2a6430b99afe",
                      "aa975911eefc7a496ea73ceea447d6277429f57623ed19a199d93472b1f1a786", compact.WEIGHTS),
}
FILES = {
    "vocab.json": "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076",
    "timing.json": "4dde992cadd0f8f63500592e62a45d309dfb35fb3d2f068f925d444b98311958",
    "timing.f16": "ed6de648674063ae779b03aae1c694cfd90987073e0581ebe991a6ca8b837f5b",
}
CLOCK = "clock-438.mlmodelc"
CLOCK_HASHES = {
    "model.mil": "50f48ffa041e82349445ec5950fc63e33123d2254da011938539836a20c5edca",
    "coremldata.bin": "b4ff96e821e7d1c019f4b539a30a8d889cf14483e4c48f2072466f494dfa5b6c",
    "weights/weight.bin": "86010447b8208dc3543294c49b335bf970e99891f1000d75443616312dd52fea",
}


def verify(root):
    for name, hashes in GRAPHS.items():
        for part, digest in zip(("model.mil", "coremldata.bin", "weights/weight.bin"), hashes, strict=True):
            compact.verify(root / (name + ".mlmodelc") / part, digest)
    for name, digest in FILES.items():
        compact.verify(root / name, digest)


def fetch(filename, limit, *, prefix=False):
    req = urllib.request.Request(f"{CHECKPOINT}/{filename}?download=true")
    if prefix:
        req.add_header("Range", f"bytes=0-{limit - 1}")
    with urllib.request.urlopen(req, timeout=120) as response:
        if not response.url.startswith("https://"):
            raise ValueError("Expected HTTPS")
        return response.read(limit)


def timing_files(dest, weights, tokenizer):
    if hashlib.sha256(weights).hexdigest() != PREFIX or hashlib.sha256(tokenizer).hexdigest() != TOKENIZER:
        raise ValueError("Unsupported Nano checkpoint prefix or alignment tokenizer")
    import numpy as np

    # The header and all tensor offsets are covered by the prefix digest.
    start = 8 + struct.unpack_from("<Q", weights)[0]
    header = json.loads(weights[8:start])

    def tensor(name):
        entry = header["aux_ctc.heads.8.net.1." + name]
        a, b = entry["data_offsets"]
        if entry["dtype"] != "BF16" or not 0 <= a < b <= len(weights) - start:
            raise ValueError("Unsupported alignment layer")
        values = np.frombuffer(weights[start+a:start+b], dtype="<u2")
        return (values.astype("<u4") << 16).view("<f4").astype("<f2")

    matrix = np.c_[tensor("weight").reshape(14_965, 768), tensor("bias")]
    if not np.isfinite(matrix).all():
        raise ValueError("Invalid alignment weights")
    matrix.tofile(dest / "timing.f16")
    table = json.loads(tokenizer)["model"]
    data = {"vocabulary": table["vocab"], "merges": table["merges"]}
    (dest / "timing.json").write_text(json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")))


def encoder(frames):
    if frames not in (224, 438):
        raise ValueError("Unsupported Nano frame count")
    small = frames == 224
    folder = compact.ENCODER_CACHE if small else compact.ENCODER_SOURCE
    compact.verify(folder / "model.mil", compact.ENCODER_COMPACT if small else compact.ENCODER_ORIGINAL)
    compact.verify(folder / "weights/weight.bin", compact.ENCODER_COMPACT_WEIGHTS if small else compact.ENCODER_WEIGHTS)
    lines = (folder / "model.mil").read_text().splitlines()
    # A second output exposes the block used by the public alignment head.
    # Every operation producing the final hidden states is preserved.
    tap = f"[1, {frames}, 768]> x_143_cast_fp16 = mul(x = hidden_19_cast_fp16, y = valid_f_cast_fp16)"
    if sum(tap in row for row in lines) != 1 or not lines[-2].endswith("-> (hidden_states);"):
        raise ValueError("Missing encoder activation")
    lines[-2] = lines[-2].replace("hidden_states);", "hidden_states, x_143_cast_fp16);")
    return lines, folder


def clock_weights(original, output, offsets):
    """All 407 blobs through encoder layer 8 form a contiguous prefix."""
    position = 64
    retained = set()
    with original.open("rb") as file:
        while position <= max(offsets):
            file.seek(position)
            magic, _, size, address = struct.unpack("<IIQQ", file.read(24))
            if magic != 0xDEADBEEF or address != position + 64 or size == 0:
                raise ValueError("Unexpected encoder weight layout")
            retained.add(position)
            position = ((address + size + 63) // 64) * 64
        if retained != offsets or len(offsets) != 407 or position != 136_813_760:
            raise ValueError("Incomplete word timing graph")
        with output.open("xb") as data:
            data.write(struct.pack("<I", len(retained)))
            file.seek(4)
            remaining = position - 4
            while remaining:
                part = file.read(min(remaining, 1 << 20))
                if not part:
                    raise ValueError("Short encoder weight file")
                data.write(part)
                remaining -= len(part)


def publish(staged, dest):
    # RENAME_EXCL refuses a folder created by another process during export.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    if rename(os.fsencode(staged), os.fsencode(dest), 0x00000004):
        raise OSError(os.strerror(ctypes.get_errno()))


def prepare_clock(root):
    """Optional post-transcription alignment for Parakeet. No decoder needed."""
    dest = root / CLOCK
    if dest.is_symlink():
        raise ValueError("Refusing an indirect word timing graph")
    if dest.exists():
        for name, digest in CLOCK_HASHES.items():
            compact.verify(dest / name, digest)
        return
    import coremltools as ct

    lines, folder = encoder(438)
    cut = next(i for i, line in enumerate(lines) if " x_143_cast_fp16 = mul(" in line)
    rows = lines[:cut + 1] + [lines[-2].replace("hidden_states, ", ""), lines[-1]]
    offsets = {int(o) for o in re.findall(r"offset = tensor<uint64, \[\]>\((\d+)\)", "\n".join(rows))}
    spec, tables = compact.compact_spec(rows, False, preserve_shapes=True)
    if tables:
        raise ValueError("Unexpected timing table rewrite")
    with tempfile.TemporaryDirectory(dir=root.parent) as tmp:
        staging = Path(tmp)
        weights = staging / "weights"
        weights.mkdir()
        clock_weights(folder / "weights/weight.bin", weights / "weight.bin", offsets)
        package = staging / "WordClock.mlpackage"
        ct.models.utils.save_spec(spec, str(package), weights_dir=str(weights))
        ct.models.utils.compile_model(str(package), str(staging / CLOCK))
        for name, digest in CLOCK_HASHES.items():
            compact.verify(staging / CLOCK / name, digest)
        publish(staging / CLOCK, dest)


def widen(shape, width):
    """Expand the single query axis, leaving cache, audio and rotary tables intact."""
    d = ast.literal_eval(shape)
    if d == [1, -1] and all(type(n) is int for n in d):
        return d  # Pinned reshape with one inferred dimension.
    if not isinstance(d, list) or not all(type(n) is int and 0 < n <= 16_384 for n in d):
        raise ValueError("Unsupported Nano tensor shape")
    if d == [1, 1]:
        return [1, width]
    if d in ([1], [1, 128], [1, 16384]):
        return [width] + d[1:]
    if len(d) == 3 and d[:2] == [1, 1]:
        return [1, width, d[-1]]
    if len(d) == 4 and d[:2] == [1, 1] and d[2] in (4, 8):
        return [1, width] + d[2:]
    if d == [1, 1, 1, 128]:
        return [1, 1, width, 128]
    if len(d) == 4 and d[1] in (4, 8) and d[2] == 1:
        return d[:2] + [width, d[3]]
    return d


def decoder(frames):
    if frames not in (224, 438):
        raise ValueError("Unsupported Nano frame count")
    width = WIDTH[frames]
    folder = compact.CACHE
    compact.verify_output(folder, False)
    compact.verify(compact.SOURCE / "model.mil", compact.ORIGINAL)
    compact.verify(compact.SOURCE / "weights/weight.bin", compact.WEIGHTS)
    data = (folder / "model.mil").read_text().splitlines()
    header = data[3].replace("tensor<int32, [1, 1]>", f"tensor<int32, [1, {width}]>")
    header = header.replace("[1, 1, 1, 256]> attention_mask", f"[1, 1, {width}, 256]> attention_mask")
    lines = data[:3] + [
        header[:-3] + f", tensor<fp16, [1, 1, 256, {width}]> write_slots, tensor<fp16, [1, 1, 256, 1]> keep_slots) {{"
    ]
    # The caller supplies one slot per verified input and a causal mask.
    # Replace the single-token one-hot broadcast by a batched matrix write.
    replaced = {"var_288", "var_289", "var_290", "var_290_to_fp16", "keep_cast_fp16",
                "slot_idx", "var_296_to_fp16", "onehot_to_fp16_dtype_0"}
    writes = 0
    for row in data[4:-2]:
        left, right = row.split(" = ", 1)
        kind, dims, name = re.findall(compact.TENSOR, left)[0]
        if name in replaced:
            continue
        if right.startswith("const("):
            if kind == "int32" and dims != "[]":
                match = re.search(r"val = tensor<int32, \[\d+\]>\((\[[^\]]*\])\)", right)
                if match and (match[1].startswith("[1,") or name == "var_266"):
                    special = {"var_1829": [width, 16_384], "var_266": [width]}
                    size = special[name] if name in special else widen(match[1], width)
                    right = right[:match.start(1)] + str(size) + right[match.end(1):]
        else:
            left = left.replace(dims, str(widen(dims, width)))
            if "var_290_to_fp16" in right:
                product = re.match(r"mul\(x = (\w+), y = var_290_to_fp16\)", right)
                if not product:
                    raise ValueError("Unsupported cache write")
                off = "x_1_validate_indices_0"
                right = (f"matmul(transpose_x = {off}, transpose_y = {off}, x = write_slots, "
                         f"y = {product[1]})" + right[product.end():])
                writes += 1
            right = right.replace("keep_cast_fp16", "keep_slots")
        lines.append(left + " = " + right)
    if writes != 8:
        raise ValueError("Expected key and value writes at all four layers")
    lines.extend(data[-2:])
    if frames == 438:
        # 224 is exclusively an audio dimension in this pinned listing.
        lines = [re.sub(r"(?<=, )224(?=[,\]])", "438", row) for row in lines]
    return lines, folder


def prepare(args):
    dest = FOLDER
    os.umask(0o077)
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.is_symlink() or dest.parent.is_symlink() or dest.parent.parent.is_symlink():
        raise ValueError("Refusing an indirect lab directory")
    if dest.exists():
        verify(dest)
        prepare_clock(dest)
        print("Verified the lab's existing Nano files.")
        return
    if args.download:
        weights = fetch("model.safetensors", SIZE, prefix=True)
        tokenizer = fetch("alignment_tokenizer/tokenizer.json", 2_000_000)
    elif args.checkpoint and args.tokenizer:
        with args.checkpoint.open("rb") as file:
            weights = file.read(SIZE)
        with args.tokenizer.open("rb") as file:
            tokenizer = file.read(2_000_000)
    else:
        raise SystemExit("Supply --checkpoint and --tokenizer, or --download for public Cohere files.")
    import coremltools as ct

    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        root = Path(tmp) / "Nano-Fast"
        root.mkdir()
        timing_files(root, weights, tokenizer)
        shutil.copyfile(compact.SOURCE.parent / "vocab.json", root / "vocab.json")
        for name in GRAPHS:
            frames = int(name.rsplit("-", 1)[1])
            rows, folder = encoder(frames) if name.startswith("align-") else decoder(frames)
            spec, tables = compact.compact_spec(rows, False, preserve_shapes=True)
            if tables:
                raise ValueError("The lab never rewrites weight tables")
            with tempfile.TemporaryDirectory(dir=tmp) as staging:
                package = Path(staging) / "Nano.mlpackage"
                ct.models.utils.save_spec(spec, str(package), weights_dir=str(folder / "weights"))
                ct.models.utils.compile_model(str(package), str(root / (name + ".mlmodelc")))
            print("Compiled", name, flush=True)
        verify(root)
        prepare_clock(root)
        publish(root, dest)
    print("Prepared the separate lab's Nano models.")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--checkpoint", type=Path)
    cli.add_argument("--tokenizer", type=Path)
    cli.add_argument("--download", action="store_true")
    prepare(cli.parse_args())
