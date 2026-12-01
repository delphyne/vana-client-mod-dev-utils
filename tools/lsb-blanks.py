#!/usr/bin/env python3
"""Give the local LandSandBoat server a blank NPC for every entity the retail game files name that LSB's data lacks.

Usage: lsb-blanks.py --lsb LSB_DIR --out MODULES_DIR [--game "<.../FINAL FANTASY XI>" | --config config.json]

Why: an event's script names its actors by entity index, and the client asks the server for each one it does not
have (c2s 0x016) and waits for the answers before the event starts. LSB's zone data stops short of retail's in many
zones (Ceizak Battlegrounds' ends at index 0x256; its event 0x22 uses 0x258), it does not answer for an entity it
does not have, and the event never starts. Retail's own answer for such an actor is a hidden NPC at the origin with
model 52 that the event then dresses, which is what LSB's `blank` entries are, so that is what is added here.

Retail's list of a zone's entities is the file the client reads their names from: DAT 0x1a40 + zone (0x150db + zone
from zone 256), 0x20-byte records of a name and, at +0x1c, the entity's id (0x1000000 | zone << 12 | index).

The output is an LSB module (modules/README.md, "Zone data"): MODULES_DIR/blanks/data/zones/<zone>/npcs.yaml, merged
over the zone's own file when the map server starts, and MODULES_DIR/init.txt, LSB's own with a line that loads it.
docker/compose.yml mounts both into the server. They are generated from the game files, so they are not kept in git.
The game folder is --game, or the game_dir of the client's config.json (--config, default the player's).

Python 3 standard library only.
"""
import argparse
import json
import os
import re
import shutil
import struct
import sys

KEY = re.compile(r"^\s+(\d{7,9}):", re.M)


class Dats:
    """The game's files by id: VTABLE says which ROM folder holds an id (0: none), FTABLE where in it."""

    def __init__(self, game):
        self.game = game
        self.tables = []
        for n in range(1, 10):
            sub, sfx = ("", "") if n == 1 else (f"ROM{n}", str(n))
            try:
                with open(os.path.join(game, sub, f"VTABLE{sfx}.DAT"), "rb") as f:
                    v = f.read()
                with open(os.path.join(game, sub, f"FTABLE{sfx}.DAT"), "rb") as f:
                    t = f.read()
            except OSError:
                continue
            self.tables.append((n, v, t))
        if not self.tables:
            sys.exit(f"lsb-blanks: no VTABLE.DAT / FTABLE.DAT under {game}")

    def read(self, file_id):
        for n, v, t in self.tables:
            if file_id < len(v) and v[file_id] == n and 2 * file_id + 2 <= len(t):
                (loc,) = struct.unpack_from("<H", t, 2 * file_id)
                rom = "ROM" if n == 1 else f"ROM{n}"
                try:
                    with open(os.path.join(self.game, rom, str(loc >> 7), f"{loc & 0x7f}.DAT"), "rb") as f:
                        return f.read()
                except OSError:
                    return None
        return None


def retail_ids(dats, zone):
    data = dats.read(0x1a40 + zone if zone < 0x100 else 0x150db + zone)
    ids = set()
    for off in range(0, len(data or b"") - 0x1f, 0x20):
        (i,) = struct.unpack_from("<I", data, off + 0x1c)
        # Only this zone's entities below the player indexes (0x400 and up are players, pets and the like).
        if i >> 12 == 0x1000 | zone and i & 0xfff < 0x400:
            ids.add(i)
    return ids


def lsb_zones(lsb):
    """{zone id: (folder name, the ids LSB has)}; a zone's id is read off its entities' ids."""
    root = os.path.join(lsb, "data", "zones")
    out = {}
    for name in sorted(os.listdir(root)):
        ids = set()
        for f in ("npcs.yaml", "mobs.yaml"):
            try:
                with open(os.path.join(root, name, f)) as fh:
                    ids.update(int(m) for m in KEY.findall(fh.read()))
            except OSError:
                pass
        ids = {i for i in ids if i >> 24 == 1}
        if ids:
            zone = (min(ids) >> 12) & 0xfff
            out[zone] = (name, ids)
    return out


def default_config():
    if sys.platform == "darwin":
        base = os.path.expanduser("~/Library/Application Support")
    else:
        base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, "vana-client", "config.json")


def game_folder(a):
    if a.game:
        return a.game
    try:
        with open(a.config) as f:
            return os.path.join(json.load(f).get("game_dir") or "", "FINAL FANTASY XI")
    except (OSError, ValueError):
        return ""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--game", help="the game's 'FINAL FANTASY XI' folder")
    ap.add_argument("--config", default=default_config(), help="the client's config.json, for its game_dir")
    ap.add_argument("--lsb", required=True, help="the LandSandBoat clone")
    ap.add_argument("--out", required=True, help="the modules folder: its blanks/ and init.txt are replaced")
    a = ap.parse_args()
    modules, a.out = a.out, os.path.join(a.out, "blanks")
    os.makedirs(a.out, exist_ok=True)
    # LSB's init.txt and ours: the server gets this file in place of its own.
    with open(os.path.join(a.lsb, "modules", "init.txt")) as f:
        init = f.read().rstrip("\n")
    with open(os.path.join(modules, "init.txt"), "w") as f:
        f.write(init + "\n\n# vana-client-mod-dev-utils (tools/lsb-blanks.py)\nblanks\n")
    game = game_folder(a)
    if not os.path.isfile(os.path.join(game, "FTABLE.DAT")):
        # The server still starts; only events that use an entity LSB lacks will wait for ever.
        shutil.rmtree(os.path.join(a.out, "data"), ignore_errors=True)
        os.makedirs(os.path.join(a.out, "data"))
        print(f"blanks: no game files found ({game or a.config}); none written. Pass GAME=<.../FINAL FANTASY XI>.",
              file=sys.stderr)
        return
    dats = Dats(game)
    zones = lsb_zones(a.lsb)
    if not zones:
        sys.exit(f"lsb-blanks: no zone data under {a.lsb}/data/zones")

    data = os.path.join(a.out, "data")
    if os.path.isdir(data):
        shutil.rmtree(data)
    total = files = 0
    for zone, (name, have) in sorted(zones.items()):
        missing = sorted(retail_ids(dats, zone) - have)
        if not missing:
            continue
        d = os.path.join(data, "zones", name)
        os.makedirs(d)
        with open(os.path.join(d, "npcs.yaml"), "w") as f:
            f.write("# Generated by vana-client-mod-dev-utils' tools/lsb-blanks.py: entities the retail files name\n"
                    "# that LSB has no data for, as blank hidden NPCs, so events that use them can start.\n\nnpcs:\n")
            for i in missing:
                f.write(f"\n  {i}:\n    script: blank\n    render:\n      look:\n        type:  standard\n"
                        f"        model: 52\n      entity_flags: 2051\n")
        total += len(missing)
        files += 1
    os.makedirs(data, exist_ok=True)
    print(f"blanks: {total} entities in {files} zones written to {a.out}")


if __name__ == "__main__":
    main()
