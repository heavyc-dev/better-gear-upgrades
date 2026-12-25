-- A few lines of this addon's own at the foot of an item's tooltip: whether
-- it is an upgrade or a downgrade, what its set would go on to add, and
-- whether it is an upgrade for the second spec the player chose. A recipe, and
-- a crafting spell at a trainer, has the lines of the gear it makes, and a
-- quest's reward says a downgrade too, being chosen over others. And two
-- lines on a character-panel slot's tooltip naming the next upgrade for that
-- slot and where it comes from. Also listens for the events that make answers
-- stale, and redraws the open lists.
local _, ns = ...

local NEXT_UPGRADE = "Next upgrade"
-- What a piece is, for the spec named: "Arms upgrade", and under it for a
-- second spec "Protection upgrade".
local UPGRADE_FOR, DOWNGRADE_FOR = "%s upgrade", "%s downgrade"
-- For the piece that is the best the player holds for the second spec's slot.
local BEST_HELD = "%s: best you hold"
-- For a piece that takes a level the player has yet to reach: "Arms upgrade at level 21".
local AT_LEVEL = "%s at level %d"
-- For a weapon of a kind the class can use and the character has yet to be
-- taught: "Arms upgrade once Polearm is trained".
local ONCE_TRAINED = "%s once %s is trained"
-- Under the line, for a piece that fits two slots: which of the two worn it was compared with.
local IN_PLACE_OF = "In place of %s"
-- Under that, for a weapon that does best in the main hand with what is there
-- now moved to the off hand: "Main Sword to the off hand".
local TO_OFF_HAND = "%s to the off hand"
-- Under those, for a piece of a set: what the set's bonuses add on top as so
-- many more of its pieces follow this one.
local MORE_OF_SET = "%d more of the set"
-- And when the piece that comes off is enchanted and this one is not: what
-- of the gain above is the enchant going with it.
local ENCHANT_LOST = "Enchant lost"
-- What sets a line that explains the one above it in from the edge.
local INDENT = "  "
-- The class of item that weapons are.
local WEAPON = 2
-- How long after items load, or after an event that comes in bursts, the open
-- lists are drawn again.
local REFRESH_DELAY, SETTLE_DELAY = 0.2, 0.5

-- This addon's lines on an item's tooltip: a blank line apart from the
-- item's own, what is said on the left and what it comes to on the right, so
-- the numbers stand in a column.
--   Arms upgrade                          +3%
--     In place of Band of the Fox
--     Enchant lost                      -0.5%
--     2 more of the set                 +1.4%
--   Protection upgrade                    +2%
-- Row(label, value, color) is a line of the first kind, Detail(label [,
-- value]) a grey one under it. The blank line comes with the first of either.
local function Block(tooltip)
    local open = false
    local function Add(label, value, color)
        if not open then
            open = true
            tooltip:AddLine(" ")
        end
        local r, g, b = color:GetRGB()
        if value then
            tooltip:AddDoubleLine(label, value, r, g, b, r, g, b)
        else
            tooltip:AddLine(label, r, g, b)
        end
    end
    return Add, function(label, value) Add(INDENT .. label, value, GRAY_FONT_COLOR) end
end

-- The lines for the spec everything is scored as. `level` is the level the
-- piece takes, when the player has yet to reach it. `made`: the piece is what
-- a recipe or a trainer's crafting spell makes.
local function MainLines(Row, Detail, link, level, made, untrained)
    local gain, slot, choice, enchant, moved = ns.Compare(link, nil, level, true)
    if not gain then return end
    -- A weapon to be trained for is worth saying only when it is worth training for.
    if untrained and gain < 0 then return end
    -- A downgrade only for a piece the player holds, in bags or bank, or is
    -- deciding whether to make. Most gear seen anywhere else is worse than
    -- what is worn, and saying so is noise.
    -- The piece itself: another of the item with a different random suffix
    -- is another piece.
    if gain < 0 and not made and not ns.Holds(link) then return end
    local word = (gain < 0 and DOWNGRADE_FOR or UPGRADE_FOR):format(ns.ScoredAs())
    if level then word = AT_LEVEL:format(word, level) end
    if untrained then word = ONCE_TRAINED:format(word, untrained) end
    Row(word, ns.GainText(gain), gain < 0 and RED_FONT_COLOR or GREEN_FONT_COLOR)
    -- A ring, a trinket or a weapon for either hand: say which one it was
    -- compared with, since that is the one to take off. Or, when that one
    -- goes to the off hand instead, say so.
    local wornLink = (choice or moved) and GetInventoryItemLink("player", slot)
    local wornName = wornLink and C_Item.GetItemInfo(wornLink)
    if wornName then Detail(IN_PLACE_OF:format(wornName)) end
    if wornName and moved then Detail(TO_OFF_HAND:format(wornName)) end
    if enchant then Detail(ENCHANT_LOST, ns.GainText(-enchant)) end
    for _, rung in ipairs(ns.SetLadder(link, slot) or {}) do
        Detail(MORE_OF_SET:format(rung[1]), ns.GainText(rung[2]))
    end
end

-- Whether a tooltip is of a piece the player wears, drawn from its slot. The
-- bank's own slots are drawn the same way, past the slots worn. Another of
-- the same piece, in the bags or anywhere else, is compared for the other
-- ring or the other hand.
local function OfWorn(tooltip)
    local info = tooltip.GetProcessingTooltipInfo and tooltip:GetProcessingTooltipInfo()
    local args = info and info.getterName == "GetInventoryItem" and info.getterArgs
    local slot = args and args[1] == "player" and tonumber(args[2])
    return slot and slot >= 1 and slot <= (INVSLOT_LAST_EQUIPPED or 19) and slot or false
end

-- This addon's lines for a piece: `link` is the piece, `data` its tooltip's
-- data, which says whether the player can use it. `worn`: the tooltip is of
-- the piece worn, which is no upgrade on itself.
local function PieceLines(tooltip, link, data, made, worn)
    -- A level yet to be reached is met by leveling: the piece is judged as
    -- it will be then, against what is worn now.
    -- So is a kind of weapon the class can use, by training: it is said
    -- what the piece will gain then, for the spec played.
    -- And so is a standing with a faction, by earning it: the game's own line
    -- on the tooltip says in red which.
    local unusable, kind, standing = ns.Unusable(data, true)
    local untrained = unusable and kind and select(6, C_Item.GetItemInfoInstant(link)) == WEAPON and kind or nil
    if unusable and not untrained and not standing then return end
    local required = select(5, C_Item.GetItemInfo(link))
    local level = required and required > UnitLevel("player") and required or nil
    local Row, Detail = Block(tooltip)
    if not worn then MainLines(Row, Detail, link, level, made, untrained) end
    if untrained then return end
    -- The second spec comes last, under everything said for the one played.
    -- A piece the player holds says where it stands for that spec whatever
    -- it is: with only upgrades said, the gear kept for the second spec read
    -- as a downgrade for the one played and as nothing for its own.
    local held = ns.Holds(link)
    -- One offered, or seen when all the player has of it are worn, is another
    -- of the piece, as it is for the spec played.
    local another = made or (not worn and ns.OnlyWorn(link))
    local second, secondGain = ns.CompareSecond(link, level, held, another)
    if second and not secondGain then
        -- Only of a piece kept in bags or bank. What is worn is so often the
        -- best a hybrid holds for both specs that it would be said on every slot.
        if not C_Item.IsEquippedItem(link) then Row(BEST_HELD:format(second), nil, HIGHLIGHT_FONT_COLOR) end
    elseif second then
        local loss = secondGain:sub(1, 1) == "-"
        local word = (loss and DOWNGRADE_FOR or UPGRADE_FOR):format(second)
        Row(level and AT_LEVEL:format(word, level) or word, secondGain, loss and RED_FONT_COLOR or GREEN_FONT_COLOR)
    end
end

-- The lines for the gear a recipe or a trainer's crafting spell makes, when
-- the player has the profession: as that piece's own tooltip would have them.
-- A piece the client has yet to load is asked for, and the tooltip has its
-- lines the next time it is shown.
local function MadeLines(tooltip, made)
    local _, link = C_Item.GetItemInfo(made)
    if not link then
        C_Item.RequestLoadItemDataByID(made)
        return false
    end
    PieceLines(tooltip, link, C_TooltipInfo.GetItemByID(made), true)
    return true
end

-- Whether a tooltip's owner is in a window that is shown.
local function OwnedBy(tooltip, window)
    if not (window and window.IsShown and window:IsShown() and tooltip.GetOwner) then return false end
    local frame = tooltip:GetOwner()
    while frame do
        if frame == window then return true end
        frame = frame.GetParent and frame:GetParent()
    end
    return false
end

-- Whether a tooltip is for something in the trainer's window.
local function AtTrainer(tooltip)
    return OwnedBy(tooltip, ClassTrainerFrame)
end

-- Whether a tooltip is for a quest's reward, at the quest giver, in the quest
-- log or on the map. One reward is chosen over others, so a downgrade is said
-- of it too.
local function AtReward(tooltip)
    return OwnedBy(tooltip, QuestInfoFrame and QuestInfoFrame.rewardsFrame or QuestInfoRewardsFrame)
        or OwnedBy(tooltip, MapQuestInfoRewardsFrame)
end

-- A trainer's crafting spell: the gear it makes, as for a recipe. The game
-- may show the spell or the piece itself. Said each time the tooltip is
-- drawn from its data, as it is again whenever the client refreshes it, which
-- would take away lines added only when the trainer first set it.
local function TrainerLines(tooltip, data)
    local made
    if data and data.id and data.type == Enum.TooltipDataType.Item then
        made = ns.Makes(data.id, "item")
    elseif data and data.id then
        made = ns.Makes(data.id, "spell")
    end
    if made then MadeLines(tooltip, made) end
    return made ~= nil
end

if Enum.TooltipDataType.Spell then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip, data)
        if tooltip == GameTooltip and ns.Showing("tooltips") and AtTrainer(tooltip) then TrainerLines(tooltip, data) end
    end)
end

-- [tooltip] = when the item post-call last gave it lines, for the hooks on
-- quest rewards below to know they are said.
local drawn = setmetatable({}, { __mode = "k" })
-- The advice for a slot of the character panel, under its piece's own lines: see below.
local SlotLines

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
    -- Not the comparison tooltips: those show what is already worn.
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    -- Turned off in the addon's options.
    if not ns.Showing("tooltips") then return end
    if AtTrainer(tooltip) then
        TrainerLines(tooltip, data)
        return
    end
    local _, link = TooltipUtil.GetDisplayedItem(tooltip)
    if not link then return end
    -- A recipe speaks for what it makes. Its own tooltip may say the player
    -- cannot use it yet, for want of skill, which is no matter here.
    local made = ns.Makes(link)
    if made then
        MadeLines(tooltip, made)
    else
        local worn = OfWorn(tooltip)
        PieceLines(tooltip, link, data, AtReward(tooltip), worn)
        -- The client draws a tooltip again from its data while it is up, which
        -- takes away lines added only when the mouse came over the slot: the
        -- slot's advice is said each time its piece is drawn.
        local owner = worn and tooltip == GameTooltip and tooltip:GetOwner()
        if owner and type(owner) == "table" and owner.GetID and owner:GetID() == worn then SlotLines(owner) end
    end
    drawn[tooltip] = GetTime()
end)

-- A service the data does not know, as it does not know much gear made at
-- low levels: the piece the trainer says it makes. What a trainer teaches is
-- for its own profession, so it is said whoever looks.
if GameTooltip.SetTrainerService then
    hooksecurefunc(GameTooltip, "SetTrainerService", function(tooltip, index)
        if not ns.Showing("tooltips") then return end
        local info = C_TooltipInfo and C_TooltipInfo.GetTrainerService and C_TooltipInfo.GetTrainerService(index)
        if info and info.id and (ns.Makes(info.id, info.type == Enum.TooltipDataType.Item and "item" or "spell")) then
            return
        end
        local link = GetTrainerServiceItemLink and GetTrainerServiceItemLink(index)
        local made = link and C_Item.GetItemInfoInstant(link)
        if made and MadeLines(tooltip, made) then tooltip:Show() end
    end)
end

-- A quest's reward, where the client does not draw its tooltip from item data:
-- its lines, as the item post-call gives them, unless that has just done so.
local function RewardLines(tooltip, link)
    if not link or drawn[tooltip] == GetTime() or not ns.Showing("tooltips") then return end
    PieceLines(tooltip, link, C_TooltipInfo.GetHyperlink(link), true)
    tooltip:Show()
end
for setter, linkOf in pairs({ SetQuestItem = GetQuestItemLink, SetQuestLogItem = GetQuestLogItemLink }) do
    if GameTooltip[setter] and linkOf then
        hooksecurefunc(GameTooltip, setter, function(tooltip, kind, index) RewardLines(tooltip, linkOf(kind, index)) end)
    end
end

-- The slot being hovered while its candidate items are still loading.
local waitingSlot
-- Redraws that are waiting: one for items that have loaded, one for events
-- that come in bursts.
local loadQueued, settleQueued

-- What is advised for a slot, as the lines on an item are: the piece in its
-- quality's colour, what it gains in the column on the right, and where it
-- comes from in grey under it.
--   Next upgrade: Cruel Barb              +14%
--     Drop: Edwin VanCleef, The Deadmines
local function Advice(Row, label, upgrade)
    local name, _, quality = C_Item.GetItemInfo(upgrade[9] or upgrade[1])
    local color = ITEM_QUALITY_COLORS[quality]
    Row(label .. ": " .. (color and color.hex or "|cffffffff") .. (upgrade.pair or name or upgrade[4]) .. "|r",
        upgrade[2], GREEN_FONT_COLOR)
end

-- The button and the time advice was last put on the tooltip: a slot that
-- hears of the mouse more than one way in a frame is advised once.
local advisedFor, advisedAt

function SlotLines(button)
    local slot = button:GetID()
    if slot < 1 or slot > ns.LAST_GEAR_SLOT or not GameTooltip:IsOwned(button) or not ns.Showing("tooltips") then
        return
    end
    local inBags, next, loading = ns.SlotAdvice(slot)
    advisedFor, advisedAt = button, GetTime()
    waitingSlot = loading and button or nil
    if not inBags and not next then return end
    local Row, Detail = Block(GameTooltip)
    -- A better piece already held comes first, its place saying where: it only
    -- has to be put on.
    if inBags then Advice(Row, inBags[6], inBags) end
    if next then
        Advice(Row, NEXT_UPGRADE, next)
        Detail(next[3])
    end
    GameTooltip:Show()
end

-- The mouse comes over a slot: an empty one has no piece to be drawn, and
-- one with a piece has its advice from the drawing of it, just now.
local function SlotEntered(button)
    if advisedFor == button and advisedAt == GetTime() then return end
    SlotLines(button)
end
hooksecurefunc("PaperDollItemSlotButton_OnEnter", SlotEntered)
-- A slot told what to do with the mouse before this addon loaded never calls
-- the function by its name: each is watched itself as well.
for _, name in ipairs({ "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet",
    "Finger0", "Finger1", "Trinket0", "Trinket1", "MainHand", "SecondaryHand", "Ranged" }) do
    local button = _G["Character" .. name .. "Slot"]
    if button and button.HookScript then button:HookScript("OnEnter", SlotEntered) end
end

-- Items have loaded: draw again the slot tooltip that was waiting for them,
-- and the open lists that were.
local function RefreshLoaded()
    loadQueued = nil
    local button = waitingSlot
    if button and GameTooltip:IsOwned(button) then
        PaperDollItemSlotButton_OnEnter(button)
    else
        -- The mouse has moved on: nothing is waiting any more.
        waitingSlot = nil
    end
    ns.RefreshPanel(true)
end

-- The next frame has come for gear a frame had no time to look through: see
-- FRAME_BUDGET in Upgrades.lua.
ns.Resume = RefreshLoaded

local function RefreshSettled()
    settleQueued = nil
    ns.RefreshPanel()
end

local function WeighAnew()
    ns.ResetWeights()
    ns.ResetUpgrades()
    ns.RefreshPanel()
end

-- What each event means. LOADED: an item's data arrived. TALENTS: the weights
-- may have changed. LEVEL: a level is gained, and the weights change with it,
-- but the client can still give the old level while it says so: the gear is
-- weighed again a frame later, at the new one. BURST: the event comes many at
-- a time, when looting, fighting or questing, so the open lists wait for it
-- to settle. The rest are single events and the open lists are drawn again at once.
local LOADED, TALENTS, BURST, ONCE, LEVEL = 1, 2, 3, 4, 5
local EVENTS = {
    ITEM_DATA_LOAD_RESULT = LOADED,
    TRAIT_CONFIG_UPDATED = TALENTS, TRAIT_CONFIG_LIST_UPDATED = TALENTS, ACTIVE_TALENT_GROUP_CHANGED = TALENTS,
    -- A set of gear put on is one of these for each of its pieces.
    PLAYER_EQUIPMENT_CHANGED = BURST, PLAYER_LEVEL_UP = LEVEL,
    QUEST_TURNED_IN = ONCE, QUEST_ACCEPTED = ONCE, QUEST_REMOVED = ONCE,
    BAG_UPDATE_DELAYED = BURST, QUEST_LOG_UPDATE = BURST,
    -- The bank is seen only while it is open: see Held.lua.
    BANKFRAME_OPENED = ONCE, BANKFRAME_CLOSED = ONCE, PLAYERBANKSLOTS_CHANGED = BURST,
    -- Requirements met since the lists were made: a weapon skill trained, a
    -- reputation earned, dual wield learned.
    SKILL_LINES_CHANGED = BURST, UPDATE_FACTION = BURST, SPELLS_CHANGED = BURST,
}
-- Events that come with nearly every kill while questing, and change only
-- where gear is to be had and what a standing with a faction allows.
local STANDING = { QUEST_LOG_UPDATE = true, UPDATE_FACTION = true }
-- Events that change only what is worn, or only what is carried, banked or
-- to be had from a quest: see ns.ResetUpgrades.
local CHANGED = {
    PLAYER_EQUIPMENT_CHANGED = "worn",
    BAG_UPDATE_DELAYED = "held", PLAYERBANKSLOTS_CHANGED = "held", BANKFRAME_OPENED = "held", BANKFRAME_CLOSED = "held",
    QUEST_TURNED_IN = "held", QUEST_ACCEPTED = "held", QUEST_REMOVED = "held",
}

local frame = CreateFrame("Frame")
-- Registering an event this client does not have throws, so each is tried alone.
for event in pairs(EVENTS) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, itemID, success)
    local kind = EVENTS[event]
    if kind == LOADED then
        ns.ItemAnswered(itemID)
        -- A window that offers it may be waiting to write on it: see Offers.lua.
        ns.OfferLoaded(itemID, success)
        -- A worn piece was not loaded when answers were last given: they
        -- left it out, and are worth giving again.
        if ns.WornPending() then ns.ResetUpgrades("held") end
        if (waitingSlot or ns.PanelIsLoading()) and not loadQueued then
            loadQueued = true
            C_Timer.After(REFRESH_DELAY, RefreshLoaded)
        end
        return
    end
    if kind == LEVEL then
        C_Timer.After(0, WeighAnew)
        return
    end
    if kind == TALENTS then ns.ResetWeights() end
    ns.SeeBank(event)
    -- Forgetting is cheap: the answers are worked out again only when asked for.
    if STANDING[event] then ns.ResetStanding() else ns.ResetUpgrades(CHANGED[event]) end
    if kind ~= BURST then
        ns.RefreshPanel()
    elseif not settleQueued then
        settleQueued = true
        C_Timer.After(SETTLE_DELAY, RefreshSettled)
    end
end)
