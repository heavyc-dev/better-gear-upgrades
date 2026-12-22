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
-- consumables, against a boss, in fights of three to five minutes. A weight
-- is the share of its damage a point of the stat adds over the share a point
-- of the spec's own stat adds: the slope over several amounts of the stat,
-- measured on three seeds. The simulator's published weights are for a raid,
-- buffed and with mana to spare, where hit and haste are worth more than they
-- are alone.
--
-- A fight that long outlasts a caster's mana, and one who never ran out would
-- have no use for mana. Whoever has mana is worth the mean of the two: the
-- damage of the fight as it is, mana running out when it does, and the damage
-- with mana that never runs out. Intellect, spirit and mana regeneration add
-- to the first half only, but for the crit intellect gives.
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
--       0.1 of a spell damage point: a caster gives up a point of damage for
--       ten of stamina and no fewer, a warlock for four. STA on healers: 0.15
--       of a healing point.
--   RDPS on wand users: 1.
--
-- A tank is worth how long they last and how much threat they make, half
-- each: how long is health over the damage the simulator's boss does them a
-- second, unhealed. A weight is the share a point adds to the one and to the
-- other, halved and summed, over the same for a point of stamina, so a piece
-- 2% better makes the tank last 4% longer, or make 4% more threat, or 2% of
-- each. A paladin's mana is counted as a caster's is: the mean of running
-- out and never running out.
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
local ARMS = { AP = 1, STR = 2, AGI = 1.57, HIT = 3.8, CRIT = 2.33, HASTE = 1.89, EXP = 1.47, MDPS = 15.67, STA = 0.6,
    ARMOR = 0.02 }
local FURY = { AP = 1, STR = 2, AGI = 1.82, HIT = 2.53, CRIT = 2.61, HASTE = 1.24, EXP = 1.03, MDPS = 7.76,
    ODPS = 4.42, STA = 0.6, ARMOR = 0.02 }
-- Fury with a two-hander: told from the other by what is in the main hand.
local FURY_2H = { AP = 1, STR = 2, AGI = 2.08, HIT = 3.46, CRIT = 2.96, HASTE = 2.14, EXP = 0.22, MDPS = 12.26,
    STA = 0.6, ARMOR = 0.02 }
local PROTECTION = { STA = 1, STR = 0.34, AGI = 0.49, AP = 0.16, HIT = 0.5, CRIT = 0.23, HASTE = 0.11, EXP = 1.08,
    DEF = 0.64, DODGE = 0.43, PARRY = 0.34, BV = 0.48, ARMOR = 0.04, MDPS = 0.68, BLOCK = 0.03 }

-- A crit gives a paladin mana back and Holy Shock again sooner.
local HOLY_PALADIN = { HEAL = 1, SCRIT = 1.94, HASTE = 1.05, INT = 1.16, SPI = 0.29, MP5 = 1.41, STA = 0.15 }
-- A paladin's threat is Holy Shield's as much as the weapon's: block more, and mana to keep casting.
local PROTECTION_PALADIN = { STA = 1, STR = 0.1, AGI = 0.42, AP = 0.04, INT = 0.44, DMG = 0.29, HOLY = 0.29,
    MP5 = 0.61, HIT = 0.48, CRIT = 0.13, HASTE = 0.08, EXP = 0.61, DEF = 0.79, DODGE = 0.41, PARRY = 0.34,
    BLOCK = 0.45, BV = 0.16, ARMOR = 0.03, MDPS = 0.62 }
local RETRIBUTION = { AP = 1, STR = 2.2, AGI = 1.97, INT = 2.29, DMG = 2.07, HOLY = 2.07, PIERCE = 0.14, HIT = 5.22,
    CRIT = 2.92, HASTE = 2.09, EXP = 3.69, MDPS = 14.22, STA = 0.6, ARMOR = 0.02 }

-- Each tree on the simulator's site's build for it, all three ranged. Attack
-- power on gear is ranged attack power too, and is worth what that is.
-- A hunter's mana is counted as a caster's is, the mean of running out and
-- never running out: counted as running out alone, intellect was worth more
-- than agility, which put a caster's staff in a hunter's hands.
local HUNTER_BM = { AGI = 1, INT = 0.63, RAP = 0.37, AP = 0.37, HIT = 1.22, CRIT = 0.99, HASTE = 0.52, MP5 = 0.85,
    RDPS = 3.45, STA = 0.2, ARMOR = 0.01 }
local HUNTER_MM = { AGI = 1, INT = 0.68, RAP = 0.37, AP = 0.37, HIT = 1.19, CRIT = 0.95, HASTE = 0.54, MP5 = 1.2,
    RDPS = 3.75, STA = 0.2, ARMOR = 0.01 }
local HUNTER_SV = { AGI = 1, INT = 0.63, RAP = 0.34, AP = 0.34, HIT = 0.93, CRIT = 0.75, HASTE = 0.56, MP5 = 0.92,
    RDPS = 3.57, STA = 0.2, ARMOR = 0.01 }

-- Each tree on the simulator's site's build for it: Mutilate, Sinister Strike with a slow main hand, Hemorrhage.
local ASSASSINATION = { AP = 1, STR = 1, AGI = 1.95, HIT = 1.38, CRIT = 1.96, HASTE = 1.06, EXP = 1.84, MDPS = 7.6,
    ODPS = 3.64, STA = 0.6, ARMOR = 0.02 }
local COMBAT = { AP = 1, STR = 1, AGI = 1.64, HIT = 1.29, CRIT = 1.3, HASTE = 0.94, EXP = 1.48, MDPS = 9.57,
    ODPS = 4.22, STA = 0.6, ARMOR = 0.02 }
local SUBTLETY = { AP = 1, STR = 1, AGI = 1.68, HIT = 0.86, CRIT = 1.38, HASTE = 0.68, EXP = 1.27, MDPS = 8.15,
    ODPS = 1.86, STA = 0.6, ARMOR = 0.02 }

local DISCIPLINE = { HEAL = 1, SCRIT = 0.61, HASTE = 0.68, INT = 1.25, SPI = 0.74, MP5 = 2.35, STA = 0.15 }
local HOLY = { HEAL = 1, SCRIT = 0.46, HASTE = 0.78, INT = 0.71, SPI = 0.66, MP5 = 1.28, STA = 0.15 }
local SHADOW = { DMG = 1, SHADOW = 1, PIERCE = 2.89, SHIT = 1.1, SCRIT = 0.86, HASTE = 0.14, INT = 0.87, SPI = 0.96,
    MP5 = 2.39, STA = 0.1, RDPS = 1 }

local ELEMENTAL = { DMG = 1, FIRE = 0.1, NATURE = 0.9, PIERCE = 1.76, SHIT = 1.2, SCRIT = 0.66, HASTE = 0.67,
    INT = 0.65, SPI = 0.62, MP5 = 1.59, STA = 0.1 }
local ENHANCEMENT = { AP = 1, STR = 2, AGI = 1.49, INT = 2.8, DMG = 1.98, FIRE = 0.67, NATURE = 1.31, PIERCE = 3.68,
    HIT = 6.57, CRIT = 3.09, HASTE = 2.22, EXP = 4.45, MDPS = 13.96, STA = 0.6, ARMOR = 0.02 }
local RESTORATION_SHAMAN = { HEAL = 1, SCRIT = 0.54, HASTE = 1.11, INT = 0.74, SPI = 0.4, MP5 = 1.3, STA = 0.15 }

local ARCANE_MAGE = { DMG = 1, ARCANE = 0.88, FIRE = 0.12, PIERCE = 2.16, SHIT = 1.33, SCRIT = 0.59, HASTE = 0.85,
    INT = 1.01, SPI = 0.9, MP5 = 1.04, STA = 0.1, RDPS = 1 }
local FIRE_MAGE = { DMG = 1, ARCANE = 0.12, FIRE = 0.88, PIERCE = 1.71, SHIT = 1.32, SCRIT = 0.65, HASTE = 0.42,
    INT = 0.58, SPI = 0.57, MP5 = 1.08, STA = 0.1, RDPS = 1 }
-- A Fire mage with the Frost talents for Frostfire Bolt: haste is worth half as much again as it is to the other.
local FROSTFIRE_MAGE = { DMG = 1, FIRE = 1, PIERCE = 2.2, SHIT = 1.18, SCRIT = 0.66, HASTE = 0.64, INT = 0.4,
    SPI = 0.37, MP5 = 0.78, STA = 0.1, RDPS = 1 }
local FROST_MAGE = { DMG = 1, FROST = 1, PIERCE = 1.97, SHIT = 1.09, SCRIT = 0.49, HASTE = 0.71, INT = 0.47,
    SPI = 0.66, MP5 = 1.07, STA = 0.1, RDPS = 1 }
-- More stamina than other casters by hand: health is a warlock's mana.
local AFFLICTION = { DMG = 1, SHADOW = 0.91, FIRE = 0.1, PIERCE = 0.95, SHIT = 0.76, SCRIT = 0.61, HASTE = 0.6,
    INT = 0.19, SPI = 0.09, MP5 = 0.12, STA = 0.25, RDPS = 1 }
-- With Wrack, the last talent of the tree.
local AFFLICTION_WRACK = { DMG = 1, SHADOW = 1, PIERCE = 0.21, SHIT = 0.5, SCRIT = 0.58, HASTE = 0.3, INT = 0.2,
    MP5 = 0.15, SPI = 0.07, STA = 0.25, RDPS = 1 }
-- A Demonology warlock's damage is fire with the imp and shadow with the
-- succubus: one set for each, told apart by which of the two demons has its
-- talent, and the mean of them for a warlock with neither or both.
local DEMONOLOGY_FIRE = { DMG = 1, SHADOW = 0.27, FIRE = 0.79, PIERCE = 1.13, SHIT = 0.94, SCRIT = 0.5, HASTE = 0.49,
    INT = 0.29, SPI = 0.08, MP5 = 0.13, STA = 0.25, RDPS = 1 }
local DEMONOLOGY_SHADOW = { DMG = 1, SHADOW = 0.91, FIRE = 0.11, PIERCE = 0.93, SHIT = 0.96, SCRIT = 0.56,
    HASTE = 0.71, INT = 0.2, SPI = 0.1, MP5 = 0.16, STA = 0.25, RDPS = 1 }
local DEMONOLOGY = { DMG = 1, SHADOW = 0.59, FIRE = 0.45, PIERCE = 1.03, SHIT = 0.95, SCRIT = 0.53, HASTE = 0.6,
    INT = 0.25, SPI = 0.09, MP5 = 0.15, STA = 0.25, RDPS = 1 }
local DESTRUCTION = { DMG = 1, SHADOW = 0.35, FIRE = 0.67, PIERCE = 2.07, SHIT = 0.91, SCRIT = 0.58, HASTE = 0.59,
    INT = 0.18, SPI = 0.09, MP5 = 0.13, STA = 0.25, RDPS = 1 }

local BALANCE = { DMG = 1, ARCANE = 0.54, NATURE = 0.46, PIERCE = 1.51, SHIT = 0.88, SCRIT = 0.52, HASTE = 0.49,
    INT = 0.44, SPI = 0.56, MP5 = 1.2, STA = 0.1 }
-- Cat. A druid with most points in Feral is scored as a cat, not a bear.
local FERAL = { AP = 1, STR = 2.2, AGI = 2.39, HIT = 1.2, CRIT = 1.95, HASTE = 0.68, EXP = 1.23, MDPS = 7.04,
    STA = 0.6, ARMOR = 0.02 }
-- Bear: the same tree as a tank. Talents do not tell a bear from a cat, so the player says: see ns.Specs.
local FERAL_BEAR = { STA = 1, STR = 0.35, AGI = 0.51, AP = 0.17, HIT = 0.4, CRIT = 0.28, HASTE = 0.12, EXP = 0.83,
    DEF = 0.98, DODGE = 0.45, ARMOR = 0.11, MDPS = 2.44 }
local RESTORATION_DRUID = { HEAL = 1, SCRIT = 0.85, HASTE = 2.03, INT = 1.09, SPI = 0.68, MP5 = 1.88, STA = 0.15 }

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
    [ARMS] = 595, [FURY] = 580, [FURY_2H] = 375, [PROTECTION] = 125,
    [HOLY_PALADIN] = 1270, [PROTECTION_PALADIN] = 150, [RETRIBUTION] = 1320,
    [HUNTER_BM] = 660, [HUNTER_MM] = 565, [HUNTER_SV] = 380,
    [ASSASSINATION] = 1200, [COMBAT] = 485, [SUBTLETY] = 730,
    [DISCIPLINE] = 1215, [HOLY] = 680, [SHADOW] = 570,
    [ELEMENTAL] = 375, [ENHANCEMENT] = 1555, [RESTORATION_SHAMAN] = 955,
    [ARCANE_MAGE] = 410, [FIRE_MAGE] = 340, [FROSTFIRE_MAGE] = 235, [FROST_MAGE] = 310,
    [AFFLICTION] = 210, [AFFLICTION_WRACK] = 195, [DEMONOLOGY] = 270, [DEMONOLOGY_FIRE] = 285, [DEMONOLOGY_SHADOW] = 250, [DESTRUCTION] = 255,
    [BALANCE] = 200, [FERAL] = 1175, [FERAL_BEAR] = 255, [RESTORATION_DRUID] = 1900,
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
    [ASSASSINATION] = { HIT = { { 80, 1.45 }, { math.huge, 1 } }, EXP = EXPERTISE_CAP, CRIT = ROGUE_CRIT },
    [COMBAT] = { HIT = { { 30, 1.25 }, { 220, 1 } }, EXP = { { 45, 1 } }, CRIT = ROGUE_CRIT },
    [SUBTLETY] = { HIT = { { 50, 2.35 }, { math.huge, 1 } }, EXP = EXPERTISE_CAP, CRIT = ROGUE_CRIT },
    [SHADOW] = { SHIT = { { 100, 1 }, { 120, 0.55 } } },
    [ELEMENTAL] = { SHIT = { { 120, 1 } } },
    [ENHANCEMENT] = { HIT = { { 70, 1 } }, EXP = EXPERTISE_CAP },
    [ARCANE_MAGE] = { SHIT = { { 70, 1 }, { 110, 0.65 } } }, [FIRE_MAGE] = { SHIT = { { 110, 1 } } },
    [FROSTFIRE_MAGE] = { SHIT = { { 100, 1 }, { 110, 0.5 } } }, [FROST_MAGE] = { SHIT = { { 70, 1 } } },
    [AFFLICTION] = { SHIT = { { 120, 1 } } }, [AFFLICTION_WRACK] = { SHIT = { { 120, 1 } } },
    [DEMONOLOGY] = { SHIT = { { 90, 1 }, { 160, 0.9 } } }, [DEMONOLOGY_FIRE] = { SHIT = { { 90, 1 }, { 160, 0.85 } } },
    [DEMONOLOGY_SHADOW] = { SHIT = { { 90, 1 }, { 160, 0.95 } } },
    [DESTRUCTION] = { SHIT = { { 120, 1 } } },
    [BALANCE] = { SHIT = { { 130, 1 } } },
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
-- an enemy of the level, in every other way as at 60. A fight is as long as
-- the level makes it: twenty seconds at 20, forty at 30, seventy at 40, two
-- minutes at 50 and four at 60. Hit and expertise are measured from none on
-- the gear. A tank and a healer are measured as at 60, by lasting and threat
-- and by the healing of three minutes: the tank against the simulator's boss
-- brought to the level.
-- A stat not named in a row was not measured, a damage spec's stamina and
-- armor, and is worth what it is at 60.
-- A row's last number, where it has one, is how far these weights were found
-- to lie from the simulator over real changes of gear at the level, in
-- percent of the character, and MISSED has the same at 60: only where it is
-- wide enough to matter to what is said of a piece. See Score.lua.
-- BEGIN LEVELS: written by pipeline/level_weights.py
local LEVELS = {
    [ARMS] = {
        { 20, 101, { AP = 1, STR = 1.97, AGI = 0.59, HIT = 0.58, CRIT = 0.39, HASTE = 0.52, EXP = 0.58, MDPS = 13.02, ODPS = 0 }, 0.87 },
        { 30, 196, { AP = 1, STR = 2, AGI = 0.82, HIT = 0.95, CRIT = 0.7, HASTE = 0.73, EXP = 0.91, MDPS = 13.04, ODPS = 0 }, 0.32 },
        { 40, 202, { AP = 1, STR = 1.99, AGI = 0.86, HIT = 1.16, CRIT = 0.9, HASTE = 0.93, EXP = 1.16, MDPS = 13.85, ODPS = 0 } },
        { 50, 727, { AP = 1, STR = 1.99, AGI = 1.51, HIT = 2.17, CRIT = 1.89, HASTE = 1.27, EXP = 2.17, MDPS = 13.49, ODPS = 0 } },
    },
    [FURY] = {
        { 20, 125, { AP = 1, STR = 1.97, AGI = 0.61, HIT = 0.57, CRIT = 0.41, HASTE = 0.41, EXP = 0.57, MDPS = 8.14, ODPS = 4.08 } },
        { 30, 178, { AP = 1, STR = 2, AGI = 0.69, HIT = 0.88, CRIT = 0.59, HASTE = 0.64, EXP = 0.94, MDPS = 7.53, ODPS = 5.15 } },
        { 40, 351, { AP = 1, STR = 1.99, AGI = 0.66, HIT = 1.35, CRIT = 0.69, HASTE = 0.7, EXP = 1.29, MDPS = 7.72, ODPS = 5.34 } },
        { 50, 954, { AP = 1, STR = 1.99, AGI = 1.92, HIT = 2.66, CRIT = 2.4, HASTE = 1.74, EXP = 2.66, MDPS = 8.6, ODPS = 5.4 } },
    },
    [FURY_2H] = {
        { 20, 122, { AP = 1, STR = 1.97, AGI = 0.57, HIT = 0.65, CRIT = 0.38, HASTE = 0.52, EXP = 0.68, MDPS = 12.6, ODPS = 0 } },
        { 30, 212, { AP = 1, STR = 2, AGI = 0.69, HIT = 0.88, CRIT = 0.58, HASTE = 0.85, EXP = 0.94, MDPS = 12.61, ODPS = 0 } },
        { 40, 299, { AP = 1, STR = 1.99, AGI = 0.88, HIT = 1.43, CRIT = 0.91, HASTE = 1.02, EXP = 1.39, MDPS = 12.98, ODPS = 0 } },
        { 50, 446, { AP = 1, STR = 1.99, AGI = 0.98, HIT = 1.74, CRIT = 1.22, HASTE = 1.58, EXP = 1.77, MDPS = 12.61, ODPS = 0 } },
    },
    [PROTECTION] = {
        { 20, 54, { STA = 1, STR = 0.31, AGI = 0.21, AP = 0.15, HIT = 0.09, CRIT = 0.05, HASTE = 0.04, EXP = 0.2, DEF = 0.1, DODGE = 0.06, PARRY = 0.06, BLOCK = 0, BV = 0.17, ARMOR = 0.03, MDPS = 0.78 } },
        { 30, 118, { STA = 1, STR = 0.53, AGI = 0.36, AP = 0.26, HIT = 0.2, CRIT = 0.1, HASTE = 0.06, EXP = 0.44, DEF = 0.25, DODGE = 0.17, PARRY = 0.15, BLOCK = 0, BV = 0.23, ARMOR = 0.04, MDPS = 1.05 } },
        { 40, 129, { STA = 1, STR = 0.3, AGI = 0.32, AP = 0.14, HIT = 0.23, CRIT = 0.12, HASTE = 0.06, EXP = 0.54, DEF = 0.27, DODGE = 0.18, PARRY = 0.15, BLOCK = 0, BV = 0.4, ARMOR = 0.03, MDPS = 0.57 } },
        { 50, 202, { STA = 1, STR = 0.37, AGI = 0.41, AP = 0.18, HIT = 0.37, CRIT = 0.16, HASTE = 0.08, EXP = 0.8, DEF = 0.46, DODGE = 0.31, PARRY = 0.27, BLOCK = 0, BV = 0.45, ARMOR = 0.03, MDPS = 0.74 } },
    },
    [HOLY_PALADIN] = {
        { 20, 144, { HEAL = 1, SCRIT = 0.07, HASTE = 0.21, INT = 0.5, SPI = 0, MP5 = 1.12 } },
        { 30, 341, { HEAL = 1, SCRIT = 0.34, HASTE = 0.31, INT = 0.58, SPI = 0.23, MP5 = 1.08 } },
        { 40, 494, { HEAL = 1, SCRIT = 0.76, HASTE = 0.67, INT = 0.64, SPI = 0.2, MP5 = 0.95 } },
        { 50, 742, { HEAL = 1, SCRIT = 1.16, HASTE = 1.03, INT = 0.83, SPI = 0.22, MP5 = 1.05 } },
    },
    [PROTECTION_PALADIN] = {
        { 20, 39, { STA = 1, STR = 0.16, AGI = 0.2, AP = 0.08, HIT = 0.08, CRIT = 0.04, HASTE = 0.04, EXP = 0.12, DEF = 0.15, DODGE = 0.07, PARRY = 0.07, BLOCK = 0, BV = 0.03, ARMOR = 0.02, MDPS = 1.12, INT = 0.09, DMG = 0.29, MP5 = 0.32 }, 0.25 },
        { 30, 80, { STA = 1, STR = 0.19, AGI = 0.32, AP = 0.09, HIT = 0.14, CRIT = 0.09, HASTE = 0.06, EXP = 0.26, DEF = 0.33, DODGE = 0.15, PARRY = 0.13, BLOCK = 0.07, BV = 0.06, ARMOR = 0.03, MDPS = 1.29, INT = 0.13, DMG = 0.46, MP5 = 0.27 }, 0.29 },
        { 40, 112, { STA = 1, STR = 0.16, AGI = 0.32, AP = 0.08, HIT = 0.12, CRIT = 0.1, HASTE = 0.07, EXP = 0.29, DEF = 0.45, DODGE = 0.21, PARRY = 0.18, BLOCK = 0.29, BV = 0.14, ARMOR = 0.03, MDPS = 1.08, INT = 0.25, DMG = 0.35, MP5 = 0.51 } },
        { 50, 146, { STA = 1, STR = 0.16, AGI = 0.37, AP = 0.07, HIT = 0.17, CRIT = 0.14, HASTE = 0.07, EXP = 0.53, DEF = 0.69, DODGE = 0.31, PARRY = 0.26, BLOCK = 0.44, BV = 0.16, ARMOR = 0.03, MDPS = 1.01, INT = 0.26, DMG = 0.33, MP5 = 0.46 }, 0.57 },
    },
    [RETRIBUTION] = {
        { 20, 419, { AP = 1, STR = 1.97, AGI = 0.75, HIT = 0.95, CRIT = 0.55, HASTE = 0.54, EXP = 0.69, MDPS = 14.12, ODPS = 0, INT = 0, DMG = 1.99, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 1.99, NATURE = 0, SHADOW = 0, PIERCE = 0.18 } },
        { 30, 378, { AP = 1, STR = 2, AGI = 0.8, HIT = 1.4, CRIT = 0.7, HASTE = 0.41, EXP = 1.13, MDPS = 14.28, ODPS = 0, INT = 0.17, DMG = 1.24, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 1.24, NATURE = 0, SHADOW = 0, PIERCE = 0.22 }, 0.82 },
        { 40, 850, { AP = 1, STR = 1.99, AGI = 1.47, HIT = 2.29, CRIT = 1.59, HASTE = 0.27, EXP = 1.77, MDPS = 13.93, ODPS = 0, INT = 2.5, DMG = 2.01, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 2.01, NATURE = 0, SHADOW = 0, PIERCE = 0.14 }, 0.56 },
        { 50, 1333, { AP = 1, STR = 2.18, AGI = 1.58, HIT = 3.02, CRIT = 2, HASTE = 2.56, EXP = 2.17, MDPS = 13.85, ODPS = 0, INT = 1.66, DMG = 2.35, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 2.35, NATURE = 0, SHADOW = 0, PIERCE = 0.22 } },
    },
    [HUNTER_BM] = {
        { 20, 198, { AGI = 1, INT = 0, RAP = 0.42, AP = 0.42, HIT = 0.32, CRIT = 0.22, HASTE = 0.14, MP5 = 0, RDPS = 4.05 } },
        { 30, 318, { AGI = 1, INT = 0, RAP = 0.41, AP = 0.41, HIT = 0.47, CRIT = 0.33, HASTE = 0.22, MP5 = 0, RDPS = 3.86 } },
        { 40, 458, { AGI = 1, INT = 0.2, RAP = 0.4, AP = 0.4, HIT = 0.67, CRIT = 0.51, HASTE = 0.27, MP5 = 0.32, RDPS = 3.61 } },
        { 50, 631, { AGI = 1, INT = 0.58, RAP = 0.4, AP = 0.4, HIT = 0.84, CRIT = 0.66, HASTE = 0.32, MP5 = 0.59, RDPS = 3.52 } },
    },
    [HUNTER_MM] = {
        { 20, 204, { AGI = 1, INT = 0, RAP = 0.43, AP = 0.43, HIT = 0.31, CRIT = 0.21, HASTE = 0.14, MP5 = 0, RDPS = 3.9 } },
        { 30, 312, { AGI = 1, INT = 0.41, RAP = 0.41, AP = 0.41, HIT = 0.47, CRIT = 0.33, HASTE = 0.21, MP5 = 0, RDPS = 3.64 } },
        { 40, 433, { AGI = 1, INT = 0.86, RAP = 0.4, AP = 0.4, HIT = 0.62, CRIT = 0.52, HASTE = 0.26, MP5 = 0.49, RDPS = 3.35 } },
        { 50, 546, { AGI = 1, INT = 0.88, RAP = 0.39, AP = 0.39, HIT = 0.81, CRIT = 0.68, HASTE = 0.34, MP5 = 0.64, RDPS = 3.36 } },
    },
    [HUNTER_SV] = {
        { 20, 119, { AGI = 1, INT = 0, RAP = 0.44, AP = 0.44, HIT = 0.24, CRIT = 0.17, HASTE = 0.16, MP5 = 0, RDPS = 4.4 } },
        { 30, 192, { AGI = 1, INT = 0, RAP = 0.43, AP = 0.43, HIT = 0.34, CRIT = 0.25, HASTE = 0.23, MP5 = 0, RDPS = 4.23 } },
        { 40, 230, { AGI = 1, INT = 0.31, RAP = 0.38, AP = 0.38, HIT = 0.39, CRIT = 0.32, HASTE = 0.23, MP5 = 0.42, RDPS = 3.72 } },
        { 50, 308, { AGI = 1, INT = 0.81, RAP = 0.37, AP = 0.37, HIT = 0.43, CRIT = 0.42, HASTE = 0.32, MP5 = 0.6, RDPS = 3.6 } },
    },
    [ASSASSINATION] = {
        { 20, 146, { AP = 1, STR = 0.98, AGI = 1.46, HIT = 0.46, CRIT = 0.36, HASTE = 0.28, EXP = 0.38, MDPS = 9.17, ODPS = 3.22 } },
        { 30, 263, { AP = 1, STR = 1, AGI = 1.55, HIT = 0.64, CRIT = 0.58, HASTE = 0.39, EXP = 0.51, MDPS = 8.39, ODPS = 3.15 } },
        { 40, 424, { AP = 1, STR = 0.99, AGI = 1.64, HIT = 0.76, CRIT = 0.9, HASTE = 0.47, EXP = 0.68, MDPS = 7.19, ODPS = 3.85 } },
        { 50, 628, { AP = 1, STR = 0.99, AGI = 1.67, HIT = 0.96, CRIT = 1.14, HASTE = 0.56, EXP = 0.89, MDPS = 7.24, ODPS = 3.85 } },
    },
    [COMBAT] = {
        { 20, 133, { AP = 1, STR = 0.98, AGI = 1.46, HIT = 0.42, CRIT = 0.36, HASTE = 0.24, EXP = 0.36, MDPS = 10.22, ODPS = 2.91 } },
        { 30, 192, { AP = 1, STR = 1, AGI = 1.52, HIT = 0.59, CRIT = 0.55, HASTE = 0.33, EXP = 0.52, MDPS = 10.64, ODPS = 3.03 } },
        { 40, 232, { AP = 1, STR = 0.99, AGI = 1.51, HIT = 0.76, CRIT = 0.71, HASTE = 0.51, EXP = 0.72, MDPS = 8.94, ODPS = 4.92 } },
        { 50, 362, { AP = 1, STR = 0.99, AGI = 1.52, HIT = 0.86, CRIT = 0.88, HASTE = 0.58, EXP = 0.8, MDPS = 9.22, ODPS = 4.82 }, 0.29 },
    },
    [SUBTLETY] = {
        { 20, 142, { AP = 1, STR = 0.98, AGI = 1.48, HIT = 0.46, CRIT = 0.37, HASTE = 0.21, EXP = 0.38, MDPS = 10.08, ODPS = 2.87 } },
        { 30, 182, { AP = 1, STR = 1, AGI = 1.52, HIT = 0.61, CRIT = 0.55, HASTE = 0.38, EXP = 0.52, MDPS = 10.2, ODPS = 3.42 } },
        { 40, 423, { AP = 1, STR = 0.99, AGI = 1.55, HIT = 0.87, CRIT = 0.77, HASTE = 0.38, EXP = 0.79, MDPS = 8.84, ODPS = 2.64 } },
        { 50, 601, { AP = 1, STR = 0.99, AGI = 1.56, HIT = 1.36, CRIT = 0.95, HASTE = 0.42, EXP = 0.91, MDPS = 7.88, ODPS = 2.36 } },
    },
    [DISCIPLINE] = {
        { 20, 232, { HEAL = 1, SCRIT = 0.09, HASTE = 0.27, INT = 0.46, SPI = 0, MP5 = 0.89 } },
        { 30, 434, { HEAL = 1, SCRIT = 0.14, HASTE = 0.62, INT = 0.69, SPI = 0.43, MP5 = 1.37 } },
        { 40, 678, { HEAL = 1, SCRIT = 0.3, HASTE = 0.74, INT = 0.85, SPI = 0.5, MP5 = 1.6 } },
        { 50, 949, { HEAL = 1, SCRIT = 0.4, HASTE = 1.03, INT = 0.9, SPI = 0.53, MP5 = 1.69 } },
    },
    [HOLY] = {
        { 20, 176, { HEAL = 1, SCRIT = 0.09, HASTE = 0.21, INT = 0.39, SPI = 0, MP5 = 0.82 } },
        { 30, 291, { HEAL = 1, SCRIT = 0.16, HASTE = 0.4, INT = 0.43, SPI = 0, MP5 = 0.87 } },
        { 40, 437, { HEAL = 1, SCRIT = 0.23, HASTE = 0.57, INT = 0.47, SPI = 0.25, MP5 = 0.94 } },
        { 50, 564, { HEAL = 1, SCRIT = 0.3, HASTE = 0.61, INT = 0.47, SPI = 0.25, MP5 = 0.91 } },
    },
    [SHADOW] = {
        { 20, 130, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.75, SHIT = 0, SCRIT = 0.07, HASTE = 0, INT = 0.04, SPI = 0, MP5 = 0 } },
        { 30, 206, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 1.06, SHIT = 0, SCRIT = 0.12, HASTE = 0, INT = 0.24, SPI = 0, MP5 = 0.33 }, 0.79 },
        { 40, 313, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 1.34, SHIT = 0, SCRIT = 0.17, HASTE = 0, INT = 0.67, SPI = 0.04, MP5 = 0.59 }, 0.74 },
        { 50, 461, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 1.28, SHIT = 0, SCRIT = 0.47, HASTE = 0.06, INT = 0.84, SPI = 0.04, MP5 = 1.19 }, 0.27 },
    },
    [ELEMENTAL] = {
        { 20, 123, { DMG = 1, ARCANE = 0, FIRE = 0.16, FROST = 0, HOLY = 0, NATURE = 0.84, SHADOW = 0, PIERCE = 0.8, SHIT = 0.19, SCRIT = 0.06, HASTE = 0.17, INT = 0.03, SPI = 0, MP5 = 0 } },
        { 30, 185, { DMG = 1, ARCANE = 0, FIRE = 0.16, FROST = 0, HOLY = 0, NATURE = 0.84, SHADOW = 0, PIERCE = 0.8, SHIT = 0.28, SCRIT = 0.1, HASTE = 0.12, INT = 0.31, SPI = 0, MP5 = 0.41 }, 0.4 },
        { 40, 302, { DMG = 1, ARCANE = 0, FIRE = 0.11, FROST = 0, HOLY = 0, NATURE = 0.89, SHADOW = 0, PIERCE = 1.2, SHIT = 0.51, SCRIT = 0.29, HASTE = 0.17, INT = 0.51, SPI = 0.04, MP5 = 0.59 }, 0.33 },
        { 50, 389, { DMG = 1, ARCANE = 0, FIRE = 0.1, FROST = 0, HOLY = 0, NATURE = 0.9, SHADOW = 0, PIERCE = 1.24, SHIT = 0.85, SCRIT = 0.41, HASTE = 0.24, INT = 0.65, SPI = 0.36, MP5 = 1.02 } },
    },
    [ENHANCEMENT] = {
        { 20, 279, { AP = 1, STR = 1.97, AGI = 0.45, HIT = 0.78, CRIT = 0.39, HASTE = 0.43, EXP = 0.58, MDPS = 12.93, ODPS = 0, INT = 0.4, DMG = 1.09, ARCANE = 0, FIRE = 0.55, FROST = 0, HOLY = 0, NATURE = 0.54, SHADOW = 0, PIERCE = 1.15 } },
        { 30, 640, { AP = 1, STR = 2, AGI = 0.99, HIT = 1.66, CRIT = 1.02, HASTE = 0.79, EXP = 1.1, MDPS = 13.44, ODPS = 0, INT = 1.21, DMG = 1.4, ARCANE = 0, FIRE = 0.96, FROST = 0, HOLY = 0, NATURE = 0.45, SHADOW = 0, PIERCE = 1.61 } },
        { 40, 915, { AP = 1, STR = 1.99, AGI = 1.07, HIT = 1.95, CRIT = 1.42, HASTE = 0.9, EXP = 1.95, MDPS = 13.61, ODPS = 0, INT = 2.9, DMG = 1.47, ARCANE = 0, FIRE = 0.58, FROST = 0, HOLY = 0, NATURE = 0.89, SHADOW = 0, PIERCE = 2.04 }, 0.31 },
        { 50, 1266, { AP = 1, STR = 1.99, AGI = 1.28, HIT = 2.77, CRIT = 2.17, HASTE = 1.45, EXP = 2.72, MDPS = 13.6, ODPS = 0, INT = 2.72, DMG = 1.64, ARCANE = 0, FIRE = 0.56, FROST = 0, HOLY = 0, NATURE = 1.08, SHADOW = 0, PIERCE = 2.06 } },
    },
    [RESTORATION_SHAMAN] = {
        { 20, 293, { HEAL = 1, SCRIT = 0.14, HASTE = 0.33, INT = 0.57, SPI = 0.14, MP5 = 1.2 } },
        { 30, 401, { HEAL = 1, SCRIT = 0.2, HASTE = 0.47, INT = 0.56, SPI = 0.36, MP5 = 1.15 } },
        { 40, 431, { HEAL = 1, SCRIT = 0.2, HASTE = 0.41, INT = 0.44, SPI = 0.28, MP5 = 0.9 } },
        { 50, 638, { HEAL = 1, SCRIT = 0.31, HASTE = 0.87, INT = 0.53, SPI = 0.33, MP5 = 1.06 } },
    },
    [ARCANE_MAGE] = {
        { 20, 120, { DMG = 1, ARCANE = 1, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.73, SHIT = 0.18, SCRIT = 0.06, HASTE = 0, INT = 0.03, SPI = 0, MP5 = 0 } },
        { 30, 218, { DMG = 1, ARCANE = 0.85, FIRE = 0.15, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.11, SHIT = 0.38, SCRIT = 0.12, HASTE = 0.23, INT = 0.63, SPI = 0.09, MP5 = 0.12 } },
        { 40, 324, { DMG = 1, ARCANE = 0.88, FIRE = 0.12, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.17, SHIT = 0.45, SCRIT = 0.29, HASTE = 0.69, INT = 0.8, SPI = 0.09, MP5 = 0.13 } },
        { 50, 442, { DMG = 1, ARCANE = 0.87, FIRE = 0.13, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.36, SHIT = 0.63, SCRIT = 0.37, HASTE = 0.77, INT = 0.93, SPI = 0.31, MP5 = 0.43 } },
    },
    [FIRE_MAGE] = {
        { 20, 99, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.76, SHIT = 0.15, SCRIT = 0.06, HASTE = 0.16, INT = 0.03, SPI = 0, MP5 = 0 } },
        { 30, 191, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.04, SHIT = 0.3, SCRIT = 0.19, HASTE = 0.12, INT = 0.07, SPI = 0, MP5 = 0 } },
        { 40, 284, { DMG = 1, ARCANE = 0.29, FIRE = 0.71, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.32, SHIT = 0.51, SCRIT = 0.28, HASTE = 0.09, INT = 0.24, SPI = 0.11, MP5 = 0.14 } },
        { 50, 376, { DMG = 1, ARCANE = 0.29, FIRE = 0.71, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.05, SHIT = 0.66, SCRIT = 0.33, HASTE = 0.21, INT = 0.34, SPI = 0.15, MP5 = 0.37 }, 0.29 },
    },
    [FROSTFIRE_MAGE] = {
        { 20, 99, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.79, SHIT = 0.16, SCRIT = 0.07, HASTE = 0.17, INT = 0.03, SPI = 0, MP5 = 0 } },
        { 30, 192, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.06, SHIT = 0.31, SCRIT = 0.19, HASTE = 0.23, INT = 0.07, SPI = 0, MP5 = 0 } },
        { 40, 209, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.11, SHIT = 0.42, SCRIT = 0.29, HASTE = 0.28, INT = 0.16, SPI = 0.05, MP5 = 0.05 } },
        { 50, 286, { DMG = 1, ARCANE = 0, FIRE = 1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.03, SHIT = 0.8, SCRIT = 0.43, HASTE = 0.34, INT = 0.49, SPI = 0.12, MP5 = 0.36 } },
    },
    [FROST_MAGE] = {
        { 20, 93, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.74, SHIT = 0, SCRIT = 0.08, HASTE = 0.17, INT = 0.04, SPI = 0, MP5 = 0 } },
        { 30, 135, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 0.83, SHIT = 0, SCRIT = 0.16, HASTE = 0.23, INT = 0.06, SPI = 0, MP5 = 0 } },
        { 40, 226, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.06, SHIT = 0, SCRIT = 0.2, HASTE = 0.29, INT = 0.09, SPI = 0.02, MP5 = 0.04 } },
        { 50, 377, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 1, HOLY = 0, NATURE = 0, SHADOW = 0, PIERCE = 1.07, SHIT = 0, SCRIT = 0.31, HASTE = 0.3, INT = 0.19, SPI = 0.11, MP5 = 0.2 }, 0.29 },
    },
    [AFFLICTION] = {
        { 20, 106, { DMG = 1, ARCANE = 0, FIRE = 0.04, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.56, SHIT = 0, SCRIT = 0.07, HASTE = 0.11, INT = 0.04, SPI = 0, MP5 = 0 } },
        { 30, 135, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.64, SHIT = 0.02, SCRIT = 0.11, HASTE = 0.15, INT = 0.07, SPI = 0, MP5 = 0.06 } },
        { 40, 137, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.51, SHIT = 0.03, SCRIT = 0.14, HASTE = 0.14, INT = 0.33, SPI = 0.03, MP5 = 0.25 }, 3.7 },
        { 50, 233, { DMG = 1, ARCANE = 0, FIRE = 0.08, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.93, PIERCE = 0.38, SHIT = 0.04, SCRIT = 0.28, HASTE = 0.18, INT = 0.28, SPI = 0.06, MP5 = 0.25 } },
    },
    [AFFLICTION_WRACK] = {
        { 20, 136, { DMG = 1, ARCANE = 0, FIRE = 0.05, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.18, SHIT = 0.03, SCRIT = 0.1, HASTE = 0, INT = 0.05, SPI = 0, MP5 = 0 } },
        { 30, 168, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.08, SHIT = 0.04, SCRIT = 0.19, HASTE = 0, INT = 0.07, SPI = 0, MP5 = 0 } },
        { 40, 231, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.09, SHIT = 0.04, SCRIT = 0.26, HASTE = 0, INT = 0.08, SPI = 0, MP5 = 0 } },
        { 50, 233, { DMG = 1, ARCANE = 0, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 1, PIERCE = 0.06, SHIT = 0.03, SCRIT = 0.29, HASTE = 0.09, INT = 0.48, SPI = 0.06, MP5 = 0.38 } },
    },
    [DEMONOLOGY] = {
        { 20, 98, { DMG = 1, ARCANE = 0, FIRE = 0.64, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.41, PIERCE = 0.48, SHIT = 0.18, SCRIT = 0.07, HASTE = 0.13, INT = 0.12, SPI = 0, MP5 = 0 } },
        { 30, 75, { DMG = 1, ARCANE = 0, FIRE = 0.47, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.53, PIERCE = 0.54, SHIT = 0.2, SCRIT = 0.07, HASTE = 0.15, INT = 0.04, SPI = 0, MP5 = 0.01 }, 0.27 },
        { 40, 190, { DMG = 1, ARCANE = 0, FIRE = 0.45, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.58, PIERCE = 0.51, SHIT = 0.34, SCRIT = 0.14, HASTE = 0.17, INT = 0.57, SPI = 0.01, MP5 = 0.33 } },
        { 50, 280, { DMG = 1, ARCANE = 0, FIRE = 0.44, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.57, PIERCE = 0.54, SHIT = 0.46, SCRIT = 0.23, HASTE = 0.21, INT = 0.54, SPI = 0.08, MP5 = 0.41 } },
    },
    [DEMONOLOGY_FIRE] = {
        { 20, 100, { DMG = 1, ARCANE = 0, FIRE = 0.93, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.13, PIERCE = 0.49, SHIT = 0.2, SCRIT = 0.06, HASTE = 0.14, INT = 0.21, SPI = 0, MP5 = 0 } },
        { 30, 78, { DMG = 1, ARCANE = 0, FIRE = 0.8, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.2, PIERCE = 0.58, SHIT = 0.2, SCRIT = 0.07, HASTE = 0.17, INT = 0.47, SPI = 0, MP5 = 0 } },
        { 40, 182, { DMG = 1, ARCANE = 0, FIRE = 0.78, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.28, PIERCE = 0.51, SHIT = 0.37, SCRIT = 0.13, HASTE = 0.14, INT = 0.73, SPI = 0, MP5 = 0.32 } },
        { 50, 266, { DMG = 1, ARCANE = 0, FIRE = 0.78, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.23, PIERCE = 0.6, SHIT = 0.45, SCRIT = 0.17, HASTE = 0.23, INT = 0.68, SPI = 0.05, MP5 = 0.34 } },
    },
    [DEMONOLOGY_SHADOW] = {
        { 20, 96, { DMG = 1, ARCANE = 0, FIRE = 0.34, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.69, PIERCE = 0.47, SHIT = 0.16, SCRIT = 0.07, HASTE = 0.12, INT = 0.04, SPI = 0, MP5 = 0 } },
        { 30, 72, { DMG = 1, ARCANE = 0, FIRE = 0.14, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.86, PIERCE = 0.51, SHIT = 0.19, SCRIT = 0.06, HASTE = 0.12, INT = 0.04, SPI = 0, MP5 = 0.03 }, 0.29 },
        { 40, 198, { DMG = 1, ARCANE = 0, FIRE = 0.12, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.89, PIERCE = 0.5, SHIT = 0.32, SCRIT = 0.14, HASTE = 0.2, INT = 0.41, SPI = 0.02, MP5 = 0.33 } },
        { 50, 294, { DMG = 1, ARCANE = 0, FIRE = 0.1, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.9, PIERCE = 0.49, SHIT = 0.46, SCRIT = 0.29, HASTE = 0.18, INT = 0.39, SPI = 0.1, MP5 = 0.47 } },
    },
    [DESTRUCTION] = {
        { 20, 95, { DMG = 1, ARCANE = 0, FIRE = 0.9, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.14, PIERCE = 0.5, SHIT = 0.16, SCRIT = 0.07, HASTE = 0.12, INT = 0.04, SPI = 0, MP5 = 0 } },
        { 30, 127, { DMG = 1, ARCANE = 0, FIRE = 0.7, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.33, PIERCE = 0.58, SHIT = 0.23, SCRIT = 0.16, HASTE = 0.11, INT = 0.17, SPI = 0, MP5 = 0.16 }, 0.48 },
        { 40, 161, { DMG = 1, ARCANE = 0, FIRE = 0.67, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.35, PIERCE = 0.75, SHIT = 0.35, SCRIT = 0.21, HASTE = 0.14, INT = 0.57, SPI = 0, MP5 = 0.35 } },
        { 50, 283, { DMG = 1, ARCANE = 0, FIRE = 0.67, FROST = 0, HOLY = 0, NATURE = 0, SHADOW = 0.34, PIERCE = 1.41, SHIT = 0.63, SCRIT = 0.28, HASTE = 0.21, INT = 0.34, SPI = 0.04, MP5 = 0.25 } },
    },
    [BALANCE] = {
        { 20, 98, { DMG = 1, ARCANE = 0.85, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.15, SHADOW = 0, PIERCE = 0.78, SHIT = 0.17, SCRIT = 0.06, HASTE = 0.17, INT = 0.03, SPI = 0, MP5 = 0 } },
        { 30, 142, { DMG = 1, ARCANE = 0.77, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.23, SHADOW = 0, PIERCE = 0.78, SHIT = 0, SCRIT = 0.08, HASTE = 0.2, INT = 0.07, SPI = 0, MP5 = 0.07 }, 0.28 },
        { 40, 174, { DMG = 1, ARCANE = 0.67, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.33, SHADOW = 0, PIERCE = 0.79, SHIT = 0, SCRIT = 0.2, HASTE = 0.22, INT = 0.07, SPI = 0, MP5 = 0.27 } },
        { 50, 248, { DMG = 1, ARCANE = 0.62, FIRE = 0, FROST = 0, HOLY = 0, NATURE = 0.38, SHADOW = 0, PIERCE = 0.79, SHIT = 0, SCRIT = 0.26, HASTE = 0.23, INT = 0.38, SPI = 0.03, MP5 = 0.46 }, 0.29 },
    },
    [FERAL] = {
        { 20, 180, { AP = 1, STR = 1.97, AGI = 1.58, HIT = 0.51, CRIT = 0.4, HASTE = 0.29, EXP = 0.46, MDPS = 13.5, ODPS = 0 } },
        { 30, 378, { AP = 1, STR = 2, AGI = 1.68, HIT = 0.6, CRIT = 0.57, HASTE = 0.35, EXP = 0.58, MDPS = 9.49, ODPS = 0 } },
        { 40, 532, { AP = 1, STR = 1.99, AGI = 1.89, HIT = 0.74, CRIT = 0.93, HASTE = 0.45, EXP = 0.69, MDPS = 8.39, ODPS = 0 } },
        { 50, 830, { AP = 1, STR = 2.17, AGI = 1.72, HIT = 1.04, CRIT = 0.95, HASTE = 0.81, EXP = 1.03, MDPS = 8.35, ODPS = 0 } },
    },
    [FERAL_BEAR] = {
        { 20, 68, { STA = 1, STR = 0.29, AGI = 0.28, AP = 0.14, HIT = 0.13, CRIT = 0.05, HASTE = 0.09, EXP = 0.23, DEF = 0.28, DODGE = 0.11, ARMOR = 0.11, MDPS = 2.02 }, 0.25 },
        { 30, 100, { STA = 1, STR = 0.33, AGI = 0.32, AP = 0.16, HIT = 0.2, CRIT = 0.08, HASTE = 0.14, EXP = 0.35, DEF = 0.64, DODGE = 0.17, ARMOR = 0.12, MDPS = 2.28 }, 0.33 },
        { 40, 109, { STA = 1, STR = 0.25, AGI = 0.31, AP = 0.12, HIT = 0.22, CRIT = 0.1, HASTE = 0.15, EXP = 0.39, DEF = 0.68, DODGE = 0.2, ARMOR = 0.12, MDPS = 1.75 } },
        { 50, 176, { STA = 1, STR = 0.22, AGI = 0.38, AP = 0.11, HIT = 0.29, CRIT = 0.13, HASTE = 0.18, EXP = 0.49, DEF = 0.85, DODGE = 0.31, ARMOR = 0.13, MDPS = 1.55 } },
    },
    [RESTORATION_DRUID] = {
        { 20, 317, { HEAL = 1, SCRIT = 0.15, HASTE = 0.38, INT = 0.69, SPI = 0, MP5 = 1.31 } },
        { 30, 466, { HEAL = 1, SCRIT = 0.21, HASTE = 0.39, INT = 0.61, SPI = 0.36, MP5 = 1.12 } },
        { 40, 699, { HEAL = 1, SCRIT = 0.31, HASTE = 0.7, INT = 0.66, SPI = 0.38, MP5 = 1.2 } },
        { 50, 1166, { HEAL = 1, SCRIT = 0.5, HASTE = 1.24, INT = 0.82, SPI = 0.53, MP5 = 1.46 } },
    },
}
local MISSED = { [ARMS] = 0.29, [PROTECTION_PALADIN] = 0.38, [RETRIBUTION] = 0.39, [COMBAT] = 0.3, [ENHANCEMENT] = 0.26, [FERAL_BEAR] = 0.47 }
-- END LEVELS

-- What an effect that is no stat is worth, a chance on hit or one to use:
-- [set] = { [itemID] = as many points of the set's own stat }. Measured with
-- the simulator at 60 as the share of the build's damage the piece adds past
-- its stats, and kept where that is surely there: see pipeline/effect_worth.py.
-- A piece with such an effect that is not here is not judged: see Effects.lua.
-- BEGIN EFFECTS: written by pipeline/effect_worth.py
local EFFECTS = {
    [ARMS] = { [744] = 9.4, [4264] = 10.5, [7284] = 17, [8348] = 10.1, [10455] = 26.5, [10725] = 92.9, [11815] = 35.9, [12631] = 13.4, [12632] = 12.5, [13171] = 11.1, [13382] = 18.7, [16022] = 61.9, [18383] = 7, [19289] = 61.4, [219345] = 11.4, [260205] = 46.3, [274759] = 11.1, [274760] = 6.7, [280032] = 25, [280071] = 6.6 },
    [FURY] = { [744] = 9.6, [4264] = 5, [7284] = 25.5, [8348] = 12, [10455] = 31.9, [10725] = 86.9, [11815] = 10.7, [12631] = 24.7, [12632] = 19.4, [13171] = 11.7, [13382] = 20, [13965] = 53.6, [16022] = 67, [18383] = 13.2, [19289] = 60.7, [22321] = 64.6, [219345] = 13, [260205] = 50.6, [274759] = 8.8, [274760] = 9.2, [280032] = 33.4, [280071] = 7.1 },
    [FURY_2H] = { [4264] = 11.9, [7284] = 16, [8348] = 18.3, [10455] = 31, [10725] = 107, [12631] = 14, [12632] = 14, [13171] = 16.9, [13382] = 17.5, [13965] = 62.2, [14134] = 4.5, [16022] = 66.7, [18383] = 4.3, [19289] = 56.5, [219345] = 13.6, [260205] = 46.8, [272438] = 6.9, [274759] = 13.7, [274760] = 10.2, [280032] = 26.1, [280071] = 8.5 },
    [RETRIBUTION] = { [744] = 34.7, [7284] = 37.3, [8348] = 21.3, [10455] = 47.6, [10725] = 161.3, [11815] = 29.8, [11819] = 34.5, [12631] = 88.6, [12632] = 86.2, [13171] = 34.5, [13382] = 26.8, [13965] = 67.4, [14134] = 19.8, [16022] = 85.7, [18371] = 18.6, [18383] = 76.6, [19289] = 99.3, [20512] = 22.8, [219345] = 21.9, [260205] = 111.6, [272438] = 9.9, [272439] = 21.9, [274759] = 18.1, [274760] = 18.9, [280032] = 50.6, [280071] = 10.6 },
    [HUNTER_BM] = { [8348] = 5.4, [10455] = 15, [10725] = 33.4, [11819] = 10.1, [11905] = 2.6, [13171] = 7.9, [16022] = 23.2, [18371] = 6.2, [219345] = 6.4, [226881] = 11.6, [226883] = 8.2, [260205] = 22, [270226] = 2.7, [274609] = 2.4, [274760] = 5.8, [280032] = 14, [280071] = 5.1 },
    [HUNTER_MM] = { [8348] = 4.6, [10455] = 14.3, [10725] = 27.2, [11819] = 13.5, [11905] = 2.4, [13171] = 7.9, [16022] = 23.2, [18371] = 7.1, [219345] = 6.4, [226881] = 6.7, [226883] = 4.7, [260205] = 22.4, [274760] = 5.5, [280032] = 11.7, [280071] = 5.3 },
    [HUNTER_SV] = { [8348] = 5.5, [10455] = 16.4, [10725] = 19.7, [11819] = 9.5, [11905] = 2.9, [13171] = 9.1, [16022] = 22.7, [18371] = 10.3, [219345] = 6.7, [260205] = 23.6, [274609] = 3.8, [274760] = 5.5, [280032] = 13.5, [280071] = 5.4 },
    [ASSASSINATION] = { [7284] = 64.9, [8348] = 14.6, [10455] = 39.4, [10725] = 100.4, [13171] = 15.8, [13382] = 19.2, [13965] = 37.5, [14134] = 10.9, [16022] = 62.5, [19289] = 98.5, [219345] = 16.2, [260205] = 85.3, [274759] = 5.7, [274760] = 11.2, [280032] = 58.4, [280071] = 8.7 },
    [COMBAT] = { [744] = 8.3, [7284] = 37.2, [8348] = 13.5, [10455] = 28.1, [10725] = 80.8, [13171] = 15.6, [13382] = 17.3, [13965] = 28.1, [14134] = 4, [16022] = 45.1, [19289] = 83.7, [219345] = 12.3, [249470] = 5.1, [260205] = 74.9, [270226] = 3.9, [274759] = 9.5, [274760] = 11.4, [280032] = 36.7, [280071] = 8.3 },
    [SUBTLETY] = { [744] = 6, [7284] = 22.6, [8348] = 8.8, [10455] = 21.5, [10725] = 57.5, [13171] = 11.5, [13382] = 10.2, [13965] = 27.7, [16022] = 33.1, [19289] = 57.7, [219345] = 8.3, [249470] = 4.1, [260205] = 44.3, [274759] = 8.2, [274760] = 8.1, [280032] = 31.7, [280071] = 7.5 },
    [SHADOW] = { [10455] = 12.5, [10725] = 17.3, [11819] = 51.4, [13965] = 6.2, [16022] = 20.3, [18371] = 41.6, [19288] = 15.3, [22268] = 8.7, [219345] = 4.8, [270226] = 5.1, [272439] = 4.1, [280032] = 11.8 },
    [ELEMENTAL] = { [744] = 3.3, [8348] = 4.1, [10455] = 11.1, [10725] = 15.3, [11819] = 19.5, [13171] = 6.3, [13382] = 5.6, [13965] = 5.4, [13968] = 15.9, [16022] = 23.8, [18371] = 18.8, [19288] = 15.3, [22268] = 10.2, [219345] = 5.2, [260205] = 6, [272439] = 1.7, [274759] = 3.3, [274760] = 4.4, [280032] = 7.9 },
    [ENHANCEMENT] = { [744] = 18.4, [7284] = 27.9, [8348] = 18.9, [10455] = 40.9, [10725] = 149.5, [11815] = 29.7, [11819] = 26.7, [12632] = 20.8, [13171] = 22.8, [13382] = 21.9, [13968] = 11.3, [16022] = 106, [18371] = 17.2, [19288] = 9.9, [19289] = 97.8, [219345] = 18.4, [260205] = 96.8, [274759] = 10.1, [274760] = 11.9, [280032] = 46.3 },
    [ARCANE_MAGE] = { [744] = 5.2, [10455] = 10.1, [10725] = 17.9, [11819] = 11.1, [13171] = 5.4, [13382] = 6.8, [13965] = 2.8, [16022] = 27.9, [18371] = 9.7, [19288] = 30.2, [219345] = 2.6, [260205] = 10.9, [280032] = 8.8 },
    [FIRE_MAGE] = { [744] = 4.1, [10455] = 11, [10725] = 13.5, [11819] = 12.5, [13171] = 6.6, [13382] = 6.1, [13965] = 3.8, [14134] = 2.8, [16022] = 68.4, [18371] = 16.7, [19288] = 17, [219345] = 4, [260205] = 7.2, [274759] = 2.8, [274760] = 4.4, [280032] = 9.9 },
    [FROSTFIRE_MAGE] = { [744] = 4.1, [10455] = 11.3, [10725] = 14.8, [11819] = 9, [13171] = 7.2, [13382] = 6.7, [13965] = 6.1, [16022] = 84.2, [18371] = 15.3, [19288] = 7.3, [219345] = 5.8, [260205] = 5.5, [272438] = 2.8, [274759] = 3.9, [274760] = 5, [280032] = 7.8 },
    [FROST_MAGE] = { [744] = 3.4, [10455] = 11.5, [10725] = 14.5, [11819] = 15.5, [13171] = 4.8, [13965] = 3.6, [16022] = 17.5, [18371] = 22.2, [19288] = 11.3, [219345] = 5.2, [249469] = 3.1, [260205] = 5.6, [274760] = 4.6, [280032] = 4.3 },
    [AFFLICTION] = { [10455] = 7.9, [10725] = 12.9, [11819] = 2, [16022] = 18.1, [22268] = 10.1, [219345] = 2.4, [260205] = 4, [274760] = 2.9, [280032] = 10.5 },
    [AFFLICTION_WRACK] = { [10455] = 5.8, [10725] = 9.7, [11819] = 1.9, [13965] = 2.1, [13968] = 9.7, [16022] = 10.8, [22268] = 6.6, [219345] = 2.3, [280032] = 11.2 },
    [DEMONOLOGY] = { [10455] = 6.2, [10725] = 12.6, [16022] = 37, [22268] = 10.4, [260205] = 4.2, [280032] = 7.2 },
    [DEMONOLOGY_FIRE] = { [10455] = 6.4, [10725] = 10.4, [16022] = 57.8, [19288] = 2.9, [22268] = 11.8, [219345] = 2.3, [260205] = 4.4, [274760] = 1.9, [280032] = 9.1 },
    [DEMONOLOGY_SHADOW] = { [10455] = 5.9, [10725] = 14.7, [11819] = 2.3, [16022] = 16.3, [18371] = 2.2, [22268] = 9.1, [260205] = 4, [280032] = 5.3 },
    [DESTRUCTION] = { [10455] = 8, [10725] = 12.3, [11819] = 2, [13965] = 2.6, [16022] = 38.3, [19288] = 3, [22268] = 11.9, [219345] = 3.8, [260205] = 3.8, [274760] = 3.9, [280032] = 8.6 },
    [BALANCE] = { [8348] = 4.6, [10455] = 9.5, [10725] = 11.9, [11819] = 23.2, [13965] = 2.8, [16022] = 13.5, [18371] = 12.6, [19288] = 19.8, [22268] = 10.8, [219345] = 3.8, [260205] = 5.9, [270226] = 1.6, [280032] = 10.1 },
    [FERAL] = { [744] = 9.2, [7284] = 30.6, [8345] = 34.7, [8348] = 11.2, [10455] = 29.6, [10725] = 70.6, [11815] = 6.2, [11819] = 5.7, [13171] = 16.4, [13382] = 17.4, [14134] = 4.6, [16022] = 48.3, [18371] = 6.3, [19289] = 31.9, [22321] = 33.3, [219345] = 12.8, [260205] = 27.1, [274759] = 7.8, [274760] = 9.8, [280032] = 44.1, [280071] = 10.2 },
}
-- END EFFECTS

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
    DRUID = { 4, 5, 6, 10, 13, 15 },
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
-- above } and with no weight under its keys, MISS = how far the weights were
-- found to lie from the simulator, in percent of the character, KIND = "dagger"
-- or "blade" where that in the main hand makes the build, EFFECTS = { [itemID]
-- = what the piece's effect is worth, where that was measured } }, scaled so that a point of the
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

-- The sets whose strikes are told by the kind of weapon in the main hand, a
-- dagger or anything else, and the kind each was weighed with. A weapon of
-- the other kind makes a lesser character than its stats show. Measured at 60
-- with the same damage per second in the main hand: Combat does 323 with a
-- mace there and 278 with a dagger, and Assassination, 303 with its daggers,
-- has no Mutilate without one. Subtlety does 386 and 377, and is not one.
-- No gain is claimed for leaving the kind: see Score.lua's LeavesKind.
local BY_MAIN_HAND = { [ASSASSINATION] = "dagger", [COMBAT] = "blade" }

-- `set` as ns.WeightsFor gives one: { name = weight } with the unit's at 1,
-- and for a name where its stat stops being worth that.
local function Expand(short, set, caps)
    local weights = { BASE = BASE[short] or 0, LIFE = LIFE[short], GROWTH = GROWTH[unitOf[short]], CAPS = {},
        MISS = MISSED[short] or 0, KIND = BY_MAIN_HAND[short], EFFECTS = EFFECTS[short] or {} }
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
        to = rows[i] or { MAX_LEVEL, BASE[short] or 0, top, MISSED[short] }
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
    weights.MISS = (from[4] or 0) + ((to[4] or 0) - (from[4] or 0)) * share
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

-- The tree a class is assumed to be until its talents say: its number.
function ns.UsualTree(class)
    local sets = CLASS_WEIGHTS[class]
    return sets and sets.default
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

-- A character is of one class for good, and most of this file is the other
-- classes' weights: they are let go once it is known whose are wanted. The
-- pipeline, which reads this file with no character, keeps them all.
local function KeepOnly(class)
    local kept = {}
    for _, set in ipairs(CLASS_WEIGHTS[class]) do kept[set] = true end
    -- The sets a class's builds and other specs are scored by, by name.
    local builds = { WARRIOR = { "twohand" }, WARLOCK = { "wrack", "fire", "shadow" }, MAGE = { "frostfire" },
        DRUID = { "bear" } }
    for _, name in ipairs(builds[class] or {}) do kept[NAMED[name]] = true end
    for _, by in ipairs({ LEVELS, MISSED, EFFECTS, CAPS, BASE, LIFE, unitOf }) do
        for set in pairs(by) do
            if not kept[set] then by[set] = nil end
        end
    end
    for name, set in pairs(NAMED) do
        if not kept[set] then NAMED[name] = nil end
    end
    for other in pairs(CLASS_WEIGHTS) do
        if other ~= class then CLASS_WEIGHTS[other], VARIANT[other] = nil, nil end
    end
end
local playerClass = UnitClass and select(2, UnitClass("player"))
if playerClass and CLASS_WEIGHTS[playerClass] then KeepOnly(playerClass) end
