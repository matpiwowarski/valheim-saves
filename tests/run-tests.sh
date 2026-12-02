#!/usr/bin/env bash
# End-to-end tests for the saver scripts. Uses a throwaway bare repo and fake game folders,
# never your real game folder or the real GitHub repo.
#
#   tests/run-tests.sh           test scripts/saver.sh
#   tests/run-tests.sh ps        test scripts/saver.ps1 (pwsh; set SAVER_PS=powershell for Windows PowerShell 5.1)

set -u
IMPL="${1:-bash}"
SRC="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d 2>/dev/null || mktemp -d -t saver)"
trap 'rm -rf "$T"' EXIT
PASS=0; FAILED=0
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WIN=1 ;; *) WIN=0 ;; esac

native() { if [ "$WIN" = 1 ]; then cygpath -w "$1"; else echo "$1"; fi; }
PS_BIN="${SAVER_PS:-pwsh}"; command -v "$PS_BIN" >/dev/null 2>&1 || PS_BIN=powershell

# run <user> <args...>  -> sets OUT and RC
run() {
  local u="$1"; shift
  if [ "$IMPL" = ps ]; then
    OUT="$(cd "$T/$u" && VALHEIM_WORLDS_DIR="$(native "$T/game_$u")" "$PS_BIN" -NoProfile -ExecutionPolicy Bypass -File scripts/saver.ps1 "$@" </dev/null 2>&1)"; RC=$?
  else
    OUT="$(cd "$T/$u" && VALHEIM_WORLDS_DIR="$T/game_$u" ./saver "$@" </dev/null 2>&1)"; RC=$?
  fi
}
check() { # check <description> <expected rc> [grep pattern]
  local ok=1
  [ "$RC" = "$2" ] || ok=0
  if [ $# -ge 3 ] && ! printf '%s' "$OUT" | grep -q -- "$3"; then ok=0; fi
  if [ "$ok" = 1 ]; then PASS=$((PASS+1)); echo "  ok   $1"
  else FAILED=$((FAILED+1)); echo "  FAIL $1 (rc=$RC, want $2${3:+, /$3/})"; printf '%s\n' "$OUT" | sed 's/^/       | /'; fi
}
assert() { # assert <description> <command...>
  local d="$1"; shift
  if "$@"; then PASS=$((PASS+1)); echo "  ok   $d"; else FAILED=$((FAILED+1)); echo "  FAIL $d"; fi
}

# fake world in folder format: make_world <dir> <N> [seed]
make_world() {
  local d="$1" n="$2" s="${3:-a}"
  rm -rf "$d"; mkdir -p "$d"
  printf 'chunk-%s-1' "$s" > "$d/1e_1e__1_$n.chunk"
  printf 'chunk-%s-2' "$s" > "$d/20_20__1_1.chunk"
  for e in chunks db2 fwl2; do printf '%s-%s-%s' "$e" "$n" "$s" > "$d/_main.$n.$e"; done
  printf '*' > "$d/_main.$n.ok"
}
# simulate an in-game save: bump N, rewrite one chunk, drop the old one
play() {
  local d="$1" n m
  n="$(ls "$d" | sed -n 's/^_main\.\([0-9]*\)\.ok$/\1/p' | sort -n | tail -1)"; m=$((n+1))
  for e in chunks db2 fwl2 ok; do mv "$d/_main.$n.$e" "$d/_main.$m.$e"; done
  printf 'played-%s-%s' "$m" "$RANDOM" >> "$d/_main.$m.db2"
  rm -f "$d"/1e_1e__1_*.chunk; printf 'chunk-new-%s' "$m" > "$d/1e_1e__1_$m.chunk"
  sleep 1; touch "$d"/*
}
same_dir() { diff -rq -x .DS_Store "$1" "$2" >/dev/null; }

# ---------- setup ----------
git init -q --bare "$T/remote.git"
git -C "$T/remote.git" symbolic-ref HEAD refs/heads/main
mkdir "$T/seed"
(cd "$SRC" && git ls-files) | grep -v '^worlds/Gayheim/' | while IFS= read -r f; do
  mkdir -p "$T/seed/$(dirname "$f")"; cp -p "$SRC/$f" "$T/seed/$f"
done
git -C "$T/seed" init -q -b main
git -C "$T/seed" -c user.name=seed -c user.email=s@x add -A
git -C "$T/seed" -c user.name=seed -c user.email=s@x commit -qm seed
git -C "$T/seed" push -q "$T/remote.git" main 2>/dev/null
for u in Roman Mateusz; do
  git clone -q "$T/remote.git" "$T/$u" 2>/dev/null
  git -C "$T/$u" config user.name "$u"; git -C "$T/$u" config user.email "$u@x"
  mkdir -p "$T/game_$u"
done
W=Gayheim
echo "Testing $IMPL implementation"

# ---------- scenarios ----------
make_world "$T/game_Roman/$W" 10 roman
mkdir -p "$T/game_Roman/${W}_backup_auto-20260101-000000"; echo x > "$T/game_Roman/${W}_backup_auto-20260101-000000/junk"
touch "$T/game_Roman/$W/.DS_Store"

VALHEIM_ANNOUNCE_DRY_RUN=1 run Roman doctor;  check "doctor: ready on a configured machine" 0 "Ready to play"
run Roman load;    check "load with empty repo fails clearly" 1 "no complete"
run Roman status;  check "status works before first upload" 0 "none"
run Roman save;    check "first upload without lock" 0 "save #10"
assert "backup_auto folder not uploaded" test ! -e "$T/Roman/worlds/${W}_backup_auto-20260101-000000"
assert ".DS_Store not committed" sh -c "! git -C '$T/Roman' ls-files | grep -q DS_Store"
run Roman status;  check "status: identical after save (.DS_Store ignored)" 0 "identical"

run Mateusz load;  check "Mateusz loads" 0 "Lock taken"
check "load tells the host to announce (required step)" 0 "NEXT STEP (required)"
run Mateusz status; check "status reminds the host to announce" 0 "haven't announced"
VALHEIM_ANNOUNCE_DRY_RUN=1 run Mateusz announce --skip; check "announce --skip records an explicit decline" 0 "not announcing"
run Mateusz status; assert "no reminder after --skip" sh -c "! printf '%s' \"\$1\" | grep -q \"haven't announced\"" _ "$OUT"
assert "world copied to Mateusz's game" same_dir "$T/game_Mateusz/$W" "$T/game_Roman/$W"
run Roman load;    check "Roman blocked by Mateusz's lock" 2 "Mateusz"
run Roman save;    check "Roman can't save over Mateusz's lock" 2 "not you"

play "$T/game_Mateusz/$W"
run Mateusz status; check "status: local newer" 0 "NEWER"
run Mateusz save;   check "Mateusz saves #11" 0 "save #11"
assert "old chunk removed from repo" test ! -e "$T/Mateusz/worlds/$W/1e_1e__1_10.chunk"
assert "lock released" test ! -e "$T/Mateusz/HOST.lock"

run Roman load;     check "Roman loads newer world (backup made)" 0 "Backup"
assert "Roman got save #11" test -e "$T/game_Roman/$W/_main.11.ok"
assert "stale save #10 removed from Roman's game" test ! -e "$T/game_Roman/$W/_main.10.ok"
assert "Valheim's backup_auto folder left alone" test -e "$T/game_Roman/${W}_backup_auto-20260101-000000/junk"

play "$T/game_Roman/$W"
run Roman release;  check "release with unsaved progress asks" 3 "WITHOUT saving"
run Roman save --keep-lock; check "save with --keep-lock" 0 "still hold"
assert "lock kept" test -e "$T/Roman/HOST.lock"
run Roman save;     check "second save, nothing changed, lock released" 0 "Lock released"

# played without load (no lock), local newer -> needs confirmation, then OK
# (like copying the world by hand on a computer that never ran load)
rm -rf "$T/game_Mateusz/$W" "$T/Mateusz/.saver-state"; cp -R "$T/game_Roman/$W" "$T/game_Mateusz/$W"
play "$T/game_Mateusz/$W"
run Mateusz save;       check "save without load asks for confirmation" 3 "without"
run Mateusz save --yes; check "save without load with --yes" 0 "save #13"

# old local copy must not silently replace the repo
make_world "$T/game_Roman/$W" 5 old
run Roman save;    check "uploading an older world asks" 3 "Confirmation needed"
run Roman load;    check "loading over older local world needs no confirmation" 0 "copied"
run Roman release; check "release own lock" 0 "released"

# newer local world is protected on load
play "$T/game_Roman/$W"
run Roman load;    check "load over newer local world asks" 3 "NEWER"
run Roman load --yes; check "load --yes overwrites (with backup)" 0 "Backup"
run Roman release; check "release" 0 "released"

# someone saved after you loaded
run Mateusz load;  check "Mateusz loads" 0
run Roman load --force; check "Roman takes the lock with --force" 0 "Taking the lock"
play "$T/game_Roman/$W"; run Roman save; check "Roman saves" 0
play "$T/game_Mateusz/$W"
run Mateusz save --force; check "Mateusz's stale save asks before overwriting" 3 "after you loaded"

# race: two people taking the lock at the same moment
run Mateusz release --force --yes
git -C "$T/Roman" pull -q 2>/dev/null; git -C "$T/Mateusz" pull -q 2>/dev/null
mkdir -p "$T/Roman/.git/hooks"
cat > "$T/Roman/.git/hooks/pre-push" <<HOOK
#!/bin/sh
[ -f "$T/hookdone" ] && exit 0
touch "$T/hookdone"
cd "$T/Mateusz" && unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE && printf 'host=Mateusz\nsince=2026-01-01T00:00:00Z\nmachine=m\n' > HOST.lock && git add HOST.lock && git commit -qm "lock M" && git push -q
exit 0
HOOK
chmod +x "$T/Roman/.git/hooks/pre-push"
run Roman load;    check "lock race: loser gets a clear message" 2 "just took"
assert "loser's repo is clean after race" test -z "$(git -C "$T/Roman" status --porcelain)"
run Roman status;  check "status flags very old lock" 0 "forgot to save"

# network/HTTP error during upload (e.g. GitHub HTTP 400) is not reported as a conflict, and a re-run retries
rm -f "$T/Roman/.git/hooks/pre-push"
run Roman release --force --yes; check "release before network test" 0
run Roman load; check "load before network test" 0 "Lock taken"
play "$T/game_Roman/$W"
printf '#!/bin/sh\necho "error: RPC failed; HTTP 400 curl 22 The requested URL returned error: 400" >&2\nexit 1\n' > "$T/Roman/.git/hooks/pre-push"
chmod +x "$T/Roman/.git/hooks/pre-push"
run Roman save;   check "HTTP error is reported as not a conflict" 1 "not a conflict"
assert "save kept as a local commit" test "$(git -C "$T/Roman" rev-list --count '@{u}..HEAD')" = 1
assert "postBuffer configured" test -n "$(git -C "$T/Roman" config --local http.postBuffer)"
rm -f "$T/Roman/.git/hooks/pre-push"
run Roman save;   check "re-running save uploads the pending save" 0 "uploaded"
assert "nothing left to upload" test "$(git -C "$T/Roman" rev-list --count '@{u}..HEAD')" = 0
run Mateusz load; check "others now get the retried save" 0 "copied"
run Mateusz release; check "release" 0 "released"

# history compaction (bash maintainer script) + resync for the other player
if [ "$IMPL" = bash ]; then
  out="$(cd "$T/Roman" && git pull -q 2>&1; SAVER_NO_GH=1 scripts/compact-history.sh </dev/null 2>&1)"; RC=$?; OUT="$out"
  check "compact without --yes only shows the plan" 3 "Nothing changed"
  out="$(cd "$T/Roman" && SAVER_NO_GH=1 scripts/compact-history.sh --yes </dev/null 2>&1)"; RC=$?; OUT="$out"
  check "compact --yes replaces history" 0 "replaced by one commit"
  assert "remote main now has a single commit" test "$(git -C "$T/remote.git" rev-list --count main)" = 1
  assert "history bundle kept locally" sh -c "ls '$T/Roman/.backups/history/'*.bundle >/dev/null"
fi

if [ "$IMPL" != bash ]; then   # simulate the owner's compaction for the PowerShell run
  git -C "$T/Roman" pull -q 2>/dev/null
  NEWC="$(git -C "$T/Roman" commit-tree 'HEAD^{tree}' -m compacted)"
  git -C "$T/Roman" push -q --force origin "$NEWC:main" 2>/dev/null
  git -C "$T/Roman" reset -q --hard "$NEWC"
fi
run Mateusz load;   check "load after compaction asks for resync" 1 "resync"
run Mateusz status; check "status mentions resync" 0 "resync"
run Mateusz resync; check "resync switches to the new history" 0 "Done"
run Mateusz resync; check "second resync is a no-op" 0 "Nothing to do"
run Mateusz load;   check "load works after resync" 0 "Lock taken"
run Mateusz release; check "release after resync" 0 "released"

# Discord announce: join code + password encrypted for GitHub Actions (dry run: encrypt, don't send)
export VALHEIM_ANNOUNCE_DRY_RUN=1
mv "$T/Mateusz/config" "$T/config.saved" 2>/dev/null
run Mateusz announce --code 123456; check "announce before owner setup explains it" 1 "setup-announce-key"
K="$T/keys"; mkdir -p "$K" "$T/Mateusz/config"
openssl genrsa -out "$K/key.pem" 2048 2>/dev/null
openssl rsa -in "$K/key.pem" -pubout -out "$T/Mateusz/config/announce-public.pem" 2>/dev/null
MOD_B64="$(openssl rsa -pubin -in "$T/Mateusz/config/announce-public.pem" -modulus -noout | sed 's/^Modulus=//' | perl -ne 'chomp; print pack("H*", $_)' | openssl base64 -A)"
printf '<RSAKeyValue><Modulus>%s</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>\n' "$MOD_B64" > "$T/Mateusz/config/announce-public.xml"
run Mateusz announce --code 654321 --password 'se"cret pw'; check "announce encrypts the payload" 0 "Encrypted"
CIPHER="$(printf '%s' "$OUT" | sed -n 's/^DRY RUN, encrypted payload: //p' | tr -d '\r')"
PLAIN="$(printf '%s' "$CIPHER" | openssl base64 -d -A | openssl pkeyutl -decrypt -inkey "$K/key.pem" -pkeyopt rsa_padding_mode:oaep 2>/dev/null | tr -d '\r')"
assert "payload decrypts with the private key (format v1)" test "$(printf '%s' "$PLAIN" | sed -n 1p)" = v1
assert "decrypted join code is right" test "$(printf '%s' "$PLAIN" | sed -n 4p)" = 654321
assert "decrypted password is right" test "$(printf '%s' "$PLAIN" | sed -n 5p)" = 'se"cret pw'
assert "password is not visible in the encrypted payload" sh -c "! printf '%s' '$CIPHER' | grep -q secret"
rm -rf "$T/Mateusz/config" "$K"
[ -d "$T/config.saved" ] && mv "$T/config.saved" "$T/Mateusz/config"
unset VALHEIM_ANNOUNCE_DRY_RUN

# an updated script on GitHub is picked up and the command restarts with it
F=scripts/saver.sh; [ "$IMPL" = ps ] && F=scripts/saver.ps1
git -C "$T/Roman" pull -q 2>/dev/null
printf '\n# updated by a maintainer\n' >> "$T/Roman/$F"
git -C "$T/Roman" commit -qam "update script" && git -C "$T/Roman" push -q 2>/dev/null
run Mateusz status; check "status pulls and restarts with the updated script" 0 "restarting with the new version"
assert "Mateusz's copy is up to date after status" test "$(git -C "$T/Mateusz" rev-parse HEAD)" = "$(git -C "$T/remote.git" rev-parse main)"
run Mateusz status; check "no restart when nothing changed" 0 "Host:"
assert "second status did not restart" sh -c "! printf '%s' \"\$1\" | grep -q restarting" _ "$OUT"

# dirty repo is refused
rm -f "$T/Roman/.git/hooks/pre-push"; echo junk > "$T/Roman/stray.txt"
run Roman load;    check "uncommitted changes are refused" 1 "uncommitted"
rm -f "$T/Roman/stray.txt"
run Roman load bogus-option; check "unknown option rejected" 1 "Unknown option"

echo
echo "$PASS passed, $FAILED failed ($IMPL)"
[ "$FAILED" = 0 ]
