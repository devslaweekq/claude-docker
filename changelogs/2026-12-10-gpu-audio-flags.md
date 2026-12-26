# Changelog

## [1.6.0] - 2026-12-10

### Added

#### `--gpu`, `--audio`, `--media` launcher flags

- `--gpu` — the session runs from a new `claude-gpu` compose service (`extends: claude` + NVIDIA device
  reservation, profile `gpu`), so the container sees the host GPU (`nvidia-smi`, CUDA). Requires the NVIDIA
  driver and NVIDIA Container Toolkit on the host; the launcher prints a warning if Docker has no `nvidia` runtime.
- `--audio` — mounts the host PulseAudio / PipeWire-pulse socket (only the socket file, honouring
  `PULSE_SERVER` or `$XDG_RUNTIME_DIR/pulse/native`) and sets `PULSE_SERVER` inside the container, so
  `pactl` / `parec` see host sources, including `*.monitor` (system audio). This also exposes the microphone.
  If the socket is missing, the launcher warns and continues without audio.
- `--media` — shorthand for `--gpu --audio`.
- The flags also apply to passthrough (`launcher --gpu <claude args…>`) and can be combined with `--comfyui`,
  `--headroom`, etc.
- Window forwarding needs no flag: the Wayland / X11 socket was already forwarded to every session (clipboard).

### Changed

- Image: added `pulseaudio-utils` (`pactl`, `parec`) — **rebuild/pull the image** (`launcher --pull` after
  a push, or `launcher --build`) for `--audio` to be usable.
