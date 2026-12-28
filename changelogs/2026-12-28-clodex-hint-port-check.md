# Changelog — clodex: debug-shell hint without ss

## [1.8.5] - 2026-12-28

### Fixed

- The debug-shell hint used `ss -ltnp` to check the OAuth callback port, but the slim image ships neither `iproute2` nor `sudo`, so the command could never run there. Replaced with a dependency-free check that works in any image: `timeout 1 bash -c '</dev/tcp/127.0.0.1/1455' && echo "1455 BUSY" || echo "1455 free"`.

### Changed

- Menu banner subtitles are back to no trailing space (the padding experiment from 1.8.4 is reverted in `menu.sh` and the clodex hints).
