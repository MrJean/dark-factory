#!/usr/bin/env bash
# Merge the factory defaults with the project's factory.yml and expose every setting
# as a step output (models.coder -> models_coder). With a role argument, also outputs
# that agent's JSON schema as `schema`.
#
# Usage: load-config.sh [role]
# Env:   CORE (path of the factory checkout, default .factory-core)
#        CONFIG_PATH (project config, default factory.yml), GITHUB_OUTPUT
set -euo pipefail

core="${CORE:-.factory-core}"
config="${CONFIG_PATH:-factory.yml}"
role="${1:-}"
out="${GITHUB_OUTPUT:-/dev/stdout}"

files=("$core/config/defaults.yml")
if [[ -f "$config" ]]; then
  files+=("$config")
else
  echo "::notice::No $config in this repository; using factory defaults."
fi

merged=$(yq -o=json eval-all '. as $item ireduce ({}; . * $item)' "${files[@]}")

# Flatten to key=value lines. Values must be single-line. (Not paths(scalars): that skips false.)
flat=$(jq -r '
  paths(type != "object" and type != "array") as $p
  | ($p | map(tostring) | join("_")) as $k
  | (getpath($p) | if . == null then "" else tostring end) as $v
  | if ($v | test("\n")) then error("Config value for \($k) must be one line") else "\($k)=\($v)" end
' <<<"$merged")

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  key="${line%%=*}"
  if [[ ! "$key" =~ ^[a-z0-9_]+$ ]]; then
    echo "Invalid config key: $key" >&2; exit 1
  fi
  echo "$line" >> "$out"
done <<<"$flat"

if [[ -n "$role" ]]; then
  schema="$core/agents/$role/schema.json"
  [[ -f "$schema" ]] || { echo "No schema for role $role" >&2; exit 1; }
  echo "schema=$(jq -c . "$schema")" >> "$out"
fi
