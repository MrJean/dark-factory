#!/usr/bin/env bash
# The dispatcher: start coders for Ready tickets, highest priority first, while keeping at most
# MAX_PARALLEL tickets in progress / in review / testing. Safe to run any number of times.
# Env: GH_TOKEN, GITHUB_REPOSITORY, MAX_PARALLEL, ENTRY_WORKFLOW, DEFAULT_BRANCH
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

count_label() {
  gh issue list --repo "$GITHUB_REPOSITORY" --state open --label "$1" --limit 200 --json number --jq 'length'
}

wip=0
for s in in-progress in-review testing; do
  n=$(count_label "status:$s")
  wip=$((wip + ${n:-0}))
done
slots=$(( ${MAX_PARALLEL:-2} - wip ))
log "work in progress: $wip, limit: ${MAX_PARALLEL:-2}, free slots: $slots"
(( slots > 0 )) || exit 0

# Ready tickets: p1 before p2 before p3 before unlabelled, oldest first within a priority.
mapfile -t queue < <(
  gh issue list --repo "$GITHUB_REPOSITORY" --state open --label status:ready --limit 200 \
    --json number,createdAt,labels \
    --jq '
      map({number, createdAt,
           p: ([.labels[].name | select(startswith("priority:")) | ltrimstr("priority:p") | tonumber] | min // 9)})
      | sort_by(.p, .createdAt) | .[].number'
)
log "ready queue: ${queue[*]:-(empty)}"

for issue in "${queue[@]:0:$slots}"; do
  # Claim before dispatching, so a second dispatcher run can't start the same ticket.
  set_status "$issue" in-progress
  if ! dispatch_agent coder "$issue" build; then
    # Not back to Ready: that would wake the dispatcher again and could loop.
    log "dispatch failed for #$issue"
    gh issue comment "$issue" --repo "$GITHUB_REPOSITORY" \
      --body "The dispatcher could not start the coder ([run]($(run_url))). Check that the factory App has the Actions: write permission, then add \`status:ready\` again." >/dev/null || true
    set_status "$issue" needs-human
  fi
done
