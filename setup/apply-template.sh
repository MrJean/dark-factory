#!/usr/bin/env bash
# Copy a project template into an application folder and wire up its package.json.
#
# Usage: setup/apply-template.sh <app-folder> [template]   (template default: nextjs-pages)
# Existing files are kept, except next.config.* which the template replaces (a backup is kept).
set -euo pipefail

APP="${1:?path to the application folder}"
TEMPLATE="${2:-nextjs-pages}"
SRC="$(cd "$(dirname "$0")/.." && pwd)/templates/$TEMPLATE"
[[ -d "$SRC" ]] || { echo "No template $TEMPLATE" >&2; exit 1; }
[[ -f "$APP/package.json" ]] || { echo "$APP has no package.json; create the app first." >&2; exit 1; }

copy() { # <relative path> [force]
  local rel="$1" force="${2:-}"
  mkdir -p "$APP/$(dirname "$rel")"
  if [[ -e "$APP/$rel" && -z "$force" ]]; then
    echo "  kept     $rel (already exists)"
  else
    cp "$SRC/$rel" "$APP/$rel"
    echo "  added    $rel"
  fi
}

echo "Applying template $TEMPLATE to $APP"
for old in next.config.js next.config.mjs next.config.ts; do
  [[ -f "$APP/$old" ]] || continue
  cmp -s "$APP/$old" "$SRC/next.config.ts" && continue        # already the template's
  bak="$APP/$old.bak"; [[ -e "$bak" ]] && bak="$APP/$old.$(date +%s).bak"
  mv "$APP/$old" "$bak"; echo "  backup   $old -> ${bak#"$APP"/}"
done
copy next.config.ts force
copy vitest.config.mts
copy factory.yml
copy CLAUDE.md force
copy .github/workflows/dark-factory.yml force
copy .github/workflows/ci.yml
copy .github/ISSUE_TEMPLATE/ticket.yml
copy .github/ISSUE_TEMPLATE/config.yml

touch "$APP/.gitignore"
if ! grep -q '^.factory/$' "$APP/.gitignore"; then
  { echo; cat "$SRC/gitignore.factory"; } >> "$APP/.gitignore"
  echo "  updated  .gitignore"
fi

node -e '
  const fs = require("fs");
  const path = process.argv[1] + "/package.json";
  const pkg = JSON.parse(fs.readFileSync(path, "utf8"));
  pkg.scripts = pkg.scripts || {};
  const add = { typecheck: "tsc --noEmit", test: "vitest run --passWithNoTests" };
  for (const [k, v] of Object.entries(add)) if (!pkg.scripts[k]) pkg.scripts[k] = v;
  if (!pkg.scripts.lint) pkg.scripts.lint = "eslint";
  fs.writeFileSync(path, JSON.stringify(pkg, null, 2) + "\n");
' "$APP"
echo "  updated  package.json scripts (lint, typecheck, test)"

cat <<'EOF'

Next, in the app folder:
  npm i -D @types/node@22 vitest @vitejs/plugin-react jsdom @testing-library/react @testing-library/dom
  npm run lint && npm run typecheck && npm test && npm run build
EOF
