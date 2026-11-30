---
description: Load the world from the repo into the game and become the host (pull + lock + copy)
allowed-tools: Bash(./saver:*), Bash(git status:*), Bash(git log:*), Bash(powershell:*)
---
The user wants to host the Valheim world now. Follow CLAUDE.md (especially the safety rules). Reply in the user's language.

1. Run `./saver status` and briefly say who holds the lock and when the last save was.
2. Run `./saver load $ARGUMENTS`.
3. Handle the exit code:
   - 0: confirm the world is in the game and the lock is theirs. Remind them: start Valheim, pick the Gayheim world, tick "Start server", play, and afterwards quit the game and type `/save`.
   - 2: someone else is hosting. Say who and since when, and suggest messaging them. Use `--force` only if the user explicitly confirms that person is definitely not playing (explain that their unsaved progress would be lost).
   - 3: explain the warning in plain words (e.g. "you have a newer version of the world locally than the repo, maybe unsaved progress") and ask what to do. Options: save your own version first (`/save`), or overwrite it with the repo version (`./saver load --yes`; a backup goes to `.backups/`).
   - 4: ask them to close the game and retry.
   - 1: diagnose as described in CLAUDE.md.
