#!/usr/bin/env bash
# After a deploy: move healthy tickets to Done, or open an incident and a revert PR.
# The revert PR goes through review, testing and CI like any other change.
# Env: GH_TOKEN, GITHUB_REPOSITORY, GITHUB_SHA, APP_SLUG, RESULT, JOB_STATUS, PR, ISSUES,
#      DEPLOY_URL, DEFAULT_BRANCH
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

short="${GITHUB_SHA:0:7}"
if [[ "${JOB_STATUS:-success}" != "success" || -z "${RESULT:-}" ]]; then
  RESULT='{"healthy":false,"summary":"The deploy agent did not produce a result.","checks":[]}'
fi
healthy=$(jq -r '.healthy' <<<"$RESULT")

{
  jq -r '.summary' <<<"$RESULT"
  echo
  jq -r '.checks[] | "- \(if .ok then "✅" else "❌" end) \(.url)\(if .note then ": \(.note)" else "" end)"' <<<"$RESULT"
} > .factory/checks.md

if [[ "$healthy" == "true" ]]; then
  for i in ${ISSUES:-}; do
    { printf '<!-- factory-deploy -->\n### Deployed 🚀\n\nLive at %s (commit %s).\n\n' "$DEPLOY_URL" "$short"
      cat .factory/checks.md; } > .factory/done.md
    gh issue comment "$i" --repo "$GITHUB_REPOSITORY" --body-file .factory/done.md >/dev/null
    set_status "$i" "done"
  done
  log "deploy $short is healthy"
  exit 0
fi

# Broken: incident first, so a human is told even if the revert fails.
{
  echo "The deploy of commit $short (PR #${PR:-?}) failed its smoke test. The factory opened a revert pull request."
  echo
  cat .factory/checks.md
  echo
  echo "Run: $(run_url)"
} > .factory/incident.md
incident_url=$(gh issue create --repo "$GITHUB_REPOSITORY" --title "Incident: deploy $short is broken" \
  --body-file .factory/incident.md --label incident)
incident="${incident_url##*/}"
set_status "$incident" needs-human      # opened by the bot, so triage ignores it

APP_SLUG="$APP_SLUG" GITHUB_OUTPUT=/dev/null bash "$(dirname "$0")/lib/bot-identity.sh" >/dev/null
branch="factory/revert-$short"
git switch -q -c "$branch"
if git revert --no-edit HEAD && bash "$(dirname "$0")/lib/push.sh" "$branch"; then
  printf 'Reverts %s, whose deploy failed the smoke test. See #%s.\n' "$short" "$incident" > .factory/revert.md
  gh pr create --repo "$GITHUB_REPOSITORY" --base "$DEFAULT_BRANCH" --head "$branch" \
    --title "Revert $short: failed deploy smoke test" --body-file .factory/revert.md --label factory >/dev/null
else
  gh issue comment "$incident" --repo "$GITHUB_REPOSITORY" --body "The automatic revert failed (a conflict, or it touches files the factory may not push). Revert $short by hand." >/dev/null
fi

for i in ${ISSUES:-}; do
  gh issue comment "$i" --repo "$GITHUB_REPOSITORY" \
    --body "The deploy containing this ticket failed its smoke test and is being reverted. See #$incident." >/dev/null
  gh issue reopen "$i" --repo "$GITHUB_REPOSITORY" >/dev/null || true
  set_status "$i" needs-human
done
exit 1
