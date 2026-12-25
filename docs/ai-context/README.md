# Single Scene: AI Context Knowledge Base

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

Single Scene is a planned mobile video editor and colour-grading app in Flutter. The code is still the Flutter template; the plan is approved and work is starting.

**Knowledge base baseline:** `no-git`, 2026-12-25

## Start here

1. [PROJECT_CONTEXT.md](PROJECT_CONTEXT.md): requirements and stack.
2. [CURRENT_STATE.md](CURRENT_STATE.md): where work stopped and what is next.
3. [Implementation plan](../IMPLEMENTATION_PLAN.md) and [feature tasks](../FEATURE_TASKS.md).

## Documents

| Document | Read when |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Designing or changing components |
| [DIRECTORY_STRUCTURE.md](DIRECTORY_STRUCTURE.md) | Deciding where something belongs |
| [CODEBASE_MAP.md](CODEBASE_MAP.md) | Locating code |
| [DEVELOPMENT_GUIDELINES.md](DEVELOPMENT_GUIDELINES.md) | Before writing code |
| [TESTING_GUIDE.md](TESTING_GUIDE.md) | Writing or running tests |
| [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) | Checking what exists |
| [DOMAIN_GLOSSARY.md](DOMAIN_GLOSSARY.md) | Meeting an unfamiliar term |
| [decisions/README.md](decisions/README.md) | Before changing an architectural choice |

API and data-model documents are omitted because neither exists yet. Add them with Phase 1.

## Rules for AI agents

- Source code is the final authority. Fix or flag documents that disagree with it.
- Labels: `[Verified]`, `[Inferred]`, `[Unknown]`, `[Not investigated]`.
- Do not describe planned parts as existing.
- Never write secrets into these documents.

## Coverage

- **In depth:** `lib/`, `test/`, Android build files and manifest.
- **Skimmed:** `ios/`.
- **Not investigated:** `macos/`, `linux/`, `windows/`, `web/`.

## Maintenance log

| Date | Mode | Summary |
|---|---|---|
| 2026-12-25 | init | Created the knowledge base, plan, feature tasks and four ADRs |
