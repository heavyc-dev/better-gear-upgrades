#!/usr/bin/env python3
"""Measure with the wowsims/forever simulator what Weights.lua holds: weights, and worth with no gear.

Everything is measured in one situation, the one the addon's numbers are for:
the simulator's default build for the spec at level 60, with no buffs from
others and no consumables, against a boss, in fights of three to five minutes.
A fight is as long as the level makes it, see `fight`: twenty seconds to level
20 and four minutes at 60, a quarter either way.

A fight that long outlasts a caster's mana, and one who never ran out would have
no use for mana, so neither run alone says what a stat is worth. Whoever has
mana is worth the mean of the two, as a healer is below:

    bound   = the DPS of the fight as it is, mana running out when it does
    unbound = the DPS with mana that never runs out
    worth   = HALF of bound + HALF of unbound

In a short fight the two are the same number, which is what makes this one rule
for every level. Mana that never runs out is mana regeneration without end and
not a pool without end: an Arcane mage's damage grows with the pool.

How much a point of a stat adds is the slope of a line through the worth at
none, half a step, a step and a step and a half more of it: one difference
alone jumps where a step happens to fit one more cast into the fight.

The fights are played in blocks, each on a seed of its own, and every slope is
measured within a block: with the stat and without, on the same dice. The dice
are the simulator's labelled ones, a stream for each kind of roll, as its own
stat weights use. On one stream for everything the two fights part at the first
roll one has and the other has not, and what is left is mostly luck. A stat is
measured on six blocks and then on more, until how far its blocks lie apart
puts its weight within TOLERANCE: that is the error printed beside it.

One program plays all the fights, pipeline/sim/serve.go, and what each came to
is kept beside it in results.sqlite: the same fight is never played twice, and
a run that was stopped goes on where it was. A rebuilt simulator starts anew.

With --weights: for each build, the share of its worth a point of each stat
adds over the share a point of the spec's own stat adds, and what the build is
worth with no gear, for BASE. Hit is measured below what the build wears, so
that a build at its cap still has a weight for the points before it.

    worth = 1 / the share of its DPS one more point of the spec's own stat adds
    base  = worth - the addon's score of that build's gear and enchants

With --caps: the DPS each ten more hit and expertise rating adds, from none on
gear to 240, to see where they stop being worth what they were.

Otherwise: the worth and base alone, by Weights.lua as it is.

With --healers: the weights of the healers, and their worth. A healer casting
without pause is out of mana well inside a fight, so over a fight of three
minutes:

    unbound = the healing done with mana that never runs out
    bound   = the healing the mana there is pays for: the pool and what is
              regenerated while casting, times healing done per mana spent
    worth   = HALF of unbound + HALF of bound

and a weight is what a point adds to that worth, over what a point of healing
adds. Haste adds to the first half only, mana to the second only, healing and
crit to both. The simulator regenerates mana as the game does, less within
five seconds of a cast, so spirit counts for what it gives while casting.
Those the healer heals take no damage: healing past full health counts, which
is kind to crit.

With --sensitivity: the healers' weights with mana as 0.3, 0.5 and 0.7 of the
worth and in fights of two, three and five minutes, to see which weights are
the simulator's and which are what was assumed.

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
threat, or 2% of each. Unbuffed, as everything is, and with mana as above.

To run it, with Go and protoc on the path:

    git clone https://github.com/wowsims/forever && cd forever
    protoc -I=./proto --go_opt=Mgoogle/protobuf/descriptor.proto=google.golang.org/protobuf/types/descriptorpb \\
        --go_out=./sim/core ./proto/*.proto
    python path/to/measure_worth.py --patch .       # the test runner writes each default request out,
                                                    # and the program that plays the fights is added
    go build --tags=with_db -o bin/ ./cmd/wowsimcli ./cmd/bguserve
    BGU_DUMP=/some/dir go test --tags=with_db ./sim/... -count=1
    python path/to/measure_worth.py --weights . /some/dir
    python path/to/measure_worth.py --caps . /some/dir
    python path/to/measure_worth.py --healers . /some/dir
    python path/to/measure_worth.py --tanks . /some/dir
    python path/to/measure_worth.py --sensitivity . /some/dir
    python path/to/measure_worth.py . /some/dir     # after Weights.lua has the weights

Needs `lupa` (pip install lupa), to score gear with Weights.lua itself.
"""
import atexit
import copy
import ctypes
import hashlib
import json
import os
import re
import sqlite3
import subprocess
import sys
import threading
from concurrent.futures import Future, ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_data import STAT_KEY as KEY, stats_of  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
# The level measured: measure_levels.py sets another.
LEVEL = 60
# A block of fights is played on each of these, and on as many more as a stat needs, MOST at the
# most. The simulator seeds a fight with the seed plus the fight's number, so two seeds nearer than
# the fights of a block would share most of them.
FEWEST, AT_A_TIME, MOST = 6, 3, 72
SEEDS = tuple(4242 + 1000000 * block for block in range(MOST))
# How sure a weight has to be: to this, or to this share of itself where it is more than 1.
TOLERANCE = 0.015
# What is left of a change of nothing by the rounding of the sums.
NOTHING = 1e-10
# The shares of a stat's step the worth is measured at, beside none of it.
POINTS = (0.5, 1, 1.5)
# The measurements waiting on the simulator at once: see cap_cpu.
WORKERS = 12
# The share of the machine's processors a measurement may keep busy, BGU_CPU_SHARE to set another:
# see cap_cpu.
CPU_SHARE = 0.25
# The memory a measurement and the simulators it starts may hold between them, in GB, BGU_MEMORY_GB
# to set another: see cap_memory. A measurement holds under a GB.
MEMORY_GB = 2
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
HEALER_FIGHT, MANA_SHARE, BOTTOMLESS, HEALER_ITERATIONS = 180, 0.5, 1000000, 400
# Mana that never runs out, for whoever is not a healer: see the top of the file.
FREE = {MP5: 100000}
MANALESS = ("ClassWarrior", "ClassRogue")
FRIEND = {"type": "RandomFriendlyTarget"}


class SimulatorError(Exception):
    """What the simulator said of a request it could not play."""


class Simulator:
    """The program that plays the fights, kept running, and what it has played: see sim/serve.go."""

    def __init__(self, path):
        self.path = Path(path)
        self.build = hashlib.sha256(self.path.read_bytes()).hexdigest()[:16]
        # Two locks: the simulator may take no more requests until its answers are read, and
        # `listen` needs the first to read them, so nothing is written while it is held.
        self.lock, self.writing = threading.Lock(), threading.Lock()
        self.waiting, self.asked, self.program = {}, 0, None
        self.kept = sqlite3.connect(self.path.with_name("results.sqlite"), check_same_thread=False, isolation_level=None)
        self.kept.execute("PRAGMA journal_mode = WAL")
        self.kept.execute("PRAGMA synchronous = OFF")
        self.kept.execute("CREATE TABLE IF NOT EXISTS results (key TEXT PRIMARY KEY, result TEXT)")
        self.playing = {}

    def start(self):
        self.program = subprocess.Popen([str(self.path)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, text=True, encoding="utf-8")
        atexit.register(self.program.kill)
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        for line in self.program.stdout:
            result = json.loads(line)
            with self.lock:
                key, future = self.waiting.pop(result.pop("id"))
                if "error" not in result:
                    self.kept.execute("INSERT OR REPLACE INTO results VALUES (?, ?)", (key, json.dumps(result)))
                self.playing.pop(key)
            if "error" in result:
                future.set_exception(SimulatorError(result["error"]))
            else:
                future.set_result(result)
        with self.lock:
            left, self.waiting = list(self.waiting.values()), {}
        for _, future in left:
            future.set_exception(SimulatorError(f"{self.path.name} stopped"))

    def play(self, request):
        """What the fights of a request came to: dps, hps, dtps, threat, the mana gained and spent
        in a fight, and the log if it was asked for."""
        body = json.dumps(request, sort_keys=True, separators=(",", ":"))
        key = self.build + hashlib.sha256(body.encode()).hexdigest()
        line = None
        with self.lock:
            future = self.playing.get(key)
            if not future:
                row = self.kept.execute("SELECT result FROM results WHERE key = ?", (key,)).fetchone()
                if row:
                    return json.loads(row[0])
                if not self.program:
                    self.start()
                future = self.playing[key] = Future()
                self.asked += 1
                self.waiting[self.asked] = key, future
                line = f'{{"id":{self.asked},"request":{body}}}\n'
        if line:
            with self.writing:
                self.program.stdin.write(line)
                self.program.stdin.flush()
        return future.result()


def simulator(sim, level=None):
    """The simulator built in a tree, or the one built there for a level."""
    names = ([f"bguserve-{level}.exe", f"bguserve-{level}"] if level else []) + ["bguserve.exe", "bguserve"]
    for name in names:
        if (sim / "bin" / name).exists():
            return Simulator(sim / "bin" / name)
    sys.exit(f"no bguserve in {sim / 'bin'}: see the top of measure_worth.py for how it is built")


def played(cli, request, iterations, extra=None, seed=SEEDS[0], **options):
    """What the request comes to in so many fights, with `extra` more of some stats."""
    request = copy.deepcopy(request)
    request["simOptions"] = {"iterations": iterations, "randomSeed": seed, "useLabeledRands": True, **options}
    stats, pseudo = [0.0] * 40, [0.0] * PSEUDO_STATS
    for stat, value in (extra or {}).items():
        if stat >= PSEUDO:
            pseudo[stat - PSEUDO] = value
        else:
            stats[stat] = value
    request["raid"]["parties"][0]["players"][0]["bonusStats"] = {"stats": stats, "pseudoStats": pseudo}
    return cli.play(request)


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


def one_heal(cli, request, extra, seconds, seed=SEEDS[0]):
    """What a fight of that length comes to: healing done, and mana gained and spent."""
    request = copy.deepcopy(request)
    request["encounter"]["duration"], request["encounter"]["durationVariation"] = seconds, 0
    found = played(cli, request, HEALER_ITERATIONS, extra, seed)
    return {"healing": found["hps"] * seconds, "gained": found["gained"], "spent": found["spent"]}


def healer_mix(found):
    """A healer's worth, in healing over the fight: the mean of what they heal with mana that never
    runs out and what the mana they have pays for."""
    return (1 - MANA_SHARE) * found[0] + MANA_SHARE * found[1]


def healer_gain(before, after):
    """The share a change adds to a healer's worth."""
    return healer_mix(after) / healer_mix(before) - 1


def mana_pool(cli, request, extra=None):
    """The mana the healer starts with. The simulator reports none: its log of a fight states it
    with the first that is spent."""
    logs = played(cli, request, 1, extra, debug=True)["logs"]
    return float(re.search(r"mana from .*?\) of ([\d.]+) total", logs).group(1))


def healer(cli, request, extra=None, seed=None):
    """What the healer heals over the fight with mana that never runs out, and what the mana they
    have pays for."""
    pool = mana_pool(cli, request, extra)

    def one(seed):
        free = one_heal(cli, request, {**(extra or {}), MANA: BOTTOMLESS}, HEALER_FIGHT, seed)
        return free["healing"], free["healing"] / free["spent"] * (pool + free["gained"])

    return over_seeds(one, seed)


def load_weights():
    """Weights.lua, as the addon loads it."""
    from lupa import lua51

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src) return assert(loadstring(src, '@Weights.lua')) end")(
        (REPO / "Weights.lua").read_text(encoding="utf-8"))("BetterGearUpgrades", ns)
    return ns


def printed(weighed, gains, errors, unit):
    """The weights as Weights.lua writes them, and under them how sure each is."""
    print("{ " + ", ".join(f"{weighed[stat][0]} = {gain / unit:.2f}" for stat, gain in gains.items() if gain / unit >= 0.02)
          + " }", flush=True)
    print("   +- { " + ", ".join(f"{weighed[stat][0]} = {errors[stat] / unit:.2f}" for stat in gains) + " }", flush=True)


def measure_healers(sim, requests):
    count_pseudo_stats(sim)
    ns = load_weights()
    cli = simulator(sim)
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, made) in HEALERS.items():
        if ONLY and name not in ONLY:
            continue
        request = healer_request(sim, made)
        try:
            gains, errors, _ = weigh(lambda request, extra, seed: healer(cli, request, extra, seed), healer_gain, request,
                                     {stat: ahead(step) for stat, (_, step) in HEALER.items()})
        except (SimulatorError, ZeroDivisionError):
            print(f"-- {name}: the simulator has no heals for it", flush=True)
            continue
        unit = gains[HEALING]
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree))
        print(f"-- {name}: {cls} {tree}, worth {1 / unit:.0f}; its gear scores {gear:.0f} with Weights.lua as it is, "
              f"which leaves a base of {1 / unit - gear:.0f}", flush=True)
        printed(HEALER, gains, errors, unit)


def measure_sensitivity(sim, requests):
    """The healers' weights by how much of the worth is mana and by how long the fight is."""
    global HEALER_FIGHT, MANA_SHARE
    count_pseudo_stats(sim)
    cli = simulator(sim)
    assumed = HEALER_FIGHT, MANA_SHARE
    for name, (cls, tree, made) in HEALERS.items():
        if ONLY and name not in ONLY:
            continue
        request, kept = healer_request(sim, made), {}

        def value(request, extra, seed):
            key = (HEALER_FIGHT, tuple(sorted((extra or {}).items())), seed)
            if key not in kept:
                kept[key] = healer(cli, request, extra, seed)
            return kept[key]

        print(f"-- {name}: {cls} {tree}\n   fight  mana   worth  " + "  ".join(f"{key:>5}" for key, _ in HEALER.values()), flush=True)
        for HEALER_FIGHT in (120, 180, 300):
            for MANA_SHARE in (0.3, 0.5, 0.7):
                try:
                    gains, _, _ = weigh(value, healer_gain, request, {stat: ahead(step) for stat, (_, step) in HEALER.items()})
                except (SimulatorError, ZeroDivisionError):
                    continue
                unit = gains[HEALING]
                print(f"   {HEALER_FIGHT:4}s   {MANA_SHARE:.1f}  {1 / unit:6.0f}  " + "  ".join(f"{gain / unit:5.2f}" for gain in gains.values())
                      + ("   <- as assumed" if (HEALER_FIGHT, MANA_SHARE) == assumed else ""), flush=True)
        HEALER_FIGHT, MANA_SHARE = assumed


# Tanks: lasting and threat, half each. The simulator's build -> the addon's class and tree.
TANK = {STAMINA: ("STA", 60), STRENGTH: ("STR", 60), AGILITY: ("AGI", 60), ATTACK_POWER: ("AP", 120), HIT: ("HIT", 30),
        CRIT: ("CRIT", 56), HASTE: ("HASTE", 50), EXPERTISE: ("EXP", 30), DEFENSE: ("DEF", 40), DODGE: ("DODGE", 48),
        PARRY: ("PARRY", 60), BLOCK: ("BLOCK", 40), BLOCK_VALUE: ("BV", 60), ARMOR: ("ARMOR", 600), PSEUDO + 0: ("MDPS", 8)}
BEAR = {stat: step for stat, step in TANK.items() if stat not in (PARRY, BLOCK, BLOCK_VALUE)}
# The simulator's build -> the addon's class and tree, what is weighed, and the variant of the tree.
TANKS = {"ProtectionWarrior": ("WARRIOR", 3, TANK, None),
         "Protection": ("PALADIN", 2, {**TANK, INTELLECT: ("INT", 100), SPELL_DAMAGE: ("DMG", 60), MP5: ("MP5", 40)}, None),
         # A bear neither parries nor blocks. Its paws strike as hard as the weapon held: the simulator
         # makes them of the main hand's damage per second, as it does a cat's.
         "FeralBear": ("DRUID", 2, BEAR, "bear")}
LASTING_SHARE, TANK_ITERATIONS = 0.5, 600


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


def one_tank(cli, request, extra=None, seed=SEEDS[0]):
    """How long the tank lasts unhealed, in seconds, and the threat they make a second."""
    # The simulator reports no health: its log of one fight states it with the first that is lost.
    logs = played(cli, request, 1, extra, seed, debug=True)["logs"]
    health = float(re.search(r"health from .*?\) of ([\d.]+) total", logs).group(1))
    found = played(cli, request, TANK_ITERATIONS, extra, seed)
    return health / found["dtps"], found["threat"]


def tank_gain(before, after):
    """The share a change adds to a tank's worth."""
    return (LASTING_SHARE * (after[0] / before[0] - 1) + (1 - LASTING_SHARE) * (after[1] / before[1] - 1))


def tank(cli, request, extra=None, seed=None):
    """How long the tank lasts and the threat they make: for one with mana, the mean of the fight
    as it is and with mana that never runs out."""
    worlds = [{}, FREE] if has_mana(request) else [{}]

    def one(seed):
        found = [one_tank(cli, request, {**(extra or {}), **world}, seed) for world in worlds]
        return tuple(sum(part) / len(part) for part in zip(*found))

    return over_seeds(one, seed)


def measure_tanks(sim, requests):
    count_pseudo_stats(sim)
    ns = load_weights()
    cli = simulator(sim)
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, weighed, variant) in TANKS.items():
        if ONLY and name not in ONLY:
            continue
        request = unbuffed(json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8")))
        on_gear, _ = worn(request, items, suffixes, enchants)
        # Hit and expertise where their first stretch lies, as for damage.
        now = ns.WeightsFor(cls, tree, variant)
        at = {stat: capped(stat, weighed[stat][1], on_gear.get(stat, 0), now) for stat in (HIT, EXPERTISE) if stat in weighed}
        points = {stat: at[stat][0] if stat in at else ahead(step) for stat, (_, step) in weighed.items()}
        gains, errors, plain = weigh(lambda request, extra, seed: tank(cli, request, extra, seed), tank_gain, request, points)
        for stat, (_, times) in at.items():
            gains[stat], errors[stat] = gains[stat] / times, errors[stat] / times
        unit = gains[STAMINA]
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree, variant))
        print(f"-- {name}: {cls} {tree}, lasts {plain[0]:.1f} s, {plain[1]:.0f} threat a second; worth {1 / unit:.0f}; its gear "
              f"scores {gear:.0f} with Weights.lua as it is, which leaves a base of {1 / unit - gear:.0f}", flush=True)
        printed(weighed, gains, errors, unit)


# The talents and gear of the simulator's site for each rogue tree. Its tests write out one rogue.
ROGUES = {
    "RogueAssassination": ("00530311231251031-32030302020103-001", "muti"),
    "RogueCombat": ("00530320201-3200132202012321551", "sinister"),
    "RogueSubtlety": ("005303012-320001-025210231321101151", "hemo"),
}


def builds(sim, requests):
    """The requests the simulator's tests do not write out, each made from one they do with the gear,
    talents and rotation its site has for the build."""
    def load(name):
        return json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))

    def save(name, request):
        (requests / f"Test{name}-Average-Default.json").write_text(json.dumps(request), encoding="utf-8")

    cli = next(path for path in (sim / "bin" / "wowsimcli.exe", sim / "bin" / "wowsimcli") if path.exists())
    site = sim / "ui" / "specs"
    request = load("DpsWarrior")
    player = request["raid"]["parties"][0]["players"][0]
    warrior = site / "warrior" / "dps"
    player["equipment"] = json.loads((warrior / "gear_sets" / "prebis_arms.gear.json").read_text(encoding="utf-8"))
    player["rotation"] = json.loads((warrior / "apls" / "arms.apl.json").read_text(encoding="utf-8"))
    player["talentsString"] = "30303213132215201-05050005012-1"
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
        # The site keeps a folder a build since 2026-12-16, its raid set beside the one from before
        # the raids, which is the one measured, as the warriors' is.
        sets = site / "rogue" / "dps" / "gear_sets"
        worn_set = sets / gear / f"{gear}_preraid.gear.json"
        if not worn_set.exists():
            worn_set = sets / f"{gear}.gear.json"
        player["equipment"] = json.loads(worn_set.read_text(encoding="utf-8"))
        # Slice and Dice is an option of the rotation since 2026-12-15, off in the simulator's test
        # and on in the site's for whoever has all of Improved Slice and Dice, as these three have.
        # Left off, the rotation casts no other cooldown either: they wait on Slice and Dice.
        for variable in player["rotation"].get("valueVariables", ()):
            if variable["name"] == "Use Slice and Dice":
                variable["value"] = {"const": {"val": "true"}}
        save(name, request)

    # The Elemental shaman's default is its raid set since 2026-12-14: it is measured in the set from
    # before the raids, as every build is, with the default's talents.
    before_raids = site / "shaman" / "elemental" / "gear_sets" / "pre_raid.gear.siml"
    if before_raids.exists():
        parsed = subprocess.run([str(cli), "siml", "parse", "-json", str(before_raids)], check=True, capture_output=True,
                                text=True).stdout
        request = load("Elemental")
        request["raid"]["parties"][0]["players"][0]["equipment"] = json.loads(parsed)
        save("Elemental", request)

    for name, build in (("HunterBM", "bm"), ("HunterMM", "mm"), ("HunterSV", "sv")):
        parsed = subprocess.run([str(cli), "siml", "parse", "-json", str(site / "hunter" / "dps" / "builds" / f"{build}.siml")],
                                check=True, capture_output=True, text=True).stdout
        request = load("Hunter")
        request["raid"]["parties"][0]["players"][0].update(json.loads(parsed)["player"])
        save(name, request)


def patch(sim):
    """Make the simulator's test runner write out each spec's default request instead of running it,
    and give it the program that plays the fights and our druid heals."""
    path = sim / "sim" / "core" / "test_suite.go"
    druid_heals(sim)
    (sim / "cmd" / "bguserve").mkdir(exist_ok=True)
    (sim / "cmd" / "bguserve" / "main.go").write_text(
        (Path(__file__).resolve().parent / "sim" / "serve.go").read_text(encoding="utf-8"), encoding="utf-8", newline="\n")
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


def fight(level=None):
    """How long a fight is at a level, in seconds: twenty to level 20, what is killed on the way
    up, and four minutes at 60, a boss; between them each level's is as many times the last's."""
    level = min(max(LEVEL if level is None else level, 20), 60)
    return 20 * 12 ** ((level - 20) / 40)


def situation(request):
    """The request as the addon's numbers are for: no buffs, debuffs or consumables, in a fight
    of the level's length, a quarter shorter or longer."""
    request = unbuffed(request)
    request["encounter"]["duration"], request["encounter"]["durationVariation"] = fight(), fight() / 4
    return request


def has_mana(request):
    return request["raid"]["parties"][0]["players"][0]["class"] not in MANALESS


def over_seeds(value, seed):
    """value(seed) on the seed given, or with none its mean over the first of SEEDS."""
    if seed is not None:
        return value(seed)
    with ThreadPoolExecutor(FEWEST) as pool:
        return mean(list(pool.map(value, SEEDS[:FEWEST])))


def mean(found):
    if isinstance(found[0], tuple):
        return tuple(sum(part) / len(part) for part in zip(*found))
    return sum(found) / len(found)


def error_of(found):
    """How sure the mean of some measurements is, by how far they lie apart: its standard error.
    One alone is the nothing `weigh` found a stat to do."""
    if len(found) == 1:
        return 0.0
    middle = mean(found)
    return (sum((one - middle) ** 2 for one in found) / (len(found) - 1) / len(found)) ** 0.5


def one_dps(cli, request, extra, seed):
    # As many seconds fought whatever the length of the fight.
    iterations = max(250, min(3000, round(60000 / request["encounter"]["duration"])))
    return played(cli, request, iterations, extra, seed)["dps"]


def dps(cli, request, extra=None, seed=None):
    """DPS in the addon's situation: for whoever has mana, the mean of the fight as it is and
    with mana that never runs out. On one seed, or with none the mean over the first of SEEDS."""
    fought = situation(request)
    worlds = [{}, FREE] if has_mana(request) else [{}]

    def one(seed):
        return sum(one_dps(cli, fought, {**(extra or {}), **world}, seed) for world in worlds) / len(worlds)

    return over_seeds(one, seed)


def more(before, after):
    """The share a change adds to damage."""
    return after / before - 1


def ahead(step):
    """The amounts of a stat its worth is measured at: none more, and up to a step and a half."""
    return [0.0] + [share * step for share in POINTS]


def behind(step, on_gear):
    """The same below what is worn, for a stat with a cap: as far down as the gear carries it,
    and ahead where it carries less than a step."""
    if on_gear < step:
        return ahead(step)
    return [-share * min(step, on_gear / POINTS[-1]) for share in reversed(POINTS)] + [0.0]


def capped(stat, step, on_gear, weights):
    """The amounts to measure a stat at, and what Weights.lua multiplies its weight by there.

    A stat Weights.lua has CAPS for is measured where its first stretch lies, from none on the gear
    upward and no further than the stretch goes: gear at the cap would say the stat is worth
    nothing, and the weight is what a point is worth before it, over what the first stretch
    multiplies it by. Any other hit or expertise is measured below what is worn, see `behind`."""
    for cap in weights.CAPS.values():
        if KEY.get(stat) in list(cap["keys"].values()):
            end, times = next(iter(cap["stretches"].values()))[1], next(iter(cap["stretches"].values()))[2]
            reach = min(step, end / POINTS[-1])
            return [share * reach - on_gear for share in (0.0,) + POINTS], times
    return behind(step, on_gear), 1


def weigh(value, share, request, points):
    """How much a point of each stat adds, and how sure that is.

        gains, errors, plain = weigh(value, share, request, points)

    value(request, extra, seed) is what the request comes to with `extra` more of some stats,
    share(before, after) the share of the first the second adds, and points {stat: the amounts of
    it to measure at, see `ahead`}, the spec's own stat first. A stat's gain is the slope of the
    line through the shares at its amounts, a point of it the share of the whole it adds; its
    error is how far the slopes of the blocks lie apart, as the standard error of their mean, and
    blocks are added until that is within TOLERANCE of a point of the spec's own stat. A stat that
    changes nothing at all in the first block, to the last digit, is one the build has no use for,
    another school's damage: it is measured no further. plain is
    the value with nothing more, the mean over the blocks every stat has, which is what
    value(request) with no seed is compared with."""
    unit = next(iter(points))
    plains, slopes = [], {stat: [] for stat in points}
    live = list(points)
    with ThreadPoolExecutor(WORKERS) as pool:
        while live and len(plains) < MOST:
            seeds = SEEDS[len(plains):max(len(plains) + AT_A_TIME, FEWEST) if plains else 1]
            bare = [pool.submit(value, request, None, seed) for seed in seeds]
            more_of = {(stat, x, seed): pool.submit(value, request, {stat: x}, seed)
                       for seed in seeds for stat in live for x in points[stat] if x}
            for seed, plain in zip(seeds, bare):
                plain = plain.result()
                plains.append(plain)
                for stat in live:
                    xs = points[stat]
                    ys = [share(plain, more_of[stat, x, seed].result()) if x else 0.0 for x in xs]
                    mid_x, mid_y = sum(xs) / len(xs), sum(ys) / len(ys)
                    slopes[stat].append(sum((x - mid_x) * (y - mid_y) for x, y in zip(xs, ys)) / sum((x - mid_x) ** 2 for x in xs))
            if len(plains) == 1:
                live = [stat for stat in live if abs(slopes[stat][0]) > NOTHING]
                continue
            point = abs(mean(slopes[unit]))
            live = [stat for stat in live
                    if error_of(slopes[stat]) > TOLERANCE * max(point, abs(mean(slopes[stat])))]
    return ({stat: mean(found) for stat, found in slopes.items()}, {stat: error_of(found) for stat, found in slopes.items()},
            mean(plains[:FEWEST]))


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
        for stat, share in enumerate(stats_of(suffixes.get(piece.get("randomSuffix"), {}))):
            if share:
                stats[stat] = stats.get(stat, 0) + int(share * option.get("randPropPoints", 0) / 10000)
        for stat, value in enumerate(stats_of(enchants.get(piece.get("enchant"), {}))):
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
    ns = load_weights()
    cli = simulator(sim)
    builds(sim, requests)
    items, suffixes, enchants = database(sim)
    for name, (cls, tree, weighed, variant) in SPEC.items():
        if ONLY and name not in ONLY:
            continue
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        on_gear, _ = worn(request, items, suffixes, enchants)
        # Hit and expertise where their first stretch lies, see `capped`; everything else above what is worn.
        now = ns.WeightsFor(cls, tree, variant)
        at = {stat: capped(stat, weighed[stat][1], on_gear.get(stat, 0), now) for stat in (HIT, EXPERTISE) if stat in weighed}
        points = {stat: at[stat][0] if stat in at else ahead(step) for stat, (_, step) in weighed.items()}
        gains, errors, plain = weigh(lambda request, extra, seed: dps(cli, request, extra, seed), more, request, points)
        for stat, (_, times) in at.items():
            gains[stat], errors[stat] = gains[stat] / times, errors[stat] / times
        unit = gains[next(iter(weighed))]
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree, variant))
        print(f"-- {name}: {cls} {tree} {variant or ''}, {plain:.0f} dps, worth {1 / unit:.0f}; its gear scores {gear:.0f} with "
              f"Weights.lua as it is, which leaves a base of {1 / unit - gear:.0f}", flush=True)
        # A stat that costs damage has no weight rather than one below nothing.
        printed(weighed, gains, errors, unit)


def measure_caps(sim, requests):
    count_pseudo_stats(sim)
    cli = simulator(sim)
    builds(sim, requests)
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
            with ThreadPoolExecutor(WORKERS) as pool:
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
    ns = load_weights()
    items, suffixes, enchants = database(sim)
    cli = simulator(sim)
    builds(sim, requests)

    print(f"{'build':22} {'class':8} tree   gear   worth   base")
    for name, (cls, tree, weighed, variant) in SPEC.items():
        if ONLY and name not in ONLY:
            continue
        request = json.loads((requests / f"Test{name}-Average-Default.json").read_text(encoding="utf-8"))
        unit = next(iter(weighed))
        gains, _, _ = weigh(lambda request, extra, seed: dps(cli, request, extra, seed), more, request,
                            {unit: ahead(weighed[unit][1])})
        worth = 1 / gains[unit]
        gear = gear_score(*worn(request, items, suffixes, enchants), ns.WeightsFor(cls, tree, variant))
        print(f"{name:22} {cls:8} {tree}    {gear:6.0f}  {worth:6.0f}  {worth - gear:6.0f}", flush=True)


def cap_cpu():
    """Hold this process, and every simulator it starts, to CPU_SHARE of the machine's processors.

    The simulator plays as many requests at once as it finds processors, so a measurement takes the
    whole machine unless it is held. It is held by affinity: the process may run on the last so
    many processors only, which the simulator inherits, and finding fewer it plays fewer at once.
    No more than that share of the machine is busy, however many are started. They also run below
    normal priority, to give way to whatever else wants those processors. Twice as many requests
    are kept waiting as are played, so that none of the processors is without one."""
    global WORKERS
    share = float(os.environ.get("BGU_CPU_SHARE", CPU_SHARE))
    count = os.cpu_count() or 1
    allowed = max(1, min(count, int(count * share)))
    cpus = range(count - allowed, count)
    if os.name == "nt":
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.GetCurrentProcess.restype = ctypes.c_void_p
        kernel.SetProcessAffinityMask.argtypes = (ctypes.c_void_p, ctypes.c_size_t)
        kernel.SetPriorityClass.argtypes = (ctypes.c_void_p, ctypes.c_uint32)
        process = kernel.GetCurrentProcess()
        if not kernel.SetProcessAffinityMask(process, sum(1 << cpu for cpu in cpus)):
            raise ctypes.WinError(ctypes.get_last_error())
        kernel.SetPriorityClass(process, 0x4000)  # BELOW_NORMAL_PRIORITY_CLASS
    elif hasattr(os, "sched_setaffinity"):
        os.sched_setaffinity(0, set(cpus))
        os.nice(5)
    WORKERS = 2 * allowed
    memory = cap_memory()
    print(f"held to {allowed} of {count} processors"
          + (f", {memory:g} GB of memory" if memory else ""), file=sys.stderr, flush=True)


def cap_memory():
    """Hold this process and every simulator it starts to MEMORY_GB of memory between them, and say
    how much that is, or nothing where it cannot be held.

    On Windows the process joins a job with that limit, which the programs it starts join too. The
    limit is not a slowing down: a simulator that asks for memory past it is refused and stops, and
    the measurement stops with it, naming the simulator's error. Elsewhere it is the address space
    of each process that is limited, to the same amount each."""
    limit = float(os.environ.get("BGU_MEMORY_GB", MEMORY_GB))
    size = int(limit * 1024 ** 3)
    if os.name == "nt":
        class Basic(ctypes.Structure):
            _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                        ("LimitFlags", ctypes.c_uint32), ("MinimumWorkingSetSize", ctypes.c_size_t),
                        ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", ctypes.c_uint32),
                        ("Affinity", ctypes.c_size_t), ("PriorityClass", ctypes.c_uint32),
                        ("SchedulingClass", ctypes.c_uint32)]

        class Extended(ctypes.Structure):
            _fields_ = [("BasicLimitInformation", Basic), ("IoInfo", ctypes.c_uint64 * 6),
                        ("ProcessMemoryLimit", ctypes.c_size_t), ("JobMemoryLimit", ctypes.c_size_t),
                        ("PeakProcessMemoryUsed", ctypes.c_size_t), ("PeakJobMemoryUsed", ctypes.c_size_t)]

        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.CreateJobObjectW.restype = kernel.GetCurrentProcess.restype = ctypes.c_void_p
        kernel.CreateJobObjectW.argtypes = (ctypes.c_void_p, ctypes.c_wchar_p)
        kernel.SetInformationJobObject.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32)
        kernel.AssignProcessToJobObject.argtypes = (ctypes.c_void_p, ctypes.c_void_p)
        limits = Extended()
        limits.BasicLimitInformation.LimitFlags = 0x200  # JOB_OBJECT_LIMIT_JOB_MEMORY
        limits.JobMemoryLimit = size
        job = kernel.CreateJobObjectW(None, None)  # kept open for as long as the process lives
        if not (job and kernel.SetInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits))
                and kernel.AssignProcessToJobObject(job, kernel.GetCurrentProcess())):
            raise ctypes.WinError(ctypes.get_last_error())
        return limit
    try:
        import resource
        resource.setrlimit(resource.RLIMIT_AS, (size, size))
        return limit
    except (ImportError, ValueError, OSError):
        return None


# Builds named after the two directories are the only ones measured.
ONLY = set()

if __name__ == "__main__":
    modes = {"--weights": measure_weights, "--caps": measure_caps, "--healers": measure_healers, "--tanks": measure_tanks,
             "--sensitivity": measure_sensitivity}
    if len(sys.argv) == 3 and sys.argv[1] == "--patch":
        patch(Path(sys.argv[2]))
        sys.exit()
    cap_cpu()
    if len(sys.argv) >= 4 and sys.argv[1] in modes:
        ONLY = set(sys.argv[4:])
        modes[sys.argv[1]](Path(sys.argv[2]), Path(sys.argv[3]))
    elif len(sys.argv) >= 3 and not sys.argv[1].startswith("--"):
        ONLY = set(sys.argv[3:])
        measure(Path(sys.argv[1]), Path(sys.argv[2]))
    else:
        sys.exit(__doc__)
