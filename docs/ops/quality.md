---
type: runbook
status: active
owner: will
contributors: []
updated: 2026-12-27
review_cycle: 90d
agent_write: false
links: []
summary: "Quality strategy, unified check runner (bin/check), structural hygiene checks, and sound-mutation test policy"
tags: ["quality", "checks", "tests"]
---

## Context / Purpose

Capture how Neutraliser prevents regressions and recurring repo mistakes with fast, automated checks.

## Unified Check Command (`bin/check`)

Run everything — RuboCop, fast/hygiene/unit specs, and all `:real_ffmpeg` specs — in one command:

```bash
bin/check
```

- Registered in `.manager.toml` as `test_affected = "bin/check"` (with `requires_commands = "ruby,bundle,ffmpeg,ffprobe"`).
- `bin/check` prepends `$HOME/.rbenv/shims` to `PATH` when present so Manager job shells do not fall back to macOS system Ruby.
- `bin/check.rb` parallelises `:real_ffmpeg` spec files across up to 6 workers (longest-first scheduling) alongside RuboCop and `--tag '~real_ffmpeg'`, cutting total wall-clock time from ~5.5 minutes sequentially to ~1.5 minutes.

## Structural Checks (Recurring Mistakes)

Encoded as fast RSpec checks so both `bin/check` and CI (`bundle exec rspec`) run them automatically:

- **`spec/no_private_details_spec.rb`**: bans private LAN addresses, home hostnames, SSH logins, NAS volume paths (with or without trailing slash), USB share mounts, and external drive names across all tracked files.
- **`spec/docs_lint_spec.rb`**: enforces `AGENTS.md <= 8 KB`, YAML frontmatter schema validation, `docs/index.md` / `docs/index.d/` completeness, zero broken relative markdown links inside `docs/`, and 100% CLI-option parity between `lib/neutraliser/cli.rb` and `README.md`.
- **`spec/repo_hygiene_spec.rb`**: bans tracked gitignored files (`git ls-files -ci --exclude-standard`), `dotenv` dependencies/requires, shell-invoking subprocess calls in `lib/` and `demo/` (parsed via `Ripper.lex`), direct `File.write` / truncating `File.open` in `lib/neutraliser/` outside `FileManager`, `.rubocop_todo.yml` offense-count widening, and `FFmpegWrapper.measure_loudness` calls that omit `channels:`/`side_channels`.
- **`spec/ffmpeg_wrapper_spec.rb`**: enforces `-drc_scale 0` before `-i` across every audio-decoding FFmpeg command.

## Testing Policy

- Use generated audio fixtures only (`spec/support/lra_fixture.rb`, `ProbeFixture`), never real media files or library titles.
- Every test must observe behaviour that can fail on a defect (no generator boilerplate, no constant-only pins, no `not_to raise_error`-only checks without asserting the outcome).
- Sound-affecting invariants (loudnorm `measured_TP`/`offset`, peak-cap `predict_mode`, `--fast` sample-rate pinning, dialogue-anchor post-compression gain, `DialogueMeter` filter ordering, `--verify-level` track index and 7-channel layout, AVI delay trim sign, `GainPlan` limiter boundary, profile targets, and `Compression.plan` side-channel forwarding) are covered by fast unit specs in addition to `:real_ffmpeg` round-trips.

## References / Links

- `docs/ops/runbook.md`
- `docs/tasks/0010-checks-and-sound-tests/task.md`

### Change Log

- 2026-12-27 (agent:checks-and-sound-tests): Documented `bin/check`, structural checks, and sound-mutation testing policy
- 2025-09-24 (agent:create-project): Created quality placeholder
