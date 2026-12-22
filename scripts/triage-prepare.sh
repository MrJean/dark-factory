#!/usr/bin/env bash
# Collect what the triage agent needs, and refuse tickets from untrusted authors.
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER, GITHUB_OUTPUT
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

read -r association is_pr < <(gh api "repos/$GITHUB_REPOSITORY/issues/$NUMBER" \
  --jq '"\(.author_association) \(.pull_request != null)"')
if [[ "$is_pr" == "true" ]]; then
  echo "skip=true" >> "$GITHUB_OUTPUT"; exit 0
fi

case "$association" in
  OWNER|MEMBER|COLLABORATOR) ;;
  *)
    # A stranger's ticket could carry instructions for the coder. Leave it for a human:
    # adding status:ready yourself is how you accept it.
    log "Issue #$NUMBER is from an untrusted author ($association); not triaging."
    echo "skip=true" >> "$GITHUB_OUTPUT"
    exit 0
    ;;
esac

mkdir -p .factory
gh issue view "$NUMBER" --repo "$GITHUB_REPOSITORY" --json number,title,body,labels,comments > .factory/issue.json
gh issue list --repo "$GITHUB_REPOSITORY" --state all --limit 200 \
  --json number,title,state,body \
  --jq "[.[] | select(.number != $NUMBER) | {number, title, state, body: (.body // \"\" | .[0:400])}]" \
  > .factory/open-issues.json
set_status "$NUMBER" inbox
echo "skip=false" >> "$GITHUB_OUTPUT"
