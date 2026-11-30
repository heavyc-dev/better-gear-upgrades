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
-- The weights in use and the talent tree they are for.
local weights, tree
-- A piece that changes the score of everything worn by less than this share
-- is not worth changing for: it is neither an upgrade nor a downgrade.
local NEGLIGIBLE = 0.005

-- The talent tree with the most points, by the talent window's tab order.
-- Nil until a point is spent. Forever keeps a class's three trees as the
-- trait groups of one trait tree.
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
    local lead, most = nil, 0
    for _, group in ipairs(C_Traits.GetGroupCurrencyInfo(configID, ids) or {}) do
        local currency = group.currencyInfos and group.currencyInfos[1]
        local spent, index = currency and currency.spent or 0, tab[group.traitNodeGroupID]
        if index and (spent > most or (spent == most and spent > 0 and index < lead)) then
            lead, most = index, spent
        end
    end
    return lead
end

local function Weights()
    if weights == nil then
        tree = LeadTree()
        weights = ns.WeightsFor(class, tree) or false
    end
    return weights
end

-- What scores are counted in and which talent tree they are for: "Attack
-- Power", "Arms". Nil for a class this addon does not know.
function ns.ScoredAs()
    local w = Weights()
    if not w then return nil end
    return w.UNIT, ns.TreeName(class, tree)
end

-- The score of everything worn, see WornScore; and whether a worn piece had
-- yet to load when something was last compared with it.
local worn, pending

-- Talents changed: every score is stale.
function ns.ResetWeights()
    weights, worn = nil, nil
end

-- Gear changed: what is worn has a new score.
function ns.ResetWorn()
    worn, pending = nil, false
end

-- Whether an answer given since the last reset left out a worn piece that had
-- not loaded. Such answers are worth making again once it has.
function ns.WornPending()
    return pending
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

-- An item's worth to this player in an inventory slot. Nil while the client
-- has not loaded it. The slot matters for a weapon: its damage is worth less
-- in the off hand.
local function Score(item, slot)
    local w = Weights()
    local stats = w and GetItemStats(item)
    if not stats then return nil end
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

-- The client's "Requires Level %d" line, as a pattern. Some languages number
-- the argument: "%1$d".
local LEVEL_LINE = "^" .. ((ITEM_MIN_LEVEL or "Requires Level %d"):gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    :gsub("%%%d+%%%$d", "%%d"):gsub("%%d", "%%d+")) .. "$"

local function Red(color)
    return color and color.r > 0.9 and color.g < 0.3 and color.b < 0.3
end

-- Whether an item's tooltip shows a requirement this character does not
-- meet. The game prints those in red: a class, a reputation, a PvP rank, a
-- level on the left of a line, and on the right the kind of weapon or armor
-- when the character cannot use it. With ignoreLevel the level does not
-- count: that one is met by leveling.
function ns.Unusable(tooltipData, ignoreLevel)
    for _, line in ipairs(tooltipData and tooltipData.lines or {}) do
        if Red(line.rightColor) then return true end
        if Red(line.leftColor) and not (ignoreLevel and line.leftText and line.leftText:find(LEVEL_LINE)) then
            return true
        end
    end
    return false
end

-- The score of what is in a slot: 0 for an empty slot, nil for a piece the
-- client has yet to load.
local function EquippedScore(slot)
    local link = GetInventoryItemLink("player", slot)
    if not link then return 0 end
    local score = Score(link, slot)
    if not score then pending = true end
    return score
end

-- What makes two links the same piece: the item and its random suffix, "of
-- the Bear" or "of the Monkey". Enchants and the rest do not.
local function Piece(item)
    if type(item) == "number" then return item .. ":" end
    return (item:match("item:(%d+)") or "") .. ":"
        .. (item:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d*)") or "")
end

-- The score of everything worn, shirt and tabard aside. Kept once every
-- piece has loaded.
local function WornScore()
    if worn then return worn end
    local total, complete = 0, true
    for slot = 1, RANGED do
        if slot ~= SHIRT then
            local score = EquippedScore(slot)
            total, complete = total + (score or 0), complete and score ~= nil
        end
    end
    if complete then worn = total end
    return total
end

-- How much better `item` is than what it would replace.
--   gain, slot, choice = ns.Compare(item [, slot [, level [, either]]])
-- gain is the score it adds, slot the slot it was compared in, and choice is
-- true when the item fits two slots, so that which was compared is worth
-- saying. Returns nil when it is not an upgrade, is not
-- gear this class wears, is already worn, or has not loaded. Without `slot`,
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

    local mainHand = GetInventoryItemLink("player", MAINHAND)
    local twoHanded = mainHand and select(4, GetItemInfoInstant(mainHand)) == "INVTYPE_2HWEAPON"
    local piece = Piece(item)
    for _, s in ipairs(slots) do
        local wornLink = GetInventoryItemLink("player", s)
        if wornLink and Piece(wornLink) == piece then return nil end
    end
    -- The best the piece does in a slot it fits, and whether there is a slot
    -- where that cannot be told.
    local best, bestSlot, unknown
    for _, s in ipairs(slots) do
        if not slot or s == slot then
            local new, replaced, known = Score(item, s), nil, true
            if equipLoc == "INVTYPE_2HWEAPON" then
                local main, off = EquippedScore(MAINHAND), EquippedScore(OFFHAND)
                if main and off then replaced = main + off end
            elseif s == OFFHAND and twoHanded then
                -- Nothing goes in the off hand beside a two-hander.
                known = false
            else
                replaced = EquippedScore(s)
                -- A trinket is usually worth its effect, which has no stat
                -- to score. Against a worn trinket that scores nothing,
                -- nothing can be claimed.
                if replaced == 0 and TRINKET[s] and GetInventoryItemID("player", s) then replaced = nil end
            end
            if not replaced then
                unknown = unknown or known
            elseif new == 0 and new < replaced and TRINKET[s] then
                -- A trinket that scores nothing is no worse for it: see above.
                unknown = true
            elseif not best or new - replaced > best then
                best, bestSlot = new - replaced, s
            end
        end
    end
    if not best or (best < 0 and (unknown or not either)) then return nil end
    if best == 0 or math.abs(best) < NEGLIGIBLE * WornScore() then return nil end
    return best, bestSlot, #slots > 1
end

-- One decimal under ten, none above: 0.4, 3.5, 22.
local function Rounded(number)
    if number < 0.05 then return "0.1" end
    if number >= 9.95 then return tostring(math.floor(number + 0.5)) end
    return (("%.1f"):format(number):gsub("%.0$", ""))
end

-- A gain as text: "+22 (+3%)", or "-22 (-3%)" for a loss. The first number
-- is score points: what the gain is worth in the stat scores are counted in.
-- The second is the share of the score of everything worn, and is left out
-- when nothing worn has a score. With `named` the stat is named, "+22 Attack
-- Power (+3%)", for where there is room to say it.
function ns.GainText(gain, named)
    local sign, size, total = gain < 0 and "-" or "+", math.abs(gain), WornScore()
    local text = sign .. Rounded(size)
    if named then text = text .. " " .. Weights().UNIT end
    if total > 0 then text = text .. " (" .. sign .. Rounded(size / total * 100) .. "%)" end
    return text
end
