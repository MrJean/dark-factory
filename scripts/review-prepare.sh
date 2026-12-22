#!/usr/bin/env bash
# Collect what the reviewer needs and mark the review as pending on the exact commit.
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER (PR), GITHUB_OUTPUT
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

gh pr view "$NUMBER" --repo "$GITHUB_REPOSITORY" \
  --json number,title,body,headRefName,headRefOid,isDraft,state,isCrossRepository > .factory/pr.json

if [[ "$(jq -r '.state' .factory/pr.json)" != "OPEN" || "$(jq -r '.isDraft' .factory/pr.json)" == "true" \
      || "$(jq -r '.isCrossRepository' .factory/pr.json)" == "true" ]]; then
  log "PR #$NUMBER is closed, a draft, or from a fork: not reviewing."
  echo "skip=true" >> "$GITHUB_OUTPUT"; exit 0
fi

sha=$(git rev-parse HEAD)          # what we actually checked out and will review
branch=$(jq -r '.headRefName' .factory/pr.json)
issue=$(issue_for_branch "$branch")

set_commit_status "$sha" agent-review pending "Review in progress" "$(run_url)"

gh pr diff "$NUMBER" --repo "$GITHUB_REPOSITORY" > .factory/pr.diff
[[ -n "$issue" ]] && gh issue view "$issue" --repo "$GITHUB_REPOSITORY" --json number,title,body,comments > .factory/issue.json
gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$NUMBER/comments?per_page=100" \
  --jq '.[] | select(.body | contains("<!-- factory-review") or contains("<!-- factory-coder")) | .body + "\n\n---\n"' \
  > .factory/previous-reviews.md

{
  echo "skip=false"
  echo "sha=$sha"
  echo "branch=$branch"
  echo "issue=$issue"
} >> "$GITHUB_OUTPUT"
