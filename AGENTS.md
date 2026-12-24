# Khuluma working agreement

Read `README.md` for how the app works and its `## Status` and `## Decisions` for current state. Open work is on the shared `vb` board, not in this repo: `vb tasks proj/khuluma` lists what an agent can pick up, and `proj/waiting-on-ricardo` (label `status=awaiting_approval`) holds what only Ricardo can decide or test. Complete a board task when it is done and pushed; public release notes belong in `CHANGELOG.md`. A separate specification, PRD, issue or implementation slice is not required for routine work. GitHub issues can provide external context when relevant.

Khuluma is the native macOS app in `native/`, and it is the daily required app. Documentation work must preserve source `.build/`, model files and caches, and `~/Applications/Khuluma.app`. Do not install, build, restart or release anything to validate prose. Source inspection does not establish installed-version or live health.

Work from an Amp orb by default and keep Ricardo's 8 GB MacBook Air free. The commands are in CONTRIBUTING.md, "Where work runs":

- Orb (Linux): editing, git, the `vb` board and `./tests/ci.sh`. No Swift.
- Mac satellite: Swift tests, UI snapshots, ad-hoc test builds and opening the app with private overrides. There are no packages to install, but the mirrored copy needs git history first. Stop the satellite when you finish.
- The Air: signed installs, and checks that need his microphone, permissions, private models or Neural Engine. Leave these to Ricardo as `proj/waiting-on-ricardo` tasks.

For implementation, make the smallest complete change and verify the affected behavior. Check with `tools/test-affected.sh` on the satellite (in the Air's shared checkout, add `--paths <your files>`), not the whole suite; CI runs the full Swift suite on push. On the Air, work in the main checkout and its shared `native/.build`, not a worktree (CONTRIBUTING.md, "Validation Requirements"). Pure app logic belongs in `KhulumaCore`. Use `CONTRIBUTING.md` for validation and `docs/RELEASE_CHECKLIST.md` only when preparing an authorized release. Installation and publication are separate actions, not steps required after every task.

Rollback is by git, so commits must make that easy: one change per commit (never several features together), a subject that says what a person would notice, and a body that says what was verified and what was not. After installing, record the build number and commit in `README.md` `## Status`. To go back, revert the commit, or check out an earlier one, and run `tools/build-khuluma-app.sh`; the script keeps only the one previous bundle.

The app keeps its data in `~/Library/Application Support/Khuluma` and its log in `~/Library/Logs/Khuluma`. Do not commit personal settings, vocabulary, transcripts or secrets.

The bash CLI, its Homebrew formula and the identity-migration tools were retired in 2026-11 ([archived plan](docs/plans/archive/CLI_SUNSET.md)); git history is the record, so don't reintroduce compatibility shims for them. Earlier names (Tmux Whisper, Lowkey) are recorded in the [identity-rename outcome](docs/plans/archive/KHULUMA_IDENTITY_RENAME.md). Archived plans and dated name research are evidence, not an active workflow. Worktree app checks require the explicit private support/log/defaults overrides (`docs/INTEGRATIONS.md`), so another instance cannot touch the daily app's data.
