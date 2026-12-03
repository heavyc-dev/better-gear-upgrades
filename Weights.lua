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
-- Healers are measured with the simulator too, another way. One casting
-- without pause is out of mana well inside a fight, and one who never ran out
-- would have no use for mana, so a healer is worth the mean of the two over
-- a fight of three minutes: the healing done with mana that never runs out,
-- and the healing the mana there is pays for, the pool and what is
-- regenerated while casting. A weight is what a point adds to that, over
-- what a point of healing adds: haste adds to the first half only, mana to
-- the second only, healing and crit to both. The priests are the
-- simulator's builds. The paladin, the shaman and the druid cast a rotation
-- written for this, the last two in the priest's gear, and the druid's heals
-- are ours, pipeline/sim/druid_heals.go: the simulator has none.
--
-- A simulation of damage or healing cannot value staying alive, so these are
-- set by hand:
--   STA and ARMOR on damage specs: 0.6 and 0.02 of an attack power point, or
--       0.3 of a spell damage point. STA on healers: 0.3 of a healing point.
--   RDPS on wand users: 1.
--
-- A tank is worth how long they last and how much threat they make, half
-- each: how long is health over the damage the simulator's boss does them a
-- second, unhealed. A weight is the share a point adds to the one and to the
-- other, halved and summed, over the same for a point of stamina, so a piece
-- 2% better makes the tank last 4% longer, or make 4% more threat, or 2% of
-- each. A paladin's intellect and mana regeneration are the mean of alone
-- and in a raid, as a caster's are.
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
-- Fury with a two-hander: told from the other by what is in the main hand.
local FURY_2H = { AP = 1, STR = 2, AGI = 2.02, HIT = 3.49, CRIT = 2.93, HASTE = 2.15, EXP = 0.38, MDPS = 11.96,
    STA = 0.6, ARMOR = 0.02 }
local PROTECTION = { STA = 1, STR = 0.34, AGI = 0.47, AP = 0.16, HIT = 0.52, CRIT = 0.23, HASTE = 0.13, EXP = 1.12,
    DEF = 0.6, DODGE = 0.42, PARRY = 0.34, BV = 0.48, ARMOR = 0.04, MDPS = 0.68 }

-- A crit gives a paladin mana back and Holy Shock again sooner.
local HOLY_PALADIN = { HEAL = 1, SCRIT = 1.93, HASTE = 1.15, INT = 1.14, SPI = 0.28, MP5 = 1.37, STA = 0.3 }
-- A paladin's threat is Holy Shield's as much as the weapon's: block more, and mana to keep casting.
local PROTECTION_PALADIN = { STA = 1, STR = 0.13, AGI = 0.39, AP = 0.06, INT = 0.55, DMG = 0.32, HOLY = 0.32, MP5 = 0.9, HIT = 0.55,
    CRIT = 0.11, HASTE = 0.1, EXP = 0.79, DEF = 0.81, DODGE = 0.36, PARRY = 0.3, BLOCK = 0.73, BV = 0.12, ARMOR = 0.03,
    MDPS = 0.8 }
local RETRIBUTION = { AP = 1, STR = 2.2, AGI = 2.16, INT = 2.07, DMG = 2.17, HOLY = 2.17, PIERCE = 0.63, HIT = 5.49,
    CRIT = 3.29, HASTE = 1.58, EXP = 4.02, MDPS = 14.21, STA = 0.6, ARMOR = 0.02 }

-- Each tree on the simulator's site's build for it, all three ranged. Attack
-- power on gear is ranged attack power too, and is worth what that is.
-- Intellect and mana regeneration are as measured alone, not the mean with a
-- raid: a hunter with no one's buffs is out of mana inside a minute, and with
-- the mean a change of gear came to a quarter to a half more than was said.
-- They are measured on a gain. A loss costs more, by up to half again.
local HUNTER_BM = { AGI = 1, INT = 1.43, RAP = 0.36, AP = 0.36, HIT = 1.29, CRIT = 1, HASTE = 0.47, MP5 = 1, RDPS = 2.96,
    STA = 0.2, ARMOR = 0.01 }
local HUNTER_MM = { AGI = 1, INT = 2, RAP = 0.38, AP = 0.38, HIT = 1.17, CRIT = 0.87, HASTE = 0.57, MP5 = 1.42, RDPS = 3.5,
    STA = 0.2, ARMOR = 0.01 }
local HUNTER_SV = { AGI = 1, INT = 1.62, RAP = 0.34, AP = 0.34, HIT = 1, CRIT = 0.76, HASTE = 0.57, MP5 = 1.22, RDPS = 3.13,
    STA = 0.2, ARMOR = 0.01 }

-- Each tree on the simulator's site's build for it: Mutilate, Sinister Strike with a slow main hand, Hemorrhage.
local ASSASSINATION = { AP = 1, STR = 1, AGI = 1.83, HIT = 1.17, CRIT = 1.72, HASTE = 0.93, EXP = 1.76, MDPS = 7.2,
    ODPS = 3.44, STA = 0.6, ARMOR = 0.02 }
local COMBAT = { AP = 1, STR = 1, AGI = 1.62, HIT = 1.22, CRIT = 1.28, HASTE = 0.86, EXP = 1.49, MDPS = 10.01,
    ODPS = 3.27, STA = 0.6, ARMOR = 0.02 }
local SUBTLETY = { AP = 1, STR = 1, AGI = 1.59, HIT = 0.96, CRIT = 1.22, HASTE = 0.56, EXP = 1.33, MDPS = 7.78,
    ODPS = 2.38, STA = 0.6, ARMOR = 0.02 }

local DISCIPLINE = { HEAL = 1, SCRIT = 0.48, HASTE = 0.99, INT = 0.83, SPI = 0.48, MP5 = 1.53, STA = 0.3 }
local HOLY = { HEAL = 1, SCRIT = 0.46, HASTE = 0.75, INT = 0.71, SPI = 0.66, MP5 = 1.28, STA = 0.3 }
local SHADOW = { DMG = 1, SHADOW = 1, PIERCE = 2.03, SHIT = 1, SCRIT = 0.84, INT = 0.4, SPI = 0.14, MP5 = 0.28,
    STA = 0.3, RDPS = 1 }

local ELEMENTAL = { DMG = 1, FIRE = 0.12, NATURE = 0.88, PIERCE = 1.75, SHIT = 1.16, SCRIT = 0.62, HASTE = 0.4,
    INT = 0.62, SPI = 0.19, MP5 = 0.54, STA = 0.3 }
local ENHANCEMENT = { AP = 1, STR = 2, AGI = 1.32, INT = 3.42, DMG = 1.42, FIRE = 0.62, NATURE = 0.8, PIERCE = 2.43,
    HIT = 5.95, CRIT = 2.7, HASTE = 1.72, EXP = 3.87, MDPS = 13.98, STA = 0.6, ARMOR = 0.02 }
local RESTORATION_SHAMAN = { HEAL = 1, SCRIT = 0.58, HASTE = 1.42, INT = 0.85, SPI = 0.47, MP5 = 1.51, STA = 0.3 }

local ARCANE_MAGE = { DMG = 1, ARCANE = 0.89, FIRE = 0.11, PIERCE = 2.08, SHIT = 0.74, SCRIT = 0.58, HASTE = 0.42,
    INT = 1.13, SPI = 0.34, MP5 = 0.4, STA = 0.3, RDPS = 1 }
local FIRE_MAGE = { DMG = 1, ARCANE = 0.11, FIRE = 0.89, PIERCE = 1.76, SHIT = 0.83, SCRIT = 0.53, HASTE = 0.24,
    INT = 0.38, SPI = 0.09, MP5 = 0.14, STA = 0.3, RDPS = 1 }
-- A Fire mage with the Frost talents for Frostfire Bolt: haste is worth three times what it is to the other.
local FROSTFIRE_MAGE = { DMG = 1, FIRE = 1, PIERCE = 1.67, SHIT = 0.77, SCRIT = 0.64, HASTE = 0.78, INT = 0.33,
    SPI = 0.14, MP5 = 0.11, STA = 0.3, RDPS = 1 }
local FROST_MAGE = { DMG = 1, FROST = 1, PIERCE = 1.66, SHIT = 0.89, SCRIT = 0.48, HASTE = 0.91, INT = 0.37,
    SPI = 0.17, MP5 = 0.39, STA = 0.3, RDPS = 1 }
-- More stamina than other casters by hand: health is a warlock's mana.
local AFFLICTION = { DMG = 1, SHADOW = 0.92, FIRE = 0.09, PIERCE = 0.79, SHIT = 0.64, SCRIT = 0.59, HASTE = 0.57,
    INT = 0.41, SPI = 0.11, MP5 = 0.25, STA = 0.5, RDPS = 1 }
-- With Wrack, the last talent of the tree.
local AFFLICTION_WRACK = { DMG = 1, SHADOW = 1, PIERCE = 0.16, SHIT = 0.53, SCRIT = 0.56, HASTE = 0.34, INT = 0.28,
    MP5 = 0.14, STA = 0.5, RDPS = 1 }
-- A Demonology warlock's damage is fire with the imp and shadow with the
-- succubus: one set for each, told apart by which of the two demons has its
-- talent, and the mean of them for a warlock with neither or both.
local DEMONOLOGY_FIRE = { DMG = 1, SHADOW = 0.24, FIRE = 0.84, PIERCE = 1.02, SHIT = 0.99, SCRIT = 0.51, HASTE = 0.48,
    INT = 0.38, SPI = 0.05, MP5 = 0.24, STA = 0.5, RDPS = 1 }
local DEMONOLOGY_SHADOW = { DMG = 1, SHADOW = 0.82, FIRE = 0.2, PIERCE = 0.93, SHIT = 0.97, SCRIT = 0.54, HASTE = 0.58,
    INT = 0.47, SPI = 0.11, MP5 = 0.33, STA = 0.5, RDPS = 1 }
local DEMONOLOGY = { DMG = 1, SHADOW = 0.53, FIRE = 0.52, PIERCE = 0.98, SHIT = 0.98, SCRIT = 0.53, HASTE = 0.53,
    INT = 0.43, SPI = 0.08, MP5 = 0.28, STA = 0.5, RDPS = 1 }
local DESTRUCTION = { DMG = 1, SHADOW = 0.34, FIRE = 0.68, PIERCE = 1.07, SHIT = 0.94, SCRIT = 0.57, HASTE = 0.53,
    INT = 0.41, SPI = 0.1, MP5 = 0.29, STA = 0.5, RDPS = 1 }

local BALANCE = { DMG = 1, ARCANE = 0.62, NATURE = 0.38, PIERCE = 1.44, SHIT = 0.85, SCRIT = 0.56, HASTE = 0.72,
    INT = 0.2, SPI = 0.01, MP5 = 0.06, STA = 0.3 }
-- Cat. A druid with most points in Feral is scored as a cat, not a bear.
local FERAL = { AP = 1, STR = 2.2, AGI = 2.34, HIT = 1.3, CRIT = 1.91, HASTE = 0.67, EXP = 1.25, MDPS = 7.37,
    STA = 0.6, ARMOR = 0.02 }
-- Bear: the same tree as a tank. Talents do not tell a bear from a cat, so the player says: see ns.Specs.
local FERAL_BEAR = { STA = 1, STR = 0.37, AGI = 0.46, AP = 0.18, HIT = 0.39, CRIT = 0.31, HASTE = 0.15, EXP = 0.83,
    DEF = 0.72, DODGE = 0.32, ARMOR = 0.11 }
local RESTORATION_DRUID = { HEAL = 1, SCRIT = 0.85, HASTE = 2.17, INT = 1.08, SPI = 0.69, MP5 = 1.88, STA = 0.3 }

-- The stat each set's scores are counted in: a point is worth one point of
-- that stat. The sets above are in the simulator's scale for each spec,
-- which is not always that; ns.WeightsFor rescales them.
local UNIT = {
    AP = { ARMS, FURY, FURY_2H, RETRIBUTION, ASSASSINATION, COMBAT, SUBTLETY, ENHANCEMENT, FERAL },
    AGI = { HUNTER_BM, HUNTER_MM, HUNTER_SV },
    STA = { PROTECTION, PROTECTION_PALADIN, FERAL_BEAR },
    DMG = { SHADOW, ELEMENTAL, ARCANE_MAGE, FIRE_MAGE, FROSTFIRE_MAGE, FROST_MAGE, AFFLICTION, AFFLICTION_WRACK,
        DEMONOLOGY, DEMONOLOGY_FIRE, DEMONOLOGY_SHADOW, DESTRUCTION, BALANCE },
    HEAL = { HOLY_PALADIN, DISCIPLINE, HOLY, RESTORATION_SHAMAN, RESTORATION_DRUID },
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
-- A healer's is the same in healing, mana counted as it is for the weights,
-- and a tank's in lasting and threat: one over the share of its worth a point
-- of stamina adds.
local BASE = {
    [ARMS] = 435, [FURY] = 620, [FURY_2H] = 425, [PROTECTION] = 125,
    [HOLY_PALADIN] = 1075, [PROTECTION_PALADIN] = 130, [RETRIBUTION] = 1410,
    [HUNTER_BM] = 635, [HUNTER_MM] = 375, [HUNTER_SV] = 350,
    [ASSASSINATION] = 1090, [COMBAT] = 560, [SUBTLETY] = 700,
    [DISCIPLINE] = 945, [HOLY] = 665, [SHADOW] = 645,
    [ELEMENTAL] = 355, [ENHANCEMENT] = 1440, [RESTORATION_SHAMAN] = 1040,
    [ARCANE_MAGE] = 435, [FIRE_MAGE] = 410, [FROSTFIRE_MAGE] = 260, [FROST_MAGE] = 345,
    [AFFLICTION] = 155, [AFFLICTION_WRACK] = 150, [DEMONOLOGY] = 235, [DEMONOLOGY_FIRE] = 270, [DEMONOLOGY_SHADOW] = 205, [DESTRUCTION] = 200,
    [BALANCE] = 270, [FERAL] = 1170, [FERAL_BEAR] = 400, [RESTORATION_DRUID] = 1885,
}

-- How BASE grows with level, as { level, the share of BASE a character of
-- that level is worth }, straight between them. Without one, evenly: what a
-- melee or a hunter is with nothing on is their own strength and agility,
-- which a level adds about the same of each time.
-- A caster or a healer is their spells, and those grow faster the higher the
-- level: a spell's damage or healing with no gear behind it, over what a point
-- of spell power adds to it, is at 30 under a third of what it is at 60, not
-- half. From the game's rows for each rank of Fireball, Frostbolt, Shadow
-- Bolt, Lightning Bolt, Starfire, Healing Touch, Healing Wave and Holy Light
-- at the level it is learned, which agree to within a few hundredths: see
-- pipeline/sim/levels_test.go.
local SPELL_GROWTH = { { 1, 0.07 }, { 10, 0.12 }, { 20, 0.19 }, { 30, 0.3 }, { 40, 0.46 }, { 50, 0.68 }, { 60, 1 } }
local GROWTH = { DMG = SPELL_GROWTH, HEAL = SPELL_GROWTH }

-- A tank's worth is known better than by BASE: half of it is how long they
-- last, which is their health over the damage they take, so a point of
-- stamina adds half the share of their health that it adds. The health a
-- point of worth is, which is half the health a point of stamina gives the
-- simulator's build: 15, and 18 a bear in its form. The character's health
-- over this is what they are worth at any level and in any gear, see Whole in
-- Score.lua, where BASE is right only near the build it was measured on.
local LIFE = { [PROTECTION] = 7.5, [PROTECTION_PALADIN] = 7.5, [FERAL_BEAR] = 9 }

-- Where more of a stat stops being worth what it was: hit and expertise,
-- and for a few specs crit.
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
-- A tank's are measured the same way, on what the tank is worth: expertise
-- is worth about half past 65, when attacks can no longer be dodged, and
-- nothing past 140, when they cannot be parried either.
--
-- Crit is worth the same to the last point for most. A Retribution paladin's
-- is worth less the more there is, across the whole of what gear carries,
-- and a dual wielder's falls off far past what gear before raids has.
local EXPERTISE_CAP = { { 65, 1 } }
local TANK_EXPERTISE = { { 65, 1 }, { 140, 0.55 } }
local ROGUE_CRIT = { { 390, 1 }, { math.huge, 0.6 } }
local CAPS = {
    [ARMS] = { HIT = { { 60, 1 } }, EXP = EXPERTISE_CAP },
    [FURY] = { HIT = { { 80, 1 }, { 170, 0.68 }, { math.huge, 0.35 } }, EXP = EXPERTISE_CAP,
        CRIT = { { 240, 1 }, { 340, 0.8 }, { math.huge, 0.6 } } },
    [FURY_2H] = { HIT = { { 60, 1 } }, EXP = { { 25, 1 } } },
    [PROTECTION] = { HIT = { { 80, 1 }, { math.huge, 0.06 } }, EXP = TANK_EXPERTISE },
    [PROTECTION_PALADIN] = { HIT = { { 50, 1 }, { 140, 0.17 } }, EXP = TANK_EXPERTISE },
    [FERAL_BEAR] = { HIT = { { 40, 1 } }, EXP = { { 65, 1 }, { 140, 0.45 } } },
    [RETRIBUTION] = { HIT = { { 70, 1 }, { 160, 0.1 } }, EXP = EXPERTISE_CAP,
        CRIT = { { 50, 1.3 }, { 100, 1.15 }, { 150, 1 }, { math.huge, 0.85 } } },
    [HUNTER_BM] = { HIT = { { 60, 1 } } }, [HUNTER_MM] = { HIT = { { 60, 1 } } },
    [HUNTER_SV] = { HIT = { { 30, 1 } } },
    [ASSASSINATION] = { HIT = { { 80, 1.6 }, { math.huge, 1 } }, EXP = EXPERTISE_CAP, CRIT = ROGUE_CRIT },
    [COMBAT] = { HIT = { { 30, 1.35 }, { 220, 1 } }, EXP = { { 45, 1 } }, CRIT = ROGUE_CRIT },
    [SUBTLETY] = { HIT = { { 30, 1.75 }, { 220, 1 } }, EXP = EXPERTISE_CAP, CRIT = ROGUE_CRIT },
    [SHADOW] = { SHIT = { { 120, 1 } } },
    [ELEMENTAL] = { SHIT = { { 120, 1 } } },
    [ENHANCEMENT] = { HIT = { { 60, 1 }, { 150, 0.28 } }, EXP = EXPERTISE_CAP },
    [ARCANE_MAGE] = { SHIT = { { 110, 1 } } }, [FIRE_MAGE] = { SHIT = { { 110, 1 } } },
    [FROSTFIRE_MAGE] = { SHIT = { { 40, 1.5 }, { 110, 1 } } }, [FROST_MAGE] = { SHIT = { { 110, 1 } } },
    [AFFLICTION] = { SHIT = { { 120, 1 } } }, [AFFLICTION_WRACK] = { SHIT = { { 120, 1 } } },
    [DEMONOLOGY] = { SHIT = { { 90, 1 }, { 160, 0.8 } } }, [DEMONOLOGY_FIRE] = { SHIT = { { 90, 1 }, { 160, 0.85 } } },
    [DEMONOLOGY_SHADOW] = { SHIT = { { 90, 1 }, { 160, 0.72 } } },
    [DESTRUCTION] = { SHIT = { { 120, 1 } } },
    [BALANCE] = { SHIT = { { 120, 1 } } },
    [FERAL] = { HIT = { { 60, 1 } }, EXP = EXPERTISE_CAP },
}

-- A tree whose builds are too unlike for one set of weights has one for each,
-- told apart by a talent. VARIANT[class][tree] is given rank(definitionID),
-- the points in the talent the client knows by that number, and the points
-- spent in each tree, and answers the set for the build or nothing.
local WRACK, IMPROVED_IMP, IMPROVED_SAYAAD = 135440, 135439, 135432
-- A Fire mage casts Frostfire Bolt with this many points in Frost.
local FROSTFIRE_POINTS = 11
local VARIANT = {
    WARRIOR = { [2] = function(_, _, build) return build.twoHand and FURY_2H end },
    WARLOCK = {
        [1] = function(rank) return rank(WRACK) > 0 and AFFLICTION_WRACK end,
        [2] = function(rank)
            local imp, sayaad = rank(IMPROVED_IMP), rank(IMPROVED_SAYAAD)
            return (imp > sayaad and DEMONOLOGY_FIRE) or (sayaad > imp and DEMONOLOGY_SHADOW)
        end,
    },
    MAGE = { [2] = function(_, spent) return (spent[3] or 0) >= FROSTFIRE_POINTS and FROSTFIRE_MAGE end },
}
-- The same sets by name, for pipeline/measure_worth.py.
local NAMED = { wrack = AFFLICTION_WRACK, fire = DEMONOLOGY_FIRE, shadow = DEMONOLOGY_SHADOW, frostfire = FROSTFIRE_MAGE,
    bear = FERAL_BEAR, twohand = FURY_2H }

-- Per class: one weight set per talent tree, in the talent window's tab order;
-- `default`, the tree assumed until a talent point is spent; the trees'
-- names; and `more`, the specs talents do not tell from a tree's own, each a
-- name and its set's name in NAMED. Those are scored only when chosen.
local CLASS_WEIGHTS = {
    WARRIOR = { ARMS, FURY, PROTECTION, default = 1, names = { "Arms", "Fury", "Protection" } },
    PALADIN = { HOLY_PALADIN, PROTECTION_PALADIN, RETRIBUTION, default = 3,
        names = { "Holy", "Protection", "Retribution" } },
    HUNTER = { HUNTER_BM, HUNTER_MM, HUNTER_SV, default = 1, names = { "Beast Mastery", "Marksmanship", "Survival" } },
    ROGUE = { ASSASSINATION, COMBAT, SUBTLETY, default = 2, names = { "Assassination", "Combat", "Subtlety" } },
    PRIEST = { DISCIPLINE, HOLY, SHADOW, default = 3, names = { "Discipline", "Holy", "Shadow" } },
    SHAMAN = { ELEMENTAL, ENHANCEMENT, RESTORATION_SHAMAN, default = 2,
        names = { "Elemental", "Enhancement", "Restoration" } },
    MAGE = { ARCANE_MAGE, FIRE_MAGE, FROST_MAGE, default = 3, names = { "Arcane", "Fire", "Frost" } },
    WARLOCK = { AFFLICTION, DEMONOLOGY, DESTRUCTION, default = 1,
        names = { "Affliction", "Demonology", "Destruction" } },
    DRUID = { BALANCE, FERAL, RESTORATION_DRUID, default = 2, names = { "Balance", "Feral", "Restoration" },
        more = { { key = "bear", name = "Feral (Bear)" } } },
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
-- MDPS = weight, ODPS = weight, RDPS = weight, LIFE = see LIFE above,
-- GROWTH = see GROWTH above, BASE = what the character is worth at level 60 with
-- no gear, CAPS = the stats that stop being worth what they were, each as
-- { keys = its GetItemStats keys, weight = its weight, stretches = see CAPS
-- above } and with no weight under its keys }, scaled so that a point of the
-- stat scores are counted in is worth 1.
-- Nil for a class this addon does not know. `build` is the character's
-- talents, { rank = function(definitionID), spent = { points in each tree },
-- twoHand = whether the main hand holds a two-hander },
-- for the trees that have a set for each of several builds: see VARIANT.
local expanded = {}
function ns.WeightsFor(class, tree, build)
    local sets = CLASS_WEIGHTS[class]
    if not sets then return nil end
    local short = sets[tree] or sets[sets.default]
    local variant = VARIANT[class] and VARIANT[class][tree]
    if type(build) == "string" then
        short = NAMED[build] or short
    elseif build and variant then
        short = variant(build.rank, build.spent, build) or short
    end
    local weights = expanded[short]
    if not weights then
        local unit = unitOf[short]
        local caps = CAPS[short] or {}
        weights = { BASE = BASE[short] or 0, LIFE = LIFE[short], GROWTH = GROWTH[unit], CAPS = {} }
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

-- The specs a class can be scored as, in the order to offer them:
-- { { key = , name = }, ... }. A key is a talent tree's number, or the name of
-- one of the class's other specs, which ns.WeightsFor takes as its build.
function ns.Specs(class)
    local sets, specs = CLASS_WEIGHTS[class], {}
    for tree, name in ipairs(sets and sets.names or {}) do specs[tree] = { key = tree, name = name } end
    for _, spec in ipairs(sets and sets.more or {}) do specs[#specs + 1] = spec end
    return specs
end

-- The name of one of those, or of the tree assumed when `key` is nil.
function ns.SpecName(class, key)
    local sets = CLASS_WEIGHTS[class]
    if not sets then return nil end
    for _, spec in ipairs(sets.more or {}) do
        if spec.key == key then return spec.name end
    end
    return sets.names[sets[key] and key or sets.default]
end
