#!/usr/bin/env bash
# Put the coder on the right branch and write its task brief.
# Modes: build (NUMBER = issue) | fix-review | fix-test (NUMBER = factory pull request)
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER, MODE, DEFAULT_BRANCH, GITHUB_OUTPUT,
#      CMD_LINT, CMD_TYPECHECK, CMD_TEST, CMD_BUILD, CMD_E2E
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

issue="" pr="" branch=""
case "$MODE" in
  build)
    issue="$NUMBER"
    branch="factory/issue-$issue"
    if [[ "$(gh issue view "$issue" --repo "$GITHUB_REPOSITORY" --json state --jq .state)" != "OPEN" ]]; then
      log "Issue #$issue is not open; nothing to do."
      echo "skip=true" >> "$GITHUB_OUTPUT"; exit 0
    fi
    ;;
  fix-review|fix-test)
    pr="$NUMBER"
    read -r branch state cross < <(gh pr view "$pr" --repo "$GITHUB_REPOSITORY" \
      --json headRefName,state,isCrossRepository --jq '"\(.headRefName) \(.state) \(.isCrossRepository)"')
    if [[ "$state" != "OPEN" || "$cross" == "true" || "$branch" != factory/* ]]; then
      log "PR #$pr is not an open factory PR ($branch, $state); nothing to do."
      echo "skip=true" >> "$GITHUB_OUTPUT"; exit 0
    fi
    issue=$(issue_for_branch "$branch")
    ;;
  *) log "Unknown mode: $MODE"; exit 1 ;;
esac

# Branch: reuse it if a previous run pushed it, otherwise start from the default branch.
if git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
  git fetch -q origin "$branch"
  git switch -q -C "$branch" "origin/$branch"
else
  git switch -q -c "$branch" "origin/$DEFAULT_BRANCH"
fi

if [[ -n "$issue" ]]; then
  gh issue view "$issue" --repo "$GITHUB_REPOSITORY" --json number,title,body,comments > .factory/issue.json
  set_status "$issue" in-progress
fi

{
  if [[ "$MODE" == "build" ]]; then
    echo "# Task: implement issue #$issue"
    echo
    echo "The ticket is in \`.factory/issue.json\`. The comment marked \`factory-triage\` has the"
    echo "acceptance criteria and a plan. The tester agent will check every acceptance criterion"
    echo "against the running site, so make sure each one is really met."
  else
    source_name="reviewer"; marker="factory-review"
    [[ "$MODE" == "fix-test" ]] && { source_name="tester"; marker="factory-test"; }
    latest_marker_body "$pr" "$marker" > .factory/findings.md
    echo "# Task: fix the $source_name's findings on pull request #$pr"
    echo
    echo "The findings are in \`.factory/findings.md\`."
    [[ -n "$issue" ]] && echo "The original ticket is in \`.factory/issue.json\`."
    echo "You are on the pull request's branch; your changes are added to it."
  fi
  echo
  echo "## Check commands (all must pass before you finish)"
  echo
  for cmd in "${CMD_LINT:-}" "${CMD_TYPECHECK:-}" "${CMD_TEST:-}" "${CMD_BUILD:-}" "${CMD_E2E:-}"; do
    [[ -n "$cmd" ]] && echo "- \`$cmd\`"
  done
} > .factory/task.md

{
  echo "skip=false"
  echo "branch=$branch"
  echo "issue=$issue"
  echo "pr=$pr"
} >> "$GITHUB_OUTPUT"
log "mode=$MODE branch=$branch issue=${issue:-none} pr=${pr:-none}"
