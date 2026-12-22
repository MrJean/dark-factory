#!/usr/bin/env bash
# Turn the tester's verdict into a PR comment, the `agent-test` status on the tested commit,
# and the next step: merge (pass), coder (fail), or a human (too many rounds).
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER (PR), SHA, BRANCH, ISSUE, RESULT, JOB_STATUS,
#      MAX_TEST_ROUNDS, ENTRY_WORKFLOW, DEFAULT_BRANCH
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

# Cancelled because a newer commit arrived: that run owns the verdict.
[[ "${JOB_STATUS:-}" == "cancelled" ]] && exit 0

if [[ "${JOB_STATUS:-success}" != "success" || -z "${RESULT:-}" ]]; then
  set_commit_status "$SHA" agent-test error "Test run failed; the recovery job will retry" "$(run_url)"
  exit 1
fi

head=$(pr_head_sha "$NUMBER")
if [[ "$head" != "$SHA" ]]; then
  log "PR head moved from ${SHA:0:7} to ${head:0:7}; this test result is stale and is not published."
  exit 0
fi

is_factory=false
[[ "$BRANCH" == factory/* ]] && is_factory=true

verdict=$(jq -r '.verdict' <<<"$RESULT")
blocking=$(jq '[.findings[] | select(.severity == "blocking")] | length' <<<"$RESULT")
failed_criteria=$(jq '[.criteria[] | select(.passed | not)] | length' <<<"$RESULT")
(( blocking > 0 || failed_criteria > 0 )) && verdict=fail

round=$(( $(count_markers "$NUMBER" factory-test) + 1 ))

{
  echo "<!-- factory-test round:$round sha:$SHA -->"
  if [[ "$verdict" == "pass" ]]; then
    echo "### Test round $round: passed ✅"
  else
    echo "### Test round $round: failed ($failed_criteria criteria, $blocking blocking findings)"
  fi
  echo
  echo "_Tested commit ${SHA:0:7}._"
  echo
  jq -r '.summary' <<<"$RESULT"
  echo
  echo "**Acceptance criteria**"
  jq -r '.criteria[] | "- \(if .passed then "✅" else "❌" end) \(.criterion)\n  - \(.evidence)"' <<<"$RESULT"
  if [[ "$(jq '.findings | length' <<<"$RESULT")" -gt 0 ]]; then
    echo
    echo "**Findings**"
    findings_markdown "$RESULT"
  fi
} > .factory/test-comment.md
gh pr comment "$NUMBER" --repo "$GITHUB_REPOSITORY" --body-file .factory/test-comment.md >/dev/null

if [[ "$verdict" == "pass" ]]; then
  set_commit_status "$SHA" agent-test success "Passed in round $round"
  if $is_factory; then
    # Merges as soon as every required check (ci, agent-review, agent-test) is green.
    gh pr merge "$NUMBER" --repo "$GITHUB_REPOSITORY" --auto --squash --delete-branch \
      || gh pr merge "$NUMBER" --repo "$GITHUB_REPOSITORY" --squash --delete-branch
  fi
  exit 0
fi

set_commit_status "$SHA" agent-test failure "Round $round: $failed_criteria criteria failed, $blocking blocking"
$is_factory || exit 0

if (( round >= ${MAX_TEST_ROUNDS:-3} )); then
  gh pr edit "$NUMBER" --repo "$GITHUB_REPOSITORY" --add-label status:needs-human >/dev/null
  gh pr comment "$NUMBER" --repo "$GITHUB_REPOSITORY" \
    --body "The pull request still fails testing after $round rounds, so the loop has stopped. A human needs to look at it." >/dev/null
  [[ -n "${ISSUE:-}" ]] && set_status "$ISSUE" needs-human
  exit 0
fi

[[ -n "${ISSUE:-}" ]] && set_status "$ISSUE" in-progress
dispatch_agent coder "$NUMBER" fix-test
