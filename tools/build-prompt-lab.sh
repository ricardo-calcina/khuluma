#!/usr/bin/env bash
# Local, signed, standalone preview. It has no installer, helper, daemon,
# global shortcut or access to the running Khuluma instance.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
LAB="Khuluma Lab"
PARENT="$ROOT/handoff/prompt-lab"
ID=com.ricardo-nth.khuluma.lab
if [[ "${1:-}" == "--send-preview" ]]; then
  LAB="Khuluma Sound Send"
  ID="$ID.sound-send"
  shift
elif [[ "${1:-}" == "--game" ]]; then
  LAB="Khuluma Game Lab"
  ID="$ID.game"
  shift
fi
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
IDENTITY="Khuluma Local Code Signing"
if [[ $# != 0 && ( $# != 1 || "${1:-}" != "--include-examples" ) ]]; then
  echo "usage: $0 [--game|--send-preview] [--include-examples]" >&2
  exit 2
fi
[[ ! -L "$ROOT/handoff" && ! -L "$PARENT" ]] || { echo "Choose a checkout without symlinked handoff folders." >&2; exit 2; }
mkdir -p "$PARENT"
OUT="$PARENT/$LAB.app"
[[ ! -e "$OUT" && ! -L "$OUT" ]] || { echo "Keep the previous preview elsewhere before rebuilding $OUT." >&2; exit 2; }

EXAMPLES="$PARENT/Examples"
if [[ $# == 1 ]]; then
  for name in Laugh.wav Sigh.wav Sources.txt; do
    file="$EXAMPLES/$name"
    if [[ -L "$EXAMPLES" || ! -f "$file" || -L "$file" || ! -s "$file" ]]; then
      echo "Supply both local example WAVs and their credits in $EXAMPLES." >&2
      exit 2
    fi
  done
fi
swift build --package-path native --jobs 2 -c release --product KhulumaLab
BUILD="$(git rev-list --count HEAD)"
REVISION="$(git rev-parse --short HEAD)"
if [[ -n "$(git status --porcelain -- native tools/build-prompt-lab.sh)" ]]; then REVISION="$REVISION-dirty"; fi
STAGING="$(mktemp -d "$ROOT/native/.build/prompt-lab.XXXXXXXX")"
APP="$STAGING/$LAB.app"
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES"
cp native/.build/release/KhulumaLab "$APP/Contents/MacOS/"
cp assets/FluidAudio-LICENSE.txt assets/icons/app/Khuluma.icns "$RES/"
if [[ $# == 1 ]]; then
  for name in Laugh.wav Sigh.wav Sources.txt; do
    install -m 0644 "$EXAMPLES/$name" "$RES/Example-$name"
  done
fi
python3 - "$RES/Game-Sounds.wav" <<'PY'
"""Build the local Lab demo from macOS speech and three original arcade sounds."""
import math
from pathlib import Path
import struct
import subprocess
import sys
import wave

rate = 16000
target = Path(sys.argv[1])
work = target.parents[2].parent
with wave.open(str(target), 'wb') as output:
    output.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
    for index, action in enumerate(('jump', 'land', 'dash')):
        path = work / f'phrase-{index}.wav'
        subprocess.run(['say', '-v', 'Samantha', '--file-format=WAVE', '--data-format=LEI16@16000',
                        '-o', str(path), f'When I {action}'], check=True)
        with wave.open(str(path)) as speech:
            assert speech.getparams()[:3] == (1, 2, rate)
            output.writeframes(speech.readframes(speech.getnframes()))
        output.writeframes(bytes(rate // 2))
        duration = (0.42, 0.32, 0.54)[index]
        base, sweep = ((360, 1550), (230, -540), (1400, -2050))[index]
        for n in range(round(rate * duration)):
            t = n / rate
            phase = math.tau * (base * t + sweep * t * t / 2)
            value = math.sin(phase) + 0.25 * math.sin(2 * phase)
            amp = min(1, t * 120, (duration - t) * 50) * math.exp(-2 * t)
            output.writeframesraw(struct.pack('<h', round(9000 * value * amp)))
        output.writeframes(bytes(rate))
PY
say -v Samantha --file-format=WAVE --data-format=LEI16@16000 -o "$RES/Sample.wav" \
  "That's really, really good. [[slnc 1800]] Keep my current version. Please do not release it until I've tested the new build."

python3 - "$APP/Contents/Info.plist" "$LAB" "$ID" "$BUILD" "$REVISION" <<'PY'
import plistlib, sys
_, path, name, identifier, build, revision = sys.argv
info = dict(
    CFBundleIdentifier=identifier, CFBundleName=name, CFBundleDisplayName=name,
    CFBundleExecutable="KhulumaLab", CFBundlePackageType="APPL",
    CFBundleIconFile="Khuluma.icns", CFBundleInfoDictionaryVersion="6.0",
    CFBundleShortVersionString="0.1", CFBundleVersion=build, KhulumaGitCommit=revision,
    LSMinimumSystemVersion="14.0", NSHighResolutionCapable=True,
    NSMicrophoneUsageDescription="Record a prompt for local comparison. Game sounds can export or share clips when you choose.",
)
with open(path, "xb") as dest:
    plistlib.dump(info, dest)
PY
plutil -lint "$APP/Contents/Info.plist"
codesign --force --options runtime --timestamp=none --keychain "$KEYCHAIN" \
  --entitlements native/App/Khuluma.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
# RENAME_EXCL closes the gap if a second build finishes at the same time.
python3 - "$APP" "$OUT" <<'PY'
import ctypes, os, sys
rename = ctypes.CDLL(None, use_errno=True).renamex_np
rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
if rename(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 0x00000004):
    raise SystemExit(os.strerror(ctypes.get_errno()))
PY
codesign --verify --deep --strict "$OUT"
echo "$OUT"
