---
id: task-0010
type: spec
purpose: "Add structural checks for repeated repo mistakes, write mutation-killing tests for unprotected sound-affecting code, delete tests that cannot fail, and register one fast check command with Manager."
tags: ["checks", "tests", "quality", "manager"]
related: ["../../ops/quality.md", "../../design/components.md"]
created: 2026-12-27
updated: 2026-12-27
---

# Neutraliser: checks that catch the mistakes this repo has made, and tests for the code nothing protects

## Goal

Every repeated mistake in neutraliser's git history is caught by the cheapest structural check
(proven failing on the historical bad commit), deliberate small breaks that would change a user's
sound fail a test, dead tests that cannot fail are deleted or tightened, and one command (`bin/check`)
runs the entire check suite in under two minutes and is registered in `.manager.toml`.

## Context

Neutraliser landed ~40 commits in December 2026 with no `test_affected` or check command registered
in `.manager.toml`, so Manager jobs land on whatever checks they choose to run. Git history shows
eight recurring mistake patterns (private NAS/USB paths leaking into tracked files, re-tracking
gitignored `spec/examples.txt`, broken internal doc links & CLI-vs-README flag drift, unsafe shell
execution & `dotenv` re-introduction, non-atomic `File.write`/`File.open(..., 'w')` outside
`FileManager`, `.rubocop_todo.yml` widening, omitting `channels:` on `measure_loudness`, and
missing `-drc_scale 0` on audio-decoding FFmpeg commands). Meanwhile, several sound-affecting code
paths (two-pass `loudnorm` `measured_TP`/`offset`, `predict_mode` peak cap, `--fast` sample-rate
pin, `--ladder --anchor dialogue` post-compression gain & `DialogueMeter` `pre_filter`, `--verify-level`
non-zero track & Dolby DRC & 7.1 layout, `read_dialnorm` non-zero track, `quick_loudness_sample` 7.1,
AVI delay trim & 16-bit FLAC `s16p`, `GainPlan` epsilon boundary, `Profiles` `reference`/`night`
targets, `Processor` forwarding of `limit_db`/`recipe`, and `Compression.plan` side-channels) can be
broken without any existing test failing.

## Scope

### Must Do
- List repeated mistakes from git history and docs, add the cheapest structural check for each, and prove each check fails on the historical bad commit.
- Scrub any live residual private-path leaks uncovered by the tightened `no_private_details_spec.rb` (in its own commit).
- Break sound-affecting code on purpose in small ways to confirm no existing test catches each break, then add behavioural tests that kill each mutation.
- Delete tests/checks that cannot fail (and tighten weak assertions that can't catch real defects).
- Add one check command (`bin/check`) that runs RuboCop + all specs (including `:real_ffmpeg` parallelised across workers) in under two minutes, and register it in `.manager.toml` as `test_affected` (plus `requires_commands`).

### Won't Do
- Change CLI or audio-processing behaviour (unless a real bug is found, in which case it gets a failing test and fix in its own commit).
- Edit `AGENTS.md`, `CLAUDE.md`, or `.github/workflows/*` (suggest any follow-up changes in task notes / final report).
- Add paid calls, real media files, library titles, NAS paths, or network addresses in commits or fixtures.

## Constraints

- Public repository: no private hostnames, IP addresses, NAS paths, or media titles in commits, specs, or fixtures.
- Use generated audio only (no real media files).
- `bin/check` must run in under two minutes and work in Manager job shells without interactive PATH setup (prepends `$HOME/.rbenv/shims` if present).
- All docs must pass `spec/docs_lint_spec.rb` and `spec/no_private_details_spec.rb`.

## Assumptions

- Registering `test_affected = "bin/check"` and `requires_commands = "ruby,bundle,ffmpeg,ffprobe"` in `.manager.toml` matches `toldu` and `will-claude-plugin-marketplace` conventions.
- Parallelising `:real_ffmpeg` spec files across up to 4 worker processes inside `bin/check` (using Ruby `Process.fork` / `Open3` with no new gem) keeps full verification (RuboCop + fast specs + all `:real_ffmpeg` specs) under two minutes while remaining safe because each spec isolates files in `Dir.mktmpdir`.
- Evidence of historical-commit check failures and deliberate mutation kills is recorded in `docs/tasks/0010-checks-and-sound-tests/decisions.tsv` and `/Users/will/workspaces/neutraliser-checks-that-catch-the-5c2882/evidence/`.

## References

- Steady task: 1765b920-7af3-4d0b-9c0b-86dfccdfa3f3
- `docs/ops/quality.md`
- `docs/design/components.md`
- `docs/design/architecture.md`

## Success Criteria

- [ ] Repeated mistakes listed, each with a check shown to catch the old one
- [ ] Deliberate breaks that would change the sound now fail a test
- [ ] One command under two minutes, registered with Manager
