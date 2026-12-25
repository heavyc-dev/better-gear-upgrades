-- Scores an item for the player's class and talents and compares it with what
-- is equipped.
local _, ns = ...

local GetItemStats, GetItemInfoInstant = C_Item.GetItemStats, C_Item.GetItemInfoInstant

local SHIRT, MAINHAND, OFFHAND, RANGED = 4, 16, 17, 18
local TRINKET = { [13] = true, [14] = true }
local DUAL_WIELD_SPELL, ROGUE_DUAL_WIELD_LEVEL = 674, 10

-- Equip location -> the inventory slots it can go in.
local SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 },
    INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 },
    INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
    INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_CLOAK = { 15 },
    INVTYPE_WEAPON = { MAINHAND }, INVTYPE_2HWEAPON = { MAINHAND }, INVTYPE_WEAPONMAINHAND = { MAINHAND },
    INVTYPE_WEAPONOFFHAND = { OFFHAND }, INVTYPE_SHIELD = { OFFHAND }, INVTYPE_HOLDABLE = { OFFHAND },
    INVTYPE_RANGED = { RANGED }, INVTYPE_RANGEDRIGHT = { RANGED }, INVTYPE_THROWN = { RANGED },
    INVTYPE_RELIC = { RANGED },
}
local ONE_HAND_BOTH = { MAINHAND, OFFHAND }

local class = UnitClassBase("player")
-- A way of scoring: the weights of a spec, and the gear a piece is compared
-- with. `main` is the spec the player is, or has chosen to be scored as,
-- against what is worn. `second` is another spec the player asked to hear
-- about, against the best of what they hold for it: see BestHeld. Each keeps
--   weights = the spec's, false when there is none, nil until asked for
--   key     = the spec, as ns.Specs names it
--   gear    = for the second, [slot] = the piece compared with
--   worn    = the score of that gear, see WornScore
--   capped  = [n] = how much it has of the nth of the weights' capped stats
--   pending = whether a piece of it had yet to load when last compared with
-- Everything below scores in `ctx`, which is `main` but inside ns.AsSecond.
local main, second = {}, {}
local ctx = main
-- A piece that changes what the character is worth by less than this share
-- is not worth changing for: it is neither an upgrade nor a downgrade.
local NEGLIGIBLE = 0.005
-- The weights are a measurement, and for some specs at some levels a rough
-- one: where they were found to lie further from the simulator than a quarter
-- of a percent of the character, over real changes of gear, nothing is said of
-- a piece under twice that, and percents are written whole, with no decimal
-- the measurement does not bear out. See LEVELS in Weights.lua.
local Weights
local function Negligible()
    local weights = Weights()
    return math.max(NEGLIGIBLE, 2 * (weights and weights.MISS or 0) / 100)
end

-- The talent tree with the most points, by the talent window's tab order,
-- and the build: the points in each tree and in each talent, which tell
-- apart the builds of a tree that have weights of their own. The tree is
-- nil until a point is spent. Forever keeps a class's three trees as the
-- trait groups of one trait tree.
--
-- The tree a character was last scored as stays the one until another has
-- LEAD_MARGIN more points: a point or two spent across, or two trees level
-- with each other, do not turn every number on the screen into another
-- spec's. It is remembered between sessions. With none remembered and two
-- trees level, the class's usual tree is the one, if it is one of them.
local LEAD_MARGIN = 3
local function LeadTree()
    local configID = C_ClassTalents.GetActiveConfigID()
    local config = configID and C_Traits.GetConfigInfo(configID)
    local treeID = config and config.treeIDs[1]
    local groups = treeID and C_Traits.GetGroupDisplayInfoByTreeID(treeID)
    if not groups or #groups == 0 then return nil end
    table.sort(groups, function(a, b) return a.orderIndex < b.orderIndex end)
    local ids, tab = {}, {}
    for i, group in ipairs(groups) do
        ids[i], tab[group.groupID] = group.groupID, i
    end
    local lead, most, points = nil, 0, {}
    for _, group in ipairs(C_Traits.GetGroupCurrencyInfo(configID, ids) or {}) do
        local currency = group.currencyInfos and group.currencyInfos[1]
        local spent, index = currency and currency.spent or 0, tab[group.traitNodeGroupID]
        if index then
            points[index] = spent
            most = math.max(most, spent)
        end
    end
    if most > 0 then
        local saved = ns.DB()
        local kept, usual = saved.lead, ns.UsualTree(class)
        if kept and (points[kept] or 0) > 0 and most - points[kept] < LEAD_MARGIN then
            lead = kept
        elseif points[usual] == most then
            lead = usual
        else
            for index = 1, #ids do
                if points[index] == most then
                    lead = index
                    break
                end
            end
        end
        saved.lead = lead
    end
    -- The points in each talent, by the number the client knows its
    -- definition by. A client that does not answer for these has none.
    local ranks = {}
    pcall(function()
        for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
            local node = C_Traits.GetNodeInfo(configID, nodeID)
            local entryID = node and (node.activeEntry and node.activeEntry.entryID or node.entryIDs and node.entryIDs[1])
            local entry = entryID and C_Traits.GetEntryInfo(configID, entryID)
            if entry and entry.definitionID then ranks[entry.definitionID] = node.activeRank or node.currentRank or 0 end
        end
    end)
    return lead, { spent = points, rank = function(definitionID) return ranks[definitionID] or 0 end }
end

-- Whether the main hand holds a two-hander.
local function TwoHanded()
    local link = GetInventoryItemLink("player", MAINHAND)
    return link ~= nil and select(4, GetItemInfoInstant(link)) == "INVTYPE_2HWEAPON"
end

-- The weights of a way of scoring. The main spec is the one the player
-- chose, or the talent tree with the most points; the second only one chosen.
-- A tree's builds are told apart by the character's talents either way.
local function Resolve(context)
    if context.weights == nil then
        local lead, build = LeadTree()
        -- What is in the main hand tells two builds of a tree apart, as talents
        -- do others. The second spec's is the main hand of the gear it is
        -- compared with, once that is chosen: see BestHeld.
        main.twoHand = TwoHanded()
        local twoHand = main.twoHand
        if context == second and second.hands ~= nil then twoHand = second.hands end
        if build then build.twoHand = twoHand end
        local chosen = ns.DB()
        local key = chosen.second
        if context == main then key = chosen.spec or lead end
        context.key, context.holding = key, nil
        local level = UnitLevel("player")
        if context == second and not key then
            context.weights = false
        elseif type(key) == "string" then
            context.weights = ns.WeightsFor(class, nil, key, level) or false
        else
            context.weights = ns.WeightsFor(class, key, build, level) or false
            -- The weights of the same talents with a two-hander, or without
            -- one: a piece that changes what the hands hold is scored as the
            -- build it makes. See Rebuilt.
            if build then
                context.holding = function(twoHand)
                    return ns.WeightsFor(class, key, { rank = build.rank, spent = build.spent, twoHand = twoHand }, level)
                        or false
                end
            end
        end
    end
    return context.weights
end

function Weights()
    return Resolve(ctx)
end

-- The weights of the build the hands make: with a two-hander in the main
-- hand, or without. The same for both in every tree but Fury's.
local function Holding(twoHand)
    local weights = Weights()
    return ctx.holding and ctx.holding(twoHand) or weights
end

-- The spec scores are for: "Arms". Nil for a class this addon does not know.
function ns.ScoredAs()
    return Resolve(main) and ns.SpecName(class, main.key) or nil
end

-- The specs the player can be scored as, see ns.Specs, and the name of the
-- one their talents make them.
function ns.SpecChoices()
    return ns.Specs(class), ns.SpecName(class, (LeadTree()))
end

-- Talents changed, or the spec chosen: every score is stale.
function ns.ResetWeights()
    for _, context in ipairs({ main, second }) do
        context.weights, context.worn, context.gear, context.sets = nil, nil, nil, nil
    end
    second.hands = nil
end

-- What is in a slot of the gear a piece is compared with.
local function Worn(slot)
    if ctx.gear then return ctx.gear[slot] end
    return GetInventoryItemLink("player", slot)
end

-- [item] = { stats = what the client lists for it and what its effects add,
-- set = its set, see ns.Effects }. An item's stats do not change, and its
-- tooltip takes time to read, so they are kept. A set's bonuses turn on what
-- is worn: a piece of a set is kept only until gear changes.
local read = {}
-- [key] = true for each kept piece of a set: the few to forget when gear
-- changes, without looking through everything kept to find them.
local readSets = {}

-- What a link is kept under: the item with its enchant, gems and suffix, and
-- whatever a link has past the level and spec of the player who made it,
-- which the client writes into every link and which change nothing of the item.
local FIELD = "[^:|]*"
local KEPT = "item:(" .. FIELD .. (":?" .. FIELD):rep(7) .. "):?" .. FIELD .. ":?" .. FIELD .. "([^|]*)"
local function Key(item)
    if type(item) ~= "string" then return item end
    local kept, rest = item:match(KEPT)
    return kept and (kept .. rest) or item
end

-- Gear changed: what is worn has a new score. With `sameWorn`, only what is
-- carried or banked did: a set's bonuses turn on what is worn, and what was
-- read of its pieces stands.
function ns.ResetWorn(sameWorn)
    ns.ForgetHeld()
    -- A two-hander taken up or put down is another build: see Resolve.
    local reweigh = main.twoHand ~= nil and main.twoHand ~= TwoHanded()
    for _, context in ipairs({ main, second }) do
        context.worn, context.pending, context.gear, context.sets = nil, false, nil, nil
        if reweigh then context.weights = nil end
    end
    if sameWorn then return end
    for key in pairs(readSets) do read[key] = nil end
    wipe(readSets)
end

-- Whether an answer given since the last reset left out a worn piece, or one
-- held for the second spec, that had not loaded. Such answers are worth making
-- again once it has.
function ns.WornPending()
    return main.pending or second.pending
end

-- Whether the player can hold a weapon in the off hand, now or at `level`.
function ns.CanDualWield(level)
    return IsPlayerSpell(DUAL_WIELD_SPELL)
        or (class == "ROGUE" and (level or UnitLevel("player")) >= ROGUE_DUAL_WIELD_LEVEL)
end

-- The slots this item could go in for this player. Nil when the player's
-- class cannot equip it. `level` asks about a level the player has yet to reach.
function ns.SlotsFor(item, level)
    local _, _, _, equipLoc, _, itemClass, subclass = GetItemInfoInstant(item)
    local slots = SLOTS[equipLoc]
    level = level or UnitLevel("player")
    if not slots or not ns.CanEquip(class, level, itemClass, subclass, equipLoc) then return nil end
    if equipLoc == "INVTYPE_WEAPON" then
        if ns.CanDualWield(level) then slots = ONE_HAND_BOTH end
    elseif equipLoc == "INVTYPE_WEAPONOFFHAND" and not ns.CanDualWield(level) then
        -- A weapon for the off hand alone is no use without dual wield.
        return nil
    end
    return slots, equipLoc
end

-- The lines that make a piece one of a kind: "Unique", which is carried only
-- once, and "Unique-Equipped", which is worn only once.
local UNIQUE, UNIQUE_EQUIPPED = ITEM_UNIQUE or "Unique", ITEM_UNIQUE_EQUIPPABLE or "Unique-Equipped"

-- Whether a piece's tooltip says it is one of a kind.
local function Unique(tooltip)
    for _, line in ipairs(tooltip and tooltip.lines or {}) do
        local text = line.leftText
        if text == UNIQUE or (text and text:sub(1, #UNIQUE_EQUIPPED) == UNIQUE_EQUIPPED) then return true end
    end
    return false
end

-- An item's stats, with what its enchant adds, its set, and whether it is
-- one of a kind. Nil while the client has not loaded it.
local function Read(item)
    local key = Key(item)
    local entry = read[key]
    if entry then return entry end
    local listed = GetItemStats(item)
    if not listed then return nil end
    local tooltip = C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(item)
        or C_TooltipInfo.GetItemByID(GetItemInfoInstant(item))
    local effects, set, plain, unscored = ns.Effects(tooltip, listed)
    local stats = {}
    for stat, value in pairs(listed) do stats[stat] = value end
    for stat, value in pairs(effects) do stats[stat] = (stats[stat] or 0) + value end
    -- An enchant is the second number of a link, and the data has what each adds.
    local enchant = ns.enchants[tonumber(tostring(item):match("item:%d+:(%d+)")) or 0]
    for stat, value in pairs(enchant or {}) do stats[stat] = (stats[stat] or 0) + value end
    -- A random suffix's line, "+11 Spell Damage". An enchant's reads the same
    -- and is counted already: only what the lines have past it is the suffix's.
    for stat, value in pairs(plain or {}) do
        stats[stat] = (stats[stat] or 0) + math.max(0, value - (enchant and enchant[stat] or 0))
    end
    entry = { stats = stats, set = set, enchant = enchant, unique = Unique(tooltip), unscored = unscored,
        id = GetItemInfoInstant(item) }
    read[key] = entry
    if set then readSets[key] = true end
    return entry
end

-- Whether an item is gear at all, whoever can wear it and at whatever level.
function ns.IsGear(item)
    return SLOTS[select(4, GetItemInfoInstant(item))] ~= nil
end

-- Read an item before it is asked about, so that the asking finds it read:
-- see Upgrades.lua, which does so for the gear it will look through.
function ns.ReadAhead(item)
    Read(item)
end

-- What stats are worth to this player in an inventory slot. The slot matters
-- for a weapon: its damage is worth less in the off hand. `weights` are
-- another build's, when it is not the one being scored.
local function Worth(stats, slot, weights)
    local w = weights or Weights()
    local score = 0
    for stat, value in pairs(stats) do
        local weight = w[stat]
        if weight then score = score + weight * value end
    end
    local dps = stats[ns.DPS_KEY]
    if dps then
        local weight
        if slot == RANGED then
            weight = w.RDPS
        elseif slot == OFFHAND then
            weight = w.ODPS
        else
            weight = w.MDPS
        end
        if weight then score = score + weight * dps end
    end
    return score
end

-- What a piece's effect that is no stat is worth, where the simulator has
-- measured it for the spec: see EFFECTS in Weights.lua. Nil where it has not.
local function EffectWorth(entry, weights)
    local w = weights or Weights()
    return w and entry.unscored and w.EFFECTS[entry.id] or nil
end

-- An item's worth to this player in an inventory slot. Nil while the client
-- has not loaded it.
local function Score(item, slot)
    local entry = Weights() and Read(item)
    return entry and Worth(entry.stats, slot) + (EffectWorth(entry) or 0)
end

-- A set as the gear compared with has it. A tooltip tells a set by what is
-- worn: how many of its pieces, which bonuses the player has, which more
-- pieces would bring. The second spec's gear is not what is worn, and has
-- `pieces` of the set where `set.worn` are on: the same set with its bonuses
-- moved to that count. Exact where none of the set is worn, as when it waits
-- in the bank, and where none of it is in that gear. In between, the bonuses
-- the player has are not told apart by how many pieces each takes: with more
-- pieces than are worn they are all kept, and with fewer all lost.
local function Fitted(set, pieces)
    if pieces == set.worn then return set end
    local function At(count)
        if count == set.worn + 1 then return set.next end
        if count > set.worn + 1 then return set.later[count] end
        return count == set.worn and set.last or nil
    end
    local fitted = { name = set.name, worn = pieces, active = {}, bonuses = {}, next = At(pieces + 1) or {},
        later = {} }
    local function Have(bonus)
        for stat, value in pairs(bonus or {}) do fitted.active[stat] = (fitted.active[stat] or 0) + value end
        if bonus and next(bonus) then fitted.last = bonus end
    end
    if pieces > set.worn then
        Have(set.active)
        fitted.last = set.last
        for _, bonus in ipairs(set.bonuses or {}) do fitted.bonuses[#fitted.bonuses + 1] = bonus end
        for count = set.worn + 1, pieces do
            Have(At(count))
            if At(count) and next(At(count)) then
                fitted.bonuses[#fitted.bonuses + 1] = { stats = At(count), pieces = count }
            end
        end
    end
    local most = set.worn + 1
    for count in pairs(set.later) do most = math.max(most, count) end
    for count = pieces + 2, most do fitted.later[count] = At(count) end
    return fitted
end

-- The set of a piece's entry, as the gear compared with has it.
local function TheSet(entry)
    local set = entry and entry.set
    if not set or not ctx.gear then return set end
    ctx.sets = ctx.sets or {}
    if not ctx.sets[set.name] then
        local pieces = 0
        for _, link in pairs(ctx.gear) do
            local other = Read(link)
            if other and other.set and other.set.name == set.name then pieces = pieces + 1 end
        end
        ctx.sets[set.name] = Fitted(set, pieces)
    end
    return ctx.sets[set.name]
end

local function SetOf(item)
    return TheSet(item and Read(item))
end

-- The bonuses of a set the player has that `removed` of its pieces taken off
-- would lose: each that takes more pieces than are left. How many pieces a
-- bonus takes is known once a tooltip has shown it gray, see Effects.lua.
-- One not yet known is lost when it is the set's last, or when a bonus
-- listed before it is lost, as the tooltip lists them from fewest pieces up;
-- otherwise it is kept, as one left by the last bonus always was.
local function Lost(set, removed)
    local left, lost = set.worn - removed, {}
    local bonuses = set.bonuses or {}
    for i, bonus in ipairs(bonuses) do
        local pieces = bonus.pieces or ns.SetBonusPieces(set.name, bonus.text)
        local gone
        if pieces then
            gone = pieces > left
        else
            gone = i == #bonuses or lost[1] ~= nil
        end
        if gone then lost[#lost + 1] = bonus.stats end
    end
    return lost
end

-- The set bonuses gained and lost when `items` go on in place of the worn
-- `links`, counted for each set over all its pieces that come and go.
--   gained, lost = SetBonuses(items, links)
-- Each is a list of the bonuses' stats. More of a set brings the bonus that
-- takes one more piece, and with two more the one that takes two; fewer of
-- it loses the bonuses that take more than are left, see Lost.
local function SetBonuses(items, links)
    local sets = {}
    local function Count(item, step)
        local entry = item and Read(item)
        local set = entry and entry.set and TheSet(entry)
        if not set then return end
        local counted = sets[set.name] or { pieces = 0 }
        sets[set.name] = counted
        counted.pieces = counted.pieces + step
        if step > 0 then counted.new = set else counted.old = set end
    end
    for _, item in ipairs(items) do Count(item, 1) end
    for i = 1, links.n or #links do Count(links[i], -1) end
    local gained, lost = {}, {}
    for _, counted in pairs(sets) do
        if counted.pieces > 0 then
            gained[#gained + 1] = counted.new.next
            if counted.pieces > 1 then gained[#gained + 1] = counted.new.later[counted.new.worn + 2] end
        elseif counted.pieces < 0 then
            for _, bonus in ipairs(Lost(counted.old, -counted.pieces)) do lost[#lost + 1] = bonus end
        end
    end
    return gained, lost
end

-- What set bonuses are gained and lost when `item` goes on in place of the
-- worn pieces given, see SetBonuses.
local function SetChange(item, ...)
    local gained, lost = SetBonuses({ item }, { n = select("#", ...), ... })
    local change = 0
    for _, bonus in ipairs(gained) do change = change + Worth(bonus) end
    for _, bonus in ipairs(lost) do change = change - Worth(bonus) end
    return change
end

-- What the set of `item` goes on to give, once the item is on in `slot`, as
-- more of the set's pieces follow it.
--   rungs = ns.SetLadder(item, slot)
-- rungs holds { how many more pieces, what the bonuses they have brought by
-- then are worth }, fewest first, for each number of pieces that brings a
-- bonus worth something. It counts the bonuses alone: what the pieces
-- themselves would add is not known until they are seen. Nil for a piece of
-- no set, and for one that takes the place of a piece of its own set.
function ns.SetLadder(item, slot)
    local set, replaced = SetOf(item), SetOf(Worn(slot))
    if not set or (replaced and replaced.name == set.name) then return nil end
    local counts = {}
    for pieces in pairs(set.later) do counts[#counts + 1] = pieces end
    table.sort(counts)
    local rungs, total = {}, 0
    for _, pieces in ipairs(counts) do
        local worth = Worth(set.later[pieces])
        if worth > 0 then
            total = total + worth
            rungs[#rungs + 1] = { pieces - set.worn - 1, total }
        end
    end
    return rungs
end

-- The client's "Requires Level %d" line, as a pattern.
local LEVEL_LINE = ns.Pattern(ITEM_MIN_LEVEL or "Requires Level %d")
-- Its "Requires %s - %s" line, a faction and the standing with it, and that
-- as a pattern.
ns.STANDING = ITEM_REQ_REPUTATION or "Requires %s - %s"
local STANDING_LINE = ns.Pattern(ns.STANDING)
ns.STANDING_LINE = STANDING_LINE

local function Red(color)
    return color and color.r > 0.9 and color.g < 0.3 and color.b < 0.3
end

-- Whether an item's tooltip shows a requirement this character does not
-- meet. The game prints those in red: a class, a reputation, a PvP rank, a
-- level on the left of a line, and on the right the kind of weapon or armor
-- when the character cannot use it. With ignoreLevel the level does not
-- count: that one is met by leveling.
--   unusable, kind, standing = ns.Unusable(tooltipData [, ignoreLevel])
-- `kind` is the kind of weapon or armor, as the game names it, when that is
-- all the character lacks: a weapon of a kind the class can use is one a
-- weapon master has yet to teach. `standing` is the game's line that asks a
-- standing with a faction, "Requires Argent Dawn - Honored", when that is all.
function ns.Unusable(tooltipData, ignoreLevel)
    local kind, standing
    for _, line in ipairs(tooltipData and tooltipData.lines or {}) do
        if Red(line.leftColor) then
            local text = line.leftText or ""
            if text:find(STANDING_LINE) then
                standing = text
            elseif not (ignoreLevel and text:find(LEVEL_LINE)) then
                return true
            end
        end
        if Red(line.rightColor) then kind = line.rightText or "" end
    end
    if kind and standing then return true end
    if kind then return true, kind ~= "" and kind or nil end
    if standing then return true, nil, standing end
    return false
end

-- The score of what is in a slot: 0 for an empty slot, nil for a piece the
-- client has yet to load.
local function EquippedScore(slot)
    local link = Worn(slot)
    if not link then return 0 end
    local score = Score(link, slot)
    if not score then ctx.pending = true end
    return score
end

-- Whether a piece has an effect that is no stat, a chance on hit or one to
-- use, that was not measured for the spec either: what it is worth cannot be
-- told, and neither can what a piece gains over it. See Effects.lua.
local function Unscored(link)
    local entry = link and Read(link)
    return entry ~= nil and entry.unscored == true and not EffectWorth(entry)
end

-- What makes two links the same piece: the item and its random suffix, "of
-- the Bear" or "of the Monkey". Enchants and the rest do not.
local function Piece(item)
    if type(item) == "number" then return item .. ":" end
    return (item:match("item:(%d+)") or "") .. ":"
        .. (item:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d*)") or "")
end
ns.Piece = Piece

-- How much of a capped stat, hit or expertise, some stats hold.
local function Amount(stats, cap)
    local amount = 0
    for _, key in ipairs(cap.keys) do amount = amount + (stats[key] or 0) end
    return amount
end

-- What so much of a capped stat is worth in all: each point what its stretch
-- makes it, and nothing past the last stretch.
local function Value(cap, amount)
    local value, from = 0, 0
    for _, stretch in ipairs(cap.stretches) do
        local to = math.min(amount, stretch[1])
        if to > from then value = value + (to - from) * cap.weight * stretch[2] end
        from = stretch[1]
        if amount <= from then break end
    end
    return value
end

-- What the capped stats on some stats are worth with nothing else worn: each
-- point at the most it can be. The weights leave these stats out, see CAPS in
-- Weights.lua, and a comparison counts them by what is worn, see CapChange.
-- A piece scored by itself has only this to count them by: without it a piece
-- of hit, or for some specs of crit, would score as though it had none.
local function CappedAlone(stats, weights)
    local worth = 0
    for _, cap in ipairs((weights or Weights()).CAPS or {}) do
        worth = worth + Value(cap, Amount(stats, cap))
    end
    return worth
end

-- The score of everything worn, shirt and tabard aside, with the set bonuses
-- the player has. Kept once every piece has loaded. Counts as well how much
-- of each capped stat is worn, in ctx.capped.
local function WornScore()
    if ctx.worn then return ctx.worn end
    local caps = Weights().CAPS
    local total, complete, sets, capped = 0, true, {}, {}
    local function Count(stats)
        for i, cap in ipairs(caps) do capped[i] = (capped[i] or 0) + Amount(stats, cap) end
    end
    Count({})
    for slot = 1, RANGED do
        if slot ~= SHIRT then
            local score = EquippedScore(slot)
            total, complete = total + (score or 0), complete and score ~= nil
            local link = score and Worn(slot)
            local entry = link and Read(link)
            if entry then
                Count(entry.stats)
                local set = TheSet(entry)
                if set and not sets[set.name] then
                    sets[set.name] = true
                    total = total + Worth(set.active)
                    Count(set.active)
                end
            end
        end
    end
    for i, cap in ipairs(caps) do total = total + Value(cap, capped[i]) end
    ctx.capped = capped
    if complete then ctx.worn = total end
    return total
end

-- What the capped stats gain and lose when `item` goes on in place of the
-- worn pieces given, counting the set bonuses that come and go with it: what
-- they are worth after, less what they are worth now. A point of hit past the
-- cap is worth nothing, and one that only makes up for a point taken off is
-- worth what that one was.
local function CapChange(item, ...)
    local caps = Weights().CAPS
    if not caps[1] then return 0 end
    local links = { n = select("#", ...), ... }
    local added, removed = SetBonuses({ item }, links)
    table.insert(added, 1, Read(item).stats)
    for i = 1, links.n do
        local theirs = links[i] and Read(links[i])
        if theirs then removed[#removed + 1] = theirs.stats end
    end
    WornScore()
    local change = 0
    for i, cap in ipairs(caps) do
        local after = ctx.capped[i]
        for _, stats in ipairs(added) do after = after + Amount(stats, cap) end
        for _, stats in ipairs(removed) do after = after - Amount(stats, cap) end
        change = change + Value(cap, after) - Value(cap, ctx.capped[i])
    end
    return change
end

-- What set bonuses and capped stats change by when `items` go on together in
-- place of the worn pieces given. As SetChange and CapChange, for more than
-- one piece: two of one set bring the bonus that takes one more piece and the
-- one that takes two.
local function PairChange(items, ...)
    local links = { n = select("#", ...), ... }
    local added, removed = SetBonuses(items, links)
    local change = 0
    for _, bonus in ipairs(added) do change = change + Worth(bonus) end
    for _, bonus in ipairs(removed) do change = change - Worth(bonus) end
    for _, item in ipairs(items) do added[#added + 1] = Read(item).stats end
    for i = 1, links.n do
        local entry = links[i] and Read(links[i])
        if entry then removed[#removed + 1] = entry.stats end
    end
    WornScore()
    for i, cap in ipairs(Weights().CAPS) do
        local after = ctx.capped[i]
        for _, stats in ipairs(added) do after = after + Amount(stats, cap) end
        for _, stats in ipairs(removed) do after = after - Amount(stats, cap) end
        change = change + Value(cap, after) - Value(cap, ctx.capped[i])
    end
    return change
end

-- The stamina on what the player wears, with the set bonuses they have. With
-- `compared`, on the gear compared with instead: the second spec's.
local function WornStamina(compared)
    local stamina, sets = 0, {}
    for slot = 1, INVSLOT_TABARD or 19 do
        local link
        if compared then link = Worn(slot) else link = GetInventoryItemLink("player", slot) end
        local entry = link and Read(link)
        if link and not entry then ctx.pending = true end
        if entry then
            stamina = stamina + (entry.stats.ITEM_MOD_STAMINA_SHORT or 0)
            local set = entry.set
            if compared then set = TheSet(entry) end
            if set and not sets[set.name] then
                sets[set.name] = true
                stamina = stamina + (set.active and set.active.ITEM_MOD_STAMINA_SHORT or 0)
            end
        end
    end
    return stamina
end

-- The first 20 points of stamina give a point of health each, and each past
-- them what the client says.
local STAMINA_STAT, STAMINA_BREAK = 3, 20
local function HealthOf(stamina, perPoint)
    return math.min(STAMINA_BREAK, stamina) + math.max(0, stamina - STAMINA_BREAK) * perPoint
end

-- The player's health without what buffs add to it: Power Word: Fortitude,
-- Blood Pact, a scroll or an elixir of stamina. The client gives stamina as
-- the character's own, and on top of it what gear and buffs add together, so
-- the buffs' part is that less the stamina on what is worn. The health it
-- gives is taken off, and what a debuff took off is given back. A buff that
-- adds health and not stamina is not told apart. A druid's forms add
-- stamina as a buff does, and a bear's worth is its health in its form, so a
-- druid's health is taken as it stands.
local function OwnHealth()
    local health = UnitHealthMax and UnitHealthMax("player") or 0
    if health <= 0 or class == "DRUID" or not UnitStat then return health end
    local _, stamina, positive, negative = UnitStat("player", STAMINA_STAT)
    if not stamina then return health end
    local buffed = math.max(0, (positive or 0) - WornStamina()) + (negative or 0)
    local perPoint = UnitHPPerStamina and UnitHPPerStamina("player") or 10
    return health - (HealthOf(stamina, perPoint) - HealthOf(stamina - buffed, perPoint))
end

-- Everything the character is worth: what is worn, and what the character is
-- with nothing on, which grows with level: measured at the level where the
-- spec's weights are, see LEVELS in Weights.lua, and else a share of what it
-- is at 60, see GROWTH there. A tank's is told by their health instead, as it
-- would be without buffs, so that a buff does not make every piece look
-- smaller: see LIFE. Where the gear compared with is not what is worn, as the
-- second spec's is not, the health is what that gear would give: the health
-- as it is, by the stamina the one has over the other.
local function Whole()
    local w = Weights()
    local health = w.LIFE and OwnHealth() or 0
    if health > 0 then
        if ctx.gear then
            local perPoint = UnitHPPerStamina and UnitHPPerStamina("player") or 10
            health = math.max(1, health + (WornStamina(true) - WornStamina()) * perPoint)
        end
        return health / w.LIFE
    end
    return WornScore() + (w.NONE or w.BASE * ns.Grown(w.GROWTH, UnitLevel("player")))
end

-- What everything the character would be worth with `gear` on, [slot] =
-- link, scored with `weights`. Nil while a piece of it has not loaded.
local function WholeWith(gear, weights)
    local before = ctx
    ctx = { weights = weights, gear = gear }
    local ok, total = pcall(Whole)
    local pending = ctx.pending
    ctx = before
    if not ok then error(total, 0) end
    if pending then ctx.pending = true end
    return not pending and total or nil
end

-- How much better the character is with `mainHand` and `offHand` in the two
-- hands, when that makes another build: a two-hander where two weapons were,
-- or the reverse, as Fury has a build for each. Each build has weights, a
-- worth with nothing on and caps of its own, so a score in one is no measure
-- in the other. So the whole character is scored twice, as it is now and as
-- it would be after, each as the build it is, and the gain is the share by
-- which the second is better, given as a score of the gear compared with.
-- Nil while a piece has not loaded.
local function Rebuilt(twoHand, mainHand, offHand)
    local now, after = {}, {}
    for slot = 1, RANGED do
        if slot ~= SHIRT then now[slot], after[slot] = Worn(slot), Worn(slot) end
    end
    after[MAINHAND], after[OFFHAND] = mainHand, offHand
    local before = WholeWith(now, Holding(not twoHand))
    local later = WholeWith(after, Holding(twoHand))
    if not before or not later or before <= 0 then return nil end
    return (later / before - 1) * Whole()
end

-- Whether a two-hander is in the main hand of the gear compared with.
local function HoldsTwoHander()
    local mainHand = Worn(MAINHAND)
    return mainHand ~= nil and select(4, GetItemInfoInstant(mainHand)) == "INVTYPE_2HWEAPON"
end

-- Whether `item` in place of the main hand's weapon would leave the kind of
-- weapon the spec was weighed with, a dagger or anything else, for a spec
-- whose strikes that decides: see BY_MAIN_HAND in Weights.lua. It then does
-- less than its stats show, by how much they do not say: it may be called
-- worse than what is worn, where its stats are, and never better. A weapon
-- that brings the main hand to the spec's kind does at least what they show.
local WEAPON_CLASS, DAGGER = 2, 15
local function IsDagger(link)
    local _, _, _, _, _, itemClass, subclass = GetItemInfoInstant(link)
    return itemClass == WEAPON_CLASS and subclass == DAGGER
end
local function LeavesKind(item)
    local weights, mainHand = Weights(), Worn(MAINHAND)
    if not (weights and weights.KIND and mainHand) then return false end
    return IsDagger(item) ~= IsDagger(mainHand) and IsDagger(item) ~= (weights.KIND == "dagger")
end

-- How much better `main` and `off` are in the two hands than what is in them
-- now, however small. Either may be a piece worn now, in that hand or the
-- other. Nil while a piece has not loaded.
local function PairGain(main, off)
    local mainScore, offScore = Score(main, MAINHAND), Score(off, OFFHAND)
    local wornMain, wornOff = EquippedScore(MAINHAND), EquippedScore(OFFHAND)
    if not (mainScore and offScore and wornMain and wornOff) then return nil end
    if Unscored(main) or Unscored(off) or Unscored(Worn(MAINHAND)) or Unscored(Worn(OFFHAND)) then return nil end
    if LeavesKind(main) then return nil end
    if HoldsTwoHander() and Holding(false) ~= Holding(true) then
        -- Two weapons where a two-hander was are another build: see Rebuilt.
        return Rebuilt(false, main, off)
    end
    return mainScore + offScore - wornMain - wornOff + PairChange({ main, off }, Worn(MAINHAND), Worn(OFFHAND))
end

-- Whether what is in the main hand could go to the off hand, when a new
-- one-hander takes its place: a weapon for either hand, beside no
-- two-hander, for a player who can dual wield.
local function MainCanMove(level)
    local mainHand = Worn(MAINHAND)
    return mainHand ~= nil and select(4, GetItemInfoInstant(mainHand)) == "INVTYPE_WEAPON"
        and ns.CanDualWield(level)
end

-- What the two weapons worn gain by changing hands, when each fits the
-- other's hand and they do better so: it takes no new piece. Nil when they
-- would not, or cannot.
local function SwapGain(level)
    local mainHand, offHand = Worn(MAINHAND), Worn(OFFHAND)
    if not offHand or not MainCanMove(level) or Piece(mainHand) == Piece(offHand)
        or select(4, GetItemInfoInstant(offHand)) ~= "INVTYPE_WEAPON" then
        return nil
    end
    local gain = PairGain(offHand, mainHand)
    return gain and gain > 0 and gain or nil
end

-- The weapon in the off hand, as an upgrade for the main hand, when the two
-- worn do better in each other's hands.
--   gain, link = ns.SwapHands()
-- Nil for a difference too small to be worth changing for.
function ns.SwapHands()
    if not Weights() then return nil end
    local gain = SwapGain()
    if not gain or gain < Negligible() * Whole() then return nil end
    return gain, Worn(OFFHAND)
end

-- How much better `item` is than what it would replace.
--   gain, slot, choice, enchant, moved, stays = ns.Compare(item [, slot [, level [, either]]])
-- gain is the score it adds, slot the slot it was compared in, and choice is
-- true when the item fits two slots, so that which was compared is worth
-- saying. enchant is what the gain counts as lost for the enchant on the
-- piece that comes off, when it has one that adds stats and the item none.
-- moved is true when the item is best in the main hand with what is there
-- now moved to the off hand, in place of what is there: slot is then the
-- main hand, and the gain counts both hands. stays is then the gain with the
-- item in the main hand and the off hand left as it is, when that is known. The
-- item is taken to be another of what is worn: a slot where the same piece
-- is worn is not compared, and the tooltip of the worn piece itself is the
-- caller's to leave out. Returns nil when it is not an upgrade, is not gear
-- this class wears, is one of a kind and already worn, or has not loaded. Without `slot`,
-- the weakest slot the item fits is the one compared. `level` is the level
-- the item would be worn at, when that is not the player's own. With
-- `either`, a piece worth less than what is worn is answered too, with a
-- negative gain: the least it would lose. A piece that matches what it would
-- replace in any slot it fits is neither, nor is one that differs too little
-- to be worth changing for, nor one where a slot it fits cannot be judged.
function ns.Compare(item, slot, level, either)
    local slots, equipLoc = ns.SlotsFor(item, level)
    if not slots then return nil end
    if not Score(item, slots[1]) then return nil end
    -- A piece worth an effect its stats do not show cannot be judged.
    if Unscored(item) then return nil end

    local twoHanded = HoldsTwoHander()
    -- A slot that holds the same piece is not compared: the piece is another
    -- of it, for the other ring or the other hand. One of a kind cannot be
    -- worn twice.
    local piece, unique, holding = Piece(item), Read(item).unique, {}
    for _, s in ipairs(slots) do
        local wornLink = Worn(s)
        if wornLink and Piece(wornLink) == piece then
            if unique then return nil end
            holding[s] = true
        end
    end
    -- The best the piece does in a slot it fits, and whether there is a slot
    -- where that cannot be told.
    local best, bestSlot, unknown, moved, stays
    for _, s in ipairs(slots) do
        if (not slot or s == slot) and not holding[s] then
            -- known: the slot is one the piece could go in. blind: what is in
            -- it is worth an effect its stats do not show, so the slot
            -- cannot be judged.
            local new, replaced, known, blind = Score(item, s), nil, true, false
            if equipLoc == "INVTYPE_2HWEAPON" then
                local main, off = EquippedScore(MAINHAND), EquippedScore(OFFHAND)
                if main and off then replaced = main + off end
                if Unscored(Worn(MAINHAND)) or Unscored(Worn(OFFHAND)) then replaced, known, blind = nil, false, true end
            elseif s == OFFHAND and twoHanded then
                -- Nothing goes in the off hand beside a two-hander.
                known = false
            else
                replaced = EquippedScore(s)
                -- A trinket is usually worth its effect, which has no stat
                -- to score. Against a worn trinket that scores nothing,
                -- nothing can be claimed. One of a capped stat alone scores
                -- by that.
                local wornEntry = replaced == 0 and TRINKET[s] and Worn(s) and Read(Worn(s))
                if wornEntry and CappedAlone(wornEntry.stats) == 0 then replaced = nil end
                -- Nor against a piece worth an effect its stats do not show.
                if Unscored(Worn(s)) then replaced, known, blind = nil, false, true end
            end
            -- Whether a two-hander is in the main hand once the piece is on.
            local twoHand = equipLoc == "INVTYPE_2HWEAPON" or (s ~= MAINHAND and twoHanded)
            local gain
            if known and twoHand ~= twoHanded and Holding(twoHand) ~= Holding(twoHanded) then
                -- The piece makes another build of the spec: see Rebuilt. A
                -- one-hander for a two-hander leaves the off hand empty.
                gain = Rebuilt(twoHand, item, nil)
            elseif replaced then
                local offHand = equipLoc == "INVTYPE_2HWEAPON" and Worn(OFFHAND) or nil
                new = new + SetChange(item, Worn(s), offHand)
                    + CapChange(item, Worn(s), offHand)
                gain = new - replaced
            end
            -- A one-hander in the main hand may do best with what was there
            -- moved to the off hand, as a second sword like the first does
            -- better than a dagger there.
            -- Another of the piece in the off hand is there already: moving
            -- the main hand's over is the two worn changing hands.
            local shifted = s == MAINHAND and equipLoc ~= "INVTYPE_2HWEAPON" and not holding[OFFHAND]
                and MainCanMove(level) and PairGain(item, Worn(MAINHAND))
            local moves = shifted and (not gain or shifted > gain)
            local stayed = gain
            if moves then gain = shifted end
            -- No gain is claimed for a weapon of another kind than the spec's.
            if s == MAINHAND and gain and gain > 0 and LeavesKind(item) then gain = nil end
            -- Another of a weapon worn gains only what it does past the two
            -- worn changing hands, which takes no new piece.
            if gain and (holding[MAINHAND] or holding[OFFHAND]) then gain = gain - (SwapGain(level) or 0) end
            if not gain then
                unknown = unknown or known or blind
            elseif new == 0 and gain < 0 and TRINKET[s] then
                -- A trinket that scores nothing is no worse for it: see above.
                unknown = true
            elseif not best or gain > best then
                best, bestSlot, moved, stays = gain, s, moves, moves and stayed or nil
            end
        end
    end
    if not best or (best < 0 and (unknown or not either)) then return nil end
    if best == 0 or math.abs(best) < Negligible() * Whole() then return nil end
    -- The enchant on the piece that would come off, when the new piece has
    -- none: its worth is in the gain as a loss, and is worth saying. With
    -- the main hand moved, what comes off is the off hand's, and with a
    -- two-hander both hands'.
    local function Enchant(wornSlot)
        local wornEntry = Worn(wornSlot) and Read(Worn(wornSlot))
        return wornEntry and wornEntry.enchant and Worth(wornEntry.enchant) or 0
    end
    local lost = 0
    if not Read(item).enchant then
        lost = Enchant(moved and OFFHAND or bestSlot)
        if equipLoc == "INVTYPE_2HWEAPON" then lost = lost + Enchant(OFFHAND) end
    end
    return best, bestSlot, #slots > 1, lost > 0 and lost or nil, moved or nil, stays
end

-- The best of what the player holds for the spec being scored: [slot] = link.
-- What is worn, in the bags, and in the bank as it was when last seen, each
-- piece once, the best for each slot by its own score. Two hands hold a
-- two-hander or the best pair, whichever scores more. A set's bonuses do not
-- choose the pieces: they are counted on what is chosen. Nor does how near a
-- cap the rest of the gear comes: a capped stat counts for each piece as it
-- would alone, see CappedAlone. A piece
-- that is worn only once is taken only once, however many of it are held.
--
-- The hands are chosen first. Where a two-hander makes another build of the
-- spec than two weapons do, as Fury's, each is scored as the build it makes
-- and the two compared as Rebuilt compares them, by what the whole character
-- is worth; and the rest of the gear is then chosen as the build the hands
-- make, whatever the spec played has in its own.
local function BestHeld()
    local held, used, taken, gear = ns.Held(), {}, {}, {}
    local level = UnitLevel("player")
    -- [slot] = the pieces held that fit it, { index in held, link, whether a
    -- two-hander, level required once the client has said }: worked out once,
    -- not for every slot asked about.
    local fits = {}
    for index, link in ipairs(held) do
        local slots, equipLoc = ns.SlotsFor(link)
        local piece = slots and { index, link, equipLoc == "INVTYPE_2HWEAPON" }
        for _, slot in ipairs(slots or {}) do
            fits[slot] = fits[slot] or {}
            table.insert(fits[slot], piece)
        end
    end
    local function Best(slot, twoHand, weights)
        local best, bestScore
        for _, piece in ipairs(fits[slot] or {}) do
            local index, link = piece[1], piece[2]
            if not used[index] and (twoHand == nil or twoHand == piece[3]) then
                piece[4] = piece[4] or select(5, C_Item.GetItemInfo(link))
                local entry, required = Weights() and Read(link), piece[4]
                if not entry or not required then
                    ctx.pending = true
                elseif required <= level and not (entry.unique and taken[Piece(link)]) then
                    local score = Worth(entry.stats, slot, weights) + (EffectWorth(entry, weights) or 0)
                        + CappedAlone(entry.stats, weights)
                    if not bestScore or score > bestScore then best, bestScore = index, score end
                end
            end
        end
        return best, bestScore or 0
    end
    local function Take(slot, index)
        if not index then return end
        gear[slot], used[index], taken[Piece(held[index])] = held[index], true, true
    end

    local withTwo, withPair = Holding(true), Holding(false)
    local both, bothScore = Best(MAINHAND, true, withTwo)
    local one, oneScore = Best(MAINHAND, false, withPair)
    if one then used[one], taken[Piece(held[one])] = true, true end
    local off, offScore = Best(OFFHAND, nil, withPair)
    if one then used[one], taken[Piece(held[one])] = nil, nil end
    local twoHand = both ~= nil and bothScore > oneScore + offScore
    if both and withTwo ~= withPair then
        local two = WholeWith({ [MAINHAND] = held[both] }, withTwo)
        local pair = WholeWith({ [MAINHAND] = one and held[one], [OFFHAND] = off and held[off] }, withPair)
        twoHand = two ~= nil and (pair == nil or two > pair)
    end
    if twoHand then
        Take(MAINHAND, both)
    else
        Take(MAINHAND, one)
        Take(OFFHAND, off)
    end
    -- The weights were those of the hands the spec played holds: weigh the
    -- rest as the build these hands make.
    if ctx == second and second.hands ~= twoHand then
        second.hands, second.weights, second.worn = twoHand, nil, nil
    end
    for slot = 1, RANGED do
        if slot ~= SHIRT and slot ~= MAINHAND and slot ~= OFFHAND then Take(slot, (Best(slot))) end
    end
    return gear
end

-- How much better `item` is for the second spec than the best the player
-- holds for it.
--   name, text = ns.CompareSecond(item [, level [, held [, another]]])
-- name is the spec's and text the gain, as ns.GainText.
-- Nil when no second spec is chosen, it is the one already scored, or the
-- item is no upgrade for it. `level` as for ns.Compare. With `held`, for a
-- piece the player holds, a loss is answered too, as "-3%", and the piece
-- that is itself the best held for its slot with the name and no text. With
-- `another`, the item is one more of the piece than the player holds, as one
-- offered is: it may be an upgrade for the other ring, trinket or hand.
function ns.CompareSecond(item, level, held, another)
    local name = ns.SecondSpec()
    if not name then return nil end
    local text, best = ns.AsSecond(function()
        -- No gain to speak of, for being the very piece compared with, unless
        -- the player holds more of it than the gear compared with has.
        local piece, copies = Piece(item), 0
        for _, slot in ipairs(ns.SlotsFor(item, level) or {}) do
            local link = Worn(slot)
            if link and Piece(link) == piece then copies = copies + 1 end
        end
        if copies > 0 then
            for _, link in ipairs(ns.Held()) do
                if Piece(link) == piece then copies = copies - 1 end
            end
            if copies >= 0 then
                local gain = another and ns.Compare(item, nil, level)
                if gain and gain > 0 then return ns.GainText(gain) end
                return nil, true
            end
        end
        local gain = ns.Compare(item, nil, level, held)
        if gain then return ns.GainText(gain) end
    end)
    if not text and not best then return nil end
    return name, text
end

-- The second spec's name: "Protection". Nil when none is chosen, or it is the
-- one already scored.
function ns.SecondSpec()
    local weights = Resolve(second)
    if not weights or weights == Resolve(main) or second.key == main.key then return nil end
    return ns.SpecName(class, second.key)
end

local function Prepared(fn, ...)
    if not second.gear then
        -- Empty while the best is chosen. Should the choosing fail, it must
        -- not stay so: against no gear every piece would be an upgrade.
        second.gear = {}
        local ok, gear = pcall(BestHeld)
        second.gear = ok and gear or nil
        if not ok then error(gear, 0) end
    end
    return fn(...)
end

local function Back(before, ok, ...)
    ctx = before
    if not ok then error((...), 0) end
    return ...
end

-- Score as the second spec, against the best the player holds for it, while
-- fn runs. Only with a second spec: see ns.SecondSpec.
--   ... = ns.AsSecond(fn, ...)
function ns.AsSecond(fn, ...)
    local before = ctx
    ctx = second
    return Back(before, pcall(Prepared, fn, ...))
end

-- Whether scores are the second spec's just now: inside ns.AsSecond.
function ns.ScoringSecond()
    return ctx == second
end

-- What a piece is compared with in a slot: what is worn, or for the second
-- spec the best held.
function ns.ComparedWith(slot)
    return Worn(slot)
end

-- What a piece is worth in a slot by itself: to rank the pieces to try in the
-- two hands together, and to hold a piece to the typical one for its slot.
-- Nil while the client has not loaded it. A capped stat counts as it would
-- with nothing else worn: see CappedAlone.
function ns.PieceScore(item, slot)
    local score = Score(item, slot)
    return score and score + CappedAlone(Read(item).stats)
end

-- How much better two pieces are in the two hands than what is in them now.
--   gain = ns.ComparePair(mainHand, offHand)
-- Either may be the piece already in that hand. Nil while a piece has not
-- loaded, and for a difference too small to be worth changing for.
function ns.ComparePair(main, off)
    local gain = PairGain(main, off)
    if not gain or math.abs(gain) < Negligible() * Whole() then return nil end
    return gain
end

-- One decimal under ten, none above: 0.4, 3.5, 22. None at all where the
-- weights are too rough for one: see Negligible.
local function Rounded(number)
    if number < 0.05 then return "0.1" end
    if number >= 9.95 or Negligible() > NEGLIGIBLE then return tostring(math.max(1, math.floor(number + 0.5))) end
    return (("%.1f"):format(number):gsub("%.0$", ""))
end

-- A gain as text: "+3%", or "-3%" for a loss: the share of everything the
-- character is worth that the gain is, which is the share of its damage, its
-- healing, or how long it lasts and the threat it makes. The score it is a
-- share of is counted in a stat of the spec's, and is not shown: "+22 attack
-- power" reads as what the piece has, which it is not.
function ns.GainText(gain)
    local sign, size, total = gain < 0 and "-" or "+", math.abs(gain), Whole()
    if total <= 0 then return sign .. Rounded(size) end
    return sign .. Rounded(size / total * 100) .. "%"
end
