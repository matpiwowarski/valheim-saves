# Valheim saver for Windows (PowerShell 5.1+). Same logic as scripts/saver.sh.
# The world is a folder: worlds_local\<WORLD>\ (*.chunk + _main.<N>.chunks/.db2/.fwl2/.ok).
#
# Usage:  .\saver.cmd <command> [options]     (or: powershell -ExecutionPolicy Bypass -File scripts\saver.ps1 <command>)
#   status | load | save | release | doctor | resync | announce
# Options: --yes, --force, --keep-lock, --code <join code>, --password <pw>, --skip (announce)
# Exit codes: 0 OK, 1 error, 2 lock held by someone else, 3 confirmation needed, 4 game running

param(
  [Parameter(Position = 0)][string]$Command = "status",
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$Options = @()
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$RepoDir = Split-Path -Parent $PSScriptRoot
Set-Location $RepoDir

# ---------- configuration ----------
$World = "Gayheim"
$confPath = Join-Path $RepoDir "saver.conf"
if (Test-Path $confPath) {
  foreach ($line in Get-Content $confPath) {
    if ($line -match '^\s*WORLD\s*=\s*"?([^"]+)"?\s*$') { $World = $Matches[1] }
  }
}
if ($env:VALHEIM_WORLD) { $World = $env:VALHEIM_WORLD }
$LockFile = Join-Path $RepoDir "HOST.lock"
$StateFile = Join-Path $RepoDir ".saver-state"
$AnnounceFile = Join-Path $RepoDir ".saver-announce"   # pending | done | skipped (local, for the current hosting session)
function Announce-State { if (Test-Path $AnnounceFile) { ([IO.File]::ReadAllText($AnnounceFile)).Trim() } else { "" } }
function Set-AnnounceState($v) { [IO.File]::WriteAllText($AnnounceFile, "$v`n", (New-Object System.Text.UTF8Encoding($false))) }
$BackupDir = Join-Path $RepoDir ".backups"
$RepoW = Join-Path $RepoDir "worlds\$World"
$RepoWRel = "worlds/$World"
$LocalWorlds = if ($env:VALHEIM_WORLDS_DIR) { $env:VALHEIM_WORLDS_DIR } else { Join-Path $env:USERPROFILE "AppData\LocalLow\IronGate\Valheim\worlds_local" }
$LocalW = Join-Path $LocalWorlds $World
$MaxFileMB = 95
$Junk = @(".DS_Store", "Thumbs.db", "desktop.ini")
$Utf8 = New-Object System.Text.UTF8Encoding($false)

$OptYes = $false; $OptForce = $false; $OptKeep = $false; $OptCode = ""; $OptPassword = ""; $OptSkip = $false
$rest = @($Options)
for ($k = 0; $k -lt $rest.Count; $k++) {
  switch ($rest[$k]) {
    { $_ -in "--yes", "-y" } { $OptYes = $true }
    "--force" { $OptForce = $true }
    "--keep-lock" { $OptKeep = $true }
    "--skip" { $OptSkip = $true }
    "--code" { $k++; if ($k -lt $rest.Count) { $OptCode = $rest[$k] } }
    "--password" { $k++; if ($k -lt $rest.Count) { $OptPassword = $rest[$k] } }
    default { Write-Host "✖ Unknown option: $($rest[$k])" -ForegroundColor Red; exit 1 }
  }
}

function Info($m) { Write-Host $m }
function Ok($m) { Write-Host "✔ $m" -ForegroundColor Green }
function Warn($m) { Write-Host "⚠ $m" -ForegroundColor Yellow }
function Fail($m, $code = 1) { Write-Host "✖ $m" -ForegroundColor Red; exit $code }

function GitOut { $o = & git @args 2>$null; if ($LASTEXITCODE -ne 0) { return "" }; return ($o -join "`n") }

function Get-Nick {
  $n = $env:VALHEIM_NICK
  if (-not $n) { $n = GitOut config user.name }
  if (-not $n) { Fail 'I don''t know your nickname. Set it with: git config --global user.name "YourNick"' }
  return $n
}

function Test-GameRunning {
  return [bool](Get-Process -Name "valheim", "valheim_server" -ErrorAction SilentlyContinue)
}

function Confirm-Step($q) {
  if ($OptYes) { return }
  if (-not [Console]::IsInputRedirected) {
    $a = Read-Host "$q [y/N]"
    if ($a -match '^(y|yes)$') { return }
    Fail "Aborted." 3
  }
  Fail "Confirmation needed: $q  (re-run with --yes if you are sure)" 3
}

# ---------- world folder helpers ----------
function Save-No($dir) {
  if (-not (Test-Path $dir)) { return $null }
  $nums = Get-ChildItem -File $dir | ForEach-Object { if ($_.Name -match '^_main\.(\d+)\.ok$') { [int]$Matches[1] } }
  if (-not $nums) { return $null }
  return ($nums | Measure-Object -Maximum).Maximum
}
function Valid-World($dir) {
  $n = Save-No $dir
  return ($null -ne $n) -and (Test-Path (Join-Path $dir "_main.$n.db2")) -and (Test-Path (Join-Path $dir "_main.$n.fwl2"))
}
function Repo-HasWorld { Valid-World $RepoW }
function Local-HasWorld { Valid-World $LocalW }

function Folder-Signature($dir) {
  # Relative names (-Name) avoid short/long path mismatches (e.g. C:\Users\RUNNER~1 vs runneradmin).
  $items = Get-ChildItem -File -Recurse -Force -Name $dir |
    Where-Object { $leaf = Split-Path -Leaf $_; $leaf -notin $Junk -and $leaf -notlike "._*" } |
    Sort-Object |
    ForEach-Object { $_.Replace('\', '/') + "|" + (Get-FileHash (Join-Path $dir $_)).Hash }
  return ($items -join "`n")
}
function Same-World {
  if (-not (Test-Path $RepoW) -or -not (Test-Path $LocalW)) { return $false }
  return (Folder-Signature $RepoW) -eq (Folder-Signature $LocalW)
}
function Newest-Mtime($dir) {
  $f = Get-ChildItem -File $dir | Where-Object { $_.Name -notin $Junk } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if ($f) { return $f.LastWriteTime } else { return [datetime]::MinValue }
}

function World-Commit { GitOut log -1 --format=%H -- $RepoWRel }
function World-CommitTime { $t = GitOut log -1 --format=%ct -- $RepoWRel; if ($t) { [DateTimeOffset]::FromUnixTimeSeconds([int64]$t).LocalDateTime } else { $null } }
function World-CommitDesc { GitOut log -1 "--format=%an, %ad" "--date=format:%Y-%m-%d %H:%M" -- $RepoWRel }

# "newer" | "older" | "same": save number first, file times as a tie-breaker
function Local-VsRepo {
  if (Same-World) { return "same" }
  $ln = Save-No $LocalW; $rn = Save-No $RepoW
  if ($null -ne $ln -and $null -ne $rn -and $ln -ne $rn) { if ($ln -gt $rn) { return "newer" } else { return "older" } }
  $lt = Newest-Mtime $LocalW; $rt = World-CommitTime
  if ($rt -and $lt -gt $rt) { return "newer" } else { return "older" }
}
function Describe-Local { "save #$(Save-No $LocalW), modified $((Newest-Mtime $LocalW).ToString('yyyy-MM-dd HH:mm'))" }
function Describe-Repo { "save #$(Save-No $RepoW) by $(World-CommitDesc)" }

# Replace folder $dst with an exact copy of $src (old files removed), verified.
function Mirror($src, $dst) {
  $tmp = "$dst.saver-tmp"
  if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
  Copy-Item -Recurse $src $tmp
  if ((Folder-Signature $src) -ne (Folder-Signature $tmp)) { Remove-Item -Recurse -Force $tmp; Fail "Copy verification failed ($tmp)." }
  if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
  Move-Item $tmp $dst
}

function Backup-Local {
  if (-not (Test-Path $LocalW)) { return }
  $dest = Join-Path $BackupDir (Get-Date -Format "yyyyMMdd-HHmmss")
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  Copy-Item -Recurse $LocalW $dest
  Info "Backup of your local world: .backups\$(Split-Path -Leaf $dest)\$World"
}

# ---------- git ----------
function Require-Tools {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail "git is missing. Install Git for Windows: https://git-scm.com/download/win" }
  # A save is several MB in one push; git's default HTTP buffer (1 MB) makes GitHub answer HTTP 400.
  if (-not (GitOut config --local --get http.postBuffer)) { & git config --local http.postBuffer 524288000 }
}

$script:GitErr = ""
function Run-Git { $o = & git @args 2>&1 | Out-String; $script:GitRc = $LASTEXITCODE; return $o }
function Git-ErrHint {
  $e = $script:GitErr
  if ($e -match 'could not read Username|Authentication failed|403|denied|not found') {
    $h = "GitHub login problem or no write access (the repo owner must add you as a collaborator). Ask the agent to help you sign in."
  } elseif ($e -match 'HTTP [45]\d\d|RPC failed|unexpected disconnect|hung up|early EOF|send-pack') {
    $h = "GitHub rejected or dropped the upload (network/HTTP error). Just try again in a moment."
  } else { $h = "Check your internet connection and try again." }
  $tail = ($e -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 4 | ForEach-Object { "    $_" }) -join "`n"
  return "$h`nGit said:`n$tail"
}
function In-Rebase { (Test-Path (GitOut rev-parse --git-path rebase-merge)) -or (Test-Path (GitOut rev-parse --git-path rebase-apply)) }
function Ahead-Count { $n = GitOut rev-list --count "@{u}..HEAD"; if ($n) { [int]$n } else { 0 } }

function Require-Clean {
  $d = GitOut status --porcelain
  if ($d) { Fail "The repo has uncommitted changes, so I'm not touching anything:`n$d`nShow them to the agent or undo them: git stash" }
}

function Repo-SizeMB {
  $kb = 0
  foreach ($l in (& git count-objects -v 2>$null)) { if ($l -match '^size(-pack)?:\s*(\d+)') { $kb += [int64]$Matches[2] } }
  return [int]($kb / 1024)
}
$RepoWarnMB = if ($env:VALHEIM_REPO_WARN_MB) { [int]$env:VALHEIM_REPO_WARN_MB } else { 750 }
function Size-Warning {
  $mb = Repo-SizeMB
  if ($mb -ge $RepoWarnMB) { Warn "The repo history is $mb MB (warning level: $RepoWarnMB MB). Ask the repo owner to compact it: docs/COMPACT-HISTORY.md" }
}
# True when GitHub's history no longer shares a commit with ours (the owner compacted it).
function History-Rewritten {
  & git rev-parse --verify --quiet "@{u}" *> $null
  if ($LASTEXITCODE -ne 0) { return $false }
  & git merge-base HEAD "@{u}" *> $null
  return ($LASTEXITCODE -ne 0)
}

# If a pull brought a newer version of this script, restart with it (once).
function Restart-IfUpdated($before) {
  $after = GitOut rev-parse -q --verify "HEAD:scripts/saver.ps1"
  if ($before -and $before -ne $after -and -not $env:SAVER_REEXEC) {
    Info "↻ The saver scripts were updated, restarting with the new version..."
    $env:SAVER_REEXEC = "1"
    $exe = (Get-Process -Id $PID).Path
    & $exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath $Command @Options
    exit $LASTEXITCODE
  }
}

function Git-Pull {
  Info "↓ Fetching the latest state from GitHub..."
  $scriptBefore = GitOut rev-parse -q --verify "HEAD:scripts/saver.ps1"
  $null = Run-Git fetch --quiet
  if ($script:GitRc -eq 0 -and (History-Rewritten)) { Fail "The repo history on GitHub was compacted by the owner. Run 'resync' once, then try again." }
  $out = Run-Git pull --rebase --quiet
  if ($script:GitRc -ne 0) {
    if (In-Rebase) {
      & git rebase --abort *> $null
      Fail "Your not-yet-uploaded changes conflict with newer changes on GitHub. Nothing was changed. Show 'status' and 'git log --oneline -5 --all' to the agent."
    }
    $script:GitErr = $out
    Fail "Could not download from GitHub. $(Git-ErrHint)"
  }
  Restart-IfUpdated $scriptBefore
}

# Push. Returns 0 on success, 1 on a real conflict, 3 on any other error (network, HTTP, login).
function Git-Push {
  $out = Run-Git push --quiet
  if ($script:GitRc -eq 0) { return 0 }
  if ($out -notmatch 'fetch first|non-fast-forward|failed to update ref|cannot lock ref|stale info') { $script:GitErr = $out; return 3 }
  Info "Someone pushed in the meantime, syncing..."
  $out = Run-Git pull --rebase --quiet
  if ($script:GitRc -ne 0) {
    if (In-Rebase) { & git rebase --abort *> $null; return 1 }
    $script:GitErr = $out; return 3
  }
  $out = Run-Git push --quiet
  if ($script:GitRc -eq 0) { return 0 }
  $script:GitErr = $out; return 3
}

# Upload commits left over from an earlier failed push.
function Push-Pending {
  if ((Ahead-Count) -eq 0) { return }
  Info "↑ Uploading changes that didn't make it to GitHub last time..."
  $rc = Git-Push
  if ($rc -eq 0) { Ok "Earlier changes uploaded."; return }
  if ($rc -eq 1) { Fail "Your earlier unsent changes conflict with newer changes on GitHub. Show 'status' to the agent." }
  Fail "Upload failed (not a conflict). $(Git-ErrHint)"
}

function Git-Commit($msg) {
  $tmp = [IO.Path]::GetTempFileName()
  [IO.File]::WriteAllText($tmp, $msg, $Utf8)
  & git commit --quiet -F $tmp
  $rc = $LASTEXITCODE
  Remove-Item $tmp -Force
  return ($rc -eq 0)
}

# ---------- host lock ----------
function Lock-Get($key) {
  if (-not (Test-Path $LockFile)) { return "" }
  foreach ($l in [IO.File]::ReadAllLines($LockFile)) { if ($l -like "$key=*") { return $l.Substring($key.Length + 1) } }
  return ""
}
function Lock-Age($since) {
  try {
    $t = [DateTime]::ParseExact($since, "yyyy-MM-ddTHH:mm:ssZ", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal)
  } catch { return "" }
  $h = [int][math]::Floor(((Get-Date).ToUniversalTime() - $t).TotalHours)
  if ($h -ge 12) { return " ($h h ago – maybe they forgot to save?)" } else { return " ($h h ago)" }
}
function Lock-Describe {
  if (-not (Test-Path $LockFile)) { return "free (nobody is hosting)" }
  $since = Lock-Get since
  return "$(Lock-Get host) since $since$(Lock-Age $since) (machine: $(Lock-Get machine))"
}

# ---------- commands ----------
function Cmd-Status {
  Require-Tools
  # Get the newest state first; only fast-forward a clean copy (status never risks local work).
  if (-not (GitOut status --porcelain)) {
    & git fetch --quiet 2>$null
    if (-not (History-Rewritten)) {
      $sb = GitOut rev-parse -q --verify "HEAD:scripts/saver.ps1"
      & git pull --ff-only --quiet *> $null
      if ($LASTEXITCODE -eq 0) { Restart-IfUpdated $sb }
    }
  }
  & git fetch --quiet 2>$null
  if ($LASTEXITCODE -ne 0) { Warn "Could not reach GitHub (showing local state)." }
  if (History-Rewritten) { Warn "The repo history on GitHub was compacted by the owner. Run 'resync' once." }
  Size-Warning
  $behind = GitOut rev-list --count "HEAD..@{u}"
  if ($behind -and $behind -ne "0") {
    Warn "Your repo is $behind commit(s) behind GitHub. The lock state below comes from GitHub; run load/save to sync."
    $rl = GitOut show "@{u}:HOST.lock"
    if ($rl) {
      $h = ($rl -split "`n" | Where-Object { $_ -like "host=*" }) -replace '^host=', ''
      $s = ($rl -split "`n" | Where-Object { $_ -like "since=*" }) -replace '^since=', ''
      Info "Host: $h since $s$(Lock-Age $s)"
    } else { Info "Host: free (nobody is hosting)" }
  } else { Info "Host: $(Lock-Describe)" }
  Info "World: $World"
  if (Repo-HasWorld) { Info "Last save in repo: $(Describe-Repo)" } else { Info "Last save in repo: none (the repo has no world yet)" }
  Info "Game folder: $LocalW"
  if (Local-HasWorld) {
    if (-not (Repo-HasWorld)) { Info "Local world: $(Describe-Local)" }
    else {
      switch (Local-VsRepo) {
        "same" { Info "Local world: identical to the repo" }
        "newer" { Info "Local world: NEWER than the repo ($(Describe-Local)) – unsaved progress?" }
        "older" { Info "Local world: OLDER than the repo ($(Describe-Local))" }
      }
    }
  } elseif (Test-Path $LocalW) { Info "Local world: folder exists but looks incomplete (no _main.N.ok)" }
  else { Info "Local world: not in the game folder" }
  if (Test-GameRunning) { Info "Game: RUNNING" } else { Info "Game: not running" }
  if ((Lock-Get host) -and (Lock-Get host) -eq (GitOut config user.name) -and (Announce-State) -eq "pending") {
    Warn "You're hosting but haven't announced the server on Discord yet: .\saver.cmd announce --code <join code> --password <password> (or --skip)"
  }
}

function Cmd-Load {
  Require-Tools
  $me = Get-Nick
  if (Test-GameRunning) { Fail "Valheim is running. Close the game/server and try again." 4 }
  Require-Clean
  Git-Pull

  $holder = Lock-Get host
  if ($holder -and $holder -ne $me) {
    if ($OptForce) { Warn "Taking the lock over from $holder (--force). If they are still playing, their progress will diverge!" }
    else { Fail "The world is taken: hosted by $(Lock-Describe).`nAsk them to save. If you are sure they are not playing, use --force." 2 }
  }

  if (-not (Repo-HasWorld)) { Fail "The repo has no complete $World world yet ($RepoWRel/). The current host does the first upload: .\saver.cmd save" }

  $rel = "missing"
  if (Test-Path $LocalW) {
    $rel = Local-VsRepo
    switch ($rel) {
      "same" { Info "Your local world is identical to the repo." }
      "newer" {
        Warn "Your local world ($(Describe-Local)) is NEWER than the repo ($(Describe-Repo))."
        Warn "Loading will overwrite it (a backup goes to .backups\)."
        Confirm-Step "Overwrite your newer local world with the repo version?"
      }
      "older" { Info "Your local world is older than the repo and will be replaced (with a backup)." }
    }
  }

  if ($holder -ne $me) {
    $lock = "host=$me`nsince=$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))`nmachine=$env:COMPUTERNAME`n"
    [IO.File]::WriteAllText($LockFile, $lock, $Utf8)
    & git add HOST.lock
    if (-not (Git-Commit "🔒 $me is hosting $World")) { Fail "Could not commit the lock." }
    $prc = Git-Push
    if ($prc -ne 0) {
      & git reset --hard --quiet HEAD~1   # drop only our unsent lock commit
      if ($prc -eq 1) { & git pull --rebase --quiet *> $null; Fail "Someone else just took the world: $(Lock-Describe). Nothing was changed." 2 }
      Fail "Could not take the lock: upload to GitHub failed (not a conflict). Nothing was changed. $(Git-ErrHint)"
    }
    Ok "Lock taken: you ($me) are the host."
  } else { Info "You already hold the lock." }

  if ($rel -ne "same") {
    Backup-Local
    Mirror $RepoW $LocalW
    Ok "World $World (save #$(Save-No $RepoW)) copied into the game."
  }
  [IO.File]::WriteAllText($StateFile, (World-Commit), $Utf8)
  if ($holder -ne $me -or -not (Test-Path $AnnounceFile)) { Set-AnnounceState "pending" }
  Ok "World ready. Start Valheim and host the $World world (tick 'Start server')."
  Write-Host ""
  Write-Host "NEXT STEP (required): once the server is running, announce it on Discord with the join code and password:"
  Write-Host "  .\saver.cmd announce --code <join code> --password <password>"
  Write-Host "  (no code/password: .\saver.cmd announce   ·   the host doesn't want to announce: .\saver.cmd announce --skip)"
  Write-Host "When you're finished playing: quit the game, then .\saver.cmd save"
}

function Cmd-Save {
  Require-Tools
  $me = Get-Nick
  if (Test-GameRunning) { Fail "Valheim is running. Quit the game first (the world is written to disk on exit), then save." 4 }
  if (-not (Local-HasWorld)) {
    if (Test-Path (Join-Path $LocalWorlds "$World.db")) { Fail "Found $World.db in the old single-file format. This repo uses the folder format ($World\). Open the world once in a current Valheim version so it gets converted." }
    Fail "Can't find a complete $World world in $LocalW (needs _main.N.ok/.db2/.fwl2)."
  }
  Require-Clean
  Git-Pull

  $holder = Lock-Get host
  if ($holder -and $holder -ne $me) {
    if ($OptForce) { Warn "Saving despite $holder's lock (--force)." }
    else { Fail "The lock is held by $(Lock-Describe), not you. Your save would overwrite their game. If this is a mistake, use --force." 2 }
  }

  $rel = "new"
  if (Repo-HasWorld) {
    $rel = Local-VsRepo
    $base = if (Test-Path $StateFile) { ([IO.File]::ReadAllText($StateFile)).Trim() } else { "" }
    $cur = World-Commit
    if ($rel -ne "same" -and $base -and $base -ne $cur) {
      Warn "Someone saved the world after you loaded it ($(Describe-Repo))."
      Warn "Your world: $(Describe-Local). Uploading replaces their progress with yours."
      Confirm-Step "Overwrite their save with your version?"
    } elseif (-not $holder -and $rel -eq "newer") {
      Warn "Nobody had the world loaded (no host lock), so it looks like you played without 'load' first."
      Warn "Your world: $(Describe-Local). Repo: $(Describe-Repo)."
      Warn "If you started from the latest repo save, uploading is safe. If someone else also played meanwhile, their progress would be replaced."
      Confirm-Step "Upload your world as the new shared save?"
    } elseif (-not $base -and $holder -eq $me) { Warn "I don't know which version you loaded (no .saver-state)." }
    if ($rel -eq "older") {
      Warn "Your local world ($(Describe-Local)) is OLDER than the repo ($(Describe-Repo))."
      Confirm-Step "Upload the older version anyway?"
    }
  }

  $big = Get-ChildItem -File -Recurse $LocalW | Where-Object { $_.Length -gt $MaxFileMB * 1MB }
  if ($big) { Fail "These files are over $MaxFileMB MB and GitHub would reject them:`n$($big.FullName -join "`n")`nAsk the agent to set up Git LFS for them." }

  if ($rel -eq "same") { Info "The world hasn't changed since the last save." }
  else {
    Mirror $LocalW $RepoW
    & git add -A $RepoWRel
  }
  if ((Announce-State) -eq "pending") { Warn "This hosting session was never announced on Discord (no join code was posted). Next time run 'announce' after starting the server." }
  $release = -not $OptKeep
  if ($release -and (Test-Path $LockFile)) { & git rm --quiet HOST.lock | Out-Null }

  & git diff --cached --quiet
  if ($LASTEXITCODE -eq 0) {
    if ((Ahead-Count) -eq 0) { Ok "Nothing to push."; return }
    Push-Pending
    [IO.File]::WriteAllText($StateFile, (World-Commit), $Utf8)
    return
  }

  if ($rel -ne "same") {
    $mb = [math]::Round(((Get-ChildItem -File -Recurse $RepoW | Measure-Object Length -Sum).Sum) / 1MB, 1)
    $msg = "💾 Save $World #$(Save-No $RepoW): $me ($(Get-Date -Format 'yyyy-MM-dd HH:mm'), ${mb}M)"
    if ($release) { $msg += " + 🔓" }
  } else { $msg = "🔓 $me stopped hosting $World (world unchanged)" }
  if (-not (Git-Commit $msg)) { Fail "Commit failed." }
  Info "↑ Uploading to GitHub..."
  $prc = Git-Push
  if ($prc -eq 1) { Fail "Upload failed: someone else changed the world on GitHub at the same time (conflict). Your save is kept locally; do NOT delete the folder. Show 'status' to the agent." }
  if ($prc -ne 0) { Fail "Upload failed (not a conflict). Your save is kept safely in a local commit; run 'save' again to retry the upload.`n$(Git-ErrHint)" }
  [IO.File]::WriteAllText($StateFile, (World-Commit), $Utf8)
  if ($rel -ne "same") { Ok "World saved to the repo (save #$(Save-No $RepoW))." }
  if ($release) { Remove-Item -Force $AnnounceFile -ErrorAction SilentlyContinue; Ok "Lock released, others can load the world now." } else { Ok "You still hold the lock." }
}

function Cmd-Release {
  Require-Tools
  $me = Get-Nick
  Require-Clean
  Git-Pull
  if (-not (Test-Path $LockFile)) { Push-Pending; Ok "Nobody holds the lock."; return }
  $holder = Lock-Get host
  if ($holder -ne $me -and -not $OptForce) { Fail "The lock is held by $holder, not you. Only release it if you know they are not playing: --force" 2 }
  if ($holder -eq $me -and (Local-HasWorld) -and (Repo-HasWorld) -and (Local-VsRepo) -eq "newer") {
    Warn "Your local world is newer than the repo. Releasing without saving drops that progress for everyone else."
    Confirm-Step "Release the lock WITHOUT saving the world?"
  }
  & git rm --quiet HOST.lock | Out-Null
  if (-not (Git-Commit "🔓 Lock released by $me (no save)")) { Fail "Commit failed." }
  Remove-Item -Force $AnnounceFile -ErrorAction SilentlyContinue
  $prc = Git-Push
  if ($prc -eq 1) { Fail "Upload failed: conflict with newer changes on GitHub. Show 'status' to the agent." }
  if ($prc -ne 0) { Fail "Upload failed (not a conflict). Run 'release' again to retry. $(Git-ErrHint)" }
  Ok "Lock released."
}

function Cmd-Doctor {
  # Checks everything a player needs, in order. Exit 0 = ready to play, 1 = something to fix.
  $script:Bad = $false
  function Good($m) { Write-Host "✔ $m" -ForegroundColor Green }
  function Bad($m, $fix) { Write-Host "✖ $m" -ForegroundColor Red; if ($fix) { Write-Host "    → $fix" }; $script:Bad = $true }
  function Note($m) { Write-Host "• $m" -ForegroundColor Yellow }

  if (Get-Command git -ErrorAction SilentlyContinue) { Good "git installed ($((& git --version) -replace 'git version ', ''))" }
  else { Bad "git is not installed" "winget install --id Git.Git -e   (then open a new terminal)"; Fail "Install git first." }

  if (Get-Command gh -ErrorAction SilentlyContinue) {
    & gh auth status *> $null
    if ($LASTEXITCODE -eq 0) { Good "GitHub CLI (gh) installed and signed in" }
    else { Note "GitHub CLI (gh) installed but not signed in (optional; only needed if git can't log in: gh auth login, then gh auth setup-git)" }
  } else { Note "GitHub CLI (gh) not installed (optional; helps with signing in: winget install --id GitHub.cli -e)" }

  $n = if ($env:VALHEIM_NICK) { $env:VALHEIM_NICK } else { GitOut config user.name }
  if ($n) { Good "nickname: $n" } else { Bad "no nickname set" 'git config --global user.name "YourNick"' }
  if (-not (GitOut config user.email)) { Bad "no git e-mail set (needed for saving)" 'git config --global user.email "you@example.com" (any address works)' }

  if (-not (GitOut config --local --get http.postBuffer)) { & git config --local http.postBuffer 524288000 }
  $pb = GitOut config --local --get http.postBuffer
  if ($pb -and [int64]$pb -ge 52428800) { Good "large uploads enabled (http.postBuffer)" } else { Bad "http.postBuffer is too small" "git config --local http.postBuffer 524288000" }

  $remote = GitOut remote get-url origin
  if (-not $remote) { Bad "this folder has no GitHub remote" "clone the repo: git clone https://github.com/matpiwowarski/valheim-saves.git" }
  else {
    $env:GIT_TERMINAL_PROMPT = "0"
    $out = Run-Git ls-remote --heads origin
    if ($script:GitRc -eq 0) { Good "can download from GitHub ($remote)" }
    else { Bad "can't reach GitHub" "check the internet connection. Git said: $(($out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 1))" }
    $out = Run-Git push --dry-run --quiet origin HEAD
    if ($script:GitRc -eq 0) { Good "can upload saves to GitHub (write access OK)" }
    elseif ($out -match '403|denied|not allowed') { Bad "signed in, but no write access to the repo" "ask the repo owner to add your GitHub account as a collaborator, then accept the e-mail invite" }
    elseif ($out -match 'fetch first|non-fast-forward|rejected') { Good "can upload saves to GitHub (write access OK; your copy is just behind, load/save will sync it)" }
    else { Bad "can't upload to GitHub (not signed in?)" "sign in: gh auth login (choose GitHub.com, HTTPS, browser), then gh auth setup-git. Git said: $(($out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 1))" }
    Remove-Item Env:\GIT_TERMINAL_PROMPT
  }

  if (Test-Path $LocalWorlds) { Good "game folder found: $LocalWorlds" }
  else { Bad "game folder not found: $LocalWorlds" "start Valheim once (or set VALHEIM_WORLDS_DIR if you use a custom folder)" }
  if (Local-HasWorld) { Good "world $World is in the game folder (save #$(Save-No $LocalW))" }
  else { Note "world $World is not in the game folder yet (that's fine: 'load' puts it there)" }
  if (Test-GameRunning) { Note "Valheim is running (close it before load/save)" }
  $ghOk = $false; if (Get-Command gh -ErrorAction SilentlyContinue) { & gh auth status *> $null; $ghOk = ($LASTEXITCODE -eq 0) }
  if ($env:VALHEIM_ANNOUNCE_DRY_RUN) { Note "Discord announce in dry-run mode (test)" }
  elseif ($ghOk -and (Test-Path $PubKeyXml)) { Good "Discord announce ready (gh signed in)" }
  elseif (-not (Test-Path $PubKeyXml)) { Note "Discord announce not set up by the owner yet (scripts/setup-announce-key.sh)" }
  else { Bad "Discord announce needs the GitHub CLI signed in (required for hosting)" "install gh (winget install --id GitHub.cli -e), then: gh auth login" }
  $mb = Repo-SizeMB
  if ($mb -ge $RepoWarnMB) { Note "repo history is $mb MB: time to compact it (docs/COMPACT-HISTORY.md)" } else { Good "repo history size OK ($mb MB)" }
  & git fetch --quiet 2>$null
  if ($LASTEXITCODE -eq 0 -and (History-Rewritten)) { Bad "GitHub history was compacted" ".\saver.cmd resync" }

  Write-Host ""
  if (-not $script:Bad) { Ok "Ready to play. Next: .\saver.cmd load"; return }
  Fail "Some things need fixing (see ✖ above)."
}

function Cmd-Resync {
  # After the owner compacted the history: switch this copy to GitHub's new history.
  Require-Tools
  Require-Clean
  Info "↓ Fetching the latest state from GitHub..."
  & git fetch --quiet
  if ($LASTEXITCODE -ne 0) { Fail "Could not download from GitHub." }
  if (-not (History-Rewritten)) { Ok "Your copy already matches GitHub's history. Nothing to do."; return }
  $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
  & git diff --quiet HEAD "@{u}" -- worlds HOST.lock 2>$null
  if ($LASTEXITCODE -ne 0) {
    Warn "Your copy has a world or lock state that differs from GitHub's (maybe a save that was never uploaded)."
    Warn "It will be kept in a local backup branch: backup-before-resync-$stamp"
    Confirm-Step "Switch to GitHub's new history anyway?"
    & git branch --quiet "backup-before-resync-$stamp" HEAD
  }
  & git reset --hard --quiet "@{u}"
  if ($LASTEXITCODE -ne 0) { Fail "Could not switch to the new history." }
  & git reflog expire --expire=now --all *> $null
  & git gc --prune=now --quiet *> $null
  [IO.File]::WriteAllText($StateFile, (World-Commit), $Utf8)
  Ok "Done: your copy now follows GitHub's compacted history."
}

# ---------- Discord announce (join code + password, encrypted for GitHub Actions) ----------
# The repo is public, so the join code and password are encrypted with config/announce-public.xml
# (same key as announce-public.pem) before they leave this computer. Only the GitHub Action can
# decrypt them (repo secret ANNOUNCE_PRIVATE_KEY). Owner's one-time setup: scripts/setup-announce-key.sh
$PubKeyXml = Join-Path $RepoDir "config\announce-public.xml"

function Encrypt-ForActions($text) {
  $rsa = [System.Security.Cryptography.RSA]::Create()
  $rsa.FromXmlString([IO.File]::ReadAllText($PubKeyXml).Trim())
  $bytes = [Text.Encoding]::UTF8.GetBytes($text)
  $enc = $rsa.Encrypt($bytes, [System.Security.Cryptography.RSAEncryptionPadding]::OaepSHA1)
  return [Convert]::ToBase64String($enc)
}
function Clean-Field($v) { ("$v" -replace "`t", ' ' -replace '[\x00-\x1f]', '').Trim() }

function Cmd-Announce {
  Require-Tools
  $me = Get-Nick
  if ($OptSkip) { Set-AnnounceState "skipped"; Ok "OK, not announcing this session on Discord."; return }
  if (-not (Test-Path $PubKeyXml)) { Fail "Announcing isn't set up yet (no config/announce-public.xml). The repo owner runs scripts/setup-announce-key.sh once." }
  $holder = Lock-Get host
  if ($holder -ne $me) { Warn "You don't hold the host lock (holder: $(if ($holder) { $holder } else { 'nobody' })). Announcing anyway." }
  $code = $OptCode
  $pw = if ($OptPassword) { $OptPassword } else { $env:VALHEIM_SERVER_PASSWORD }
  if (-not $code -and -not [Console]::IsInputRedirected) { $code = Read-Host "Join code (shown in game after the server starts)" }
  if (-not $pw -and -not [Console]::IsInputRedirected) { $pw = Read-Host "Server password (leave empty if none)" }
  $code = Clean-Field $code; $pw = Clean-Field $pw; $who = Clean-Field $me
  if ($code.Length -gt 32) { Fail "That join code looks too long." }
  if ($pw.Length -gt 64) { Fail "The password is too long to announce (max 64 characters)." }
  if ($who.Length -gt 40) { $who = $who.Substring(0, 40) }
  try { $cipher = Encrypt-ForActions "v1`n$who`n$World`n$code`n$pw`n" } catch { Fail "Could not encrypt the join code: $($_.Exception.Message)" }
  if ($env:VALHEIM_ANNOUNCE_DRY_RUN) { Write-Host "DRY RUN, encrypted payload: $cipher"; Set-AnnounceState "done"; Ok "Encrypted (not sent)."; return }
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { Fail "The GitHub CLI (gh) is needed to announce. Install it: winget install --id GitHub.cli -e, then sign in: gh auth login" }
  & gh auth status *> $null
  if ($LASTEXITCODE -ne 0) { Fail "The GitHub CLI isn't signed in. Run: gh auth login" }
  $repo = (GitOut remote get-url origin) -replace '^(https://github\.com/|git@github\.com:)', '' -replace '\.git$', ''
  & gh workflow run discord.yml --repo $repo --ref main -f "announce=$cipher" *> $null
  if ($LASTEXITCODE -ne 0) { Fail "Could not start the Discord announcement on GitHub (check gh auth status and your write access)." }
  $extra = ""; if ($code) { $extra += " with join code $code" }; if ($pw) { $extra += " and the password as a spoiler" }
  Set-AnnounceState "done"
  Ok "Sent (encrypted). The Discord message appears in about 20 seconds$extra."
}

switch ($Command) {
  "status" { Cmd-Status }
  "load" { Cmd-Load }
  "save" { Cmd-Save }
  "release" { Cmd-Release }
  "doctor" { Cmd-Doctor }
  "setup" { Cmd-Doctor }
  "resync" { Cmd-Resync }
  "announce" { Cmd-Announce }
  default { Fail "Unknown command: $Command (available: status, load, save, release, announce, doctor, resync)" }
}
exit 0
