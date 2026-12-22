# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **`bin/setup`: one command from a clone to a working install.** It says what is missing (Ruby 3.2+, FFmpeg, a compiler) and how to get it, then installs only the gems needed to run, inside the clone, so it needs no `sudo`. Plain `bundle install` failed with a permission error on a stock Ubuntu 24.04, and on macOS's own Ruby with a message that pointed the wrong way.
- A run says when it starts measuring and writing, instead of going quiet for minutes on a film, and a `--dry-run` ends by saying nothing was changed.
- Messages for first mistakes now say what to do: a mistyped option or several paths given to `process`, a folder with no supported videos, a `.ts` / `.m2ts` / `.mpg` file (with the remux command), an unreachable or unauthorised Plex server, and `bin/neutraliser` on an old Ruby or without its gems. A negative `--tolerance` is refused.
- **`process --verify-level`: check where each output landed before publishing it.** The temp output's levelled track is read with ebur128 (not the loudnorm filter the gain is decided with) before it replaces anything; a file more than 2 LU from where the plan said it would land (the target, less any peak-cap shortfall) fails with the new reason `level_mismatch` and the original is untouched. The reading is kept in the `.neutraliser` sidecar (`landed`), so `report` places limited, compressed and dynamic files without `--measure`. Off by default. Put back for one test each, the two 7.1 levelling bugs (six-channel metering, the dynamic-mode offset) are caught; on generated clips it also catches a 7.1 whose side channels carry the loudness landing 13 LU under target under `--allow-dynamic`, still unfixed.

### Fixed

- **`--replace` no longer strips Dolby Vision from an MP4 / M4V.** ffmpeg writes the Dolby Vision configuration box into MP4 only under `-strict unofficial`, which the rewrite now passes; the output check also fails a file whose output lost it (a MOV, which ffmpeg cannot write it into), so the original is kept (research 0012, finding 1).
- **Copy mode no longer overwrites a `film_normalized.mkv` it didn't make.** The default mode renamed its output over whatever had that name. A file with no `NEUTRALISER_*` stamp and no sidecar record of having been levelled now fails the run for that film with the new reason `output_exists`, and is left alone (finding 2). A copy of an AVI or tagged MP4 whose `.neutraliser` sidecar was deleted is refused too: move it aside.
- **The demo scripts no longer delete everything in the folder given to `--work-dir`.** `demo/run.rb` and `demo/ab.rb` now work in a folder of their own inside it (`neutraliser-demo-sweep`, `neutraliser-demo-ab`), empty only that, and refuse one they didn't make (finding 3).
- **`--lock-file` no longer empties whatever file it names.** `--lock-file film.mkv` left the film as a process id, even under `--dry-run`. A file holding anything but a process id is now refused (finding 4).
- **`--local-stage` no longer throws away a file that changed while the output was copied back.** "Has the source changed?" is now asked after the copy, just before the rename (finding 5).
- **A track that goes from stereo to 5.1 partway through is no longer flattened to stereo.** The file header says 2 channels before and after, so the output check passed. Such a file is now skipped with the new reason `channel_change` and left as it is (finding 6). This relies on ffmpeg logging the change, which 7.1 does; older builds were not tested.
- **An MKV's cover art stays cover art.** A stream copy wrote it back as a one-frame video track, and the output check, which only counted video streams, passed it. Each cover is now extracted and attached again, and the check fails an output with fewer covers than the source (finding 7). A file already rewritten this way is not repaired.
- **`--resume` looks again at a finished file that has since been replaced.** The run manifest now records each file's size and mtime; before, an upgraded file under the same name was never levelled. Manifest lines from earlier versions have neither and are trusted as before (finding 8).
- **Copy mode makes a new copy when the original has been replaced.** The old `_normalized` file still counted as done. The sidecar now records which original each copy came from; copies made by earlier versions carry no such record and are left as they are (finding 9).
- **Two runs in one folder no longer erase each other's `.neutraliser` records.** Each write is now merged into the file on disk under a lock on the folder. AVI and tagged MP4 have no other record. A network share that cannot lock a folder is written without one, as before (finding 10).
- **AVI audio no longer drifts later on every pass.** AVI cannot record an encoder's delay, so MP3 moved about 23 ms, AAC 21 ms and AC-3 5 ms later against the picture each time. That many samples are now trimmed from the front of the audio before it is encoded. An AVI already drifted by an earlier pass is not moved back (finding 11).
- **16-bit FLAC stays 16-bit.** It came out as 24-bit, about twice the size (finding 12).
- **A private original no longer gets a world-readable copy.** The output takes the original's permissions from before ffmpeg writes it, under `--replace` too (finding 18).
- **An MP4 made for web playback stays one.** Its index is kept at the front (`faststart`) instead of moving to the end of the file (finding 19).
- A `.neutraliser` file that is valid JSON of the wrong shape (`[]`, `null`) is ignored with a warning, instead of failing every file in the folder (finding 13).
- Files with names near the 255-byte limit (about 75 Chinese or Japanese characters and up) are processed under `--replace` instead of failing with "File name too long" after a full measure. In copy mode, a name with no room for `_normalized` now fails at once and says so (finding 14).
- A directory run names each symlinked folder it does not search, instead of saying only "No video files found" (finding 15).
- `--local-stage` names the staged films and unfinished outputs a killed run left in the temp folder. It deletes nothing (finding 16).
- A file whose timestamps don't start at zero still fails the output check, and the message now says why and how to remux it (finding 17).
- Clearer messages for first mistakes: an unknown option such as `--version` is no longer reported as a missing path, `--target-level 18` says the range and asks whether `-18` was meant instead of "Result too large", and an unsupported file names the supported types (finding 21).
- **A file `--verify-level` rejected is no longer encoded again, and failed again, on every run.** The rejection (`level_mismatch`) is deterministic, but it left no record, so each sweep measured and encoded the unchanged file in full, failed it the same way and exited 1, and `report` could not see it. The `.neutraliser` sidecar now keeps it (a `level_mismatch` left record, the settings and version it was levelled with, the rejected reading); the next run that would level the file the same way skips it as `level_mismatch` (exit 0) until the file, the settings or the version change, or `--retry-level-mismatch` (new) asks. `report` counts these files: `left alone: level_mismatch=N` and `Failed the level check, not published: N` (research 0011, gap 2).
- **A 7.1 whose side channels carry the loudness no longer lands 13 LU under target under `--allow-dynamic` or the night profile.** loudnorm's dynamic loop compares the six channels it hears with the measured loudness and gate it is given; it was given the all-channel figures, heard itself under the gate for the whole file and never started (-33.1 LUFS for -20 on a generated clip). The second pass of a 7.1 that goes dynamic now gets loudnorm's own six-channel figures and lands at -18.3. The night profile on the same clip still lands 2.5 LU over (research 0011). Analysis cache version 1.5 drops cached 7.1 readings without them.
- The `--fast` warning for 7.1 no longer says the file will land "about 1.7 LU above target": on a mix whose sides carry the loudness it lands several LU more.
- `--lossy71 opus` into MP4 / M4V works on FFmpeg 4.2, which refuses Opus in MP4 without `-strict -2`.
- A 7.1 track `--lossy71 opus` cannot take (7.1(wide)) now says why before it becomes FLAC.
- The `too_many_channels` message says neutraliser writes no FLAC into the container, not that the container takes none.
- README known limit: AAC 7.1(wide) / 6.1 is written with a Program Config Element that many hardware players ignore.

## [0.1.0] — 2026-11-21

First public release. Run from source (`git clone` + `bundle install`) or with the
Docker image; a RubyGems release is deferred until v0.1 has had real-world mileage.

### Security

- A `.env` in the working directory no longer runs commands or reaches ffmpeg. `dotenv` is
  gone: `analyze-plex` reads `PLEX_TOKEN` and `PLEX_SERVER_URL` from it literally, and nothing
  else does. Unused `plex-ruby` and `nokogiri` are removed too.

### Added

- **`--lossy71 aac|opus`: an opt-in lossy route for E-AC-3 / AC-3 / DTS 7.1.** With `--allow-codec-change`, a 7.1 track ffmpeg cannot write in its own codec becomes AAC or Opus 7.1 instead of FLAC (about 3-5x the size, and unplayable on many TV clients), and is levelled in MP4 / M4V / MOV / AVI, where it was skipped. Lossless 7.1 keeps FLAC where the container takes it; Opus only for the 6.1 / 7.1 layouts. The default is unchanged.
- **The levelling ladder, opt-in (`--ladder`, recipe 3).** Does the least that works for each file: constant gain; plus a peak limiter (up to 6 dB) when peaks block the gain; plus compression when the loudness range is over 13 LU; plus, only under `--allow-codec-change` / `--allow-object-audio-loss`, conversion of DTS / TrueHD / Atmos tracks. `--limit-db` and `--lra-target` still set each rung. `--anchor dialogue --target-level N` aims each file's dialogue (centre-channel estimate) at N LUFS (default -27) instead of its whole programme, so -27 / -24 dialogue or -20 programme is a config choice; such files record `NEUTRALISER_TARGET_I` and `NEUTRALISER_DIALOGUE_I`. `report` shows the rung each file took. The default is unchanged; making the ladder the default is one line (`Recipe::CURRENT = LADDER`).
- `NEUTRALISER_SOURCE_PROFILE` names what a codec change or `--allow-object-audio-loss` converted from, the only record of it once the track is gone. `NEUTRALISER_PRIOR` lists every earlier pass a re-encode went over, so a `linear` on compressed audio, or a recipe 2 over a recipe 1's baked-in DRC, doesn't read as all that happened; `report` counts them. Nothing re-levels because of either.
- **Read-only dialogue estimate** in `report --measure` and `rate-sample`; no audio and no default changes. Per file: the dialnorm it carries, an estimated dialogue level with **the method that produced it**, and the loudness above dialogue (programme minus dialogue, EBU R 128 s4's LDR). Beside the usual remote-free rate, a second one anchored on dialogue (within 2 LU of -27 LUFS, programme at most 5 LU above it; `--dialogue-target`, `--ldr-limit`). The only method is the centre channel of 5.1 / 7.1 mixes through the EBU R 128 measurement (medium confidence); stereo and mono get no figure and are counted as not judged. `--no-dialogue` skips the extra read. A voice-activity gate is left as an optional extra ([ADR 0003](docs/design/adr/0003-optional-voice-gate-for-dialogue.md)).
- Stamps record a **recipe version** (`NEUTRALISER_RECIPE`, also in the sidecar). Files stamped
  before this stay valid and show as `unversioned` in `report`. A run never re-levels a file
  because its recipe is older; `process --redo-recipe 1,unversioned` is the deliberate re-run.
- Files left alone on purpose are recorded in the sidecar with the reason and, where it was
  measured, their levels: peak-limited, Atmos / DTS:X, DTS / TrueHD codec change, and within
  tolerance. `report` shows them (`tsv` and `json` carry the levels). They never count as done.
- `report` shows the **remote-free rate**: the share of files within 2 LU of target and at or
  under 12 LU of loudness range (`--within`, `--lra-limit`). Levels are computed from the
  records, or measured from the files with `--measure`.
- `rate-sample ROOT...` runs a recipe on copies of a random sample (an equal share per root, so
  films aren't drowned by episodes) and reports that rate. The library is only read.
- `--lra-target N` — opt-in compression, off by default. A file whose loudness range is over N LU
  (by more than `--tolerance`) goes through `acompressor` at the gentlest of six settings that
  brings it under N, then is levelled to the profile target (with `--limit-db` limiting as
  needed). Stamped `compressed` with the setting and the range before and after
  (`NEUTRALISER_COMPRESSION`, `NEUTRALISER_LRA_AFTER`). `--centre-boost DB` lifts a 5.1 centre
  channel first. Refuses `--allow-dynamic`, `--fast`, `--fast-verify` and the `night` profile.
  The default and the profiles are unchanged. Measured on a synthetic fixture only:
  `docs/research/compression-ladder-fixtures-2026-11.md`.
- `process` — EBU R128 loudness normalisation for a single file or a whole directory
  tree, writing `*_normalized` copies by default or replacing originals with `--replace`.
- Three home-theatre profiles — `reference` (−23 LUFS), `livingroom` (−20 LUFS, default),
  and `night` (−16 LUFS) — plus an explicit `--target-level` override.
- **Constant gain by default.** The level moves by one gain (an ffmpeg `volume` filter),
  capped so true peak stays under the profile ceiling, so dynamic range is preserved
  exactly. A quiet-but-peaky file lands shy of target and the log says by how much.
  Compression is opt-in: `--allow-dynamic` (two-pass `loudnorm`, which may go dynamic),
  or the `night` profile, which implies it. `--fast` is always dynamic, so it needs one
  of those too. `--linear-only` is now a deprecated no-op.
- `--limit-db` — opt-in peak limiter so quiet-but-peaky files can reach target (stamped
  `limited`), and `--min-gain` for the skip threshold on peak-capped files.
- **Atmos / DTS:X are skipped, not silently flattened.** Files whose primary track is
  object audio are skipped (`object_audio`); `--allow-object-audio-loss` processes them
  anyway. Files whose codec can't be re-encoded to itself (DTS, TrueHD ...) are skipped
  (`codec_change`); `--allow-codec-change` restores the FLAC/E-AC-3 fallback.
- **Every change is recorded in the file.** Normalised files carry `NEUTRALISER_*` tags
  (profile, linear/dynamic, gain, source codec/bitrate, measured loudness, date) on the
  audio track and container. A file tagged for the same profile is skipped even after it
  moves or the run starts from a different root.
- `neutraliser report PATH [--format summary|tsv|json]` reads those tags and counts
  linear, dynamic and untouched files and the profile mix.
- `--keep-original-audio` — stream-copy the untouched original track into the output as a
  non-default extra track, so processing is reversible even with `--replace`.
- Preflight failures: an unwritable folder (`not_writable`) or a subtitle stream ffmpeg
  can't copy (`unsupported_subtitle`) fails fast, before analysis, with a one-line
  classified message and a per-reason count in the run summary.
- The audio track that is normalised is the default-disposition one (else the first
  English track, else the first), and it is measured by that same index.
- Source-matched output codec and bitrate selection, so high-bitrate and lossless sources
  aren't downgraded to a fixed AAC/AC3 target (ADR-0001).
- Full stream preservation: video is stream-copied, and additional audio tracks,
  subtitles, chapters, dispositions, and per-stream metadata are mapped across explicitly.
- Skip-already-normalised via the in-file stamp, cached in a `.neutraliser` sidecar
  (size + mtime + profile), with an optional 30-second quick-sample estimate as a
  fallback (`--fast-verify`).
- Loudness analysis caching, with `cache stats` and `cache clean` for maintenance.
- `--resume` — resume an interrupted directory run from
  `.neutraliser-run-manifest.jsonl`.
- `--fast` single-pass normalisation (~30% quicker, marginally less accurate) and
  `--local-stage` for slow or high-latency network mounts (ADR-0002).
- `analyze-plex` — audit loudness across Plex movie and TV libraries (episodes, named
  `Show S01E02 Title`) via Plex's own stream, with `table`, `csv`, and `json` output and
  `--sample-percent` for large libraries. Checked against a fake Plex server
  (`spec/plex_fake_server_spec.rb`), not a real one.
- `profiles` and `version` commands.
- Atomic writes and signal-safe cleanup, so an interrupted run never leaves a truncated
  file in place of the original.
- Parity with the NAS's `neutralise.sh`: `--min-free-gb` / `--abort-free-gb` (exit 4),
  `--lock-file` (exit 3), and `neutraliser import-manifest` for its history. See
  `docs/research/prod-parity-audit-2026-10.md`.
- A `Dockerfile` (Ruby 3.2, FFmpeg 7.1+) and a GitHub Actions workflow publishing
  `ghcr.io/willhs/neutraliser`; README "Run with Docker" section.

### Changed

- **Bitrate headroom on re-encoded AAC, AC-3 and E-AC-3.** The re-encoded track is written at 1.25x the first-generation bitrate (floors and caps still hold; AC-3 rounds up to a valid rate, so 448k becomes 576k) instead of the source's own: +25% bits scored slightly higher on a metric (ViSQOL) in all 16 source-window pairs measured in [research 0004](docs/research/0004-lossy-encoders-libfdk-aac-eac3/research.md) (four clips of one film, no listening tests), at about +14 MB/hour for stereo AAC and +58 MB/hour for AC-3 5.1. The first generation is read from the file's earlier `NEUTRALISER_SOURCE_BITRATE`, so a second pass (another profile, a redo) writes the same rate rather than adding 25% each time. Not applied to mp3/Opus/Vorbis, to codec changes or to lossless. `Recipe` is not bumped, so existing files are not offered for a redo. [ADR-0001](docs/design/adr/0001-smart-codec-selection.md) amended.
- **One ffprobe run per file.** A `process --replace` of a 2-audio-track mkv used to run ffprobe 15 times (audio tracks, stamp, container, stream counts, duration, subtitles, and the `streamio-ffmpeg` gem's own probe, each asked separately and repeated); it now runs it twice, once for the source and once for the output it verifies. On a NAS each one opened the file over SMB. The facts live in a new `Source` value passed to the guards, the skip decision, the loudness measurement and the command builder; the primary track and the "no audio" rule are decided in one place. A file the sidecar marks done still costs no probe. The `streamio-ffmpeg` dependency is gone. The one visible difference: a file is judged by its primary track's stamp, where the old stamp read took the first default-flagged audio track.
- **One owner for the output's audio layout.** Which output audio stream is which (the normalised primary in place, the kept original after it, later tracks moved up) was worked out three times: in the ffmpeg command builder, in the expected-stream count, and in the output check, which assumed the primary kept its index. It now lives in `AudioLayout`; `RemuxPlan` builds the command from it and the output check compares the written file with the same layout. The two normalise paths share one prelude. No behaviour change: the ffmpeg command is identical for every combination of track layout, container and `--keep-original-audio` tried before and after.
- Docs only: the vision now says dialogue steady across the library with loud moments limited, and the README no longer claims the tool never compresses. No behaviour change. The 0.1 criteria are in `docs/work/roadmap.md`; 0.1 is undated until they pass.
- `analyze-plex` no longer gives a confident per-file verdict from a sample. Titles are
  estimated from five 60-second windows spread across the runtime (combined on energy,
  not by averaging LUFS), and a title is flagged Too Loud / Too Quiet only when the whole
  error range measured on real films (up to 6.5 LU quieter, 1.0 LU louder than the full
  reading, each widened by 0.5 LU) is clear of the tolerance. Everything else is listed as Unclear with the range
  it could be in. On 10 films the old middle-window verdict disagreed with the full
  measurement 6 times; the new rule contradicted it 0 times. The report also shows the
  spread of estimated levels, and the CSV/JSON gain `Measured` and range columns
  ([research note](docs/research/plex-sampling-error-2026-10.md)).
- `analyze-plex --full` measures every title end to end for a firm verdict (slow: it reads
  each whole file over HTTP).
- Files whose codec can't be re-encoded to itself (DTS, TrueHD ...) are skipped by
  default (`codec_change`); `--allow-codec-change` restores the FLAC/E-AC-3 fallback.
- With no default-flagged audio track, the first English track is normalised, not a:0.
- Output is checked against the source (duration, audio stream count) before it
  replaces the original; the new file keeps the original's owner when permitted.
- The within-tolerance skip message now logs the measured level.
- `--fast-verify` is now off by default. A 30-second sample could record a film 9 LU off
  target as finished, and `--no-fast-verify` couldn't undo that afterwards.
- Temp outputs are hidden, so media scanners don't pick up a half-written file.
- `--dry-run` no longer writes a run manifest. Its analysis caches stay.
- `--target-level` keeps the chosen profile's other settings and names its profile from the
  target (`custom-18`).
- MP4 files with cover art or descriptive tags no longer get an in-file stamp, because it
  cost them the cover and their iTunes tags. The sidecar holds their record.

### Fixed

- **The `too_many_channels` skip no longer says no encoder holds more than 5.1.** AAC and Opus do; the message now says why the track can't be kept as it is and names the `--lossy71` values that would level it. A lossy 7.1 track headed for FLAC logs the size cost.
- **7.1 under `--allow-dynamic` or the night profile no longer plays about 14 dB over target.** The 7.1 loudness read set loudnorm's `offset=` to the full gain to target; in linear mode loudnorm ignores it, but in dynamic mode it adds it as extra gain, so a 7.1 clip came out at -5.7 LUFS for a -20 target. The offset now carries only the side channels' gap. Analysis cache version 1.4 drops cached 7.1 readings that hold the old figure. 5.1 and the default constant-gain path were never affected.
- **7.1 no longer fails every sweep after a full measure.** ffmpeg's AC-3 and E-AC-3 encoders stop at 5.1, but 7.1 tracks were still sent to them, so the output check failed after every measure. A track over 5.1 channels now goes to FLAC where the container allows it (under `--allow-codec-change`, as a codec change), and is skipped before the measure with reason `too_many_channels` where it doesn't (MP4, M4V).
- **A failed dialnorm read no longer resets dialnorm for good.** A read that failed for a reason unrelated to the file (a full temp disk, a timeout) was logged and the run went on, so the encoder wrote -31 over the source's value and the file was replaced, exit 0. The file now fails, is left alone and is tried again next run. A track whose frames really hold no dialnorm still gets the encoder's default.
- **`--lra-target` picks the gentlest setting that works.** Its bisection assumed the loudness range falls steadily with stronger compression. It doesn't: compressing the loud parts lets quiet ones back over the LRA gate, so one test clip read 9.5, 20.9, 17.2, 13.1, 9.2, 5.6 LU down the ladder and got `severe` where `gentle` reached the target. It now walks up from the gentle end (one to six reads of the file). A target nothing reaches gets the setting that narrows most, not the strongest, which had widened another clip from 7.8 to 12.7 LU; when none narrows the range by `--tolerance`, the file is levelled without compression.
- **`report`'s computed rate no longer flatters.** It assumed a `dynamic` file landed on target at the profile's range (a test clip called remote-free was really -26 LUFS, LRA 15.4), and added a `compressed` file's pre-compression level to its post-compression gain (14 LU out). Only `linear` stamps and left records are computed now; the rest wait for `--measure`. When files can't be judged, the rate also prints what it would be if they all failed.
- **`rate-sample` rates only the recipe it was asked about.** A file an earlier run had normalised was skipped and then measured anyway, crediting the recipe with that run's work. Those are now left out and counted apart.
- **`--resume` with `--redo-recipe` or `--lra-target`** skipped a file a manifest said was normalised, without looking at what the run asked for.
- **`import-manifest` recorded files the retired script made as the current recipe**, hiding them from `--redo-recipe unversioned`. They are now unversioned.
- **The dialogue estimate read the wrong channel on `6.0(front)` and `6.1(front)`** (a side-front centre and the LFE). They get no figure now, with the reason.
- The CI fixture for the dialogue specs used an `amix` option ffmpeg 4.2 doesn't have.
- **Constant gain is now constant gain on Dolby tracks.** FFmpeg's AC-3 / E-AC-3 decoder applies
  the stream's dynamic-range (DRC) words by default and its encoders write none back, so a
  `--replace` run baked the compression into the file for good while the stamp said `linear`
  (a 20 LU test clip came out at 12 LU). Every decode (measurement, sampling, the normalise pass)
  now uses `-drc_scale 0`. And the encoders write dialnorm -31 unless told otherwise, so a
  re-encoded track lost its source's attenuation while a left-alone file kept it (two files
  6 LU apart ended 7 LU apart the other way on a decoder that honours dialnorm). The source's
  dialnorm is now read and passed to the encoder, recorded as `NEUTRALISER_SOURCE_DIALNORM` and
  shown by `report`. **Recipe is now 2**, and the analysis cache is invalidated (version 1.2):
  measured levels change for these tracks. Files already processed keep recipe 1 and any DRC
  already baked in; `--redo-recipe 1` can level them again but cannot undo it. Only a kept
  original (`--keep-original-audio`) can.
- On ffmpeg older than 5.1 (4.2 was checked), every file failed under the `reference`
  profile: `loudnorm` rejects the profile's loudness range of 50. It now gets 20 there, which
  changes nothing for constant gain. `--limit-db` needs 5.1 or newer, so older builds now
  refuse it up front instead of failing inside ffmpeg. CI runs ffmpeg 4.2.2 and 7.1.
- The `process` run manifest (`.neutraliser-run-manifest.jsonl`) recorded each file's outcome
  only after the whole run finished, so a run stopped part-way (Ctrl-C, SIGTERM, a crash)
  left only `queued` lines and `--resume` had nothing to skip. Outcomes are now written as
  each file finishes.
- `analyze-plex` read a window with no audio (loudnorm's `-inf`, e.g. a failed Plex read) as
  0 LUFS, the loudest possible level. Such windows are now dropped, and a title with too few
  readable windows is left out rather than given an invented level.
- A quiet file whose peaks sat over the ceiling was re-encoded quieter (negative
  capped gain passed the tolerance check). Peak-capped files now need a gain
  towards target of at least `--min-gain`.
- MP4 data named `.mkv` failed on `mov_text` subtitles; the real container is now used.
- Video and subtitle stream metadata was dropped during `--replace`.
- Analysis no longer times out on large files. `ANALYSIS_TIMEOUT` was 300s while
  normalisation had 1800s, despite both decoding the whole audio stream — so any
  file too big to *measure* in five minutes failed before reaching the half hour
  allowed to *process* it. On a NAS over SMB that is an ordinary HD episode: a
  491MB file measures in 162s, so anything past roughly 900MB failed. Observed as
  339 spurious failures in a 4,500-episode run. Both budgets are now 1800s and
  every timeout is overridable via `NEUTRALISER_<PHASE>_TIMEOUT`.
- The timeout message no longer claims the file "may be corrupted or have
  unsupported codec". The usual cause is a large file on a slow mount, and the old
  wording sent people hunting for damage that wasn't there.
- `--replace` lost MKV attachments (subtitle fonts), MP4 cover art and iTunes atoms, and the
  primary track's dispositions other than default.
- `--replace` overwrote a file that was still being written. It now fails with
  `source_changed`.
- SIGTERM and `docker stop` hung while ffmpeg kept running, then orphaned the temp output.
  Exit is now prompt, with code 130 or 143.
- Copy mode wrote directly to the final name and could destroy an earlier `_normalized` file
  on failure.
- `--replace` through a symlink replaced the link and left the real file untouched.
- Output verification now checks every stream, chapters and the primary track's channels,
  so a silent 7.1 downmix is refused.
- `--resume` trusted dry-run and low-disk records, and ignored a changed profile.
- A copy-mode run stopped a later `--replace`; a second `--target-level` was skipped; a
  peak-limited or within-tolerance verdict outlived the options that produced it.
- The measurement cache gave old figures to swapped files and same-named siblings.
- Silent tracks were re-encoded as "0 LUFS".
- Directories with `[`, `{` or `*` in their name read as empty. A relative name with a colon
  was read as an ffmpeg protocol. A file name that isn't valid UTF-8 aborted the whole run.
- An unwritable `HOME`, as under `docker --user`, crashed at startup. A missing ffmpeg now
  gives one error, and an unreadable file fails instead of reading as "no audio".

[0.1.0]: https://github.com/willhs/neutraliser/releases/tag/v0.1.0
