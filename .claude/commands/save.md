---
description: Save the world from the game to the repo (commit + push) and release the host lock
allowed-tools: Bash(./saver:*), Bash(git status:*), Bash(git log:*), Bash(powershell:*)
---
The user finished playing and wants to save the Valheim world. Follow CLAUDE.md (especially the safety rules). Reply in the user's language.

Arguments: $ARGUMENTS (e.g. "keep" or `--keep-lock` = save, but keep hosting).

1. Make sure the game is closed (the world is written to disk when you quit). If the user hasn't confirmed it, ask briefly or check `./saver status` (the "Game:" line).
2. Run `./saver save` (with `--keep-lock` if the user wants to keep hosting).
3. Handle the exit code:
   - 0: confirm the world is on GitHub and (if so) the lock is released. Show the last commit: `git log --oneline -1`.
   - 2: someone else holds the lock. Explain that saving would overwrite their game. `--force` only with explicit consent after explaining the risk.
   - 3: explain the warning (e.g. "someone saved the world after you loaded it" or "your version is older") and ask. After consent, re-run with `--yes`.
   - 4: ask them to quit the game and retry.
   - 1: diagnose as described in CLAUDE.md. If the push failed, the commit is still local: delete nothing, check `git status` and `git log --oneline -5 --all`, then try `git pull --rebase` + `git push` (never force). A conflict on `worlds/*.db` means stop and ask.
