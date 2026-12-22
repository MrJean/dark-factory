#!/usr/bin/env bash
# Tests for the factory's orchestration scripts, using a fake gh (tests/fake-bin/gh).
# Run: bash tests/run.sh      Needs: bash, jq, yq (v4, mikefarah)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAKE_BIN="$ROOT/tests/fake-bin"
chmod +x "$FAKE_BIN/gh"
pass=0 fail=0 current=""

setup() { # <test name>
  current="$1"
  WORK=$(mktemp -d)
  export GH_LOG="$WORK/gh.log" GH_RULES="$WORK/rules" GITHUB_OUTPUT="$WORK/out"
  export GITHUB_REPOSITORY="me/app" GITHUB_RUN_ID=1 GH_TOKEN=x ENTRY_WORKFLOW=dark-factory.yml DEFAULT_BRANCH=main
  : > "$GH_LOG"; : > "$GH_RULES"; : > "$GITHUB_OUTPUT"
}
rule() { printf '%s\t%s\n' "$1" "$2" >> "$GH_RULES"; }   # <glob> <answer>
run() { (cd "$WORK" && PATH="$FAKE_BIN:$PATH" bash "$ROOT/scripts/$1" > "$WORK/stdout" 2> "$WORK/stderr"); echo $? > "$WORK/rc"; }
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL [$current] $*"; echo "--- gh calls:"; cat "$GH_LOG"; echo "--- stderr:"; tail -5 "$WORK/stderr"; }
called() { if grep -qF -- "$1" "$GH_LOG"; then ok; else bad "expected a gh call containing: $1"; fi; }
not_called() { if grep -qF -- "$1" "$GH_LOG"; then bad "unexpected gh call containing: $1"; else ok; fi; }
output_has() { if grep -qxF -- "$1" "$GITHUB_OUTPUT"; then ok; else bad "expected output line: $1 (got: $(tr '\n' ' ' < "$GITHUB_OUTPUT"))"; fi; }
rc_is() { if [[ "$(cat "$WORK/rc")" == "$1" ]]; then ok; else bad "exit code $(cat "$WORK/rc"), expected $1"; fi; }

# Common answers: labels on issue 7 and comment lists
labels_of_7() { rule "issue view 7 --repo me/app --json labels*" "$1"; }

# ---------------------------------------------------------------- load-config
setup "load-config merges defaults and project overrides"
mkdir -p "$WORK/.factory-core/config" "$WORK/.factory-core/agents/coder"
cp "$ROOT/config/defaults.yml" "$WORK/.factory-core/config/"
cp "$ROOT/agents/coder/schema.json" "$WORK/.factory-core/agents/coder/"
printf 'limits:\n  max_parallel_coders: 4\nmodels:\n  coder: my-model\ndeploy:\n  target: netlify\n' > "$WORK/factory.yml"
(cd "$WORK" && bash "$ROOT/scripts/lib/load-config.sh" coder) > /dev/null 2>&1; echo $? > "$WORK/rc"
rc_is 0
output_has "limits_max_parallel_coders=4"
output_has "models_coder=my-model"
output_has "models_reviewer=claude-opus-5-5"
output_has "deploy_target=netlify"
output_has "commands_install=npm ci"
output_has "gates_human_ready=false"
grep -q '^schema={"type":"object"' "$GITHUB_OUTPUT" && ok || bad "schema output missing"

setup "load-config refuses multi-line values"
mkdir -p "$WORK/.factory-core/config"; cp "$ROOT/config/defaults.yml" "$WORK/.factory-core/config/"
printf 'commands:\n  build: |\n    npm run build\n    rm -rf /\n' > "$WORK/factory.yml"
(cd "$WORK" && bash "$ROOT/scripts/lib/load-config.sh") > /dev/null 2>&1; echo $? > "$WORK/rc"
[[ "$(cat "$WORK/rc")" != 0 ]] && ok || bad "multi-line value was accepted"

# ---------------------------------------------------------------- dispatcher
setup "dispatcher fills free slots by priority"
export MAX_PARALLEL=2
rule "issue list * --label status:in-progress *" "1"
rule "issue list * --label status:in-review *" "0"
rule "issue list * --label status:testing *" "0"
rule "issue list * --label status:ready *" "12\n15\n9"   # already sorted by gh --jq
run dispatch.sh
rc_is 0
called "workflow run dark-factory.yml --repo me/app --ref main -f agent=coder -f number=12 -f mode=build"
not_called "number=15"
called "issue edit 12 --repo me/app --add-label status:in-progress"

setup "dispatcher does nothing when full"
export MAX_PARALLEL=2
rule "issue list * --label status:in-progress *" "1"
rule "issue list * --label status:in-review *" "1"
rule "issue list * --label status:testing *" "0"
rule "issue list * --label status:ready *" "12"
run dispatch.sh
not_called "workflow run"

setup "dispatcher hands over when it cannot dispatch"
export MAX_PARALLEL=1
rule "issue list * --label status:ready *" "12"
rule "workflow run *" "!fail"
rule "issue view 12 --repo me/app --json labels*" "status:in-progress"
run dispatch.sh
called "issue edit 12 --repo me/app --remove-label status:in-progress --add-label status:needs-human"
not_called "--add-label status:ready"

# ---------------------------------------------------------------- triage
setup "triage: ready ticket goes to Ready"
export NUMBER=7 HUMAN_GATE=false
export RESULT='{"decision":"ready","duplicate_of":0,"type":"feature","priority":"p2","summary":"S","acceptance_criteria":["a"],"plan":"P","questions":[]}'
labels_of_7 "status:inbox"
run triage-decision.sh
rc_is 0
called "issue edit 7 --repo me/app --add-label type:feature --add-label priority:p2"
called "issue edit 7 --repo me/app --remove-label status:inbox --add-label status:ready"

setup "triage: human gate keeps it in Inbox"
export NUMBER=7 HUMAN_GATE=true
export RESULT='{"decision":"ready","duplicate_of":0,"type":"bug","priority":"p1","summary":"S","acceptance_criteria":["a"],"plan":"P","questions":[]}'
run triage-decision.sh
not_called "status:ready"

setup "triage: duplicate is closed"
export NUMBER=7 HUMAN_GATE=false
export RESULT='{"decision":"duplicate","duplicate_of":3,"type":"bug","priority":"p3","summary":"S","acceptance_criteria":[],"plan":"P","questions":[]}'
run triage-decision.sh
called "issue close 7 --repo me/app --reason not planned"
called "--add-label duplicate"

setup "triage: empty result needs a human"
export NUMBER=7 RESULT=""
run triage-decision.sh
called "--add-label status:needs-human"

# ---------------------------------------------------------------- reviewer
review_env() { export NUMBER=20 SHA=abc1234 BRANCH=factory/issue-7 ISSUE=7 MAX_REVIEW_ROUNDS=3 TESTER_ENABLED=true JOB_STATUS=success; }

setup "review: approval publishes success and starts the tester"
review_env
export RESULT='{"verdict":"approve","summary":"Good","findings":[{"severity":"minor","file":"a.ts","issue":"nit","suggestion":"x"}]}'
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
run review-decision.sh
rc_is 0
called "statuses/abc1234 -f state=success -f context=agent-review"
called "statuses/abc1234 -f state=pending -f context=agent-test"
called "-f agent=tester -f number=20"
called "--add-label status:testing"

setup "review: a blocking finding overrides an approve verdict"
review_env
export RESULT='{"verdict":"approve","summary":"S","findings":[{"severity":"blocking","file":"a.ts","issue":"bug","suggestion":"fix"}]}'
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
run review-decision.sh
called "-f state=failure -f context=agent-review"
called "-f agent=coder -f number=20 -f mode=fix-review"
not_called "agent=tester"

setup "review: stops at the round limit"
review_env
export RESULT='{"verdict":"changes_requested","summary":"S","findings":[{"severity":"blocking","file":"a.ts","issue":"bug","suggestion":"fix"}]}'
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
rule "api --paginate repos/me/app/issues/20/comments*" "101\n102"     # two earlier rounds -> this is round 3
run review-decision.sh
called "pr edit 20 --repo me/app --add-label status:needs-human"
not_called "agent=coder"

setup "review: stale verdict is not published"
review_env
export RESULT='{"verdict":"approve","summary":"S","findings":[]}'
rule "pr view 20 --repo me/app --json headRefOid*" "def5678"
run review-decision.sh
rc_is 0
not_called "pr comment"
not_called "statuses/"

setup "review: a human's PR is reported but not looped"
review_env; export BRANCH=feature/mine ISSUE=""
export RESULT='{"verdict":"changes_requested","summary":"S","findings":[{"severity":"blocking","file":"a.ts","issue":"bug","suggestion":"fix"}]}'
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
run review-decision.sh
called "-f state=failure -f context=agent-review"
not_called "workflow run"

setup "review: cancelled run does nothing"
review_env; export JOB_STATUS=cancelled RESULT=""
run review-decision.sh
rc_is 0
not_called "statuses/"

# ---------------------------------------------------------------- tester
test_env() { export NUMBER=20 SHA=abc1234 BRANCH=factory/issue-7 ISSUE=7 MAX_TEST_ROUNDS=3 JOB_STATUS=success; }

setup "test: pass enables auto-merge"
test_env
export RESULT='{"verdict":"pass","summary":"S","criteria":[{"criterion":"a","passed":true,"evidence":"e"}],"findings":[]}'
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
run test-decision.sh
called "-f state=success -f context=agent-test"
called "pr merge 20 --repo me/app --auto --squash --delete-branch"

setup "test: a failed criterion sends it back to the coder"
test_env
export RESULT='{"verdict":"pass","summary":"S","criteria":[{"criterion":"a","passed":false,"evidence":"e"}],"findings":[]}'
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
run test-decision.sh
called "-f state=failure -f context=agent-test"
called "-f agent=coder -f number=20 -f mode=fix-test"
not_called "pr merge"

# ---------------------------------------------------------------- recovery
setup "recovery: stuck coder without a PR is restarted"
export STALE_MINUTES=60 MAX_RETRIES=2 NOW=2000000000
rule "issue list * --label status:in-progress *" "7"
rule "pr list --repo me/app --head factory/issue-7 --state open*" ""
run recover.sh
rc_is 0
called "-f agent=coder -f number=7 -f mode=build"
called "<!-- factory-recovery -->"

setup "recovery: gives up after the retry limit"
export STALE_MINUTES=60 MAX_RETRIES=2 NOW=2000000000
rule "issue list * --label status:in-progress *" "7"
rule "api --paginate repos/me/app/issues/7/comments*" "1\n2"
labels_of_7 "status:in-progress"
run recover.sh
called "--add-label status:needs-human"
not_called "workflow run"

setup "recovery: review failed and stalled -> coder fixes"
export STALE_MINUTES=60 MAX_RETRIES=2 NOW=2000000000
rule "issue list * --label status:in-review *" "7"
rule "pr list --repo me/app --head factory/issue-7 --state open*" "20"
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
rule "api repos/me/app/commits/abc1234/status --jq *agent-review*" "failure"
rule "api repos/me/app/commits/abc1234/status --jq *agent-test*" "missing"
run recover.sh
called "-f agent=coder -f number=20 -f mode=fix-review"

setup "recovery: approved but untested -> tester"
export STALE_MINUTES=60 MAX_RETRIES=2 NOW=2000000000
rule "issue list * --label status:testing *" "7"
rule "pr list --repo me/app --head factory/issue-7 --state open*" "20"
rule "pr view 20 --repo me/app --json headRefOid*" "abc1234"
rule "api repos/me/app/commits/abc1234/status --jq *agent-review*" "success"
rule "api repos/me/app/commits/abc1234/status --jq *agent-test*" "error"
run recover.sh
called "-f agent=tester -f number=20"


# ---------------------------------------------------------------- board sync
setup "board sync uses @me for the token's own boards"
export PROJECT_OWNER=MrJean PROJECT_NUMBER=1 ISSUE_URL=https://github.com/MrJean/app/issues/1 STATUS=status:ready
rule "api user --jq .login" "mrjean"
rule "project field-list *" '{"fields":[{"name":"Lane","id":"F1","options":[{"name":"Ready","id":"O2"}]}]}'
run board-sync.sh
rc_is 0
called "project item-add 1 --owner @me"
called "project item-edit --id"
called "--single-select-option-id O2"


# ---------------------------------------------------------------- deploy
setup "deploy: a smoke test that didn't run never rolls back"
export JOB_STATUS=failure RESULT="" ISSUES=1 PR=2 DEPLOY_URL=https://x.github.io/app/ GITHUB_SHA=3f00294abc APP_SLUG=bot
run deploy-decision.sh
rc_is 1
not_called "issue create"
not_called "pr create"
called "--add-label status:done"

setup "deploy: an unhealthy verdict opens an incident"
export JOB_STATUS=success ISSUES="" PR=2 DEPLOY_URL=https://x.github.io/app/ GITHUB_SHA=3f00294abc APP_SLUG=bot
export RESULT='{"healthy":false,"summary":"404","checks":[{"url":"https://x.github.io/app/","ok":false}]}'
rule "issue create *" "https://github.com/me/app/issues/9"
(cd "$WORK" && git init -q && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m one && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m two)
run deploy-decision.sh
rc_is 1
called "issue create --repo me/app --title Incident: deploy 3f00294 is broken"

setup "deploy: a broken deploy does not reopen its tickets"
export JOB_STATUS=success ISSUES=1 PR=2 DEPLOY_URL=https://x.github.io/app/ GITHUB_SHA=3f00294abc APP_SLUG=bot
export RESULT='{"healthy":false,"summary":"404","checks":[]}'
rule "issue create *" "https://github.com/me/app/issues/9"
run deploy-decision.sh
not_called "issue reopen"
called "issue edit 1 --repo me/app --add-label status:needs-human"

# ---------------------------------------------------------------- findings rendering
setup "findings render blocking first with file and line"
out=$(source "$ROOT/scripts/lib/common.sh"; findings_markdown '{"findings":[{"severity":"minor","file":"b.ts","issue":"nit","suggestion":"s"},{"severity":"blocking","file":"a.ts","line":3,"issue":"bug","suggestion":"fix"}]}')
[[ "$(head -n 1 <<<"$out")" == '- **blocking** `a.ts:3`: bug' ]] && ok || bad "got: $out"

echo
echo "$pass passed, $fail failed"
(( fail == 0 ))
