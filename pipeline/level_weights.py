"""Write into Weights.lua what measure_levels.py found at each level below 60.

    python pipeline/level_weights.py <levels folder>

The folder holds <level>.json, one for each level measured, as measure_levels.py leaves them. LEVELS
in Weights.lua is written anew between its two marks, a set a row for each level: the level, what the
character is worth at it with no gear, and each stat's weight. Every stat that was measured is named,
at 0 where it adds nothing: one not named is one not measured, which Weights.lua takes from level 60.

A weight that only one level has is not written: one more than twice what both the levels beside it
have, or nothing between two that have something. That is a measurement gone wrong, a step that
happened to fit one more cast into the fight or a set of gear already at a cap, and it would be
shown to everyone within ten levels of it. So is one far under both: see far_under. The last level
measured has 60 beside it. The run stops and names them.
With --force they are written all the same.

With --between, nothing between two levels that have something is written as the mean of the two,
and named: for a stat measured again and found to cost damage at one level, which is the
simulator's rotation at that level and not the stat. So is one far under both, and one too large at
the last level, beside 60. One too large below it still stops the run.

What a character is worth with no gear is written with the gear's stamina at the weight Weights.lua
has for it now, not the one it had when the level was measured: see none_at_stamina_now.

Needs `lupa` (pip install lupa), to read the stamina weights and the weights at 60 from Weights.lua
itself.
"""
import json
import sys
from pathlib import Path

import measure_worth as mw

REPO = Path(__file__).resolve().parent.parent
BEGIN, END = "-- BEGIN LEVELS: written by pipeline/level_weights.py\n", "-- END LEVELS\n"
# The simulator's build -> the set of Weights.lua it is measured for.
SETS = {
    "Arms": "ARMS", "DpsWarrior": "FURY", "Fury2H": "FURY_2H", "Retribution": "RETRIBUTION",
    "HunterBM": "HUNTER_BM", "HunterMM": "HUNTER_MM", "HunterSV": "HUNTER_SV",
    "RogueAssassination": "ASSASSINATION", "RogueCombat": "COMBAT", "RogueSubtlety": "SUBTLETY",
    "ShadowPriest": "SHADOW", "Elemental": "ELEMENTAL", "Enhancement": "ENHANCEMENT",
    "Arcane": "ARCANE_MAGE", "Fire": "FIRE_MAGE", "FFB": "FROSTFIRE_MAGE", "Frost": "FROST_MAGE",
    "Affliction": "AFFLICTION", "AfflictionWrack": "AFFLICTION_WRACK",
    "DemonologyFireBrand": "DEMONOLOGY_FIRE", "DemonologyShadowBrand": "DEMONOLOGY_SHADOW",
    "Destruction": "DESTRUCTION", "Balance": "BALANCE", "FeralCat": "FERAL",
    "ProtectionWarrior": "PROTECTION", "Protection": "PROTECTION_PALADIN", "FeralBear": "FERAL_BEAR",
    "HealerDisc": "DISCIPLINE", "HealerHoly": "HOLY", "HealerPaladin": "HOLY_PALADIN",
    "HealerShaman": "RESTORATION_SHAMAN", "HealerDruid": "RESTORATION_DRUID",
}
# A set that is the mean of two others, as it is at 60: Demonology with neither demon's talent.
MEANS = {"DEMONOLOGY": ("DEMONOLOGY_FIRE", "DEMONOLOGY_SHADOW")}
ORDER = ["ARMS", "FURY", "FURY_2H", "PROTECTION", "HOLY_PALADIN", "PROTECTION_PALADIN", "RETRIBUTION", "HUNTER_BM", "HUNTER_MM", "HUNTER_SV", "ASSASSINATION", "COMBAT",
         "SUBTLETY", "DISCIPLINE", "HOLY", "SHADOW", "ELEMENTAL", "ENHANCEMENT", "RESTORATION_SHAMAN", "ARCANE_MAGE", "FIRE_MAGE", "FROSTFIRE_MAGE", "FROST_MAGE",
         "AFFLICTION", "AFFLICTION_WRACK", "DEMONOLOGY", "DEMONOLOGY_FIRE", "DEMONOLOGY_SHADOW", "DESTRUCTION",
         "BALANCE", "FERAL", "FERAL_BEAR", "RESTORATION_DRUID"]
# A weight under this is the measurement's noise, and one below nothing a stat that costs damage:
# neither is worth anything.
LEAST = 0.02
# For the levels measured before measure_levels.py kept them: the stamina on the gear each caster and
# healer was measured in, and the weight that stamina was scored at.
MEASURED_STAMINA = json.loads((Path(__file__).resolve().parent / "level_stamina.json").read_text(encoding="utf-8"))
# The stamina weight each build has in Weights.lua now. A build whose stamina is weighed, a tank's,
# has none here: its stamina is not in the score taken from what it was worth.
STAMINA_NOW = {}


def stamina_now():
    if not STAMINA_NOW:
        ns = mw.load_weights()
        builds = {build: (cls, tree, variant) for build, (cls, tree, _, variant) in mw.SPEC.items()}
        builds.update({build: (cls, tree, None) for build, (cls, tree, _) in mw.HEALERS.items()})
        for build, (cls, tree, variant) in builds.items():
            STAMINA_NOW[build] = ns.WeightsFor(cls, tree, variant)[mw.KEY[mw.STAMINA]] or 0
    return STAMINA_NOW


def at_60():
    """{set: {stat: weight}}, each set of Weights.lua at 60 as LEVELS goes on to it: in its own unit,
    a capped stat at what its first points are worth. See AtLevel in Weights.lua."""
    from lupa import lua51

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    source = (REPO / "Weights.lua").read_text(encoding="utf-8")
    sets, caps, unit_of = lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        source + "\nreturn { " + ", ".join(f"{name} = {name}" for name in ORDER) + " }, CAPS, unitOf\n")(
        "BetterGearUpgrades", lua.table())
    out = {}
    for name in ORDER:
        weights, cap = sets[name], caps[sets[name]]
        unit = weights[unit_of[weights]]
        out[name] = {stat: weight / unit * (cap[stat][1][2] if cap and cap[stat] else 1) for stat, weight in weights.items()}
    return out


def none_at_stamina_now(build, level, found):
    """What the build is worth with no gear at the level, its gear's stamina at the weight it has now.

    Casters' and healers' stamina is weighed by hand, and was halved in Weights.lua: a damage caster
    gives up a point of spell damage for ten stamina where it was five, a warlock for four where it
    was two, and a healer's stamina is 0.15 of a healing point where it was 0.3. What each is worth
    with no gear moves by the stamina of the gear it was measured on, at 60 and at each level below
    it, at the new weight: measure_levels.py leaves the worth with no gear as what was measured less
    the score of the gear, the gear's stamina in that score at the weight of its day. What the gear's
    score loses with a lower weight, the worth with no gear gains, and the whole stays as measured.
    At 60, measure_worth.py scores the gear with Weights.lua as it is, and its base follows by itself.
    """
    measured = found if "stamina_weight" in found else MEASURED_STAMINA.get(str(level), {}).get(build)
    if not measured:
        return found["none"]
    return found["none"] + (measured["stamina_weight"] - stamina_now()[build]) * measured["stamina"]


# How far the addon's numbers lie from the simulator's over real changes of gear, as measure_levels.py
# found it, is written with a level's weights, in percent of the character, where twice it is more
# than the half percent under which the addon says nothing of a piece anyway: the addon then says
# nothing under twice the miss, and writes its percents whole. See Score.lua.
MISS_WORTH_WRITING = 0.25
# The same at 60, from the measurement kept beside the levels'.
AT_60 = "control-60.json"


def missed(found):
    return round(found.get("miss", 0) * 100, 2)


def rows(folder):
    """{set: [(level, worth with no gear, {stat: weight}, miss in percent)]}, lowest level first."""
    out = {}
    for path in sorted(Path(folder).glob("[0-9]*.json"), key=lambda path: int(path.stem)):
        for build, found in json.loads(path.read_text(encoding="utf-8")).items():
            found["none"] = none_at_stamina_now(build, int(path.stem), found)
            assert found.get("does", found.get("dps")) > 1 and found["none"] > 0, f"{build} at {path.stem} does nothing, or is worth nothing"
            weights = {stat: (round(weight, 2) if weight >= LEAST else 0) for stat, weight in found["weights"].items()}
            assert max(weights.values()) < 60, f"{build} at {path.stem} has a weight no stat has"
            # A hunter's attack power is worth the ranged attack power it comes with, as at 60: the
            # one measured is the attack power of a swing alone, which no piece carries.
            if "RAP" in weights:
                weights["AP"] = weights["RAP"]
            out.setdefault(SETS[build], []).append((int(path.stem), found["none"], weights, missed(found)))
    for name, (one, other) in MEANS.items():
        out[name] = [(level, (none + none_2) / 2,
                      {stat: round((weights[stat] + weights_2.get(stat, 0)) / 2, 2) for stat in weights},
                      round((miss + miss_2) / 2, 2))
                     for (level, none, weights, miss), (_, none_2, weights_2, miss_2) in zip(out[one], out[other])]
    return out


def missed_at_60(folder):
    """{set: miss in percent} at 60, for the sets where it is worth writing."""
    path = Path(folder) / AT_60
    if not path.exists():
        return {}
    out = {SETS[build]: missed(found) for build, found in json.loads(path.read_text(encoding="utf-8")).items()
           if build in SETS}
    for name, (one, other) in MEANS.items():
        if one in out and other in out:
            out[name] = round((out[one] + out[other]) / 2, 2)
    return {name: miss for name, miss in out.items() if miss >= MISS_WORTH_WRITING}


def far_under(weight, beside):
    """Whether a weight is one only its level has, far under the levels beside it: under half the
    mean of the two, and more than a tenth under the lower or under a third of it, for weights too
    small to be a tenth apart. One that only goes on rising from where the level before it was is not.

    A weight is shown to everyone within ten levels of its own, so one far under both is the
    measurement at that level gone wrong, as one too large is, and it is written as the mean of the
    two: Frost's haste at 50 was 0.04 between 0.36 at 40 and 0.58 at 60, and Fire's at 30 was 0.02.
    """
    return weight < sum(beside) / 4 and (weight < min(beside) - 0.1 or weight < min(beside) / 3)


def alone(found):
    """The weights only one level has: see the top of the file. Each set's weights at 60 are the
    last of its levels, beside the last one measured."""
    top, out = at_60(), []
    for name, levels in found.items():
        for stat in levels[0][2]:
            series = [weights.get(stat, 0) for _, _, weights, _ in levels] + [round(top[name].get(stat, 0), 2)]
            for i in range(1, len(levels)):
                beside, last = (series[i - 1], series[i + 1]), i == len(levels) - 1
                lacking = series[i] == 0 and min(beside) >= 0.1
                large = series[i] > 2 * max(beside) + 0.1
                low = far_under(series[i], beside)
                if (lacking or low or last and large) and "--between" in sys.argv:
                    levels[i][2][stat] = round(sum(beside) / 2, 2)
                    print(f"{name} {stat} at {levels[i][0]}: {series[i] or 'nothing'} between {beside[0]} and"
                          f" {beside[1]}{' at 60' if last else ''}, written as {levels[i][2][stat]}")
                elif lacking or large or low:
                    out.append(f"{name} {stat} at {levels[i][0]}: {series[i]} between {beside[0]} and {beside[1]}")
    return out


def number(value):
    return f"{value:.2f}".rstrip("0").rstrip(".")


def lua(found, at_60=None):
    lines = ["local LEVELS = {\n"]
    for name in ORDER:
        if name not in found:
            continue
        lines.append(f"    [{name}] = {{\n")
        for level, none, weights, miss in found[name]:
            stats = ", ".join(f"{stat} = {number(weight)}" for stat, weight in weights.items())
            wide = f", {number(miss)}" if miss >= MISS_WORTH_WRITING else ""
            lines.append(f"        {{ {level}, {round(none)}, {{ {stats} }}{wide} }},\n")
        lines.append("    },\n")
    lines.append("}\n")
    lines.append("local MISSED = { " + ", ".join(f"[{name}] = {number((at_60 or {})[name])}" for name in ORDER
                                                 if name in (at_60 or {})) + " }\n")
    return "".join(lines)


def main(folder):
    path = REPO / "Weights.lua"
    source = path.read_text(encoding="utf-8")
    start, end = source.index(BEGIN) + len(BEGIN), source.index(END)
    found = rows(folder)
    odd = alone(found)
    if odd:
        print("Only one level has these:\n  " + "\n  ".join(odd))
        if "--force" not in sys.argv:
            sys.exit("Nothing written. Measure them again, or write them all the same with --force.")
    path.write_text(source[:start] + lua(found, missed_at_60(folder)) + source[end:], encoding="utf-8", newline="")
    print(f"{len(found)} sets at {sorted({level for levels in found.values() for level, _, _, _ in levels})}")


def verdicts(folder):
    """Write tests/fixtures/verdicts.json: for each build at each level measured, 60 too, the gear
    it wore, each change of a piece that measure_levels.py tried, and the share of the character
    the simulator found the change to be. The tests hold what the addon would say of each to it."""
    out = {}
    for path in sorted(Path(folder).glob("*.json")):
        level = path.stem.replace("control-", "")
        if not level.isdigit():
            continue
        for build, found in json.loads(path.read_text(encoding="utf-8")).items():
            if found.get("swaps"):
                out.setdefault(level, {})[build] = {"spec": found["spec"], "worth": found["worth"], "worn": found["worn"],
                                                    "swaps": found["swaps"]}
    path = REPO / "tests" / "fixtures" / "verdicts.json"
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(out, separators=(",", ":")), encoding="utf-8", newline="\n")
    print(f"{sum(len(build['swaps']) for builds in out.values() for build in builds.values())} changes of gear at {sorted(out, key=int)}")


if __name__ == "__main__":
    if sys.argv[1] == "--verdicts":
        verdicts(sys.argv[2])
    else:
        main(sys.argv[1])
