#!/usr/bin/env bash
# Configure git to commit as the factory App's bot user.
# Needs: GH_TOKEN, APP_SLUG. Writes bot_login to GITHUB_OUTPUT if set.
set -euo pipefail

bot_login="${APP_SLUG}[bot]"
bot_id=$(gh api "/users/${bot_login}" --jq '.id')
git config user.name "$bot_login"
git config user.email "${bot_id}+${bot_login}@users.noreply.github.com"
[[ -n "${GITHUB_OUTPUT:-}" ]] && echo "bot_login=$bot_login" >> "$GITHUB_OUTPUT"
echo "Committing as $bot_login"
