"""Measure the damage specs' weights at a level below 60, with a simulator that level_sim.py has set to it.

    python pipeline/measure_levels.py <simulator tree> <requests> <level> [build ...]

The simulator plays one level, the one level_sim.py wrote into the tree before it was built. It is
bin/wowsimcli-<level>.exe of the tree if there is one, bin/wowsimcli.exe if not. A character of the
level is made from the spec's level 60 request, which the requests folder has:

  - talents: the points the level gives, level - 9, spent as the level 60 build spends them, from
    the top of its first tree down
  - spells: the level 60 rotation with each spell at the rank the level has learned, and without
    what it has not learned. Where a rotation is written here for the spec as well, the one of the
    two that does more damage.
  - gear: for each slot the piece three quarters of the way up what the simulator's database has for
    the level, green or blue, of the kind the level 60 build wears there and the armor the class
    wears at the level, by the addon's score as it is. Typical gear, not the best there is.
  - the enemy: a creature of the character's own level, with the armor the game gives one
  - the fights: as long as measure_worth.py's `fight` makes the level's, twenty seconds at 20 and
    two minutes at 50. What is killed on the way to 60 dies sooner than a boss does.

Everything else is measured as measure_worth.py measures at 60, by its `weigh`: mana as the mean of
running out and never running out, a weight as the slope over several amounts of the stat, on three
seeds. Hit and expertise are measured from none on the gear upward, the weight of the first points,
which is what Weights.lua takes a weight below 60 to be.

It prints what measure_worth.py prints at 60: each stat's weight in the spec's unit, how sure that
is, and what the character is worth with no gear. Then it changes pieces of the gear for others of
the level and sets the share of damage each change really makes beside the share the addon would
show, by the level's own weights and by the ones it has now. Of those the addon would name, a
change of half a percent or more, it counts the ones that go the other way; and it gives the slope
of what is real over what is shown, which is 1 where the worth is right and the weights alone miss.

At 60 it measures the same character, typical gear against an enemy of its own level, beside the
simulator's build against a boss that Weights.lua holds for 60: how far the two lie apart is what
the gear and the enemy make of a spec's weights. That is kept as control-60.json and written
nowhere.

Tanks and healers are measured the same way, each by what measure_worth.py says one is worth at
60: a tank by how long they last and the threat they make, half each, against the simulator's boss
brought to the level, striking as a creature of the level does for one of 60; a healer by the
healing of a fight of three minutes, mana counted as there. A healer is the simulator's priest, or
the build measure_worth.py makes of the class, in the gear of the level.

What it finds is kept in <requests>/../levels/<level>.json, a spec a key: with it each change of
gear and what it really did, which level_weights.py writes to tests/fixtures/verdicts.json for the
tests to hold the addon's verdicts to.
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
# A change the addon names: Score.lua's NEGLIGIBLE.
NAMED = 0.005
UNCOMMON, RARE = 2, 3
WEAPON, RANGED_TYPE, TRINKET = 13, 14, 12
MAIN_HAND_ONLY, ONE_HAND, OFF_HAND_ONLY, TWO_HAND = 1, 2, 3, 4
DAGGER, HELD, SHIELD, STAFF = 2, 5, 7, 8
SHOOTERS, BOWS = {1, 2, 3}, {1, 2}
# The simulator's item type for each slot of a request's gear, in the request's order.
SLOT_TYPES = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 11, TRINKET, TRINKET, WEAPON, WEAPON, RANGED_TYPE)
ARMOR_SLOTS = {1, 3, 5, 6, 7, 8, 9, 10}
# The armor a class wears before the level it learns a heavier one, and from it.
HEAVIER_AT = 40
ARMOR = {"warrior": (3, 4), "paladin": (3, 4), "hunter": (2, 3), "shaman": (2, 3), "rogue": (2, 2), "druid": (2, 2),
         "mage": (1, 1), "priest": (1, 1), "warlock": (1, 1)}
# The arrows a vendor sells, by the level that can shoot them.
ARROWS = ((40, "JaggedArrow"), (25, "RazorArrow"), (10, "SharpArrow"), (1, "RoughArrow"))


def cast(spell, **more):
    return {"castSpell": {"spellId": {"spellId": spell, **more}}}


def when(condition, action):
    return {"action": {"condition": condition, **action}}


def compare(op, lhs, rhs):
    return {"cmp": {"op": op, "lhs": lhs, "rhs": rhs}}


def const(value):
    return {"const": {"val": str(value)}}


def casts(rank, *names):
    """Each of the spells the level has learned, cast when it can be, the first first."""
    return [{"action": cast(rank(name))} for name in names if rank(name)]


def kept_up(rank, name):
    """A spell that leaves something on the caster or the enemy, cast when that is gone."""
    spell = rank(name)
    if not spell:
        return []
    return [when({"and": {"vals": [{"auraIsInactive": {"auraId": {"spellId": spell}}},
                                   compare("OpLe", {"dotRemainingTime": {"spellId": {"spellId": spell}}}, const("0s"))]}},
                 cast(spell))]


def warrior(rank):
    """The shout kept up, Bloodrage, the tree's strike, Overpower when a dodge opens it, Execute at
    the end, Rend kept on, and Heroic Strike with rage to spare."""
    actions = kept_up(rank, "BattleShout") + casts(rank, "Bloodrage", "Bloodthirst", "MortalStrike", "Whirlwind", "Overpower")
    if rank("Execute"):
        actions.append(when({"isExecutePhase": {"threshold": "E20"}}, cast(rank("Execute"))))
    actions += kept_up(rank, "Rend")
    actions.append(when(compare("OpGe", {"currentRage": {}}, const(40)), cast(rank("HeroicStrike"), tag=1)))
    return {"written": actions}


def rogue(rank):
    """Slice and Dice kept up, Eviscerate at five points, and the strike the build and its weapon
    have for making them."""
    points = {"currentComboPoints": {}}
    actions = []
    if rank("SliceAndDice"):
        dice = rank("SliceAndDice")
        actions.append(when({"and": {"vals": [{"auraIsInactive": {"auraId": {"spellId": dice}}},
                                              compare("OpGe", points, const(2))]}}, cast(dice)))
    actions.append(when(compare("OpGe", points, const(5)), cast(rank("Eviscerate"))))
    return {"written": actions + casts(rank, "Mutilate", "Hemorrhage", "Backstab", "SinisterStrike")}


def hunter(rank):
    """The Hawk, Serpent Sting kept on, and the shots as they come ready."""
    return {"written": kept_up(rank, "AspectOfTheHawk") + kept_up(rank, "SerpentSting")
            + casts(rank, "AimedShot", "MultiShot", "ArcaneShot"),
            "written, few shots": kept_up(rank, "AspectOfTheHawk") + kept_up(rank, "SerpentSting") + casts(rank, "MultiShot")}


def balance(rank):
    """Moonfire and Insect Swarm kept on, and Wrath or Starfire between."""
    dots = kept_up(rank, "InsectSwarm") + kept_up(rank, "Moonfire")
    return {f"written, {filler}": dots + casts(rank, filler) for filler in ("Wrath", "Starfire") if rank(filler)}


def fire(rank):
    """Fire Blast when it is ready and Fireball or Scorch between, with Evocation when the mana is gone."""
    out = {}
    for filler in ("Fireball", "Scorch"):
        if rank(filler):
            out[f"written, {filler}"] = [
                when(compare("OpLt", {"currentMana": {}}, {"spellCurrentCost": {"spellId": {"spellId": rank(filler)}}}),
                     cast(rank("Evocation"))),
                *casts(rank, "FireBlast", filler)]
    return out


# Rotations written here, each tried beside the level 60 one brought down to the level.
WRITTEN = {"Arms": warrior, "DpsWarrior": warrior, "Fury2H": warrior,
           "RogueAssassination": rogue, "RogueCombat": rogue, "RogueSubtlety": rogue,
           "HunterBM": hunter, "HunterMM": hunter, "HunterSV": hunter, "Balance": balance, "Fire": fire, "FFB": fire}


def spells(sim, folder, level):
    """rank(name): the highest rank of one of the class's spells that the level has learned.
    at_level(spell): the same for a spell of any rank, the spell itself if it has no ranks."""
    # A spell the game gives no level is written as of 60 and marked. A talent's is had with the
    # talent; any other is the endgame's, taught by a book or a quest at 60.
    trees = json.loads((sim / f"ui/sim/talents/trees/{folder}.json").read_text(encoding="utf-8"))
    talent = {entry["spellId"] for tree in trees for entry in tree["talents"]}
    levels = {}
    for line in (sim / "sim/core/spelldata/spells_auto_gen.go").read_text(encoding="utf-8").splitlines():
        found = re.match(r"	\{ID: (\d+), .*?SpellLevel: (\d+)", line)
        if found:
            spell = int(found.group(1))
            levels[spell] = 1 if "NoSpellLevels: true" in line and spell in talent else int(found.group(2))
    ladders = {name: [int(n) for n in ids.split(",")] for name, ids in re.findall(
        r"^\t(\w+):\s+spelldata\.Ranked\(([\d, ]+)\)", (sim / f"sim/{folder}/spell_data_auto_gen.go").read_text(encoding="utf-8"), re.M)}
    named = {spell: name for name, ladder in ladders.items() for spell in ladder}

    def rank(name):
        known = [spell for spell in ladders[name] if levels.get(spell, 1) <= level]
        return max(known, key=lambda spell: levels.get(spell, 1)) if known else None

    def at_level(spell):
        return rank(named[spell]) if spell in named else spell

    # Which rank a spell is, where a rotation says that beside the spell.
    at_level.number = lambda spell: ladders[named[spell]].index(spell) + 1 if spell in named else None
    return rank, at_level


def brought_down(node, at_level, unlearned):
    """A part of a rotation with every spell at the level's rank. `unlearned` takes those it has not."""
    if isinstance(node, list):
        if node and all(isinstance(entry, dict) and "action" in entry for entry in node):
            return actions(node, at_level)
        return [brought_down(entry, at_level, unlearned) for entry in node]
    if not isinstance(node, dict):
        return node
    out = {}
    for key, value in node.items():
        if key == "spellId" and isinstance(value, int):
            out[key] = at_level(value)
            if out[key] is None:
                unlearned.append(value)
                out[key] = value
        else:
            out[key] = brought_down(value, at_level, unlearned)
    if isinstance(out.get("spellId"), int) and "rank" in out and at_level.number(out["spellId"]):
        out["rank"] = at_level.number(out["spellId"])
    return out


def actions(entries, at_level):
    """A list of a rotation's actions without those that cast what the level has not learned."""
    out = []
    for entry in entries:
        action = entry["action"]
        unlearned = []
        body = {}
        for key, value in action.items():
            if key in ("sequence", "strictSequence"):
                inner = [step for step in (one(step, at_level) for step in value.get("actions", ())) if step]
                # A strict sequence is all of its steps or none.
                if not inner or (key == "strictSequence" and len(inner) < len(value["actions"])):
                    unlearned.append(key)
                body[key] = {**value, "actions": inner}
            elif key == "condition":
                # A condition on what is not learned is left as it is: the simulator drops the action.
                body[key] = brought_down(value, at_level, [])
            else:
                body[key] = brought_down(value, at_level, unlearned)
        if not unlearned:
            out.append({**entry, "action": body})
    return out


def one(step, at_level):
    done = actions([step if "action" in step else {"action": step}], at_level)
    return (done[0] if "action" in step else done[0]["action"]) if done else None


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


def piece_stats(item):
    return {int(stat): value for stat, value in item["scalingOptions"]["0"].get("stats", {}).items()}


def piece_dps(item):
    option = item["scalingOptions"]["0"]
    return (option.get("weaponDamageMin", 0) + option.get("weaponDamageMax", 0)) / 2 / (item.get("weaponSpeed") or 1)


def pools(items, level, folder, at_60, now):
    """[slot] = the pieces of the level for it, worst first by the addon's score as it is."""
    armor = ARMOR[folder][level >= HEAVIER_AT]

    def of_the_level(item, back):
        if item.get("quality") not in (UNCOMMON, RARE) or item.get("phase") != 1:
            return False
        if not level - back <= item.get("reqLvl", 0) <= level or not item.get("sources") or item.get("classAllowlist"):
            return False
        return not (item.get("itemEffects") or item.get("randomSuffixOptions") or item.get("setName"))

    def fits(item, slot, worn):
        """Whether a piece is of the kind the level 60 build wears in the slot."""
        kind = SLOT_TYPES[slot]
        if item.get("type") != kind:
            return False
        if kind in ARMOR_SLOTS:
            return item.get("armorType") == armor
        if kind == RANGED_TYPE:
            shot, wanted = item.get("rangedWeaponType"), worn.get("rangedWeaponType")
            if wanted in SHOOTERS:
                # A hunter's arrows are for a bow or a crossbow.
                return shot in (BOWS if folder == "hunter" else SHOOTERS)
            return shot == wanted
        if kind != WEAPON:
            return True
        hand, wanted = item.get("handType"), worn.get("handType")
        for held in (HELD, SHIELD):
            if (item.get("weaponType") == held) != (worn.get("weaponType") == held):
                return False
        if item.get("weaponType") in (HELD, SHIELD):
            return True
        if (hand == TWO_HAND) != (wanted == TWO_HAND):
            return False
        if hand == TWO_HAND:
            return (item.get("weaponType") == STAFF) == (worn.get("weaponType") == STAFF)
        # A rogue's strikes ask for a dagger, or for anything but one.
        if folder == "rogue" and (item.get("weaponType") == DAGGER) != (worn.get("weaponType") == DAGGER):
            return False
        return hand in ((MAIN_HAND_ONLY, ONE_HAND) if slot == mw.MAIN_HAND else (OFF_HAND_ONLY, ONE_HAND))

    out = []
    for slot, kind in enumerate(SLOT_TYPES):
        worn = items.get(at_60[slot].get("id")) if slot < len(at_60) else None
        pieces = []
        # Trinkets are what they do, which no weight is for.
        for back in (8, 12) if worn and kind != TRINKET else ():
            pieces = [item for item in items.values() if of_the_level(item, back) and fits(item, slot, worn)]
            if len(pieces) >= 4:
                break
        pieces.sort(key=lambda item: (mw.gear_score(piece_stats(item), {slot: piece_dps(item)}, now), item["id"]))
        out.append(pieces)
    return out


def character(sim, request, level, items, now):
    """The spec's level 60 request as a character of the level, without a rotation, the rotations it
    could play, and the pieces each slot could hold."""
    request = copy.deepcopy(request)
    player = request["raid"]["parties"][0]["players"][0]
    folder = player["class"].replace("Class", "").lower()
    player["talentsString"] = talents(sim, folder, player["talentsString"], level)
    rank, at_level = spells(sim, folder, level)
    if "dpsWarrior" in player:
        # The warriors' rotations cast every other cooldown there is since 2026-12-14, and the
        # simulator has them all at any level: at 20 that was Recklessness, learned at 50, for
        # fifteen of a fight's twenty seconds, and crit worth nothing. Below 60 they go without.
        player["rotation"]["priorityList"] = [entry for entry in player["rotation"]["priorityList"]
                                              if "autocastOtherCooldowns" not in entry.get("action", {})]
    rotations = {"level 60's": brought_down(player["rotation"], at_level, [])}
    slots = pools(items, level, folder, player["equipment"]["items"], now)
    gear, two_of = [], {}
    for slot, pieces in enumerate(slots):
        # Two rings are two pieces: the second ring is the one under the first.
        back = two_of.get(SLOT_TYPES[slot], 0)
        two_of[SLOT_TYPES[slot]] = back + 1
        at = len(pieces) * 3 // 4 - back
        gear.append({"id": pieces[at]["id"]} if 0 <= at < len(pieces) else {})
    player["equipment"] = {"items": gear}
    options = player.get("hunter", {}).get("options", {}).get("classOptions")
    if options:
        options["ammo"] = next(arrow for at, arrow in ARROWS if level >= at)
        options["quiverBonus"] = "HuntingQuiver"
    table = (sim / "sim/core/base_stats_auto_gen.go").read_text(encoding="utf-8")
    creature, at_60 = (re.search(rf"\b{at}:\s*\{{Health: ([\d.]+), Armor: ([\d.]+), AutoAttackDps: ([\d.]+)", table)
                       for at in (level, LEVEL_60))
    for target in request["encounter"]["targets"]:
        target["level"] = level
        target["stats"][mw.ARMOR] = float(creature.group(2))
        target["canCrush"] = False
        if target.get("minBaseDamage"):
            target["minBaseDamage"] *= float(creature.group(3)) / float(at_60.group(3))
    return request, rotations, rank, slots


def score(stats, weapons, weights, weighed):
    """A score as the addon counts one, by weights given by name: the damage stats alone. A stat that
    costs damage has no weight rather than one below nothing."""
    total = 0
    for stat, (key, _) in weighed.items():
        if stat >= mw.PSEUDO:
            amount = weapons.get(mw.MAIN_HAND + stat - mw.PSEUDO, 0)
        elif stat == mw.ATTACK_POWER and mw.RANGED_ATTACK_POWER in weighed:
            continue  # a hunter's attack power is weighed as the ranged attack power it comes with: once
        else:
            amount = stats.get(stat, 0)
        total += max(0, weights[key]) * amount
    return total


def grown(growth, level):
    """Score.lua's Grown: the share of the worth of no gear at 60 that the level has."""
    if not growth:
        return level / LEVEL_60
    points = [(point[1], point[2]) for point in growth.values()]
    for (from_level, from_share), (to_level, to_share) in zip(points, points[1:]):
        if level <= to_level:
            return from_share + (to_share - from_share) * (level - from_level) / (to_level - from_level)
    return 1


def kinds(sim, cli, requests):
    """What is measured: for each build, the addon's class and tree, what is weighed, the variant of
    the tree, its level 60 request, what a request comes to, the share a change adds to that, and
    which of two of those is the better played."""
    def damage(request, extra=None, seed=None):
        return mw.dps(cli, request, extra, seed)

    def tank(request, extra=None, seed=None):
        return mw.tank(cli, request, extra, seed)

    def healer(request, extra=None, seed=None):
        return mw.healer(cli, request, extra, seed)

    out = {}
    for name, (cls, tree, weighed, variant) in mw.SPEC.items():
        out[name] = (cls, tree, weighed, variant, lambda name=name: json.loads(
            (requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8")), damage, mw.more, lambda value: value)
    for name, (cls, tree, weighed, variant) in mw.TANKS.items():
        out[name] = (cls, tree, weighed, variant, lambda name=name: mw.unbuffed(json.loads(
            (requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))), tank, mw.tank_gain,
            lambda value: value[1])
    for name, (cls, tree, made) in mw.HEALERS.items():
        out[name] = (cls, tree, mw.HEALER, None, lambda made=made: mw.healer_request(sim, made), healer, mw.healer_gain,
                     mw.healer_mix)
    return out


def main(sim, requests, level, only):
    sim, requests, level = Path(sim), Path(requests), int(level)
    mw.LEVEL = level
    mw.count_pseudo_stats(sim)
    cli = next(path for path in (sim / "bin" / f"wowsimcli-{level}.exe", sim / "bin" / "wowsimcli.exe") if path.exists())
    items, _, _ = mw.database(sim)
    from lupa import lua51
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (mw.REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)
    kept = requests.parent / "levels" / (f"{level}.json" if level < LEVEL_60 else f"control-{level}.json")
    kept.parent.mkdir(exist_ok=True)
    found = json.loads(kept.read_text(encoding="utf-8")) if kept.exists() else {}
    measured = kinds(sim, cli, requests)

    for name in only or measured:
        cls, tree, weighed, variant, at_60, value, share, better = measured[name]
        now = ns.WeightsFor(cls, tree, variant)
        request, rotations, rank, slots = character(sim, at_60(), level, items, now)
        player = request["raid"]["parties"][0]["players"][0]
        for which, priorities in WRITTEN[name](rank).items() if name in WRITTEN else ():
            rotations[which] = {"type": "TypeAPL", "priorityList": priorities}

        def played(rotation):
            player["rotation"] = rotation
            return value(request)

        plays = {which: played(rotation) for which, rotation in rotations.items()}
        which = max(plays, key=lambda which: better(plays[which]))
        # Level 60's rotation must do a hundredth more than one written for the level to be taken
        # over it: at 50 the Fury warrior's led by less with no Bloodthirst in it, which the level
        # has, and what a stat is worth to that is not what it is worth to the warrior.
        ours = [name for name in plays if name != "level 60's"]
        if which == "level 60's" and ours:
            best = max(ours, key=lambda name: better(plays[name]))
            if better(plays[which]) < 1.01 * better(plays[best]):
                which = best
        player["rotation"] = rotations[which]
        stats, weapons = mw.worn(request, items, {}, {})
        # A step as large as at 60 would be most of what a character of the level has.
        scale = max(0.25, level / LEVEL_60)
        points = {stat: mw.ahead(max(1, round(step * scale))) for stat, (_, step) in weighed.items()}
        # Hit and expertise from none on the gear: the first points, whatever the gear has of them.
        for stat in (mw.HIT, mw.EXPERTISE):
            if stat in points:
                points[stat] = [amount - stats.get(stat, 0) for amount in points[stat]]
        gains, errors, plain = mw.weigh(value, share, request, points)
        unit = next(iter(weighed))
        weights = {weighed[stat][0]: gains[stat] / gains[unit] for stat in weighed}
        whole = 1 / gains[unit]

        # What the addon counts on gear that is not measured here, a damage spec's stamina and
        # armor, stays in its score at the weight it has: the worth of no gear is what is left of
        # the whole after both.
        def beside(stats):
            return sum((now[mw.KEY[stat]] or 0) * amount for stat, amount in stats.items()
                       if stat in mw.KEY and stat not in weighed)

        gear = score(stats, weapons, weights, weighed) + beside(stats)
        does = " and ".join(f"{part:.1f}" for part in (plain if isinstance(plain, tuple) else (plain,)))
        print(f"-- {name} at {level}: talents {player['talentsString']}, does {does}, {gains[unit]:.6f} of it a point of the unit;"
              f" rotation: {which} of " + ", ".join(f"{w} {better(d):.1f}" for w, d in plays.items()))
        print("   gear:", ", ".join(items[piece["id"]]["name"] for piece in player["equipment"]["items"] if piece))
        print("   weights  { " + ", ".join(f"{stat} = {weight:.2f}" for stat, weight in weights.items() if weight >= 0.02) + " }")
        print("   +-       { " + ", ".join(f"{weighed[stat][0]} = {errors[stat] / gains[unit]:.2f}" for stat in weighed) + " }")
        # Weights.lua keeps a stat's weight under the game's own name for the stat, a weapon's under ours.
        at_60 = {key: now[mw.KEY[stat] if stat < mw.PSEUDO else key] or 0 for stat, (key, _) in weighed.items()}
        print("   at 60    { " + ", ".join(f"{stat} = {weight:.2f}" for stat, weight in at_60.items() if weight) + " }")
        gear_now = mw.gear_score(stats, weapons, now)
        # A tank's worth is told by their health at any level, see LIFE in Weights.lua: what is
        # measured here stands for it.
        none_now = whole - gear_now if now.LIFE else now.BASE * grown(now.GROWTH, level)
        whole_now = gear_now + none_now
        print(f"   worth {whole:.0f} = gear {gear:.0f} + none {whole - gear:.0f};"
              f" the addon now: {whole_now:.0f}, of which none {none_now:.0f}")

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

        with ThreadPoolExecutor(mw.WORKERS) as pool:
            reals = list(pool.map(lambda swap: share(plain, value(swap[2])), swaps))
        lines, misses, shown, kept_swaps = [], {"level": [], "now": []}, [], []

        # What the addon is held to in tests/fixtures/verdicts.json: of the gear, what was measured.
        def measured_of(stats, weapons):
            return [{str(stat): round(amount, 2) for stat, amount in stats.items() if stat in weighed and stat in mw.KEY},
                    {str(slot): round(dps, 2) for slot, dps in weapons.items()}]
        for (slot, piece, changed), real in zip(swaps, reals):
            new_stats, new_weapons = mw.worn(changed, items, {}, {})
            # What was measured alone, as what is set beside it is: not what stamina and armor add
            # to a damage spec's score.
            by_level = (score(new_stats, new_weapons, weights, weighed) + beside(stats) - gear) / whole
            by_now = (mw.gear_score(new_stats, new_weapons, now) - beside(new_stats) + beside(stats) - gear_now) / whole_now
            misses["level"].append(abs(by_level - real))
            misses["now"].append(abs(by_now - real))
            shown.append((by_level, real))
            kept_swaps.append(measured_of(new_stats, new_weapons) + [round(real, 5)])
            lines.append(f"   {piece['name'][:38]:38} {real:+7.1%} {by_level:+7.1%} {by_now:+7.1%}")
        if "--swaps" in sys.argv:
            print(f"   {'in place of what is worn':38} {'real':>7} {'level':>7} {'now':>7}\n" + "\n".join(lines))
        miss = {which: sum(missed) / len(missed) for which, missed in misses.items()}
        named = [(by_level, real) for by_level, real in shown if abs(by_level) >= NAMED]
        wrong = sum(1 for by_level, real in named if by_level * real < 0)
        slope = sum(by_level * real for by_level, real in shown) / (sum(by_level ** 2 for by_level, _ in shown) or 1)
        print(f"   mean miss over {len(swaps)} changes: {miss['level']:.2%} of the character by the level's weights,"
              f" {miss['now']:.2%} by the ones now; {wrong} of the {len(named)} it would name go the other way;"
              f" real is {slope:.2f} of what is shown", flush=True)
        found[name] = {"talents": player["talentsString"], "does": better(plain), "rotation": which,
                       "weights": {key: round(weight, 3) for key, weight in weights.items()},
                       "errors": {weighed[stat][0]: round(errors[stat] / gains[unit], 3) for stat in weighed},
                       "wrong": wrong, "named": len(named), "slope": round(slope, 3),
                       "worth": round(whole, 1), "gear": round(gear, 1), "none": round(whole - gear, 1),
                       "none_now": round(none_now, 1), "miss": round(miss["level"], 5), "miss_now": round(miss["now"], 5),
                       "spec": [cls, tree, variant], "worn": measured_of(stats, weapons), "swaps": kept_swaps}
        # The stamina in `beside`, and its weight: level_weights.py writes the worth with no gear at
        # the weight Weights.lua has when it is run, see none_at_stamina_now there.
        if mw.STAMINA not in weighed:
            found[name].update(stamina=stats.get(mw.STAMINA, 0), stamina_weight=now[mw.KEY[mw.STAMINA]] or 0)
        kept.write_text(json.dumps(found, indent=1), encoding="utf-8")


if __name__ == "__main__":
    mw.cap_cpu()
    main(sys.argv[1], sys.argv[2], sys.argv[3], [name for name in sys.argv[4:] if not name.startswith("--")])
