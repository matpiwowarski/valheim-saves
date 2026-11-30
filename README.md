# Valheim: shared world Gayheim 🛶

Instead of paying for a server, we keep the world in this repository. Whoever wants to play **loads** the world, hosts it on their own machine (everyone else joins like a normal game), and **saves** it back afterwards. A host lock makes sure two people never play on two different copies at once.

```
 ┌────────┐   load    ┌───────────────┐   play   ┌─────────┐   save    ┌────────┐
 │ GitHub │ ────────▶ │ lock: you     │ ───────▶ │ Valheim │ ────────▶ │ GitHub │
 └────────┘           └───────────────┘          └─────────┘           └────────┘
```

## Not technical? Let an AI agent do it

You don't need to know git or the terminal. Open this folder in any AI coding agent (Claude Code, Codex, Cursor, Kiro, Gemini CLI / Antigravity, GitHub Copilot, ...) and just say, in any language:

- **"Set me up"** (first time only): it checks/installs git, signs you in to GitHub and verifies you can save. Before that, send your GitHub username to the repo owner so they can add you, and accept the e-mail invite.
- **"I want to play"**: it loads the world and makes you the host.
- **"I'm done, save the world"** (after quitting Valheim): it uploads the world and frees the lock.
- **"Is anyone playing?"**

The agent follows [AGENTS.md](AGENTS.md) and always asks before anything could overwrite someone's progress. Don't have the repo on your computer yet? Ask the agent to clone `https://github.com/matpiwowarski/valheim-saves` and follow its `docs/FIRST-TIME-SETUP.md`.

## With Claude Code slash commands

Run `claude` in the repo folder and type one of these commands:

| command | what it does |
|---|---|
| `/status` | who is hosting, when the world was last saved, whether your copy is up to date |
| `/load` | gets the latest world, puts the lock on you and copies the world into the game |
| `/save` | after you quit the game, uploads the world to GitHub and releases the lock |
| `/release` | releases the lock without saving (e.g. you ended up not playing) |
| `/setup` | checks and configures a new computer |

The rules are in [AGENTS.md](AGENTS.md) (`CLAUDE.md` just points there).

## Without the agent: the script

macOS / Linux (Terminal, in the repo folder):

```bash
./saver doctor     # is this computer ready?
./saver status
./saver load
./saver save
```

Windows (PowerShell or cmd, in the repo folder):

```powershell
.\saver.cmd doctor
.\saver.cmd status
.\saver.cmd load
.\saver.cmd save
```

Options:
- `--yes` – confirm a warning (e.g. "your local world is newer than the repo").
- `--force` – ignore someone else's lock. Only if you know they're not playing!
- `--keep-lock` (with `save`) – save mid-session but keep hosting.

## One-time setup

### macOS

```bash
xcode-select --install            # git, if you don't have it
git config --global user.name "YourNick"     # this nickname shows up in the lock
git clone https://github.com/matpiwowarski/valheim-saves.git
cd valheim-saves && ./saver status
```

### Windows

1. Install [Git for Windows](https://git-scm.com/download/win).
2. In PowerShell:
   ```powershell
   git config --global user.name "YourNick"
   git clone https://github.com/matpiwowarski/valheim-saves.git
   cd valheim-saves; .\saver.cmd status
   ```

The repo is public, so anyone can clone it, but to save the world (push) the owner has to add you as a collaborator (GitHub → Settings → Collaborators). On your first save, sign in to GitHub in the window that pops up.

Then run `./saver doctor` (Windows: `.\saver.cmd doctor`): it checks git, your GitHub sign-in, write access and the game folder, and tells you how to fix anything missing. The full step-by-step guide (also used by AI agents) is [docs/FIRST-TIME-SETUP.md](docs/FIRST-TIME-SETUP.md).

## A normal game night

1. **Before playing:** `/load` (or `./saver load`). If someone else holds the lock, you'll see who and since when.
2. **Play:** Valheim → Start Game → pick **Gayheim** → tick **Start server** (set a password if you like) → Start. Friends join through Steam (Join game / friends list) or with the join code if crossplay is on.
3. **After playing:** quit to the main menu or close the game (that's when the world is written to disk), then `/save` (or `./saver save`).

Upload failed (no internet, GitHub hiccup)? Your save is kept in a local commit; just run `/save` again and it gets uploaded. A real conflict (someone else saved at the same time) is reported separately and nothing is overwritten.

Forgot to save and someone else wants to play? Save as soon as you can; until then the lock stays on you.

Played without loading first (e.g. you copied the world by hand)? Just run `/save` anyway. The script notices there was no lock, shows your save number next to the repo's and asks you to confirm before uploading.

## What protects your progress

- **`HOST.lock`** – only one person at a time can load and save the world. Two people loading at the same moment? The faster push wins, the other one gets a message.
- **Warnings** – the script stops (exit code 3) when your local world is newer than the repo, when you're uploading an older version, or when someone saved after you loaded. "Newer/older" is decided by the in-game save number (`_main.<N>`), with file times as a tie-breaker.
- **The game must be closed** when loading and saving.
- **Backups** – before overwriting the world in your game folder, the script copies it to `.backups/<date>/` inside the repo (local only, never pushed).
- **Git history** – every save is a commit, so you can go back to any earlier version.

### Restoring an older version

Ask the agent: "restore the world from yesterday evening". By hand: find the commit with `git log --oneline -- worlds`, then `git checkout <commit> -- worlds/` and `./saver save --yes`. A local copy in `.backups/<date>/Gayheim` can simply be copied back into the game folder.

## Where the game keeps the world

The world is a **folder** named after it (`Gayheim/`) with `*.chunk` files and `_main.<N>.*` files:

| system | folder |
|---|---|
| Windows | `%USERPROFILE%\AppData\LocalLow\IronGate\Valheim\worlds_local\Gayheim` |
| macOS | `~/Library/Application Support/IronGate/Valheim/worlds_local/Gayheim` |
| Linux | `~/.config/unity3d/IronGate/Valheim/worlds_local/Gayheim` |

Valheim's own `Gayheim_backup_auto-*` folders next to it are not synced. A different folder (e.g. a dedicated server with `-savedir`)? Set the `VALHEIM_WORLDS_DIR` environment variable to the folder that contains `Gayheim/`.

**Steam Cloud:** the world must be local (`worlds_local`). If it's in Steam Cloud (the `worlds` folder), move it to local storage in the world selection menu.

## Size

The world is split into small chunk files (a few MB in total), so it lives in plain git without Git LFS. Only changed chunks are stored on each save, so the repo grows slowly. The script refuses to upload any single file over 95 MB (GitHub's limit is 100 MB); if that ever happens, ask the agent to set up Git LFS.

## Discord notifications

**Join code and password:** after starting the server, the host (or their AI agent) runs `./saver announce --code 123456 --password secret` and the channel gets "🟢 X started the Gayheim server" with the code and the password hidden as a spoiler. Because the repo is public, the script encrypts both with the public key in `config/` before sending them through GitHub Actions; only the Action can decrypt them (repo secret `ANNOUNCE_PRIVATE_KEY`). Needs the GitHub CLI signed in (`gh auth login`). The owner sets it up once with `scripts/setup-announce-key.sh`.

**Lock and save events:** a GitHub Action (`.github/workflows/discord.yml`) posts to the group's Discord channel when someone starts hosting, saves the world or releases the lock. Players don't set anything up. The webhook URL is stored only as the repo secret `DISCORD_WEBHOOK_URL` (never in the code, since the repo is public). To test it: Actions → discord → Run workflow.

## When the repo gets big

`status` and `doctor` warn when the history passes 750 MB. The owner then compacts it (one commit with the current world; the old history is kept as an archive) and everyone runs `./saver resync` once. Details: [docs/COMPACT-HISTORY.md](docs/COMPACT-HISTORY.md).

Characters (`.fch` files) are not synced: everyone keeps their own character on their own computer, as in any Valheim game.

## Tests

`tests/run-tests.sh` (bash) and `tests/run-tests.sh ps` (PowerShell) run the scripts end-to-end against a throwaway repo and fake game folders; they never touch your real world. GitHub Actions runs both on Linux, macOS and Windows after every change to the scripts.

## Files in this repo

```
worlds/Gayheim/    the world (copied 1:1 from the game folder)
HOST.lock          host lock (only exists while someone is playing)
saver, saver.cmd   shortcuts to the scripts
scripts/saver.sh   script for macOS/Linux/Git Bash
scripts/saver.ps1  script for Windows PowerShell
scripts/compact-history.sh  owner-only history compaction
scripts/setup-announce-key.sh  owner-only, one-time: keys for encrypted Discord announcements
config/            public key for encrypted announcements
saver.conf         world name
AGENTS.md          rules and procedures for any AI agent
docs/FIRST-TIME-SETUP.md  step-by-step setup guide (git, GitHub sign-in, access)
docs/COMPACT-HISTORY.md   what to do when the repo gets big
CLAUDE.md, GEMINI.md, .kiro/, .cursor/, .agent/, .github/copilot-instructions.md
                   tiny pointers to AGENTS.md for each agent
.claude/commands/  Claude Code slash commands /load, /save, /status, /release, /setup
tests/             end-to-end tests of the scripts
.github/workflows/ tests on every script change; Discord notifications
```
