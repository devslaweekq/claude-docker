# Changelog — adaptive menu header box

## [1.8.6] - 2026-12-28

### Fixed

- The menu header box now adapts to the longer of its two texts (never narrower than the classic 31) and keeps exactly one space between the longest text and the right border, so a full-width hint like the clodex `setup needed, see above` no longer touches the frame; the top/bottom borders and the `t.me` row follow the same width. Also fixes a bottom border that could render without its dashes when the box was redrawn (`$_dashes` was missing from the border `printf`).
