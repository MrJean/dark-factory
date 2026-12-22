#!/usr/bin/env bash
# Connect an application repository to the dark factory. Safe to re-run.
#
# Usage:
#   setup/setup-project.sh <owner/repo> --app-id <id> --board <project-number> [--no-check-lock]
#
# Secrets are read from the environment when set (otherwise the commands are printed):
#   ANTHROPIC_API_KEY, FACTORY_APP_KEY_FILE (path to the App's .pem), PROJECT_PAT, NETLIFY_AUTH_TOKEN
#
# Needs: gh logged in as the repo owner, with the project scope (gh auth refresh -s project).
set -euo pipefail

REPO="${1:?owner/repo}"; shift
APP_ID="" BOARD="" CHECK_LOCK=true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-id) APP_ID="$2"; shift 2 ;;
    --board) BOARD="$2"; shift 2 ;;
    --no-check-lock) CHECK_LOCK=false; shift ;;
    *) echo "Unknown option $1" >&2; exit 1 ;;
  esac
done
[[ -n "$APP_ID" ]] || { echo "--app-id is required (the number on the App's settings page)" >&2; exit 1; }
OWNER="${REPO%%/*}"

echo "== Labels"
label() { gh label create "$1" --repo "$REPO" --color "$2" --description "$3" --force >/dev/null; echo "  $1"; }
label "status:inbox"       "ededed" "Lane: new, waiting for triage"
label "status:ready"       "0e8a16" "Lane: triaged; the dispatcher will start it"
label "status:in-progress" "fbca04" "Lane: the coder is working on it"
label "status:in-review"   "1d76db" "Lane: PR open, review loop running"
label "status:testing"     "0052cc" "Lane: approved, the tester is verifying it"
label "status:deploying"   "5319e7" "Lane: merged, being deployed"
label "status:done"        "0b6e0b" "Lane: live"
label "status:needs-human" "d93f0b" "Lane: an agent got stuck"
label "factory"            "000000" "Opened by the dark factory"
label "incident"           "b60205" "A deploy broke the site"
label "duplicate"          "cfd3d7" "Duplicate of another ticket"
for t in feature bug chore docs; do label "type:$t" "c5def5" "Type: $t"; done
label "priority:p1" "b60205" "Broken or blocking"
label "priority:p2" "fbca04" "Normal"
label "priority:p3" "c2e0c6" "Nice to have"

echo "== Variables"
gh variable set FACTORY_APP_ID --repo "$REPO" --body "$APP_ID"
if [[ -n "$BOARD" ]]; then
  gh variable set PROJECT_NUMBER --repo "$REPO" --body "$BOARD"
  gh project link "$BOARD" --owner "$OWNER" --repo "$REPO" >/dev/null 2>&1 || true
  echo "  linked to board #$BOARD"
fi

echo "== Secrets"
missing=()
if [[ -n "${ANTHROPIC_API_KEY:-}" ]]; then gh secret set ANTHROPIC_API_KEY --repo "$REPO" --body "$ANTHROPIC_API_KEY"; else missing+=("gh secret set ANTHROPIC_API_KEY --repo $REPO"); fi
if [[ -n "${FACTORY_APP_KEY_FILE:-}" ]]; then gh secret set FACTORY_APP_PRIVATE_KEY --repo "$REPO" < "$FACTORY_APP_KEY_FILE"; else missing+=("gh secret set FACTORY_APP_PRIVATE_KEY --repo $REPO < path/to/app.private-key.pem"); fi
if [[ -n "${PROJECT_PAT:-}" ]]; then gh secret set PROJECT_PAT --repo "$REPO" --body "$PROJECT_PAT"; else missing+=("gh secret set PROJECT_PAT --repo $REPO      # classic PAT: project, read:org, read:discussion"); fi
if [[ -n "${NETLIFY_AUTH_TOKEN:-}" ]]; then gh secret set NETLIFY_AUTH_TOKEN --repo "$REPO" --body "$NETLIFY_AUTH_TOKEN"; fi

echo "== Repository settings"
gh repo edit "$REPO" --enable-auto-merge --enable-squash-merge --delete-branch-on-merge >/dev/null
gh api -X POST "repos/$REPO/pages" -f build_type=workflow >/dev/null 2>&1 \
  || gh api -X PUT "repos/$REPO/pages" -f build_type=workflow >/dev/null 2>&1 \
  || echo "  (could not switch Pages to GitHub Actions; do it in Settings > Pages)"
echo "  auto-merge on, squash merges, Pages built by Actions"

echo "== Protect main"
# Required checks: ci (from GitHub Actions) and the factory's agent-review / agent-test.
# With the lock on, only the factory App can report agent-review and agent-test.
if $CHECK_LOCK; then
  checks=$(jq -n --argjson app "$APP_ID" '[
    {context: "ci", integration_id: 15368},
    {context: "agent-review", integration_id: $app},
    {context: "agent-test", integration_id: $app}]')
else
  checks='[{"context":"ci"},{"context":"agent-review"},{"context":"agent-test"}]'
fi
ruleset=$(jq -n --argjson checks "$checks" '{
  name: "dark-factory-main",
  target: "branch",
  enforcement: "active",
  conditions: { ref_name: { include: ["~DEFAULT_BRANCH"], exclude: [] } },
  bypass_actors: [ { actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "always" } ],
  rules: [
    { type: "deletion" },
    { type: "non_fast_forward" },
    { type: "pull_request", parameters: {
        required_approving_review_count: 0, dismiss_stale_reviews_on_push: false,
        require_code_owner_review: false, require_last_push_approval: false,
        required_review_thread_resolution: false } },
    { type: "required_status_checks", parameters: {
        strict_required_status_checks_policy: false, required_status_checks: $checks } }
  ] }')
existing=$(gh api "repos/$REPO/rulesets" --jq '.[] | select(.name == "dark-factory-main") | .id' 2>/dev/null || true)
if [[ -n "$existing" ]]; then
  gh api -X PUT "repos/$REPO/rulesets/$existing" --input - <<<"$ruleset" >/dev/null
else
  gh api -X POST "repos/$REPO/rulesets" --input - <<<"$ruleset" >/dev/null
fi
echo "  ruleset dark-factory-main active (repo admins can bypass in an emergency)"

echo
echo "Done: $REPO is connected to the dark factory."
if (( ${#missing[@]} )); then
  echo "Still to set:"
  printf '  %s\n' "${missing[@]}"
fi
