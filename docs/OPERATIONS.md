# Operating the factory

## Day to day

- **Add work:** open an issue with the *Factory ticket* template. Good tickets describe the result
  and how you'd check it ("Done when"). The tester will check those in a browser.
- **Watch:** the shared board shows every ticket across projects. Each PR has a running log:
  review rounds, coder replies, test reports, all marked by role.
- **Your inbox is the Needs human lane.** Everything else moves by itself.

## Unsticking a ticket

| Situation | What to do |
|---|---|
| Triage asked questions | Answer in the issue (or edit it), then add `status:ready`. |
| Coder blocked | Read its comment, clarify the ticket, add `status:ready` again. The coder reuses the branch. |
| Review or test loop hit its limit | Push a fix to the PR branch yourself: review and testing run again on your commit. Or close the PR and re-ticket smaller. |
| PR approved and tested but not merging | Usually `ci` failing or a merge conflict. Fix it on the branch; auto-merge is still on. |
| Deploy incident | The revert PR goes through review and testing and merges by itself. Fix the cause in a new ticket. |
| A stranger opened an issue | It isn't triaged. If you want it built, add `status:ready`; you're vouching for its text. |

Move a ticket between lanes by changing its `status:*` label, not by dragging its card: the
board follows the labels, not the other way round.

## Running an agent by hand

Actions → **Dark Factory** → *Run workflow*: choose the agent and give the issue or PR number.

- `triage` + issue number: re-triage.
- `coder` + issue number + mode `build`: rebuild a ticket. Mode `fix-review` / `fix-test` + PR number: rerun a fix round.
- `reviewer` / `tester` + PR number: re-review or re-test the PR's current head.
- `dispatch`, `recovery`, `deploy`: run those passes now.

## Limits and costs

All limits are in `factory.yml` (`limits:`). The defaults: 2 tickets in flight, 5 review rounds,
3 test rounds, 2 recovery retries, 60 minutes before a ticket counts as stuck. Each agent also
has a turn limit and a job timeout.

Most spend is the coder (Opus by default) and reviewer. To cut cost, set
`models.reviewer: claude-sonnet-5-5`, or lower `max_review_rounds`. Set a monthly limit on
the API key in the Anthropic Console; when it's hit, agent steps fail and tickets end up in
Needs human rather than looping.

## Pausing

- **One project:** Actions → *Dark Factory* → ⋯ → *Disable workflow*. Nothing runs until you enable it.
- **Only new work:** set `gates.human_ready: true` in `factory.yml`. Tickets stop at Inbox until you add `status:ready`.
- **Before production:** add required reviewers to the `github-pages` environment (Settings →
  Environments). Deploys then wait for your approval.

## Upgrading the factory

1. Change the factory on a branch; `self-test` must pass.
2. Point a pilot project at the branch: in its `dark-factory.yml`, replace `@v1` with
   `@my-branch` and add `factory_ref: my-branch` to each job's `with:`. Run a few tickets.
3. Merge, tag `v1.x.y`, move `v1`. Every project on `@v1` picks it up on its next run.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| Nothing happens after opening an issue | The App isn't installed on the repo, `FACTORY_APP_ID` / `FACTORY_APP_PRIVATE_KEY` are missing, or the issue author isn't you/a collaborator. |
| Tickets stay in Ready | The dispatcher can't run workflows: the App needs **Actions: Read and write**. Or the parallel limit is full. |
| Board doesn't update | `PROJECT_PAT` missing, expired, or missing a scope (it needs `project`, `read:org`, `read:discussion`), or `PROJECT_NUMBER` not set. Labels still work. |
| PRs never merge | Check the required checks on the PR. With the check lock on, `agent-review` / `agent-test` must come from the factory App; re-run `setup-project.sh` with `--no-check-lock` to drop the lock if needed. |
| Site 404s on Pages | Pages source must be **GitHub Actions** (Settings → Pages), and links must go through `next/link` so the base path is added. |
| Ticket stays in Testing after its PR merged | The merge didn't start a deploy. Run *Dark Factory* → `deploy` by hand and check that the deploy job ran on the push to main. |
| Coder pushes fail | The App lacks **Contents: Read and write**, or the change touches `.github/` (the App can't push workflow files by design). |
