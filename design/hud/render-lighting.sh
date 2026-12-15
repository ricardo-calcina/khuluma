#!/bin/bash
# Standalone preview. No app launch, microphone, model or user configuration.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=native/.build/hud-lighting
mkdir -p "$out" handoff/hud-lighting
# Compile just the rendering primitives used by the application, excluding
# the live TimelineView and its RecordingHUD.Model dependency.
{ echo 'import SwiftUI'
  sed -n '/^enum DotMatrixPainter {/,$p' native/Sources/Khuluma/RecordingHUDDotMatrixView.swift
} > "$out/Painter.swift"
grep -q 'enum DotMatrixPainter' "$out/Painter.swift"
core=native/Sources/KhulumaCore
swiftc -parse-as-library -module-name LightingStudy \
  "$core"/{RecordingHUDLayout,HUDDotMatrix,HUDDotPaint,HUDHolidayLights,HUDHolidayParty,HUDLandscape,HUDLockBadge,HUDOutcome,HUDSineWave,HUDTranscribing,HUDTranscribingStyle,HUDBars}.swift \
  "$out/Painter.swift" design/hud/LightingStudy.swift -o "$out/render"
"$out/render" "$PWD/handoff/hud-lighting"
# Safari only permits file URLs below the HTML file's directory.
mkdir -p design/hud/captures design/settings/hud-captures
for sheet in handoff/hud-lighting/*.png; do
  ln -f "$sheet" "design/hud/captures/${sheet##*/}"
  if [[ "$sheet" == *-dark.png ]]; then
    ln -f "$sheet" "design/settings/hud-captures/${sheet##*/}"
  fi
done
# A portable review copy also works outside the checkout.
python3 - <<'PY'
from pathlib import Path
import base64, json
root = Path("handoff/hud-lighting")
images = {f.stem: "data:image/png;base64," + base64.b64encode(f.read_bytes()).decode()
          for f in sorted(root.glob("*.png"))}
html = Path("design/hud/index.html").read_text()
src = "const embedded=null"
assert html.count(src) == 1 and len(images) == 14
(root / "index.html").write_text(html.replace(src, "const embedded=" + json.dumps(images)))
PY
