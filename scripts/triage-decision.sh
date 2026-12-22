#!/usr/bin/env bash
# Apply the triage agent's verdict: labels, a readable report, and the next lane.
# Env: GH_TOKEN, GITHUB_REPOSITORY, NUMBER, RESULT, HUMAN_GATE (true|false)
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

if [[ -z "${RESULT:-}" ]]; then
  log "Triage produced no result."
  gh issue comment "$NUMBER" --repo "$GITHUB_REPOSITORY" \
    --body "Triage failed to produce a result ([run]($(run_url))). A human needs to look at this ticket."
  set_status "$NUMBER" needs-human
  exit 1
fi

decision=$(jq -r '.decision' <<<"$RESULT")
type=$(jq -r '.type' <<<"$RESULT")
priority=$(jq -r '.priority' <<<"$RESULT")
duplicate_of=$(jq -r '.duplicate_of // 0' <<<"$RESULT")

gh issue edit "$NUMBER" --repo "$GITHUB_REPOSITORY" --add-label "type:$type" --add-label "priority:$priority" >/dev/null

mkdir -p .factory
{
  echo "<!-- factory-triage -->"
  echo "### Triage"
  echo
  echo "**Type:** $type · **Priority:** $priority"
  echo
  jq -r '.summary' <<<"$RESULT"
  echo
  echo "**Acceptance criteria**"
  jq -r '.acceptance_criteria[] | "- [ ] " + .' <<<"$RESULT"
  echo
  echo "**Plan:** $(jq -r '.plan' <<<"$RESULT")"
  case "$decision" in
    needs_human)
      echo
      echo "**Needs a human before it can be built:**"
      jq -r '.questions[] | "- " + .' <<<"$RESULT"
      echo
      echo "_Answer here or edit the ticket, then add the \`status:ready\` label._"
      ;;
    duplicate)
      echo
      echo "**Duplicate of #$duplicate_of.** Closing this one; reopen it if it's different."
      ;;
  esac
} > .factory/triage-comment.md
gh issue comment "$NUMBER" --repo "$GITHUB_REPOSITORY" --body-file .factory/triage-comment.md >/dev/null

case "$decision" in
  ready)
    if [[ "${HUMAN_GATE:-false}" == "true" ]]; then
      log "Human gate is on: leaving #$NUMBER in Inbox."
    else
      set_status "$NUMBER" ready      # the dispatcher picks it up from here
    fi
    ;;
  duplicate)
    gh issue edit "$NUMBER" --repo "$GITHUB_REPOSITORY" --add-label duplicate >/dev/null
    set_status "$NUMBER" "done"
    gh issue close "$NUMBER" --repo "$GITHUB_REPOSITORY" --reason "not planned" >/dev/null
    ;;
  *)
    set_status "$NUMBER" needs-human
    ;;
esac
