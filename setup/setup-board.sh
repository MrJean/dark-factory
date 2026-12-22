#!/usr/bin/env bash
# Create the shared "Dark Factory" Project board (once per account) with its Lane field.
# All factory projects put their tickets on this one board.
#
# Usage: setup/setup-board.sh <owner>
# Needs: gh logged in with the project scope (gh auth refresh -s project)
set -euo pipefail

OWNER="${1:?owner (your GitHub user name)}"
TITLE="Dark Factory"
LANES="Inbox,Ready,In progress,In review,Testing,Deploying,Done,Needs human"

number=$(gh project list --owner "$OWNER" --format json --limit 100 \
  --jq ".projects[] | select(.title == \"$TITLE\") | .number" | head -n 1)

if [[ -z "$number" ]]; then
  number=$(gh project create --owner "$OWNER" --title "$TITLE" --format json --jq '.number')
  echo "Created project #$number"
else
  echo "Found existing project #$number"
fi

has_lane=$(gh project field-list "$number" --owner "$OWNER" --format json --limit 50 \
  --jq '[.fields[] | select(.name == "Lane")] | length')
if [[ "$has_lane" == "0" ]]; then
  gh project field-create "$number" --owner "$OWNER" --name "Lane" \
    --data-type SINGLE_SELECT --single-select-options "$LANES" >/dev/null
  echo "Added the Lane field"
fi

cat <<EOF

Board ready: https://github.com/users/$OWNER/projects/$number
Open it, switch the view to Board, and set "Column by" to Lane.
Use this number for every project:  --board $number
EOF
