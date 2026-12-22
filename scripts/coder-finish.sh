#!/usr/bin/env bash
# Commit and push the coder's work, open or update the pull request, or hand over to a human.
# The push itself wakes the reviewer (pull_request opened/synchronize).
# Env: GH_TOKEN, GITHUB_REPOSITORY, RESULT, MODE, BRANCH, ISSUE, PR, DEFAULT_BRANCH, JOB_STATUS
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

[[ -z "${RESULT:-}" ]] && RESULT='{}'
status=$(jq -r '.status // "failed"' <<<"$RESULT")

handoff() {
  local reason="$1"
  printf '<!-- factory-coder -->\n### Coder needs a human\n\n%s\n\n[Run log](%s)\n' "$reason" "$(run_url)" > .factory/handoff.md
  if [[ -n "${PR:-}" ]]; then
    gh pr comment "$PR" --repo "$GITHUB_REPOSITORY" --body-file .factory/handoff.md >/dev/null
    gh pr edit "$PR" --repo "$GITHUB_REPOSITORY" --add-label status:needs-human >/dev/null || true
  fi
  if [[ -n "${ISSUE:-}" ]]; then
    gh issue comment "$ISSUE" --repo "$GITHUB_REPOSITORY" --body-file .factory/handoff.md >/dev/null
    set_status "$ISSUE" needs-human
  fi
}

if [[ "${JOB_STATUS:-success}" != "success" ]]; then
  handoff "The coder run failed before it could finish (a crash, timeout or the turn limit)."
  exit 0
fi

if [[ "$status" != "done" ]]; then
  reason=$(jq -r '.blocked_reason // .summary // empty' <<<"$RESULT")
  handoff "${reason:-The coder did not return a result.}"
  exit 0
fi

# Agents may not change the factory or its configuration, whatever they did in the working tree.
git checkout HEAD -- .github 2>/dev/null || true
git clean -fdq -- .github
if git cat-file -e HEAD:factory.yml 2>/dev/null; then git checkout HEAD -- factory.yml; else rm -f factory.yml; fi

git add -A
git reset -q -- .factory .factory-core 2>/dev/null || true
if git diff --cached --quiet; then
  handoff "The coder finished without changing any files. Its summary: $(jq -r '.summary' <<<"$RESULT")"
  exit 0
fi

title=$(jq -r '.pr_title' <<<"$RESULT")
summary=$(jq -r '.summary' <<<"$RESULT")
git commit -q -m "$title" -m "${ISSUE:+Refs #$ISSUE}"
bash "$(dirname "$0")/lib/push.sh" "$BRANCH"

if [[ "$MODE" == "build" ]]; then
  existing=$(gh pr list --repo "$GITHUB_REPOSITORY" --head "$BRANCH" --state open --json number --jq '.[0].number // empty')
  if [[ -z "$existing" ]]; then
    printf 'Closes #%s\n\n%s\n\n---\n_Built by the dark factory. Review, tests and merge are automatic._\n' "$ISSUE" "$summary" > .factory/pr-body.md
    gh pr create --repo "$GITHUB_REPOSITORY" --base "$DEFAULT_BRANCH" --head "$BRANCH" \
      --title "$title" --body-file .factory/pr-body.md --label factory >/dev/null
    log "opened PR for $BRANCH"
  fi
else
  printf '<!-- factory-coder -->\n### Coder: findings addressed\n\n%s\n' "$summary" > .factory/pr-comment.md
  gh pr comment "$PR" --repo "$GITHUB_REPOSITORY" --body-file .factory/pr-comment.md >/dev/null
fi

[[ -n "${ISSUE:-}" ]] && set_status "$ISSUE" in-review
exit 0
