---
type: architecture
status: draft
owner: will
contributors: []
updated: 2026-12-20
review_cycle: 90d
agent_write: false
links: []
summary: "System diagram and flows"
tags: []
---

## Context / Purpose

Describe the end-to-end system shape so contributors understand integration points.

## Current State

### Normalisation Pipeline

```
Input File
    │
    ▼
┌─────────────────────┐
│  Processor          │  Orchestrates the pipeline per file
│                     │
│  ┌───────────────┐  │
│  │ SkipDecider   │  │  Single "already normalised?" authority (in-file
│  └───────┬───────┘  │  stamp / sidecar cache, quick LUFS sample fallback)
│          ▼          │
│  ┌───────────────┐  │
│  │ AudioAnalyser │  │  Full loudnorm measurement (with sidecar cache)
│  └───────┬───────┘  │
│          ▼          │
│  ┌───────────────┐  │
│  │ FFmpegWrapper │  │  Measure → apply gain, writing the Stamp tags
│  └───────┬───────┘  │
│          ▼          │
│  ┌───────────────┐  │
│  │ FileManager   │  │  Atomic replace or _normalized copy
│  └───────────────┘  │
└─────────────────────┘
    │
    ▼
Output File
```

### Audio Codec Selection

When re-encoding normalised audio, the codec and bitrate are selected to match the source as closely as possible:

1. **Probe** — `Source` (`lib/neutraliser/source.rb`) reads codec, profile, bitrate, sample rate, channel count and track title, with every other fact about the file, from one ffprobe run. It happens once per file, before measuring, and the answer is passed on (see [One probe per file](#one-probe-per-file)).
2. **Match** — `CodecChoice.decide` (`lib/neutraliser/codec_choice.rb`, tables in `codec_tables.rb`) tries to re-encode to the same codec at 1.25x the first-generation bitrate (AAC, AC-3, E-AC-3; an earlier stamp's `NEUTRALISER_SOURCE_BITRATE` stands in for the file's own so a second pass does not grow it again; AC-3 rounds up to a valid step), held between the per-codec floor and cap.
3. **Fallback** — non-encodable codecs (DTS, TrueHD) fall back to FLAC in MKV or EAC3/AC3 in MP4. Lossless sources stay lossless when the container supports it.
4. **Log** — every normalisation logs the decision (e.g., `Audio: ac3 448k -> ac3 448k`).

See [ADR-0001](adr/0001-smart-codec-selection.md) for the full rationale.

### Object audio is skipped by default

ffmpeg can't encode Atmos or DTS:X object metadata, so re-encoding the primary track would flatten it. `ObjectAudio.detect` (`lib/neutraliser/object_audio.rb`) checks the probed stream `profile` (FFmpeg 7.1+ names `Dolby Digital Plus + Dolby Atmos`, `Dolby TrueHD + Dolby Atmos`, `DTS-HD MA + DTS:X`). libavcodec sets these profiles while decoding, so for an E-AC3/TrueHD/DTS track whose name or title says Atmos/DTS:X but whose profile doesn't, it checks again on a slice cut from mid-file. A name alone never triggers a skip. Object audio returns `skipped` / `object_audio` before the loudness pass. The skip isn't stamped in the sidecar, and `--resume --allow-object-audio-loss` reprocesses those files. `--allow-object-audio-loss` processes them anyway, with a warning. See [object-audio-detection](../research/object-audio-detection.md).

### Constant gain by default, dynamic opt-in

The default normalisation pass is a constant `volume=` gain (`FFmpegWrapper.build_volume_gain_filter`), capped so true peak stays at or below the profile TP. Quiet-but-peaky files land shy of target; `apply_normalization` returns `shortfall_lu` and the Processor logs it. `--allow-dynamic` switches to the two-pass `loudnorm` filter, which may fall back to dynamic compression; profiles with `dynamic: true` (`night`) imply it. Every result carries a `Mode` (linear/limited/compressed/dynamic; the manifest's `normalization_type` is its capitalised label); the run summary reports `linear`/`dynamic` counts and each Dynamic file logs a warning. `--linear-only` is a deprecated no-op.

### Every change is recorded in the file (Stamp)

The normalise pass writes a `Stamp` (`lib/neutraliser/stamp.rb`) as `NEUTRALISER_*` tags in the same ffmpeg command: on the normalised audio stream (`-metadata:s:a:0`) and on the container (`-metadata`). They come after the explicit per-stream `-map_metadata` mappings, so language and title tags are kept and the stamp is added on top. MP4/M4V/MOV only keep custom keys at container level, and only with `-movflags +use_metadata_tags`, so that flag is added for them. MKV/WebM/FLV/WMV keep the tags; AVI drops them, and there the sidecar is the only record. `Source#stamp` prefers the primary track's stream tags and falls back to the container. The schema is in [data_contracts](../ops/data_contracts.md).

The mode tag has to be written before ffmpeg runs, but with `--allow-dynamic` loudnorm only says afterwards whether it stayed linear. So `predict_loudnorm_type` copies loudnorm's own rule (valid measured values, gain fits under the true-peak ceiling, source LRA ≤ target LRA). If loudnorm's summary disagrees, `restamp` stream-copies the output once with corrected tags before it is committed. The tags never claim the wrong mode. Constant gain (the default) is always linear and `--fast` is always dynamic, so neither needs a prediction.

`neutraliser report PATH` (`lib/neutraliser/report.rb`) reads the stamps back to count linear / dynamic / untouched files, the profile mix and the recipe mix.

### Recipes, left-alone records and the remote-free rate

- **Recipe** (`recipe.rb`): a version number for the leveling method, stamped as `NEUTRALISER_RECIPE` and kept in the sidecar. Profile names say where to aim; the recipe says how (`2` constant gain, `3` the opt-in `--ladder` via `Ladder`). `SkipDecider` ignores the recipe by default, so changing the default can never re-level a library by accident, and takes `redo_recipes:` (`process --redo-recipe`) as the deliberate re-run (`--redo-side-channels` handles >6-channel files judged before all-channel metering). Files from before recipes are `unversioned`: valid, counted, and redoable. The current recipe can't be redone (every file it wrote would qualify again).
- **LeftRecord** (`left_record.rb`): why a file was looked at and not re-encoded (`peak_limited`, `object_audio`, `codec_change`, `too_many_channels`, `level_mismatch`, `within_tolerance`), with its measured levels when there are any. A stamp needs a re-encode, so the record lives in the sidecar, shaped so it can't be mistaken for "done" (no top-level `profile`). `Report` reads it via `SkipDecider.left_record_for`.
- **LevelCheck** (`level_check.rb`): opt-in `process --verify-level` reads the temp output's normalised track with ebur128 before renaming and fails as `level_mismatch` if >2 LU from plan; passing readings are cached in the sidecar (`landed`) for `report`, and rejections are remembered (`rejected`) so unchanged files are skipped until settings, version, or `--retry-level-mismatch` change.
- **FinalLevels / RemoteFreeRate** (`remote_free_rate.rb`): where a file ends up (integrated loudness, LRA, target) and the share of files within 2 LU of target and at or under an LRA limit (12 LU). Levels are *computed* from the record by default (constant gain: measured + gain, range unchanged; untouched: as measured) or *measured* by reading the file (`report --measure`). A file whose levels the record can't give (`limited`, `compressed`, `dynamic`) is counted as not judged rather than guessed: a limiter run aimed at -20 LUFS measured -26, a dynamic one -26 with LRA 15.4 where the old estimate said -20 and 12.
- **RateHarness** (`rate_harness.rb`, `neutraliser rate-sample`): an equal share of a random sample per root, copied to a scratch folder outside the library, run through the processor with `replace`, judged by `Report`. The library is only read; a work folder inside a root is refused.

### Performance Flags

Two optional flags reduce per-file processing time. See [ADR-0002](adr/0002-performance-flags.md) for rationale and benchmark data.

- **`--fast`** — uses FFmpeg's single-pass loudnorm (dynamic mode) instead of the default constant-gain pass. Always dynamic, so it is refused unless `--allow-dynamic` is given or the profile is dynamic (`night`). Skips the measurement pass entirely. Benchmarked at **30-37% faster**. Slightly less accurate — uses dynamic gain adjustment rather than a constant linear offset.
- **`--local-stage`** — copies each file to a local temp directory (`/tmp/neutraliser_staging/`) before processing, then copies the result back. Designed to avoid slow random I/O over SMB/NFS. Benchmarks showed **no improvement on fast LAN** (~110 MB/s SMB) where CPU is the bottleneck, but may help on slower network mounts. Cache sidecar files are still read/written next to the original video, not the staged copy.

Both flags are independent and can be combined.

### Key Components

Invariants and detail per component: [components.md](components.md).

| Component | File | Responsibility |
|---|---|---|
| CLI | `lib/neutraliser/cli.rb`, `version.rb` | Thor-based command interface and `VERSION` constant |
| Processor | `lib/neutraliser/processor.rb` | Per-file and directory pipeline orchestration (serial dispatch) |
| RunManifest | `lib/neutraliser/run_manifest.rb` | Append-only `.neutraliser-run-manifest.jsonl` ledger: queuing, immediate outcome recording, and `--resume` filtering |
| RunSummary | `lib/neutraliser/run_summary.rb` | Run summary aggregation (`FileResult` tallies, failure/left-alone groups) and log/CLI formatting |
| FFmpegWrapper | `lib/neutraliser/ffmpeg_wrapper.rb` | ffmpeg/ffprobe commands, loudnorm/ebur128 measurement, delegates codec selection to `CodecChoice`, typed `FFmpegError` / `Logger` |
| ObjectAudio | `lib/neutraliser/object_audio.rb` | Atmos / DTS:X detection (stream profile, name-hinted mid-file probe) |
| AudioAnalyser | `lib/neutraliser/audio_analyser.rb` | Loudness analysis with sidecar caching |
| Measurement | `lib/neutraliser/measurement.rb` | Value object for loudnorm/ebur128 measurements, all-channel 7.1 adjustment, and `heard` six-channel figures |
| CacheManager | `lib/neutraliser/cache_manager.rb` | Sidecar `.loudnorm_{profile}.json` analysis cache read/write |
| SkipDecider | `lib/neutraliser/skip_decider.rb` | Single authority for "already normalised?" — the in-file Stamp for the same profile, cached in one `.neutraliser` sidecar (size+mtime+profile, never expires), quick LUFS sampling as an internal fallback strategy |
| Stamp | `lib/neutraliser/stamp.rb` | Value object for the `NEUTRALISER_*` tags: what was done to a file, both directions of the tag encoding |
| Profiles | `lib/neutraliser/profiles.rb` | Built-in `reference`, `livingroom`, and `night` profile definitions |
| Compression | `lib/neutraliser/compression.rb` | Opt-in `--lra-target`: the six-rung `acompressor` ladder (thresholds relative to the file's loudness), a walk up it from the gentle end that measures each candidate through `FFmpegWrapper.measure_loudness(pre_filter:)` (LRA doesn't fall steadily down the ladder, so it can't bisect; no plan when no rung narrows the range by the tolerance), the optional 5.1 centre boost, and the `Plan` that wraps a `GainPlan` for the compressed signal and answers the same questions as one |
| GainPlan | `lib/neutraliser/gain_plan.rb` | The constant-gain decision for a measurement: applied gain capped by the true-peak headroom (plus `--limit-db`), limiter filter, shortfall, direction-aware `worthwhile?` |
| Ladder | `lib/neutraliser/ladder.rb` | Opt-in `--ladder` (recipe 3) combining gain, limiter (`LIMIT_DB` 6), and compression (`LRA_LIMIT` 13) with per-file `Ladder.aim` for programme or dialogue anchors |
| LevelCheck | `lib/neutraliser/level_check.rb` | Opt-in `--verify-level` ebur128 post-encode check against the planned level (`level_mismatch` on >2 LU error) |
| DialogueMeter / Dialogue | `lib/neutraliser/dialogue_meter.rb`, `dialogue.rb` | Read-only centre-channel dialogue estimate, dialnorm reading, and `DialogueRate` for `report --measure`, `rate-sample`, and `--anchor dialogue` |
| DolbyStream | `lib/neutraliser/dolby_stream.rb` | Preserves AC-3 / E-AC-3 dialnorm and disables stream DRC (`-drc_scale 0`) across decode/encode |
| DiskGuard / RunLock | `lib/neutraliser/disk_guard.rb`, `run_lock.rb` | Free-space floors (skip a file / abort the run) and the flock run lock, for unattended NAS sweeps |
| ManifestImport / ImportedRecord | `lib/neutraliser/manifest_import.rb`, `imported_record.rb` | Carries the retired `neutralise.sh` manifest into `.neutraliser` sidecars and models imported entries for `report` |
| Source | `lib/neutraliser/source.rb` | What one ffprobe run says about a file; the only place that picks the primary track (see [One probe per file](#one-probe-per-file)) |
| Guards / FileResult / Mode | `lib/neutraliser/guards.rb`, `file_result.rb`, `mode.rb` | The pre-encode checks answer with a `Guards::Verdict` and never log or raise; `Processor` logs it and builds a `FileResult` (closed reasons per status); `Mode` is the one spelling of linear/limited/compressed/dynamic |
| AudioLayout / RemuxPlan | `lib/neutraliser/audio_layout.rb`, `remux_plan.rb` | The output's audio order and dispositions, and the ffmpeg argv built from it; the output check compares the written file with the same layout |
| CodecChoice | `lib/neutraliser/codec_choice.rb`, `codec_tables.rb` | The one answer to "what encoder replaces this track" (`CodecChoice.decide`, incl. `--lossy71`) and container/quality tables, read by the codec-change guard and the encode |
| Report | `lib/neutraliser/report.rb` | `neutraliser report`: reads stamps, imported records, and left-alone records across a directory, counts, per-file rows, ladder rungs, and the remote-free rate |
| Recipe | `lib/neutraliser/recipe.rb` | The leveling method's version number; what `--redo-recipe` and `--redo-side-channels` accept |
| LeftRecord | `lib/neutraliser/left_record.rb` | Why a file was left as it is, with measured levels; stored in the sidecar |
| RemoteFreeRate | `lib/neutraliser/remote_free_rate.rb` | `FinalLevels` (computed, `landed`, or measured) and the share of files within 2 LU of target and under an LRA limit |
| RateHarness | `lib/neutraliser/rate_harness.rb` | `neutraliser rate-sample`: a recipe tried on copies of a random sample across roots |
| PlexAnalyzer / LoudnessEstimate / PlexEnv | `lib/neutraliser/plex_analyzer.rb`, `loudness_estimate.rb`, `plex_env.rb` | Plex library loudness triage (`analyze-plex`), sampled error-range verdicts (`Unclear`), and literal `.env` reader |
| VideoFiles | `lib/neutraliser/video_files.rb` | Literal directory walk, supported extensions, and leftover temp detection |
| FileManager | `lib/neutraliser/file_manager.rb` | Atomic file replacement, integrity verification |
| LocalStager | `lib/neutraliser/local_stager.rb` | Stage files to local NVMe for fast processing, copy result back |

## Decisions / Rationale

- **Two-pass loudnorm** — first pass measures, second pass applies with measured values for accurate normalisation.
- **Smart codec selection** — match the source codec and write it at 1.25x the first-generation bitrate to offset the lossy generation. See [ADR-0001](adr/0001-smart-codec-selection.md).
- **Sidecar caching** — `.loudnorm_{profile}.json` files next to videos avoid re-analysis on repeated runs.
- **The file is the record** — the `.neutraliser` sidecar lives in whichever root a run started from, so moving a file or running from another root lost the record and could cause another lossy re-encode. The Stamp travels with the file. The sidecar stays as a cache in front of the one-ffprobe tag check and is refreshed on a tag hit.
- **One skip decider** — SkipDecider is the single place that answers "is this file already normalised?", backed by one sidecar (`.neutraliser`) and one staleness rule (size+mtime+profile, never expires). Quick LUFS sampling lives inside it as an internal fallback strategy and never writes its own marker file; a verified quick sample is recorded through the same sidecar. The legacy `.{basename}.neutralised_{profile}` marker format is retired; `neutraliser cache clean` removes any left over from older runs.
- **Atomic replace** — write to a hidden temp file, verify it against the source (duration, streams, chapters, primary channels), check the source has not changed, then rename. Copy mode does the same onto `_normalized`.

## Next Actions

- [ ] Add container/codec compatibility diagram.
- [ ] Document Plex integration flow.

## References / Links

- docs/design/adr/
- docs/ops/runbook.md

### Change Log
- 2026-12-20 (agent:implement): Extracted `RunManifest` and `RunSummary` out of `Processor` (and duplicated summary formatting out of `CLI`)
- 2026-12-20 (agent:sleep-cycle): Updated components table and pipeline notes for Ladder, LevelCheck, DialogueMeter, DolbyStream, PlexAnalyzer, ImportedRecord, `--lossy71`, and `--redo-side-channels`; bumped `updated` date
- 2026-11-08 (agent:sleep-cycle): Components table gains Source, Guards/FileResult/Mode, AudioLayout/RemuxPlan, CodecChoice; codec step names CodecChoice
- 2026-10-20 (agent:prod-parity): Added GainPlan, DiskGuard/RunLock and ManifestImport components

- 2026-10-15 (agent:record-what-was-done): Added the Stamp section (in-file NEUTRALISER_* tags), Stamp and Report components, tag-first skip decision
- 2026-10-15 (agent:object-audio): Added object-audio skip section, ObjectAudio component, profile in probe
- 2025-09-24 (agent:create-project): Created architecture placeholder
- 2026-03-07 (agent:implement-plan): Added pipeline diagram, codec selection, component table
- 2026-03-08 (agent:implement-plan): Added performance flags section, LocalStager component
- 2026-08-06 (agent:improve-architecture): Removed stale ParallelProcessor row, added ProcessedTracker
- 2026-08-07 (agent:consolidate-already-normalised-decision): Replaced ProcessedTracker + FastVerifier with a single SkipDecider (one sidecar, one staleness rule); quick-sample tolerance margin is now an explicit documented constant instead of a hidden `tolerance * 0.8`

### One probe per file

Facts about a file come from one `ffprobe -show_streams -show_format -show_chapters` run (`FFmpegWrapper.probe_file`), parsed by `Source`: audio tracks (with their stream tags), the primary track, stream and chapter counts, duration, whether the bytes are MP4, cover art, container tags, the stamp and subtitle streams ffmpeg has no codec for. A `Source` probes lazily, on the first fact asked for, and keeps the answer, including a failure (every fact then raises the same `FFmpegError`; `readable?` asks without raising, and `stamp` is the one best-effort fact). `Processor` builds one per file and hands it to the guards, `SkipDecider`, `AudioAnalyser`, `ObjectAudio` and the command builder; a local-staged working copy shares it (`Source#for_copy`). A file the sidecar already marks done costs no probe at all.

- The primary track is chosen in `Source#primary_track` (default disposition, else first English, else first) and nowhere else. A file with no audio answers `Source::UNKNOWN_AUDIO_TRACK` there, and `Source#audio?` is how a caller asks.
- The output gets its own `Source` after it is written (one probe, for the integrity check and the comparison with the source). Verification never reuses the source's numbers.
- Measured on a 2-audio-track mkv with `benchmark/probe_count.sh`: 15 ffprobe calls per `process --replace` before, 2 after (source and output).
