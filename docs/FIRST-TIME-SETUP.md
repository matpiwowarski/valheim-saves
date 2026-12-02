# First-time setup (playbook for the AI agent)

Goal: get a non-technical player from "I have Valheim" to "`./saver doctor` says Ready to play". Do the steps yourself with your terminal tool, one at a time, explaining each in one short sentence in the user's language. Skip any step that is already done. After each install, re-check before moving on.

Use `./saver doctor` (Windows: `.\saver.cmd doctor`) whenever you're inside the repo: it reports exactly which of the steps below is still missing.

## 0. Which computer?

Find out the OS (`uname -s` on macOS/Linux; on Windows the shell is PowerShell, or Git Bash showing `MINGW64`). Commands below are given for **macOS** and **Windows**.

## 1. git

Check: `git --version`.

- macOS: `xcode-select --install` (a system window asks to install the developer tools; the user clicks *Install* and waits a few minutes). If Homebrew is present, `brew install git` also works.
- Windows: `winget install --id Git.Git -e --source winget`. Afterwards the terminal must be reopened (or tell the user to close and reopen it) so `git` is found.

## 2. GitHub account and GitHub CLI (`gh`)

The player needs a free GitHub account (https://github.com/signup). Ask for their GitHub username; the repo owner (matpiwowarski) must invite it as a collaborator (repo → Settings → Collaborators → Add people), and the player must **accept the e-mail invite** (or open https://github.com/matpiwowarski/valheim-saves/invitations).

Install `gh`, which makes signing in easy:
- macOS: `brew install gh` (if there's no Homebrew, install it first from https://brew.sh, or skip `gh` and let git ask for a login in step 4).
- Windows: `winget install --id GitHub.cli -e --source winget`, then reopen the terminal.

## 3. Sign in to GitHub

Run `gh auth login` and choose: **GitHub.com → HTTPS → Yes (authenticate Git) → Login with a web browser**. It shows a one-time code and opens the browser; the user pastes the code and approves. Then run `gh auth setup-git` so git uses that login.

If your tool can't handle the interactive prompts, ask the user to run `gh auth login` in their own terminal, or use `gh auth login --web --git-protocol https`.

Check: `gh auth status` shows the account.

## 4. Get the repo

If the user isn't inside the repo yet:

```
git clone https://github.com/matpiwowarski/valheim-saves.git
```

On macOS put it in the home folder (`cd ~ && git clone ...`); on Windows in the user folder (`cd $HOME; git clone ...`). Then `cd valheim-saves`.

## 5. Nickname and e-mail

The nickname shows up in the host lock and in the save history.

```
git config --global user.name "<nickname the user chooses>"
git config --global user.email "<any e-mail, e.g. their GitHub one>"
```

Always ask for the nickname; don't invent one.

## 6. Large uploads

`git config --local http.postBuffer 524288000` (inside the repo). The scripts set it automatically, but set it now if `doctor` complains. Without it GitHub can answer multi-MB world uploads with HTTP 400.

## 7. Write access

`./saver doctor` checks this with a dry-run upload. "no write access" means the collaborator invite hasn't been sent or accepted yet (step 2).

## 8. Discord announcements (optional)

Posting the join code and password to Discord (`./saver announce`) is a required step whenever someone hosts, and it uses the GitHub CLI from steps 2–3, so `gh auth status` must show the account (`doctor` reports it as ✖ otherwise). Nothing else to set up for players.

The repo owner does a one-time setup on their computer: `scripts/setup-announce-key.sh` (creates a key pair, stores the private key as the repo secret `ANNOUNCE_PRIVATE_KEY`, commits the public key). The Discord webhook itself is the repo secret `DISCORD_WEBHOOK_URL`.

## 9. Valheim

The game folder appears after Valheim has been started once. Make sure the world is stored locally, not in Steam Cloud (see AGENTS.md).

## 10. Done

`./saver doctor` → "Ready to play". Tell the user they can now just say "I want to play" (load) and "I'm done" (save).
