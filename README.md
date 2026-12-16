# Khuluma

Dictation for macOS. Press a key, speak, and the text is pasted into the app in front of you. Parakeet (Swift/CoreML) transcribes locally by default. You can explicitly choose ElevenLabs Scribe v2 in Settings; that sends audio to ElevenLabs and uses your API credits. Text cleanup always runs on this Mac.

**Khuluma** means "speak" in isiNdebele and isiZulu. What is built, installed and still open is in [Status](#status) below; open work lives on the shared `vb` board, not in this repo. The [archived identity-rename outcome](docs/plans/archive/KHULUMA_IDENTITY_RENAME.md) records the transition from the earlier Tmux Whisper/Lowkey identities. Everything is one Swift package in `native/`:

- **Khuluma** (`native/Sources/Khuluma`): the menu-bar app you dictate with. It owns the hotkey, the microphone, the sounds, cleanup, delivery (paste, optionally send), History, Vocabulary, Stats and Settings, and keeps its data in `~/Library/Application Support/Khuluma`.
- **`khulumad`**: the local Parakeet daemon that keeps the model loaded. The app bundles it and supervises it.
- **`khuluma`** (`native/Sources/khuluma-cli`): the bundled helper for local file transcription, diagnostics, history, stats and selected settings and vocabulary changes.

The bash `khuluma` CLI, `install.sh` and the Homebrew formula were retired in 2026-11; before that, the tmux pane flow, CLI recording, LLM post-processing, the Raycast scripts and the SwiftBar plugin (see `CHANGELOG.md`).

## Status

- Signed build 701 from `c0543eb` is running locally as of 16 December 2026. Settings → Labs is now **Experimental**, and its new **Words on screen** is on in the daily app (`screenWords` in the app defaults). It reads the window you dictate into and respells names heard a letter off (Telnix → Telnyx). Vocabulary also gained Telnyx and Twilio as brands. Settings from build 697 are unchanged: grouped pages, the Terracotta outer glow, Nano Fast and Parakeet Ultra.
- Settings verification covered 75 tests, light and dark renders, the installed Indicator page and 14 helper searches. The saved settings checksum stayed unchanged. Holiday preferences are tracked in #4255.
- The live daemon previously reproduced the isolated synthetic transcript in 42 ms. All 63 pack hashes matched. Isolated checks covered a missing verifier, a prediction error, recovery, Auto-detect, switching to Ultra and back, and a daemon restart. The smaller packs use 565 MB for Nano Fast and 645 MB for Ultra in unique APFS file data.
- Experimental delivery tests used a private clipboard and a simulated T3 composer. The microphone, Accessibility permissions, attachment upload and file-only Send in a real T3 conversation still need hands-on checks.
- For rollback, build 697 (`a94f62f`) is the signed `previous.app` under `~/Applications/.khuluma-app.*/`. A verified ZIP of build 665 is in the private December 15 handoff. Turning off **Settings → Transcription → Faster local models** restores the standard models. Keep Nano’s original `q8` files for standard Nano, multilingual dictation and the file helper.
- Private Drive links, SHA-256 values and restoration notes are in `handoff/prompt-lab/December 15/Archive verification.txt`. All 157 protected model files matched after cleanup. User recordings, potentially shared Parakeet files and ten replay clips of uncertain origin remain local.
- On 15 December, 34.07 GB of trials, preview apps and disposable copies went to Trash. No permanent space recovery was confirmed. The cleanup tool skipped the remaining 6.68 GB Swift build cache because another session was active in the parent directory. `Cleanup audit.txt` and `Daily app.txt` in the same private handoff record the measurements and verification limits.
- Pick up: installed locally · next: Ricardo dictates in T3 Code with a brand name on screen and checks `hints: … near=` in app.log (#4326), then tries Game mode (#4114) and Whole WAV (#4116) · branch: main.
- Other work remains on `vb tasks proj/khuluma`, including experimental target routing (#2893). Ricardo’s checks are on `proj/waiting-on-ricardo` with the `project=khuluma` label. Further model training, optimisation and permanent mode design are deferred.

## Decisions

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

Kept current; the day each was taken is in brackets.

- Priorities: local, fast dictation and never losing a take.
- Khuluma is the native macOS app only. The bash CLI, its formula and tap, tmux capture, Raycast and SwiftBar were retired in 2026-11 ([archived plan](docs/plans/archive/CLI_SUNSET.md)); git is the record, so no compatibility shims return.
- References (2026-11-18): it stays Ricardo's own app. Wispr Flow (the reason it exists), Superwhisper, Monologue and Hex are inspiration; borrow what suits a Mac-only app, as settings.
- Data (2026-11-05): `~/Library/Application Support/Khuluma` (settings, vocabulary, history, usage) with logs in `~/Library/Logs/Khuluma`, after a one-time copy-only import from `~/.config/khuluma` ([plan](docs/plans/APP_INDEPENDENCE.md)). Usage and logs keep counts and timings, never transcript text. Stats derives local hours and optional app counts in memory from recent History without extending retention (2026-12-12).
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
- Checks (2026-11-06): run only what a change affects through `tools/test-affected.sh`; the full Swift suite is CI's job. Work in the main checkout with its shared `native/.build`; a worktree only when two sessions must edit the same files.
- Distribution (2026-11-05): a notarised .dmg from khuluma.app with Sparkle, no Homebrew cask; Mac App Store parked.
- Words on screen (2026-12-16, Settings → Experimental, off by default; on for Ricardo's daily app): `ScreenText` reads the focused window breadth-first from the focused element and its ancestors (1,500 elements, depth 40, 32K characters, 250 ms; secure fields skipped; asks Chromium/Electron apps once for `AXManualAccessibility`). `KhulumaCore/ScreenNames` keeps letters-only names that aren't `/usr/share/dict/words` words (plurals and -ed/-ing forms count as words). It respells a mid-sentence Title-case unknown word with the same Hex SoundKey (MIT port), the same first letter and 1 edit (2 for 7+ letters), unambiguously, against names seen twice or CamelCase. A heard spelling the screen also shows changes only at a 2:1 majority. Hex feeds screen terms to Parakeet/Whisper/Qwen3 only and never respells from them; Cohere Transcribe takes no vocabulary in either app, so this text pass is what reaches Cohere. Over 471 saved dictations with simulated screens, all 10 changes were right after mixed-case words were exempted (an earlier draft turned WezTerm into a misheard “Westerm”). With it on, the existing exact-letter hints read the whole window too but drop plain dictionary Title-case words.
- Hex parity round 3 (2026-12-05): the silence gate is a KhulumaCore energy check (30 ms frames, adaptive floor capped at -50 dBFS; drops a take only if it has under 150 ms of voiced audio and never peaks above -30 dBFS, or is digital silence), because FluidAudio 0.15.6's VAD downloads a Silero/FSMN model. It never runs on takes kept for settings problems. Screen hints read only the focused window title and focused field through Accessibility when it is already allowed (0.1 s per call, 150 ms, 4,000 chars), respell only names with a CamelCase, identifier, digit or acronym shape (everyday words, contractions and ALL-CAPS UI words are skipped), and are never logged, stored or sent. Delivery pastes carry `org.nspasteboard.ConcealedType`, plus `TransientType` when the clipboard is restored; History's Copy stays unmarked. The built-in Control–Escape cancel stays alongside the custom one.
- Recording HUD (2026-12-09): edge (`bottom`/`top`/`left`/`right`, upright on side edges), style (`bars` default, `sine_wave`, `oscilloscope`, `yarn_cat`, `hearth`, `hearth_blue_core`, `hearth_blue`, `aurora`, `snow_globe`, `new_year`, `valentine`, `st_patrick`, `easter`, `halloween`, `day_of_the_dead`, `lunar_new_year`, `lunar_dragon`, `mid_autumn`), colour (`ember` default, `monochrome`), transcribing indicator (`round_face` default, `silhouette`, `word`), word casing (`title` default, `uppercase`) and elapsed-timer visibility persist under `hud` in `settings.json` with lenient decoding (missing or unknown falls back to the default). The optional `hud.holiday_themes` overlay resolves the local date at the start of each take and leaves `hud.style` intact. Layout, simulation and colour are pure KhulumaCore values (`HUDDotMatrix.layout`, `HUDOscilloscope`, `HUDYarnCat`, `HUDLandscape`, `HUDTranscribing`, `HUDBars`/`HUDBarLayout`, `HUDPaletteRamp`); SwiftUI only draws. Every live style meters `LiveLevel` at 30 Hz without publishing and drives its own `TimelineView`/`Canvas`. Yarn Cat shares the Oscilloscope's 3 pt stadium field and insets, so all upright pills are 30 pt wide (with 20.5 pt upright timer column for breathing room); elapsed timers follow `HUDPaletteRamp.timerColor` (warm ember / neutral monochrome, lower opacity); Transcribing swaps in-place inside 123×30 / 30×123 pt; Monochrome is strictly neutral (R = G = B). A posted send key or a successful direct T3 submission shows a one-second inward tick (green in Ember, silver in Monochrome) when no other take is active. Paste alone does not. Reference board lives at `design/hud/index.html`. Added 2026-12-10 (`design/hud/missing-states.html`): `sine_wave` style (`HUDSineWave`, phase integrated per step so level changes never jump the wave), transient ~1 s `Cancelled` (`hud.cancel_style`: `pulse_x` default, `wipe`, `cross_strike`, `word`) and `No Speech` (`hud.no_speech_style`: `flatline` default, `ellipsis`, `word`) states (`HUDOutcome`; a new take replaces them at once), a 5×7 padlock in the leading/top cap for locked takes on every style (`HUDLockBadge`, capsule grows 18 pt), and an error pill that stays SF Pro text with a Monochrome-aware triangle, amber for `(recording saved)` (`HUDErrorPill`).
- Cohere daemon (2026-12-14) can pair a locally prepared 224-frame decoder with one 1792-frame encoder. Both preserve the learned weights and token capacity. The original models remain available while the short encoder warms in the background. See [setup and fallback](#optional-cohere-decoder-for-short-windows).
- Local ASR models (2026-12-12): Parakeet v3 is the initial choice on a fresh install. Cohere Transcribe 2.0 Nano (`q8/`, FluidAudio `5ce73147`) is opt-in local (`cohere`, `clean` mode). For Nano v3, Khuluma loads the pinned FluidAudio models and runs a sparse mel filterbank and greedy Core ML decoder with reusable buffers. If a repeated phrase masks the overlap between two long-form chunks, Khuluma only joins on an exact token boundary or matching words at the boundary, allowing capitalization differences. Recheck feature and transcript parity before upgrading FluidAudio. `khulumad` releases the active engine and flushes `AsrManager.cleanup()` before loading another so only one model sits in 8 GB RAM; `wordSpansMs == nil` degrades WPM cleanly to recording duration; Cohere skips Parakeet's 8 s tail-rescue double-pass (both dictation and file transcription) and `take:` lines log `model=`. History entries record the same canonical `model` string (omitted when nil, archived in `versions` on `Transcribe again`) and surface a short model pill plus search/dropdown filtering in History.
- Smart cleanup (2026-12-10): opt-in, local only, off by default. `KhulumaCore/CleanupV3` is a Swift port of Hex's MIT CleanupTaggerV3.1 runtime (anomalyco/hex `dev` @ 25604a4d) running the Apache-2.0 `HexCleanupTagger-3-macos.zip` (INT8 Core ML, 15-state Span-CRF), downloaded on demand into `~/Library/Application Support/Khuluma/models/cleanup-v3/` and installed only after size and SHA-256 (`7fe0c6d2…c1f603`) match. Inference is `.cpuOnly` off the main thread with a hard 350 ms warm / 1 s cold deadline, fails open to the untagged text, and the model unloads when idle or when the setting goes off. It runs after the first pass (History `raw` unchanged) and before `VocabCorrector` and British spelling, with vocabulary brands and words as protected terms, `<asr:parakeet>` for Parakeet and `<asr:qwen3>` for Cohere and Scribe; spoken `new line` / `new paragraph` phrases join the protected terms while spoken formatting is on, so `SpokenFormatting` and `SpokenTimeFormatting` stay the only formatters. In Khuluma the tagger only deletes (with its punctuation and case edits): its ITN, clock, spoken-dot and vocabulary-join rewrites are off, after the evaluation showed `dot matrix` becoming `.matrix` and `1200` becoming `12:00`, and `CleanupCaseRepair` restores sentence capitals around deletions. `TextPipeline.process` without a tagger is byte-identical, so the CLI parity fixtures stand.
- Smart cleanup safeguards (2026-12-12) preserve “like” in phrases such as “I do like that” and keep the correction in “not Tuesday, sorry, Wednesday” when deleting it would leave “not Wednesday”. Ambiguous corrections stay visible so the speaker can resolve them.
- Spoken-time normalization (2026-12-08): `SpokenTimeFormatting` in `KhulumaCore` normalizes only meridiem-anchored times (`a.m.`/`p.m.`/`am`/`pm`) in `CleanupOutcome.formatted` after `SpokenFormatting` when cleanup or spoken formatting is enabled, leaving bare numbers, `raw`, and `TextPipeline.process` CLI parity fixtures untouched.

## Requirements

- macOS 14 or later
- Xcode or the Command Line Tools (`swift`), to build the app

The Parakeet model downloads on first run into FluidAudio's shared cache (`~/Library/Application Support/FluidAudio/Models`).

## Install

Khuluma is built from a clone:

```bash
git clone https://github.com/ricardo-calcina/khuluma.git
cd khuluma
tools/make-signing-identity.sh   # once: prints how to create the dedicated signing identity in Keychain Access
tools/build-khuluma-app.sh       # build, sign and install ~/Applications/Khuluma.app
open ~/Applications/Khuluma.app
```

On first launch, allow Khuluma to use the microphone for recording and Accessibility for pasting. If either is off, open **System Settings → Privacy & Security**, select **Microphone** or **Accessibility** and enable Khuluma. Wait for the local model download to finish before your first dictation.

After pulling changes, run `tools/build-khuluma-app.sh` again. It requests a graceful quit before replacement and relaunches an app that was running. Khuluma saves queued takes and drains its work; the helper waits up to 60 seconds and refuses replacement if the app stays open. The previous bundle is kept for rollback, one copy only: `~/Applications/.khuluma-app.*/previous.app`. To go back further, check out the commit you want and run the script again; each `launch:` line in `app.log` names the build's commit.

The bundle ID is `com.ricardo-nth.khuluma`, signed with a dedicated `Khuluma Local Code Signing` identity so rebuilds keep the macOS permissions.

## Using Khuluma

Press the hotkey to start, speak after the chime, press it again to stop. Ctrl+Esc cancels a recording. The default hotkey is `ctrl+option+space`; record a new one in **Settings → Recording → Dictation shortcut**.

**Trying audio in T3 Code**

Open **Settings → Experimental → One-off recordings**. Each Record action starts one take. Close the review window to resume ordinary dictation.

- **Record Game mode…** Say “when I jump”, pause, imitate the sound and pause again. For precise boundaries, use **Mark sound** and **End sound** during recording. Choose **Stop & Review**, play and trim each cut, and check that the names and WAV tags in the prompt match. Suggestions can include speech. With cloud transcription selected or local recognition unavailable, type the prompt and add the cuts by hand.
- **Record Whole WAV…** Record speech, silence or a sound. Choose **Stop & Review** and play back the entire recording. This action creates a single WAV without a text prompt.

**Pasting can upload audio immediately, even in a draft.** Use **Paste to T3** for a draft or **Paste & Send** to request submission. Click an empty T3 Code message box in an existing conversation within 20 seconds and keep it focused. Accessibility is required. If T3 cannot confirm the attachments or enable its Send button, check the draft before taking another action. Save or copy locally if you prefer to attach files yourself.

The compact, arrowless menu panel shows words, estimated time saved and words per minute in three centered columns, for all time or today (Settings → General → Stats → Menu figures), with an optional 7-day bar strip under them. Click the menu icon again to close it. Recording, processing, warm-up and error notices appear when needed. The Auto-send switch in the footer turns sending on or off. The window icon opens the Khuluma window and the gear opens it on **Settings**. The window has four tabs in its title bar, Stats, History, Vocabulary and Settings (Command-1/2/3/4; Command-comma for Settings; Escape returns to Stats). The **History** tab lists recent dictations by day; search narrows it, and Copy puts a dictation's text back on the clipboard. Dictations are kept for the configured number of days.

**Settings** has a search field (⌘F). Try “undo”, “clipboard” or “mute”. Press Return to open the first match or Escape to clear. The sidebar groups Recording, Transcription, Text, Paste & send and Snippets under **Dictation**. **Appearance & Sound** contains Indicator, Theme and Sounds. **System** contains General, Experimental and Diagnostics. Find Keep microphone ready in Experimental. Diagnostics groups the log, configuration and reload controls with audio retention under Logging. In **General → Startup**, turn on **Show app icon in Dock** to keep Khuluma in the Dock after closing its window. By default the icon appears only while the window is open. Use Up and Down in the Settings sidebar to change pages.

Under **Settings → Transcription → Dictation model**, a new installation starts with Parakeet. **Cohere 2.0 Nano · Local** downloads on first selection and runs locally via FluidAudio in clean dictation mode across 14 languages. On a Mac with the [optional local models](#faster-local-models), switching on **Faster local models** changes the choices to Cohere Nano Fast for English and Parakeet Ultra. Selecting **ElevenLabs Scribe v2** sends dictation and saved recordings being recovered to ElevenLabs. **Label sounds** is on by default for Scribe and includes labels such as `(laughter)`. Turn it off for speech only. **Language** offers Auto-detect or a fixed language for Cohere and Scribe, with English as the default. You can save the ElevenLabs API key in the macOS Keychain on **Settings → Transcription → Cloud transcription**.

**Sentence undo** in Settings → Text → Voice editing removes the previous sentence when you say “Dictation undo.” Pause briefly before and after the command. “Make it blue. Dictation undo. Make it green.” becomes “Make it green.” Recognition must mark a sentence boundary. A comma alone does not count. The command skips quoted or ambiguous wording, paragraph breaks and sentences over 64 words. The recogniser can misplace punctuation, so check Raw or Compare in History for the original if an edit surprises you. The command never changes another take or text already pasted.

**Smart cleanup** in the same group uses a local model to recognise restarts and self-corrections in context. It may shorten “Send it to James, or rather, send it to Mary” to “Send it to Mary”. A trailing “rather” alone is not a command. To keep spoken corrections, leave Smart cleanup off and turn on Sentence undo. Recognition and ordinary filler and repeat filters can still change wording.

**Cleanup level** in Settings → Text controls local filler and repeat removal. Light removes fillers, Balanced adds repeated words, and Strong includes repeated phrases and sentences. Manual settings can show Custom. Off stops this pass. Smart cleanup has its own switch.

**Sounds:** Settings → Sounds sets a sound for each moment: recording starts, recording stops, text delivered, cancelled and a problem. Each event can use the bundled default, be silent (None), or play your own file from the sounds folder (Show in Finder opens it; Choose File… copies a file in). Play sounds turns them all off at once. If there is no Keychain key, Khuluma looks for `ELEVENLABS_API_KEY` or `ELEVEN_LABS_API_KEY` in its environment or as a literal export in supported zsh settings without executing those files.

Choose a **Window theme** in Settings → Theme. Default follows macOS. Dracula and Catppuccin Mocha are dark, and Ivory is light.

In **Settings → Paste & send → App rules**, add an app and choose Default, On or Off independently for Auto-send and Spoken formatting. For example, keep spoken formatting off globally and turn it on for your writing app to dictate “new line” and “new paragraph” there. The paste-only shortcut always wins. **Restore clipboard after pasting** puts back what you had copied once the text has pasted; the dictation stays in History.

In **History**, drop audio or video onto the file area or use **Choose Files…**. Khuluma transcribes locally, saves a new `.txt` beside each source and offers **Show in Finder**. If a name is taken it tries `-2`, `-3` and so on. This leaves the clipboard and dictation history alone.

In Finder, right-click an audio or video file and choose **Transcribe with Local** or **Transcribe with Cloud**. Local uses Cohere when selected and Parakeet otherwise. Cloud asks before uploading the selected files to ElevenLabs, uses your API credits, detects the language and includes sound labels. Either action writes a separate `.txt` beside each file and copies the transcript to the clipboard. The bundled file transcription command follows the same local model choice.

- **Microphone interruption** — If the input disconnects or audio processing stops early, Khuluma processes the audio it captured with Auto-send disabled for that take. Review the partial text before sending.
- **Timed-out takes:** when the daemon times out on a take, its audio is kept privately for an hour. **Retry** transcribes it again, and **Paste retried dictation** pastes without sending. If Khuluma is in front, it returns to the last active external app. If another app takes focus before the paste, the recording stays available for another try. If Scribe fails, including on a network or authentication error, Khuluma keeps the recording for recovery.
- **Quitting:** a take still recording is saved to disk first, then transcribed into history and copied to the clipboard (never pasted). Takes already stopped and waiting for or in transcription are saved to disk too, and finish as usual. Quit waits up to 30 seconds for all of them. Saved audio and records that haven't reached history by then are finished at the next launch, into history without touching the clipboard. If a take's audio can't be written to disk, Khuluma stays open instead of losing it.
- **Provider failures:** the app keeps the recording for recovery and does not switch providers automatically.

**Paste last dictation:** an optional shortcut (Settings → Recording → More shortcuts, off by default) pastes your most recent dictation again, without sending. It waits for the shortcut's own modifier keys to come up first, and Restore clipboard after pasting applies to it too.

**Paste without sending:** with auto-send on, hold Shift as you press the shortcut to finish (for example ⇧F17 or ⌃⌥⇧Space) and that take is pasted without pressing the send key. Choose Option, Control, Command or Off in Settings → Paste & send; the key must not already be part of your shortcut.

**While recording:** Recording, Indicator and Transcription offer five opt-in extras, all off until you switch them on. **Recording → More shortcuts → Hold to talk** gives you a second shortcut: hold it down to record and release to finish (a tap under a third of a second discards the take; Control–Escape and the menu's Cancel still work). **Mute other audio** silences the Mac's sound output just after the start chime and restores it when the take ends, but only if you haven't changed it yourself in the meantime. **Keep Mac awake** stops the Mac sleeping during long dictation. **Show on-screen indicator** puts a small capsule at your chosen screen edge (bottom, top, left or right; upright on side edges) with an optional timer. Under **Indicator → Recording style**, choose Bars, Sine Wave, Oscilloscope, Yarn Cat, Hearth, Aurora or Holidays. Hearth has Ember, Blue core and Blue flame. Expand **Holiday styles** to preview and pick any of the ten scenes year-round or turn on **Automatic holiday scenes** to switch automatically. Your chosen indicator returns between holidays. Hover over a tile or focus it with the keyboard to preview simulated speech without using the microphone. Click to select it. Holiday artwork keeps its colours in Monochrome. When you finish speaking, the same capsule shows Transcribing or a pulsing diamond on a side edge. **Transcribe while recording** (off by default, local models only) cuts the audio at pauses and transcribes each finished part as you speak, so long dictation finishes sooner; the recording is also kept on disk while you speak, so an interrupted take is recovered at the next launch.

**Automatic holiday scenes** is off by default. When it’s on, Settings names the active scene and your usual style. Khuluma checks the Mac’s local date when recording starts, so a take crossing midnight keeps its scene. All dates below are inclusive.

| Scene | When it plays |
| --- | --- |
| New Year | 1–4 January |
| Lunar New Year · Lanterns | Days one and three of the Chinese calendar year |
| Lunar New Year · Dragon | Day two of the Chinese calendar year |
| Valentine’s Day | 13–15 February |
| St Patrick’s Day | 16–18 March |
| Easter | Good Friday through Easter Monday, using Gregorian Easter |
| Mid-Autumn Festival | Days 14–16 of the eighth month of the Chinese calendar |
| Halloween | 18–31 October |
| Día de los Muertos | 1–2 November |
| Christmas · Snow Globe | 1–26 December |

If the two February windows overlap, the first day of Lunar New Year gets lanterns. Valentine’s Day gets the other overlapping dates.

**Stats** leads with the same lifetime words, estimated time saved against typing (at 40 wpm by default) and average words per minute. For takes with word timings, Khuluma subtracts leading and trailing silence and pauses longer than one second. Other takes contribute their full recording duration. The average divides total words by total adjusted minutes. Activity shows a heatmap, daily or weekly word totals, or weekly speaking pace over 30, 60 or 90 days. Weeks follow the Mac’s first weekday. An asterisk marks a partial week. The WPM chart labels each measured week and uses an adaptive scale spanning at least 30 WPM. The dashed line is the selected range’s total words divided by adjusted minutes. Weeks without a rate are omitted at the edges and break the line in the middle. Word-count charts start at zero. Hover over a week for its dates and totals.

**Stats → Hours** counts recent History entries by local hour when saved. **Show apps** is off by default. Turn it on to include destination counts. Both use up to the newest 500 History files, independently of the Activity range. Entries marked as failed pastes are excluded. Recovered entries can appear here even when they did not count toward usage. Turning off Show apps clears the breakdown. No extra history is stored.

**Highlights** shows the current streak, best day, longest take and longest streak, followed by recording time and progress toward the next word milestone. The milestone bar shows total words as a share of the next target. Refresh (Command-R) sits beside Settings; the info button opens coverage dates, privacy details and the last update time. Recording time totals audio from delivered dictations; it is separate from estimated time saved. Records cover all available daily history, regardless of the Activity range. Lifetime totals and Activity use `usage.json`, which holds counts and durations only.

**Logs:** `~/Library/Logs/Khuluma/app.log` has one `take:` line per take (path, outcome, timings; no text). `tools/khuluma-report.sh` summarises it: outcomes, fallback and failure rates, and where the time goes. For keyboard deliveries the report separates Stop to Cmd+V from Cmd+V to the send key. These timestamps measure when Khuluma posts the events. The destination may display the text later. For warm Cohere deliveries from build 574 onward, it groups short final passes with their full-window retries and reports the retry rate, median and p90 across builds.

## Vocab

Open **Settings → Text** to turn cleanup on and choose repetition handling: **Repeated sentences** keeps a sentence of five or more words said twice in a row once, and **Repeated words** offers Keep, Single words, or Words and short phrases. The two options combine. The **Vocabulary** tab is one editor with Fillers, Brands, Other words and Examples; an unsaved draft stays while you switch tabs. Add or update individual entries there, or export a JSON file, revise it with an agent and import the updated file. Import shows section totals and added/changed/removed counts, then stages a draft for review. Save Changes applies it to the next take. Undo restores draft edits; Cancel/Escape protects unsaved changes.

**Examples** keep cleanup reliable as the vocabulary grows. Each one is what was said and the text you expect pasted. Examples with identical Said text stay separate when imported, edited, checked or removed. In Vocabulary, use Left and Right on the section tabs. Press Return on a selected row to edit, Tab or Shift-Tab to move between fields, and Escape to cancel. Typing in Said (or choosing a **Recent** dictation) shows what the current draft gives; Use as Expected copies it. Every example shows a tick or a cross against the draft, live. When a failing example differs by one word or phrase, Add Rule offers the literal Other words rule that fixes it. Saving with failing examples asks first. Examples are stored in `vocabulary.json` but never used as rules. Recent dictations come from history after filler and repetition cleanup, so they test vocabulary spellings rather than filler removal.

Vocabulary corrections and British spelling run by default. Hesitation and repetition cleanup is opt-in. Cleanup removes the unquoted hesitation phrases in Fillers while preserving wording such as “I think”, “actually” and “I mean”. Add observed forms such as `ahhh` or `er` as literal entries; no regular expressions are needed. An empty Fillers section keeps hesitation sounds. Level 3 removes exact adjacent sentences of at least five words (ignoring case and extra spaces), keeping the first copy. It preserves changed wording, short emphasis, and grammatical doubles such as “had had”. It does not summarise, remove non-adjacent repeats, or guess which near-repeat you intended. Sentences need matching punctuation and must fit within 2,002 bytes. Levels 1 and 2 retain the older word/short-phrase stutter cleanup; 0 disables repetition cleanup. Levels 4 and 5 combine the two: sentence cleanup plus single words (4), or sentences plus words and short phrases (5).

**Words on screen** (Settings → Experimental, off by default) fixes names the model heard a letter off, using the window you dictate into. When a take starts, Khuluma reads the text in that window through Accessibility, including a conversation scrolled out of view, for about a quarter of a second in the background. With a T3 conversation that mentions Telnyx open, “Telnix” is pasted as “Telnyx”. Only a capitalised word in the middle of a sentence changes, and only when it isn't a dictionary word and the name appears at least twice on screen (or has a capital inside, like OpenCode). It must also sound the same and differ by one letter (two in longer names). A spelling with capitals inside, such as WezTerm, is never rewritten, and a name shown only in capitals is never used. The text it reads is never logged, stored or sent; only the corrected dictation reaches History. Vocabulary is still the reliable fix for a name you use often. Chrome-based apps such as T3 Code build their accessibility tree only after the first read, so the first take after launching such an app may find nothing.

`~/Library/Application Support/Khuluma/vocabulary.json` is the single active vocabulary for every app. Before the first save, an older plain-text `vocab` file there is shown instead, its corrections in Other words, and it is kept intact. Earlier JSON versions are retained in `vocabulary-backups/`. Saves refuse to overwrite a newer version written by another agent: export your draft, reload the current version, then review your update again.

The portable file is ordinary JSON, with one heard spelling per entry and no duplicate heard phrases across sections. Matching ignores case. Fillers are removals; Brands and Other words use the same literal replacement behavior. A `pnpm` correction leaves `pnpm-lock.yaml` intact. Files support up to 5,000 entries and 1 MB; each phrase is at most 200 characters on one line.:

```json
{
  "schema_version": 1,
  "fillers": ["um", "uh", "ahhh", "er"],
  "brands": [{"heard": "PN PM", "write": "pnpm"}],
  "words": [{"heard": "source slash", "write": "src/"}]
}
```

## Transcribe audio files

The app bundles a `khuluma transcribe` command. Link it onto your `PATH` once:

```bash
ln -s ~/Applications/Khuluma.app/Contents/Helpers/khuluma ~/.local/bin/khuluma
```

```bash
khuluma transcribe memo.m4a               # raw transcript to stdout
khuluma transcribe memo.m4a -q            # no progress messages on stderr
khuluma transcribe memo.m4a --beside      # writes memo.txt next to it
khuluma transcribe a.m4a b.m4a --format json  # one JSON object per file
khuluma transcribe memo.m4a -o notes.txt  # write to a file
```

- m4a, mp3, wav, aac, flac and video audio tracks work; the original is never modified.
- The output is the **raw** transcript: no dictation cleanup. File transcripts aren't counted in usage or written to history.
- While the app runs, its daemon does the work, and dictation waits while a long file is transcribing.
- Output files are never overwritten without `--force`.

**Finder:** right-click audio or video files and choose **Transcribe with Local** or **Transcribe with Cloud** (described above).

## Local agent commands

The bundled helper works with the app closed. Use `khuluma help` for the command list. Each of these accepts `--json`.

```sh
khuluma status
khuluma history --app Notes --search outline --limit 5
khuluma stats
khuluma logs --limit 10
khuluma settings find undo --json
khuluma settings list
khuluma settings preview cleanup.level balanced --json
khuluma settings get cleanup.level
khuluma settings set cleanup.level balanced
khuluma vocab list
khuluma vocab add "example name" "ExampleName" --brand
```

History searches the recent History window and includes dictation text only with `--text`. Use `--model` to filter by model. Logs report selected diagnostic fields. Logs and History default to 20 results and accept 1–100. Settings list shows writable keys. Settings find shows matching controls, their page and section, and choices for editable settings. Omit the search terms for the full catalogue. App-only results omit stored values. Use preview to validate without writing, then set and get to verify. The helper can change Sentence undo, live transcription and individual sounds. Auto-send, targeting, provider selection, keys and retention remain in Settings. Omit `--brand` to add an ordinary word correction. Open vocabulary drafts stay intact, so reload after resolving any conflicting edits.

Install [the Khuluma agent skill](integrations/agents/khuluma/SKILL.md) by copying its folder into your agent’s skills directory. The public skill is available at [khuluma.app/skill.md](https://khuluma.app/skill.md).

### Faster local models

The switch appears for supported local configurations when the prepared files are available in `~/Library/Application Support/Khuluma/models/Speech-v1/`. It starts off. Turning it off takes effect through the normal model switch and preserves the prepared files. Custom model paths use their configured model. The files are separate from the application and from the public FluidAudio cache. New installations do not download the private model.

Nano Fast needs only the prepared pack for English dictation. If the pack becomes unavailable, turn off **Faster local models** to select standard Nano or choose Parakeet manually. Failed dictations follow the usual recording recovery process. The daemon checks the files against pinned hashes before using them. Check `speech:` lines in `~/Library/Logs/Khuluma/khulumad.log` for the actual load, enabled short encoders or a Nano Fast failure. The settings tile reports the selected model. On this Mac the first launch of build 665 took about 44 seconds to finish preparing Nano Fast. A clean Core ML compilation can take longer. The daemon releases the previous model family when switching.

### Optional Cohere decoder for short windows

On a Mac with Nano q8 already downloaded, `uv run --python 3.12 tools/prepare-compact-nano.py` prepares a second decoder in `~/Library/Application Support/Khuluma/models/Nano-224x256-v1.mlmodelc` (about 160 MiB). The tool runs locally and leaves FluidAudio’s files intact. It verifies the pinned source and compiled output. An unfamiliar compiler or model can produce a different checksum, in which case the tool refuses the export. The app needs no Python runtime.

When the export is present, the daemon verifies it, warms both decoders and logs the first successful compact prediction in `khulumad.log`. Both decoders are released together on a model switch. For up to 224 valid encoder frames (about 17.92 seconds including any context and padding), the smaller graph skips masked rows and retains the full 256-slot token cache. The full 438-frame, 256-slot model handles longer windows, a missing or incompatible export, or a prediction error. A retry reuses the original encoder output. The standalone file helper keeps the full model to avoid extra startup work. To test a staged export, set `KHULUMA_TEST_COMPACT_DECODER` to its path when running the daemon tests.

With that decoder prepared, run `uv run --python 3.12 tools/prepare-compact-nano.py --encoder` to add `Nano-encoder-1792-v1.mlmodelc` alongside it (about 343 MiB). The daemon verifies the source and export, loads the extra encoder and runs its first prediction in the background. The first compilation can take tens of seconds. Dictations keep using the original encoder until the short one is ready. The daemon logs readiness and the first successful use separately. Up to 1792 mel frames use the shorter encoder with the compact decoder. Longer windows, missing files and incompatible exports keep the original path. A failed short prediction retries from the full mel buffer and disables the short encoder until the next model load. Set `KHULUMA_TEST_SHORT_ENCODER` and `KHULUMA_TEST_COMPACT_DECODER` to staged model paths to run the optional parity tests.

### Separate transcription experiments

The scripts in `labs/` are independent of the app. Use Python 3.11+ in an isolated environment and 16 kHz mono 16-bit PCM WAV inputs. Run `python3 -B -m unittest discover -s labs` for offline protocol and output tests.

- `python3 labs/faster_whisper_batch.py --model-dir LOCAL_MODEL --output-dir NEW_FOLDER file.wav` uses faster-whisper and a complete local CTranslate2 model to write TXT and SRT files. The output directory must be new.
- `python3 labs/voxtral_inline.py --help` describes the streaming replay experiment. It needs websockets 14+, a Mistral API key and explicit `--send-to-mistral` approval. This uploads the full WAV and may incur charges. Timings exclude connection setup. Neither experiment has been benchmarked against the app.


## Dictation and Stats settings

Open **Settings → Paste & send** for Paste target and expand Send key and clipboard for shortcuts. In **Text**, see Spelling and vocabulary for British spelling and vocabulary corrections. Set **Typing speed** under **Settings → General → Stats** and press Return or Apply. The same settings are available in `settings.json`.

**Use T3 Code and Codex together.** In Settings → Paste & send → Paste target, choose **T3 or starting app** to pin T3 conversations and bring other apps back to the front. Outside T3 the active cursor receives the paste, even if you changed fields within the app. Auto-send still applies. Use Starting app for that behavior everywhere.

**Review a mockup while dictating.** Choose **Settings → Paste & send → Paste target → Where I started**. Focus an empty composer in an existing local T3 Code conversation with Auto-send on, press the recording shortcut, switch to the mockup and press the shortcut again to finish. Leave the original draft and attachments alone during recording. Keep the original composer open while reviewing the mockup. The background path submits the transcript directly and leaves focus and the clipboard alone. It needs Accessibility, a ready T3 accessibility tree (allow a moment after opening T3), the desktop composer layout and the local launcher at `~/.t3/bin/t3`. Only idle or completed conversations without pending questions are eligible. New unsent chats, busy or settled threads, drafts and paste-only takes cannot be sent in the background. The empty-editor check uses layout metadata and cannot guarantee detection of every attachment.

Supported native macOS text fields can receive text in the background without a send key. Khuluma checks the window, field, selection and character count. Edits that leave the same length and selection can be missed. If the original supported editor stays focused, Khuluma uses normal paste and send. Other starting fields, including generic browser tabs, or failed checks leave the take in History. Check the destination before retrying an uncertain send. To resume normal dictation anywhere, choose **Frontmost app**.

| Key | Default | Effect |
| --- | --- | --- |
| `inline.send_mode` | `enter` | Choose Return, `ctrl_j` or `cmd_enter` for Auto-send, including per-app rules. |
| `cleanup.british_spelling` | `true` | Set to `false` to skip British spelling conversion. |
| `cleanup.vocabulary` | `true` | Set to `false` to skip Brands and Other words replacements while keeping the saved vocabulary. |
| `inline.paste_target` | `current` | Use the app in front at delivery, `restore` to reactivate the starting app, `locked` for Where I started or `t3` for T3 or starting app. |
| `history.typing_wpm` | `40` | Set the typing speed used to estimate time saved. This does not change measured speaking pace. |

**Delivery → Send delay** adjusts `inline.send_delay_ms` from 150 to 1,000 ms in 25 ms steps. Reset returns to 300 ms. Audio attachments wait at least 300 ms. Advanced overrides include `inline.activate_delay_ms`, `transcription.model_path` and `transcription.model_version`. A separate `inline.process_sound` flag set to `false` can silence the recording-stop sound even when enabled in Sounds.

## History and usage

- **History** keeps transcripts for `history.retention_days` (7 by default).
- **Audio:** with `debug.keep_logs` enabled, successful takes keep their working WAV until history is saved, then delete it directly. A separate audio archive remains for `history.audio_retention_days` (2 by default). On the next dictation, archives older than the configured retention period (48 hours by default) are deleted directly to free storage. Failed history writes keep the handed-over working audio for retry. With debug audio disabled, native transcription uses temporary WAVs without an audio archive.
- **Usage** is a separate, transcript-free tally of delivered dictations that survives history pruning. It started when the feature was installed and doesn't backfill. Daily buckets started with v0.10.0.
- **The time-saved figure** is an estimate. It assumes a typing speed (40 WPM by default), and changing it recalculates the estimate without touching the recorded totals.

More fixes are in [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md); the integrations are in [`docs/INTEGRATIONS.md`](docs/INTEGRATIONS.md).

## Development

- `native/` holds the Swift package. Its main targets are:
  - `KhulumaProtocol`: the daemon's wire types, shared by the daemon and the app's client (Foundation only);
  - `KhulumaDaemonKit`: the engine and socket server;
  - `khulumad`: the daemon;
  - `KhulumaCore`: Khuluma's AppKit-free logic, with most of the tests;
  - `Khuluma`: the app shell;
  - `khuluma-cli`: the bundled `khuluma` helper, with `KhulumaCLIKit` (what it shares with `khuluma-live-sim`, a dev-only, never-bundled simulation of transcribe-while-recording over files).
- `native/VERSION` is the app version.
- `tools/` holds the app build, signing check, icon and log-report scripts, and `test-affected.sh`.
- `tests/fixtures/` holds frozen golden files the Swift tests read (cleanup, settings, usage and vocabulary parity with the retired CLI); `tests/` also holds the Python tests for the build script and `test_affected.py`.
- Open work is on the shared `vb` board (`vb tasks --label project=khuluma`; anything waiting on Ricardo is in `proj/waiting-on-ricardo` with `status=awaiting_approval`). This file's [Status](#status) and [Decisions](#decisions) hold the current state. Historical plans remain under `docs/archive/` and `docs/plans/archive/`.

```bash
tools/test-affected.sh          # the checks your change affects
tools/test-affected.sh --full   # the full Swift suite
./tests/ci.sh                   # repo tool checks
```

GitHub Actions runs the Swift suite (`swift.yml`), the repo tool checks (`ci.yml`) and the icon checks (`icons.yml`).

[`CONTRIBUTING.md`](CONTRIBUTING.md) covers the workflow. [`docs/RELEASE_CHECKLIST.md`](docs/RELEASE_CHECKLIST.md) covers releases. [`CHANGELOG.md`](CHANGELOG.md) holds the release notes, with older entries in [`CHANGELOG.archive.md`](CHANGELOG.archive.md). [`ROADMAP.md`](ROADMAP.md) gives the direction.

## Privacy

- **Experimental audio** stays out of dictation history. Game mode uses only the local recogniser. Copying or pasting creates temporary WAV files on the Mac. Copy places file references on the clipboard. Pasting hands the files to T3, which may upload them before you send. Saving writes a copy in the location you choose.
- **Text cleanup** always runs on your Mac. Choosing Scribe or Transcribe with Cloud sends audio to ElevenLabs.
- **What's saved:** history keeps transcripts for the retention period. Before a take reaches history, Khuluma spools its record (text included) to `~/Library/Application Support/Khuluma/pending/`, and removes it once history has it. Saved audio waits in `recovered/` beside it. The usage tally and `app.log` hold counts and timings, never text.
- **The repository** holds no keys or personal settings. Your settings are never overwritten by a build or install.

## License

MIT
