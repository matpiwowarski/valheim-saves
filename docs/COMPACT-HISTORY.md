# Compacting the repo history

Every save is a commit, and git keeps every old version of every changed world file. Only changed chunks are stored, so the repo grows slowly, but after many months it can get big. `./saver status` and `./saver doctor` warn when the local history passes **750 MB** (change with `VALHEIM_REPO_WARN_MB`). GitHub starts complaining at a few GB, so there is plenty of time.

When that happens, the **repo owner** compacts the history: all old commits are replaced by one commit holding the current world. The full old history is kept as an archive file, so nothing is lost.

## Owner: how to compact

Ask your AI agent "compact the repo history" or do it yourself on macOS/Linux/Git Bash:

1. Make sure nobody is playing: `./saver status` must say the host is free, and your copy must be in sync (do a load/save first if needed).
2. Optional but recommended: install and sign in to the GitHub CLI (`gh auth login`), so the archive is uploaded to GitHub Releases automatically.
3. Preview (changes nothing):
   ```
   scripts/compact-history.sh
   ```
4. Do it:
   ```
   scripts/compact-history.sh --yes
   ```
   It saves the full history to `.backups/history/valheim-saves-history-<date>.bundle`, uploads it as a GitHub Release (if `gh` is signed in), replaces the history on GitHub with one commit (`git push --force-with-lease`, the only place a force push is allowed) and cleans up your local copy.
5. Tell the group: "history was compacted, run resync once".

If the `main` branch is protected against force pushes in the repo settings, allow it temporarily.

GitHub may take some time to recompute the repo size. Old objects can linger on GitHub's side for a while; GitHub Support can purge them immediately if ever needed.

## Players: after the owner compacted

Run once:

```
./saver resync          # Windows: .\saver.cmd resync
```

You don't have to remember this: `load` and `save` refuse to run on an outdated copy and tell you (or your AI agent) to run `resync`. If your copy had a world or lock that never reached GitHub, `resync` asks first and keeps it in a local `backup-before-resync-*` branch.

Alternative: delete your `valheim-saves` folder and clone it again (only if you have no unsent save).

## Getting an old save back from the archive

```
git clone valheim-saves-history-<date>.bundle old-history
cd old-history && git log --oneline -- worlds
git checkout <commit> -- worlds/
```

Then copy `worlds/Gayheim/` where you need it (for example into the game folder, with the game closed), or ask the agent to help.
