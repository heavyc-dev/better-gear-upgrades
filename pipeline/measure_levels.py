"""Measure a spec's weights at a level below 60, with a simulator tree that level_sim.py has set to it.

    python pipeline/measure_levels.py <simulator tree> <requests> <level> [build ...]

The tree plays one level, the one level_sim.py wrote into it and it was built at. A character of
that level is made from the spec's level 60 request, which the requests folder has:

  - talents: the points the level gives, level - 9, spent as the level 60 build spends them, from
    the top of its first tree down
  - spells: a rotation written here for the spec, simpler than the one for 60, with each spell at the
    rank the level has learned
  - gear: for each slot the piece three quarters of the way up what the simulator's database has for
    the level, green or blue, by the stats the spec wants. Typical gear, not the best there is.
  - the enemy: a creature of the character's own level, with the armor the game gives one

It prints what measure_worth.py prints at 60: each stat's weight in the spec's unit, and what the
character is worth with no gear. Then it changes pieces of the gear for others of the level and sets
the share of damage each change really makes beside the share the addon would show, by the level's
own weights and by the ones it has now: level 60's, with the worth of no gear scaled down.
"""
import copy
import json
import random
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import measure_worth as mw

LEVEL_60 = 60
UNCOMMON, RARE = 2, 3
WEAPON, RANGED_TYPE, TWO_HAND, STAFF, WAND = 13, 14, 4, 8, 5
# The simulator's item type for each slot of a request's gear, in the request's order.
SLOT_TYPES = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 11, 12, 12, WEAPON, None, RANGED_TYPE)
ARMOR_SLOTS = {1, 3, 5, 6, 7, 8, 9, 10}


def cast(spell, **more):
    return {"castSpell": {"spellId": {"spellId": spell, **more}}}


def when(condition, action):
    return {"action": {"condition": condition, **action}}


def compare(op, lhs, rhs):
    return {"cmp": {"op": op, "lhs": lhs, "rhs": rhs}}


def const(value):
    return {"const": {"val": str(value)}}


def arms(rank):
    """Battle stance: the shout kept up, Bloodrage, Overpower when a dodge opens it, Execute at the
    end, Rend kept on, and Heroic Strike with rage to spare."""
    shout, rend, strike = rank("BattleShout"), rank("Rend"), rank("HeroicStrike")
    actions = [
        when({"auraIsInactive": {"auraId": {"spellId": shout}}}, cast(shout)),
        {"action": cast(rank("Bloodrage"))},
        {"action": cast(rank("Overpower"))},
    ]
    if rank("Execute"):
        actions.append(when({"isExecutePhase": {"threshold": "E20"}}, cast(rank("Execute"))))
    actions += [
        when(compare("OpLe", {"dotRemainingTime": {"spellId": {"spellId": rend}}}, const("0s")), cast(rend)),
        when(compare("OpGe", {"currentRage": {}}, const(40)), cast(strike, tag=1)),
    ]
    return actions


def fire(rank):
    """Fire Blast when it is ready and Fireball between, with Evocation when the mana is gone."""
    fireball = rank("Fireball")
    return [
        when(compare("OpLt", {"currentMana": {}}, {"spellCurrentCost": {"spellId": {"spellId": fireball}}}),
             cast(rank("Evocation"))),
        {"action": cast(rank("FireBlast"))},
        {"action": cast(fireball)},
    ]


# build -> the class's folder in the simulator, its rotation, the armor it wears below 40, the stats
# its typical gear is chosen by, and whether its weapon is a two-hander or a staff.
BUILDS = {
    "Arms": ("warrior", arms, 3, {mw.STRENGTH: 2, mw.AGILITY: 1.5, mw.ATTACK_POWER: 1, mw.STAMINA: 0.5}, TWO_HAND),
    "Fire": ("mage", fire, 1, {mw.INTELLECT: 1, mw.SPELL_DAMAGE: 1.5, 7: 1.5, mw.SPIRIT: 0.3, mw.STAMINA: 0.3}, STAFF),
}


def ranks(sim, folder, level):
    """rank(name): the highest rank of one of the class's spells that the level has learned."""
    levels = dict((int(spell), int(at)) for spell, at in re.findall(
        r"^\t\{ID: (\d+), Name: [^\n]*?SpellLevel: (\d+)",
        (sim / "sim/core/spelldata/spells_auto_gen.go").read_text(encoding="utf-8"), re.M))
    ladders = {name: [int(n) for n in ids.split(",")] for name, ids in re.findall(
        r"^\t(\w+):\s+spelldata\.Ranked\(([\d, ]+)\)", (sim / f"sim/{folder}/spell_data_auto_gen.go").read_text(encoding="utf-8"), re.M)}

    def rank(name):
        known = [spell for spell in ladders[name] if levels.get(spell, 1) <= level]
        return max(known, key=lambda spell: levels.get(spell, 1)) if known else None
    return rank


def talents(sim, folder, at_60, level):
    """The level 60 build's points as far as the level's reach: tree by tree, the tree with most
    points first, a row at a time, a row opening at five points in the tree for each row above."""
    trees = json.loads((sim / f"ui/sim/talents/trees/{folder}.json").read_text(encoding="utf-8"))
    spent_60 = [[int(n) for n in part] for part in at_60.split("-")]
    spent_60 += [[] for _ in range(len(trees) - len(spent_60))]
    spent = [[0] * len(tree["talents"]) for tree in trees]
    left = level - 9
    for t in sorted(range(len(trees)), key=lambda t: -sum(spent_60[t])):
        rows = [talent["location"]["rowIdx"] for talent in trees[t]["talents"]]
        for row in sorted(set(rows)):
            if sum(spent[t]) < 5 * row:
                # The build at 60 leaves this row closed at this many points: fill what is above it.
                for i, talent in enumerate(trees[t]["talents"]):
                    while rows[i] < row and spent[t][i] < talent["maxPoints"] and sum(spent[t]) < 5 * row and left > 0:
                        spent[t][i], left = spent[t][i] + 1, left - 1
            if sum(spent[t]) < 5 * row:
                break
            for i in range(len(rows)):
                want = spent_60[t][i] if i < len(spent_60[t]) else 0
                take = min(want, left) if rows[i] == row else 0
                spent[t][i], left = spent[t][i] + take, left - take
    return "-".join("".join(map(str, tree)).rstrip("0") for tree in spent).rstrip("-")


def pools(items, level, armor, wanted, weapon):
    """[slot] = the pieces of the level for it, worst first by what the spec wants."""
    def value(item):
        stats = item["scalingOptions"]["0"].get("stats", {})
        return sum(weight * stats.get(str(stat), 0) for stat, weight in wanted.items())

    def fits(item, kind):
        if item.get("type") != kind or item.get("quality") not in (UNCOMMON, RARE) or item.get("phase") != 1:
            return False
        if not level - 8 <= item.get("reqLvl", 0) <= level or not item.get("sources") or item.get("classAllowlist"):
            return False
        if item.get("itemEffects") or item.get("randomSuffixOptions") or item.get("setName"):
            return False
        if kind in ARMOR_SLOTS:
            return item.get("armorType") == armor
        if kind == WEAPON:
            return item.get("handType") == TWO_HAND and (item.get("weaponType") == STAFF) == (weapon == STAFF)
        if kind == RANGED_TYPE:
            return weapon == STAFF and item.get("rangedWeaponType") == WAND
        return True

    def dps(item):
        option = item["scalingOptions"]["0"]
        return (option.get("weaponDamageMin", 0) + option.get("weaponDamageMax", 0)) / 2 / item.get("weaponSpeed", 1)

    out = []
    for kind in SLOT_TYPES:
        pieces = [item for item in items.values() if kind and fits(item, kind)]
        # A warrior's weapon is its damage; everything else is its stats.
        pieces.sort(key=lambda item: (dps(item) if kind == WEAPON and weapon != STAFF else value(item), item["id"]))
        out.append(pieces)
    return out


def character(sim, request, name, level, items):
    """The spec's level 60 request as a character of the level, and the pieces each slot could hold."""
    folder, rotation, armor, wanted, weapon = BUILDS[name]
    request = copy.deepcopy(request)
    player = request["raid"]["parties"][0]["players"][0]
    player["talentsString"] = talents(sim, folder, player["talentsString"], level)
    player["rotation"] = {"type": "TypeAPL", "priorityList": rotation(ranks(sim, folder, level))}
    slots = pools(items, level, armor, wanted, weapon)
    gear, two_of = [], {}
    for slot, pieces in enumerate(slots):
        # Two rings are two pieces: the second ring is the one under the first.
        back = two_of.get(SLOT_TYPES[slot], 0)
        two_of[SLOT_TYPES[slot]] = back + 1
        at = len(pieces) * 3 // 4 - back
        gear.append({"id": pieces[at]["id"]} if 0 <= at < len(pieces) and SLOT_TYPES[slot] != 12 else {})
    player["equipment"] = {"items": gear}
    creature = re.search(rf"\b{level}:\s*\{{Health: ([\d.]+), Armor: ([\d.]+)",
                         (sim / "sim/core/base_stats_auto_gen.go").read_text(encoding="utf-8"))
    for target in request["encounter"]["targets"]:
        target["level"] = level
        target["stats"][mw.ARMOR] = float(creature.group(2))
        target["canCrush"] = False
    return request, slots


def carried(request, items):
    stats, weapons = mw.worn(request, items, {}, {})
    return stats, weapons.get(mw.MAIN_HAND, 0)


def score(stats, main_hand, weights, names):
    """A score as the addon counts one, by weights given by name: the damage stats alone."""
    return sum(weights.get(names[stat][0], 0) * value for stat, value in stats.items() if stat in names) \
        + weights.get("MDPS", 0) * main_hand


def grown(growth, level):
    """Score.lua's Grown: the share of the worth of no gear at 60 that the level has."""
    if not growth:
        return level / LEVEL_60
    points = [(point[1], point[2]) for point in growth.values()]
    for (from_level, from_share), (to_level, to_share) in zip(points, points[1:]):
        if level <= to_level:
            return from_share + (to_share - from_share) * (level - from_level) / (to_level - from_level)
    return 1


def main(sim, requests, level, only):
    sim, requests, level = Path(sim), Path(requests), int(level)
    mw.count_pseudo_stats(sim)
    cli = sim / "bin" / "wowsimcli.exe"
    items, _, _ = mw.database(sim)
    from lupa import lua51
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (mw.REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)

    for name in only or BUILDS:
        cls, tree, weighed, variant = mw.SPEC[name]
        request, slots = character(
            sim, json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8")), name, level, items)
        player = request["raid"]["parties"][0]["players"][0]
        plain = mw.dps(cli, request)
        # A step as large as at 60 would be most of what a character of the level has.
        scale = max(0.25, level / LEVEL_60)
        steps = {stat: max(1, round(step * scale)) for stat, (_, step) in weighed.items()}

        def gain(stat):
            return (mw.dps(cli, request, {stat: steps[stat]}) - plain) / steps[stat]

        with ThreadPoolExecutor(4) as pool:
            gains = dict(zip(weighed, pool.map(gain, weighed)))
        unit = next(iter(weighed))
        weights = {weighed[stat][0]: gains[stat] / gains[unit] for stat in weighed}
        stats, main_hand = carried(request, items)
        whole = plain / gains[unit]
        gear = score(stats, main_hand, weights, weighed)
        print(f"-- {name} at {level}: talents {player['talentsString']}, {plain:.1f} dps, {gains[unit]:.4f} a point of the unit")
        print("   gear:", ", ".join(items[piece["id"]]["name"] for piece in player["equipment"]["items"] if piece))
        print("   weights  { " + ", ".join(f"{stat} = {weight:.2f}" for stat, weight in weights.items() if abs(weight) >= 0.02) + " }")
        now = ns.WeightsFor(cls, tree, variant)
        # Weights.lua keeps a stat's weight under the game's own name for the stat, a weapon's under ours.
        at_60 = {key: now[mw.KEY[stat] if stat < mw.PSEUDO else key] or 0 for stat, (key, _) in weighed.items()}
        print("   at 60    { " + ", ".join(f"{stat} = {weight:.2f}" for stat, weight in at_60.items() if weight) + " }")
        whole_now = score(stats, main_hand, at_60, weighed) + now.BASE * grown(now.GROWTH, level)
        print(f"   worth {whole:.0f} = gear {gear:.0f} + none {whole - gear:.0f};"
              f" the addon now: {whole_now:.0f}, of which none {now.BASE * grown(now.GROWTH, level):.0f}")

        # Other pieces of the level in a slot's place: what each really does, and what would be shown.
        random.seed(level)
        swaps = []
        for slot, pieces in enumerate(slots):
            worn_piece = player["equipment"]["items"][slot]
            others = [piece for piece in pieces if piece["id"] != worn_piece.get("id")]
            for piece in random.sample(others, min(2, len(others))) if worn_piece else []:
                changed = copy.deepcopy(request)
                changed["raid"]["parties"][0]["players"][0]["equipment"]["items"][slot] = {"id": piece["id"]}
                swaps.append((slot, piece, changed))

        def real(swap):
            return mw.dps(cli, swap[2]) / plain - 1

        with ThreadPoolExecutor(4) as pool:
            reals = list(pool.map(real, swaps))
        print(f"   {'in place of what is worn':38} {'real':>7} {'level':>7} {'now':>7}")
        errors = {"level": [], "now": []}
        for (slot, piece, changed), share in zip(swaps, reals):
            new_stats, new_hand = carried(changed, items)
            by_level = (score(new_stats, new_hand, weights, weighed) - gear) / whole
            by_now = (score(new_stats, new_hand, at_60, weighed) - score(stats, main_hand, at_60, weighed)) / whole_now
            errors["level"].append(abs(by_level - share))
            errors["now"].append(abs(by_now - share))
            print(f"   {piece['name'][:38]:38} {share:+7.1%} {by_level:+7.1%} {by_now:+7.1%}")
        for which, misses in errors.items():
            print(f"   mean miss, {which}: {sum(misses) / len(misses):.2%} of the character")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:])
