-- Reads what an item's tooltip says that the client does not list as a stat:
-- an "Equip:" effect worth a known amount of a stat, and the bonuses of a set.
-- The effects are known by their English wording, so in another language
-- they count for nothing, as every effect did before.
--
-- An effect that is not a stat, a chance on hit, something to use, or an
-- "Equip:" line of no known wording, is said to be there: what such a piece
-- is worth cannot be told from its stats, and nothing is claimed of it.
local _, ns = ...

-- One of the client's format strings as a pattern: "(%d) Set: %s" is matched
-- by "(2) Set: +40 Attack Power." and gives 2 and the bonus.
local function Pattern(format)
    local pattern = format:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    pattern = pattern:gsub("%%%d+%%%$", "%%")  -- a numbered argument, "%1$d"
    pattern = pattern:gsub("%%d", "(%%d+)")
    pattern = pattern:gsub("%%s", "(.+)")
    return "^" .. pattern .. "$"
end
ns.Pattern = Pattern

local EQUIP = Pattern((ITEM_SPELL_TRIGGER_ONEQUIP or "Equip:") .. " %s")
-- How the lines of an effect that is used, and of one that has a chance on a hit, begin.
local USE, PROC = ITEM_SPELL_TRIGGER_ONUSE or "Use:", ITEM_SPELL_TRIGGER_ONPROC or "Chance on hit:"
-- "Feralheart Raiment (2/8)": the set, and how many of its pieces are worn.
local SET_NAME = Pattern(ITEM_SET_NAME or "%s (%d/%d)")
-- A bonus the player has, and one that takes that many pieces.
local SET_ACTIVE = Pattern(ITEM_SET_BONUS or "Set: %s")
local SET_GRAY = Pattern(ITEM_SET_BONUS_GRAY or "(%d) Set: %s")

local CRIT, SPELL_CRIT = "ITEM_MOD_CRIT_RATING_SHORT", "ITEM_MOD_CRIT_SPELL_RATING_SHORT"
local HIT, SPELL_HIT = "ITEM_MOD_HIT_RATING_SHORT", "ITEM_MOD_HIT_SPELL_RATING_SHORT"
local POWER = "ITEM_MOD_SPELL_POWER_SHORT"
local DAMAGE, HEALING = "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE_SHORT"
-- The stats that are one thing said several ways. When the client lists any
-- of them for an item, an effect that reads as one of them is that same
-- stat, not more of it.
local MELEE_CRIT, RANGED_HIT = "ITEM_MOD_CRIT_MELEE_RATING_SHORT", "ITEM_MOD_HIT_RANGED_RATING_SHORT"
local CRITS = { CRIT, SPELL_CRIT, MELEE_CRIT, "ITEM_MOD_CRIT_RANGED_RATING_SHORT" }
local HITS = { HIT, SPELL_HIT, "ITEM_MOD_HIT_MELEE_RATING_SHORT", RANGED_HIT }
local AP, EXPERTISE, HASTE = "ITEM_MOD_ATTACK_POWER_SHORT", "ITEM_MOD_EXPERTISE_RATING_SHORT", "ITEM_MOD_HASTE_RATING_SHORT"
local SPELLS = { POWER, DAMAGE, HEALING }

local N = "(%d+%.?%d*)"
-- { how the effect begins, in lower case, the stats it is one of, the stat it
-- gives and how much of it for each 1 it says, and the same for a second
-- number }. The wordings are those of the items on Wowhead's Forever pages.
-- The weights are per point of rating, and an effect gives a chance in
-- percent: the ratings to a percent at level 60 are the simulator's
-- (wowsims/forever, sim/core/base_stats_auto_gen.go).
local RULES = {
    { "^improves your chance to get a critical strike by " .. N .. "%%", CRITS, CRIT, 14 },
    { "^improves your chance to get a critical strike with spells by " .. N .. "%%", CRITS, SPELL_CRIT, 14 },
    { "^improves your chance to hit by " .. N .. "%%", HITS, HIT, 10 },
    { "^improves your chance to hit with spells by " .. N .. "%%", HITS, SPELL_HIT, 10 },
    { "^improves your chance to hit with ranged weapons by " .. N .. "%%", HITS, RANGED_HIT, 10 },
    { "^improves your chance to get a critical strike with melee attacks by " .. N .. "%%", CRITS, MELEE_CRIT, 14 },
    { "^improves your chance to get a critical strike with melee and ranged attacks by " .. N .. "%%", CRITS,
        MELEE_CRIT, 14 },
    { "^reduces chance to be dodged or parried by " .. N .. "%%", nil, EXPERTISE, 10 },
    { "^reduces the chance for your melee attacks to be dodged or parried by " .. N .. "%%", nil, EXPERTISE, 10 },
    { "^increases your attack speed and casting speed by " .. N .. "%%", nil, HASTE, 10 },
    { "^increases your chance to dodge an attack by " .. N .. "%%", nil, "ITEM_MOD_DODGE_RATING_SHORT", 12 },
    { "^increases your chance to parry an attack by " .. N .. "%%", nil, "ITEM_MOD_PARRY_RATING_SHORT", 15 },
    { "^increases your chance to block attacks with a shield by " .. N .. "%%", nil, "ITEM_MOD_BLOCK_RATING_SHORT", 5 },
    { "^increases the block value of your shield by " .. N, nil, "ITEM_MOD_BLOCK_VALUE_SHORT", 1 },
    { "^increased defense %+" .. N, nil, "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", 1 },
    { "^%+" .. N .. " ranged attack power", nil, "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", 1 },
    { "^%+" .. N .. " attack power in cat, bear, and dire bear forms only", nil, AP, 1 },
    { "^%+" .. N .. " attack power", nil, AP, 1 },
    { "^increases attack power by " .. N .. " for both you and your pet", nil, AP, 1 },
    { "^restores " .. N .. " mana per 5 sec", nil, "ITEM_MOD_MANA_REGENERATION_SHORT", 1 },
    { "^increases damage and healing done by magical spells and effects by up to " .. N, SPELLS, POWER, 1 },
    { "^increases healing done by up to " .. N .. " and damage done by up to " .. N
        .. " for all magical spells and effects", SPELLS, HEALING, 1, DAMAGE, 1 },
    { "^increases healing done by spells and effects by up to " .. N, SPELLS, HEALING, 1 },
    { "^increases healing done by magical spells and effects by up to " .. N, SPELLS, HEALING, 1 },
    { "^increases damage done by magical spells and effects by up to " .. N, SPELLS, DAMAGE, 1 },
    { "^%+" .. N .. " strength", nil, "ITEM_MOD_STRENGTH_SHORT", 1 },
    { "^%+" .. N .. " agility", nil, "ITEM_MOD_AGILITY_SHORT", 1 },
    { "^%+" .. N .. " stamina", nil, "ITEM_MOD_STAMINA_SHORT", 1 },
    { "^%+" .. N .. " intellect", nil, "ITEM_MOD_INTELLECT_SHORT", 1 },
    { "^%+" .. N .. " spirit", nil, "ITEM_MOD_SPIRIT_SHORT", 1 },
    { "^increased spirit %+" .. N, nil, "ITEM_MOD_SPIRIT_SHORT", 1 },
    { "^%+" .. N .. " armor", nil, "RESISTANCE0_NAME", 1 },
}

-- An effect is the stat it begins as when it ends there or goes on to a new
-- sentence, "This effect is tripled in forests". One that goes on otherwise
-- is the stat with a condition, "+30 Attack Power against Undead", and is
-- not counted, but for "+12 Attack Power, doubled against Undead targets":
-- that one is the stat, and more of it at times.
local function Ends(rest)
    return rest == "" or rest:find("^%.") or rest:find("^ this effect") or rest:find("^, doubled against")
end

-- Damage to one school of magic and spell penetration are stats of this
-- addon's own naming, see Weights.lua.
for _, school in ipairs({ "arcane", "fire", "frost", "holy", "nature", "shadow" }) do
    table.insert(RULES, { "^increases damage done by " .. school .. " spells and effects by up to " .. N, nil,
        "SCHOOL_" .. school:upper(), 1 })
end
table.insert(RULES, { "^your spells pierce " .. N .. " magical resistances?", nil, "SPELL_PIERCING", 1 })
table.insert(RULES, { "^decreases the magical resistances of your spell targets by " .. N, nil, "SPELL_PIERCING", 1 })

-- A line that is a stat with no "Equip:" before it. What a random suffix adds
-- is printed so, "+11 Spell Damage" of one "of Magic" and "+8 Spell Healing",
-- and the client does not list it; a few of an item's own stats are too, which
-- it does. Only these wordings are read so: a line of strength or stamina is
-- a stat the client lists. The suffixes are the simulator's, and of their
-- wordings only those two are known from the game: the rest are as the game
-- has worded them before.
-- A rule with a seventh value gives both its stats the one number it says.
local PLAIN = {
    { "^%+" .. N .. " spell damage", SPELLS, DAMAGE, 1 },
    { "^%+" .. N .. " spell healing", SPELLS, HEALING, 1 },
    { "^%+" .. N .. " healing spells", SPELLS, HEALING, 1 },
    { "^%+" .. N .. " healing", SPELLS, HEALING, 1 },
    { "^%+" .. N .. " damage and healing spells", SPELLS, DAMAGE, 1, HEALING, 1, true },
    { "^%+" .. N .. " spell damage and healing", SPELLS, DAMAGE, 1, HEALING, 1, true },
    { "^%+" .. N .. " healing and %+" .. N .. " spell damage", SPELLS, HEALING, 1, DAMAGE, 1 },
    { "^%+" .. N .. " attack power", nil, AP, 1 },
    { "^%+" .. N .. " ranged attack power", nil, "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", 1 },
    { "^%+" .. N .. " defense rating", nil, "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", 1 },
    { "^%+" .. N .. " defense", nil, "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", 1 },
    { "^%+" .. N .. " block value", nil, "ITEM_MOD_BLOCK_VALUE_SHORT", 1 },
    { "^%+" .. N .. " mana every 5 seconds", nil, "ITEM_MOD_MANA_REGENERATION_SHORT", 1 },
    { "^%+" .. N .. " mana every 5 sec", nil, "ITEM_MOD_MANA_REGENERATION_SHORT", 1 },
    { "^%+" .. N .. " mana per 5 seconds", nil, "ITEM_MOD_MANA_REGENERATION_SHORT", 1 },
    { "^%+" .. N .. " mana per 5 sec", nil, "ITEM_MOD_MANA_REGENERATION_SHORT", 1 },
}
for _, school in ipairs({ "arcane", "fire", "frost", "holy", "nature", "shadow" }) do
    table.insert(PLAIN, { "^%+" .. N .. " " .. school .. " spell damage", nil, "SCHOOL_" .. school:upper(), 1 })
end

-- "Equip:" effects that do nothing for what a character is worth in a fight:
-- a piece is no harder to judge for having one.
local IDLE = {
    "^restores %d+ health per 5 sec", "^restores %d+ health every 5 sec", "^%+%d+ %a+ resistance",
    "^increases your lockpicking skill", "^increased fishing", "^increased mining", "^increased herbalism",
    "^increased skinning", "^fishing skill", "^increases swim speed", "^allows underwater breathing",
    "^increases mount speed", "^increases your effective stealth level", "^increases your stealth detection",
}

-- Add to `stats` what an effect is worth in stats, when it is one that is
-- known. `listed` holds the stats the client lists for the item, and `rules`
-- the wordings to know it by, RULES without. Returns whether the effect is
-- of a known wording, a stat under a condition or an idle one among them.
local function Add(stats, effect, listed, rules)
    effect = effect:lower()
    local begun = false
    for _, rule in ipairs(rules or RULES) do
        local first, second, rest = effect:match(rule[1] .. "(.*)$")
        if not rule[5] or rule[7] then second, rest = first, second end
        if first and Ends(rest) then
            for _, stat in ipairs(listed and (rule[2] or { rule[3] }) or {}) do
                if listed[stat] then return true end
            end
            stats[rule[3]] = (stats[rule[3]] or 0) + first * rule[4]
            if rule[5] then stats[rule[5]] = (stats[rule[5]] or 0) + second * rule[6] end
            return true
        elseif first then
            -- Perhaps the stat with a condition, counted for nothing and with
            -- nothing hidden, unless a wording further on is the whole of it.
            begun = true
        end
    end
    if begun then return true end
    for _, idle in ipairs(IDLE) do
        if effect:find(idle) then return true end
    end
    return false
end

-- How many pieces each bonus of a set takes, as far as tooltips have shown
-- it: [set name] = { [the bonus, as a tooltip words it] = pieces }. A bonus
-- the player has is shown with no number, so the numbers are learned from
-- the bonuses a tooltip shows gray: on a piece seen before enough of its set
-- was worn, or on one worn with too few for them. They never change, and are
-- kept between sessions, since with the whole set on no tooltip shows them.
local function Thresholds()
    local db = ns.DB()
    db.setBonuses = db.setBonuses or {}
    return db.setBonuses
end

local function Learn(name, bonus, pieces)
    local thresholds = Thresholds()
    thresholds[name] = thresholds[name] or {}
    thresholds[name][bonus] = pieces
end

-- How many pieces of the set `name` its bonus `bonus` takes. Nil while no
-- tooltip has shown it.
function ns.SetBonusPieces(name, bonus)
    local known = Thresholds()[name]
    return known and known[bonus]
end

-- What an item's tooltip adds to the stats the client lists for it.
--   stats, set, plain, unscored = ns.Effects(tooltipData, listed)
-- unscored is true for a piece with an effect that is no stat: see the top.
-- stats is { [GetItemStats key] = amount } for its "Equip:" effects. plain is
-- the same for the lines that are a stat with no "Equip:", see PLAIN: an
-- enchant's line reads as one of those too, so they are kept apart. set is
-- nil for a piece of no set, and otherwise { name = the set's, active = the
-- stats of the bonuses the player has, last = those of the last of them,
-- bonuses = { { text = a bonus the player has, as the tooltip words it,
-- stats = its stats }, ... } in the order the tooltip lists them, next =
-- those of the bonuses one more piece would bring, later = { [pieces] =
-- those of the bonuses that take that many, more than one more } }.
function ns.Effects(tooltipData, listed)
    local stats, set, plain, unscored = {}, nil, {}, nil
    for _, line in ipairs(tooltipData and tooltipData.lines or {}) do
        local text = line.leftText or ""
        local effect = text:match(EQUIP)
        local name, worn = text:match(SET_NAME)
        if effect then
            if not Add(stats, effect, listed) then unscored = true end
        elseif text:sub(1, #USE) == USE or text:sub(1, #PROC) == PROC then
            unscored = true
        elseif not set and text:find("^%+") then
            Add(plain, text, listed, PLAIN)
        elseif name and not set then
            set = { name = name, worn = tonumber(worn), active = {}, bonuses = {}, next = {}, later = {} }
        elseif set then
            local pieces, bonus = text:match(SET_GRAY)
            if pieces then
                pieces = tonumber(pieces)
                Learn(set.name, bonus, pieces)
                if pieces == set.worn + 1 then
                    Add(set.next, bonus)
                elseif pieces > set.worn + 1 then
                    set.later[pieces] = set.later[pieces] or {}
                    Add(set.later[pieces], bonus)
                end
            else
                bonus = text:match(SET_ACTIVE)
                if bonus then
                    set.last = {}
                    Add(set.last, bonus)
                    Add(set.active, bonus)
                    set.bonuses[#set.bonuses + 1] = { text = bonus, stats = set.last }
                end
            end
        end
    end
    return stats, set, plain, unscored
end
