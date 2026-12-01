# Working in this repo

- The repo root is the mod folder (`mod.toml`, `init.lua`). `make install` links it into the client's mods folder
  (`~/.local/share/vana-client/mods/mod-dev-utils` on Linux, `~/Library/Application Support/vana-client/mods/mod-dev-utils`
  on macOS), so an edit is live after `/lua reload mod-dev-utils` in game; tell the user when one is needed.
- `make check` before handing over: `luac -p init.lua` (Homebrew's Lua is 5.5, the client runs 5.4: avoid 5.5-only
  syntax), `tools/check-globals.sh` (every global must be the client's API or Lua's) and `tools/check.py` on
  `mod.toml`, which enforces the client's setting rules.
- The API is vana-client's: `../vana-client/docs/modding/reference/` (our fork, delphyne/vana-client; upstream
  lenonk/vana-client). Its bundled `screen-capture` mod is the closest example. `client.screenshot` saves the next
  frame after the game UI and the modern layer are drawn, so the shot has every visible UI element.
- The mod was `screenshotter` (repo `vana-client-screenshotter`) until 2026-11-30. `/ss`, `//screenshot`, the
  `screenshots/screenshotter/` folder and the "Screenshotter:" chat line keep the old name on purpose: the user asked
  for the existing command to stay as it was.
- `/showfps` counts `frame` events over half a second (`dt` is the seconds since the frame before) and draws the
  number with `hud.text` in the upper left corner. It is off when the mod loads.
- `/evlog` prints what events (cutscenes, NPC talks) do: the client's `event_start` / `event_end` (in our fork from
  2026-11-30, branch `mod-event-events`; a client without them never raises them, and `events.on` takes any name),
  `zone_text`, `zone_change`, and each new message page and menu, found by reading `game.event()` every frame while
  the log is on (they have no event of their own). It is off when the mod loads. `/evlog <note>` prints a mark
  line and does not switch it. It was written to check the two
  events in game and is meant for the cutscene browser and the Spoken port; it declares no permission, so it does
  not hook packets.
- Never stop or restart the user's running game without asking.
