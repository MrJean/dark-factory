#!/usr/bin/env bash
# Turn the reviewer's verdict into a PR comment, the `agent-review` status on the reviewed
# commit, and the next step: tester (approved), coder (changes requested), or a human (too many rounds).
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER (PR), SHA, BRANCH, ISSUE, RESULT, JOB_STATUS,
#      MAX_REVIEW_ROUNDS, TESTER_ENABLED, ENTRY_WORKFLOW, DEFAULT_BRANCH
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

# Cancelled because a newer commit arrived: that run owns the verdict.
[[ "${JOB_STATUS:-}" == "cancelled" ]] && exit 0

if [[ "${JOB_STATUS:-success}" != "success" || -z "${RESULT:-}" ]]; then
  set_commit_status "$SHA" agent-review error "Review run failed; the recovery job will retry" "$(run_url)"
  exit 1
fi

# Verdicts belong to one commit. If the branch moved on, a newer review run owns the decision.
head=$(pr_head_sha "$NUMBER")
if [[ "$head" != "$SHA" ]]; then
  log "PR head moved from ${SHA:0:7} to ${head:0:7}; this review is stale and is not published."
  exit 0
fi

is_factory=false
[[ "$BRANCH" == factory/* ]] && is_factory=true

verdict=$(jq -r '.verdict' <<<"$RESULT")
blocking=$(jq '[.findings[] | select(.severity == "blocking")] | length' <<<"$RESULT")
(( blocking > 0 )) && verdict=changes_requested       # never approve over a blocking finding

round=$(( $(count_markers "$NUMBER" factory-review) + 1 ))

{
  echo "<!-- factory-review round:$round sha:$SHA -->"
  if [[ "$verdict" == "approve" ]]; then
    echo "### Review round $round: approved ✅"
  else
    echo "### Review round $round: changes requested ($blocking blocking)"
  fi
  echo
  echo "_Reviewed commit ${SHA:0:7}._"
  echo
  jq -r '.summary' <<<"$RESULT"
  echo
  findings_markdown "$RESULT"
} > .factory/review-comment.md
gh pr comment "$NUMBER" --repo "$GITHUB_REPOSITORY" --body-file .factory/review-comment.md >/dev/null

if [[ "$verdict" == "approve" ]]; then
  set_commit_status "$SHA" agent-review success "Approved in round $round"
  if [[ "${TESTER_ENABLED:-true}" == "true" ]]; then
    set_commit_status "$SHA" agent-test pending "Waiting for the tester"
    [[ -n "${ISSUE:-}" ]] && set_status "$ISSUE" testing
    dispatch_agent tester "$NUMBER"
  else
    set_commit_status "$SHA" agent-test success "Tester disabled in factory.yml"
    if $is_factory; then
      gh pr merge "$NUMBER" --repo "$GITHUB_REPOSITORY" --auto --squash --delete-branch \
        || gh pr merge "$NUMBER" --repo "$GITHUB_REPOSITORY" --squash --delete-branch
    fi
  fi
  exit 0
fi

set_commit_status "$SHA" agent-review failure "Round $round: $blocking blocking finding(s)"
$is_factory || exit 0          # a human's PR: report only, no loop

if (( round >= ${MAX_REVIEW_ROUNDS:-5} )); then
  gh pr edit "$NUMBER" --repo "$GITHUB_REPOSITORY" --add-label status:needs-human >/dev/null
  gh pr comment "$NUMBER" --repo "$GITHUB_REPOSITORY" \
    --body "The coder and reviewer did not agree within $round rounds, so the loop has stopped. A human needs to look at this pull request." >/dev/null
  [[ -n "${ISSUE:-}" ]] && set_status "$ISSUE" needs-human
  exit 0
fi

[[ -n "${ISSUE:-}" ]] && set_status "$ISSUE" in-progress
dispatch_agent coder "$NUMBER" fix-review
