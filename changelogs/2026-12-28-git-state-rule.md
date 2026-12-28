# Changelog — agent rules: git-state recheck before bump/changelog

## [1.8.8] - 2026-12-28

### Changed

- `.claude/CLAUDE.md` rules tightened after this session's mistakes:
  - the git-state check is no longer only step 1 of a batch — it must be re-run immediately before **every** `npm run bump` and **every** changelog edit, because the user commits and stages batches themselves mid-session;
  - **a committed changelog file is immutable** — never edit or extend a `changelogs/*.md` that is already committed, even when the new change looks like more of the same batch; start a new batch (new bump, new file) instead;
  - staged changes (`git diff --cached`) are explicitly part of the current batch and must be checked too.
- The same discipline ships to the default `claude-defaults/CLAUDE.md` (user-level standing rules in the image), generalized beyond this repo's bump flow: in ANY project, verify the working tree (`git status --short`, `git log --oneline -5`) immediately before proposing a commit. A clean tree means nothing to commit — no proposal and no "nothing to commit" message at all — no matter how long ago the changes appeared in the dialogue; the message must be based on the current diff. Plus a general answering rule: facts only, no filler and no reporting of non-events.
- Also shipped: "search before you don't know" — never claim something is missing or lives in an unavailable project without first searching the whole mounted workspace (mounts, siblings, monorepo packages), then docs/upstream/Context7/web, and only then reporting the exact blocker with the search trail.
