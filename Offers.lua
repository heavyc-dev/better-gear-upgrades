-- The gain, written where gear is offered and a choice has to be made: on the
-- rewards of a quest and on a group loot roll. The same answer an item's
-- tooltip gives, without having to hover each piece. Nothing is chosen or
-- rolled for the player.
local _, ns = ...

-- How long to wait for an offered item to load before looking again, and how
-- many times.
local RETRY_DELAY, RETRIES = 0.3, 5
-- The label's name on the client's own frames: ours, so nothing of theirs is touched.
local LABEL = "BetterGearUpgradesGain"

-- On a reward's button, where there is room for little: "Arms +3%".
local SHORT = "%s %s"

-- What an offered item gains, as text, and the spec it gains it for; nil
-- when it is no upgrade for this character. The last value is true while the
-- client is still loading it.
local function Gain(link)
    if not link or not C_Item.GetItemInfo(link) then return nil, nil, true end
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

local tries = 0
-- The quest giver's window and the quest log show rewards with the same
-- buttons. Each is an item that is chosen ("choice") or given ("reward").
local function MarkRewards()
    local frame = (QuestInfoFrame and QuestInfoFrame.rewardsFrame) or QuestInfoRewardsFrame
    local buttons = frame and frame.RewardButtons
    if type(buttons) ~= "table" then return end
    local linkOf = QuestInfoFrame and QuestInfoFrame.questLog and GetQuestLogItemLink or GetQuestItemLink
    local waiting = false
    for _, button in pairs(buttons) do
        local text
        if button:IsShown() and button.type and (button.objectType == nil or button.objectType == "item") then
            local gain, spec, loading = Gain(linkOf(button.type, button:GetID()))
            text = gain and SHORT:format(spec, gain)
            waiting = waiting or loading
        end
        -- A button is used again for other rewards: say nothing where there
        -- is nothing to say now.
        Write(button, text, PlaceOnReward)
    end
    if waiting and tries < RETRIES then
        tries = tries + 1
        C_Timer.After(RETRY_DELAY, MarkRewards)
    end
end

if QuestInfo_Display then
    -- The client lays the rewards out in this call: look once it is done.
    hooksecurefunc("QuestInfo_Display", function()
        tries = 0
        C_Timer.After(0, MarkRewards)
    end)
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

local function MarkRoll(frame, again)
    local link = frame.rollID and GetLootRollItemLink(frame.rollID)
    local gain, spec, loading = Gain(link)
    Write(frame, gain and (ns.UPGRADE_FOR:format(spec) .. " " .. gain), PlaceOnRoll)
    if loading and not again then
        local rollID = frame.rollID
        C_Timer.After(RETRY_DELAY, function()
            -- The window may have gone on to another roll by now.
            if frame.rollID == rollID and frame:IsShown() then MarkRoll(frame, true) end
        end)
    end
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
