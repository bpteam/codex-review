---
description: Owner's decision on an escalated PR - posts it; restarts the round count unless it is "merge as is"
argument-hint: "<PR number> <decision>"
allowed-tools: ["Bash(gh pr comment:*)", "Bash(gh pr view:*)"]
---

Arguments: $ARGUMENTS - the PR number, then the owner's decision in their words. No decision given: ask for it, never
make one up.

Post on the PR, as one comment:

```
🤖 **Claude Code** (agent, posted from the owner's account):
Owner decided: <decision>; round count restarts.
```

The decision is to merge as is: first count the rounds as `/codex-review:status` does. Fewer than three since the last
`approve` or restart: post nothing, tell the owner how many are left. Three: the second line is `Owner decided: merge as is.` with no restart, and the next
`/codex-review:loop <n>` runs no review, checks the head and the checks, and marks the PR ready.

Then say the loop can go on from round 1 (`/codex-review:loop <n>`); do not start it unless the owner asks.
