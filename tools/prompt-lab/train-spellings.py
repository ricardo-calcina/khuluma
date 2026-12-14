#!/usr/bin/env python3
"""Fit recurring single-word spellings from aligned local readings on stdin.

One JSON object per recording with primary, teacher and a list of at least
two other readings. Reads an existing vocabulary file, never writes to it.
Output contains only hashes, word lengths and a schema version. The names
themselves must still be in the speaker's vocabulary when using the model.
"""
import argparse
import collections
import difflib
import hashlib
import json
import os
from pathlib import Path
import re
import sys


WORD = re.compile(r"[^\W_]+(?:['’][^\W_]+)*|_+", re.UNICODE)
NAME = re.compile(r"[a-z]{4,32}")
MAX_ROWS = 10_000
MAX_RULES = 20


def digest(word):
    return hashlib.sha256(("khuluma-spelling-v1/" + word).encode()).hexdigest()


def tokenize(text):
    if not isinstance(text, str) or len(text.encode()) > 65536:
        raise ValueError
    return WORD.findall(text.lower().replace("’", "'"))


def fit(vocabulary, pairs):
    names = {r["write"].lower() for part in ("words", "brands") for r in vocabulary[part]}
    names = {name for name in names if NAME.fullmatch(name)}
    totals, teacher_words, evidence = collections.Counter(), set(), collections.Counter()
    seen = set()
    for index, pair in enumerate(pairs):
        if index >= MAX_ROWS:
            raise ValueError
        original, teacher = tokenize(pair["primary"]), tokenize(pair["teacher"])
        if not isinstance(pair["others"], list) or not 2 <= len(pair["others"]) <= 16:
            raise ValueError
        if not original or not teacher:
            continue
        # Repeating one row or recording cannot confer extra support.
        key = digest(" ".join(original))
        if key in seen:
            continue
        seen.add(key)
        teacher_words.update(teacher)
        counts = collections.Counter(original)
        totals.update(counts)
        others = [collections.Counter(tokenize(text)) for text in pair["others"]]
        votes = set()
        for op, lo, hi, start, end in difflib.SequenceMatcher(
                None, original, teacher, autojunk=False).get_opcodes():
            if op != "replace" or hi != lo + 1 or end != start + 1:
                continue
            if not lo or not start or hi == len(original) or end == len(teacher):
                continue
            if original[lo-1] != teacher[start-1] or original[hi] != teacher[end]:
                continue
            source, term = original[lo], teacher[start]
            if term not in names or source in names or not counts[term] or not NAME.fullmatch(source):
                continue
            if source[0] != term[0] or difflib.SequenceMatcher(None, source, term).ratio() < 0.62:
                continue
            # The other recognisers must actually resolve this occurrence,
            # not simply hear the correctly spelt name elsewhere in the take.
            if sum(not row[source] and row[term] > counts[term] for row in others) < 2:
                continue
            votes.add((source, term))
        evidence.update(votes)
    rules = []
    for (source, term), support in sorted(evidence.items(), key=lambda entry: (-entry[1], entry[0])):
        if support < 2 or support != totals[source] or source in teacher_words:
            continue
        rules.append(dict(source=digest(source), term=digest(term), length=len(source)))
    return dict(version=1, rules=rules[:MAX_RULES])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vocabulary", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.vocabulary.is_symlink() or args.vocabulary.stat().st_size > 1_048_576:
            raise ValueError
        vocab = json.loads(args.vocabulary.read_bytes())
        result = fit(vocab, (json.loads(line) for line in sys.stdin if line.strip()))
        encoded = json.dumps(result, sort_keys=True, separators=(",", ":")).encode()
        if not result["rules"]:
            print("No consistent spellings found. No file written.")
            return
        args.output.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd = os.open(args.output, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        with os.fdopen(fd, "wb") as out:
            out.write(encoded)
    except FileExistsError:
        parser.error("Output exists. Choose a new filename.")
    except (TypeError, AttributeError, KeyError, OSError, ValueError, RecursionError):
        parser.error("Check the local vocabulary, aligned readings and output folder.")
    print(f"Saved {len(result['rules'])} private spelling rules.")


if __name__ == "__main__":
    main()
