#!/usr/bin/env bash
# Find the tickets shipped by this commit, mark them Deploying, and brief the deploy agent.
# Env: GH_TOKEN, GITHUB_REPOSITORY, GITHUB_SHA, DEPLOY_URL, SMOKE_PATHS, GITHUB_OUTPUT
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

pr=$(gh api "repos/$GITHUB_REPOSITORY/commits/$GITHUB_SHA/pulls" --jq '.[0].number // empty' || true)
issues=""
if [[ -n "$pr" ]]; then
  issues=$(gh pr view "$pr" --repo "$GITHUB_REPOSITORY" --json closingIssuesReferences,body \
    --jq '([.closingIssuesReferences[].number]
           + [(.body // "") | scan("(?i)(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?) #([0-9]+)") | .[0] | tonumber])
          | unique | map(tostring) | join(" ")')
fi
for i in $issues; do set_status "$i" deploying; done

git diff --name-only HEAD~1 HEAD > .factory/changed-files.txt 2>/dev/null || : > .factory/changed-files.txt
jq -n --arg url "$DEPLOY_URL" --arg commit "$GITHUB_SHA" --arg paths "${SMOKE_PATHS:-/}" \
  '{url: $url, commit: $commit, smoke_paths: ($paths | split(" ") | map(select(length > 0)))}' > .factory/deploy.json

{
  echo "pr=$pr"
  echo "issues=$issues"
} >> "$GITHUB_OUTPUT"
log "deploy of ${GITHUB_SHA:0:7} (PR #${pr:-none}) ships: ${issues:-no tickets}"
