---
description: Release the host lock without saving the world (e.g. you ended up not playing)
allowed-tools: Bash(./saver:*), Bash(git status:*), Bash(git log:*), Bash(powershell:*)
---
The user wants to release the host lock without saving the world. Arguments: $ARGUMENTS. Reply in the user's language.

1. Run `./saver status` and say who holds the lock.
2. If the lock is the user's: run `./saver release`. On exit code 3, explain that the local world has changes that won't reach the repo and suggest `/save` instead. `--yes` only with explicit consent.
3. If the lock belongs to someone else: release it (`./saver release --force`) only if the user explicitly confirms that person is not playing and has no unsaved progress.
