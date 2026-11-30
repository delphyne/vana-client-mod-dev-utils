# vana-client-mod-dev-utils

A small [vana-client](https://github.com/lenonk/vana-client) mod with tools for writing mods. It was
`vana-client-screenshotter`; the screenshot command is unchanged.

- **Screenshots.** `/ss` (or `//ss`, `//screenshot`) saves the full game window with every visible UI element (the
  game's windows, the HUD, the modern panels and other mods' windows) under the game folder's
  `screenshots/screenshotter/` as `<date time>.png`. Ctrl+F12 takes one too; change the key with
  `/lua set mod-dev-utils key <key>` (`^f12` is Ctrl+F12), empty for none.
- **FPS.** `/showfps` shows the frames drawn a second in the upper left corner, counted over half a second;
  `/showfps` again hides it. It is off when the mod loads.

## Install

```sh
make install
```

checks the mod (`make check`: Lua syntax with `luac`, if installed, and `mod.toml`'s rules with Python 3.11 or newer)
and links this folder into the client's mods folder as `mod-dev-utils`. Then in the client: Config > Settings > Mods,
switch on Mod Dev Utils, and `/lua load mod-dev-utils` (or log in again). `make uninstall` removes the link.

`MODS_DIR=...` installs into another mods folder; `MOD_NAME=...` under another name.

## Coming from Screenshotter

The mod's id changed, so the client sees a new mod: remove the old link (`rm <mods folder>/screenshotter`, or
`make uninstall MOD_NAME=screenshotter` before pulling this change), `make install`, and switch Mod Dev Utils on. A
Screenshot key you had changed has to be set again.
