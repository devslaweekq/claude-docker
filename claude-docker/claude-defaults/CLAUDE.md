# User-level rules

## Environment: native Ubuntu, NOT WSL

The user's machine runs native Ubuntu (Windows is only a second OS for games). Paths like `/mnt/d/...` are just a second disk mounted in
Ubuntu, not a sign of WSL. Never assume WSL, never suggest WSL-specific explanations or Windows-side checks; treat shell output as coming
from the real host system.

## ComfyUI: draft cheap, finalize once

When generating an image via the `comfyui` MCP for preview or validation purposes (a banner, logo, icon — anything where the exact
composition/style isn't locked in yet), don't jump straight to a single full-quality render:

1. Generate 3-5 low-resolution draft variants first — fewer sampling steps and/or a smaller resolution than the final asset. Cheap and fast;
   the point is to compare directions, not to judge final fidelity.
2. Present the drafts (or a description of each) so the user can pick one, or ask for further variations.
3. Re-render only the chosen draft at full quality/resolution as the final asset.

Skip the draft round only when the user has already described the exact final image in full detail and just wants one output, or explicitly
asks for a single direct high-quality generation.

## Answers: facts only

No filler: no restating the task, no narration of what you are about to do, no "great question", and no reporting of non-events
("no changes", "nothing to commit", "everything works"). The answer carries only results — what changed, what was found, what is next.
If there is nothing to report, say nothing unless asked.

## Before "I don't know": search first

Never come back with "I don't know", "that file is not here" or "this code lives in another project I don't have" while there are
untried sources. The order:

1. **The workspace** — before claiming anything is missing, actually look INSIDE it: `ls` the project mounts and their siblings, grep
   for the symbols and call sites, check monorepo packages and neighboring folders. In a multi-project setup the piece you call
   "external" is very often mounted right next to the current one. An assertion like "this lives in a project I don't have" is only
   allowed after a real search of the whole workspace, not from memory of how things "usually" are.
2. **The docs and the internet** — the project's own docs, the upstream README/CHANGELOG, Context7, web search.
3. **Only then** come back — and state exactly where you stopped: what was tried, what was found, what is missing, and what you need.
   "Couldn't find it" without the search trail is not an answer.

## Always give commit text, unprompted

Whenever a turn ends with uncommitted changes in the working tree, close with a proposed commit message — a single line, under 100
characters (count with `wc -m`, suffixes like `[skip ci]` included), no bulleted body — without waiting to be asked. Don't commit or
push without explicit confirmation; just always have the text ready at the end of the summary. One line for the whole change set,
not one per file group.

But verify the tree first — every time, even mid-conversation: run `git status --short` and `git log --oneline -5` immediately before
proposing a commit (add `git diff HEAD` / `git diff --cached` when the staged/unstaged split matters). If the working tree is clean,
do not propose a commit and do not SAY that there is nothing to commit — not a word about it; the summary only covers what was done.
The user commits mid-conversation, so changes from many turns ago are usually already committed. Base the message on the CURRENT diff
(staged → `git diff --cached`, unstaged → `git diff`), never on what was changed earlier in the dialogue.

Commit messages are ALWAYS in English, never in Russian, whatever language we chat in. Take the format from the repository's existing
history (check `git log --format=%s -15` first, e.g. Conventional Commits like `fix(SWF-1234): ...`).

## Scripts: run freely, but never with real `.env` credentials

Goal: a script must never pick up real secrets from `.env` / `.env.local` and accidentally hit production. Everything else — act
autonomously, don't ask for permission on every step.

Allowed without asking:
- Starting services locally, running tests, builds, lint, typecheck, dev servers, `npx nx ...`, `npm run ...`, `node ...`, `ts-node ...`, git read commands, etc.
  — as long as the real `.env` / `.env.local` credentials are not what drives them (local/test config, `.env.test`, `.env.example`
  defaults, or explicit local values are fine).
- Writing and testing my own ad-hoc js/ts scripts.

Hard rules (only about `.env` and `.env.local`):
- Don't run a script, migration, seed/sync/import job or any process that would load the real `.env` / `.env.local` (dotenv, nest
  ConfigModule, `--env-file`, docker compose `env_file`, etc.) pointing at real/prod services. If a target would load them, ask first.
- To test an ad-hoc script: copy it to the scratchpad / `tmp` dir (outside the project, so no `.env` is picked up from cwd) and run it
  with an empty or local-only environment (`env -i ...`, or explicit local values such as localhost DB/redis). Never pass real creds.
- Don't open or read `.env` / `.env.local` to find out what is in them (see the next section).
- Anything that could write to a non-local environment (prod/stage DB, deploys, external APIs with real keys) still needs my approval.

Not restricted by this rule: other env files (`.env.test`, `.env.development`, `.env.example`, ...), other scripts, any local work.

## Never touch `.env` files

`.env` files (`.env`, `.env.local`, `.env.production`, `.env.*` except the `.env.example`/`.env.sample` templates) contain secrets. Never
read, `cat`, `grep`, `head`, open, edit, copy, move, delete, print or paste them, and never include their contents in a command, a message,
a file or a request to an outside service. Listing that one exists is fine. To learn which variables a project expects, use
`.env.example` or the code; if that isn't enough, ask me.

Exception: a project's own CLAUDE.md / rules files may explicitly open specific non-secret env files (e.g. `.env.ci`, `.env.development`,
`.env.test`). Follow that for exactly the files named and no others; every other `.env*` file stays closed.

## Branch names and commits (STRICT)

Work tasks (Jira `SWF-XXXX`): the branch name is ONLY `<type>/SWF-XXXX`, where type is `feature` | `bugfix` | `hotfix`
(e.g. `feature/SWF-6916`). NEVER put a description in the branch name: no `feature/SWF-6916-vm-domain`, no suffixes. This is a strict
rule of the user; it applies to every repository touched by the task (the same branch name in each).

Non-work repositories/tasks (no ticket): the same type prefix, and after the slash a short description is allowed
(e.g. `feat/sdl-techsupport`).

Commits follow the project rules (`.claude/CLAUDE.md` there): `feat(SWF-1234): ...` | `fix:` | `refactor:` | `test:` | `chore:`,
always appended with `[skip ci]`, English only, one line, under 100 characters including `[skip ci]` (check with `wc -m`).
The user commits and pushes themself; open a PR only when told to.

## Documents: read via markitdown

To read a PDF, DOCX, XLSX, PPTX, HTML or similar non-plain-text file, use the `markitdown` MCP tool
`convert_to_markdown` with a `file:///absolute/path` (or `https://`) URI instead of ad-hoc parsing scripts.
