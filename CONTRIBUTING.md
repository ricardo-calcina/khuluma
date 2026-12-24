# Contributing

Thanks for contributing to Khuluma. Current state is in the README's `## Status` and `## Decisions`; open product work is on the shared `vb` board (`vb tasks --label project=khuluma`).

## Scope and Direction

- Khuluma, the native macOS app in `native/`, is the product. The bash CLI was retired in 2026-11; the only command-line surface is the app's bundled `khuluma transcribe` helper (`native/Sources/khuluma-cli`).
- Keep changes minimal and production-oriented. Pure logic goes in `KhulumaCore` (no AppKit) with tests; the `Khuluma` target stays a thin shell.

## Decision details

How each part works and why, moved from `README.md` `## Decisions` on 16 Dec 2026. README keeps the short current truth; keep this in step with it: edit in place and delete what is superseded (git keeps history). Dates in brackets are when a decision was taken.

- Experimental offers two explicit, single-recording actions. Ordinary hotkeys never attach audio. **Game mode** shares reviewed, named sound cuts with an editable prompt. **Whole WAV** shares the entire take without text and bypasses transcription and sound detection. Both require a separate action to paste or send. If the target, prompt or attachments cannot be confirmed, check the draft in T3. Khuluma never retries Send automatically.
- On 2026-12-15, enabled a private set of faster local models on the daily Mac. A small predictor proposes English tokens and Cohere Nano checks them in batches. Each request starts with an empty draft. English Nano Fast loads directly from the local pack. If loading or recognition fails, Khuluma keeps the take for recovery without switching models. Standard Nano handles other languages and Auto-detect. Keep the existing pause-based live segmentation and delivery settings. Parakeet Ultra can use shorter encoders when the end is quiet. Leave v3 unchanged because its short version altered words near cutoffs. Model weights, recordings and research data stay outside Git.
- Text cleanup is local only (2026-12-13), whichever transcription provider you choose.
- Microphone capture uses an AVAudioSinkNode for small input blocks and a serial queue for conversion. Stop drains captured blocks before handing off the take. Live recognition can hold up to 60 seconds of queued and running segments. If it falls further behind, Khuluma transcribes the full recording at Stop. If conversion fails, the queue fills or the input disconnects, the captured portion is processed with Auto-send disabled. With Keep microphone ready off, the engine prepares again while stopped. The ready chime still waits for captured audio under the existing timeout policy.
- Starting app still checks the target process before each keystroke. When the starting app was already in front at recognition and remains active at delivery, skip activation and its delay. Keep the paste-to-send gap.
- Settings → Text groups Sentence undo under Voice editing and Smart cleanup under Cleanup. Each is separately optional. Sentence undo runs on the recognised words first. Smart cleanup protects literal command phrases and keeps the original correction if removing “or rather” would duplicate a phrase. Sentence undo only edits the current live dictation. A cleared take stays in History as an undelivered original, counts no usage and triggers no paste or send. File transcription and recovery stay literal with respect to these commands.
- The window opens at 600 points wide when there is no saved size and still supports 560. The sidebar keeps its collapsed state. Indicator has its own page under Appearance & Sound. Paste & send has its own page under Dictation.
- “T3 or starting app” is experimental. The app chooses the route at recording start. T3 Code uses the strict chat checks below. Other apps use Starting app, including for web inputs such as Codex questions. A failed T3 capture never switches to app activation.
- “Where I started” is an opt-in paste target. Khuluma captures the focused editor when recording starts and uses the starting app for formatting, Auto-send rules and History. It never redirects an unavailable target to the app showing the mockup. Scratchpad still collects drafts separately.
- Background submission uses the local T3 CLI with the captured environment and conversation IDs. The original editor must look empty at capture and again at delivery. A missing editor, changed route, unreadable focus or newly detected draft or attachment sends the take to History. Local thread URLs can identify a UUID or an agent-launched chat. The CLI checks thread state without fetching messages. Khuluma rechecks the original composer and local environment after that lookup before passing the prompt on stdin. These are separate calls. A thread can change state between them, and the CLI may queue a prompt or interpret it as an answer. Unconfirmed sends are never retried automatically. The app does not store conversation IDs in History.
- Scratchpad and Developer mode in Settings → Experimental and Learn from corrections in Text → Spelling and vocabulary start off. Scratchpad collects takes for the first app in a floating editor. Each original take stays in History under Scratchpad and is excluded from delivery counts. Draft edits live in memory. Paste restores the app and never sends.
- An exact “insert” command takes priority over Developer mode. Save the trigger without “insert” in Settings → Snippets. Snippet bodies and Developer mode output skip screen hints, Auto-send and correction learning. The selected transcription provider still handles the spoken audio. Expanded text can appear in History and on the clipboard.
- Learn from corrections uses Accessibility for up to 15 seconds after ordinary pastes with Auto-send off. It checks the pasted range at the end of supported text fields for a single word change. Fast edits and edits to the last word can be missed. Up to five suggestions stay in memory. Choose Add to draft in Vocabulary, then Save Changes to apply a rule.
- History → Compare shows both saved versions when they differ. Stats → Models uses original delivered takes with valid timings from recent History. Compare median recording length alongside latency. P95 appears from 20 samples per model and timing type.
- Local agent commands use the same validated stores as the app and send a reload notification without data. History content requires `--text`. The helper cannot start recording, enable uploads or change Auto-send.
- Test cases with retained fixtures now own a private directory. Passing cases remove it. Failures and older artifacts remain available.
- Window themes apply to the main window and usage popover. Menu bar icons and recording indicators keep independent settings.
- History file imports share the local Finder transcription queue. They preserve the clipboard and never upload files. Per-app formatting and Auto-send resolve against the same paste target after speech recognition.
- Cleanup (2026-12-12) uses the same rules for Parakeet and Scribe. Both kept all three deliberate repeats in a short dramatic reading. Scribe added considerably more punctuation. That sample cannot establish intent in spontaneous speech. Smart cleanup protects laughter and handles a narrow set of missed stutters.
- References (2026-11-18): it stays Ricardo's own app. Wispr Flow (the reason it exists), Superwhisper, Monologue and Hex are inspiration; borrow what suits a Mac-only app, as settings.
- Data (2026-11-05): `~/Library/Application Support/Khuluma` (settings, vocabulary, history, usage) with logs in `~/Library/Logs/Khuluma`, after a one-time copy-only import from `~/.config/khuluma` ([plan](docs/plans/archive/APP_INDEPENDENCE.md)). Usage and logs keep counts and timings, never transcript text. Stats derives local hours and optional app counts in memory from recent History without extending retention (2026-12-12).
- Settings previews use the HUD painters with simulated input. Hovering never writes the selection. The automatic calendar override stays separate from the saved style.
- Settings (2026-12-15) follows `design/settings/r2-grouped.html` with Dictation, Appearance & Sound and System groups and grouped `Surface.well` cards, `KhulumaSegments` for short choices, radio cards for dictation model, disclosed dependent rows, custom rounded pill `KhulumaDropdown` (`Button` + `NSMenu`, no system dropdown box), and an opaque floating toast (`Surface.toast`) that auto-dismisses confirmations in 2.5 s. Parakeet locally by default, Cohere 2.0 Nano optional local, Scribe v2 cloud (key in Keychain).
- Delivery: per-app auto-send rules, an opt-in restore-clipboard after pasting, and Shift at the finish key to paste without sending. Tap to start and stop stays the default; hold-to-talk is a second shortcut, off until set.
- Parakeet restarts (2026-12-14) is off by default under Settings → Text → Cleanup → Advanced cleanup. With cleanup enabled, it tidies short repeated starts and common lowercase sentence openings after ordinary cleanup for Parakeet dictation with the saved language set to English. Smart cleanup and Developer mode bypass it. Raw history and snippet matching keep their original inputs. Use Keep under Repeated words to preserve emphasis such as “really really” in the earlier cleanup pass. Deliberate repeats of a matched starter can still be removed, and a continuation may start with a capital. This applies to fresh dictation only. Retry, recovery and Transcribe again keep their existing cleanup because they lack the original Developer mode context.
- Repetition cleanup (2026-11-11): levels 0-3 keep the retired CLI's meaning and fixtures; 4 adds sentences plus single words, 5 short phrases. Word cleanup still joins doubles such as "had had".
- Tail-rescue merge (2026-11-10): `TranscriptMerge.mergeTailAnchored` only extends from a shared run of 3+ words; the old exact-suffix merge repeated the last ~25 words in 28 of 189 long takes.
- Transcribe while recording (2026-12-08): cut at pauses and transcribe finished segments on the normal whole-clip path (not FluidAudio's streaming manager) for local models (Parakeet: 12–30 s cuts, 15 s finish wait; Cohere: 18–24 s cuts, ≤34.5 s final window, 60 s finish wait). For short tails after natural pauses, Cohere first tries an 8 s minimum window with at least 4 s of overlap when that saves at least 2 s of audio. It requires five matching words through the end of the prefix and new speech. Ambiguous matches retry the normal 15 s minimum window. Forced cuts and Parakeet stay on the normal path.
- Vocabulary inside the model is parked (2026-11-10): FluidAudio CTC boosting was wrong at its default threshold and cost 0.8-3.4 s per take; evidence in tag `archive/vocab-boost-experiment`.
- Not doing: unloading the speech model when idle, trimming the 150 ms delivery gap (Electron apps need it), pausing other apps instead of muting (private API), and Hex's cross-platform, meetings, Annotate, API/SDK and TypeScript config.
- Identity (2026-10-30, parked): keep the native Mac look; the earlier Ndebele/cursed-speech Stats concepts read as non-Mac. Name: Khuluma, bundle `com.ricardo-nth.khuluma` with a dedicated local signing identity.
- Distribution (2026-11-05): a notarised .dmg from khuluma.app with Sparkle, no Homebrew cask; Mac App Store parked.
- Words on screen (2026-12-16, Settings → Experimental, off by default; on for Ricardo's daily app): `ScreenText` reads the focused window breadth-first from the focused element and its ancestors (1,500 elements, depth 40, 32K characters, 250 ms; secure fields skipped; asks Chromium/Electron apps once for `AXManualAccessibility`). `KhulumaCore/ScreenNames` keeps letters-only names that aren't `/usr/share/dict/words` words (plurals and -ed/-ing forms count as words). It respells a mid-sentence Title-case unknown word with the same Hex SoundKey (MIT port), the same first letter and 1 edit (2 for 7+ letters), unambiguously, against names seen twice or CamelCase. A heard spelling the screen also shows changes only at a 2:1 majority. Hex feeds screen terms to Parakeet/Whisper/Qwen3 only and never respells from them; Cohere Transcribe takes no vocabulary in either app, so this text pass is what reaches Cohere. Over 471 saved dictations with simulated screens, all 10 changes were right after mixed-case words were exempted (an earlier draft turned WezTerm into a misheard “Westerm”). With it on, the existing exact-letter hints read the whole window too but drop plain dictionary Title-case words.
- Hex parity round 3 (2026-12-05): the silence gate is a KhulumaCore energy check (30 ms frames, adaptive floor capped at -50 dBFS; drops a take only if it has under 150 ms of voiced audio and never peaks above -30 dBFS, or is digital silence), because FluidAudio's VAD (0.15.6 at the time) downloads a Silero/FSMN model. It never runs on takes kept for settings problems. Screen hints read only the focused window title and focused field through Accessibility when it is already allowed (0.1 s per call, 150 ms, 4,000 chars), respell only names with a CamelCase, identifier, digit or acronym shape (everyday words, contractions and ALL-CAPS UI words are skipped), and are never logged, stored or sent. Delivery pastes carry `org.nspasteboard.ConcealedType`, plus `TransientType` when the clipboard is restored; History's Copy stays unmarked. The built-in Control–Escape cancel stays alongside the custom one.
- Recording HUD (2026-12-09): edge (`bottom`/`top`/`left`/`right`, upright on side edges), style (`bars` default, `sine_wave`, `oscilloscope`, `yarn_cat`, `hearth`, `hearth_blue_core`, `hearth_blue`, `aurora`, `snow_globe`, `new_year`, `valentine`, `st_patrick`, `easter`, `halloween`, `day_of_the_dead`, `lunar_new_year`, `lunar_dragon`, `mid_autumn`), colour (`ember` default, `monochrome`), transcribing indicator (`round_face` default, `silhouette`, `word`), word casing (`title` default, `uppercase`) and elapsed-timer visibility persist under `hud` in `settings.json` with lenient decoding (missing or unknown falls back to the default). The optional `hud.holiday_themes` overlay resolves the local date at the start of each take and leaves `hud.style` intact. Layout, simulation and colour are pure KhulumaCore values (`HUDDotMatrix.layout`, `HUDOscilloscope`, `HUDYarnCat`, `HUDLandscape`, `HUDTranscribing`, `HUDBars`/`HUDBarLayout`, `HUDPaletteRamp`); SwiftUI only draws. Every live style meters `LiveLevel` at 30 Hz without publishing and drives its own `TimelineView`/`Canvas`. Yarn Cat shares the Oscilloscope's 3 pt stadium field and insets, so all upright pills are 30 pt wide (with 20.5 pt upright timer column for breathing room); elapsed timers follow `HUDPaletteRamp.timerColor` (warm ember / neutral monochrome, lower opacity); Transcribing swaps in-place inside 123×30 / 30×123 pt; Monochrome is strictly neutral (R = G = B). A posted send key or a successful direct T3 submission shows a one-second inward tick (green in Ember, silver in Monochrome) when no other take is active. Paste alone does not. Reference board lives at `design/hud/index.html`. Added 2026-12-10 (`design/hud/missing-states.html`): `sine_wave` style (`HUDSineWave`, phase integrated per step so level changes never jump the wave), transient ~1 s `Cancelled` (`hud.cancel_style`: `pulse_x` default, `wipe`, `cross_strike`, `word`) and `No Speech` (`hud.no_speech_style`: `flatline` default, `ellipsis`, `word`) states (`HUDOutcome`; a new take replaces them at once), a 5×7 padlock in the leading/top cap for locked takes on every style (`HUDLockBadge`, capsule grows 18 pt), and an error pill that stays SF Pro text with a Monochrome-aware triangle, amber for `(recording saved)` (`HUDErrorPill`).
- Cohere daemon (2026-12-14) can pair a locally prepared 224-frame decoder with one 1792-frame encoder. Both preserve the learned weights and token capacity. The original models remain available while the short encoder warms in the background. See [setup and fallback](README.md#optional-cohere-decoder-for-short-windows).
- Local ASR models (2026-12-12): Parakeet v3 is the initial choice on a fresh install. Cohere Transcribe 2.0 Nano (`q8/`, FluidAudio `5ce73147`) is opt-in local (`cohere`, `clean` mode). For Nano v3, Khuluma loads the pinned FluidAudio models and runs a sparse mel filterbank and greedy Core ML decoder with reusable buffers. If a repeated phrase masks the overlap between two long-form chunks, Khuluma only joins on an exact token boundary or matching words at the boundary, allowing capitalization differences. Recheck feature and transcript parity before upgrading FluidAudio. `khulumad` releases the active engine and flushes `AsrManager.cleanup()` before loading another so only one model sits in 8 GB RAM; `wordSpansMs == nil` degrades WPM cleanly to recording duration; Cohere skips Parakeet's 8 s tail-rescue double-pass (both dictation and file transcription) and `take:` lines log `model=`. History entries record the same canonical `model` string (omitted when nil, archived in `versions` on `Transcribe again`) and surface a short model pill plus search/dropdown filtering in History.
- Smart cleanup (2026-12-10): opt-in, local only, off by default. `KhulumaCore/CleanupV3` is a Swift port of Hex's MIT CleanupTaggerV3.1 runtime (anomalyco/hex `dev` @ 25604a4d) running the Apache-2.0 `HexCleanupTagger-3-macos.zip` (INT8 Core ML, 15-state Span-CRF), downloaded on demand into `~/Library/Application Support/Khuluma/models/cleanup-v3/` and installed only after size and SHA-256 (`7fe0c6d2…c1f603`) match. Inference is `.cpuOnly` off the main thread with a hard 350 ms warm / 1 s cold deadline, fails open to the untagged text, and the model unloads when idle or when the setting goes off. It runs after the first pass (History `raw` unchanged) and before `VocabCorrector` and British spelling, with vocabulary brands and words as protected terms, `<asr:parakeet>` for Parakeet and `<asr:qwen3>` for Cohere and Scribe; spoken `new line` / `new paragraph` phrases join the protected terms while spoken formatting is on, so `SpokenFormatting` and `SpokenTimeFormatting` stay the only formatters. In Khuluma the tagger only deletes (with its punctuation and case edits): its ITN, clock, spoken-dot and vocabulary-join rewrites are off, after the evaluation showed `dot matrix` becoming `.matrix` and `1200` becoming `12:00`, and `CleanupCaseRepair` restores sentence capitals around deletions. `TextPipeline.process` without a tagger is byte-identical, so the CLI parity fixtures stand.
- Smart cleanup safeguards (2026-12-12) preserve “like” in phrases such as “I do like that” and keep the correction in “not Tuesday, sorry, Wednesday” when deleting it would leave “not Wednesday”. Ambiguous corrections stay visible so the speaker can resolve them.
- Spoken-time normalization (2026-12-08): `SpokenTimeFormatting` in `KhulumaCore` normalizes only meridiem-anchored times (`a.m.`/`p.m.`/`am`/`pm`) in `CleanupOutcome.formatted` after `SpokenFormatting` when cleanup or spoken formatting is enabled, leaving bare numbers, `raw`, and `TextPipeline.process` CLI parity fixtures untouched.

## Where work runs

| Where | What runs there |
|---|---|
| Amp orb (Linux) | Editing, git, the `vb` board, `./tests/ci.sh`, `python3 -B -m unittest discover -s labs`, and `uv run tests/test_prompt_nano_training.py`, which fetches its own pinned packages. No Swift: the package needs macOS frameworks. |
| Mac satellite | The Swift suite, UI snapshots, ad-hoc test builds, and the app with private data. File transcription works too. |
| Ricardo's MacBook Air | Signed installs, and checks that need his microphone, Accessibility permission, private speech models or Neural Engine. |

**On a satellite** the default image has everything; install no packages. The mirrored copy arrives without `.git`, which `test-affected.sh` and the build script both need, so add it once per satellite. Your orb changes then show up as working-tree changes against `main`:

```bash
git init -q . && git remote add origin https://github.com/ricardo-calcina/khuluma.git
git fetch -q origin main && git reset -q origin/main
tools/test-affected.sh           # add --full for the whole suite (about 80 s from cold)
```

To build and open a test app (about 2 minutes):

```bash
tools/build-khuluma-app.sh --no-install --ad-hoc --allow-dirty --out ~/kh/Khuluma.app
mkdir -m 700 ~/kh/run ~/kh/run/support ~/kh/run/logs
open -n --env KHULUMA_SUPPORT_DIR="$HOME/kh/run/support" --env KHULUMA_LOG_DIR="$HOME/kh/run/logs" \
  --env KHULUMA_DEFAULTS_SUITE=com.ricardo-nth.khuluma.satellite ~/kh/Khuluma.app
```

Answer the microphone prompt, then run `open ~/kh/Khuluma.app` to show the window. Use a path under your home folder, because the script refuses `/tmp`, which is a symlink on macOS. `--out` must not exist yet.

`--ad-hoc` skips the certificate and only works with `--no-install`. An installed app always needs the certificate, which stays on the Air; never copy it or its key to a satellite. Don't use a satellite for transcription speed figures: it has no Neural Engine, and tests that need the private or Nano models skip there. Stop the satellite when you finish.

## Development Setup

On your own Mac:

```bash
git clone https://github.com/ricardo-calcina/khuluma.git
cd khuluma
tools/test-affected.sh --full    # full Swift suite
tools/make-signing-identity.sh   # once
tools/build-khuluma-app.sh       # build, sign and install ~/Applications/Khuluma.app
```

## Work tracking

Pick work from the shared `vb` board (`vb tasks --label project=khuluma`) and complete the task when the change is pushed; decisions that outlive the task go in the README's `## Decisions`, and public release notes belong in `CHANGELOG.md`. Routine work does not require a separate spec, PRD or issue. The old rename roadmap is retained as historical context in `docs/archive/KHULUMA_RENAME_ROADMAP.md`.

## Branching and PRs

- Create feature branches from `main`.
- Keep one coherent task per branch.
- Include rationale and risk in the PR description.
- Name the affected areas: `app`, `daemon`, `transcribe`, `tools`.
- Note removals and user-visible changes in `CHANGELOG.md`.

## Validation Requirements

Run the checks your change affects, not the whole suite. Do that with `tools/test-affected.sh`, the default for every agent and contributor. It needs macOS, so from an orb run it on a satellite:

```bash
tools/test-affected.sh --plan                     # what it would run, and why
tools/test-affected.sh                            # run it: commits not on origin/main + working tree
tools/test-affected.sh --paths <your files...>    # only these paths (use this in the Air's shared checkout)
tools/test-affected.sh --base <ref>               # diff against another ref
```

It prints each changed file, what it chose for it and why, then each step's time. What runs for what:

| Change | Checks |
|---|---|
| Docs (`*.md`, `docs/`, `LICENSE`) | nothing |
| App UI (`native/Sources/Khuluma/**`) | debug build of the app, then the UI snapshot render into `native/.build/khuluma-snapshots` (no unit tests: no test target imports the app) |
| `KhulumaCore` | the test suites that use the changed types, found from source: declared names, every Core file that uses them, the tests that use any of those. Nothing found means all of `KhulumaCoreTests`. `KhulumaCore/Stats` changes also get the snapshot render |
| `KhulumaDaemonKit`, `khulumad` | `KhulumaDaemonKitTests`, the Core tests that use the daemon (including the bundled-daemon integration test) |
| `KhulumaProtocol` (the daemon's wire types) | all of both test targets and every product |
| `khuluma-cli`, `KhulumaCLIKit` | their builds and the file-transcription tests |
| `khuluma-live-sim` (dev-only) | its build |
| Test files | the suites in them; a shared helper runs the tests that use it |
| `tests/fixtures/` (frozen golden files) | the Swift suites that read them |
| `tests/*.py`, `tools/` | that test file, or a syntax check and its own tests |
| `Package.swift`, `Package.resolved`, anything it can't place | the full suite |

It fails safe: anything it can't place widens the set, never empties it. `OVERRIDES` at the top of `tools/test_affected.py` holds the links it can't derive (for example a test that reads repo files by path). Add one there when you find another. Swift steps build into the shared `native/.build` with half the cores, at low priority (`nice`, `taskpolicy -c utility`) and a 20-minute hard timeout that stops the whole process group, so the Mac stays usable. The snapshot render runs the just-built app with private support, log and defaults overrides under `native/.build`, so it never touches the daily app's data; the previous render moves to `native/.build/khuluma-snapshots.prev` for comparison. `--snapshot` adds the render to any run, `--no-snapshot` skips it and `--jobs N` (or `KHULUMA_JOBS`) sets the parallelism.

**The full suite** is CI's job: `.github/workflows/swift.yml` runs it on every push to `main`. Run it yourself (`tools/test-affected.sh --full`, on a satellite when you have one) only for `Package.swift` or cross-cutting changes, or before an install when CI isn't available. Compiling is most of the cost: the whole Swift test run takes about 10 s, while `swift build --build-tests` takes a minute or more. So the big saving comes from UI and docs changes, which skip building the tests.

**On the Air: one checkout, one `.build`.** Work in the main checkout and share `native/.build` (~1.4 GB); SwiftPM waits if another session is building. A git worktree needs its own `.build`, so use one only when two sessions must edit the same files (README, `## Decisions`).

Running Swift by hand: build first with `swift build --build-tests`, then `swift test --skip-build`, which avoids "TestingMacros not found". With the Command Line Tools toolchain, add `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` to both.

**Cleanup changes** must keep `CleanupParityTests` passing: `tests/fixtures/cleanup/expected.json` is frozen output of the retired bash cleanup, and the Swift pipeline must still match it byte for byte. Change a fixture only for a deliberate behaviour change, and say so in the commit.

**Repo tool checks:** `./tests/ci.sh` syntax-checks `tools/*.sh` and runs `tests/test_app_build_helpers.py` and `tests/test_test_affected.py`; `.github/workflows/ci.yml` runs it on every push.

**Runtime changes** need a real-use check on the Air when installing or restarting the daily app is authorized. These commands change the installed app; they are not required for every task or documentation edit:

```bash
tools/build-khuluma-app.sh      # waits for a take in progress, then relaunches Khuluma
tools/khuluma-report.sh         # after a few real takes
```

For an accelerated synthetic check of live segmentation and crash recovery, run the following command. It checks 10 and 30 minutes of audio, replaces speech recognition with segment checksums and verifies the recovered WAV sample by sample.

```bash
KHULUMA_LONG_TESTS=1 tools/test-affected.sh --paths native/Tests/KhulumaCoreTests/LongDictationTests.swift
```

## Release Policy

- `main` is stable/releasable.
- Do not ship personal machine-specific config defaults.

## Security and Privacy

- Never commit API keys, tokens, or private credentials.
- Keep defaults portable; the app writes its own defaults on first run.
- Do not hardcode user-specific paths or local secrets.
- Logs, usage and stats never record dictated text. Transcripts live in history, and briefly in Khuluma's pending spool until history has them.
