#!/usr/bin/env bash
# Shared helpers, sourced by the factory scripts.
# Needs GH_TOKEN (factory App token) and GITHUB_REPOSITORY.


# Lanes, in board order. Each issue carries exactly one status:<lane> label.
FACTORY_STATUSES=(inbox ready in-progress in-review testing deploying "done" needs-human)

log() { echo "[factory] $*" >&2; }

# set_status <issue> <status>: swap the issue's status:* label (wakes board-sync and the dispatcher).
set_status() {
  local issue="$1" status="$2" label args=()
  local valid=false s
  for s in "${FACTORY_STATUSES[@]}"; do [[ "$s" == "$status" ]] && valid=true; done
  $valid || { log "Unknown status: $status"; return 1; }

  while IFS= read -r label; do
    [[ -z "$label" || "$label" == "status:$status" ]] && continue
    args+=(--remove-label "$label")
  done < <(gh issue view "$issue" --repo "$GITHUB_REPOSITORY" --json labels \
             --jq '.labels[].name | select(startswith("status:"))')

  gh issue edit "$issue" --repo "$GITHUB_REPOSITORY" "${args[@]}" --add-label "status:$status" >/dev/null
  log "issue #$issue -> status:$status"
}

# dispatch_agent <agent> <number> [mode]: start another factory agent through the
# project's entry workflow. Uses the App token, so the new run really starts.
dispatch_agent() {
  local agent="$1" number="$2" mode="${3:-}"
  # Explicit return: callers use this in `if`/`&&`, where set -e does not apply.
  gh workflow run "${ENTRY_WORKFLOW:-dark-factory.yml}" --repo "$GITHUB_REPOSITORY" \
    --ref "${DEFAULT_BRANCH:-main}" -f agent="$agent" -f number="$number" -f mode="$mode" || return 1
  log "dispatched $agent #$number ${mode:+($mode)}"
}

# set_commit_status <sha> <context> <state> <description> [target_url]
set_commit_status() {
  local sha="$1" context="$2" state="$3" description="${4:0:139}" url="${5:-}"
  local args=(-f state="$state" -f context="$context" -f description="$description")
  [[ -n "$url" ]] && args+=(-f target_url="$url")
  gh api -X POST "repos/$GITHUB_REPOSITORY/statuses/$sha" "${args[@]}" >/dev/null
  log "status $context=$state on ${sha:0:7}"
}

# pr_head_sha <pr>
pr_head_sha() { gh pr view "$1" --repo "$GITHUB_REPOSITORY" --json headRefOid --jq '.headRefOid'; }

# issue_for_branch <branch>: prints the issue number for factory/issue-N branches.
issue_for_branch() {
  if [[ "$1" =~ ^factory/issue-([0-9]+) ]]; then echo "${BASH_REMATCH[1]}"; fi
}

# marker_comment_ids <pr-or-issue> <marker>: ids of comments containing "<!-- marker", oldest first.
# Uses the REST issue-comments API, which serves issues and pull requests alike.
marker_comment_ids() {
  gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$1/comments?per_page=100" \
    --jq ".[] | select(.body | contains(\"<!-- $2\")) | .id"
}

# count_markers <pr-or-issue> <marker>
count_markers() {
  local ids
  ids=$(marker_comment_ids "$1" "$2")
  if [[ -z "$ids" ]]; then echo 0; else wc -l <<<"$ids" | tr -d ' '; fi
}

# latest_marker_body <pr-or-issue> <marker>
latest_marker_body() {
  local id
  id=$(marker_comment_ids "$1" "$2" | tail -n 1)
  [[ -z "$id" ]] && return 0
  gh api "repos/$GITHUB_REPOSITORY/issues/comments/$id" --jq '.body'
}

run_url() { echo "${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/${GITHUB_RUN_ID:-0}"; }

# findings_markdown <json>: render a findings array as a markdown list, blocking first.
findings_markdown() {
  jq -r '
    (.findings // [])
    | sort_by(.severity != "blocking")
    | .[]
    | "- **\(.severity)**\(if .file then " `\(.file)\(if .line then ":\(.line)" else "" end)`" else "" end): \(.issue)"
      + (if .suggestion then "\n  - Suggested fix: \(.suggestion)" else "" end)
  ' <<<"$1"
}
