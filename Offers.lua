-- The gain, written where gear is offered and a choice has to be made: on the
-- rewards of a quest, on a group loot roll and on what a merchant sells. The same answer an item's
-- tooltip gives, without having to hover each piece. Nothing is chosen,
-- rolled or bought for the player.
local _, ns = ...

-- How long to wait before looking again at a window whose item the client
-- has not even named yet, so it cannot be told which item to wait for.
local RETRY_DELAY = 0.3
-- And how many times, for a window whose item never is named.
local MAX_RETRIES = 20
-- The label's name on the client's own frames: ours, so nothing of theirs is touched.
local LABEL = "BetterGearUpgradesGain"

-- [look] = true while a look is due. A window waiting on several items is
-- looked at once, however many of them arrive together.
local due = {}
local function Soon(look, delay)
    if due[look] then return end
    due[look] = true
    C_Timer.After(delay, function()
        due[look] = nil
        look()
    end)
end

-- On a loot roll, what the piece gains for the second spec, after what it
-- gains for the one played or alone: "+3%  Protection +5%", "Protection +5%".
local ALSO_FOR, ONLY_FOR = "%s  %s %s", "%s %s"
-- [link] = whether the character meets what the piece requires, but for its level.
local usables = {}

-- [itemID] = { [look] = true }: the open windows to look at again when the
-- client has loaded an item they offer.
local waiting = {}
-- [look] = how many times it has looked again for an item with no name.
local retries = {}
-- [look] = when it last looked again for one.
local retried = {}

-- An item's data arrived, or never will: Tooltip.lua hears of it.
function ns.OfferLoaded(itemID, success)
    local looks = waiting[itemID]
    if not looks then return end
    waiting[itemID] = nil
    -- An item the client could not load is not asked for again.
    if success == false then return end
    for look in pairs(looks) do Soon(look, 0) end
end

-- [link] = what the piece gains for the spec played, as text, or false for
-- no upgrade. Kept until something makes every answer stale: a window is
-- written again each time the client draws it, and the answer seldom changes.
local gains = {}

-- A piece that takes a level the player has yet to reach is judged as it will
-- be then, against what is worn now, as its tooltip and the arrow on a bag
-- slot judge it. Its tooltip is read, for a requirement the character does
-- not meet, only when it is an upgrade: most gear offered is not.
local function Judge(link, second)
    local required = select(5, C_Item.GetItemInfo(link))
    local level = required and required > UnitLevel("player") and required or nil
    local text = gains[link]
    if text == nil then
        local gain = ns.Compare(link, nil, level)
        text = gain and gain > 0 and ns.GainText(gain) or false
        gains[link] = text
    end
    -- For the second spec too, where that is asked for: "Protection +5%".
    local spec, also
    if second then spec, also = ns.CompareSecond(link, level, nil, true) end
    if also and also:sub(1, 1) ~= "-" then
        text = text and ALSO_FOR:format(text, spec, also) or ONLY_FOR:format(spec, also)
    end
    if not text then return nil end
    local usable = usables[link]
    if usable == nil then
        usable = not (C_TooltipInfo.GetHyperlink and ns.Unusable(C_TooltipInfo.GetHyperlink(link), true))
        usables[link] = usable
    end
    return usable and text or nil
end

-- What an offered item gains, as text, and the spec it gains it for; nil
-- when it is no upgrade for this character. The last value is true while the
-- client is still loading it; then look() is called once it has, to write
-- the window again. look() checks for itself that its window is still open.
-- With `second`, what it gains for the second spec is said as well.
local function Gain(link, look, second)
    if not link or not C_Item.GetItemInfo(link) then
        local id = link and C_Item.GetItemInfoInstant(link)
        if look and id then
            waiting[id] = waiting[id] or {}
            waiting[id][look] = true
            C_Item.RequestLoadItemDataByID(id)
        elseif look and (retries[look] or 0) < MAX_RETRIES then
            retries[look] = (retries[look] or 0) + 1
            retried[look] = GetTime()
            Soon(look, RETRY_DELAY)
        end
        return nil, nil, true
    end
    -- An item named starts the count again only once the window has stopped
    -- looking again: beside one that never is named it would start it again
    -- each time, and the window would be looked at for as long as it is open.
    if look and retries[look] and GetTime() - (retried[look] or 0) > 2 * RETRY_DELAY then retries[look] = nil end
    local text = Judge(link, second)
    if not text then return nil end
    return text, ns.ScoredAs()
end

-- Write `text` on a frame of the client's, in the green of the tooltip's
-- Upgrade line. Only the gain is written, "+3%": the green already says it
-- is an upgrade, and it is for the spec played. A loot roll names the second
-- spec where the piece is an upgrade for that: a roll is where gear for it is won.
-- place(label, frame, text) puts the label, each time it is written, as a
-- frame used again may have been laid out anew. With no text, what was
-- written before is cleared.
local function Write(frame, text, place)
    -- Asked for plainly: a frame answers for names of its own through its methods.
    local label = rawget(frame, LABEL)
    if not label then
        -- Nothing to say and nothing said before: leave the frame as it is.
        if not text then return end
        label = frame:CreateFontString(nil, "OVERLAY", "GameFontGreenSmall")
        frame[LABEL] = label
    end
    if place then place(label, frame, text) end
    label:SetText(text or "")
end

-- Quest rewards ----------------------------------------------------------

-- In the corner of the reward's button, under its name.
local function PlaceOnReward(label, button)
    label:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -4, 3)
end

-- The quest giver's window and the quest log show rewards with the same
-- buttons. Each is an item that is chosen ("choice") or given ("reward").
local function MarkRewards()
    local frame = (QuestInfoFrame and QuestInfoFrame.rewardsFrame) or QuestInfoRewardsFrame
    local buttons = frame and frame.RewardButtons
    -- Closed since: there is nothing to write on.
    if type(buttons) ~= "table" or not frame:IsVisible() then return end
    local linkOf = QuestInfoFrame and QuestInfoFrame.questLog and GetQuestLogItemLink or GetQuestItemLink
    for _, button in pairs(buttons) do
        local text
        if button:IsShown() and button.type and (button.objectType == nil or button.objectType == "item") then
            text = Gain(linkOf(button.type, button:GetID()), MarkRewards)
        end
        -- A button is used again for other rewards: say nothing where there
        -- is nothing to say now.
        Write(button, text, PlaceOnReward)
    end
end

if QuestInfo_Display then
    -- The client lays the rewards out in this call: look once it is done.
    hooksecurefunc("QuestInfo_Display", function() Soon(MarkRewards, 0) end)
end

-- Loot rolls -------------------------------------------------------------

-- Under the item's name, or along the window's foot where it has none.
local function PlaceOnRoll(label, frame)
    if frame.Name then
        label:SetPoint("TOPLEFT", frame.Name, "BOTTOMLEFT", 0, -2)
    else
        label:SetPoint("BOTTOM", frame, "BOTTOM", 0, 6)
    end
end

-- [roll window] = what looks at it again, once its item has loaded.
local lookAgain = {}

local function MarkRoll(frame)
    local look = lookAgain[frame]
    if not look then
        -- The window may have gone on to another roll by now: the one it
        -- shows is the one written.
        look = function() if frame:IsShown() then MarkRoll(frame) end end
        lookAgain[frame] = look
    end
    local link = frame.rollID and GetLootRollItemLink(frame.rollID)
    Write(frame, (Gain(link, look, true)), PlaceOnRoll)
end

-- [roll window] = the roll last written on it.
local marked = setmetatable({}, { __mode = "k" })

local function RollShown(frame)
    -- The window can say it is shown both ways below: write on it once.
    if frame.rollID and marked[frame] == frame.rollID then return end
    marked[frame] = frame.rollID
    MarkRoll(frame)
end

-- The roll windows may have been told what to do when shown before this
-- addon loaded, and then never call the function by its name: each is
-- watched itself, and the function as well for windows made later.
for index = 1, NUM_GROUP_LOOT_FRAMES or 4 do
    local frame = _G["GroupLootFrame" .. index]
    if frame and frame.HookScript then frame:HookScript("OnShow", RollShown) end
end
if GroupLootFrame_OnShow then
    hooksecurefunc("GroupLootFrame_OnShow", RollShown)
end

-- Merchants --------------------------------------------------------------

-- In the corner of the item's icon, where a stack's count would be: gear
-- comes one at a time. On the icon itself, as the window's own text is drawn
-- under it.
local function PlaceOnMerchant(label, button)
    label:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
end

-- The merchant's buttons are used again for each page, and for what was sold
-- to the merchant: say nothing on any of them.
local function ClearMerchant()
    for i = 1, math.max(MERCHANT_ITEMS_PER_PAGE or 10, BUYBACK_ITEMS_PER_PAGE or 12) do
        local button = _G["MerchantItem" .. i .. "ItemButton"]
        if button then Write(button, nil) end
    end
end

-- What the merchant sells, on the page shown. Buying back is left alone.
local function MarkMerchant()
    if not (MerchantFrame and MerchantFrame:IsShown() and MerchantFrame.selectedTab == 1) then return end
    local perPage = MERCHANT_ITEMS_PER_PAGE or 10
    local count = GetMerchantNumItems()
    for i = 1, perPage do
        local button = _G["MerchantItem" .. i .. "ItemButton"]
        local index = ((MerchantFrame.page or 1) - 1) * perPage + i
        if button then
            Write(button, index <= count and (Gain(GetMerchantItemLink(index), MarkMerchant)) or nil, PlaceOnMerchant)
        end
    end
end

if MerchantFrame_UpdateMerchantInfo then
    hooksecurefunc("MerchantFrame_UpdateMerchantInfo", MarkMerchant)
end
if MerchantFrame_UpdateBuybackInfo then
    hooksecurefunc("MerchantFrame_UpdateBuybackInfo", ClearMerchant)
end

-- For other windows that offer gear to write on the same way.
ns.OfferGain, ns.OfferWrite, ns.OfferSoon = Gain, Write, Soon

-- Whatever makes every answer stale makes these stale too, and what is
-- written on the windows open with them: a piece bought and put on, or
-- another spec chosen, would leave the old gain on a merchant's button until
-- the page was turned. Each window open is written again, once for a burst
-- of resets; a look finds for itself that its window is shut.
local function Rewrite()
    if MerchantFrame and MerchantFrame:IsShown() then Soon(MarkMerchant, 0) end
    local rewards = (QuestInfoFrame and QuestInfoFrame.rewardsFrame) or QuestInfoRewardsFrame
    if rewards and rewards:IsVisible() then Soon(MarkRewards, 0) end
    for frame, look in pairs(lookAgain) do
        if frame:IsShown() then Soon(look, 0) end
    end
    if ns.RewriteMarket then ns.RewriteMarket(true) end
end
for _, reset in ipairs({ "ResetUpgrades", "ResetStanding" }) do
    local Reset = ns[reset]
    ns[reset] = function(...)
        wipe(gains)
        wipe(usables)
        Rewrite()
        return Reset(...)
    end
end
