# Screenshotter

A tiny vana-client mod: a screenshot of the full game window with every visible UI element (the game's windows, the
HUD, the modern panels and other mods' windows), saved under the game's `screenshots/screenshotter/` folder.

- `//screenshot` takes one.
- Ctrl+F12 takes one too; change it with `/lua set screenshotter key <key>` (empty for none).

## Install

Link this folder into the client's mods folder, then switch the mod on in the Mods window:

```sh
ln -s "$PWD" ~/.local/share/vana-client/mods/screenshotter
```
