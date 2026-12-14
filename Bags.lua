-- A green arrow in the corner of a bag slot that holds an upgrade, so that a
-- piece looted and then forgotten is not left in the bags. The arrow is the
-- one the client's own bag buttons have for this, hidden until it is shown;
-- where the client decides for itself whether to show it, this addon's answer
-- is given again after the client's.
-- Only the client's own bags have it: an addon that draws bags of its own,
-- as Bagnon and AdiBags do, draws them without it.
local _, ns = ...

local BagLink = C_Container and C_Container.GetContainerItemLink or GetContainerItemLink

-- [link] = whether the piece is an upgrade. Kept until something makes every
-- answer stale: the bags are drawn again often, and the answer seldom changes.
local upgrade = {}

-- Whether what is in a bag slot is an upgrade, as its tooltip would call it.
-- A piece that takes a level the player has yet to reach is judged as it
-- will be then, against what is worn now, and is marked when its tooltip
-- says it is an upgrade at that level.
local function IsUpgrade(bag, slot)
    local link = BagLink(bag, slot)
    if not link then return false end
    if upgrade[link] ~= nil then return upgrade[link] end
    -- A piece the client has yet to load is judged when the bag is drawn
    -- again, which the client does once it has.
    local required = select(5, C_Item.GetItemInfo(link))
    if not required then return false end
    local level = required > UnitLevel("player") and required or nil
    local gain = ns.Compare(link, nil, level)
    local data = gain and gain > 0 and (C_TooltipInfo.GetBagItem and C_TooltipInfo.GetBagItem(bag, slot)
        or C_TooltipInfo.GetHyperlink(link))
    upgrade[link] = gain ~= nil and gain > 0 and not ns.Unusable(data, true)
    return upgrade[link]
end

local function MarkButton(button)
    local arrow = button.UpgradeIcon
    if arrow then arrow:SetShown(IsUpgrade(button:GetBagID(), button:GetID())) end
end

-- [button] = true once its own say on the arrow is followed by this addon's.
local watched = setmetatable({}, { __mode = "k" })

-- Show or hide the arrow on each of a bag frame's slots.
local function Mark(frame)
    for _, button in frame:EnumerateValidItems() do
        -- The client's buttons may set the arrow themselves, and again a
        -- moment after a bag is drawn: this addon's answer follows each time.
        if not watched[button] and type(button.UpdateItemUpgradeIcon) == "function" then
            watched[button] = true
            hooksecurefunc(button, "UpdateItemUpgradeIcon", MarkButton)
        end
        MarkButton(button)
    end
end

-- The client's bag frames: one for each bag, and one for all of them together
-- when the bags are combined. Each draws its slots in UpdateItems.
local frames = {}
for _, frame in ipairs(ContainerFrameContainer and ContainerFrameContainer.ContainerFrames or {}) do
    frames[#frames + 1] = frame
end
frames[#frames + 1] = ContainerFrameCombinedBags
for _, frame in ipairs(frames) do
    if frame.UpdateItems and frame.EnumerateValidItems then hooksecurefunc(frame, "UpdateItems", Mark) end
end

-- Mark the open bags again, once for a burst of resets.
local redrawQueued
local function Redraw()
    redrawQueued = nil
    for _, frame in ipairs(frames) do
        if frame.EnumerateValidItems and frame:IsShown() then Mark(frame) end
    end
end

-- Whether any of the client's bags is open.
local function AnyOpen()
    for _, frame in ipairs(frames) do
        if frame.EnumerateValidItems and frame:IsShown() then return true end
    end
    return false
end

-- Whatever makes every answer stale, gear swapped, a level, talents or the
-- spec chosen, makes the marks stale too: they are forgotten with the rest,
-- and the open bags marked again a moment later. Closed bags are marked
-- when they are next drawn.
-- A standing with a faction changes whether a piece that asks one can be
-- used, which the mark counts.
for _, reset in ipairs({ "ResetUpgrades", "ResetStanding" }) do
    local Reset = ns[reset]
    ns[reset] = function(...)
        Reset(...)
        wipe(upgrade)
        if not redrawQueued and AnyOpen() then
            redrawQueued = true
            C_Timer.After(0, Redraw)
        end
    end
end
