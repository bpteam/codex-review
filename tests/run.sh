#!/usr/bin/env bash
# Tests of hooks/review-gate.sh and skills/pr-review-loop/codex-review.sh with fake `gh` and `codex` on PATH.
# Usage: tests/run.sh   (needs bash, git, jq; no network)
set -uo pipefail
unset CODEX_REVIEW_ENGINE CODEX_REVIEW_MODEL CODEX_REVIEW_EFFORT OPENCODE_BIN  # the owner's settings must not reach the fakes

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
gate="$here/hooks/review-gate.sh"
review="$here/skills/pr-review-loop/codex-review.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pass=0 failed=0

check() { # name expected actual
  if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else failed=$((failed + 1)); echo "FAIL: $1 (expected $2, got $3)"; fi
}

# Fake gh: answers from files in $FAKE (pr.json, pr.err, comments.json, base).
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "pr view")
    if [[ -f $FAKE/pr.err ]]; then cat "$FAKE/pr.err" >&2; exit 1; fi
    if [[ " $* " == *" baseRefName "* ]]; then cat "$FAKE/base"; exit 0; fi
    if [[ " $* " == *"number,title,body"* ]]; then echo "PR #1: test"; exit 0; fi
    cat "$FAKE/pr.json" ;;
  "api repos/{owner}/{repo}/issues/1/comments") jq -c '.[]' "$FAKE/comments.json" ;;
  *) echo "fake gh: unexpected $*" >&2; exit 1 ;;
esac
EOF
# Fake codex: writes $FAKE/answer.json to the -o file and records the prompt.
cat > "$tmp/bin/codex" <<'EOF'
#!/usr/bin/env bash
out=""; prev=""
for a in "$@"; do [[ $prev == -o ]] && out=$a; prev=$a; done
printf '%s' "${@: -1}" > "$FAKE/prompt.txt"
cp "$FAKE/answer.json" "$out"
EOF
chmod +x "$tmp/bin/gh" "$tmp/bin/codex"
export PATH="$tmp/bin:$PATH" FAKE="$tmp/fake" CODEX_BIN="$tmp/bin/codex"
mkdir -p "$FAKE"

# A repo with an origin, on a feature branch, pushed.
git init -q --bare "$tmp/origin.git"
git init -q -b main "$tmp/repo" && cd "$tmp/repo" || exit 1
git config user.email t@t && git config user.name t
git remote add origin "$tmp/origin.git"
echo a > a && git add a && git commit -qm base && git push -q origin main
git remote set-head origin main
git switch -q -c feature && echo b > b && git add b && git commit -qm change && git push -q origin feature
head=$(git rev-parse HEAD) short=$(git rev-parse --short HEAD)

run_gate() { echo "${1:-{\}}" | "$gate" > /dev/null 2>&1; echo $?; }
pr_open() { echo "{\"number\":1,\"state\":\"OPEN\",\"headRefOid\":\"$head\"}" > "$FAKE/pr.json"; rm -f "$FAKE/pr.err"; }
comments() { jq -n --args '[$ARGS.positional[] | {id: 1, body: .}]' "$@" > "$FAKE/comments.json"; }

# Gate: a repo without review-loop.md is not gated, whatever its PR state.
pr_open; comments
check "no review-loop.md passes" 0 "$(run_gate)"

mkdir -p docs && echo loop > docs/review-loop.md && git add docs && git commit -qm loop && git push -q origin feature
head=$(git rev-parse HEAD) short=$(git rev-parse --short HEAD)
pr_open; comments
check "PR without review blocks" 2 "$(run_gate)"
check "stop_hook_active passes" 0 "$(run_gate '{"stop_hook_active":true}')"
echo "no pull requests found for branch \"feature\"" > "$FAKE/pr.err"
check "no PR, commits ahead of main, blocks" 2 "$(run_gate)"
# A branch with nothing done: main's content plus the loop doc, kept out of git status by info/exclude.
git switch -q -c idle main && mkdir -p docs && echo loop > docs/review-loop.md && echo docs/ >> .git/info/exclude
check "no PR, nothing done, passes" 0 "$(run_gate)"
echo x > untracked
check "no PR, untracked file, blocks" 2 "$(run_gate)"
rm -rf untracked docs && sed -i '/^docs\/$/d' .git/info/exclude && git switch -q feature
echo "HTTP 502" > "$FAKE/pr.err"
check "gh error blocks" 2 "$(run_gate)"
pr_open
comments "### Codex review (m, high) of $short
**Verdict: approve**. ok"
check "approve passes" 0 "$(run_gate)"
comments "### Codex review (m, high) of $short
**Verdict: needs-attention**. no"
check "needs-attention unanswered blocks" 2 "$(run_gate)"
comments "### Codex review (m, high) of $short
**Verdict: needs-attention**. no" "x
Answers to Codex review of $short:
- reason"
check "needs-attention answered without approve blocks" 2 "$(run_gate)"
comments "### Codex review (m, high) of $short
**Verdict: needs-attention**. no" "x
Loop stopped: 3 rounds without approve"
check "loop stopped passes" 0 "$(run_gate)"
comments "### Codex review (m, high) of $short
**Verdict: needs-attention**. no" "x
Loop stopped: 3 rounds without approve" "x
Owner decided: another 3 rounds; round count restarts."
check "owner restart after the stop blocks" 2 "$(run_gate)"
comments "### Codex review (m, high) of $short
**Verdict: needs-attention**. no" "x
Loop stopped: 3 rounds without approve" "x
Owner decided: merge as is."
check "owner merge as is after the stop passes" 0 "$(run_gate)"
comments "x
Loop stopped: earlier round" "### Codex review (m, high) of $short
**Verdict: needs-attention**. no"
check "escalation before the review does not count" 2 "$(run_gate)"
mv docs doc && git add -A && git commit -qm doc && git push -q origin feature
head=$(git rev-parse HEAD) short=$(git rev-parse --short HEAD)
pr_open; comments
check "doc/review-loop.md also gates" 2 "$(run_gate)"

# Review script: base from the PR, guidelines from doc/ or docs/, approve with findings becomes needs-attention.
git switch -q main && git switch -q -c release && git push -q origin release && git switch -q feature
echo release > "$FAKE/base"
echo '{"verdict":"approve","summary":"fine","findings":[]}' > "$FAKE/answer.json"
echo rules > doc/review-guidelines.md && git add doc && git commit -qm g && git push -q origin feature
line=$("$review" "$tmp/out/r.md" 2>&1 | tail -1)
check "approve verdict" "verdict: approve" "${line%% (*}"
grep -q 'origin/release\.\.\.HEAD' "$FAKE/prompt.txt"; check "diff against the PR base" 0 $?
grep -q 'Read doc/review-guidelines.md first' "$FAKE/prompt.txt"; check "guidelines from doc/" 0 $?
echo '{"verdict":"approve","summary":"s","findings":[{"priority":"P2","title":"t","file":"a","line_start":1,"line_end":1,"failure":"f","recommendation":"r","confidence":0.5}]}' > "$FAKE/answer.json"
line=$("$review" "$tmp/out/r2.md" 2>&1 | tail -1)
check "approve with findings is needs-attention" "verdict: needs-attention" "${line%% (*}"
echo x > dirty
"$review" "$tmp/out/r3.md" > /dev/null 2>&1; check "dirty tree exits 3" 3 $?
rm -f dirty

# opencode engine: JSON events on stdout, the answer is the last text part, fenced and with prose around it.
cat > "$tmp/bin/opencode" <<'OC'
#!/usr/bin/env bash
printf '%s' "${@: -1}" > "$FAKE/prompt.txt"
printf '%s' "$OPENCODE_CONFIG_CONTENT" > "$FAKE/oc-config.json"
printf '%s' "${OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX:-}" > "$FAKE/oc-outmax"
args=("$@"); printf '%s ' "${args[@]:0:${#args[@]}-1}" | sed 's/ -/\n-/g' > "$FAKE/args.txt"
prev=""; for a in "$@"; do [[ $prev == -f && $a == *.diff ]] && cp "$a" "$FAKE/attached.diff"; prev=$a; done
echo 'Error: inotify noise'; echo '{not json'
for a in "$@"; do [[ $prev == -m ]] && m=${a##*/} && m=${m%%#*}; prev=$a; done
[[ -f $FAKE/oc.err.$m ]] && { jq -nc --arg e "$(cat "$FAKE/oc.err.$m")" '{type:"error",error:{type:"provider.no-route",message:$e}}'; exit 0; }
if [[ -f $FAKE/oc.err ]]; then jq -nc --arg m "$(cat "$FAKE/oc.err")" '{type:"error",error:{name:"APIError",data:{message:$m}}}'; exit 0; fi
jq -nc '{type:"text",part:{text:"thinking"}}'
f='```'
jq -nc --arg t "Here it is:
${f}json
$(cat "$FAKE/answer.json")
$f
done" '{type:"text",part:{text:$t}}'
OC
chmod +x "$tmp/bin/opencode"
export CODEX_REVIEW_ENGINE=opencode OPENCODE_BIN="$tmp/bin/opencode"
short=$(git rev-parse --short HEAD)
echo '{"verdict":"approve","summary":"fine","findings":[]}' > "$FAKE/answer.json"
line=$("$review" "$tmp/out/o.md" 2>&1 | tail -1)
check "opencode approve" "verdict: approve (opencode/seaglass-alpha-free/medium on $short, 0 findings): $tmp/out/o.md" "$line"
grep -q 'additionalProperties' "$FAKE/prompt.txt"; check "opencode prompt carries the schema" 0 $?
jq -e '.agent.review.permission | .["*"] == "deny" and .read["*.env*"] == "deny" and .read["*.git/*"] == "deny" and .read["*.key"] == "deny" and .glob == "allow" and .list == "allow" and .external_directory == "deny"
  and ([keys[] | select(. != "*" and . != "read" and . != "glob" and . != "list" and . != "external_directory")] == [])' "$FAKE/oc-config.json" > /dev/null
check "opencode reviewer: no shell, edit or grep, no env reads" 0 $?
grep -q -- '-f b' "$FAKE/args.txt"; check "opencode gets the changed files attached" 0 $?
grep -q '^+++ b/' "$FAKE/attached.diff"; check "opencode gets the diff attached" 0 $?
head -1 "$tmp/out/o.md" | grep -q "^### Codex review (opencode/seaglass-alpha-free, medium) of $short$"; check "opencode header" 0 $?
check "opencode output cap raised" 64000 "$(cat "$FAKE/oc-outmax")"
echo '{"verdict":"needs-attention","summary":"s","findings":[{"priority":"P1","title":"t","file":"a","line_start":5,"line_end":2,"failure":"f","recommendation":"r","confidence":0.5}]}' > "$FAKE/answer.json"
"$review" "$tmp/out/o4b.md" > /dev/null 2>&1; check "finding with line_start > line_end exits 3" 3 $?
echo '{"verdict":"needs-attention","summary":"s","findings":[{"priority":"P1","title":"t"}]}' > "$FAKE/answer.json"
"$review" "$tmp/out/o4.md" > /dev/null 2>&1; check "opencode finding missing fields exits 3" 3 $?
grep -q 'You have no shell' "$FAKE/prompt.txt"; check "opencode told the diff is attached" 0 $?
echo "balance is empty" > "$FAKE/oc.err"
"$review" "$tmp/out/o2.md" > "$tmp/o2.log" 2>&1; check "every opencode model failing exits 3" 3 $?
grep -q "opencode/big-pickle failed (exit 0, balance is empty)" "$tmp/o2.log"; check "opencode error named per model" 0 $?
rm -f "$FAKE/oc.err"
# Fallback: the first model errors, the second answers; the heading names the second.
echo '{"verdict":"approve","summary":"fine","findings":[]}' > "$FAKE/answer.json"
echo "rate limited" > "$FAKE/oc.err.a"
CODEX_REVIEW_MODEL=p/a,p/b "$review" "$tmp/out/o5.md" > "$tmp/o5.log" 2>&1; check "fallback model answers" 0 $?
head -1 "$tmp/out/o5.md" | grep -q "^### Codex review (p/b, default)"; check "heading names the model that answered" 0 $?
grep -q "p/a failed (exit 0, rate limited)" "$tmp/o5.log"; check "failed model named" 0 $?
# A per-entry variant reaches opencode, without the #.
CODEX_REVIEW_MODEL='p/v#low' "$review" "$tmp/out/o7.md" > /dev/null 2>&1; check "variant entry answers" 0 $?
grep -q -- '-m p/v#low$' "$FAKE/args.txt" && ! grep -q -- '--variant\|--pure' "$FAKE/args.txt"; check "variant passed in -m (opencode 2.4)" 0 $?
CODEX_REVIEW_MODEL='p/v#default' "$review" "$tmp/out/o8.md" > /dev/null 2>&1; check "explicit #default answers" 0 $?
grep -q -- '-m p/v#default$' "$FAKE/args.txt"; check "explicit #default kept in -m" 0 $?
grep -q -- '--standalone' "$FAKE/args.txt"; check "opencode runs standalone so the agent config applies" 0 $?
# A model over its own cap leaves time for the next.
printf '#!/usr/bin/env bash\nfor a in "$@"; do [[ $a == p/slow ]] && sleep 5; done\nexec "%s" "$@"\n' "$tmp/bin/opencode" > "$tmp/bin/oc2" && chmod +x "$tmp/bin/oc2"
OPENCODE_BIN="$tmp/bin/oc2" CODEX_REVIEW_MODEL_TIMEOUT=1 CODEX_REVIEW_MODEL=p/slow,p/b "$review" "$tmp/out/o8.md" > /dev/null 2>&1
check "per-model cap, next model answers" 0 $?
# A changed secret-looking file reaches the model neither in the diff nor attached.
mkdir -p deploy/.aws && for f in .npmrc .env.local deploy/.env.local id_rsa deploy/.aws/credentials infra.tfstate; do echo 'tok=t' > "$f"; done
echo ok > keep.txt && git add -A && git commit -qm secrets && git push -q origin feature
"$review" "$tmp/out/o9.md" > /dev/null 2>&1; check "review with changed secret files" 0 $?
grep -qE 'npmrc|env.local|id_rsa|credentials|tfstate' "$FAKE/attached.diff" "$FAKE/args.txt"; check "secret files kept from the model" 1 $?
grep -q keep.txt "$FAKE/attached.diff"; check "an ordinary file still reaches the model" 0 $?
grep -q -- '-f .*task.md$' "$FAKE/args.txt"; check "the task is the last attachment" 0 $?
CODEX_REVIEW_MODEL_TIMEOUT=0 "$review" "$tmp/out/o10.md" > /dev/null 2>&1; check "model timeout 0 exits 3" 3 $?
CODEX_REVIEW_ENGINE=codex CODEX_REVIEW_MODEL_TIMEOUT=x "$review" "$tmp/out/o11.md" > /dev/null 2>&1; check "codex ignores the opencode model timeout" 0 $?
# One deadline for all models: the first eats it, the second never starts.
printf '#!/usr/bin/env bash\nsleep 3\n' > "$tmp/bin/slow" && chmod +x "$tmp/bin/slow"
OPENCODE_BIN="$tmp/bin/slow" CODEX_REVIEW_TIMEOUT=1 CODEX_REVIEW_MODEL=p/a,p/b "$review" "$tmp/out/o6.md" > "$tmp/o6.log" 2>&1
check "out of time exits 3" 3 $?
grep -q "out of time (1s) before p/b" "$tmp/o6.log"; check "second model not started after the deadline" 0 $?
CODEX_REVIEW_ENGINE=nope "$review" "$tmp/out/o3.md" > /dev/null 2>&1; check "unknown engine exits 3" 3 $?
unset CODEX_REVIEW_ENGINE OPENCODE_BIN

echo "$pass passed, $failed failed"
[[ $failed -eq 0 ]]
