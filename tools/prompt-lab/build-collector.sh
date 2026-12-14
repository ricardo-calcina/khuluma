#!/usr/bin/env bash
# Build only a developer helper. Run after a release-configuration KhulumaLab build.
set -euo pipefail
cd "$(dirname "$0")/../.."
R=native/.build/release
F=native/.build/checkouts/FluidAudio/Sources
K=native/Sources/KhulumaDaemonKit
if [[ ! -f "$R/FluidAudio.o" ]]; then
  echo 'Build the release configuration of KhulumaLab first.' >&2
  exit 1
fi
swiftc -O -parse-as-library -whole-module-optimization -swift-version 6 \
  -target "$(uname -m)-apple-macosx14.0" \
  -I "$R" -I "$R/include/CNemoTextProcessing" \
  -I "$F/FastClusterWrapper/include" -I "$F/MachTaskSelfWrapper/include" \
  "$K"/{CompactNanoDecoder,ShortNanoEncoder,CohereNanoRunner}.swift \
  tools/prompt-lab/CollectDraft.swift "$R"/{FluidAudio,FastClusterWrapper,MachTaskSelfWrapper,LuxTtsG2pResources}.o \
  "$R/libtext_processing_rs.a" -lc++ -o native/.build/collect-prompt-draft
