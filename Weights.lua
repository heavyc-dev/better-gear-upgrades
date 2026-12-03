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

-- Damage weights are the level 60 pre-raid weights published by the
-- wowsims/forever simulator (MIT, https://github.com/wowsims/forever), in its
-- own scale for each spec. Hit, crit, haste and the like are per point of
-- rating, which is the unit the client reports them in (1% crit is 14). A simulation of damage cannot value staying alive,
-- so these are set by hand, and a caster's mana stats are worth only what the
-- simulator finds them to add to damage:
--   STA and ARMOR on damage specs: 0.6 and 0.02 of an attack power point, or
--       0.3 of a spell damage point.
--   RDPS on wand users: 1.
-- Sets marked "estimate" are trees the simulator has no weights for; they
-- follow its nearest spec.
-- Damage to one school is worth the share of the spec's damage that is of
-- that school, and PIERCE is spell penetration against the simulator's
-- target, a boss: both are the simulator's too, except where marked.
--
-- The simulator's weights are used under its license:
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
local ARMS = { STR = 2.2, AGI = 1.76, AP = 1, HIT = 5.03, CRIT = 2.32, HASTE = 1.29, EXP = 1.57,
    MDPS = 16.71, STA = 0.6, ARMOR = 0.02 }
local FURY = { STR = 2.2, AGI = 1.7, AP = 1, HIT = 1.69, CRIT = 2.26, HASTE = 1.76, EXP = 2.35,
    MDPS = 12.59, ODPS = 2.66, STA = 0.6, ARMOR = 0.02 }
local PROTECTION = { STA = 1.15, STR = 0.62, AGI = 0.66, AP = 0.27, HIT = 0.04, CRIT = 0.43, HASTE = 0.17,
    EXP = 2.35, DEF = 0.53, DODGE = 0.29, PARRY = 0.26, BV = 0.76, ARMOR = 0.06, MDPS = 1.42 }

-- Estimate: Holy priest, with a paladin's taste for crit.
local HOLY_PALADIN = { HEAL = 1, SCRIT = 0.5, HASTE = 0.3, INT = 0.35, SPI = 0.1, MP5 = 0.6, STA = 0.3 }
-- Estimate: Protection warrior, plus the spell damage a paladin holds threat with.
local PROTECTION_PALADIN = { STA = 1.15, STR = 0.62, AGI = 0.66, AP = 0.27, INT = 0.2, DMG = 0.3, HIT = 0.04,
    CRIT = 0.43, HASTE = 0.17, EXP = 2.35, DEF = 0.53, DODGE = 0.29, PARRY = 0.26, BV = 0.76, ARMOR = 0.06,
    MDPS = 1.42 }
local RETRIBUTION = { STR = 2.4, AGI = 1.91, INT = 1.48, AP = 1, DMG = 1.95, HOLY = 1.59, PIERCE = 0.66,
    HIT = 7.76, CRIT = 2.74, HASTE = 3.53, EXP = 5.45, MDPS = 14.14, STA = 0.6, ARMOR = 0.02 }

-- The simulator's ranged build, for all three trees.
local HUNTER = { AGI = 1, INT = 0.64, RAP = 0.34, AP = 0.34, HIT = 1.26, CRIT = 0.87, HASTE = 0.75, MP5 = 0.41,
    RDPS = 3.29, STA = 0.2, ARMOR = 0.01 }

local ASSASSINATION = { AGI = 2.06, STR = 1.1, AP = 1, HIT = 2.8, CRIT = 2.02, HASTE = 1.93, EXP = 2.77,
    PIERCE = 0.65, MDPS = 8.44, ODPS = 4.16, STA = 0.6, ARMOR = 0.02 }
local COMBAT = { AGI = 1.96, STR = 1.1, AP = 1, HIT = 2.42, CRIT = 1.7, HASTE = 1.72, EXP = 2.55,
    PIERCE = 0.19, MDPS = 10.57, ODPS = 2.93, STA = 0.6, ARMOR = 0.02 }
local SUBTLETY = { AGI = 1.93, STR = 1.1, AP = 1, HIT = 2.12, CRIT = 1.63, HASTE = 1.43, EXP = 2.42,
    PIERCE = 0.16, MDPS = 10.47, ODPS = 2.27, STA = 0.6, ARMOR = 0.02 }

local DISCIPLINE = { HEAL = 1, SCRIT = 0.7, HASTE = 0.15, INT = 0.2, SPI = 0.15, MP5 = 0.4, STA = 0.3 }
local HOLY = { HEAL = 1, SCRIT = 0.3, HASTE = 0.5, INT = 0.35, SPI = 0.3, MP5 = 0.6, STA = 0.3 }
local SHADOW = { DMG = 1, SHADOW = 1, PIERCE = 2.49, SHIT = 1.2, SCRIT = 0.99, INT = 0.26, MP5 = 0.01,
    STA = 0.3, RDPS = 1 }

local ELEMENTAL = { DMG = 1, FIRE = 0.31, NATURE = 0.69, PIERCE = 1.81, SHIT = 1.18, SCRIT = 0.61, HASTE = 1.23,
    INT = 0.19, SPI = 0.02, MP5 = 0.04, STA = 0.3 }
local ENHANCEMENT = { STR = 2.2, AGI = 1.32, INT = 1.99, AP = 1, DMG = 1.27, FIRE = 0.69, NATURE = 0.72,
    PIERCE = 2.52, HIT = 5.2, CRIT = 2.42, HASTE = 2.81, EXP = 3.5, MDPS = 14.18, STA = 0.6, ARMOR = 0.02 }
-- Estimate: Holy priest, with less use for spirit.
local RESTORATION_SHAMAN = { HEAL = 1, SCRIT = 0.3, HASTE = 0.5, INT = 0.35, SPI = 0.1, MP5 = 0.8, STA = 0.3 }

-- The simulator publishes no weights for mages and warlocks. These are
-- measured on its default build for each tree as it measures its own, see
-- pipeline/measure_worth.py: the DPS a point of the stat adds over the DPS a
-- point of spell damage adds. Affliction and Demonology have two builds
-- each, which differ most in the school they cast: theirs are the mean.
local ARCANE_MAGE = { DMG = 1, ARCANE = 0.9, FIRE = 0.1, PIERCE = 2.6, SHIT = 1.48, SCRIT = 0.71, HASTE = 0.96,
    INT = 0.99, SPI = 0.28, MP5 = 0.29, STA = 0.3, RDPS = 1 }
local FIRE_MAGE = { DMG = 1, ARCANE = 0.12, FIRE = 0.88, PIERCE = 2.25, SHIT = 1.52, SCRIT = 0.75, HASTE = 0.28,
    INT = 0.38, SPI = 0.08, MP5 = 0.13, STA = 0.3, RDPS = 1 }
local FROST_MAGE = { DMG = 1, FROST = 1, PIERCE = 2.13, SHIT = 1.49, SCRIT = 0.6, HASTE = 1, INT = 0.5, SPI = 0.28,
    MP5 = 0.65, STA = 0.3, RDPS = 1 }
-- More stamina than other casters by hand: health is a warlock's mana.
local AFFLICTION = { DMG = 1, SHADOW = 0.96, FIRE = 0.05, PIERCE = 0.7, SHIT = 0.84, SCRIT = 0.78, HASTE = 0.6,
    INT = 0.3, SPI = 0.06, MP5 = 0.21, STA = 0.5, RDPS = 1 }
local DEMONOLOGY = { DMG = 1, SHADOW = 0.55, FIRE = 0.49, PIERCE = 1.33, SHIT = 1.36, SCRIT = 0.68, HASTE = 0.68,
    INT = 0.36, SPI = 0.08, MP5 = 0.3, STA = 0.5, RDPS = 1 }
local DESTRUCTION = { DMG = 1, SHADOW = 0.35, FIRE = 0.67, PIERCE = 1.43, SHIT = 1.11, SCRIT = 0.73, HASTE = 0.53,
    INT = 0.32, SPI = 0.11, MP5 = 0.28, STA = 0.5, RDPS = 1 }

local BALANCE = { DMG = 1, ARCANE = 0.62, NATURE = 0.38, SHIT = 1.15, SCRIT = 0.72, HASTE = 1, INT = 0.23,
    SPI = 0.02, MP5 = 0.08, STA = 0.3 }

-- Cat. A druid with most points in Feral is scored as a cat, not a bear.
local FERAL = { STR = 0.59, AGI = 0.65, AP = 0.24, HIT = 0.52, CRIT = 0.51, HASTE = 0.39, EXP = 0.49,
    MDPS = 2.14, STA = 0.15, ARMOR = 0.005 }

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
-- Measured with the simulator, see pipeline/measure_worth.py: the DPS of its
-- default build for the spec, unbuffed and with no consumables, over the DPS
-- one more point of the stat adds, is what the whole character is worth in
-- points; less this addon's score of that build's gear and enchants, this is
-- left.
-- Estimates, where the simulator has no build to measure: a healer as the
-- casters come out on average, a tank from the health it has unclothed.
local BASE = {
    [ARMS] = 255, [FURY] = 505, [PROTECTION] = 300,
    [HOLY_PALADIN] = 310, [PROTECTION_PALADIN] = 300, [RETRIBUTION] = 1025,
    [HUNTER] = 455,
    [ASSASSINATION] = 190, [COMBAT] = 190, [SUBTLETY] = 190,
    [DISCIPLINE] = 310, [HOLY] = 310, [SHADOW] = 610,
    [ELEMENTAL] = 365, [ENHANCEMENT] = 1205, [RESTORATION_SHAMAN] = 310,
    [ARCANE_MAGE] = 395, [FIRE_MAGE] = 345, [FROST_MAGE] = 265,
    [AFFLICTION] = 155, [DEMONOLOGY] = 235, [DESTRUCTION] = 205,
    [BALANCE] = 210, [FERAL] = 885,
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
    [ASSASSINATION] = { HIT = ROGUE_HIT, EXP = EXPERTISE_CAP }, [COMBAT] = { HIT = ROGUE_HIT, EXP = EXPERTISE_CAP },
    [SUBTLETY] = { HIT = ROGUE_HIT, EXP = EXPERTISE_CAP },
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
