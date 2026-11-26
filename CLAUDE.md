# Working in this repo

- The repo root is the mod folder (`mod.toml`, `init.lua`). `make install` links it into the client's mods folder
  (`~/.local/share/vana-client/mods/screenshotter` on Linux, `~/Library/Application Support/vana-client/mods/screenshotter`
  on macOS), so an edit is live after `/lua reload screenshotter` in game; tell the user when one is needed.
- `make check` before handing over: `luac -p init.lua` (Homebrew's Lua is 5.5, the client runs 5.4: avoid 5.5-only
  syntax), `tools/check-globals.sh` (every global must be the client's API or Lua's) and `tools/check.py` on
  `mod.toml`, which enforces the client's setting rules.
- The API is vana-client's: `../vana-client/docs/modding/reference/` (our fork, delphyne/vana-client; upstream
  lenonk/vana-client). Its bundled `screen-capture` mod is the closest example. `client.screenshot` saves the next
  frame after the game UI and the modern layer are drawn, so the shot has every visible UI element.
- Never stop or restart the user's running game without asking.
