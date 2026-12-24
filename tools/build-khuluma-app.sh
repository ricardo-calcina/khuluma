#!/usr/bin/env bash
# Assemble Khuluma.app. Preview requires a fresh explicit output; installation
# preserves the previous verified bundle for rollback (one copy; older ones
# are removed after a successful install) and never creates a key.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PKG="$ROOT/native"
APP_NAME=Khuluma
BUNDLE_ID=com.ricardo-nth.khuluma
IDENTITY="${KHULUMA_SIGNING_IDENTITY:-Khuluma Local Code Signing}"
KEYCHAIN="${KHULUMA_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
OUT="$HOME/Applications/Khuluma.app"
INSTALL=1
EXPLICIT_OUT=0
ALLOW_DIRTY=0
AD_HOC=0
usage() { echo "usage: $0 [--out PATH.app] [--no-install] [--identity NAME | --ad-hoc] [--allow-dirty]" >&2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out|--identity)
      option="$1"; shift
      [[ $# -gt 0 && -n "$1" ]] || { usage; exit 2; }
      if [[ "$option" == --out ]]; then OUT="$1"; EXPLICIT_OUT=1; else IDENTITY="$1"; fi ;;
    --no-install) INSTALL=0 ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --ad-hoc) AD_HOC=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  shift
done
# Test builds on a Mac without the certificate (CONTRIBUTING.md, "Where work
# runs"). Never for an install: macOS permissions follow the signing identity.
[[ "$AD_HOC" == 0 || "$INSTALL" == 0 ]] || { echo "--ad-hoc requires --no-install" >&2; exit 2; }
APP_ICON="$ROOT/assets/icons/app/Khuluma.icns"
APP_CATALOG="$ROOT/assets/icons/app/Assets.car"
MENU_ICON="$ROOT/assets/icons/menu-bar/khuluma-menu-template.pdf"
RECORDING_ICON="$ROOT/assets/icons/menu-bar/khuluma-recording-template.pdf"
FINISHING_ICON="$ROOT/assets/icons/menu-bar/khuluma-finishing-template.pdf"
EMBLEM_RECORDING_ICON="$ROOT/assets/icons/menu-bar/khuluma-emblem-recording-template.pdf"
EMBLEM_FINISHING_ICON="$ROOT/assets/icons/menu-bar/khuluma-emblem-finishing-template.pdf"
EMBLEM_FRAME_ICON="$ROOT/assets/icons/menu-bar/khuluma-emblem-frame-template.pdf"
EMBLEM_ROTOR_ICON="$ROOT/assets/icons/menu-bar/khuluma-emblem-rotor-template.pdf"
for resource in "$APP_ICON" "$APP_CATALOG" "$MENU_ICON" "$RECORDING_ICON" "$FINISHING_ICON" \
  "$EMBLEM_RECORDING_ICON" "$EMBLEM_FINISHING_ICON" "$EMBLEM_FRAME_ICON" "$EMBLEM_ROTOR_ICON"; do
  [[ -s "$resource" ]] || { echo "Required icon resource missing: $resource" >&2; exit 2; }
done
command -v python3 >/dev/null 2>&1 || { echo "python3 is required" >&2; exit 2; }
OUT="$(python3 -c 'import os,sys; print(os.path.abspath(os.path.expanduser(sys.argv[1])))' "$OUT")"
[[ "$OUT" == *.app && ! -L "$OUT" ]] || { echo "Refusing non-app or symlink output: $OUT" >&2; exit 2; }
# Directory-aware shell mv can treat a raced destination as a container. Use
# the platform's exclusive rename syscall, and validate the owned source inode.
path_token() {
  python3 - "$1" <<'PYTOKEN'
import os, sys
try:
    info = os.lstat(sys.argv[1])
    print(f"{info.st_dev}:{info.st_ino}")
except OSError:
    raise SystemExit(1)
PYTOKEN
}
exclusive_rename() {
  python3 - "$1" "$2" "${3:-}" <<'PYRENAME'
import ctypes, os, sys
source, destination, expected = sys.argv[1:]
info = os.lstat(source)
if info.st_uid != os.getuid() or (expected and expected != f"{info.st_dev}:{info.st_ino}"):
    raise SystemExit(f"Refusing changed or unowned rename source: {source}")
libc = ctypes.CDLL(None, use_errno=True)
if sys.platform == "darwin":
    operation = libc.renamex_np
    operation.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    result = operation(os.fsencode(source), os.fsencode(destination), 0x00000004) # RENAME_EXCL
elif sys.platform.startswith("linux") and hasattr(libc, "renameat2"):
    operation = libc.renameat2
    operation.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    result = operation(-100, os.fsencode(source), -100, os.fsencode(destination), 1) # RENAME_NOREPLACE
else:
    raise SystemExit("Platform lacks an atomic exclusive rename; destination left unchanged")
if result != 0:
    error = ctypes.get_errno()
    raise SystemExit(f"Refusing rename {source} -> {destination}: {os.strerror(error)}")
PYRENAME
}

# Every existing parent must be a real directory owned by this user or root.
python3 - "$(dirname "$OUT")" <<'PYPARENTS'
import os, pathlib, stat, sys
for path in sys.argv[1:]:
    current = pathlib.Path("/")
    for component in pathlib.Path(path).parts[1:]:
        current = current / component
        if not os.path.lexists(current):
            break
        info = os.lstat(current)
        if not stat.S_ISDIR(info.st_mode) or info.st_uid not in (0, os.getuid()):
            raise SystemExit(f"Refusing symlink, non-directory or unowned install ancestor: {current}")
    if os.path.lexists(path) and os.lstat(path).st_uid != os.getuid():
        raise SystemExit(f"Refusing unowned installation root: {path}")
PYPARENTS
# Resolve existing parents as well, so an alias/symlink cannot disguise a daily
# app path as a preview. Preview never replaces any existing destination.
if [[ "$INSTALL" == 0 ]]; then
  [[ "$EXPLICIT_OUT" == 1 && ! -e "$OUT" ]] || { echo "--no-install requires a fresh explicit --out PATH.app" >&2; exit 2; }
  python3 - "$OUT" "$HOME" <<'PY'
import os, sys
output, home = sys.argv[1:]
protected = (os.path.join(home, "Applications", "Khuluma.app"), "/Applications/Khuluma.app")
if os.path.realpath(output) in {os.path.realpath(path) for path in protected}:
    raise SystemExit("preview output must be separate from the daily app")
PY
fi
[[ "$IDENTITY" != - && "$IDENTITY" != "Lowkey Local Code Signing" ]] || { echo "Select the new Khuluma signing identity; the legacy certificate is retained for rollback." >&2; exit 2; }
if [[ "$AD_HOC" == 1 ]]; then
  IDENTITY="ad-hoc, test build only"
  IDENTITY_HASH=-
else
# find-identity requires a usable private key, unlike find-certificate. Signing
# fails closed; ad-hoc output cannot silently become an accepted installation.
identity_listing="$(security find-identity -p codesigning "$KEYCHAIN")"
# A self-signed local identity need not be a globally trusted root. Select one
# exact private-key identity, then let actual signing/strict verification prove
# usability; never broaden TLS trust or fall back to ad-hoc output.
IDENTITY_HASH="$(printf '%s\n' "$identity_listing" | python3 -c '
import re, sys
requested = sys.argv[1]
found = {}
for line in sys.stdin:
    match = re.match(r"\s*\d+\)\s+([0-9A-Fa-f]{40})\s+\"([^\"]+)\"", line)
    if not match:
        continue
    digest, name = match.groups()
    if name == requested or digest.casefold() == requested.casefold():
        if name == "Lowkey Local Code Signing":
            raise SystemExit("The legacy shared certificate cannot complete the Khuluma identity transition")
        found[digest.upper()] = name
if len(found) != 1:
    raise SystemExit("Signing identity missing or ambiguous; see tools/make-signing-identity.sh")
print(next(iter(found)))
' "$IDENTITY")" || exit 2
fi

bundle_executable() { plutil -extract CFBundleExecutable raw -o - "$1/Contents/Info.plist"; }
verify_existing_bundle() {
  local bundle="$1" existing_id executable
  [[ -d "$bundle" && ! -L "$bundle" ]] || return 1
  existing_id="$(plutil -extract CFBundleIdentifier raw -o - "$bundle/Contents/Info.plist" 2>/dev/null || true)"
  executable="$(bundle_executable "$bundle" 2>/dev/null || true)"
  [[ "$existing_id" == "$BUNDLE_ID" && "$executable" == Khuluma ]] || return 1
  [[ -x "$bundle/Contents/MacOS/$executable" ]] || return 1
  codesign --verify --strict "$bundle"
}
initial_output_token=""
if [[ -e "$OUT" ]]; then
  verify_existing_bundle "$OUT" || { echo "Refusing unrelated or unverifiable bundle: $OUT" >&2; exit 2; }
  initial_output_token="$(path_token "$OUT")"
fi
# Everything in the bundle comes from one snapshot of the source, so a commit
# landing mid-build can't mix SHAs. A clean tree builds `git archive` of HEAD;
# a dirty one is refused unless --allow-dirty, which copies the working tree
# once. The commit (plus -dirty) is stamped as KhulumaGitCommit.
commit="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" || { echo "Not a git checkout: $ROOT" >&2; exit 2; }
dirty=0
[[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=normal 2>/dev/null)" ]] || dirty=1
if [[ "$dirty" == 1 && "$ALLOW_DIRTY" != 1 ]]; then
  echo "Working tree has uncommitted changes; commit them or pass --allow-dirty" >&2
  exit 2
fi
git_commit="$commit"
[[ "$dirty" == 1 ]] && git_commit="$commit-dirty"
stage_root="$(mktemp -d "${KHULUMA_TMPDIR:-${TMPDIR:-/tmp}}/khuluma-app-build.XXXXXX")"
chmod 700 "$stage_root"
echo "Build workspace: $stage_root"
SRC="$stage_root/source"
mkdir -p "$SRC"
if [[ "$dirty" == 1 ]]; then
  # Tracked and untracked (not ignored) files as they are now.
  (cd "$ROOT" && git ls-files -z --cached --others --exclude-standard -- native assets \
    | while IFS= read -r -d '' file; do [[ -e "$file" ]] && printf '%s\0' "$file"; done \
    | rsync -a --from0 --files-from=- ./ "$SRC/")
else
  git -C "$ROOT" archive "$commit" native assets | tar -x -C "$SRC"
fi
PKG="$SRC/native"
for var in APP_ICON APP_CATALOG MENU_ICON RECORDING_ICON FINISHING_ICON EMBLEM_RECORDING_ICON \
  EMBLEM_FINISHING_ICON EMBLEM_FRAME_ICON EMBLEM_ROTOR_ICON; do
  printf -v "$var" '%s' "$SRC${!var#"$ROOT"}"
  [[ -s "${!var}" ]] || { echo "Required icon resource missing from the snapshot: ${!var}" >&2; exit 2; }
done
version="$(tr -d '[:space:]' < "$SRC/native/VERSION" 2>/dev/null || true)"
[[ -n "$version" ]] || { echo "Could not read native/VERSION" >&2; exit 2; }
build_number="$(git -C "$ROOT" rev-list --count "$commit" 2>/dev/null || echo 1)"
stage="$stage_root/Khuluma.app"
echo "Building Khuluma $version ($build_number, $git_commit)…"
# An isolated scratch path prevents a preview from changing the source build
# cache or using an unrelated cached binary. The workspace remains inspectable.
# One invocation builds every product from the snapshot: the app, its daemon
# (Contents/Helpers/khulumad, slice D) and `khuluma transcribe`
# (Contents/Helpers/khuluma, slice F; the product is khuluma-cli because
# `khuluma` collides with `Khuluma` on this disk).
swift build --package-path "$PKG" --scratch-path "$stage_root/swift-build" --jobs 1 -c release
binary="$stage_root/swift-build/release/Khuluma"
daemon_binary="$stage_root/swift-build/release/khulumad"
helper_binary="$stage_root/swift-build/release/khuluma-cli"
[[ -x "$binary" ]] || { echo "Build did not produce $binary" >&2; exit 1; }
[[ -x "$daemon_binary" ]] || { echo "Build did not produce $daemon_binary" >&2; exit 1; }
[[ -x "$helper_binary" ]] || { echo "Build did not produce $helper_binary" >&2; exit 1; }
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources" "$stage/Contents/Helpers"
cp "$daemon_binary" "$stage/Contents/Helpers/khulumad"
cp "$helper_binary" "$stage/Contents/Helpers/khuluma"
cp "$binary" "$stage/Contents/MacOS/Khuluma"
cp "$SRC/assets/FluidAudio-LICENSE.txt" "$stage/Contents/Resources/"
cp "$APP_ICON" "$stage/Contents/Resources/Khuluma.icns"
cp "$APP_CATALOG" "$stage/Contents/Resources/Assets.car"
cp "$MENU_ICON" "$stage/Contents/Resources/KhulumaMenuTemplate.pdf"
cp "$RECORDING_ICON" "$stage/Contents/Resources/KhulumaRecordingTemplate.pdf"
cp "$FINISHING_ICON" "$stage/Contents/Resources/KhulumaFinishingTemplate.pdf"
cp "$EMBLEM_RECORDING_ICON" "$stage/Contents/Resources/KhulumaEmblemRecordingTemplate.pdf"
cp "$EMBLEM_FINISHING_ICON" "$stage/Contents/Resources/KhulumaEmblemFinishingTemplate.pdf"
cp "$EMBLEM_FRAME_ICON" "$stage/Contents/Resources/KhulumaEmblemFrameTemplate.pdf"
cp "$EMBLEM_ROTOR_ICON" "$stage/Contents/Resources/KhulumaEmblemRotorTemplate.pdf"
# Default sounds ship in the app (Resources/sounds/<event>.wav).
mkdir -p "$stage/Contents/Resources/sounds"
cp "$SRC"/assets/sounds/khuluma/*.wav "$stage/Contents/Resources/sounds/"
python3 - "$stage/Contents/Info.plist" "$BUNDLE_ID" "$version" "$build_number" "$git_commit" <<'PY'
import plistlib, sys
path, identifier, version, build, commit = sys.argv[1:]
with open(path, "wb") as handle:
    plistlib.dump({"CFBundleIdentifier": identifier, "CFBundleName": "Khuluma", "CFBundleDisplayName": "Khuluma", "CFBundleExecutable": "Khuluma", "CFBundleIconFile": "Khuluma.icns", "CFBundleIconName": "AppIcon", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "CFBundleVersion": build, "KhulumaGitCommit": commit, "CFBundleInfoDictionaryVersion": "6.0", "LSMinimumSystemVersion": "14.0", "LSUIElement": True, "NSHighResolutionCapable": True, "NSMicrophoneUsageDescription": "Khuluma records your voice while dictation is active. Parakeet transcribes on this Mac; audio is sent to ElevenLabs only when you choose Scribe.",
        # Finder actions share a handler and carry an explicit destination.
        "NSServices": [{
            "NSMenuItem": {"default": title},
            "NSMessage": "transcribeFiles",
            "NSUserData": destination,
            "NSPortName": "Khuluma",
            "NSIconName": "NSActionTemplate",
            "NSRequiredContext": {"NSApplicationIdentifier": "com.apple.finder"},
            "NSSendFileTypes": ["public.audio", "public.movie"],
        } for title, destination in [
            ("Transcribe with Local", "local"),
            ("Transcribe with Cloud", "cloud"),
        ]]}, handle)
PY
plutil -lint "$stage/Contents/Info.plist" >/dev/null
# Nested code first: the helper is signed before the app seals it. No
# entitlements: the daemon reads files and serves a socket, nothing more.
codesign --force --options runtime --timestamp=none --keychain "$KEYCHAIN" \
  --sign "$IDENTITY_HASH" "$stage/Contents/Helpers/khulumad"
codesign --force --options runtime --timestamp=none --keychain "$KEYCHAIN" \
  --sign "$IDENTITY_HASH" "$stage/Contents/Helpers/khuluma"
codesign --force --options runtime --timestamp=none --keychain "$KEYCHAIN" \
  --entitlements "$PKG/App/Khuluma.entitlements" --sign "$IDENTITY_HASH" "$stage"
codesign --verify --strict "$stage"
signature_details="$(codesign -dvv "$stage" 2>&1)"
[[ "$signature_details" != *"Authority=Lowkey Local Code Signing"* ]] || { echo "Legacy signer cannot complete the Khuluma identity transition" >&2; exit 2; }
echo "Signed with: $IDENTITY ($IDENTITY_HASH)"

was_running=0
quit_requested=0
# The lifecycle capture below disarms this trap and re-arms it afterwards; keep
# the command in one place so the two stay identical.
restore_err_trap='restore_bundle $?'
quit_running() {
  local bundle="$1" exe output status=0
  exe="$(cd "$(dirname "$bundle")" && pwd -P)/$(basename "$bundle")/Contents/MacOS/$(bundle_executable "$bundle")"
  # Always use the supported lifecycle API. A failed process-list probe must
  # never be mistaken for an idle app. Quit lets the app durably recover takes.
  # The snippet reports its state on stdout as it advances, so a quit request is
  # still known after a later abort (the app is already down by then).
  # Its status is handled here, so the ERR trap is disarmed for the capture:
  # errtrace would otherwise run the restore inside the capture subshell, with
  # the quit request not yet recorded, and the abort path could then act twice.
  trap - ERR
  output="$(swift - "$bundle" "$exe" <<'SWIFTQUIT'
import AppKit
let bundle = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let executable = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
guard let identifier = Bundle(url: bundle)?.bundleIdentifier else {
  fputs("Cannot establish existing app identity; destination left unchanged\n", stderr)
  exit(1)
}
let atBundle = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == bundle }
guard atBundle.allSatisfy({ $0.executableURL?.standardizedFileURL == executable && $0.bundleIdentifier == identifier }) else {
  fputs("Running app identity mismatch; destination left unchanged\n", stderr)
  exit(1)
}
guard !atBundle.isEmpty else {
  print("state=idle")
  fflush(stdout)
  exit(0)
}
// Report the running app before quitting, so the shell learns a quit was
// requested even when a later step aborts and has to relaunch the previous app.
print("state=running")
fflush(stdout)
// Pids of the applications we ask to quit. A process mid-termination can stop
// reporting its bundle path, and only a process we asked to quit may be treated
// that way: an unknown nil-path candidate still fails closed.
let quitRequestedPids = Set(atBundle.map { $0.processIdentifier })
func currentApplicationsAtBundle() -> [NSRunningApplication] {
  let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
  let unresolved = candidates.filter { $0.bundleURL == nil }
  guard unresolved.allSatisfy({ quitRequestedPids.contains($0.processIdentifier) }) else {
    fputs("Cannot establish running app path; destination left unchanged\n", stderr)
    exit(1)
  }
  let matches = candidates.filter { $0.bundleURL?.standardizedFileURL == bundle }
  guard matches.allSatisfy({ $0.executableURL?.standardizedFileURL == executable && $0.bundleIdentifier == identifier }) else {
    fputs("Running app identity mismatch; destination left unchanged\n", stderr)
    exit(1)
  }
  // A candidate we asked to quit is still quitting while its path is unresolved,
  // so it stays outstanding until it exits or the deadline expires.
  return matches + unresolved
}
for application in atBundle {
  guard application.terminate() else {
    fputs("App refused graceful termination; destination left unchanged\n", stderr)
    exit(1)
  }
  // Reported per accepted request: with several instances, one may already be
  // quitting when a later one refuses, and the abort must still relaunch.
  print("state=quit-requested")
  fflush(stdout)
}
let deadline = Date().addingTimeInterval(60)
while !currentApplicationsAtBundle().isEmpty && Date() < deadline {
  RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
guard currentApplicationsAtBundle().isEmpty else {
  fputs("App did not finish graceful termination; destination left unchanged\n", stderr)
  exit(1)
}
SWIFTQUIT
)" || status=$?
  trap "$restore_err_trap" ERR
  case "$output" in
    *"state=quit-requested"*) quit_requested=1; was_running=1 ;;
    *"state=running"*) was_running=1 ;;
  esac
  return "$status"
}

parent="$(dirname "$OUT")"
mkdir -p "$parent"
transaction="$(mktemp -d "$parent/.khuluma-app.XXXXXX")"
chmod 700 "$transaction"
ditto "$stage" "$transaction/candidate.app"
codesign --verify --strict "$transaction/candidate.app"
previous=0
installed_token="$(path_token "$transaction/candidate.app")"
restore_bundle() {
  local status="$1" current_token
  trap - ERR INT TERM
  current_token="$(path_token "$OUT" 2>/dev/null || true)"
  if [[ ! -e "$transaction/candidate.app" && "$current_token" == "$installed_token" ]]; then
    exclusive_rename "$OUT" "$transaction/failed.app" "$installed_token" || true
  fi
  if [[ -e "$transaction/previous.app" ]]; then
    exclusive_rename "$transaction/previous.app" "$OUT" || { echo "Destination preserved; restore manually: $transaction/previous.app -> $OUT" >&2; exit "$status"; }
    if [[ "$was_running" == 1 ]]; then open "$OUT" || true; fi
  elif [[ "$quit_requested" == 1 && -n "$initial_output_token" && "$(path_token "$OUT" 2>/dev/null || true)" == "$initial_output_token" ]]; then
    # The app is already quit and the verified original still occupies $OUT. A
    # live app matters more than the failed install, so relaunch it. A different
    # bundle at $OUT is unrelated and is never launched.
    echo "Quit was requested before the abort; relaunching unchanged app: $OUT" >&2
    open "$OUT" || true
  fi
  echo "App install failed; recovery workspace: $transaction" >&2
  exit "$status"
}
trap "$restore_err_trap" ERR
trap 'restore_bundle 130' INT
trap 'restore_bundle 143' TERM
# Only a bundle observed and verified before the build can be replaced. A new
# destination appearing while the build ran is unrelated and remains untouched.
current_output_token="$(path_token "$OUT" 2>/dev/null || true)"
if [[ "$current_output_token" != "$initial_output_token" ]]; then
  echo "Output changed during build; refusing replacement: $OUT" >&2
  false
fi
if [[ -n "$initial_output_token" ]]; then
  [[ "$INSTALL" == 1 ]] || { echo "Preview cannot replace an existing app" >&2; false; }
  verify_existing_bundle "$OUT"
  quit_running "$OUT"
  exclusive_rename "$OUT" "$transaction/previous.app" "$initial_output_token"
  previous=1
fi
exclusive_rename "$transaction/candidate.app" "$OUT" "$installed_token"
codesign --verify --strict "$OUT"
trap - ERR INT TERM
if [[ "$INSTALL" == 1 ]]; then
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  "$LSREGISTER" -f "$OUT" >/dev/null 2>&1 || true
  mdimport "$OUT" >/dev/null 2>&1 || true
  if [[ "$was_running" == 1 ]]; then open "$OUT"; fi
  echo "Installed: $OUT"
else
  echo "Preview ready: $OUT (no app launch or service registration)"
fi
if [[ "$previous" == 1 ]]; then
  echo "Previous app retained for rollback: $transaction/previous.app"
  # Keep one rollback copy. Earlier installs' copies go once this install has
  # succeeded; anything older is rebuilt from its commit. Only a directory
  # holding nothing but previous.app is removed: a recovery workspace with a
  # candidate or a failed bundle is left for a person to look at.
  for old in "$parent"/.khuluma-app.*; do
    [[ "$old" != "$transaction" && -d "$old" && ! -L "$old" && -O "$old" ]] || continue
    [[ "$(ls -A "$old")" == "previous.app" ]] || continue
    rm -rf -- "$old"
    echo "Older rollback copy removed: $old"
  done
fi
echo "To go back further: git checkout <commit> in $ROOT and run this script again (app.log's launch: line names each build's commit)."
# The release build tree (~1.2 GB) is only needed to inspect a failed build;
# after a verified success keep the source snapshot and staged bundle, not it.
# KHULUMA_KEEP_BUILD=1 keeps it too.
if [[ "${KHULUMA_KEEP_BUILD:-0}" != 1 && -d "$stage_root/swift-build" && ! -L "$stage_root/swift-build" ]]; then
  rm -rf -- "$stage_root/swift-build"
  echo "Release build tree removed (KHULUMA_KEEP_BUILD=1 keeps it)"
fi
echo "Build workspace retained: $stage_root"
