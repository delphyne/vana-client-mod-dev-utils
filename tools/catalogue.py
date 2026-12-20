#!/usr/bin/env python3
"""LandSandBoat's scripts -> data/catalogue.lua: the events (cutscenes, NPC talks) the cutscene browser lists.

    tools/catalogue.py --lsb <LandSandBoat clone> --out data/catalogue.lua

It reads, without running any Lua: scripts/missions/<line>/*.lua (a storyline per folder, in file name order),
scripts/quests/<area>/*.lua (a storyline per area) and scripts/zones/<Zone>/**.lua. A scene is one event id in one
zone (a hand-kept scene may name several, `zones`: the same event wherever the player is); each distinct set of
parameters it is started with is a variant. Only calls whose event id is a number in the
source are listed: startEvent, startCutscene, startOptionalCutscene, the interaction framework's progressEvent,
event, cutscene, progressCutscene and priorityEvent, and what an onZoneIn gives back.

A scene started by an NPC carries that NPC's place (`pos = {x, y, z, rotation}`, from data/zones/<zone>/npcs.yaml),
for standing there before it is played.

Scenes the scripts do not name come from a hand-kept file, scene-overrides.json (--overrides; its own "about" says how
it is written): LandSandBoat has not scripted every mission. They are listed like any other scene, the entry's
`file` naming that file. vana-client-spoken's pipeline reads the same file for a storyline's lines.

A parameter that is not a number (or an enum such as xi.item.X, read from data/enums and scripts/enum) is written as
0, and the variant keeps the call's own text in `args`.

Python 3 standard library only.
"""
import argparse
import itertools
import json
import os
import re
import subprocess
import sys

CALLS = {"startEvent", "startCutscene", "startOptionalCutscene", "progressEvent", "event", "cutscene",
         "progressCutscene", "priorityEvent"}

MISSION_LINES = {
    "sandoria": "San d'Oria missions", "bastok": "Bastok missions", "windurst": "Windurst missions",
    "rotz": "Rise of the Zilart", "cop": "Chains of Promathia", "toau": "Treasures of Aht Urhgan",
    "wotg": "Wings of the Goddess", "acp": "A Crystalline Prophecy", "amk": "A Moogle Kupo d'Etat",
    "asa": "A Shantotto Ascension", "soa": "Seekers of Adoulin", "rov": "Rhapsodies of Vana'diel",
    "tvr": "The Voracious Resurgence",
}
QUEST_AREAS = {
    "sandoria": "San d'Oria", "bastok": "Bastok", "windurst": "Windurst", "jeuno": "Jeuno",
    "otherAreas": "other areas", "outlands": "Outlands", "ahtUrhgan": "Aht Urhgan", "crystalWar": "Crystal War",
    "abyssea": "Abyssea", "adoulin": "Adoulin", "hiddenQuests": "hidden quests", "voidwatch": "Voidwatch",
}

# --- Lua tokens ----------------------------------------------------------------------------------------------------

TOKEN = re.compile(r"""
    (?P<ws>\s+)
  | (?P<comment>--(?:\[(?P<ceq>=*)\[.*?\](?P=ceq)\]|[^\n]*))
  | (?P<str>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|\[(?P<seq>=*)\[.*?\](?P=seq)\])
  | (?P<num>0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+)
  | (?P<name>[A-Za-z_][A-Za-z_0-9]*)
  | (?P<op>\.\.\.|\.\.|==|~=|<=|>=|//|::|<<|>>|[-+*/%^\#&~|<>=(){}\[\];:,.])
""", re.S | re.X)


class Tok:
    __slots__ = ("kind", "text", "line")

    def __init__(self, kind, text, line):
        self.kind, self.text, self.line = kind, text, line

    def __repr__(self):
        return f"{self.kind}:{self.text}@{self.line}"


def tokenize(src):
    """The file's tokens, and each line's comment (the last one on the line), for labels."""
    toks, comments, pos, line = [], {}, 0, 1
    while pos < len(src):
        m = TOKEN.match(src, pos)
        if not m:  # a character Lua has no use for: step over it
            pos += 1
            continue
        kind, text = m.lastgroup, m.group()
        if kind == "comment":
            if not text.startswith("--["):
                comments[line] = text[2:].strip()
        elif kind != "ws":
            toks.append(Tok(kind, text, line))
        line += text.count("\n")
        pos = m.end()
    return toks, comments


def string_value(text):
    if text[0] in "\"'":
        return re.sub(r"\\(.)", r"\1", text[1:-1])
    return text[text.index("[", 1) + 1:text.rindex("]", 0, -1)]


# --- Where a token is: the tables and functions around it ---------------------------------------------------------

OPENERS = {"function", "if", "do", "repeat"}
CLOSERS = {"end", "until"}


class Frame:
    __slots__ = ("brace", "func", "key")

    def __init__(self, brace, func, key):
        self.brace, self.func, self.key = brace, func, key  # key: (kind, text) or None


def key_before(toks, i):
    """What toks[i] (a `{` or `function`) is assigned to: ("index", "xi.zone.X"), ("string", "Name"),
    ("name", "onTrigger") for `a.b.onTrigger =` and `onTrigger =`, or None."""
    if i < 2 or toks[i - 1].text != "=":
        return None
    j = i - 2
    if toks[j].text == "]":
        depth, k = 0, j
        while k >= 0:
            if toks[k].text == "]":
                depth += 1
            elif toks[k].text == "[":
                depth -= 1
                if depth == 0:
                    break
            k -= 1
        inner = toks[k + 1:j]
        if k > 0 and toks[k - 1].kind == "name" and toks[k - 1].text not in ("return", "local"):
            return None  # a[x] = ..., not a table's key (a key follows `{` or `,`)
        if len(inner) == 1 and inner[0].kind == "str":
            return ("string", string_value(inner[0].text).strip())
        return ("index", "".join(t.text for t in inner))
    if toks[j].kind == "name":
        return ("name", toks[j].text)
    return None


def walk(toks):
    """Yields (index, token, stack) for each token, the stack as it is before the token is applied."""
    stack = []
    for i, t in enumerate(toks):
        yield i, t, stack
        if t.kind == "op":
            if t.text == "{":
                stack.append(Frame(True, False, key_before(toks, i)))
            elif t.text == "}":
                while stack and not stack[-1].brace:  # unbalanced blocks inside: drop them
                    stack.pop()
                if stack:
                    stack.pop()
        elif t.kind == "name":
            if t.text in OPENERS:
                key = None
                if t.text == "function":
                    key = key_before(toks, i)
                    if key is None and i + 1 < len(toks) and toks[i + 1].kind == "name":  # function a.b:c(
                        j = i + 1
                        while j + 2 < len(toks) and toks[j + 1].text in (".", ":") and toks[j + 2].kind == "name":
                            j += 2
                        key = ("name", toks[j].text)
                stack.append(Frame(False, t.text == "function", key))
            elif t.text in CLOSERS:
                if stack and not stack[-1].brace:
                    stack.pop()


# --- Values ---------------------------------------------------------------------------------------------------------

def norm(name):
    return re.sub(r"[^a-z0-9]", "", name.lower())


def number(text):
    try:
        return int(text, 16) if text[:2].lower() == "0x" else int(text)
    except ValueError:
        return None  # a fraction: no event parameter


def load_enums(lsb):
    """{"xi.zone.LOWER_JEUNO": 245, ...} from data/enums/*.yaml and scripts/enum/*.lua."""
    enums = {}
    ydir = os.path.join(lsb, "data", "enums")
    for name in sorted(os.listdir(ydir)) if os.path.isdir(ydir) else []:
        if not name.endswith(".yaml"):
            continue
        table, in_values = None, False
        with open(os.path.join(ydir, name), encoding="utf-8") as f:
            for raw in f:
                m = re.match(r"\s+table:\s*([A-Za-z_.]+)", raw)
                if m and not in_values:
                    table = m.group(1)
                elif raw.startswith("values:"):
                    in_values = True
                elif in_values and table:
                    m = re.match(r"\s+([A-Za-z_0-9]+):\s*(-?(?:0[xX][0-9a-fA-F]+|\d+))\s*(?:#.*)?$", raw)
                    if m:
                        enums[f"{table}.{m.group(1).upper()}"] = int(m.group(2), 0)
    ldir = os.path.join(lsb, "scripts", "enum")
    for name in sorted(os.listdir(ldir)) if os.path.isdir(ldir) else []:
        if name.endswith(".lua"):
            with open(os.path.join(ldir, name), encoding="utf-8", errors="replace") as f:
                lua_enums(f.read(), enums)
    return enums


def lua_enums(src, enums):
    """`xi.a.b = { NAME = 1, SUB = { NAME = 2 } }` -> xi.a.b.NAME, xi.a.b.SUB.NAME."""
    toks, _ = tokenize(src)
    paths = []  # one per open brace: its dotted path, or None
    for i, t in enumerate(toks):
        if t.text == "{" and t.kind == "op":
            path = None
            if i >= 2 and toks[i - 1].text == "=" and toks[i - 2].kind == "name":
                j = i - 2
                chain = [toks[j].text]
                while j >= 2 and toks[j - 1].text == "." and toks[j - 2].kind == "name":
                    j -= 2
                    chain.insert(0, toks[j].text)
                if paths:
                    path = paths[-1] and len(chain) == 1 and f"{paths[-1]}.{chain[0]}"
                elif chain[0] == "xi":
                    path = ".".join(chain)
            paths.append(path or None)
        elif t.text == "}" and t.kind == "op":
            if paths:
                paths.pop()
        elif (t.kind == "name" and paths and paths[-1] and i + 2 < len(toks) and toks[i + 1].text == "="
              and toks[i - 1].text in ("{", ",")):
            v = toks[i + 2]
            neg = v.text == "-" and i + 3 < len(toks)
            v = toks[i + 3] if neg else v
            if v.kind == "num" and (i + (4 if neg else 3) >= len(toks) or toks[i + (4 if neg else 3)].text in (",", "}")):
                n = number(v.text)
                if n is not None:
                    enums[f"{paths[-1]}.{t.text}"] = -n if neg else n


def split_args(toks, i):
    """toks[i] is `(` or `{`: its comma-separated parts as token lists, and the index of the closing token."""
    close = {"(": ")", "{": "}", "[": "]"}
    depth, parts, cur = [], [], []
    j = i
    while j < len(toks):
        t = toks[j]
        if t.kind == "op" and t.text in close:
            depth.append(close[t.text])
            if len(depth) > 1:
                cur.append(t)
        elif t.kind == "op" and depth and t.text == depth[-1]:
            depth.pop()
            if not depth:
                if cur:
                    parts.append(cur)
                return parts, j
            cur.append(t)
        elif t.kind == "name" and t.text == "function":
            return None, j  # a closure as an argument: not a call this tool reads
        elif t.kind == "op" and t.text in (",", ";") and len(depth) == 1:
            parts.append(cur)
            cur = []
        else:
            cur.append(t)
        j += 1
    return None, j


def value(toks, enums):
    """The integer a short expression stands for, or None: a number, -number, an enum, bit.bor(...) of those."""
    if not toks:
        return None
    if toks[0].text == "-" and len(toks) > 1:
        v = value(toks[1:], enums)
        return None if v is None else -v
    if len(toks) == 1 and toks[0].kind == "num":
        return number(toks[0].text)
    text = "".join(t.text for t in toks)
    if text in enums:
        return enums[text]
    if text.startswith("bit.bor(") and toks[-1].text == ")":
        parts, end = split_args(toks, 3)
        if parts and end == len(toks) - 1:
            vals = [value(p, enums) for p in parts]
            if None not in vals:
                out = 0
                for v in vals:
                    out |= v
                return out
    return None


def text_of(toks):
    out = ""
    for t in toks:
        if out and t.text not in (",", ")", "]", ".", ":", "(", "[") and out[-1] not in ("(", "[", ".", ":"):
            out += " "
        out += t.text
    return out


# --- Scanning one file ---------------------------------------------------------------------------------------------

class Found:
    """One start of an event in the source."""
    __slots__ = ("zone", "event", "params", "text_table", "args", "who", "when", "note", "line", "pos")

    def __init__(self, **kw):
        for k in self.__slots__:
            setattr(self, k, kw.get(k))


def params_of(parts, enums):
    """(params without trailing zeros, text_table or None, the call's text if a parameter was not a number)."""
    params, table, loose = [0] * 8, None, False
    if len(parts) == 1 and parts[0] and parts[0][0].text == "{":
        entries, _ = split_args(parts[0], 0)
        for e in entries or []:
            if len(e) >= 5 and e[0].text == "[" and e[2].text == "]" and e[3].text == "=":
                idx, v = number(e[1].text) if e[1].kind == "num" else None, value(e[4:], enums)
                if idx is not None and 0 <= idx < 8:
                    loose |= v is None
                    params[idx] = v or 0
            elif len(e) >= 3 and e[0].text == "text_table" and e[1].text == "=":
                table = value(e[2:], enums)
    else:
        for n, p in enumerate(parts[:9]):
            v = value(p, enums)
            if p and p[0].text == "{":  # options after plain parameters: not a form LSB reads
                loose = True
            elif n == 8:
                table = v
            else:
                loose |= v is None
                params[n] = v or 0
    while params and params[-1] == 0:
        params.pop()
    if table is not None and table < 0:
        table = None
    args = ", ".join(text_of(p) for p in parts) if loose else None
    return [p & 0xFFFFFFFF for p in params], table, args


def handler(stack, depth):
    """What the function frame at `depth` is, in words, or None: "onTrigger", "after event 3", "onTriggerAreaEnter 1"."""
    key = stack[depth].key
    outer = next((g.key for g in reversed(stack[:depth]) if g.brace), None)
    if key is None:  # onZoneIn = { function() ... end }
        key = outer
    if key and key[0] == "name":
        return key[1]
    if key and key[0] == "index" and key[1].lstrip("-").isdigit() and outer and outer[0] == "name":
        if outer[1] in ("onEventFinish", "onEventUpdate"):
            return f"{'after' if outer[1] == 'onEventFinish' else 'during'} event {key[1]}"
        return f"{outer[1]} {key[1]}"
    return None


def context(stack, zones, fixed_zone):
    """(zone id or None, who, when) for a token under this stack."""
    zone, who, when = fixed_zone, None, None
    for depth in range(len(stack) - 1, -1, -1):
        f = stack[depth]
        if f.func and when is None:  # the innermost function with a name of its own (a `caseof` arm has none)
            when = handler(stack, depth)
        elif f.brace and f.key:
            if f.key[0] == "string" and who is None:
                who = f.key[1]
            elif f.key[0] == "index" and f.key[1].startswith("xi.zone.") and zone is None:
                zone = zones.get(norm(f.key[1][len("xi.zone."):]))
    return zone, who, when


def in_zone_in(stack):
    """True when the innermost function is an onZoneIn."""
    for depth in range(len(stack) - 1, -1, -1):
        f = stack[depth]
        if f.func:
            key = f.key
            if key is None:
                key = next((g.key for g in reversed(stack[:depth]) if g.brace), None)
            return bool(key and key[0] == "name" and key[1] == "onZoneIn")
    return False


ZONE_LIST = re.compile(r"\blocal\s+(\w+)\s*=\s*\{([^{}]*)\}")
ZONE_LOOP = re.compile(r"\bfor\s+\w+\s*,\s*(\w+)\s+in\s+i?pairs\(\s*(\w+)\s*\)\s*do\b(.*?)\bend\b", re.S)
STARTED_ELSEWHERE = "started elsewhere"


def scan(src, zones, enums, fixed_zone=None, who=None):
    """The event starts in one file's source, and counts of the calls left out: {"computed": n, "no_zone": n}.

    A start is placed by the zone table it stands in. Three forms stand outside one and are followed to their
    zones: a helper function or a table written at the top of the file and named inside a zone's table (or as a
    zone's whole table, `[xi.zone.X] = shared`); a table given to each zone of a list in a loop (`for _, zone in
    ipairs(cities) do sections[zone] = shared end`); and an event the file only handles the end of (a key of
    onEventFinish or onEventUpdate with no start in the file: it is started by a zone's own script, or with an
    id worked out), listed as "started elsewhere"."""
    toks, comments = tokenize(src)
    found, skipped = [], {"computed": 0, "no_zone": 0}
    loose = {}    # top-level name -> starts written under it, outside any zone's table
    handled = []  # (zone or None, top-level name or None, event): keys of onEventFinish / onEventUpdate

    def top_name(stack):
        key = stack[0].key if stack else None
        return key[1] if key and key[0] == "name" else None

    def make(i, zone, npc, handler, event, parts, when=None):
        j = i - 2  # ['Levil'] = mission:event(103): the field the call is the value of
        while j >= 2 and toks[j - 1].text == "." and toks[j - 2].kind == "name":
            j -= 2
        if parts is not None and toks[i - 1].text == ":" and j >= 0:
            field = key_before(toks, j)
            if field and field[0] == "string":
                npc = field[1]
            elif field and field[0] == "name" and handler is None:
                handler = field[1]
        params, table, args = params_of(parts, enums) if parts is not None else ([], None, None)
        found.append(Found(zone=zone, event=event, params=params, text_table=table, args=args, who=npc or who,
                           when=when or handler, note=comments.get(toks[i].line), line=toks[i].line))

    def add(i, stack, event, parts, when=None):
        zone, npc, handler = context(stack, zones, fixed_zone)
        if zone is None:
            name = top_name(stack)
            if name:
                loose.setdefault(name, []).append((i, event, parts, when or handler))
            else:
                skipped["no_zone"] += 1
            return
        make(i, zone, npc, handler, event, parts, when)

    def place(name, zone, npc=None, handler=None):
        """The starts written under a top-level name, in the zone it is used in."""
        for i, event, parts, when in loose.get(name, []):
            if parts is None:
                handled.append((zone, None, event, i))
            else:
                make(i, zone, npc, handler, event, parts, when)
        placed.add(name)

    placed = set()
    for i, t, stack in walk(toks):
        if t.kind == "op" and t.text == "[" and i + 3 < len(toks) and toks[i + 1].kind == "num" \
                and toks[i + 2].text == "]" and toks[i + 3].text == "=":
            inner = next((f.key for f in reversed(stack) if f.brace), None)
            if inner and inner[0] == "name" and inner[1] in ("onEventFinish", "onEventUpdate"):
                event = number(toks[i + 1].text)
                zone = context(stack, zones, fixed_zone)[0]
                if zone is None and top_name(stack):
                    loose.setdefault(top_name(stack), []).append((i, event, None, None))
                elif zone is not None:
                    handled.append((zone, None, event, i))
            continue
        if t.kind != "name":
            continue
        nxt = toks[i + 1] if i + 1 < len(toks) else None
        if t.text in loose and stack and (i == 0 or toks[i - 1].text not in (".", ":", "local", "function")):
            # a helper or a shared table, named where a zone's table (or the zone's own key) says which zone
            zone, npc, handler = context(stack, zones, fixed_zone)
            if zone is None and toks[i - 1].text == "=" and toks[i - 2].text == "]":
                key = key_before(toks, i)
                if key and key[0] == "index" and key[1].startswith("xi.zone."):
                    zone = zones.get(norm(key[1][len("xi.zone."):]))
            if zone is not None:
                place(t.text, zone, npc, handler)
        if t.text in CALLS and i > 0 and toks[i - 1].text == ":" and nxt and nxt.text == "(":
            parts, _ = split_args(toks, i + 1)
            if not parts:  # `:cutscene()` after an event, or a call this tool cannot read
                continue
            event = value(parts[0], enums)
            if event is None or event < 0:
                skipped["computed"] += 1
                continue
            add(i, stack, event, parts[1:])
        elif t.text in ("return", "cs") and nxt and in_zone_in(stack):
            j = i + 1
            if t.text == "cs":  # Zone.lua's `cs = 535`, given back at the end
                if nxt.text != "=" or (i > 0 and toks[i - 1].text in (".", ":")) or i + 2 >= len(toks):
                    continue
                j = i + 2
            if toks[j].text == "{":
                parts, end = split_args(toks, j)
                event = value(parts[0], enums) if parts else None
                table = value(parts[1], enums) if parts and len(parts) > 1 else None
            else:
                end = j + (1 if toks[j].text == "-" else 0)
                event, table = value(toks[j:end + 1], enums), None
            after = toks[end + 1] if end + 1 < len(toks) else None
            if event is None or event < 0 or (after and after.kind == "op" and after.text not in ("}", ";")):
                continue
            n = len(found)
            add(i, stack, event, [], when="on zone-in")
            if len(found) > n and table is not None and table >= 0:
                found[-1].text_table = table
    lists = {}
    for m in ZONE_LIST.finditer(src):
        ids = [zones.get(norm(z)) for z in re.findall(r"xi\.zone\.([A-Za-z0-9_]+)", m.group(2))]
        if ids and all(z is not None for z in ids):
            lists[m.group(1)] = ids
    for m in ZONE_LOOP.finditer(src):
        given = re.search(r"\[\s*" + re.escape(m.group(1)) + r"\s*\]\s*=\s*(\w+)", m.group(3))
        if given and given.group(1) in loose and m.group(2) in lists:
            for zone in lists[m.group(2)]:
                place(given.group(1), zone)
    skipped["no_zone"] += sum(1 for name, rows in loose.items() if name not in placed for r in rows if r[2] is not None)
    started = {(f.zone, f.event) for f in found}
    for zone, _, event, i in handled:
        if (zone, event) not in started:
            started.add((zone, event))
            found.append(Found(zone=zone, event=event, params=[], text_table=None, args=None, who=who,
                               when=STARTED_ELSEWHERE, note=None, line=toks[i].line))
    return found, skipped


# --- The catalogue --------------------------------------------------------------------------------------------------

def load_zones(lsb):
    """({normalised name: id}, {id: yaml key})."""
    by_name, keys, in_values = {}, {}, False
    with open(os.path.join(lsb, "data", "enums", "zone.yaml"), encoding="utf-8") as f:
        for raw in f:
            if raw.startswith("values:"):
                in_values = True
            elif in_values:
                m = re.match(r"\s+([A-Za-z_0-9]+):\s*(\d+)", raw)
                if m:
                    by_name[norm(m.group(1))] = int(m.group(2))
                    keys.setdefault(int(m.group(2)), m.group(1))
    return by_name, keys


def load_places(lsb, zones):
    """{(zone id, normalised NPC script name): [x, y, z, rotation]} from data/zones/<zone>/npcs.yaml: where the NPC a
    scene is started by stands (the first of that name with a place)."""
    places = {}
    zdir = os.path.join(lsb, "data", "zones")
    for d in sorted(os.listdir(zdir)) if os.path.isdir(zdir) else []:
        zid, path = zones.get(norm(d)), os.path.join(zdir, d, "npcs.yaml")
        if zid is None or not os.path.isfile(path):
            continue
        script = None
        with open(path, encoding="utf-8") as f:
            for raw in f:
                if re.match(r"  \S.*:\s*$", raw):
                    script = None
                    continue
                m = re.match(r"    script:\s*(\S+)", raw)
                if m:
                    script = m.group(1).strip("'\"")
                    continue
                m = re.match(r"    at:\s*\[([^\]]*)\]", raw)
                if m and script:
                    try:
                        at = [float(v) for v in m.group(1).split(",")]
                    except ValueError:
                        continue
                    if len(at) >= 3:
                        places.setdefault((zid, norm(script)), (at + [0.0])[:4])
    return places


def pretty(stem):
    return re.sub(r"\s+", " ", stem.replace("_", " ")).strip()


def story_order(name):
    """Where an entry sits in its storyline, from its name: "1-7 Meeting of the Minds" by its numbers, one with
    none after those, by name. The same order entry_title gives a script."""
    m = re.match(r"(\d+(?:-\d+)*)\s+(.*)$", name)
    nums = [int(n) for n in m.group(1).split("-")] if m else []
    return (0 if nums else 1, nums, (m.group(2) if m else name).lower())


def entry_title(stem, src):
    """("1-7 Meeting of the Minds", sort key) from `1_7_Meeting_of_the_Minds` and the file's header comment."""
    m = re.match(r"((?:\d+_)+)(.*)$", stem)
    nums = [int(n) for n in m.group(1).split("_") if n] if m else []
    name = pretty(m.group(2) if m else stem)
    for raw in src.splitlines()[:6]:  # the header's own spelling ("Vana'diel"), when it is the same name
        head = raw.lstrip("-").strip()
        if head and "_" not in head and norm(head) == norm(name):
            name = head
            break
    prefix = "-".join(str(n) for n in nums)
    return (f"{prefix} {name}" if prefix else name), (0 if nums else 1, nums, name.lower())


def group(found):
    """Found starts -> scenes [{zone, event, label, variants}], in order of first appearance."""
    scenes = {}
    for f in found:
        s = scenes.setdefault((f.zone, f.event), {"zone": f.zone, "event": f.event, "labels": [], "variants": {},
                                                  "pos": None})
        s["pos"] = s["pos"] or f.pos
        label = ", ".join(x for x in (f.who and pretty(f.who), f.when) if x)
        if label and label not in s["labels"]:
            s["labels"].append(label)
        key = (tuple(f.params), f.text_table, f.args)
        v = s["variants"].setdefault(key, {"params": f.params, "text_table": f.text_table, "args": f.args, "notes": []})
        if f.note and f.note not in v["notes"]:
            v["notes"].append(f.note)
    out = []
    for s in scenes.values():
        out.append({"zone": s["zone"], "event": s["event"], "label": "; ".join(s["labels"][:3]), "pos": s["pos"],
                    "variants": [{"params": v["params"], "text_table": v["text_table"], "args": v["args"],
                                  "label": "; ".join(v["notes"][:2])} for v in s["variants"].values()]})
    return out


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def lua_files(folder):
    return sorted(n for n in os.listdir(folder) if n.endswith(".lua"))


def load_overrides(path):
    """scene-overrides.json as {storyline id: [(entry name, [scene])]}; {} when there is no such file. The id is the
    catalogue's: `rov` for missions/rov, `quests-jeuno` for quests/jeuno. A scene comes back in the catalogue's own
    shape, with `zones` when it plays in several (`zone` is then the first), and `ask` when its variants are options
    to choose between (a `note` is for whoever reads the file, and is not listed). An `either` comes back as one
    scene holding its ways (`either`: [{label, scenes}]), with the first way's first scene's zone and event as its
    own. What is wrong in the file is an error naming the entry: a scene left out silently would not be missed."""
    if not path or not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        doc = json.load(f)
    out = {}
    for source, entries in (doc.get("storylines") or {}).items():
        kind, _, name = source.partition("/")
        if kind not in ("missions", "quests") or not name:
            raise ValueError(f"{path}: {source!r} is not missions/<folder> or quests/<area>")
        rows = out.setdefault(name if kind == "missions" else "quests-" + name, [])
        for e in entries:
            def one(s):
                # what it can be started with: its options when it has them, else its params once
                starts = s.get("options") or [{"params": s.get("params") or [], "label": ""}]
                params = [v for o in starts for v in (o.get("params") or [])]
                where = s.get("zones") if "zones" in s else [s.get("zone")]
                if not where or not all(type(v) is int for v in (*where, s.get("event"), *params)):
                    raise ValueError(f"{path}: {e.get('name')!r}: a scene needs a zone (or zones) and an event, "
                                     f"and its params, as numbers: {s!r}")
                label = (s.get("label") or "") + (" (optional)" if s.get("optional") else "")
                questions = s.get("questions") or {}
                if not (isinstance(questions, dict) and all(k.isdigit() and 1 <= int(k) <= 8 and isinstance(v, str) and v
                                                            for k, v in questions.items())):
                    raise ValueError(f"{path}: {e.get('name')!r}: questions names parameters 1 to 8: {s!r}")
                questions = {int(k) - 1: v for k, v in questions.items()}
                pos = s.get("pos")
                if pos is not None and not (isinstance(pos, list) and len(pos) in (3, 4)
                                            and all(type(v) in (int, float) for v in pos)):
                    raise ValueError(f"{path}: {e.get('name')!r}: pos is [x, y, z] or [x, y, z, rotation]: {s!r}")
                # `copies` (the same scene under another event id) are not listed: the browser plays the scene
                return {"zone": where[0], "zones": list(where) if len(where) > 1 else None,
                        "event": s["event"], "label": label, "pos": None, "ask": bool(s.get("options")),
                        "rehome": bool(s.get("rehome")),
                        "said": {"pos": (list(pos) + [0])[:4] if pos else None, "optional": bool(s.get("optional")),
                                 "label": s.get("label") or "", "questions": questions},
                        "copies": [{"event": c.get("event"), "zones": c.get("zones") or [c.get("zone")]}
                                   for c in s.get("copies") or []],
                        "variants": [{"params": list(o.get("params") or []), "text_table": None,
                                      "args": None, "label": o.get("label") or ""} for o in starts]}

            scenes = []
            for s in e.get("scenes") or []:
                if "either" not in s:
                    scenes.append(one(s))
                    continue
                # `either`: ways through this part of the story of which a player sees one, each a few scenes
                ways = [{"label": w.get("label") or "", "scenes": [one(x) for x in w.get("scenes") or []]}
                        for w in s["either"]]
                if len(ways) < 2 or not all(w["scenes"] for w in ways):
                    raise ValueError(f"{path}: {e.get('name')!r}: `either` needs two ways or more, each with "
                                     f"its scenes: {s!r}")
                first = ways[0]["scenes"][0]
                scenes.append({"zone": first["zone"], "zones": None, "event": first["event"], "pos": None,
                               "label": s.get("label") or "", "ask": False, "variants": first["variants"],
                               "either": ways, "choice": s.get("choice")})
            if not e.get("name"):
                raise ValueError(f"{path}: an entry of {source!r} has no name")
            rows.append((e["name"], scenes))
    return out


def merge_overrides(storylines, overrides, file="scene-overrides.json"):
    """Add the hand-kept scenes: to the entry of the same name when the scripts have one (a scene it already has
    is left as the scripts give it but takes the file's place in the order; an `either` gathers the scripted
    scenes it names into its ways; a `rehome` scene is taken out of the entry the scripts put it under, wherever
    that is), else as a new entry, put where its number says in a storyline that numbers
    its entries (1-1 before 1-2) and after the scripted ones in one that does not; a storyline the scripts lack is
    added at the end. Returns how many scenes were added."""
    added, emptied = 0, []   # emptied: entries a scene was rehomed out of
    for sid, rows in overrides.items():
        line = next((s for s in storylines if s["id"] == sid), None)
        if line is None:
            quest = sid.startswith("quests-")
            name = ("Quests: " + QUEST_AREAS.get(sid[7:], pretty(sid[7:]))) if quest else MISSION_LINES.get(sid, pretty(sid))
            line = {"id": sid, "name": name, "kind": "quest" if quest else "mission", "entries": []}
            storylines.append(line)
        for name, scenes in rows:
            entry = next((e for e in line["entries"] if e["name"] == name), None)
            if entry is None:
                entry = {"name": name, "file": file, "scenes": []}
                line["entries"].append(entry)
            # The file's scenes for this entry are in the order they play. A scene the scripts already list is
            # taken from where the scripts put it (kept as they give it: place, parameters), so naming scripted
            # scenes in the file is how their order is put right; the whole run then stands where the earliest
            # of them stood, or at the end when none was scripted.
            at, run = [None], []

            def take(zone, event):
                found = next((i for i, x in enumerate(entry["scenes"]) if not x.get("either")
                              and (x["zone"], x["event"]) == (zone, event)), None)
                if found is None:
                    return None
                at[0] = found if at[0] is None else min(at[0], found)
                return entry["scenes"].pop(found)

            def unhome(zone, event):
                """A scene the scripts put under another mission or quest, taken out of it: `rehome`."""
                for other in storylines:
                    for e in other["entries"]:
                        if e is entry:
                            continue
                        for i, x in enumerate(e["scenes"]):
                            if not x.get("either") and (x["zone"], x["event"]) == (zone, event):
                                emptied.append(e)
                                return e["scenes"].pop(i)
                return None

            def lay(scripted, s):
                """The scene to list for the file's `s`: the scripts' own when they have it (its place, its
                parameters, its options), with the label, optional mark and place the file gives laid over."""
                said = s.pop("said", None) or {}
                if said.get("pos"):   # where to stand, when the scripts' place for it (its NPC's) is wrong
                    (scripted or s)["pos"] = said["pos"]
                if scripted:
                    if said.get("questions"):
                        scripted["questions"] = said["questions"]
                    if said.get("label"):
                        scripted["label"] = said["label"]
                    if said.get("optional"):
                        scripted["label"] += " (optional)"
                return scripted or s

            for s in scenes:
                if s.get("either"):   # the scripts list each way's scenes as if all were seen: into their ways
                    for way in s["either"]:
                        way["scenes"] = [lay(take(sub["zone"], sub["event"]), sub) for sub in way["scenes"]]
                        for sub in way["scenes"]:
                            sub.pop("rehome", None)
                    first = s["either"][0]["scenes"][0]
                    s["zone"], s["event"], s["variants"] = first["zone"], first["event"], first["variants"]
                    run.append(s)
                    added += 1
                else:
                    scripted = take(s["zone"], s["event"])
                    if s.get("zones"):   # one scene wherever the player is: the scripts' copy in each zone goes
                        for z in s["zones"][1:]:
                            take(z, s["event"])
                        scripted = None
                    if scripted is None and s.pop("rehome", False):
                        # the scripts have it under the wrong mission or quest: it comes here with what they say
                        # of it (the place of its NPC), under the file's label; a note on its old home stays there
                        moved = unhome(s["zone"], s["event"])
                        if moved:
                            s["pos"] = moved["pos"]
                            s["label"] = s["label"] or moved["label"]
                            if not s["ask"]:
                                s["variants"] = [dict(v, label="") for v in moved["variants"]]
                    s.pop("rehome", None)
                    run.append(lay(scripted, s))
                    added += scripted is None
            where = len(entry["scenes"]) if at[0] is None else at[0]
            entry["scenes"][where:where] = run
        if any(story_order(e["name"])[0] == 0 for e in line["entries"]):   # stable: unnumbered ones keep their order
            line["entries"].sort(key=lambda e: story_order(e["name"])[:2])
    for line in storylines:   # an entry whose only scene was rehomed is gone
        line["entries"] = [e for e in line["entries"] if e["scenes"] or not any(e is x for x in emptied)]
    return added


def computed(scene):
    """True when the scripts start the scene with a value they work out (an `args` text), not a fixed number."""
    return any(v.get("args") for v in scene["variants"])


def split_top(text):
    """A call's argument text at its top-level commas: "a, f(b, c), {d, e}" -> ["a", "f(b, c)", "{d, e}"]."""
    out, depth, at = [], 0, 0
    for i, ch in enumerate(text):
        depth += ch in "({[" 
        depth -= ch in ")}]"
        if ch == "," and depth == 0:
            out.append(text[at:i].strip())
            at = i + 1
    return out + [text[at:].strip()] if text.strip() else out


def worked_out(args):
    """{parameter (from 0): the script's own expression} for the values a call works out, from its text: either
    `{[7] = isLionGhost }` or `0, 0, rank6, isLionGhost`. A plain number is fixed, not worked out."""
    text = (args or "").strip()
    out = {}
    if text.startswith("{") and text.endswith("}"):
        for part in split_top(text[1:-1]):
            m = re.match(r"\[\s*(\d+)\s*\]\s*=\s*(.+)$", part, re.S)
            if m and not re.fullmatch(r"-?\d+", m.group(2).strip()):
                out[int(m.group(1))] = " ".join(m.group(2).split())
    else:
        for n, part in enumerate(split_top(text)[:8]):
            if part and not re.fullmatch(r"-?(\d+|0[xX][0-9a-fA-F]+)", part):
                out[n] = " ".join(part.split())
    return out


OPTION_LIMIT = 8


YES_NO = re.compile(r"^(?P<when>.+?)\s+and\s+(?P<yes>-?\d+)\s+or\s+(?P<no>-?\d+)$", re.S)


def meanings(name, script=None):
    """What the numbers of a worked-out value mean, where the script says: {number: "yes" | "no"} for a value
    that is `<condition> and 1 or 0`, written in the call or as the `local` the call names (`script` is the
    file's text). Empty when the script works the value out another way, or in two ways that disagree."""
    def yes_no(expr):
        m = YES_NO.match(re.sub(r"\s*--.*$", "", expr).strip())
        return {int(m.group("yes")): "yes", int(m.group("no")): "no"} if m else {}

    expr = name.strip()
    if script and re.fullmatch(r"[A-Za-z_]\w*", expr):
        found = [yes_no(d) for d in re.findall(r"\blocal\s+" + re.escape(expr) + r"\s*=\s*(.+)", script)]
        # defined several times in one file (a start a zone): taken only when every one gives the same numbers
        return found[0] if found and all(f == found[0] for f in found) else {}
    return yes_no(expr)


def option_label(value, says, means):
    """An option as the browser lists it: what the number means when the script says ("yes", "no"), else the
    number, and the line it leads to. A number the event tests but the script never sends says so."""
    word = means.get(value) or (f"{value} (the scripts never send it)" if means else str(value))
    return word + (f': "{says}"' if says else "")


def apply_options(scenes, options, script=None):
    """Where the scripts start a scene with a value they work out, and the event's own code says that value
    changes what is said (data/event-options.json, made by vana-client-spoken's tools/event_options.py from the
    game's files: {"zone:event": {"params": [{param, values: [{value, says}]}]}}), the scene asks. It gets
    `asks`, one question a worked-out parameter ({index, name: the script's expression, values: [{value,
    label}]}), and its variants become every combination of the answers, on top of the numbers the script
    fixes. A parameter the event tests but the script never varies is not asked about. A scene the hand-kept
    file already gave options keeps them. `script` is the text of the file the scenes are from, when they are
    from one: it says what the numbers mean (`meanings`). Returns how many scenes took options."""
    n = 0
    for top in scenes:
        for s in plain_scenes(top):
            found = (options.get(f"{s['zone']}:{s['event']}") or {}).get("params")
            start = next((v for v in s["variants"] if v.get("args")), None)
            if not found or start is None or s.get("ask"):
                continue
            names = worked_out(start["args"])
            # a question the hand-kept file names is one where the script's own name says the wrong thing of this
            # event (it sends a yes or no where the event tests for another number): the numbers stand as they are
            ours = s.pop("questions", None) or {}
            asks = [{"index": p["param"], "name": ours.get(p["param"]) or names[p["param"]],
                     "values": [{"value": v["value"],
                                 "label": option_label(v["value"], v["says"], {} if p["param"] in ours
                                                       else meanings(names[p["param"]], script))}
                                for v in p["values"]]}
                    for p in found if p["param"] in names]
            if not asks:
                continue
            base = (list(start["params"]) + [0] * 8)[:8]
            variants = []
            for combo in itertools.islice(itertools.product(*(a["values"] for a in asks)), OPTION_LIMIT):
                row = list(base)
                for a, v in zip(asks, combo):
                    row[a["index"]] = v["value"]
                while row and row[-1] == 0:
                    row.pop()
                variants.append({"params": row, "text_table": start["text_table"], "args": None,
                                 "label": "; ".join(f'{a["name"]} = {v["label"]}' for a, v in zip(asks, combo))})
            s["variants"], s["ask"], s["asks"], s["base"] = variants, True, asks, base
            n += 1
    return n


def build(lsb, overrides=None, options=None):
    zones, zone_keys = load_zones(lsb)
    enums = load_enums(lsb)
    places = load_places(lsb, zones)
    scripts = os.path.join(lsb, "scripts")
    stats = {"files": 0, "computed": 0, "no_zone": 0}

    def scan_file(path, **kw):
        found, skipped = scan(read(path), zones, enums, **kw)
        for f in found:
            f.pos = places.get((f.zone, norm(f.who))) if f.who else None
        stats["files"] += 1
        for k, n in skipped.items():
            stats[k] += n
        return found

    def storyline(sid, name, kind, folder, files):
        entries = []
        for fname in files:
            path = os.path.join(folder, fname)
            scenes = group(scan_file(path))
            if scenes:
                title, order = entry_title(fname[:-4], read(path))
                entries.append((order, {"name": title, "file": os.path.relpath(path, scripts), "scenes": scenes}))
        entries.sort(key=lambda e: e[0])
        return {"id": sid, "name": name, "kind": kind, "entries": [e for _, e in entries]} if entries else None

    storylines = []
    mdir = os.path.join(scripts, "missions")
    lines = [d for d in sorted(os.listdir(mdir)) if os.path.isdir(os.path.join(mdir, d))]
    for d in [d for d in MISSION_LINES if d in lines] + [d for d in lines if d not in MISSION_LINES]:
        storylines.append(storyline(d, MISSION_LINES.get(d, pretty(d)), "mission", os.path.join(mdir, d),
                                    lua_files(os.path.join(mdir, d))))
    qdir = os.path.join(scripts, "quests")
    areas = [d for d in sorted(os.listdir(qdir)) if os.path.isdir(os.path.join(qdir, d))]
    for d in [d for d in QUEST_AREAS if d in areas] + [d for d in areas if d not in QUEST_AREAS]:
        storylines.append(storyline("quests-" + d, "Quests: " + QUEST_AREAS.get(d, pretty(d)), "quest",
                                    os.path.join(qdir, d), lua_files(os.path.join(qdir, d))))
    storylines.append(storyline("quests", "Quests: others", "quest", qdir, lua_files(qdir)))
    storylines = [s for s in storylines if s]
    stats["overrides"] = merge_overrides(storylines, overrides or {})
    storylines = [s for s in storylines if s["entries"]]
    stats["options"] = 0
    for e in (e for s in storylines for e in s["entries"]):
        path = os.path.join(scripts, e["file"]) if e.get("file") else None
        stats["options"] += apply_options(e["scenes"], options or {}, read(path) if path and os.path.isfile(path) else None)

    zone_names, by_zone = {}, {}
    zdir = os.path.join(scripts, "zones")
    for d in sorted(os.listdir(zdir)):
        zid = zones.get(norm(d))
        if zid is None or not os.path.isdir(os.path.join(zdir, d)):
            continue
        zone_names[zid] = pretty(d)
        found = []
        for root, dirs, files in os.walk(os.path.join(zdir, d)):
            dirs.sort()
            for fname in sorted(files):
                if fname.endswith(".lua"):
                    who = None if fname in ("Zone.lua", "IDs.lua", "DefaultActions.lua") else fname[:-4]
                    found += scan_file(os.path.join(root, fname), fixed_zone=zid, who=who)
        own = group(found)
        stats["options"] = stats.get("options", 0) + apply_options(own, options or {})
        for s in own:
            by_zone.setdefault(zid, []).append({**s, "source": ""})
    for line in storylines:
        for e in line["entries"]:
            for s in (x for top in e["scenes"] for x in plain_scenes(top)):
                for z in s.get("zones") or [s["zone"]]:   # a scene that plays in several zones is in each one's list
                    zone_names.setdefault(z, pretty(zone_keys.get(z, str(z))).title())
                    by_zone.setdefault(z, []).append({**s, "zone": z, "zones": None,
                                                      "source": f"{line['name']}: {e['name']}"})
    for rows in by_zone.values():
        rows.sort(key=lambda s: s["event"])  # stable: the zone's own scripts first

    stats["storylines"] = len(storylines)
    stats["entries"] = sum(len(s["entries"]) for s in storylines)
    stats["scenes"] = sum(len(plain_scenes(x)) for s in storylines for e in s["entries"] for x in e["scenes"])
    stats["zones"] = len(by_zone)
    stats["zone_scenes"] = sum(len(r) for r in by_zone.values())
    stats["placed"] = sum(1 for r in by_zone.values() for s in r if s["pos"])
    return {"storylines": storylines, "zones": zone_names, "by_zone": by_zone}, stats


# --- Lua out --------------------------------------------------------------------------------------------------------

def lua_str(s):
    s = s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ").replace("\r", " ")
    return '"' + "".join(c if " " <= c else " " for c in s) + '"'


def places(scene):
    """Every (zone, event) a plain scene is heard as: each of its zones, and each of its copies' (the same scene
    under another event id). What vana-client-spoken reads for where a storyline's lines are."""
    out = [(z, scene["event"]) for z in scene.get("zones") or [scene["zone"]]]
    for c in scene.get("copies") or []:
        out += [(z, c["event"]) for z in c["zones"]]
    return out


def plain_scenes(scene):
    """The scenes that play: the scene itself, or every scene of every way of an `either`."""
    if scene.get("either"):
        return [x for way in scene["either"] for x in way["scenes"]]
    return [scene]


def lua_scene(s, extra=""):
    variants = []
    for v in s["variants"]:
        parts = ["params={" + ",".join(str(p) for p in v["params"]) + "}"]
        if v["text_table"] is not None:
            parts.append(f"text_table={v['text_table']}")
        if v["args"]:
            parts.append("args=" + lua_str(v["args"]))
        if v["label"]:
            parts.append("label=" + lua_str(v["label"]))
        variants.append("{" + ",".join(parts) + "}")
    if s.get("choice"):
        extra += "choice=" + lua_str(s["choice"]) + ","
    if s.get("either"):
        extra += "either={" + ",".join(
            "{label=" + lua_str(w["label"]) + ",scenes={" + ",".join(lua_scene(x) for x in w["scenes"]) + "}}"
            for w in s["either"]) + "},"
    if s.get("ask"):
        extra += "ask=true,"
    if s.get("asks"):   # one question a worked-out parameter, for a queue that remembers the answer by its name
        extra += "base={" + ",".join(str(v) for v in s["base"]) + "},asks={" + ",".join(
            "{index=" + str(a["index"]) + ",name=" + lua_str(a["name"]) + ",values={" + ",".join(
                "{value=" + str(v["value"]) + ",label=" + lua_str(v["label"]) + "}" for v in a["values"]) + "}}"
            for a in s["asks"]) + "},"
    if s.get("zones"):
        extra += "zones={" + ",".join(str(z) for z in s["zones"]) + "},"
    if s.get("pos"):
        extra += "pos={" + ",".join(f"{v:g}" for v in s["pos"]) + "},"
    return (f"{{zone={s['zone']},event={s['event']},label={lua_str(s['label'])},{extra}"
            f"variants={{{','.join(variants)}}}}}")


def to_lua(cat, commit):
    out = ["-- Made by tools/catalogue.py from LandSandBoat's scripts (make catalogue). Not for editing.",
           "return {", f"lsb={lua_str(commit)},", "storylines={"]
    for line in cat["storylines"]:
        out.append(f"{{id={lua_str(line['id'])},name={lua_str(line['name'])},kind={lua_str(line['kind'])},entries={{")
        for e in line["entries"]:
            out.append(f" {{name={lua_str(e['name'])},file={lua_str(e['file'])},scenes={{")
            out += [f"  {lua_scene(s)}," for s in e["scenes"]]
            out.append(" }},")
        out.append("}},")
    out.append("},")
    out.append("zones={")
    out += [f"[{z}]={lua_str(n)}," for z, n in sorted(cat["zones"].items())]
    out.append("},")
    out.append("by_zone={")
    for z, rows in sorted(cat["by_zone"].items()):
        out.append(f"[{z}]={{")
        out += [f" {lua_scene(s, 'source=' + lua_str(s['source']) + ',')}," for s in rows]
        out.append("},")
    out.append("},")
    out.append("}")
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--lsb", required=True, help="the LandSandBoat clone")
    ap.add_argument("--out", required=True, help="the Lua file to write")
    ap.add_argument("--overrides", help="scene-overrides.json: hand-kept scenes the scripts do not name")
    ap.add_argument("--options", help="event-options.json: which start values change what a scene says")
    ap.add_argument("--computed", help="write here, ZONE:EVENT a line, the scenes the scripts start with a value "
                                       "they work out: what to ask event_options.py about")
    a = ap.parse_args()
    if not os.path.isdir(os.path.join(a.lsb, "scripts", "zones")):
        sys.exit(f"{a.lsb} is not a LandSandBoat clone (no scripts/zones): make lsb-up clones one")
    options = {}
    if a.options and os.path.exists(a.options):
        with open(a.options, encoding="utf-8") as f:
            options = json.load(f)
    try:
        cat, stats = build(a.lsb, load_overrides(a.overrides), options)
    except ValueError as e:
        sys.exit(str(e))
    if a.computed:
        every = [x for s in cat["storylines"] for e in s["entries"] for top in e["scenes"] for x in plain_scenes(top)]
        every += [x for rows in cat["by_zone"].values() for x in rows]
        wanted = sorted({(x["zone"], x["event"]) for x in every if computed(x)})
        os.makedirs(os.path.dirname(os.path.abspath(a.computed)), exist_ok=True)
        with open(a.computed, "w", encoding="utf-8") as f:
            f.write("".join(f"{z}:{e}\n" for z, e in wanted))
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1")
    r = subprocess.run(["git", "-C", a.lsb, "rev-parse", "--short=8", "HEAD"], capture_output=True, text=True, env=env)
    text = to_lua(cat, r.stdout.strip() if r.returncode == 0 else "")
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    tmp = a.out + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, a.out)
    print(f"{a.out}: {stats['storylines']} storylines, {stats['entries']} missions and quests with {stats['scenes']} "
          f"scenes; {stats['zones']} zones with {stats['zone_scenes']} scenes, {stats['placed']} of them with the "
          f"place of the NPC that starts them ({len(text) // 1024} KB, "
          f"{stats['files']} files read)")
    if stats.get("options"):
        print(f"{stats['options']} scenes ask which option to play, from {a.options}")
    if stats["overrides"]:
        print(f"{stats['overrides']} scenes added from {a.overrides}: ones the scripts do not name")
    print(f"left out: {stats['computed']} calls whose event id is not a number in the source, "
          f"{stats['no_zone']} outside a zone's table")


if __name__ == "__main__":
    main()
