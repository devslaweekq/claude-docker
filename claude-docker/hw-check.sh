#!/usr/bin/env bash
# hw-check.sh - detect the PC hardware and recommend a local (Ollama) model for Claude Code.
#
# Usage:  hw-check.sh [--online] [--ctx N] [--reserve-ram G] [--reserve-vram G] [--json] [--help]
#         (the launcher runs it as: launcher --hw [args])
#
# Read-only: no sudo, no model downloads. The network is used only with --online (Hugging Face API)
# and for a localhost probe of an already running Ollama server (http://localhost:11434).
#
# ---------------------------------------------------------------------------------------------
# How the budget and the sizing work (all adjustable)
# ---------------------------------------------------------------------------------------------
# Headroom for the desktop (browser + code editor):
#   RAM  reserve  = max(6 GiB, 25% of total RAM)             override: --reserve-ram <GiB>
#   VRAM reserve  = 1.5 GiB if the GPU also drives a display (DISPLAY / WAYLAND_DISPLAY set or a
#                   display server process is running), else 0.5 GiB   override: --reserve-vram <GiB>
#   CPU           = at least 2 logical cores are left free
#   Memory that other processes already use is taken into account through the CURRENT numbers:
#     RAM budget  = min(total - reserve, MemAvailable)
#     VRAM budget = min(total - reserve, total - used)
#
# Model size estimate (GiB):
#   weights  ~= params x bits/8. Q4_K_M is ~4.5-5 effective bits/param (~0.6 GiB per 1B params);
#               for the curated table the real download sizes from the Ollama registry are used.
#   KV cache  = bytes_per_token(model) x context. bytes_per_token = 2 (K and V) x layers x
#               kv_heads x head_dim x 2 (f16), taken from each model's config.json.
#               Context assumption: 32768 tokens, because Claude Code's own prompt/tools are large
#               and small contexts break it (override with --ctx <tokens>).
#   total need = (weights + KV cache) x 1.10   (~10% for compute buffers / runtime overhead)
#   MoE models: ALL weights must still fit in memory, but only the active parameters are read per
#               token, so they are much faster than a dense model of the same file size.
#
# Mode decision per model:
#   GPU      need <= VRAM budget
#   PARTIAL  need <= VRAM budget + RAM budget (needs >= 2 GiB VRAM budget): layers spill to RAM,
#            noticeably slower
#   CPU      need <= RAM budget (no usable GPU): slow, only reasonable for small/MoE models
#
# Test hooks (hidden, for development): HWCHECK_FAKE_RAM_MIB, HWCHECK_FAKE_VRAM_MIB,
# HWCHECK_DUMP_CAND=1 (with --online: print the live candidate rows and exit; used to refresh TABLE),
# HWCHECK_FAKE_GPU_NAME (replaces the detected GPU list with one NVIDIA GPU / or none when
# HWCHECK_FAKE_VRAM_MIB=0), HWCHECK_FAKE_CORES (logical cores), HWCHECK_FAKE_DISPLAY=0|1.
set -euo pipefail

# ---------------------------------------------------------------- options
ONLINE=0
JSON=0
CTX=32768
RESERVE_RAM_GIB=""
RESERVE_VRAM_GIB=""

usage() {
  cat <<'EOF'
Usage: hw-check.sh [options]

Detects CPU / RAM / GPU / drivers / Docker GPU support and recommends local Ollama models for
Claude Code that fit the hardware while leaving headroom for the browser and the code editor.

Options:
  --online            ignore the built-in table: query the Hugging Face API for popular GGUF repos with
                      tool-calling templates, use real Q4_K_M file sizes and KV from config.json
                      (falls back to the built-in table when the API is unreachable)
  --ctx N             target context length in tokens for the KV-cache estimate (default 32768;
                      Claude Code needs a large context)
  --reserve-ram G     RAM to leave free for the desktop, in GiB (default: max(6, 25% of total))
  --reserve-vram G    VRAM to leave free, in GiB (default: 1.5 with a display on the GPU, else 0.5)
  --json              machine-readable summary (hardware, budget, picks) instead of the report
  --help, -h          show this help

Environment: NO_COLOR disables colors; OLLAMA_HOME sets the Ollama data dir whose free disk space
is reported (default ~/claude-docker/ollama).
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --online) ONLINE=1 ;;
    --json) JSON=1 ;;
    --ctx)
      [ $# -ge 2 ] || { echo "hw-check: --ctx needs a value" >&2; exit 2; }
      CTX="$2"; shift ;;
    --reserve-ram)
      [ $# -ge 2 ] || { echo "hw-check: --reserve-ram needs a value" >&2; exit 2; }
      RESERVE_RAM_GIB="$2"; shift ;;
    --reserve-vram)
      [ $# -ge 2 ] || { echo "hw-check: --reserve-vram needs a value" >&2; exit 2; }
      RESERVE_VRAM_GIB="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "hw-check: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$CTX" in ''|*[!0-9]*) echo "hw-check: --ctx must be a positive integer" >&2; exit 2 ;; esac
[ "$CTX" -ge 1024 ] 2>/dev/null || { echo "hw-check: --ctx must be >= 1024" >&2; exit 2; }
numre='^[0-9]+([.][0-9]+)?$'
if [ -n "$RESERVE_RAM_GIB" ] && ! [[ "$RESERVE_RAM_GIB" =~ $numre ]]; then
  echo "hw-check: --reserve-ram must be a number of GiB" >&2; exit 2
fi
if [ -n "$RESERVE_VRAM_GIB" ] && ! [[ "$RESERVE_VRAM_GIB" =~ $numre ]]; then
  echo "hw-check: --reserve-vram must be a number of GiB" >&2; exit 2
fi

# ---------------------------------------------------------------- output helpers
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_B=$'\033[1m'; C_D=$'\033[2m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_R=$'\033[31m'; C_C=$'\033[36m'; C_0=$'\033[0m'
else
  C_B=""; C_D=""; C_G=""; C_Y=""; C_R=""; C_C=""; C_0=""
fi
have() { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n%s== %s ==%s\n' "$C_B$C_C" "$1" "$C_0"; }
row() { printf '  %-18s %s\n' "$1" "$2"; }
warn() { printf '  %s! %s%s\n' "$C_Y" "$1" "$C_0"; }
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
# float math helper: fm 'expr' (awk expression, no external input)
fm() { awk "BEGIN{ printf \"%.2f\", $1 }"; }
gib() { awk -v m="$1" 'BEGIN{ printf "%.1f", m/1024 }'; }
json_str() { printf '%s' "$1" | tr -d '"\\' | tr -d '\000-\037'; }

# ---------------------------------------------------------------- detection: OS / CPU / RAM
OS_NAME="$(uname -s 2>/dev/null || echo unknown)"
KERNEL="$(uname -r 2>/dev/null || echo unknown)"
ARCH="$(uname -m 2>/dev/null || echo unknown)"
DISTRO=""
CPU_MODEL="unknown"; CPU_LOGICAL=0; CPU_PHYS=0
RAM_TOTAL_MIB=0; RAM_AVAIL_MIB=0; SWAP_MIB=0

if [ "$OS_NAME" = "Linux" ]; then
  if [ -r /etc/os-release ]; then
    DISTRO="$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-}")" || DISTRO=""
  fi
  if have lscpu; then
    CPU_MODEL="$(lscpu 2>/dev/null | awk -F: '/^Model name/{gsub(/^[ \t]+/,"",$2); print $2; exit}' || true)"
    CPU_LOGICAL="$(lscpu -p=CPU 2>/dev/null | grep -vc '^#' || true)"
    CPU_PHYS="$(lscpu -p=CORE,SOCKET 2>/dev/null | grep -v '^#' | sort -u | wc -l | tr -d ' ' || true)"
  fi
  if [ -z "$CPU_MODEL" ] || [ "$CPU_MODEL" = "unknown" ]; then
    CPU_MODEL="$(awk -F: '/^model name/{gsub(/^[ \t]+/,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null || true)"
    [ -n "$CPU_MODEL" ] || CPU_MODEL="unknown"
  fi
  if [ "${CPU_LOGICAL:-0}" -le 0 ] 2>/dev/null; then
    CPU_LOGICAL="$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || true)"
    [ -n "$CPU_LOGICAL" ] || CPU_LOGICAL="$(nproc 2>/dev/null || echo 1)"
  fi
  if [ "${CPU_PHYS:-0}" -le 0 ] 2>/dev/null; then CPU_PHYS="$CPU_LOGICAL"; fi
  if [ -r /proc/meminfo ]; then
    RAM_TOTAL_MIB="$(awk '/^MemTotal:/{printf "%d", $2/1024}' /proc/meminfo || true)"
    RAM_AVAIL_MIB="$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo || true)"
    SWAP_MIB="$(awk '/^SwapTotal:/{printf "%d", $2/1024}' /proc/meminfo || true)"
  fi
elif [ "$OS_NAME" = "Darwin" ]; then
  DISTRO="macOS $(sw_vers -productVersion 2>/dev/null || true)"
  CPU_MODEL="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)"
  CPU_LOGICAL="$(sysctl -n hw.ncpu 2>/dev/null || echo 1)"
  CPU_PHYS="$(sysctl -n hw.physicalcpu 2>/dev/null || echo "$CPU_LOGICAL")"
  _bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
  RAM_TOTAL_MIB="$(awk -v b="$_bytes" 'BEGIN{printf "%d", b/1048576}')"
  # free + inactive + speculative pages as "available"
  RAM_AVAIL_MIB="$(vm_stat 2>/dev/null | awk '
    /page size of/ {ps=$8}
    /Pages free/ {f=$3} /Pages inactive/ {i=$3} /Pages speculative/ {s=$3}
    END{ if (ps>0) printf "%d", (f+i+s)*ps/1048576; else print 0 }' || true)"
  [ "${RAM_AVAIL_MIB:-0}" -gt 0 ] 2>/dev/null || RAM_AVAIL_MIB="$RAM_TOTAL_MIB"
  SWAP_MIB=0
else
  CPU_LOGICAL="$(nproc 2>/dev/null || echo 1)"; CPU_PHYS="$CPU_LOGICAL"
fi
[ -n "${CPU_LOGICAL:-}" ] || CPU_LOGICAL=1
[ -n "${RAM_TOTAL_MIB:-}" ] || RAM_TOTAL_MIB=0
[ -n "${RAM_AVAIL_MIB:-}" ] || RAM_AVAIL_MIB=0
[ -n "${SWAP_MIB:-}" ] || SWAP_MIB=0

# test hooks
[ -z "${HWCHECK_FAKE_CORES:-}" ] || { CPU_LOGICAL="$HWCHECK_FAKE_CORES"; CPU_PHYS="$HWCHECK_FAKE_CORES"; }
if [ -n "${HWCHECK_FAKE_RAM_MIB:-}" ]; then
  RAM_TOTAL_MIB="$HWCHECK_FAKE_RAM_MIB"; RAM_AVAIL_MIB="$HWCHECK_FAKE_RAM_MIB"
fi

# ---------------------------------------------------------------- detection: disk
OLLAMA_DIR="${OLLAMA_HOME:-$HOME/claude-docker/ollama}"
DISK_PATH="$OLLAMA_DIR"
while [ -n "$DISK_PATH" ] && [ ! -d "$DISK_PATH" ] && [ "$DISK_PATH" != "/" ]; do
  DISK_PATH="$(dirname "$DISK_PATH")"
done
[ -d "$DISK_PATH" ] || DISK_PATH="/"
DISK_FREE_MIB="$(df -Pk "$DISK_PATH" 2>/dev/null | awk 'NR==2{printf "%d", $4/1024}' || true)"
[ -n "$DISK_FREE_MIB" ] || DISK_FREE_MIB=0

# ---------------------------------------------------------------- detection: display
HAS_DISPLAY=0
if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
  HAS_DISPLAY=1
elif have pgrep && pgrep -x 'Xorg|Xwayland|gnome-shell|kwin_wayland|kwin_x11|sway|Hyprland|weston' >/dev/null 2>&1; then
  HAS_DISPLAY=1
fi
[ -z "${HWCHECK_FAKE_DISPLAY:-}" ] || HAS_DISPLAY="$HWCHECK_FAKE_DISPLAY"

# ---------------------------------------------------------------- detection: GPUs
# GPUS entries: vendor|name|total_mib|used_mib|integrated(0/1)|driver
GPUS=()
NV_DRIVER=""; NV_CUDA=""; NV_SMI=0; ROCM_SMI=0; LSPCI_OK=0
GPU_NOTES=()

if [ -n "${HWCHECK_FAKE_VRAM_MIB:-}" ]; then
  if [ "$HWCHECK_FAKE_VRAM_MIB" -gt 0 ] 2>/dev/null; then
    GPUS+=("nvidia|${HWCHECK_FAKE_GPU_NAME:-Fake NVIDIA GPU}|$HWCHECK_FAKE_VRAM_MIB|0|0|fake")
    NV_SMI=1; NV_DRIVER="fake"
  fi
elif [ "$OS_NAME" = "Linux" ]; then
  if have nvidia-smi; then
    NV_OUT="$(nvidia-smi --query-gpu=name,memory.total,memory.used,driver_version --format=csv,noheader,nounits 2>/dev/null || true)"
    if [ -n "$NV_OUT" ]; then
      NV_SMI=1
      while IFS=',' read -r _n _t _u _d; do
        [ -n "${_n:-}" ] || continue
        _n="$(trim "$_n")"; _t="$(trim "${_t:-0}")"; _u="$(trim "${_u:-0}")"; _d="$(trim "${_d:-}")"
        case "$_t" in ''|*[!0-9]*) _t=0 ;; esac
        case "$_u" in ''|*[!0-9]*) _u=0 ;; esac
        GPUS+=("nvidia|$_n|$_t|$_u|0|$_d")
        NV_DRIVER="$_d"
      done <<<"$NV_OUT"
      NV_CUDA="$(nvidia-smi 2>/dev/null | grep -o 'CUDA Version: *[0-9.]*' | head -n1 | sed 's/CUDA Version: *//' || true)"
    else
      GPU_NOTES+=("nvidia-smi is installed but returned no GPU (driver not loaded?)")
    fi
  fi
  if have rocm-smi; then ROCM_SMI=1; fi

  # AMD / Intel via sysfs (+ lspci for the marketing name)
  for _d in /sys/class/drm/card[0-9]/device /sys/class/drm/card[0-9][0-9]/device; do
    [ -r "$_d/vendor" ] || continue
    _v="$(cat "$_d/vendor" 2>/dev/null || true)"
    case "$_v" in
      0x1002) _vendor=amd ;;
      0x8086) _vendor=intel ;;
      *) continue ;;
    esac
    _slot="$(awk -F= '/^PCI_SLOT_NAME/{print $2}' "$_d/uevent" 2>/dev/null || true)"
    _name=""
    if [ -n "$_slot" ] && have lspci; then
      _name="$(lspci -s "$_slot" 2>/dev/null | sed 's/^[^ ]* [^:]*: //' | head -n1 || true)"
    fi
    [ -n "$_name" ] || _name="${_vendor^^} GPU (${_slot:-unknown slot})"
    _tot=0; _use=0
    if [ -r "$_d/mem_info_vram_total" ]; then
      _tot="$(awk '{printf "%d", $1/1048576}' "$_d/mem_info_vram_total" 2>/dev/null || echo 0)"
      _use="$(awk '{printf "%d", $1/1048576}' "$_d/mem_info_vram_used" 2>/dev/null || echo 0)"
    fi
    _int=0
    if [ "$_vendor" = "intel" ]; then
      case "$_name" in *Arc*|*arc*) _int=0 ;; *) _int=1 ;; esac
    elif [ "$_vendor" = "amd" ]; then
      # APUs expose only a small carve-out as "VRAM" (heuristic: <= 2 GiB means integrated)
      if [ "${_tot:-0}" -le 2048 ] 2>/dev/null; then _int=1; fi
    fi
    GPUS+=("$_vendor|$_name|${_tot:-0}|${_use:-0}|$_int|")
  done

  # lspci fallback for anything not already known (e.g. NVIDIA without a working driver)
  if have lspci; then
    LSPCI_OK=1
    LSPCI_GPU="$(lspci 2>/dev/null | grep -Ei 'vga compatible|3d controller|display controller' || true)"
    if [ -n "$LSPCI_GPU" ]; then
      if [ "$NV_SMI" -eq 0 ] && printf '%s\n' "$LSPCI_GPU" | grep -qi nvidia; then
        _nm="$(printf '%s\n' "$LSPCI_GPU" | grep -i nvidia | head -n1 | sed 's/^[^ ]* [^:]*: //')"
        GPUS+=("nvidia|$_nm|0|0|0|")
        GPU_NOTES+=("NVIDIA GPU found by lspci but nvidia-smi is missing/failing: install the proprietary NVIDIA driver (nouveau cannot run CUDA)")
      fi
      if [ "${#GPUS[@]}" -eq 0 ]; then
        while IFS= read -r _l; do
          [ -n "$_l" ] || continue
          GPUS+=("other|$(printf '%s' "$_l" | sed 's/^[^ ]* [^:]*: //')|0|0|0|")
        done <<<"$LSPCI_GPU"
      fi
    fi
  fi
fi

# primary GPU for the budget: the discrete GPU with the most total memory
BEST_IDX=-1; BEST_TOTAL=0; N_GPUS="${#GPUS[@]}"
if [ "$N_GPUS" -gt 0 ]; then
  _i=0
  for _g in "${GPUS[@]}"; do
    IFS='|' read -r _gv _gn _gt _gu _gi _gd <<<"$_g"
    if [ "$_gi" = "0" ] && [ "${_gt:-0}" -gt "$BEST_TOTAL" ] 2>/dev/null; then
      BEST_TOTAL="$_gt"; BEST_IDX="$_i"
    fi
    _i=$((_i + 1))
  done
fi
GPU_VENDOR="none"; GPU_NAME="none"; VRAM_TOTAL_MIB=0; VRAM_USED_MIB=0
if [ "$BEST_IDX" -ge 0 ]; then
  IFS='|' read -r GPU_VENDOR GPU_NAME VRAM_TOTAL_MIB VRAM_USED_MIB _ _ <<<"${GPUS[$BEST_IDX]}"
fi

# ---------------------------------------------------------------- detection: docker / ollama
DOCKER_PRESENT=0; DOCKER_STATE="not found"; DOCKER_RUNTIMES=""; NV_RUNTIME=0; NV_TOOLKIT=0
if have docker; then
  DOCKER_PRESENT=1
  _rt="$(docker info --format '{{json .Runtimes}}' 2>&1 || true)"
  case "$_rt" in
    *"permission denied"*) DOCKER_STATE="installed, permission denied (add your user to the docker group)" ;;
    *"Cannot connect"*|*"daemon"*) DOCKER_STATE="installed, daemon not reachable" ;;
    "{"*)
      DOCKER_STATE="running"
      DOCKER_RUNTIMES="$(printf '%s' "$_rt" | grep -o '"[A-Za-z0-9_.-]*":{' | tr -d '":{' | paste -sd, - || true)"
      case "$_rt" in *'"nvidia"'*) NV_RUNTIME=1 ;; esac ;;
    *) DOCKER_STATE="installed, state unknown" ;;
  esac
fi
if have nvidia-ctk || have nvidia-container-runtime || have nvidia-container-toolkit; then
  NV_TOOLKIT=1
elif have dpkg && dpkg -s nvidia-container-toolkit >/dev/null 2>&1; then
  NV_TOOLKIT=1
elif have rpm && rpm -q nvidia-container-toolkit >/dev/null 2>&1; then
  NV_TOOLKIT=1
fi
OLLAMA_UP="no"
if have curl; then
  _ov="$(curl -s -m 2 http://localhost:11434/api/version 2>/dev/null || true)"
  case "$_ov" in *version*) OLLAMA_UP="yes ($(printf '%s' "$_ov" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p'))" ;; esac
fi

# ---------------------------------------------------------------- budget
RES_RAM_MIB=""
if [ -n "$RESERVE_RAM_GIB" ]; then
  RES_RAM_MIB="$(awk -v g="$RESERVE_RAM_GIB" 'BEGIN{printf "%d", g*1024}')"
else
  RES_RAM_MIB="$(awk -v t="$RAM_TOTAL_MIB" 'BEGIN{r=t*0.25; if (r<6144) r=6144; printf "%d", r}')"
fi
if [ -n "$RESERVE_VRAM_GIB" ]; then
  RES_VRAM_MIB="$(awk -v g="$RESERVE_VRAM_GIB" 'BEGIN{printf "%d", g*1024}')"
elif [ "$HAS_DISPLAY" = "1" ]; then
  RES_VRAM_MIB=1536
else
  RES_VRAM_MIB=512
fi
RAM_BUDGET_MIB="$(awk -v t="$RAM_TOTAL_MIB" -v r="$RES_RAM_MIB" -v a="$RAM_AVAIL_MIB" \
  'BEGIN{b=t-r; if (a<b) b=a; if (b<0) b=0; printf "%d", b}')"
VRAM_BUDGET_MIB=0
if [ "$VRAM_TOTAL_MIB" -gt 0 ] 2>/dev/null; then
  VRAM_BUDGET_MIB="$(awk -v t="$VRAM_TOTAL_MIB" -v u="$VRAM_USED_MIB" -v r="$RES_VRAM_MIB" \
    'BEGIN{b=t-r; f=t-u; if (f<b) b=f; if (b<0) b=0; printf "%d", b}')"
fi
CPU_THREADS_USABLE=$((CPU_LOGICAL - 2)); [ "$CPU_THREADS_USABLE" -ge 1 ] || CPU_THREADS_USABLE=1

# ---------------------------------------------------------------- candidate table
# Fields: key|display|ollama tag|HF repo|quant|weights GiB|KV bytes/token (f16)|active params (B)|moe|quality|note
# SNAPSHOT of `hw-check.sh --online` taken on 2026-12-17 (the live pipeline run for 14 hardware
# profiles from 8 GiB RAM up to 48 GiB VRAM + 256 GiB RAM, then merged, minus roleplay/community
# re-tunes). Weights = real Q4_K_M file size from the Hugging Face repo tree, KV bytes/token = 2 x
# layers x kv_heads x head_dim x 2 bytes from the base model's config.json (sliding-window models
# are counted as full attention, i.e. a conservative upper bound). "quality" is the same size
# heuristic as --online (total params, +15 for coder models), NOT a benchmark. Tags without an
# Ollama library entry use `hf.co/<repo>:Q4_K_M`. New models appear every month: use --online for
# a fresh list; this table is the offline fallback and gets re-snapshotted from --online.
# Refresh: HWCHECK_DUMP_CAND=1 HWCHECK_FAKE_VRAM_MIB=.. HWCHECK_FAKE_RAM_MIB=.. hw-check.sh --online
TABLE=(
'qwen3-coder-next|Qwen3-Coder-Next (MoE)|qwen3-coder-next|unsloth/Qwen3-Coder-Next-GGUF|Q4_K_M|45.20|98304|7.9|1|94|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'qwen4-35b-a3b|Qwen4-35B-A3B (MoE)|hf.co/unsloth/Qwen4-35B-A3B-GGUF:Q4_K_M|unsloth/Qwen4-35B-A3B-GGUF|Q4_K_M|32.77|20480|3.0|1|56|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'kwaipilot-kat-coder-v2.5-dev|Kwaipilot_KAT-Coder-V2.5-Dev (MoE)|hf.co/bartowski/Kwaipilot_KAT-Coder-V2.5-Dev-GGUF:Q4_K_M|bartowski/Kwaipilot_KAT-Coder-V2.5-Dev-GGUF|Q4_K_M|19.92|20480|3.9|1|49|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'qwen3-coder-30b-a3b-instruct|Qwen3-Coder-30B-A3B-Instruct (MoE)|qwen3-coder:30b|unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF|Q4_K_M|17.28|98304|3.0|1|45|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'qwen3.6-35b-a3b-mtp|Qwen3.6-35B-A3B-MTP (MoE)|hf.co/unsloth/Qwen3.6-35B-A3B-MTP-GGUF:Q4_K_M|unsloth/Qwen3.6-35B-A3B-MTP-GGUF|Q4_K_M|21.11|20480|3.0|1|35|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'qwen3.8-27b|Qwen3.8-27B (dense)|hf.co/unsloth/Qwen3.8-27B-GGUF:Q4_K_M|unsloth/Qwen3.8-27B-GGUF|Q4_K_M|15.43|65536|27.3|0|27|Dense. Has a tool-calling chat template; reliability unverified.'
'inkling-2-mini|Inkling-2-Mini (MoE)|hf.co/unsloth/Inkling-2-Mini-GGUF:Q4_K_M|unsloth/Inkling-2-Mini-GGUF|Q4_K_M|15.47|98304|3.7|1|26|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'gemma-4-26b-a4b-it|gemma-4-26B-A4B-it (MoE)|hf.co/unsloth/gemma-4-26B-A4B-it-GGUF:Q4_K_M|unsloth/gemma-4-26B-A4B-it-GGUF|Q4_K_M|15.78|245760|4.0|1|25|MoE: all weights must fit in memory, few active params. Has a tool-calling chat template; reliability unverified.'
'gemma-4-12b-it|gemma-4-12b-it (dense)|hf.co/unsloth/gemma-4-12b-it-GGUF:Q4_K_M|unsloth/gemma-4-12b-it-GGUF|Q4_K_M|6.63|393216|11.9|0|11|Dense. Has a tool-calling chat template; reliability unverified.'
'mimo-v2.6-distill-qwen-9b|MiMo-V2.6-Distill-Qwen-9B (dense)|hf.co/bartowski/MiMo-V2.6-Distill-Qwen-9B-GGUF:Q4_K_M|bartowski/MiMo-V2.6-Distill-Qwen-9B-GGUF|Q4_K_M|5.44|32768|9.0|0|8|Dense. Has a tool-calling chat template; reliability unverified.'
'qwen3.5-9b|Qwen3.5-9B (dense)|hf.co/unsloth/Qwen3.5-9B-GGUF:Q4_K_M|unsloth/Qwen3.5-9B-GGUF|Q4_K_M|5.29|32768|9.0|0|8|Dense. Has a tool-calling chat template; reliability unverified.'
'nvidia-nemotron-3.5-bolt-e4b-4gb|NVIDIA-Nemotron-3.5-Bolt-E4B-4GB (dense)|hf.co/nvidia/NVIDIA-Nemotron-3.5-Bolt-E4B-4GB:Q4_K_M|nvidia/NVIDIA-Nemotron-3.5-Bolt-E4B-4GB|Q4_K_M|5.76|86016|7.5|0|7|Dense. Has a tool-calling chat template; reliability unverified.'
'nvidia-nemotron-3.5-bolt-e2b-2gb|NVIDIA-Nemotron-3.5-Bolt-E2B-2GB (dense)|hf.co/nvidia/NVIDIA-Nemotron-3.5-Bolt-E2B-2GB:Q4_K_M|nvidia/NVIDIA-Nemotron-3.5-Bolt-E2B-2GB|Q4_K_M|3.81|35840|4.6|0|4|Dense. Has a tool-calling chat template; reliability unverified.'
'qwen3-4b-instruct-2507|Qwen3-4B-Instruct-2507 (dense)|hf.co/unsloth/Qwen3-4B-Instruct-2507-GGUF:Q4_K_M|unsloth/Qwen3-4B-Instruct-2507-GGUF|Q4_K_M|2.33|147456|4.0|0|4|Dense. Has a tool-calling chat template; reliability unverified.'
'qwen3.5-4b|Qwen3.5-4B (dense)|hf.co/unsloth/Qwen3.5-4B-GGUF:Q4_K_M|unsloth/Qwen3.5-4B-GGUF|Q4_K_M|2.55|32768|4.2|0|4|Dense. Has a tool-calling chat template; reliability unverified.'
)

CAND=("${TABLE[@]}")
ONLINE_NOTE=""
ONLINE_ADDED=0
declare -A DL=()

# --online: the built-in table is NOT used. Candidates come straight from the Hugging Face API:
#   1. list the most downloaded and the currently trending (new releases) GGUF repos, plus a
#      "coder" search, from trusted publishers;
#   2. keep only repos whose GGUF chat template mentions tools (tool calling is possible at all),
#      3-250B params, no uncensored/abliterated re-tunes, one repo per model family;
#   3. for the finalists read the EXACT size of the Q4_K_M file(s) from the repo file tree and the
#      KV-cache size from the base model's config.json (layers x kv_heads x head_dim; MLA and
#      linear-attention models are handled; falls back to a rough per-parameter estimate).
# Any failure falls back to the built-in table.
# "quality" for ranking is a heuristic (total params, +15 for coder models), NOT a benchmark.
if [ "$ONLINE" -eq 1 ]; then
  if ! have curl || ! have jq; then
    ONLINE_NOTE="--online needs curl and jq; using the built-in table"
  else
    HF_URL="https://huggingface.co"
    HF_PUBLISHERS='unsloth|Qwen|bartowski|lmstudio-community|ggml-org|mistralai|google|openai|zai-org|nvidia|meta-llama|deepseek-ai'
    _gv="$(awk -v m="$VRAM_BUDGET_MIB" 'BEGIN{printf "%.3f", m/1024}')"
    _gr="$(awk -v m="$RAM_BUDGET_MIB" 'BEGIN{printf "%.3f", m/1024}')"
    _raw=""
    for _q in "downloads:" "downloads:coder" "trendingScore:"; do
      _sort="${_q%%:*}"; _term="${_q#*:}"
      _url="$HF_URL/api/models?filter=gguf&sort=$_sort&direction=-1&limit=100&expand[]=gguf&expand[]=downloads&expand[]=cardData${_term:+&search=$_term}"
      _resp="$(curl -fsS -g -m 30 "$_url" 2>/dev/null || true)"
      [ -n "$_resp" ] || continue
      _raw+="$(printf '%s' "$_resp" | jq -r --arg pub "^($HF_PUBLISHERS)/" '
        .[]? | select(.id | test($pub))
        | select(.id | test("abliterated|uncensored|heretic|jailbreak|nsfw|unbound|uncen"; "i") | not)
        | select(.id | test("[-_](VL|OCR|ASR|TTS)([-_]|$)|vision|embed"; "i") | not)
        | select((.gguf.total // 0) >= 3e9 and (.gguf.total // 0) <= 250e9)
        | select((.gguf.chat_template // "") | test("tools"))
        | [.id, (.downloads // 0), (.gguf.total / 1e9), (.gguf.architecture // ""),
           ((.cardData.base_model | if type == "array" then .[0] else . end) // "")] | @tsv' 2>/dev/null || true)"$'\n'
    done
    if [ -z "${_raw//[$'\n ']/}" ]; then
      ONLINE_NOTE="Hugging Face API unreachable or returned nothing; using the built-in table"
    else
      # one repo per family (most downloaded first), bucket by rough fit, rank by the size heuristic
      declare -A _fam=()
      _gpu_l=(); _part_l=(); _safe_l=()
      while IFS=$'\t' read -r _id _dl _pb _arch _base; do
        [ -n "$_id" ] || continue
        _f="$(printf '%s' "${_base:-${_id##*/}}" | tr 'A-Z' 'a-z' | sed 's/-gguf$//; s/.*\///')"
        [ -z "${_fam[$_f]:-}" ] || continue
        _fam[$_f]=1
        _w0="$(awk -v p="$_pb" 'BEGIN{printf "%.2f", p*1e9*4.85/8/1073741824}')"
        _sc="$(printf '%s' "$_id" | awk -v p="$_pb" '{s=p; if (tolower($0) ~ /code/) s+=15; if (s>100) s=100; printf "%d", s}')"
        _row="$_sc|$_id|$_dl|$_pb|$_arch|$_base"
        if awk -v w="$_w0" -v v="$_gv" 'BEGIN{exit !(v>0 && w*1.25<=v)}'; then _gpu_l+=("$_row")
        elif awk -v w="$_w0" -v v="$_gv" -v r="$_gr" 'BEGIN{exit !(w*1.1<=v+r)}'; then
          _part_l+=("$_row")
          # comfortable fit (room for the KV cache): keeps the shortlist useful on small machines
          if awk -v w="$_w0" -v v="$_gv" -v r="$_gr" 'BEGIN{exit !(w*1.4<=v+r)}'; then _safe_l+=("$_row"); fi
        fi
      done < <(printf '%s' "$_raw" | sort -t$'\t' -k2,2nr)
      _fin=()
      while IFS= read -r _l; do [ -n "$_l" ] && _fin+=("$_l"); done < <({ printf '%s\n' "${_gpu_l[@]+"${_gpu_l[@]}"}" | sort -t'|' -k1,1nr | head -6; printf '%s\n' "${_part_l[@]+"${_part_l[@]}"}" | sort -t'|' -k1,1nr | head -6; printf '%s\n' "${_safe_l[@]+"${_safe_l[@]}"}" | sort -t'|' -k1,1nr | head -4; } | awk '!seen[$0]++')
      ONLINE_CAND=()
      for _row in "${_fin[@]+"${_fin[@]}"}"; do
        IFS='|' read -r _sc _id _dl _pb _arch _base <<<"$_row"
        # exact size of the Q4_K_M file(s) (sharded models: sum of all shards)
        _bytes="$(curl -fsS -m 20 "$HF_URL/api/models/$_id/tree/main?recursive=true" 2>/dev/null \
          | jq '[.[]? | select(.type=="file" and (.path|test("Q4_K_M.*\\.gguf$")) and (.path|test("mmproj|mtp";"i")|not))]
              | group_by(.path | sub("-[0-9]+-of-[0-9]+\\.gguf$"; ".gguf"))
              | map({ud: (.[0].path|test("UD-")), s: (map(.size)|add)}) | sort_by(.ud, .s) | (.[0].s // 0)' 2>/dev/null || echo 0)"
        [ "${_bytes:-0}" -gt 0 ] 2>/dev/null || continue
        _w="$(awk -v b="$_bytes" 'BEGIN{printf "%.2f", b/1073741824}')"
        # KV bytes/token and expert fraction from the base model's config.json
        _kvb=0; _frac=""; _src="estimated from the parameter count"
        if [ -n "$_base" ]; then
          _cfg="$(curl -fsS -m 15 "$HF_URL/$_base/raw/main/config.json" 2>/dev/null || true)"
          if [ -n "$_cfg" ]; then
            IFS=$'\t' read -r _kvb _frac < <(printf '%s' "$_cfg" | jq -r '
              (.text_config // .) as $c
              | ($c.num_hidden_layers // $c.n_layer // 0) as $L
              | (if ($c.layer_types | type) == "array" then ([$c.layer_types[] | select(. != "linear_attention")] | length) else $L end) as $LA
              | ($c.num_attention_heads // 0) as $H
              | ($c.num_key_value_heads // $H) as $KV
              | ($c.head_dim // (if $H > 0 then (($c.hidden_size // 0) / $H) else 0 end)) as $D
              | (if $c.kv_lora_rank then (2 * ($c.kv_lora_rank + ($c.qk_rope_head_dim // 0)) * $L) else ($LA * $KV * $D * 4) end | floor) as $kv
              | (($c.num_experts // $c.num_local_experts // $c.n_routed_experts // 0) as $E
                 | if $E > 0 then (($c.num_experts_per_tok // 1) / $E) else "" end) as $fr
              | [$kv, $fr] | @tsv' 2>/dev/null || echo "0	") || true
            [ "${_kvb:-0}" -gt 0 ] 2>/dev/null && _src="read from $_base config.json" || _kvb=0
          fi
        fi
        _act="$(printf '%s' "$_id" | sed -n 's/.*-A\([0-9.]*\)B.*/\1/p')"
        if [ -n "$_act" ]; then _moe=1
        elif [ -n "$_frac" ]; then _moe=1; _act="$(awk -v p="$_pb" -v f="$_frac" 'BEGIN{printf "%.1f", p*(0.08+f)}')"
        else _moe=0; _act="$_pb"; fi
        if [ "$_kvb" -le 0 ]; then
          if [ "$_moe" -eq 1 ]; then _kvb="$(awk -v p="$_pb" 'BEGIN{printf "%d", 3400*p}')"; else _kvb="$(awk -v p="$_pb" 'BEGIN{printf "%d", 8192*p}')"; fi
        fi
        DL["$_id"]="$_dl"
        _nm="${_id##*/}"; _nm="${_nm%-GGUF}"
        ONLINE_CAND+=("online|$_nm$( [ "$_moe" -eq 1 ] && echo ' (MoE)' || echo ' (dense)')|hf.co/$_id:Q4_K_M|$_id|Q4_K_M|$_w|$_kvb|$_act|$_moe|$_sc|Live from the Hugging Face API: Q4_K_M size is the real file size, KV cache $_src. A tool-calling chat template is present, but real tool-call reliability is unverified.")
      done
      if [ "${#ONLINE_CAND[@]}" -eq 0 ]; then
        ONLINE_NOTE="Hugging Face API returned no usable Q4_K_M model for this hardware; using the built-in table"
      else
        CAND=("${ONLINE_CAND[@]}")
        [ -z "${HWCHECK_DUMP_CAND:-}" ] || { printf "%s\n" "${ONLINE_CAND[@]}"; exit 0; }   # dev hook: dump rows for refreshing TABLE
        ONLINE_ADDED="${#ONLINE_CAND[@]}"
        ONLINE_NOTE="Hugging Face API: $ONLINE_ADDED model(s) evaluated live (built-in table not used)"
      fi
    fi
  fi
fi

# ---------------------------------------------------------------- evaluation
GIB_VRAM="$(awk -v m="$VRAM_BUDGET_MIB" 'BEGIN{printf "%.3f", m/1024}')"
GIB_RAM="$(awk -v m="$RAM_BUDGET_MIB" 'BEGIN{printf "%.3f", m/1024}')"
PICKS=()   # entries: modeRank|quality|need|mode|speed|tight|record
_all=()
for _c in "${CAND[@]}"; do
  IFS='|' read -r _k _dn _ot _hf _q _w _kv _act _moe _ql _note <<<"$_c"
  _res="$(awk -v w="$_w" -v kv="$_kv" -v ctx="$CTX" -v v="$GIB_VRAM" -v r="$GIB_RAM" -v act="$_act" -v moe="$_moe" 'BEGIN{
    need=(w + kv*ctx/1073741824)*1.10
    mode="none"; rank=9
    if (v>0 && need<=v) { mode="GPU"; rank=0 }
    else if (v>=2 && need<=v+r) { mode="PARTIAL"; rank=1 }
    else if (need<=r) { mode="CPU"; rank=2 }
    a=act*0.6   # GiB read per token (Q4_K_M)
    if (mode=="GPU") speed="fast"
    else if (a<=2.5) speed="usable"
    else if (a<=7) speed="slow"
    else speed="very slow"
    tight=0
    if (mode=="GPU" && need>0.9*v) tight=1
    if (mode=="PARTIAL" && need>0.9*(v+r)) tight=1
    if (mode=="CPU" && need>0.9*r) tight=1
    printf "%.2f|%s|%d|%s|%d", need, mode, rank, speed, tight }')"
  IFS='|' read -r _need _mode _rank _speed _tight <<<"$_res"
  _all+=("$_rank|$_ql|$_need|$_mode|$_speed|$_tight|$_c")
done

# sort: mode rank asc, quality desc
SORTED=()
while IFS= read -r _l; do [ -n "$_l" ] && SORTED+=("$_l"); done < <(printf '%s\n' "${_all[@]}" | sort -t'|' -k1,1n -k2,2nr)

CHOSEN=()
_fitting=()
for _s in "${SORTED[@]}"; do
  IFS='|' read -r _rank _ql _need _mode _speed _tight _rest <<<"$_s"
  [ "$_mode" != "none" ] && _fitting+=("$_s")
done
# in PARTIAL/CPU mode drop "very slow" models while something better exists
_usable=()
for _s in "${_fitting[@]+"${_fitting[@]}"}"; do
  IFS='|' read -r _rank _ql _need _mode _speed _tight _rest <<<"$_s"
  if [ "$_mode" != "GPU" ] && [ "$_speed" = "very slow" ]; then continue; fi
  _usable+=("$_s")
done
if [ "${#_usable[@]}" -eq 0 ]; then _usable=("${_fitting[@]+"${_fitting[@]}"}"); fi
# with >= 2 GPU-resident models keep only those; otherwise fill up with partial-offload / CPU picks (sorted after GPU ones)
_hasgpu=0
for _s in "${_usable[@]+"${_usable[@]}"}"; do case "$_s" in 0\|*) _hasgpu=$((_hasgpu + 1)) ;; esac; done
for _s in "${_usable[@]+"${_usable[@]}"}"; do
  if [ "$_hasgpu" -ge 2 ]; then case "$_s" in 0\|*) ;; *) continue ;; esac; fi
  CHOSEN+=("$_s")
  [ "${#CHOSEN[@]}" -ge 4 ] && break
done

# smallest fitting model with tool calling for an optional HAIKU alias
SMALL_TAG=""
for _s in "${_usable[@]+"${_usable[@]}"}"; do
  IFS='|' read -r _rank _ql _need _mode _speed _tight _k _dn _ot _rest <<<"$_s"
  case "$_ot" in qwen3:4b) SMALL_TAG="$_ot" ;; esac
done

# ---------------------------------------------------------------- JSON output
if [ "$JSON" -eq 1 ]; then
  if have jq; then
    _picks_json="[]"
    if [ "${#CHOSEN[@]}" -gt 0 ]; then
      _picks_json="$(for _s in "${CHOSEN[@]}"; do
        IFS='|' read -r _rank _ql _need _mode _speed _tight _k _dn _ot _hf _qn _w _kv _act _moe _q2 _note <<<"$_s"
        jq -n --arg name "$_dn" --arg tag "$_ot" --arg hf "https://huggingface.co/$_hf" --arg quant "$_qn" \
          --argjson need "$_need" --arg mode "$_mode" --arg speed "$_speed" \
          '{name:$name, ollama_tag:$tag, hf_url:$hf, quant:$quant, est_memory_gib:$need, mode:$mode, speed:$speed}'
      done | jq -s '.')"
    fi
    jq -n \
      --arg os "$OS_NAME" --arg kernel "$KERNEL" --arg cpu "$CPU_MODEL" \
      --argjson phys "$CPU_PHYS" --argjson logical "$CPU_LOGICAL" \
      --argjson ram_total "$RAM_TOTAL_MIB" --argjson ram_avail "$RAM_AVAIL_MIB" --argjson swap "$SWAP_MIB" \
      --argjson disk_free "$DISK_FREE_MIB" \
      --arg gpu_vendor "$GPU_VENDOR" --arg gpu_name "$GPU_NAME" \
      --argjson vram_total "$VRAM_TOTAL_MIB" --argjson vram_used "$VRAM_USED_MIB" \
      --arg nv_driver "$NV_DRIVER" --arg cuda "$NV_CUDA" \
      --argjson docker "$DOCKER_PRESENT" --argjson nv_runtime "$NV_RUNTIME" --argjson nv_toolkit "$NV_TOOLKIT" \
      --argjson display "$HAS_DISPLAY" --argjson ctx "$CTX" \
      --argjson res_ram "$RES_RAM_MIB" --argjson res_vram "$RES_VRAM_MIB" \
      --argjson ram_budget "$RAM_BUDGET_MIB" --argjson vram_budget "$VRAM_BUDGET_MIB" \
      --argjson threads "$CPU_THREADS_USABLE" --argjson picks "$_picks_json" \
      '{os:$os, kernel:$kernel,
        cpu:{model:$cpu, physical_cores:$phys, logical_cores:$logical, usable_threads:$threads},
        ram_mib:{total:$ram_total, available:$ram_avail, swap:$swap},
        disk_free_mib:$disk_free,
        gpu:{vendor:$gpu_vendor, name:$gpu_name, vram_total_mib:$vram_total, vram_used_mib:$vram_used,
             nvidia_driver:$nv_driver, cuda:$cuda, display_on_gpu:($display==1)},
        docker:{present:($docker==1), nvidia_runtime:($nv_runtime==1), nvidia_container_toolkit:($nv_toolkit==1)},
        budget:{context_tokens:$ctx, reserve_ram_mib:$res_ram, reserve_vram_mib:$res_vram,
                ram_budget_mib:$ram_budget, vram_budget_mib:$vram_budget},
        picks:$picks}'
  else
    _p=""
    for _s in "${CHOSEN[@]+"${CHOSEN[@]}"}"; do
      IFS='|' read -r _rank _ql _need _mode _speed _tight _k _dn _ot _hf _qn _rest <<<"$_s"
      _p="${_p:+$_p,}{\"ollama_tag\":\"$(json_str "$_ot")\",\"hf_repo\":\"$(json_str "$_hf")\",\"quant\":\"$(json_str "$_qn")\",\"est_memory_gib\":$_need,\"mode\":\"$_mode\"}"
    done
    printf '{"os":"%s","cpu":"%s","logical_cores":%s,"ram_total_mib":%s,"ram_available_mib":%s,"gpu":"%s","vram_total_mib":%s,"vram_budget_mib":%s,"ram_budget_mib":%s,"context_tokens":%s,"picks":[%s]}\n' \
      "$(json_str "$OS_NAME")" "$(json_str "$CPU_MODEL")" "$CPU_LOGICAL" "$RAM_TOTAL_MIB" "$RAM_AVAIL_MIB" \
      "$(json_str "$GPU_NAME")" "$VRAM_TOTAL_MIB" "$VRAM_BUDGET_MIB" "$RAM_BUDGET_MIB" "$CTX" "$_p"
  fi
  exit 0
fi

# ---------------------------------------------------------------- report
printf '%sclaude-docker hardware check%s  %s(read-only; nothing is downloaded)%s\n' "$C_B" "$C_0" "$C_D" "$C_0"

section "Hardware"
row "OS" "${DISTRO:+$DISTRO, }$OS_NAME $KERNEL ($ARCH)"
row "CPU" "$CPU_MODEL"
row "Cores" "$CPU_PHYS physical / $CPU_LOGICAL logical"
row "RAM" "$(gib "$RAM_TOTAL_MIB") GiB total, $(gib "$RAM_AVAIL_MIB") GiB available now"
if [ "$SWAP_MIB" -gt 0 ]; then row "Swap" "$(gib "$SWAP_MIB") GiB"; else row "Swap" "none"; fi
row "Disk (models)" "$(gib "$DISK_FREE_MIB") GiB free at $DISK_PATH (Ollama data dir: $OLLAMA_DIR)"
if [ "$N_GPUS" -eq 0 ]; then
  if [ "$OS_NAME" = "Linux" ]; then
    row "GPU" "none detected$( [ "$LSPCI_OK" -eq 1 ] || printf ' (lspci not found, detection is limited)')"
  elif [ "$OS_NAME" = "Darwin" ]; then
    row "GPU" "unsupported platform for GPU detection (Apple Silicon uses unified memory; Docker containers cannot use it)"
  else
    row "GPU" "unsupported platform for GPU detection"
  fi
else
  _i=1
  for _g in "${GPUS[@]}"; do
    IFS='|' read -r _gv _gn _gt _gu _gi _gd <<<"$_g"
    _kind="discrete"; [ "$_gi" = "1" ] && _kind="integrated"
    [ "$_gv" = "other" ] && _kind="unknown type"
    if [ "${_gt:-0}" -gt 0 ] 2>/dev/null; then
      row "GPU $_i" "$_gn  [$_gv, $_kind, $(gib "$_gt") GiB VRAM, $(gib "$_gu") GiB in use]"
    else
      row "GPU $_i" "$_gn  [$_gv, $_kind, VRAM unknown]"
    fi
    _i=$((_i + 1))
  done
fi
row "Display" "$( [ "$HAS_DISPLAY" = "1" ] && echo 'yes (desktop session detected)' || echo 'no display detected')"
for _n in "${GPU_NOTES[@]+"${GPU_NOTES[@]}"}"; do warn "$_n"; done

section "Drivers / Docker"
if [ "$NV_SMI" -eq 1 ]; then
  row "NVIDIA driver" "${NV_DRIVER:-unknown}${NV_CUDA:+, CUDA $NV_CUDA}"
else
  row "NVIDIA driver" "not found (nvidia-smi missing or no NVIDIA GPU)"
fi
if [ "$ROCM_SMI" -eq 1 ]; then row "ROCm" "rocm-smi found"; else row "ROCm" "rocm-smi not found"; fi
row "Docker" "$DOCKER_STATE${DOCKER_RUNTIMES:+; runtimes: $DOCKER_RUNTIMES}"
if [ "$NV_RUNTIME" -eq 1 ]; then row "Docker nvidia rt" "registered"; else row "Docker nvidia rt" "not registered"; fi
if [ "$NV_TOOLKIT" -eq 1 ]; then row "nvidia-ctk" "nvidia-container-toolkit found"; else row "nvidia-ctk" "nvidia-container-toolkit not found"; fi
row "Ollama on :11434" "$OLLAMA_UP"
if [ "$GPU_VENDOR" = "nvidia" ] && [ "$VRAM_TOTAL_MIB" -gt 0 ]; then
  if [ "$DOCKER_PRESENT" -eq 0 ]; then
    warn "NVIDIA GPU present but Docker was not found; the Ollama container cannot use the GPU"
  elif [ "$NV_RUNTIME" -eq 0 ] && [ "$DOCKER_STATE" = "running" ]; then
    warn "Docker has no 'nvidia' runtime: install nvidia-container-toolkit and run 'sudo nvidia-ctk runtime configure --runtime=docker' + restart Docker, or the container falls back to CPU"
  fi
elif [ "$GPU_VENDOR" = "amd" ] && [ "$VRAM_TOTAL_MIB" -gt 0 ]; then
  warn "AMD GPU: the container needs the ROCm build of Ollama (ollama/ollama:rocm) and /dev/kfd + /dev/dri passthrough"
fi

section "Budget (headroom left for the browser and the code editor)"
row "Target context" "$CTX tokens (Claude Code needs a large context; change with --ctx)"
[ "$CTX" -ge 32768 ] || warn "Context below 32k: Claude Code's prompt and tool output may not fit; expect truncation or errors"
row "RAM reserve" "$(gib "$RES_RAM_MIB") GiB$( [ -n "$RESERVE_RAM_GIB" ] && echo ' (--reserve-ram)' || echo ' = max(6 GiB, 25% of RAM)')"
row "RAM budget" "$(gib "$RAM_BUDGET_MIB") GiB = min(total - reserve, available now)"
if [ "$VRAM_TOTAL_MIB" -gt 0 ]; then
  row "VRAM reserve" "$(gib "$RES_VRAM_MIB") GiB$( [ -n "$RESERVE_VRAM_GIB" ] && echo ' (--reserve-vram)' || { [ "$HAS_DISPLAY" = "1" ] && echo ' (GPU also drives a display)' || echo ' (headless)'; })"
  row "VRAM budget" "$(gib "$VRAM_BUDGET_MIB") GiB = min(total - reserve, free now)"
else
  row "VRAM budget" "0 GiB (no usable discrete GPU memory detected)"
fi
row "CPU threads" "$CPU_THREADS_USABLE of $CPU_LOGICAL usable (2 left for the desktop)"
if [ "$VRAM_BUDGET_MIB" -ge 2048 ]; then
  _mode_txt="GPU-resident if the model fits the VRAM budget, otherwise partial offload into RAM"
elif [ "$VRAM_TOTAL_MIB" -gt 0 ]; then
  _mode_txt="VRAM budget too small for useful offload: CPU-only (RAM)"
else
  _mode_txt="CPU-only (RAM)"
fi
row "Mode" "$_mode_txt"
[ "$DISK_FREE_MIB" -ge 20480 ] || warn "Less than 20 GiB free for models: pick a smaller model or move OLLAMA_HOME to a bigger disk"
[ "$RAM_TOTAL_MIB" -gt 0 ] || warn "Could not read the total RAM; recommendations are unreliable"
[ -z "$ONLINE_NOTE" ] || row "Online" "$ONLINE_NOTE"

section "Recommendations (Q4_K_M-class quantization, ~$CTX tokens context, f16 KV cache)"
if [ "${#CHOSEN[@]}" -eq 0 ]; then
  printf '  %sNo model in the table fits the current budget.%s\n' "$C_R" "$C_0"
  printf '  Close memory-hungry apps, lower --reserve-ram / --ctx, or use a remote provider (see the ollama/openai profiles).\n'
else
  _n=1
  for _s in "${CHOSEN[@]}"; do
    IFS='|' read -r _rank _ql _need _mode _speed _tight _k _dn _ot _hf _qn _w _kv _act _moe _q2 _note <<<"$_s"
    _kvgib="$(awk -v kv="$_kv" -v ctx="$CTX" 'BEGIN{printf "%.1f", kv*ctx/1073741824}')"
    case "$_mode" in GPU) _col="$C_G" ;; PARTIAL) _col="$C_Y" ;; *) _col="$C_R" ;; esac
    _dl=""; [ -z "${DL[$_hf]:-}" ] || _dl=", ${DL[$_hf]} downloads"
    printf '\n  %s%d. %s%s\n' "$C_B" "$_n" "$_dn" "$C_0"
    printf '     %-10s %s\n' "Ollama" "ollama pull $_ot"
    case "$_ot" in
      hf.co/*) ;;
      *) if [ "$_qn" = "Q4_K_M" ]; then
           printf '     %-10s %s\n' "or from HF" "ollama pull hf.co/$_hf:$_qn   (community GGUF of the same model)"
         fi ;;
    esac
    printf '     %-10s %s\n' "HF repo" "https://huggingface.co/$_hf"
    printf '     %-10s %s\n' "Quant" "$_qn${_dl}"
    printf '     %-10s %s GiB (weights %s + KV %s at %s ctx, +10%%)\n' "Memory" "$_need" "$_w" "$_kvgib" "$CTX"
    printf '     %-10s %s%s%s, speed: %s%s\n' "Mode" "$_col" "$_mode" "$C_0" "$_speed" "$( [ "$_tight" = "1" ] && echo ' (tight fit, little spare room)' || true)"
    printf '     %-10s %s\n' "Note" "$_note"
    case "$_mode" in
      PARTIAL) printf '     %s! part of the model runs from system RAM/CPU: expect much lower tokens/s than a GPU-resident model%s\n' "$C_Y" "$C_0" ;;
      CPU) printf '     %s! CPU-only inference: slow, long prompts take minutes to process%s\n' "$C_Y" "$C_0" ;;
    esac
    _n=$((_n + 1))
  done
  printf '\n  %sHonest caveat:%s Claude Code relies on reliable tool calling and long context. Local models, and\n' "$C_B" "$C_0"
  printf '  anything under ~30B parameters in particular, are noticeably weaker than cloud Claude and may loop,\n'
  printf '  produce malformed tool calls or lose track of long tasks.\n'

  # ----------------------------------------------------- env block
  IFS='|' read -r _rank _ql _need _mode _speed _tight _k _dn _TOP _hf _rest <<<"${CHOSEN[0]}"
  printf '\n%s== Ready-to-paste block for .env.ollama.local (top pick) ==%s\n' "$C_B$C_C" "$C_0"
  printf 'OLLAMA_MODEL=%s\n' "$_TOP"
  printf 'ANTHROPIC_MODEL=%s\n' "$_TOP"
  printf 'ANTHROPIC_DEFAULT_OPUS_MODEL=%s\n' "$_TOP"
  printf 'ANTHROPIC_DEFAULT_SONNET_MODEL=%s\n' "$_TOP"
  printf 'ANTHROPIC_DEFAULT_HAIKU_MODEL=%s\n' "$_TOP"
  printf 'OLLAMA_CONTEXT_LENGTH=%s\n' "$CTX"
  printf '%s# HAIKU uses the same tag on purpose: a different tag would load a second model into memory.%s\n' "$C_D" "$C_0"
  if [ -n "$SMALL_TAG" ] && [ "$SMALL_TAG" != "$_TOP" ]; then
    printf '%s# Only if you have spare memory for a second resident model: ANTHROPIC_DEFAULT_HAIKU_MODEL=%s%s\n' "$C_D" "$SMALL_TAG" "$C_0"
  fi
  printf '%s# OLLAMA_CONTEXT_LENGTH is read by the Ollama server (default is 4k below 24 GiB VRAM, too small for Claude Code).%s\n' "$C_D" "$C_0"
  printf '%s# Optional, saves memory: OLLAMA_FLASH_ATTENTION=1 and OLLAMA_KV_CACHE_TYPE=q8_0 (halves the KV cache).%s\n' "$C_D" "$C_0"
fi
printf '\n'
