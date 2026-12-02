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


class ExtraTest(unittest.TestCase):
    """The hand-kept scenes, extra-scenes.json."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.path = os.path.join(self.dir, "extra-scenes.json")

    def extra(self, storylines):
        import json
        write(self.path, json.dumps({"about": ["..."], "storylines": storylines}))
        return cat.load_extra(self.path)

    def test_no_file_is_nothing(self):
        self.assertEqual(cat.load_extra(self.path), {})
        self.assertEqual(cat.load_extra(None), {})

    def test_scenes_are_added_to_their_storyline(self):
        scripted = {"zone": 257, "event": 1, "label": "scripted", "pos": None, "variants": []}
        lines = [{"id": "rov", "name": "Rhapsodies of Vana'diel", "kind": "mission", "entries": [
            {"name": "2-25 Wisdom", "file": "missions/rov/2_25_Wisdom.lua", "scenes": [scripted]}]}]
        extra = self.extra({
            "missions/rov": [
                {"name": "2-25 Wisdom", "scenes": [{"zone": 257, "event": 1, "label": "ours"},
                                                    {"zone": 257, "event": 2, "label": "after it"}]},
                {"name": "3-4 The Crucible", "note": "the first cutscene is not known",
                 "scenes": [{"zone": 261, "event": 34, "label": "Iroha and Balamor", "params": [1, 0, 2],
                             "note": "named by hand"}]}],
            "quests/adoulin": [{"name": "A Quest", "scenes": [{"zone": 257, "event": 9}]}]})
        self.assertEqual(cat.merge_extra(lines, extra), 3)
        rov = lines[0]["entries"]
        self.assertEqual([s["label"] for s in rov[0]["scenes"]], ["scripted", "after it"],
                         "a scene the scripts have is left as they give it")
        self.assertEqual(rov[1], {"name": "3-4 The Crucible", "file": "extra-scenes.json", "scenes": [
            {"zone": 261, "zones": None, "event": 34, "label": "Iroha and Balamor", "pos": None, "ask": False,
             "variants": [{"params": [1, 0, 2], "text_table": None, "args": None, "label": ""}]}]})
        self.assertEqual((lines[1]["id"], lines[1]["name"], lines[1]["kind"]),
                         ("quests-adoulin", "Quests: Adoulin", "quest"), "a storyline the scripts lack is added")
        text = cat.to_lua({"storylines": lines, "zones": {}, "by_zone": {}}, "abc")
        self.assertIn('{zone=261,event=34,label="Iroha and Balamor",variants={{params={1,0,2}}}}', text,
                      "a note is for the file's reader, not the list")

    def test_a_scene_in_several_zones_is_one_scene_and_its_copies_are_not_listed(self):
        extra = self.extra({"missions/rov": [{"name": "3-4 The Crucible", "scenes": [
            {"event": 30044, "zones": [230, 235], "optional": True, "label": "Iroha",
             "options": [{"params": [0], "label": "answer 0"}, {"params": [1], "label": "answer 1"}],
             "copies": [{"event": 30045, "zones": [235], "note": "the option prefilled"}]},
            {"zone": 261, "event": 34, "label": "Iroha and Balamor"}]}]})
        first, second = extra["rov"][0][1]
        self.assertEqual((first["zone"], first["zones"], first["event"], first["label"]),
                         (230, [230, 235], 30044, "Iroha (optional)"))
        self.assertEqual(len(extra["rov"][0][1]), 2, "30045 is not a scene of its own")
        lines = []
        cat.merge_extra(lines, extra)
        text = cat.to_lua({"storylines": lines, "zones": {}, "by_zone": {}}, "abc")
        self.assertIn('{zone=230,event=30044,label="Iroha (optional)",ask=true,zones={230,235},'
                      'variants={{params={0},label="answer 0"},{params={1},label="answer 1"}}}', text)
        self.assertLess(text.index("event=30044"), text.index("event=34,"), "in the order they play")

    def test_a_numbered_entry_goes_where_its_number_says(self):
        def line(names):
            return [{"id": "rov", "name": "R", "kind": "mission",
                     "entries": [{"name": n, "file": "f", "scenes": []} for n in names]}]
        lines = line(["1-2 Resonance", "1-10 Later", "2-25 Wisdom"])
        cat.merge_extra(lines, self.extra({"missions/rov": [
            {"name": "3-4 The Crucible", "scenes": [{"zone": 261, "event": 34}]},
            {"name": "1-1 Rhapsodies", "scenes": [{"zone": 230, "event": 30035}]}]}))
        self.assertEqual([e["name"] for e in lines[0]["entries"]],
                         ["1-1 Rhapsodies", "1-2 Resonance", "1-10 Later", "2-25 Wisdom", "3-4 The Crucible"])
        quests = [dict(line(["Zeta", "Alpha"])[0], id="quests-adoulin")]
        cat.merge_extra(quests, self.extra({"quests/adoulin": [{"name": "Beta", "scenes": [{"zone": 1, "event": 2}]}]}))
        self.assertEqual([e["name"] for e in quests[0]["entries"]], ["Zeta", "Alpha", "Beta"], "unnumbered: at the end")

    def test_what_is_wrong_in_the_file_is_said(self):
        for bad, why in (({"rov": []}, "is not missions/<folder> or quests/<area>"),
                         ({"missions/rov": [{"name": "x", "scenes": [{"zone": "261", "event": 34}]}]}, "as numbers"),
                         ({"missions/rov": [{"name": "x", "scenes": [{"zones": [], "event": 34}]}]}, "as numbers"),
                         ({"missions/rov": [{"scenes": []}]}, "has no name")):
            with self.assertRaises(ValueError) as e:
                self.extra(bad)
            self.assertIn(why, str(e.exception))

    def test_the_repos_own_file_is_well_formed(self):
        extra = cat.load_extra(os.path.join(HERE, "..", "..", "extra-scenes.json"))
        scenes = [s for name, scenes in extra["rov"] if name == "3-4 The Crucible" for s in scenes]
        self.assertEqual([(s["event"], s["zones"] and len(s["zones"])) for s in scenes], [(30044, 10), (34, None)])
        self.assertNotIn(30045, [s["event"] for s in scenes])
        self.assertEqual(extra["rov"][0][0], "1-1 Rhapsodies of Vana'diel")
        first = extra["rov"][0][1][0]
        self.assertEqual((first["event"], len(first["zones"]), first["ask"], [v["params"] for v in first["variants"]]),
                         (30035, 10, True, [[], [0, 0, 0, 1]]))


if __name__ == "__main__":
    unittest.main()
