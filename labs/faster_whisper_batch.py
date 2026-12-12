"""Transcribe 16 kHz mono 16-bit PCM WAVs offline into UTF-8 TXT and SRT.

Requires faster-whisper in an isolated Python environment and a complete
local CTranslate2 Whisper model including tokenizer.json. Loads it once on
CPU and processes one recording at a time. Keeps completed files on error.
"""

import argparse
import os
import sys
from pathlib import Path
from time import monotonic

from pcm import RATE, read_pcm


def timestamp(ms):
    hours, rest = divmod(ms, 3600000)
    minutes, rest = divmod(rest, 60000)
    seconds, ms = divmod(rest, 1000)
    return f"{hours:02}:{minutes:02}:{seconds:02},{ms:03}"


def render(segments):
    lines, cues = [], []
    for segment in segments:
        text = " ".join(segment.text.split())
        if not text:
            continue
        start = max(0, round(segment.start * 1000))
        end = max(start + 1, round(segment.end * 1000))
        lines.append(text)
        cues.append(f"{len(lines)}\n{timestamp(start)} --> {timestamp(end)}\n{text}\n\n")
    return "".join(line + "\n" for line in lines), "".join(cues)


def batch(model_dir, output_dir, paths):
    for name in ("model.bin", "config.json", "tokenizer.json"):
        if not (model_dir / name).is_file():
            raise ValueError(f"Missing local {name}")
    if len({p.stem.casefold() for p in paths}) != len(paths):
        raise ValueError("Use distinct input basenames")
    os.environ["HF_HUB_OFFLINE"] = "1"
    import numpy as np
    from faster_whisper import WhisperModel

    output_dir.mkdir(mode=0o700)
    model = WhisperModel(str(model_dir.resolve()), device="cpu", compute_type="int8",
                         local_files_only=True)
    for index, path in enumerate(paths, 1):
        pcm = read_pcm(path)
        started = monotonic()
        samples = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768.0
        segments, _ = model.transcribe(samples)
        txt, srt = render(segments)
        for suffix, content in ((".txt", txt), (".srt", srt)):
            with (output_dir / (path.stem + suffix)).open("x", encoding="utf-8") as dst:
                dst.write(content)
        print(f"file={index} audio_s={len(samples)/RATE:.3f} elapsed_s={monotonic()-started:.3f}",
              file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-dir", required=True, type=Path)
    parser.add_argument("--output-dir", required=True, type=Path, help="New private directory")
    parser.add_argument("wav", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        batch(args.model_dir, args.output_dir, args.wav)
    except ImportError:
        parser.error("Install faster-whisper in an isolated environment")
    except Exception as exc:
        parser.exit(1, f"Batch failed ({type(exc).__name__}): {exc}\n")


if __name__ == "__main__":
    main()
