# Changelog

## [1.7.2] - 2026-12-17

### Changed

- `launcher --hw --online` no longer merges Hugging Face results into the hand-written model table; it ignores the table and evaluates live repos only. Candidates are the most downloaded GGUF repos (plus a `coder` search) from trusted publishers, limited to 3-250B params, with a tool-calling chat template, no uncensored re-tunes, one repo per model family. For the shortlist the real Q4_K_M file size (all shards) comes from the repo file tree and the KV cache from the base model's `config.json` (MLA and linear-attention models handled, per-parameter estimate as a fallback). Ranking is a size heuristic (+ coder bonus), not a benchmark.
- Without `--online` the built-in table is used exactly as before, and it is also the fallback when the API is unreachable, `curl`/`jq` are missing or nothing usable is found.
