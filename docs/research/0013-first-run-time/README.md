---
id: first-run-time
type: note
purpose: "Clone to first result, timed before and after making the first run forgiving (2026-12-23), with each first-run failure found and what it says now"
scope:
  - "Before: 3bedd21 cloned from GitHub. After: the same clone plus this change, pulled outside the timer; bin/setup changed only in message text after timing"
  - "macOS arm64 with Ruby 3.2.3 and ffmpeg 7.1.1 for the timings; Ubuntu 24.04, Ruby 4.0 and Homebrew Ruby 3.4 for the install route"
  - "Generated test patterns and noise only"
non_goals:
  - "Time to install Ruby or FFmpeg themselves"
  - "Real films, where measuring the audio takes minutes and dominates everything timed here"
tags: ["research", "onboarding", "release"]
related:
  - "docs/research/0012-break-it-as-a-stranger/research.md"
  - "docs/research/0001-fresh-install-retest-2026-11/README.md"
  - "spec/first_run_spec.rb"
---

# Clone to first result, 2026-12-23

**The path was already short on a Mac with the right Ruby. It was broken elsewhere.** On a stock
Ubuntu 24.04 the README's `bundle install` failed with a permission error, and on macOS's own Ruby
it failed with a message that pointed the wrong way. Both now work or say what to do.

## Times

Seconds from `git clone` to the first result (`process --dry-run` on a 2-minute generated clip),
following the README, with an empty `HOME` and gem folder. Three pairs, run alternately.

| Run | Before | After | Load before / after (18 cores) |
|---|---|---|---|
| 1 | 47.8 | 27.0 | 33-58 / 60-67 |
| 2 | 63.0 | 39.6 | 71-66 / 67-58 |
| 3 | 27.0 | 49.9 | 58-51 / 55-74 |
| **Median** | **47.8** | **39.6** | |
| Median, install step only | 36.7 | 25.4 | |
| Median, to first levelled file | 51.2 | 43.9 | |

- **Treat the difference as small.** The machine was loaded well past its core count and the two
  ranges overlap. A single earlier "before" run at load about 30 took 19.6 s.
- What did change for certain: the install fetches 6 gems instead of 27 (4.5 MB on disk instead
  of 37 MB), and takes 6-9 s in a Linux container.
- Docker route (published image): 362 MB compressed, 32 s to pull cold on this connection, then a
  dry run in 3 s.

## What failed or was unclear, and what happens now

| First-run event | Before | After |
|---|---|---|
| Stock Ubuntu 24.04, `bundle install` | `Bundler::PermissionError` for every gem; no result | `bin/setup` installs inside the clone; dry run works |
| macOS system Ruby 2.6 | "Could not find 'bundler' (2.5.3) ... run `gem install bundler:2.5.3`" | `bin/setup` says Ruby 3.2+ is needed and how to get it |
| `bin/neutraliser` on an old Ruby, or without gems | Stack trace about `thor` | One line saying what to do |
| No C compiler (`ruby:4.0-slim`) | `Gem::Ext::BuildError`; README silent | README lists it; `bin/setup` names it when the install fails |
| Quick start copied literally | `neutraliser: command not found` | The install block ends with a command that runs |
| Measuring or writing a long file | Minutes of silence | A line when each starts |
| End of a dry run | `done=1`, which reads as levelled | "Dry run: no media was changed" |
| `--dryrun`, or two paths / a shell glob | Thor usage line | Names the unknown option, or says one path at a time |
| Folder holding only `.ts` recordings | "No video files found" | Lists the types read and how to remux |
| A single `.ts` / `.m2ts` / `.mpg` | "not a supported video format" | Also prints the `ffmpeg` remux command |
| Missing path, unreadable file | States the problem | Adds what to check |
| Plex not running, or a bad token | Socket error / `401` | Names `--server-url` / the token |
| `--tolerance -3` | Accepted | Refused |
| Docker's first command | `process --replace` (changes originals) | A dry run first, and a mount that needs no subfolder |

Missing `ffmpeg` / `ffprobe` already had a clear message.

## Left as it was

- **`bundle install` run directly on Ruby 2.6** still prints Bundler's misleading message: it fails
  before any code here runs. The README now starts with `bin/setup`.
- **Exit 0 for a single unsupported file**, as research 0012 left it.
- **Nothing on GitHub changes until the commit is pushed**, and the published Docker image is built
  from `main` there.

## Not checked

- Installing Homebrew Ruby or FFmpeg from nothing, and a Mac without the Command Line Tools.
- `analyze-plex` against a real server (the two new messages use a local stand-in).
