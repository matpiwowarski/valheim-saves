#!/usr/bin/env bash
# Valheim saver: share one Valheim world through a git repository.
# Works on macOS, Linux and Windows (Git Bash).
#
# The world is a folder: worlds_local/<WORLD>/ with *.chunk files and _main.<N>.{chunks,db2,fwl2,ok}.
# <N> goes up with every in-game save. Valheim's own backups (<WORLD>_backup_auto-*) are not synced.
#
# Usage:  ./saver <command> [options]
#   status                 show the host lock, the last save and the state of your local world
#   load     [--yes] [--force]
#                          pull + take the host lock + copy the world into the game
#   save     [--yes] [--force] [--keep-lock]
#                          copy the world from the game into the repo + commit + push + release the lock
#   release  [--yes] [--force]
#                          release the host lock without saving the world
#   doctor                 check this computer is ready (git, GitHub sign-in, write access, game folder)
#   resync   [--yes]       one-time switch after the owner compacted the history (docs/COMPACT-HISTORY.md)
#   announce --code <join code> [--password <pw>] | --skip
#                          post "server started" + join code/password to Discord (encrypted, via GitHub Actions; needs gh)
#
# Options:
#   --yes        confirm warnings about possibly losing progress
#   --force      ignore a host lock held by someone else
#   --keep-lock  save the world but keep hosting (e.g. a mid-session backup)
#
# Exit codes (important for the agent):
#   0 OK
#   1 error (git, missing files, etc.)
#   2 the host lock is held by someone else
#   3 confirmation needed (re-run with --yes once the user has decided)
#   4 Valheim (game or dedicated server) is running
#
# Environment variables:
#   VALHEIM_WORLD       world name (default: from saver.conf, then "Gayheim")
#   VALHEIM_NICK        your nickname (default: git config user.name)
#   VALHEIM_WORLDS_DIR  custom worlds_local folder

set -u
ORIG_ARGS=("$@")

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR" || exit 1

# ---------- configuration ----------
if [ -f "$REPO_DIR/saver.conf" ]; then
  # shellcheck disable=SC1091
  . "$REPO_DIR/saver.conf"
fi
WORLD="${VALHEIM_WORLD:-${WORLD:-Gayheim}}"
LOCK_FILE="HOST.lock"
STATE_FILE="$REPO_DIR/.saver-state"
ANNOUNCE_FILE="$REPO_DIR/.saver-announce"   # pending | done | skipped (local, for the current hosting session)
BACKUP_DIR="$REPO_DIR/.backups"
REPO_W="$REPO_DIR/worlds/$WORLD"
REPO_W_REL="worlds/$WORLD"
MAX_FILE_MB=95

OPT_YES=0; OPT_FORCE=0; OPT_KEEP=0

c_red=""; c_yel=""; c_grn=""; c_bld=""; c_off=""
if [ -t 1 ]; then c_red=$'\e[31m'; c_yel=$'\e[33m'; c_grn=$'\e[32m'; c_bld=$'\e[1m'; c_off=$'\e[0m'; fi
info()  { printf '%s\n' "$*"; }
ok()    { printf '%s✔ %s%s\n' "$c_grn" "$*" "$c_off"; }
warn()  { printf '%s⚠ %s%s\n' "$c_yel" "$*" "$c_off" >&2; }
fail()  { printf '%s✖ %s%s\n' "$c_red" "$1" "$c_off" >&2; exit "${2:-1}"; }

os_kind() {
  case "$(uname -s)" in
    Darwin) echo mac ;;
    MINGW*|MSYS*|CYGWIN*) echo win ;;
    *) echo linux ;;
  esac
}
OS="$(os_kind)"

worlds_dir() {
  if [ -n "${VALHEIM_WORLDS_DIR:-}" ]; then echo "$VALHEIM_WORLDS_DIR"; return; fi
  case "$OS" in
    mac)   echo "$HOME/Library/Application Support/IronGate/Valheim/worlds_local" ;;
    win)   local up; up="$(cygpath -u "${USERPROFILE:-$HOME}" 2>/dev/null || echo "$HOME")"
           echo "$up/AppData/LocalLow/IronGate/Valheim/worlds_local" ;;
    linux) echo "$HOME/.config/unity3d/IronGate/Valheim/worlds_local" ;;
  esac
}
LOCAL_WORLDS="$(worlds_dir)"
LOCAL_W="$LOCAL_WORLDS/$WORLD"

nick() {
  local n="${VALHEIM_NICK:-$(git config user.name 2>/dev/null)}"
  [ -n "$n" ] || fail "I don't know your nickname. Set it with: git config --global user.name \"YourNick\" (or VALHEIM_NICK)."
  echo "$n"
}

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
stamp()   { date +%Y%m%d-%H%M%S; }

mtime() {
  if [ "$OS" = mac ]; then stat -f %m "$1"; else stat -c %Y "$1"; fi
}
fmt_epoch() {
  if [ "$OS" = mac ]; then date -r "$1" '+%Y-%m-%d %H:%M'; else date -d "@$1" '+%Y-%m-%d %H:%M'; fi
}

game_running() {
  case "$OS" in
    win)
      tasklist 2>/dev/null | grep -iE '^(valheim|valheim_server)\.exe' >/dev/null ;;
    *)
      local p
      for p in valheim Valheim valheim.x86_64 valheim_server valheim_server.x86_64; do
        pgrep -x "$p" >/dev/null 2>&1 && return 0
      done
      return 1 ;;
  esac
}

confirm() {
  # $1 = question. Asks interactively; without a TTY (agent mode) exits with code 3.
  [ "$OPT_YES" = 1 ] && return 0
  if [ -t 0 ]; then
    printf '%s [y/N] ' "$1"
    local a; read -r a
    case "$a" in y|Y|yes|YES) return 0 ;; esac
    fail "Aborted." 3
  fi
  fail "Confirmation needed: $1  (re-run with --yes if you are sure)" 3
}

# ---------- world folder helpers ----------
# Highest save number N that has a _main.N.ok marker (empty if none).
save_no() {
  [ -d "$1" ] || return 0
  ls "$1" 2>/dev/null | sed -n 's/^_main\.\([0-9][0-9]*\)\.ok$/\1/p' | sort -n | tail -1
}

# A world folder is complete when _main.N.{ok,db2,fwl2} exist for the newest N.
valid_world() {
  local n; n="$(save_no "$1")"
  [ -n "$n" ] && [ -f "$1/_main.$n.db2" ] && [ -f "$1/_main.$n.fwl2" ]
}

repo_has_world()  { valid_world "$REPO_W"; }
local_has_world() { valid_world "$LOCAL_W"; }

# OS junk files that may appear inside the world folder; never compared or committed.
DIFF_EXCLUDES=(-x .DS_Store -x Thumbs.db -x desktop.ini -x '._*')
same_world() { [ -d "$REPO_W" ] && [ -d "$LOCAL_W" ] && diff -rq "${DIFF_EXCLUDES[@]}" "$REPO_W" "$LOCAL_W" >/dev/null 2>&1; }

newest_mtime() {
  local f t max=0
  for f in "$1"/*; do
    [ -f "$f" ] || continue
    case "${f##*/}" in .DS_Store|Thumbs.db|desktop.ini|._*) continue ;; esac
    t="$(mtime "$f")"; [ "$t" -gt "$max" ] && max="$t"
  done
  echo "$max"
}

world_commit()      { git log -1 --format=%H  -- "$REPO_W_REL" 2>/dev/null; }
world_commit_time() { git log -1 --format=%ct -- "$REPO_W_REL" 2>/dev/null; }
world_commit_desc() { git log -1 --format='%an, %ad' --date=format:'%Y-%m-%d %H:%M' -- "$REPO_W_REL" 2>/dev/null; }

# Compare local world to the repo world: prints "newer", "older" or "same".
# Uses the in-game save number first, then file times as a tie-breaker.
local_vs_repo() {
  if same_world; then echo same; return; fi
  local ln rn; ln="$(save_no "$LOCAL_W")"; rn="$(save_no "$REPO_W")"
  if [ -n "$ln" ] && [ -n "$rn" ] && [ "$ln" != "$rn" ]; then
    if [ "$ln" -gt "$rn" ]; then echo newer; else echo older; fi
    return
  fi
  local lt rt; lt="$(newest_mtime "$LOCAL_W")"; rt="$(world_commit_time)"
  if [ -n "$rt" ] && [ "$lt" -gt "$rt" ]; then echo newer; else echo older; fi
}

describe_local() {
  echo "save #$(save_no "$LOCAL_W"), modified $(fmt_epoch "$(newest_mtime "$LOCAL_W")")"
}
describe_repo() {
  echo "save #$(save_no "$REPO_W") by $(world_commit_desc)"
}

# Replace folder $2 with an exact copy of folder $1 (old files removed). Verifies the copy.
mirror() {
  local src="$1" dst="$2" tmp="$2.saver-tmp"
  rm -rf "$tmp"
  mkdir -p "$(dirname "$dst")"
  cp -Rp "$src" "$tmp" || { rm -rf "$tmp"; fail "Copying the world failed."; }
  diff -rq "${DIFF_EXCLUDES[@]}" "$src" "$tmp" >/dev/null 2>&1 || { rm -rf "$tmp"; fail "Copy verification failed ($tmp)."; }
  rm -rf "$dst"
  mv "$tmp" "$dst" || fail "Could not move the copied world into place ($dst)."
}

backup_local() {
  [ -d "$LOCAL_W" ] || return 0
  local dest="$BACKUP_DIR/$(stamp)"
  mkdir -p "$dest"
  cp -Rp "$LOCAL_W" "$dest/" || fail "Could not back up your local world."
  info "Backup of your local world: ${dest#"$REPO_DIR"/}/$WORLD"
}

# ---------- git ----------
require_tools() {
  command -v git >/dev/null || fail "git is missing. Install it (macOS: xcode-select --install, Windows: git-scm.com)."
  command -v diff >/dev/null || fail "'diff' is missing (it ships with macOS and Git for Windows)."
  configure_git
}

# Repo-local git settings that make uploading a world reliable.
configure_git() {
  # A save is several MB in one push; git's default HTTP buffer (1 MB) makes GitHub answer HTTP 400.
  [ -n "$(git config --local --get http.postBuffer 2>/dev/null)" ] || git config --local http.postBuffer 524288000
}

GIT_ERR=""
# Human-readable hint for the last git network/HTTP error in $GIT_ERR.
git_err_hint() {
  local hint
  if printf '%s' "$GIT_ERR" | grep -qiE 'could not read Username|Authentication failed|403|denied|not found'; then
    hint="GitHub login problem or no write access (the repo owner must add you as a collaborator). Ask the agent to help you sign in."
  elif printf '%s' "$GIT_ERR" | grep -qiE 'HTTP 4[0-9][0-9]|HTTP 5[0-9][0-9]|RPC failed|unexpected disconnect|hung up|early EOF|send-pack'; then
    hint="GitHub rejected or dropped the upload (network/HTTP error). Just try again in a moment."
  else
    hint="Check your internet connection and try again."
  fi
  printf '%s\nGit said:\n%s' "$hint" "$(printf '%s\n' "$GIT_ERR" | grep -v '^\s*$' | tail -4 | sed 's/^/    /')"
}

in_rebase() { [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; }

ahead_count() { git rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0; }

require_clean() {
  local dirty
  dirty="$(git status --porcelain)"
  [ -z "$dirty" ] || fail "The repo has uncommitted changes, so I'm not touching anything:
$dirty
Show them to the agent or undo them: git stash / git checkout -- ."
}

# Size of the local git history in MB (packed + loose objects).
repo_size_mb() {
  git count-objects -v 2>/dev/null | awk '/^size(-pack)?:/ {k+=$2} END {printf "%d", k/1024}'
}
REPO_WARN_MB="${VALHEIM_REPO_WARN_MB:-750}"
size_warning() {
  local mb; mb="$(repo_size_mb)"
  [ "${mb:-0}" -ge "$REPO_WARN_MB" ] && warn "The repo history is ${mb} MB (warning level: ${REPO_WARN_MB} MB). Ask the repo owner to compact it: docs/COMPACT-HISTORY.md"
  return 0
}

# True when GitHub's history no longer shares a commit with ours (the owner compacted it).
history_rewritten() {
  git rev-parse --verify --quiet '@{u}' >/dev/null || return 1
  ! git merge-base HEAD '@{u}' >/dev/null 2>&1
}

# If a pull brought a newer version of this script, restart with it (once).
restart_if_updated() {
  local before="$1" after
  after="$(git rev-parse -q --verify HEAD:scripts/saver.sh 2>/dev/null)"
  if [ -n "$before" ] && [ "$before" != "$after" ] && [ -z "${SAVER_REEXEC:-}" ]; then
    info "↻ The saver scripts were updated, restarting with the new version..."
    SAVER_REEXEC=1 exec bash "$REPO_DIR/scripts/saver.sh" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
  fi
}

git_pull() {
  info "↓ Fetching the latest state from GitHub..."
  local out script_before
  script_before="$(git rev-parse -q --verify HEAD:scripts/saver.sh 2>/dev/null)"
  if out="$(git fetch --quiet 2>&1)" && history_rewritten; then
    fail "The repo history on GitHub was compacted by the owner. Run './saver resync' once, then try again." 1
  fi
  if ! out="$(git pull --rebase --quiet 2>&1)"; then
    if in_rebase; then
      git rebase --abort >/dev/null 2>&1
      fail "Your not-yet-uploaded changes conflict with newer changes on GitHub. Nothing was changed. Show './saver status' and 'git log --oneline -5 --all' to the agent." 1
    fi
    GIT_ERR="$out"
    fail "Could not download from GitHub. $(git_err_hint)" 1
  fi
  restart_if_updated "$script_before"
}

# Push. Returns 0 on success, 1 on a real conflict (someone else changed the same thing),
# 3 on any other error (network, HTTP, login); the git output is then in $GIT_ERR.
git_push() {
  local out
  out="$(git push --quiet 2>&1)" && return 0
  if ! printf '%s' "$out" | grep -qE 'fetch first|non-fast-forward|failed to update ref|cannot lock ref|stale info'; then
    GIT_ERR="$out"; return 3
  fi
  info "Someone pushed in the meantime, syncing..."
  if ! out="$(git pull --rebase --quiet 2>&1)"; then
    if in_rebase; then git rebase --abort >/dev/null 2>&1; return 1; fi
    GIT_ERR="$out"; return 3
  fi
  out="$(git push --quiet 2>&1)" && return 0
  GIT_ERR="$out"; return 3
}

# Upload commits left over from an earlier failed push.
push_pending() {
  [ "$(ahead_count)" != 0 ] || return 0
  info "↑ Uploading changes that didn't make it to GitHub last time..."
  git_push; local rc=$?
  [ $rc = 0 ] && { ok "Earlier changes uploaded."; return 0; }
  [ $rc = 1 ] && fail "Your earlier unsent changes conflict with newer changes on GitHub. Show './saver status' to the agent." 1
  fail "Upload failed (not a conflict). $(git_err_hint)" 1
}

# ---------- host lock ----------
lock_get() { [ -f "$LOCK_FILE" ] && sed -n "s/^$1=//p" "$LOCK_FILE" | head -1; }
lock_holder() { lock_get host; }

iso_to_epoch() {
  if [ "$OS" = mac ]; then date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null; else date -u -d "$1" +%s 2>/dev/null; fi
}

# " (5 h ago)" style suffix for a lock timestamp; empty if unparsable.
lock_age() {
  local e; e="$(iso_to_epoch "$1")"; [ -n "$e" ] || return 0
  local h=$(( ($(date +%s) - e) / 3600 ))
  if [ "$h" -ge 12 ]; then echo " ($h h ago – maybe they forgot to save?)"; else echo " ($h h ago)"; fi
}

lock_describe() {
  [ -f "$LOCK_FILE" ] || { echo "free (nobody is hosting)"; return; }
  local since; since="$(lock_get since)"
  echo "$(lock_get host) since $since$(lock_age "$since") (machine: $(lock_get machine))"
}

# ---------- commands ----------
cmd_status() {
  require_tools
  # Get the newest state first; only fast-forward a clean copy (status never risks local work).
  if [ -z "$(git status --porcelain)" ] && ! { git fetch --quiet 2>/dev/null && history_rewritten; }; then
    local sb; sb="$(git rev-parse -q --verify HEAD:scripts/saver.sh 2>/dev/null)"
    git pull --ff-only --quiet >/dev/null 2>&1 && restart_if_updated "$sb"
  fi
  git fetch --quiet 2>/dev/null || warn "Could not reach GitHub (showing local state)."
  history_rewritten && warn "The repo history on GitHub was compacted by the owner. Run './saver resync' once."
  size_warning
  local behind
  behind="$(git rev-list --count HEAD..@{u} 2>/dev/null || echo 0)"
  if [ "$behind" != 0 ]; then
    warn "Your repo is $behind commit(s) behind GitHub. The lock state below comes from GitHub; run load/save to sync."
    local remote_lock
    remote_lock="$(git show "@{u}:$LOCK_FILE" 2>/dev/null)"
    if [ -n "$remote_lock" ]; then
      local rs; rs="$(printf '%s\n' "$remote_lock" | sed -n 's/^since=//p')"
      echo "${c_bld}Host:${c_off} $(printf '%s\n' "$remote_lock" | sed -n 's/^host=//p') since $rs$(lock_age "$rs")"
    else
      echo "${c_bld}Host:${c_off} free (nobody is hosting)"
    fi
  else
    echo "${c_bld}Host:${c_off} $(lock_describe)"
  fi
  echo "${c_bld}World:${c_off} $WORLD"
  if repo_has_world; then
    echo "${c_bld}Last save in repo:${c_off} $(describe_repo)"
  else
    echo "${c_bld}Last save in repo:${c_off} none (the repo has no world yet)"
  fi
  echo "${c_bld}Game folder:${c_off} $LOCAL_W"
  if local_has_world; then
    if ! repo_has_world; then
      echo "${c_bld}Local world:${c_off} $(describe_local)"
    else
      case "$(local_vs_repo)" in
        same)  echo "${c_bld}Local world:${c_off} identical to the repo" ;;
        newer) echo "${c_bld}Local world:${c_off} NEWER than the repo ($(describe_local)) – unsaved progress?" ;;
        older) echo "${c_bld}Local world:${c_off} OLDER than the repo ($(describe_local))" ;;
      esac
    fi
  elif [ -d "$LOCAL_W" ]; then
    echo "${c_bld}Local world:${c_off} folder exists but looks incomplete (no _main.N.ok)"
  else
    echo "${c_bld}Local world:${c_off} not in the game folder"
  fi
  if game_running; then echo "${c_bld}Game:${c_off} RUNNING"; else echo "${c_bld}Game:${c_off} not running"; fi
  if [ "$(lock_holder)" = "$(nick 2>/dev/null)" ] && [ "$(cat "$ANNOUNCE_FILE" 2>/dev/null)" = pending ]; then
    warn "You're hosting but haven't announced the server on Discord yet: ./saver announce --code <join code> --password <password> (or --skip)"
  fi
  return 0
}

cmd_load() {
  require_tools
  local me; me="$(nick)"
  game_running && fail "Valheim is running. Close the game/server and try again." 4
  require_clean
  git_pull

  # 1. host lock
  local holder; holder="$(lock_holder)"
  if [ -n "$holder" ] && [ "$holder" != "$me" ]; then
    if [ "$OPT_FORCE" = 1 ]; then
      warn "Taking the lock over from $holder (--force). If they are still playing, their progress will diverge!"
    else
      fail "The world is taken: hosted by $(lock_describe).
Ask them to run ./saver save. If you are sure they are not playing, use --force." 2
    fi
  fi

  repo_has_world || fail "The repo has no complete $WORLD world yet ($REPO_W_REL/). The current host does the first upload: ./saver save"

  # 2. compare with the local world
  local rel=missing
  if [ -d "$LOCAL_W" ]; then
    rel="$(local_vs_repo)"
    case "$rel" in
      same)  info "Your local world is identical to the repo." ;;
      newer)
        warn "Your local world ($(describe_local)) is NEWER than the repo ($(describe_repo))."
        warn "Loading will overwrite it (a backup goes to .backups/)."
        confirm "Overwrite your newer local world with the repo version?" ;;
      older) info "Your local world is older than the repo and will be replaced (with a backup)." ;;
    esac
  fi

  # 3. take the lock (before copying, so races are detected early)
  if [ "$holder" != "$me" ]; then
    printf 'host=%s\nsince=%s\nmachine=%s\n' "$me" "$(now_iso)" "$(hostname 2>/dev/null || echo ?)" > "$LOCK_FILE"
    git add "$LOCK_FILE"
    git commit --quiet -m "🔒 $me is hosting $WORLD" || fail "Could not commit the lock."
    git_push; local prc=$?
    if [ $prc != 0 ]; then
      git reset --hard --quiet HEAD~1   # drop only our unsent lock commit
      [ $prc = 1 ] && { git pull --rebase --quiet >/dev/null 2>&1; fail "Someone else just took the world: $(lock_describe). Nothing was changed." 2; }
      fail "Could not take the lock: upload to GitHub failed (not a conflict). Nothing was changed. $(git_err_hint)" 1
    fi
    ok "Lock taken: you ($me) are the host."
  else
    info "You already hold the lock."
  fi

  # 4. copy
  if [ "$rel" != same ]; then
    backup_local
    mirror "$REPO_W" "$LOCAL_W"
    ok "World $WORLD (save #$(save_no "$REPO_W")) copied into the game."
  fi
  world_commit > "$STATE_FILE"
  if [ "$holder" != "$me" ] || [ ! -f "$ANNOUNCE_FILE" ]; then echo pending > "$ANNOUNCE_FILE"; fi
  ok "World ready. Start Valheim and host the $WORLD world (tick 'Start server')."
  echo
  echo "${c_bld}NEXT STEP (required):${c_off} once the server is running, announce it on Discord with the join code and password:"
  echo "  ./saver announce --code <join code> --password <password>"
  echo "  (no code/password: ./saver announce   ·   the host doesn't want to announce: ./saver announce --skip)"
  echo "When you're finished playing: quit the game, then ./saver save"
}

cmd_save() {
  require_tools
  local me; me="$(nick)"
  game_running && fail "Valheim is running. Quit the game first (the world is written to disk on exit), then save." 4
  if ! local_has_world; then
    [ -f "$LOCAL_WORLDS/$WORLD.db" ] && fail "Found $WORLD.db in the old single-file format. This repo uses the folder format ($WORLD/). Open the world once in a current Valheim version so it gets converted."
    fail "Can't find a complete $WORLD world in $LOCAL_W (needs _main.N.ok/.db2/.fwl2)."
  fi
  require_clean
  git_pull

  # 1. host lock
  local holder; holder="$(lock_holder)"
  if [ -n "$holder" ] && [ "$holder" != "$me" ]; then
    if [ "$OPT_FORCE" = 1 ]; then
      warn "Saving despite $holder's lock (--force)."
    else
      fail "The lock is held by $(lock_describe), not you. Your save would overwrite their game. If this is a mistake, use --force." 2
    fi
  fi

  # 2. freshness checks
  local rel=new
  if repo_has_world; then
    rel="$(local_vs_repo)"
    local base cur; base="$(cat "$STATE_FILE" 2>/dev/null)"; cur="$(world_commit)"
    if [ "$rel" != same ] && [ -n "$base" ] && [ "$base" != "$cur" ]; then
      warn "Someone saved the world after you loaded it ($(describe_repo))."
      warn "Your world: $(describe_local). Uploading replaces their progress with yours."
      confirm "Overwrite their save with your version?"
    elif [ -z "$holder" ] && [ "$rel" = newer ]; then
      warn "Nobody had the world loaded (no host lock), so it looks like you played without './saver load' first."
      warn "Your world: $(describe_local). Repo: $(describe_repo)."
      warn "If you started from the latest repo save, uploading is safe. If someone else also played meanwhile, their progress would be replaced."
      confirm "Upload your world as the new shared save?"
    elif [ -z "$base" ] && [ "$holder" = "$me" ]; then
      warn "I don't know which version you loaded (no .saver-state)."
    fi
    if [ "$rel" = older ]; then
      warn "Your local world ($(describe_local)) is OLDER than the repo ($(describe_repo))."
      confirm "Upload the older version anyway?"
    fi
  fi

  # 3. size guard (GitHub rejects files over 100 MB)
  local big
  big="$(find "$LOCAL_W" -type f -size +"${MAX_FILE_MB}"M 2>/dev/null)"
  [ -z "$big" ] || fail "These files are over ${MAX_FILE_MB} MB and GitHub would reject them:
$big
Ask the agent to set up Git LFS for them."

  # 4. copy into the repo
  if [ "$rel" = same ]; then
    info "The world hasn't changed since the last save."
  else
    mirror "$LOCAL_W" "$REPO_W"
    git add -A "$REPO_W_REL"
  fi

  if [ "$(cat "$ANNOUNCE_FILE" 2>/dev/null)" = pending ]; then
    warn "This hosting session was never announced on Discord (no join code was posted). Next time run './saver announce' after starting the server."
  fi
  local release=1
  [ "$OPT_KEEP" = 1 ] && release=0
  if [ "$release" = 1 ] && [ -f "$LOCK_FILE" ]; then git rm --quiet "$LOCK_FILE"; fi

  if git diff --cached --quiet; then
    if [ "$(ahead_count)" = 0 ]; then ok "Nothing to push."; return 0; fi
    push_pending
    world_commit > "$STATE_FILE"
    return 0
  fi

  local msg
  if [ "$rel" != same ]; then
    local size; size="$(du -sh "$REPO_W" | cut -f1)"
    msg="💾 Save $WORLD #$(save_no "$REPO_W"): $me ($(date '+%Y-%m-%d %H:%M'), $size)"
    [ "$release" = 1 ] && msg="$msg + 🔓"
  else
    msg="🔓 $me stopped hosting $WORLD (world unchanged)"
  fi
  git commit --quiet -m "$msg" || fail "Commit failed."
  info "↑ Uploading to GitHub..."
  git_push; local prc=$?
  if [ $prc = 1 ]; then
    fail "Upload failed: someone else changed the world on GitHub at the same time (conflict). Your save is kept locally; do NOT delete the folder. Show './saver status' to the agent." 1
  elif [ $prc != 0 ]; then
    fail "Upload failed (not a conflict). Your save is kept safely in a local commit; run './saver save' again to retry the upload.
$(git_err_hint)" 1
  fi
  world_commit > "$STATE_FILE"
  [ "$rel" != same ] && ok "World saved to the repo (save #$(save_no "$REPO_W"))."
  if [ "$release" = 1 ]; then rm -f "$ANNOUNCE_FILE"; ok "Lock released, others can load the world now."; else ok "You still hold the lock."; fi
}

cmd_release() {
  require_tools
  local me; me="$(nick)"
  require_clean
  git_pull
  [ -f "$LOCK_FILE" ] || { push_pending; ok "Nobody holds the lock."; return 0; }
  local holder; holder="$(lock_holder)"
  if [ "$holder" != "$me" ] && [ "$OPT_FORCE" != 1 ]; then
    fail "The lock is held by $holder, not you. Only release it if you know they are not playing: --force" 2
  fi
  if [ "$holder" = "$me" ] && local_has_world && repo_has_world && [ "$(local_vs_repo)" = newer ]; then
    warn "Your local world is newer than the repo. Releasing without saving drops that progress for everyone else."
    confirm "Release the lock WITHOUT saving the world?"
  fi
  git rm --quiet "$LOCK_FILE"
  git commit --quiet -m "🔓 Lock released by $me (no save)"
  git_push; local prc=$?
  [ $prc = 1 ] && fail "Upload failed: conflict with newer changes on GitHub. Show './saver status' to the agent." 1
  [ $prc != 0 ] && fail "Upload failed (not a conflict). Run './saver release' again to retry. $(git_err_hint)" 1
  rm -f "$ANNOUNCE_FILE"
  ok "Lock released."
}

cmd_doctor() {
  # Checks everything a player needs, in order. Exit 0 = ready to play, 1 = something to fix.
  local bad=0
  good() { printf '%s✔%s %s\n' "$c_grn" "$c_off" "$*"; }
  bad()  { printf '%s✖%s %s\n' "$c_red" "$c_off" "$1"; [ $# -ge 2 ] && printf '    → %s\n' "$2"; bad=1; }
  note() { printf '%s•%s %s\n' "$c_yel" "$c_off" "$*"; }

  if command -v git >/dev/null; then good "git installed ($(git --version | sed 's/git version //'))"
  else bad "git is not installed" "macOS: xcode-select --install   Windows: winget install --id Git.Git -e"; fi

  if command -v gh >/dev/null; then
    if gh auth status >/dev/null 2>&1; then good "GitHub CLI (gh) installed and signed in"
    else note "GitHub CLI (gh) installed but not signed in (optional; only needed if git can't log in: gh auth login, then gh auth setup-git)"; fi
  else
    note "GitHub CLI (gh) not installed (optional; helps with signing in: brew install gh / winget install --id GitHub.cli -e)"
  fi

  local n; n="${VALHEIM_NICK:-$(git config user.name 2>/dev/null)}"
  if [ -n "$n" ]; then good "nickname: $n"
  else bad "no nickname set" "git config --global user.name \"YourNick\""; fi
  [ -n "$(git config user.email 2>/dev/null)" ] || bad "no git e-mail set (needed for saving)" "git config --global user.email \"you@example.com\" (any address works)"

  configure_git
  if [ "$(git config --local --get http.postBuffer)" -ge 52428800 ] 2>/dev/null; then good "large uploads enabled (http.postBuffer)"
  else bad "http.postBuffer is too small" "git config --local http.postBuffer 524288000"; fi

  local remote; remote="$(git remote get-url origin 2>/dev/null)"
  if [ -z "$remote" ]; then
    bad "this folder has no GitHub remote" "clone the repo: git clone https://github.com/matpiwowarski/valheim-saves.git"
  else
    local out
    if out="$(GIT_TERMINAL_PROMPT=0 git ls-remote --heads origin 2>&1)"; then good "can download from GitHub ($remote)"
    else bad "can't reach GitHub" "check the internet connection. Git said: $(printf '%s' "$out" | tail -1)"; fi
    if out="$(GIT_TERMINAL_PROMPT=0 git push --dry-run --quiet origin HEAD 2>&1)"; then good "can upload saves to GitHub (write access OK)"
    elif printf '%s' "$out" | grep -qiE '403|denied|not allowed'; then
      bad "signed in, but no write access to the repo" "ask the repo owner to add your GitHub account as a collaborator, then accept the e-mail invite"
    elif printf '%s' "$out" | grep -qiE 'fetch first|non-fast-forward|rejected'; then
      good "can upload saves to GitHub (write access OK; your copy is just behind, load/save will sync it)"
    else
      bad "can't upload to GitHub (not signed in?)" "sign in: gh auth login (choose GitHub.com, HTTPS, browser), then gh auth setup-git. Git said: $(printf '%s' "$out" | tail -1)"
    fi
  fi

  if [ -d "$LOCAL_WORLDS" ]; then good "game folder found: $LOCAL_WORLDS"
  else bad "game folder not found: $LOCAL_WORLDS" "start Valheim once (or set VALHEIM_WORLDS_DIR if you use a custom folder)"; fi
  if local_has_world; then good "world $WORLD is in the game folder (save #$(save_no "$LOCAL_W"))"
  else note "world $WORLD is not in the game folder yet (that's fine: './saver load' puts it there)"; fi
  if game_running; then note "Valheim is running (close it before load/save)"; fi

  if [ -n "${VALHEIM_ANNOUNCE_DRY_RUN:-}" ]; then note "Discord announce in dry-run mode (test)"
  elif command -v gh >/dev/null && gh auth status >/dev/null 2>&1 && [ -f "$PUBKEY" ]; then good "Discord announce ready (gh signed in)"
  elif [ ! -f "$PUBKEY" ]; then note "Discord announce not set up by the owner yet (scripts/setup-announce-key.sh)"
  else bad "Discord announce needs the GitHub CLI signed in (required for hosting)" "install gh (brew install gh / winget install --id GitHub.cli -e), then: gh auth login"; fi
  local mb; mb="$(repo_size_mb)"
  if [ "${mb:-0}" -ge "$REPO_WARN_MB" ]; then note "repo history is ${mb} MB: time to compact it (docs/COMPACT-HISTORY.md)"
  else good "repo history size OK (${mb} MB)"; fi
  if git fetch --quiet 2>/dev/null && history_rewritten; then bad "GitHub history was compacted" "./saver resync"; fi

  echo
  if [ "$bad" = 0 ]; then ok "Ready to play. Next: ./saver load"; return 0; fi
  fail "Some things need fixing (see ✖ above)." 1
}

cmd_resync() {
  # After the owner compacted the history: switch this copy to GitHub's new history.
  require_tools
  require_clean
  info "↓ Fetching the latest state from GitHub..."
  git fetch --quiet || fail "Could not download from GitHub."
  if ! history_rewritten; then ok "Your copy already matches GitHub's history. Nothing to do."; return 0; fi
  # Is there anything here that GitHub doesn't have? Compare the world and the lock with GitHub's.
  if ! git diff --quiet HEAD '@{u}' -- worlds HOST.lock 2>/dev/null; then
    local b; b="backup-before-resync-$(stamp)"
    warn "Your copy has a world or lock state that differs from GitHub's (maybe a save that was never uploaded)."
    warn "It will be kept in a local backup branch: $b"
    confirm "Switch to GitHub's new history anyway?"
    git branch --quiet "$b" HEAD
  fi
  git reset --hard --quiet '@{u}' || fail "Could not switch to the new history."
  git reflog expire --expire=now --all >/dev/null 2>&1
  git gc --prune=now --quiet >/dev/null 2>&1
  world_commit > "$STATE_FILE"
  ok "Done: your copy now follows GitHub's compacted history."
}

# ---------- Discord announce (join code + password, encrypted for GitHub Actions) ----------
# The repo is public, so the join code and password are encrypted with config/announce-public.pem
# before they leave this computer. Only the GitHub Action can decrypt them (private key = repo secret
# ANNOUNCE_PRIVATE_KEY) and post them to Discord. Set up once by the owner: scripts/setup-announce-key.sh
PUBKEY="$REPO_DIR/config/announce-public.pem"

encrypt_for_actions() {
  # stdin: plaintext -> stdout: base64 ciphertext (RSA-OAEP, SHA-1)
  local out
  out="$(openssl pkeyutl -encrypt -pubin -inkey "$PUBKEY" -pkeyopt rsa_padding_mode:oaep 2>/dev/null | openssl base64 -A)" \
    && [ -n "$out" ] && { printf '%s' "$out"; return 0; }
  openssl rsautl -encrypt -oaep -pubin -inkey "$PUBKEY" 2>/dev/null | openssl base64 -A
}

clean_field() { printf '%s' "$1" | tr '\t' ' ' | tr -d '\000-\037' | sed 's/^ *//;s/ *$//'; }

cmd_announce() {
  # ./saver announce --code <join code> [--password <password>]
  require_tools
  local me; me="$(nick)"
  if [ "$OPT_SKIP" = 1 ]; then echo skipped > "$ANNOUNCE_FILE"; ok "OK, not announcing this session on Discord."; return 0; fi
  [ -f "$PUBKEY" ] || fail "Announcing isn't set up yet (no config/announce-public.pem). The repo owner runs scripts/setup-announce-key.sh once."
  command -v openssl >/dev/null || fail "openssl is missing (it ships with macOS and Git for Windows)."
  local holder; holder="$(lock_holder)"
  [ "$holder" = "$me" ] || warn "You don't hold the host lock (holder: ${holder:-nobody}). Announcing anyway."
  local code="${OPT_CODE:-}" pw="${OPT_PASSWORD:-${VALHEIM_SERVER_PASSWORD:-}}"
  if [ -z "$code" ] && [ -t 0 ]; then printf 'Join code (shown in game after the server starts): '; read -r code; fi
  if [ -z "$pw" ] && [ -t 0 ]; then printf 'Server password (leave empty if none): '; read -r pw; fi
  code="$(clean_field "$code")"; pw="$(clean_field "$pw")"; local who; who="$(clean_field "$me")"
  [ ${#code} -le 32 ] || fail "That join code looks too long."
  [ ${#pw} -le 64 ] || fail "The password is too long to announce (max 64 characters)."
  local who_short; who_short="$(printf '%s' "$who" | cut -c1-40)"
  local cipher
  cipher="$(printf 'v1\n%s\n%s\n%s\n%s\n' "$who_short" "$WORLD" "$code" "$pw" | encrypt_for_actions)"
  [ -n "$cipher" ] || fail "Could not encrypt the join code (openssl failed)."
  if [ -n "${VALHEIM_ANNOUNCE_DRY_RUN:-}" ]; then printf 'DRY RUN, encrypted payload: %s\n' "$cipher"; echo done > "$ANNOUNCE_FILE"; ok "Encrypted (not sent)."; return 0; fi
  command -v gh >/dev/null || fail "The GitHub CLI (gh) is needed to announce. Install it (macOS: brew install gh, Windows: winget install --id GitHub.cli -e) and sign in: gh auth login"
  gh auth status >/dev/null 2>&1 || fail "The GitHub CLI isn't signed in. Run: gh auth login"
  local repo; repo="$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')"
  gh workflow run discord.yml --repo "$repo" --ref main -f announce="$cipher" >/dev/null 2>&1 \
    || fail "Could not start the Discord announcement on GitHub (check gh auth status and your write access)."
  echo done > "$ANNOUNCE_FILE"
  ok "Sent (encrypted). The Discord message appears in about 20 seconds${code:+ with join code $code}${pw:+ and the password as a spoiler}."
}

# ---------- main ----------
CMD="${1:-status}"; [ $# -gt 0 ] && shift
OPT_CODE=""; OPT_PASSWORD=""; OPT_SKIP=0
while [ $# -gt 0 ]; do
  a="$1"; shift
  case "$a" in
    --skip) OPT_SKIP=1 ;;
    --code) OPT_CODE="${1:-}"; [ $# -gt 0 ] && shift ;;
    --password) OPT_PASSWORD="${1:-}"; [ $# -gt 0 ] && shift ;;
    --yes|-y) OPT_YES=1 ;;
    --force) OPT_FORCE=1 ;;
    --keep-lock) OPT_KEEP=1 ;;
    *) fail "Unknown option: $a" ;;
  esac
done
unset a

case "$CMD" in
  status)  cmd_status ;;
  load)    cmd_load ;;
  save)    cmd_save ;;
  release) cmd_release ;;
  doctor|setup) cmd_doctor ;;
  resync)  cmd_resync ;;
  announce) cmd_announce ;;
  -h|--help|help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) fail "Unknown command: $CMD (available: status, load, save, release, announce, doctor, resync)" ;;
esac
