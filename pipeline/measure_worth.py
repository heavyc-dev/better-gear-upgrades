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

Otherwise: what the character is worth with no gear, for BASE.

    worth = DPS / (DPS one more point of the spec's own stat adds)
    base  = worth - the addon's score of that build's gear and enchants

To run it, with Go and protoc on the path:

    git clone https://github.com/wowsims/forever && cd forever
    protoc -I=./proto --go_opt=Mgoogle/protobuf/descriptor.proto=google.golang.org/protobuf/types/descriptorpb \\
        --go_out=./sim/core ./proto/*.proto
    go build --tags=with_db -o bin/wowsimcli ./cmd/wowsimcli
    python path/to/measure_worth.py --patch .       # the test runner writes each default request out
    BGU_DUMP=/some/dir go test --tags=with_db ./sim/... -count=1
    python path/to/measure_worth.py --weights . /some/dir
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
STRENGTH, AGILITY, INTELLECT, SPELL_DAMAGE, SPIRIT, ATTACK_POWER, RANGED_ATTACK_POWER = 0, 1, 3, 5, 13, 14, 15
HIT, CRIT, HASTE, EXPERTISE, MP5 = 17, 18, 19, 21, 31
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

# The simulator's build -> the addon's class and talent tree, and what is weighed for it.
SPEC = {
    "Arms": ("WARRIOR", 1, MELEE), "DpsWarrior": ("WARRIOR", 2, MELEE),
    "Retribution": ("PALADIN", 3, HYBRID), "Hunter": ("HUNTER", 2, HUNTER), "Rogue": ("ROGUE", 3, MELEE),
    "ShadowPriest": ("PRIEST", 3, CASTER), "Elemental": ("SHAMAN", 1, CASTER), "Enhancement": ("SHAMAN", 2, HYBRID),
    "Arcane": ("MAGE", 1, CASTER), "Fire": ("MAGE", 2, CASTER), "Frost": ("MAGE", 3, CASTER),
    "Affliction": ("WARLOCK", 1, CASTER), "AfflictionWrack": ("WARLOCK", 1, CASTER),
    "DemonologyFireBrand": ("WARLOCK", 2, CASTER), "DemonologyShadowBrand": ("WARLOCK", 2, CASTER),
    "Destruction": ("WARLOCK", 3, CASTER), "Balance": ("DRUID", 1, CASTER), "FeralCat": ("DRUID", 2, MELEE),
}


def arms(sim, requests):
    """An Arms request, which the simulator's tests do not write out: the Fury one with the Arms gear,
    talents and rotation of its site."""
    request = json.loads((requests / "TestDpsWarrior-Average-Default.json").read_text(encoding="utf-8"))
    player = request["raid"]["parties"][0]["players"][0]
    site = sim / "ui" / "specs" / "warrior" / "dps"
    player["equipment"] = json.loads((site / "gear_sets" / "prebis_arms.gear.json").read_text(encoding="utf-8"))
    player["rotation"] = json.loads((site / "apls" / "arms.apl.json").read_text(encoding="utf-8"))
    player["talentsString"] = "30303213132215201-55050000002-2"
    player["dpsWarrior"]["options"]["classOptions"]["defaultStance"] = "WarriorStanceBattle"
    (requests / "TestArms-Average-Default.json").write_text(json.dumps(request), encoding="utf-8")


def patch(sim):
    """Make the simulator's test runner write out each spec's default request instead of running it."""
    path = sim / "sim" / "core" / "test_suite.go"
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
    arms(sim, requests)
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, weighed) in SPEC.items():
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
        unit = gains[next(iter(weighed))]
        weights = {weighed[stat][0]: gains[stat] / unit for stat in weighed}
        print(f"-- {name}: {cls} {tree}, {plain:.0f} dps, {unit:.3f} a point", flush=True)
        print("{ " + ", ".join(f"{stat} = {weight:.2f}" for stat, weight in weights.items()
                               if abs(weight) >= 0.02) + " }", flush=True)


def gear_score(carried, weapons, weights):
    """The addon's score of what the build wears."""
    by_key = {}
    for stat, value in carried.items():
        if stat in KEY:
            by_key[KEY[stat]] = by_key.get(KEY[stat], 0) + value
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
    arms(sim, requests)

    print(f"{'build':22} {'class':8} tree   gear   worth   base")
    for name, (cls, tree, weighed) in SPEC.items():
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        unit = next(iter(weighed))
        step = weighed[unit][1]
        plain = dps(cli, request)
        worth = plain * step / (dps(cli, request, {unit: step}) - plain)
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree))
        print(f"{name:22} {cls:8} {tree}    {gear:6.0f}  {worth:6.0f}  {worth - gear:6.0f}", flush=True)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--patch":
        patch(Path(sys.argv[2]))
    elif len(sys.argv) == 4 and sys.argv[1] == "--weights":
        measure_weights(Path(sys.argv[2]), Path(sys.argv[3]))
    elif len(sys.argv) == 3:
        measure(Path(sys.argv[1]), Path(sys.argv[2]))
    else:
        sys.exit(__doc__)
