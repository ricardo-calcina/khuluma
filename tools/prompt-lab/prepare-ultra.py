#!/usr/bin/env python3
"""Stage the pinned public Parakeet Ultra export outside the daily cache.

Pass --source for an entirely offline copy. Without it the only requests
are GETs for the public files below. Never reads audio, a vocabulary sheet
or a local calibration.
"""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

VERSION = "95eaa59a39d4394f047a4dc5cce480388a60d1b6"
BASE = f"https://huggingface.co/FluidInference/parakeet-ultra-coreml/resolve/{VERSION}/"
ROOT = Path.home() / "Library/Application Support/Khuluma Lab/Models"
FILES = {
    "Decoder.mlmodelc/analytics/coremldata.bin": "fe92b6cfaa012abd5248c0bc877832f19807015abffc60d87b8ccc8ccb48b3b5",
    "Decoder.mlmodelc/coremldata.bin": "3b06e66768f0df7e21795f50e2b29300e33eeb1a2579dc42c695279c2d308497",
    "Decoder.mlmodelc/model.mil": "956f600207f88396017ca5c96cfa3acd5bfee60835a5b44b762e033a8fb28955",
    "Decoder.mlmodelc/weights/weight.bin": "02a0d219f281b9665bc10c8768649403b2eebbbf4b44c627041d948e0de11bb4",
    "Encoder.mlmodelc/analytics/coremldata.bin": "d87101d824d6723cf95304da33755c3c60e762663b9ef2b0c4bd0aa166a09a0d",
    "Encoder.mlmodelc/coremldata.bin": "397a84a4062f563cbc5f56077c674f09a61d85be5090f61d2f1932afb92ac0fe",
    "Encoder.mlmodelc/model.mil": "f5d601568a4171d99a314c0fe3f6bc67715da2623732a3fb566e050ea83e5848",
    "Encoder.mlmodelc/weights/weight.bin": "315ba01f33cadbf601d43ac7f5c86208b7aa75fdaa34705c9869d5abe3521c9b",
    "JointDecisionv3.mlmodelc/analytics/coremldata.bin": "68d38ca646aebafa7a9329e2efda50f5767c49e89fdb5f77f212072bb66f97c4",
    "JointDecisionv3.mlmodelc/coremldata.bin": "5e3af5a4ce686f6c237cadbd9284e10d333bc0e1546633cd0e430e6194044bc4",
    "JointDecisionv3.mlmodelc/model.mil": "791b3c3cf3eb2079c84623fc880f6bba008d1366e5f8b03e9a8ed8bd4d7194a0",
    "JointDecisionv3.mlmodelc/weights/weight.bin": "3f310b85b82341c53ec383025ab094a4e462ee1c592e1ad7c6bfe39cff66ca25",
    "Preprocessor.mlmodelc/analytics/coremldata.bin": "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d",
    "Preprocessor.mlmodelc/coremldata.bin": "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d",
    "Preprocessor.mlmodelc/metadata.json": "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf",
    "Preprocessor.mlmodelc/model.mil": "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93",
    "Preprocessor.mlmodelc/weights/weight.bin": "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea",
    "parakeet_vocab.json": "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735",
}
NOTICE = """Parakeet Ultra, Core ML conversion by FluidInference
https://huggingface.co/FluidInference/parakeet-ultra-coreml
https://huggingface.co/moondream/parakeet-ultra
Adapted by Moondream from NVIDIA Parakeet TDT 0.6B v3
https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
CC BY 4.0 https://creativecommons.org/licenses/by/4.0/
Khuluma Lab uses the unmodified inference components.
"""


def verify(path, expected):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for block in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != expected:
        raise SystemExit(f"Unexpected content in {path.name}. No model installed.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    destination = ROOT / "Parakeet-Ultra"
    if destination.exists():
        for name, expected in FILES.items():
            verify(destination / name, expected)
        print("Existing Parakeet Ultra files verified.")
        return
    with tempfile.TemporaryDirectory(dir=ROOT) as work:
        staged = Path(work) / "model"
        for name, expected in FILES.items():
            target = staged / name
            target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            if args.source is not None:
                shutil.copyfile(args.source / name, target)
            else:
                subprocess.run(["/usr/bin/curl", "--disable", "--proto", "=https",
                                "--proto-redir", "=https", "--retry", "3", "--max-time", "900",
                                "-fsSL", "--output", target, BASE + name], check=True)
            verify(target, expected)
        (staged / "NOTICE").write_text(NOTICE + "Snapshot " + VERSION + "\n")
        staged.rename(destination)
    print("Parakeet Ultra is ready in Khuluma Lab.")


if __name__ == "__main__":
    main()
