---
description: Post "server started" with the join code and password to the group's Discord
allowed-tools: Bash(./saver:*), Bash(powershell:*)
---
Run step 3 of the **Load** procedure from AGENTS.md: ask the user for the join code and server password (unless given here: $ARGUMENTS), then run `./saver announce --code <code> --password <password>`.
