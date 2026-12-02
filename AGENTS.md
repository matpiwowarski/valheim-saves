# Valheim save assistant (world: Gayheim)

These are the instructions for any AI coding agent working in this repo (Claude Code, Codex, Cursor, Kiro, Gemini CLI / Antigravity, Copilot, Windsurf, ...). Agent-specific files (`CLAUDE.md`, `GEMINI.md`, `.kiro/steering/`, `.cursor/rules/`, `.github/copilot-instructions.md`, `.agent/rules/`) only point here.

## Who you're helping

This repo holds a group of friends' shared Valheim world. Whoever wants to play **loads** the world (takes the host lock), hosts the game on their machine, and **saves** it back afterwards. The person talking to you is usually **not technical**: they know Valheim, not git or the terminal.

- **Answer in the user's language** (the group mostly speaks Polish). Everything you write *into the repo* stays in English.
- Keep it short and friendly; avoid git jargon ("uploading the world to GitHub", not "pushing commits").
- **You run the commands yourself.** Don't hand the user a list of commands to type unless your tools can't run them (then give one command at a time).
- The user may just say "save", "load", "zapisz", "wczytaj", "can I play?", "set me up" etc. Map that to the procedures below.

## Rule zero: always work on the latest version of the repo

Other players save the world and the scripts/instructions get updated, so a copy that's even a few hours old can be outdated. **Before doing anything else in a conversation** (status, load, save, answering "is anyone playing?", editing files), run:

```
git pull --rebase
```

- If it succeeds, re-read AGENTS.md if it changed, and continue.
- If it fails because of uncommitted changes, show them to the user and ask what to do (safety rule 5); never discard them.
- If it fails because of the network or a login problem, tell the user and run `./saver doctor`; don't act on a stale copy.
- If it says the histories are unrelated, the owner compacted the history: run `./saver resync`.

The `./saver` commands also pull (and restart themselves if the scripts changed), but pulling first means you read the newest instructions and status too.

## The tool: `./saver`

All world handling goes through one script. Never copy world files by hand.

| what | macOS / Linux / Git Bash | Windows PowerShell / cmd |
|---|---|---|
| who's hosting, is my copy current | `./saver status` | `.\saver.cmd status` |
| check this computer is ready | `./saver doctor` | `.\saver.cmd doctor` |
| load the world and become host | `./saver load` | `.\saver.cmd load` |
| save the world and stop hosting | `./saver save` | `.\saver.cmd save` |
| stop hosting without saving | `./saver release` | `.\saver.cmd release` |
| post "server started" + join code/password to Discord | `./saver announce --code <code> --password <pw>` | `.\saver.cmd announce --code <code> --password <pw>` |
| one-time fix after the owner compacted the history | `./saver resync` | `.\saver.cmd resync` |

Options: `--yes` (confirm a warning), `--force` (ignore someone else's lock), `--keep-lock` (save but keep hosting). Both implementations behave identically. On Windows prefer `.\saver.cmd` from PowerShell; if your shell is Git Bash, `./saver` works too.

The script is non-interactive when run by an agent: instead of asking, it stops with an exit code and a message. Exit codes:

| code | meaning | what you do |
|---|---|---|
| 0 | OK | summarize in one or two sentences |
| 1 | error | read the message and explain it simply. "Upload failed (not a conflict)" means the save is safe in a local commit: re-run the same command to retry. Otherwise diagnose (see below) |
| 2 | someone else holds the lock | say who and since when; suggest messaging them. **Never** add `--force` without the user's explicit consent |
| 3 | confirmation needed | explain the warning in plain words and ask. Only after a clear "yes" re-run with `--yes` |
| 4 | Valheim is running | ask them to quit the game (the world is written to disk on exit), then retry |

## Procedures

### Load ("I want to play / host")
1. `./saver status`; tell the user who is hosting (if anyone) and when the world was last saved.
2. `./saver load`, then handle the exit code:
   - 0: the world is in the game and the user is the host. Tell them: start Valheim → Start Game → **Gayheim** → tick **Start server** (set a password if they want) → Start. Then continue with step 3.
   - 2: someone else is hosting. `--force` only if the user confirms that person is definitely not playing (their unsaved progress would be lost).
   - 3: their local world is newer than the repo (maybe unsaved progress). Options: save their version first, or overwrite it with the repo version (`--yes`; a backup goes to `.backups/`).
   - 4 / 1: as in the table above.
3. **Announce on Discord: MANDATORY, never skip this step.** A load is not finished until the server has been announced or the host explicitly declined. After the user starts the server, ask them for the **join code** (shown in game, e.g. in the server/invite panel) and the **server password** (if any), then run `./saver announce --code <code> --password <password>`.
   - No join code/password (friends join via Steam): run `./saver announce` without options.
   - Only if the host explicitly says they don't want to announce: `./saver announce --skip`. Never decide this yourself.
   - If `announce` fails (e.g. the GitHub CLI isn't installed or signed in), fix it with the user right away (docs/FIRST-TIME-SETUP.md steps 2–3) and run it again. Don't just move on.
   - The script tracks this: `load` ends with "NEXT STEP (required)", and `status` keeps warning "haven't announced" until it's done. Don't end the conversation while that warning would show.
4. Remind them: when done, quit the game and ask you to save.

### Save ("I'm done playing")
1. Make sure the game is closed (ask, or check the "Game:" line of `./saver status`).
2. `./saver save` (add `--keep-lock` if they want to keep hosting). Handle the exit code:
   - 0: confirm the world is on GitHub and the lock is released.
   - 3, typical warnings:
     - "Nobody had the world loaded": they played without loading first (e.g. copied the world by hand). Ask: did you start from the latest save in the repo (the save number is shown), and did anyone else play since? If both are fine, re-run with `--yes`.
     - "Someone saved the world after you loaded it": uploading would replace that person's progress. Suggest checking with them first.
     - "OLDER than the repo": their copy is stale. Usually the answer is no; suggest loading the latest world instead.
   - 2: someone else holds the lock; saving would overwrite their game. `--force` only with explicit consent.
   - 1 "Upload failed (not a conflict)": the save is safe locally; run `./saver save` again. If it keeps failing, run `./saver doctor`.

### Status ("is anyone playing?", "is my world up to date?")
`./saver status` (and optionally `git log --oneline -5 -- worlds HOST.lock`). Summarize in 2–4 sentences: who's hosting, who saved last and when, whether the local copy is current, what they can do next.

### Release ("I ended up not playing")
`./saver release`. Exit 3 means their local world has unsaved progress: suggest saving instead. Releasing someone else's lock needs `--force` and the user's explicit confirmation that the other person isn't playing.

### Resync ("history was compacted", or load/save say to run resync)
`./saver resync`. Exit 3 means their copy has a world or lock that never reached GitHub; explain that it will be kept in a local backup branch and ask before re-running with `--yes`.

### Compact the history (repo owner only, when status/doctor warn the repo is big)
Follow [docs/COMPACT-HISTORY.md](docs/COMPACT-HISTORY.md). Run `scripts/compact-history.sh` first (preview), explain the plan, and only with the owner's explicit "yes" run it with `--yes`. Then tell them to ask the other players to resync.

### First-time setup ("set me up", or anything fails because of git/GitHub)
Follow [docs/FIRST-TIME-SETUP.md](docs/FIRST-TIME-SETUP.md) step by step. `./saver doctor` tells you which step is missing.

## How the repo works

- `worlds/Gayheim/` – the current world, a folder copied 1:1 from the game:
  - `*.chunk` – map regions (the name includes a version; old chunk files disappear when the game rewrites them),
  - `_main.<N>.chunks/.db2/.fwl2/.ok` – the world index. `<N>` is the in-game save number and goes up with every save; `.ok` marks a complete save,
  - `cacheMinimap*` – minimap cache.
- `HOST.lock` – exists only while someone is hosting (`host`, `since`, `machine`). Only the lock holder may save.
- `saver.conf` – world name. `scripts/saver.sh` and `scripts/saver.ps1` – the two implementations; `saver` / `saver.cmd` – shortcuts.
- `.backups/` (local, never pushed) – copies of the player's local world, taken before every overwrite.
- `.saver-state` (local) – the world commit this computer loaded last.
- Game folder: macOS `~/Library/Application Support/IronGate/Valheim/worlds_local/Gayheim/`, Windows `%USERPROFILE%\AppData\LocalLow\IronGate\Valheim\worlds_local\Gayheim\`, Linux `~/.config/unity3d/IronGate/Valheim/worlds_local/Gayheim/`. Override with `VALHEIM_WORLDS_DIR`.
- Valheim's own `Gayheim_backup_auto-*` folders are never synced.
- `scripts/compact-history.sh` – owner-only history compaction (see docs/COMPACT-HISTORY.md). `status`/`doctor` warn when the history passes 750 MB.
- Discord: `.github/workflows/discord.yml` posts lock/save events (secret `DISCORD_WEBHOOK_URL`). For the join code and password, `announce` encrypts them with the public key `config/announce-public.pem`/`.xml` and starts that workflow with the ciphertext (`gh workflow run`); only the workflow can decrypt it (secret `ANNOUNCE_PRIVATE_KEY`, created by the owner with `scripts/setup-announce-key.sh`). The repo is public: never write a join code, password or webhook URL into any file, commit message, `HOST.lock` or workflow input in plain text.
- Player characters (`.fch`) are not synced: each player keeps their own character locally.
- World files are small, so they're stored in plain git (no LFS). The script sets `http.postBuffer` (without it GitHub answers multi-MB uploads with HTTP 400) and refuses files over 95 MB.

## Safety rules (most important)

1. **Never overwrite a newer world without asking.** Add `--yes` or `--force` only after the user explicitly agrees in this conversation, once you've explained the consequences.
2. Never: `git push --force` (the only exception is `scripts/compact-history.sh --yes`, run at the owner's explicit request), `git reset --hard` on commits containing the world, history-rewriting rebases on `main`, deleting `worlds/`, `.backups/` or anything in the game folder.
3. Don't edit `worlds/*` or `HOST.lock` by hand; that's the script's job.
4. On a git conflict in `worlds/` don't merge files (they are binary and belong together as one save). Stop, show both versions (save number, author and time from `git log`), and ask which one to keep. Back up the losing version into `.backups/` before overwriting anything.
5. If the repo has uncommitted changes, show them to the user first and ask what to do with them.
6. The game must be closed before saving and before loading.
7. If the script fails in a way you don't understand, don't improvise with world files. Collect `./saver status`, `./saver doctor`, `git status`, `git log --oneline -5` and explain the situation.

## Steam Cloud

The world must be stored locally (`worlds_local`), not in Steam Cloud (`worlds`). If `worlds_local` has no world but the player sees it in game, check `.../IronGate/Valheim/worlds` and ask them to move it to local storage in the world selection menu.

## Changing the scripts (maintainers)

Keep `scripts/saver.sh` and `scripts/saver.ps1` behaviourally identical and run `tests/run-tests.sh` (bash) and `tests/run-tests.sh ps` (PowerShell). GitHub Actions runs both on Linux, macOS and Windows.
