"""Make a copy of the wowsims/forever simulator play a character of a level below 60.

    python pipeline/level_sim.py <simulator tree> <level> <level data folder>

The simulator plays level 60 alone. Most of what it knows it has by level already: what each rank
of a spell does, what a creature of a level has, how rage and armor answer to level. What it holds
for 60 only is a handful of tables, and this rewrites those in a tree kept for the purpose, for one
level, after which the tree is built as usual:

  - the level itself, sim/core/constants.go
  - each class's attributes, health, mana and attack power with nothing on
  - how much crit a point of agility and of intellect gives
  - the rank of a spell the simulator takes where it wants "the highest": the highest the level has
    learned. A pet's bite, a weapon's imbue and a class's passives are taken so.
  - a warlock's demons: attack power of 3 x level + 6, as the simulator notes it read at 30, and
    their attributes by the share of 60 the level is, which is a guess

The level's numbers are original Classic's, from the open server projects: mangos-zero's
player_levelstats and player_classlevelstats tables, and the crit formulas of cmangos' Player.cpp.
At 60 those tables give the attributes the simulator has, which is what says they hold for Forever.
Each is applied as the difference from 60, so whatever the simulator has corrected at 60 stays.

The level data folder holds player_levelstats.sql and player_classlevelstats.sql.
"""
import re
import sys
from pathlib import Path

MAX_LEVEL = 60
# The tables' number for each class, and a race of it to read the attributes of: the difference
# between two levels is the same for every race.
CLASSES = {"Warrior": (1, 1), "Paladin": (2, 1), "Hunter": (3, 3), "Rogue": (4, 1), "Priest": (5, 1),
           "Shaman": (7, 2), "Mage": (8, 1), "Warlock": (9, 1), "Druid": (11, 4)}
# cmangos Player::GetMeleeCritFromAgility: the agility a percent of crit takes at level 1 and at 60,
# a straight line between.
AGILITY_PER_CRIT = {"Warrior": (3.9, 20), "Paladin": (4.6, 20), "Shaman": (4.6, 20), "Druid": (4.6, 20),
                    "Mage": (12.9, 20), "Rogue": (2.2, 29), "Hunter": (3.5, 53), "Priest": (11, 20),
                    "Warlock": (8.4, 20)}
# cmangos Player::GetSpellCritFromIntellect: the intellect a percent takes is rate0 + rate1 x level.
INTELLECT_PER_CRIT = {"Paladin": (14.77, 0.65), "Priest": (10.03, 0.82), "Shaman": (11.51, 0.80),
                      "Mage": (14.77, 0.65), "Warlock": (11.30, 0.82), "Druid": (12.41, 0.79)}
ATTRIBUTES = ("Strength", "Agility", "Stamina", "Intellect", "Spirit")


def rows(path, table):
    text = Path(path).read_text(encoding="utf-8", errors="replace")
    body = text.split(f"INSERT INTO `{table}`", 1)[1]
    return [tuple(int(n) for n in row.split(",")) for row in re.findall(r"\(([\d,\s-]+)\)", body.split("VALUES", 1)[1])]


def block(text, opening):
    """The start and end of the braces that follow `opening`."""
    start = text.index(opening) + len(opening)
    depth, at = 1, start
    while depth:
        depth += {"{": 1, "}": -1}.get(text[at], 0)
        at += 1
    return start, at - 1


def set_number(text, span, key, change):
    """Rewrite `key: number` inside a span of the text; `change` takes the old number."""
    start, end = span
    part = text[start:end]
    found = re.search(rf"({re.escape(key)}:\s*)(-?[\d.]+)", part)
    if not found:
        return text
    new = change(float(found.group(2)))
    part = part[:found.start(2)] + (f"{new:.8f}".rstrip("0").rstrip(".") if new % 1 else str(int(new))) + part[found.end(2):]
    return text[:start] + part + text[end:]


def main(sim, level, data):
    sim, level, data = Path(sim), int(level), Path(data)
    attributes = {(race, cls, lvl): rest for race, cls, lvl, *rest in rows(data / "player_levelstats.sql", "player_levelstats")}
    pools = {(cls, lvl): (hp, mana) for cls, lvl, hp, mana, *_ in rows(data / "player_classlevelstats.sql", "player_classlevelstats")}

    constants = sim / "sim/core/constants.go"
    text = constants.read_text(encoding="utf-8")
    text, n = re.subn(r"const CharacterLevel = \d+", f"const CharacterLevel = {level}", text)
    assert n == 1
    constants.write_text(text, encoding="utf-8", newline="")

    path = sim / "sim/core/base_stats.go"
    text = path.read_text(encoding="utf-8")
    table = "var ClassBaseStats = map[proto.Class]stats.Stats{"
    for name, (cls, race) in CLASSES.items():
        now, at_60 = attributes[race, cls, level], attributes[race, cls, MAX_LEVEL]
        opening = f"proto.Class_Class{name}: {{"
        offset = text.index(table)
        span = tuple(offset + i for i in block(text[offset:], opening))
        for i, attribute in enumerate(ATTRIBUTES):
            text = set_number(text, span, f"stats.{attribute}", lambda old, i=i: old + now[i] - at_60[i])
            span = tuple(offset + i for i in block(text[offset:], opening))
        text = set_number(text, span, "stats.Health", lambda old: old + pools[cls, level][0] - pools[cls, MAX_LEVEL][0])
        span = tuple(offset + i for i in block(text[offset:], opening))

        # Attack power with nothing on is so many times the level, less a few: 3 x level - 20 for a
        # warrior. What the simulator has at 60 says which.
        def power(old):
            for per_level in (3, 2):
                if old == per_level * MAX_LEVEL - 20:
                    return per_level * level - 20
            return old
        text = set_number(text, span, "stats.AttackPower", power)
        span = tuple(offset + i for i in block(text[offset:], opening))
        text = set_number(text, span, "stats.RangedAttackPower", lambda old: 2 * level - 10 if old == 2 * MAX_LEVEL - 10 else old)
    path.write_text(text, encoding="utf-8", newline="")

    path = sim / "sim/core/base_stats_auto_gen.go"
    text = path.read_text(encoding="utf-8")
    creature = re.search(rf"\b{level}:\s*\{{Health: ([\d.]+), Armor: ([\d.]+)", text)
    text = re.sub(r"const CreatureHealthMaxLevel = [\d.]+", f"const CreatureHealthMaxLevel = {creature.group(1)}", text)
    text = re.sub(r"const CreatureArmorMaxLevel = [\d.]+", f"const CreatureArmorMaxLevel = {creature.group(2)}", text)
    for name, (cls, _) in CLASSES.items():
        key = f"proto.Class_Class{name}"
        low, high = AGILITY_PER_CRIT[name]
        takes = low * (MAX_LEVEL - level) / 59 + high * (level - 1) / 59
        span = block(text, "var CritPerAgiMaxLevel = map[proto.Class]float64{")
        text = set_number(text, span, key, lambda old: old * high / takes)
        if name in INTELLECT_PER_CRIT:
            rate0, rate1 = INTELLECT_PER_CRIT[name]
            span = block(text, "var CritPerIntMaxLevel = map[proto.Class]float64{")
            text = set_number(text, span, key, lambda old: old * (rate0 + rate1 * MAX_LEVEL) / (rate0 + rate1 * level))
        offset = text.index("var ExtraClassBaseStats = map[proto.Class]stats.Stats{")
        span = tuple(offset + i for i in block(text[offset:], key + ": {"))
        text = set_number(text, span, "stats.Mana", lambda old: old + pools[cls, level][1] - pools[cls, MAX_LEVEL][1] if old else old)
    path.write_text(text, encoding="utf-8", newline="")

    path = sim / "sim/core/spelldata/ladder.go"
    text = path.read_text(encoding="utf-8")
    highest = "\treturn l.ranks[len(l.ranks)-1]\n}\n"
    assert text.count(highest) == 1, "the simulator's ladder of ranks has changed"
    text = text.replace(highest, (
        "\tfor i := len(l.ranks) - 1; i > 0; i-- {\n"
        "\t\tif l.ranks[i].NoSpellLevels || l.ranks[i].SpellLevel <= core.CharacterLevel {\n"
        "\t\t\treturn l.ranks[i]\n"
        "\t\t}\n"
        "\t}\n"
        "\treturn l.ranks[0]\n}\n"))
    path.write_text(text, encoding="utf-8", newline="")

    path = sim / "sim/warlock/pets.go"
    text = path.read_text(encoding="utf-8")
    power = "stats.AttackPower: 186,"
    assert text.count(power) == 2, "the simulator's demons have changed"
    text = text.replace(power, f"stats.AttackPower: {3 * level + 6},")
    # The Felhunter's swing was a fixed 70 to 97 until the simulator took it, as the other demons',
    # from the creature damage of the character's level; scale it where it is still fixed.
    share = "core.CreatureStatsByLevel[core.CharacterLevel].AutoAttackDps / core.CreatureStatsByLevel[60].AutoAttackDps"
    swings = ("meleeMin:             70,", "meleeMax:             97,")
    if all(text.count(swing) == 1 for swing in swings):
        for swing in swings:
            text = text.replace(swing, swing[:-1] + " * " + share + ",")
    else:
        assert re.search(r"felhunterSwingAverage = [\d.]+ \* core\.CreatureStatsByLevel\[core\.CharacterLevel\]", text), \
            "the simulator's Felhunter has changed"
    start = text.index("var petModels")
    end = text.index("func (warlock *Warlock) petStatInheritance")
    part = re.sub(r"(stats\.(?:Strength|Agility|Stamina|Intellect|Spirit|Mana):\s*)(\d+)",
                  lambda found: found.group(1) + str(round(int(found.group(2)) * level / MAX_LEVEL)), text[start:end])
    path.write_text(text[:start] + part + text[end:], encoding="utf-8", newline="")
    print(f"{sim} is level {level}")


if __name__ == "__main__":
    main(*sys.argv[1:4])
