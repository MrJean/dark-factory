# CLAUDE.md

Rules for every agent (and human) working in this repository. The dark factory's triage,
coding, review, test and deploy agents all read this file. Keep it short and true.

## What this is

A Next.js site built by the dark factory (MrJean/dark-factory): tickets go in as GitHub issues,
agents build, review, test and deploy them. Factory settings for this project are in `factory.yml`.

## Stack

- Next.js (App Router) + TypeScript (strict) + React
- Unit tests: Vitest + Testing Library, next to the code as `*.test.ts(x)`
- Hosting: **GitHub Pages, as a static export** (`output: "export"` in `next.config.ts`)

## Commands

All must pass before a change is done:

```bash
npm run lint
npm run typecheck
npm test
npm run build      # writes the static site to ./out
```

## Hard constraints (static export)

The site is plain files. There is no server, so never add:

- API routes (`app/api/**`), Route Handlers that need a request, Server Actions, or middleware
- `cookies()`, `headers()`, `draftMode()`, ISR / `revalidate`, or `dynamic = "force-dynamic"`
- Dynamic routes without `generateStaticParams`
- `next/image` optimisation (it is set to `unoptimized`; keep it that way)

Other rules:

- The site is served under a base path (`/<repo-name>`) in production. Use `next/link` and
  `next/image` so the base path is added for you. Never hard-code absolute paths like `/about`
  in `<a href>`, CSS `url()` or fetch URLs.
- No secrets in the code. Everything in the bundle is public.
- Runtime data comes from public APIs called from the browser, or is baked in at build time.

## Conventions

- Pages in `app/`, shared components in `components/`, helpers in `lib/`.
- Server Components by default; `"use client"` only for state, effects or browser APIs.
- Accessible markup: semantic elements, one `<h1>` per page, labels on inputs, alt text on images.
- One ticket, one focused PR. Don't refactor unrelated code.
- New behaviour gets tests. Bug fixes get a test that fails without the fix.

## Agents must not

- Edit `.github/`, `factory.yml`, or commit `.factory/` / `.factory-core/` (scratch folders).
- Add dependencies without a clear need.
- Weaken lint rules, TypeScript strictness or tests to make a check pass.
