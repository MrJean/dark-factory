#!/usr/bin/env bash
# Push HEAD to a branch with the App token, without relying on credentials in .git/config
# (the Claude action removes them when bots are allowed).
# Usage: push.sh <branch> [extra git push args...]   Needs: GH_TOKEN, GITHUB_REPOSITORY
set -euo pipefail

branch="$1"; shift
url="https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
git push "$@" "$url" "HEAD:refs/heads/$branch"
