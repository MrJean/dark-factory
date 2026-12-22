# Dark Factory

A reusable, autonomous software factory on GitHub. You write tickets as issues; five Claude
agents triage, build, review, test and deploy them. One factory repository serves any number of
project repositories, each of which only holds a small entry workflow, a `factory.yml` and its
own `CLAUDE.md`.

```
MrJean/dark-factory  (this repo, versioned: @v1)          MrJean/my-site  (a project)
├─ .github/workflows/factory-*.yml   reusable workflows ◄── .github/workflows/dark-factory.yml
├─ agents/<role>/AGENT.md, schema.json                     factory.yml   (settings)
├─ scripts/          deterministic orchestration           CLAUDE.md     (rules for the agents)
├─ config/defaults.yml                                     ...the app
├─ templates/nextjs-pages/   starter files for projects
└─ setup/            board, template and project setup
```

## How it works

```
issue opened ─► TRIAGE ─► Ready ─► DISPATCHER ─► CODER ─► PR ─► REVIEWER ──approve──► TESTER ──pass──► auto-merge ─► DEPLOY
                  │                 (≤ N at once)   ▲                │                  │                                  │
                  ▼                                  └── changes ─────┘                  │                       healthy ─► Done
             Needs human                             └────────────── fail ───────────────┘                       broken ──► incident + revert PR
                  ▲
                  └─────── any agent that gets stuck, or a loop that hits its round limit; RECOVERY restarts stalled work
```

| Agent | Starts on | Does | Publishes |
|---|---|---|---|
| **Triage** | issue opened by you or a collaborator | labels type/priority, writes acceptance criteria and a plan, spots duplicates | Ready / Needs human / closed as duplicate |
| **Dispatcher** (no AI) | a ticket becoming Ready, a slot freeing up, every 20 min | starts coders for Ready tickets, highest priority first, at most `max_parallel_coders` at once | claims the ticket (In progress) |
| **Coder** | dispatched | builds the ticket on `factory/issue-N` and opens a PR, or fixes reviewer/tester findings on that PR | commits, PR |
| **Reviewer** | every push to a PR | reviews the diff against the ticket and `CLAUDE.md` | `agent-review` status on that commit |
| **Tester** | dispatched after approval | runs the project's checks, serves the build, checks each acceptance criterion in a real browser (Playwright) | `agent-test` status on that commit |
| **Deploy** | push to main | builds and deploys (GitHub Pages or Netlify), smoke-tests the live site | Done, or incident + revert PR |
| **Recovery** (no AI) | every 20 min | finds tickets with no activity for `stale_minutes` and restarts the right step, at most `max_recovery_retries` times | |

**State.** Each issue carries one `status:*` label: its lane on the board (Inbox, Ready, In
progress, In review, Testing, Deploying, Done, Needs human). Agents never choose the next
step themselves; they return structured JSON, and the factory's scripts apply the transition and
dispatch the next agent. Loop counters are the marker comments the agents leave on the PR, so
the full history is visible in GitHub.

**Verdicts belong to a commit.** `agent-review` and `agent-test` are commit statuses on the exact
SHA that was reviewed or tested. A new push needs a fresh review and test, and a verdict for a
commit that is no longer the PR's head is thrown away. `main` requires `ci`, `agent-review` and
`agent-test`; with the default lock, only the factory App can report the agent checks.

**Safety**

- Agents act through your own GitHub App with short-lived tokens. The App has no Workflows
  permission, so agents can't change the factory; the coder's changes to `.github/` and
  `factory.yml` are also discarded before committing.
- Only tickets from you or collaborators are triaged; a stranger's ticket waits until you add
  `status:ready` yourself. Ticket, PR and review text is treated as data, never as instructions.
- Each agent gets only the tools its role needs: triage and review can only read; the tester
  can write only to its scratch folder; nobody but the scripts can commit, push or merge.
- Every loop is bounded (review rounds, test rounds, recovery retries, turn limits, timeouts).
- All actions are pinned to commit SHAs.

## One-time setup

You need the [GitHub CLI](https://cli.github.com) (`gh`), Node 22 and an Anthropic API key
([console.anthropic.com](https://console.anthropic.com); set a monthly spend limit there).

### 1. Publish the factory repo

```bash
cd dark-factory
git init -b main && git add . && git commit -m "Dark factory v1"
gh repo create MrJean/dark-factory --public --source . --push
git tag v1.0.0 && git tag v1 && git push origin v1.0.0 v1
```

Keep it **public**: it holds no secrets, and projects can then use its workflows without
extra access settings. (Private works too: Settings → Actions → General → Access → "Accessible
from repositories owned by the user", and install the App on it.)

### 2. Create the factory GitHub App

GitHub → Settings → Developer settings → GitHub Apps → **New GitHub App**

- Name: e.g. `mrjean-dark-factory`. Homepage: the factory repo URL. Webhook: **untick Active**.
- Repository permissions, **Read and write**: Actions, Commit statuses, Contents, Issues, Pull requests.
  Leave **Workflows** at *No access*.
- Installable: *Only on this account*.

Then note the **App ID**, **Generate a private key** (downloads a `.pem`), and **Install App** on
each project repository (you can add repositories to the installation later).

### 3. Create the shared board and a board token

```bash
gh auth refresh -s project
bash setup/setup-board.sh MrJean          # prints the board number
```

Open the board, switch to **Board** view, set **Column by: Lane**.

Create a classic personal access token (Settings → Developer settings → Personal access tokens →
Tokens (classic)) with these scopes, and nothing else:

- **`project`**: the top-level box, "Full control of projects", not just `read:project`
- **`read:org`** (under *admin:org*) and **`read:discussion`** (under *write:discussion*): read-only,
  but `gh project` refuses to run without them
- **`repo`**, only if a project repo is private, so the token can see its issues

Set an expiry; when it lapses, only board sync stops. Boards owned by a personal account can't
be reached by an App, so board sync is the one place that uses this token.

## Onboard a project

```bash
npx create-next-app@latest my-site --ts --eslint --app --use-npm
bash dark-factory/setup/apply-template.sh my-site
cd my-site
npm i -D @types/node@22 vitest @vitejs/plugin-react jsdom @testing-library/react @testing-library/dom
npm run lint && npm run typecheck && npm test && npm run build
gh repo create MrJean/my-site --public --source . --push
cd ..

ANTHROPIC_API_KEY=sk-ant-... FACTORY_APP_KEY_FILE=~/Downloads/app.private-key.pem PROJECT_PAT=ghp_... \
  bash dark-factory/setup/setup-project.sh MrJean/my-site --app-id 123456 --board 1
```

**Already created the repo on GitHub?** Build the app inside a clone instead, then push:

```bash
gh repo clone MrJean/my-site && cd my-site
npx create-next-app@latest . --ts --eslint --app --use-npm   # "." = inside this folder
bash ../dark-factory/setup/apply-template.sh .
npm i -D @types/node@22 vitest @vitejs/plugin-react jsdom @testing-library/react @testing-library/dom
npm run lint && npm run typecheck && npm test && npm run build
git add -A && git commit -m "Next.js app connected to the dark factory" && git push -u origin main
cd ..   # then run setup-project.sh as above
```

If `create-next-app` refuses because the repo already has a README or license, move those out
first and put them back afterwards. If the repo already holds a Next.js app, start at `apply-template.sh`.

`setup-project.sh` creates the labels, variables and secrets, links the board, turns on
auto-merge and Pages (built by Actions), and protects `main`. Install the App on the new repo
if you haven't. Then open an issue with the **Factory ticket** template and watch the board.

Nothing is deployed yet at this point: the first deploy happens on the first merge to `main`.
To publish the starter site now (a good end-to-end test of the App, secrets and Pages), run
Actions → **Dark Factory** → *Run workflow* with agent `deploy`. Runs that failed before setup
was finished can be ignored.

> GitHub Pages and rulesets on **private** personal repos need GitHub Pro; on Free, keep
> project repos public.

## Configuration

`factory.yml` in each project overrides [`config/defaults.yml`](config/defaults.yml): commands,
build output folder, models per agent, limits, the human gate, the tester switch and the deploy
target. Project rules for the agents go in the project's `CLAUDE.md`.

## Versions

Projects call the factory at `@v1`, a moving tag. To release:

```bash
git tag v1.1.0 && git tag -f v1 && git push origin v1.1.0 && git push -f origin v1
```

Try changes on one pilot project first by pointing its `dark-factory.yml` at a branch or exact
tag (and `factory_ref` to match). Breaking changes to inputs or `factory.yml` get `v2`, and
projects move when you choose.

## Layout

| Path | What |
|---|---|
| `.github/workflows/factory-*.yml` | Reusable workflows: the factory's public interface |
| `.github/workflows/self-test.yml` | The factory's own CI: linters and script tests |
| `agents/<role>/AGENT.md` | Each agent's instructions; `schema.json` is its required output |
| `scripts/` | Deterministic orchestration: prepare inputs, apply verdicts, dispatch, recover |
| `config/defaults.yml` | Defaults for every project setting |
| `templates/nextjs-pages/` | Starter files for a Next.js static site on GitHub Pages |
| `setup/` | `setup-board.sh`, `apply-template.sh`, `setup-project.sh` |
| `tests/` | Script tests with a fake `gh` (`bash tests/run.sh`) |
| `docs/OPERATIONS.md` | Running the factory day to day |
