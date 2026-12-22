#!/usr/bin/env bash
# After a deploy: move healthy tickets to Done, or open an incident and a revert PR.
# The revert PR goes through review, testing and CI like any other change.
# Env: GH_TOKEN, GITHUB_REPOSITORY, GITHUB_SHA, APP_SLUG, RESULT, JOB_STATUS, PR, ISSUES,
#      DEPLOY_URL, DEFAULT_BRANCH
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
mkdir -p .factory

short="${GITHUB_SHA:0:7}"

# The smoke test itself didn't run (tooling error, API limit, timeout). That says nothing about
# the site, so never roll back on it: report, keep the tickets moving, and fail this job.
if [[ "${JOB_STATUS:-success}" != "success" || -z "${RESULT:-}" ]]; then
  for i in ${ISSUES:-}; do
    printf '<!-- factory-deploy -->\n### Deployed, but not verified ⚠️\n\nThe site was deployed to %s (commit %s), but the deploy agent could not run its smoke test ([run](%s)). Please check the site yourself.\n' \
      "$DEPLOY_URL" "$short" "$(run_url)" > .factory/unverified.md
    gh issue comment "$i" --repo "$GITHUB_REPOSITORY" --body-file .factory/unverified.md >/dev/null
    set_status "$i" "done"
  done
  log "deploy $short is live but unverified: the smoke test did not run"
  exit 1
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

for i in ${ISSUES:-}; do
  # Not reopened: a reopen re-triggers triage, which would queue the ticket for a rebuild.
  gh issue comment "$i" --repo "$GITHUB_REPOSITORY" \
    --body "The deploy containing this ticket failed its smoke test and is being reverted. See #$incident. Reopen this issue to have the factory build it again." >/dev/null
  set_status "$i" needs-human
done
# Revert last, and never let a git failure stop the run: the incident and tickets are already updated.
revert() {
  APP_SLUG="$APP_SLUG" GITHUB_OUTPUT=/dev/null bash "$(dirname "$0")/lib/bot-identity.sh" >/dev/null || return 1
  local branch="factory/revert-$short"
  git switch -q -c "$branch" || return 1
  git revert --no-edit HEAD || return 1
  bash "$(dirname "$0")/lib/push.sh" "$branch" || return 1
  printf 'Reverts %s, whose deploy failed the smoke test. See #%s.\n' "$short" "$incident" > .factory/revert.md
  gh pr create --repo "$GITHUB_REPOSITORY" --base "$DEFAULT_BRANCH" --head "$branch" \
    --title "Revert $short: failed deploy smoke test" --body-file .factory/revert.md --label factory >/dev/null
}
if ! revert; then
  gh issue comment "$incident" --repo "$GITHUB_REPOSITORY" --body "The automatic revert failed (a conflict, or it touches files the factory may not push). Revert $short by hand." >/dev/null
fi
exit 1
