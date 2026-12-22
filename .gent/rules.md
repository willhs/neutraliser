# Neutraliser - Video Audio Volume Normalisation CLI

> `AGENTS.md` is a symlink to `.gent/rules.md`: edit `.gent/rules.md` (BSD `sed -i` refuses the symlink). Every agent session loads it whole, so it has an 8 KB budget (`spec/docs_lint_spec.rb`): keep rules here and detail in `docs/`.

A Ruby (Thor) CLI that normalises the audio loudness of video files to EBU R128 targets. **Public repo.** Needs FFmpeg: CI runs 4.2.2 and 7.1; `--limit-db` and the `reference` profile's LRA 50 under `--allow-dynamic` need 5.1+, Atmos / DTS:X detection needs 7.1+. Production does not run this CLI yet ([runbook](docs/ops/runbook.md#where-production-runs)).

## Where things are

Code is in `lib/neutraliser/`; `processor.rb` runs the pipeline: preflight guards, skip decision, loudness measurement, normalisation pass, atomic replace.

- [docs/design/components.md](docs/design/components.md): what each class owns and its invariants. **Read the entry before changing a component.**
- [docs/design/architecture.md](docs/design/architecture.md): pipeline, codec selection, stamps, recipes, component table.
- [docs/ops/data_contracts.md](docs/ops/data_contracts.md): stamp tags, sidecar, run manifest, skip and failure reasons.
- [docs/ops/runbook.md](docs/ops/runbook.md): failures, 7.1 recovery, timeouts.
- [README.md](README.md#commands): commands, options, known limits. Add a new or changed flag there and in `CHANGELOG.md`.

Profiles: `reference` -23 LUFS (LRA 50), `livingroom` -20 (LRA 12, default), `night` -16 (LRA 10, implies `--allow-dynamic`).

## Rules that must hold

- Constant gain (peak-capped) is the default; `loudnorm` dynamic mode needs `--allow-dynamic` (or `night`). The ladder, compression, limiter and `--verify-level` are opt-in.
- Never damage an original: write a temp file, verify it against the source, then rename. Subtitles, chapters and metadata are copied, never dropped.
- A run never re-levels a finished file just because the method changed; that takes `--redo-recipe` / `--redo-side-channels`.
- `SkipDecider` alone answers "already normalised?". A left-alone record has no top-level `profile`, so it never counts as done.
- File facts come from `Source` (one ffprobe run per file), which alone picks the primary track; `AudioLayout` alone knows the output's audio order; `CodecChoice` alone picks the encoder.
- `Guards` return a verdict and never log, record or raise.
- AC-3 / E-AC-3: decode with `-drc_scale 0` and carry the source's dialnorm (`DolbyStream`).
- Compatibility: don't rename or remove `NEUTRALISER_*` tags or `FileResult` reasons (old files and `--resume` read them).
- Bump `CacheManager::CACHE_VERSION` when a cached figure would now be measured differently.
- Never add dotenv: it runs `$(...)` from a file in the working directory, which may be a media folder (`PlexEnv` reads `.env` for `analyze-plex` only).
- Never commit footage, library titles or private network details (hosts, addresses, NAS paths). `spec/no_private_details_spec.rb` fails on network details. The `check-prod` skill reads them from a gitignored `.claude/skills/check-prod/local.env`.

## Running tests

- `bundle exec rspec` (about a minute) and `bundle exec rubocop`. `bundle exec rspec --tag '~real_ffmpeg'` skips the real-media regressions (about 6 s). Ruby is rbenv 3.2.3.
- Manager job shells may not have rbenv's shims on PATH, so `ruby`/`bundle` resolve to macOS system Ruby 2.6 (`RubyGems version (3.0.3.1) has a bug`, `LoadError thor`). Run `export PATH="$HOME/.rbenv/shims:$PATH" LANG=en_US.UTF-8` first; don't hunt through `~/.rbenv/versions` or Homebrew Ruby.
- `spec/round_trip_spec.rb` (tag `:real_ffmpeg`) is the real-ffmpeg check of `process --replace`.

## docs/ knowledge base

Before significant work, read [docs/index.md](docs/index.md). Docs need YAML front matter that passes `docs/front-matter-schema.json` (`type` + `summary`, or `id` + `type` + `purpose`).

Don't edit `docs/index.md` or `docs/log.md`: write `docs/index.d/` and `docs/log.d/` fragments ([format](docs/log.d/README.md)).

When an answer synthesised 3+ docs, offer to save it as a note in `docs/research/`.
