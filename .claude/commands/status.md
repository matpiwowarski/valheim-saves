---
description: Show who is hosting the world, when it was last saved and whether your local world differs from the repo
allowed-tools: Bash(./saver:*), Bash(git status:*), Bash(git log:*), Bash(powershell:*)
---
Run `./saver status` and `git log --oneline -5 -- worlds HOST.lock`. Summarize in 2-4 sentences, in the user's language: who is hosting now (or that the world is free), who saved last and when, whether the local copy is up to date, and what the user can do next (`/load`, `/save`).
