#!/usr/bin/env python3
"""Build Data.lua from an installed QuestieDB (Forever) and the wowsims/forever item database.

QuestieDB ships its database as base64 CBOR rows in TOC metadata. This reads
that file, keeps equippable items that have a place a player can go to get
them (quest, vendor, a few named creatures or objects), and writes the compact
tables the addon reads.

QuestieDB does not know what is made with a profession, which gear is of
content the game has yet to release, or what an enchant adds. Those come
from the item database of the wowsims/forever simulator, which is downloaded unless a copy of its
db.json is named.

    python pipeline/build_data.py [path/to/QuestieDB_Forever.toc [path/to/db.json]]

Standard library only. Re-run when QuestieDB updates, i.e. when the game does.

Live.lua reads an installed QuestieDB in the game by these same rules: change both.
"""
import base64
import json
import re
import struct
import sys
import urllib.request
import zlib
from pathlib import Path

DEFAULT_TOC = Path(
    r"C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns"
    r"\QuestieDB\QuestieDB_Forever.toc"
)
OUT = Path(__file__).resolve().parent.parent / "Data.lua"
SIM_DB = "https://raw.githubusercontent.com/wowsims/forever/master/assets/database/db.json"

MAX_LEVEL = 60
# The raids not yet open, by areaID: Zul'Gurub, Blackwing Lair, Molten Core, the two of Ahn'Qiraj
# and Naxxramas. Hyjal Summit, Onyxia's Lair and the Barrow Deeps are open.
CLOSED_RAIDS = (1977, 2677, 2717, 3428, 3429, 3456)
# An item dropped by more creatures (or found in more objects) than this is a
# world drop: there is no one place to send the player, so it is left out,
# unless they are all in one place, a dungeon's bosses or its other creatures:
# then the place is where to go, and the source is the place, "Z" with its
# area's number times a hundred and the level of the least of the creatures.
MAX_DROPPERS = 3
MAX_SOURCES = 3
# A creature this many levels above the player is not a realistic kill.
DROP_LEVEL_SLACK = 3
# A piece's item level is about this far over the level it is made for. Where nothing says a level
# for a piece, it asks none and neither does its quest, its vendor says nothing and its creature's
# level is not known, and its item level makes it for a level more than FAR_OVER above the first,
# it opens at the level it is made for. The upgraded dungeon sets are item level 65, ask no level
# and are sold; a class's relics ask level 1 and are sold; the fishing contest's prizes are item
# level 65 from a quest anyone can take. Each was offered to a character of level 1.
MADE_FOR, FAR_OVER = 5, 10

ITEM_NAME, ITEM_NPCS, ITEM_OBJECTS, ITEM_QUESTS = 1, 2, 3, 6
ITEM_REQ_LEVEL, ITEM_CLASS, ITEM_VENDORS = 10, 12, 14
ITEM_LEVEL = 9
NPC_NAME, NPC_MIN_LEVEL, NPC_ZONE, NPC_FRIENDLY = 1, 4, 9, 13
QUEST_NAME, QUEST_STARTED_BY, QUEST_REQ_LEVEL = 1, 2, 4
QUEST_RACES, QUEST_CLASSES, QUEST_ZONE = 6, 7, 17
# Quests to do first: every one of the group, and any one of the singles.
QUEST_PRE_GROUP, QUEST_PRE_SINGLE = 12, 13
# Quests of which only one can be done; a profession's skill line and how much of it a quest asks;
# and a faction and the standing with it a quest asks.
QUEST_EXCLUSIVE, QUEST_SKILL, QUEST_REPUTATION = 16, 18, 19
OBJECT_NAME, OBJECT_ZONE = 1, 5

GEAR_CLASSES = (2, 4)  # weapon, armor. A row with no class is class 0, a consumable.
# The playable races of each side, and the bit QuestieDB sets for the side as a whole.
ALLIANCE_RACES, HORDE_RACES = 77 | 1 << 32, 178 | 1 << 33


def cbor(b, i=0):
    """Decode one CBOR value at b[i]; return (value, next index)."""
    head = b[i]
    i += 1
    major, info = head >> 5, head & 31
    if major == 7:
        if info == 20:
            return False, i
        if info == 21:
            return True, i
        if info in (22, 23):
            return None, i
        size = {25: 2, 26: 4, 27: 8}[info]
        return struct.unpack(">" + {2: "e", 4: "f", 8: "d"}[size], b[i:i + size])[0], i + size
    if info < 24:
        n = info
    else:
        size = {24: 1, 25: 2, 26: 4, 27: 8}[info]
        n = int.from_bytes(b[i:i + size], "big")
        i += size
    if major == 0:
        return n, i
    if major == 1:
        return -1 - n, i
    if major == 2:
        return b[i:i + n].decode("utf-8", "replace"), i + n
    if major == 3:
        return b[i:i + n].decode("utf-8", "replace"), i + n
    if major == 4:
        out = []
        for _ in range(n):
            value, i = cbor(b, i)
            out.append(value)
        return out, i
    if major == 5:
        out = {}
        for _ in range(n):
            key, i = cbor(b, i)
            out[key], i = cbor(b, i)
        return out, i
    return cbor(b, i)  # major 6: a tag, the value follows


class QuestieDB:
    def __init__(self, toc_path):
        self.meta = {}
        with open(toc_path, encoding="utf-8") as f:
            for line in f:
                m = re.match(r"## (X-[^:]+|Version): (.*)", line.rstrip("\n"))
                if m:
                    self.meta[m.group(1)] = m.group(2)
        if self.meta.get("X-Flavor") != "Forever":
            sys.exit(f"{toc_path}: not a Forever QuestieDB (X-Flavor={self.meta.get('X-Flavor')})")

    def _stored(self, key):
        value = self.meta.get(key)
        if value is None:
            return None
        chunks = re.match(r"^~(\d+)~$", value)
        if chunks:
            return "".join(self.meta[f"{key}-{n}"] for n in range(1, int(chunks.group(1)) + 1))
        return value

    def ids(self, entity):
        return cbor(zlib.decompress(base64.b64decode(self._stored(f"X-{entity}-IDS"))))[0]

    def row(self, entity, entity_id):
        """Scalar fields of one entity as {fieldIndex: value}; 'p' is the table-presence mask."""
        stored = self._stored(f"X-{entity}-{entity_id}-S")
        if stored is None:
            return None
        value = cbor(base64.b64decode(stored))[0]
        if isinstance(value, list):
            value = {n + 1: v for n, v in enumerate(value) if v is not None}
        return value

    def table(self, entity, entity_id, field, row):
        if not (row.get("p", 0) >> (field - 1)) & 1:
            return None
        stored = self._stored(f"X-{entity}-{entity_id}-{field}")
        return None if stored is None else cbor(base64.b64decode(stored))[0]


def lua_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def clean(name):
    """Names are stored '^'-separated, so the separator cannot appear in one."""
    return (name or "").replace("^", "").strip()


def faction_of_races(mask):
    alliance, horde = bool(mask & ALLIANCE_RACES), bool(mask & HORDE_RACES)
    if alliance and not horde:
        return "A"
    if horde and not alliance:
        return "H"
    return ""


RELEASED = 1  # the simulator's phase for an item that is in the game; any other is yet to be


# The simulator's number for a stat -> the name the addon weighs it under: the client's own name
# for it where it has one, see Weights.lua.
STAT_KEY = {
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


def sim_database(sim_db):
    """The simulator's database, from a copy of its db.json or from its repository."""
    if sim_db:
        return json.loads(Path(sim_db).read_text(encoding="utf-8"))
    with urllib.request.urlopen(SIM_DB) as response:
        return json.load(response)


def stats_of(row):
    """What an enchant or a random suffix of the simulator's database adds, by the simulator's number
    for the stat. The simulator moved them into "unitStats" on 2026-12-18; an older copy has them bare."""
    return row.get("unitStats", row).get("stats", ())


def enchant_stats(enchant):
    """What an enchant adds, {the addon's name for a stat: how much}. One that is a proc adds nothing."""
    stats = {}
    for stat, value in enumerate(stats_of(enchant)):
        if value and stat in STAT_KEY:
            stats[STAT_KEY[stat]] = stats.get(STAT_KEY[stat], 0) + value
    return stats


def crafted(items):
    """Gear made with a profession: {level it can first be worn: ["itemID:C<profession>", ...]}.
    The profession is the simulator's number for it, which Upgrades.lua knows."""
    buckets = {}
    for item in sorted(items, key=lambda item: item["id"]):
        professions = sorted({source["crafted"]["profession"] for source in item.get("sources", ())
                              if source.get("crafted", {}).get("profession")})
        level = max(1, item.get("reqLvl") or 0)
        if professions and level <= MAX_LEVEL:
            buckets.setdefault(level, []).append(
                f"{item['id']}:" + ",".join(f"C{profession}" for profession in professions))
    return buckets


# What a recipe is called before the name of what it makes: "Pattern: Red Woolen Boots".
RECIPE_CLASS = 9
RECIPE_NAME = re.compile(r"^[^:]+:\s*(.+)$")


def recipes(db, items):
    """The gear each recipe teaches to make, by the recipe's name, which is the gear's after a word
    such as "Pattern:", and the gear each crafting spell makes, as a trainer teaches it:
    ({recipe itemID: itemID}, {spellID: itemID}). A name two pieces share is the one in the game,
    the lower number first."""
    by_name, by_spell = {}, {}
    for item in sorted(items, key=lambda item: (item.get("phase") != RELEASED, item["id"])):
        for source in item.get("sources", ()):
            made = source.get("crafted", {})
            if made.get("profession") and (item.get("reqLvl") or 0) <= MAX_LEVEL:
                by_name.setdefault(item["name"].strip().lower(), item["id"])
                if made.get("spellId"):
                    by_spell.setdefault(made["spellId"], item["id"])
    by_recipe = {}
    for item_id in db.ids("Item"):
        row = db.row("Item", item_id)
        if not row or row.get(ITEM_CLASS) != RECIPE_CLASS:
            continue
        name = RECIPE_NAME.match(row.get(ITEM_NAME) or "")
        made = name and by_name.get(name.group(1).strip().lower())
        if made:
            by_recipe[item_id] = made
    return by_recipe, by_spell


def quest_row(q):
    """A quest as the addon reads it: see the note over ns.quests in what this writes."""
    chains = [",".join(map(str, chain)) for chain in q["chains"]]
    row = [q["name"], str(q["zone"]), q["faction"], str(q["classes"]), str(q["level"]),
           chains[0] if len(set(chains)) == 1 else "/".join(chains)]
    if q["skill"] or q["reputation"]:
        row += [str(q["skill"] or ""), ":".join(map(str, q["reputation"] or ()))]
    return "^".join(row)


def build(db, sim_db=None):
    npc_cache, quest_cache, object_cache, chain_cache, loops = {}, {}, {}, {}, []
    database = sim_database(sim_db)
    sim = database["items"]
    crafts = crafted(sim)
    by_recipe, by_spell = recipes(db, sim)
    enchants = {enchant["effectId"]: enchant_stats(enchant) for enchant in database["enchants"]}
    if not any(enchants.values()):
        sys.exit("no enchant in the simulator's database adds a stat: has its format changed?")
    unreleased = sorted(item["id"] for item in sim if item.get("phase") != RELEASED)
    # The simulator does not have every piece of a raid. A zone whose drops it does have are all
    # yet to be released is a raid that is: nothing in it is a source.
    drops = {}
    for item in sim:
        for source in item.get("sources", ()):
            zone = source.get("drop", {}).get("zoneId")
            if zone:
                drops.setdefault(zone, set()).add(item.get("phase") == RELEASED)
    # A raid known to be closed stays so until the simulator shows a released drop in it: when its
    # items leave the simulator's data, as Molten Core's did on 2026-12-14, it has not opened.
    closed = sorted({zone for zone, released in drops.items() if released == {False}}
                    | {zone for zone in CLOSED_RAIDS if True not in drops.get(zone, ())})

    def npc(npc_id):
        if npc_id not in npc_cache:
            row = db.row("Npc", npc_id)
            npc_cache[npc_id] = row and clean(row.get(NPC_NAME)) and {
                "name": clean(row.get(NPC_NAME)),
                "zone": row.get(NPC_ZONE) or 0,
                "level": row.get(NPC_MIN_LEVEL) or 0,
                "friendly": row.get(NPC_FRIENDLY) or "",
            } or None
        return npc_cache[npc_id]

    def chain(quest_id, side, walking=()):
        """The quests a player of a side, "A" or "H", has to finish before this one, and whether they
        can: all of a required group, or for one of the group the quest that stands in for it, and
        of quests where any one will do, the one with the shortest way to it. A quest of the other
        side is never on the way, nor is one behind such a quest. An answer is kept, unless a loop
        in the data was cut short for it, as that one holds only for the way it was met by."""
        if (quest_id, side) in chain_cache:
            return chain_cache[quest_id, side]
        if quest_id in walking:
            loops.append(quest_id)
            return set(), True
        loops_before = len(loops)
        row = db.row("Quest", quest_id)
        before, can = set(), True
        if row:
            walking = walking + (quest_id,)

            def ways(firsts):
                """The way through each of the quests that is one, and whether any was there to take."""
                found, known = [], False
                for first in firsts:
                    first_row = isinstance(first, int) and first > 0 and db.row("Quest", first)
                    if first_row:
                        known = True
                        if faction_of_races(first_row.get(QUEST_RACES) or 0) in ("", side):
                            way, opens = chain(first, side, walking)
                            if opens:
                                found.append({first} | way)
                return found, known

            def shortest(found):
                return min(found, key=lambda way: (len(way), sorted(way)))

            for first in db.table("Quest", quest_id, QUEST_PRE_GROUP, row) or ():
                found, known = ways([first])
                if known and not found:
                    first_row = db.row("Quest", first)
                    found, _ = ways(db.table("Quest", first, QUEST_EXCLUSIVE, first_row) or ())
                    can = can and bool(found)
                if found:
                    before |= shortest(found)
            found, known = ways(db.table("Quest", quest_id, QUEST_PRE_SINGLE, row) or ())
            if found:
                before |= shortest(found)
            elif known:
                can = False
            before.discard(quest_id)
        if len(loops) == loops_before:
            chain_cache[quest_id, side] = before, can
        return before, can

    def quest(quest_id):
        if quest_id not in quest_cache:
            row = db.row("Quest", quest_id)
            info = None
            if row and clean(row.get(QUEST_NAME)):
                zone = row.get(QUEST_ZONE) or 0
                if zone <= 0:
                    # A sort category, not a place: use where the quest starts.
                    zone = 0
                    started_by = db.table("Quest", quest_id, QUEST_STARTED_BY, row)
                    starters = started_by and started_by[0] if isinstance(started_by, list) else None
                    if starters:
                        starter = npc(starters[0])
                        zone = starter["zone"] if starter else 0
                # The sides it is open to: those its races are of that can also do the quests before
                # it. Where the data has neither able to, it is mistaken, and the races stand alone.
                sides = faction_of_races(row.get(QUEST_RACES) or 0) or "AH"
                sides = "".join(side for side in sides if chain(quest_id, side)[1]) or sides
                skill = db.table("Quest", quest_id, QUEST_SKILL, row)
                reputation = db.table("Quest", quest_id, QUEST_REPUTATION, row)
                info = {
                    "name": clean(row.get(QUEST_NAME)),
                    "zone": zone,
                    "faction": sides if len(sides) == 1 else "",
                    "classes": row.get(QUEST_CLASSES) or 0,
                    "level": min(row.get(QUEST_REQ_LEVEL) or 0, 255),
                    "chains": [sorted(chain(quest_id, side)[0]) for side in sides],
                    "skill": skill[0] if skill and skill[0] else None,
                    "reputation": reputation if reputation and reputation[0] else None,
                }
            quest_cache[quest_id] = info
        return quest_cache[quest_id]

    def obj(object_id):
        if object_id not in object_cache:
            row = db.row("Object", object_id)
            object_cache[object_id] = row and clean(row.get(OBJECT_NAME)) and {
                "name": clean(row.get(OBJECT_NAME)),
                "zone": row.get(OBJECT_ZONE) or 0,
            } or None
        return object_cache[object_id]

    buckets = {}
    used = {"Q": set(), "N": set(), "O": set()}
    counts = {"Q": 0, "V": 0, "D": 0, "O": 0, "Z": 0}

    for item_id in db.ids("Item"):
        row = db.row("Item", item_id)
        if not row or row.get(ITEM_CLASS) not in GEAR_CLASSES:
            continue
        req = row.get(ITEM_REQ_LEVEL) or 0
        made_for = min(MAX_LEVEL, (row.get(ITEM_LEVEL) or 0) - MADE_FOR)

        def opens(level):
            """The level a source opens at: its own, or see MADE_FOR."""
            return made_for if level <= 1 and made_for - level > FAR_OVER else level

        sources = []  # (code, id, level a player can first get it from this source, factions it is open to)

        for quest_id in db.table("Item", item_id, ITEM_QUESTS, row) or ():
            q = quest(quest_id)
            if q:
                sources.append(("Q", quest_id, opens(max(req, q["level"])), q["faction"] or "AH"))

        vendors = db.table("Item", item_id, ITEM_VENDORS, row) or ()
        seen_factions = set()
        for npc_id in vendors:
            n = npc(npc_id)
            # One vendor per faction is enough to send anyone somewhere.
            if n and n["friendly"] not in seen_factions:
                seen_factions.add(n["friendly"])
                sources.append(("V", npc_id, opens(req), n["friendly"] or "AH"))

        droppers = db.table("Item", item_id, ITEM_NPCS, row) or ()
        if len(droppers) <= MAX_DROPPERS:
            for npc_id in droppers:
                n = npc(npc_id)
                if n:
                    sources.append(("D", npc_id, opens(max(req, n["level"] - DROP_LEVEL_SLACK)), "AH"))
        else:
            known = [npc(npc_id) for npc_id in droppers]
            areas = {n["zone"] for n in known if n}
            if all(known) and len(areas) == 1 and min(areas) > 0:
                least = max(0, min(99, min(n["level"] for n in known)))
                sources.append(("Z", min(areas) * 100 + least, opens(max(req, least - DROP_LEVEL_SLACK)), "AH"))

        objects = db.table("Item", item_id, ITEM_OBJECTS, row) or ()
        if len(objects) <= MAX_DROPPERS:
            for object_id in objects:
                if obj(object_id):
                    sources.append(("O", object_id, opens(req), "AH"))

        sources = [s for s in sources if s[2] <= MAX_LEVEL][:MAX_SOURCES]
        if not sources:
            continue
        for code, source_id, _, _ in sources:
            counts[code] += 1
            if code != "Z":
                used["Q" if code == "Q" else "O" if code == "O" else "N"].add(source_id)
        # The level each faction can first get it. Where they differ the item
        # goes in both buckets, so that neither side finds it listed for a
        # level long before a source of its own opens.
        levels = {
            max(1, min(s[2] for s in sources if side in s[3]))
            for side in "AH" if any(side in s[3] for s in sources)
        }
        entry = f"{item_id}:" + ",".join(f"{code}{source_id}" for code, source_id, _, _ in sources)
        for level in levels:
            buckets.setdefault(level, []).append(entry)

    out = [
        "-- GENERATED by pipeline/build_data.py. Do not edit.",
        "--",
        "-- Item sources derived from QuestieDB (https://github.com/Questie/QuestieDB),",
        f"-- build {db.meta.get('X-BUILD-COMMIT', 'unknown')}. See LICENSE.",
        "-- Gear made with a profession is from the item database of the wowsims/forever",
        "-- simulator (https://github.com/wowsims/forever), used under its MIT license.",
        "local _, ns = ...",
        "",
        "-- The QuestieDB this was built from. An installed one that is not older is read in its place.",
        f"ns.questieVersion, ns.questieBuild = {lua_string(db.meta.get('Version', ''))}, "
        f"{lua_string(db.meta.get('X-BUILD-COMMIT', ''))}",
        "",
        "-- [level a player can first get it] = \"itemID:source,source;...\"",
        "-- source = Q<questID> | V<vendor npcID> | D<dropping npcID> | O<objectID>",
        "ns.items = {",
    ]
    for level in sorted(buckets):
        out.append(f"[{level}]={lua_string(';'.join(buckets[level]))},")
    out += ["}", "", "-- [npcID] = \"name^areaID^friendly faction (A, H, AH or empty)^level\"", "ns.npcs = {"]
    for npc_id in sorted(used["N"]):
        n = npc_cache[npc_id]
        out.append(f"[{npc_id}]={lua_string('^'.join((n['name'], str(n['zone']), n['friendly'], str(n['level']))))},")
    out += [
        "}",
        "",
        "-- [questID] = \"name^areaID^faction (A, H or empty)^class mask^required level^quests to do first\"",
        "-- and for a quest that asks for either \"^skill line of a profession^factionID:standing with it\".",
        "-- Where the quests to do first are others for each side they are \"the Alliance's/the Horde's\".",
        "ns.quests = {",
    ]
    for quest_id in sorted(used["Q"]):
        q = quest_cache[quest_id]
        out.append(f"[{quest_id}]={lua_string(quest_row(q))},")
    out += ["}", "", "-- [objectID] = \"name^areaID\"", "ns.objects = {"]
    for object_id in sorted(used["O"]):
        o = object_cache[object_id]
        out.append(f"[{object_id}]={lua_string('^'.join((o['name'], str(o['zone']))))},")
    out += [
        "}",
        "",
        "-- [level it can first be worn] = \"itemID:source;...\", for gear made with a profession",
        "-- source = C<profession, by the simulator's number for it>",
        "ns.crafts = {",
    ]
    for level in sorted(crafts):
        out.append(f"[{level}]={lua_string(';'.join(crafts[level]))},")
    out += [
        "}",
        "",
        "-- The gear a recipe teaches to make, \"recipe itemID:itemID;...\", and the gear a crafting",
        "-- spell makes, as a trainer teaches it, \"spellID:itemID;...\".",
        f"ns.recipes = {lua_string(';'.join(f'{r}:{i}' for r, i in sorted(by_recipe.items())))}",
        f"ns.craftSpells = {lua_string(';'.join(f'{r}:{i}' for r, i in sorted(by_spell.items())))}",
        "",
        "-- [the enchant's number in an item's link] = what it adds, for the enchants that add stats.",
        "ns.enchants = {",
        *(f"[{effect}]={{{','.join(f'{stat}={value:g}' for stat, value in sorted(stats.items()))}}},"
          for effect, stats in sorted(enchants.items()) if stats),
        "}",
        "",
        "-- Gear of raids and other content the game has yet to release: never offered.",
        f"ns.unreleased = {lua_string(','.join(map(str, unreleased)))}",
        "-- The zones of that content, by areaID: nothing in them is a source.",
        f"ns.unreleasedZones = {lua_string(','.join(map(str, closed)))}",
        "",
    ]

    OUT.write_text("\n".join(out), encoding="utf-8", newline="\n")
    items = len({entry.split(":")[0] for b in buckets.values() for entry in b})
    print(f"{OUT.name}: {items} items, {OUT.stat().st_size / 1024:.0f} KB")
    print(f"sources: {counts}  npcs {len(used['N'])}  quests {len(used['Q'])}  objects {len(used['O'])}")
    chained = [max(map(len, quest_cache[q]["chains"])) for q in used["Q"] if any(quest_cache[q]["chains"])]
    print(f"quests in a chain: {len(chained)}, longest {max(chained, default=0) + 1}")
    print(f"recipes: {len(by_recipe)}  crafting spells: {len(by_spell)}")
    print(f"made with a profession: {sum(map(len, crafts.values()))}  yet to be released: {len(unreleased)}, in zones {closed}")


if __name__ == "__main__":
    build(QuestieDB(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_TOC), sys.argv[2] if len(sys.argv) > 2 else None)
