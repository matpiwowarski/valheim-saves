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
   - 3: explain the warning in plain words and ask. After a clear yes, re-run with `--yes`. Typical cases:
     - "Nobody had the world loaded": the user played without `/load` (e.g. copied the world by hand). Ask two questions: did you start from the latest save in the repo (save number shown), and did anyone else play since then? If both are fine, uploading is safe.
     - "Someone saved the world after you loaded it": uploading would replace that person's progress. Suggest checking with them first.
     - "OLDER than the repo": the local copy is stale; usually the answer is no (then suggest `/load` to get the latest world).
   - 4: ask them to quit the game and retry.
   - 1: read the message.
     - "Upload failed (not a conflict)": the save is safely committed locally. Just run `./saver save` again; it uploads the pending save. If it keeps failing with HTTP 400 / RPC failed, check `git config --local http.postBuffer` (the script sets 524288000 automatically) and the internet connection. Login/403 errors: help the user sign in to GitHub or ask the owner for collaborator access.
     - "conflict": someone else changed the world at the same time. Delete nothing; follow the conflict rule in CLAUDE.md (never force-push).
     - anything else: diagnose as described in CLAUDE.md.
