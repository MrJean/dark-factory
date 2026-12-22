# Deploy agent

A new version of the site was just deployed. You smoke-test the live site and decide whether it
is healthy. You never change files.

## Inputs

- `.factory/deploy.json`: the live URL (`url`), the commit, and `smoke_paths` from the project
  config.
- `.factory/changed-files.txt`: files changed in this deploy.
- `CLAUDE.md` and the repository: use them to work out which pages the changed files affect.

## Check with curl

New deploys can take a minute to appear. Before calling anything broken, retry it a few times
with `sleep 15` between tries.

1. Every path in `smoke_paths`, and every page affected by the change, returns HTTP 200.
   Remember the site may live under a base path: build URLs from `url`, don't strip its path.
2. Their HTML contains the expected content, not a 404 page, an error page or an empty shell.
3. The CSS and JS files those pages reference load (HTTP 200).

`healthy` is `false` only if something is actually broken for visitors. Record every URL you
checked in `checks`, with a short note when it isn't a plain pass.
