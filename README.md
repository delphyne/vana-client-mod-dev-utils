# vana-client-mod-dev-utils

A small [vana-client](https://github.com/lenonk/vana-client) mod with tools for writing mods, and a local server to
play cutscenes on ([below](#a-local-server-for-playing-cutscenes)). It was
`vana-client-screenshotter`; the screenshot command is unchanged.

- **Screenshots.** `/ss` (or `//ss`, `//screenshot`) saves the full game window with every visible UI element (the
  game's windows, the HUD, the modern panels and other mods' windows) under the game folder's
  `screenshots/screenshotter/` as `<date time>.png`. Ctrl+F12 takes one too; change the key with
  `/lua set mod-dev-utils key <key>` (`^f12` is Ctrl+F12), empty for none.
- **FPS.** `/showfps` shows the frames drawn a second in the upper left corner, counted over half a second;
  `/showfps` again hides it. It is off when the mod loads.
- **Event log.** `/evlog` turns on a log of what events (cutscenes and NPC talks) do, as a mod sees them: each
  event's start and end (`event_start` / `event_end`: its id, zone, the actor it is about, and whether it was cut
  short), each message page (`game.event().text`: its actor and lines) and menu (question and options), the zone
  dialogue lines (`zone_text`) and the zone changes. Every line goes to the chat log and to `vana-client.log` with
  `evlog:` in front. `/evlog` again turns it off; it is off when the mod loads. `/evlog <note>` prints
  `evlog: mark <note>` instead and leaves the log on or off as it was, to say in the log what was being tried. The start and end lines need a
  client that has the `event_start` and `event_end` events; an older one prints the rest.
- **Cutscene browser.** `//cs` lists the events of each mission, quest and zone and plays one on a private server
  where your character is a GM ([below](#the-cutscene-browser)).
- **Claude.** `/claude <text>` sends a line to the Claude Code session that launched the game (with the
  workspace's `make run`), with the game's state at that moment: a report in this mod's data folder (`files/claude/inbox/<id>.json`) with the
  zone, you, your target, the event under way (its id, zone and actor from `event_start`, and the last event and
  zone lines) and every entity within 50 yalms, hidden ones included. The session's replies show in the chat log
  in the tell colour. `/claude shot <text>` adds three screenshots at least 0.4 s apart, under the game folder's
  `screenshots/claude/`; each one can freeze the game for about a second, so they are taken only with `shot`. On the
  fork's client (delphyne/vana-client's `integration`, which has the `dev` API) the report
  also has the event's script threads and actor bodies (`dev.event`), each nearby or event actor's model and queued
  motions (`dev.actor`) and the last 80 motion changes (`dev_motion`). The session can also ask for a report itself
  while a scene plays (a snapshot: the same report, with a burst of up to 10 screenshots it picks), so it can see
  more of a glitch without you typing again; the chat log says when one is taken. When you cannot type in game,
  the session can run lines for you that you ask for in its terminal (a game command, a `//` command, chat text):
  each one shows in the chat log as `Claude: ran for you: <line>` before it runs. Game commands this way need the
  `automation` permission (Settings > Mods), since a line the mod runs from a timer is not your input. Reports and
  replies stay on the machine: the workspace's settings sync skips `files/claude/`.
- **Retired checks** are in [`archive/`](archive/): test steps written for one client PR, kept to be brought back
  if the feature changes again.

## A local server, for playing cutscenes

`make lsb-up` runs a [LandSandBoat](https://github.com/LandSandBoat/server) server on this machine in Docker. Logged
in to it as a GM, the server's `!cs` command plays any event (cutscene or NPC talk) of the zone you are in, with your
mods running as in any session.

It needs Docker (Docker Desktop on macOS) and about 6 GB of disk. Where there is no `docker` (Bazzite and other
Fedora Atomic desktops ship only Podman), the Makefile uses `podman`, whose `compose` needs a compose provider:
install docker-compose (`brew install docker-compose`, which `make setup` in the workspace does on Linux), and
leave Podman's user socket on (`systemctl --user enable --now podman.socket`). `DOCKER=docker` or `DOCKER=podman`
picks one. Under SELinux (Fedora, Bazzite) the compose file relabels the generated server modules it mounts (`:z`). The first run clones LSB into
`~/.cache/vana-cutscenes/lsb` (`LSB_DIR=...` for another place), builds the server from it (about 10 minutes),
downloads LSB's meshes and imports the database; later ones only start the containers. Every port is published on
127.0.0.1 only, so nothing outside this machine reaches it.

```sh
make lsb-play
```

starts the server and then vana-client already in the game, as a GM character made for this. The first run makes
what is missing, without a question: the account `cutscenes`, the character `Cutscene` (`CHAR=Name` for another;
`race=`, `face=`, `size=`, `job=`, `nation=` choose a new one's looks, job and city) and its GM level. The client
has to be built already (the binary in `../vana-client/target/release`, or `CLIENT_BIN=...`), and no other
vana-client may be running. `make lsb-client` does everything but start the client.

The client runs from a throwaway profile in `~/.cache/vana-cutscenes/client` (`CLIENT_DIR=...`), so your own
login, settings and macros are not touched, and a settings sync never sees the local character:

- its `config.json` is a copy of yours pointed at 127.0.0.1, with your saved logins left out, and its `mod-data` a
  copy of your mod settings, both taken once (`FRESH=1` takes them again);
- its log, chat history and certificate pins are there too;
- its game folder is links to yours, except `USER`, where the client keeps macros and the like by character id.

Your mods folder and UI layout are the ones you play with. Delete the profile folder whenever you like; the next
`make lsb-play` makes it again. The window says `[test]` in its title and does not take the keyboard as it opens:
that is how the client marks a run that was logged in for you.

To log in by hand instead (your own profile): on the login screen set Server Type to Private and Server to
`127.0.0.1`, pick Create account, log in, create a character, then `make gm NAME=<character>` and log in again.

Then, in the chat line (LSB's own commands, `scripts/commands/` in its clone):

| | |
| --- | --- |
| `!zone <zone id>` | go to a zone |
| `!cs <event id> [up to 8 parameters] [text table]` | play that event of the current zone |
| `!release` | end an event that is stuck |
| `!pos <x> <y> <z> [zone id]`, `!setweather <weather id>` | move to a place; set the weather |
| `!time` | print the game's time (it does not set it) |

For example `!zone 257`, then `!cs 1500` plays the dinner at the castle in Eastern Adoulin.

What to expect:

- An event started with `!cs` is the server's `startEvent` and nothing more: LSB's update and finish handlers run
  only where they match that event, and they can change the character's missions and quests.
- An event waits to start until the server has answered for every actor its script names. LSB's data lacks some
  that retail has (Ceizak Battlegrounds' event 34 uses one), so `make lsb-up` writes a server module with a blank
  hidden NPC for each entity your game files name and LSB does not have (`tools/lsb-blanks.py`; read from the game
  folder in your client's config, or `GAME=<.../FINAL FANTASY XI>`). The same module moves LSB's NPCs to the
  indexes your game files have them at where LSB's are behind (nine zones on the December 2026 files, most of them
  Seekers of Adoulin's outdoor zones), because an event plays each part on whatever the server has at the index
  its script names: in Yorcia Weald, Arciela's scenes played on an unseen placeholder. Only NPCs are moved, not
  monsters or the ids LSB's own scripts use, so those zones are right for watching events and not for playing in.
  The module is generated into `~/.cache/vana-cutscenes/modules`, not kept here. If `!cs` seems to do nothing, the
  client's log says `event 0x..: asking for N actors` every two seconds and `make lsb-logs S=map` names the entity.
- A scene that the game starts on entering a zone is played as an ordinary event, and may differ a little.
- `make lsb-down` stops the server and keeps its accounts and characters; `make lsb-wipe CONFIRM=1` deletes them
  and the profile folder.
  `make lsb-pull`, `make lsb-build` and `make lsb-up` move it to LSB's newest commit.

### A list of the scenes

```sh
make catalogue
```

reads the clone's scripts (it needs the clone, not the running server) and writes `data/catalogue.lua`: every event
a script starts with a number for its id, as a scene, by mission and quest line in order and by zone. For Seekers of
Adoulin 1-7, "Meeting of the Minds", it has event 1500 in zone 257, so `!zone 257` and `!cs 1500` play the dinner.

- A scene an NPC starts has that NPC's place (`pos`, from `data/zones/<zone>/npcs.yaml`).
- Each different set of parameters a scene is started with is listed as a variant, to pass on after the id
  (`!cs <id> <p1> ... <p8> <text table>`). A parameter the script works out as it runs (the player's gil, the time)
  is written as 0, and the variant keeps the script's own text in `args`.
- Left out: the calls whose event id is worked out as the script runs (about 170), and helper functions
  outside a zone's table (about 60). The command prints both counts.
- The file is not in git; make it again after `make lsb-pull`. The cutscene browser below reads it.

### The cutscene browser

GM lines go out at most one a second: the client refuses a second chat line inside a second, as retail does.

LandSandBoat has not scripted every mission, so a scene it does not name is listed by hand in `scene-overrides.json`
(the file says how); `make catalogue` adds those to the storyline they belong to.

`//cs` opens a window listing the catalogue's scenes; Enter on one plays it: the mod says `!zone <id>` if you are
elsewhere, waits for the zone, says `!cs <event> ...`, and brings the window back when the event is over.

- **Storylines**: each mission and quest line, its missions in order, and their scenes. "Play all" on a mission or
  on a whole line plays the scenes one after another (each scene's first set of parameters).
- **Zones**: every scene of a zone, the zone's own scripts first; a mission's scene names its mission.
- **Search**: type two letters or more to look through zones, missions and scenes at once.
- **Manual**: a zone id, an event id and parameters, for an event the catalogue lacks.
- A scene an NPC starts is played from a step in front of that NPC (`!pos`; the catalogue has the NPC's place from
  LSB's data), since its cameras and walks are laid out for someone standing there. The event still runs on your
  character, not on the NPC as a real talk does, so a scene that moves or turns "the NPC talked to" can look off.
- Inside a building the room can come up bare (no counters or furniture): an interior loads when you walk through
  its doorway, and `!pos` puts you inside without crossing it. Walk out of the door and back in, then play the
  scene; the interior stays while you are near it.
- A scene cut short leaves the client as the script had it (a black screen, the event's own area in place of the
  zone), so skip and stop follow the `!release` with a zone-in into the same zone, at the place you stand. That
  needs a vana-client that loads the zone again when an event's area is up (branch `fix-zone-in-event-area`); an
  older one keeps the event's area, and `!zone` to another zone and back clears it.
- Typing narrows whatever list is showing. A `/` is the game's: it opens the chat line for a command and the
  window lets go of the keys (it stays up; a click on it takes them again). The buttons under it play the last scene again, end the running scene
  and stop a queue.

| Command | |
| --- | --- |
| `//cs play <zone> <event> [parameters...]` | Plays one event; up to 8 parameters, then the text table. It stands in front of the event's NPC first when the catalogue lists the event with one. |
| `//cs again` | Plays the last one again (kept between sessions). |
| `//cs skip` | Ends the running event (`!release`), then zones in again where you stand; a queue goes on with its next scene. |
| `//cs stop` | The same, and the rest of a queue is dropped. |
| `//cs speed <1-4>` | Events play this many times faster. |
| `//cs auto [seconds\|off]` | Moves waiting dialogue on by itself after that long (3 seconds at first). Off when the mod loads. |
| `//cs weather <id\|name>` | `!setweather`. |
| `//cs time <seconds>` | `!addtime`: the server's clock that many seconds from the real one (144 is a Vana'diel hour; 0 puts it back). |

The browser says the GM commands as chat lines, so the mod asks for the `actions` permission. `make lsb-play` links
the mod, switches it on, gives it that permission and makes the catalogue, all in the throwaway profile; with your own login to a private server, `/lua grant mod-dev-utils actions`. On a
server where your character is not a GM the lines are just said aloud: do not use `//cs` on retail or on someone
else's server. Without `data/catalogue.lua` the typed commands and the Manual page still work.

## Install

```sh
make install
```

checks the mod (`make check`: Lua syntax with `luac`, if installed, `mod.toml`'s rules with Python 3.11 or newer, and the tools' tests)
and links this folder into the client's mods folder as `mod-dev-utils`. Then in the client: Config > Settings > Mods,
switch on Mod Dev Utils, and `/lua load mod-dev-utils` (or log in again). `make uninstall` removes the link.

`MODS_DIR=...` installs into another mods folder; `MOD_NAME=...` under another name.

## Coming from Screenshotter

The mod's id changed, so the client sees a new mod: remove the old link (`rm <mods folder>/screenshotter`, or
`make uninstall MOD_NAME=screenshotter` before pulling this change), `make install`, and switch Mod Dev Utils on. A
Screenshot key you had changed has to be set again.
