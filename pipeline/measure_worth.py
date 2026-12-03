#!/usr/bin/env python3
"""Measure with the wowsims/forever simulator what Weights.lua holds: weights, and worth with no gear.

Everything is measured in one situation, the one the addon's numbers are for:
the simulator's default build for the spec at level 60, with no buffs from
others and no consumables, against a boss, in fights of 45, 60 and 90 seconds,
the three averaged. Short fights because that is what most are: over three
minutes with nothing to restore mana a caster runs dry, and mana is then
worth more than anything, which is not how the game is played.

With --weights: for each build, the DPS a point of each stat adds over the DPS
a point of the spec's own stat adds. Hit is measured below what the build
wears, so that a build at its cap still has a weight for the points before it.
Intellect, spirit and mana regeneration are measured in a raid as well, the
build as the simulator has it, and theirs is the mean of the two. Not a
hunter's: alone it is out of mana inside a minute, and the mean makes too
little of that.

With --caps: the DPS each ten more hit and expertise rating adds, from none on
gear to 240, to see where they stop being worth what they were.

Otherwise: what the character is worth with no gear, for BASE.

    worth = DPS / (DPS one more point of the spec's own stat adds)
    base  = worth - the addon's score of that build's gear and enchants

With --healers: the weights of the healers, and their worth. A healer casting
without pause is out of mana well inside a fight, and one who never ran out
would have no use for mana, so neither run alone says what a stat is worth.
A healer is worth the mean of the two, over a fight of three minutes:

    unbound = the healing done with mana that never runs out
    bound   = the healing the mana there is pays for: the pool and what is
              regenerated while casting, times healing done per mana spent
    worth   = HALF of unbound + HALF of bound

and a weight is what a point adds to that worth, over what a point of healing
adds. Haste adds to the first half only, mana to the second only, healing and
crit to both. The simulator regenerates mana as the game does, less within
five seconds of a cast, so spirit counts for what it gives while casting.

The priests are the simulator's builds. It has no rotation for a Holy paladin,
and neither build nor gear for a Restoration shaman or druid: those three cast
a rotation written here, the last two in the priest healer's gear. The
simulator has no druid heals at all: --patch adds ours, sim/druid_heals.go,
written the way its priest's are. A healer it cannot run is skipped.

With --tanks: the weights of the tanks, and their worth. A tank is worth how
long they last and how much threat they make, half each:

    lasts  = health / damage taken a second, against the simulator's boss
    threat = threat a second
    value of a point = HALF the share it adds to the one + HALF to the other

so that a piece 2% better makes the tank last 4% longer, or make 4% more
threat, or 2% of each. Unbuffed, as everything is. A paladin's intellect and
mana regeneration are the mean of that and a raid, as a caster's are.

To run it, with Go and protoc on the path:

    git clone https://github.com/wowsims/forever && cd forever
    protoc -I=./proto --go_opt=Mgoogle/protobuf/descriptor.proto=google.golang.org/protobuf/types/descriptorpb \\
        --go_out=./sim/core ./proto/*.proto
    go build --tags=with_db -o bin/wowsimcli ./cmd/wowsimcli
    python path/to/measure_worth.py --patch .       # the test runner writes each default request out
    BGU_DUMP=/some/dir go test --tags=with_db ./sim/... -count=1
    python path/to/measure_worth.py --weights . /some/dir
    python path/to/measure_worth.py --caps . /some/dir
    python path/to/measure_worth.py --healers . /some/dir
    python path/to/measure_worth.py --tanks . /some/dir
    python path/to/measure_worth.py . /some/dir     # after Weights.lua has the weights

Needs `lupa` (pip install lupa), to score gear with Weights.lua itself.
"""
import copy
import json
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_data import STAT_KEY as KEY  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
ITERATIONS = 30000
FIGHTS = (45, 60, 90)  # seconds
STRENGTH, AGILITY, STAMINA, INTELLECT, HEALING, SPELL_DAMAGE, SPIRIT, ATTACK_POWER, RANGED_ATTACK_POWER = 0, 1, 2, 3, 4, 5, 13, 14, 15
HIT, CRIT, HASTE, EXPERTISE, MANA, MP5 = 17, 18, 19, 21, 30, 31
DEFENSE, BLOCK, BLOCK_VALUE, DODGE, PARRY, ARMOR = 22, 23, 24, 25, 26, 27
MAIN_HAND, OFF_HAND, RANGED = 14, 15, 16
# Weapon damage per second is one of the simulator's other stats: its numbers for those start here,
# and a request must give every one of them.
PSEUDO, PSEUDO_STATS = 100, 0


def count_pseudo_stats(sim):
    global PSEUDO_STATS
    proto = (sim / "proto" / "common.proto").read_text(encoding="utf-8")
    PSEUDO_STATS = len(re.findall(r"\bPseudoStat\w+ = \d+;", proto))

# What is weighed for each kind of spec: the simulator's number for the stat -> its name in
# Weights.lua and how much of it is added. The first is the stat the scores are counted in.
SCHOOLS = {6: ("ARCANE", 40), 7: ("FIRE", 40), 8: ("FROST", 40), 9: ("HOLY", 40), 10: ("NATURE", 40),
           11: ("SHADOW", 40), 12: ("PIERCE", 20)}
CASTER = {SPELL_DAMAGE: ("DMG", 40), **SCHOOLS, HIT: ("SHIT", 20), CRIT: ("SCRIT", 40), HASTE: ("HASTE", 40),
          INTELLECT: ("INT", 100), SPIRIT: ("SPI", 100), MP5: ("MP5", 60)}
MELEE = {ATTACK_POWER: ("AP", 60), STRENGTH: ("STR", 40), AGILITY: ("AGI", 40), HIT: ("HIT", 20), CRIT: ("CRIT", 40),
         HASTE: ("HASTE", 40), EXPERTISE: ("EXP", 20), PSEUDO + 0: ("MDPS", 5), PSEUDO + 1: ("ODPS", 5)}
HYBRID = {**MELEE, INTELLECT: ("INT", 100), SPELL_DAMAGE: ("DMG", 40), **SCHOOLS}
HUNTER = {AGILITY: ("AGI", 40), INTELLECT: ("INT", 100), RANGED_ATTACK_POWER: ("RAP", 60), ATTACK_POWER: ("AP", 60),
          HIT: ("HIT", 20), CRIT: ("CRIT", 40), HASTE: ("HASTE", 40), MP5: ("MP5", 60), PSEUDO + 2: ("RDPS", 5)}

# The simulator's build -> the addon's class and talent tree, what is weighed for it, and the
# variant of the tree it is, where Weights.lua tells a tree's builds apart by a talent.
SPEC = {
    "Arms": ("WARRIOR", 1, MELEE, None), "DpsWarrior": ("WARRIOR", 2, MELEE, None),
    "Fury2H": ("WARRIOR", 2, MELEE, "twohand"),
    "Retribution": ("PALADIN", 3, HYBRID, None),
    "HunterBM": ("HUNTER", 1, HUNTER, None), "HunterMM": ("HUNTER", 2, HUNTER, None),
    "HunterSV": ("HUNTER", 3, HUNTER, None),
    "RogueAssassination": ("ROGUE", 1, MELEE, None), "RogueCombat": ("ROGUE", 2, MELEE, None),
    "RogueSubtlety": ("ROGUE", 3, MELEE, None),
    "ShadowPriest": ("PRIEST", 3, CASTER, None), "Elemental": ("SHAMAN", 1, CASTER, None),
    "Enhancement": ("SHAMAN", 2, HYBRID, None),
    "Arcane": ("MAGE", 1, CASTER, None), "Fire": ("MAGE", 2, CASTER, None), "FFB": ("MAGE", 2, CASTER, "frostfire"),
    "Frost": ("MAGE", 3, CASTER, None),
    "Affliction": ("WARLOCK", 1, CASTER, None), "AfflictionWrack": ("WARLOCK", 1, CASTER, "wrack"),
    "DemonologyFireBrand": ("WARLOCK", 2, CASTER, "fire"), "DemonologyShadowBrand": ("WARLOCK", 2, CASTER, "shadow"),
    "Destruction": ("WARLOCK", 3, CASTER, None), "Balance": ("DRUID", 1, CASTER, None),
    "FeralCat": ("DRUID", 2, MELEE, None),
}
# Healers: a fight of three minutes, mana worth half the healing it would buy, and mana enough to
# never run out for the half of the measurement that is throughput.
HEALER = {HEALING: ("HEAL", 60), CRIT: ("SCRIT", 56), HASTE: ("HASTE", 50), INTELLECT: ("INT", 100),
          SPIRIT: ("SPI", 100), MP5: ("MP5", 40)}
HEALER_FIGHT, MANA_SHARE, BOTTOMLESS, HEALER_ITERATIONS = 180, 0.5, 1000000, 4000
FRIEND = {"type": "RandomFriendlyTarget"}


def cast(spell, rank):
    return {"castSpell": {"spellId": {"spellId": spell, "rank": rank}, "target": FRIEND}}


def when_ready(spell, rank):
    return {"action": {"condition": {"spellIsReady": {"spellId": {"spellId": spell, "rank": rank}}}, **cast(spell, rank)}}


def in_turn(*casts):
    return [{"action": {"sequence": {"name": "Heals", "actions": list(casts)}}},
            {"action": {"condition": {"sequenceIsComplete": {"sequenceName": "Heals"}},
                        "resetSequence": {"sequenceName": "Heals"}}}]


# The simulator's build -> the addon's class and tree, and what makes the request: for the priests
# the simulator's build file and the talents its tests give it; for the rest the class, talents, the
# simulator's name for the spec, where its gear is (the priest healer's if nowhere) and a rotation.
HEALERS = {
    "HealerDisc": ("PRIEST", 1, ("disc_testing", "005005031330011531-335020030301")),
    "HealerHoly": ("PRIEST", 2, ("holy_testing", "00500502103-33505003030121531")),
    # Holy Shock when it is ready, else two Flashes of Light and a Holy Light.
    "HealerPaladin": ("PALADIN", 1, ("ClassPaladin", "RaceHuman", "55320015022101251-503020005001", "holyPaladin",
                                     "paladin/holy/gear_sets/default.gear.json",
                                     [when_ready(25903, 4), *in_turn(cast(19943, 6), cast(19943, 6), cast(25292, 9))])),
    # Riptide when it is ready, else Chain Heal, Healing Wave, Chain Heal, Lesser Healing Wave.
    "HealerShaman": ("SHAMAN", 3, ("ClassShaman", "RaceTroll", "-205-5533003315513151", "restorationShaman", None,
                                   [when_ready(1239243, 3),
                                    *in_turn(cast(10623, 3), cast(25357, 10), cast(10623, 3), cast(10468, 6))])),
    # Rejuvenation, Regrowth and two Healing Touches.
    "HealerDruid": ("DRUID", 3, ("ClassDruid", "RaceTauren", "503--5553005153113051", "restorationDruid", None,
                                 in_turn(cast(25299, 11), cast(9858, 9), cast(25297, 11), cast(25297, 11)))),
}


def healer_request(sim, made):
    """A healer among nine others to heal, as the simulator's own test of its priest sets it up."""
    site = sim / "ui" / "specs"
    priest = site / "priest" / "healer"
    build = json.loads((priest / "builds" / "holy_testing.build.json").read_text(encoding="utf-8"))
    gear = json.loads((priest / "gear_sets" / "preraid.gear.json").read_text(encoding="utf-8"))
    if len(made) == 2:
        build = json.loads((priest / "builds" / f"{made[0]}.build.json").read_text(encoding="utf-8"))
        player = build["player"]
        player.update(talentsString=made[1], equipment=gear)
        for key in ("apiVersion", "consumables", "buffs"):
            player.pop(key, None)
    else:
        cls, race, talents, spec, worn_set, rotation = made
        if worn_set:
            gear = json.loads((site / worn_set).read_text(encoding="utf-8"))
        player = {"name": "Player", "class": cls, "race": race, "talentsString": talents, "equipment": gear,
                  spec: {"options": {"classOptions": {}}}, "rotation": {"type": "TypeAPL", "priorityList": rotation},
                  "reactionTimeMs": 100, "distanceFromTarget": 20}
    encounter = build["encounter"]
    encounter.pop("apiVersion", None)
    return {"raid": {"parties": [{"players": [player]}, {}], "targetDummies": 9}, "encounter": encounter}


def one_heal(cli, request, extra, seconds):
    """What a fight of that length comes to: healing done, and mana gained and spent."""
    request = copy.deepcopy(request)
    request["simOptions"] = {"iterations": HEALER_ITERATIONS, "randomSeed": 4242}
    request["encounter"]["duration"], request["encounter"]["durationVariation"] = seconds, 0
    stats = [0.0] * 40
    for stat, value in extra.items():
        stats[stat] = value
    request["raid"]["parties"][0]["players"][0]["bonusStats"] = {"stats": stats, "pseudoStats": [0.0] * PSEUDO_STATS}
    with tempfile.TemporaryDirectory() as tmp:
        infile, outfile = Path(tmp) / "in.json", Path(tmp) / "out.json"
        infile.write_text(json.dumps(request), encoding="utf-8")
        subprocess.run([str(cli), "sim", "--infile", str(infile), "--outfile", str(outfile)], check=True,
                       capture_output=True)
        player = json.loads(outfile.read_text(encoding="utf-8"))["raidMetrics"]["parties"][0]["players"][0]
    gained = spent = 0.0
    for resource in player.get("resources", ()):
        if resource["type"] == "ResourceTypeMana":
            amount = resource.get("gain", 0) / HEALER_ITERATIONS
            gained, spent = gained + max(amount, 0), spent - min(amount, 0)
    return {"healing": player["hps"]["avg"] * seconds, "gained": gained, "spent": spent}


def healer_mix(free, pool):
    """A healer's worth, in healing over the fight: the mean of what they heal with mana that never
    runs out and what the mana they have pays for."""
    bound = free["healing"] / free["spent"] * (pool + free["gained"])
    return (1 - MANA_SHARE) * free["healing"] + MANA_SHARE * bound


def mana_pool(cli, request, extra=None):
    """The mana the healer starts with. The simulator reports none: its log of a fight states it
    with the first that is spent."""
    request = copy.deepcopy(request)
    request["simOptions"] = {"iterations": 1, "randomSeed": 4242, "debug": True}
    stats = [0.0] * 40
    for stat, value in (extra or {}).items():
        stats[stat] = value
    request["raid"]["parties"][0]["players"][0]["bonusStats"] = {"stats": stats, "pseudoStats": [0.0] * PSEUDO_STATS}
    with tempfile.TemporaryDirectory() as tmp:
        infile, outfile = Path(tmp) / "in.json", Path(tmp) / "out.json"
        infile.write_text(json.dumps(request), encoding="utf-8")
        subprocess.run([str(cli), "sim", "--infile", str(infile), "--outfile", str(outfile)], check=True,
                       capture_output=True)
        logs = json.loads(outfile.read_text(encoding="utf-8"))["logs"]
    return float(re.search(r"mana from .*?\) of ([\d.]+) total", logs).group(1))


def healer_worth(cli, request):
    """What the healer is worth as they stand."""
    return healer_mix(one_heal(cli, request, {MANA: BOTTOMLESS}, HEALER_FIGHT), mana_pool(cli, request))


def healer_values(cli, request):
    """The value of a point of each stat a healer weighs, {key: healing over the fight}, and the
    value of the healer as they stand, in the same."""
    extras = [{}] + [{stat: step} for stat, (_, step) in HEALER.items()]
    with ThreadPoolExecutor(4) as pool:
        free = list(pool.map(lambda extra: one_heal(cli, request, {**extra, MANA: BOTTOMLESS}, HEALER_FIGHT), extras))
        pools = list(pool.map(lambda extra: mana_pool(cli, request, extra), extras))
    base = free[0]
    if not base["spent"] or not base["healing"]:
        return None, None
    whole = healer_mix(base, pools[0])
    values = {}
    for (stat, (key, step)), run, pool in zip(HEALER.items(), free[1:], pools[1:]):
        values[key] = (healer_mix(run, pool) - whole) / step
    return values, whole


def measure_healers(sim, requests):
    count_pseudo_stats(sim)
    from lupa import lua51

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, made) in HEALERS.items():
        if ONLY and name not in ONLY:
            continue
        request = healer_request(sim, made)
        try:
            values, whole = healer_values(cli, request)
        except subprocess.CalledProcessError:
            values = None
        if not values:
            print(f"-- {name}: the simulator has no heals for it", flush=True)
            continue
        unit = values["HEAL"]
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree))
        print(f"-- {name}: {cls} {tree}, worth {whole / unit:.0f}; its gear scores {gear:.0f} with Weights.lua as it is, "
              f"which leaves a base of {whole / unit - gear:.0f}", flush=True)
        print("{ " + ", ".join(f"{key} = {value / unit:.2f}" for key, value in values.items() if value / unit >= 0.02) + " }",
              flush=True)


# Tanks: lasting and threat, half each. The simulator's build -> the addon's class and tree.
TANK = {STAMINA: ("STA", 60), STRENGTH: ("STR", 60), AGILITY: ("AGI", 60), ATTACK_POWER: ("AP", 120), HIT: ("HIT", 30),
        CRIT: ("CRIT", 56), HASTE: ("HASTE", 50), EXPERTISE: ("EXP", 30), DEFENSE: ("DEF", 40), DODGE: ("DODGE", 48),
        PARRY: ("PARRY", 60), BLOCK: ("BLOCK", 40), BLOCK_VALUE: ("BV", 60), ARMOR: ("ARMOR", 600), PSEUDO + 0: ("MDPS", 8)}
BEAR = {stat: step for stat, step in TANK.items() if stat not in (PARRY, BLOCK, BLOCK_VALUE, PSEUDO + 0)}
# The simulator's build -> the addon's class and tree, what is weighed, and the variant of the tree.
TANKS = {"ProtectionWarrior": ("WARRIOR", 3, TANK, None),
         "Protection": ("PALADIN", 2, {**TANK, INTELLECT: ("INT", 100), SPELL_DAMAGE: ("DMG", 60), MP5: ("MP5", 40)}, None),
         # A bear neither parries nor blocks, and its paws do not strike with the weapon held.
         "FeralBear": ("DRUID", 2, BEAR, "bear")}
LASTING_SHARE, TANK_ITERATIONS = 0.5, 6000


def unbuffed(request):
    request = copy.deepcopy(request)
    raid = request["raid"]
    raid.pop("buffs", None)
    raid.pop("debuffs", None)
    for party in raid["parties"]:
        party.pop("buffs", None)
        for player in party.get("players", ()):
            player.pop("buffs", None)
            player.pop("consumables", None)
    return request


def one_tank(cli, request, extra=None):
    """How long the tank lasts unhealed, in seconds, and the threat they make a second."""
    request = copy.deepcopy(request)
    stats, pseudo = [0.0] * 40, [0.0] * PSEUDO_STATS
    for stat, value in (extra or {}).items():
        if stat >= PSEUDO:
            pseudo[stat - PSEUDO] = value
        else:
            stats[stat] = value
    request["raid"]["parties"][0]["players"][0]["bonusStats"] = {"stats": stats, "pseudoStats": pseudo}

    def run(options):
        request["simOptions"] = options
        with tempfile.TemporaryDirectory() as tmp:
            infile, outfile = Path(tmp) / "in.json", Path(tmp) / "out.json"
            infile.write_text(json.dumps(request), encoding="utf-8")
            subprocess.run([str(cli), "sim", "--infile", str(infile), "--outfile", str(outfile)], check=True,
                           capture_output=True)
            return json.loads(outfile.read_text(encoding="utf-8"))

    # The simulator reports no health: its log of one fight states it with the first that is lost.
    health = float(re.search(r"health from .*?\) of ([\d.]+) total", run({"iterations": 1, "randomSeed": 4242, "debug": True})["logs"]).group(1))
    player = run({"iterations": TANK_ITERATIONS, "randomSeed": 4242})["raidMetrics"]["parties"][0]["players"][0]
    return health / player["dtps"]["avg"], player["threat"]["avg"]


def tank_gain(before, after):
    """The share a change adds to a tank's worth."""
    return (LASTING_SHARE * (after[0] / before[0] - 1) + (1 - LASTING_SHARE) * (after[1] / before[1] - 1))


def measure_tanks(sim, requests):
    count_pseudo_stats(sim)
    from lupa import lua51

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, weighed, variant) in TANKS.items():
        if ONLY and name not in ONLY:
            continue
        raid = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        request = unbuffed(raid)
        on_gear, _ = worn(request, items, suffixes, enchants)

        def gains(request):
            plain = one_tank(cli, request)

            def gain(stat):
                step = weighed[stat][1]
                # Hit and expertise below what is worn, as for damage.
                if stat in (HIT, EXPERTISE) and on_gear.get(stat, 0) >= step:
                    return tank_gain(one_tank(cli, request, {stat: -step}), plain) / step
                return tank_gain(plain, one_tank(cli, request, {stat: step})) / step

            with ThreadPoolExecutor(4) as pool:
                return dict(zip(weighed, pool.map(gain, weighed))), plain

        found, plain = gains(request)
        unit = found[STAMINA]
        weights = {weighed[stat][0]: found[stat] / unit for stat in weighed}
        if INTELLECT in weighed:
            in_raid, _ = gains(raid)
            for stat in (INTELLECT, MP5):
                key = weighed[stat][0]
                weights[key] = (weights[key] + in_raid[stat] / in_raid[STAMINA]) / 2
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree, variant))
        print(f"-- {name}: {cls} {tree}, lasts {plain[0]:.1f} s, {plain[1]:.0f} threat a second; worth {1 / unit:.0f}; its gear "
              f"scores {gear:.0f} with Weights.lua as it is, which leaves a base of {1 / unit - gear:.0f}", flush=True)
        print("{ " + ", ".join(f"{key} = {weight:.2f}" for key, weight in weights.items() if weight >= 0.02) + " }", flush=True)


# The talents and gear of the simulator's site for each rogue tree. Its tests write out one rogue.
ROGUES = {
    "RogueAssassination": ("00530311231251031-32030302020103-001", "muti"),
    "RogueCombat": ("00530320201-3200132202012321551", "sinister"),
    "RogueSubtlety": ("00530301-320003-005233031321001151", "hemo"),
}


def builds(sim, requests, cli):
    """The requests the simulator's tests do not write out, each made from one they do with the gear,
    talents and rotation its site has for the build."""
    def load(name):
        return json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))

    def save(name, request):
        (requests / f"Test{name}-Average-Default.json").write_text(json.dumps(request), encoding="utf-8")

    site = sim / "ui" / "specs"
    request = load("DpsWarrior")
    player = request["raid"]["parties"][0]["players"][0]
    warrior = site / "warrior" / "dps"
    player["equipment"] = json.loads((warrior / "gear_sets" / "prebis_arms.gear.json").read_text(encoding="utf-8"))
    player["rotation"] = json.loads((warrior / "apls" / "arms.apl.json").read_text(encoding="utf-8"))
    player["talentsString"] = "30303213132215201-55050000002-2"
    player["dpsWarrior"]["options"]["classOptions"]["defaultStance"] = "WarriorStanceBattle"
    save("Arms", request)

    request = load("DpsWarrior")
    player = request["raid"]["parties"][0]["players"][0]
    player["equipment"] = json.loads((warrior / "gear_sets" / "prebis_fury_2h.gear.json").read_text(encoding="utf-8"))
    player["rotation"] = json.loads((warrior / "apls" / "fury_2h.apl.json").read_text(encoding="utf-8"))
    player["talentsString"] = "30303213032-050500350122110231"
    save("Fury2H", request)

    for name, (talents, gear) in ROGUES.items():
        request = load("Rogue")
        player = request["raid"]["parties"][0]["players"][0]
        player["talentsString"] = talents
        player["equipment"] = json.loads(
            (site / "rogue" / "dps" / "gear_sets" / f"{gear}.gear.json").read_text(encoding="utf-8"))
        save(name, request)

    for name, build in (("HunterBM", "bm"), ("HunterMM", "mm"), ("HunterSV", "sv")):
        parsed = subprocess.run([str(cli), "siml", "parse", "-json", str(site / "hunter" / "dps" / "builds" / f"{build}.siml")],
                                check=True, capture_output=True, text=True).stdout
        request = load("Hunter")
        request["raid"]["parties"][0]["players"][0].update(json.loads(parsed)["player"])
        save(name, request)


def patch(sim):
    """Make the simulator's test runner write out each spec's default request instead of running it."""
    path = sim / "sim" / "core" / "test_suite.go"
    druid_heals(sim)
    source = path.read_text(encoding="utf-8")
    if "BGU_DUMP" in source:
        return
    after = "\t\t\ttestName, csr, swr, rsr := generator.GetTest(i)\n"
    imported = '\t"google.golang.org/protobuf/encoding/prototext"\n'
    assert source.count(after) == 1 and source.count(imported) == 1, "the test runner has changed"
    source = source.replace(after, after + (
        '\t\t\tif dir := os.Getenv("BGU_DUMP"); dir != "" {\n'
        '\t\t\t\tif rsr != nil && strings.Contains(testName, "Average") {\n'
        '\t\t\t\t\tdata, _ := protojson.Marshal(rsr)\n'
        '\t\t\t\t\tos.WriteFile(dir+"/"+suiteName+"-"+testName+".json", data, 0644)\n'
        '\t\t\t\t}\n'
        '\t\t\t\t_, _ = csr, swr\n'
        '\t\t\t\tcontinue\n'
        '\t\t\t}\n'))
    source = source.replace(imported, '\t"google.golang.org/protobuf/encoding/protojson"\n' + imported)
    path.write_text(source, encoding="utf-8", newline="\n")


def druid_heals(sim):
    """Give the simulator our druid heals, and the talents that change them, which it leaves undone."""
    druid = sim / "sim" / "druid"
    if (druid / "heals.go").exists():
        return
    (druid / "heals.go").write_text((Path(__file__).resolve().parent / "sim" / "druid_heals.go").read_text(encoding="utf-8"),
                                    encoding="utf-8", newline="\n")
    path = druid / "restoration" / "restoration.go"
    source, after = path.read_text(encoding="utf-8"), "\tresto.Druid.RegisterCasterSpells()\n"
    assert source.count(after) == 1, "the Restoration druid has changed"
    path.write_text(source.replace(after, after + "\tresto.Druid.RegisterHealingSpells()\n"), encoding="utf-8", newline="\n")
    path = druid / "talents_restoration.go"
    source = path.read_text(encoding="utf-8")
    for talent in ("GiftOfNature", "TranquilSpirit", "ImprovedRejuvenation", "ImprovedRegrowth"):
        undone = f"() {{\n\tif druid.Talents.{talent} == 0 {{\n\t\treturn\n\t}}\n}}\n"
        assert source.count(undone) == 1, "the druid's talents have changed"
        source = source.replace(undone, f"() {{\n\tdruid.parseTalent(druid.Talents.{talent}, spellData.{talent})\n}}\n")
    path.write_text(source, encoding="utf-8", newline="\n")


def situations(request):
    """The request as the addon's numbers are for: no buffs, debuffs or consumables, in each length of fight."""
    request = copy.deepcopy(request)
    raid = request["raid"]
    raid.pop("buffs", None)
    raid.pop("debuffs", None)
    for party in raid["parties"]:
        party.pop("buffs", None)
        for player in party["players"]:
            player.pop("buffs", None)
            player.pop("consumables", None)
    out = []
    for seconds in FIGHTS:
        fight = copy.deepcopy(request)
        fight["encounter"]["duration"], fight["encounter"]["durationVariation"] = seconds, seconds / 12
        out.append(fight)
    return out


def one_dps(cli, request, extra):
    request = copy.deepcopy(request)
    request["simOptions"] = {"iterations": ITERATIONS, "randomSeed": 4242}
    stats, pseudo = [0.0] * 40, [0.0] * PSEUDO_STATS
    for stat, value in (extra or {}).items():
        if stat >= PSEUDO:
            pseudo[stat - PSEUDO] = value
        else:
            stats[stat] = value
    request["raid"]["parties"][0]["players"][0]["bonusStats"] = {"stats": stats, "pseudoStats": pseudo}
    with tempfile.TemporaryDirectory() as tmp:
        infile, outfile = Path(tmp) / "in.json", Path(tmp) / "out.json"
        infile.write_text(json.dumps(request), encoding="utf-8")
        subprocess.run([str(cli), "sim", "--infile", str(infile), "--outfile", str(outfile)], check=True,
                       capture_output=True)
        return json.loads(outfile.read_text(encoding="utf-8"))["raidMetrics"]["dps"]["avg"]


def dps(cli, request, extra=None):
    """DPS in the addon's situation: the mean over its lengths of fight."""
    with ThreadPoolExecutor(len(FIGHTS)) as pool:
        return sum(pool.map(lambda fight: one_dps(cli, fight, extra), situations(request))) / len(FIGHTS)


def raid_gain(cli, request, unit, unit_step, stat, step):
    """What a point of a stat is worth in a raid, the build as the simulator has it, in points of the unit."""
    plain = one_dps(cli, request, None)
    return ((one_dps(cli, request, {stat: step}) - plain) / step) / ((one_dps(cli, request, {unit: unit_step}) - plain) / unit_step)


def worn(request, items, suffixes, enchants):
    """What the build's gear and enchants carry, {the simulator's number for a stat: how much}, and
    the damage per second of the weapon in each hand, {slot: dps}."""
    stats, weapons = {}, {}
    for slot, piece in enumerate(request["raid"]["parties"][0]["players"][0]["equipment"]["items"]):
        item = items.get(piece.get("id"))
        if not item:
            continue
        option = item.get("scalingOptions", {}).get("0", {})
        for stat, value in option.get("stats", {}).items():
            stats[int(stat)] = stats.get(int(stat), 0) + value
        for stat, share in enumerate(suffixes.get(piece.get("randomSuffix"), {}).get("stats", ())):
            if share:
                stats[stat] = stats.get(stat, 0) + int(share * option.get("randPropPoints", 0) / 10000)
        for stat, value in enumerate(enchants.get(piece.get("enchant"), {}).get("stats", ())):
            if value:
                stats[stat] = stats.get(stat, 0) + value
        if item.get("weaponSpeed") and option.get("weaponDamageMax"):
            weapons[slot] = (option["weaponDamageMin"] + option["weaponDamageMax"]) / 2 / item["weaponSpeed"]
    return stats, weapons


def database(sim):
    db = json.loads((sim / "assets" / "database" / "db.json").read_text(encoding="utf-8"))
    return ({item["id"]: item for item in db["items"]}, {suffix["id"]: suffix for suffix in db["randomSuffixes"]},
            {enchant["effectId"]: enchant for enchant in db["enchants"]})


def measure_weights(sim, requests):
    count_pseudo_stats(sim)
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    builds(sim, requests, cli)
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, weighed, variant) in SPEC.items():
        if ONLY and name not in ONLY:
            continue
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        on_gear, _ = worn(request, items, suffixes, enchants)
        plain = dps(cli, request)

        def gain(stat):
            step = weighed[stat][1]
            # Hit below what is worn, see the top of the file; everything else above it.
            if stat == HIT and on_gear.get(HIT, 0) >= step:
                return (plain - dps(cli, request, {stat: -step})) / step
            return (dps(cli, request, {stat: step}) - plain) / step

        with ThreadPoolExecutor(4) as pool:
            gains = dict(zip(weighed, pool.map(gain, weighed)))
        first = next(iter(weighed))
        unit = gains[first]
        weights = {weighed[stat][0]: gains[stat] / unit for stat in weighed}
        for stat in (INTELLECT, SPIRIT, MP5):
            if stat in weighed and weighed is not HUNTER:
                in_raid = raid_gain(cli, request, first, weighed[first][1], stat, weighed[stat][1])
                weights[weighed[stat][0]] = (weights[weighed[stat][0]] + in_raid) / 2
        print(f"-- {name}: {cls} {tree} {variant or ''}, {plain:.0f} dps, {unit:.3f} a point", flush=True)
        # A stat that costs damage has no weight rather than one below nothing.
        print("{ " + ", ".join(f"{stat} = {weight:.2f}" for stat, weight in weights.items() if weight >= 0.02) + " }",
              flush=True)


def measure_caps(sim, requests):
    count_pseudo_stats(sim)
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    builds(sim, requests, cli)
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, weighed, variant) in SPEC.items():
        if ONLY and name not in ONLY:
            continue
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        on_gear, _ = worn(request, items, suffixes, enchants)
        for stat in (HIT, EXPERTISE):
            if stat not in weighed:
                continue
            have = int(on_gear.get(stat, 0))
            at = list(range(0, 241, 10))
            with ThreadPoolExecutor(2) as pool:
                found = list(pool.map(lambda rating: dps(cli, request, {stat: rating - have}), at))
            print(f"{name:22} {weighed[stat][0]:5} {have:3} on gear; DPS a point from 0, by tens: "
                  + " ".join(f"{(found[i + 1] - found[i]) / 10:.2f}" for i in range(len(at) - 1)), flush=True)


def gear_score(carried, weapons, weights):
    """The addon's score of what the build wears."""
    by_key = {}
    for stat, value in carried.items():
        if stat in KEY:
            by_key[KEY[stat]] = by_key.get(KEY[stat], 0) + value
    # A hunter's attack power is weighed as the ranged attack power it comes with: once.
    if weights[KEY[RANGED_ATTACK_POWER]]:
        by_key.pop(KEY[ATTACK_POWER], None)
    total = sum((weights[key] or 0) * value for key, value in by_key.items())
    for slot, hand in ((MAIN_HAND, "MDPS"), (OFF_HAND, "ODPS"), (RANGED, "RDPS")):
        total += (weights[hand] or 0) * weapons.get(slot, 0)
    # Hit and expertise, which are worth less past a point: see CAPS in Weights.lua.
    for cap in weights.CAPS.values():
        amount, start = sum(by_key.get(key, 0) for key in cap["keys"].values()), 0
        for stretch in cap["stretches"].values():
            total += max(0, min(amount, stretch[1]) - start) * cap["weight"] * stretch[2]
            start = stretch[1]
    return total


def measure(sim, requests):
    count_pseudo_stats(sim)
    from lupa import lua51

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)
    items, suffixes, enchants = database(sim)
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    builds(sim, requests, cli)

    print(f"{'build':22} {'class':8} tree   gear   worth   base")
    for name, (cls, tree, weighed, variant) in SPEC.items():
        if ONLY and name not in ONLY:
            continue
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        unit = next(iter(weighed))
        step = weighed[unit][1]
        plain = dps(cli, request)
        worth = plain * step / (dps(cli, request, {unit: step}) - plain)
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree, variant))
        print(f"{name:22} {cls:8} {tree}    {gear:6.0f}  {worth:6.0f}  {worth - gear:6.0f}", flush=True)


# Builds named after the two directories are the only ones measured.
ONLY = set()

if __name__ == "__main__":
    modes = {"--weights": measure_weights, "--caps": measure_caps, "--healers": measure_healers, "--tanks": measure_tanks}
    if len(sys.argv) == 3 and sys.argv[1] == "--patch":
        patch(Path(sys.argv[2]))
    elif len(sys.argv) >= 4 and sys.argv[1] in modes:
        ONLY = set(sys.argv[4:])
        modes[sys.argv[1]](Path(sys.argv[2]), Path(sys.argv[3]))
    elif len(sys.argv) >= 3 and not sys.argv[1].startswith("--"):
        ONLY = set(sys.argv[3:])
        measure(Path(sys.argv[1]), Path(sys.argv[2]))
    else:
        sys.exit(__doc__)
