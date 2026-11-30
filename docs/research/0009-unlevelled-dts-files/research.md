---
id: unlevelled-dts-files
type: note
purpose: "Why The Office (US) S03E06 and other DTS / TrueHD files were never levelled, how many there are across the library, and the fix: a read-only scan of every file on the NAS on 2026-11-30"
scope:
  - "Every video file under the production library roots (9,793 after dropping recycle bins and macOS ._ files), probed read-only with ffprobe"
  - "What production runs: the media-server driver, its docker image and its ffmpeg build"
  - "Every record a run leaves: NEUTRALISER_* stamps, .neutraliser sidecars, per-folder run manifests, the retired script's manifests"
non_goals:
  - "No loudness measured here beyond what research notes already hold; which DTS files are actually off target is not known"
  - "No library file written; the driver was not started"
tags: ["research", "production", "dts", "codec", "coverage"]
related:
  - "docs/research/office-s03-volume-spread-2026-11.md"
  - "docs/research/prod-parity-audit-2026-10.md"
  - "docs/design/adr/0001-smart-codec-selection.md"
---

# Why some DTS files were never levelled

Will heard The Office (US) S03E06 play quiet. It measures -22.9 LUFS against the -20 target, and
no run has changed it.

## Answer

**The cause is not a missing decoder.** Production runs the CLI as a docker image, and the
image's ffmpeg decodes DTS, DTS-HD, TrueHD and MLP (checked with `ffmpeg -decoders` inside the
image). Only the NAS host's own ffmpeg lacks DTS, and it also lacks E-AC-3 and TrueHD. Nothing in
the sweep uses the host ffmpeg. It only affects measurements run by hand on the NAS.
(Confidence: **verified**.)

Three things together left S03E06 alone:

1. **Default runs don't touch DTS on purpose.** ffmpeg can't encode DTS, so re-levelling it
   means changing the codec. The codec-change guard (`Guards#codec_change`, ADR-0001) skips the
   file unless `--allow-codec-change` is passed, and the driver doesn't pass it.
2. **The skip is quiet.** Each file gets one log line (`Codec change (dts would be re-encoded
   as flac), skipping`). The run summary then folds it into `skipped=`, next to every file that
   was already done. The deployed image is v0.1.0 (built 2026-10-23 from `2cfd854`, 100 commits
   behind main). It writes no left-alone record, so `neutraliser report` can't list these files.
3. **S03E06 is never reached anyway.** `The Office (US)` lives on the TV root whose sweep is
   switched off (`SWEEP_TV`). The driver has also been paused since 2026-11-26 apart from a
   Barry-only run. S03E06 also carries a stale "processed" sidecar entry from the August
   shell-script run. Current main would treat that entry as done.

Even with `--allow-codec-change`, constant gain still leaves the four quiet S03 files alone as
`peak_limited`. They need `--allow-dynamic` (or `--limit-db`). The 8 Nov note measured this and
tested the fix on copies (`office-s03-volume-spread-2026-11.md`). **That fix was never run.**
Its script, log and backups are not on the NAS.

## How many files

Method: ffprobe on every video file under the library roots (read-only, 9,986 paths, minus 193
in recycle bins, a non-library folder and macOS `._` files). The primary track is chosen as
`Source#primary_track` does: the default track, else the first English one, else the first.
Records were joined from the files' `NEUTRALISER_*` tags, every `.neutraliser` sidecar, every
`.neutraliser-run-manifest.jsonl` and the retired script's manifests.

**83 files have a primary track the default sweep will never re-level** (0.8% of the library):

| Primary codec | Files |
|---|---|
| DTS-HD MA | 57 |
| DTS (core) | 19 |
| TrueHD | 5 |
| AAC 7.1 (would become FLAC, so also a codec change) | 2 |

By what was recorded for them:

| Record | Files | What it means |
|---|---|---|
| CLI run manifest says `skipped: codec_change` | 52 | Seen by the sweep and skipped. Nothing outside that one folder's run manifest says so |
| No record at all | 15 | Never reached: Office S01E01, S03E01/E04/E17; The Roosevelts E01-E07; Lost S01E02-E04; Silicon Valley S01E08 |
| A sidecar says done | 13 | 10 movies the retired script left as `skip_tol` / `skip_tp_capped`, imported as done by design; 3 TV episodes (Office S03E06, Fawlty Towers S01E02/E06) with August-run entries |
| Skipped as codec change or object audio by the retired script or the CLI | 3 | Troy (DTS-HD MA, old `skip_codec`), Forrest Gump and The Matrix Resurrections (TrueHD Atmos, object audio) |

By title (all 83):

| Title | Files | Codec |
|---|---|---|
| Seinfeld | 46 | DTS |
| The Roosevelts: An Intimate History | 7 | DTS |
| The Office (US) | 5 | DTS-HD MA (S01E01; S03E01, E04, E06, E17) |
| Lost | 3 | DTS |
| Fawlty Towers | 2 | DTS 2.0 |
| Silicon Valley | 1 | DTS |
| 19 movies | 19 | DTS 12 (among them Hunt for the Wilderpeople, Due Date, Moneyball, Se7en, Shutter Island, The Grand Budapest Hotel, The Nice Guys, Troy), TrueHD 5 (Forrest Gump, Kung Fu Panda, Madagascar 2, The Godfather, The Matrix Resurrections), AAC 7.1 2 (Star Wars III, VII) |

Not all 83 sound wrong. Of the 10 movies imported as done, six were within the old 2 LU
tolerance (-18.6 to -21.7 LUFS). Four were quiet and peak-capped: The Godfather -25.0, Over the
Hedge -23.7, Madagascar 2 -22.4, Kung Fu Panda -22.2. Those four can't be fixed by allowing the
codec change alone. The other 73 files were never measured by any run, so **how many play quiet
is not known.** The four Office S03 episodes are measured (-22.9 to -24.4).

### A bigger, separate gap: 1,842 files with no record

19% of the library has no stamp, sidecar entry or manifest line: 1,130 on the USB TV root, 529
on the main TV root, 157 on the second TV root and 26 movies. Their codecs are ordinary (E-AC-3
640, AC-3 615, AAC 482, Opus 60, FLAC 24; only 15 DTS). These files have simply not been swept.
The main TV root's sweep is off, and the driver is paused. Fixing the codec gap won't reach them.

## Fix

**Code (done in this commit).** A run's summary now counts files left alone by reason, leaving
out files already done. It also names each file whose reason only a flag can change
(`codec_change`, `object_audio`, `too_many_channels`):

```
Left alone by reason: codec_change=1, peak_limited=1
Left alone until a flag allows it (1):
  codec_change: /…/Season 3/S03E06.mkv
```

Production only gets this, and main's left-alone records that `neutraliser report` reads, once
the image is rebuilt and pulled. That is a deploy change, so it's Will's call.

**Library (needs Will's yes, not done).**

1. **The Office S03E01/E04/E06/E17:** run `docs/research/office-s03-fix.sh` as the 8 Nov note
   describes. It was proven on the v0.1.0 image, and the NAS still runs exactly that image. It
   backs up the four originals first and takes about 70 minutes.
2. **Office S01E01, Seinfeld, The Roosevelts, Lost, Fawlty Towers, Silicon Valley:** measure
   them first (read-only, with the image's ffmpeg: `docker run --entrypoint ffmpeg … -af
   ebur128`), then add per-show lines to the driver's `neutralise-overrides.txt`
   (`--allow-codec-change --allow-dynamic`, or `--limit-db`) for the ones that are off. That
   turns the DTS track into FLAC 5.1 and drops the DTS bitstream from the default track, which is
   why it should be decided per show.
3. **The four quiet peak-capped movies:** same choice, plus `--redo-recipe unversioned`, since
   their sidecar entry counts as done.

**Not recommended:**

- A DTS-capable ffmpeg on the NAS host. The sweep doesn't use it. The image already has one;
  use it for measurements by hand.
- Running these files from the Mac. It isn't needed, because the NAS image can do it, and it
  adds copying 1-12 GB files over the network.
- Allowing codec changes by default. ADR-0001 keeps the source codec on purpose. The new summary
  lines make the exceptions visible instead.

## Evidence

Kept outside git (it holds NAS paths): the scan's ffprobe output, the joined per-file rows and
the analysis script, in the session notes folder for this investigation. Commands run on the NAS
were `ffprobe`, `find`, `stat`, `cat` and `docker run … ffmpeg -decoders`. Nothing was written.
