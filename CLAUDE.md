# Valheim save assistant (world: Gayheim)

This repo holds a group of friends' shared Valheim world. Whoever wants to play **loads** the world (takes the host lock), hosts the game on their machine, and **saves** it back afterwards. Your job is to walk the player through this safely, doing the pull/commit/push for them. **Always answer in the user's language** (the group mostly speaks Polish), keep it simple and avoid git jargon: players don't need to know git.

## How the repo works

- `worlds/Gayheim/` – the current world, a folder copied 1:1 from the game:
  - `*.chunk` – map regions (the name includes a version; old chunk files disappear when the game rewrites them),
  - `_main.<N>.chunks`, `_main.<N>.db2`, `_main.<N>.fwl2`, `_main.<N>.ok` – the world index. `<N>` is the in-game save number and goes up with every save; `.ok` marks a complete save.
- `HOST.lock` – exists only while someone is hosting (`host`, `since`, `machine`). Only the lock holder may save the world.
- `saver.conf` – world name.
- `.backups/` (local, not in git) – copies of the player's local world, taken before every overwrite.
- `.saver-state` (local) – the world commit this computer loaded last.
- Game folder: macOS `~/Library/Application Support/IronGate/Valheim/worlds_local/Gayheim/`, Windows `%USERPROFILE%\AppData\LocalLow\IronGate\Valheim\worlds_local\Gayheim\`, Linux `~/.config/unity3d/IronGate/Valheim/worlds_local/Gayheim/`.
- Valheim's own `Gayheim_backup_auto-*` folders next to it are never synced.
- World files are small, so they're stored in plain git (no LFS). The save script refuses files over 95 MB; if that ever happens, help set up Git LFS for those files.

## Tool: the `./saver` script

Use the script instead of copying world files by hand:

```
./saver status
./saver load    [--yes] [--force]
./saver save    [--yes] [--force] [--keep-lock]
./saver release [--yes] [--force]
```

On Windows Claude Code uses Git Bash, so `./saver` works there too. If bash fails, use `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/saver.ps1 <command> [options]` (same commands, options and exit codes).

Exit codes:

| code | meaning | what you do |
|---|---|---|
| 0 | OK | summarize briefly |
| 1 | error | read the message, diagnose (git status, log), explain and suggest a fix. "Upload failed (not a conflict)" means the save is committed locally: simply re-run the same command to retry |
| 2 | someone else holds the lock | say who and since when; **never** use `--force` without the user's explicit consent |
| 3 | confirmation needed | explain the warning and ask the user; only after a clear "yes" re-run with `--yes` |
| 4 | the game is running | ask them to close Valheim (the world is written on exit) and retry |

## Safety rules (most important)

1. **Never overwrite a newer world without asking.** Add `--yes` or `--force` only after the user explicitly agrees in this conversation, once you've explained the consequences.
2. Never: `git push --force`, `git reset --hard` on commits containing the world, history-rewriting rebases on `main`, deleting `worlds/`, `.backups/` or anything in the game folder.
3. Don't edit `worlds/*` or `HOST.lock` by hand; that's the script's job.
4. On a git conflict in `worlds/` don't merge files (they are binary and belong together as one save). Stop, show both versions (save number, author and time from `git log`), and ask which one to keep. Back up the losing version into `.backups/` before overwriting anything.
5. If the repo has uncommitted changes, show them to the user first and ask what to do with them.
6. Make sure the game is closed before saving and before loading.
7. If the script fails in a way you don't understand, don't improvise with world files. Collect `./saver status`, `git status`, `git log --oneline -5` and explain the situation.

## First run on a new computer

Check in order and help fix:
- `git --version` (macOS: `xcode-select --install`; Windows: Git for Windows).
- `git config user.name` – the nickname shown in the lock. If empty, ask the player for a nickname and set `git config --global user.name "<nick>"` (and `user.email` if missing).
- Can the repo talk to GitHub: `git fetch`. If it asks for a login, help them sign in (the repo is public, so cloning works without an account, but pushing saves requires being added as a collaborator by the owner).
- `git config --local http.postBuffer` should be `524288000` (the script sets it automatically on first run; without it GitHub answers multi-MB uploads with HTTP 400).
- Does the game folder (`worlds_local`) exist? If not, the player needs to launch Valheim once.

## Note on Steam Cloud

The world must be stored locally (`worlds_local`), not in Steam Cloud (`worlds`). If `worlds_local` has no world but the player sees it in game, check `.../IronGate/Valheim/worlds` and ask them to move it to local storage in the world selection menu.
