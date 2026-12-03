#!/usr/bin/env python3
"""Measure with the simulator what Weights.lua cannot take from its published weights.

With --weights: the stat weights of the mage and warlock builds, which it
publishes none for, as the DPS a point of each stat adds to the build as it
stands over the DPS a point of spell damage adds.

Otherwise: what a character is worth with no gear, for BASE.

A gain shown as a percent is the gain over everything the character is worth:
the score of its gear, and what it is worth with nothing on. The second part
is measured here with the wowsims/forever simulator. For each of its default
builds:

    worth = DPS / (DPS one more point of the spec's own stat adds)
    base  = worth - the addon's score of that build's gear

The DPS is taken with no buffs and no consumables, at the simulator's 20,000
iterations; "raid" is the build as it stands, for comparison.

To run it, with Go and protoc on the path:

    git clone https://github.com/wowsims/forever && cd forever
    protoc -I=./proto --go_opt=Mgoogle/protobuf/descriptor.proto=google.golang.org/protobuf/types/descriptorpb \\
        --go_out=./sim/core ./proto/*.proto
    go build --tags=with_db -o bin/wowsimcli ./cmd/wowsimcli
    python path/to/measure_worth.py --patch .       # the test runner writes each default request out
    BGU_DUMP=/some/dir go test --tags=with_db ./sim/... -count=1
    python path/to/measure_worth.py . /some/dir
    python path/to/measure_worth.py --weights . /some/dir

Needs `lupa` (pip install lupa), to score gear with Weights.lua itself.
"""
import copy
import json
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ITERATIONS = 20000
STEP = 40  # points of the stat added to see what a point is worth
AGILITY, SPELL_DAMAGE, ATTACK_POWER = 1, 5, 14
MAIN_HAND, OFF_HAND, RANGED = 14, 15, 16

# The simulator's build -> the addon's class and talent tree, and the stat its scores are counted in.
SPEC = {
    "Arms": ("WARRIOR", 1, ATTACK_POWER),
    "Affliction": ("WARLOCK", 1, SPELL_DAMAGE), "AfflictionWrack": ("WARLOCK", 1, SPELL_DAMAGE),
    "DemonologyFireBrand": ("WARLOCK", 2, SPELL_DAMAGE), "DemonologyShadowBrand": ("WARLOCK", 2, SPELL_DAMAGE),
    "Destruction": ("WARLOCK", 3, SPELL_DAMAGE), "Arcane": ("MAGE", 1, SPELL_DAMAGE), "Fire": ("MAGE", 2, SPELL_DAMAGE),
    "Frost": ("MAGE", 3, SPELL_DAMAGE), "Balance": ("DRUID", 1, SPELL_DAMAGE), "FeralCat": ("DRUID", 2, ATTACK_POWER),
    "DpsWarrior": ("WARRIOR", 2, ATTACK_POWER), "Elemental": ("SHAMAN", 1, SPELL_DAMAGE),
    "Enhancement": ("SHAMAN", 2, ATTACK_POWER), "Hunter": ("HUNTER", 2, AGILITY),
    "Retribution": ("PALADIN", 3, ATTACK_POWER), "Rogue": ("ROGUE", 2, ATTACK_POWER),
    "ShadowPriest": ("PRIEST", 3, SPELL_DAMAGE),
}
# The simulator's number for a stat -> the name the addon weighs it under.
KEY = {
    0: "ITEM_MOD_STRENGTH_SHORT", 1: "ITEM_MOD_AGILITY_SHORT", 2: "ITEM_MOD_STAMINA_SHORT",
    3: "ITEM_MOD_INTELLECT_SHORT", 4: "ITEM_MOD_SPELL_HEALING_DONE_SHORT", 5: "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT",
    6: "SCHOOL_ARCANE", 7: "SCHOOL_FIRE", 8: "SCHOOL_FROST", 9: "SCHOOL_HOLY", 10: "SCHOOL_NATURE",
    11: "SCHOOL_SHADOW", 12: "SPELL_PIERCING", 13: "ITEM_MOD_SPIRIT_SHORT", 14: "ITEM_MOD_ATTACK_POWER_SHORT",
    15: "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", 16: "ITEM_MOD_ATTACK_POWER_SHORT", 17: "ITEM_MOD_HIT_RATING_SHORT",
    18: "ITEM_MOD_CRIT_RATING_SHORT", 19: "ITEM_MOD_HASTE_RATING_SHORT", 21: "ITEM_MOD_EXPERTISE_RATING_SHORT",
    22: "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", 23: "ITEM_MOD_BLOCK_RATING_SHORT", 24: "ITEM_MOD_BLOCK_VALUE_SHORT",
    25: "ITEM_MOD_DODGE_RATING_SHORT", 26: "ITEM_MOD_PARRY_RATING_SHORT", 27: "RESISTANCE0_NAME",
    31: "ITEM_MOD_MANA_REGENERATION_SHORT",
}


# For --weights: the simulator's number for a stat -> its name in Weights.lua, and how much is added.
CASTER = {5: ("DMG", 40), 6: ("ARCANE", 40), 7: ("FIRE", 40), 8: ("FROST", 40), 11: ("SHADOW", 40),
          12: ("PIERCE", 20), 17: ("SHIT", 20), 18: ("SCRIT", 40), 19: ("HASTE", 40), 3: ("INT", 100),
          13: ("SPI", 100), 31: ("MP5", 60)}
UNPUBLISHED = ("Arcane", "Fire", "Frost", "Affliction", "AfflictionWrack", "DemonologyFireBrand",
               "DemonologyShadowBrand", "Destruction")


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


def measure_weights(sim, requests):
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    for name in UNPUBLISHED:
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        plain = dps(cli, request)
        gains = {stat: (dps(cli, request, {stat: step}) - plain) / step for stat, (_, step) in CASTER.items()}
        print(f"{name:22} " + "  ".join(f"{CASTER[stat][0]} {gain / gains[SPELL_DAMAGE]:.2f}"
                                         for stat, gain in gains.items()))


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


def dps(cli, request, extra=None):
    request = copy.deepcopy(request)
    request["simOptions"] = {"iterations": ITERATIONS, "randomSeed": 4242}
    if extra:
        stats = [0.0] * 40
        for stat, value in extra.items():
            stats[stat] = value
        request["raid"]["parties"][0]["players"][0]["bonusStats"] = {"stats": stats}
    with tempfile.TemporaryDirectory() as tmp:
        infile, outfile = Path(tmp) / "in.json", Path(tmp) / "out.json"
        infile.write_text(json.dumps(request), encoding="utf-8")
        subprocess.run([str(cli), "sim", "--infile", str(infile), "--outfile", str(outfile)], check=True,
                       capture_output=True)
        return json.loads(outfile.read_text(encoding="utf-8"))["raidMetrics"]["dps"]["avg"]


def solo(request):
    """The request with no buffs, debuffs or consumables."""
    request = copy.deepcopy(request)
    raid = request["raid"]
    raid.pop("buffs", None)
    raid.pop("debuffs", None)
    for party in raid["parties"]:
        party.pop("buffs", None)
        for player in party["players"]:
            player.pop("buffs", None)
            player.pop("consumables", None)
    return request


def gear_score(request, weights, items, suffixes):
    """The addon's score of what the build wears: items alone, as the addon counts no enchants."""
    total, worn_stats = 0.0, {}
    for slot, worn in enumerate(request["raid"]["parties"][0]["players"][0]["equipment"]["items"]):
        item = items.get(worn.get("id"))
        if not item:
            continue
        option = item.get("scalingOptions", {}).get("0", {})
        stats = {int(stat): value for stat, value in option.get("stats", {}).items()}
        for stat, share in enumerate(suffixes.get(worn.get("randomSuffix"), {}).get("stats", ())):
            if share:
                stats[stat] = stats.get(stat, 0) + int(share * option.get("randPropPoints", 0) / 10000)
        total += sum((weights[KEY[stat]] or 0) * value for stat, value in stats.items() if stat in KEY)
        for stat, value in stats.items():
            if stat in KEY:
                worn_stats[KEY[stat]] = worn_stats.get(KEY[stat], 0) + value
        hand = {MAIN_HAND: "MDPS", OFF_HAND: "ODPS", RANGED: "RDPS"}.get(slot)
        if hand and item.get("weaponSpeed") and option.get("weaponDamageMax"):
            total += (weights[hand] or 0) * (option["weaponDamageMin"] + option["weaponDamageMax"]) / 2 / item["weaponSpeed"]
    # Hit and expertise, which are worth less past a point: see CAPS in Weights.lua.
    for cap in weights.CAPS.values():
        amount, start = sum(worn_stats.get(key, 0) for key in cap["keys"].values()), 0
        for stretch in cap["stretches"].values():
            total += max(0, min(amount, stretch[1]) - start) * cap["weight"] * stretch[2]
            start = stretch[1]
    return total


def measure(sim, requests):
    from lupa import lua51

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)
    db = json.loads((sim / "assets" / "database" / "db.json").read_text(encoding="utf-8"))
    items = {item["id"]: item for item in db["items"]}
    suffixes = {suffix["id"]: suffix for suffix in db["randomSuffixes"]}
    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    arms(sim, requests)

    print(f"{'build':22} {'class':8} tree  gear   worth solo / raid   base solo / raid")
    for name, (cls, tree, unit) in SPEC.items():
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        worth = []
        for build in (solo(request), request):
            plain = dps(cli, build)
            worth.append(plain * STEP / (dps(cli, build, {unit: STEP}) - plain))
        gear = gear_score(request, ns.WeightsFor(cls, tree), items, suffixes)
        print(f"{name:22} {cls:8} {tree}   {gear:6.0f}   {worth[0]:6.0f} / {worth[1]:6.0f}    "
              f"{worth[0] - gear:6.0f} / {worth[1] - gear:6.0f}")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--patch":
        patch(Path(sys.argv[2]))
    elif len(sys.argv) == 4 and sys.argv[1] == "--weights":
        measure_weights(Path(sys.argv[2]), Path(sys.argv[3]))
    elif len(sys.argv) == 3:
        measure(Path(sys.argv[1]), Path(sys.argv[2]))
    else:
        sys.exit(__doc__)
