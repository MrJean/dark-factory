#!/usr/bin/env bash
# The recovery job: find tickets that stopped moving (a crashed run, a lost event) and restart
# the right agent, or hand them to a human after MAX_RETRIES attempts.
# Env: GH_TOKEN, GITHUB_REPOSITORY, STALE_MINUTES, MAX_RETRIES, ENTRY_WORKFLOW, DEFAULT_BRANCH,
#      NOW (optional, epoch seconds, for tests)
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

now="${NOW:-$(date +%s)}"
cutoff=$(( now - ${STALE_MINUTES:-60} * 60 ))

stale_issues() { # <label>
  gh issue list --repo "$GITHUB_REPOSITORY" --state open --label "$1" --limit 200 \
    --json number,updatedAt --jq ".[] | select((.updatedAt | fromdateiso8601) < $cutoff) | .number"
}

open_pr_for() { # <issue>
  gh pr list --repo "$GITHUB_REPOSITORY" --head "factory/issue-$1" --state open --json number --jq '.[0].number // empty'
}

status_of() { # <sha> <context>
  gh api "repos/$GITHUB_REPOSITORY/commits/$1/status" \
    --jq "[.statuses[] | select(.context == \"$2\")] | first | .state // \"missing\""
}

retry_or_give_up() { # <issue> <what to do, as words> ; returns 0 if a retry is allowed
  local issue="$1" retries
  retries=$(count_markers "$issue" factory-recovery)
  if (( retries >= ${MAX_RETRIES:-2} )); then
    gh issue comment "$issue" --repo "$GITHUB_REPOSITORY" \
      --body "<!-- factory-giveup -->The recovery job already restarted this ticket $retries times. A human needs to look at it." >/dev/null
    set_status "$issue" needs-human
    return 1
  fi
  gh issue comment "$issue" --repo "$GITHUB_REPOSITORY" \
    --body "<!-- factory-recovery --> No progress for ${STALE_MINUTES:-60} minutes: $2 (attempt $((retries + 1)) of ${MAX_RETRIES:-2})." >/dev/null
  return 0
}

# Stuck while coding: restart the coder on the ticket (it reuses the branch if one was pushed).
for issue in $(stale_issues status:in-progress); do
  pr=$(open_pr_for "$issue")
  if [[ -z "$pr" ]]; then
    retry_or_give_up "$issue" "restarting the coder" && dispatch_agent coder "$issue" build
  else
    # Work exists on a PR; re-review it and let the reviewer route it from there.
    retry_or_give_up "$issue" "re-reviewing PR #$pr" && dispatch_agent reviewer "$pr"
  fi
done

# Stuck in review or testing: look at the head commit's statuses to see which step stalled.
for issue in $(stale_issues status:in-review) $(stale_issues status:testing); do
  pr=$(open_pr_for "$issue")
  if [[ -z "$pr" ]]; then
    merged=$(gh pr list --repo "$GITHUB_REPOSITORY" --head "factory/issue-$issue" --state merged --json number --jq 'length')
    if (( merged > 0 )); then
      log "#$issue: PR merged, waiting for deploy"; continue
    fi
    retry_or_give_up "$issue" "no open PR found, restarting the coder" && dispatch_agent coder "$issue" build
    continue
  fi
  sha=$(pr_head_sha "$pr")
  review=$(status_of "$sha" agent-review)
  test=$(status_of "$sha" agent-test)
  case "$review/$test" in
    success/success)
      retry_or_give_up "$issue" "PR #$pr passed review and tests but did not merge (CI failing or a conflict?)" \
        && set_status "$issue" needs-human ;;
    success/failure)
      retry_or_give_up "$issue" "restarting the coder on the tester's findings" && dispatch_agent coder "$pr" fix-test ;;
    success/*)
      retry_or_give_up "$issue" "restarting the tester on PR #$pr" && dispatch_agent tester "$pr" ;;
    failure/*)
      retry_or_give_up "$issue" "restarting the coder on the reviewer's findings" && dispatch_agent coder "$pr" fix-review ;;
    *)
      retry_or_give_up "$issue" "restarting the reviewer on PR #$pr" && dispatch_agent reviewer "$pr" ;;
  esac
done
log "recovery pass done"
