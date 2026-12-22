---
id: break-it-as-a-stranger
type: note
purpose: "Pre-release attack on the public repo as a stranger (2026-12-23): clean clone and README walk, awkward generated files, and every way found to lose or damage an original. 21 findings ranked, each with a pending spec or a repro command"
scope:
  - "Commit 34b0b26, cloned fresh from GitHub, with its own HOME and gem folder; macOS arm64, Ruby 3.2.3, ffmpeg 7.1.1"
  - "Generated tones, noise and test patterns only"
non_goals:
  - "No fix: fixes are a separate task"
  - "No real media; the findings were not hunted on ffmpeg older than 7.1.1"
tags: ["research", "review", "release", "data-loss"]
related:
  - "docs/research/pre-release-review-2026-11.md"
  - "docs/research/0001-fresh-install-retest-2026-11/README.md"
  - "spec/break_it_as_a_stranger_spec.rb"
---

# Breaking it as a stranger would, 2026-12-23

**Verdict: don't announce until findings 1 to 5 are fixed.** Each destroys something of the user's and
reports success or says nothing. All five look like small fixes. 6 and 7 also damage originals and
should follow, or go in the README's known limits.

The core `--replace` path is otherwise solid. Killing it, filling the disk or running it twice at once
never lost an original here. The damage comes from what the output check doesn't compare, and from
files the tool touches besides the film.

**Proof.** Everything below was run, unless tagged **[read]** (from the code) or **[inferred]**.
Findings 1 to 14 are pending specs, expected to fail today:

```bash
bundle exec rspec spec/break_it_as_a_stranger_spec.rb                 # about 10 s
bash docs/research/0012-break-it-as-a-stranger/repro.sh               # findings 15 to 21, about 15 s
```

## Afterwards: fixed the same day

The verdict above and the commands' "expected to fail today" describe commit 34b0b26, before the fixes.

- **Fixed:** 1 to 19. Each has a passing spec in `spec/break_it_as_a_stranger_spec.rb`. For 15 the run
  now names the symlinked folders (it still doesn't follow them). For 17 the file still fails the check,
  and the message now says why and how to fix the file.
- **Fixed in part:** 21. `--version` and `--target-level 18` answer in plain words.
- **Open, each a choice about behaviour or options:** 20; a `--version` command; `process` taking
  several paths; the exit code of `process c.ts`; following symlinked folders.
- **Open, README wording:** everything under "Missing or unclear".
- **Not repaired:** files an earlier run already changed (cover turned into video, AVI drift, lost
  Dolby Vision).
- **Not tried on ffmpeg older than 7.1:** finding 6's detection reads a line in ffmpeg 7.1's log, so
  older releases may still flatten such a track.

## Findings, worst first

### High: loses or damages the user's files

| # | Finding | What a fix needs |
|---|---|---|
| 1 | **`--replace` strips Dolby Vision from an MP4 / M4V.** ffmpeg writes the Dolby Vision configuration box to MP4 only under `-strict unofficial`, and `RemuxPlan#argv` doesn't pass it. ffmpeg warns, the tool hides the warning, the check passes and the original is gone. The video bytes are identical, so the README's "MD5-identical" holds while the file stops being Dolby Vision. **[inferred]** Profile 8.1 falls back to HDR10; profile 5 has no HDR10 layer and would show wrong colours. MKV keeps it. | Pass `-strict unofficial` (a plain stream copy with it kept the box) and compare the video's side data in `output_mismatch`. |
| 2 | **Copy mode overwrites a `film_normalized.mkv` it didn't make.** This is the default mode, with no flags, and the README calls it "Safe by default". `FileManager.publish` renames over whatever is there. | Refuse, or pick another name, when the existing file has no stamp or sidecar record. AVI and tagged MP4 copies have only the sidecar. |
| 3 | **`demo/run.rb` and `demo/ab.rb` delete everything in the folder given to `--work-dir`.** It is an `rm_rf` on a path the user types. `demo/README.md` says "wiped"; `--help` and the scripts' own headers don't. `--source X --work-dir X` would wipe the library it promises to leave untouched **[read]**. | Make a new subfolder inside `--work-dir`, as `rate-sample` does. |
| 4 | **`--lock-file` empties whatever file it names.** `--lock-file film.mkv other.mkv` leaves `film.mkv` as a 5-byte process id, even with `--dry-run`. It takes a typo, but the loss is total. | Refuse an existing file whose content isn't empty or a process id. |
| 5 | **`--local-stage` can throw away a newer file.** "Has the source changed?" is asked before the output is copied back. On a slow mount, the case the flag is for, that copy takes minutes; an upgrade that lands meanwhile is overwritten. Without `--local-stage` only a rename follows the check, so the gap is tiny. | Check again between the end of the copy and its rename. |
| 6 | **A track that changes from stereo to 5.1 partway is flattened to stereo.** Seen with AC-3 that opens in stereo, as broadcast recordings can. Channels are compared from the file header, which says 2 before and after. | Detect the change while measuring and skip the file. |
| 7 | **An MKV's cover art becomes a one-frame video track.** The check counts video streams, and there are still two. A plain ffmpeg 7.1 stream copy does the same, and so does asking for `-disposition attached_pic`. | Extract the cover and `-attach` it, or skip such files. Compare the attached-picture flag in the check. |

### Medium: wrong result, nothing lost

| # | Finding | What a fix needs |
|---|---|---|
| 8 | **`--resume` never looks at a file that was replaced after it was finished.** The run manifest stores no size or date. The README's Docker command is `--replace --resume`, so anyone who schedules it never gets upgraded files levelled. | Store size and mtime in the manifest, as the sidecar does. |
| 9 | **Copy mode keeps an outdated copy.** After the original is swapped for a new version, the old `_normalized` copy still counts as done. | Tie the copy to the source it came from. |
| 10 | **Two runs in one folder erase each other's sidecar records.** Two single-file runs side by side left one record of two in 3 of 3 tries. AVI and tagged MP4 have no other record. `--lock-file` prevents it, but it's off by default. | Merge with the file on disk under a lock when saving. |
| 11 | **AVI with MP3 audio drifts about 23 ms later on every pass**, 92 ms after four; AVI with AC-3 about 5 ms. The other ten container and codec pairs tried moved less than 2 ms a pass. | Trim the encoder delay for AVI. |
| 12 | **16-bit FLAC comes out as 24-bit.** A 20 s clip grew from 1.2 to 2.6 MB. | Set the sample format from the source. |

### Low

| # | Finding |
|---|---|
| 13 | A `.neutraliser` file that is valid JSON of the wrong shape (`[]`, `null`) fails every file in the folder with a Ruby error. |
| 14 | Names over 225 bytes (75 or so Chinese or Japanese characters) fail with "File name too long", after a full measure. The original is safe. |
| 15 | A folder reached through a symlink isn't searched: "No video files found", exit 0. |
| 16 | A killed `--local-stage` run leaves the staged film and its unfinished output in the temp folder. The next run doesn't mention them: it only looks for leftovers in the media folder. |
| 17 | A file whose timestamps don't start at zero always fails the check, after a full encode. The original is safe. |
| 18 | A `0600` original gets a `0644` copy. The temp file is `0644` during `--replace` too. |
| 19 | An MP4 made for web playback (`faststart`) loses that: its index moves to the end of the file. |
| 20 | `--replace` loses the modification date and extended attributes such as Finder tags. The README doesn't say so. |
| 21 | First things a newcomer types: `--version` answers "Path '.../--version' does not exist"; `process *.mkv` is refused; `process c.ts` exits 0; `--target-level 18` (missing minus) answers "Result too large". |

## The README, word for word

Fresh clone, clean `HOME` and gem folder. **Every command tried worked as written:** clone,
`bundle install`, `--help`, the quick start, the profiles and report commands, `cache`, building and installing the
gem, both demos, `rspec` (873 examples, 0 failures, 2 pending) and `rubocop`.

**The Docker steps worked too** (added in review, on generated clips): the published image ran the
README command and resumed on a second run, `--user` and the timeout variable behaved as described,
`docker stop` mid-encode left the original byte-identical with no temp file, and `docker build` from a
fresh clone succeeded.

**Also checked in review:** the new specs on Linux with CI's own static builds give 15 pending and no
failures on both 4.2.2 and 7.1. In the published image (ffmpeg 7.1.5) a plain stream copy of the test
MP4 drops the Dolby Vision box, and `-strict unofficial` keeps it (finding 1).

Missing or unclear:

- **Supported file types are never listed.** `.ts`, `.m2ts` and `.mpg` are ignored without a word.
- **No help getting Ruby 3.2.** macOS ships 2.6, where `bundle install` ends in "version solving has
  failed". FFmpeg gets install commands; Ruby gets none.
- **Running the demo changes two tracked SVG files**, so the clone is dirty afterwards.
- **`analyze-plex` with no token** gives a clear error, but the server itself couldn't be tried.

## What held up

| Attack | Result |
|---|---|
| Ctrl-C, SIGTERM or a closed terminal, mid-encode | Original intact, temp file removed, ffmpeg stopped |
| `kill -9` mid-encode | Original intact. ffmpeg keeps running to the end; the next run names the leftover |
| Disk full (`--replace`, copy, `--local-stage`) | Original intact, temp file removed, exit 1 |
| Read-only folder | One clear message, nothing written |
| Two `--replace` runs over the same 8 files | All 8 valid and on target. Three files were refused as `source_changed`, so both runs exit 1 |
| Truncated or empty file | Refused, original kept |
| FAT32 and exFAT volumes | Work |
| Names with spaces, unicode, quotes, newline, `$(...)`, `%03d`, leading dash, glob characters | All processed, nothing executed |
| No audio, silent, 0.2 s, 0.6 s, very loud | Skipped with a reason, or levelled |
| Sample rates from 8 to 192 kHz | Rate kept |
| Variable frame rate, 3 s gap in the audio, rotation, HDR10 colour tags | Kept |
| Fonts, styled subtitles, forced and default flags | Kept; the font is byte-identical |
| Three audio tracks (MKV, MP4), 5.1 AAC, AC-3 and E-AC-3, 7.1 FLAC | Only the primary track changed; layouts, default flag and languages kept |
| Nine codec pairs across WMV, FLV, WebM, AVI, MOV, M4V | Video bytes identical |
| Second run over a finished folder | Nothing re-encoded |

## What we don't know

- **Older ffmpeg.** Specs for 1, 6, 7, 11 and 12 skip below 7.1, because ffmpeg's own behaviour differs
  by release, so whether those five happen on 4.2 is unknown.
- **Real Dolby Vision.** The test file has a hand-made configuration box and no Dolby Vision frames.
  How a player shows the stripped file is inferred.
- **Power cut.** Still no `fsync` before the rename **[read]**, as the November review noted. A crash of
  the whole machine could leave a short file; not testable here.
- **HDR10 mastering data stored in the container** wasn't in the test clips.
- **How Plex shows a cover that became a video track** wasn't tried.

Real titles in the public tree are already covered by another task, so they aren't ranked here.
