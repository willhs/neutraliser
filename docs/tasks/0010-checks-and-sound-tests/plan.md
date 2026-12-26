---
id: plan-0010
type: spec
purpose: "Implementation plan for structural mistake checks, sound-mutation tests, dead-test deletion, and the unified bin/check runner registered in .manager.toml."
tags: ["plan", "checks", "tests", "manager"]
related: ["./task.md"]
---

# Checks, Sound-Mutation Tests, and Unified Runner Implementation Plan

## Overview

**Primary Goal**: Catch Neutraliser's recurring mistakes with cheap structural checks (proven failing
on old bad commits), kill deliberate sound-affecting mutations with behavioural tests, delete dead
tests that can't fail, and run everything in under two minutes via `bin/check` registered in
`.manager.toml`.

**Approach**:
1. Core data shapes (`principle-model-the-domain`):
   - `bin/check`: a `CheckSuite` of named `Step`s (`rubocop`, `rspec-fast`, and `rspec-real-ffmpeg` sharded across up to 4 parallel workers) collecting `StepResult(name, status, duration)` and exiting non-zero if any step fails.
   - Structural checks: static RSpec suites (`spec/repo_hygiene_spec.rb`, `spec/docs_lint_spec.rb`, `spec/no_private_details_spec.rb`) enforcing invariants over tracked files, docs, `lib/`, `demo/`, `Gemfile`/`gemspec`, and `.rubocop_todo.yml`.
   - Sound-protection tests: behavioural specs in existing unit/component spec files plus `spec/level_check_spec.rb`, each proven against a real mutation that survived before and is killed after.
2. Sequence (`principle-subtract-before-you-add`, `principle-sequence-verifiable-units`):
   - Phase 1: Delete dead/unbreakable tests & tighten weak assertions.
   - Phase 2: Add structural checks for all 8 repeated-mistake classes, scrub residual private paths in `docs/research/library-baseline-2026-10.md` in its own commit, and prove each check fails on its historical bad commit (using isolated `git worktree` / `git show` against the old SHA, capturing outputs under workspace `evidence/`).
   - Phase 3: Apply deliberate sound-affecting mutations one by one, prove each survives existing specs, add behavioural tests that kill each mutation, and revert the mutation.
   - Phase 4: Build `bin/check`, register `test_affected = "bin/check"` and `requires_commands = "ruby,bundle,ffmpeg,ffprobe"` in `.manager.toml`, and time it end-to-end with `uptime`.
   - Phase 5: Wrap (docs sync, final verification, clean commit).

## Current State Analysis

### Key Discoveries
- `.manager.toml` only sets `docs_fragments = true`; no `test_affected` or `requires_commands`.
- `bundle exec rubocop` passes (0 offenses, ~6.4 s); `bundle exec rspec --tag '~real_ffmpeg'` passes (736 examples, 0 failures, ~5.6 s); sequential full `bundle exec rspec` exceeds 3 minutes under load because 20 `:real_ffmpeg` spec files run serially.
- `spec/no_private_details_spec.rb` requires a trailing `/` on the NAS volume regex and omits USB share mounts (`/share/USB...`) and generic RFC1918 private IPs; as a result, `docs/research/library-baseline-2026-10.md` still contains `/volume1` and `/share/USB3-2/` on lines 25, 28, 41–42, 46, 48, 103, 107, 120, 135, 140, 144.
- Repeated mistakes without structural checks:
  1. Private NAS/USB paths & RFC1918 IPs (`0a2c98f~1`, `fd0cfdc~1`)
  2. Re-tracking gitignored files like `spec/examples.txt` (`32596d8`)
  3. Broken internal doc links across `docs/**/*.md` (`c495529~1`)
  4. CLI flags undocumented in `README.md` (`20aa094~1`)
  5. Unsafe shell execution (`system`/`exec`/backticks/`%x`/single-string `Open3`) & `dotenv` (`36811f5~1`, `c8cf190~1`)
  6. Direct non-atomic `File.write` / `File.open(..., 'w')` in `lib/neutraliser/` outside `FileManager` (`32241ab~1`, `9ab735a~1`)
  7. `.rubocop_todo.yml` offense-count widening (`f1ce866` / any todo widening)
  8. Calling `FFmpegWrapper.measure_loudness` without `channels:` (`0acf661~1`) and decoding audio without `-drc_scale 0` (`71efbd7~1`)
- Dead/unbreakable tests: `spec/neutraliser_spec.rb`, `spec/performance_spec.rb`, `spec/ffmpeg_wrapper_spec.rb:894-897`, `spec/codec_choice_spec.rb:216`, `spec/compression_spec.rb:18-24`, `spec/error_handling_spec.rb:82-87`, `spec/disk_guard_spec.rb:37-39`, `spec/unnamed_seven_channel_spec.rb:26-37`, `spec/ladder_spec.rb:147-160`, `spec/processor_spec.rb:567-570`, `spec/lra_target_spec.rb:21-25`, `spec/recipe_and_rate_spec.rb:261`.
- Sound-affecting mutation targets (12 areas across `ffmpeg_wrapper.rb`, `processor.rb`, `dialogue_meter.rb`, `level_check.rb`, `remux_plan.rb`, `codec_choice.rb`, `gain_plan.rb`, `compression.rb`, `profiles.rb`).

## Desired End State

- Every repeated mistake has a fast, cheap structural check proven to fail on its historical bad commit.
- Every tested deliberate sound-affecting mutation is caught by a behavioural spec.
- Dead/tautological tests are removed or tightened so every remaining test can fail on a defect.
- `bin/check` runs RuboCop + all unit/hygiene specs + all `:real_ffmpeg` specs in under two minutes and is registered in `.manager.toml`.

## What We're NOT Doing

- Not changing runtime CLI/audio behaviour (except scrubbing residual private paths in `docs/research/library-baseline-2026-10.md`).
- Not editing `AGENTS.md`, `CLAUDE.md`, or `.github/workflows/*`.
- Not adding new Ruby gems to `Gemfile` / `neutraliser.gemspec`.

## Assumptions

- Design-twice for `bin/check`:
  - Option A: Sequential `rubocop && rspec` — simple, but exceeds 2 minutes under machine load (>3 min observed).
  - Option B: `bin/check` (Ruby script launched via bash wrapper that prepends `$HOME/.rbenv/shims`) running `rubocop`, `rspec --tag '~real_ffmpeg'`, and 4 parallel `rspec` workers over `:real_ffmpeg` spec files — zero new gems, < 2 minutes even under load, surfaces all failures in one pass. **Picked Option B.**
- Design-twice for repeated-mistake checks:
  - Option A: Separate standalone shell scripts wired into `bin/check`.
  - Option B: RSpec checks in `spec/repo_hygiene_spec.rb`, `spec/docs_lint_spec.rb`, and `spec/no_private_details_spec.rb` (matching existing `docs_lint_spec.rb` and `no_private_details_spec.rb`). **Picked Option B** so both `bundle exec rspec` (including CI without touching `.github/workflows/`) and `bin/check` automatically run them.

---

## Phase 1: Subtract — Delete Dead Tests & Tighten Weak Assertions

### Tasks
- [ ] Delete `spec/neutraliser_spec.rb` (generator boilerplate `VERSION not nil`) and `spec/performance_spec.rb` (unbreakable `total_size_mb >= 0` + private method duplicate).
- [ ] Tighten weak/constant-pin assertions in:
  - `spec/ffmpeg_wrapper_spec.rb` (replace constant-vs-constant timeout pin with behavioural assertion that `measure_loudness` passes `ANALYSIS_TIMEOUT`).
  - `spec/codec_choice_spec.rb` (remove pure `AC3_BITRATES` constant pin; keep behavioural assertions).
  - `spec/compression_spec.rb` (remove `gentle`/`strong` constant pin; keep monotonic ladder relation and behavioural `Compression.plan` tests).
  - `spec/error_handling_spec.rb` (assert `needs_normalization?` returns `false` on missing LUFS fields, not just `not_to raise_error`).
  - `spec/disk_guard_spec.rb` (assert exact KiB -> bytes multiplication on stubbed `df -k` output).
  - `spec/cache_manager_spec.rb` (use realistic byte size so `total_size_mb` asserts a literal > 0 value instead of `>= 0`).
  - `spec/ladder_spec.rb` (assert `recipe:` is passed to `normalize_file_with_paths`).
  - `spec/unnamed_seven_channel_spec.rb` (compare `measured.input_i` against independent `ebur128` reading within 1.0 LU instead of `be_between(-60, 0)`).
  - `spec/processor_spec.rb` & `spec/lra_target_spec.rb` & `spec/recipe_and_rate_spec.rb` (tighten `not_to raise_error` / `be_between(0.0, 1.0)` assertions to concrete observable outputs).

### Success Criteria
- [ ] Run: `bundle exec rspec --tag '~real_ffmpeg'` — 0 failures.
- [ ] Run: `bundle exec rspec spec/unnamed_seven_channel_spec.rb spec/recipe_and_rate_spec.rb` — 0 failures.

---

## Phase 2: Repeated-Mistake Structural Checks & Historical Proof

### Tasks
- [ ] Scrub residual private volume/USB paths in `docs/research/library-baseline-2026-10.md` and commit as its own commit.
- [ ] Tighten `spec/no_private_details_spec.rb` (optional trailing `/` on NAS volume regex, USB share prefix, generic RFC1918 private IPv4 with localhost/RFC 5737 allowlist).
- [ ] Extend `spec/docs_lint_spec.rb`:
  - Check all relative internal `.md` links across `docs/**/*.md` (excluding templates & fenced code blocks).
  - Check every Thor `option` in `lib/neutraliser/cli.rb` appears as `--<flag>` in `README.md`.
- [ ] Create `spec/repo_hygiene_spec.rb` checking:
  - No tracked gitignored files (`git ls-files -ci --exclude-standard`).
  - No `dotenv` in `Gemfile`, `Gemfile.lock`, `neutraliser.gemspec`, or `lib/`.
  - No unsafe shell execution (`system(`, `exec(`, backticks, `%x`, single-string `Open3`) in `lib/` or `demo/`.
  - No direct `File.write` or `File.open(..., 'w'|'wb'|File::TRUNC)` in `lib/neutraliser/` outside `FileManager`.
  - `.rubocop_todo.yml` total `# Offense count:` does not exceed current baseline.
  - Every `lib/` call site of `measure_loudness` passes `channels:`.
- [ ] Add unit check in `spec/ffmpeg_wrapper_spec.rb` verifying `-drc_scale 0` precedes `-i` on all audio-decoding FFmpeg commands (`measure_loudness`, `read_ebur128`, `quick_loudness_sample`, `apply_normalization`, `apply_normalization_single_pass`).
- [ ] Run a reproducible verification script proving each check fails on its historical bad commit (`0a2c98f~1`, `fd0cfdc~1`, `32596d8`, `c495529~1`, `20aa094~1`, `36811f5~1`, `c8cf190~1`, `9ab735a~1`, `f1ce866`, `0acf661~1`, `71efbd7~1`) and save evidence under `/Users/will/workspaces/neutraliser-checks-that-catch-the-5c2882/evidence/historical-checks.txt`.

### Success Criteria
- [ ] Run: `bundle exec rspec spec/no_private_details_spec.rb spec/docs_lint_spec.rb spec/repo_hygiene_spec.rb spec/ffmpeg_wrapper_spec.rb` — 0 failures.
- [ ] Evidence file `/Users/will/workspaces/neutraliser-checks-that-catch-the-5c2882/evidence/historical-checks.txt` shows every check failing on its old bad commit.

---

## Phase 3: Deliberate Sound-Affecting Mutations & Behavioural Tests

### Tasks
- [ ] Verify each deliberate small mutation survives existing specs (record in `/Users/will/workspaces/neutraliser-checks-that-catch-the-5c2882/evidence/mutations.txt`), then add behavioural tests that kill each mutation and revert the mutation:
  1. `ffmpeg_wrapper.rb` `build_loudnorm_filter`: `measured_TP` and `offset` on stereo/5.1 two-pass dynamic.
  2. `ffmpeg_wrapper.rb` `predict_mode`: peak-cap forces dynamic mode on narrow-LRA 7.1 track under `--allow-dynamic`.
  3. `ffmpeg_wrapper.rb` `apply_normalization_single_pass`: `--fast` pins `aformat=sample_rates=<source_rate>`.
  4. `processor.rb` + `dialogue_meter.rb`: `--ladder --anchor dialogue` on wide-LRA file recomputes gain after compression, and `DialogueMeter.estimate` applies `pre_filter` before `CENTRE_ONLY`.
  5. `level_check.rb` (`spec/level_check_spec.rb`) + `ffmpeg_wrapper.rb` `read_ebur128` + `processor.rb` `check_level`: non-zero primary track index, `-drc_scale 0`, and 7.1/unnamed-7ch `layout:`.
  6. `ffmpeg_wrapper.rb` `read_dialnorm`: non-zero primary track index (`-map 0:a:<index>`).
  7. `ffmpeg_wrapper.rb` `quick_loudness_sample`: passes `channels` / `layout` for 7.1 / unnamed 7-channel tracks.
  8. `remux_plan.rb` `delay_trim` & `codec_choice.rb` `sample_format`: AVI encoder-delay subtraction (`PTS-`) and 16-bit FLAC `s16p` -> `-sample_fmt:a:<idx> s16`.
  9. `gain_plan.rb`: `OVERSHOOT_EPSILON_DB` boundary (exact `profile[:tp]` stays constant-gain; +0.1 dB overshoot engages `alimiter`).
  10. `profiles.rb`: `reference` (-23 LUFS, -1.5 TP, 50 LRA) and `night` (-16 LUFS, -1.5 TP, 10 LRA) targets via `Profiles.get`.
  11. `processor.rb` `normalize_file_with_paths`: forwards `limit_db:` and `recipe:` to `FFmpegWrapper.apply_normalization`.
  12. `compression.rb` `plan`: forwards `**Measurement.side_channels(track)` so 7.1/unnamed-7ch tracks aren't metered as 6ch during ladder search.

### Success Criteria
- [ ] Every mutation in `/Users/will/workspaces/neutraliser-checks-that-catch-the-5c2882/evidence/mutations.txt` shows `SURVIVED before -> KILLED after`.
- [ ] Run: `bundle exec rspec --tag '~real_ffmpeg'` — 0 failures.

---

## Phase 4: Unified Check Command (`bin/check`) & `.manager.toml` Registration

### Tasks
- [ ] Create executable `bin/check` that:
  - Prepends `$HOME/.rbenv/shims` to `PATH` (if present) and sets `LANG=en_US.UTF-8`.
  - Runs `bundle exec rubocop --format simple`, `bundle exec rspec --tag '~real_ffmpeg'`, and shards `:real_ffmpeg` spec files across up to 4 parallel workers (using Ruby stdlib only, no new gems).
  - Prints per-step timing and status, surfaces full failure output for any failing step, and exits non-zero if any step fails.
- [ ] Register `test_affected = "bin/check"` and `requires_commands = "ruby,bundle,ffmpeg,ffprobe"` in `.manager.toml`.
- [ ] Run `uptime && time bin/check` and save output under `/Users/will/workspaces/neutraliser-checks-that-catch-the-5c2882/evidence/bin-check-run.txt`; verify runtime < 2 minutes.

### Success Criteria
- [ ] Run: `bin/check` — exits 0 in under 120 seconds with all checks green.
- [ ] `.manager.toml` declares `test_affected = "bin/check"` and `requires_commands`.

---

## Phase 5: Wrap (commit & finalize)

### Tasks
- [ ] Update `docs/ops/quality.md` and write `docs/log.d/5c28820f-ce43-4839-8d70-8a5a072cbfd0.md`.
- [ ] Run `bin/check` on the final tree (before committing; no edits after checking).
- [ ] Commit all remaining work cleanly (`git add <paths> && git commit`).
- [ ] Verify `git status` is clean.

### Success Criteria
- [ ] Run: `git status` — `nothing to commit, working tree clean`.
- [ ] `bin/check` exit code 0, runtime < 2 minutes.

## Documentation Updates

- [ ] `docs/index.d/5c28820f-ce43-4839-8d70-8a5a072cbfd0.md` — index `docs/tasks/0010-checks-and-sound-tests/task.md` and `plan.md`.
- [ ] `docs/ops/quality.md` — document `bin/check` and the structural/mutation check strategy.
- [ ] `docs/log.d/5c28820f-ce43-4839-8d70-8a5a072cbfd0.md` — log this task's landing.

## References

- Task: `docs/tasks/0010-checks-and-sound-tests/task.md`
- Quality doc: `docs/ops/quality.md`
- Components doc: `docs/design/components.md`
