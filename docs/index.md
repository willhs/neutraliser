---
type: note
status: active
owner: will
contributors: []
updated: 2026-11-08
review_cycle: 90d
agent_write: false
links: []
summary: "Entry point and contribution map for neutraliser"
tags: []
---

> **Agents**: Read this file before starting any significant work.

## Purpose
Entry point and navigation map for the neutraliser documentation set. Neutraliser is a Ruby CLI tool for EBU R128 audio volume normalisation of video libraries.

## Philosophy
- [`philosophy/vision.md`](philosophy/vision.md) — North star: consistent volume for your media library, least lossy processing
- [`work/roadmap.md`](work/roadmap.md) — Route to the vision's default and the 0.1 criteria
- [`philosophy/form.md`](philosophy/form.md) — Shape of the tool: Ruby CLI, volume pipeline, copy or replace
- [`philosophy/goals.md`](philosophy/goals.md) — Why the project exists and non-negotiable outcomes
- [`philosophy/principles.md`](philosophy/principles.md) — Engineering and product tenets
- [`philosophy/glossary.md`](philosophy/glossary.md) — Project-specific vocabulary

## Design
- [`design/architecture.md`](design/architecture.md) — Normalisation pipeline, codec selection, component table, performance flags
- [`design/adr/0001-smart-codec-selection.md`](design/adr/0001-smart-codec-selection.md) — Decision: match source codec and bitrate instead of hardcoding AAC/AC3
- [`design/adr/0002-performance-flags.md`](design/adr/0002-performance-flags.md) — Decision: `--fast` and `--local-stage` flags; benchmark results
- [`design/adr/0003-optional-voice-gate-for-dialogue.md`](design/adr/0003-optional-voice-gate-for-dialogue.md) — Decision: dialogue is estimated from the centre channel with no new dependency; a Silero voice gate is an optional gem plus pinned model, not built until real files need it. Silero licence checked: MIT
- [`design/plex-analysis-guide.md`](design/plex-analysis-guide.md) — User guide for the `analyze-plex` command
- [`design/design_system.md`](design/design_system.md) — Component and interaction guidelines
- [`design/identity.md`](design/identity.md) — Brand, tone, and identity anchors
- [`design/components.md`](design/components.md) — Per-component notes: what each class owns, the invariants it keeps, and the processing pipeline steps

## Operations
- [`ops/runbook.md`](ops/runbook.md) — Operational procedures and recovery steps
- [`ops/quality.md`](ops/quality.md) — Quality strategy, SLOs, and testing approach
- [`ops/data_contracts.md`](ops/data_contracts.md) — Schemas, SLAs, and backward-compatibility expectations
- [`log.d/README.md`](log.d/README.md) — Per-job log fragment format, ISO dates and land-step stitching rules (`log.md` is written by the land step)
- [`index.d/README.md`](index.d/README.md) — Per-job index fragment format and land-step stitching rules

## Research
- [`research/object-audio-detection.md`](research/object-audio-detection.md) — How ffprobe reports Atmos/DTS:X (decoder-set profile), FATE-sample tests, and the detect-and-skip approach
- [`research/library-validation-2026-08.md`](research/library-validation-2026-08.md) — Pre-release validation run over a real NAS/Plex library slice; found and fixed a video/subtitle metadata-preservation bug
- [`research/prod-parity-audit-2026-10.md`](research/prod-parity-audit-2026-10.md) — Audit of media-server's neutralise.sh against the CLI: already there, ported, or dropped; the manifest migration; the driver call
- [`research/pre-release-review-2026-11.md`](research/pre-release-review-2026-11.md) — Pre-release code and security review: findings ranked by severity, what was fixed, what needs Will's call
- [`research/architecture-review-2026-11.md`](research/architecture-review-2026-11.md) — Architecture review after the October burst: four shallow modules to deepen in FFmpegWrapper and Processor (Remux plan, Source, Codec choice, Guards), each a Steady task; 15 ffprobe calls per file measured

- [`research/office-s03-volume-spread-2026-11.md`](research/office-s03-volume-spread-2026-11.md) — Why four Office S03 episodes play 3-4 LU quieter (unprocessed DTS-HD, peak-capped), measured on the real library, with the fix tested on NAS copies and the one command to run ([`office-s03-fix.sh`](research/office-s03-fix.sh))
- [`research/library-baseline-2026-10.md`](research/library-baseline-2026-10.md) — Read-only baseline of the NAS library from stamps, Aug CLI manifests and the shell fork's manifests: 1,935 dynamic files unstamped, 12 flattened Atmos episodes, ~130 tag-stripped, 323 files that never succeeded (script: `library-baseline-2026-10.py`)
- [`research/compression-ladder-fixtures-2026-11.md`](research/compression-ladder-fixtures-2026-11.md) — What the opt-in `--lra-target` compression ladder does on a synthetic 5.1 fixture (rung, LRA, level, peak) and where the two LRA readings differ; no perceptual claims
- [`research/0004-lossy-encoders-libfdk-aac-eac3/research.md`](research/0004-lossy-encoders-libfdk-aac-eac3/research.md) — Would libfdk_aac, a better E-AC-3 path or bitrate headroom cut the one lossy generation? 100 encodes on real clips (ViSQOL, SNR): no to libfdk_aac (not in the shipped image, small mixed gain), yes to +25% headroom on native encoders, nothing better for E-AC-3; three `--redo-recipe` passes keep the same bitrate (ViSQOL -0.04 to -0.18 per pass)
- [`research/plex-sampling-error-2026-10.md`](research/plex-sampling-error-2026-10.md) — How far a sampled loudness estimate sits from a film's true loudness (10 real Plex films); why analyze-plex gives "Unclear" instead of guessing, and `--full`
- [`research/0003-sceptical-review-dolby-dialogue-compression/research.md`](research/0003-sceptical-review-dolby-dialogue-compression/research.md) — Sceptical review, on real-ffmpeg fixtures, of the Dolby fix, dialogue estimate, opt-in compression and recipes before a library sweep restarts: findings by severity, what was fixed, what only real files or ears can settle, and the restart verdict
- [`research/0002-streaming-loudness-and-dialogue/research.md`](research/0002-streaming-loudness-and-dialogue/research.md) — What streamers do about volume jumps and quiet dialogue, and whether it works. Recommends anchoring on dialogue, and found two bugs: stream DRC baked in and dialnorm reset on Dolby tracks
- [`research/landscape.md`](research/landscape.md) — Market and prior-art survey; updated 2026-11-15 with side-by-side dialogue/levelling comparison and the honest one-line claim
- [`research/0005-dialogue-estimate-real-files/research.md`](research/0005-dialogue-estimate-real-files/research.md) — Dialogue estimate measured on 79 real files against dialnorm and a subtitle-cue reference: fails the 90%-within-2-LU mark on films, what dialogue -27 / -24 would ask of the library, recommendation to keep -20
- [`research/0006-71-and-atmos-real-files/research.md`](research/0006-71-and-atmos-real-files/research.md) — 7.1 and Atmos tracks in the real library (counts) and 8 measured against independent meters: meter, skips and name hints as specified; E-AC-3 7.1 fails under --ladder, analyze-plex reads a different track from a sweep
- [`research/0007-71-eac3-sceptical-review/research.md`](research/0007-71-eac3-sceptical-review/research.md) — Sceptical review of the 7.1 / E-AC-3 changes before v0.1.0: 7.1 under --allow-dynamic and night was 14 dB over (fixed); README corrected; E-AC-3 7.1 limits, LPCM, 7.1 AAC cap filed as tasks
- [`research/0008-lossy-71-route-sceptical-review/research.md`](research/0008-lossy-71-route-sceptical-review/research.md) — Sceptical review of the opt-in --lossy71 aac|opus route: no serious bug, AAC 7.1(wide)/6.1 use a PCE, Opus-to-FLAC fallback is silent, real E-AC-3 and players untested
- [`research/0009-unlevelled-dts-files/research.md`](research/0009-unlevelled-dts-files/research.md) — Why The Office S03E06 and other DTS / TrueHD files were never levelled: not a missing decoder (the image has one) but the codec-change skip, a quiet summary and an unswept TV root; 83 files library-wide, plus 1,842 never swept
- [`research/0010-strategy-review-after-release/research.md`](research/0010-strategy-review-after-release/research.md) — Strategy review three weeks after v0.1.0: ranked next steps, risks and audience; verdict is evidence before features (real-library sample, output-level check, public-surface tidy)
- [`research/0011-review-8-9-dec-landings/README.md`](research/0011-review-8-9-dec-landings/README.md) — Sceptical review of `process --verify-level`: right number, fails closed, nothing half-published, fine with `--ladder` and the dialogue anchor; two gaps filed (sides-heavy 7.1 still 13 LU low under dynamic mode by default; a `level_mismatch` is re-encoded every run)
- [`research/0001-fresh-install-retest-2026-11/README.md`](research/0001-fresh-install-retest-2026-11/README.md) — Fresh-install retest (2026-11-01): source, local gem, GHCR image, and `docker build` routes verified on synthetic clip
- [`research/0012-break-it-as-a-stranger/research.md`](research/0012-break-it-as-a-stranger/research.md) — Pre-release attack as a stranger: README walk, awkward files, data-loss hunt; 21 ranked findings with pending specs and a repro script; don't announce until the first five are fixed
- [`research/0013-first-run-time/README.md`](research/0013-first-run-time/README.md): Clone to first result, timed before and after `bin/setup` and clearer first-run messages (2026-12-23).

## Tasks
- [`tasks/0001-plex-library-analysis/task.md`](tasks/0001-plex-library-analysis/task.md) — Plex library audio analysis command (complete)
- [`tasks/0002-video-volume-normalisation/task.md`](tasks/0002-video-volume-normalisation/task.md) — Core video normalisation implementation (complete)
- [`tasks/0002-video-volume-normalisation/plan.md`](tasks/0002-video-volume-normalisation/plan.md) — Implementation plan for EBU R128 two-pass upgrade
- [`tasks/0003-performance-optimization/task.md`](tasks/0003-performance-optimization/task.md) — Performance investigation for large media batches
- [`tasks/0003-performance-optimization/plan.md`](tasks/0003-performance-optimization/plan.md) — Performance optimization implementation plan
- [`tasks/0004-preserve-audio-quality/task.md`](tasks/0004-preserve-audio-quality/task.md) — Preserve audio quality by matching source codec/bitrate (complete)
- [`tasks/0004-preserve-audio-quality/plan.md`](tasks/0004-preserve-audio-quality/plan.md) — Implementation plan for smart codec selection
- [`tasks/0005-local-staging-and-fast-mode/task.md`](tasks/0005-local-staging-and-fast-mode/task.md) — Local NVMe staging and single-pass fast mode (complete)
- [`tasks/0005-local-staging-and-fast-mode/plan.md`](tasks/0005-local-staging-and-fast-mode/plan.md) — Implementation plan for staging and fast mode
- [`tasks/0006-prod-parity-with-neutralise-sh/task.md`](tasks/0006-prod-parity-with-neutralise-sh/task.md) — Port what prod's neutralise.sh does that the CLI didn't (complete)
- [`tasks/0007-pre-release-code-security-review-october/task.md`](tasks/0007-pre-release-code-security-review-october/task.md) — Pre-release code and security review; fix clear bugs with tests
- [`tasks/0007-pre-release-code-security-review-october/plan.md`](tasks/0007-pre-release-code-security-review-october/plan.md) — Plan for the review
- [`tasks/0008-levelling-ladder-opt-in-mode/task.md`](tasks/0008-levelling-ladder-opt-in-mode/task.md) — Levelling ladder as an opt-in mode (`--ladder`, `--anchor`, recipe 3, rungs in `report`); the default flip is one line
- [`tasks/0008-levelling-ladder-opt-in-mode/plan.md`](tasks/0008-levelling-ladder-opt-in-mode/plan.md) — Plan for the ladder
- [`tasks/0009-lossy-71-aac-opus-route/task.md`](tasks/0009-lossy-71-aac-opus-route/task.md) — Lossy 7.1 (E-AC-3/AC-3): opt-in `--lossy71 aac|opus`, an honest `too_many_channels` message, FLAC 7.1's size cost stated
- [`tasks/0009-lossy-71-aac-opus-route/plan.md`](tasks/0009-lossy-71-aac-opus-route/plan.md) — Plan for the lossy 7.1 route
- [`tasks/0010-checks-and-sound-tests/task.md`](tasks/0010-checks-and-sound-tests/task.md) — Structural checks for repeated mistakes, sound-mutation tests, dead-test cleanup, and `bin/check` in `.manager.toml`
- [`tasks/0010-checks-and-sound-tests/plan.md`](tasks/0010-checks-and-sound-tests/plan.md) — Plan for checks, sound-mutation tests, and `bin/check`

## Doc Schema
- [`front-matter-schema.json`](front-matter-schema.json) — JSON Schema for validating doc frontmatter

### Change Log
- 2026-11-08 (agent:sleep-cycle): Indexed the Office S03 note and task 0007
- 2026-11-02 (agent:sceptical-review): Added research/0003-sceptical-review-dolby-dialogue-compression
- 2026-11-01 (agent:dialogue-estimate): Added design/adr/0003-optional-voice-gate-for-dialogue
- 2026-11-01 (agent:lra-target): Added compression-ladder-fixtures-2026-11.md research note
- 2026-11-01 (agent:streaming-research): Added research/0002-streaming-loudness-and-dialogue
- 2026-11-01 (agent:architecture-review): Added architecture-review-2026-11.md research note
- 2026-11-01 (agent:analyze-plex-figures): Added plex-sampling-error-2026-10.md research note
- 2026-10-20 (agent:prod-parity): Added prod-parity audit and task 0006
- 2025-09-24 (agent:create-project): Created initial documentation index scaffold
- 2026-04-12 (agent:docs-lint): Rebuilt with agent notice, linked entries, orphaned files added, broken links removed
- 2026-08-09 (agent:validation-run): Added library-validation-2026-08.md; linked new research entry
