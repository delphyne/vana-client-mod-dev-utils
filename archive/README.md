# Archived commands

Test commands written to check one client change in game, kept here once that change is merged. The mod does not
load anything in this folder, and `make check` does not read it.

| Command | File | Written for | Archived |
| --- | --- | --- | --- |
| `/spritetest` | `spritetest.lua`, `spritetest.toml` | `hud.image`'s game sprites and `hud.sprite_info`, vana-client PR #439 (merged) | 1.8.0 |

To bring one back: move its `.lua` back to the top, add `require("<name>")` at the end of `init.lua`, copy its
`.toml` section into `mod.toml`, and add the file to the lists in the Makefile's `check` and in
`tools/check-globals.sh`.
