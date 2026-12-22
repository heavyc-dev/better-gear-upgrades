-- What the player has chosen, and the gear they hold: on, in the bags, and in
-- the bank. The bank can be read only while it is open, so what gear it had
-- when last seen is remembered between sessions.
local _, ns = ...

local NumSlots = C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots
local BagLink = C_Container and C_Container.GetContainerItemLink or GetContainerItemLink
local LAST_BAG = NUM_BAG_SLOTS or 4
-- The bags of the bank. A client names them in Enum.BagIndex, where the bank
-- is its own slots and bags, or tabs, or both; one that does not has them by
-- the numbers they always had.
local BANK_BAGS = {}
do
    local index, seen = Enum and Enum.BagIndex, {}
    local function Add(bag)
        if bag and not seen[bag] then
            seen[bag] = true
            BANK_BAGS[#BANK_BAGS + 1] = bag
        end
    end
    if index then
        Add(index.Bank)
        for bag = 1, 12 do
            Add(index["BankBag_" .. bag])
            Add(index["CharacterBankTab_" .. bag])
        end
    end
    if #BANK_BAGS == 0 then
        Add(BANK_CONTAINER or -1)
        for bag = LAST_BAG + 1, LAST_BAG + (NUM_BANKBAGSLOTS or 7) do Add(bag) end
    end
end
local SHIRT, LAST_GEAR_SLOT = 4, 18

-- What is kept for this character between sessions:
--   spec   = the spec to score as, a key of ns.Specs; nil for the talents' own
--   second = a second spec to say upgrades for; nil for none
--   bank   = { link, ... }, the gear in the bank when it was last open
--   lead   = the talent tree last scored as, kept to until another leads it clearly
-- Asked for each time: the client fills the saved table in after this file
-- has run.
function ns.DB()
    BetterGearUpgradesDB = BetterGearUpgradesDB or {}
    return BetterGearUpgradesDB
end

-- The gear in a bag, added to `links`: what this class can wear. With `any`,
-- gear of any kind: what the bank holds is remembered whole, as a piece put
-- there may be one the character grows into, mail at 40 or a weapon for the
-- off hand, and is told from the rest when it is asked for.
local function Gear(bag, links, any)
    for slot = 1, NumSlots(bag) or 0 do
        local link = BagLink(bag, slot)
        if link and (any and ns.IsGear(link) or not any and ns.SlotsFor(link)) then links[#links + 1] = link end
    end
end

local bankOpen = false

-- An event that may mean the bank is open, shut, or changed.
function ns.SeeBank(event)
    if event == "BANKFRAME_OPENED" then
        bankOpen = true
    elseif event == "BANKFRAME_CLOSED" then
        bankOpen = false
    end
    if not bankOpen then return end
    local links = {}
    for _, bag in ipairs(BANK_BAGS) do Gear(bag, links, true) end
    ns.DB().bank = links
end

-- The gear worn and in the bags, as links.
local function OnAndCarried()
    local links = {}
    for slot = 1, LAST_GEAR_SLOT do
        local link = slot ~= SHIRT and GetInventoryItemLink("player", slot)
        if link then links[#links + 1] = link end
    end
    for bag = 0, LAST_BAG do Gear(bag, links) end
    return links
end

-- The gear in the bank as it was when last seen that the character can wear
-- now, as links, less any piece that is worn or in the bags now: the bank may
-- have been emptied of it since, and a piece is not held twice. Unless the
-- client counts more of the item than are worn and carried: those are in the
-- bank still, as the second of two rings alike is. It counts the bank only
-- once it has seen it this session. Empty before the bank is first seen.
-- `held` is the gear worn and carried, when the caller has it already.
function ns.Banked(held)
    local here, spare = {}, {}
    for _, link in ipairs(held or OnAndCarried()) do here[ns.Piece(link)] = true end
    local links = {}
    for _, link in ipairs(ns.DB().bank or {}) do
        if ns.SlotsFor(link) then
            local keep = not here[ns.Piece(link)]
            if not keep then
                local id = C_Item.GetItemInfoInstant(link)
                spare[id] = spare[id] or (C_Item.GetItemCount(id, true) or 0) - (C_Item.GetItemCount(id) or 0)
                keep = spare[id] > 0
                if keep then spare[id] = spare[id] - 1 end
            end
            if keep then links[#links + 1] = link end
        end
    end
    return links
end

-- Every piece of gear the player holds, as links: worn, carried, banked.
-- Kept until what is worn, carried or banked changes: see ns.ForgetHeld.
local held
function ns.Held()
    if not held then
        held = OnAndCarried()
        for _, link in ipairs(ns.Banked(held)) do held[#held + 1] = link end
    end
    return held
end

-- Whether the player holds this very piece, the item with its random suffix:
-- worn, carried or banked. Asked of the client each time, as a tooltip may
-- be shown before the bags have said they changed; it counts the bank once
-- it has seen it this session. Only an item it counts is looked for.
function ns.Holds(link)
    local id = C_Item.GetItemInfoInstant(link)
    if not id or (C_Item.GetItemCount(id, true) or 0) == 0 then return false end
    local piece = ns.Piece(link)
    for _, other in ipairs(OnAndCarried()) do
        if ns.Piece(other) == piece then return true end
    end
    for _, other in ipairs(ns.DB().bank or {}) do
        if ns.Piece(other) == piece then return true end
    end
    return false
end

-- Whether every one of this very piece the player holds is worn: one seen
-- anywhere but in its slot is then another of it.
function ns.OnlyWorn(link)
    local piece, spare = ns.Piece(link), 0
    for _, other in ipairs(ns.Held()) do
        if ns.Piece(other) == piece then spare = spare + 1 end
    end
    for slot = 1, LAST_GEAR_SLOT do
        local other = slot ~= SHIRT and GetInventoryItemLink("player", slot)
        if other and ns.Piece(other) == piece then spare = spare - 1 end
    end
    return spare <= 0
end

function ns.ForgetHeld()
    held = nil
end
