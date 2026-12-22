#!/usr/bin/env bash
# Put an issue on the shared Project board and set its Lane from its status:* label.
# Env: GH_TOKEN (classic PAT with the `project` scope), PROJECT_OWNER, PROJECT_NUMBER,
#      ISSUE_URL, STATUS (a status:* label or its lane part; empty means inbox)
set -euo pipefail

if [[ -z "${PROJECT_NUMBER:-}" ]]; then
  echo "No PROJECT_NUMBER set for this repository; skipping board sync."
  exit 0
fi

declare -A LANES=(
  [inbox]="Inbox" [ready]="Ready" [in-progress]="In progress" [in-review]="In review"
  [testing]="Testing" [deploying]="Deploying" [done]="Done" [needs-human]="Needs human"
)
STATUS="${STATUS#status:}"
lane="${LANES[${STATUS:-inbox}]:-}"
[[ -z "$lane" ]] && { echo "No lane for status '${STATUS}'."; exit 0; }

item_id=$(gh project item-add "$PROJECT_NUMBER" --owner "$PROJECT_OWNER" --url "$ISSUE_URL" --format json --jq '.id')
project_id=$(gh project view "$PROJECT_NUMBER" --owner "$PROJECT_OWNER" --format json --jq '.id')
fields=$(gh project field-list "$PROJECT_NUMBER" --owner "$PROJECT_OWNER" --format json --limit 50)
field_id=$(jq -r '.fields[] | select(.name == "Lane") | .id' <<<"$fields")
option_id=$(jq -r --arg lane "$lane" '.fields[] | select(.name == "Lane") | .options[] | select(.name == $lane) | .id' <<<"$fields")

if [[ -z "$field_id" || -z "$option_id" ]]; then
  echo "The board has no Lane field or no '$lane' option. Run setup/setup-board.sh." >&2
  exit 1
fi
gh project item-edit --id "$item_id" --project-id "$project_id" \
  --field-id "$field_id" --single-select-option-id "$option_id" >/dev/null
echo "$ISSUE_URL -> $lane"
