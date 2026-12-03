-- What each class can equip and how much each stat is worth to each talent tree.
local _, ns = ...

-- Short name -> the C_Item.GetItemStats keys it stands for. Forever has one
-- hit and one crit stat for melee and spells alike; the older split keys are
-- listed too in case an item still carries them.
local STAT_KEYS = {
    STR = { "ITEM_MOD_STRENGTH_SHORT" },
    AGI = { "ITEM_MOD_AGILITY_SHORT" },
    STA = { "ITEM_MOD_STAMINA_SHORT" },
    INT = { "ITEM_MOD_INTELLECT_SHORT" },
    SPI = { "ITEM_MOD_SPIRIT_SHORT" },
    AP = { "ITEM_MOD_ATTACK_POWER_SHORT" },
    RAP = { "ITEM_MOD_RANGED_ATTACK_POWER_SHORT" },
    DMG = { "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_POWER_SHORT" },
    HEAL = { "ITEM_MOD_SPELL_HEALING_DONE_SHORT", "ITEM_MOD_SPELL_POWER_SHORT" },
    CRIT = { "ITEM_MOD_CRIT_RATING_SHORT", "ITEM_MOD_CRIT_MELEE_RATING_SHORT", "ITEM_MOD_CRIT_RANGED_RATING_SHORT" },
    HIT = { "ITEM_MOD_HIT_RATING_SHORT", "ITEM_MOD_HIT_MELEE_RATING_SHORT", "ITEM_MOD_HIT_RANGED_RATING_SHORT" },
    SCRIT = { "ITEM_MOD_CRIT_RATING_SHORT", "ITEM_MOD_CRIT_SPELL_RATING_SHORT" },
    SHIT = { "ITEM_MOD_HIT_RATING_SHORT", "ITEM_MOD_HIT_SPELL_RATING_SHORT" },
    HASTE = { "ITEM_MOD_HASTE_RATING_SHORT" },
    EXP = { "ITEM_MOD_EXPERTISE_RATING_SHORT" },
    MP5 = { "ITEM_MOD_MANA_REGENERATION_SHORT", "ITEM_MOD_POWER_REGEN0_SHORT" },
    DEF = { "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT" },
    DODGE = { "ITEM_MOD_DODGE_RATING_SHORT" },
    PARRY = { "ITEM_MOD_PARRY_RATING_SHORT" },
    BLOCK = { "ITEM_MOD_BLOCK_RATING_SHORT" },
    BV = { "ITEM_MOD_BLOCK_VALUE_SHORT" },
    ARMOR = { "RESISTANCE0_NAME" },
    -- Damage to one school of magic, and resistance the player's spells get
    -- through. The client has no stat of these that is known here: they are
    -- read from the tooltip, see Effects.lua, under names of this addon's own.
    ARCANE = { "SCHOOL_ARCANE" }, FIRE = { "SCHOOL_FIRE" }, FROST = { "SCHOOL_FROST" },
    HOLY = { "SCHOOL_HOLY" }, NATURE = { "SCHOOL_NATURE" }, SHADOW = { "SCHOOL_SHADOW" },
    PIERCE = { "SPELL_PIERCING" },
}
-- Weapon damage per second is worth a different amount in the main hand, the
-- off hand and the ranged slot, so these stay as their own entries: ns.Score
-- picks one by slot.
local DPS_WEIGHTS = { MDPS = true, ODPS = true, RDPS = true }
ns.DPS_KEY = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT"

-- What a point of each stat is worth, in the scale of each spec's own stat.
-- Hit, crit, haste and the like are per point of rating, which is the unit
-- the client reports them in (1% crit is 14).
--
-- Damage weights are measured with the wowsims/forever simulator (MIT,
-- https://github.com/wowsims/forever), see pipeline/measure_worth.py, in the
-- one situation all of this addon's numbers are for: the simulator's default
-- build for the spec at level 60, with no buffs from others and no
-- consumables, against a boss, in fights of 45 to 90 seconds. A weight is the
-- DPS a point of the stat adds over the DPS a point of the spec's own stat
-- adds. The simulator's published weights are for a raid, buffed and with
-- mana to spare, where hit and haste are worth more than they are alone.
--
-- Intellect, spirit and mana regeneration are the exception: how much they
-- are worth turns on whether the fight outlasts the mana, far more than
-- anything else does. Theirs is the mean of what they are worth alone, as
-- above, and what they are worth in a raid.
--
-- Damage to one school is worth the share of the spec's damage that is of
-- that school, and PIERCE is spell penetration against a boss. A stat the
-- simulator finds to cost damage, as haste does a Shadow priest, has no
-- weight rather than one below nothing.
--
-- A simulation of damage cannot value staying alive, so these are set by hand:
--   STA and ARMOR on damage specs: 0.6 and 0.02 of an attack power point, or
--       0.3 of a spell damage point.
--   RDPS on wand users: 1.
-- Healers and tanks are not measured here. The priests' are the simulator's
-- published weights, a Protection warrior's too, and sets marked "estimate"
-- follow the nearest of those.
--
-- The simulator and its published weights are used under its license:
--   MIT License. Copyright (c) 2022 wowsims team.
--   Permission is hereby granted, free of charge, to any person obtaining a
--   copy of this software and associated documentation files (the
--   "Software"), to deal in the Software without restriction, including
--   without limitation the rights to use, copy, modify, merge, publish,
--   distribute, sublicense, and/or sell copies of the Software, and to permit
--   persons to whom the Software is furnished to do so, subject to the
--   following conditions: The above copyright notice and this permission
--   notice shall be included in all copies or substantial portions of the
--   Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.
local ARMS = { AP = 1, STR = 2, AGI = 1.71, HIT = 3.45, CRIT = 2.48, HASTE = 2.78, EXP = 0.89, MDPS = 15.08,
    STA = 0.6, ARMOR = 0.02 }
local FURY = { AP = 1, STR = 2, AGI = 1.71, HIT = 2.43, CRIT = 2.46, HASTE = 1.17, EXP = 1.02, MDPS = 7.55,
    ODPS = 4.32, STA = 0.6, ARMOR = 0.02 }
local PROTECTION = { STA = 1.15, STR = 0.62, AGI = 0.66, AP = 0.27, HIT = 0.04, CRIT = 0.43, HASTE = 0.17,
    EXP = 2.35, DEF = 0.53, DODGE = 0.29, PARRY = 0.26, BV = 0.76, ARMOR = 0.06, MDPS = 1.42 }

-- Estimate: Holy priest, with a paladin's taste for crit.
local HOLY_PALADIN = { HEAL = 1, SCRIT = 0.5, HASTE = 0.3, INT = 0.35, SPI = 0.1, MP5 = 0.6, STA = 0.3 }
-- Estimate: Protection warrior, plus the spell damage a paladin holds threat with.
local PROTECTION_PALADIN = { STA = 1.15, STR = 0.62, AGI = 0.66, AP = 0.27, INT = 0.2, DMG = 0.3, HIT = 0.04,
    CRIT = 0.43, HASTE = 0.17, EXP = 2.35, DEF = 0.53, DODGE = 0.29, PARRY = 0.26, BV = 0.76, ARMOR = 0.06,
    MDPS = 1.42 }
local RETRIBUTION = { AP = 1, STR = 2.2, AGI = 2.16, INT = 2.07, DMG = 2.17, HOLY = 2.17, PIERCE = 0.63, HIT = 5.49,
    CRIT = 3.29, HASTE = 1.58, EXP = 4.02, MDPS = 14.21, STA = 0.6, ARMOR = 0.02 }

-- The simulator's ranged build, for all three trees.
local HUNTER = { AGI = 1, INT = 1.54, RAP = 0.31, AP = 0.14, HIT = 1.18, CRIT = 0.87, HASTE = 0.58, MP5 = 1,
    RDPS = 2.38, STA = 0.2, ARMOR = 0.01 }

-- The simulator's one build, for all three trees.
local ROGUE = { AP = 1, STR = 1, AGI = 1.55, HIT = 1.04, CRIT = 1.14, HASTE = 0.83, EXP = 1.35, MDPS = 7.85,
    ODPS = 2.31, STA = 0.6, ARMOR = 0.02 }
local ASSASSINATION, COMBAT, SUBTLETY = ROGUE, ROGUE, ROGUE

local DISCIPLINE = { HEAL = 1, SCRIT = 0.7, HASTE = 0.15, INT = 0.2, SPI = 0.15, MP5 = 0.4, STA = 0.3 }
local HOLY = { HEAL = 1, SCRIT = 0.3, HASTE = 0.5, INT = 0.35, SPI = 0.3, MP5 = 0.6, STA = 0.3 }
local SHADOW = { DMG = 1, SHADOW = 1, PIERCE = 2.03, SHIT = 1, SCRIT = 0.84, INT = 0.4, SPI = 0.14, MP5 = 0.28,
    STA = 0.3, RDPS = 1 }

local ELEMENTAL = { DMG = 1, FIRE = 0.12, NATURE = 0.88, PIERCE = 1.75, SHIT = 1.16, SCRIT = 0.62, HASTE = 0.4,
    INT = 0.62, SPI = 0.19, MP5 = 0.54, STA = 0.3 }
local ENHANCEMENT = { AP = 1, STR = 2, AGI = 1.32, INT = 3.42, DMG = 1.42, FIRE = 0.62, NATURE = 0.8, PIERCE = 2.43,
    HIT = 5.95, CRIT = 2.7, HASTE = 1.72, EXP = 3.87, MDPS = 13.98, STA = 0.6, ARMOR = 0.02 }
-- Estimate: Holy priest, with less use for spirit.
local RESTORATION_SHAMAN = { HEAL = 1, SCRIT = 0.3, HASTE = 0.5, INT = 0.35, SPI = 0.1, MP5 = 0.8, STA = 0.3 }

local ARCANE_MAGE = { DMG = 1, ARCANE = 0.89, FIRE = 0.11, PIERCE = 2.08, SHIT = 0.74, SCRIT = 0.58, HASTE = 0.42,
    INT = 1.13, SPI = 0.34, MP5 = 0.4, STA = 0.3, RDPS = 1 }
local FIRE_MAGE = { DMG = 1, ARCANE = 0.11, FIRE = 0.89, PIERCE = 1.76, SHIT = 0.83, SCRIT = 0.53, HASTE = 0.24,
    INT = 0.38, SPI = 0.09, MP5 = 0.14, STA = 0.3, RDPS = 1 }
local FROST_MAGE = { DMG = 1, FROST = 1, PIERCE = 1.66, SHIT = 0.89, SCRIT = 0.48, HASTE = 0.91, INT = 0.37,
    SPI = 0.17, MP5 = 0.39, STA = 0.3, RDPS = 1 }
-- Affliction and Demonology have two builds each in the simulator, which
-- differ most in the school they cast: theirs are the mean of the two.
-- More stamina than other casters by hand: health is a warlock's mana.
local AFFLICTION = { DMG = 1, SHADOW = 0.96, FIRE = 0.05, PIERCE = 0.48, SHIT = 0.59, SCRIT = 0.58, HASTE = 0.46,
    INT = 0.34, SPI = 0.06, MP5 = 0.2, STA = 0.5, RDPS = 1 }
local DEMONOLOGY = { DMG = 1, SHADOW = 0.53, FIRE = 0.52, PIERCE = 0.98, SHIT = 0.98, SCRIT = 0.53, HASTE = 0.53,
    INT = 0.43, SPI = 0.08, MP5 = 0.28, STA = 0.5, RDPS = 1 }
local DESTRUCTION = { DMG = 1, SHADOW = 0.34, FIRE = 0.68, PIERCE = 1.07, SHIT = 0.94, SCRIT = 0.57, HASTE = 0.53,
    INT = 0.41, SPI = 0.1, MP5 = 0.29, STA = 0.5, RDPS = 1 }

local BALANCE = { DMG = 1, ARCANE = 0.62, NATURE = 0.38, PIERCE = 1.44, SHIT = 0.85, SCRIT = 0.56, HASTE = 0.72,
    INT = 0.2, SPI = 0.01, MP5 = 0.06, STA = 0.3 }
-- Cat. A druid with most points in Feral is scored as a cat, not a bear.
local FERAL = { AP = 1, STR = 2.2, AGI = 2.34, HIT = 1.3, CRIT = 1.91, HASTE = 0.67, EXP = 1.25, MDPS = 7.37,
    STA = 0.6, ARMOR = 0.02 }

-- The stat each set's scores are counted in, so that a score reads as so
-- much of something the player knows: a point is worth one point of that
-- stat. The sets above are in the simulator's scale for each spec, which is
-- not always that; ns.WeightsFor rescales them.
local UNIT = {
    AP = { ARMS, FURY, RETRIBUTION, ASSASSINATION, COMBAT, SUBTLETY, ENHANCEMENT, FERAL },
    AGI = { HUNTER },
    STA = { PROTECTION, PROTECTION_PALADIN },
    DMG = { SHADOW, ELEMENTAL, ARCANE_MAGE, FIRE_MAGE, FROST_MAGE, AFFLICTION, DEMONOLOGY, DESTRUCTION, BALANCE },
    HEAL = { HOLY_PALADIN, DISCIPLINE, HOLY, RESTORATION_SHAMAN },
}
-- The client's own name for each of those stats, where it has one.
local UNIT_NAME = {
    AP = ITEM_MOD_ATTACK_POWER_SHORT or "Attack Power",
    AGI = ITEM_MOD_AGILITY_SHORT or "Agility",
    STA = ITEM_MOD_STAMINA_SHORT or "Stamina",
    DMG = ITEM_MOD_SPELL_POWER_SHORT or ITEM_MOD_SPELL_DAMAGE_DONE_SHORT or "Spell Power",
    HEAL = ITEM_MOD_SPELL_HEALING_DONE_SHORT or "Healing",
}
local unitOf = {}
for unit, sets in pairs(UNIT) do
    for _, set in ipairs(sets) do unitOf[set] = unit end
end

-- What a level 60 character is worth before any gear, in points of the stat
-- its scores are counted in: its own stats, its talents, the damage its
-- spells and swings do with no gear behind them. A gain over this and the
-- score of what is worn is the gain's true share of the character's damage.
--
-- Measured with the simulator in the situation the weights are for, see
-- pipeline/measure_worth.py: the DPS of its default build for the spec over
-- the DPS one more point of the stat adds is what the whole character is worth in
-- points; less this addon's score of that build's gear and enchants, this is
-- left.
-- Estimates, where the simulator has no build to measure: a healer as the
-- casters come out on average, a tank from the health it has unclothed.
local BASE = {
    [ARMS] = 435, [FURY] = 620, [PROTECTION] = 300,
    [HOLY_PALADIN] = 340, [PROTECTION_PALADIN] = 300, [RETRIBUTION] = 1485,
    [HUNTER] = 550,
    [ROGUE] = 655,
    [DISCIPLINE] = 340, [HOLY] = 340, [SHADOW] = 645,
    [ELEMENTAL] = 355, [ENHANCEMENT] = 1440, [RESTORATION_SHAMAN] = 340,
    [ARCANE_MAGE] = 435, [FIRE_MAGE] = 410, [FROST_MAGE] = 345,
    [AFFLICTION] = 155, [DEMONOLOGY] = 235, [DESTRUCTION] = 200,
    [BALANCE] = 270, [FERAL] = 1170,
}

-- Where more of a stat stops being worth what it was: hit and expertise.
-- For each, { { rating on gear up to which this holds, the share of the
-- stat's weight a point is worth }, ... }, and nothing past the last. The
-- weight is that of the stretch the simulator's build is in, so that one is 1.
--
-- Measured with the simulator on each default build, unbuffed, as the DPS
-- each ten more rating adds from none to 240: a caster's hit is worth the
-- same to a point and then nothing; a melee's drops when its special attacks
-- can no longer miss and again when its swings cannot; expertise ends for all
-- at 65. The ratings are what gear must carry given the build's talents: a
-- character with fewer talents for hit than the build has, or more, meets
-- the cap later or sooner than this says.
-- Estimate, with no build to measure: a tank's expertise.
local EXPERTISE_CAP = { { 65, 1 } }
local ROGUE_HIT = { { 50, 1.9 }, { 235, 1 } }
local CAPS = {
    [ARMS] = { HIT = { { 60, 1 } }, EXP = EXPERTISE_CAP },
    [FURY] = { HIT = { { 80, 1 }, { 170, 0.68 }, { math.huge, 0.35 } }, EXP = EXPERTISE_CAP },
    [PROTECTION] = { EXP = EXPERTISE_CAP }, [PROTECTION_PALADIN] = { EXP = EXPERTISE_CAP },
    [RETRIBUTION] = { HIT = { { 70, 1 }, { 160, 0.1 } }, EXP = EXPERTISE_CAP },
    [HUNTER] = { HIT = { { 60, 1 } } },
    [ROGUE] = { HIT = ROGUE_HIT, EXP = EXPERTISE_CAP },
    [SHADOW] = { SHIT = { { 120, 1 } } },
    [ELEMENTAL] = { SHIT = { { 120, 1 } } },
    [ENHANCEMENT] = { HIT = { { 60, 1 }, { 150, 0.28 } }, EXP = EXPERTISE_CAP },
    [ARCANE_MAGE] = { SHIT = { { 110, 1 } } }, [FIRE_MAGE] = { SHIT = { { 110, 1 } } },
    [FROST_MAGE] = { SHIT = { { 110, 1 } } },
    [AFFLICTION] = { SHIT = { { 120, 1 } } }, [DEMONOLOGY] = { SHIT = { { 160, 1 } } },
    [DESTRUCTION] = { SHIT = { { 120, 1 } } },
    [BALANCE] = { SHIT = { { 120, 1 } } },
    [FERAL] = { HIT = { { 60, 1 } }, EXP = EXPERTISE_CAP },
}

-- Per class: one weight set per talent tree, in the talent window's tab order;
-- `default`, the tree assumed until a talent point is spent; and the trees'
-- names.
local CLASS_WEIGHTS = {
    WARRIOR = { ARMS, FURY, PROTECTION, default = 1, names = { "Arms", "Fury", "Protection" } },
    PALADIN = { HOLY_PALADIN, PROTECTION_PALADIN, RETRIBUTION, default = 3,
        names = { "Holy", "Protection", "Retribution" } },
    HUNTER = { HUNTER, HUNTER, HUNTER, default = 1, names = { "Beast Mastery", "Marksmanship", "Survival" } },
    ROGUE = { ASSASSINATION, COMBAT, SUBTLETY, default = 2, names = { "Assassination", "Combat", "Subtlety" } },
    PRIEST = { DISCIPLINE, HOLY, SHADOW, default = 3, names = { "Discipline", "Holy", "Shadow" } },
    SHAMAN = { ELEMENTAL, ENHANCEMENT, RESTORATION_SHAMAN, default = 2,
        names = { "Elemental", "Enhancement", "Restoration" } },
    MAGE = { ARCANE_MAGE, FIRE_MAGE, FROST_MAGE, default = 3, names = { "Arcane", "Fire", "Frost" } },
    WARLOCK = { AFFLICTION, DEMONOLOGY, DESTRUCTION, default = 1,
        names = { "Affliction", "Demonology", "Destruction" } },
    -- Estimate for Restoration: Holy priest.
    DRUID = { BALANCE, FERAL, HOLY, default = 2, names = { "Balance", "Feral", "Restoration" } },
}

-- Armor subclass (1 cloth, 2 leather, 3 mail, 4 plate) a class wears, and the
-- level its heaviest type unlocks at. Below that level it wears one lighter.
local ARMOR = {
    WARRIOR = { 4, 40 }, PALADIN = { 4, 40 }, HUNTER = { 3, 40 }, SHAMAN = { 3, 40 },
    ROGUE = { 2 }, DRUID = { 2 }, PRIEST = { 1 }, MAGE = { 1 }, WARLOCK = { 1 },
}
-- Other armor subclasses: 6 shield, 7 libram, 8 idol, 9 totem.
local SPECIAL_ARMOR = {
    [6] = { WARRIOR = true, PALADIN = true, SHAMAN = true },
    [7] = { PALADIN = true },
    [8] = { DRUID = true },
    [9] = { SHAMAN = true },
}
-- Weapon subclasses: 0/1 axe, 2 bow, 3 gun, 4/5 mace, 6 polearm, 7/8 sword,
-- 10 staff, 13 fist, 15 dagger, 16 thrown, 18 crossbow, 19 wand.
local WEAPONS = {
    WARRIOR = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18 },
    PALADIN = { 0, 1, 4, 5, 6, 7, 8 },
    HUNTER = { 0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 16, 18 },
    ROGUE = { 0, 2, 3, 4, 7, 13, 15, 16, 18 },
    PRIEST = { 4, 10, 15, 19 },
    SHAMAN = { 0, 1, 4, 5, 10, 13, 15 },
    MAGE = { 7, 10, 15, 19 },
    WARLOCK = { 7, 10, 15, 19 },
    DRUID = { 4, 5, 10, 13, 15 },
}
for class, list in pairs(WEAPONS) do
    local set = {}
    for _, subclass in ipairs(list) do set[subclass] = true end
    WEAPONS[class] = set
end

local ITEM_CLASS_WEAPON, ITEM_CLASS_ARMOR = 2, 4

-- Whether this class, at this level, can equip an item of this type.
function ns.CanEquip(class, level, itemClass, subclass, equipLoc)
    if itemClass == ITEM_CLASS_WEAPON then
        return WEAPONS[class] and WEAPONS[class][subclass] or false
    elseif itemClass ~= ITEM_CLASS_ARMOR then
        return false
    end
    if SPECIAL_ARMOR[subclass] then return SPECIAL_ARMOR[subclass][class] or false end
    -- Cloaks are cloth and everyone wears them. Subclass 0 is rings, necks,
    -- trinkets and off-hand frills.
    if subclass == 0 or equipLoc == "INVTYPE_CLOAK" then return true end
    local armor = ARMOR[class]
    if not armor or subclass < 1 or subclass > 4 then return false end
    local heaviest = armor[1]
    if armor[2] and level < armor[2] then heaviest = heaviest - 1 end
    return subclass <= heaviest
end

-- The weights for one talent tree of a class as { [GetItemStats key] = weight,
-- MDPS = weight, ODPS = weight, RDPS = weight, UNIT = the name of the stat
-- scores are counted in, BASE = what the character is worth at level 60 with
-- no gear, CAPS = the stats that stop being worth what they were, each as
-- { keys = its GetItemStats keys, weight = its weight, stretches = see CAPS
-- above } and with no weight under its keys }, scaled so that a point of the
-- stat scores are counted in is worth 1.
-- Nil for a class this addon does not know.
local expanded = {}
function ns.WeightsFor(class, tree)
    local sets = CLASS_WEIGHTS[class]
    if not sets then return nil end
    local short = sets[tree] or sets[sets.default]
    local weights = expanded[short]
    if not weights then
        local unit = unitOf[short]
        local caps = CAPS[short] or {}
        weights = { UNIT = UNIT_NAME[unit], BASE = BASE[short] or 0, CAPS = {} }
        for name, weight in pairs(short) do
            weight = weight / short[unit]
            if DPS_WEIGHTS[name] then
                weights[name] = weight
            elseif caps[name] then
                -- Not worth the same to the last point: counted on its own, see Score.lua.
                table.insert(weights.CAPS, { keys = STAT_KEYS[name], weight = weight, stretches = caps[name] })
            else
                for _, key in ipairs(STAT_KEYS[name]) do weights[key] = weight end
            end
        end
        expanded[short] = weights
    end
    return weights
end

-- The name of a class's talent tree, or of the one assumed when `tree` is nil.
function ns.TreeName(class, tree)
    local sets = CLASS_WEIGHTS[class]
    return sets and sets.names[sets[tree] and tree or sets.default]
end
