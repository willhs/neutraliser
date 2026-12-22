# Neutraliser

[![CI](https://github.com/willhs/neutraliser/actions/workflows/ci.yml/badge.svg)](https://github.com/willhs/neutraliser/actions/workflows/ci.yml)

> **A personal tool, shared as-is.** I wrote this for my own Plex library and I'm publishing it for feedback. Issues and bug reports are welcome; it isn't set up for contributions (no PR process, and I may not merge or answer promptly). See [Known limits](#known-limits).

**Stop reaching for the remote between every film.** Neutraliser levels the audio across your whole video library — one CLI, no server, no database, no plugin marketplace.

It measures each file with FFmpeg's EBU R128 `loudnorm` filter and moves it to the same perceived loudness with one constant gain. Video is stream-copied, and only the track being levelled is re-encoded, in the source's own codec with 25% more bitrate than it had (AAC, AC-3, E-AC-3). Re-encoding lossy audio still costs a generation, so files already close to target are left alone.

```bash
neutraliser process /media/movies --profile livingroom
```

## What it actually does

Ten films from a real 800-film Plex library, before and after — **16.7 LU of spread reduced to 0.1 LU**:

![Ten real films charted before and after normalisation. Before, they range from -30.4 to -13.6 LUFS; after, all ten sit at -20.0 or -20.1](demo/real-library.svg)

Nothing here is staged. The "before" figures are what Neutraliser recorded in its own
analysis sidecars when it first saw each file; the "after" is an independent `ebur128`
measurement of those same files. `demo/real_library.rb` builds this from any
library Neutraliser has run over — [the method is documented](demo/README.md).

> **Read this as a result from v0.1's first runs (August 2026), not a promise about
> the current defaults.** Those runs used two-pass `loudnorm`, which picks constant
> gain or dynamic compression per file and doesn't record which. Since then constant
> gain has become the default: it doesn't compress (that is opt-in), but it is capped at the profile's
> −1.5 dBTP ceiling, so a quiet-but-peaky film now lands *short* of −20 LUFS (and the
> log says by how much) unless you opt in to `--limit-db` or `--allow-dynamic`. The ten
> films were also picked from files that had been processed, not at random. Expect
> loud-to-quiet jumps to shrink a lot; don't expect every file at −20.0.

Across that library in August, **716 of 804 films (89%) sat within 1 LU of the target**.
That count predates the constant-gain default, so it isn't what a fresh run of today's
defaults is guaranteed to give. The remainder were files added after the run, which is
what `--resume` and the skip-already-normalised stamps are for.

Four **synthetic** clips (pink noise, not films) played back to back — the loud clip after the quiet one is the moment you reach for the remote:

![Perceived loudness across four synthetic clips played back to back. Before normalisation the level steps between -27 and -11 LUFS at each file boundary; after, it holds flat at -20 LUFS](demo/loudness-over-time.svg)

And the same again on synthetic clips, if you'd rather run it yourself than trust someone else's library — 8 files spread over ~19 LU:

![Integrated loudness before and after normalisation: eight files spread across roughly 19 LU converge onto the -20 LUFS target](demo/loudness-before-after.svg)

Re-run on 2026-11-01 with the current constant-gain default: the eight synthetic clips
measured **18.6 LU → 0.2 LU** integrated spread; the four-clip playlist measured
**15.5 LU → 0.3 LU** short-term swing. These steady pink-noise clips have enough peak
headroom to reach target; they don't demonstrate quiet, peaky films. A separate synthetic
transient test reached −36.3 LUFS with a −1.5 dBTP peak, confirming that the peak cap
can leave quiet material short of −20 LUFS ([measurements](demo/README.md#verified-synthetic-rerun)).
Don't take the charts' word for it. [`demo/run.rb`](demo/README.md) and
[`demo/ab.rb`](demo/README.md) regenerate both from scratch, `--source ~/media/movies`
runs them over your own library (on copies; originals untouched), and `ab.rb` also
writes `before.mkv`/`after.mkv` so you can *listen* rather than squint at a line.
Loudness is measured with ffmpeg's `ebur128` filter, not the `loudnorm` filter
Neutraliser uses to decide — so it isn't grading its own homework.

**On a real film clip** at −34.9 LUFS (a 14.7 LU boost — the kind of correction where
artifacts would show up if they were going to):

| | before | after |
|---|---|---|
| Integrated loudness | −34.9 LUFS | −20.2 LUFS |
| Loudness range (LRA) | 12.5 LU | **12.5 LU** — unchanged |
| True peak | −17.8 dBFS | −3.0 dBFS — still clear of the −1.5 dBTP ceiling |
| Audio codec | AAC 162k | AAC 162k |
| Video bitstream | — | **MD5-identical**, stream-copied |

Constant gain is the default today, and compression is opt-in: the dynamic range is preserved exactly, so quiet
scenes stay quiet relative to loud ones. Only the overall level moves. The gain is capped so
true peak stays under the profile ceiling, so a quiet-but-peaky file lands shy of target
(and the run log says by how much) rather than being squashed. Compression is opt-in:
`--lra-target`, `--allow-dynamic`, or the `night` profile. The [vision](docs/philosophy/vision.md) is to level
dialogue and limit loud moments by default; that default hasn't changed yet
([roadmap](docs/work/roadmap.md)). Levelling can't fix mumbled or masked dialogue.

## Why this exists

Plex's older "Normalize Multi-Channel Audio" setting only applies when downmixing. In September 2026 Plex added **Normalize Loudness** and **Boost Dialog** for video (Plex Pass; [announcement](https://forums.plex.tv/t/audio-enhancements-boost-dialog-normalize-loudness/942925)). They work at playback: turning either on makes Plex transcode the audio on every play, and they need client support (at the announcement: mobile, Android TV, Apple TV, Fire TV and Roku; Plex Web and Smart TV apps "coming soon"). Neutraliser works the other way: a one-time change to the file, at the cost of one audio re-encode, after which any client levels the same way, direct play included, with no Plex Pass. They aren't mutually exclusive. The other usual workarounds are client-side band-aids (soundbar night mode, Windows loudness equalisation) or a full transcode-automation platform like Tdarr, which people accurately describe as powerful but annoying to set up for one job.

Neutraliser does the one job: make the library level, leave everything else alone.

## Features

- **Whole-library levelling** — point it at a directory; it walks it, analyses, and normalises
- **Home-theatre profiles** — `reference`, `livingroom`, `night`, tuned for how you're actually listening
- **Source-matched codec, with bitrate headroom** — AAC stays AAC and FLAC stays lossless, with no fixed 256k target. AAC, AC-3 and E-AC-3 are written at 1.25x the source's bitrate (128k stereo AAC becomes 160k, 448k AC-3 becomes 576k; about 14 MB an hour for stereo, 60 MB for AC-3). In my metric tests on four clips of one film this scored slightly higher than the source bitrate; I haven't done listening tests. A second pass does not grow it again. Very low and very high bitrates move to a sensible floor or cap (128k MP3 becomes 192k, stereo AAC tops out at 320k). A lossy re-encode is still one generation of loss ([ADR-0001](docs/design/adr/0001-smart-codec-selection.md))
- **Full stream preservation** — every audio and subtitle track, attachments (subtitle fonts), per-stream metadata (titles, languages), chapters and dispositions survive the round trip, and the original isn't replaced if any go missing. Data streams other than a MOV timecode aren't carried over
- **Won't silently strip Atmos / DTS:X** — ffmpeg can't re-encode object audio, so files whose primary track is Dolby Atmos (E-AC3 JOC, TrueHD) or DTS:X are skipped and logged; `--allow-object-audio-loss` processes them anyway. Detecting them needs **FFmpeg 7.1+**. On anything older you get a warning at the start of each run and files *named* as Atmos are skipped, but an unnamed E-AC3 Atmos track can't be told apart from plain E-AC3 and would be flattened ([detection notes](docs/research/object-audio-detection.md))
- **Leaves 7.1 alone where it can't be kept** — ffmpeg's AC-3 and E-AC-3 encoders stop at 5.1. A 7.1 track in a codec that can hold eight channels (AAC, Opus, Vorbis, FLAC, PCM) is levelled in that codec, no flag needed. One that cannot (AC-3, E-AC-3, DTS, TrueHD) is re-encoded as FLAC where the container takes it (MKV), and only under `--allow-codec-change`, since that changes the codec. FLAC 7.1 is about 3-5x the size of the E-AC-3 7.1 it came from (roughly 3-6 Mbit/s against 0.77-1.5; a two-hour film grows by 2-4 GB; an estimate, not measured on a real film), and many TV clients cannot play multichannel FLAC. `--lossy71 aac` (or `opus`) with `--allow-codec-change` writes a lossy 7.1 as AAC (or Opus) 7.1 instead, at 320-768k (Opus 320-680k); lossless 7.1 still goes to FLAC where the container takes it. Without `--lossy71`, a container without FLAC (MP4, M4V, MOV, AVI) has no encoder for it, so the file is skipped before any measurement with reason `too_many_channels`, and the message names the `--lossy71` values that would work. Opus takes only the 6.1 and 7.1 layouts (not 7.1(wide)); AAC takes any. `--fast` cannot hear a 7.1 track's side channels and lands above target by their share (about 1.7 LU when they are as loud as the rest, 7.9 LU on a generated clip whose sides carry the mix); it warns in the log
- **Safe by default** — writes `*_normalized` copies; originals untouched unless you pass `--replace`. Output is written under a hidden temporary name, checked against the source, then renamed into place, and a file that changes during the run is left alone
- **Fully reversible on request** — `--keep-original-audio` stream-copies the untouched original track into the output as a non-default extra track, so nothing is lost even with `--replace`
- **Every change is recorded** — the normalised track carries `NEUTRALISER_*` tags (profile, linear/dynamic, gain, source codec, measured loudness, date), so the record survives moves and renames; `neutraliser report` reads it back. The exceptions are AVI, and MP4 files with cover art or descriptive tags, where writing them would cost the iTunes tags. Those are recorded in the sidecar only
- **Skips what's already fine** — a file tagged for the same profile is never re-encoded and a `.neutraliser` sidecar caches that check, so a re-run over a processed library costs seconds, not hours
- **Resumable** — interrupted a 500-file run? `--resume` picks up from the manifest, which is written as each file finishes
- **Plex-aware** — `analyze-plex` gives a quick loudness triage across your Plex libraries before you change a single file
- **Big-batch friendly** — `--resume` after interruptions and `--local-stage` for slow network mounts

## Requirements

Or none of these: [run it with Docker](#run-with-docker).

- **Ruby 3.2+** (`ruby -v`). macOS ships 2.6, which is too old: `brew install ruby`, then `export PATH="$(brew --prefix ruby)/bin:$PATH"` (add that line to `~/.zshrc` to keep it). On Ubuntu 24.04 or Debian 13: `sudo apt install ruby-full ruby-bundler`
- **A C compiler**, for one gem. macOS: `xcode-select --install`. Debian/Ubuntu: `sudo apt install build-essential`
- **FFmpeg** with `ffprobe` on your `PATH`. macOS: `brew install ffmpeg`. Debian/Ubuntu: `sudo apt install ffmpeg`. Works from 4.2 (CI runs 4.2.2 and 7.1); **7.1 or newer** is what detects Atmos / DTS:X (many Linux releases ship older, so use Docker there), and `--limit-db` needs 5.1 or newer. On anything older than 5.1 the `reference` profile asks `loudnorm` for a loudness range of 20 instead of 50, which only matters with `--allow-dynamic`
- *(Optional)* a Plex token in `.env` for `analyze-plex`

## Installation

Neutraliser is **run from source** for v0.1 — it isn't on RubyGems yet.

```bash
git clone https://github.com/willhs/neutraliser.git
cd neutraliser
bin/setup
bundle exec neutraliser process --dry-run /path/to/movie.mkv
```

`bin/setup` checks the requirements above, says what is missing, and installs the gems inside the clone (`vendor/bundle`, so no `sudo`; delete the folder to remove everything). The last line is your first result: it measures one file and says what it would do, changing no media. It reads the whole audio track, so allow a few minutes for a film.

Every example below is written as `neutraliser …`. From a clone, type `bundle exec neutraliser …` inside the `neutraliser` folder, with full paths to your files.

<details>
<summary>Prefer a real <code>neutraliser</code> on your PATH?</summary>

Build and install the gem locally:

```bash
gem build neutraliser.gemspec
gem install ./neutraliser-0.1.0.gem
neutraliser --help
```

</details>

### Run with Docker

No Ruby needed. The image bundles Ruby 3.2 and FFmpeg 7.1+ (required for Atmos/DTS:X detection) and is published to GHCR on every push to `main`:

```bash
# See what it would do; changes no media
docker run --rm -v /path/to/movies:/media ghcr.io/willhs/neutraliser:latest \
  process --dry-run /media

# Then level in place
docker run --rm -v /path/to/movies:/media ghcr.io/willhs/neutraliser:latest \
  process --replace --resume /media
```

- **Media volume**: mount your library at `/media` and give paths as the container sees them (`/media/...`, not the host path); the working directory is `/media`, and sidecars and the `.neutraliser-run-manifest.jsonl` are written next to the files, so the mount must be writable.
- **File ownership**: the image runs as root by default, so copies, sidecars and the manifest come out owned by root (`--replace` keeps each file's owner). Add `--user $(id -u):$(id -g)` to write as yourself. Logs then go to stdout only, and each run starts with a harmless `Warning: not keeping a log file (Permission denied @ dir_s_mkdir - /.local)`.
- **`--resume`**: skips files already completed in the manifest, so a stopped container can be re-run with the same command. `docker stop` stops cleanly: the original stays as it was and the temp output is removed.
- **Timeouts**: pass `-e NEUTRALISER_ANALYSIS_TIMEOUT=3600` (also `NEUTRALISER_NORMALIZATION_TIMEOUT`, `NEUTRALISER_QUICK_TIMEOUT`, `NEUTRALISER_PROBE_TIMEOUT`, in seconds) for slow storage such as NAS disks.
- **Build it yourself**: `docker build -t neutraliser .`

A RubyGems release (and possibly a Homebrew tap) will follow once v0.1 has had some real-world mileage — see [CHANGELOG.md](CHANGELOG.md).

## Quick start

**Supported files:** `.mkv`, `.mp4`, `.m4v`, `.mov`, `.avi`, `.wmv`, `.flv`, `.webm`. Anything else is left alone; a directory run doesn't mention it. A `.ts`, `.m2ts` or `.mpg` recording can be remuxed first without re-encoding: `ffmpeg -i show.ts -map 0:v -map 0:a -c copy show.mkv` (subtitles are left behind).

```bash
# See what a file's loudness actually is — changes no media
neutraliser process --dry-run movie.mkv

# Normalise one file (writes movie_normalized.mkv alongside it)
neutraliser process movie.mkv

# Normalise a whole library
neutraliser process /media/movies

# ...in place, once you trust it
neutraliser process --replace /media/movies
```

`process` is the default command, so `neutraliser movie.mkv` works too.

## Examples

**Audit before you commit.** Get a rough sense of the spread across a Plex library:

```bash
neutraliser analyze-plex --library "Movies" --output-format table
```

Treat the output as a rough triage tool, not a verdict — it judges each title from a
60-second sample, which can sit several LU from the film's true integrated loudness.
`process` measures files in full.

**Dry-run a directory** to see which files would be touched and by how much:

```bash
neutraliser process --dry-run /media/tv/some-series
```

**Level a large library overnight**, in place, with the default constant-gain pass (resumable, and it skips files already at target):

```bash
neutraliser process --replace /media/movies
```

**Resume after an interruption** — a dropped SMB mount, a reboot, a Ctrl-C:

```bash
neutraliser process --replace --resume /media/movies
```

**Night listening** — a tighter dynamic range so quiet dialogue stays audible without explosions waking the house:

```bash
neutraliser process --profile night --replace /media/movies
```

**Compress the loudest swings, only where a file needs it** (off unless you ask). Files whose loudness range is over 12 LU are compressed just enough to get under it, then levelled to -20 LUFS like any other; the rest get plain constant gain. Try `--dry-run` first to see which setting each file would get, and add `--centre-boost 3` to favour dialogue on 5.1:

```bash
neutraliser process --dry-run --lra-target 12 movie.mkv
neutraliser process --lra-target 12 --centre-boost 3 movie.mkv
```

On the synthetic 5.1 clip in `spec/support/lra_fixture.rb` (pink-noise scenes, loudness range 15.3 LU) this takes the range to 10.0 LU at `--lra-target 12`, and to 7.9 LU with `--centre-boost 4`. Those are measurements, not a claim about how any film sounds; the table is in [the fixture note](docs/research/compression-ladder-fixtures-2026-11.md). Compression is applied once: a file stamped `compressed` is skipped on later runs, and a file normalised earlier without compression is picked up if its recorded range is over the target.

**The levelling ladder** (opt-in for now, `--ladder`): do the least that works for each file. Constant gain when the file reaches its target within the peak ceiling; plus a peak limiter (up to 6 dB) when peaks block the gain; plus compression when its loudness range is over 13 LU. A DTS / TrueHD or Atmos track is converted and levelled only under `--allow-codec-change` / `--allow-object-audio-loss`. `--limit-db` and `--lra-target` override each rung. The target can be the whole programme (the profile or `--target-level`) or the dialogue (`--anchor dialogue`, default -27 LUFS, read from the centre channel of a 5.1 / 7.1 mix; stereo and mono files aim their programme 3 LU above it). Files are stamped recipe 3, and `report` shows which rung each took:

```bash
neutraliser process --dry-run --ladder /media/movies
neutraliser process --ladder --anchor dialogue --target-level -27 --replace /media/movies
neutraliser report /media/movies   # Rungs: 1-gain=..., 2-limiter=..., 3-compress=..., +convert
```

Under a programme anchor the profile name doesn't change, so files already levelled for it are left alone; `--redo-recipe 2` re-levels them with the ladder. A dialogue anchor is a new target (`dialogue-27`), so it levels every file again. `--allow-dynamic`, `--fast` and the `night` profile replace the ladder for their run.

**Hit an exact LUFS target** instead of a named profile:

```bash
neutraliser process --target-level -18.0 movie.mkv
```

**Be stricter about what counts as "already fine"** (default tolerance is 1.0 LU):

```bash
neutraliser process --tolerance 0.5 /media/movies
```

**Processing over a slow or high-latency mount?** Stage files to local disk first:

```bash
neutraliser process --local-stage --replace /mnt/nas/movies
```

**Re-run over an already-levelled library.** Sidecars make this cheap, so it suits a cron job that catches newly added files. A file still being copied in is left alone (it fails with `source_changed`) and picked up next time. Use `--lock-file` so a slow run and the next one don't overlap:

```bash
neutraliser process --replace --lock-file /tmp/neutraliser.lock /media/movies
```

## Profiles

| Profile | Target | True peak | LRA | Use it for |
|---|---|---|---|---|
| `reference` | −23 LUFS | −1.5 dBTP | unlimited (used only with `--allow-dynamic`) | Full home-theatre / AVR setups where you want the mix's original dynamics |
| `livingroom` *(default)* | −20 LUFS | −1.5 dBTP | 12 (used only with `--allow-dynamic`; constant gain ignores it) | TVs and soundbars — general viewing. Start here |
| `night` | −16 LUFS | −1.5 dBTP | 10 | Quiet listening: louder overall, compressed range, no explosive peaks. A compression profile — implies `--allow-dynamic` |

Higher (less negative) LUFS = louder. Lower LRA = less difference between the quietest and loudest moments.

```bash
neutraliser profiles --verbose
```

Any numeric `--target-level` overrides the profile's LUFS while keeping the rest of its settings.

## How it works

1. **Skip check** — a file whose primary audio track (or container) carries a `NEUTRALISER_PROFILE` tag for this profile has already been done, wherever it lives now. A `.neutraliser` sidecar (size + mtime + profile) caches that answer.
2. **Measure** — an FFmpeg `loudnorm` analysis pass measures integrated loudness, true peak, and loudness range. Results are cached, so re-analysis is free.
3. **Decide** — within `--tolerance` of the profile target? Skip it. Otherwise, pick an output codec that matches the source ([ADR-0001](docs/design/adr/0001-smart-codec-selection.md)).
4. **Normalise** — applies a constant gain (an ffmpeg `volume` filter) computed from the measured values, capped so true peak stays within the profile ceiling. With `--allow-dynamic` (or the `night` profile) a second `loudnorm` pass is used instead, which may fall back to dynamic compression. Video is stream-copied — it is never re-encoded. Chapters, subtitles, and per-stream metadata are mapped across explicitly.
5. **Write** — to a hidden temporary file beside the target. Duration, every stream, chapters and the track's channel count are checked against the source, then one rename puts it at `*_normalized.<ext>`, or over the original with `--replace`. Through a symlink, `--replace` updates the real file and keeps the link. It does break hard links: the old copy stays under its other names, so a library hard-linked to a torrent client's folder takes up the space twice. The same ffmpeg pass writes the `NEUTRALISER_*` tags ([tag schema](docs/ops/data_contracts.md)), and the sidecar is updated.

`--fast` (requires `--allow-dynamic` or the `night` profile) collapses steps 2 and 4 into a single dynamic-mode pass: roughly 30% quicker, but it never measures first, so it **compresses every file, including ones already at target**. Not recommended for a whole library; use it for files you already know need dynamic compression ([ADR-0002](docs/design/adr/0002-performance-flags.md) has the benchmarks).

## Commands

### `process PATH`

Normalise a file or every video under a directory.

| Option | Default | Description |
|---|---|---|
| `--profile` | `livingroom` | `reference`, `livingroom`, or `night` |
| `--target-level` | — | Explicit LUFS target, overriding the profile |
| `--tolerance` | `1.0` | Skip files already within this many LU of target |
| `--replace` | `false` | Overwrite originals instead of writing `*_normalized` copies |
| `--dry-run` | `false` | Analyse and report only; no media changes. It leaves its measurements in `*.loudnorm_*.json` caches so the real run doesn't repeat them, but writes no run manifest |
| `--cache` / `--no-cache` | on | Cache loudness analysis results |
| `--fast-verify` / `--no-fast-verify` | off | Skip a file when a 30-second sample from its middle looks within tolerance. Saves a full measurement, but a sample can misjudge a whole film, and the file is then recorded as finished |
| `--resume` | `false` | Skip files already finished per `.neutraliser-run-manifest.jsonl` under the same profile, target and `--replace` setting. Everything else is checked again |
| `--allow-dynamic` | `false` | Let `loudnorm` compress dynamics when it needs to. Default is constant gain only. Implied by the `night` profile |
| `--keep-original-audio` | `false` | Keep the untouched original primary audio as an extra, non-default track titled `<title> (original, not normalised)`, after the normalised one. Costs file size; makes processing reversible. A re-run never adds a second copy |
| `--allow-object-audio-loss` | `false` | Process files whose primary track is Atmos / DTS:X anyway. Re-encoding drops the object audio (plain 5.1/7.1 out); each such file logs a warning. Default skips them with reason `object_audio` |
| `--min-gain` | `--tolerance` | A peak-capped file is re-encoded only if the gain **towards** target is at least this many dB; otherwise skipped (`peak_limited`) |
| `--ladder` / `--no-ladder` | off | **The levelling ladder** (recipe 3): constant gain, then a limiter up to 6 dB (`--limit-db`), then compression over 13 LU (`--lra-target`), each only when the file needs it. Rung 2 is left out on ffmpeg before 5.1 and rung 3 under `--fast-verify`, with a log line; `--allow-dynamic`, `--fast` and `night` replace the ladder for that run |
| `--anchor` | `programme` | With `--ladder`: `programme` aims the whole mix at the profile / `--target-level`; `dialogue` aims each file's dialogue (centre-channel estimate) at `--target-level` (default `-27`), one more read of the centre channel per surround file. Not combinable with `--fast-verify` |
| `--limit-db` | `0` (`6` with `--ladder`) | Let a peak limiter take up to N dB off overshooting peaks so quiet-but-peaky files can reach target. Off = strict constant gain. Such files are stamped `limited` and reported; not combinable with `--allow-dynamic`/`--fast`/`night` |
| `--redo-recipe` | none | Process files again when an older recipe made them: comma-separated numbers, or `unversioned` for files stamped before recipes existed. Without it a file counts as done whatever recipe made it, so a new default never re-levels a library by itself |
| `--redo-side-channels` | off | Process 7.1 (more than six channel) files again when they were levelled, or left within tolerance, before 7.1 was metered over all eight channels (before 2026-11-15 12:40 UTC; the stamp's `NEUTRALISER_DATE`). Those files read low and landed over target, and carry the recipe a run writes, so `--redo-recipe` cannot name them. A file already within tolerance on the new reading is left alone. Preview with `--dry-run`; see `docs/ops/runbook.md` |
| `--verify-level` | off | **Check the landing before publishing.** Read the output's levelled track back with ebur128 (not the loudnorm filter the gain is decided with) before it replaces anything, and fail the file with reason `level_mismatch`, original untouched, when it landed more than 2 LU from where the plan said: the target, less any peak-cap shortfall the log reports. Costs one more decode of the track per file (below). The reading is kept for `report`. A rejected file is not encoded again by a later run that would level it the same way. See [Checking the landing](#checking-the-landing---verify-level) |
| `--retry-level-mismatch` | off | Level again a file whose output `--verify-level` rejected on an earlier run with the same settings and version (otherwise it is left alone as `level_mismatch`) |
| `--lra-target` | off | **Opt-in compression.** When a file's loudness range is over N LU (by more than `--tolerance`), run it through `acompressor` first, using the gentlest of six settings that brings the range down to N, then level to the profile target as usual. Stamped `compressed` with the setting and the range before and after. Costs one to six extra reads of the file to choose the setting (one when the gentlest does it, six when none does); `--dry-run` shows the choice. A target no setting reaches gets the setting that narrows the range most, logged as not reached, or no compression at all when none narrows it by `--tolerance`. Not combinable with `--allow-dynamic`/`--fast`/`--fast-verify`/`night` |
| `--centre-boost` | off | With `--lra-target`: lift the centre (dialogue) channel of a 5.1 primary track by N dB (0 to 12) before compressing. Skipped, with a log note, for any other layout |
| `--allow-codec-change` | `false` | Process files whose codec can't be re-encoded to itself (DTS, TrueHD ... become FLAC/E-AC3). Default skips them with reason `codec_change`. A 7.1 DD+ (or any AC-3 / E-AC-3 / DTS / TrueHD track over 5.1 channels) goes to FLAC under it, in containers that take FLAC: about 3-5x the size of the E-AC-3, and many TV clients cannot play multichannel FLAC (see `--lossy71`); AAC, Opus, Vorbis, FLAC and PCM 7.1 need no flag. PCM in any byte order (Blu-ray `pcm_s24be`) is lossless, so it goes to FLAC in MKV without the flag |
| `--lossy71 aac\|opus` | off | With `--allow-codec-change`: a 7.1 / 6.1 track ffmpeg can't write in its own codec (E-AC-3, AC-3, DTS) becomes AAC or Opus 7.1 instead of FLAC, and is levelled in MP4 / M4V / MOV / AVI too (Opus not in MOV / AVI). Lossless 7.1 (TrueHD, PCM, FLAC, DTS-HD MA) keeps FLAC where the container takes it. Without `--allow-codec-change` it only changes the skip reason to `codec_change` |
| `--min-free-gb` | off | Skip a file while the output volume has less than N GiB free (or less than the file's size); reason `low_disk` |
| `--abort-free-gb` | off | Stop the run, exit `4`, when the output volume has less than N GiB free |
| `--lock-file` | off | One run at a time per lock file; exit `3` if another run holds it |
| `--fast` | `false` | Single-pass normalisation — quicker, always dynamic, so it errors unless `--allow-dynamic` or `night` is set |
| `--local-stage` | `false` | Copy to local disk before processing; helps on slow mounts |
| `--linear-only` | `false` | Deprecated no-op (constant gain is now the default); prints a warning |

The run summary reports `linear=N, dynamic=N, limited=N` counts (plus `compressed=N` when `--lra-target` compressed any); each file that went Dynamic logs a warning, and each peak-capped file logs how many LU it landed short of target.

Exits `1` if any file fails, so batch runners can detect partial failure, `3` if `--lock-file` is held by another run, `4` if the run stopped on `--abort-free-gb`, and `130` or `143` if stopped by Ctrl-C or SIGTERM.

Each run also logs to `~/.local/share/neutraliser/logs/`, when that's writable.

A run killed with SIGKILL, or a power cut, can leave a hidden `.<name>_neutraliser_<hex>.<ext>` file behind. The next run over that folder lists any it finds, and they're safe to delete once no run is active.

`neutraliser import-manifest MANIFEST --root DIR` marks files that the retired `neutralise.sh` already leveled (its `manifest.jsonl`) as processed, so a first run doesn't re-measure them. `--trust-legacy` also accepts old entries that recorded no size or mtime, which can't be checked against the file; `--dry-run` only counts. See the [parity audit](docs/research/prod-parity-audit-2026-10.md).

**Large files on slow mounts.** Measuring and normalising each decode the whole
audio stream, and both are allowed 30 minutes by default. If you hit
`timed out after 1800s` on very large files or a slow mount, raise the limits:

```bash
NEUTRALISER_ANALYSIS_TIMEOUT=3600 NEUTRALISER_NORMALIZATION_TIMEOUT=3600 \
  neutraliser process /media/tv
```

### Checking the landing (`--verify-level`)

Every serious levelling bug so far was a file landing somewhere other than the plan said, found by a review after it shipped. `--verify-level` reads each output before it takes the real name, so such a file fails instead (`Failed by reason: level_mismatch=1`, exit `1`) and the original stays as it was. A passing file logs `Level check: landed -20.1 LUFS, -0.1 LU from the plan's -20.0 LUFS (read in 11.2s)`, and its reading goes into the `.neutraliser` sidecar, where `report` uses it as the file's final level: limited, compressed and dynamic files, which `report` otherwise cannot place without `--measure`, are judged too.

- **What it catches.** A gap between plan and result. Put back for a test, the two 7.1 bugs (metering six of eight channels; the dynamic-mode offset that added the gain twice) are caught. A wrong plan the output follows is not (an uncapped dialogue aim), nor is a change of dynamics at the right level (Dolby DRC baked in on decode).
- **What it fails that may not be a bug.** A limiter on a file whose peaks carry much of its loudness takes more off than the plan allows for: a generated click track landed 3.8 LU short and failed. On generated clips every other mode landed within 0.4 LU of its plan.
- **Found by it.** A 7.1 whose side channels carry the loudness landed 13 LU under target under `--allow-dynamic` (-33.1 LUFS for -20 on a generated clip); fixed, it lands at -18.3. Not fixed yet: the same clip under the night profile lands 2.5 LU over (-13.5 for -16), which the check rejects. A film-shaped 7.1 lands within 0.6 LU under both.
- **A rejected file on the next run.** The mismatch is deterministic (same file, same settings, same version, same landing), so the `.neutraliser` sidecar keeps it: a `left` record with reason `level_mismatch` and the original's measured levels, plus the settings it was levelled with, the neutraliser version and the rejected reading. The next run that would level the file the same way does not measure or encode it: it logs `Skipping '<file>': its output failed the level check on an earlier run` with the landing and the gap, counts it as `Left alone by reason: level_mismatch=1` and exits `0`. It is tried again once the file changes (size or mtime), the levelling settings change (profile, target, recipe, `--allow-dynamic`, `--fast`, `--limit-db`, `--lra-target`, `--centre-boost`, `--lossy71`), a new neutraliser version runs, or with `--retry-level-mismatch`. This holds with or without `--verify-level` on the later run: the file is known to land off its plan.
- **In `report`.** A rejected file is `untouched` (it is), listed under `left alone: level_mismatch=N` with its measured levels, and counted on its own line: `Failed the level check, not published: N`. The TSV's `left_reason` is `level_mismatch` and `left_message` gives the landing.
- **Cost.** One more decode of the levelled track. On 20-minute generated clips on a MacBook (local disk): 11.3 s for 5.1 AC-3 448k (run 70-74 s, so +14-18%), 3.5 s for stereo AAC 192k (run 35 s, +10%); about 34 s and 10 s per hour of audio. It reads the whole file, so on a network mount it costs another read of the file over the network too.
- **Off by default** until a production sweep shows no false rejections.

### Keeping the original audio (`--keep-original-audio`)

Off by default. With it, one output file carries both versions of the main audio track:

1. the normalised track, first and set as the default, so players pick it;
2. the original, a bit-exact stream copy (same audio packets, no re-encode), not default, titled `<title> (original, not normalised)`.

Other audio tracks, subtitles and chapters are untouched, and the original keeps its language tag. In MP4/M4V/MOV, which have no stream title, the label is stored as the track's handler name.

**Switching tracks:** use the player's audio-track menu and pick the one marked "(original, not normalised)". Players differ in what they show for MP4 labels.

**Disk cost:** about one extra copy of the main audio track: roughly 0.1–1.5 GB for a two-hour film, depending on the codec (a lossless TrueHD/DTS-HD track is at the top of that range). Video is not duplicated.

**Re-runs:** an already-normalised file is skipped, and a file that already holds a kept original never gets a second one. There is no undo command: to go back, remux the original track out with ffmpeg.

This is proved with real-ffmpeg round-trip specs (MKV and MP4, audio hashes compared) but **has not been tested on Plex or other clients**.

### `analyze-plex`

Loudness triage across your Plex movie and TV libraries, modifying nothing. Reads audio over Plex's own stream, so it doesn't need filesystem access to the media. TV libraries are read episode by episode (`Show S01E02 Title`).

**How well tested:** movie libraries have been measured against a real Plex server. TV libraries, and 7.1 titles (read with all eight channels when Plex lists `audioChannels`, as `process` does), are covered only by a fake Plex server in the specs (`spec/plex_fake_server_spec.rb`), so report anything odd on a real one.

**What it can and can't tell you:** by default each title is *sampled* (five 60-second windows spread across the runtime, combined on energy), and a sample can't support a ±1 LU verdict. Measured against full readings on 10 real films, five windows read up to 6.5 LU quieter (and once 1.0 LU louder) than the truth and were within 1 LU on only half of them ([the numbers](docs/research/plex-sampling-error-2026-10.md)). So a sampled title gets a verdict ("Too Loud" / "Too Quiet") only when its whole error range is clear of the tolerance band; everything else is reported as **Unclear**, with the range the true level could be in. Use `--full` to measure each title end to end (what `process` sees): accurate, but it reads the whole file over HTTP, about 2 to 7 minutes per film.

| Option | Default | Description |
|---|---|---|
| `--server-url` | `http://localhost:32400` | Plex server URL |
| `--token` | `$PLEX_TOKEN` | Plex auth token (falls back to `.env`) |
| `--library` | all video libraries | Restrict to one library |
| `--output-format` | `table` | `table`, `csv`, or `json` |
| `--sample-percent` | `100` | Analyse only N% of files — useful on huge libraries |
| `--profile` | `livingroom` | Profile to measure against |
| `--tolerance` | `1.0` | Files within this many LU count as OK |
| `--full` | off | Measure every title end to end instead of sampling. Slow; gives a firm OK / Too Loud / Too Quiet for each |

Copy `.env.example` to `.env` and add your token. Only `analyze-plex` reads that file, and only `PLEX_TOKEN` and `PLEX_SERVER_URL` from it, so a stray `.env` in a media folder does nothing. The token is passed to ffmpeg as a request header, so while a title is being sampled it is visible in `ps` to other users on the same machine. See [docs/design/plex-analysis-guide.md](docs/design/plex-analysis-guide.md).

### `report PATH`

Reads the `NEUTRALISER_*` tags from every video under PATH (or one file) with ffprobe and changes nothing. By default it prints counts: normalised linear, limited, compressed (only when there are any), normalised dynamic, untouched, the profile mix, the recipe mix and the ladder rung each file took (`1-gain`, `2-limiter`, `3-compress`, `dynamic`, with `+convert` when the codec changed or object audio was flattened; read from the stamp, so files made before the ladder get one too), then the remote-free rate. `tsv` has it as the last column, `rung`, and `json` as each file's `rung`.

**Untouched files say why.** A file a run looked at and left alone is recorded in the `.neutraliser` sidecar: peak-limited (with its measured levels), Atmos / DTS:X, a DTS / TrueHD codec change, more than 5.1 channels in a container with no encoder for it, or already within tolerance (with its levels). `report` shows the reason, and the levels in `tsv` and `json`. Files from before recipes were stamped show as `unversioned`.

**Remote-free rate.** The share of files you could watch without reaching for the remote: within `--within` LU (2) of their target loudness and at or under `--lra-limit` LU (12) of loudness range. By default the final levels are *computed* from each file's record (a constant-gain file moves by its gain; a file left alone is as measured), which is cheap but an estimate, and a file whose record can't give them (`limited`, `compressed` and `dynamic` ones, whose landing only the file can show, unless `process --verify-level` read it when it wrote the file; or one with no record) is counted as not judged, with what the rate would be if all of those failed printed beside it. `--measure` reads every file instead (slow: it decodes each one).

| Option | Default | Description |
|---|---|---|
| `--format` | `summary` | `summary` (counts), `tsv` (one row per file on stdout, counts on stderr) or `json` (counts plus every file's tags) |
| `--measure` | off | Measure each file's loudness as it is now instead of computing it from the record |
| `--dialogue` / `--no-dialogue` | dialogue | With `--measure`, also estimate each file's dialogue level (below) |
| `--within` | `2.0` | Remote-free: loudness within this many LU of the target (also the dialogue tolerance) |
| `--lra-limit` | `12.0` | Remote-free: loudness range at or under this many LU |
| `--dialogue-target` | `-27.0` | Dialogue-anchored remote-free: dialogue within `--within` LU of this many LUFS |
| `--ldr-limit` | `5.0` | Dialogue-anchored remote-free: programme at most this many LU above the dialogue |
| `--profile` | `livingroom` | Target for files with no record (only judged under `--measure`) |

**Dialogue estimate (read-only, `--measure` and `rate-sample`).** Dialogue is what you follow a film by, and a film's programme loudness says little about it: a loud action film and a quiet drama at the same programme level can have dialogue 10 LU apart. With `--measure`, `report` also prints, per file, the file's dialnorm (read from an AC-3 / E-AC-3 track, or carried over by a run; `-31` is the encoder's default, usually just "unset"), an estimated dialogue level, **which method produced it**, and the *loudness above dialogue*: programme minus dialogue, the figure EBU R 128 s4 calls LDR. It then prints a second remote-free rate beside today's, anchored on dialogue: dialogue within `--within` LU of `--dialogue-target` (-27 LUFS) and the programme no more than `--ldr-limit` (5) LU above it. Nothing is changed, and no default moves; this is for seeing how a library looks on that anchor before deciding.

- **5.1 and 7.1: centre channel.** The centre channel read with the same EBU R 128 measurement as everything else, no new dependency. Film mixes keep speech there, but effects and score can leak in and it reads high by as much as they outweigh the speech: -0.7 to +3.4 LU on the research's synthetic film-shaped mixes, +18.7 LU on the worst one tried (real films are untested). A high reading also understates the loudness above dialogue. Confidence: medium. It cannot say how much of the file is speech, so the speech share is blank.
- **Stereo and mono: no figure.** Speech and background can't be separated by channel, so these files get the reason and are counted as not judged, not a bad number. A voice-activity gate would give them a low-confidence one; see [ADR 0003](docs/design/adr/0003-optional-voice-gate-for-dialogue.md) for how that would be carried (an optional extra, not built).
- Costs one more decode of the centre channel per file; `--no-dialogue` skips it. The dialogue level is read from the file as it is now, so on a processed file it has moved with the gain; the loudness above dialogue does not.

```bash
neutraliser report /media/tv
neutraliser report /media/tv --format tsv > tv-report.tsv
neutraliser report /media/tv --measure
```

### `rate-sample ROOT [ROOT...]`

Tries a recipe on copies of a random sample of files and prints its remote-free rate, so a recipe can be judged before it is run over a library. The sample is shared equally between the roots (say `/media/tv` and `/media/movies`) so a few films are not drowned by thousands of episodes. The files are copied to a scratch folder, processed there with `--replace`, measured, and the copies deleted. A file an earlier run already normalised is skipped, so it is left out of the rate and counted apart: the rate is only of what the recipe did. The library is only read, and a scratch folder inside a root is refused. The seed is printed so a sample can be repeated. Needs room for the sample plus one more copy of its biggest file.

| Option | Default | Description |
|---|---|---|
| `--sample` | `20` | Files to sample |
| `--seed` | random | Repeat a sample |
| `--plan` | off | List the files that would be copied and their size; copy nothing |
| `--work-dir` | system temp | Where the copies go; `--keep` keeps them |
| `--measure` / `--no-measure` | measure | Measure the copies, or compute from their records |
| `--profile`, `--target-level`, `--tolerance`, `--allow-dynamic`, `--ladder`, `--anchor`, `--limit-db`, `--lra-target`, `--min-gain`, `--allow-codec-change`, `--lossy71`, `--allow-object-audio-loss` | as `process` | The recipe under test |
| `--within`, `--lra-limit` | `2.0`, `12.0` | The remote-free limits |
| `--dialogue` / `--no-dialogue`, `--dialogue-target`, `--ldr-limit` | on, `-27.0`, `5.0` | The dialogue estimate and its anchor, as in `report --measure`; prints each copy's dialogue level and a dialogue-anchored rate beside the usual one |

```bash
neutraliser rate-sample /media/tv /media/movies --sample 30 --plan
neutraliser rate-sample /media/tv /media/movies --sample 30 --seed 7 --allow-dynamic
```

AVI can't hold custom tags, and MP4 files with cover art or descriptive tags keep their iTunes tags rather than take ours, so these always show as untouched. Their skip state lives only in the sidecar.

### `profiles`

List the built-in profiles and their targets. `--verbose` adds descriptions.

### `cache`

- `neutraliser cache stats PATH` — cache counts and storage for a directory
- `neutraliser cache clean PATH [--max-age DAYS]` — drop cache entries older than `--max-age` (default 30)

### `version`

Print the installed version.

## Alternatives

Worth knowing about, because they may fit you better:

- **[ffmpeg-normalize](https://github.com/slhck/ffmpeg-normalize)** — the general-purpose loudness normaliser. More normalisation algorithms (EBU R128, RMS, peak), a Python API, and it handles audio files as well as video. Reach for it if you want a flexible library rather than a library-levelling tool; Neutraliser is narrower and knows about Plex, home-theatre profiles, and resumable batch runs.
- **[Tdarr](https://github.com/HaveAGitGat/Tdarr)** / **Unmanic** — full transcode-automation platforms with a server, worker nodes, a database, and a plugin ecosystem. Normalisation is achievable via a community flow. Excellent if you want a general library-processing pipeline; heavy if all you want is level audio.
- **[sickbeard_mp4_automator](https://github.com/mdhiggins/sickbeard_mp4_automator)** — Sonarr/Radarr post-processing that standardises containers, codecs, and tags, with normalisation as one feature among many.

## Development

CI runs RSpec (including real-media round trips) against static FFmpeg 4.2.2 and 7.1 builds on Ruby 3.2, plus RuboCop. Existing lint debt is recorded in `.rubocop_todo.yml`; remove exclusions as it is cleaned up.

```bash
git clone https://github.com/willhs/neutraliser.git
cd neutraliser
bundle install
bundle exec rspec
bundle exec rubocop
```

Don't use `bin/setup` here: it leaves the test and lint gems out. If you already ran it, `bundle config unset without && bundle install` brings them in.

Architecture, design decisions, and benchmarks live in [`docs/`](docs/index.md) — start with [docs/design/architecture.md](docs/design/architecture.md).

## Known limits

- **A personal tool**: tested on my own movie library and a Plex server; TV libraries and other clients are lightly tested (see `analyze-plex` and `--keep-original-audio` notes above).
- **Audio only, one track**: only the primary audio track is levelled; video is copied untouched.
- **Lossy re-encode costs a generation**: AAC, AC-3 and E-AC-3 tracks are re-encoded once; files already near target are left alone.
- **7.1**: ffmpeg's AC-3/E-AC-3 encoders stop at 5.1. Over-6-channel E-AC-3 / AC-3 / DTS tracks become FLAC (about 3-5x the size) in MKV only under `--allow-codec-change`; in MP4/M4V/MOV/AVI they are skipped (`too_many_channels`) unless `--lossy71 aac|opus` is given too. `--lossy71 aac` on a 7.1(wide) or 6.1 track writes AAC with its channel layout in a Program Config Element, not a standard AAC configuration (standard 7.1 gets one); many hardware players ignore it and may play the wrong channels or nothing. `--lossy71 opus` cannot take 7.1(wide): in MKV the track becomes FLAC (the log says why), elsewhere it is skipped. A real E-AC-3 7.1 file has not been tested (ffmpeg cannot make one), nor has playback on any real player; the route is proved on FLAC 7.1 in MP4.
- **Skipped by default**: Atmos / DTS:X (`object_audio`), DTS and TrueHD (`codec_change`), and peak-limited files that can't move enough (`peak_limited`). Each skip has a flag to override and shows in `report`.
- **FFmpeg**: CI tests 4.2.2 and 7.1 only. Atmos / DTS:X detection needs 7.1+; `--limit-db` needs 5.1+.
- **Run from source or Docker**: not on RubyGems.
- **No listening tests**: quality claims come from metrics (ViSQOL, loudness meters), not ears.

## Contributing

This is a personal project shared as-is, so there is no pull request process and PRs may go unreviewed. Issues are welcome. Bug reports are most useful with the FFmpeg version (`ffmpeg -version`), the command you ran, and the source file's audio codec (`ffprobe -hide_banner file.mkv`).

## Licence

[MIT](LICENSE) © Will Hardwick-Smith
