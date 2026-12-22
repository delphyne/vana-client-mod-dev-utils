# Working in this repo

- The repo root is the mod folder (`mod.toml`, `init.lua`). `make install` links it into the client's mods folder
  (`~/.local/share/vana-client/mods/mod-dev-utils` on Linux, `~/Library/Application Support/vana-client/mods/mod-dev-utils`
  on macOS), so an edit is live after `/lua reload mod-dev-utils` in game; tell the user when one is needed.
- `make check` before handing over: `luac -p` on `init.lua` and `cutscenes.lua` (Homebrew's Lua is 5.5, the client runs 5.4: avoid 5.5-only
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
- `/claude <text>` (`claude.lua`) is for the workspace's Claude session: a report in `files/claude/inbox/`, and
  with `/claude shot <text>` alone screenshots under `screenshots/claude/` (they freeze the game; without them the report has no `screenshots` or `shot_times`); replies are `.txt` files in `files/claude/outbox/`, and a `.ask` file there (JSON: `text`, `shots`, `every`)
  is a snapshot the session asks for (the same report, `asked = true`). A `.run` file there is lines the session
  runs for the player through `commands.run` (each shown in the chat log first; the mod answers with
  `files/claude/inbox/<name>.ran`, JSON `lines` of `{line, error}`); game commands need `automation`, which the
  manifest lists from 1.11.0 for that alone. Its other half is the
  workspace's `tools/claude_inbox.py`, and the workspace's settings sync never sends `files/claude/`. Keep the
  report's fields and paths in step with that script. Test: `tools/tests/claude_test.lua`.
- `archive/` holds test commands whose client change has merged (`/spritetest`). Nothing there is loaded or checked;
  `archive/README.md` says how to bring one back. Move `/audiotest` there once vana-client PR #440 merges.
- Never stop or restart the user's running game without asking.
- The local LandSandBoat server (`docker/compose.yml`, the Makefile's `lsb-*` and `gm` targets; README, "A local
  server") is for playing events with `!zone` / `!cs`. LSB's clone is in `~/.cache/vana-cutscenes/lsb` (`LSB_DIR`),
  outside this folder on purpose: the client links this folder as the mod. The image `vana-lsb/server:local` is built
  from that clone with LSB's `docker/ubuntu.Dockerfile`. Every container command goes through `$(DOCKER)`: `docker`,
  or `podman` where there is none (with docker-compose as `podman compose`'s provider); `tools/lsb-client.py` picks
  the same way from the `DOCKER` the Makefile exports; the compose project is `vana-lsb`, and its volumes
  (`vana-lsb_database`, `_certs`, `_navmeshes`, `_ximeshes`) hold everything that lasts. Ports are on 127.0.0.1
  only. `XI_LOGIN_VER_LOCK: 0` lets any client version in (LSB's `CLIENT_VER` moves with retail). The zone address
  the lobby hands the client is `zone_settings.zoneip`, 127.0.0.1 in LSB's SQL, which is the published UDP port.
  `make lsb-wipe` deletes the user's local characters: never run it without asking.
- `make lsb-play` (`tools/lsb-client.py`) is the headless way in: it makes the account `cutscenes` (password the
  same; fixed on purpose, the server is loopback only) with a JSON request to the auth port, the character with the
  client's own `login --create-char`, sets `chars.gmlevel`, and starts `vana-client play --credentials ...
  --character ...` with `FFXI_CONFIG` on a config copy in `~/.cache/vana-cutscenes/client`. The user asked
  (2026-12-01) that this login never reach their settings or the settings sync: `FFXI_CONFIG` moves the log, chat,
  pins and mod-data beside the copy, and the profile's `game/` is links to the real game folder with a `USER` of
  its own. The mods folder and `ui/` stay the user's. It never builds the client and refuses while one runs.
- `tools/lsb-blanks.py` (run by `make lsb-up`) writes the LSB module `blanks` into `~/.cache/vana-cutscenes/modules`
  (`LSB_MODULES`; the compose file mounts it and a generated `init.txt`, and cannot be read without that variable,
  so use the Makefile's `$(COMPOSE)`). It adds a blank NPC for each entity id in retail's per-zone name file (DAT
  0x1a40 + zone, 0x150db + zone from 256) that LSB's `data/zones/<zone>/npcs.yaml` and `mobs.yaml` lack. Found
  2026-12-01: `!cs 34` in zone 261 started the event, the client asked for index 0x258 for ever, and the map log
  said `Could not look up entity <600, 17846872>`. **It also moves LSB's NPCs to the game files' indexes**
  (2026-12-04; the user chose this over patching LSB for now, and means to send LSB proper fixes later with whatever
  else of this kind turns up). An event names its actors by index, and where LSB's indexes are behind the game's the
  part plays on the wrong NPC: Yorcia Weald (263) event 1 played Arciela (game 0x256, LSB 0x252) on a blank. `align`
  lines the NPC names up with the game's name list (an offset per NPC, the same over long runs; a zone is moved only
  when 3 more names line up than as it is) and each id an NPC moves to or from is written whole, with `null` for the
  keys the NPC that was there had (LSB merges RFC 7396). Nine zones on LSB beb27485: the seven Adoulin outdoor zones
  (offsets +1 to +4), Western Adoulin's last 13 and Legion B. Only `npcs.yaml` moves: monsters keep LSB's indexes,
  and a zone's `IDs.lua` numbers then point at other NPCs, which is fine for playing events and wrong for play. A
  zone whose move would land on LSB's monsters, or whose file has a line the reader does not know, is left and
  named on stderr. Tests: `tools/tests/test_lsb_blanks.py`. The module is read when xi_map starts, so `make lsb-up`
  keeps the digest of the module the map server started on (`.loaded` in the modules folder) and restarts a running
  map container whose module has changed since; with a client running it only says so, since the restart drops the
  session. Found 2026-12-13: the map server had been up since 12-04 on an older module, and Rala Waterways (258)
  event 0 played Yeggha Dolashi and Arciela on the wrong NPCs though the module on disk had them right.
  After a restart it waits for the map server's "ready to work" line and fails without it. **A zone's `transport.ship`
  (zone.yaml) names an NPC by id, and xi_map stops as it starts when that NPC is not there**, so the tool writes a
  zone.yaml patch with the ship's new id for a zone whose ship moved (four on 2026-12-13: Batallia Downs,
  Rolanberry Fields, Sauromugue Champaign, South Gustaberg; that day's first restart crash-looped on it). With the
  game's files of that day 33 zones move, not the nine of 12-04.
- `make catalogue` (`tools/catalogue.py`, tests in `tools/tests/`, run by `make check`) writes the git-ignored
  `data/catalogue.lua` for the cutscene browser from the clone's `scripts/missions`,
  `scripts/quests` and `scripts/zones`, without running Lua: a tokenizer and the stack of tables and functions around
  each call. Shape: `storylines[] = { id, name, kind, entries[] = { name, file, scenes[] } }`, `zones[id] = name`,
  `by_zone[id][] = scene + source` (`""` for the zone's own scripts); a scene is
  `{ zone, event, label, variants[] = { params, text_table?, args?, label? } }`. `params` has no trailing zeros
  and 0 for a parameter that is not a number or an enum (then `args` is the call's text). Enums come from
  `data/enums/*.yaml` (keys upper-cased under `meta.lua.table`) and `scripts/enum/*.lua`. An option table's `[0]` to
  `[7]` are the parameters and `text_table` the ninth (LSB's `lua_base_entity.cpp`); an onZoneIn gives a number or
  `{ event, text table, flags }` (`luautils.cpp`). The tests' scripts are written for them, not copied from LSB
  (LSB is GPL). Set `GIT_NO_LAZY_FETCH=1` for git in the clone.
- **`scene-overrides.json`** (repo root, committed, hand-kept) lists scenes LandSandBoat's scripts do not name, by
  storyline (`missions/<folder>` or `quests/<area>`), entry (a mission or quest by name) and scene (zone, event,
  label, optional params and note); its own `about` says how. `make catalogue` merges it (`--overrides`,
  `load_overrides` / `merge_overrides`): into the scripted entry of the same name, else a new entry after the scripted
  ones, whose `file` is `scene-overrides.json`. **`vana-client-spoken`'s pipeline reads this same file**
  (`tools/extra_scenes.py` there) to know which storyline a scene's lines belong to, so its shape is shared: change
  both readers together. A scene may name `zones` instead of `zone` (the same event wherever the player is) and
  `options` (the parameters it can be started with when they change what is said, each with a label). The
  catalogue writes such a scene once in its entry (`zones={...}`, `ask=true`, a variant for each option) and in
  each of those zones' lists. The browser shows it as one short row ending `>` that opens a question page: which
  zone, then which option (`asks`, `ask_rows`; the page is `{ ask = scene, zone = chosen }` on the tab's path).
  **`either`** stands in a scene's place for ways through a part of the story of which a player sees one (the
  user, 2026-12-02: "RoV 1-2 is either selbina or mhaura, not both"; the scripts listed both as if both played).
  Each way has a label and its scenes; one the scripts already list is named by zone and event and `merge_overrides`
  moves the scripted scene into its way, the group standing where the first stood. The catalogue writes
  `either={{label=,scenes={...}},...}` on one scene (`plain_scenes` flattens it for the zone lists and counts).
  The browser shows one row ("2 ways ... choose >"), asks which way (`askway`), plays a way's only scene or lists
  its scenes. In a queue ("play all") an either is a question put when the queue gets there (`ui.prompt`, a button
  for each way; Escape stops the queue): the user, 2026-12-02, "instead of just picking the first, ask which to
  play". Eithers of one decision carry the same `choice` name with their ways in the same order, and a queue asks
  once and keeps to the answer (1-2, 1-3 and 1-4: `rov-selbina-or-mhaura`). A scene's zone and its option are asked in a queue too
  (`ask`: up to three choices as `ui.prompt` buttons, more as a `ui.menu` list at the pointer); the zone once for
  all the scenes of the same zones, so a storyline's city scenes share one answer. Closing a question ends the
  queue there. Spoken reads every way's scenes: a pack needs both.
  **`rehome: true`** on a scene takes it out of the mission or quest the scripts list it under and lists it in
  the file's entry instead, with the NPC's place the scripts know (`unhome` in `merge_overrides`; an entry left with
  nothing is dropped). A storyline in the file need not be a LandSandBoat folder: `quests/voidwatch` is ours
  (LandSandBoat scripts no Voidwatch). Spoken's reader does the same (`extra_scenes.rehomed`, and a source of
  our own has no scripts). First use: Norg 263, which LandSandBoat gives Gilgamesh during Rhapsodies 1-7 ("might
  not be accessible") and which is two lines repeated from the Voidwatch scene 262 before it.
  **Options come from the events' own code** (the user, 2026-12-02: "in all cases, if there is an option that
  impacts the storyline in a queue, ask which to exercise"; in the browser the scene's page asks). A scene the
  scripts start with a value they work out (`args`: `{[7] = isLionGhost }`) is asked about: `make catalogue`
  writes those scenes to `data/computed-scenes.txt`, runs `vana-client-spoken/tools/event_options.py` over them
  (it reads the game's event files: which start parameters the script tests, and the lines each side leads to)
  into `data/event-options.json`, and builds again with `--options`. `apply_options` keeps only the parameters
  the script works out (`worked_out` parses the call's text), gives the scene `asks` (one question a parameter:
  `{index, name, values}`, the name being the script's own expression) and `base` (the numbers the script
  fixes), and makes its variants every combination. All three data files are git-ignored. Without the Spoken
  repo beside this one there are no such options. 2026-12-02: 543 computed scenes, 127 that ask. A parameter
  the event tests but the script never varies is not asked about (Lion's telepoint scenes test a seventh
  parameter LandSandBoat never sets). In the browser the options are rows to select; in a queue each `asks`
  question is put once and **kept by its name**, so "isLionGhost?" is asked once for all the scenes started
  with it (the user: "link the other redundant options, too -- like is lion a ghost?"). The same name in two
  scripts is taken to mean the same thing, which holds within a storyline and is not checked.
  A new entry goes where its number says in a storyline that numbers its entries (`story_order`), else after the
  scripted ones. `scan` follows three forms of start written outside a zone's table: a helper function or shared table named
  inside a zone's table (or as its whole table), a table given to each zone of a list in a loop (Rhapsodies 1-1,
  1-12), and an event the file only handles the end of (`onEventFinish` / `onEventUpdate` keys with no start:
  listed as "started elsewhere"; some of those are generic events of the zone, not the mission's own, and
  nobody has gone through them). An override scene with `zones` replaces the scripts' copy in each zone.
  **vana-client-spoken reads its storylines through this file's `build`, `load_overrides`, `plain_scenes` and
  `places`** (its `tools/storylines.py`): change them with that in mind.
  Every page of the list is a table with its own columns (`VIEWS`: storylines, a line, a mission's scenes, zones,
  a zone's scenes, search, and the two questions), set with the rows by `ui.update` as the player clicks through;
  a row is `row_of(kind, cells, more)` and its `text` (the cells joined) is what typing narrows by. Cells are
  clipped to what their column holds and a scene row's `hover` carries the whole of it. The list has one level,
  so drilling down stays a page at a time with "< Back".
  "Play all" builds its queue when pressed and takes the zone we are in (else the first) and the first option.
  `optional: true` adds "(optional)" to the label; `note` is for the file's reader and is not listed (the user,
  2026-12-02: a long note overflowed the row). `copies` are the same scene under another event id, with a note
  saying how each differs: the browser never lists them (the user: only the one with the option), Spoken reads
  them as more places a line is heard. First entry (from the user): Rhapsodies 3-4 "The Crucible": the optional
  city scene 30044 in ten zones (its copy 30045 has the option prefilled), then Ceizak 261:34. LandSandBoat's
  Rhapsodies ends at 2-25. 30044 sends an event update and reads the answer from the event's first parameter
  (Z2, work 0x1002). LandSandBoat has no script for it and answers with a release only (client log, 2026-12-02),
  so the parameter `!cs 30044 <n>` started it with stands: that is what its two options set. Option 0 was seen
  to play; **option 1 has not been tried**.
- **The server's own events are ended, not watched** (the user, 2026-12-02: "i only ever want the scene i requested
  to play"). A fresh character sets off every storyline's zone-in cutscene the first time it enters a zone (Seekers
  of Adoulin 1-1 played before Rhapsodies 1-1 in Windurst Woods). `dismiss` in `cutscenes.lua` sends the event-end
  packet the client sends when a scene finishes (c2s 0x05B mode 0; body `<I4I4I2I2I2I2`: entity, option, its index,
  mode, zone, event, as the client's `event_end_body`), so LandSandBoat runs the script's `onEventFinish`, which
  is where a scene is marked seen (`0x05b_eventend.cpp` checks only that we are in that event); then hands the
  client the server's cancel (s2c 0x052, mode 2 with the event id in the next two bytes), which ends it on screen.
  `!release` alone cancels without the finish handler, so the scene would come back on every visit. Our own
  `!cs`, which the server kept and starts at once on what the other left, is stopped with `!release`, the zone is
  loaded again (`reload`) and ours asked for afresh, up to `OWN_MAX` times. It needs `packets.write` (in
  `mod.toml`; `tools/lsb-client.py` grants it in the cutscene profile with `actions`); without it the browser
  falls back to waiting the scene out. The finish handler does whatever the script says: it may move a mission
  on or give an item, which is fine on the throwaway character. **Written and tested against the stand-in server
  only; not yet seen against LandSandBoat.**
- `cutscenes.lua` (`require`d at the end of `init.lua`) is the cutscene browser, `//cs` (README, "The cutscene
  browser"). It loads the catalogue on the first `//cs`, not when the mod loads (14 ms and 7 MB in plain Lua). It
  asks for `actions` only, not `automation`: every play starts in a handler of the player's input (the typed `//cs`
  or a `ui.on` event), and that handler itself sleeps and waits through the zone change, the event and the rest of a
  queue, which keeps the input's standing (docs: `sleep`, `wait_until`); `//cs auto`'s loop is the same trick. So
  never start a play from `events.on` or a timer. GM commands go out as `/say !...` through `commands.run`. An
  event's end is `game.event()` going nil (then 1.5 s idle, for events a server script chains); `event_start` is
  used only to notice a different id. `tools/tests/cutscenes_test.lua` (run by `make check` when `lua` is installed)
  runs the file against stubs of the mod API with a pretend server; `lua tools/tests/cutscenes_test.lua real` uses
  the made catalogue. `make lsb-client` and `make lsb-play` (so the workspace's `make cutscenes`) run `make install` first, and `tools/lsb-client.py` switches the mod on in the profile's `config.json` and gives it `actions` in the profile's `mod-data/grants.json`, on every run; `make lsb-play` also runs `make catalogue`. The player's own `grants.json` is never written.
- Found in the first in-game run (2026-12-01) and built in: a server's own zone-in event can begin up to 10 s after
  the zone does, after our `!cs` went out (LSB plays ours when it ends; `play_one` waits behind it); `!cs` plays an
  event wherever the character stands, so a scene with an NPC goes out after `!pos` to 1.5 yalms in front of it
  (`pos` in the catalogue; `!pos x y z <zone>` also does the zone change); `!release` in mid-scene leaves the
  client black or in the event's area (a client bug, in the workspace's bug list), so `skip` / `stop` follow it
  with `!zone` to Lower Jeuno (Port Jeuno from there) and `!pos <where we stood> <the zone>`: a zone change to the
  zone we are in keeps the event's area (a second client bug, same list). The client sends one chat line a second
  and refuses the next inside it ("...A command error occurred."), so `gm` spaces its lines 1.2 s apart.
