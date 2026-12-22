#!/usr/bin/env bash
# Run the project's own checks on the exact commit and collect what the tester agent needs.
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER (PR), GITHUB_OUTPUT,
#      CMD_LINT, CMD_TYPECHECK, CMD_TEST, CMD_BUILD, CMD_E2E
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory/pw

gh pr view "$NUMBER" --repo "$GITHUB_REPOSITORY" \
  --json number,title,body,headRefName,headRefOid,state,isCrossRepository > .factory/pr.json
if [[ "$(jq -r '.state' .factory/pr.json)" != "OPEN" || "$(jq -r '.isCrossRepository' .factory/pr.json)" == "true" ]]; then
  log "PR #$NUMBER is not open or is from a fork: not testing."
  echo "skip=true" >> "$GITHUB_OUTPUT"; exit 0
fi

sha=$(git rev-parse HEAD)
branch=$(jq -r '.headRefName' .factory/pr.json)
issue=$(issue_for_branch "$branch")
set_commit_status "$sha" agent-test pending "Testing in progress" "$(run_url)"

gh pr diff "$NUMBER" --repo "$GITHUB_REPOSITORY" > .factory/pr.diff
[[ -n "$issue" ]] && gh issue view "$issue" --repo "$GITHUB_REPOSITORY" --json number,title,body,comments > .factory/issue.json

# Run each configured check; record pass/fail and keep the log tail for the agent.
build_ok=false
{
  echo "# Project checks on commit ${sha:0:7}"
  echo
} > .factory/checks.md
for name in lint typecheck test build e2e; do
  var="CMD_${name^^}"
  cmd="${!var:-}"
  [[ -z "$cmd" ]] && continue
  log "running $name: $cmd"
  # Build for local serving: no Pages base path.
  if env -u PAGES_BASE_PATH bash -c "$cmd" > ".factory/check-$name.log" 2>&1; then
    echo "- ✅ **$name** (\`$cmd\`)" >> .factory/checks.md
    [[ "$name" == "build" ]] && build_ok=true
  else
    {
      echo "- ❌ **$name** (\`$cmd\`) failed. Last lines of \`.factory/check-$name.log\`:"
      echo
      echo '```'
      tail -n 60 ".factory/check-$name.log"
      echo '```'
    } >> .factory/checks.md
  fi
done
[[ -z "${CMD_BUILD:-}" ]] && build_ok=true

{
  echo "skip=false"
  echo "sha=$sha"
  echo "branch=$branch"
  echo "issue=$issue"
  echo "build_ok=$build_ok"
} >> "$GITHUB_OUTPUT"
