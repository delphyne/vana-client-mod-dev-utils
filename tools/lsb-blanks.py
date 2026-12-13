#!/usr/bin/env python3
"""Fit the local LandSandBoat server's NPCs to the entity indexes of the retail game files: blanks for the ones LSB
lacks, and LSB's own moved to where the game files have them.

Usage: lsb-blanks.py --lsb LSB_DIR --out MODULES_DIR [--game "<.../FINAL FANTASY XI>" | --config config.json]

Why: an event's script names its actors by entity index. The client asks the server for each one it does not have
(c2s 0x016), waits for the answers before the event starts, and plays the actor's part on whatever the server says
is at that index. Two ways LSB's zone data differs from the game files break that:

- LSB's data stops short of retail's in many zones (Ceizak Battlegrounds' ends at index 0x256; its event 0x22 uses
  0x258). LSB does not answer for an entity it does not have, and the event never starts. Retail's own answer for
  such an actor is a hidden NPC at the origin with model 52 that the event then dresses, which is what LSB's
  `blank` entries are, so that is what is added.
- LSB's NPCs sit at other indexes than the game's where an update put entities in ahead of them and LSB's data did
  not follow. Yorcia Weald's are two to four behind: the game has Arciela at 0x256, LSB at 0x252 with a blank at
  0x256, so event 1 played her part on the blank and she was not drawn. `align` lines LSB's NPC names up with the
  game's name list and each NPC is moved by the offset it finds (see there for when a zone is left alone).

Retail's list of a zone's entities is the file the client reads their names from: DAT 0x1a40 + zone (0x150db + zone
from zone 256), 0x20-byte records of a name and, at +0x1c, the entity's id (0x1000000 | zone << 12 | index).

Limits: only npcs.yaml is moved (and a zone.yaml's `transport.ship`, without which the map server does not start). Monsters keep LSB's indexes, and so do the ids LSB's scripts name by number (a
zone's IDs.lua), which after a move point at another NPC or a blank. This is for playing events, not the game.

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


def retail_names(dats, zone):
    """{entity id: name} from the game's name file for the zone ("" for an entity it lists without a name)."""
    data = dats.read(0x1a40 + zone if zone < 0x100 else 0x150db + zone)
    names = {}
    for off in range(0, len(data or b"") - 0x1f, 0x20):
        (i,) = struct.unpack_from("<I", data, off + 0x1c)
        # Only this zone's entities below the player indexes (0x400 and up are players, pets and the like).
        if i >> 12 == 0x1000 | zone and i & 0xfff < 0x400:
            names[i] = data[off:off + 0x1c].split(b"\0")[0].decode("latin-1")
    return names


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


LINE = re.compile(r"^( *)([A-Za-z_][A-Za-z0-9_]*):(?: +(.*?))? *$")
ENTITY = re.compile(r"^  (\d{7,9}): *$")
BLANK = {"script": "blank", "render": {"look": {"type": "standard", "model": "52"}, "entity_flags": "2051"}}


def parse_npcs(text):
    """LSB's npcs.yaml as {id: fields}: maps nested by indentation, every value kept as its text. LSB writes these
    files one `key: value` to a line; a line of any other shape raises ValueError (the zone is then not moved)."""
    npcs = {}
    stack = None
    for n, raw in enumerate(text.splitlines(), 1):
        line = raw.rstrip()
        if not line.strip() or line.lstrip().startswith("#") or line == "npcs:":
            continue
        m = ENTITY.match(line)
        if m:
            fields = {}
            npcs[int(m.group(1))] = fields
            stack = [(2, fields)]
            continue
        m = LINE.match(line)
        if not m or stack is None or len(m.group(1)) <= 2:
            raise ValueError(f"line {n}: {line.strip()!r}")
        indent, key, value = len(m.group(1)), m.group(2), m.group(3)
        while stack[-1][0] >= indent:
            stack.pop()
        if value is None:
            child = {}
            stack[-1][1][key] = child
            stack.append((indent, child))
        else:
            stack[-1][1][key] = value
    return npcs


def shown_name(fields):
    """The name the client shows for an LSB NPC: its display_name, else its script's."""
    name = fields.get("display_name") or fields.get("script") or ""
    return name.strip("'\"") if isinstance(name, str) else ""


def norm(name):
    """A name for comparing: letters and digits only. LSB's placeholders (`blank`, `NPC[1b8]`) are no name."""
    if name == "blank" or re.fullmatch(r"NPC\[[0-9a-fA-F]+\]", name):
        return ""
    return re.sub(r"[^a-z0-9]", "", name.lower())


def same_name(a, b):
    # The game's name field holds 27 characters; LSB's display names are not cut.
    return a == b or (min(len(a), len(b)) >= 20 and (a.startswith(b) or b.startswith(a)))


REACH = 8        # the furthest an NPC is looked for from its LSB index, either way
SWITCH = 3.0     # what a change of offset costs, in names that do not line up
GAIN = 3         # a zone is moved only if this many more names line up than with LSB's indexes as they are


def align(npcs, game):
    """How far each LSB NPC is from the index the game files have it at.

    npcs: [(id, name)] of the zone's LSB NPCs; game: {id: name} from the game's name file (retail_names).
    Returns {id: offset}, or {} to leave the zone as it is.

    Entities put in ahead of a run of NPCs push the whole run along by the same amount, so the offsets wanted are
    the same over long runs and change at few places. Each NPC takes one of the offsets -REACH..REACH; an NPC whose
    name is not the one the game has at its index plus the offset costs 1 (an unnamed one landing on a named index
    too), and each change of offset from one NPC to the next costs SWITCH. The cheapest assignment is found (a
    Viterbi pass over the NPCs in id order). The zone is moved only when that makes at least GAIN more names line up
    than leaving it does, when no two NPCs land on one index, and when none lands outside the zone's indexes.
    """
    npcs = sorted(npcs)
    if not npcs:
        return {}
    gnorm = {i: norm(n) for i, n in game.items()}
    offsets = list(range(-REACH, REACH + 1))

    def miss(i, name, d):
        t = i + d
        if (t & 0xfff) >= 0x400 or t >> 12 != i >> 12:
            return 1e6
        g = gnorm.get(t)
        if name:
            return 0.0 if g and same_name(name, g) else 1.0
        return 1.0 if g else 0.0

    names = [norm(n) for _, n in npcs]
    # cost[k]: the cheapest way to this NPC with offset k; back[n][k]: the offset before it on that way.
    cost = [miss(npcs[0][0], names[0], d) + 1e-6 * abs(d) for d in offsets]
    back = []
    for (i, _), name in zip(npcs[1:], names[1:]):
        best = min(range(len(offsets)), key=cost.__getitem__)
        step, prev = [], []
        for k, d in enumerate(offsets):
            stay, hop = cost[k], cost[best] + SWITCH
            p = k if stay <= hop else best
            prev.append(p)
            step.append(min(stay, hop) + miss(i, name, d) + 1e-6 * abs(d))
        cost = step
        back.append(prev)
    k = min(range(len(offsets)), key=cost.__getitem__)
    path = [k]
    for prev in reversed(back):
        k = prev[k]
        path.append(k)
    path.reverse()
    found = {i: offsets[k] for (i, _), k in zip(npcs, path)}

    as_is = sum(miss(i, name, 0) for (i, _), name in zip(npcs, names))
    moved = sum(miss(i, name, found[i]) for (i, _), name in zip(npcs, names))
    targets = [i + d for i, d in found.items()]
    if as_is - moved < GAIN or len(set(targets)) != len(targets):
        return {}
    return found


def patch_lines(new, old, indent):
    """YAML lines that turn `old` into `new` under LSB's merge (RFC 7396: maps merge by key, null removes one)."""
    out = []
    pad = " " * indent
    for key, value in new.items():
        was = old.get(key) if isinstance(old, dict) else None
        if isinstance(value, dict):
            out.append(f"{pad}{key}:")
            out.extend(patch_lines(value, was if isinstance(was, dict) else {}, indent + 2))
        else:
            out.append(f"{pad}{key}: {value}")
    if isinstance(old, dict):
        out.extend(f"{pad}{key}: null" for key in old if key not in new)
    return out


def zone_patch(npcs, mobs, game):
    """What to write for a zone: ({id: (fields, the fields LSB has there now)}, how many NPCs moved, a note or "").

    npcs: parse_npcs' result, or None when the file could not be read that way; mobs: the ids of LSB's monsters.
    Every id an NPC moves to or from is written whole: the NPC that lands there, or a blank where none does. Then,
    as before, a blank for each id the game files name that LSB has nothing at.
    """
    out, note, moved = {}, "", 0
    offsets = align([(i, shown_name(f)) for i, f in npcs.items()], game) if npcs else {}
    place = {i + d: i for i, d in offsets.items() if d}
    if place and any(t in mobs for t in place):
        hit = sorted(t & 0xfff for t in place if t in mobs)
        note = f"NPCs not moved: {len(hit)} would land on LSB's monsters (first index {hit[0]:#x})"
        place = {}
    if place:
        moved = len(place)
        for i in sorted(set(place) | set(place.values())):
            out[i] = (npcs[place[i]] if i in place else BLANK, npcs.get(i, {}))
    have = (set(npcs or ()) | mobs | set(out))
    for i in sorted(set(game) - have):
        out[i] = (BLANK, {})
    return out, moved, note


SHIP = re.compile(r"^transport:\n(?:(?:[ #].*)?\n)*?  ship: *(\d+) *$", re.M)


def ship_patch(zone_yaml, to):
    """A patch for a zone's zone.yaml when its transport's ship is an NPC that moved, else "".

    zone_yaml: the file's text; to: {the id an NPC had: the id it moved to}. LSB's map server stops as it starts
    when `transport.ship` names an id that is not one of the zone's NPCs, which a ship moved to another index is.
    """
    m = SHIP.search(zone_yaml)
    if not m or int(m.group(1)) not in to:
        return ""
    return f"transport:\n  ship: {to[int(m.group(1))]}\n"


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
    total = files = moved_all = 0
    for zone, (name, have) in sorted(zones.items()):
        game = retail_names(dats, zone)
        npcs, note = None, ""
        try:
            with open(os.path.join(a.lsb, "data", "zones", name, "npcs.yaml")) as f:
                npcs = parse_npcs(f.read())
        except OSError:
            pass
        except ValueError as e:
            note = f"NPCs not moved: npcs.yaml not read ({e})"
        out, moved, why = zone_patch(npcs, have - set(npcs or ()), game)
        for line in (note, why):
            if line:
                print(f"blanks: {name}: {line}", file=sys.stderr)
        if not out:
            continue
        d = os.path.join(data, "zones", name)
        os.makedirs(d)
        with open(os.path.join(d, "npcs.yaml"), "w") as f:
            f.write("# Generated by vana-client-mod-dev-utils' tools/lsb-blanks.py: LSB's NPCs moved to the indexes\n"
                    "# the retail files have them at, and blank hidden NPCs for the entities those files name that\n"
                    "# LSB has no data for, so events that use them can start and find their actors.\n\nnpcs:\n")
            for i, (fields, was) in sorted(out.items()):
                f.write(f"\n  {i}:\n" + "\n".join(patch_lines(fields, was, 4)) + "\n")
        # Where each moved NPC went: zone_patch writes LSB's own fields object at the id it moved to.
        was_at = {id(f): i for i, f in (npcs or {}).items()}
        to = {was_at[id(f)]: i for i, (f, _) in out.items() if id(f) in was_at}
        try:
            with open(os.path.join(a.lsb, "data", "zones", name, "zone.yaml")) as f:
                ship = ship_patch(f.read(), to)
        except OSError:
            ship = ""
        if ship:
            with open(os.path.join(d, "zone.yaml"), "w") as f:
                f.write("# Generated by vana-client-mod-dev-utils' tools/lsb-blanks.py: the transport's ship, an NPC\n"
                        "# that npcs.yaml here moves to the retail files' index.\n\n" + ship)
        if moved:
            print(f"blanks: {name}: {moved} NPCs moved to the game files' indexes")
        total += len(out) - moved
        moved_all += moved
        files += 1
    os.makedirs(data, exist_ok=True)
    print(f"blanks: {total} blank entities and {moved_all} moved NPCs in {files} zones written to {a.out}")


if __name__ == "__main__":
    main()
