"""tools/lsb-blanks.py's reading of LSB's npcs.yaml and its fit to the game's indexes:
python3 -m unittest discover -s tools/tests

The zone below is written for the test in the form LSB's npcs.yaml files have; it is not a copy of one.
"""
import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("lsb_blanks", os.path.join(HERE, "..", "lsb-blanks.py"))
blanks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(blanks)

Z = 0x1107000  # zone 263's ids

NPCS = """# yaml-language-server: $schema=../../schemas/npcs.schema.json

npcs:

  17854976:
    script: NPC[200]
    render:
      look:
        type:  standard
        model: 50
    speed:           40

  17854977:
    script:       Gate_Keeper_1
    display_name: Gate Keeper
    at:           [-170.000, 0.000, 386.500]
    render:
      look:
        type:  standard
        model: 2326
      name_vis:   112
    status:   normal

  17854978:
    script: Arciela
    render:
      look:
        type:  standard
        model: 2700
      entity_flags:  27
    status:   cutscene_only

  17854979:
    script: blank
    render:
      look:
        type:  equipped
        race:  1
        face:  0
      entity_flags: 27
"""


def run(names, start=0x200):
    return [(Z + start + k, n) for k, n in enumerate(names)]


class Parse(unittest.TestCase):
    def test_fields_nest_by_indentation_and_keep_their_text(self):
        npcs = blanks.parse_npcs(NPCS)
        self.assertEqual(sorted(npcs), [17854976, 17854977, 17854978, 17854979])
        keeper = npcs[17854977]
        self.assertEqual(keeper["at"], "[-170.000, 0.000, 386.500]")
        self.assertEqual(keeper["render"], {"look": {"type": "standard", "model": "2326"}, "name_vis": "112"})
        self.assertEqual(keeper["status"], "normal")
        self.assertEqual(blanks.shown_name(keeper), "Gate Keeper")
        self.assertEqual(blanks.shown_name(npcs[17854978]), "Arciela")

    def test_a_line_of_another_shape_is_refused(self):
        with self.assertRaises(ValueError):
            blanks.parse_npcs(NPCS + "    path:\n      - [1, 2, 3]\n")

    def test_placeholders_are_no_name(self):
        self.assertEqual(blanks.norm("blank"), "")
        self.assertEqual(blanks.norm("NPC[1b8]"), "")
        self.assertEqual(blanks.norm("???"), "")
        self.assertEqual(blanks.norm("Bivouac#1 Administrator"), blanks.norm("Bivouac#1_Administrator"))


class Align(unittest.TestCase):
    NAMES = ["Logging Point", "Soul Pyre", "Nashu", "Zunmimi", "Melisandra", "blank", "Arciela", "blank"]

    def test_a_zone_at_the_games_indexes_is_left_alone(self):
        npcs = run(self.NAMES)
        self.assertEqual(blanks.align(npcs, dict(npcs)), {})

    def test_a_run_behind_the_game_is_moved_by_its_offset(self):
        npcs = run(self.NAMES)
        game = {i + 4: n for i, n in npcs}
        self.assertEqual(blanks.align(npcs, game), {i: 4 for i, _ in npcs})

    def test_the_offset_changes_where_the_game_put_more_in(self):
        npcs = run(self.NAMES + ["Reepi-Molpi", "Alianne", "Borghest", "Erfimia", "Robertioux"])
        game = {i + (2 if k < 5 else 4): n for k, (i, n) in enumerate(npcs)}
        game[Z + 0x207] = "Bivouac#1 Administrator"
        found = blanks.align(npcs, game)
        self.assertEqual([found[i] for i, _ in npcs], [2] * 5 + [4] * 8)

    def test_a_few_names_that_differ_do_not_move_a_zone(self):
        npcs = run(self.NAMES)
        game = dict(npcs)
        game[Z + 0x202], game[Z + 0x203] = "Zunmimi", "Nashu"
        self.assertEqual(blanks.align(npcs, game), {})

    def test_scripts_named_for_their_place_do_not_move_a_zone(self):
        # LSB's script names often are not the game's names; nothing lines up at any offset.
        npcs = run(["_6f0", "_6f1", "qm1", "qm2", "Door_Lower", "Door_Upper"])
        game = {i: n for (i, _), n in zip(npcs, ["Door", "Door", "???", "???", "Door", "Door"])}
        self.assertEqual(blanks.align(npcs, game), {})


class Patch(unittest.TestCase):
    def test_keys_the_new_npc_lacks_are_removed(self):
        old = {"script": "blank", "render": {"look": {"type": "equipped", "race": "1"}, "entity_flags": "27"},
               "status": "cutscene_only"}
        self.assertEqual(blanks.patch_lines(blanks.BLANK, old, 4), [
            "    script: blank",
            "    render:",
            "      look:",
            "        type: standard",
            "        model: 52",
            "        race: null",
            "      entity_flags: 2051",
            "    status: null",
        ])

    def test_a_moved_zone_writes_each_index_whole(self):
        npcs = {i: {"script": n.replace(" ", "_")} for i, n in run(Align.NAMES)}
        game = {i + 4: n for i, n in run(Align.NAMES)}
        out, moved, note = blanks.zone_patch(npcs, set(), game)
        self.assertEqual((moved, note), (8, ""))
        # Arciela was at +6 and is at +10; the four indexes the run left are blanks.
        self.assertEqual(out[Z + 0x20a], ({"script": "Arciela"}, {}))
        self.assertEqual(out[Z + 0x204], ({"script": "Logging_Point"}, {"script": "Melisandra"}))
        self.assertEqual([out[Z + 0x200 + k][0] for k in range(4)], [blanks.BLANK] * 4)
        self.assertEqual(len(out), 12)

    def test_a_move_onto_lsbs_monsters_is_not_made(self):
        npcs = {i: {"script": n.replace(" ", "_")} for i, n in run(Align.NAMES)}
        game = {i - 4: n for i, n in run(Align.NAMES)}
        out, moved, note = blanks.zone_patch(npcs, {Z + 0x1fe}, game)
        self.assertEqual(moved, 0)
        self.assertIn("would land on LSB's monsters", note)
        # The ids the game names and LSB has nothing at are still given blanks.
        self.assertEqual(sorted(out), [Z + 0x1fc, Z + 0x1fd, Z + 0x1ff])

    def test_an_unread_file_still_gets_its_blanks(self):
        out, moved, _ = blanks.zone_patch(None, {Z + 1}, {Z + 1: "Mob", Z + 2: ""})
        self.assertEqual((sorted(out), moved), ([Z + 2], 0))


class Ship(unittest.TestCase):
    YAML = "zone:\n  id: 105\n\ntransport:\n  # the airship\n  ship: {}\n  runs:\n    a_run:\n      every: 864\n"

    def test_a_moved_ship_is_named_at_its_new_id(self):
        text = self.YAML.format(Z + 0x1d5)
        self.assertEqual(blanks.ship_patch(text, {Z + 0x1d5: Z + 0x1d6}), f"transport:\n  ship: {Z + 0x1d6}\n")

    def test_a_ship_that_stays_and_a_zone_without_one_write_nothing(self):
        self.assertEqual(blanks.ship_patch(self.YAML.format(Z + 0x1d5), {Z + 0x10: Z + 0x11}), "")
        self.assertEqual(blanks.ship_patch("zone:\n  id: 105\n", {Z + 0x10: Z + 0x11}), "")


if __name__ == "__main__":
    unittest.main()
