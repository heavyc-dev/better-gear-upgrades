#!/usr/bin/env python3
"""Measure with the simulator what an effect that is no stat is worth: a chance on hit, a "Use:".

    python pipeline/effect_worth.py <simulator tree> <requests> [build ...]    # measures
    python pipeline/effect_worth.py --write <requests>                         # writes EFFECTS in Weights.lua

The addon scores a piece by its stats, and says nothing of one with an effect that is none: see
Effects.lua. The simulator plays many of those effects. For each piece of the addon's data that has
one, and each damage build that could wear it, in the situation measure_worth.py measures in:

    with    = the damage of the build with the piece on
    without = the damage with its slot empty and the piece's stats given to the character
    effect  = with / without - 1, the share of the build's damage the effect alone adds

and the effect is worth that share over the share a point of the spec's own stat adds: as many
points of it. An effect the simulator does not play changes nothing at all, which one block of fights
says. Any other is measured on three, on six where those find a tenth of a percent or more, and then
on more until it is sure to a fiftieth of a percent, or to a thirtieth of itself. It is kept where the
blocks agree it is there, three times further from nothing than they lie apart, and adds a seventh of
a percent or more. An effect the simulator does not
play, or does not use, measures as nothing and is not kept: the addon goes on saying nothing of it.

Not measured: weapons, whose effect cannot be told from their damage this way; tanks and healers;
and what an effect is worth below level 60, where it is taken to be worth the same points.

What is found is kept in <requests>/../effects.json, a build a key, and picked up from there when
the script is run again.
"""
import copy
import json
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import measure_worth as mw
import measure_levels as ml
from level_weights import MEANS, ORDER, SETS

BEGIN, END = "-- BEGIN EFFECTS: written by pipeline/effect_worth.py\n", "-- END EFFECTS\n"
WEAPON_TYPES = (13, 14)
# The heaviest armor each class wears at 60, and the game's number for the class.
CLASSES = {"WARRIOR": (4, 1), "PALADIN": (4, 2), "HUNTER": (3, 3), "ROGUE": (2, 4), "PRIEST": (1, 5), "SHAMAN": (3, 7),
           "MAGE": (1, 8), "WARLOCK": (1, 9), "DRUID": (2, 11)}
FIRST, KEPT, TIMES = 0.001, 0.0015, 3
NOTHING, SURE, SURE_SHARE = 0.000001, 0.0002, 1 / 30


def offered():
    """The items the addon's data has."""
    source = (mw.REPO / "Data.lua").read_text(encoding="utf-8")
    unreleased = set(map(int, re.search(r'ns\.unreleased = "([\d,]*)"', source).group(1).split(",")))
    return set(map(int, re.findall(r'[";](\d+):[A-Z]', source))) - unreleased


def pieces(items):
    has = offered()
    return sorted((item for item in items.values() if item["id"] in has and item.get("itemEffects")
                   and item.get("type") and item["type"] not in WEAPON_TYPES and "0" in item.get("scalingOptions", {})),
                  key=lambda item: item["id"])


def wears(cls, item):
    armor, number = CLASSES[cls]
    return (item.get("armorType") or 0) <= armor and (not item.get("classAllowlist") or number in item["classAllowlist"])


def measure(sim, requests, only):
    sim, requests = Path(sim), Path(requests)
    mw.count_pseudo_stats(sim)
    cli = mw.simulator(sim)
    items, _, _ = mw.database(sim)
    kept = requests.parent / "effects.json"
    found = json.loads(kept.read_text(encoding="utf-8")) if kept.exists() else {}
    for name, (cls, _, weighed, _) in mw.SPEC.items():
        if only and name not in only or not only and name in found:
            continue
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        gear = request["raid"]["parties"][0]["players"][0]["equipment"]["items"]
        on = {piece.get("id") for piece in gear}
        unit, (_, step) = next(iter(weighed.items()))
        point = (mw.dps(cli, request, {unit: step}) / mw.dps(cli, request) - 1) / step

        def shares(item, seed):
            slot = ml.SLOT_TYPES.index(item["type"])
            with_it, without = copy.deepcopy(request), copy.deepcopy(request)
            with_it["raid"]["parties"][0]["players"][0]["equipment"]["items"][slot] = {"id": item["id"]}
            without["raid"]["parties"][0]["players"][0]["equipment"]["items"][slot] = {}
            return mw.dps(cli, with_it, None, seed) / mw.dps(cli, without, ml.piece_stats(item), seed) - 1

        def effect(item):
            each = [shares(item, mw.SEEDS[0])]
            if abs(each[0]) < NOTHING:
                return None
            each += [shares(item, seed) for seed in mw.SEEDS[1:3]]
            if abs(mw.mean(each)) < FIRST:
                return None
            for seed in mw.SEEDS[3:]:
                each.append(shares(item, seed))
                if len(each) >= mw.FEWEST and mw.error_of(each) <= max(SURE, SURE_SHARE * abs(mw.mean(each))):
                    break
            return (item, mw.mean(each), mw.error_of(each))

        worn = [item for item in pieces(items) if wears(cls, item) and item["id"] not in on]
        with ThreadPoolExecutor(mw.WORKERS) as pool:
            measured = [one for one in pool.map(effect, worn) if one]
        found[name] = {"point": point, "tried": len(worn), "effects": {}}
        print(f"-- {name}: a point of its stat adds {point:.6f}; {len(worn)} pieces tried", flush=True)
        for item, mean, error in sorted(measured, key=lambda one: -one[1]):
            keep = mean >= KEPT and mean >= TIMES * error
            print(f"   {item['name'][:40]:40} {mean:+.2%} +- {error:.2%}  {mean / point:7.1f}{'' if keep else '   not kept'}", flush=True)
            if keep:
                found[name]["effects"][str(item["id"])] = [round(mean / point, 1), round(mean, 5), round(error, 5)]
        kept.write_text(json.dumps(found, indent=1), encoding="utf-8")


def write(requests):
    found = json.loads((Path(requests).parent / "effects.json").read_text(encoding="utf-8"))
    by_set = {SETS[name]: {int(item): worth[0] for item, worth in build["effects"].items()} for name, build in found.items()}
    for name, (one, other) in MEANS.items():
        if one in by_set and other in by_set:
            by_set[name] = {item: round((by_set[one][item] + by_set[other][item]) / 2, 1)
                            for item in by_set[one] if item in by_set[other]}
    lines = ["local EFFECTS = {\n"]
    for name in ORDER:
        if by_set.get(name):
            lines.append(f"    [{name}] = {{ " + ", ".join(f"[{item}] = {worth:g}" for item, worth in sorted(by_set[name].items())) + " },\n")
    lines.append("}\n")
    path = mw.REPO / "Weights.lua"
    source = path.read_text(encoding="utf-8")
    start, end = source.index(BEGIN) + len(BEGIN), source.index(END)
    path.write_text(source[:start] + "".join(lines) + source[end:], encoding="utf-8", newline="")
    print(f"{sum(len(effects) for effects in by_set.values())} effects for {len(by_set)} sets")


if __name__ == "__main__":
    if sys.argv[1] == "--write":
        write(sys.argv[2])
    else:
        mw.cap_cpu()
        measure(sys.argv[1], sys.argv[2], set(sys.argv[3:]))
