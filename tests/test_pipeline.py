"""The scripts that make the addon's data and weights, as far as they run without the simulator:
that each still compiles, and that they still read Weights.lua, which they do with no character
in a client around it."""
import py_compile
import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
PIPELINE = REPO / "pipeline"
sys.path.insert(0, str(PIPELINE))


class PipelineTest(unittest.TestCase):
    def test_every_script_compiles(self):
        scripts = sorted(PIPELINE.glob("*.py"))
        self.assertGreater(len(scripts), 3)
        for script in scripts:
            py_compile.compile(str(script), doraise=True)

    def test_an_enchant_is_read_in_either_format_of_the_simulator(self):
        import build_data

        stats = [0.0] * 40
        stats[2] = 7
        old, new = {"stats": stats}, {"unitStats": {"stats": stats}}
        self.assertEqual(build_data.enchant_stats(new), {"ITEM_MOD_STAMINA_SHORT": 7})
        self.assertEqual(build_data.enchant_stats(new), build_data.enchant_stats(old))
        # One that adds no stat says so with nothing at all.
        self.assertEqual(build_data.enchant_stats({"unitStats": {}}), {})

    def test_the_weights_are_read_with_no_character(self):
        import level_weights

        # Every set the levels are written for is found at 60, each with a weight for its own unit.
        at_60 = level_weights.at_60()
        self.assertEqual(sorted(at_60), sorted(level_weights.ORDER))
        for name, weights in at_60.items():
            self.assertIn(1, [round(weight, 6) for weight in weights.values()], name)
        # And every build measured has its class's weights to be scored by: none was let go.
        stamina = level_weights.stamina_now()
        self.assertGreater(len(stamina), 25)

    def test_the_levels_in_the_weights_are_between_the_marks_they_are_written_between(self):
        source = (REPO / "Weights.lua").read_text(encoding="utf-8")
        begin, end = source.index("-- BEGIN LEVELS"), source.index("-- END LEVELS")
        self.assertLess(begin, end)
        self.assertIn("local LEVELS = {", source[begin:end])


if __name__ == "__main__":
    unittest.main()
