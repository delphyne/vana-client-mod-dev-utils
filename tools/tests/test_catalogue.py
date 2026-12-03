"""tools/catalogue.py against a small pretend LandSandBoat tree: python3 -m unittest discover -s tools/tests

The scripts below are written for the test in the forms LSB's own use (a mission in the interaction framework, a
hidden quest's onZoneIn tables, a zone's NPC and Zone.lua); they are not copies of LSB's files.
"""
import importlib.util
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("catalogue", os.path.join(HERE, "..", "catalogue.py"))
cat = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cat)

ZONE_YAML = """meta:
  lua:
    table: xi.zone

values:
  southern_san_doria:   230
  bastok_markets_s:      87 # the past
  lower_jeuno:          245
  eastern_adoulin:      257
  ceizak_battlegrounds: 261
"""

ITEM_LUA = """xi = xi or {}
---@enum xi.item
xi.item =
{
    NONE       = 0,
    ASTRAGALOS = 17299, -- a die
}
xi.cutsceneFlag = { RESET_CAMERA = 0x01, NO_PCS = 0x02, OPENING_MODE = 0x80 }
xi.mannequin = { cost = { POSE = 3 } }
"""

NPCS_YAML = """npcs:

  17780737:
    script:       Darcia
    display_name: Darcia
    status:   cutscene_only

  17780959:
    script:       Darcia
    at:           [-38.617, -1.000, -14.506, 25]
    render:
      look:
        type:  standard

  17780960:
    script:       Waypoint
    at:           [-34.922, 0.000, -30.966, 0]
"""

MISSION = """-----------------------------------
-- Onward to Adoulin
-- Seekers of Adoulin M1-3
-----------------------------------
local mission = Mission:new(xi.mission.log_id.SOA, xi.mission.id.soa.ONWARD_TO_ADOULIN)

local function helper(player)
    player:startEvent(99) -- no zone's table around it
end

mission.sections =
{
    {
        check = function(player, currentMission, missionStatus, vars)
            return currentMission == mission.missionId and missionStatus == 0
        end,

        [xi.zone.LOWER_JEUNO] =
        {
            ['Waypoint'] =
            {
                onTrigger = function(player, npc)
                    if player:getRank() > 1 then
                        return mission:progressEvent(10120) -- the offer
                    end
                    -- return mission:progressEvent(10199)
                    return mission:progressEvent(10120, 1, xi.item.ASTRAGALOS)
                end,
            },

            ['Darcia'] = mission:event(10123):oncePerZone(),

            onEventFinish =
            {
                [10120] = function(player, csid, option, npc)
                    if option == 1 then
                        player:startEvent(10121, { [1] = xi.mannequin.cost.POSE, [2] = player:getGil(), text_table = 0 })
                    end
                end,
            },
        },
    },

    {
        [xi.zone.CEIZAK_BATTLEGROUNDS] =
        {
            onZoneIn = function(player, prevZone)
                return 3
            end,

            onTriggerAreaEnter =
            {
                [1] = function(player, triggerArea)
                    return mission:progressCutscene(eventTable[1])
                end,
            },
        },
    },
}

return mission
"""

HIDDEN = """-- New Character Cutscenes
local quest = HiddenQuest:new('newCharacterCS')
quest.sections =
{
    {
        [xi.zone.SOUTHERN_SAN_DORIA] =
        {
            onZoneIn =
            {
                function(player, prevZone)
                    local cutsceneFlags = bit.bor(xi.cutsceneFlag.RESET_CAMERA, xi.cutsceneFlag.NO_PCS)
                    if prevZone == 0 then
                        return { 503, -1, cutsceneFlags } -- the opening
                    end
                    return -1
                end
            },

            onEventFinish =
            {
                [503] = function(player, csid, option, npc)
                    player:startEvent(7, { flags = 3, isHidden = true })
                end,
            },
        },
    },
}
return quest
"""

NPC = """local entity = {}

entity.onTrade = function(player, npc, trade)
    player:startEvent(4, 0, 0, 0, 0, 0, 0, 0, VanadielTime())
end

entity.onTrigger = function(player, npc)
    player:startEvent(5, 0, 0) -- same as no parameters
    player:startEvent(5)
    player:startEvent(csid, 1)
    xi.shop.event(player, 12)
end

return entity
"""

ZONE = """local zoneObject = {}

zoneObject.onZoneIn = function(player, prevZone)
    local cs = -1
    if player:getXPos() == 0 then
        cs = 30
    end
    return cs
end

zoneObject.onTriggerAreaEnter = function(player, triggerArea)
    switch (triggerArea:getTriggerAreaID()): caseof
    {
        [1] = function()
            player:startEvent(103)
        end,
    }
end

return zoneObject
"""


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


class Catalogue(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lsb = tempfile.mkdtemp(prefix="catalogue-test-")
        j = lambda *p: os.path.join(cls.lsb, *p)
        write(j("data", "enums", "zone.yaml"), ZONE_YAML)
        write(j("scripts", "enum", "item.lua"), ITEM_LUA)
        write(j("scripts", "missions", "soa", "1_3_Onward_to_Adoulin.lua"), MISSION)
        write(j("scripts", "missions", "soa", "1_10_Later.lua"), MISSION.replace("10120", "10130"))
        write(j("scripts", "missions", "soa", "helpers.lua"), "local t = {}\nreturn t\n")
        write(j("scripts", "quests", "hiddenQuests", "New_Character_Cutscenes.lua"), HIDDEN)
        write(j("scripts", "zones", "Eastern_Adoulin", "npcs", "Inthius.lua"), NPC)
        write(j("scripts", "zones", "Eastern_Adoulin", "Zone.lua"), ZONE)
        write(j("scripts", "zones", "Bastok_Markets_[S]", "npcs", "Guard.lua"), NPC)
        write(j("scripts", "zones", "Not_A_Zone", "npcs", "Guard.lua"), NPC)
        write(j("data", "zones", "lower_jeuno", "npcs.yaml"), NPCS_YAML)
        cls.cat, cls.stats = cat.build(cls.lsb)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.lsb)

    def line(self, sid):
        return next(s for s in self.cat["storylines"] if s["id"] == sid)

    def scene(self, scenes, zone, event):
        return next(s for s in scenes if (s["zone"], s["event"]) == (zone, event))

    def test_enums(self):
        e = cat.load_enums(self.lsb)
        self.assertEqual(e["xi.zone.LOWER_JEUNO"], 245)
        self.assertEqual(e["xi.item.ASTRAGALOS"], 17299)
        self.assertEqual(e["xi.cutsceneFlag.OPENING_MODE"], 0x80)
        self.assertEqual(e["xi.mannequin.cost.POSE"], 3)

    def test_mission_line_in_file_order(self):
        soa = self.line("soa")
        self.assertEqual(soa["name"], "Seekers of Adoulin")
        self.assertEqual([e["name"] for e in soa["entries"]], ["1-3 Onward to Adoulin", "1-10 Later"])
        self.assertEqual(soa["entries"][0]["file"], os.path.join("missions", "soa", "1_3_Onward_to_Adoulin.lua"))

    def test_mission_scenes(self):
        scenes = self.line("soa")["entries"][0]["scenes"]
        self.assertEqual([(s["zone"], s["event"]) for s in scenes],
                         [(245, 10120), (245, 10123), (245, 10121), (261, 3)])
        offer = self.scene(scenes, 245, 10120)
        self.assertEqual(offer["label"], "Waypoint, onTrigger")
        self.assertEqual([v["params"] for v in offer["variants"]], [[], [1, 17299]])
        self.assertEqual(offer["variants"][0]["label"], "the offer")
        self.assertIsNone(offer["variants"][1]["args"])
        self.assertEqual(self.scene(scenes, 245, 10123)["label"], "Darcia")
        self.assertEqual(self.scene(scenes, 261, 3)["label"], "on zone-in")

    def test_npc_places(self):
        scenes = self.line("soa")["entries"][0]["scenes"]
        self.assertEqual(self.scene(scenes, 245, 10123)["pos"], [-38.617, -1.0, -14.506, 25.0])  # the one with a place
        self.assertEqual(self.scene(scenes, 245, 10120)["pos"], [-34.922, 0.0, -30.966, 0.0])
        self.assertIsNone(self.scene(scenes, 245, 10121)["pos"])  # after an event: no NPC
        self.assertIsNone(self.scene(scenes, 261, 3)["pos"])
        self.assertIn("pos={-38.617,-1,-14.506,25},", cat.to_lua(self.cat, "abc"))

    def test_option_table(self):
        after = self.scene(self.line("soa")["entries"][0]["scenes"], 245, 10121)
        self.assertEqual(after["label"], "after event 10120")
        v = after["variants"][0]
        self.assertEqual(v["params"], [0, 3])  # the gil is not a number: 0, and the call's text is kept
        self.assertEqual(v["text_table"], 0)
        self.assertIn("player:getGil()", v["args"])

    def test_left_out(self):
        # per mission file: the helper's call outside a zone's table, and the event id read from a table
        self.assertEqual(self.stats["no_zone"], 2)
        self.assertEqual(self.stats["computed"], 2 + 2)  # and `csid` in each of the two zones' NPC

    def test_zone_in_table(self):
        scenes = self.line("quests-hiddenQuests")["entries"][0]["scenes"]
        self.assertEqual([(s["zone"], s["event"], s["label"]) for s in scenes],
                         [(230, 503, "on zone-in"), (230, 7, "after event 503")])
        self.assertEqual(scenes[0]["variants"][0]["label"], "the opening")
        self.assertEqual(scenes[1]["variants"][0]["params"], [])

    def test_zone_scripts(self):
        rows = [r for r in self.cat["by_zone"][257] if r["source"] == ""]
        self.assertEqual([(r["event"], r["label"]) for r in rows],
                         [(4, "Inthius, onTrade"), (5, "Inthius, onTrigger"), (30, "on zone-in"),
                          (103, "onTriggerAreaEnter")])
        self.assertEqual(len(rows[1]["variants"]), 1)  # (5, 0, 0) and (5) are one
        self.assertIn("VanadielTime()", rows[0]["variants"][0]["args"])
        self.assertEqual(self.cat["zones"][257], "Eastern Adoulin")
        self.assertIn(87, self.cat["by_zone"])  # Bastok_Markets_[S] is bastok_markets_s
        self.assertEqual(self.cat["zones"][245], "Lower Jeuno")  # no folder: the enum's name

    def test_storyline_scenes_are_in_the_zone_index(self):
        row = next(r for r in self.cat["by_zone"][245] if r["event"] == 10120)
        self.assertEqual(row["source"], "Seekers of Adoulin: 1-3 Onward to Adoulin")

    def test_tokens(self):
        toks, comments = cat.tokenize('a = "x -- y" --[[ long\n comment ]] b = [[\n{ ]] -- note\n')
        self.assertEqual([t.text for t in toks], ["a", "=", '"x -- y"', "b", "=", "[[\n{ ]]"])
        self.assertEqual(comments, {3: "note"})

    def test_lua_output_loads(self):
        text = cat.to_lua(self.cat, "abc")
        self.assertIn('{zone=261,event=3,label="on zone-in",variants={{params={}}}}', text)
        luac = shutil.which("luac")
        if luac:
            path = os.path.join(self.lsb, "catalogue.lua")
            write(path, text)
            self.assertEqual(subprocess.run([luac, "-p", path]).returncode, 0)


class OutsideAZoneTableTest(unittest.TestCase):
    """Starts written outside a zone's table and followed to their zones."""
    ZONES = {cat.norm(k): v for k, v in {"SOUTHERN_SAN_DORIA": 230, "BASTOK_MINES": 234, "NORG": 252}.items()}

    def scan(self, src):
        found, skipped = cat.scan(src, self.ZONES, {})
        return sorted(((f.zone, f.event, f.when) for f in found), key=lambda r: (r[0], r[1])), skipped

    def test_a_table_given_to_each_zone_of_a_list_in_a_loop(self):
        found, skipped = self.scan("""
local cities = { xi.zone.SOUTHERN_SAN_DORIA, xi.zone.BASTOK_MINES }
local zoneIn = {
    onZoneIn = function(player, prevZone)
        return 30036
    end,
    onEventFinish = { [30036] = function(player, csid) mission:complete(player) end },
}
for _, zoneId in ipairs(cities) do
    mission.sections[1][zoneId] = zoneIn
end
""")
        self.assertEqual(found, [(230, 30036, "on zone-in"), (234, 30036, "on zone-in")])
        self.assertEqual(skipped["no_zone"], 0)

    def test_a_helper_function_named_inside_a_zones_table(self):
        found, skipped = self.scan("""
local handleTrade = function(player, npc, trade)
    if done then return mission:progressEvent(1008) else return mission:progressEvent(1005) end
end
local function assessment(player, npc)
    return mission:progressEvent(202)
end
mission.sections = { {
    [xi.zone.BASTOK_MINES] = {
        ['Guard'] = { onTrade = handleTrade },
        ['Other'] = { onTrigger = function(player, npc) return assessment(player, npc) end },
    },
    [xi.zone.NORG] = { ['Guard'] = { onTrade = handleTrade } },
} }
""")
        self.assertEqual([(z, e) for z, e, _ in found], [(234, 202), (234, 1005), (234, 1008), (252, 1005), (252, 1008)])
        self.assertEqual(skipped["no_zone"], 0)

    def test_a_shared_table_given_to_a_zone_by_name(self):
        found, _ = self.scan("""
local shared = { ['Door'] = mission:event(7) }
mission.sections = { { [xi.zone.NORG] = shared, [xi.zone.BASTOK_MINES] = { ['x'] = mission:event(9) } } }
""")
        self.assertEqual([(z, e) for z, e, _ in found], [(234, 9), (252, 7)])

    def test_an_event_only_handled_at_its_end_is_listed_as_started_elsewhere(self):
        found, _ = self.scan("""
mission.sections = { { [xi.zone.NORG] = {
    ['Door'] = mission:event(276),
    onEventFinish = { [276] = function() end, [32001] = function() end },
    onEventUpdate = { [50] = function() end },
} } }
""")
        self.assertEqual(found, [(252, 50, cat.STARTED_ELSEWHERE), (252, 276, None), (252, 32001, cat.STARTED_ELSEWHERE)],
                         "276 is started here, so it is not listed twice")

    def test_a_start_nothing_places_is_still_counted_as_left_out(self):
        _, skipped = self.scan("local lost = function() return mission:progressEvent(5) end\nreturn mission:progressEvent(6)\n")
        self.assertEqual(skipped["no_zone"], 2)


class OverridesTest(unittest.TestCase):
    """The hand-kept scenes, scene-overrides.json."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.path = os.path.join(self.dir, "scene-overrides.json")

    def overrides(self, storylines):
        import json
        write(self.path, json.dumps({"about": ["..."], "storylines": storylines}))
        return cat.load_overrides(self.path)

    def test_no_file_is_nothing(self):
        self.assertEqual(cat.load_overrides(self.path), {})
        self.assertEqual(cat.load_overrides(None), {})

    def test_scenes_are_added_to_their_storyline(self):
        scripted = {"zone": 257, "event": 1, "label": "scripted", "pos": None, "variants": []}
        lines = [{"id": "rov", "name": "Rhapsodies of Vana'diel", "kind": "mission", "entries": [
            {"name": "2-25 Wisdom", "file": "missions/rov/2_25_Wisdom.lua", "scenes": [scripted]}]}]
        extra = self.overrides({
            "missions/rov": [
                {"name": "2-25 Wisdom", "scenes": [{"zone": 257, "event": 1, "label": "ours", "optional": True, "pos": [1, 2, 3]},
                                                    {"zone": 257, "event": 2, "label": "after it"}]},
                {"name": "3-4 The Crucible", "note": "the first cutscene is not known",
                 "scenes": [{"zone": 261, "event": 34, "label": "Iroha and Balamor", "params": [1, 0, 2],
                             "note": "named by hand"}]}],
            "quests/adoulin": [{"name": "A Quest", "scenes": [{"zone": 257, "event": 9}]}]})
        self.assertEqual(cat.merge_overrides(lines, extra), 3)
        rov = lines[0]["entries"]
        self.assertEqual([s["label"] for s in rov[0]["scenes"]], ["ours (optional)", "after it"],
                         "a scene the scripts have takes the file's label and its optional mark")
        self.assertEqual([s["pos"] for s in rov[0]["scenes"]], [[1, 2, 3, 0], None], "and where to stand, when given")
        self.assertIs(rov[0]["scenes"][0], scripted, "but is otherwise the scripts' scene: its parameters, its options")
        self.assertNotIn("said", rov[0]["scenes"][1])
        self.assertEqual(rov[1], {"name": "3-4 The Crucible", "file": "scene-overrides.json", "scenes": [
            {"zone": 261, "zones": None, "event": 34, "label": "Iroha and Balamor", "pos": None, "ask": False,
             "copies": [], "variants": [{"params": [1, 0, 2], "text_table": None, "args": None, "label": ""}]}]})
        self.assertEqual((lines[1]["id"], lines[1]["name"], lines[1]["kind"]),
                         ("quests-adoulin", "Quests: Adoulin", "quest"), "a storyline the scripts lack is added")
        text = cat.to_lua({"storylines": lines, "zones": {}, "by_zone": {}}, "abc")
        self.assertIn('{zone=261,event=34,label="Iroha and Balamor",variants={{params={1,0,2}}}}', text,
                      "a note is for the file's reader, not the list")

    def test_a_scene_in_several_zones_is_one_scene_and_its_copies_are_not_listed(self):
        extra = self.overrides({"missions/rov": [{"name": "3-4 The Crucible", "scenes": [
            {"event": 30044, "zones": [230, 235], "optional": True, "label": "Iroha",
             "options": [{"params": [0], "label": "answer 0"}, {"params": [1], "label": "answer 1"}],
             "copies": [{"event": 30045, "zones": [235], "note": "the option prefilled"}]},
            {"zone": 261, "event": 34, "label": "Iroha and Balamor"}]}]})
        first, second = extra["rov"][0][1]
        self.assertEqual((first["zone"], first["zones"], first["event"], first["label"]),
                         (230, [230, 235], 30044, "Iroha (optional)"))
        self.assertEqual(len(extra["rov"][0][1]), 2, "30045 is not a scene of its own")
        self.assertEqual(cat.places(first), [(230, 30044), (235, 30044), (235, 30045)], "but it is a place the scene is heard")
        lines = []
        cat.merge_overrides(lines, extra)
        text = cat.to_lua({"storylines": lines, "zones": {}, "by_zone": {}}, "abc")
        self.assertIn('{zone=230,event=30044,label="Iroha (optional)",ask=true,zones={230,235},'
                      'variants={{params={0},label="answer 0"},{params={1},label="answer 1"}}}', text)
        self.assertLess(text.index("event=30044"), text.index("event=34,"), "in the order they play")

    def test_a_numbered_entry_goes_where_its_number_says(self):
        def line(names):
            return [{"id": "rov", "name": "R", "kind": "mission",
                     "entries": [{"name": n, "file": "f", "scenes": []} for n in names]}]
        lines = line(["1-2 Resonance", "1-10 Later", "2-25 Wisdom"])
        cat.merge_overrides(lines, self.overrides({"missions/rov": [
            {"name": "3-4 The Crucible", "scenes": [{"zone": 261, "event": 34}]},
            {"name": "1-1 Rhapsodies", "scenes": [{"zone": 230, "event": 30035}]}]}))
        self.assertEqual([e["name"] for e in lines[0]["entries"]],
                         ["1-1 Rhapsodies", "1-2 Resonance", "1-10 Later", "2-25 Wisdom", "3-4 The Crucible"])
        quests = [dict(line(["Zeta", "Alpha"])[0], id="quests-adoulin")]
        cat.merge_overrides(quests, self.overrides({"quests/adoulin": [{"name": "Beta", "scenes": [{"zone": 1, "event": 2}]}]}))
        self.assertEqual([e["name"] for e in quests[0]["entries"]], ["Zeta", "Alpha", "Beta"], "unnumbered: at the end")

    def test_either_gathers_the_scripted_scenes_into_its_ways(self):
        def scripted(zone, event, label):
            return {"zone": zone, "zones": None, "event": event, "label": label, "pos": [1, 2, 3, 4], "ask": False,
                    "variants": [{"params": [7], "text_table": None, "args": None, "label": ""}]}
        lines = [{"id": "rov", "name": "R", "kind": "mission", "entries": [{"name": "1-4 Set Free", "file": "f", "scenes": [
            scripted(248, 9, "before"), scripted(248, 178, "Abelard, onTrade"), scripted(249, 370, "Ekokoko, onTrade"),
            scripted(248, 181, "Abelard, onTrigger"), scripted(249, 373, "Ekokoko, onTrigger"), scripted(250, 1, "after")]}]}]
        extra = self.overrides({"missions/rov": [{"name": "1-4 Set Free", "scenes": [{"label": "The trade", "choice": "town", "either": [
            {"label": "Selbina", "scenes": [{"zone": 248, "event": 178}, {"zone": 248, "event": 181}]},
            {"label": "Mhaura", "scenes": [{"zone": 249, "event": 370}, {"zone": 249, "event": 373},
                                           {"zone": 249, "event": 999, "label": "by hand"}]}]}]}]})
        cat.merge_overrides(lines, extra)
        scenes = lines[0]["entries"][0]["scenes"]
        self.assertEqual([s["label"] for s in scenes], ["before", "The trade", "after"], "one scene where the first stood")
        group = scenes[1]
        self.assertEqual((group["zone"], group["event"]), (248, 178))
        self.assertEqual([[(x["event"], x["label"], x["pos"]) for x in w["scenes"]] for w in group["either"]], [
            [(178, "Abelard, onTrade", [1, 2, 3, 4]), (181, "Abelard, onTrigger", [1, 2, 3, 4])],
            [(370, "Ekokoko, onTrade", [1, 2, 3, 4]), (373, "Ekokoko, onTrigger", [1, 2, 3, 4]), (999, "by hand", None)]],
            "as the scripts give them; one the scripts lack as the file gives it")
        self.assertEqual([s["event"] for s in cat.plain_scenes(group)], [178, 181, 370, 373, 999])
        text = cat.to_lua({"storylines": lines, "zones": {}, "by_zone": {}}, "abc")
        self.assertIn('label="The trade",choice="town",either={{label="Selbina",scenes={{zone=248,event=178,label="Abelard, onTrade",', text)
        luac = shutil.which("luac")
        if luac:
            path = os.path.join(self.dir, "c.lua")
            write(path, text)
            self.assertEqual(subprocess.run([luac, "-p", path]).returncode, 0)
        with self.assertRaises(ValueError):
            self.overrides({"missions/rov": [{"name": "x", "scenes": [{"either": [{"label": "one", "scenes": [{"zone": 1, "event": 2}]}]}]}]})

    def test_naming_scripted_scenes_puts_them_in_the_files_order(self):
        def scripted(event):
            return {"zone": 252, "zones": None, "event": event, "label": f"scripted {event}", "pos": [1, 2, 3, 4],
                    "ask": False, "variants": []}
        lines = [{"id": "rov", "name": "R", "kind": "mission", "entries": [{"name": "1-5 The Beginning", "file": "f",
                  "scenes": [scripted(1), scripted(276), scripted(281), scripted(9)]}]}]
        added = cat.merge_overrides(lines, self.overrides({"missions/rov": [{"name": "1-5 The Beginning", "scenes": [
            {"zone": 252, "event": 281}, {"zone": 252, "event": 276}, {"zone": 252, "event": 300, "label": "new"}]}]}))
        scenes = lines[0]["entries"][0]["scenes"]
        self.assertEqual([(s["event"], s["label"]) for s in scenes], [
            (1, "scripted 1"), (281, "scripted 281"), (276, "scripted 276"), (300, "new"), (9, "scripted 9")],
            "the named ones in the file's order where the earliest stood, as the scripts give them; the rest stay")
        self.assertEqual(added, 1, "only the one the scripts lack is new")

    def test_a_scene_started_with_a_worked_out_value_asks_about_it(self):
        def scene(event, args, ask=False, params=()):
            return {"zone": 108, "zones": None, "event": event, "label": "x", "pos": None, "ask": ask,
                    "variants": [{"params": list(params), "text_table": 0 if event == 3 else None, "args": args, "label": ""}]}
        worked, fixed, by_hand = scene(3, "{[7] = isLionGhost }"), scene(4, None), scene(5, "a", ask=True)
        way = scene(6, "9, 0, 0, 0, 0, 0, rank6, isLionGhost", params=[9])
        unvaried = scene(7, "{[2] = somethingElse }")
        group = {"zone": 108, "event": 6, "label": "g", "variants": [], "either": [{"label": "w", "scenes": [way]}]}
        found = {"params": [{"param": 6, "values": [{"value": 1, "says": "Why am I here?"}, {"value": 0, "says": ""}]},
                            {"param": 7, "values": [{"value": 1, "says": "Our world."}, {"value": 0, "says": "Not everyone."}]}]}
        options = {f"108:{n}": found for n in (3, 4, 5, 6, 7)}
        self.assertEqual(cat.apply_options([worked, fixed, by_hand, group, unvaried], options), 2)
        self.assertEqual(worked["asks"], [{"index": 7, "name": "isLionGhost", "values": [
            {"value": 1, "label": '1: "Our world."'}, {"value": 0, "label": '0: "Not everyone."'}]}],
            "only the parameter the script works out: the event also tests the seventh, which the script never sets")
        self.assertEqual(worked["variants"], [
            {"params": [0, 0, 0, 0, 0, 0, 0, 1], "text_table": 0, "args": None, "label": 'isLionGhost = 1: "Our world."'},
            {"params": [], "text_table": 0, "args": None, "label": 'isLionGhost = 0: "Not everyone."'}])
        self.assertEqual([a["name"] for a in way["asks"]], ["rank6", "isLionGhost"], "inside a way too; two questions")
        self.assertEqual([v["params"] for v in way["variants"]],
                         [[9, 0, 0, 0, 0, 0, 1, 1], [9, 0, 0, 0, 0, 0, 1], [9, 0, 0, 0, 0, 0, 0, 1], [9]],
                         "every combination, on top of the number the script fixes")
        self.assertFalse(fixed["ask"], "a scene the scripts start with fixed values is left as they start it")
        self.assertEqual(by_hand["variants"][0]["args"], "a", "options given by hand are kept")
        self.assertFalse(unvaried["ask"], "a worked-out value the event does not test changes nothing: not asked")
        text = cat.lua_scene(worked)
        self.assertIn('ask=true,base={0,0,0,0,0,0,0,0},asks={{index=7,name="isLionGhost",values={{value=1,label="1: \\"Our world.\\""},', text)

    def test_a_yes_or_no_value_is_listed_by_what_it_means(self):
        script = "local promathia = 3\nlocal metTenzen = (promathia >= 5) and 1 or 0 -- see 1-18\nlocal twice = a and 1 or 0\nlocal twice = a and 2 or 0\nlocal same = a and 1 or 0\nlocal same = b and 1 or 0\n"
        self.assertEqual(cat.meanings("metTenzen", script), {1: "yes", 0: "no"})
        self.assertEqual(cat.meanings("player:hasJob(0) and 1 or 0"), {1: "yes", 0: "no"}, "written in the call")
        self.assertEqual(cat.meanings("promathia", script), {}, "worked out another way")
        self.assertEqual(cat.meanings("twice", script), {}, "defined two ways: not guessed at")
        self.assertEqual(cat.meanings("same", script), {1: "yes", 0: "no"}, "defined twice with the same numbers")
        self.assertEqual(cat.meanings("elsewhere", script), {})
        s = {"zone": 252, "zones": None, "event": 279, "label": "x", "pos": None, "ask": False,
             "variants": [{"params": [], "text_table": None, "args": "{[7] = metTenzen }", "label": ""}]}
        found = {"252:279": {"params": [{"param": 7, "values": [{"value": 0, "says": "I see."}, {"value": 2, "says": "Word is."},
                                                               {"value": 1, "says": "Are you certain?"}]}]}}
        cat.apply_options([s], found, script)
        self.assertEqual([v["label"] for v in s["asks"][0]["values"]],
                         ['no: "I see."', '2 (the scripts never send it): "Word is."', 'yes: "Are you certain?"'])
        # a question the hand-kept file names: the script's name says the wrong thing of this event
        s = dict(s, ask=False, questions={7: "eighth value"},
                 variants=[{"params": [], "text_table": None, "args": "{[7] = metTenzen }", "label": ""}])
        cat.apply_options([s], found, script)
        self.assertEqual((s["asks"][0]["name"], [v["label"] for v in s["asks"][0]["values"]]),
                         ("eighth value", ['0: "I see."', '2: "Word is."', '1: "Are you certain?"']))
        self.assertNotIn("questions", s)

    def test_the_values_a_call_works_out(self):
        self.assertEqual(cat.worked_out("{[7] = isLionGhost }"), {7: "isLionGhost"})
        self.assertEqual(cat.worked_out("{[0] = param0,[1] = 3, text_table = 0 }"), {0: "param0"})
        self.assertEqual(cat.worked_out("0, 0, 0, 0, 0, 0, player:hasJob(0) and 1 or 0"), {6: "player:hasJob(0) and 1 or 0"})
        self.assertEqual(cat.worked_out("player:getZoneID(), 0, f(a, b), 0x10"), {0: "player:getZoneID()", 2: "f(a, b)"})
        self.assertEqual(cat.worked_out(None), {})

    def test_a_scene_of_several_zones_replaces_the_scripts_copy_in_each(self):
        def scripted(zone):
            return {"zone": zone, "zones": None, "event": 30036, "label": "on zone-in", "pos": None, "ask": False, "variants": []}
        lines = [{"id": "rov", "name": "R", "kind": "mission", "entries": [{"name": "1-12 Fate's Call", "file": "f",
                  "scenes": [scripted(230), scripted(231), scripted(235)]}]}]
        cat.merge_overrides(lines, self.overrides({"missions/rov": [{"name": "1-12 Fate's Call", "scenes": [
            {"event": 30036, "zones": [230, 231, 235], "label": "Iroha: the orb"}]}]}))
        scenes = lines[0]["entries"][0]["scenes"]
        self.assertEqual([(s["zone"], s["zones"], s["label"]) for s in scenes], [(230, [230, 231, 235], "Iroha: the orb")])

    def test_what_is_wrong_in_the_file_is_said(self):
        for bad, why in (({"rov": []}, "is not missions/<folder> or quests/<area>"),
                         ({"missions/rov": [{"name": "x", "scenes": [{"zone": "261", "event": 34}]}]}, "as numbers"),
                         ({"missions/rov": [{"name": "x", "scenes": [{"zones": [], "event": 34}]}]}, "as numbers"),
                         ({"missions/rov": [{"scenes": []}]}, "has no name")):
            with self.assertRaises(ValueError) as e:
                self.overrides(bad)
            self.assertIn(why, str(e.exception))

    def test_the_repos_own_file_is_well_formed(self):
        extra = cat.load_overrides(os.path.join(HERE, "..", "..", "scene-overrides.json"))
        self.assertEqual([name for name, _ in extra["rov"]],
                         ["1-1 Rhapsodies of Vana'diel", "1-2 Resonance", "1-3 Emissary from the Seas", "1-4 Set Free",
                          "1-5 The Beginning", "1-6 Flames of Prayer", "1-7 The Path Untraveled", "1-8 At Heaven's Door",
                          "1-10 Eddies of Despair (I)", "1-11 A Land After Time", "1-12 Fate's Call",
                          "1-13 What Lies Beyond", "1-14 The Ties that Bind", "1-15 Impurity", "1-16 The Lost Avatar",
                          "1-17 Volto Oscuro", "1-18 Ring My Bell", "2-7 Ever Forward", "3-4 The Crucible"])
        ways = extra["rov"][3][1][0]["either"]
        self.assertEqual([(w["label"], [(s["zone"], s["event"]) for s in w["scenes"]]) for w in ways],
                         [("Selbina: Abelard", [(248, 178), (248, 181)]), ("Mhaura: Ekokoko", [(249, 370), (249, 373)])])
        scenes = [s for name, scenes in extra["rov"] if name == "3-4 The Crucible" for s in scenes]
        self.assertEqual([(s["event"], s["zones"] and len(s["zones"])) for s in scenes], [(30044, 10), (34, None)])
        self.assertNotIn(30045, [s["event"] for s in scenes])
        self.assertEqual(extra["rov"][0][0], "1-1 Rhapsodies of Vana'diel")
        first = extra["rov"][0][1][0]
        self.assertEqual((first["event"], len(first["zones"]), first["ask"], [v["params"] for v in first["variants"]]),
                         (30035, 10, True, [[], [0, 0, 0, 1]]))


if __name__ == "__main__":
    unittest.main()
