# Neutraliser - Video Audio Volume Normalisation CLI

> `AGENTS.md` is a symlink to `.gent/rules.md`: edit `.gent/rules.md` (BSD `sed -i` refuses the symlink).

## Project Overview
A Ruby CLI tool that normalises audio volume in video files using industry-standard EBU R128 loudness normalization to create consistent playback levels throughout your video library.

## Technical Context
- **Language**: Ruby
- **Type**: Command-line interface with Thor
- **Purpose**: EBU R128 video audio volume normalisation
- **Dependencies**: FFmpeg for video/audio processing (CI runs 4.2.2 and 7.1; `--limit-db` and the `reference` profile's LRA 50 under `--allow-dynamic` need 5.1+, Atmos/DTS:X detection needs 7.1+)
- **Status**: ✅ **FULLY IMPLEMENTED** - Production ready

## Architecture Overview

### Core Components
- **`Processor`**: Main orchestration class handling per-file and directory normalization
- **`RunManifest`**: Append-only `.neutraliser-run-manifest.jsonl` ledger for directory runs — queuing, immediate per-file outcome recording, and `--resume` filtering
- **`RunSummary`**: Aggregates `FileResult` outcomes into the run summary hash and formats it for both the run log and the CLI stdout summary
- **`SkipDecider`**: Single authority for "already normalised?" — the in-file `NEUTRALISER_*` stamp for the same profile, cached in one `.neutraliser` sidecar (size+mtime+profile), quick LUFS sampling as an internal fallback
- **`Stamp`**: Value object for the `NEUTRALISER_*` tags written on the normalised track and container (schema: `docs/ops/data_contracts.md`). `mode` and `recipe` are the last pass's; `prior` holds every earlier pass
- **`Compression`**: Opt-in `--lra-target` / `--centre-boost`. A ladder of six `acompressor` rungs (thresholds relative to the file's loudness); the gentlest rung whose measured LRA is within target + tolerance is found by walking up from the gentle end (each candidate is one `loudnorm` read through a `pre_filter`; LRA doesn't fall steadily down the ladder, so it can't bisect), then `GainPlan` levels the compressed signal. No rung reaches it: the narrowest, or no compression at all when none narrows the range by the tolerance. Stamped `compressed`. Off by default; refuses `--allow-dynamic`, `--fast`, `--fast-verify`, the night profile
- **`Ladder`**: the opt-in levelling ladder (`--ladder`, recipe 3): rung 1 gain, 2 limiter (`LIMIT_DB` 6), 3 compression (`LRA_LIMIT` 13), `+convert` only under the allow flags. No levelling of its own: it is `GainPlan` + `Compression` defaults switched on together, plus `Ladder.aim`, the per-file profile (same name, own `:lufs`) every decision in `Processor#process_file_two_pass` is made against. `--anchor dialogue` aims dialogue (centre-channel `DialogueMeter` estimate, re-read through the compression chain when compressed) at `dialogue<target>` (default -27), 3 LU above for files with no estimate. `Ladder::Rung.of(stamp, track)` derives the rung `report` shows. Dynamic runs (`--allow-dynamic`, `--fast`, night) turn it off with a note. Flipping the default is `Recipe::CURRENT = LADDER`
- **`GainPlan`**: The constant-gain decision for one measurement — applied gain, shortfall, whether a limiter is needed (`--limit-db`), `worthwhile?(min_gain)` direction-aware skip
- **`DiskGuard`** / **`RunLock`**: `--min-free-gb`/`--abort-free-gb` floors; `--lock-file` flock run lock
- **`ManifestImport`** / **`ImportedRecord`**: `neutraliser import-manifest` — carries the retired `neutralise.sh` manifest into `.neutraliser` sidecars (`ImportedRecord` models imported entries for `report`)
- **`Report`**: `neutraliser report PATH` — reads stamps, `ImportedRecord` entries, and left-alone records, counts linear/limited/compressed/dynamic/imported/untouched, profiles, recipes, ladder rungs, and `level_mismatch` rejections, and computes the remote-free rate (`--measure` reads the files instead of computing from the records, and also reads their dialogue)
- **`DialogueMeter`** / **`Dialogue`** / **`DialogueRate`**: read-only dialogue figures under `--measure` / `rate-sample`. `DialogueMeter` estimates a file's dialogue level (centre channel of 5.1/7.1 through the loudnorm measurement, `pan=mono|c0=c2`; stereo/mono get a reason, not a number) and reads its dialnorm; `Dialogue` holds programme, estimate (`DialogueEstimate`: level, method, confidence, speech share, or the reason there is none) and dialnorm, and the loudness above dialogue; `DialogueRate` is the share within 2 LU of the `DialogueAnchor` target (-27 LUFS) and at most 5 LU above it. A figure always carries its method. The Silero VAD gate is an optional add-on not built yet (ADR 0003)
- **`DolbyStream`**: what keeps constant gain constant on AC-3 / E-AC-3: every decode takes `-drc_scale 0` (FFmpeg applies the stream's DRC by default and its encoders write none back), and the source's dialnorm (read from the raw stream's first frames) is passed to the encoder (`-dialnorm`) and stamped, since the encoders write -31 otherwise
- **`Recipe`**: version of the leveling method (`NEUTRALISER_RECIPE`: 2 constant gain, 3 ladder; `CURRENT` is what a default run writes); a run never re-levels a file because of it, only `process --redo-recipe` does (files from before recipes are `unversioned`). A change that leaves the recipe alone (7.1 metering, 15 Nov) is found by `Recipe::SIDE_CHANNELS_METERED_FROM` and `process --redo-side-channels` (channels above six, judged before it), not by `--redo-recipe`
- **`LeftRecord`**: why a file was left alone (`peak_limited`, `object_audio`, `codec_change`, `too_many_channels`, `level_mismatch`, `within_tolerance`) and its measured levels, kept in the sidecar with no top-level `profile` so it never counts as done
- **`FinalLevels`** / **`RemoteFreeRate`**: where a file ends up, and the share within 2 LU of target at or under an LRA limit; only a `linear` stamp or a left record can be computed; `limited`, `compressed` and `dynamic` wait for a measurement, or for the sidecar's `landed` reading
- **`LevelCheck`**: opt-in `process --verify-level`. `Processor#render_normalization` reads the temp output's normalised track with ebur128 (`FFmpegWrapper.read_ebur128`, no loudnorm) before the rename and raises `LevelMismatchError` (`level_mismatch`, original untouched) when it is more than 2 LU from the plan (aim's target less the reported shortfall). The reading rides on `FileResult#landed` into the sidecar entry's `landed`, which `report` uses as the file's final levels. A rejection is remembered (`SkipDecider#mark_rejected`: a `level_mismatch` `LeftRecord` plus `rejected: {version, settings, landed}`, settings from `Processor#landing_settings`), and `Processor#rejected_before` skips the unchanged file (`skipped` / `level_mismatch`) for a run with the same version and settings unless `--retry-level-mismatch`
- **`RateHarness`**: `neutraliser rate-sample ROOT...` — a recipe run on copies of a random sample (equal share per root), library only read
- **`Guards`**: the checks before a file is encoded, each a method answering with a `Guards::Verdict` (proceed / skip / fail / abort, reason, message, `LeftRecord`, log lines): folder writable, disk space, has audio, subtitles copyable (`before_staging`), then object audio, channel count and codec change on the working copy (`after_staging`). A guard never logs, records or raises; `Processor` logs the verdict and turns it into a result (or `DiskGuard::Abort`). Tested with a file, a `Source` and options, no Processor (`spec/guards_spec.rb`)
- **`FileResult`** / **`Mode`**: what a run did with a file (`done`/`skipped`/`failed`, a reason from a closed list per status, the mode, the `LeftRecord`) and how the level was changed (`linear`/`limited`/`compressed`/`dynamic`; `to_s` is the stamp's spelling, `label` the manifest's and log's). Reasons are symbols everywhere and strings only in the manifest, which `--resume` reads across versions, so none may be renamed. A misspelt reason raises where the result is made
- **`Source`**: what one ffprobe run says about a file (audio tracks, primary track, stream counts, duration, container, cover art, stamp, unsupported subtitles), probed lazily and kept; built once per file by `Processor` and passed to guards, `SkipDecider`, `AudioAnalyser`, `ObjectAudio` and the command builder. The output gets its own after writing. The only place that chooses the primary track or says what "no audio" means. Specs build one from ffprobe JSON (`spec/support/probe_fixture.rb`); `benchmark/probe_count.sh` counts the real calls
- **`AudioLayout`** / **`RemuxPlan`**: which output audio stream is which, and the ffmpeg command built from it. `AudioLayout.for(source, keep_original:)` is the one place that knows the output's audio order (each source track keeps its position, the primary is replaced in place, a kept original follows it, later tracks move up one, no second copy if an earlier run left one) and each stream's dispositions. `RemuxPlan` takes that layout plus the filter, codec decision and stamp and yields the argv (pure; per-stream `-map_metadata` for every audio/video/subtitle/attachment stream, no default that skips them). `Processor` verifies the written file against the same layout (`FileManager.output_mismatch(source, output, layout:)`). Tested without ffmpeg (`spec/audio_layout_spec.rb`, `spec/remux_plan_spec.rb`); `spec/round_trip_spec.rb` is the real-ffmpeg check
- **`CodecChoice`** / **`CodecTables`**: the one answer to "what encoder replaces this track" (ADR-0001): `CodecChoice.decide(track, container, sample:, stamp:)` returns encoder, bitrate, lossless flag and `changes_codec` (past 5.1 channels FLAC holds the track, or with `lossy71:` (`--lossy71 aac|opus`) AAC / Opus for a lossy source or where there is no FLAC; where the container has neither, `encoder` is nil and `encodable` false, and `Guards#channel_count` skips the file with `too_many_channels` before the measure); the bitrate is 1.25x the first-generation one (the stamp's `source_bitrate` when it was this codec, else the file's) for AAC/AC-3/E-AC-3, held by floors and caps, AC-3 on a valid step, no headroom on a codec change. The codec-change guard (`Guards`) and the encode (`FFmpegWrapper.decide_codec`) both read it, so they cannot disagree. `CodecTables` holds the codec/container/quality tables. Pure; the packet-size bitrate sample is passed in as `sample`. Tested without ffmpeg (`spec/codec_choice_spec.rb`)
- **`FFmpegWrapper`**: Two-pass loudnorm and ebur128 implementation, the one ffprobe run (`probe_file`), delegates codec selection to `CodecChoice`, typed errors (`FFmpegError`) and file logging (`Logger`); the primary track is the default-disposition audio track (else the first `eng` one, else a:0), normalised in place and measured by the same index
- **`ObjectAudio`**: Detects Atmos / DTS:X on the primary track (ffprobe profile, name-hinted mid-file probe) so it is skipped, not silently flattened
- **`AudioAnalyser`**: Full loudnorm measurement coordination with sidecar caching
- **`Measurement`**: Value object for loudnorm measurement results
- **`Profiles`**: Normalization profile system (reference/livingroom/night)
- **`FileManager`**: Atomic file operations with integrity verification
- **`CacheManager`**: Sidecar `.loudnorm_{profile}.json` caching system for analysis results. `CACHE_VERSION` is bumped whenever a cached figure would now be measured differently (1.3: 7.1 metered over all eight channels; 1.4: a 7.1 reading's loudnorm `offset`, which a dynamic pass adds as gain, is no longer the gain to target; 1.5: a 7.1 reading also keeps loudnorm's own six-channel loudness and gate, `Measurement#heard`, which a dynamic second pass is driven by); a bump drops every older cache
- **`LocalStager`**: Stages files to local disk (`--local-stage`) before processing, copies results back
- **`PlexAnalyzer`**: Plex library integration for media analysis, routed through FFmpegWrapper/Measurement/Profiles; samples five 60s windows per title (`--full` reads end to end). Show libraries are read as episodes (`/all?type=4`). Each title's stream URL is probed once (token via `-headers`) and the track a sweep would process (`Source#primary_track`: default, else first English, else first) is the one measured, by its own index and channel count (`Measurement.side_channels`), so a 7.1 track is metered with its side channels, full or sampled; Plex's `audioChannels` is no longer used (it describes the first listed audio, not the sweep's pick). A title the probe cannot read or that has no audio is left out. A read (whole title or window) that got through under `MIN_READ_SHARE` (97%) of its expected length is unreadable, not exact: ffmpeg exits 0 on a stream Plex closes early, so `measure_loudness(track_read: true)` reports `Measurement#read_seconds` from `-progress`. Tested against `spec/support/fake_plex_server.rb`, not a real Plex, for TV and 7.1
- **`LoudnessEstimate`**: A title's loudness plus the range the truth can lie in; sampled estimates give a verdict only when the whole range clears the tolerance band, else `unclear` (research: `docs/research/plex-sampling-error-2026-10.md`)
- **`VideoFiles`**: The one directory walk: literal paths, supported extensions, leftover temp detection
- **`PlexEnv`**: Reads `PLEX_TOKEN`/`PLEX_SERVER_URL` from `.env` for `analyze-plex` only. Never add dotenv back: it runs `$(...)` from a file in the working directory, which may be a media folder
- **`CLI`**: Thor-based command-line interface with comprehensive options

### Processing Pipeline
0. **Preflight** (`Guards`): the file's folder must take a new file (`not_writable`) and every subtitle stream must be one ffmpeg can copy (`unsupported_subtitle`) — both fail fast, before analysis
1. **Skip Decision**: `SkipDecider` checks the `.neutraliser` sidecar (or a quick LUFS sample fallback) — already-normalised files are skipped
2. **Analysis Pass**: FFmpeg loudnorm measurement → sidecar JSON cache (skipped in `--fast` mode)
3. **Normalization Pass**: Constant gain (`volume` filter, peak-capped) by default; `--allow-dynamic` uses two-pass loudnorm (may go dynamic); `--fast` uses single-pass dynamic mode
4. **Codec Intelligence**: Matches the source codec (AAC/AC-3/E-AC-3 at +25% bitrate) where encodable, falls back to FLAC/EAC3/AC3 for non-encodable surround formats — see [ADR-0001](docs/design/adr/0001-smart-codec-selection.md)
5. **Atomic Operations**: Safe file replacement with integrity verification

## Implementation Details

### EBU R128 Two-Pass Workflow
- **Measurement**: `ffmpeg -af loudnorm=print_format=json -f null -`
- **Application**: `ffmpeg -af loudnorm=measured_I=X:measured_TP=Y:...`
- **Accuracy**: Achieves exact LUFS targets (tested: -20.00 LUFS achieved)

### Normalization Profiles
- **Reference** (-23 LUFS, 50 LRA): Home theater/broadcast standard
- **Livingroom** (-20 LUFS, 12 LRA): TV/soundbar optimal (default)
- **Night** (-16 LUFS, 10 LRA): Reduced dynamics for quiet listening; `dynamic: true` profile flag, so implies `--allow-dynamic`

### Smart Features
- **Intelligent Caching**: Profile-specific sidecar JSON with file integrity checks
- **Codec Selection**: Matches the source codec where encodable (bitrate: source +25% for AAC/AC-3/E-AC-3); falls back to FLAC/EAC3/AC3 for non-encodable surround formats (see ADR-0001)
- **Metadata Preservation**: Chapters, subtitles, and metadata fully preserved
- **Multi-track Handling**: Normalizes primary audio, copies others unchanged
- **Performance**: `SkipDecider` skips already-normalised files; `--fast` and `--local-stage` trade accuracy/IO for speed (see ADR-0002)

## CLI Commands (Fully Implemented)

### Primary Commands
- `neutraliser process PATH` - Main processing command
- `neutraliser report PATH [--format summary|tsv|json] [--measure] [--no-dialogue]` - What was done to each file, from its tags, why untouched files were left, and the remote-free rate (`--measure` adds the read-only dialogue estimate and a dialogue-anchored rate)
- `neutraliser rate-sample ROOT... [--sample N --seed S --plan]` - Try a recipe on copies of a random sample and report its remote-free rate
- `neutraliser import-manifest MANIFEST --root DIR [--trust-legacy]` - Mark files a `neutralise.sh` manifest recorded as done as already processed
- `neutraliser profiles` - List normalization profiles
- `neutraliser analyze-plex [--full]` - Plex library loudness triage (sampled estimates; `--full` for exact, slow)
- `neutraliser cache stats/clean` - Cache management

### Key Options
- `--profile reference|livingroom|night` - Normalization profile
- `--replace` - Replace originals (atomic operations)
- `--tolerance N.N` - Skip threshold in LU (default: 1.0)
- `--dry-run` - Analysis only mode
- `--cache/--no-cache` - Toggle sidecar caching
- `--fast` - Single-pass normalization (faster, always dynamic; errors unless `--allow-dynamic` or night profile)
- `--local-stage` - Copy files to local disk before processing
- `--resume` - Resume a prior directory run, skipping completed files
- `--allow-object-audio-loss` - Process Atmos / DTS:X primary tracks anyway (skipped by default; re-encoding drops the objects)
- `--allow-dynamic` - Opt in to loudnorm two-pass, which may go dynamic (default is constant gain, peak-capped)
- `--keep-original-audio` - Also keep the untouched original track (stream copy, not default) so processing is reversible
- `--min-gain N` - Peak-capped files are re-encoded only if the gain towards target is at least N dB (default: `--tolerance`)
- `--limit-db N` - Opt-in peak limiter: gain may exceed the peak headroom by N dB (stamped `limited`)
- `--lra-target N` / `--centre-boost DB` - Opt-in compression: files whose LRA is over N get `acompressor` (gentlest of six rungs that reaches N), then level to target; `--centre-boost` lifts a 5.1 centre channel first. Off by default
- `--allow-codec-change` - Process DTS/TrueHD/etc. (codec can't be kept); skipped by default
- `--lossy71 aac|opus` - With `--allow-codec-change`, write over-5.1 lossy tracks (E-AC-3, AC-3, DTS) as AAC or Opus instead of FLAC
- `--min-free-gb N` / `--abort-free-gb N` - Disk floors (skip file / stop run, exit 4); `--lock-file PATH` - one run at a time (exit 3)
- `--ladder` / `--anchor programme|dialogue` - Opt-in levelling ladder (recipe 3): gain, then limiter (6 dB), then compression (LRA over 13), each only when needed; target the programme or the dialogue (`--target-level`, default -27 for dialogue)
- `--redo-recipe N,unversioned` - Process again files an older recipe made (a run never does this by itself)
- `--redo-side-channels` - Process again >6-channel files judged before all-channel 7.1 metering (`Recipe::SIDE_CHANNELS_METERED_FROM`)
- `--verify-level` - Read each output back with ebur128 before publishing it; more than 2 LU from the plan fails the file (`level_mismatch`), and a later run with the same settings and version skips it until `--retry-level-mismatch`. Off by default
- `--retry-level-mismatch` - Re-try files remembered as `level_mismatch` in the sidecar
- `--linear-only` - Deprecated no-op alias (constant gain is the default)

## Testing Strategy ✅ COMPLETED

### Comprehensive Test Suite (Phase 4)
- **Unit Tests**: All components (FFmpegWrapper, AudioAnalyser, Profiles, etc.)
- **Integration Tests**: Real media processing with mocked FFmpeg
- **Golden round trip**: `spec/round_trip_spec.rb` (tag `:real_ffmpeg`, `rspec --tag real_ffmpeg`) runs a real `process --replace` on generated mkv/mp4 clips and checks stream tags, dispositions, chapters, stamps and which track was normalised
- **Error Handling**: Edge cases, corrupted files, permission errors
- **Performance**: Memory usage, concurrency, resource cleanup
- **Validation**: EBU R128 accuracy, metadata preservation

## Production Readiness

### Quality Assurance
- ✅ Industry-standard EBU R128 implementation
- ✅ Comprehensive error handling and recovery
- ✅ Atomic file operations with rollback capability
- ✅ Memory-efficient streaming processing
- ✅ Extensive test coverage with real media files

### Performance Characteristics
- **Between-files normalization**: Excellent (eliminates volume remote juggling)
- **Within-file compression**: Minimal and content-appropriate
- **Cache effectiveness**: 10-50x speedup on repeat analysis
- **Resource usage**: Stable memory, proper cleanup

## Running tests
- `bundle exec rspec` (about a minute) and `bundle exec rubocop`. `bundle exec rspec --tag '~real_ffmpeg'` skips the real-media regressions (about 6 s). Ruby is rbenv 3.2.3.
- Manager job shells may not have rbenv's shims on PATH, so `ruby`/`bundle` resolve to macOS system Ruby 2.6 (`RubyGems version (3.0.3.1) has a bug`, `LoadError thor`). Run `export PATH="$HOME/.rbenv/shims:$PATH" LANG=en_US.UTF-8` first; don't hunt through `~/.rbenv/versions` or Homebrew Ruby.

- Never commit private network details (hosts, addresses, NAS paths): `spec/no_private_details_spec.rb` fails on them. The `check-prod` skill reads them from a gitignored `.claude/skills/check-prod/local.env`.

## Development Guidelines
- **Architecture**: Modular design with clear separation of concerns
- **Error Handling**: Comprehensive with user-friendly messages
- **Testing**: TDD approach with both unit and integration tests
- **CLI UX**: Thor framework with intuitive command structure
- **Performance**: Intelligent caching and tolerance-based skipping
- **Quality**: Industry-standard EBU R128 compliance

## Future Enhancements
- Additional normalization profiles
- Advanced Plex integration features
- GUI interface consideration

## docs/ Knowledge Base

Before starting significant work, read `docs/index.md` — it maps the full knowledge base.

All docs use YAML front matter (`id`, `type`, `purpose`). Validate against `docs/front-matter-schema.json`.

When you create or significantly update a doc:
1. Update `docs/index.md` if a doc was added, removed, or renamed.
2. Append to `docs/log.md`: `## [YYYY-MM-DD] <verb> | <title>` (verbs: create, update, delete, lint, synthesise, ingest).

When answering a question that synthesised **3+ docs/**, offer to save it as a research note in `docs/research/`.
