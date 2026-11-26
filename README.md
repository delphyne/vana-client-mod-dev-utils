# vana-client-screenshotter

A tiny [vana-client](https://github.com/lenonk/vana-client) mod: a screenshot of the full game window with every
visible UI element (the game's windows, the HUD, the modern panels and other mods' windows), saved under the game
folder's `screenshots/screenshotter/` as `<date time>.png`.

- `/ss` (or `//ss`, `//screenshot`) takes one.
- Ctrl+F12 takes one too. Change the key with `/lua set screenshotter key <key>` (`^f12` is Ctrl+F12); empty for none.

## Install

```sh
make install
```

checks the mod (`make check`: Lua syntax with `luac`, if installed, and `mod.toml`'s rules with Python 3.11 or newer)
and links this folder into the client's mods folder as `screenshotter`. Then in the client: Config > Settings > Mods,
switch on Screenshotter, and `/lua load screenshotter` (or log in again). `make uninstall` removes the link.

`MODS_DIR=...` installs into another mods folder; `MOD_NAME=...` under another name.
