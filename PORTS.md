# Ports

All services in this project use **`network_mode: host`**. Containers bind ports directly on the host — there is no Docker `ports:` mapping. What you see in `docker compose` is the real listening address.

## Optional services (launcher flags)

| Service | Port  | URL                    | Launcher flag                  | Compose profile         | Health / ready check    |
| ------- | ----- | ---------------------- | ------------------------------ | ----------------------- | ----------------------- |
| ComfyUI | 8188  | http://localhost:8188  | `--comfyui`                    | `comfyui`               | `GET /system_stats`     |
| Ollama  | 11434 | http://localhost:11434 | `--profile ollama` (automatic) | `ollama` / `ollama-gpu` | `GET /api/version`      |
| LiteLLM | 4000  | http://localhost:4000  | `--profile openai` (automatic) | `litellm`               | `GET /health/readiness` |
| clodex  | 17645 | http://127.0.0.1:17645 | `--profile clodex`             | —                       | —                       |

Ollama and LiteLLM start automatically with the matching provider profile (see `.env.ollama` / `.env.openai`) and stop on exit like the other optional services. The `clodex` profile starts no host service (hence the dashes above): its gateway runs inside the session container — started by the container menu, bound to `127.0.0.1` only, and alive as long as the session container.

Start examples:

```bash
./claude-docker/launcher --comfyui
./claude-docker/launcher --profile ollama   # starts Ollama on :11434
./claude-docker/launcher --profile openai   # starts LiteLLM on :4000
./claude-docker/launcher --profile clodex   # no host service — the gateway runs inside the session container
```

## Claude session container

The `claude` service does not expose a fixed HTTP port. It is an interactive shell (`claude-launch` / Claude Code). MCP servers and tools inside the session reach optional services via `localhost` because every service shares the host network stack.

| Consumer            | Target                             | Notes                                            |
| ------------------- | ---------------------------------- | ------------------------------------------------ |
| `comfyui-mcp` (MCP) | `http://localhost:8188`            | Set in `claude-docker/claude-defaults/mcp.json`  |
| Ollama (profile)    | `http://localhost:11434`           | `ANTHROPIC_BASE_URL` with `--profile ollama`     |
| LiteLLM (profile)   | `http://localhost:4000`            | `ANTHROPIC_BASE_URL` with `--profile openai`     |
| clodex (profile)    | `http://127.0.0.1:17645/anthropic` | `ANTHROPIC_BASE_URL` with `--profile clodex`     |
| `playwright` (MCP)  | `http://localhost:8931/mcp`        | Host-side `@playwright/mcp`, started by launcher |
| Anthropic API       | `api.anthropic.com` (outbound)     | Direct or via `HTTP_PROXY` in `.env`             |

The clodex gateway listens on the loopback inside the session container. The container shares the host network, so the gateway is reachable from the host's `127.0.0.1` too — but it is never exposed to the network.

## Why not `ports:` in compose?

With `network_mode: host`, Docker **ignores** `ports:` entries. Listing them in `docker-compose.yml` would suggest bridge networking and port forwarding, which is not how this stack runs. Host mode is intentional: Tailscale/private DB access, MCP to localhost services, and clipboard forwarding all rely on the container sharing the host network namespace.

See `docker-compose.yml` service comments for quick port hints; this file is the canonical reference.
