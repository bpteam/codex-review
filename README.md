# codex-review

A Claude Code plugin for one way of working: Claude writes the code and opens the PR, the local **Codex CLI** reviews
it, Claude fixes or argues every finding until the review is clean (3 rounds at most), and the owner is told once,
when the PR is ready to merge. The owner only merges.

The loop's code lives here, once. A repository that uses the loop keeps only what is its own: `review-guidelines.md`
(what a reviewer checks there), `review-loop.md` (its checks and merge rules), in `doc/` or `docs/`, and a hard rule
in its `AGENTS.md`.

## Contents

| Path | What |
|---|---|
| [`skills/codex-review-setup/`](skills/codex-review-setup/SKILL.md) | sets the loop up in a repository: guidelines, loop doc, `AGENTS.md` rules, a PR that tests it |
| [`skills/pr-review-loop/`](skills/pr-review-loop/SKILL.md) | one round of the loop on a PR; run as `/loop /codex-review:pr-review-loop <number>` |
| [`skills/pr-review-loop/codex-review.sh`](skills/pr-review-loop/codex-review.sh) | runs Codex (`gpt-6-luna`, effort `high`, read-only sandbox, JSON by [`review-output.schema.json`](skills/pr-review-loop/review-output.schema.json)) on the pushed PR head against the PR's base; writes a comment ready to post |
| [`hooks/review-gate.sh`](hooks/review-gate.sh) | Stop hook: a session may not finish while the open PR of its branch has no answered Codex review of its head, or while its branch has changes and no PR; passes in a repository without `doc/review-loop.md` or `docs/review-loop.md` |
| [`commands/`](commands/) | the commands below |
| [`tests/run.sh`](tests/run.sh) | tests of the hook and the script with fake `gh` and `codex` |

## Commands

| Command | What |
|---|---|
| `/codex-review:setup` | set the loop up in this repository (skill `codex-review-setup`) |
| `/codex-review:loop [PR]` | run the loop on a PR until it is ready or stops |
| `/codex-review:review [PR]` | one Codex review of the PR head now, posted; no fixes |
| `/codex-review:status [PR]` | rounds used, last verdict, unanswered findings, what the Stop hook says, next step |
| `/codex-review:reset-rounds <PR> <decision>` | the owner's decision on an escalation; the round count restarts |
| `/codex-review:stop <PR> <why>` | stop the loop: `Loop stopped:` with the open findings and both positions |
| `/codex-review:doctor` | can the loop run here: Codex CLI, login, model, `gh`, repo docs, no old copies, not installed twice |
| `/codex-review:activate` | project settings that offer the plugin to every Claude Code user of the repo (needs the plugin on GitHub) |

## Requirements

On the owner's machine: the Codex CLI (shipped with the ChatGPT desktop app at `/usr/lib/chatgpt/resources/codex`,
logged in under `~/.codex`; `CODEX_BIN` overrides), `gh` logged in to the repository's account, `git`, `jq`.
Instead of Codex: [opencode](https://opencode.ai) with `CODEX_REVIEW_ENGINE=opencode`. `CODEX_REVIEW_MODEL` is a
`provider/model[#variant]` or a comma list of them tried in order, the next one when a model fails (limits, empty
balance, timeout, no valid JSON). Default, strongest free models first: `openrouter/nvidia/nemotron-3-ultra-550b-a55b:free#medium`,
`openrouter/nvidia/nemotron-3.5-super-vl:free#medium`, `openrouter/baidu/ernie-5.5-flash-preview:free#medium`,
`opencode/seaglass-alpha-free#medium`, `opencode/deepseek-v4.1-flash-free#low`, `openrouter/google/gemma-4-31b-it:free#medium`,
`opencode/big-pickle`, `opencode/mimo-v2.6-flash-free` (the OpenRouter ones need an OpenRouter key in `opencode auth`;
without it they fail and the next model runs). `CODEX_REVIEW_TIMEOUT` caps the whole review (1800 s for
opencode), `CODEX_REVIEW_MODEL_TIMEOUT` one model (600 s); `OPENCODE_BIN` overrides the binary.

opencode has no sandbox or output schema of its own. The script gives it an agent with no shell (only read/glob/list:
`git` writes files with `--output`, grep prints lines of ignored env files), no read outside the repo and none of
`.env*`, `.git`, keys, `.ssh`/`.aws`, `.npmrc`/`.netrc`/`.pypirc`, `credentials*` or service-account files (a free
model's provider may keep what it reads); it attaches the diff and the changed files whole (a free model on a slow
endpoint loses minutes on every extra read), puts the schema in the prompt, cuts the JSON out of the answer and checks
it field by field. The heading stays `### Codex review (<model>, <variant>)`, so the hook and the loop work unchanged.
Set the engine for every session in `~/.claude/settings.json`, `"env": {"CODEX_REVIEW_ENGINE": "opencode"}`.
Knobs: `CODEX_REVIEW_ENGINE`, `CODEX_REVIEW_MODEL`, `CODEX_REVIEW_EFFORT`, `CODEX_REVIEW_BASE`, `CODEX_REVIEW_TIMEOUT`,
`CODEX_REVIEW_MODEL_TIMEOUT` (header of the script).

## Install

As a plugin:

```
/plugin marketplace add bpteam/codex-review
/plugin install codex-review@codex-review
```

From a local checkout instead: `/plugin marketplace add <path to the checkout>`.

Before that, the same files are used from this checkout without the plugin system: `~/.claude/skills/pr-review-loop`
and `~/.claude/skills/codex-review-setup` are symlinks to `skills/*`, and `~/.claude/settings.json` registers
`hooks/review-gate.sh` under `hooks.Stop`. After installing the plugin, remove both symlinks and that hook entry,
or the hook runs twice and the skills show up twice.

Other agents (Codex, a human) run the loop by hand from the repository's `review-loop.md`, with the script at
`skills/pr-review-loop/codex-review.sh` of the installed plugin or a checkout.

## Test

```
tests/run.sh
```
