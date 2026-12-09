-- The gain, written where gear is offered and a choice has to be made: on the
-- rewards of a quest and on a group loot roll. The same answer an item's
-- tooltip gives, without having to hover each piece. Nothing is chosen or
-- rolled for the player.
local _, ns = ...

-- How long to wait before looking again at a window whose item the client
-- has not even named yet, so it cannot be told which item to wait for.
local RETRY_DELAY = 0.3
-- The label's name on the client's own frames: ours, so nothing of theirs is touched.
local LABEL = "BetterGearUpgradesGain"

-- On a reward's button, where there is room for little: "Arms +3%".
local SHORT = "%s %s"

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

-- [itemID] = { [look] = true }: the open windows to look at again when the
-- client has loaded an item they offer.
local waiting = {}

-- An item's data arrived, or never will: Tooltip.lua hears of it.
function ns.OfferLoaded(itemID, success)
    local looks = waiting[itemID]
    if not looks then return end
    waiting[itemID] = nil
    -- An item the client could not load is not asked for again.
    if success == false then return end
    for look in pairs(looks) do Soon(look, 0) end
end

-- What an offered item gains, as text, and the spec it gains it for; nil
-- when it is no upgrade for this character. The last value is true while the
-- client is still loading it; then look() is called once it has, to write
-- the window again. look() checks for itself that its window is still open.
local function Gain(link, look)
    if not link or not C_Item.GetItemInfo(link) then
        local id = link and C_Item.GetItemInfoInstant(link)
        if look and id then
            waiting[id] = waiting[id] or {}
            waiting[id][look] = true
            C_Item.RequestLoadItemDataByID(id)
        elseif look then
            Soon(look, RETRY_DELAY)
        end
        return nil, nil, true
    end
    if C_TooltipInfo.GetHyperlink and ns.Unusable(C_TooltipInfo.GetHyperlink(link)) then return nil end
    local gain = ns.Compare(link)
    if not gain then return nil end
    return ns.GainText(gain), ns.ScoredAs()
end

-- Write `text` on a frame of the client's, in the green of the tooltip's
-- Upgrade line. place(label, frame) puts the label, the first time.
local function Write(frame, text, place)
    -- Asked for plainly: a frame answers for names of its own through its methods.
    local label = rawget(frame, LABEL)
    if not label then
        -- Nothing to say and nothing said before: leave the frame as it is.
        if not text then return end
        label = frame:CreateFontString(nil, "OVERLAY", "GameFontGreenSmall")
        place(label, frame)
        frame[LABEL] = label
    end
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
            local gain, spec = Gain(linkOf(button.type, button:GetID()), MarkRewards)
            text = gain and SHORT:format(spec, gain)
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
local lookAgain = setmetatable({}, { __mode = "k" })

local function MarkRoll(frame)
    local look = lookAgain[frame]
    if not look then
        -- The window may have gone on to another roll by now: the one it
        -- shows is the one written.
        look = function() if frame:IsShown() then MarkRoll(frame) end end
        lookAgain[frame] = look
    end
    local link = frame.rollID and GetLootRollItemLink(frame.rollID)
    local gain, spec = Gain(link, look)
    Write(frame, gain and (ns.UPGRADE_FOR:format(spec) .. " " .. gain), PlaceOnRoll)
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
