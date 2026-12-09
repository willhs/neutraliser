---
id: review-8-9-dec-landings
type: note
purpose: "Sceptical review of what landed on 8-9 Dec 2026: the opt-in process --verify-level (level_mismatch) and the research 0010 strategy memo. Does the check measure the right thing, fail closed, leave nothing half-published, and behave with --ladder and the dialogue anchor?"
scope:
  - "Commits 61a9fc0, ab443dd (research 0010, docs only) and 4aea457 (--verify-level)"
  - "process --verify-level run for real on synthetic clips (ffmpeg 7.1.1) in every mode, with --ladder, --anchor dialogue, --keep-original-audio and --local-stage"
non_goals:
  - "No library file read or written; synthetic test audio only"
  - "No fix: each gap is a pending spec and a Steady task"
tags: ["research", "review", "verify-level", "levelling", "7.1"]
related:
  - "docs/research/0010-strategy-review-after-release/research.md"
  - "docs/research/0007-71-eac3-sceptical-review/research.md"
  - "spec/verify_level_real_spec.rb"
  - "spec/verify_level_gaps_real_spec.rb"
---

# Review of the 8-9 Dec landings

Three commits landed on 8-9 Dec. 61a9fc0 and ab443dd are the research 0010 strategy memo, which is
docs only. 4aea457 is `process --verify-level`, which is item 2 of that memo. This review looks at
4aea457. Confidence tags: **[verified]** means run here, **[read]** means read in the code,
**[inferred]** means reasoned from those.

**Verdict.** The check does what it says. It reads the right number, fails closed and leaves
nothing half-published, and it works with `--ladder` and the dialogue anchor. There are two real
gaps. Each one now has a pending spec and a Steady task:

1. A known levelling bug still ships by default (7.1 under dynamic mode, 13 LU low).
2. A rejected file is re-encoded and rejected again on every run.

Gap 2 should be fixed before research 0010's next step, which is to turn the check on in the
production driver.

## What was checked

| Question | Answer | Evidence |
|---|---|---|
| Right number? | Yes. ebur128 integrated loudness of the output's levelled track, over every channel (7.1 included, with the layout given for seven-channel `unknown`), with Dolby DRC off. It is compared with the aim's target less the shortfall the run reported. This is independent of the loudnorm filter that decided the gain. | **[read]** `LevelCheck.read`, `FFmpegWrapper.read_ebur128`, `Processor#check_level` |
| Tolerance | 2 LU, the same band `report` uses for the remote-free rate. Every pass case below landed within 0.7 LU of its plan. | **[verified]** `evidence: experiments-run1/2` |
| Fails closed? | Yes. A miss raises `LevelMismatchError` (`level_mismatch`). An ebur128 run that fails raises `FFmpegError` (`ffmpeg_error`), and a timeout gives `timeout`. A reading with no level (nil or non-finite) is not `ok?`, so it also fails. Every path raises before `commit_output`. | **[read]** `render_normalization`, `LevelCheck#ok?` |
| Half-published file? | No. The original's hash is unchanged and no temp is left in the folder. With `--local-stage`, nothing is left in the staging directory either. | **[verified]** on the 7.1 dynamic miss (`publish-checks.txt`) and the limiter miss |
| Right track? | Yes. With `--keep-original-audio` on a file whose default (primary) track is the second, it reads the levelled copy (a:1, -20.2 LUFS), not the untouched first track or the kept original. | **[verified]** `keep_original_second_default` |
| `--ladder` | Compression rung: landed -19.8 LUFS for a -20.0 plan. Limiter rung: 0.7 LU or less on film-shaped noise. On the click track it misses by 3.8 LU and is rejected (see below). | **[verified]** `ladder_wide`, `limiter-sweep.txt` |
| `--anchor dialogue` | The plan is the per-file aim (`Ladder.aim`), worked out again after compression. Landings: +0.0 (5.1 linear), +0.2 (compressed, aim -21.96), +0.0 (stereo, no estimate, aim -24). The sidecar's `target` is the per-file aim, as the stamp's `target_i` is. | **[verified]** `ladder_dialogue_anchor*` |
| Dynamic / night | Night on the 5.1 film clip: +0.0. A film-shaped 7.1 under `--allow-dynamic`, night and `--fast`: +0.0, +0.0 and -0.5. | **[verified]** |

## Gaps

### 1. A 7.1 whose side channels carry the loudness ships 13 LU low under dynamic mode (important)

`process --allow-dynamic` on `LadderFixture :sides71` publishes the file at **-33.1 LUFS** for a
-20 target. It exits 0 and is stamped `dynamic` **[verified]**. `--verify-level` catches it
(-13.1 LU), but the check is off by default. The README already lists this under "found by it, not
fixed yet", but no task tracked it. On the same clip, `--fast` lands **+7.9 LU** high, while its
warning says "about 1.7 LU above target" **[verified]**.

A film-shaped 7.1, with fronts louder than the surrounds, lands on target. So this affects
sides-heavy mixes only **[verified]**, and those are rare in real films **[inferred]**.

- Pending spec: `spec/verify_level_gaps_real_spec.rb`, "levels a sides-heavy 7.1 under
  --allow-dynamic to within 2 LU of target".
- Task: `c83bf99e`.

**Fixed 2026-12-09 (task `c83bf99e`), one residual.** Cause: loudnorm's dynamic loop compares the
short-term loudness it hears (six channels) with the `measured_I` and `measured_thresh` it is given.
It was given ebur128's all-channel figures (-18.3, gate -28.3), so the fronts (-33) sat under the
gate for the whole file, the loop never started, and the gain stayed at target minus `measured_I`
(-1.7 dB) plus the side channels' offset (-13 dB). The second pass of a 7.1 that goes dynamic now
gets loudnorm's own six-channel loudness and gate (`Measurement#heard`, cached, cache version 1.5)
and `linear=false`, so the mode stays the one the all-channel figures predict. The `--fast`
warning no longer promises 1.7 LU.

Landings, ebur128 over all eight channels, synthetic clips, offset carried as before (A) and
with loudnorm's first-pass offset dropped (B):

| Clip | Profile | Before | A (shipped) | B |
|---|---|---|---|---|
| sides-heavy (`:sides71`) | livingroom -20 | -33.1 | -18.3 | -20.0 |
| sides-heavy | night -16 | -28.3 | -13.5 | -16.0 |
| film-shaped (loud swinging fronts, quiet steady rest) | livingroom -20 | | -20.6 | -21.2 |
| film-shaped | night -16 | | -16.3 | -17.2 |
| same noise on all eight | all profiles | | goes linear, on target | same |

Residual: the night profile on the sides-heavy clip is 2.5 LU over. That is loudnorm's own
first-pass `target_offset`: its first pass lifted the quiet fronts 13 dB into the true-peak limiter
and lost 2.5 LU there, while the second pass, its gain net of the sides' share, barely reaches the
limiter. Dropping the offset (B) fixes this clip but costs a film-shaped 7.1 up to 1.2 LU, so it
is kept; a pending spec, "levels a sides-heavy 7.1 under the night profile to within 2 LU of
target", tracks it. `--verify-level` rejects that file (2.5 > 2 LU).

### 2. A rejected file is re-encoded and rejected every run (important before production use)

`record_outcome` writes a sidecar record only for `normalized`, `within_tolerance` or a
`LeftRecord`. A `level_mismatch` therefore leaves nothing behind, and `--resume` retries every
`failed` reason **[read]** `Processor#record_outcome`, `FileResult::FINAL_REASONS`.

The mismatch is deterministic: same bytes, same plan, same landing. So each later run encodes the
whole file again, fails it the same way and exits 1 **[verified]**. In `ladder_peaky_rerun` the
second run printed `Normalization: Limited` and `level_mismatch` again. `report` cannot count
these files either.

Research 0010 plans to turn the check on in the production driver and make it the default "after
one sweep with no false rejections". With this gap, every rejection costs one full encode per sweep
for good, and rejections can only be counted from run logs.

- Pending spec: same file, "does not re-encode an unchanged file that failed the level check on
  the previous run".
- Task: `84da53dc`.

**Fixed 2026-12-09 (task `84da53dc`).** A `level_mismatch` is now recorded in the sidecar as a
left-alone entry (reason `level_mismatch`, the original's measured levels) with a `rejected`
object: the neutraliser version, the run's levelling settings (profile, target, recipe, dynamic,
fast, limiter, compression, `--lossy71`) and the rejected reading. A later run with the same
version and settings skips the unchanged file before probing or measuring it, as `skipped` /
`level_mismatch`, and exits 0; `--retry-level-mismatch` tries it anyway. `report` counts it
(`left alone: level_mismatch=N`, `Failed the level check, not published: N`). The night profile on
`:sides71` (gap 1's residual) is a real rejection without stubs: run 1 fails it in about 4 s, run 2
skips it in well under a second **[verified]**.

## Checked and not filed

- **The limiter rung's plan ignores what the limiter takes off.** The README already says so. On
  the click track (a 3 ms click every 0.5 s, `LadderFixture :peaky`), the limited output lands at
  -23.8 LUFS. That is quieter than the -21.9 source, for a -20 target, so rejecting it is the right
  call. On film-shaped synthetic clips (pink noise with loud sections taking 5-50% of the time, 8-26
  dB over the bed), the 6 dB limiter rung missed by 0.7 LU at most **[verified]**
  (`limiter-sweep.txt`). So false rejections need peak-dominated content. Not filed. The first
  production sweep will show whether real files do this.
- **loudnorm dynamic mode on the click track** misses too: -2.8 LU (livingroom) and -4.0 LU (night)
  **[verified]**. The livingroom output sits further from target than the source. These are
  loudnorm's own misses, and the check is right to report them.
- **The dialogue landing itself is not checked.** Under `--anchor dialogue`, the check confirms the
  programme landed where the aim said. It cannot confirm the dialogue estimate behind the aim was
  right. The commit says so, and the ceiling question is already a task (`e871fffd`).
- **`--anchor dialogue` without `--ladder` is refused** with a clear message, so the "dialogue
  without ladder" combination cannot reach the check **[verified]**.
- **Research 0010 (61a9fc0, ab443dd)** is docs only. Its item-2 claims match the code: the publish
  check compared structure only, and the check is opt-in. The timing it called "not measured yet"
  is now in the README.

## Evidence

The scratch scripts and their output are kept outside the repo, in the job workspace's
`evidence/` directory: `experiments.rb`, `limiter_sweep.rb` and `publish_checks.rb`, with their
`.txt` output. Everything used generated clips (LadderFixture plus generated pink noise) and
ffmpeg 7.1.1 on macOS. The two gaps are reproduced in the repo by
`spec/verify_level_gaps_real_spec.rb` (`bundle exec rspec spec/verify_level_gaps_real_spec.rb`:
2 pending, both failing for the stated reason).
