# Claude Code Rules for this Project

## Language

- All project files (changelogs, comments, commit messages, documentation) must be in **English only**

## Git & Releases

- **NEVER push** to `main` or any branch without explicit permission in the current user message
- **NEVER commit** — prepare everything, then give the user the commit message as plain text; committing is the user's job
- Commit message style: `feat:` / `fix:` / `chore:` conventional commits
- **Commit message = one line, max 100 characters.** No body, no bullet points, no multi-paragraph explanation. If more context is needed, it belongs in the changelog file, not the commit message.

## Workflow per Commit

Every set of changes that will land in one commit follows this exact sequence:

1. **Check current git state first** — run `git status` and `git log --oneline -5` to see what is already committed, what is staged, and what the current version is. Never assume — always verify. Re-check again immediately before every `npm run bump` and every changelog edit: the user commits and stages batches themselves in the middle of a session, so a batch believed to be pending may already be committed by then.
2. **Make the code changes**
3. **Bump the version and write the changelog — automatically, without being asked and without asking permission.**
   As soon as the first change of a batch is made, run (once per batch):
   ```
   npm run bump <version> <slug>
   ```
4. **Write the changelog** — fill in `changelogs/<date>-<slug>.md` created by the bump script, and keep it updated as the batch grows
5. **Give the user the commit message as plain text** — do not run `git commit`

## Version Bump Rules

A "commit batch" = all changes that are not committed yet (uncommitted working tree) plus any unpushed local commits.

- **Bump exactly once per batch, automatically.** Never wait for the user to ask for a bump or a changelog; doing it is part of every change.
  `npm run bump <version> <slug>` is explicitly allowed by this file — run it without asking for permission.
- **Re-check git state before every bump and every changelog edit**: run `git log --oneline -5`, `git status --short` and `git diff --cached`.
  The user commits and stages batches themselves mid-session, so "my pending batch" may already be committed by the time the bump runs.
- **A committed changelog file is immutable.** Never edit or extend a `changelogs/*.md` file that is already committed —
  not even when the new change looks like "more of the same batch". Start a new batch instead: a new `npm run bump`
  (patch for fixes) and a NEW `changelogs/<date>-<new-slug>.md` file.
- **Staged changes are part of the current batch**: check `git diff --cached` too — the user stages work themselves,
  and it belongs to whatever batch is pending at that moment.
- **Detect "already bumped" before bumping**: run `git status`, `git log --oneline origin/main..HEAD` and `git diff HEAD -- package.json`.
  If `package.json` already has a changed version in the working tree, or unpushed commits exist, the batch is already bumped:
  do NOT run `npm run bump` again — only extend the existing `changelogs/<date>-<slug>.md` with the additional changes.
- **Pick the version yourself**: patch bump for fixes/small features, minor for larger features; slug = short kebab-case topic.
- **Never bump manually** — always use `npm run bump <version> <slug>`; it updates `package.json`, `package-lock.json`, and `launcher` atomically

## Linked Files

`scripts/install.sh` and `scripts/deb/postinst` contain heavily overlapping logic. **Always edit both in parallel** — never change one without checking and mirroring the change in the other.

## Commented-out Code

**Never delete commented-out lines** in any file — they are intentional notes left by the author. Only remove a comment if the user explicitly asks to remove it.

## GitHub Actions Versions

Always check actual latest versions via GitHub MCP (`mcp__github__get_latest_release`) before writing any workflow file. Do NOT use context7 or existing project files as version reference — they lag behind.
