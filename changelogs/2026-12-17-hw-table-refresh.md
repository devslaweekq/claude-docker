# Changelog

## [1.7.3] - 2026-12-17

### Changed

- `hw-check.sh` built-in model table is replaced with a snapshot of live `--online` results (2026-12-17): Qwen3-Coder-Next, Qwen4-35B-A3B, Qwen3.6, Qwen3.8, KAT-Coder, Qwen3-Coder-30B, gemma-4, Nemotron 3.5, Qwen3.5 and others, with real Q4_K_M file sizes and KV sizes from `config.json`. It stays the offline fallback; roleplay/community re-tunes were left out.
- `--online` also queries the Hugging Face "trending" list, so brand-new releases with few downloads show up, not only the all-time most downloaded repos.

### Fixed

- `--online` summed every `Q4_K_M` variant in a repo (plain and `UD-`), doubling the weights of some models, and counted MTP helper files; it now takes one variant (plain preferred, shards summed) and skips `mmproj`/`mtp` files.
- The "coder" ranking bonus never applied on systems whose `awk` is mawk (`IGNORECASE` is gawk-only); it now uses `tolower`.

### Added

- Hidden dev hook `HWCHECK_DUMP_CAND=1` (with `--online`): prints the live candidate rows and exits; used to re-snapshot the table.
