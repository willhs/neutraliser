---
id: strategy-review-after-release
type: note
purpose: "Strategy review three weeks after v0.1.0: what to do next, what could go wrong, and who the tool is for. Ranked, each item with why it matters, what it costs and the smallest first step."
scope:
  - "Docs, ADRs, research notes 0001-0009, the code in lib/, the open Steady tasks and goals, Manager jobs of the last 35 days, and the public GitHub repo as it stood on 2026-12-09"
non_goals:
  - "No code change, tag, release, post or production action. Nothing was run against the library"
  - "No new measurements. Every number here is quoted from an earlier note or read from GitHub today"
tags: ["research", "strategy", "release", "risk", "review"]
related:
  - "docs/philosophy/vision.md"
  - "docs/work/roadmap.md"
  - "docs/research/landscape.md"
  - "docs/research/pre-release-review-2026-11.md"
  - "docs/research/0005-dialogue-estimate-real-files/research.md"
  - "docs/research/0009-unlevelled-dts-files/research.md"
---

# Strategy review after the public release

Written 2026-12-09. Confidence tags: **[verified]** checked today (command or source read),
**[read]** quoted from an earlier note and not re-checked, **[inferred]** my reasoning.

## Verdict

**Stop adding features. The next month should produce evidence, not code.** v0.1.0 is tagged and
published, and nobody outside has used it. The author's own library is not finished on it
either. The work with the best return is to (1) measure the current defaults on the real
library, (2) add one run-time check that would have caught every serious levelling bug so far,
and (3) tidy what the public repo shows before the one post goes out.

## Premise check

The task says "after the public release" and "release goal 61/62 done". Both hold, with caveats:

- v0.1.0 is tagged and a GitHub release exists (published 2026-11-21). **[verified]** `gh repo view`
- The one open task in the goal is the post, which Will writes. **[verified]** Steady
- The repo has 0 stars, 0 forks, 0 issues, and 7 unique visitors in the last 14 days. **[verified]** `gh api .../traffic/views`
- The roadmap still says 0.1 "is tagged when these pass" and lists seven criteria. Three have no
  recorded result anywhere in `docs/`: the maintainer's watch test, the 90%-of-100-files sample,
  and "one other person has installed it". The tag went out under the 20 Nov minimum-release
  scope instead. **[verified]** searched `docs/` for a real-library `rate-sample` run and for
  either of the other two outside the roadmap: none

So "released" is true of the tag. It is not yet true of the claim the tool makes.

## Ranked items

### 1. Measure today's defaults on the real library, then finish the library

**Why.** The promise is "never reach for the remote". No real library has been measured against
it on current code:

- The README's lead chart is August data from the old two-pass method, with a caveat paragraph
  saying not to read it as today's behaviour. **[verified]** README
- Production runs an image built 2026-10-23, about 100 commits behind the tag. The driver has
  been paused since 26 Nov. 19% of the library has no record at all, 83 files can never be
  levelled by a default run, and the fix prepared on 8 Nov for four quiet episodes was never
  run. **[read]** research 0009, dated 30 Nov
- Research 0005 measured 79 files, but for the dialogue question. It never ran a recipe on them.

This one run also answers item 4 (which default) with numbers instead of argument.

**Cost.** One S job plus Will's go-ahead, because it reads the production library. `rate-sample`
only copies files out and works on the copies. Finishing the library after that is Will's time
on production decisions (pull a current image, unpause, per-show flags), not agent time.

**Smallest first step.** From an image built from main, run `rate-sample` on 100 files with a
fixed seed, twice: once with the defaults and once with `--ladder`. Record both remote-free
rates and the list of files that miss.

### 2. Check the level of the output before publishing a file

**Why.** Every serious levelling bug found since 1 Nov had the same shape: the file landed
somewhere other than where the plan said.

| Bug | Off by | Found by |
|---|---|---|
| Dolby DRC applied on decode, dialnorm reset | range 20 to 12 LU | research 0002 / 0003 |
| 7.1 metered on six channels | about 1.7 LU | research 0003 |
| 7.1 under dynamic mode | about 14 dB over target | research 0007 |
| Dialogue anchor with no ceiling | a file written at about -3.9 LUFS | pre-release review |

All four were found by a sceptical review after the code had landed. None would have been
stopped at run time. The check before the rename compares duration, streams, chapters and
channel count, not loudness. **[verified]** `FileManager.output_mismatch`

An independent `ebur128` read of the temp output, compared with where the plan said it would
land, turns this whole class of bug into one failed file with a reason. Today it is a quietly
damaged library. The demo already uses the same idea ("not grading its own homework"). A side
benefit: the measured landing can go in the sidecar, so `report` can judge `limited`,
`compressed` and `dynamic` files without `--measure`.

**Cost.** M. One more audio decode per changed file, none for skipped files. The extra time is
not measured yet.

**Smallest first step.** An opt-in `--verify-level` that fails a file landing more than 2 LU
from plan. Turn it on in the production driver. Make it the default after one sweep with no
false rejections.

### 3. Tidy what the public repo shows, before the post

Five things a visitor from the post can find today. Each is Will's call.

| What | Evidence | Fix | Cost |
|---|---|---|---|
| The commit the August rewrite was meant to remove is still served. It holds an old Plex token (logged as rotated, never tested), IDE files and NAS login details | **[verified]** HTTP 200 today; open since the pre-release review, item 1 | Confirm the token is dead, then ask GitHub Support to purge dangling commits | Will, 15 min |
| The tree names what is in the library: at least 19 tracked files with titles, and about 490 per-title data rows with Plex item ids | **[verified]** `git grep`; the private-details spec only guards hosts, addresses and paths | Decide if this matters. If yes: replace titles with ids in the tree and extend the spec | S |
| Three unposted Reddit drafts, with their claims audits and notes to the author, are in `docs/work/notes/` | **[verified]** | Move them out of the repo before posting | XS |
| 118 of 142 commits carry an AI co-author line. The README does not say how the project is built. The draft for one community already flags that its rules may want this disclosed | **[verified]** `git log`; **[read]** draft | One plain sentence in the README and in the post | XS |
| Unfinished and stale docs: placeholder goals, principles and glossary pages with `owner: change-me`; the runbook says production does not run this CLI; the roadmap's 0.1 criteria read as still pending | **[verified]** | One docs tidy | S |

**Why.** The post is a one-shot. The audience is sceptical, and the repo is the evidence they
will read. Being upfront costs a sentence. Being found out costs the post.

**Smallest first step.** Will decides the second and fourth rows. The rest can be one S job.

### 4. Settle the default, and fix the vision page to match

**Why.** The vision says the current default "does not yet match this vision" and describes a
staged route to a dialogue-first default. That route stopped at step 3: research 0005 found the
dialogue estimate fails on films (4 of 11 within 2 LU) and said to keep -20. **[read]** So the
public docs promise a default change that the project's own evidence argues against.

The ladder and the dialogue anchor are two separate things. The problem Will actually heard
(quiet, peak-capped episodes that constant gain cannot lift) is solved by the ladder's limiter
rung on a programme anchor. That needs no dialogue estimate. **[inferred]** from research 0009
and the 8 Nov volume-spread note.

| Option | For | Against |
|---|---|---|
| A. Keep constant gain as the settled default | No change for anyone; simplest story | Peak-capped files stay quiet; the vision page needs rewriting |
| B. Make the ladder the default, programme anchor | Fixes the heard problem; already built; a one-line flip | Needs item 1's numbers. Also needs the open decision on recipe-2 files first: today a ladder run re-encodes recipe-2 files with a wide range, which the README says it will not do (Steady task `3b569650`) |
| C. Build the voice gate and go dialogue-first (ADR 0003) | The original vision | L, a new native dependency, and no evidence yet that it passes on films |

**Recommendation.** B if item 1's sample shows a clear gain, else A. Park C. Either way, rewrite
the vision's "Where we are" to say the dialogue anchor is experimental.

Two decisions have waited on Will since 15 Nov and block B:

- `3b569650`: may `--ladder` re-encode earlier recipes without `--redo-recipe`?
- `e871fffd`: `Ladder.aim` has no ceiling. **[verified]** `lib/neutraliser/ladder.rb`. The README
  gives a copy-paste `--anchor dialogue --replace` example for a flag whose estimate over-reads
  by up to 8 LU on films. Suggested answer so it stops waiting: never aim a programme louder
  than the loudest built-in profile (-16 LUFS), and fall back to the no-estimate offset above
  that. Until then, mark the example experimental.

**Cost.** 30 minutes of Will with item 1's numbers; then S for the flip or the docs.

**Smallest first step.** Item 1.

### 5. Make a build identifiable

**Why.** `0.1.0` names at least 100 different builds. The production image "v0.1.0" predates
the tag by a month **[read]** 0009. Every stamp since October says `NEUTRALISER_VERSION 0.1.0`,
which is why `--redo-side-channels` had to select files by timestamp instead of version
**[read]** runbook. The README's Docker example runs `:latest` with `--replace`, and `:latest`
is rebuilt on every push to main **[verified]** `docker.yml`. So a stranger following the
README runs unreleased code on their only copy.

**Cost.** S.

**Smallest first step.** Point the README example at the release tag (`ghcr.io/willhs/neutraliser:0.1.0`
exists: **[verified]** the registry's public tag list shows `latest` and `0.1.0` beside the
`sha-` tags). Then bump
`VERSION` to the next `.dev` on main and stamp the build revision.

### 6. One post, aimed where Plex's own feature does not reach

**Why.** The post is the only open release task and the only route to the goal's win condition.
Since September 2026 Plex Pass users have native loudness levelling. The clearest unserved
people are Jellyfin, Emby and Kodi users (no video levelling at all) and Plex users without
Pass or on web and smart-TV clients **[read]** landscape. The existing drafts target three
other communities, date from 1 Nov and are stale (before the ladder, wrong release date, "same
bitrate").

Be realistic about size: the near-identical tool with no distribution has 0 stars **[read]**.
The audience is people who will permanently re-encode their main audio track from a CLI.
Tens of stars and a few useful bug reports is a good outcome. **[inferred]**

**An idea not in the docs:** the README shows a cron example, but the way this tool earns its
keep in Will's own setup is levelling on import, from a Sonarr/Radarr hook, plus a weekly
sweep. That recipe lives in a private repo. A short "run on import" section with a generic
hook script is what a set-and-forget user wants, and it is docs only.

**Cost.** Will 1-2 hours for the post. S for fresh raw material and the import recipe.

**Smallest first step.** After items 1 and 3: an agent prepares raw material for one
Jellyfin-focused post, using item 1's real numbers. Will writes it.

### 7. Freeze features and start removing

**Why.** The surface is large for a tool with no outside users: 49 distinct options, 6,300
lines of `lib/`, a 474-line README **[verified]**. Of the five sceptical reviews since 1 Nov,
four found bugs to fix in work that had just landed (0003, pre-release, the 15 Nov landings,
0007). Only 0008 found none. **[read]** With no users, each new flag has cost review time and
returned no use yet.

**Proposal.** No new features until the first outside issue arrives. Label `--ladder`,
`--anchor`, `--lra-target`, `--centre-boost` and `--lossy71` as experimental in the README and
help text. Candidates to remove, each Will's call:

| Candidate | Reason |
|---|---|
| `--linear-only` | A deprecated no-op |
| `--fast` | Always dynamic; the README advises against it; needed its own 7.1 warning |
| `--fast-verify` | A wrong answer is permanent; off by default since the pre-release review |
| `analyze-plex` | 540 lines for one vendor; a sample was within 1 LU of the truth on only half of ten films; the token shows in `ps` |
| `import-manifest` | Only serves the retired private script. Remove once the library is done |

**Cost.** XS for the labels. S per removal.

**Smallest first step.** The experimental labels.

### 8. CI badge is red on the public README

**Why.** The last run on main failed on 30 Nov and nothing has been pushed since, so the badge
has been red for nine days. The cause was one failed download of the static FFmpeg 4.2.2 build
from a third-party site. The URL answers today, so it was transient. **[verified]** `gh run view`, `curl -I`

**Cost.** XS.

**Smallest first step.** Landing this note re-runs CI. To stop it recurring, cache the two
static builds in the workflow.

## Looked at and ruled out

- **Levelling by metadata, with no re-encode** (rewriting dialnorm, Opus output gain). Research
  0002 already tested both: they work bit-exactly, but FFmpeg-based players ignore dialnorm. Not
  a default. Don't revisit without new client evidence.
- **RubyGems or Homebrew.** No demand signal. The Docker image covers the audience.
- **More 7.1 work.** Two reviews and about ten jobs in November for a layout that is rare in a
  real library (research 0006). Enough until someone reports a real file.
- **A code-level correctness audit in this review.** Four sceptical reviews already did that.
  Item 2 is the structural answer to what they kept finding.

## Limits of this review

- Nothing was run against the library or production. Their state is from research 0009
  (30 Nov) and may have moved.
- I did not re-read Reddit, Plex or Jellyfin sources. The audience claims in item 6 rest on
  `landscape.md` (15 Nov) and should be refreshed before the post.
- The time cost of item 2 and the real-library effect of the ladder are unknown until measured.
- Costs are agent job sizes (XS to L) or Will's time, as estimates.

The trail of what was checked and decided is in [`decisions.tsv`](decisions.tsv).
