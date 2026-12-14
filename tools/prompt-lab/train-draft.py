# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["torch==2.15.0", "numpy==2.3.5"]
# ///
"""Fit a private, CPU-only CTC proposal model to frozen Nano features.

Use output directories from CollectDraft. Supply separate recordings for
validation. The model can only suggest decoder inputs and never generates
user-visible text. Treat the input records and the weights as private.
"""

import argparse
import hashlib
import math
import os
from pathlib import Path
import random
import struct
import tempfile


def records(folders, seen):
    """Validate the entire collection before allocating training tensors."""
    import numpy as np

    rows = []
    for folder in folders:
        marker = folder / "complete"
        if marker.is_symlink() or not marker.is_file() or marker.stat().st_size > 7:
            raise ValueError("Incomplete collection")
        count = int(marker.read_text())
        if count < 1 or count != sum(1 for _ in folder.glob("*.khd")):
            raise ValueError("Invalid record count")
        for index in range(count):
            path = folder / f"{index}.khd"
            if path.is_symlink() or not path.is_file() or not 16 <= path.stat().st_size <= 20_000_000:
                raise ValueError("Expected a regular feature record")
            data = path.read_bytes()
            digest = hashlib.sha256(data).digest()
            if digest in seen:
                raise ValueError("Repeated recording. Keep each recording in one split only.")
            seen.add(digest)
            pos, offset = 0, 0
            while pos < len(data):
                frames, size, start, end = struct.unpack_from("<iiii", data, pos)
                pos += 16
                if not (0 < frames <= 438 and 0 <= size <= 251 and start == offset and
                        start < end <= min(start + 560_000, 601 * 16_000)):
                    raise ValueError("Invalid Nano window")
                ids = np.frombuffer(data, dtype="<i4", offset=pos, count=size).tolist()
                if any(t < 0 or t >= 16_384 for t in ids):
                    raise ValueError("Invalid teacher token")
                pos += 4 * size
                features = np.frombuffer(data, dtype="<f2", offset=pos, count=frames * 1024).reshape(frames, 1024)
                pos += frames * 2048
                offset += 480_000
                if not np.isfinite(features).all() or (pos < len(data) and end - start != 560_000):
                    raise ValueError("Invalid encoder features")
                if size:
                    rows.append((features, ids))
    if not rows:
        raise ValueError("No speech in the training set")
    return rows


def save(output, network, labels, centre, scale):
    import numpy as np

    # KHD1 is little-endian numeric data. No executable pickle, paths,
    # transcripts, per-take features or optimizer state.
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        path = Path(tmp) / "Draft.bin"
        with path.open("xb") as file:
            file.write(struct.pack("<4sIIII", b"KHD1", 1024, network.lift.out_features, len(labels), 1))
            np.asarray(labels, dtype="<i4").tofile(file)
            for value in [centre, scale, *network.parameters()]:
                a = value.detach().cpu().numpy().astype("<f4")
                if not np.isfinite(a).all() or np.abs(a).max() >= 1e7:
                    raise ValueError("Training was unstable")
                a.tofile(file)
        path.chmod(0o600)
        os.link(path, output)  # Atomic and never overwrites an existing model.


def fit(training, validation, output, epochs=28):
    import numpy as np
    import torch
    from torch import nn
    import torch.nn.functional as F

    seed = 427129
    rng = random.Random(seed)
    torch.manual_seed(seed)
    torch.set_num_threads(2)
    torch.set_num_interop_threads(1)
    labels = [0, -1] + sorted({t for _, ids in training for t in ids if t > 0})
    if len(labels) < 3:
        raise ValueError("Insufficient teacher vocabulary")
    by_id = {token: i for i, token in enumerate(labels) if i >= 2}

    # Estimate normalization on just the fit split, then freeze it.
    total, sums, squares = 0, np.zeros(1024), np.zeros(1024)
    for frames, _ in training:
        x = frames.astype("<f4")
        total += len(x)
        sums += x.sum(axis=0)
        squares += np.square(x).sum(axis=0)
    mean = sums / total
    std = np.sqrt(np.maximum(squares / total - mean * mean, 0)).clip(min=1e-5)
    centre = torch.tensor(mean, dtype=torch.float32)
    scale = torch.tensor(1 / std, dtype=torch.float32)

    def normalize(rows):
        for x, ids in rows:
            y = [by_id.get(token, 1) for token in ids]
            if len(x) < len(y) + sum(a == b for a, b in zip(y, y[1:])):
                continue
            frames = torch.from_numpy(x.astype("<f4")).sub_(centre).mul_(scale).clamp_(-6, 6)
            yield frames, y, ids

    train, valid = list(normalize(training)), list(normalize(validation))
    if not train or (validation and not valid):
        raise ValueError("No usable training windows")

    class Head(nn.Module):
        def __init__(self):
            super().__init__()
            self.lift = nn.Linear(1024, 384)
            self.norm = nn.LayerNorm(384)
            self.mix = nn.Linear(3 * 384, 384)
            self.drop = nn.Dropout(0.12)
            self.out = nn.Linear(384, len(labels))
            with torch.no_grad():
                self.out.bias[0] = -0.25

        def forward(self, x):
            hidden = self.norm(self.lift(x))
            current = F.gelu(hidden)
            pad = F.pad(current, (0, 0, 1, 1))
            context = torch.cat([pad[:, :-2], current, pad[:, 2:]], dim=-1)
            return self.out(self.drop(F.gelu(hidden + self.mix(context))))

    net = Head()
    objective = nn.CTCLoss(blank=0, reduction="mean")
    optimizer = torch.optim.AdamW(net.parameters(), lr=0.0016, weight_decay=0.02)
    print(f"Fitting {len(train)} windows. {len(valid)} held back.", flush=True)
    for epoch in range(epochs):
        rate = 0.0016 * (0.14 + 0.86 * (1 + math.cos(math.pi * epoch / epochs)) / 2)
        for group in optimizer.param_groups:
            group["lr"] = rate
        order = list(range(len(train)))
        rng.shuffle(order)
        order.sort(key=lambda i: len(train[i][0]) // 60)
        batches = [order[i:i+5] for i in range(0, len(order), 5)]
        rng.shuffle(batches)
        loss_sum = 0.0
        for batch in batches:
            frames = [train[i][0] for i in batch]
            targets = [train[i][1] for i in batch]
            x = nn.utils.rnn.pad_sequence(frames, batch_first=True)
            y = torch.tensor([t for row in targets for t in row], dtype=torch.long)
            optimizer.zero_grad(set_to_none=True)
            scores = net(x).log_softmax(dim=2).transpose(0, 1).contiguous()
            loss = objective(scores, y, list(map(len, frames)), list(map(len, targets)))
            if not torch.isfinite(loss):
                raise ValueError("Invalid CTC loss")
            loss.backward()
            nn.utils.clip_grad_norm_(net.parameters(), 5)
            optimizer.step()
            loss_sum += float(loss.detach())
        print(f"Epoch {epoch+1}/{epochs}   loss {loss_sum / len(batches):.4f}", flush=True)

    # The held-out set is inspected once. This measures proposal quality,
    # not the accuracy of prompts or the verifier's actual execution time.
    if valid:
        import itertools
        net.eval()
        errors = count = 0
        with torch.no_grad():
            for x, _, ids in valid:
                result = net(x.unsqueeze(0)).argmax(dim=-1)[0].tolist()
                guess = [labels[k] for k, _ in itertools.groupby(result) if labels[k] > 0]
                previous = list(range(len(guess) + 1))
                for i, expected in enumerate(ids, 1):
                    current = [i]
                    for j, proposed in enumerate(guess, 1):
                        current.append(min(current[-1] + 1, previous[j] + 1,
                                           previous[j-1] + int(proposed != expected)))
                    previous = current
                errors += previous[-1]
                count += len(ids)
        print(f"Held-out proposal errors per teacher token {errors}/{count} ({100*errors/count:.1f}%)")
    save(output, net, labels, centre, scale)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("training", nargs="+", type=Path)
    parser.add_argument("--validation", action="append", type=Path, default=[])
    parser.add_argument("--output", type=Path, required=True, help="A new file in a private directory")
    opt = parser.parse_args()
    os.umask(0o077)
    if opt.output.exists() or opt.output.is_symlink() or not opt.output.parent.is_dir():
        raise SystemExit("Choose a new output file in an existing private directory.")
    seen = set()
    try:
        fit(records(opt.training, seen), records(opt.validation, seen) if opt.validation else [], opt.output)
    except (OSError, ValueError, struct.error, RuntimeError) as exc:
        raise SystemExit(f"Training stopped ({type(exc).__name__}). Check the feature sets and output.") from None
    print("Wrote private proposal weights.")


if __name__ == "__main__":
    main()
