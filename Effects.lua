-- Reads what an item's tooltip says that the client does not list as a stat:
-- an "Equip:" effect worth a known amount of a stat, and the bonuses of a set.
-- The effects are known by their English wording, so in another language
-- they count for nothing, as every effect did before.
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

local EQUIP = Pattern((ITEM_SPELL_TRIGGER_ONEQUIP or "Equip:") .. " %s")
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
local CRITS = { CRIT, SPELL_CRIT, "ITEM_MOD_CRIT_MELEE_RATING_SHORT", "ITEM_MOD_CRIT_RANGED_RATING_SHORT" }
local HITS = { HIT, SPELL_HIT, "ITEM_MOD_HIT_MELEE_RATING_SHORT", "ITEM_MOD_HIT_RANGED_RATING_SHORT" }
local SPELLS = { POWER, DAMAGE, HEALING }

local N = "(%d+%.?%d*)"
-- { the effect in lower case, the stats it is one of, the stat it gives and
-- how much of it for each 1 it says, and the same for a second number }.
-- The weights are per point of rating, and an effect gives a chance in
-- percent: the ratings to a percent at level 60 are the simulator's
-- (wowsims/forever, sim/core/base_stats_auto_gen.go).
local RULES = {
    { "^improves your chance to get a critical strike by " .. N .. "%%", CRITS, CRIT, 14 },
    { "^improves your chance to get a critical strike with spells by " .. N .. "%%", CRITS, SPELL_CRIT, 14 },
    { "^improves your chance to hit by " .. N .. "%%", HITS, HIT, 10 },
    { "^improves your chance to hit with spells by " .. N .. "%%", HITS, SPELL_HIT, 10 },
    { "^increases your chance to dodge an attack by " .. N .. "%%", nil, "ITEM_MOD_DODGE_RATING_SHORT", 12 },
    { "^increases your chance to parry an attack by " .. N .. "%%", nil, "ITEM_MOD_PARRY_RATING_SHORT", 15 },
    { "^increases your chance to block attacks with a shield by " .. N .. "%%", nil, "ITEM_MOD_BLOCK_RATING_SHORT", 5 },
    { "^increases the block value of your shield by " .. N, nil, "ITEM_MOD_BLOCK_VALUE_SHORT", 1 },
    { "^increased defense %+" .. N, nil, "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", 1 },
    { "^%+" .. N .. " ranged attack power", nil, "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", 1 },
    { "^%+" .. N .. " attack power", nil, "ITEM_MOD_ATTACK_POWER_SHORT", 1 },
    { "^restores " .. N .. " mana per 5 sec", nil, "ITEM_MOD_MANA_REGENERATION_SHORT", 1 },
    { "^increases damage and healing done by magical spells and effects by up to " .. N, SPELLS, POWER, 1 },
    { "^increases healing done by up to " .. N .. " and damage done by up to " .. N
        .. " for all magical spells and effects", SPELLS, HEALING, 1, DAMAGE, 1 },
    { "^increases healing done by spells and effects by up to " .. N, SPELLS, HEALING, 1 },
    { "^%+" .. N .. " strength", nil, "ITEM_MOD_STRENGTH_SHORT", 1 },
    { "^%+" .. N .. " agility", nil, "ITEM_MOD_AGILITY_SHORT", 1 },
    { "^%+" .. N .. " stamina", nil, "ITEM_MOD_STAMINA_SHORT", 1 },
    { "^%+" .. N .. " intellect", nil, "ITEM_MOD_INTELLECT_SHORT", 1 },
    { "^%+" .. N .. " spirit", nil, "ITEM_MOD_SPIRIT_SHORT", 1 },
    { "^%+" .. N .. " armor", nil, "RESISTANCE0_NAME", 1 },
}

-- Add to `stats` what an effect is worth in stats, when it is one that is
-- known. `listed` holds the stats the client lists for the item.
local function Add(stats, effect, listed)
    effect = effect:lower()
    for _, rule in ipairs(RULES) do
        local first, second = effect:match(rule[1])
        if first then
            for _, stat in ipairs(listed and (rule[2] or { rule[3] }) or {}) do
                if listed[stat] then return end
            end
            stats[rule[3]] = (stats[rule[3]] or 0) + first * rule[4]
            if rule[5] then stats[rule[5]] = (stats[rule[5]] or 0) + second * rule[6] end
            return
        end
    end
end

-- What an item's tooltip adds to the stats the client lists for it.
--   stats, set = ns.Effects(tooltipData, listed)
-- stats is { [GetItemStats key] = amount } for its "Equip:" effects. set is
-- nil for a piece of no set, and otherwise { name = the set's, active = the
-- stats of the bonuses the player has, last = those of the last of them,
-- next = those of the bonuses one more piece would bring }.
function ns.Effects(tooltipData, listed)
    local stats, set = {}, nil
    for _, line in ipairs(tooltipData and tooltipData.lines or {}) do
        local text = line.leftText or ""
        local effect = text:match(EQUIP)
        local name, worn = text:match(SET_NAME)
        if effect then
            Add(stats, effect, listed)
        elseif name and not set then
            set = { name = name, worn = tonumber(worn), active = {}, next = {} }
        elseif set then
            local pieces, bonus = text:match(SET_GRAY)
            if pieces then
                if tonumber(pieces) == set.worn + 1 then Add(set.next, bonus) end
            else
                bonus = text:match(SET_ACTIVE)
                if bonus then
                    set.last = {}
                    Add(set.last, bonus)
                    Add(set.active, bonus)
                end
            end
        end
    end
    return stats, set
end
