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
-- Intellect and mana regeneration are the mean of alone and a raid, as every
-- caster's are. Alone a hunter is out of mana inside a minute and intellect is
-- worth more than agility, 1.4 to 2 a point, which put a caster's staff in a
-- hunter's hands; in a raid it is worth 0.36 and mana regeneration nothing.
local HUNTER_BM = { AGI = 1, INT = 0.9, RAP = 0.36, AP = 0.36, HIT = 1.29, CRIT = 1, HASTE = 0.47, MP5 = 0.5, RDPS = 2.96,
    STA = 0.2, ARMOR = 0.01 }
local HUNTER_MM = { AGI = 1, INT = 1.19, RAP = 0.38, AP = 0.38, HIT = 1.17, CRIT = 0.87, HASTE = 0.57, MP5 = 0.73, RDPS = 3.5,
    STA = 0.2, ARMOR = 0.01 }
local HUNTER_SV = { AGI = 1, INT = 0.98, RAP = 0.34, AP = 0.34, HIT = 1, CRIT = 0.76, HASTE = 0.57, MP5 = 0.62, RDPS = 3.13,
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
    [HUNTER_BM] = 675, [HUNTER_MM] = 440, [HUNTER_SV] = 400,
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
-- A bear is a Dire Bear from 40. Before that its form gives stamina no more
-- health than anyone's has, 15 a point.
local DIRE_BEAR_LEVEL, BEAR_LIFE = 40, 7.5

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

-- What a spec's stats are worth on the way to 60, where they are not worth
-- what they are at 60: agility gives a low level more crit a point, and a crit
-- less damage, and what a character is with nothing on is another share of it.
-- For each set, { level, what the character is worth at it with no gear, the
-- weights measured at it }, lowest level first. Between two levels, and
-- between the last and 60, a weight is straight from one to the other; below
-- the first it is the first's.
--
-- Measured with the simulator set to the level, see pipeline/level_sim.py and
-- pipeline/measure_levels.py: the spec's build as far as the level's talents
-- reach, its spells at the ranks the level has, typical gear of the level, and
-- an enemy of the level in fights of 20, 30 and 60 seconds. A tank and a
-- healer are measured as at 60, by lasting and threat and by the healing of
-- three minutes: the tank against the simulator's boss brought to the level.
-- A stat not named in a row was not measured, a damage spec's stamina and
-- armor, and is worth what it is at 60.
-- BEGIN LEVELS: written by pipeline/level_weights.py
local LEVELS = {
    [ARMS] = {
        { 20, 101, { AP = 1, STR = 2, AGI = 0.59, HIT = 0.51, CRIT = 0.36, HASTE = 0.46, EXP = 0.51, MDPS = 13.29, ODPS = 0 } },
        { 30, 406, { AP = 1, STR = 2, AGI = 1.2, HIT = 1.05, CRIT = 1.02, HASTE = 1.06, EXP = 1.05, MDPS = 12.58, ODPS = 0 } },
        { 40, 751, { AP = 1, STR = 2, AGI = 1.5, HIT = 1.67, CRIT = 1.56, HASTE = 0.93, EXP = 1.67, MDPS = 12.75, ODPS = 0 } },
        { 50, 746, { AP = 1, STR = 2, AGI = 1.48, HIT = 2.12, CRIT = 1.82, HASTE = 1.57, EXP = 2.12, MDPS = 13.36, ODPS = 0 } },
    },
    [FURY] = {
        { 20, 124, { AP = 1, STR = 2, AGI = 0.61, HIT = 0.59, CRIT = 0.39, HASTE = 0.49, EXP = 0.59, MDPS = 8.3, ODPS = 4.23 } },
        { 30, 178, { AP = 1, STR = 2, AGI = 0.68, HIT = 0.82, CRIT = 0.57, HASTE = 0.68, EXP = 0.88, MDPS = 7.6, ODPS = 4.96 } },
        { 40, 356, { AP = 1, STR = 2, AGI = 0.69, HIT = 1.43, CRIT = 0.73, HASTE = 0.73, EXP = 1.4, MDPS = 7.66, ODPS = 5.22 } },
        { 50, 429, { AP = 1, STR = 2, AGI = 0.78, HIT = 1.42, CRIT = 0.96, HASTE = 0.77, EXP = 1.44, MDPS = 7.57, ODPS = 5.15 } },
    },
    [FURY_2H] = {
        { 20, 121, { AP = 1, STR = 2, AGI = 0.59, HIT = 0.58, CRIT = 0.38, HASTE = 0.42, EXP = 0.6, MDPS = 12.88, ODPS = 0 } },
        { 30, 217, { AP = 1, STR = 2, AGI = 0.67, HIT = 0.8, CRIT = 0.56, HASTE = 0.99, EXP = 0.84, MDPS = 12.49, ODPS = 0 } },
        { 40, 307, { AP = 1, STR = 2, AGI = 0.86, HIT = 1.39, CRIT = 0.89, HASTE = 1.2, EXP = 1.35, MDPS = 12.63, ODPS = 0 } },
        { 50, 453, { AP = 1, STR = 2, AGI = 0.9, HIT = 1.89, CRIT = 1.1, HASTE = 1.39, EXP = 1.93, MDPS = 12.31, ODPS = 0 } },
    },
    [PROTECTION] = {
        { 20, 54, { STA = 1, STR = 0.3, AGI = 0.2, AP = 0.14, HIT = 0.08, CRIT = 0.05, HASTE = 0.04, EXP = 0.2, DEF = 0.1, DODGE = 0.06, PARRY = 0.06, BLOCK = 0, BV = 0.16, ARMOR = 0.02, MDPS = 0.76 } },
        { 30, 113, { STA = 1, STR = 0.52, AGI = 0.35, AP = 0.26, HIT = 0.2, CRIT = 0.1, HASTE = 0.06, EXP = 0.44, DEF = 0.24, DODGE = 0.16, PARRY = 0.13, BLOCK = 0, BV = 0.23, ARMOR = 0.04, MDPS = 1.05 } },
        { 40, 124, { STA = 1, STR = 0.3, AGI = 0.31, AP = 0.14, HIT = 0.22, CRIT = 0.12, HASTE = 0.06, EXP = 0.52, DEF = 0.25, DODGE = 0.17, PARRY = 0.15, BLOCK = 0, BV = 0.41, ARMOR = 0.03, MDPS = 0.58 } },
        { 50, 198, { STA = 1, STR = 0.38, AGI = 0.4, AP = 0.18, HIT = 0.36, CRIT = 0.17, HASTE = 0.09, EXP = 0.8, DEF = 0.44, DODGE = 0.3, PARRY = 0.25, BLOCK = 0, BV = 0.46, ARMOR = 0.03, MDPS = 0.76 } },
    },
    [HOLY_PALADIN] = {
        { 20, 139, { HEAL = 1, SCRIT = 0.07, HASTE = 0.26, INT = 0.5, SPI = 0, MP5 = 1.12 } },
        { 30, 329, { HEAL = 1, SCRIT = 0.29, HASTE = 0.47, INT = 0.57, SPI = 0.23, MP5 = 1.09 } },
        { 40, 487, { HEAL = 1, SCRIT = 0.58, HASTE = 0.2, INT = 0.61, SPI = 0.21, MP5 = 1.01 } },
        { 50, 731, { HEAL = 1, SCRIT = 1.16, HASTE = 1.31, INT = 0.89, SPI = 0.24, MP5 = 1.17 } },
    },
    [PROTECTION_PALADIN] = {
        { 20, 37, { STA = 1, STR = 0.2, AGI = 0.21, AP = 0.1, HIT = 0.1, CRIT = 0.05, HASTE = 0.09, EXP = 0.14, DEF = 0.16, DODGE = 0.08, PARRY = 0.07, BLOCK = 0, BV = 0.03, ARMOR = 0.02, MDPS = 1.42, INT = 0.2, DMG = 0.29, MP5 = 0.69 } },
        { 30, 80, { STA = 1, STR = 0.21, AGI = 0.33, AP = 0.1, HIT = 0.16, CRIT = 0.1, HASTE = 0.09, EXP = 0.28, DEF = 0.34, DODGE = 0.15, PARRY = 0.12, BLOCK = 0.18, BV = 0.06, ARMOR = 0.03, MDPS = 1.43, INT = 0.28, DMG = 0.47, MP5 = 0.6 } },
        { 40, 97, { STA = 1, STR = 0.21, AGI = 0.33, AP = 0.1, HIT = 0.23, CRIT = 0.12, HASTE = 0.1, EXP = 0.36, DEF = 0.47, DODGE = 0.2, PARRY = 0.18, BLOCK = 0.42, BV = 0.09, ARMOR = 0.03, MDPS = 1.48, INT = 0.79, DMG = 0.36, MP5 = 1.51 } },
        { 50, 136, { STA = 1, STR = 0.17, AGI = 0.37, AP = 0.07, HIT = 0.3, CRIT = 0.14, HASTE = 0.09, EXP = 0.67, DEF = 0.7, DODGE = 0.29, PARRY = 0.25, BLOCK = 0.69, BV = 0.15, ARMOR = 0.03, MDPS = 1.08, INT = 0.56, DMG = 0.34, MP5 = 1.12 } },
    },
    [RETRIBUTION] = {
        { 20, 425, { AP = 1, STR = 2, AGI = 0.77, HIT = 0.94, CRIT = 0.55, HASTE = 0.42, EXP = 0.64, MDPS = 14.11, ODPS = 0, INT = 0.57, DMG = 2.1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 2.1, NATURE = 0, SHADOW = 0, PIERCE = 0.23 } },
        { 30, 411, { AP = 1, STR = 2, AGI = 0.79, HIT = 1.38, CRIT = 0.69, HASTE = 0, EXP = 1.14, MDPS = 14.28, ODPS = 0, INT = 0.22, DMG = 1.31, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 1.31, NATURE = 0, SHADOW = 0, PIERCE = 0.12 } },
        { 40, 856, { AP = 1, STR = 2, AGI = 1.39, HIT = 2.28, CRIT = 1.5, HASTE = 1.81, EXP = 1.74, MDPS = 13.93, ODPS = 0, INT = 1.97, DMG = 1.97, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 1.97, NATURE = 0, SHADOW = 0, PIERCE = 0.25 } },
        { 50, 1254, { AP = 1, STR = 2.18, AGI = 1.61, HIT = 3.37, CRIT = 2.04, HASTE = 1.05, EXP = 2.57, MDPS = 13.85, ODPS = 0, INT = 3.19, DMG = 2.22, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 2.22, NATURE = 0, SHADOW = 0, PIERCE = 0.32 } },
    },
    [HUNTER_BM] = {
        { 20, 193, { AGI = 1, INT = 0.08, RAP = 0.42, AP = 0.42, HIT = 0.31, CRIT = 0.21, HASTE = 0.14, MP5 = 0.13, RDPS = 3.8 } },
        { 30, 318, { AGI = 1, INT = 0.11, RAP = 0.42, AP = 0.42, HIT = 0.47, CRIT = 0.32, HASTE = 0.2, MP5 = 0.18, RDPS = 3.68 } },
        { 40, 462, { AGI = 1, INT = 0, RAP = 0.4, AP = 0.4, HIT = 0.65, CRIT = 0.51, HASTE = 0.27, MP5 = 0, RDPS = 3.3 } },
        { 50, 655, { AGI = 1, INT = 0.16, RAP = 0.4, AP = 0.4, HIT = 0.86, CRIT = 0.65, HASTE = 0.37, MP5 = 0, RDPS = 3.19 } },
    },
    [HUNTER_MM] = {
        { 20, 127, { AGI = 1, INT = 0, RAP = 0.44, AP = 0.44, HIT = 0.21, CRIT = 0.15, HASTE = 0.15, MP5 = 0, RDPS = 4.02 } },
        { 30, 208, { AGI = 1, INT = 0.65, RAP = 0.43, AP = 0.43, HIT = 0.36, CRIT = 0.25, HASTE = 0.22, MP5 = 0.35, RDPS = 3.75 } },
        { 40, 332, { AGI = 1, INT = 0.55, RAP = 0.41, AP = 0.41, HIT = 0.51, CRIT = 0.45, HASTE = 0.27, MP5 = 0.23, RDPS = 3.26 } },
        { 50, 428, { AGI = 1, INT = 0.56, RAP = 0.4, AP = 0.4, HIT = 0.72, CRIT = 0.6, HASTE = 0.27, MP5 = 0.25, RDPS = 3.18 } },
    },
    [HUNTER_SV] = {
        { 20, 124, { AGI = 1, INT = 0.03, RAP = 0.44, AP = 0.44, HIT = 0.22, CRIT = 0.15, HASTE = 0.14, MP5 = 0.05, RDPS = 4.14 } },
        { 30, 191, { AGI = 1, INT = 0.12, RAP = 0.44, AP = 0.44, HIT = 0.35, CRIT = 0.24, HASTE = 0.21, MP5 = 0.2, RDPS = 4.07 } },
        { 40, 266, { AGI = 1, INT = 0, RAP = 0.39, AP = 0.39, HIT = 0.4, CRIT = 0.3, HASTE = 0.28, MP5 = 0, RDPS = 3.46 } },
        { 50, 369, { AGI = 1, INT = 0.46, RAP = 0.37, AP = 0.37, HIT = 0, CRIT = 0.44, HASTE = 0.36, MP5 = 0.13, RDPS = 3.32 } },
    },
    [ASSASSINATION] = {
        { 20, 116, { AP = 1, STR = 1, AGI = 1.46, HIT = 0.45, CRIT = 0.35, HASTE = 0.28, EXP = 0.4, MDPS = 9.4, ODPS = 3.37 } },
        { 30, 224, { AP = 1, STR = 1, AGI = 1.51, HIT = 0.63, CRIT = 0.55, HASTE = 0.37, EXP = 0.52, MDPS = 8.71, ODPS = 3.23 } },
        { 40, 441, { AP = 1, STR = 1, AGI = 1.64, HIT = 0.9, CRIT = 0.88, HASTE = 0.42, EXP = 0.77, MDPS = 7.06, ODPS = 3.74 } },
        { 50, 688, { AP = 1, STR = 1, AGI = 1.67, HIT = 1.12, CRIT = 1.15, HASTE = 0.53, EXP = 0.96, MDPS = 7, ODPS = 3.69 } },
    },
    [COMBAT] = {
        { 20, 107, { AP = 1, STR = 1, AGI = 1.47, HIT = 0.38, CRIT = 0.35, HASTE = 0.25, EXP = 0.34, MDPS = 10.43, ODPS = 3.07 } },
        { 30, 195, { AP = 1, STR = 1, AGI = 1.52, HIT = 0.61, CRIT = 0.55, HASTE = 0.33, EXP = 0.55, MDPS = 10.38, ODPS = 3.07 } },
        { 40, 260, { AP = 1, STR = 1, AGI = 1.51, HIT = 0.75, CRIT = 0.71, HASTE = 0.49, EXP = 0.69, MDPS = 9.37, ODPS = 4.1 } },
        { 50, 459, { AP = 1, STR = 1, AGI = 1.51, HIT = 0.67, CRIT = 0.87, HASTE = 0.5, EXP = 0.84, MDPS = 9.1, ODPS = 3.51 } },
    },
    [SUBTLETY] = {
        { 20, 83, { AP = 1, STR = 1, AGI = 1.46, HIT = 0.43, CRIT = 0.34, HASTE = 0.29, EXP = 0.38, MDPS = 10.53, ODPS = 3.33 } },
        { 30, 122, { AP = 1, STR = 1, AGI = 1.47, HIT = 0.6, CRIT = 0.51, HASTE = 0.38, EXP = 0.51, MDPS = 10.65, ODPS = 3.35 } },
        { 40, 346, { AP = 1, STR = 1, AGI = 1.52, HIT = 0.47, CRIT = 0.72, HASTE = 0.42, EXP = 0.47, MDPS = 8.43, ODPS = 2.73 } },
        { 50, 488, { AP = 1, STR = 1, AGI = 1.5, HIT = 0.94, CRIT = 0.85, HASTE = 0.65, EXP = 0.8, MDPS = 8.02, ODPS = 2.66 } },
    },
    [DISCIPLINE] = {
        { 20, 207, { HEAL = 1, SCRIT = 0.09, HASTE = 0.26, INT = 0.45, SPI = 0, MP5 = 0.86 } },
        { 30, 395, { HEAL = 1, SCRIT = 0.14, HASTE = 0.99, INT = 0.52, SPI = 0.31, MP5 = 1 } },
        { 40, 532, { HEAL = 1, SCRIT = 0.24, HASTE = 0.61, INT = 0.56, SPI = 0.32, MP5 = 1.02 } },
        { 50, 793, { HEAL = 1, SCRIT = 0.33, HASTE = 1.06, INT = 0.62, SPI = 0.35, MP5 = 1.12 } },
    },
    [HOLY] = {
        { 20, 167, { HEAL = 1, SCRIT = 0.1, HASTE = 0.19, INT = 0.4, SPI = 0, MP5 = 0.83 } },
        { 30, 288, { HEAL = 1, SCRIT = 0.17, HASTE = 0.41, INT = 0.45, SPI = 0, MP5 = 0.91 } },
        { 40, 425, { HEAL = 1, SCRIT = 0.22, HASTE = 0.56, INT = 0.47, SPI = 0.25, MP5 = 0.94 } },
        { 50, 562, { HEAL = 1, SCRIT = 0.3, HASTE = 0.59, INT = 0.48, SPI = 0.25, MP5 = 0.93 } },
    },
    [SHADOW] = {
        { 20, 111, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.71, SHIT = 0, SCRIT = 0.07, HASTE = 0, INT = 0.13, SPI = 0.07, MP5 = 0.16 } },
        { 30, 172, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 1.09, SHIT = 0, SCRIT = 0.12, HASTE = 0, INT = 0.59, SPI = 0.02, MP5 = 0.47 } },
        { 40, 338, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 1.33, SHIT = 0, SCRIT = 0.19, HASTE = 0, INT = 0.5, SPI = 0.04, MP5 = 0.34 } },
        { 50, 524, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 1.33, SHIT = 0, SCRIT = 0.5, HASTE = 0, INT = 0.19, SPI = 0, MP5 = 0.09 } },
    },
    [ELEMENTAL] = {
        { 20, 104, { DMG = 1, ARCANE = 0, FIRE = 0.18, FROST = 0, HOLY = 0, NATURE = 0.82, SHADOW = 0, PIERCE = 0.79, SHIT = 0.18, SCRIT = 0.07, HASTE = 0.17, INT = 0.55, SPI = 0.02, MP5 = 0.41 } },
        { 30, 157, { DMG = 1, ARCANE = 0, FIRE = 0.15, FROST = 0, HOLY = 0, NATURE = 0.84, SHADOW = 0, PIERCE = 0.83, SHIT = 0.28, SCRIT = 0.1, HASTE = 0.13, INT = 0.51, SPI = 0.02, MP5 = 0.42 } },
        { 40, 276, { DMG = 1, ARCANE = 0, FIRE = 0.14, FROST = 0, HOLY = 0, NATURE = 0.86, SHADOW = 0, PIERCE = 1.02, SHIT = 0.48, SCRIT = 0.28, HASTE = 0.25, INT = 0.6, SPI = 0, MP5 = 0.39 } },
        { 50, 355, { DMG = 1, ARCANE = 0, FIRE = 0.12, FROST = 0, HOLY = 0, NATURE = 0.88, SHADOW = 0, PIERCE = 1.19, SHIT = 0.67, SCRIT = 0.37, HASTE = 0.28, INT = 0.85, SPI = 0.04, MP5 = 0.65 } },
    },
    [ENHANCEMENT] = {
        { 20, 310, { AP = 1, STR = 2, AGI = 0.51, HIT = 0.86, CRIT = 0.42, HASTE = 0, EXP = 0.63, MDPS = 13.27, ODPS = 0, INT = 1.1, DMG = 1.16, ARCANE = 0, FIRE = 0.72, FROST = 0, HOLY = 0, NATURE = 0.44, SHADOW = 0, PIERCE = 0.83 } },
        { 30, 904, { AP = 1, STR = 2, AGI = 0.97, HIT = 1.93, CRIT = 1.11, HASTE = 0.75, EXP = 1.06, MDPS = 13.29, ODPS = 0, INT = 1.67, DMG = 1.36, ARCANE = 0, FIRE = 0.96, FROST = 0, HOLY = 0, NATURE = 0.4, SHADOW = 0, PIERCE = 1.01 } },
        { 40, 1034, { AP = 1, STR = 2, AGI = 1.04, HIT = 2.65, CRIT = 1.41, HASTE = 0.65, EXP = 1.65, MDPS = 13.24, ODPS = 0, INT = 2.42, DMG = 1.26, ARCANE = 0, FIRE = 0.66, FROST = 0, HOLY = 0, NATURE = 0.6, SHADOW = 0, PIERCE = 1.31 } },
        { 50, 1201, { AP = 1, STR = 2, AGI = 1.16, HIT = 3.69, CRIT = 2.03, HASTE = 1.18, EXP = 2.41, MDPS = 13.17, ODPS = 0, INT = 2.77, DMG = 1.25, ARCANE = 0, FIRE = 0.57, FROST = 0, HOLY = 0, NATURE = 0.68, SHADOW = 0, PIERCE = 1.68 } },
    },
    [RESTORATION_SHAMAN] = {
        { 20, 288, { HEAL = 1, SCRIT = 0.14, HASTE = 0.29, INT = 0.55, SPI = 0.13, MP5 = 1.14 } },
        { 30, 389, { HEAL = 1, SCRIT = 0.19, HASTE = 0.39, INT = 0.53, SPI = 0.34, MP5 = 1.08 } },
        { 40, 414, { HEAL = 1, SCRIT = 0.2, HASTE = 0.42, INT = 0.42, SPI = 0.27, MP5 = 0.86 } },
        { 50, 604, { HEAL = 1, SCRIT = 0.3, HASTE = 0.74, INT = 0.52, SPI = 0.33, MP5 = 1.04 } },
    },
    [ARCANE_MAGE] = {
        { 20, 108, { DMG = 1, ARCANE = 1, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.76, SHIT = 0.19, SCRIT = 0.06, HASTE = 0, INT = 0.03, SPI = 0, MP5 = 0 } },
        { 30, 200, { DMG = 1, ARCANE = 0.84, FIRE = 0.16, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.1, SHIT = 0.39, SCRIT = 0.12, HASTE = 0.2, INT = 0.69, SPI = 0.11, MP5 = 0.31 } },
        { 40, 321, { DMG = 1, ARCANE = 0.86, FIRE = 0.14, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.27, SHIT = 0.53, SCRIT = 0.3, HASTE = 0.26, INT = 0.79, SPI = 0.07, MP5 = 0.11 } },
        { 50, 441, { DMG = 1, ARCANE = 0.87, FIRE = 0.13, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.47, SHIT = 0.73, SCRIT = 0.4, HASTE = 2.03, INT = 0.82, SPI = 0.06, MP5 = 0.09 } },
    },
    [FIRE_MAGE] = {
        { 20, 84, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.82, SHIT = 0.17, SCRIT = 0.07, HASTE = 0.12, INT = 0.25, SPI = 0.06, MP5 = 0.17 } },
        { 30, 166, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.07, SHIT = 0.3, SCRIT = 0.18, HASTE = 0.03, INT = 0.33, SPI = 0.04, MP5 = 0.18 } },
        { 40, 265, { DMG = 1, ARCANE = 0.23, FIRE = 0.77, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.34, SHIT = 0.5, SCRIT = 0.3, HASTE = 1.14, INT = 0.32, SPI = 0.09, MP5 = 0.12 } },
        { 50, 377, { DMG = 1, ARCANE = 0.22, FIRE = 0.78, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.26, SHIT = 0.84, SCRIT = 0.42, HASTE = 0.16, INT = 0.38, SPI = 0.12, MP5 = 0.15 } },
    },
    [FROSTFIRE_MAGE] = {
        { 20, 82, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.81, SHIT = 0.16, SCRIT = 0.07, HASTE = 0.1, INT = 0.22, SPI = 0.08, MP5 = 0.2 } },
        { 30, 165, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.06, SHIT = 0.3, SCRIT = 0.18, HASTE = 0.03, INT = 0.33, SPI = 0.06, MP5 = 0.21 } },
        { 40, 177, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.06, SHIT = 0.39, SCRIT = 0.28, HASTE = 1.3, INT = 0.28, SPI = 0.08, MP5 = 0.14 } },
        { 50, 294, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.2, SHIT = 0, SCRIT = 0.49, HASTE = 0.62, INT = 0.21, SPI = 0.08, MP5 = 0.03 } },
    },
    [FROST_MAGE] = {
        { 20, 82, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.74, SHIT = 0, SCRIT = 0.08, HASTE = 0.17, INT = 0.04, SPI = 0, MP5 = 0 } },
        { 30, 123, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.85, SHIT = 0, SCRIT = 0.15, HASTE = 0.24, INT = 0.06, SPI = 0, MP5 = 0 } },
        { 40, 208, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.13, SHIT = 0, SCRIT = 0.2, HASTE = 0.33, INT = 0.07, SPI = 0, MP5 = 0 } },
        { 50, 362, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.16, SHIT = 0, SCRIT = 0.33, HASTE = 0.63, INT = 0.12, SPI = 0, MP5 = 0.04 } },
    },
    [AFFLICTION] = {
        { 20, 90, { DMG = 1, ARCANE = 0, FIRE = 0.03, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.55, SHIT = 0.02, SCRIT = 0.08, HASTE = 0.07, INT = 0.27, SPI = 0, MP5 = 0.15 } },
        { 30, 122, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.67, SHIT = 0.03, SCRIT = 0.12, HASTE = 0.17, INT = 0.33, SPI = 0.02, MP5 = 0.2 } },
        { 40, 135, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0, SHIT = 0.03, SCRIT = 0.14, HASTE = 0.18, INT = 0.26, SPI = 0, MP5 = 0.14 } },
        { 50, 198, { DMG = 1, ARCANE = 0, FIRE = 0.02, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.97, PIERCE = 0.38, SHIT = 0.03, SCRIT = 0.3, HASTE = 0.26, INT = 0.34, SPI = 0.04, MP5 = 0.22 } },
    },
    [AFFLICTION_WRACK] = {
        { 20, 125, { DMG = 1, ARCANE = 0, FIRE = 0.04, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.12, SHIT = 0.04, SCRIT = 0.11, HASTE = 0, INT = 0.05, SPI = 0, MP5 = 0 } },
        { 30, 155, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.1, SHIT = 0.04, SCRIT = 0.2, HASTE = 0, INT = 0.08, SPI = 0, MP5 = 0 } },
        { 40, 201, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.15, SHIT = 0.04, SCRIT = 0.24, HASTE = 0, INT = 0.08, SPI = 0, MP5 = 0 } },
        { 50, 276, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.13, SHIT = 0.06, SCRIT = 0.31, HASTE = 0.03, INT = 0.08, SPI = 0, MP5 = 0 } },
    },
    [DEMONOLOGY] = {
        { 20, 72, { DMG = 1, ARCANE = 0, FIRE = 0.61, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.42, PIERCE = 0.4, SHIT = 0.17, SCRIT = 0.07, HASTE = 0.1, INT = 0.44, SPI = 0, MP5 = 0.18 } },
        { 30, 46, { DMG = 1, ARCANE = 0, FIRE = 0.54, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.46, PIERCE = 0.51, SHIT = 0.21, SCRIT = 0.07, HASTE = 0.15, INT = 0.3, SPI = 0.01, MP5 = 0.2 } },
        { 40, 188, { DMG = 1, ARCANE = 0, FIRE = 0.52, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.51, PIERCE = 0.57, SHIT = 0.37, SCRIT = 0.14, HASTE = 0.24, INT = 0.34, SPI = 0, MP5 = 0.21 } },
        { 50, 272, { DMG = 1, ARCANE = 0, FIRE = 0.54, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.48, PIERCE = 0.57, SHIT = 0.52, SCRIT = 0.22, HASTE = 0.34, INT = 0.42, SPI = 0, MP5 = 0.2 } },
    },
    [DEMONOLOGY_FIRE] = {
        { 20, 65, { DMG = 1, ARCANE = 0, FIRE = 0.8, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.23, PIERCE = 0.41, SHIT = 0.18, SCRIT = 0.06, HASTE = 0.1, INT = 0.54, SPI = 0, MP5 = 0.22 } },
        { 30, 40, { DMG = 1, ARCANE = 0, FIRE = 0.83, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.17, PIERCE = 0.52, SHIT = 0.2, SCRIT = 0.07, HASTE = 0.16, INT = 0.27, SPI = 0, MP5 = 0.19 } },
        { 40, 182, { DMG = 1, ARCANE = 0, FIRE = 0.83, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.21, PIERCE = 0.57, SHIT = 0.4, SCRIT = 0.13, HASTE = 0.19, INT = 0.33, SPI = 0, MP5 = 0.18 } },
        { 50, 304, { DMG = 1, ARCANE = 0, FIRE = 0.87, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.13, PIERCE = 0.6, SHIT = 0.56, SCRIT = 0.19, HASTE = 0.28, INT = 0.48, SPI = 0, MP5 = 0.23 } },
    },
    [DEMONOLOGY_SHADOW] = {
        { 20, 79, { DMG = 1, ARCANE = 0, FIRE = 0.42, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.61, PIERCE = 0.39, SHIT = 0.16, SCRIT = 0.07, HASTE = 0.1, INT = 0.33, SPI = 0, MP5 = 0.14 } },
        { 30, 52, { DMG = 1, ARCANE = 0, FIRE = 0.25, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.75, PIERCE = 0.49, SHIT = 0.21, SCRIT = 0.07, HASTE = 0.13, INT = 0.32, SPI = 0.03, MP5 = 0.2 } },
        { 40, 194, { DMG = 1, ARCANE = 0, FIRE = 0.2, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.8, PIERCE = 0.57, SHIT = 0.34, SCRIT = 0.15, HASTE = 0.28, INT = 0.36, SPI = 0, MP5 = 0.23 } },
        { 50, 241, { DMG = 1, ARCANE = 0, FIRE = 0.2, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.83, PIERCE = 0.55, SHIT = 0.47, SCRIT = 0.25, HASTE = 0.39, INT = 0.36, SPI = 0, MP5 = 0.17 } },
    },
    [DESTRUCTION] = {
        { 20, 74, { DMG = 1, ARCANE = 0, FIRE = 0.76, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.28, PIERCE = 0.4, SHIT = 0.17, SCRIT = 0.07, HASTE = 0.08, INT = 0.41, SPI = 0, MP5 = 0.2 } },
        { 30, 104, { DMG = 1, ARCANE = 0, FIRE = 0.7, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.32, PIERCE = 0.54, SHIT = 0.24, SCRIT = 0.17, HASTE = 0.08, INT = 0.37, SPI = 0, MP5 = 0.2 } },
        { 40, 131, { DMG = 1, ARCANE = 0, FIRE = 0.72, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.3, PIERCE = 0.71, SHIT = 0.33, SCRIT = 0.2, HASTE = 0.17, INT = 0.39, SPI = 0, MP5 = 0.21 } },
        { 50, 193, { DMG = 1, ARCANE = 0, FIRE = 0.77, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.23, PIERCE = 0.74, SHIT = 0.03, SCRIT = 0.27, HASTE = 0.23, INT = 0.66, SPI = 0.03, MP5 = 0.31 } },
    },
    [BALANCE] = {
        { 20, 49, { DMG = 1, ARCANE = 0.13, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.87, SHADOW = 0, PIERCE = 0.61, SHIT = 0.14, SCRIT = 0.05, HASTE = 0.09, INT = 0.14, SPI = 0, MP5 = 0.19 } },
        { 30, 70, { DMG = 1, ARCANE = 0.14, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.86, SHADOW = 0, PIERCE = 0.56, SHIT = 0, SCRIT = 0.06, HASTE = 0.16, INT = 0.02, SPI = 0, MP5 = 0 } },
        { 40, 98, { DMG = 1, ARCANE = 0.13, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.87, SHADOW = 0, PIERCE = 0.53, SHIT = 0, SCRIT = 0.15, HASTE = 0.2, INT = 0.05, SPI = 0, MP5 = 0 } },
        { 50, 128, { DMG = 1, ARCANE = 0.13, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.87, SHADOW = 0, PIERCE = 0.57, SHIT = 0, SCRIT = 0.18, HASTE = 0.27, INT = 0.05, SPI = 0, MP5 = 0 } },
    },
    [FERAL] = {
        { 20, 191, { AP = 1, STR = 2, AGI = 1.61, HIT = 0.48, CRIT = 0.41, HASTE = 0.35, EXP = 0.45, MDPS = 12.93, ODPS = 0 } },
        { 30, 377, { AP = 1, STR = 2, AGI = 1.67, HIT = 0.63, CRIT = 0.57, HASTE = 0.37, EXP = 0.61, MDPS = 9.51, ODPS = 0 } },
        { 40, 543, { AP = 1, STR = 2, AGI = 1.88, HIT = 0.71, CRIT = 0.91, HASTE = 0.32, EXP = 0.69, MDPS = 8.59, ODPS = 0 } },
        { 50, 846, { AP = 1, STR = 2.23, AGI = 1.89, HIT = 1.2, CRIT = 1.15, HASTE = 1.75, EXP = 1.18, MDPS = 8.63, ODPS = 0 } },
    },
    [FERAL_BEAR] = {
        { 20, 105, { STA = 1, STR = 0.31, AGI = 0.28, AP = 0.16, HIT = 0.13, CRIT = 0.06, HASTE = 0.1, EXP = 0.26, DEF = 0.24, DODGE = 0.11, ARMOR = 0.11 } },
        { 30, 161, { STA = 1, STR = 0.35, AGI = 0.34, AP = 0.17, HIT = 0.22, CRIT = 0.09, HASTE = 0.17, EXP = 0.41, DEF = 0.52, DODGE = 0.18, ARMOR = 0.12 } },
        { 40, 182, { STA = 1, STR = 0.28, AGI = 0.3, AP = 0.14, HIT = 0.21, CRIT = 0.11, HASTE = 0.16, EXP = 0.41, DEF = 0.52, DODGE = 0.19, ARMOR = 0.12 } },
        { 50, 234, { STA = 1, STR = 0.26, AGI = 0.35, AP = 0.13, HIT = 0.3, CRIT = 0.16, HASTE = 0.21, EXP = 0.54, DEF = 0.62, DODGE = 0.24, ARMOR = 0.13 } },
    },
    [RESTORATION_DRUID] = {
        { 20, 311, { HEAL = 1, SCRIT = 0.15, HASTE = 0.21, INT = 0.68, SPI = 0, MP5 = 1.31 } },
        { 30, 456, { HEAL = 1, SCRIT = 0.21, HASTE = 0.56, INT = 0.61, SPI = 0.36, MP5 = 1.12 } },
        { 40, 679, { HEAL = 1, SCRIT = 0.3, HASTE = 0.58, INT = 0.64, SPI = 0.37, MP5 = 1.17 } },
        { 50, 1153, { HEAL = 1, SCRIT = 0.5, HASTE = 1.49, INT = 0.83, SPI = 0.54, MP5 = 1.48 } },
    },
}
-- END LEVELS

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
--
-- `level` is the level the weights are for, 60 without one. Below 60 a set
-- with LEVELS has NONE as well, what the character is worth at the level with
-- no gear, and its CAPS are counted from no rating on gear: a weight below 60
-- is that of the first points.
local MAX_LEVEL = 60

-- The share of what a spec is worth at 60 with nothing on that it is worth at
-- a level: see GROWTH.
function ns.Grown(growth, level)
    level = math.min(level, MAX_LEVEL)
    if not growth then return level / MAX_LEVEL end
    local from = growth[1]
    for _, to in ipairs(growth) do
        if level <= to[1] then
            if to[1] == from[1] then return to[2] end
            return from[2] + (to[2] - from[2]) * (level - from[1]) / (to[1] - from[1])
        end
        from = to
    end
    return 1
end

-- `set` as ns.WeightsFor gives one: { name = weight } with the unit's at 1,
-- and for a name where its stat stops being worth that.
local function Expand(short, set, caps)
    local weights = { BASE = BASE[short] or 0, LIFE = LIFE[short], GROWTH = GROWTH[unitOf[short]], CAPS = {} }
    for name, weight in pairs(set) do
        if DPS_WEIGHTS[name] then
            weights[name] = weight
        elseif caps[name] then
            -- Not worth the same to the last point: counted on its own, see Score.lua.
            table.insert(weights.CAPS, { keys = STAT_KEYS[name], weight = weight, stretches = caps[name] })
        else
            for _, key in ipairs(STAT_KEYS[name]) do weights[key] = weight end
        end
    end
    return weights
end

-- A set's weights at a level below 60, between the two levels measured that it lies between.
local function AtLevel(short, level)
    local rows, unit, caps = LEVELS[short], unitOf[short], CAPS[short] or {}
    -- Level 60 is the last of them: its weights for the first points of each stat.
    local top, first = {}, {}
    for name, weight in pairs(short) do
        top[name] = weight / short[unit] * (caps[name] and caps[name][1][2] or 1)
    end
    for name, stretches in pairs(caps) do
        first[name] = {}
        for i, stretch in ipairs(stretches) do first[name][i] = { stretch[1], stretch[2] / stretches[1][2] } end
    end
    local from, to = rows[1], rows[1]
    for i = 1, #rows + 1 do
        to = rows[i] or { MAX_LEVEL, BASE[short] or 0, top }
        if level <= to[1] then break end
        from = to
    end
    local share = to[1] > from[1] and (level - from[1]) / (to[1] - from[1]) or 0
    local names, set = {}, {}
    for _, row in ipairs({ top, from[3], to[3] }) do
        for name in pairs(row) do names[name] = true end
    end
    for name in pairs(names) do
        local low, high = from[3][name] or top[name] or 0, to[3][name] or top[name] or 0
        set[name] = low + (high - low) * share
    end
    local weights = Expand(short, set, first)
    if short == FERAL_BEAR and level < DIRE_BEAR_LEVEL then weights.LIFE = BEAR_LIFE end
    weights.NONE = from[2] + (to[2] - from[2]) * share
    if level < from[1] then
        -- Below the first level measured: its worth, by how the spec's grows.
        local growth = GROWTH[unit]
        weights.NONE = from[2] * ns.Grown(growth, level) / ns.Grown(growth, from[1])
    end
    return weights
end

local expanded, levelled = {}, {}
function ns.WeightsFor(class, tree, build, level)
    local sets = CLASS_WEIGHTS[class]
    if not sets then return nil end
    local short = sets[tree] or sets[sets.default]
    local variant = VARIANT[class] and VARIANT[class][tree]
    if type(build) == "string" then
        short = NAMED[build] or short
    elseif build and variant then
        short = variant(build.rank, build.spent, build) or short
    end
    if level and level < MAX_LEVEL and LEVELS[short] then
        levelled[short] = levelled[short] or {}
        levelled[short][level] = levelled[short][level] or AtLevel(short, level)
        return levelled[short][level]
    end
    local weights = expanded[short]
    if not weights then
        local unit, set = unitOf[short], {}
        for name, weight in pairs(short) do set[name] = weight / short[unit] end
        weights = Expand(short, set, CAPS[short] or {})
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
