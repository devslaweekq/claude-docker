<p align="center">
  <img src="https://raw.githubusercontent.com/devslaweekq/claude-docker/main/assets/banner.png" alt="claude-docker" width="100%"/>
</p>

[![Release](https://github.com/devslaweekq/claude-docker/actions/workflows/deb-release.yml/badge.svg)](https://github.com/devslaweekq/claude-docker/actions/workflows/deb-release.yml)
[![Docker Publish](https://github.com/devslaweekq/claude-docker/actions/workflows/docker-publish.yml/badge.svg)](https://github.com/devslaweekq/claude-docker/actions/workflows/docker-publish.yml)
[![ComfyUI Publish](https://github.com/devslaweekq/claude-docker/actions/workflows/comfyui-publish.yml/badge.svg)](https://github.com/devslaweekq/claude-docker/actions/workflows/comfyui-publish.yml)

Run [Claude Code](https://docs.anthropic.com/en/docs/claude-code) in an isolated Docker container — your workspace mounted inside, persistent sessions, an fzf menu with resume, and optional corporate proxy support.

## Features

- 🗂️ **Persistent sessions with resume** — an fzf menu over `/workspace` subdirectories, newest first, with a picker for scratch sessions and bash.
- 🔌 **MCP servers pre-configured** — GitHub, Context7, Jira/Atlassian, Grafana, Outline, Playwright, Kubernetes, Yandex Cloud, and [ComfyUI](#comfyui--ai-image-generation) ready out of the box.
- 🎨 **Optional GPU image generation** — `--comfyui` starts a thin, self-installing ComfyUI container alongside the session; Claude generates images directly via MCP.
- 🧠 **Provider profiles** — `--profile ollama` runs a local model, `--profile openai` routes through LiteLLM, `--profile clodex` bridges to OpenAI (ChatGPT plan or API key) through a local clodex gateway; `--hw` recommends models for your hardware. See [Providers and profiles](#providers-and-profiles).
- 🌐 **Corporate proxy support** — `HTTP_PROXY`/`HTTPS_PROXY` and self-signed TLS CA passthrough, for locked-down networks.
- 📌 **User-level standing rules** — `~/.claude/CLAUDE.md` seeded once from `claude-defaults/` (never overwrites your edits), for behavioral rules that should apply across every project.
- 📦 **Three ways to install** — clone the repo, a one-line install script, or pull the image directly and skip the clone entirely.

**Docker image:** [`slaweekq/claude-docker:latest`](https://hub.docker.com/r/slaweekq/claude-docker) —
every build also pushes a `:<version>` tag matching this project's version (e.g. `:1.4.2`),
if you'd rather pin to a specific release than track `latest`.

---

## Prerequisites

- [Docker](https://docs.docker.com/get-docker/) (Compose v2, **2.24.0 or newer** — the compose files use `env_file` entries with `required: false`)
- Bash — Linux, macOS, or WSL2 on Windows
- A Claude account: OAuth token via `claude setup-token`, or log in interactively inside the container

---

## Three ways to install

|                             | **A. Clone the repo**           | **B. Install script**     | **C. Docker image only**        |
| --------------------------- | ------------------------------- | ------------------------- | ------------------------------- |
| Best for                    | Development, Dockerfile changes | `bash scripts/install.sh` | Minimal setup, raw `docker run` |
| Config lives in             | in repo; `~/claude-docker/`     | `~/claude-docker/`        | `~/claude-docker/`              |
| Start command (e.g. claude) | `./claude-docker/launcher`      | `claude`                  | `docker run …`                  |
| Smart cwd launch            | Yes — run from any project      | Yes                       | Pass your project path manually |

---

## A. Clone the repository

### 1. Clone and configure

```bash
git clone https://github.com/devslaweekq/claude-docker.git
cd claude-docker
cp .env.example .env
chmod 600 .env
```

Open `.env` and set two values:

```env
PROJECT_DIRS=/home/you/projects         # comma-separated folders → each mounted as /workspace/<name>
CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-…  # from `claude setup-token`, or leave empty to /login inside
```

> **WSL users:** use Linux paths (`/home/you/...` or `/mnt/c/Users/you/...`), not `C:\...`

### 2. Start

```bash
./claude-docker/launcher
```

First run pulls the image from Docker Hub automatically.

### 3. Optional: add to PATH

```bash
./claude-docker/launcher --install   # interactive: pick PATH command or skip
```

### Commands

| Command                                   | Action                                                                                          |
| ----------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `./claude-docker/launcher`                | Start a session                                                                                 |
| `./claude-docker/launcher --pull`         | Pull the latest image, then start                                                               |
| `./claude-docker/launcher --build`        | Build the image locally (maintainers)                                                           |
| `./claude-docker/launcher --comfyui`      | Start ComfyUI (Docker, GPU) before the session, stop it on exit                                 |
| `./claude-docker/launcher --profile NAME` | Use a provider profile (`ollama`, `openai`, `clodex`), see [Providers](#providers-and-profiles) |
| `./claude-docker/launcher --hw`           | Check the PC hardware and recommend local models, see [Hardware check](#hardware-check)         |
| `./claude-docker/launcher --gpu`          | Pass the NVIDIA GPU into the session container                                                  |
| `./claude-docker/launcher --audio`        | Forward the host PulseAudio/PipeWire socket (system audio, mic)                                 |
| `./claude-docker/launcher --media`        | Shorthand for `--gpu --audio`                                                                   |
| `./claude-docker/launcher --install`      | Add a command to your PATH                                                                      |
| `./claude-docker/launcher <claude args…>` | Passthrough — run `claude <args…>` in the container, then exit                                  |

#### Passthrough

Any arguments that aren't launcher flags (`--install`, `--pull`, `--build`) are
forwarded straight to `claude` inside a throwaway container, which runs the
command and exits. With a PATH command from `--install`, the full claude CLI is
available natively:

```bash
claude setup-token     # print a token to paste into .env
claude login           # interactive OAuth; credentials persist in ~/claude-docker/home
claude auth status     # check current auth
claude --version
```

Output is pipeable (`claude auth status | grep …`) and the exit code is
propagated, so passthrough works in scripts. Bare `claude` still opens the
menu/session.

### Smart launch from any folder

You can run `./claude-docker/launcher` (or your PATH command from `--install`) from any directory:

| Where you run it                            | What opens                                |
| ------------------------------------------- | ----------------------------------------- |
| Inside a project (subdir of `PROJECT_DIRS`) | Session picker for that project           |
| At a `PROJECT_DIRS` root                    | Full menu — all projects, scratch, bash   |
| Outside all `PROJECT_DIRS` (or unset)       | Full menu — your cwd available as scratch |

---

## B. Install script (no clone)

```bash
curl -fsSL https://raw.githubusercontent.com/devslaweekq/claude-docker/main/scripts/install.sh | bash
```

Then edit `~/claude-docker/.env` and run your PATH command (e.g. `claude`) or `~/claude-docker/launcher`. Re-run `bash scripts/install.sh` from a newer checkout's repo root to update the launcher and compose file (your `.env` and `home/` are preserved).

---

## C. Docker image only (no clone)

No repo needed. Everything lives in `~/claude-docker/` on your machine.

### 1. Create the config folder

```bash
mkdir -p ~/claude-docker/home ~/claude-docker/certs
chmod 700 ~/claude-docker

cat > ~/claude-docker/.env <<'EOF'
CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-...

# Optional — only if Anthropic is not reachable directly:
# HTTP_PROXY=http://USER:PASSWORD@proxy.example.com:8888
# HTTPS_PROXY=http://USER:PASSWORD@proxy.example.com:8888
NO_PROXY=localhost,127.0.0.1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16

# Optional integrations:
# GH_TOKEN=
# CONTEXT7_API_KEY=
# JIRA_URL=https://your-org.atlassian.net/
# JIRA_USERNAME=
# JIRA_API_TOKEN=
EOF

chmod 600 ~/claude-docker/.env
```

### 2. Pull the image

```bash
docker pull slaweekq/claude-docker:latest
```

### 3. Run

Replace `/home/you/projects` with your actual workspace path:

```bash
docker run --rm -it \
  --network host \
  --user 0:0 \
  --env-file ~/claude-docker/.env \
  -v /home/you/projects:/workspace \
  -v ~/claude-docker/home:/home/node \
  slaweekq/claude-docker:latest
```

If you use a **TLS proxy with a self-signed certificate**, add the certs volume:

```bash
  -v ~/claude-docker/certs:/tmp/certs-input:ro \
```

---

## ComfyUI — AI image generation

Run [ComfyUI](https://github.com/Comfy-Org/ComfyUI) locally in Docker with GPU acceleration alongside Claude Code. The `comfyui-mcp` server is pre-configured in every session so Claude can generate images directly.

### Requirements

- NVIDIA GPU
- `nvidia-container-toolkit` installed and configured:
  ```bash
  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
    | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
  curl -sL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
    | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
    | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
  sudo apt-get update && sudo apt-get install -y nvidia-container-toolkit
  sudo nvidia-ctk runtime configure --runtime=docker
  sudo systemctl restart docker
  ```
- `slaweekq/comfyui:latest` image (pulled automatically on first `--comfyui` run)

### Start

```bash
./claude-docker/launcher --comfyui
```

Claude will have access to ComfyUI at `http://localhost:8188` via MCP. The web UI is also available in your browser.

**First run installs torch + ComfyUI's Python deps** into `~/claude-docker/comfyui/venv/`
(a few GB, takes a few minutes) — the pushed image itself is thin and doesn't bundle
them. Every start after that reuses the same venv and skips straight to launching —
`entrypoint.sh` keys the install on a hash of `requirements.txt` + the torch pin, so it
reinstalls automatically whenever either changes and does nothing otherwise. To force a
reinstall for any other reason, delete `~/claude-docker/comfyui/venv/.install-hash` (or
the whole `venv/` folder) and restart.

### Models

Place model files in `~/claude-docker/comfyui/models/` — subdirectories mirror the ComfyUI layout:

```
~/claude-docker/comfyui/
├── models/
│   ├── checkpoints/
│   ├── clip/           # e.g. qwen_3_4b.safetensors
│   ├── unet/           # e.g. z_image_turbo_bf16.safetensors
│   └── vae/            # e.g. ae.safetensors
├── output/             # generated images
├── venv/               # torch + ComfyUI deps, installed on first run — not model files
└── user/
    └── default/
        └── workflows/  # drop .json workflow files here — they appear in ComfyUI UI instantly
```

Generated images are saved to `~/claude-docker/comfyui/output/`.

A **Z-Image Turbo** txt2img workflow (`default.json`) is pre-installed in `user/default/workflows/` and appears in the ComfyUI web UI out of the box. Add any custom workflows to the same folder.

---

## Authentication

| Method                                                       | When to use                                                                                                               |
| ------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------- |
| `CLAUDE_CODE_OAUTH_TOKEN` in `.env`                          | Recommended — works headless, skips the login wizard                                                                      |
| `/login` inside the container                                | Personal Pro/Max account or first-time setup                                                                              |
| `ANTHROPIC_BASE_URL` + `ANTHROPIC_API_KEY` / `…_AUTH_TOKEN`  | Custom endpoint: any Anthropic-compatible API, not Anthropic's own                                                        |
| `--profile ollama` / `--profile openai` / `--profile clodex` | Local model, OpenAI via a router, or OpenAI via the clodex gateway, see [Providers and profiles](#providers-and-profiles) |

### Custom endpoint (URL + API key)

To run Claude Code against a gateway or a third-party provider that speaks the Anthropic API, set these in `.env`
instead of the OAuth token:

```env
ANTHROPIC_BASE_URL=https://api.example.com/anthropic
ANTHROPIC_API_KEY=sk-...            # X-Api-Key header; or use ANTHROPIC_AUTH_TOKEN for "Authorization: Bearer"
ANTHROPIC_MODEL=provider-model-name # optional; also ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL
```

- Use **one** credential: `ANTHROPIC_API_KEY` or `ANTHROPIC_AUTH_TOKEN`. Claude Code prefers them over
  `CLAUDE_CODE_OAUTH_TOKEN`, but comment the OAuth line out anyway so the setup is unambiguous.
- Claude Code may ask once to confirm the API key on the first interactive start; the answer is stored in
  `~/claude-docker/home`.
- If you use `HTTP_PROXY`/`HTTPS_PROXY`, add the endpoint's host to `NO_PROXY` when it is internal.
- The endpoint must implement the Anthropic Messages API (including tool use); model quality and feature support
  (thinking, images, prompt caching) depend on the provider.

**Corporate token:** get it from your admin and put it in `CLAUDE_CODE_OAUTH_TOKEN`. You don't need access to the corporate Claude.ai web interface.

To generate a token using the container itself — no second terminal, no
shelling into a running session — use [passthrough](#passthrough):

```bash
claude setup-token     # paste the result into CLAUDE_CODE_OAUTH_TOKEN in .env
# or, with a clone:
./claude-docker/launcher setup-token
```

`claude login` works the same way; credentials are written to the persistent
`~/claude-docker/home` volume and picked up by your next session.

Tokens last about one year.

---

## Providers and profiles

By default the launcher talks to Anthropic with the token from `.env`. To use something else — a local model, OpenAI, or any other provider — use a **profile**: `./claude-docker/launcher --profile <name>` (or `CLAUDE_PROFILE=<name>` in the environment). Available profiles: `ollama`, `openai`, `clodex`.

How it works: the base `.env` is always loaded (common settings, proxy, MCP keys, the standard Claude token). If a profile is selected, `.env.<profile>.local` is loaded on top of it, and later values win. The launcher exports `CLAUDE_PROFILE` into the container. Profile files are small — they hold only what that provider needs. The `ollama` and `openai` profiles also auto-start a Docker service (stopped when the last session using it exits); `clodex` starts none — its gateway is launched inside the session container.

### Which setup do I want

| Scenario                                          | Profile / file                                                             | What runs                                                                                      | Needs proxy?                                                           | Notes                                                                                               |
| ------------------------------------------------- | -------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| Standard Claude token (default)                   | `.env`, no profile                                                         | Nothing extra                                                                                  | Only if Anthropic is not reachable directly                            | `CLAUDE_CODE_OAUTH_TOKEN`, see [Authentication](#authentication)                                    |
| Claude via a custom Anthropic-compatible endpoint | `.env`, no profile                                                         | Nothing extra                                                                                  | Only if the endpoint is external and needs it                          | `ANTHROPIC_BASE_URL` + key, see [Custom endpoint](#custom-endpoint-url--api-key)                    |
| Local model via Ollama                            | `--profile ollama` + `.env.ollama.local`                                   | Ollama server in Docker (port 11434), model pulled on first start                              | No for the session; the model download uses the proxy if one is set    | Free, offline after the pull; quality depends on the model, see [Hardware check](#hardware-check)   |
| OpenAI via LiteLLM                                | `--profile openai` + `.env.openai.local`                                   | LiteLLM router in Docker (port 4000)                                                           | Yes, if OpenAI is not reachable directly: LiteLLM uses `HTTP(S)_PROXY` | Claude Code speaks the Anthropic API, LiteLLM translates to OpenAI models                           |
| OpenAI via clodex                                 | `--profile clodex` + `.env.clodex.local`                                   | clodex gateway inside the session container (port 17645, loopback only)                        | Yes, if OpenAI is not reachable directly: clodex uses `HTTP(S)_PROXY`  | ChatGPT plan (official Sign in with ChatGPT) or an OpenAI API key; models appear in `/model`        |
| Other OpenAI-format provider                      | `--profile openai` pattern (edit `litellm/config.yaml`) or a manual router | LiteLLM, or [claude-code-router](https://github.com/musistudio/claude-code-router) on the host | Depends on the provider                                                | See [Other providers](#other-providers)                                                             |
| Ollama already installed on the host              | `--profile ollama`                                                         | Nothing — the Ollama container is skipped because port 11434 answers                           | No                                                                     | Pull models on the host (`ollama pull <tag>`); the launcher still checks that `OLLAMA_MODEL` exists |

### Files layout

| File                              | Committed? | Purpose                                                                                          |
| --------------------------------- | ---------- | ------------------------------------------------------------------------------------------------ |
| `.env`                            | No         | Your base config, always loaded: common settings, proxy, integrations, the standard Claude token |
| [`.env.example`](../.env.example) | Yes        | Template for `.env` (common settings + standard Claude)                                          |
| [`.env.ollama`](../.env.ollama)   | Yes        | Template for the `ollama` profile — only what Ollama needs                                       |
| [`.env.openai`](../.env.openai)   | Yes        | Template for the `openai` profile — only what the OpenAI router needs                            |
| [`.env.clodex`](../.env.clodex)   | Yes        | Template for the `clodex` profile — only what clodex needs; no compose service                   |
| `.env.<profile>.local`            | No         | Your copy of a profile template, loaded on top of `.env` (later wins); `*.local` is gitignored   |

Create a profile file by copying its template; secrets stay out of git:

```bash
cp .env.ollama .env.ollama.local && chmod 600 .env.ollama.local
cp .env.openai .env.openai.local && chmod 600 .env.openai.local
cp .env.clodex .env.clodex.local && chmod 600 .env.clodex.local
```

If you select a profile whose `.local` file is missing, the launcher stops and prints this `cp` hint.

### Profile variables

| Variable                                                         | Where                                         | Meaning                                                                                                                                                                                  | Example placeholder                            |
| ---------------------------------------------------------------- | --------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------- |
| `CLAUDE_PROFILE`                                                 | CLI flag / environment                        | Selects the profile (`--profile` wins); exported into the container                                                                                                                      | `ollama`                                       |
| `OLLAMA_MODEL`                                                   | `.env.ollama.local`                           | Ollama model tag; pulled automatically if missing; also used for Claude Code's model vars                                                                                                | `qwen3-coder`                                  |
| `OLLAMA_HOME`                                                    | `.env.ollama.local` (optional)                | Where Ollama stores models                                                                                                                                                               | `~/claude-docker/ollama`                       |
| `ANTHROPIC_BASE_URL`                                             | set by the profile (clodex: in the container) | `http://localhost:11434` for ollama (no `/v1`), `http://localhost:4000` for openai; for clodex it is hardcoded in the container (`http://127.0.0.1:17645/anthropic`) and must not be set | —                                              |
| `ANTHROPIC_AUTH_TOKEN`                                           | `.env.ollama` / `.env.openai` / `.env.clodex` | ollama: the literal `ollama` (required by Claude Code, ignored by Ollama); openai: must equal `LITELLM_MASTER_KEY`; clodex: cleared (nothing sent to the gateway)                        | `ollama`                                       |
| `OPENAI_API_KEY`                                                 | `.env.openai.local`                           | Your OpenAI key; used by LiteLLM only                                                                                                                                                    | `sk-...`                                       |
| `LITELLM_MASTER_KEY`                                             | `.env.openai.local`                           | Key protecting the local router; any random string that starts with `sk-` (LiteLLM requires the prefix)                                                                                  | `sk-local-change-me`                           |
| `ANTHROPIC_MODEL`, `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL` | `.env.openai.local` / `.env.clodex.local`     | OpenAI models for each Claude Code slot; LiteLLM needs the `openai/` prefix, clodex takes `clodex:<provider>:<model>` ids                                                                | `openai/gpt-4.1`, `clodex:chatgpt:gpt-6.2-sol` |
| `HTTP_PROXY` / `HTTPS_PROXY`                                     | base `.env`                                   | Outbound proxy; LiteLLM and the Ollama model download use it                                                                                                                             | `http://user:pass@host:3128`                   |
| `PROXY_GUARD_TARGET`                                             | base `.env` or profile                        | Host the guard checks the tunnel to (the `openai` and `clodex` profiles set `api.openai.com`)                                                                                            | `api.openai.com`                               |

### Quick start: local model (Ollama)

1. Check what your machine can run: `./claude-docker/launcher --hw` (see [Hardware check](#hardware-check)). It prints a ready-to-paste `.env.ollama.local` block.
2. Create your profile file and set the model:
   ```bash
   cp .env.ollama .env.ollama.local && chmod 600 .env.ollama.local
   # edit .env.ollama.local: OLLAMA_MODEL=<tag from the --hw output>
   ```
3. Start with the profile:
   ```bash
   ./claude-docker/launcher --profile ollama
   ```
4. What happens automatically: if nothing answers on port 11434, an Ollama container starts (host network, GPU variant chosen when the Docker `nvidia` runtime exists); the launcher pulls `OLLAMA_MODEL` if it is missing (the first pull is large); Claude Code is started with `ANTHROPIC_BASE_URL=http://localhost:11434`, `ANTHROPIC_AUTH_TOKEN=ollama` and the model variables set to your Ollama tag.
5. Stop: just end the session. The Ollama container stops with it (reference-counted — it stays up while other sessions use it).
6. Data: models live in `${OLLAMA_HOME:-~/claude-docker/ollama}`; they survive restarts.

Ollama documents the Anthropic-compatible API and this Claude Code setup at [docs.ollama.com/integrations/claude-code](https://docs.ollama.com/integrations/claude-code). Claude Code needs a large context window; Ollama's default is small, so set `OLLAMA_CONTEXT_LENGTH` (the `.env.ollama` template suggests 64000) to at least 32k — see [Ollama context length](https://docs.ollama.com/context-length). The `--hw` output assumes at least 32k.

### Quick start: OpenAI (LiteLLM router)

1. Create your profile file:
   ```bash
   cp .env.openai .env.openai.local && chmod 600 .env.openai.local
   ```
2. Edit `.env.openai.local`: set `OPENAI_API_KEY`; set `LITELLM_MASTER_KEY` to a random string starting with `sk-` (for example `sk-` plus the output of `openssl rand -hex 24`) and put the same value into `ANTHROPIC_AUTH_TOKEN`; choose the OpenAI models in the `ANTHROPIC_*MODEL` variables (keep the `openai/` prefix).
3. If OpenAI is not reachable directly, set `HTTP_PROXY` / `HTTPS_PROXY` in the base `.env`; LiteLLM goes through them.
4. Start:
   ```bash
   ./claude-docker/launcher --profile openai
   ```
5. What happens automatically: a LiteLLM container starts (host network, port 4000, config [`litellm/config.yaml`](../litellm/config.yaml)). Claude Code sends Anthropic-format requests to it (LiteLLM serves the `/v1/messages` endpoint) and LiteLLM translates them to OpenAI models. Claude Code uses `ANTHROPIC_BASE_URL=http://localhost:4000` and `ANTHROPIC_AUTH_TOKEN` (the same value as `LITELLM_MASTER_KEY`), as in the [LiteLLM Claude Code guide](https://docs.litellm.ai/docs/proxy/client_setup/claude_code).
6. Stop: end the session; the router stops with it (reference-counted).

### Quick start: OpenAI via clodex (ChatGPT plan or API key)

[clodex](https://github.com/bman654/clodex) bridges Claude Code to OpenAI models: models from your ChatGPT plan (through OpenAI's official [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) flow) or from an OpenAI API key become first-class choices in Claude Code's `/model` menu — usable as the session model and in subagents. This profile starts no Docker service: clodex runs inside the session container as a local Anthropic-format gateway on `127.0.0.1:17645`, and Claude Code talks to it at `http://127.0.0.1:17645/anthropic`. Sessions, the fzf menu and the statusline work unchanged, because sessions stay Claude-Code-native and keep living in the same persistent home.

1. Create your profile file:
   ```bash
   cp .env.clodex .env.clodex.local && chmod 600 .env.clodex.local
   ```
2. Start:
   ```bash
   ./claude-docker/launcher --profile clodex
   ```
3. First start is automatic: with no provider configured yet, the container menu runs the setup itself — `clodex providers auth chatgpt` (the browser opens on the host: the container uses host networking, so ChatGPT's redirect to `127.0.0.1` lands on it; you approve **clodex** as a connected app), then `clodex models` to save favorite models and short aliases (favorites drive the `/model` switch menu), then the gateway starts. If a step fails, you are left in a debug shell in the container to retry or inspect; `exit` returns to the menu. To use an OpenAI API key instead, or to redo a step, pick "bash in container" and run the same commands (`clodex providers add` for a key).
4. Custom models: set the standard model variables in `.env.clodex.local` to clodex model ids:
   ```env
   ANTHROPIC_MODEL=clodex:chatgpt:gpt-6.2-sol
   ```
   Ids follow the `clodex:<provider>:<model>` format; run `clodex models --list` inside the container to see the real ids your account can access and pin any model it can serve (for example a newer `gpt-6.3`). The values in `.env.clodex` are examples only.
5. State: clodex keeps its config, favorites and logs in `~/.clodex` inside the container, which is `~/claude-docker/home/.clodex` on the host. The filesystem there must support hard links (ext4 is fine; network mounts that reject them can break clodex).
6. Proxy: clodex honors `HTTP(S)_PROXY` from the base `.env` for its upstream OpenAI traffic (sign-in, model lists, API calls); `NO_PROXY` must keep `127.0.0.1` (the default `.env` already has it) so the Claude Code → gateway hop bypasses the corporate proxy. The template sets `PROXY_GUARD_TARGET=api.openai.com` so the [fail-closed guard](#fail-closed-guard) stays active despite the loopback base URL.

A note on credentials: the template clears `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_API_KEY` and `ANTHROPIC_AUTH_TOKEN`, so Claude plan credentials are never sent to the clodex gateway. Your Anthropic plan keeps working only in clodex's proxy bridge mode, which this profile does not use — it runs the endpoint-mode gateway, where no Anthropic account is involved. Sessions created under the profile still resume fine afterwards: session data lives locally, independently of which endpoint served the turns.

### Other providers

Any provider with an OpenAI-style API can be used the same way as OpenAI: add its model entries to `litellm/config.yaml` (see the [LiteLLM provider list](https://docs.litellm.ai/docs/providers)) and put its key into your `.env.openai.local`, or run [claude-code-router](https://github.com/musistudio/claude-code-router) on the host (its gateway listens on `http://127.0.0.1:3456` by default) and point `ANTHROPIC_BASE_URL` at it. For the provider's own base URL and model names, use that provider's documentation — this project does not list them.

A provider that exposes an **Anthropic-compatible endpoint natively** needs no router: use the [custom endpoint block](#custom-endpoint-url--api-key) in `.env`.

### Troubleshooting providers

| Symptom                                                             | Cause                                                                                        | Fix                                                                                                                                   |
| ------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| Launcher stops with a `cp .env.<profile> .env.<profile>.local` hint | The `.local` file for the profile does not exist                                             | Run the printed `cp`, then edit the file                                                                                              |
| Model not found / launcher pulls for a long time                    | `OLLAMA_MODEL` is not pulled yet, or the tag is misspelled                                   | Wait for the first pull, or check the tag at [ollama.com/library](https://ollama.com/library)                                         |
| Pull fails or stalls                                                | Model download needs outbound internet                                                       | Set `HTTP_PROXY` / `HTTPS_PROXY` in `.env`; make sure the registry is not in `NO_PROXY`                                               |
| Port 11434 busy                                                     | Another Ollama (host install) already answers                                                | Intended: the container is skipped and the host Ollama is used. Otherwise stop what holds the port                                    |
| Port 4000 busy                                                      | Another service listens on 4000                                                              | Stop it, or free the port before starting the profile                                                                                 |
| Answers are poor, tools fail, the session "forgets"                 | Small model or too small context; local models are weaker at agentic tool use                | Pick a larger model that fits (`--hw`), use a coding-tuned one, raise the context to 32k+                                             |
| Very slow, GPU idle                                                 | The GPU is not used: no Docker `nvidia` runtime                                              | Install and configure `nvidia-container-toolkit` (see [ComfyUI requirements](#requirements)), restart Docker                          |
| `401` from LiteLLM                                                  | `ANTHROPIC_AUTH_TOKEN` does not match `LITELLM_MASTER_KEY`, or `OPENAI_API_KEY` is wrong     | Use the same value for both on the client side (the profile does this); re-check the OpenAI key                                       |
| clodex refuses every model request                                  | The ChatGPT sign-in expired (unused for 30+ days), or clodex is disabled in ChatGPT settings | Re-run `clodex providers auth chatgpt` inside the container; re-enable clodex at [chatgpt.com/settings](https://chatgpt.com/settings) |
| Guard refuses to start in a profile (`[profile <name>]`)            | The proxy is down or does not tunnel to the guarded target                                   | Fix the proxy, or see the [guard table](#fail-closed-guard)                                                                           |

## Hardware check

`./claude-docker/launcher --hw` inspects the machine and recommends local models that leave room for your browser and code editor. It does not start a session.

```bash
./claude-docker/launcher --hw                 # offline, built-in model list
./claude-docker/launcher --hw --online        # ignore the built-in table, rank live Hugging Face models
./claude-docker/launcher --hw --ctx 65536     # plan for a 64k context
./claude-docker/launcher --hw --reserve-ram 8 --reserve-vram 2
./claude-docker/launcher --hw --json          # machine-readable output
```

| Option             | Meaning                                                                                     |
| ------------------ | ------------------------------------------------------------------------------------------- |
| `--online`         | Skip the built-in table: pick from live Hugging Face GGUF repos (exact file size, real KV)  |
| `--ctx N`          | Context length to plan for (default: 32768; Claude Code needs a large context)              |
| `--reserve-ram G`  | RAM (GiB) kept free for other programs; default is the larger of 6 GiB and 25% of total RAM |
| `--reserve-vram G` | VRAM (GiB) kept free; default 1.5 GiB when the GPU also drives a display                    |
| `--json`           | Print the result as JSON                                                                    |

What the output contains:

| Section         | Content                                                                                         |
| --------------- | ----------------------------------------------------------------------------------------------- |
| Hardware        | CPU, RAM, GPU(s) with VRAM, NVIDIA driver, and whether the Docker `nvidia` runtime is available |
| Budget          | Memory left for a model after the reserves (and the context cache)                              |
| Recommendations | Models that fit, each with a Hugging Face link and an `ollama pull` string                      |
| Config block    | A ready-to-paste block for `.env.ollama.local`                                                  |

The numbers are estimates: real memory use depends on quantization, the runtime and the context length. Treat the first recommendation as a starting point.

---

## What's included

Claude Code, `git`, `gh` (GitHub CLI), `fzf`, `bun`, DB clients (`psql`, `mysql`, `redis-cli`), and these MCP servers pre-configured:

| MCP server | What it connects to                                                               |
| ---------- | --------------------------------------------------------------------------------- |
| comfyui    | Local ComfyUI server at localhost:8188 (`--comfyui` flag)                         |
| github     | GitHub (requires `GH_TOKEN`)                                                      |
| playwright | Browser automation — runs on the host (launcher starts it), needs `node` + Chrome |
| context7   | Library docs (requires `CONTEXT7_API_KEY`)                                        |
| atlassian  | Jira (requires `JIRA_*` vars)                                                     |
| grafana    | Loki, Prometheus, dashboards; write tools disabled (requires `GRAFANA_*` vars)    |
| outline    | Outline knowledge base (requires `OUTLINE_*` vars)                                |
| kubernetes | Kubernetes cluster (read-only)                                                    |
| markitdown | Converts PDF, DOCX, XLSX, PPTX, HTML etc. to Markdown (`uvx markitdown-mcp`)      |

The startup menu entry "⚙ Configure MCP servers" lists every server above with its current state (● connected, ○ off). Mark the ones to switch (Tab, or Enter on the highlighted row) and press Enter: connected servers are removed from `~/.claude.json`, the others are added. Servers you added yourself (not in the list above) are never touched.

Plugins pre-installed: [superpowers](https://github.com/anthropics/claude-code-superpowers)

---

## Configuration reference

| Variable                                        | Required        | Description                                                          |
| ----------------------------------------------- | --------------- | -------------------------------------------------------------------- |
| `PROJECT_DIRS`                                  | Clone path only | Comma-separated host folders; each mounted as `/workspace/<name>`    |
| `CLAUDE_CODE_OAUTH_TOKEN`                       | Recommended     | OAuth token (`sk-ant-oat01-…`)                                       |
| `ANTHROPIC_BASE_URL`                            | No              | Custom Anthropic-compatible endpoint (instead of the OAuth token)    |
| `ANTHROPIC_API_KEY` / `ANTHROPIC_AUTH_TOKEN`    | With base URL   | Credential for the custom endpoint (`X-Api-Key` / Bearer)            |
| `ANTHROPIC_MODEL`, `ANTHROPIC_DEFAULT_*_MODEL`  | No              | Model names the custom endpoint understands                          |
| `HTTP_PROXY` / `HTTPS_PROXY`                    | No              | Outbound proxy for Anthropic API                                     |
| `NO_PROXY` / `no_proxy`                         | No              | Hosts that bypass the proxy                                          |
| `CLAUDE_PROFILE`                                | No              | Provider profile (`ollama`, `openai`, `clodex`), same as `--profile` |
| `GH_TOKEN`                                      | No              | GitHub CLI + GitHub MCP                                              |
| `CONTEXT7_API_KEY`                              | No              | Context7 MCP                                                         |
| `JIRA_URL` / `JIRA_USERNAME` / `JIRA_API_TOKEN` | No              | Jira MCP                                                             |
| `GRAFANA_URL` / `GRAFANA_SERVICE_ACCOUNT_TOKEN` | No              | Grafana MCP                                                          |
| `OUTLINE_URL` / `OUTLINE_API_TOKEN`             | No              | Outline MCP                                                          |

See [`.env.example`](../.env.example) for the full template.

Port reference for optional services (ComfyUI, Ollama, LiteLLM, clodex): [`PORTS.md`](../PORTS.md).

---

## Proxy (optional)

Skip this if Anthropic is reachable directly from your machine.

| Setup                        | `HTTP_PROXY` / `HTTPS_PROXY`  | `certs/` folder        |
| ---------------------------- | ----------------------------- | ---------------------- |
| No proxy                     | leave commented               | empty                  |
| HTTP proxy with auth         | `http://USER:PASS@HOST:PORT`  | not needed             |
| TLS proxy (self-signed cert) | `https://USER:PASS@HOST:PORT` | put `*.crt` files here |

TLS certificates are picked up at container start — no image rebuild needed.

### Fail-closed guard

With a proxy configured, claude never falls back to a direct connection (a direct request from a blocked IP risks a ban).

The guard looks at the endpoint the session will use (`ANTHROPIC_BASE_URL`, which a profile may set) and decides whether there is anything to guard:

| Situation                                                                                                                                         | Guard active? | Target                                                             |
| ------------------------------------------------------------------------------------------------------------------------------------------------- | ------------- | ------------------------------------------------------------------ |
| Default: no `ANTHROPIC_BASE_URL`, or Anthropic's own, and a proxy configured                                                                      | Yes           | `api.anthropic.com`                                                |
| Default and no proxy variables (direct mode)                                                                                                      | No            | —                                                                  |
| Local endpoint (`localhost`, `127.x`, `::1`, or a host/IP covered by `NO_PROXY`, including CIDR such as `100.64.0.0/10`), no `PROXY_GUARD_TARGET` | No            | — (nothing leaves the machine; `ollama` profile)                   |
| Local endpoint plus an explicit `PROXY_GUARD_TARGET` (the `openai` and `clodex` profiles set `api.openai.com`)                                    | Yes           | `PROXY_GUARD_TARGET`; the proxy is also watched during the session |
| External endpoint host (a custom endpoint outside `NO_PROXY`)                                                                                     | Yes           | the endpoint's host                                                |

Error messages carry a `[profile <name>]` marker when a profile is active. `PROXY_GUARD=off` in `.env` disables the guard in every case.

When the guard is active:

- **Before start** (every session, including `--exec`): the proxy must accept TCP connections and actually tunnel to the target (`api.anthropic.com` by default); `HTTPS_PROXY` must be set (only `HTTP_PROXY` would leave HTTPS traffic direct); `NO_PROXY` must not cover the target host. Otherwise claude does not start and the error is printed.
- **During a session**: the proxy is re-checked every 5 s; after 2 failed checks in a row claude is killed and the reason is printed.
- No proxy variables = direct mode, the guard does nothing. `PROXY_GUARD=off` in `.env` disables it; `PROXY_GUARD_TARGET`, `PROXY_GUARD_INTERVAL`, `PROXY_GUARD_FAILS` tune it.
- Not covered: a `claude` you start by hand from the "bash in container" menu entry.

---

## Troubleshooting

| Problem                                    | Fix                                                                                                                                          |
| ------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `401` from Claude                          | Check `CLAUDE_CODE_OAUTH_TOKEN` (or `ANTHROPIC_BASE_URL` + `ANTHROPIC_API_KEY`/`ANTHROPIC_AUTH_TOKEN`), or run `/login` inside the container |
| First-run login screen even with token set | Make sure the token is in `--env-file` or use method A (`./claude-docker/launcher`)                                                          |
| `Settings Error` / invalid `settings.json` | Delete `~/claude-docker/home/.claude/settings.json` and restart — it will be recreated                                                       |
| `cannot connect to Docker daemon`          | Start Docker Desktop / enable WSL integration                                                                                                |

---

## Windows

Use WSL2 + [Docker Desktop](https://www.docker.com/products/docker-desktop/) with WSL integration enabled, then follow method **A** or **B** inside your Ubuntu terminal.

Alternatively, double-click [`launcher.bat`](launcher.bat) from the cloned repo (edit the WSL distro name in the file if yours isn't `Ubuntu`).

---

## Contributing

Feel free to [open an issue](https://github.com/devslaweekq/claude-docker/issues/new) or a
[pull request](https://github.com/devslaweekq/claude-docker/pulls), following the
[Contributing Guidelines](../CONTRIBUTING.md).

---

<details>
<summary>For maintainers</summary>

```bash
# Build locally (--load into local daemon)
npm run build:claude  # claude-docker image
npm run build:comfyui # comfyui image
npm run build         # both

# Build and push to Docker Hub
npm run push:claude   # slaweekq/claude-docker:latest
npm run push:comfyui  # slaweekq/comfyui:latest
npm run push          # both

npm run build:deb     # build .deb package
npm run launcher      # ./claude-docker/launcher
```

Run these from the repo root. See [`scripts/docker/build.sh`](../scripts/docker/build.sh) and [`scripts/docker/push.sh`](../scripts/docker/push.sh).

</details>
