#!/usr/bin/env bash
# Reproduces the smaller findings of research 0012 that have no spec, on generated clips in a temp folder.
# Usage (repo root, ffmpeg on PATH, about 15 s): bash docs/research/0012-break-it-as-a-stranger/repro.sh
# Each block prints what happens today; the finding's id is in its heading.
set -u
repo=$(cd "$(dirname "$0")/../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export BUNDLE_GEMFILE="$repo/Gemfile" HOME="$work/home" TMPDIR="$work/tmp"
mkdir -p "$HOME" "$TMPDIR"

nt() { bundle exec "$repo/bin/neutraliser" "$@" 2>&1 | sed -e 's/^\[[^]]*\] *//' -e "s#$(cd "$work" && pwd -P)#.#g" -e "s#$work#.#g"; return "${PIPESTATUS[0]}"; }
clip() { # clip FILE SECONDS [ffmpeg output options]
  local out=$1 seconds=$2; shift 2
  ffmpeg -v error -y -f lavfi -i testsrc=size=160x120:rate=25 -f lavfi -i anoisesrc=color=pink:amplitude=0.03 \
    -t "$seconds" -c:v libx264 -preset ultrafast -c:a aac "$@" "$out"
}
start() { echo; echo "== $*"; mkdir -p "$work/$1"; cd "$work/$1" || exit 1; }

start 15 folder reached through a symlink is not searched
mkdir real library; clip real/film.mkv 3; ln -s ../real library/show
nt process --dry-run library; echo "exit $?"

start 16 a killed --local-stage run leaves the film and its unfinished output in the temp folder, and nothing mentions them
clip film.mkv 300 -r 5
bundle exec "$repo/bin/neutraliser" process --replace --local-stage film.mkv > /dev/null 2>&1 & run=$!
for _ in $(seq 1 1000); do compgen -G "$TMPDIR/neutraliser_staging/.film*" > /dev/null && break; sleep 0.02; done
kill -9 "$run"; wait "$run" 2> /dev/null; pkill -f "$TMPDIR/neutraliser_staging"
nt process --replace --local-stage . | grep -i leftover || echo "next run: no word about leftovers"
echo "still there: $(ls -A "$TMPDIR/neutraliser_staging" | wc -l | tr -d ' ') files"

start 17 a file whose timestamps do not start at zero never passes the check
clip zero.mkv 5
ffmpeg -v error -y -copyts -itsoffset 30 -i zero.mkv -c copy -avoid_negative_ts disabled late.mkv
nt process --replace late.mkv | grep -E 'verification|Failed'

start 18 a private original gets a world-readable copy
clip film.mkv 3; chmod 600 film.mkv
nt process film.mkv > /dev/null; ls -l film*.mkv | cut -c1-10

start 19 --replace moves the moov atom of a web-ready MP4 to the end
clip film.mp4 3 -movflags +faststart
atoms() { ruby -e 'File.open(ARGV[0], "rb") { |f| while (h = f.read(8)); n, t = h.unpack("Na4"); print t, " "; f.seek(n - 8, IO::SEEK_CUR); end }; puts' "$1"; }
atoms film.mp4; nt process --replace film.mp4 > /dev/null; atoms film.mp4

start 20 --replace loses the modification date and extended attributes
clip film.mkv 3; touch -t 202001010000 film.mkv
if command -v xattr > /dev/null; then xattr -w org.example.tag mine film.mkv; fi
nt process --replace film.mkv > /dev/null
ruby -e 'puts "modified in 2020: #{File.mtime(ARGV[0]).year == 2020}"' film.mkv
if command -v xattr > /dev/null; then xattr film.mkv | grep org.example.tag || echo "attribute gone"; fi

start 21 first things a newcomer types
clip a.mkv 2; cp a.mkv b.mkv; clip c.ts 2
echo "\$ neutraliser --version"; nt --version; echo "exit $?"
echo "\$ neutraliser process *.mkv"; nt process ./*.mkv; echo "exit $?"
echo "\$ neutraliser process c.ts"; nt process c.ts; echo "exit $?"
echo "\$ neutraliser process --target-level 18 a.mkv"; nt process --target-level 18 a.mkv; echo "exit $?"
