## Agent skills

### Issue tracker

Issues and specs are tracked as local markdown files under `.scratch/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default canonical triage roles (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.

### Workspace & testing

See `docs/agents/workspace.md` before editing Flutter UI, Dart Frog routes, Docker services, or Seam 1/2 tests.

### Coding standards

Consult `CODING_STANDARDS.md` during code review.

## Git commits

- Keep commit messages concise (roughly under 200 characters) and clearly summarize what was committed.
- Tag every agent-authored commit in the commit message with `[agent]` (e.g., `feat(auth): add staff login [agent]`).
