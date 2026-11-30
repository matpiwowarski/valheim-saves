#!/usr/bin/env bash
# Compact the repo history: replace all past commits with ONE commit holding the current world.
# For the repo OWNER only, when the repo gets too big. See docs/COMPACT-HISTORY.md.
#
#   scripts/compact-history.sh          show what would happen (changes nothing)
#   scripts/compact-history.sh --yes    do it
#
# What it does:
#   1. checks: clean copy, on main, in sync with GitHub, nobody hosting (no HOST.lock)
#   2. saves the full old history as a git bundle in .backups/history/ (and, if the GitHub CLI
#      is signed in, uploads it as a GitHub Release asset, which doesn't count toward repo size)
#   3. creates a single new commit with exactly the current files and force-pushes it to main
#   4. cleans up the local copy
# Afterwards every player runs './saver resync' once (the scripts tell them to).

set -u
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR" || exit 1
YES=0; [ "${1:-}" = "--yes" ] && YES=1

fail() { printf '✖ %s\n' "$1" >&2; exit "${2:-1}"; }
ok()   { printf '✔ %s\n' "$*"; }
size_mb() { git count-objects -v | awk '/^size(-pack)?:/ {k+=$2} END {printf "%d", k/1024}'; }

[ -z "$(git status --porcelain)" ] || fail "The repo has uncommitted changes. Commit or undo them first."
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "Switch to the main branch first."
git fetch --quiet origin || fail "Could not reach GitHub."
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "Your copy differs from GitHub. Run './saver status' / './saver load' or './saver save' first so both match."
[ ! -f HOST.lock ] || fail "Someone is hosting right now ($(sed -n 's/^host=//p' HOST.lock)). Wait until the world is saved and the lock is released." 2

OLD="$(git rev-parse HEAD)"
COMMITS="$(git rev-list --count HEAD)"
DATE="$(date +%Y-%m-%d)"
STAMP="$(date +%Y%m%d-%H%M%S)"
BUNDLE_DIR="$REPO_DIR/.backups/history"
BUNDLE="$BUNDLE_DIR/valheim-saves-history-$STAMP.bundle"
TAG="history-$STAMP"
LAST_SAVE="$(git log -1 --format='%s' -- worlds)"

echo "Repo history: $COMMITS commits, about $(size_mb) MB locally."
echo "Latest save:  $LAST_SAVE"
echo
echo "Plan:"
echo "  1. save the full history to $BUNDLE"
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1 && [ -z "${SAVER_NO_GH:-}" ]; then
  echo "  2. upload it to GitHub as release '$TAG' (download it from the Releases page any time)"
else
  echo "  2. (GitHub CLI not signed in: the bundle stays only on this computer; keep it safe)"
fi
echo "  3. replace the history on GitHub with one commit: \"History compacted on $DATE\""
echo "  4. every player then runs './saver resync' once"
if [ "$YES" != 1 ]; then
  echo
  echo "Nothing changed. Run again with --yes to do it."
  exit 3
fi

mkdir -p "$BUNDLE_DIR"
git bundle create "$BUNDLE" main >/dev/null 2>&1 || fail "Could not create the history bundle."
git bundle verify "$BUNDLE" >/dev/null 2>&1 || fail "The history bundle failed verification; nothing was changed."
ok "Full history saved: $BUNDLE ($(du -h "$BUNDLE" | cut -f1))"

MSG="History compacted on $DATE

All earlier history ($COMMITS commits, up to $OLD) was squashed into this commit.
Latest save at that point: $LAST_SAVE
The old history is kept as a git bundle (release $TAG, if uploaded)."
NEW="$(git commit-tree "HEAD^{tree}" -m "$MSG")" || fail "Could not create the new commit."

git push --quiet --force-with-lease="main:$OLD" origin "$NEW:main" \
  || fail "Upload failed (maybe someone pushed meanwhile). Nothing changed on GitHub; run the script again."
ok "History on GitHub replaced by one commit (${NEW:0:7})."

git reset --hard --quiet "$NEW"
git reflog expire --expire=now --all >/dev/null 2>&1
git gc --prune=now --quiet >/dev/null 2>&1
ok "Local copy cleaned up (now about $(size_mb) MB)."

if command -v gh >/dev/null && gh auth status >/dev/null 2>&1 && [ -z "${SAVER_NO_GH:-}" ]; then
  if gh release create "$TAG" "$BUNDLE" --target main --title "History archive $DATE" \
       --notes "Full history before compaction ($COMMITS commits, up to $OLD). Restore: git clone valheim-saves-history-$STAMP.bundle" >/dev/null 2>&1; then
    ok "History archive uploaded as release $TAG."
  else
    printf '⚠ Could not upload the archive to GitHub Releases; it is still in %s\n' "$BUNDLE"
  fi
fi

echo
echo "Done. Tell the other players: run './saver resync' once (Windows: '.\\saver.cmd resync'),"
echo "or just ask your AI agent to load/save: it will see the message and resync."
echo "GitHub may take a while to recompute the repo size."
