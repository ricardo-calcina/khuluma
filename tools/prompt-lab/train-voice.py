#!/usr/bin/env python3
"""Fit the lab's optional, private vocal energy model entirely offline.

Inputs are an existing cfahlgren1/crema-d data directory and explicitly
chosen 16 kHz mono WAVs from one speaker. No files are fetched, uploaded or
changed. Output contains nine numbers and a format version and take count.
"""
import argparse
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

import duckdb
import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import balanced_accuracy_score
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler
import soundfile as sf


def features(process, file):
    with sf.SoundFile(file) as audio:
        if (audio.samplerate != 16000 or audio.channels != 1
                or not 0 < len(audio) <= 9_600_000):
            raise ValueError("Expected 16 kHz mono audio up to 10 minutes.")
        pcm = audio.read(dtype="int16")
    process.stdin.write(struct.pack("<I", len(pcm)) + pcm.astype("<i2", copy=False).tobytes())
    process.stdin.flush()
    segments = json.loads(process.stdout.readline())
    if segments:
        return np.median(segments, axis=0)
    return None


def examples(process, actors):
    # CREMA-D, Cao et al. (2014), doi:10.1109/TAFFC.2014.2336244.
    # Restrict DuckDB to local files. Use one worker and stream the blobs.
    db = duckdb.connect(config={"threads": 1, "memory_limit": "256MB",
                                "autoinstall_known_extensions": False,
                                "autoload_known_extensions": False})
    files = [str(path.resolve()) for path in sorted(actors.glob("*.parquet"))]
    if not files:
        raise ValueError("The local CREMA-D data directory has no parquet shards.")
    cursor = db.execute(
        "select actor_id, emotion_code, audio.bytes from read_parquet(?)", [files]
    )
    readings = {}
    for speaker, label, data in iter(cursor.fetchone, None):
        vector = features(process, io.BytesIO(data))
        if vector is not None:
            readings.setdefault(int(speaker), []).append((label, vector))
    db.close()
    return readings


def fit(readings):
    # Reserve separate audio to estimate each speaker's baseline. Neither
    # those rows nor any of the test actors contribute training targets.
    rng = np.random.default_rng(39173)
    x, y, test = [], [], []
    for speaker, rows in sorted(readings.items()):
        calibration = set(rng.choice(len(rows), min(len(rows) // 3, 16), replace=False))
        centre = np.median([rows[i][1] for i in calibration], axis=0)
        for i, (label, vector) in enumerate(rows):
            if i in calibration or label not in {"ANG", "HAP", "NEU", "SAD"}:
                continue
            x.append(vector - centre)
            y.append(label in {"ANG", "HAP"})
            test.append(speaker % 5 == 0)
    x, y, test = np.array(x), np.array(y), np.array(test)
    classifier = make_pipeline(StandardScaler(), LogisticRegression(max_iter=500))
    classifier.fit(x[~test], y[~test])
    prediction = classifier.predict(x[test])
    accuracy = balanced_accuracy_score(y[test], prediction)
    print(f"Held-out actors, animated vs quiet/neutral proxy, {test.sum()} clips, "
          f"balanced accuracy {accuracy:.1%}")
    scale, linear = classifier.steps[0][1], classifier.steps[1][1]
    weights = linear.coef_[0] / scale.scale_
    return weights.tolist(), float(linear.intercept_[0] - scale.mean_ @ weights)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--actors", required=True, type=Path)
    parser.add_argument("--personal", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    if args.output.exists() or args.output.is_symlink():
        parser.error("Choose a new destination for this model.")
    here = Path(__file__).resolve().parent
    core = here.parents[1] / "native/Sources/KhulumaCore/Prompt"
    with tempfile.TemporaryDirectory() as tmp:
        helper = str(Path(tmp) / "features")
        subprocess.run(["swiftc", "-O", "-parse-as-library", "-whole-module-optimization",
                        core / "DeliveryCues.swift", core / "DeliveryProfile.swift",
                        here / "VoiceFeatures.swift", "-o", helper], check=True)
        with subprocess.Popen([helper], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
            try:
                weights, intercept = fit(examples(process, args.actors))
                speaker = []
                for wav in sorted(args.personal.glob("*.wav")):
                    if wav.is_symlink() or not wav.is_file():
                        continue
                    try:
                        measurement = features(process, wav)
                    except (sf.LibsndfileError, ValueError, OSError):
                        raise SystemExit("Could not measure an input WAV. Check its format.") from None
                    if measurement is not None:
                        speaker.append(measurement)
            finally:
                process.stdin.close()
            if process.wait() != 0:
                raise SystemExit("The local feature extractor stopped.")
    if len(speaker) < 8:
        raise SystemExit("At least eight recordings with voiced audio are required.")
    model = dict(version=1, takes=len(speaker), centre=np.median(speaker, axis=0).tolist(),
                 weights=weights, intercept=intercept)
    data = json.dumps(model, allow_nan=False)
    args.output.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with args.output.open("x") as out:
        out.write(data)
    print(f"Saved a local model calibrated on {len(speaker)} recordings.")


if __name__ == "__main__":
    main()
