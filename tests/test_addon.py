"""Runs the addon's Lua in Lua 5.1 against a small stand-in for the WoW client.

    python -m unittest discover tests

Needs `lupa` (pip install lupa). The stand-in covers only the client calls the
addon makes, so this checks the addon's own logic, not the client's behaviour.
"""
import unittest
from pathlib import Path

from lupa import lua51

ADDON = Path(__file__).resolve().parent.parent
FILES = ["Data.lua", "Live.lua", "Weights.lua", "Effects.lua", "Held.lua", "Score.lua", "Upgrades.lua", "Bags.lua", "Tooltip.lua", "Panel.lua", "Journal.lua",
         "Offers.lua", "Market.lua", "Options.lua"]

CLIENT = r"""
local W = { items = {}, equipped = {}, loaded = {}, completed = {}, lines = {}, events = {}, timers = {},
    requests = {}, class = "HUNTER", classID = 3, level = 19, faction = "Alliance", spent = { 0, 0, 0 },
    dualWield = false, bags = {}, log = {}, doubled = {} }
world = W

local function idOf(item)
    if type(item) == "number" then return item end
    return tonumber(item:match("item:(%d+)"))
end
local function linkOf(id, enchant)
    return "|cffffffff|Hitem:" .. id .. (enchant and (":" .. enchant) or "") .. "|h[" .. W.items[id].name .. "]|h|r"
end
function W.link(id) return linkOf(id) end

bit = { band = function(a, b)
    local result, place = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then result = result + place end
        a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return result
end }
strsplit = function(sep, text)
    local parts = {}
    for part in (text .. sep):gmatch("(.-)%" .. sep) do parts[#parts + 1] = part end
    return unpack(parts)
end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

UnitClassBase = function() return W.class, W.classID end
UnitClass = function() return W.class, W.class, W.classID end
UnitLevel = function() return W.level end
-- W.health is the player's health. A client that does not say has none.
UnitHealthMax = function() return W.health end
-- The clock stands still unless a test moves it.
W.now = 0
GetTime = function() return W.now end
UnitFactionGroup = function() return W.faction end
W.known, W.spellNames = {}, { [3908] = "Tailoring" }
IsPlayerSpell = function(id) return (id == 674 and W.dualWield) or W.known[id] or false end
GetSpellInfo = function(id) return W.spellNames[id] or ("Spell " .. id) end
-- W.enchanted[slot] is the number of the enchant on what is worn there.
W.enchanted = {}
GetInventoryItemLink = function(_, slot)
    return W.equipped[slot] and linkOf(W.equipped[slot], W.enchanted[slot]) or nil
end
GetInventoryItemID = function(_, slot) return W.equipped[slot] end

C_Item = {
    GetItemInfoInstant = function(item)
        local id = idOf(item)
        local it = W.items[id]
        if not it then return nil end
        return id, "", "", it.loc, 0, it.class, it.sub
    end,
    GetItemStats = function(link)
        assert(type(link) == "string", "GetItemStats needs a link")
        local it = W.items[idOf(link)]
        W.statReads = (W.statReads or 0) + 1
        return it and W.loaded[idOf(link)] and it.stats or nil
    end,
    GetItemInfo = function(item)
        local id = idOf(item)
        local it = W.items[id]
        if not it or not W.loaded[id] then return nil end
        return it.name, linkOf(id), it.quality or 2, it.ilvl or 1, it.req or 1, nil, nil, nil, nil, nil, nil,
            nil, nil, it.bind or 1
    end,
    RequestLoadItemDataByID = function(id) W.requests[#W.requests + 1] = id end,
    -- The client counts what is worn as held too.
    GetItemCount = function(id)
        local count = W.bags[id] or 0
        for _, worn in pairs(W.equipped) do
            if worn == id then count = count + 1 end
        end
        return count
    end,
    IsEquippedItem = function(item)
        for _, worn in pairs(W.equipped) do
            if worn == idOf(item) then return true end
        end
        return false
    end,
}
-- An item's tooltip lines. The client prints an unmet requirement in red.
local RED, WHITE = { r = 1, g = 0.125, b = 0.125 }, { r = 1, g = 1, b = 1 }
local function tooltipData(id)
    local it = W.items[id]
    local lines = { { leftText = it.name, leftColor = WHITE } }
    if it.unique then lines[#lines + 1] = { leftText = "Unique-Equipped", leftColor = WHITE } end
    if (it.req or 1) > W.level then
        lines[#lines + 1] = { leftText = "Requires Level " .. it.req, leftColor = RED }
    end
    -- A requirement the player meets, as a standing earned, is printed in white.
    if it.requires then lines[#lines + 1] = { leftText = it.requires, leftColor = it.met and WHITE or RED } end
    if it.untrained then
        lines[#lines + 1] = { leftText = "Two-Hand", leftColor = WHITE, rightText = it.untrained, rightColor = RED }
    end
    -- What a random suffix adds, as the client prints it: a line with no "Equip:".
    for _, line in ipairs(it.plain or {}) do
        lines[#lines + 1] = { leftText = line, leftColor = WHITE }
    end
    for _, effect in ipairs(it.effects or {}) do
        lines[#lines + 1] = { leftText = "Equip: " .. effect, leftColor = WHITE }
    end
    -- it.set is { name, pieces in it, { pieces a bonus takes, the bonus }, ... }. The client says how
    -- many are worn, and prints a bonus the player has without the number of pieces it takes.
    if it.set then
        local worn = 0
        for _, wornID in pairs(W.equipped) do
            local other = W.items[wornID]
            if other and other.set and other.set[1] == it.set[1] then worn = worn + 1 end
        end
        lines[#lines + 1] = { leftText = it.set[1] .. " (" .. worn .. "/" .. it.set[2] .. ")", leftColor = WHITE }
        for i = 3, #it.set do
            local pieces, bonus = it.set[i][1], it.set[i][2]
            lines[#lines + 1] = { leftText = pieces <= worn and ("Set: " .. bonus) or ("(" .. pieces .. ") Set: " .. bonus),
                leftColor = WHITE }
        end
    end
    return { lines = lines }
end
-- The backpack holds what W.bags counts, in item order; the other bags are empty.
local function inBackpack()
    local ids = {}
    for id, count in pairs(W.bags) do
        if count and count > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end
-- W.bank is the items in the bank's own slots, in order. Its bags are empty.
W.bank, W.bankBag = {}, -1
C_Container = {
    -- W.bankBag is the bag the bank is: -1, unless a client keeps it in a tab.
    GetContainerNumSlots = function(bag) return bag == 0 and #inBackpack() or bag == W.bankBag and #W.bank or 0 end,
    GetContainerItemLink = function(bag, slot) return linkOf(bag == W.bankBag and W.bank[slot] or inBackpack()[slot]) end,
}
C_TooltipInfo = {
    -- W.tooltipReads counts the items' tooltips read: each takes the client time.
    GetItemByID = function(id)
        W.tooltipReads = (W.tooltipReads or 0) + 1
        return tooltipData(id)
    end,
    GetHyperlink = function(link) return tooltipData(idOf(link)) end,
    GetBagItem = function(_, slot) return tooltipData(inBackpack()[slot]) end,
    -- W.trainer[index] is a trainer's service as its tooltip data has it: { type =, id = }.
    GetTrainerService = function(index) return W.trainer[index] end,
}
W.trainer = {}
-- W.trainerItems[index] is the piece a trainer's service makes, as the trainer links it.
W.trainerItems = {}
GetTrainerServiceItemLink = function(index) return W.trainerItems[index] and linkOf(W.trainerItems[index]) end
C_ClassTalents = { GetActiveConfigID = function() return 1 end }
C_Traits = {
    GetConfigInfo = function() return { treeIDs = { 10 } } end,
    GetGroupDisplayInfoByTreeID = function()
        return { { groupID = 103, orderIndex = 3 }, { groupID = 101, orderIndex = 1 }, { groupID = 102, orderIndex = 2 } }
    end,
    GetGroupCurrencyInfo = function()
        local out = {}
        for i = 1, 3 do out[i] = { traitNodeGroupID = 100 + i, currencyInfos = { { spent = W.spent[i] } } } end
        return out
    end,
    -- W.talents[definitionID] is the points in a talent. A node here is its talent's definition.
    GetTreeNodes = function()
        local nodes = {}
        for definition in pairs(W.talents) do nodes[#nodes + 1] = definition end
        return nodes
    end,
    GetNodeInfo = function(_, node) return { activeRank = W.talents[node], entryIDs = { node } } end,
    GetEntryInfo = function(_, entry) return { definitionID = entry } end,
}
W.talents = {}
C_Map = { GetAreaInfo = function(area) return "Area" .. area end }
C_QuestLog = {
    IsQuestFlaggedCompleted = function(id) return W.completed[id] or false end,
    -- W.log[questID] is "ready" for a quest whose objectives are done, anything else for one under way.
    IsOnQuest = function(id) return W.log[id] ~= nil end,
    IsComplete = function(id) return W.log[id] == "ready" end,
    GetTitleForQuestID = function() return nil end,
}
C_Timer = { After = function(_, fn) W.timers[#W.timers + 1] = fn end }

local function color(r, g, b) return { GetRGB = function() return r, g, b end,
    WrapTextInColorCode = function(_, text) return text end } end
GREEN_FONT_COLOR, RED_FONT_COLOR = color(0, 1, 0), color(1, 0, 0)
HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR = color(1, 1, 1), color(0.5, 0.5, 0.5)
ITEM_QUALITY_COLORS = setmetatable({}, { __index = function() return { hex = "" } end })

local function newTooltip()
    local tip = { lines = {} }
    function tip:AddLine(text) self.lines[#self.lines + 1] = text end
    -- What is on the left and on the right of a line, as one text. W.doubled
    -- keeps the texts that had a right-hand column.
    function tip:AddDoubleLine(left, right)
        self.lines[#self.lines + 1] = left .. " " .. right
        W.doubled[left .. " " .. right] = true
    end
    function tip:Show() end
    function tip:IsOwned(owner) return self.owner == owner end
    function tip:SetOwner(owner) self.owner = owner end
    function tip:GetOwner() return self.owner end
    function tip:SetItemByID(id) self.shownItem, self.lines = id, {} end
    function tip:SetHyperlink(link) self.shownItem, self.lines = idOf(link), {} end
    function tip:SetText(text) self.lines = { text } end
    -- The trainer draws a service from its tooltip data, as the client does,
    -- the tooltip owned by the trainer's window.
    function tip:SetQuestItem() self.lines = {} end
    function tip:SetTrainerService(index)
        self.lines, self.owner = {}, ClassTrainerFrame
        local data = W.trainer[index]
        local postCall = data and W.postCalls[data.type]
        if postCall then postCall(self, data) end
    end
    function tip:Hide() end
    -- What the tooltip was drawn from: W.hoverWorn draws it from a slot worn.
    function tip:GetProcessingTooltipInfo() return self.info end
    return tip
end
GameTooltip, ItemRefTooltip, ShoppingTooltip1 = newTooltip(), newTooltip(), newTooltip()

Enum = { TooltipDataType = { Item = 0, Spell = 1 } }
W.postCalls = {}
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) W.postCalls[kind] = fn end }
ClassTrainerFrame = { IsShown = function() return true end, GetParent = function() return nil end }
TooltipUtil = { GetDisplayedItem = function(tip) return tip.item and W.items[tip.item].name, tip.item and linkOf(tip.item) end }

PaperDollItemSlotButton_OnEnter = function(button)
    GameTooltip.owner, GameTooltip.lines = button, {}
end
hooksecurefunc = function(name, method, hook)
    -- hooksecurefunc(table, "Method", hook) hooks a method, as on a tooltip.
    if type(name) == "table" then
        local original = name[method]
        name[method] = function(...) original(...) hook(...) end
        return
    end
    local original = _G[name]
    _G[name] = function(...) original(...) method(...) end
end
-- A widget that accepts any method call. It keeps its scripts, text and shown
-- state, and the arguments of the last call to each other method.
W.widgets, W.listeners = {}, {}
local widgetMethods = {
    SetScript = function(self, name, fn) self.scripts[name] = fn end,
    HookScript = function(self, name, fn)
        local before = self.scripts[name]
        self.scripts[name] = before and function(...) before(...) fn(...) end or fn
    end,
    SetText = function(self, text) self.text = text end,
    GetText = function(self) return self.text or "" end,
    GetFrameLevel = function() return 5 end,
    IsShown = function(self) return self.shown end,
    IsVisible = function(self) return self.shown end,
    Hide = function(self) self.shown = false end,
    Show = function(self) self:SetShown(true) end,
    SetShown = function(self, shown)
        local was = self.shown
        self.shown = shown
        if shown and not was and self.scripts.OnShow then self.scripts.OnShow(self) end
    end,
}
local function newWidget()
    local widget = { scripts = {}, shown = true, calls = {} }
    W.widgets[#W.widgets + 1] = widget
    return setmetatable(widget, { __index = function(self, method)
        if widgetMethods[method] then return widgetMethods[method] end
        if method:find("^Create") then return newWidget end
        if method:find("^[A-Z]") then return function(_, ...) self.calls[method] = { ... } end end
        return nil
    end })
end
W.newWidget = newWidget
PaperDollFrame, CharacterFrame, CharacterFrameCloseButton = newWidget(), newWidget(), newWidget()
UIParent, UISpecialFrames, tinsert = newWidget(), {}, table.insert
CHESTSLOT, MAINHANDSLOT, FINGER0SLOT, FINGER1SLOT = "Chest", "Main Hand", "Finger", "Finger"
TRINKET0SLOT, TRINKET1SLOT = "Trinket", "Trinket"

CreateFrame = function(kind, name, _, template)
    if template then
        local widget = newWidget()
        if name then _G[name] = widget end
        if template == "BasicFrameTemplateWithInset" then
            widget.TitleText, widget.Inset = newWidget(), newWidget()
        end
        -- The panel is made first, the journal after it.
        if template == "WowScrollBoxList" then
            W.journalBox = W.scrollBox and widget
            W.scrollBox = W.scrollBox or widget
        end
        if template == "SearchBoxTemplate" then W.journalSearch = widget end
        if template == "WowStyle1DropdownTemplate" then
            widget.SetupMenu = function(self, fill) self.fill = fill end
            W.journalSlots = W.grouping and widget
            W.grouping = W.grouping or widget
        end
        return widget
    end
    -- A frame with a name or a parent is something to look at: the journal
    -- and what is on its pages. One with neither only listens for events.
    if name or _ then
        local widget = newWidget()
        if name then _G[name] = widget end
        return widget
    end
    -- Each such frame hears only the events it registered.
    local frame = { registered = {} }
    W.listeners[#W.listeners + 1] = frame
    function frame:RegisterEvent(event)
        if event == "TRAIT_CONFIG_LIST_UPDATED" then error("unknown event") end
        W.events[event], self.registered[event] = true, true
    end
    function frame:SetScript(_, fn) self.onEvent = fn end
    return frame
end
CreateScrollBoxListLinearView = function()
    local view = newWidget()
    view.SetElementFactory = function(_, fn) W.factory = fn end
    return view
end
ScrollUtil = { InitScrollBoxListWithScrollBar = function() end }
ScrollBoxConstants = { RetainScrollPosition = true }
CreateDataProvider = function(list) return list end
HandleModifiedItemClick = function(link) W.clicked = link end
C_Item.GetItemIconByID = function(id) return "icon" .. id end
GetInventorySlotInfo = function(name) return 0, "empty-" .. name end

-- The button that reads `text`.
function W.findButton(text)
    for _, widget in ipairs(W.widgets) do
        if widget.text == text and widget.scripts.OnClick then return widget end
    end
    error("no button reads " .. text)
end
function W.click(text)
    local button = W.findButton(text)
    button.scripts.OnClick(button)
    return button
end

-- Open a dropdown's menu and pick the entry that reads `text`, or with
-- "List > entry" the entry of the list a level down that reads that. Returns
-- the menu the entry is in as text, the entry that was chosen before the pick
-- in brackets.
function W.choose(dropdown, text)
    local menus, picked = { [""] = {} }, nil
    local function menu(under)
        local entries = {}
        menus[under] = entries
        return {
            CreateRadio = function(_, name, isSelected, setSelected, data)
                entries[#entries + 1] = isSelected(data) and ("[" .. name .. "]") or name
                if under .. name == text then picked = function() setSelected(data) end end
            end,
            CreateDivider = function() end,
            CreateButton = function(_, name) return menu(name .. " > ") end,
        }
    end
    dropdown.fill(dropdown, menu(""))
    assert(picked, "no entry reads " .. text)
    picked()
    return table.concat(menus[text:match("^.+ > ") or ""], ", ")
end

-- Pick the Upgrades panel's tab named `name`. Returns the tabs as text, the
-- one that was chosen before the pick in brackets.
function W.view(name)
    local names, picked = {}, nil
    for _, tab in ipairs(BetterGearUpgradesPanel.tabs) do
        local checked = tab.calls.SetChecked and tab.calls.SetChecked[1]
        names[#names + 1] = checked and ("[" .. tab.view .. "]") or tab.view
        if tab.view == name then picked = tab end
    end
    assert(picked, "no tab reads " .. name)
    picked.scripts.OnClick(picked)
    return table.concat(names, ", ")
end

-- A list as text: "# Slot" for a header, "name | gain | source" for a row.
-- The panel's list, unless another is given. W.gainColors holds the colour
-- of each row's gain, by the row's line.
function W.panelRows(box)
    local rows = {}
    W.gainColors = {}
    for i, element in ipairs((box or W.scrollBox).calls.SetDataProvider[1]) do
        W.factory(function(_, fill)
            local row = newWidget()
            fill(row, element)
            if row.label then
                rows[i] = "# " .. row.label.text
            else
                rows[i] = table.concat({ row.name.text, row.gain.text, row.source.text }, " | ")
                W.gainColors[i] = row.gain.calls.SetTextColor
                W.lastRow = row
            end
        end, element)
    end
    return table.concat(rows, "\n")
end
function W.shows(text)
    for _, widget in ipairs(W.widgets) do
        if widget.text == text then return true end
    end
    return false
end

-- Where gear is offered. The client lays out the reward buttons in
-- QuestInfo_Display; W.offer makes them as it would and calls it.
-- W.questClosed closes the window, the rewards frame with it.
QuestInfoRewardsFrame = { RewardButtons = {}, IsShown = function() return true end,
    IsVisible = function() return not W.questClosed end }
QuestInfoFrame = { rewardsFrame = QuestInfoRewardsFrame, questLog = false }
QuestInfo_Display = function() end
-- A reward the client has not named yet (W.unnamed) has no link.
GetQuestItemLink = function(_, index)
    local id = W.rewards[index]
    return id and not (W.unnamed and W.unnamed[id]) and linkOf(id) or nil
end
GetQuestLogItemLink = function(_, index) return W.logRewards[index] and linkOf(W.logRewards[index]) end
W.rewards, W.logRewards, W.rolls = {}, {}, {}
-- Show the rewards of a quest: itemIDs, in order. Returns what is written on each button.
function W.offer(rewards, fromLog)
    QuestInfoFrame.questLog = fromLog or false
    W.rewards, W.logRewards = fromLog and {} or rewards, fromLog and rewards or {}
    for index, button in ipairs(QuestInfoRewardsFrame.RewardButtons) do button.shown = index <= #rewards end
    for index = #QuestInfoRewardsFrame.RewardButtons + 1, #rewards do
        local button = newWidget()
        button.type, button.objectType = "choice", "item"
        button.GetID = function() return index end
        button.GetParent = function() return QuestInfoRewardsFrame end
        QuestInfoRewardsFrame.RewardButtons[index] = button
    end
    QuestInfo_Display()
    return W.written()
end
-- Hover a reward of the quest shown: its tooltip drawn from item data, as
-- the client draws it, or with `bySetter` by SetQuestItem alone.
function W.hoverReward(index, bySetter)
    W.now = W.now + 1
    local tip = GameTooltip
    tip.lines, tip.owner, tip.item = {}, QuestInfoRewardsFrame.RewardButtons[index], nil
    if bySetter then
        tip:SetQuestItem("choice", index)
    else
        tip.item = W.rewards[index]
        W.postCalls[0](tip, tooltipData(tip.item))
    end
    if tip.lines[1] == " " then table.remove(tip.lines, 1) end
    return table.concat(tip.lines, "\n")
end
function W.written()
    W.runTimers()
    local written = {}
    for index, button in ipairs(QuestInfoRewardsFrame.RewardButtons) do
        local label = rawget(button, "BetterGearUpgradesGain")
        written[index] = button.shown and (label and label.text or "") or nil
    end
    return table.concat(written, " | ")
end
GroupLootFrame_OnShow = function() end
GetLootRollItemLink = function(rollID) return W.rolls[rollID] and linkOf(W.rolls[rollID]) end
-- Show a loot roll for an item. Returns what is written on the roll window.
function W.roll(itemID)
    W.rollFrame = W.rollFrame or newWidget()
    W.rollFrame.rollID = (W.rollFrame.rollID or 0) + 1
    W.rolls[W.rollFrame.rollID] = itemID
    GroupLootFrame_OnShow(W.rollFrame)
    local label = rawget(W.rollFrame, "BetterGearUpgradesGain")
    return label and label.text or ""
end
-- The first of the client's own roll windows. Its OnShow was bound to the
-- function before any addon loaded, so a hook on the function's name is not
-- called from it; with W.rollByName it calls the function by name.
local boundOnShow = GroupLootFrame_OnShow
GroupLootFrame1 = newWidget()
GroupLootFrame1.shown = false
GroupLootFrame1.scripts.OnShow = function(self)
    if W.rollByName then GroupLootFrame_OnShow(self) else boundOnShow(self) end
end
-- Show a loot roll for an item in that window. Returns what is written on it.
function W.rollInWindow(itemID)
    local frame = GroupLootFrame1
    frame:Hide()
    frame.rollID = (frame.rollID or 100) + 1
    W.rolls[frame.rollID] = itemID
    frame:Show()
    local label = rawget(frame, "BetterGearUpgradesGain")
    return label and label.text or ""
end

-- A merchant's window: ten items to a page, twelve bought back, on the same
-- buttons. W.merchant shows a page of what is sold, W.buyback the other tab.
MERCHANT_ITEMS_PER_PAGE, BUYBACK_ITEMS_PER_PAGE = 10, 12
MerchantFrame = newWidget()
MerchantFrame.shown, MerchantFrame.page, MerchantFrame.selectedTab = false, 1, 1
for i = 1, 12 do _G["MerchantItem" .. i .. "ItemButton"] = newWidget() end
W.wares = {}
GetMerchantNumItems = function() return #W.wares end
GetMerchantItemLink = function(index)
    local id = W.wares[index]
    return id and not (W.unnamed and W.unnamed[id]) and linkOf(id) or nil
end
MerchantFrame_UpdateMerchantInfo = function() end
MerchantFrame_UpdateBuybackInfo = function() end
local function merchantWritten(count)
    W.runTimers()
    local written = {}
    for i = 1, count do
        local label = rawget(_G["MerchantItem" .. i .. "ItemButton"], "BetterGearUpgradesGain")
        written[i] = label and label.text or ""
    end
    return table.concat(written, " | ")
end
W.merchantWritten = merchantWritten
-- Show a page of what the merchant sells: itemIDs. Returns what is written on its first buttons.
function W.merchant(wares, page)
    W.wares, MerchantFrame.page, MerchantFrame.selectedTab = wares, page or 1, 1
    MerchantFrame.shown = true
    MerchantFrame_UpdateMerchantInfo()
    return merchantWritten(math.min(10, #wares - (MerchantFrame.page - 1) * 10))
end
function W.buyback()
    MerchantFrame.selectedTab = 2
    MerchantFrame_UpdateBuybackInfo()
    return merchantWritten(12)
end

-- Lists the client draws in a ScrollBox, which loads with its window: rows are
-- made as they come into view and used again for others as it scrolls.
ScrollBoxListMixin = { Event = { OnInitializedFrame = "OnInitializedFrame", OnReleasedFrame = "OnReleasedFrame" } }
function W.newScrollBox()
    local box = newWidget()
    box.rows, box.heard = {}, {}
    -- Whoever listens is told in the order they asked; the client keeps none.
    function box:RegisterCallback(event, fn, owner)
        self.heard[event] = self.heard[event] or {}
        table.insert(self.heard[event], function(row, data) fn(owner, row, data) end)
    end
    function box:tell(event, row, data)
        for _, fn in ipairs(self.heard[event] or {}) do fn(row, data) end
    end
    function box:ForEachFrame(fn)
        for _, shown in ipairs(self.rows) do fn(shown.row, shown.data) end
    end
    -- Show these elements, a row each: the rows there are let go, then used
    -- again in the order given by `rows`, { 2, 1 } the second row first, or
    -- else as they were. Returns what is written on each row.
    function box:show(elements, rows)
        local was = self.rows
        for _, shown in ipairs(was) do self:tell("OnReleasedFrame", shown.row, shown.data) end
        self.rows = {}
        for i, data in ipairs(elements) do
            local old = was[rows and rows[i] or i]
            local row = old and old.row or newWidget()
            self.rows[i] = { row = row, data = data }
            self:tell("OnInitializedFrame", row, data)
        end
        return W.rowsWritten(self)
    end
    return box
end
function W.rowsWritten(box)
    W.runTimers()
    local written = {}
    for i, shown in ipairs(box.rows) do
        local label = rawget(shown.row, "BetterGearUpgradesGain")
        written[i] = label and label.text or ""
    end
    return table.concat(written, " | ")
end
-- The auction house, once loaded. W.browse is its results, each { itemID =,
-- suffix = }; W.samples[itemID] the item on sale the client links for it.
W.browse, W.samples = {}, {}
C_AuctionHouse = { GetItemKeySampleLink = function(key) return W.samples[key.itemID] end }
-- The client lays a row out as the list fills it, with a cell for the price
-- and one for the icon and name: cells it takes back as the row is let go and
-- gives to the next row laid out, the row still naming the ones it had. With
-- `late`, it hears of a row after the addon does.
function W.openAuctionHouse(late)
    local box = W.newScrollBox()
    local list = { ScrollBox = box }
    list.getEntry = function(index)
        local result = W.browse[index]
        return result and { itemKey = { itemID = result.itemID, itemLevel = 0, itemSuffix = result.suffix or 0,
            battlePetSpeciesID = 0 } }
    end
    AuctionHouseFrame = { BrowseResultsFrame = { ItemList = list } }
    local free = {}
    local function layOut()
        box:RegisterCallback("OnInitializedFrame", function(_, row, index)
            local name = table.remove(free)
            if not name then
                name = newWidget()
                name.Icon, name.Text = newWidget(), newWidget()
            end
            row.rowData = list.getEntry(index)
            name.rowData = row.rowData
            row.cells = { newWidget(), name }
        end)
        box:RegisterCallback("OnReleasedFrame", function(_, row)
            row.rowData = nil
            table.insert(free, row.cells[2])
        end)
    end
    if not late then layOut() end
    W.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
    if late then layOut() end
    return box
end
-- Browse: these results, one to a row, the rows used again in the order of
-- `rows` if given. Returns what is written on each.
function W.auction(box, results, rows)
    W.browse = results
    local indexes = {}
    for i = 1, #results do indexes[i] = i end
    return box:show(indexes, rows)
end
-- A profession's window, once loaded. Its rows are nodes of a tree: a header,
-- or a recipe by its spell. W.products[recipeID] is the item the client says
-- a recipe makes.
W.products = {}
C_TradeSkillUI = { GetRecipeOutputItemData = function(recipeID)
    local id = W.products[recipeID]
    return { icon = 1, itemID = id, hyperlink = id and W.loaded[id] and linkOf(id) or nil }
end }
function W.openProfession()
    ProfessionsFrame = { CraftingPage = { RecipeList = { ScrollBox = W.newScrollBox() } } }
    W.fire("ADDON_LOADED", "Blizzard_Professions")
    return ProfessionsFrame.CraftingPage.RecipeList.ScrollBox
end
-- Show these rows: a number is a recipe, a text a header. Returns what is written on each.
function W.recipes(box, rows)
    local nodes = {}
    for i, row in ipairs(rows) do
        local data = type(row) == "number" and { recipeInfo = { recipeID = row } } or { categoryInfo = { name = row } }
        nodes[i] = { GetData = function() return data end }
    end
    return box:show(nodes)
end

-- What the tests drive.
function W.hoverItem(id, tip, info, owner)
    tip = tip or GameTooltip
    tip.item, tip.lines, tip.owner, tip.info = id, {}, owner, info
    W.postCalls[0](tip, tooltipData(id))
    -- The addon's lines come after a blank one, which is not theirs to read.
    W.blank = tip.lines[1] == " "
    if W.blank then table.remove(tip.lines, 1) end
    return table.concat(tip.lines, "\n")
end
-- The tooltip of what is worn in a slot, as the character panel draws it.
-- `onPanel`: owned by the slot's button, as when the client draws it again
-- while the mouse is over the slot.
function W.hoverWorn(slot, onPanel)
    local owner = onPanel and { GetID = function() return slot end } or nil
    return W.hoverItem(W.equipped[slot], nil, { getterName = "GetInventoryItem", getterArgs = { "player", slot } }, owner)
end
-- A slot's tooltip, without the blank line before the addon's own, as for an item.
local function slotLines()
    local lines = { unpack(GameTooltip.lines) }
    W.blank = lines[1] == " "
    if W.blank then table.remove(lines, 1) end
    return table.concat(lines, "\n")
end
function W.hoverSlot(slot)
    W.button = { GetID = function() return slot end }
    PaperDollItemSlotButton_OnEnter(W.button)
    return slotLines()
end
function W.fire(event, ...)
    for _, frame in ipairs(W.listeners) do
        if frame.registered[event] and frame.onEvent then frame.onEvent(frame, event, ...) end
    end
end
function W.runTimers()
    local timers = W.timers
    W.timers = {}
    -- Timers run in a later frame, and the game gives each frame a time of its own.
    W.now = W.now + 0.001
    for _, fn in ipairs(timers) do fn() end
    return slotLines()
end
function W.item(id, def) W.items[id] = def; W.loaded[id] = true end

-- The client's bag frames: ContainerFrame1 for the backpack and the rest
-- empty, and ContainerFrameCombinedBags for all of them together. Each has
-- a button for each slot it shows, with the upgrade arrow hidden on it.
local function bagFrame()
    local frame = newWidget()
    frame.shown, frame.Items = false, {}
    frame.UpdateItems = function() end
    frame.EnumerateValidItems = function(self) return ipairs(self.Items) end
    return frame
end
ContainerFrameContainer = { ContainerFrames = {} }
for i = 1, 6 do ContainerFrameContainer.ContainerFrames[i] = bagFrame() end
ContainerFrame1, ContainerFrameCombinedBags = ContainerFrameContainer.ContainerFrames[1], bagFrame()
-- Open the backpack, in its own frame or with `combined` in the one for all
-- bags, as the client draws it. Returns the names of the pieces whose slot
-- shows the arrow.
function W.openBags(combined)
    local frame = combined and ContainerFrameCombinedBags or ContainerFrame1
    frame.Items = {}
    for slot = 1, C_Container.GetContainerNumSlots(0) do
        local arrow = newWidget()
        arrow.shown = false
        frame.Items[slot] = { UpgradeIcon = arrow, GetBagID = function() return 0 end, GetID = function() return slot end }
    end
    frame.shown = true
    frame:UpdateItems()
    return W.marked(frame)
end
function W.marked(frame)
    local names = {}
    for slot, button in ipairs((frame or ContainerFrame1).Items) do
        if button.UpgradeIcon.shown then
            names[#names + 1] = W.items[tonumber(C_Container.GetContainerItemLink(0, slot):match("item:(%d+)"))].name
        end
    end
    return table.concat(names, ", ")
end
"""

# A small QuestieDB, as the addon finds it when it is installed: the entities
# and calls of its API that the addon uses. world.contract is the version of
# the API it offers; with world.broken its items cannot be read.
QUESTIE = r"""
local function entity(rows)
    local ids = {}
    -- world.many: so many more rows with nothing in them.
    for more = 1, world.many or 0 do rows[700000 + more] = {} end
    for id in pairs(rows) do ids[#ids + 1] = id end
    table.sort(ids)
    local function get(id, key)
        if world.broken then error("unreadable") end
        return rows[id] and rows[id][key]
    end
    return { Get = get, GetRaw = get, Exists = function(id) return rows[id] ~= nil end,
        GetAllIds = function() return ids end }
end
LibQuestieDB = {
    RequireContract = function(version) return version <= (world.contract or 5) end,
    Enum = { factionRaceMasks = { Alliance = 77 + 2 ^ 32, Horde = 178 + 2 ^ 33 } },
    Item = entity({
        [10399] = { class = 4, requiredLevel = 17, npcDrops = { 639 } },
        -- An Alliance quest's reward at 14, and sold to the Horde at 12.
        [99100] = { class = 4, requiredLevel = 12, questRewards = { 90002 }, vendors = { 90010 } },
        [99101] = { class = 0, vendors = { 90010 } },  -- not gear
        -- Asks no level and is sold: made for 60 by its item level.
        [99102] = { class = 4, itemLevel = 65, vendors = { 90010 } },
    }),
    Quest = entity({
        [90000] = { name = "First", requiredLevel = 10 },
        [90001] = { name = "Second", requiredLevel = 11, preQuestSingle = { 90000 } },
        [90002] = { name = "The Last Vest", requiredLevel = 14, requiredRaces = 77, zoneOrSort = 0,
            startedBy = { { 90010 } }, preQuestGroup = { 90001 } },
        -- For both by its races. The first comes after an Alliance quest alone, the second after a
        -- quest of either side, and in the third's group the Horde has a quest that stands in.
        [90003] = { name = "Theirs", requiredLevel = 9, preQuestSingle = { 90004 } },
        [90004] = { name = "Alliance", requiredRaces = 77, exclusiveTo = { 90005 } },
        [90005] = { name = "Horde", requiredRaces = 178, exclusiveTo = { 90004 } },
        [90006] = { name = "Either", preQuestSingle = { 90004, 90005 }, requiredSkill = { 164, 275 } },
        [90007] = { name = "Group", preQuestGroup = { 90004, 90000 }, requiredMinRep = { 529, 9000 } },
        [90008] = { name = "Behind", preQuestSingle = { 90003 } },
    }),
    Npc = entity({
        [639] = { name = "Edwin der Echte", zoneID = 1581, minLevel = 20 },
        [90010] = { name = "Tailor", zoneID = 14, minLevel = 30, friendlyToFaction = "H" },
    }),
    Object = entity({}),
}
-- What its .toc says of it: newer than any the data was built from, unless a test says otherwise.
C_AddOns = { GetAddOnMetadata = function(_, key)
    return key == "Version" and (world.questieVersion or "99.0.0") or key == "X-BUILD-COMMIT" and world.questieBuild
end }
-- Every look at the clock finds a frame's time used up: one item is read to a frame.
-- With world.stuckClock it never moves, as a clock that another addon keeps setting back.
GetTimePreciseSec = function()
    world.clock = (world.clock or 0) + (world.stuckClock and 0 or 0.005)
    return world.clock
end
"""

DAGGER = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 15}
DAGGER_TYPE = {"class": 2, "sub": 15}
# What the addon's verdicts are held to against the simulator's, in tests/fixtures/verdicts.json:
# the share of those it names that may go the other way, how much of the character such a one may
# really be, and how far a gain may lie from the real one on average.
WRONG_SHARE, WRONG_BY, MISS_MEAN = 0.02, 0.01, 0.004
AGI = "ITEM_MOD_AGILITY_SHORT"
DPS = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT"


class AddonTest(unittest.TestCase):
    def boot(self, questie=False, **world):
        """Start a client, set who the player is, add the test items, load the addon."""
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(CLIENT)
        self.w = self.lua.globals().world
        for key, value in world.items():
            self.w[key] = value
        if questie:
            self.lua.execute(QUESTIE)
        # A client whose bank is tabs, each a bag it names.
        if world.get("bankBag", -1) != -1:
            self.lua.execute("Enum.BagIndex = { Backpack = 0, CharacterBankTab_1 = world.bankBag }")
        # An addon such as Bagnon draws the bags in frames of its own, and the client's are not there.
        if world.get("bagless"):
            self.lua.execute("ContainerFrameContainer, ContainerFrameCombinedBags, ContainerFrame1 = nil, nil, nil")
        # A client that says which items it holds, by which gear is read in the background.
        if world.get("background"):
            self.lua.execute("C_Item.IsItemDataCachedByID = function(id) return world.loaded[id] or false end")
        # 2140 Carving Knife is the starting weapon in these tests. The rest
        # are real rows of Data.lua: 5191 Cruel Barb and 10399 Blackened Defias
        # Armor drop from Edwin VanCleef (639); 1275 Deputy Chain Coat is an
        # Alliance quest reward (219).
        self.item(2140, name="Carving Knife", stats={DPS: 5.0, AGI: 1}, **DAGGER)
        self.item(5191, name="Cruel Barb", req=19, stats={DPS: 20.0, AGI: 3},
                  loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.item(10399, name="Blackened Defias Armor", req=17, stats={AGI: 11},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(1275, name="Deputy Chain Coat", req=19, stats={AGI: 4},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 3})
        self.item(99001, name="Plain Shirt", stats={AGI: 2}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99002, name="Big Sword", stats={DPS: 30.0}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 8})
        self.item(99003, name="Buckler", stats={AGI: 50}, loc="INVTYPE_SHIELD", **{"class": 4, "sub": 6})
        self.item(99004, name="Band", stats={AGI: 1}, loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        self.item(99005, name="Better Band", stats={AGI: 3}, loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        self.item(99006, name="Best Band", stats={AGI: 9}, loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        ns = self.lua.table()
        for name in FILES:
            chunk = self.lua.eval("function(src, name) return assert(loadstring(src, name)) end")(
                (ADDON / name).read_text(encoding="utf-8"), "@" + name)
            chunk("BetterGearUpgrades", ns)
        self.ns = ns

    def reload(self, name):
        """Load one of the addon's files again, as when the data it reads at load has changed."""
        chunk = self.lua.eval("function(src, name) return assert(loadstring(src, name)) end")(
            (ADDON / name).read_text(encoding="utf-8"), "@" + name)
        chunk("BetterGearUpgrades", self.ns)

    def item(self, item_id, **definition):
        if "stats" in definition:
            definition["stats"] = self.lua.table_from(definition["stats"])
        for lines in ("effects", "plain"):
            if lines in definition:
                definition[lines] = self.lua.table_from(definition[lines])
        if "set" in definition:
            name, pieces, *bonuses = definition["set"]
            definition["set"] = self.lua.table_from(
                [name, pieces] + [self.lua.table_from(list(bonus)) for bonus in bonuses])
        self.w.item(item_id, self.lua.table_from(definition))

    def equip(self, **slots):
        for slot, item_id in slots.items():
            self.w.equipped[int(slot[1:])] = item_id

    # Item tooltips -----------------------------------------------------

    def test_upgrade_line_shows_percent_gain(self):
        self.boot()
        self.equip(s16=2140)
        # Hunter: a melee weapon is worth only its stats, 1 per agility. Knife 1, Barb 3:
        # 2 points more. A hunter is worth 635 at 60 with nothing on, so 201 at 19, and 1 for the knife.
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade +1.1%")
        # A blank line sets the addon's lines apart from the item's own; with nothing to say, none is added.
        self.assertTrue(self.w.blank)
        self.assertEqual(self.w.hoverItem(2140), "")
        self.assertFalse(self.w.blank)

    def test_downgrade_line_shows_percent_lost_and_the_worn_item_has_no_line(self):
        self.boot()
        self.equip(s16=5191)
        self.assertEqual(self.w.hoverItem(2140), "")  # not the player's: no line for a downgrade
        self.w.bags[2140] = 1
        self.assertEqual(self.w.hoverItem(2140), "Beast Mastery downgrade -1%")  # Knife 1, Barb 3
        self.assertEqual(self.w.hoverItem(5191), "")

    def test_no_downgrade_line_for_an_equal_piece_or_a_trinket_it_cannot_score(self):
        self.boot()
        self.item(99020, name="Odd Charm", stats={}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.item(99021, name="Agile Charm", stats={AGI: 5}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.item(99023, name="Other Shirt", stats={AGI: 2}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s13=99021, s14=99021)
        self.w.bags[99023], self.w.bags[99020] = 1, 1
        self.assertEqual(self.w.hoverItem(99023), "")
        self.assertEqual(self.w.hoverItem(99020), "")

    def test_one_hander_is_compared_with_the_hand_it_loses_least_in(self):
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        self.item(99012, name="Shiv", stats={DPS: 10.0}, **DAGGER)
        self.item(99014, name="Blunt Shiv", stats={DPS: 8.0}, **DAGGER)
        self.equip(s16=5191, s17=99012)
        self.w.bags[99014] = 1
        # A rogue: 2.31 per dps in the off hand, so 8 for 10 there loses 4.62
        # of the 184.75 worn. In the main hand it would lose far more.
        self.assertEqual(self.w.hoverItem(99014), "Combat downgrade -1%\n  In place of Shiv")

    def test_no_gain_is_claimed_for_leaving_the_kind_of_weapon_a_rogue_was_weighed_with(self):
        main = {"loc": "INVTYPE_WEAPONMAINHAND", "class": 2}
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        self.item(99060, name="Long Knife", stats={DPS: 30.0}, sub=15, **main)
        self.item(99061, name="Long Sword", stats={DPS: 30.0}, sub=7, **main)
        self.item(99062, name="Short Sword", stats={DPS: 12.0}, sub=7, **main)
        self.item(99063, name="Short Knife", stats={DPS: 12.0}, sub=15, **main)
        # Combat was weighed with a sword in the main hand, and does less with a dagger than the
        # dagger's stats show: one is never called better than a sword.
        self.equip(s16=99062)
        self.assertEqual(self.w.hoverItem(99060), "")
        self.assertTrue(self.w.hoverItem(99061).startswith("Combat upgrade +"))
        # It may be called worse, and a sword is better than a dagger by at least its stats.
        self.equip(s16=99061)
        self.w.bags[99063] = 1
        self.assertTrue(self.w.hoverItem(99063).startswith("Combat downgrade -"))
        self.equip(s16=99063)
        self.assertTrue(self.w.hoverItem(99061).startswith("Combat upgrade +"))
        self.assertTrue(self.w.hoverItem(99060).startswith("Combat upgrade +"))
        # Subtlety does as well with either.
        self.w.spent = self.lua.table_from([0, 0, 5])
        self.w.fire("TRAIT_CONFIG_UPDATED")
        self.equip(s16=99062)
        self.assertTrue(self.w.hoverItem(99060).startswith("Subtlety upgrade +"))

    def test_nothing_worn_is_an_upgrade_in_points_alone(self):
        self.boot()
        self.assertEqual(self.w.hoverItem(10399), "Beast Mastery upgrade +5.8%")

    def test_percent_is_the_share_of_everything_the_character_is_worth(self):
        self.boot()
        self.item(99030, name="Stout Helm", stats={AGI: 150}, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        self.equip(s1=99030, s16=2140, s5=99001)
        # Worn: 150 + 1 + 2 = 153, and the hunter under it is worth 201 at 19.
        # The armor is 9 more than the shirt, the barb 2 more than the knife;
        # small changes get a decimal.
        self.assertEqual(self.w.hoverItem(10399), "Beast Mastery upgrade +2.6%")
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade +0.6%")
        self.equip(s5=10399)
        self.w.bags[99001] = 1
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99001), "Beast Mastery downgrade -2.6%")

    def test_no_line_for_gear_the_class_cannot_wear(self):
        self.boot()
        self.assertEqual(self.w.hoverItem(1275), "")  # mail on a hunter under 40
        self.assertEqual(self.w.hoverItem(99003), "")  # shield on a hunter

    def test_a_piece_for_a_later_level_says_the_level(self):
        # A level is met by leveling: the piece is judged against what is worn now, of the 205 a
        # hunter is worth at 18 with the knife on. Any other unmet requirement still gets no line.
        self.boot(level=18)
        self.equip(s16=2140)
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade at level 19 +1.1%")
        self.item(99054, name="Officer's Barb", req=19, requires="Requires Knight", stats={DPS: 20.0, AGI: 3},
                  loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.assertEqual(self.w.hoverItem(99054), "")

    def test_comparison_tooltips_stay_untouched(self):
        self.boot()
        self.assertEqual(self.w.hoverItem(10399, self.lua.globals().ShoppingTooltip1), "")

    def test_two_hander_is_compared_with_both_hands(self):
        self.boot(level=60, **{"class": "WARRIOR", "classID": 1})
        self.equip(s16=2140, s17=99003)
        # Arms: 15.08 per dps, 1.71 per agility. Knife 77.11 + Buckler 85.5; Sword 452.4.
        self.assertEqual(self.w.hoverItem(99002), "Arms upgrade +41%")

    def test_rating_stats_are_weighed_per_point(self):
        self.boot(level=60, **{"class": "WARRIOR", "classID": 1})
        self.item(99010, name="Strong Vest", stats={"ITEM_MOD_STRENGTH_SHORT": 10},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99011, name="Keen Vest", stats={"ITEM_MOD_CRIT_RATING_SHORT": 14},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99010)
        # Arms: 10 strength is 20. 14 crit rating (1%) at 2.48 each is 34.72.
        self.assertEqual(self.w.hoverItem(99011), "Arms upgrade +2%")

    def test_weapon_damage_is_worth_less_in_the_off_hand(self):
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        self.item(99012, name="Shiv", stats={DPS: 10.0}, **DAGGER)
        self.item(99013, name="Sharper Shiv", stats={DPS: 12.0}, **DAGGER)
        self.equip(s16=5191, s17=99012)
        # A rogue: 7.85 per dps in the main hand, 2.31 in the off hand. The
        # Shiv is no match for the Barb, so it goes where the old Shiv is.
        self.assertEqual(self.w.hoverItem(99013), "Combat upgrade +1%\n  In place of Shiv")

    def test_ring_is_compared_with_the_weaker_ring(self):
        self.boot()
        self.equip(s11=99004, s12=99005)
        self.assertEqual(self.w.hoverItem(99006), "Beast Mastery upgrade +4.2%\n  In place of Band")
        self.assertEqual(self.w.hoverWorn(12), "")

    def test_another_of_the_weapon_worn_is_compared_for_the_other_hand(self):
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        self.item(99012, name="Shiv", stats={DPS: 10.0}, **DAGGER)
        self.equip(s16=5191, s17=99012)
        self.w.bags[5191] = 1
        # The barb in the bags is another of the one worn: in the off hand it has 10 dps more than
        # the Shiv, at 2.31 a dps, and 3 agility.
        self.assertEqual(self.w.hoverItem(5191), "Combat upgrade +7%\n  In place of Shiv")
        self.assertEqual(self.ns.Compare(self.w.link(5191))[1], 17)
        self.assertTrue(self.w.hoverSlot(17).startswith("In your bags: Cruel Barb|r +7%"), self.w.hoverSlot(17))
        # The barb worn says nothing of itself.
        self.assertEqual(self.w.hoverWorn(16), "")
        self.assertEqual(self.w.hoverWorn(17), "")
        # Nor does another of a piece that is worn only once.
        self.item(99070, name="Lone Blade", unique=True, stats={DPS: 20.0, AGI: 3},
                  loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.equip(s16=99070)
        self.w.bags[5191], self.w.bags[99070] = 0, 1
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99070), "")

    def test_a_better_one_hander_moves_the_main_hand_to_the_off_hand(self):
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        sword = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 7}
        self.item(99071, name="Main Sword", stats={DPS: 50.0}, **sword)
        self.item(99072, name="Old Dagger", stats={DPS: 20.0}, **DAGGER)
        self.item(99073, name="New Sword", stats={DPS: 60.0}, **sword)
        self.equip(s16=99071, s17=99072)
        self.w.bags[99073] = 1
        link = self.w.link(99073)
        # Combat: 9.57 a dps in the main hand, 4.22 in the off hand. In place of the sword worn the
        # new one gains 95.7, and in place of the dagger 168.8. In the main hand with the sword worn
        # moved to the off hand it gains 574.2 + 211 - 478.5 - 84.4, 222.3.
        gain, slot, choice, enchant, moves, stays = self.ns.Compare(link)
        self.assertAlmostEqual(gain, 222.3)
        # Kept in the main hand, the off hand left as it is, it gains what it does in place of the sword.
        self.assertAlmostEqual(stays, 95.7)
        self.assertEqual((slot, choice, moves), (16, True, True))
        self.assertEqual(self.w.hoverItem(99073),
                         "Combat upgrade +21%\n  In place of Main Sword\n  Main Sword to the off hand")
        # Asked for the main hand alone, as the lists ask, it gains as much.
        self.assertAlmostEqual(self.ns.Compare(link, 16)[0], 222.3)
        self.assertTrue(self.w.hoverSlot(16).startswith("In your bags: New Sword|r +21%"), self.w.hoverSlot(16))
        # Without dual wield nothing moves to the off hand.
        self.boot(level=60, **{"class": "WARRIOR", "classID": 1})
        self.item(99071, name="Main Sword", stats={DPS: 50.0}, **sword)
        self.item(99073, name="New Sword", stats={DPS: 60.0}, **sword)
        self.equip(s16=99071, s17=99003)
        self.assertEqual(self.ns.Compare(self.w.link(99073))[4], None)

    def test_two_pieces_beat_a_one_hander_that_moves_the_main_hand(self):
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        sword = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 7}
        twins = ("Twins", 2, (2, "+100 Attack Power."))
        self.item(99071, name="Main Sword", stats={DPS: 50.0}, **sword)
        self.item(99074, name="Right Twin", stats={DPS: 55.0}, set=twins, **sword)
        self.item(99075, name="Left Twin", stats={DPS: 30.0}, set=twins, **sword)
        self.equip(s16=99071)
        self.w.bags[99074] = 1
        self.w.bags[99075] = 1
        # The best single change is the right twin in the main hand with the sword moved to the off
        # hand, 258.85: it fills both hands, so nothing more for the off hand adds to it. The twins
        # together, with their bonus, gain 274.45, and are the thing to do.
        self.w.hoverItem(99074)
        self.assertAlmostEqual(self.ns.Compare(self.w.link(99074), 16)[0], 258.85)
        self.assertAlmostEqual(self.ns.ComparePair(self.w.link(99074), self.w.link(99075)), 274.45)
        self.assertEqual(self.w.hoverSlot(16).split("|r")[0], "Next upgrade: Right Twin + Left Twin")

    def test_two_weapons_worn_the_wrong_way_round_are_told_to_change_hands(self):
        self.boot(level=60, **{"class": "ROGUE", "classID": 4})
        sword = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 7}
        self.item(99071, name="Main Sword", stats={DPS: 50.0}, **sword)
        self.item(99076, name="Weak Sword", stats={DPS: 30.0}, **sword)
        self.equip(s16=99076, s17=99071)
        # Combat: 9.57 a dps in the main hand, 4.22 in the off hand. As worn the two are 287.1 and
        # 211; changed over, 478.5 and 126.6: 107 more, and no new piece to find.
        self.assertAlmostEqual(self.ns.SwapHands()[0], 107)
        self.assertEqual(self.w.hoverSlot(16), "In your off hand: Main Sword|r +11%")
        self.assertEqual(self.w.hoverSlot(17), "")
        # Another of the better sword, one in each hand, is 191.4 more than what is worn: it gains only
        # the 84.4 past what changing hands does.
        self.w.bags[99071] = 1
        self.assertAlmostEqual(self.ns.Compare(self.w.link(99071))[0], 84.4)
        self.assertEqual(self.w.hoverItem(99071), "Combat upgrade +9%\n  In place of Weak Sword")
        # Worn the right way round there is nothing to change.
        self.equip(s16=99071, s17=99076)
        self.w.bags[99071] = 0
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertIsNone(self.ns.SwapHands())

    def test_a_two_hander_loses_the_enchants_of_both_hands(self):
        self.boot(level=60, **{"class": "WARRIOR", "classID": 1})
        sword = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 7}
        self.item(99071, name="Main Sword", stats={DPS: 20.0}, **sword)
        self.item(99062, name="Great Sword", stats={DPS: 90.0}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 8})
        self.ns.enchants[99999] = self.lua.table_from({"ITEM_MOD_STRENGTH_SHORT": 10})
        self.equip(s16=99071, s17=99003)
        self.w.enchanted[17] = 99999
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        # The shield comes off with the sword, and the 10 strength on it with it.
        self.assertEqual(self.w.hoverItem(99062).split("\n")[1], "  Enchant lost -2%")

    def test_a_second_spec_wears_a_piece_worn_only_once_only_once(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        ring = {"loc": "INVTYPE_FINGER", "class": 4, "sub": 0}
        self.item(99080, name="Lone Ring", unique=True, stats={"ITEM_MOD_STAMINA_SHORT": 10}, **ring)
        self.item(99081, name="Thin Ring", stats={"ITEM_MOD_STAMINA_SHORT": 2}, **ring)
        self.item(99082, name="Fair Ring", stats={"ITEM_MOD_STAMINA_SHORT": 6}, **ring)
        self.equip(s11=99080, s12=99081)
        self.w.bank[1] = 99080
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        self.w.choose(self.w.grouping, "Also show for > Protection")
        # Another Lone Ring is in the bank, but a tank can wear only the one: the other ring is the
        # thin one, which the fair ring betters by 4 stamina.
        self.assertEqual(self.w.hoverItem(99082).split("\n")[-1], "Protection upgrade +6.3%")

    def test_a_second_spec_is_weighed_by_the_hands_it_would_hold(self):
        self.fury_weapons()
        self.w.spent = self.lua.table_from([5, 0, 0])
        self.item(99055, name="Quick Band", stats={"ITEM_MOD_HASTE_RATING_SHORT": 100},
                  loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        self.equip(s16=99063)
        self.w.bags[99060] = 1
        self.w.bags[99061] = 1
        self.w.choose(self.w.grouping, "Also show for > Fury")
        # Arms wears a two-hander, but the best Fury holds is the two swords in the bags: haste is
        # weighed for Fury with two weapons, 1.17 a point, not by the two-hander Arms has on, 2.15.
        self.assertEqual(self.w.hoverItem(99055), "Arms upgrade +18%\nFury upgrade +12%")

    def test_another_of_a_ring_worn_is_compared_for_the_other_ring(self):
        self.boot()
        self.equip(s11=99005, s12=99004)
        self.w.bags[99005] = 1
        # Better Band 3 agility, Band 1: 2 more.
        self.assertEqual(self.w.hoverItem(99005), "Beast Mastery upgrade +1%\n  In place of Band")
        self.assertEqual(self.w.hoverWorn(11), "")

    def test_one_hander_fills_an_empty_off_hand_when_dual_wielding(self):
        self.boot(**{"class": "ROGUE", "classID": 4})
        self.equip(s16=5191)
        self.assertEqual(self.w.hoverItem(2140), "Combat upgrade +4.8%")

    def test_talents_pick_the_weights(self):
        self.boot(**{"class": "PRIEST", "classID": 5})
        self.item(99007, name="Healing Robe", stats={"ITEM_MOD_SPELL_HEALING_DONE_SHORT": 10},
                  loc="INVTYPE_ROBE", **{"class": 4, "sub": 1})
        self.assertEqual(self.w.hoverItem(99007), "")  # no points: Shadow
        self.w.spent = self.lua.table_from([5, 0, 0])
        self.w.fire("TRAIT_CONFIG_UPDATED")
        # With nothing on, a Discipline priest at 19 is worth about 220 (230 at 20), so 10 healing is 4.5%.
        self.assertEqual(self.w.hoverItem(99007), "Discipline upgrade +4.5%")

    def test_no_line_against_a_worn_trinket_it_cannot_score(self):
        self.boot()
        self.item(99020, name="Odd Charm", stats={}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.item(99021, name="Agile Charm", stats={AGI: 5}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.equip(s13=99020, s14=99020)
        self.assertEqual(self.w.hoverItem(99021), "")
        self.w.equipped[14] = None  # an empty trinket slot is still an upgrade
        self.assertEqual(self.w.hoverItem(99021), "Beast Mastery upgrade +2.7%")

    def test_no_downgrade_line_where_a_worn_trinket_cannot_be_judged(self):
        self.boot()
        trinket = {"loc": "INVTYPE_TRINKET", "class": 4, "sub": 0}
        self.item(99024, name="Flaring Charm", stats={}, plain=["Chance on hit: Blasts a target for 40 Fire damage."], **trinket)
        self.item(99025, name="Keen Charm", stats={AGI: 40}, **trinket)
        self.item(99026, name="Dull Charm", stats={AGI: 30}, **trinket)
        self.equip(s13=99024, s14=99025)
        self.w.bags[99026] = 1
        # Worse than the one trinket, and nothing can be said against the other: no line at all.
        self.assertEqual(self.w.hoverItem(99026), "")

    def test_no_line_for_an_item_with_an_unmet_requirement(self):
        self.boot()
        self.item(99022, name="Sergeant's Vest", stats={AGI: 30}, requires="Requires Sergeant",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.assertEqual(self.w.hoverItem(99022), "")

    def test_no_downgrade_line_for_a_piece_that_matches_one_of_the_two_worn(self):
        self.boot()
        self.item(99040, name="Plain Band", stats={AGI: 1}, loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        self.item(99020, name="Odd Charm", stats={}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.item(99021, name="Agile Charm", stats={AGI: 5}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.item(99024, name="Nimble Charm", stats={AGI: 9}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.equip(s11=99004, s12=99006, s13=99020, s14=99024)  # rings worth 1 and 9
        self.w.bags[99040], self.w.bags[99021] = 1, 1
        self.assertEqual(self.w.hoverItem(99040), "")  # as good as the weaker ring
        # Worse than one trinket, and the other cannot be scored: nothing can be claimed.
        self.assertEqual(self.w.hoverItem(99021), "")

    def test_a_kind_of_weapon_yet_to_be_trained_says_what_it_will_gain(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.item(99041, name="Halberd", stats={DPS: 40.0}, untrained="Polearm",
                  loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 6})
        self.item(99043, name="Blunt Halberd", stats={DPS: 10.0}, untrained="Polearm",
                  loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 6})
        self.equip(s16=99002)  # a two-hander of 30 dps
        # A warrior can learn polearms: the line says what the halberd gains once they have.
        self.assertEqual(self.w.hoverItem(99041), "Arms upgrade once Polearm is trained +27%")
        # One not worth learning them for says nothing, held or not.
        self.w.bags[99043] = 1
        self.assertEqual(self.w.hoverItem(99043), "")
        # It is not yet a piece to put on: no arrow in the bags, and nothing on a merchant's button.
        self.w.bags[99041] = 1
        self.assertEqual(self.w.openBags(), "")
        self.assertEqual(self.w.merchant(self.lua.table_from([99041])), "")
        # A requirement of another kind is not one a trainer meets.
        self.item(99044, name="Sergeant's Halberd", stats={DPS: 40.0}, untrained="Polearm", requires="Requires Sergeant",
                  loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 6})
        self.assertEqual(self.w.hoverItem(99044), "")

    def test_off_hand_weapon_needs_dual_wield(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.item(99042, name="Parrying Dagger", stats={AGI: 30}, loc="INVTYPE_WEAPONOFFHAND", **DAGGER_TYPE)
        self.equip(s16=5191)  # Arms has no use for damage in the off hand, but agility counts
        self.assertEqual(self.w.hoverItem(99042), "")
        self.w.dualWield = True
        self.assertTrue(self.w.hoverItem(99042).startswith("Arms upgrade +"))

    def test_other_talent_set_picks_the_weights(self):
        self.boot(**{"class": "PRIEST", "classID": 5})
        self.item(99007, name="Healing Robe", stats={"ITEM_MOD_SPELL_HEALING_DONE_SHORT": 10},
                  loc="INVTYPE_ROBE", **{"class": 4, "sub": 1})
        self.assertEqual(self.w.hoverItem(99007), "")
        self.w.spent = self.lua.table_from([0, 5, 0])
        self.w.fire("ACTIVE_TALENT_GROUP_CHANGED")
        # A Holy priest is worth 665 at 60 with nothing on, and a caster at 19 0.183 of that: 122.
        self.assertEqual(self.w.hoverItem(99007), "Holy upgrade +5.9%")

    def test_the_player_can_choose_the_spec_to_score_as(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        # No talents: Arms, to which 10 stamina is 6 attack power of the 138 an Arms warrior is worth at 19.
        self.assertEqual(self.w.hoverItem(99050), "Arms upgrade +6%")
        self.assertEqual(self.w.choose(self.w.grouping, "Score as > Protection"), "[Auto (Arms)], Arms, Fury, Protection")
        self.assertEqual(self.w.hoverItem(99050), "Protection upgrade +19%")
        self.assertEqual(self.lua.globals().BetterGearUpgradesPanel.TitleText.text, "Upgrades: Protection")
        # The choice outlasts a change of talents, and is kept for the next session.
        self.w.spent = self.lua.table_from([0, 5, 0])
        self.w.fire("TRAIT_CONFIG_UPDATED")
        self.assertEqual(self.w.hoverItem(99050), "Protection upgrade +19%")
        self.assertEqual(self.lua.globals().BetterGearUpgradesDB.spec, 3)
        # Back to what the talents say, which is Fury now.
        self.assertEqual(self.w.choose(self.w.grouping, "Score as > Auto (Fury)"), "Auto (Fury), Arms, Fury, [Protection]")
        self.assertEqual(self.lua.globals().BetterGearUpgradesPanel.TitleText.text, "Upgrades: Fury")

    def test_the_spec_does_not_turn_on_a_point_or_two(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})

        def spec(*spent):
            self.w.spent = self.lua.table_from(list(spent))
            self.w.fire("TRAIT_CONFIG_UPDATED")
            return self.ns.ScoredAs()

        self.assertEqual(spec(5, 0, 0), "Arms")
        # Level with Arms, and then a point or two past it: still the Arms the numbers were for.
        self.assertEqual(spec(5, 5, 0), "Arms")
        self.assertEqual(spec(5, 7, 0), "Arms")
        # Three past it is another spec.
        self.assertEqual(spec(5, 8, 0), "Fury")
        self.assertEqual(spec(7, 8, 0), "Fury")
        self.assertEqual(spec(8, 8, 0), "Fury")
        self.assertEqual(self.lua.globals().BetterGearUpgradesDB.lead, 2)
        # Talents unlearned: the tree no point is in is not kept to.
        self.assertEqual(spec(1, 0, 0), "Arms")
        # With nothing to keep to, two trees level are the class's usual one: a paladin's is Retribution.
        self.boot(**{"class": "PALADIN", "classID": 2})
        self.assertEqual(spec(5, 0, 5), "Retribution")

    def test_rough_weights_name_less_and_write_percents_whole(self):
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        # Arms' weights at 20 were found to lie 0.87% of the character from the simulator, over real
        # changes of gear: nothing under twice that is named, and no decimal is written.
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.assertAlmostEqual(self.ns.WeightsFor("WARRIOR", 1, None, 19).MISS, 0.87)
        self.item(99056, name="Thin Vest", stats={"ITEM_MOD_STAMINA_SHORT": 2}, **vest)
        self.item(99057, name="Fair Vest", stats={"ITEM_MOD_STAMINA_SHORT": 4}, **vest)
        self.assertEqual(self.w.hoverItem(99056), "")  # 1.2 attack power of 138, 0.9%
        self.assertEqual(self.w.hoverItem(99057), "Arms upgrade +3%")
        # Fury's lie within a tenth of a percent: the same vest is named.
        self.w.spent = self.lua.table_from([0, 5, 0])
        self.w.fire("TRAIT_CONFIG_UPDATED")
        self.assertEqual(self.ns.WeightsFor("WARRIOR", 2, None, 19).MISS, 0)
        self.assertTrue(self.w.hoverItem(99056).startswith("Fury upgrade +"))

    def test_fury_is_weighed_by_what_is_in_the_main_hand(self):
        self.boot(level=60, **{"class": "WARRIOR", "classID": 1})
        self.w.spent = self.lua.table_from([0, 5, 0])
        self.item(99055, name="Quick Band", stats={"ITEM_MOD_HASTE_RATING_SHORT": 100},
                  loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        # With a two-hander, haste is worth 2.15 a point: 215, of the sword's 358.8 and the 134.6
        # the build is worth at 19.
        self.equip(s16=99002)
        self.assertEqual(self.w.hoverItem(99055), "Fury upgrade +29%")
        # With a one-hander it is the build with two weapons, to which haste is worth 1.17: 117,
        # of the knife's 39.5 and that build's 196.3.
        self.equip(s16=2140)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99055), "Fury upgrade +20%")

    def fury_weapons(self):
        self.boot(level=60, dualWield=True, **{"class": "WARRIOR", "classID": 1})
        self.w.spent = self.lua.table_from([0, 5, 0])
        sword = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 7}
        self.item(99060, name="Left Sword", stats={DPS: 40.0}, **sword)
        self.item(99061, name="Right Sword", stats={DPS: 40.0}, **sword)
        self.item(99062, name="Great Sword", stats={DPS: 60.0}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 8})
        self.item(99063, name="Small Sword", stats={DPS: 30.0}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 8})
        self.item(99064, name="Fair Sword", stats={DPS: 28.0}, **sword)

    def test_a_fury_dual_wielder_judges_a_two_hander_as_the_build_it_makes(self):
        self.fury_weapons()
        self.equip(s16=99060, s17=99061)
        # Two weapons: 7.76 a dps in the main hand and 4.42 in the off, 487.2, and 580 the build is
        # worth with nothing on, 1067.2. With the two-hander it is the other build: 12.26 a dps, 735.6,
        # and 375 with nothing on, 1110.6. That is 4.1% more, where by the weights of two weapons the
        # two-hander would be 21.6 less.
        self.assertEqual(self.w.hoverItem(99062), "Fury upgrade +4.1%")
        self.assertEqual(self.ns.GainText(self.ns.Compare(self.w.link(99062))[0]), "+4.1%")
        # In the bags, the slot says so too.
        self.w.bags[99062] = 1
        self.w.fire("BAG_UPDATE_DELAYED")
        self.assertTrue(self.w.hoverSlot(16).startswith("In your bags: Great Sword|r +4.1%"), self.w.hoverSlot(16))

    def test_a_fury_two_hander_wielder_judges_one_handers_as_the_build_they_make(self):
        self.fury_weapons()
        self.equip(s16=99063)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        # The two-hander: 12.26 a dps, 367.8, and 375, 742.8. A one-hander of 28 dps is less by those
        # weights, but with two weapons it is 7.76 a dps, 217.3, and 580 with nothing on, 797.3: 7.3% more.
        self.assertEqual(self.w.hoverItem(99064), "Fury upgrade +7.3%\n  In place of Small Sword")
        # With a sword of 40 dps in the off hand as well, 176.8 more: 974.1, 31% more.
        self.assertEqual(self.ns.GainText(self.ns.ComparePair(self.w.link(99064), self.w.link(99060))), "+31%")

    def test_a_tank_is_worth_what_their_health_says(self):
        # Half a tank's worth is how long they last: 10 stamina is 150 health, a quarter more than
        # 600, so an eighth more worth. Whatever the level and whatever is worn.
        self.boot(health=600, **{"class": "WARRIOR", "classID": 1})
        self.w.spent = self.lua.table_from([0, 0, 5])
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.assertEqual(self.w.hoverItem(99050), "Protection upgrade +13%")
        # A damage spec's worth is not its health.
        self.w.spent = self.lua.table_from([5, 0, 0])
        self.w.fire("TRAIT_CONFIG_UPDATED")
        self.assertEqual(self.w.hoverItem(99050), "Arms upgrade +6%")

    def test_a_tanks_percent_is_the_same_with_a_stamina_buff_as_without(self):
        self.boot(level=60, health=5000, **{"class": "WARRIOR", "classID": 1})
        self.w.spent = self.lua.table_from([0, 0, 5])
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 30}, **vest)
        self.item(99051, name="Stouter Vest", stats={"ITEM_MOD_STAMINA_SHORT": 40}, **vest)
        self.equip(s5=99050)
        # The client's stamina: the character's own, all of it, and what gear and buffs add, as one.
        self.lua.execute("""
            UnitStat = function(_, index) assert(index == 3) return 100, 100 + world.plus, world.plus, 0 end
            UnitHPPerStamina = function() return 10 end
        """)
        # Unbuffed, the 30 stamina added is the vest's. 10 stamina more is 10 points, of 5000 health
        # over 7.5 a point, 666.7: 1.5%.
        self.w.plus = 30
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +1.5%")
        # Power Word: Fortitude, 80 stamina, is 800 health: 5800 would be 773.3, and 1.3%. The buff
        # is the stamina past the vest's, and its health is not counted.
        self.w.health, self.w.plus = 5800, 110
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +1.5%")

    def test_a_druid_hears_of_a_polearm(self):
        self.boot(level=60, **{"class": "DRUID", "classID": 11})
        self.w.spent = self.lua.table_from([0, 31, 0])
        self.item(99500, name="Old Staff", stats={DPS: 30.0}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 10})
        self.item(99501, name="Glaive", stats={DPS: 60.0, AGI: 40}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 6})
        self.equip(s16=99500)
        self.assertRegex(self.w.hoverItem(99501), r"^Feral upgrade \+")

    def test_another_of_a_ring_worn_is_an_upgrade_for_the_second_spec_too(self):
        self.boot()
        self.w.spent = self.lua.table_from([10, 0, 0])
        self.ns.DB().second = 3
        self.item(99510, name="Fine Ring", stats={AGI: 40}, loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        self.equip(s11=99510, s12=99004)
        self.assertIn("Survival upgrade +", self.w.hoverItem(99510))
        self.assertIn("Survival +", self.w.roll(99510))
        # The one worn says nothing of itself.
        self.assertEqual(self.w.hoverWorn(11), "")
        # One in the bags is the best held, not another of it.
        self.equip(s11=99005)
        self.w.bags[99510] = 1
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertIn("Survival: best you hold", self.w.hoverItem(99510))
        # One of a kind cannot be worn twice.
        self.w.bags[99510] = None
        self.item(99511, name="Lone Ring", stats={AGI: 40}, loc="INVTYPE_FINGER", unique=True, **{"class": 4, "sub": 0})
        self.equip(s11=99511)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99511), "")

    def test_a_quest_done_while_its_rewards_are_listed_again_is_not_offered(self):
        self.boot(stuckClock=True)
        # A clock that moves only when it is looked at, and not while it is stuck.
        self.lua.execute("""world.clock = 0; GetTimePreciseSec = function()
            world.clock = world.clock + (world.stuckClock and 0 or 0.005) return world.clock end""")
        self.reload("Upgrades.lua")
        ids = range(98000, 98070)
        for i in ids:
            self.item(i, name=f"Chest {i}", stats={AGI: i - 97990}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.ns["items"] = self.lua.table_from({19: ";".join(f"{i}:Q219" for i in ids)})
        self.ns.ResetCandidates()
        self.equip(s5=99001)
        self.assertEqual(len(self.ns.SlotUpgrades(5)[0]), 70)
        # A kill has the list made again, and the frame's time runs out part way.
        self.w.fire("UPDATE_FACTION")
        self.w.stuckClock, self.w.now = False, 1
        self.assertTrue(self.ns.SlotUpgrades(5)[1])
        self.w.completed[219] = True
        self.w.fire("QUEST_LOG_UPDATE")
        self.w.stuckClock, self.w.now = True, 2
        upgrades, loading, _ = self.ns.SlotUpgrades(5)
        self.assertFalse(loading)
        self.assertEqual(len(upgrades), 0)

    def test_a_druid_can_be_scored_as_a_bear(self):
        # Talents do not tell a bear from a cat: the tree is scored as a cat until the player says.
        self.boot(**{"class": "DRUID", "classID": 11})
        self.item(99060, name="Heavy Club", stats={DPS: 20.0}, loc="INVTYPE_WEAPON", **{"class": 2, "sub": 4})
        self.equip(s16=2140)
        self.assertEqual(self.w.choose(self.w.grouping, "Score as > Feral (Bear)"),
                         "[Auto (Feral)], Balance, Feral, Restoration, Feral (Bear)")
        self.assertEqual(self.lua.globals().BetterGearUpgradesPanel.TitleText.text, "Upgrades: Feral (Bear)")
        # A bear's paws strike as hard as the weapon held: a club of more damage is an upgrade
        # over the knife, with nothing else on it. 15 more weapon DPS at 2.2 is 33, less the
        # knife's point of agility, of the 72 a bear is worth at 19 with the knife.
        self.assertEqual(self.w.hoverItem(99060), "Feral (Bear) upgrade +40%")

    def test_a_second_spec_is_scored_against_the_best_held_for_it(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10}, **vest)
        self.item(99051, name="Stouter Vest", stats={"ITEM_MOD_STAMINA_SHORT": 14}, **vest)
        self.item(99052, name="Strong Vest", stats={"ITEM_MOD_STRENGTH_SHORT": 20}, **vest)
        self.item(99054, name="Thin Vest", stats={"ITEM_MOD_STAMINA_SHORT": 4}, **vest)
        self.w.bags[99054] = 1  # carried, and worse than the others for either spec
        self.equip(s5=99052)
        # Arms: 14 stamina is worth less than the 20 strength worn, and there is no second spec to say more.
        self.assertEqual(self.w.hoverItem(99051), "")
        self.assertEqual(self.w.choose(self.w.grouping, "Also show for > Protection"), "[None], Arms, Fury, Protection")
        # To a tank the vest worn is worth 6.8 stamina, 20 strength at 0.34: 7.2 more, of the 46.4 a
        # tank is worth at 19 with it on.
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +14%")
        # The vest worn is the best a tank holds, and a hybrid's worn gear so often is that
        # saying so of it would be noise.
        self.assertEqual(self.w.hoverItem(99052), "")
        # A better vest for a tank is in the bank, seen when the bank was last open: that is what
        # the tank would wear, and the piece is 4 better than it, of 49.6.
        self.w.bank[1] = 99050
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +6.5%")
        # The banked vest is the one compared with, and says so. The vest worn is held too, and
        # 3.2 worse than it for a tank, of 49.6: gear held says where it stands for the second spec
        # whatever it is.
        self.assertEqual(self.w.hoverItem(99050), "Protection: best you hold")
        self.assertEqual(self.w.hoverItem(99052), "Protection downgrade -6.2%")
        self.assertEqual(self.w.hoverItem(99054), "Arms downgrade -27%\nProtection downgrade -9.8%")
        # A piece that is an upgrade for both says so for the spec played first.
        self.item(99053, name="Stout and Strong Vest", **vest,
                  stats={"ITEM_MOD_STRENGTH_SHORT": 30, "ITEM_MOD_STAMINA_SHORT": 10})
        self.assertEqual(self.w.hoverItem(99053).split("\n"),
                         ["Arms upgrade +19%", "Protection upgrade +15%"])
        self.w.choose(self.w.grouping, "Also show for > Arms")
        self.assertEqual(self.w.hoverItem(99051), "")

    def test_a_second_spec_counts_a_held_piece_of_a_higher_item_level(self):
        # The banked vest is of item level 25, above the player's 19, but anyone can wear it: it is
        # still what the tank would wear.
        self.boot(**{"class": "WARRIOR", "classID": 1})
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10}, ilvl=25, **vest)
        self.item(99051, name="Stouter Vest", stats={"ITEM_MOD_STAMINA_SHORT": 14}, **vest)
        self.item(99052, name="Strong Vest", stats={"ITEM_MOD_STRENGTH_SHORT": 20}, **vest)
        self.equip(s5=99052)
        self.w.choose(self.w.grouping, "Also show for > Protection")
        self.w.bank[1] = 99050
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +6.5%")
        self.assertEqual(self.w.hoverItem(99050), "Protection: best you hold")

    def test_a_second_spec_is_answered_again_once_a_held_piece_loads(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10}, **vest)
        self.item(99051, name="Stouter Vest", stats={"ITEM_MOD_STAMINA_SHORT": 14}, **vest)
        self.item(99052, name="Strong Vest", stats={"ITEM_MOD_STRENGTH_SHORT": 20}, **vest)
        self.equip(s5=99052)
        self.w.choose(self.w.grouping, "Also show for > Protection")
        self.w.bank[1] = 99050
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        # The banked vest has not loaded since login: the tank is weighed by the vest worn.
        self.w.loaded[99050] = False
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +14%")
        # Once it has, it is the one the tank would wear.
        self.w.loaded[99050] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 99050, True)
        self.assertEqual(self.w.hoverItem(99051), "Protection upgrade +6.5%")

    def test_worn_piece_still_loading_is_not_taken_for_nothing(self):
        self.boot()
        self.equip(s16=2140)
        self.w.loaded[2140] = False
        self.assertEqual(self.w.hoverItem(5191), "")  # not "Upgrade" over a knife that scores nothing yet
        self.w.loaded[2140] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 2140, True)
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade +1.1%")

    def test_points_are_counted_in_a_stat_the_player_knows(self):
        # Feral is counted in attack power: a point of agility is worth more than one of it.
        self.boot(**{"class": "DRUID", "classID": 11})
        self.assertEqual(self.w.hoverItem(99001), "Feral upgrade +1.8%")
        self.assertEqual(self.w.hoverItem(10399), "Feral upgrade +10%")
        # Protection is counted in stamina: 10 stamina is 10, of the 39.6 the warrior is worth at 19
        # where the client does not say what their health is.
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.w.spent = self.lua.table_from([0, 0, 5])
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.assertEqual(self.w.hoverItem(99050), "Protection upgrade +19%")

    def test_no_line_for_a_difference_too_small_to_matter(self):
        self.boot()
        self.item(99030, name="Stout Helm", stats={AGI: 400}, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        self.item(99051, name="Shirt, Mended", stats={AGI: 3}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s1=99030, s5=99001)  # 402 worn, 617 with the hunter: half a percent of that is 3.1
        self.w.bags[99001] = 1
        self.assertEqual(self.w.hoverItem(99051), "")  # one better
        self.assertEqual(self.w.hoverItem(10399), "Beast Mastery upgrade +1.5%")
        self.equip(s5=99051)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99001), "")  # one worse

    # Effects and set bonuses ---------------------------------------------

    def test_an_effect_worth_a_stat_is_counted_once(self):
        self.boot(level=60)
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        # Hunter: 1 per agility, 1.29 per point of hit rating, and 1% to hit is 10 of those.
        self.item(99200, name="Marksman's Vest", stats={AGI: 10}, effects=["Improves your chance to hit by 1%."], **vest)
        self.assertEqual(self.w.hoverItem(99200), "Beast Mastery upgrade +3.4%")
        # Where the client lists the stat as well, the effect is that stat said again.
        self.item(99201, name="Listed Vest", stats={AGI: 10, "ITEM_MOD_HIT_RATING_SHORT": 10},
                  effects=["Improves your chance to hit by 1%."], **vest)
        self.assertEqual(self.w.hoverItem(99201), "Beast Mastery upgrade +3.4%")
        # An effect that does nothing in a fight counts for nothing, and hides nothing.
        self.item(99202, name="Angler's Vest", stats={AGI: 10}, effects=["Increased Fishing +5."], **vest)
        self.assertEqual(self.w.hoverItem(99202), "Beast Mastery upgrade +1.5%")
        # Nor does a stat with a condition, though it begins as one that counts.
        self.item(99203, name="Slayer's Vest", stats={AGI: 10}, effects=["+30 Attack Power against Undead."], **vest)
        self.assertEqual(self.w.hoverItem(99203), "Beast Mastery upgrade +1.5%")
        # A sentence after it does not change what it is: 30 attack power at 0.36.
        self.item(99204, name="Forester's Vest", stats={AGI: 10},
                  effects=["+30 Attack Power. This effect is tripled in forest and grassland areas."], **vest)
        self.assertEqual(self.w.hoverItem(99204), "Beast Mastery upgrade +3.2%")

    def test_a_piece_worth_an_effect_that_is_no_stat_is_not_judged(self):
        self.boot()
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        sword = {"loc": "INVTYPE_WEAPON", "class": 2, "sub": 7}
        self.equip(s5=99001, s16=2140)
        # An effect of no known wording, a chance on hit, and something to use: what each is worth is
        # not in its stats, and by its stats alone the piece would be called an upgrade or not, wrongly.
        self.item(99210, name="Odd Vest", stats={AGI: 10}, effects=["Your pet grows larger."], **vest)
        self.item(99211, name="Flaming Sword", stats={DPS: 6.0}, plain=["Chance on hit: Blasts a target for 40 Fire damage."], **sword)
        self.item(99212, name="Wound-up Vest", stats={AGI: 10}, plain=["Use: Increases your attack speed for 20 sec."], **vest)
        for item_id in (99210, 99211, 99212):
            self.assertEqual(self.w.hoverItem(item_id), "", item_id)
            self.assertIsNone(self.ns.Compare(self.w.link(item_id), None, None, True))
        self.assertEqual(self.w.merchant(self.lua.table_from([99210, 10399])), " | +4.7%")
        # Nor is anything claimed over such a piece when it is the one worn.
        self.equip(s5=99210, s16=99211)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(10399), "")
        self.assertEqual(self.w.hoverItem(5191), "")
        self.assertEqual(self.w.hoverSlot(5), "")
        # The other slots are judged as ever.
        self.assertEqual(self.w.hoverItem(99006), "Beast Mastery upgrade +4.5%")

    def test_an_effect_the_simulator_measured_is_counted_and_the_piece_judged(self):
        self.boot()
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.equip(s5=99001, s16=2140)
        self.item(99212, name="Wound-up Vest", stats={AGI: 10}, plain=["Use: Increases your attack speed for 20 sec."], **vest)
        self.item(99213, name="Plain Vest", stats={AGI: 10}, **vest)
        # The weights have what the effect of some pieces was measured to be worth to the spec, in
        # points of its own stat: here 10 agility, as much again as the vest's stats.
        self.ns.WeightsFor("HUNTER", 1, None, 19).EFFECTS[99212] = 10
        plain = self.ns.Compare(self.w.link(99213))[0]
        self.assertAlmostEqual(self.ns.Compare(self.w.link(99212))[0], plain + 10)
        self.assertTrue(self.w.hoverItem(99212).startswith("Beast Mastery upgrade +"))
        # And what is worn in its place is compared with all of it.
        self.equip(s5=99212, s16=2140)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99213), "")
        self.assertLess(self.ns.Compare(self.w.link(10399), None, None, True)[0], 0)
        # The data has such pieces, and only ones the addon offers: a hunter's are in its weights.
        self.assertGreater(len(list(self.ns.WeightsFor("HUNTER", 1).EFFECTS.keys())), 0)

    def verdicts(self):
        """Each change of gear the simulator was asked about, as (level, build, the share of the
        character the addon's weights make it, the share the simulator found, the least share the
        addon names for the spec at the level, whether no weights could say what the simulator found).
        See pipeline/level_weights.py's verdicts.

        A change of weapon is such, its speed and kind unscored; so is a change that only takes stats
        away yet the simulator finds a gain, the rotation playing otherwise with less: Retribution's
        seals are twisted by the mana there is, and at 40 ten intellect fewer plays one percent better."""
        import json
        import sys
        sys.path.insert(0, str(ADDON / "pipeline"))
        import measure_worth
        class_ids = {"WARRIOR": 1, "PALADIN": 2, "HUNTER": 3, "ROGUE": 4, "PRIEST": 5, "SHAMAN": 7, "MAGE": 8,
                     "WARLOCK": 9, "DRUID": 11}

        def score(carried, weights):
            stats, weapons = ({int(key): value for key, value in part.items()} for part in carried[:2])
            return measure_worth.gear_score(stats, weapons, weights)

        def lost_only(stats, worn):
            return all(stats.get(stat, 0) <= worn.get(stat, 0) for stat in {*stats, *worn})

        out = []
        for level, builds in json.loads((ADDON / "tests" / "fixtures" / "verdicts.json").read_text(encoding="utf-8")).items():
            for build, found in builds.items():
                cls, tree, variant = found["spec"]
                # The addon keeps only the weights of the class played.
                self.boot(**{"class": cls, "classID": class_ids[cls]})
                weights = self.ns.WeightsFor(cls, tree, variant, int(level))
                worn = score(found["worn"], weights)
                # A tank's worth is told by their health, which the simulator's stands for here.
                whole = found["worth"] if weights.LIFE else worn + (weights.NONE or weights.BASE)
                least = max(0.005, 2 * weights.MISS / 100)
                out += [(int(level), build, (score(swap, weights) - worn) / whole, swap[2], least,
                         swap[1] != found["worn"][1] or swap[2] > 0 and lost_only(swap[0], found["worn"][0]))
                        for swap in found["swaps"]]
        return out

    def test_what_is_said_of_a_change_of_gear_is_what_the_simulator_finds(self):
        verdicts = self.verdicts()
        self.assertGreater(len(verdicts), 4000)
        named = [one for one in verdicts if abs(one[2]) >= one[4]]
        self.assertGreater(len(named), len(verdicts) / 3)
        # Of the changes the addon would call an upgrade or a downgrade, those the simulator finds
        # to go the other way: few, and none by much but a weapon, whose speed and kind the addon
        # does not score, and one that only loses stats.
        wrong = [one for one in named if one[2] * one[3] < 0]
        self.assertLess(len(wrong), len(named) * WRONG_SHARE, wrong)
        self.assertEqual([one for one in wrong if abs(one[3]) >= WRONG_BY and not one[5]], [])
        # And the size it gives a change is near the size it has: on average within MISS_MEAN
        # of the character.
        self.assertLess(sum(abs(one[2] - one[3]) for one in verdicts) / len(verdicts), MISS_MEAN)

    def test_an_enchant_on_what_is_worn_counts_and_is_lost_with_it(self):
        self.boot()
        # The data has what the game's enchants add. One made up here adds 10 agility.
        self.assertGreater(len(list(self.ns.enchants.keys())), 100)
        self.item(99250, name="Fine Vest", stats={AGI: 20}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.ns.enchants[99999] = self.lua.table_from({AGI: 10})
        self.equip(s5=99001)  # a shirt worth 2
        self.assertEqual(self.w.hoverItem(99250), "Beast Mastery upgrade +9.5%")
        self.w.enchanted[5] = 99999  # with 10 agility on it, it is worth 12
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99250).split("\n"),
                         ["Beast Mastery upgrade +4%", "  Enchant lost -5%"])

    def test_a_tree_with_unlike_builds_is_weighed_by_the_build(self):
        robe = {"loc": "INVTYPE_ROBE", "class": 4, "sub": 1}
        haste, fire = {"ITEM_MOD_HASTE_RATING_SHORT": 100}, ["Increases damage done by Fire spells and effects by up to 100."]

        def gain(item, cls, class_id, spent, **talents):
            self.boot(level=60, **{"class": cls, "classID": class_id})
            self.w.spent = self.lua.table_from(spent)
            for definition, points in talents.items():
                self.w.talents[int(definition[1:])] = points
            self.item(99260, name="Quick Robe", stats=haste, **robe)
            self.item(99261, name="Fiery Robe", stats={}, effects=fire, **robe)
            return self.w.hoverItem(item)

        # Each is the robe's 100 points at the build's weight, of what the build is worth at 60 with
        # nothing on: 0.183 of its worth at 60, a caster's spells being that much of what they will be.
        # Affliction: haste is worth 0.57 a point, 57 of 28.4; with Wrack 0.34, 34 of 27.5.
        self.assertEqual(gain(99260, "WARLOCK", 9, [5, 0, 0]), "Affliction upgrade +29%")
        self.assertEqual(gain(99260, "WARLOCK", 9, [5, 0, 0], d135440=1), "Affliction upgrade +15%")
        # Demonology: fire is most of the damage with the imp's talent, FIRE 0.79; little with the
        # succubus's, 0.11; and the mean of the two builds with neither.
        self.assertEqual(gain(99261, "WARLOCK", 9, [0, 5, 0], d135439=3), "Demonology upgrade +28%")
        self.assertEqual(gain(99261, "WARLOCK", 9, [0, 5, 0], d135432=3), "Demonology upgrade +4.4%")
        self.assertEqual(gain(99261, "WARLOCK", 9, [0, 5, 0]), "Demonology upgrade +17%")
        # A Fire mage with the Frost points for Frostfire Bolt has three times the use for haste:
        # 24 of 75, and 78 of 47.6.
        self.assertEqual(gain(99260, "MAGE", 8, [0, 20, 3]), "Fire upgrade +11%")
        self.assertEqual(gain(99260, "MAGE", 8, [0, 20, 15]), "Fire upgrade +25%")

    def test_hit_past_the_cap_is_worth_nothing(self):
        self.boot(level=60)
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        hit = "ITEM_MOD_HIT_RATING_SHORT"
        self.item(99240, name="Keen Vest", stats={AGI: 10, hit: 10}, **vest)
        self.item(99241, name="Sighted Helm", stats={hit: 55}, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        self.item(99242, name="Truer Helm", stats={hit: 80}, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        # A hunter's hit is worth 1.29 a point up to 60 on gear. With 55 worn, 5 of the vest's 10 count.
        self.equip(s1=99241)
        self.assertEqual(self.w.hoverItem(99240), "Beast Mastery upgrade +2.2%")
        # A helm with 80 in place of the one with 55 adds the same 5: the rest is past the cap.
        self.assertEqual(self.w.hoverItem(99242), "Beast Mastery upgrade +0.8%")
        # With that one on, the vest's hit is worth nothing, and the vest its agility.
        self.equip(s1=99242)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99240), "Beast Mastery upgrade +1.4%")

    def test_a_chance_to_crit_is_counted_as_the_rating_it_is(self):
        self.boot(**{"class": "DRUID", "classID": 11})
        self.w.spent = self.lua.table_from([5, 0, 0])  # Balance
        # Mantle of the Timbermaw, as its tooltip reads. The client lists the intellect and the
        # spell power; the crit is an effect. 17 + 13 at 0.2 + 1% crit, 14 rating at 0.56.
        self.item(19050, name="Mantle of the Timbermaw", stats={"ITEM_MOD_INTELLECT_SHORT": 13,
                                                                 "ITEM_MOD_SPELL_POWER_SHORT": 17},
                  effects=["Improves your chance to get a critical strike by 1.0%.",
                           "Increases damage and healing done by magical spells and effects by up to 17."],
                  loc="INVTYPE_SHOULDER", **{"class": 4, "sub": 1})
        self.assertEqual(self.w.hoverItem(19050), "Balance upgrade +19%")

    def test_damage_to_one_school_is_worth_the_share_of_damage_done_in_it(self):
        robe = {"loc": "INVTYPE_ROBE", "class": 4, "sub": 1}
        effect = ["Increases damage done by Shadow spells and effects by up to 20."]
        self.boot(**{"class": "PRIEST", "classID": 5})  # no points: Shadow, whose damage is all shadow
        self.item(99220, name="Shadow Robe", stats={}, effects=effect, **robe)
        self.assertEqual(self.w.hoverItem(99220), "Shadow upgrade +16%")
        self.boot(**{"class": "DRUID", "classID": 11})
        self.w.spent = self.lua.table_from([5, 0, 0])  # Balance casts no shadow, and at 20 only 0.15 of its damage is nature
        self.item(99220, name="Shadow Robe", stats={}, effects=effect, **robe)
        self.item(99221, name="Nature Robe", stats={},
                  effects=["Increases damage done by Nature spells and effects by up to 20."], **robe)
        self.assertEqual(self.w.hoverItem(99220), "")
        self.assertEqual(self.w.hoverItem(99221), "Balance upgrade +3.2%")

    def test_a_suffix_line_of_spell_damage_or_healing_is_counted(self):
        robe = {"loc": "INVTYPE_ROBE", "class": 4, "sub": 1}
        sta = "ITEM_MOD_STAMINA_SHORT"
        self.boot(**{"class": "DRUID", "classID": 11})
        self.w.spent = self.lua.table_from([5, 0, 0])  # Balance
        # The client lists neither line of the robe worn: 11 spell damage, and healing that is nothing to Balance.
        self.item(99230, name="Robe of Sorcery", stats={}, plain=["+11 Spell Damage", "+8 Spell Healing"], **robe)
        self.item(99231, name="Stout Robe", stats={sta: 12}, **robe)
        self.item(99232, name="Robe of Healing", stats={}, plain=["+8 Spell Healing"], **robe)
        self.assertTrue(self.w.hoverItem(99230).startswith("Balance upgrade"))
        self.assertEqual(self.w.hoverItem(99232), "")
        # 12 stamina at 0.3 is 3.6 spell damage: less than the 11 worn.
        self.equip(s5=99230)
        self.assertEqual(self.w.hoverItem(99231), "")
        # An enchant's line reads the same, and the data has what it adds: counted once.
        self.item(99233, name="Plain Robe", stats={}, plain=["+11 Spell Damage"], **robe)
        self.ns.enchants[99998] = self.lua.table_from({"ITEM_MOD_SPELL_DAMAGE_DONE_SHORT": 11})
        self.equip(s5=99233)
        self.w.enchanted[5] = 99998
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99230), "")
        # To a healer the healing is the robe's worth.
        self.boot(**{"class": "DRUID", "classID": 11})
        self.w.spent = self.lua.table_from([0, 0, 5])  # Restoration
        self.item(99232, name="Robe of Healing", stats={}, plain=["+8 Spell Healing"], **robe)
        self.assertTrue(self.w.hoverItem(99232).startswith("Restoration upgrade"))

    def test_the_lines_of_a_suffix_are_read_as_the_stats_they_are(self):
        self.boot()

        def plain(*lines, listed=None):
            tip = self.lua.table_from({"lines": self.lua.table_from(
                [self.lua.table_from({"leftText": line}) for line in lines])})
            _, _, found, _ = self.ns.Effects(tip, self.lua.table_from(listed or {}))
            return dict(found)

        damage, healing = "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE_SHORT"
        ap, mana = "ITEM_MOD_ATTACK_POWER_SHORT", "ITEM_MOD_MANA_REGENERATION_SHORT"
        self.assertEqual(plain("+11 Spell Damage", "+8 Spell Healing"), {damage: 11, healing: 8})
        self.assertEqual(plain("+22 Healing and +8 Spell Damage"), {healing: 22, damage: 8})
        # One number for both, under the names an enchant's data has them by.
        self.assertEqual(plain("+18 Spell Damage and Healing"), {damage: 18, healing: 18})
        self.assertEqual(plain("+14 Nature Spell Damage", "+20 Attack Power", "+4 mana every 5 sec.", "+5 Defense"),
                         {"SCHOOL_NATURE": 14, ap: 20, mana: 4, "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT": 5})
        # A stat the client lists is that stat and not more of it, and its own lines are left to it.
        self.assertEqual(plain("+20 Attack Power", "+7 Stamina", "+3 - 5 Fire Damage", listed={ap: 20}), {})
        # A condition is not the stat, but one that only adds to it is.
        self.item(99270, name="Slayer's Ring", stats={}, loc="INVTYPE_FINGER", **{"class": 4, "sub": 0},
                  effects=["+12 Attack Power, doubled against Undead targets."])
        self.assertTrue(self.w.hoverItem(99270).startswith("Beast Mastery upgrade"))

    TRACKER = ("Tracker's Garb", 3, (2, "+20 Attack Power."), (3, "Your pet grows larger."))

    def set_pieces(self):
        leather = {"class": 4, "sub": 2}
        self.item(99210, name="Tracker's Cap", stats={AGI: 5}, set=self.TRACKER, loc="INVTYPE_HEAD", **leather)
        self.item(99211, name="Tracker's Vest", stats={AGI: 5}, set=self.TRACKER, loc="INVTYPE_CHEST", **leather)

    def test_a_set_bonus_is_gained_with_the_piece_that_brings_it(self):
        self.boot()
        self.set_pieces()
        self.equip(s1=99210, s5=99001)  # the cap and a shirt worth 2: 7 worn
        # 3 more agility, and the second piece brings 20 attack power at 0.36 each.
        self.assertEqual(self.w.hoverItem(99211), "Beast Mastery upgrade +5.8%")

    def test_a_set_piece_says_what_more_of_the_set_would_add(self):
        self.boot()
        garb = ("Stalker's Garb", 5, (2, "+20 Attack Power."), (3, "Your pet grows larger."),
                (4, "+40 Attack Power."), (4, "+10 Agility."))
        self.item(99230, name="Stalker's Vest", stats={AGI: 5}, set=garb, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99231, name="Stalker's Cap", stats={AGI: 5}, set=garb, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        self.equip(s5=99001)
        # The vest is 3 over the shirt. A second piece brings 20 attack power, 7.2; a third nothing
        # that is a stat; a fourth 40 more and 10 agility, 24.4: 31.6 by then.
        self.assertEqual(self.w.hoverItem(99230).split("\n"), ["Beast Mastery upgrade +1.6%", "  1 more of the set +4.4%", "  3 more of the set +19%"])
        # With the cap on, the vest is the second piece: its bonus is in the gain, and one rung is left.
        self.equip(s1=99231, s5=99001)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99230).split("\n"), ["Beast Mastery upgrade +5.8%", "  2 more of the set +14%"])

    def test_a_set_bonus_is_lost_with_a_piece_taken_from_the_set(self):
        self.boot()
        self.set_pieces()
        self.item(99212, name="Fine Vest", stats={AGI: 20}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99213, name="Plain Vest", stats={AGI: 6}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s1=99210, s5=99211)  # 5 and 5, and the bonus they have is worth 7.2: 17.2 worn
        # 1 more agility does not make up for the bonus; 15 more does.
        self.w.bags[99213] = 1
        self.assertEqual(self.w.hoverItem(99213), "Beast Mastery downgrade -3.6%")
        self.assertEqual(self.w.hoverItem(99212), "Beast Mastery upgrade +3.2%")

    GARB = ("Hunter's Garb", 8, (3, "+20 Attack Power."), (6, "+40 Attack Power."))

    def garb_pieces(self):
        leather = {"class": 4, "sub": 2}
        for item_id, name, loc in ((99250, "Garb Cap", "INVTYPE_HEAD"), (99251, "Garb Vest", "INVTYPE_CHEST"),
                                   (99252, "Garb Leggings", "INVTYPE_LEGS"), (99253, "Garb Boots", "INVTYPE_FEET")):
            self.item(item_id, name=name, stats={AGI: 5}, set=self.GARB, loc=loc, **leather)
        self.item(99254, name="Fine Leggings", stats={AGI: 8}, loc="INVTYPE_LEGS", **leather)
        self.w.bags[99254] = 1  # a piece held says what it loses, too

    def test_a_set_bonus_kept_by_the_pieces_left_is_not_lost(self):
        self.boot()
        self.garb_pieces()
        # With two on, the leggings' tooltip shows the bonus of three gray, and so how many it takes.
        self.equip(s1=99250, s5=99251)
        self.w.hoverItem(99252)
        self.equip(s7=99252, s8=99253)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        # Four on: three are left without the leggings, and the bonus of three with them.
        self.assertTrue(self.w.hoverItem(99254).startswith("Beast Mastery upgrade +"))
        # Three on: without the leggings two are left, and the bonus goes.
        self.equip(s8=None)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertTrue(self.w.hoverItem(99254).startswith("Beast Mastery downgrade -"))

    def test_a_set_bonus_not_known_to_be_kept_is_lost(self):
        self.boot()
        self.garb_pieces()
        # Never seen with fewer on, the bonus of three shows no number: it goes with any piece.
        self.equip(s1=99250, s5=99251, s7=99252, s8=99253)
        self.assertTrue(self.w.hoverItem(99254).startswith("Beast Mastery downgrade -"))

    def test_a_two_hander_loses_each_bonus_its_two_pieces_take(self):
        self.boot(dualWield=True)
        fangs = ("Twin Fangs", 3, (2, "+20 Attack Power."), (3, "+40 Attack Power."))
        self.item(99260, name="Fang Cap", stats={AGI: 5}, set=fangs, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        self.item(99261, name="Right Fang", stats={AGI: 5}, set=fangs, loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.item(99262, name="Left Fang", stats={AGI: 5}, set=fangs, loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.item(99263, name="Great Axe", stats={AGI: 28}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 1})
        self.w.bags[99263] = 1
        self.equip(s1=99260)
        self.w.hoverItem(99261)
        self.equip(s16=99261, s17=99262)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        # 18 more agility than the fangs, but one piece is left: both bonuses go, 21.6 of attack power.
        self.assertTrue(self.w.hoverItem(99263).startswith("Beast Mastery downgrade -"))

    def test_the_lists_can_be_turned_to_the_second_spec(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.item(99052, name="Strong Vest", stats={"ITEM_MOD_STRENGTH_SHORT": 20}, **vest)
        self.item(99050, name="Stout Vest", stats={"ITEM_MOD_STAMINA_SHORT": 10}, **vest)
        # 10399 Blackened Defias Armor, a real drop: here all stamina, a tank's piece and not Arms'.
        self.item(10399, name="Blackened Defias Armor", req=15, stats={"ITEM_MOD_STAMINA_SHORT": 14}, **vest)
        self.equip(s5=99052)
        self.open_panel()
        panel, journal = self.lua.globals().BetterGearUpgradesPanel, self.lua.globals().BetterGearUpgradesJournal
        self.assertNotIn("Blackened Defias Armor", self.w.panelRows())
        # With no second spec there is nothing to turn the lists to.
        self.assertEqual(self.w.view("By slot"), "[By slot], By location, Best location, Route, Weakest")
        self.w.choose(self.w.grouping, "Also show for > Protection")
        self.assertEqual(self.w.choose(self.w.grouping, "For Protection"),
                         "[For Arms], For Protection")
        self.assertEqual(panel.TitleText.text, "Upgrades: Protection")
        # As the tooltip has it: 7.2 over the vest worn, of the 46.4 a tank is worth with it on.
        self.assertIn("Blackened Defias Armor | +14% | Drop: Edwin VanCleef, Area1581", self.w.panelRows())
        # The slot on the character still speaks for the spec played.
        self.assertNotIn("Blackened Defias Armor", self.w.hoverSlot(5))
        # A better vest for a tank in the bank is what the list's gains are over.
        self.w.bank[1] = 99050
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        self.w.runTimers()
        self.assertIn("Blackened Defias Armor | +6.5% | Drop: Edwin VanCleef, Area1581", self.w.panelRows())
        # The journal follows, and says whose gear it is.
        self.w.click("Browse")
        self.assertEqual(journal.TitleText.text, "Gear Journal: Protection")
        self.assertIn("Blackened Defias Armor | +6.5% | Chest | Drop: Edwin VanCleef, Area1581", self.journal_page())
        self.w.choose(self.w.grouping, "For Arms")
        self.assertEqual(panel.TitleText.text, "Upgrades: Arms")
        self.assertEqual(journal.TitleText.text, "Gear Journal")
        self.assertNotIn("Blackened Defias Armor", self.w.panelRows())
        # Another second spec, or none, turns the lists back to the spec played.
        self.w.choose(self.w.grouping, "For Protection")
        self.w.choose(self.w.grouping, "Also show for > None")
        self.assertEqual(panel.TitleText.text, "Upgrades: Arms")

    def test_a_second_specs_set_is_counted_on_the_gear_held_for_it(self):
        # Two pieces of a tank's set wait in the bank, none of it worn: the tooltip says 0 of 2, but
        # the gear the second spec is compared with has both, and their bonus.
        self.boot(**{"class": "WARRIOR", "classID": 1})
        guard, mail = ("Guard's Mail", 2, (2, "+30 Stamina.")), {"class": 4, "sub": 3}
        sta = "ITEM_MOD_STAMINA_SHORT"
        self.item(99240, name="Guard's Helm", stats={sta: 5}, set=guard, loc="INVTYPE_HEAD", **mail)
        self.item(99241, name="Guard's Vest", stats={sta: 5}, set=guard, loc="INVTYPE_CHEST", **mail)
        self.item(99242, name="Stout Vest", stats={sta: 14}, loc="INVTYPE_CHEST", **mail)
        self.item(99243, name="Great Helm", stats={sta: 50}, loc="INVTYPE_HEAD", **mail)
        self.w.bank[1], self.w.bank[2] = 99240, 99241
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        self.w.choose(self.w.grouping, "Also show for > Protection")
        # 9 more stamina than the vest, but the vest goes and the 30 of the bonus with it.
        self.assertNotIn("Protection", self.w.hoverItem(99242))
        # 45 more than the helm, less the 30: 15, of the 40 the two and their bonus score and the
        # 39.6 a tank is worth at 19.
        self.assertEqual(self.w.hoverItem(99243).split("\n")[-1], "Protection upgrade +16%")

    # Quest rewards and loot rolls ---------------------------------------

    def test_quest_rewards_say_what_each_gains(self):
        self.boot()
        self.item(99022, name="Sergeant's Vest", stats={AGI: 30}, requires="Requires Sergeant",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s16=2140)  # worn: 2 and 1
        # The armor and the barb are upgrades; the vest cannot be worn; the knife is what is on.
        self.assertEqual(self.w.offer(self.lua.table_from([10399, 5191, 99022, 2140])),
                         "+4.7% | +1% |  | ")
        # The quest log shows rewards with the same buttons: nothing stays written from before.
        self.assertEqual(self.w.offer(self.lua.table_from([2140, 10399]), True), " | +4.7%")

    def test_a_quest_reward_hovered_says_what_it_gains_or_loses(self):
        self.boot()
        self.item(99023, name="Frayed Vest", stats={AGI: 1}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001)
        self.w.offer(self.lua.table_from([10399, 99023]))
        gain = self.w.hoverReward(1)
        self.assertTrue(gain.startswith("Beast Mastery upgrade +"))
        # One reward is chosen over the others: a worse one says what it loses,
        # though the same piece seen anywhere else says nothing.
        self.assertTrue(self.w.hoverReward(2).startswith("Beast Mastery downgrade -"))
        self.assertEqual(self.w.hoverItem(99023), "")
        # A client that does not draw the reward from item data says the same.
        self.assertEqual(self.w.hoverReward(1, True), gain)
        self.assertTrue(self.w.hoverReward(2, True).startswith("Beast Mastery downgrade -"))

    def test_quest_reward_fills_in_once_the_item_loads(self):
        self.boot()
        self.equip(s5=99001)
        self.w.loaded[10399] = False
        self.assertEqual(self.w.offer(self.lua.table_from([10399])), "")
        self.assertIn(10399, list(self.lua.globals().world.requests.values()))
        # Nothing is looked at again until the item arrives, however long it takes.
        self.assertEqual(len(self.w.timers), 0)
        self.w.loaded[10399] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.assertEqual(self.w.written(), "+4.7%")
        self.assertEqual(len(self.w.timers), 0)
        # An item that arrives again later, or one the window does not offer, changes nothing.
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.w.fire("ITEM_DATA_LOAD_RESULT", 5191, True)
        self.assertEqual(len(self.w.timers), 0)

    def test_quest_reward_the_client_cannot_load_is_not_asked_for_again(self):
        self.boot()
        self.equip(s5=99001)
        self.w.loaded[10399] = False
        self.w.offer(self.lua.table_from([10399]))
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, False)
        self.assertEqual(len(self.w.timers), 0)
        self.assertEqual(list(self.lua.globals().world.requests.values()).count(10399), 1)

    def test_quest_reward_not_yet_named_is_looked_at_while_the_window_is_open(self):
        self.boot()
        self.equip(s5=99001)
        self.w.unnamed = self.lua.table_from({10399: True})
        self.assertEqual(self.w.offer(self.lua.table_from([10399])), "")
        self.assertEqual(len(self.w.timers), 1)  # one look, not one for each try
        self.w.unnamed = None
        self.assertEqual(self.w.written(), "+4.7%")
        self.assertEqual(len(self.w.timers), 0)
        # Closed while still waiting: it stops looking.
        self.w.unnamed = self.lua.table_from({10399: True})
        self.w.offer(self.lua.table_from([10399]))
        self.w.questClosed = True
        self.w.runTimers()
        self.assertEqual(len(self.w.timers), 0)

    def test_loot_roll_says_when_the_item_is_an_upgrade(self):
        self.boot()
        self.equip(s5=99001, s16=5191)
        self.assertEqual(self.w.roll(10399), "+4.7%")
        self.assertEqual(self.w.roll(2140), "")  # the window is used again: nothing left from the last roll
        self.assertEqual(self.w.roll(1275), "")  # mail, on a hunter under 40

    def test_loot_roll_says_an_upgrade_for_the_second_spec_too(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        vest = {"loc": "INVTYPE_CHEST", "class": 4, "sub": 2}
        self.item(99051, name="Stouter Vest", stats={"ITEM_MOD_STAMINA_SHORT": 14}, **vest)
        self.item(99052, name="Strong Vest", stats={"ITEM_MOD_STRENGTH_SHORT": 20}, **vest)
        self.item(99053, name="Stout and Strong Vest", **vest,
                  stats={"ITEM_MOD_STRENGTH_SHORT": 30, "ITEM_MOD_STAMINA_SHORT": 10})
        self.equip(s5=99052)
        # No second spec chosen: only the spec played is spoken for.
        self.assertEqual(self.w.roll(99051), "")
        self.w.choose(self.w.grouping, "Also show for > Protection")
        self.assertEqual(self.w.roll(99051), "Protection +14%")
        self.assertEqual(self.w.roll(99053), "+19%  Protection +23%")
        # A merchant's wares are judged for the spec played alone.
        self.assertEqual(self.w.merchant(self.lua.table_from([99051, 99053])), " | +19%")

    def test_gear_offered_for_the_next_level_is_marked_as_in_the_bags(self):
        self.boot(level=18)
        self.equip(s16=2140)
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade at level 19 +1.1%")
        self.assertEqual(self.w.merchant(self.lua.table_from([5191])), "+1.1%")
        self.assertEqual(self.w.roll(5191), "+1.1%")

    def test_offered_gear_is_judged_once_until_something_changes(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.lua.execute("""
            world.linkReads = 0
            local read = C_TooltipInfo.GetHyperlink
            C_TooltipInfo.GetHyperlink = function(...) world.linkReads = world.linkReads + 1 return read(...) end
        """)
        wares = self.lua.table_from([10399, 2140, 99001])
        self.assertEqual(self.w.merchant(wares), "+4.7% |  | ")
        # Drawn again, as a merchant's window is at every turn, nothing is read again.
        reads = self.w.linkReads
        for _ in range(3):
            self.assertEqual(self.w.merchant(wares), "+4.7% |  | ")
        self.assertEqual(self.w.linkReads, reads)
        self.equip(s5=10399, s16=2140)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.merchant(wares), " |  | ")

    def test_a_roll_window_bound_before_the_addon_loaded_is_written_on_once(self):
        self.boot()
        self.equip(s5=99001, s16=5191)
        self.assertEqual(self.w.rollInWindow(10399), "+4.7%")
        self.assertEqual(self.w.rollInWindow(2140), "")
        # A window that calls the function by name is seen both ways: it is looked at once.
        self.w.rollByName = True
        self.w.loaded[10399] = False
        self.assertEqual(self.w.rollInWindow(10399), "")
        self.assertEqual(len(self.w.timers), 0)
        self.w.loaded[10399] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.assertEqual(len(self.w.timers), 1)  # both ways seen, one look
        self.w.runTimers()
        lua = self.lua.globals()
        self.assertEqual(lua.rawget(lua.GroupLootFrame1, "BetterGearUpgradesGain").text, "+4.7%")

    def test_merchant_items_say_what_each_gains(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        # The armor is an upgrade; the knife is what is on; the coat is mail, on a hunter under 40.
        self.assertEqual(self.w.merchant(self.lua.table_from([10399, 2140, 1275])), "+4.7% |  | ")
        # The buttons are used again on the next page: nothing stays written from before.
        wares = [2140] * 10 + [5191]
        self.assertEqual(self.w.merchant(self.lua.table_from(wares), 2), "+1%")
        self.assertEqual(self.w.merchantWritten(3), "+1% |  | ")
        # Nor on the buyback tab, which is left alone.
        self.assertEqual(self.w.buyback(), " | ".join([""] * 12))

    def test_a_merchants_gain_is_written_again_when_gear_changes(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.assertEqual(self.w.merchant(self.lua.table_from([10399])), "+4.7%")
        # Bought and put on: the button must not go on saying what it gained over the old piece.
        self.equip(s5=10399)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.merchantWritten(1), "")

    def test_merchant_item_fills_in_once_it_loads(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.w.loaded[10399] = False
        self.assertEqual(self.w.merchant(self.lua.table_from([2140, 10399])), " | ")
        self.assertEqual(len(self.w.timers), 0)
        self.w.loaded[10399] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.assertEqual(self.w.merchantWritten(2), " | +4.7%")
        # A window closed by the time the item arrives is not written on.
        self.w.loaded[5191] = False
        self.w.merchant(self.lua.table_from([5191]))
        self.lua.globals().MerchantFrame.shown = False
        self.w.loaded[5191] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 5191, True)
        self.assertEqual(self.w.merchantWritten(1), "")

    # Bag slots ---------------------------------------------------------

    def test_a_bag_slot_holding_an_upgrade_shows_the_arrow(self):
        self.boot()
        self.equip(s16=2140, s5=10399)
        self.item(99022, name="Sergeant's Vest", stats={AGI: 30}, requires="Requires Sergeant",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99020, name="Odd Charm", stats={}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        # An upgrade; a downgrade; one with a requirement unmet; mail a hunter cannot wear yet; a
        # trinket that cannot be judged; and the knife that is worn.
        for item_id in (5191, 99001, 99022, 1275, 99020, 2140):
            self.w.bags[item_id] = 1
        self.assertEqual(self.w.openBags(), "Cruel Barb")
        # The same when the bags are shown together in one frame.
        self.assertEqual(self.w.openBags(True), "Cruel Barb")

    def test_a_bag_slot_is_marked_for_a_later_level_as_its_tooltip_says(self):
        self.boot(level=18)
        self.equip(s16=2140)
        self.w.bags[5191] = 1
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade at level 19 +1.1%")
        self.assertEqual(self.w.openBags(), "Cruel Barb")

    def test_open_bags_are_marked_again_when_gear_changes(self):
        self.boot()
        self.equip(s16=2140)
        self.w.bags[5191] = 1
        self.assertEqual(self.w.openBags(), "Cruel Barb")
        # A second barb is put on, and the one in the bags is no upgrade now.
        # The client does not draw the bags for it: the addon marks them again.
        self.equip(s16=5191)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.marked(), "Cruel Barb")
        self.w.runTimers()
        self.assertEqual(self.w.marked(), "")

    def test_bags_drawn_again_reuse_the_answer(self):
        self.boot()
        self.equip(s16=2140)
        self.w.bags[5191] = 1
        self.lua.execute("""
            world.bagReads = 0
            local read = C_TooltipInfo.GetBagItem
            C_TooltipInfo.GetBagItem = function(...) world.bagReads = world.bagReads + 1 return read(...) end
        """)
        for _ in range(3):
            self.assertEqual(self.w.openBags(), "Cruel Barb")
        self.assertEqual(self.w.bagReads, 1)
        # Forgotten with every other answer when one goes stale.
        self.w.fire("BAG_UPDATE_DELAYED")
        self.w.runTimers()
        self.assertEqual(self.w.bagReads, 2)

    def test_bags_drawn_by_another_addon_are_left_alone(self):
        self.boot(bagless=True)
        self.equip(s16=2140)
        self.w.bags[5191] = 1
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade +1.1%")

    # The auction house -------------------------------------------------

    def browse(self, *results, rows=None):
        return self.w.auction(self.box, self.lua.table_from(
            [self.lua.table_from(r if isinstance(r, dict) else {"itemID": r}) for r in results]),
            rows and self.lua.table_from(rows))

    # Where each row's gain and name are: whether the gain ends the row's own
    # name column, and what the name ends at: "gain", its own "column", or
    # something else.
    def placed(self):
        return list(self.lua.eval("""function(box)
            local said = {}
            for i, shown in ipairs(box.rows) do
                local label = rawget(shown.row, "BetterGearUpgradesGain")
                local name = shown.row.cells[2]
                local ends = name.Text.calls.SetPoint and name.Text.calls.SetPoint[2]
                said[i] = ((label and label.text ~= "") and (label.calls.SetPoint[2] == name and "own " or "other ") or "")
                    .. (ends == nil and "column" or ends == name and "column" or ends == label and "gain" or "other")
            end
            return said
        end""")(self.box).values())

    def test_auction_rows_say_what_each_upgrade_gains(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.box = self.w.openAuctionHouse()
        # The armor and the barb are upgrades; the knife is what is worn; mail
        # cannot be worn by a hunter under 40.
        self.assertEqual(self.browse(10399, 2140, 5191, 1275),
                         "+4.7% |  | +1% | ")
        # The next page uses the same rows: nothing stays written from before.
        self.assertEqual(self.browse(2140, 10399), " | +4.7%")

    def test_auction_rows_fill_in_once_their_items_load(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.box = self.w.openAuctionHouse()
        self.w.loaded[10399] = self.w.loaded[5191] = False
        self.assertEqual(self.browse(10399, 2140, 5191), " |  | ")
        # Nothing is looked at again until an item arrives, however long it takes.
        self.assertEqual(len(self.w.timers), 0)
        self.w.loaded[10399] = self.w.loaded[5191] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.w.fire("ITEM_DATA_LOAD_RESULT", 5191, True)
        self.assertEqual(len(self.w.timers), 1)  # many arriving at once are looked at once
        self.assertEqual(self.w.rowsWritten(self.box), "+4.7% |  | +1%")
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.assertEqual(len(self.w.timers), 0)  # and it stops looking

    def test_auction_piece_with_a_suffix_waits_for_one_on_sale(self):
        self.boot()
        self.equip(s5=99001)
        self.box = self.w.openAuctionHouse()
        self.assertEqual(self.browse({"itemID": 10399, "suffix": 1200}), "")
        self.w.samples[10399] = self.w.link(10399)
        self.w.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 10399)
        self.assertEqual(self.w.rowsWritten(self.box), "+4.7%")

    def test_auction_rows_are_written_once_for_a_page_of_news(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.box = self.w.openAuctionHouse()
        self.assertEqual(self.browse({"itemID": 10399, "suffix": 1200}, {"itemID": 5191, "suffix": 7}), " | ")
        self.w.samples[10399], self.w.samples[5191] = self.w.link(10399), self.w.link(5191)
        self.w.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 10399)
        self.w.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 5191)
        # Both arrive in one frame: the list is written again once, in the next.
        self.assertEqual(len(self.w.timers), 1)
        self.w.runTimers()
        self.assertEqual(self.w.rowsWritten(self.box), "+4.7% | +1%")

    def test_auction_house_that_links_no_sample_is_read_by_item(self):
        self.boot()
        self.equip(s5=99001)
        self.lua.execute("C_AuctionHouse.GetItemKeySampleLink = nil")
        self.box = self.w.openAuctionHouse()
        self.assertEqual(self.browse(10399), "+4.7%")

    def test_auction_gain_ends_the_name_column_and_cuts_a_long_name_short(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.box = self.w.openAuctionHouse()
        self.browse(2140, 10399)
        self.assertEqual(self.browse(10399, 2140), "+4.7% | ")
        # The gain ends the name's column, the name ends before the gain, and a
        # row with no gain has its whole column back for the name.
        self.assertEqual(self.placed(), ["own gain", "column"])

    def test_auction_gain_stays_on_its_own_row_as_the_list_scrolls(self):
        # The client takes a row's cells as the row leaves the list and gives
        # them to other rows, and tells the addon of a row before or after it
        # has laid the row out, as it happens.
        for late in (False, True):
            with self.subTest(late=late):
                self.boot()
                self.equip(s5=99001, s16=2140)
                self.box = self.w.openAuctionHouse(late)
                self.assertEqual(self.browse(10399, 2140, 5191), "+4.7% |  | +1%")
                self.assertEqual(self.placed(), ["own gain", "column", "own gain"])
                # Scrolled: the rows come back in another order, and each has
                # the cells another row had.
                self.assertEqual(self.browse(2140, 5191, 10399, rows=[3, 1, 2]), " | +1% | +4.7%")
                self.assertEqual(self.placed(), ["column", "own gain", "own gain"])
                self.assertEqual(self.browse(2140, 2140, 10399, rows=[2, 3, 1]), " |  | +4.7%")
                self.assertEqual(self.placed(), ["column", "column", "own gain"])

    def test_auction_gains_can_be_turned_off_and_on(self):
        self.boot()
        self.equip(s5=99001)
        self.box = self.w.openAuctionHouse()
        self.assertEqual(self.browse(10399), "+4.7%")
        self.ns.SetShowing("auction", False)
        self.assertEqual(self.w.rowsWritten(self.box), "")
        self.assertEqual(self.browse(10399), "")
        self.ns.SetShowing("auction", True)
        self.assertEqual(self.w.rowsWritten(self.box), "+4.7%")
        # Only what is turned off is kept.
        self.assertIsNone(self.lua.globals().BetterGearUpgradesOptions.auction)

    def test_tooltip_lines_can_be_turned_off(self):
        self.boot()
        self.equip(s16=2140)
        self.ns.SetShowing("tooltips", False)
        self.assertEqual(self.w.hoverItem(5191), "")
        self.assertEqual(self.w.hoverSlot(16), "")
        self.assertFalse(self.lua.globals().BetterGearUpgradesOptions.tooltips)
        self.ns.SetShowing("tooltips", True)
        self.assertEqual(self.w.hoverItem(5191), "Beast Mastery upgrade +1.1%")

    def test_the_arrow_is_shown_again_after_the_client_has_its_say(self):
        self.boot()
        self.equip(s16=2140)
        self.w.bags[5191] = 1
        self.assertEqual(self.w.openBags(), "Cruel Barb")
        # The client's button decides for itself a moment later, and hides the arrow.
        self.lua.execute("""
            for _, button in ipairs(ContainerFrame1.Items) do
                button.UpdateItemUpgradeIcon = function(self) self.UpgradeIcon:SetShown(false) end
            end
            ContainerFrame1:UpdateItems()
            for _, button in ipairs(ContainerFrame1.Items) do button:UpdateItemUpgradeIcon() end
        """)
        self.assertEqual(self.w.marked(), "Cruel Barb")

    # Character panel slots ---------------------------------------------

    def test_slot_advice_stays_when_the_client_draws_the_tooltip_again(self):
        self.boot()
        self.equip(s5=99001)
        advice = "Next upgrade: Blackened Defias Armor|r +4.7%\n  Drop: Edwin VanCleef, Area1581"
        self.assertEqual(self.w.hoverSlot(5), advice)
        # Drawn again from the piece's data, with the mouse still on the slot.
        self.assertEqual(self.w.hoverWorn(5, True), advice)

    def test_learning_dual_wield_opens_the_off_hand_to_weapons(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        # 872 is a real Deadmines drop, played here as a one-handed sword.
        self.item(872, name="Rockslicer", req=15, stats={DPS: 15.0, AGI: 15}, loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.equip(s16=5191)
        self.assertEqual(self.w.hoverSlot(17), "")
        self.w.dualWield = True
        self.w.fire("SPELLS_CHANGED")
        self.assertTrue(self.w.hoverSlot(17).startswith("Next upgrade: Rockslicer"))

    def test_slot_says_first_when_a_better_piece_is_already_in_the_bags(self):
        self.boot()
        self.more_chests()
        self.equip(s5=99001)
        self.w.bags[1156] = 1  # the second best chest, 9 agility, is in the bags
        self.w.fire("BAG_UPDATE_DELAYED")
        # It only has to be put on. The Deadmines chest is better still, so that is named as well.
        self.assertEqual(self.w.hoverSlot(5), "In your bags: Lavishly Jeweled Ring|r +3.7%\nNext upgrade: Blackened Defias Armor|r +4.7%\n  Drop: Edwin VanCleef, Area1581")
        self.w.bags[10399] = 1  # with the best one carried, there is nothing better to go and get
        self.w.fire("BAG_UPDATE_DELAYED")
        self.assertEqual(self.w.hoverSlot(5), "In your bags: Blackened Defias Armor|r +4.7%")
        # A piece in the bags that cannot be worn yet is not advised.
        self.item(99022, name="Sergeant's Vest", stats={AGI: 30}, requires="Requires Sergeant",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.w.bags[99022] = 1
        self.w.fire("BAG_UPDATE_DELAYED")
        self.assertEqual(self.w.hoverSlot(5), "In your bags: Blackened Defias Armor|r +4.7%")

    def test_slot_skips_gear_with_an_unmet_requirement(self):
        self.boot()
        self.more_chests()
        self.equip(s5=99001)
        self.item(10399, name="Blackened Defias Armor", req=17, stats={AGI: 11}, requires="Classes: Rogue",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Lavishly Jeweled Ring"))

    def test_panel_and_route_start_with_what_is_in_the_bags(self):
        self.boot()
        # 99060 is in no data: a world drop, say. Being carried is its only source.
        self.item(99060, name="Wanderer's Jerkin", stats={AGI: 8}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s16=5191)
        self.w.bags[99060] = 1
        self.open_panel()
        self.assertEqual(self.w.panelRows().split("\n"), ["# Chest", "Blackened Defias Armor | +4.7% | Drop: Edwin VanCleef, Area1581", "Wanderer's Jerkin | +3.1% | In your bags"])
        # Hovering the row shows that very piece, and a click links it.
        self.w.lastRow.scripts.OnEnter(self.w.lastRow)
        self.assertEqual(self.lua.globals().GameTooltip.shownItem, 99060)
        self.w.lastRow.scripts.OnClick(self.w.lastRow)
        self.assertEqual(self.w.clicked, self.w.link(99060))
        self.w.view("Route")
        self.assertEqual([row.split(" | ")[0] for row in self.w.panelRows().split("\n")], ["# In your bags (1)", "Wanderer's Jerkin", "# Area1581 (1)", "Blackened Defias Armor", "# Total: +4.7% in 2 locations"])
        # The journal is for gear to go and get: what is carried is not in it.
        self.w.click("Browse")
        self.assertNotIn("Wanderer's Jerkin", " ".join(self.journal_page()))

    def bank_tunic(self):
        """A world drop that is better than the jerkin carried, and a stop in the bank."""
        self.item(99060, name="Wanderer's Jerkin", stats={AGI: 8}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99061, name="Stored Tunic", stats={AGI: 10}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s16=5191)
        self.w.bags[99060] = 1
        self.w.bank[1] = 99061

    def see_bank(self):
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")

    def test_gear_in_the_bank_is_listed_once_the_bank_is_seen(self):
        self.boot()
        self.bank_tunic()
        self.open_panel()
        # The bank has not been opened: nothing in it is known.
        self.assertNotIn("Stored Tunic", self.w.panelRows())
        self.see_bank()
        self.assertEqual(self.w.panelRows().split("\n"), ["# Chest", "Blackened Defias Armor | +4.7% | Drop: Edwin VanCleef, Area1581", "Stored Tunic | +4.1% | In your bank", "Wanderer's Jerkin | +3.1% | In your bags"])
        # The route goes to the bags first, then the bank, then out.
        self.w.view("Route")
        self.assertEqual([row.split(" | ")[0] for row in self.w.panelRows().split("\n")], ["# In your bags (1)", "Wanderer's Jerkin", "# In your bank (1)", "Stored Tunic", "# Area1581 (1)", "Blackened Defias Armor", "# Total: +4.7% in 3 locations"])
        # The slot names the best piece held, and where it is.
        self.assertEqual(self.w.hoverSlot(5).split("\n")[0], "In your bank: Stored Tunic|r +4.1%")
        # The journal is for gear to go and get: what is banked is not in it.
        self.w.click("Browse")
        self.assertNotIn("Stored Tunic", " ".join(self.journal_page()))

    def test_a_banked_piece_the_character_grows_into_is_remembered(self):
        self.boot(level=39)
        # Mail, on a hunter a level short of wearing it.
        self.item(99031, name="Stored Hauberk", stats={AGI: 60}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 3})
        self.equip(s5=99001)
        self.w.bank[1] = 99031
        self.see_bank()
        self.assertNotIn("Stored Hauberk", self.w.hoverSlot(5))
        # The bank is not opened again: what was seen in it is what is known.
        self.w.fire("PLAYER_LEVEL_UP", 40)
        self.w.level = 40
        self.w.runTimers()
        self.assertEqual(self.w.hoverSlot(5).split("|r")[0], "In your bank: Stored Hauberk")

    def test_a_bank_kept_in_tabs_is_seen(self):
        self.boot(bankBag=12)
        self.item(99030, name="Stored Tunic", stats={AGI: 10}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001)
        self.w.bank[1] = 99030
        self.w.fire("BANKFRAME_OPENED")
        self.w.fire("BANKFRAME_CLOSED")
        self.assertEqual(self.w.hoverSlot(5).split("|r")[0], "In your bank: Stored Tunic")

    def test_a_piece_taken_from_the_bank_is_not_counted_there_too(self):
        self.boot()
        self.bank_tunic()
        self.see_bank()
        # Taken out while the bank was shut, as far as the addon knows: the bank's list still has it.
        self.w.bags[99061] = 1
        self.w.fire("BAG_UPDATE_DELAYED")
        self.open_panel()
        rows = self.w.panelRows().split("\n")
        self.assertIn("Stored Tunic | +4.1% | In your bags", rows)
        self.assertNotIn("In your bank", self.w.panelRows())
        # Put on, it is no upgrade anywhere.
        self.w.bags[99061] = 0
        self.equip(s5=99061)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertNotIn("Stored Tunic", self.w.panelRows())

    def test_a_banked_piece_the_client_has_not_loaded_is_waited_for(self):
        self.boot()
        self.bank_tunic()
        self.see_bank()
        # A new session: the bank is remembered, but the client has yet to load what is in it.
        self.w.loaded[99061] = False
        self.w.fire("BAG_UPDATE_DELAYED")
        self.open_panel()
        # The list shows what it has while it waits.
        self.assertTrue(self.ns.PanelIsLoading())
        self.assertNotIn("Stored Tunic", self.w.panelRows())
        self.assertIn(99061, list(self.w.requests.values()))
        self.w.loaded[99061] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 99061, True)
        self.w.runTimers()
        self.assertFalse(self.ns.PanelIsLoading())
        self.assertIn("Stored Tunic | +4.1% | In your bank", self.w.panelRows().split("\n"))

    def test_a_banked_piece_the_client_never_answers_for_stops_being_waited_on(self):
        self.boot()
        self.bank_tunic()
        self.see_bank()
        self.w.loaded[99061] = False
        self.w.fire("BAG_UPDATE_DELAYED")
        self.open_panel()
        self.assertTrue(self.ns.PanelIsLoading())
        self.w.now = 11
        self.w.runTimers()
        self.assertFalse(self.ns.PanelIsLoading())
        self.assertIn("Wanderer's Jerkin | +3.1% | In your bags", self.w.panelRows().split("\n"))

    def test_slot_names_the_next_upgrade_and_its_source(self):
        self.boot()
        self.equip(s16=2140, s5=99001)
        self.assertEqual(self.w.hoverSlot(16), "Next upgrade: Cruel Barb|r +1%\n  Drop: Edwin VanCleef, Area1581")
        # As the lines on an item: a blank line apart from the game's, and the gain in the column on the right.
        self.assertTrue(self.w.blank)
        self.assertTrue(self.w.doubled["Next upgrade: Cruel Barb|r +1%"])
        self.assertEqual(self.w.hoverSlot(5),
                         "Next upgrade: Blackened Defias Armor|r +4.7%\n  Drop: Edwin VanCleef, Area1581")

    def test_slot_is_silent_when_nothing_known_is_better(self):
        self.boot()
        self.equip(s16=5191)
        self.assertEqual(self.w.hoverSlot(16), "")

    def test_quest_reward_until_the_quest_is_done(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.item(1275, name="Deputy Chain Coat", req=19, stats={AGI: 40},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 3})
        quest_name = self.ns.quests[219].split("^")[0]
        self.assertEqual(self.w.hoverSlot(5).split(",")[0], "Next upgrade: Deputy Chain Coat|r +25%\n  Quest: Missing In Action")
        self.w.completed[219] = True
        self.w.fire("QUEST_TURNED_IN")
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))

    def test_other_factions_quest_is_not_offered(self):
        self.boot(**{"class": "WARRIOR", "classID": 1, "faction": "Horde"})
        self.item(1275, name="Deputy Chain Coat", req=19, stats={AGI: 40},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 3})
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))

    def test_slot_fills_in_once_items_load(self):
        self.boot()
        self.equip(s16=2140)
        self.w.loaded[5191] = False
        self.assertEqual(self.w.hoverSlot(16), "")
        self.assertIn(5191, list(self.w.requests.values()))
        self.w.loaded[5191] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 5191, True)
        self.assertTrue(self.w.runTimers().startswith("Next upgrade: Cruel Barb"))

    def test_items_are_asked_for_a_few_at_a_time(self):
        self.boot()
        # Sixty real pieces of the levels a hunter of 19 looks through, played here as chests not yet loaded.
        ids = [int(entry.split(":")[0]) for level in range(14, 20) for entry in self.ns["items"][level].split(";")]
        ids = [item_id for item_id in dict.fromkeys(ids) if item_id not in (5191, 10399, 1275)][:60]
        for n, item_id in enumerate(ids):
            self.item(item_id, name="Vest %02d" % n, req=10, stats={AGI: 3},
                      loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
            self.w.loaded[item_id] = False
        self.w.hoverSlot(5)
        asked = list(self.w.requests.values())
        self.assertEqual(len(asked), 40)  # not all sixty at once
        for item_id in asked:
            self.w.loaded[item_id] = True
            self.w.fire("ITEM_DATA_LOAD_RESULT", item_id, True)
        self.w.runTimers()  # as they arrive, the rest are asked for
        self.assertEqual(sorted(self.w.requests.values()), sorted(ids))

    def test_an_item_that_never_loads_does_not_keep_refreshing(self):
        self.boot()
        self.equip(s16=2140)
        self.w.loaded[5191] = False
        self.w.hoverSlot(16)
        self.w.fire("ITEM_DATA_LOAD_RESULT", 5191, False)
        self.w.runTimers()
        self.w.fire("ITEM_DATA_LOAD_RESULT", 1, False)
        self.assertEqual(len(self.w.timers), 0)

    def test_two_pieces_for_the_hands_are_offered_as_one_when_only_together_they_gain(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.item(99003, name="Buckler", stats={AGI: 300}, loc="INVTYPE_SHIELD", **{"class": 4, "sub": 6})
        self.equip(s16=99002)  # Big Sword, a two-hander: 30 dps at 13.29, 398.7
        self.w.bags[99003] = 1
        # Arms at 19: the barb is 267.57 in the main hand and the buckler 177. Neither beats the sword
        # alone, and nothing goes in the off hand beside it. Together they are 45.87 more.
        self.assertEqual(self.w.hoverItem(5191), "")
        self.assertEqual(self.w.hoverSlot(16).split("|r")[0], "Next upgrade: Cruel Barb + Buckler")
        self.open_panel()
        self.assertEqual(self.w.panelRows().split("\n")[-2:], ["# Main Hand", "Cruel Barb + Buckler | +10% | Drop: Edwin VanCleef, Area1581 + In your bags"])
        # The row is the piece of the two to go and get: its tooltip, and its link on a click.
        self.w.lastRow.scripts.OnEnter(self.w.lastRow)
        self.assertEqual(self.lua.globals().GameTooltip.shownItem, 5191)
        # The same by location and on a route, under where the barb drops: the buckler is carried,
        # so the two take one trip. And in the journal.
        self.w.view("By location")
        self.assertIn("Cruel Barb + Buckler | +10% | Drop: Edwin VanCleef, Area1581 + In your bags", self.w.panelRows())
        self.assertNotIn("Buckler | ", self.w.panelRows().replace("Cruel Barb + Buckler | ", ""))
        self.w.view("Route")
        self.assertIn("Cruel Barb + Buckler | +10% | Drop: Edwin VanCleef, Area1581 + In your bags", self.w.panelRows())
        self.w.view("By slot")
        self.w.click("Browse")
        self.assertIn("Cruel Barb + Buckler", [row.name.text for row in self.lua.globals().BetterGearUpgradesJournal.rows.values()
                                               if row.shown])
        # With the buckler gone there is no pair, and no one-hander worth the sword.
        self.w.bags[99003] = 0
        self.w.fire("BAG_UPDATE_DELAYED")
        self.w.runTimers()
        self.assertNotIn("Cruel Barb", self.w.panelRows())

    # Upgrades panel ----------------------------------------------------

    def open_panel(self):
        self.w.click("Upgrades")

    def test_panel_opens_closed_and_lists_each_slots_upgrade(self):
        self.boot()
        self.equip(s16=2140, s5=99001)
        panel = self.lua.globals().BetterGearUpgradesPanel
        self.assertFalse(panel.shown)
        self.open_panel()
        self.assertTrue(panel.shown)
        # The title says what the numbers are scored for and counted in.
        self.assertEqual(panel.TitleText.text, "Upgrades: Beast Mastery")
        self.assertEqual(self.w.panelRows(), "# Chest\nBlackened Defias Armor | +4.7% | Drop: Edwin VanCleef, Area1581\n# Main Hand\nCruel Barb | +1% | Drop: Edwin VanCleef, Area1581")

    def test_panel_docks_past_tabs_on_the_frames_right_edge(self):
        self.boot()
        g = self.lua.globals()
        self.lua.execute("""
            CharacterFrame.GetRight = function() return 400 end
            local function tab(left, right)
                local t = world.newWidget()
                t.GetLeft, t.GetRight = function() return left end, function() return right end
                return t
            end
            CharacterFrameModeTab1 = tab(396, 440)  -- hangs off the right edge
            CharacterFrameModeTab2 = tab(10, 90)    -- along the bottom
        """)
        self.open_panel()
        self.assertEqual(list(g.BetterGearUpgradesPanel.calls.SetPoint.values())[3], 40)

    def test_panel_row_shows_the_items_tooltip_and_links_it(self):
        self.boot()
        self.equip(s16=2140)
        self.open_panel()
        self.w.panelRows()
        row = self.w.lastRow
        row.scripts.OnEnter(row)
        self.assertEqual(self.lua.globals().GameTooltip.shownItem, 5191)
        row.scripts.OnClick(row)
        self.assertEqual(self.w.clicked, self.w.link(5191))

    def test_open_panel_follows_gear_changes(self):
        self.boot()
        self.equip(s16=2140, s5=99001)
        self.open_panel()
        self.equip(s16=5191)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertEqual(self.w.panelRows(),
                         "# Chest\nBlackened Defias Armor | +4.7% | Drop: Edwin VanCleef, Area1581")

    def more_chests(self):
        """Three more real Deadmines drops, played here as leather chests."""
        for item_id, name, agility in ((1156, "Lavishly Jeweled Ring", 9), (872, "Rockslicer", 7),
                                       (5194, "Taskmaster Axe", 5)):
            self.item(item_id, name=name, req=15, stats={AGI: agility},
                      loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})

    def test_panel_lists_the_best_three_of_a_slot_best_first(self):
        self.boot()
        self.more_chests()
        self.equip(s5=99001, s16=5191)
        self.open_panel()
        self.assertEqual(self.w.panelRows(), "# Chest\nBlackened Defias Armor | +4.7% | Drop: Edwin VanCleef, Area1581\nLavishly Jeweled Ring | +3.6% | Drop: Gilnid, Area1581\nRockslicer | +2.6% | Drop: Rhahk'Zor, Area1581")
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))

    def test_a_quest_log_change_lists_again_without_comparing_again(self):
        self.boot()
        self.more_chests()
        self.equip(s5=99001, s16=2140)
        self.open_panel()
        rows = self.w.panelRows()
        self.assertIn("Blackened Defias Armor", rows)
        self.w.ns = self.ns
        self.lua.execute("""
            world.compares = 0
            local ns, compare = world.ns, world.ns.Compare
            ns.Compare = function(...) world.compares = world.compares + 1 return compare(...) end
        """)
        # A kill while questing: the log changes, and where gear comes from may have.
        self.w.fire("QUEST_LOG_UPDATE")
        self.w.runTimers()
        self.assertEqual(self.w.panelRows(), rows)
        self.assertEqual(self.w.compares, 0)
        # The coat's quest is taken: it is listed as in the log, still with nothing compared.
        self.w.log[219] = "taken"
        self.w.fire("QUEST_LOG_UPDATE")
        self.w.runTimers()
        self.assertEqual(self.w.compares, 0)
        # A change of gear is another matter.
        self.equip(s5=99001, s16=5191)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertGreater(self.w.compares, 0)

    def test_a_piece_many_creatures_of_one_place_drop_is_to_be_had_at_the_place(self):
        self.boot()
        self.item(99300, name="Miner's Vest", stats={AGI: 20}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        # In area 1581, the least of the creatures that drop it of level 17.
        self.ns["items"][15] = (self.ns["items"][15] or "") + ";99300:Z158117"
        self.ns.ResetCandidates()
        self.equip(s5=99001)
        self.assertEqual(self.w.hoverSlot(5), "Next upgrade: Miner's Vest|r +9.5%\n  Drop: Area1581")
        # It is a stop on the way like any other place.
        self.open_panel()
        self.w.view("By location")
        self.assertIn("# Area1581", self.w.panelRows())
        # Out of reach while the least of them is more than three levels above the player.
        self.boot(level=13)
        self.item(99300, name="Miner's Vest", stats={AGI: 20}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.ns["items"][13] = (self.ns["items"][13] or "") + ";99300:Z158117"
        self.ns.ResetCandidates()
        self.equip(s5=99001)
        self.assertNotIn("Miner's Vest", self.w.hoverSlot(5))

    def test_weakest_holds_each_piece_to_the_best_to_be_had_for_its_slot(self):
        self.boot()
        self.more_chests()
        self.equip(s5=99001, s16=5191)
        self.open_panel()
        self.assertEqual(self.w.view("Weakest"), "[By slot], By location, Best location, Route, Weakest")
        # The best three chests to be had have 11, 9 and 7 agility, 9 on average,
        # and the shirt's 2 is 22% of that. No other weapon is known for the main
        # hand, so the barb has nothing to be held to, and comes last with no share.
        self.assertEqual(self.w.panelRows().split("\n"), [
            "Plain Shirt | 22% of best | Chest - best upgrade +4.7%",
            "Cruel Barb |  | Main Hand",
        ])
        # A share is how the piece measures up, not a gain or a loss: it is in
        # white, where a gain is green and a loss red.
        self.assertEqual(tuple(self.w.gainColors[1].values()), (1, 1, 1))
        # An empty slot is the weakest of all.
        self.equip(s5=None)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertEqual(self.w.panelRows().split("\n")[0], "Empty | 0% of best | Chest - best upgrade +5.8%")
        # So is an empty main hand.
        self.equip(s5=None, s16=None)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertTrue(self.w.panelRows().split("\n")[1].startswith("Empty | 0% of best | Main Hand"))
        self.equip(s16=5191)
        # The best there is counts among the three: 11 over the mean of 11, 9 and 7.
        self.equip(s5=10399)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertEqual(self.w.panelRows().split("\n")[0], "Blackened Defias Armor | 122% of best | Chest")

    def test_weakest_is_not_thrown_by_gear_made_for_another_spec(self):
        self.boot()
        self.more_chests()
        # Robes a hunter can wear with nothing on them a hunter wants but a
        # little stamina: they score next to nothing, and do not lower the bar.
        for item_id in range(99070, 99080):
            self.item(item_id, name="Robe", stats={"ITEM_MOD_STAMINA_SHORT": 1}, loc="INVTYPE_CHEST",
                      **{"class": 4, "sub": 1})
            self.ns["items"][15] = (self.ns["items"][15] or "") + ";%d:D639" % item_id
        self.ns.ResetCandidates()
        self.equip(s5=10399, s16=5191)
        self.open_panel()
        self.w.view("Weakest")
        self.assertEqual(self.w.panelRows().split("\n")[0], "Blackened Defias Armor | 122% of best | Chest")

    def craftable_vest(self):
        """A leather vest made with Leatherworking, its pattern, and the spell a trainer teaches it by."""
        self.item(99210, name="Stitched Vest", req=15, stats={AGI: 12}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99200, name="Pattern: Stitched Vest", requires="Requires Leatherworking (75)", **{"class": 9, "sub": 1})
        self.ns["crafts"][15] = (self.ns["crafts"][15] or "") + ";99210:C8"
        self.ns["recipes"], self.ns["craftSpells"] = "99200:99210", "5555:99210"

    def test_a_recipe_says_what_the_gear_it_makes_gains_or_loses(self):
        self.boot()
        self.craftable_vest()
        self.equip(s5=99001)
        # Without Leatherworking the pattern says nothing.
        self.assertEqual(self.w.hoverItem(99200), "")
        self.w.known[2108] = True  # Apprentice Leatherworking
        self.ns.ResetUpgrades()
        # The vest's 12 agility over the shirt's 2, as the vest's own tooltip has it,
        # though the pattern asks for more skill than the player has.
        self.assertEqual(self.w.hoverItem(99200), self.w.hoverItem(99210))
        self.assertTrue(self.w.hoverItem(99200).startswith("Beast Mastery upgrade +"))
        # Worse than what is worn: the vest itself, not held, says nothing, but
        # the pattern says what making it would lose.
        self.item(99211, name="Fine Vest", stats={AGI: 30}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99211)
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.assertEqual(self.w.hoverItem(99210), "")
        self.assertTrue(self.w.hoverItem(99200).startswith("Beast Mastery downgrade -"))

    def test_a_profession_is_known_by_its_skill_line_as_forevers_client_lists_it(self):
        self.boot()
        self.craftable_vest()
        self.equip(s5=99001)
        # No rank's spell is known; the skill list has Leatherworking, an entry a table.
        self.lua.execute("""C_SkillInfo = {
            GetSkillLineInfoByID = function() return nil end,
            GetNumSkillLines = function() return 2 end,
            GetSkillLineInfo = function(i)
                return ({ { skillID = 98, name = "Language" }, { skillID = 165, name = "Leatherworking" } })[i]
            end,
        }""")
        self.assertTrue(self.w.hoverItem(99200).startswith("Beast Mastery upgrade +"))

    def test_a_trainers_crafting_spell_says_what_the_gear_it_makes_gains(self):
        self.boot()
        self.craftable_vest()
        self.equip(s5=99001)
        self.w.known[2108] = True
        self.w.trainer[1] = self.lua.table_from({"type": 1, "id": 5555})
        tip = self.lua.globals().GameTooltip
        tip.SetTrainerService(tip, 1)
        made = "\n".join(list(tip.lines.values())[1:])
        self.assertTrue(made.startswith("Beast Mastery upgrade +"))
        self.assertEqual(made, self.w.hoverItem(99210))
        # A service whose tooltip is the piece's own says the same.
        self.w.trainer[1] = self.lua.table_from({"type": 0, "id": 99210})
        tip.SetTrainerService(tip, 1)
        self.assertEqual("\n".join(list(tip.lines.values())[1:]), made)
        # A spell the data does not know: the piece the trainer links is scored.
        self.item(99212, name="Dark Vest", stats={AGI: 12}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.w.trainer[2] = self.lua.table_from({"type": 1, "id": 7777})
        self.w.trainerItems[2] = 99212
        tip.SetTrainerService(tip, 2)
        self.assertEqual("\n".join(list(tip.lines.values())[1:]), made)

    def recipes(self, *rows):
        return self.w.recipes(self.box, self.lua.table_from(list(rows))).split(" | ")

    def test_a_professions_recipes_say_what_the_gear_they_make_gains(self):
        self.boot()
        self.craftable_vest()
        self.equip(s5=99001, s16=2140)
        self.w.known[2108] = True
        vest = self.w.hoverItem(99210).split("\n")[0].split(" ")[-1]
        self.assertTrue(vest.startswith("+"))
        # A spell the data does not know: the piece the client says it makes.
        self.w.products[6666], self.w.products[7777] = 10399, 2140
        self.box = self.lua.globals().world.openProfession()
        # The vest by the data, the armor by the client; the knife is what is worn.
        self.assertEqual(self.recipes("Armor", 5555, 6666, 7777), ["", vest, "+4.7%", ""])
        # Scrolled, the rows are used for others: nothing stays written from before.
        self.assertEqual(self.recipes(7777, "Weapons", 6666), ["", "", "+4.7%"])

    def test_a_folded_header_of_recipes_says_nothing(self):
        self.boot()
        self.equip(s5=99001)
        self.w.products[6666] = 10399
        self.box = self.w.openProfession()
        self.assertEqual(self.recipes("Armor", 6666), ["", "+4.7%"])
        # The header folded: its recipes go, and the rows left say nothing.
        self.assertEqual(self.recipes("Armor", "Weapons"), ["", ""])

    def test_a_recipe_row_fills_in_once_what_it_makes_loads(self):
        self.boot()
        self.equip(s5=99001)
        self.w.products[6666] = 10399
        self.w.loaded[10399] = False
        self.box = self.w.openProfession()
        self.assertEqual(self.recipes(6666), [""])
        self.assertEqual(len(self.w.timers), 0)
        self.w.loaded[10399] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 10399, True)
        self.assertEqual(self.w.rowsWritten(self.box), "+4.7%")

    def test_a_pieces_menu_shows_its_slots_upgrades_alone(self):
        self.boot()
        self.more_chests()
        self.item(99030, name="Stout Helm", stats={AGI: 1}, loc="INVTYPE_HEAD", **{"class": 4, "sub": 2})
        self.equip(s1=99030, s5=99001, s16=5191)
        self.open_panel()
        self.w.view("Weakest")
        # A piece's menu shows that slot's upgrades, every one of them, in By slot.
        self.ns.ShowSlotUpgrades(5)
        panel = self.lua.globals().BetterGearUpgradesPanel
        self.assertEqual(panel.TitleText.text, "Upgrades: Beast Mastery - Chest")
        self.assertEqual([r.split(" | ")[0] for r in self.w.panelRows().split("\n")], [
            "# Chest", "Blackened Defias Armor", "Lavishly Jeweled Ring", "Rockslicer", "Taskmaster Axe"])
        # A tab shows every slot again.
        self.assertEqual(self.w.view("By slot"), "[By slot], By location, Best location, Route, Weakest")
        self.assertEqual(panel.TitleText.text, "Upgrades: Beast Mastery")
        self.assertEqual(self.w.panelRows().split("\n")[0], "# Chest")

    def test_a_slots_upgrades_open_the_gear_tab_of_the_character_panel(self):
        self.boot()
        self.equip(s5=99001, s16=2140)
        self.lua.execute("""
            ToggleCharacter = function(tab) world.toggled = tab; _G[tab]:Show() end
            InCombatLockdown = function() return world.fighting end""")
        panel = self.lua.globals().BetterGearUpgradesPanel
        paperDoll = self.lua.globals().PaperDollFrame
        # The character panel is open on Reputation: its gear tab, which the list hangs from, is hidden.
        paperDoll.shown = False
        self.w.fighting = True
        self.ns.ShowSlotUpgrades(5)
        self.assertIsNone(self.w.toggled)  # not in a fight
        self.w.fighting = False
        self.ns.ShowSlotUpgrades(5)
        self.assertEqual(self.w.toggled, "PaperDollFrame")
        self.assertTrue(paperDoll.shown and panel.shown)
        # On the gear tab already: nothing is opened or closed.
        self.w.toggled = None
        self.ns.ShowSlotUpgrades(5)
        self.assertIsNone(self.w.toggled)

    def journal_search(self, text):
        self.w.journalSearch.text = text
        self.w.journalSearch.scripts.OnTextChanged(self.w.journalSearch)
        self.w.runTimers()  # the search waits for the keys to pause

    def journal_page(self):
        """The journal's page as text, one entry to a line: name | gain | slot | source."""
        journal = self.lua.globals().BetterGearUpgradesJournal
        return [" | ".join((row.name.text, row.gain.text, row.slot.text, row.source.text))
                for row in journal.rows.values() if row.shown]

    def test_journal_browses_all_gear_upgrade_or_not(self):
        self.boot()
        self.more_chests()
        # 1292 is a real level 20 drop from creature 3886, played here as a chest.
        self.item(1292, name="Butcher's Vest", req=20, stats={AGI: 30},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.item(99020, name="Odd Charm", stats={}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.item(5202, name="Corsair's Charm", req=15, stats={}, loc="INVTYPE_TRINKET", **{"class": 4, "sub": 0})
        self.equip(s5=10399, s13=99020, s14=99020)  # the best chest to be had now is on
        name, area = self.ns.npcs[3886].split("^")[:2]
        later = "Area" + area if int(area) > 0 else name
        journal = self.lua.globals().BetterGearUpgradesJournal
        self.assertFalse(journal.shown)
        self.assertEqual(list(self.lua.globals().UISpecialFrames.values()), ["BetterGearUpgradesJournal"])
        self.open_panel()
        self.assertEqual(self.w.panelRows().split(" | ")[0], "# Main Hand\nCruel Barb")
        self.w.click("Browse")
        self.assertTrue(journal.shown)
        # It opens beside the panel, clear of the button that opens it.
        point = list(journal.calls.SetPoint.values())
        self.assertEqual((point[0], point[2]), ("TOPLEFT", "TOPRIGHT"))
        self.assertTrue(self.lua.eval("rawequal")(point[1], self.lua.globals().BetterGearUpgradesPanel))
        # It opens on its first tab, Upgrades.
        self.assertEqual([row.split(" | ")[0] for row in self.journal_page()], ["Butcher's Vest", "Cruel Barb"])
        journal.tabs[2].scripts.OnClick(journal.tabs[2])  # All gear
        chests = [
            "Butcher's Vest | +19 (+8.4%) | Chest | Level 20 - Drop: " + name + ", " + later,
            "Lavishly Jeweled Ring | -2 (-0.9%) | Chest | Drop: Gilnid, Area1581",
            "Rockslicer | -4 (-1.8%) | Chest | Drop: Rhahk'Zor, Area1581",
            "Taskmaster Axe | -6 (-2.7%) | Chest | Drop: Sneed, Area1581",
        ]
        # 5202 is a real Deadmines drop. A trinket that cannot be compared has no number.
        self.assertEqual(self.journal_page(), ["Butcher's Vest | +9.5% | Chest - Level 20 | Drop: Razorclaw the Butcher, Area209", "Lavishly Jeweled Ring | -1% | Chest | Drop: Gilnid, Area1581", "Rockslicer | -2% | Chest | Drop: Rhahk'Zor, Area1581", "Taskmaster Axe | -3% | Chest | Drop: Sneed, Area1581", "Corsair's Charm |  | Trinket | Drop: Edwin VanCleef, Area1581", "Cruel Barb | +1.5% | Main Hand | Drop: Edwin VanCleef, Area1581"])
        self.assertEqual(journal.pageText.text, "Page 1 / 1")
        # The stand-in client names only these slots.
        self.assertEqual(self.w.choose(self.w.journalSlots, "Chest"), "[All slots], Chest, Finger, Trinket, Main Hand")
        self.assertEqual(self.journal_page(), ["Butcher's Vest | +9.5% | Chest - Level 20 | Drop: Razorclaw the Butcher, Area209", "Lavishly Jeweled Ring | -1% | Chest | Drop: Gilnid, Area1581", "Rockslicer | -2% | Chest | Drop: Rhahk'Zor, Area1581", "Taskmaster Axe | -3% | Chest | Drop: Sneed, Area1581"])
        # The tabs choose which of the gear to show.
        journal.tabs[1].scripts.OnClick(journal.tabs[1])
        self.assertEqual(self.journal_page(), ["Butcher's Vest | +9.5% | Chest - Level 20 | Drop: Razorclaw the Butcher, Area209"])
        self.w.choose(self.w.journalSlots, "All slots")
        self.assertEqual([row.split(" | ")[0] for row in self.journal_page()], ["Butcher's Vest", "Cruel Barb"])
        # Upgrades and All gear are the only two: Upgrades already marks a piece for a later level.
        self.assertEqual(len(list(journal.tabs.values())), 2)
        journal.tabs[2].scripts.OnClick(journal.tabs[2])
        self.journal_search("SNEED")
        self.assertEqual(self.journal_page(), ["Taskmaster Axe | -3% | Chest | Drop: Sneed, Area1581"])
        # Hovering an entry shows the item and, in full, where it comes from.
        row = journal.rows[1]
        row.scripts.OnEnter(row)
        tip = self.lua.globals().GameTooltip
        self.assertEqual((tip.shownItem, list(tip.lines.values())), (5194, ["Drop: Sneed, Area1581"]))
        self.journal_search("defias armor")  # what is worn is not listed
        self.assertEqual(self.journal_page(), [])
        self.assertTrue(self.w.shows("Nothing found"))
        self.journal_search("")
        self.equip(s5=99001)  # an open journal follows gear changes
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertIn("Blackened Defias Armor | +4.7% | Chest | Drop: Edwin VanCleef, Area1581",
                      self.journal_page())
        self.w.click("Browse")
        self.assertFalse(journal.shown)

    def test_journal_turns_pages_of_sixteen(self):
        self.boot()
        # Real level 17 gear, played here as chests.
        ids = [int(entry.split(":")[0]) for entry in self.ns["items"][17].split(";")][:20]
        for n, item_id in enumerate(ids):
            self.item(item_id, name="Vest %02d" % n, req=10, stats={AGI: 40 - n},
                      loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=10399, s16=5191)
        self.open_panel()
        self.w.click("Browse")
        journal = self.lua.globals().BetterGearUpgradesJournal
        names = [row.split(" | ")[0] for row in self.journal_page()]
        self.assertEqual(len(names), 16)
        self.assertEqual(names[0], "Vest 00")  # best first
        self.assertEqual(journal.pageText.text, "Page 1 / 2")
        self.assertEqual(journal.previous.calls.SetEnabled[1], False)
        journal.following.scripts.OnClick(journal.following)
        self.assertEqual(journal.pageText.text, "Page 2 / 2")
        self.assertEqual([row.split(" | ")[0] for row in self.journal_page()],
                         ["Vest 16", "Vest 17", "Vest 18", "Vest 19"])
        self.assertEqual(journal.following.calls.SetEnabled[1], False)
        journal.scripts.OnMouseWheel(journal, 1)  # the wheel turns pages too
        self.assertEqual(journal.pageText.text, "Page 1 / 2")
        journal.following.scripts.OnClick(journal.following)
        self.journal_search("vest 0")  # a new search starts from the first page
        self.assertEqual(journal.pageText.text, "Page 1 / 1")
        # Keys in quick succession make one search, for the text as it stands at the pause.
        search = self.w.journalSearch
        for text in ("v", "ve", "vest 19"):
            search.text = text
            search.scripts.OnTextChanged(search)
        self.assertEqual(len(self.journal_page()), 10)  # still "vest 0"
        self.w.runTimers()
        self.assertEqual([row.split(" | ")[0] for row in self.journal_page()], ["Vest 19"])

    def test_quest_in_the_log_says_so_and_comes_first(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.item(1275, name="Deputy Chain Coat", req=19, stats={AGI: 24},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 3})
        self.item(10399, name="Blackened Defias Armor", req=17, stats={AGI: 33},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s16=5191)
        # Arms at 19, agility at 0.59: the shirt is 1.18 and the barb 267.57. The coat is 14.2, the armor 19.5.
        # Arms' weights at this level are rough ones: nothing under 1.7% is named, and percents are whole.
        quest = self.ns.quests[219].split("^")[0]
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))
        self.w.log[219] = "have"
        self.w.fire("QUEST_ACCEPTED")
        # Still the lesser piece, so not the slot's next upgrade, but the route goes by it first.
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))
        self.open_panel()
        self.w.view("Route")
        self.assertEqual(self.w.panelRows().split("\n"), ["# In your quest log (1)", "Deputy Chain Coat | +4% | Quest: Missing In Action, Area44 (in your log)", "# Area1581 (1)", "Blackened Defias Armor | +5% | Drop: Edwin VanCleef, Area1581", "# Total: +5% in 2 locations"])
        self.w.log[219] = "ready"
        self.w.fire("QUEST_LOG_UPDATE")
        self.w.runTimers()  # the log changes in bursts: the open list waits for it to settle
        self.assertEqual(self.w.panelRows().split("\n")[:2], ["# Ready to turn in (1)", "Deputy Chain Coat | +4% | Quest: Missing In Action, Area44 (ready to turn in)"])
        for event in ("QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_LOG_UPDATE"):
            self.assertTrue(self.w.events[event])

    def test_a_quest_in_the_log_is_the_source_named(self):
        self.boot()
        # 2041 is a real reward of 166 The Defias Brotherhood. Here 219 gives it too, and is listed first.
        self.ns["items"][14] = self.ns["items"][14].replace("2041:Q166", "2041:Q219,Q166")
        self.item(2041, name="Tunic of Westfall", req=14, stats={AGI: 40},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        first, second = (self.ns.quests[quest].split("^")[0] for quest in (219, 166))
        self.assertIn("Quest: " + first, self.w.hoverSlot(5))
        self.w.log[166] = "have"
        self.w.fire("QUEST_ACCEPTED")
        self.assertTrue(self.w.hoverSlot(5).endswith("Quest: " + second + ", Area1581 (in your log)"))

    def test_rings_are_one_group_compared_with_the_weaker_ring(self):
        self.boot()
        self.item(1156, name="Lavishly Jeweled Ring", req=15, stats={AGI: 9},
                  loc="INVTYPE_FINGER", **{"class": 4, "sub": 0})
        self.equip(s11=99005, s12=99004, s16=5191, s5=10399)  # the weaker ring is in the second slot
        self.open_panel()
        self.assertEqual(self.w.panelRows(), "# Finger\nLavishly Jeweled Ring | +3.9% | Drop: Gilnid, Area1581")

    def test_panel_groups_by_place_with_the_place_worth_most_first(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        self.more_chests()
        self.item(1275, name="Deputy Chain Coat", req=19, stats={AGI: 40},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 3})
        self.equip(s5=99001, s16=2140)
        quest_name, area = self.ns.quests[219].split("^")[:2]
        quest_place = "Area" + area if int(area) > 0 else quest_name
        self.open_panel()
        self.assertEqual(self.w.view("By location"),
                         "[By slot], By location, Best location, Route, Weakest")
        rows = self.w.panelRows().split("\n")
        # The coat is the best chest, but the Deadmines has a chest and a
        # weapon: it is worth more, and lists only its best chest.
        self.assertEqual([row.split(" | ")[0] for row in rows], [
            "# Area1581 (2)", "Blackened Defias Armor", "Cruel Barb",
            "# " + quest_place + " (1)", "Deputy Chain Coat",
        ])
        self.assertEqual(self.w.view("Best location"),
                         "By slot, [By location], Best location, Route, Weakest")
        rows = self.w.panelRows().split("\n")
        # Every upgrade to be had there worth naming, the lesser chests too, but the total
        # counts only the best chest and the barb, +3.3% and +121%: one chest
        # is worn, not four.
        self.assertEqual([row.split(" | ")[0] for row in rows[:-1]],
                         ["# Area1581 (4)", "Blackened Defias Armor", "Lavishly Jeweled Ring", "Rockslicer",
                          "Cruel Barb"])  # the axe gains too little for Arms' rough weights at 19 to name
        self.assertEqual(rows[-1], "# Total: +124% in 1 location")
        self.w.view("By slot")
        self.assertTrue(self.w.panelRows().startswith("# Chest\nDeputy Chain Coat"))

    def route(self):
        self.open_panel()
        self.w.view("Route")
        return [row.split(" | ")[0] for row in self.w.panelRows().split("\n")]

    def test_route_looks_ahead_goes_in_level_order_and_ends_with_the_total(self):
        self.boot()
        # 1292 is a real level 20 drop from creature 3886, played here as a chest.
        self.item(1292, name="Butcher's Vest", req=20, stats={AGI: 30},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s16=2140)
        name, area = self.ns.npcs[3886].split("^")[:2]
        later = "Area" + area if int(area) > 0 else name
        self.open_panel()
        self.assertNotIn("Butcher's Vest", self.w.panelRows())  # by slot stays at this level
        self.w.click("Upgrades")  # closed again
        # The chest a level on gains far more than the Deadmines one, so the
        # Deadmines is a stop for the weapon alone. Worn: 3. Gained: 2 + 28.
        self.assertEqual(self.route(), ["# Area1581 (1)", "Cruel Barb", "# Area209 - Level 20 (1)", "Butcher's Vest", "# Total: +16% in 2 locations"])

    def test_route_keeps_to_one_place_when_its_piece_is_nearly_the_best(self):
        self.boot()
        self.item(1292, name="Butcher's Vest", req=20, stats={AGI: 12},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001, s16=2140)
        # The vest gains 10, the Deadmines chest 9: near enough to skip a stop.
        self.assertEqual(self.route(), ["# Area1581 (2)", "Blackened Defias Armor", "Cruel Barb", "# Total: +5.8% in 1 location"])
        self.equip(s16=5191)  # an open route follows gear changes
        self.w.fire("PLAYER_EQUIPMENT_CHANGED")
        self.w.runTimers()
        self.assertEqual(self.w.panelRows().split("\n")[-1], "# Total: +5.2% in 1 location")

    def test_quest_in_a_chain_says_how_long_and_how_much_is_left(self):
        self.boot()
        # 2041 is a real reward of 166 The Defias Brotherhood, the end of a chain.
        self.item(2041, name="Tunic of Westfall", req=14, stats={AGI: 40},
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        name, area, _, _, _, before = self.ns.quests[166].split("^")
        before = [int(quest) for quest in before.split(",")]
        self.assertGreater(len(before), 2)
        total = len(before) + 1
        start = "Next upgrade: Tunic of Westfall|r +40 (+19%%)\n  Quest: %s, Area%s (chain of %d, " % (name, area, total)
        self.assertEqual(self.w.hoverSlot(5), "Next upgrade: Tunic of Westfall|r +21%\n  Quest: The Defias Brotherhood, Area1581 (chain of 7, 7 left)")
        self.w.completed[before[0]], self.w.completed[before[1]] = True, True
        self.w.fire("QUEST_TURNED_IN")
        self.assertEqual(self.w.hoverSlot(5), "Next upgrade: Tunic of Westfall|r +21%\n  Quest: The Defias Brotherhood, Area1581 (chain of 7, 5 left)")
        # 219 Missing In Action has nothing before it: no note.
        self.assertEqual(self.ns.quests[219].split("^")[5], "")

    def test_lists_are_made_again_when_a_requirement_may_have_been_met(self):
        self.boot()
        self.item(872, name="Rockslicer", req=15, stats={AGI: 30}, requires="Requires Stormwind - Honored",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))
        self.w["items"][872]["met"] = True
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))  # not asked again
        self.w.fire("UPDATE_FACTION")
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Rockslicer"))
        # A standing can be lost as well.
        self.w["items"][872]["met"] = False
        self.w.fire("UPDATE_FACTION")
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))
        for event in ("SKILL_LINES_CHANGED", "UPDATE_FACTION", "SPELLS_CHANGED"):
            self.assertTrue(self.w.events[event])

    def test_questing_does_not_read_the_gears_tooltips_again(self):
        self.boot()
        self.equip(s16=2140, s5=99001)
        self.open_panel()
        reads = self.w.tooltipReads
        self.assertGreater(reads, 0)
        # Each kill while questing changes the quest log and a reputation.
        self.w.fire("QUEST_LOG_UPDATE")
        self.w.fire("UPDATE_FACTION")
        self.w.runTimers()
        self.assertTrue(self.w.panelRows().startswith("# Chest\nBlackened Defias Armor"))
        self.assertEqual(self.w.tooltipReads, reads)

    def test_off_hand_is_offered_one_handers_but_not_the_main_hands_best(self):
        self.boot(**{"class": "ROGUE", "classID": 4})
        self.item(872, name="Rockslicer", req=15, stats={DPS: 15.0}, loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.equip(s16=2140, s5=10399)
        self.open_panel()
        # The stand-in client has no name for the off hand slot.
        self.assertEqual([row.split(" | ")[0] for row in self.w.panelRows().split("\n")],
                         ["# Main Hand", "Cruel Barb", "Rockslicer", "# ", "Rockslicer"])

    def weapons_on_the_route(self, shield_agility):
        self.boot(**{"class": "WARRIOR", "classID": 1})
        # 872 and 5194 are real Deadmines drops, played here as a two-hander and a shield.
        self.item(872, name="Rockslicer", req=15, stats={DPS: 30.0}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 1})
        self.item(5194, name="Taskmaster Axe", req=15, stats={AGI: shield_agility},
                  loc="INVTYPE_SHIELD", **{"class": 4, "sub": 6})
        self.equip(s16=2140, s5=10399)
        return [name for name in self.route() if name in ("Rockslicer", "Cruel Barb", "Taskmaster Axe")]

    def test_route_holds_weapons_one_way_or_the_other(self):
        # Arms: the two-hander gains more over the knife than the barb and a shield of 50 agility do together.
        self.assertEqual(self.weapons_on_the_route(50), ["Rockslicer"])
        # A shield of 600 agility gains twelve times that: with the barb it beats the two-hander.
        self.assertEqual(self.weapons_on_the_route(600), ["Cruel Barb", "Taskmaster Axe"])

    def test_events_that_come_in_bursts_redraw_the_open_panel_once(self):
        self.boot()
        self.equip(s16=2140, s5=99001)
        # No window that offers gear is open: one that is would be written again as well.
        self.w.questClosed = True
        self.open_panel()
        before = self.w.panelRows()
        self.equip(s16=5191)
        for _ in range(5):
            self.w.fire("BAG_UPDATE_DELAYED")
            self.w.fire("UPDATE_FACTION")
        self.assertEqual(self.w.panelRows(), before)  # not yet
        self.assertEqual(len(self.w.timers), 1)
        self.w.runTimers()
        self.assertNotIn("Cruel Barb", self.w.panelRows())
        self.assertTrue(self.w.hoverSlot(16) == "")  # but an answer asked for is never stale

    def test_an_item_the_client_never_answers_for_stops_being_waited_on(self):
        self.boot()
        self.equip(s16=2140, s5=10399)
        self.w.loaded[5191] = False
        self.open_panel()
        self.assertTrue(self.w.shows("Loading..."))
        self.w.now = 11
        self.w.runTimers()
        self.assertTrue(self.w.shows("No known upgrades"))
        self.assertFalse(self.w.shows("Loading..."))

    def test_an_item_asked_for_later_that_never_comes_stops_being_waited_on(self):
        self.boot()
        self.equip(s16=2140, s5=99001)
        self.w.loaded[5191] = False
        self.open_panel()
        # Five seconds on, the lists are made again and another item is asked for, while the
        # first is still waited on.
        self.w.now = 5
        self.w.loaded[10399] = False
        self.w.fire("QUEST_ACCEPTED")
        self.w.now = 11
        self.w.runTimers()
        self.assertTrue(self.w.shows("Loading..."))  # the second has had six seconds
        self.w.now = 16
        self.w.runTimers()
        self.assertFalse(self.w.shows("Loading..."))

    def test_panel_says_so_when_there_is_nothing(self):
        self.boot()
        self.equip(s16=5191, s5=10399)
        self.open_panel()
        self.assertEqual(self.w.panelRows(), "")
        self.assertTrue(self.w.shows("No known upgrades"))

    def test_panel_fills_in_once_items_load(self):
        self.boot()
        self.equip(s16=2140, s5=10399)
        self.w.loaded[5191] = False
        self.open_panel()
        self.assertTrue(self.w.shows("Loading..."))
        self.w.loaded[5191] = True
        self.w.fire("ITEM_DATA_LOAD_RESULT", 5191, True)
        self.w.runTimers()
        self.assertTrue(self.w.panelRows().startswith("# Main Hand\nCruel Barb"))

    # Data --------------------------------------------------------------

    def test_every_source_in_the_data_resolves(self):
        self.boot()
        missing = self.lua.eval("""function(ns)
            local kinds, missing, items = { Q = ns.quests, V = ns.npcs, D = ns.npcs, O = ns.objects }, 0, 0
            for level, bucket in pairs(ns.items) do
                assert(level >= 1 and level <= 60)
                for _, sources in bucket:gmatch("(%d+):([^;]+)") do
                    items = items + 1
                    for code, id in sources:gmatch("(%a)(%d+)") do
                        if code == "Z" then
                            -- A place: an area, and the level of the least of its creatures.
                            id = tonumber(id)
                            if id < 100 or id % 100 > 63 then missing = missing + 1 end
                        elseif not kinds[code][tonumber(id)] then
                            missing = missing + 1
                        end
                    end
                end
            end
            assert(items > 1000)
            return missing
        end""")(self.ns)
        self.assertEqual(missing, 0)
        # No quest's chain has a quest of the other faction in it.
        quests = {quest: row.split("^") for quest, row in self.ns.quests.items()}
        crossed = [quest for quest, row in quests.items()
                   # One chain for both sides, or the Alliance's and the Horde's.
                   for side, chain in zip(row[2] or "AH", (row[5].split("/") * 2)[:len(row[2] or "AH")])
                   for before in filter(None, chain.split(","))
                   if int(before) in quests and quests[int(before)][2] not in ("", side)]
        self.assertEqual(crossed, [])
        # 117 Tough Jerky: food has a vendor too, but it is not gear.
        self.assertNotRegex(self.ns["items"][1], r"(^|;)117:")


    def test_gear_made_for_the_event_at_the_end_of_the_beta_is_not_offered(self):
        # The data has copies of raid gear and legendaries anyone could wield at level 1, which the
        # creatures of the starting zones dropped for a day: a hammer of them was offered to a
        # character of level 1 as worth thousands of percent.
        self.boot()
        self.item(288900, name="Borrowed Hammer", stats={DPS: 200.0, AGI: 300}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 1})
        self.item(99400, name="Stick", stats={DPS: 3.0, AGI: 30}, loc="INVTYPE_2HWEAPON", **{"class": 2, "sub": 10})
        self.ns["items"][19] = (self.ns["items"][19] or "") + ";288900:D639;99400:D639"
        self.ns.ResetCandidates()
        self.open_panel()
        rows = self.w.panelRows()
        self.assertIn("Stick", rows)
        self.assertNotIn("Borrowed Hammer", rows)

    def test_gear_of_content_yet_to_be_released_is_not_offered(self):
        self.boot()
        self.equip(s16=2140)
        self.assertTrue(self.w.hoverSlot(16).startswith("Next upgrade: Cruel Barb"))
        # The data names raid gear among the unreleased, 22416 Dreadnaught Breastplate of Naxxramas,
        # and the raids themselves: 2717 is Molten Core, kept closed though the simulator's data no
        # longer lists its drops, and 3456 is Naxxramas.
        self.assertIn("22416", self.ns.unreleased.split(","))
        self.assertIn("2717", self.ns.unreleasedZones.split(","))
        self.assertIn("3456", self.ns.unreleasedZones.split(","))
        # Were the barb one of them, it would not be offered.
        self.ns.unreleased = self.ns.unreleased + ",5191"
        self.reload("Upgrades.lua")
        self.assertEqual(self.w.hoverSlot(16), "")
        # Nor is it while the Deadmines, 1581, where it drops, is not open.
        self.boot()
        self.ns.unreleasedZones = self.ns.unreleasedZones + ",1581"
        self.reload("Upgrades.lua")
        self.equip(s16=2140)
        self.assertEqual(self.w.hoverSlot(16), "")

    # Quests of one side, and what a quest or a piece asks ----------------------

    def with_quest(self, row, **world):
        """A chest of 40 agility at 19 from quest 219, the quest's row in the data being this one."""
        self.boot(**world)
        self.ns.quests[219] = row
        self.item(1275, name="Deputy Chain Coat", req=19, stats={AGI: 40}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.ns["items"] = self.lua.table_from({19: "1275:Q219"})
        self.ns.ResetCandidates()

    def test_a_quest_open_to_both_sides_counts_the_chain_of_the_players_own(self):
        # 1370 Stealing Supplies: the Alliance comes to it by two quests, the Horde by one.
        self.boot()
        self.assertEqual(self.ns.quests[1370].split("^")[5], "1382,1384/1368")
        for side, chain in ("Alliance", 3), ("Horde", 2):
            self.with_quest("Supplies^1^^0^15^1382,1384/1368", faction=side)
            self.assertIn(f"(chain of {chain}, {chain} left)", self.w.hoverSlot(5))

    def test_a_quest_that_asks_a_profession_is_offered_to_those_who_have_it(self):
        # 5124 Fiery Plate Gauntlets asks for blacksmithing, 866 Root Samples for herbalism.
        self.boot()
        self.assertEqual(self.ns.quests[5124].split("^")[6], "164")
        self.assertEqual(self.ns.quests[866].split("^")[6], "182")
        self.with_quest("Gauntlets^1^^0^15^^164^")
        self.assertEqual(self.w.hoverSlot(5), "")
        self.w.known[2018] = True
        self.w.fire("SKILL_LINES_CHANGED")
        self.assertIn("Quest: Gauntlets", self.w.hoverSlot(5))
        # One that makes no gear is known by its skill line.
        self.with_quest("Roots^1^^0^15^^182^")
        self.assertEqual(self.w.hoverSlot(5), "")
        self.lua.execute("""C_SkillInfo = { GetSkillLineInfoByID = function(id)
            return id == 182 and { skillID = 182, name = "Herbalism", rank = 1 } or nil end }""")
        self.w.fire("SKILL_LINES_CHANGED")
        self.assertIn("Quest: Roots", self.w.hoverSlot(5))

    def test_gear_that_asks_a_standing_not_earned_is_listed_and_says_so(self):
        self.boot()
        self.equip(s5=99001)
        self.item(872, name="Rockslicer", req=15, stats={AGI: 30}, requires="Requires Stormwind - Honored",
                  loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.open_panel()
        rows = self.w.panelRows().split("\n")
        self.assertEqual(rows[0], "# Chest")
        # It comes where its gain puts it, and takes no place from gear to be had.
        self.assertRegex(rows[1], r"^Rockslicer .*Requires Stormwind - Honored - ")
        self.assertRegex(rows[2], r"^Blackened Defias Armor .*Drop: Edwin VanCleef")
        # The advice for the slot is what can be had, and so is a route.
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Blackened Defias Armor"))
        route = [upgrade[5] for upgrade in self.ns.Route()[0].values()]
        self.assertIn("Blackened Defias Armor", route)
        self.assertNotIn("Rockslicer", route)
        # By location it is listed too, and adds nothing to what a place is worth.
        places = list(self.ns.UpgradesByPlace()[0].values())
        self.assertEqual([(u[5], u.standing) for u in places if u[5] == "Rockslicer"],
                         [("Rockslicer", "Requires Stormwind - Honored")])
        self.assertNotEqual(places[0][5], "Rockslicer")
        self.assertEqual({u[5]: u.lesser for u in self.ns.BestPlace()[0].values() if u[5] != "Cruel Barb"},
                         {"Rockslicer": True, "Blackened Defias Armor": None})
        # Its tooltip says what it will gain, as it does of a level yet to be reached.
        self.assertIn("upgrade +", self.w.hoverItem(872))
        # Once earned it is gear like any other.
        self.w["items"][872]["met"] = True
        self.w.fire("UPDATE_FACTION")
        self.w.runTimers()
        self.assertNotIn("Requires", self.w.panelRows())
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Rockslicer"))

    def test_a_quest_that_asks_a_standing_not_earned_says_so(self):
        # 9034 Dreadnaught Breastplate asks to be honored with the Argent Dawn.
        self.boot()
        self.assertEqual(self.ns.quests[9034].split("^")[7], "529:9000")
        self.with_quest("Cloth^1^^0^15^^^576:9000")
        self.lua.execute("""world.standing = 8999
            C_Reputation = { GetFactionDataByID = function(id)
                return id == 576 and { name = "Timbermaw Hold", currentStanding = world.standing } or nil end }""")
        self.open_panel()
        self.assertIn("Requires Timbermaw Hold - Honored - Quest: Cloth", self.w.panelRows())
        self.assertEqual(self.w.hoverSlot(5), "")
        # Already in the log, it asks nothing more.
        self.w.log[219] = "under way"
        self.w.fire("QUEST_LOG_UPDATE")
        self.assertIn("(in your log)", self.w.hoverSlot(5))
        self.w.log[219] = None
        self.w.standing = 9000
        self.w.fire("UPDATE_FACTION")
        self.w.runTimers()
        self.assertNotIn("Requires", self.w.panelRows())
        self.assertIn("Quest: Cloth", self.w.hoverSlot(5))
        # Another way to the piece that asks no standing is the one to name.
        self.w.standing = 0
        self.ns["items"] = self.lua.table_from({19: "1275:Q219,D639"})
        self.ns.ResetCandidates()
        self.assertIn("Drop: Edwin VanCleef", self.w.hoverSlot(5))

    # Gear made with a profession -------------------------------------------

    def test_crafted_gear_is_offered_to_its_makers_and_to_anyone_when_it_can_be_traded(self):
        # 14139 Mooncloth Shoulders: in the data as made with tailoring, to wear at 56.
        self.assertIn("14139:C11", self.boot_ns_crafts()[56])
        shoulders = dict(name="Mooncloth Shoulders", req=56, stats={AGI: 30}, loc="INVTYPE_SHOULDER",
                         **{"class": 4, "sub": 1})
        self.boot(level=58)
        self.item(14139, bind=2, **shoulders)
        self.assertEqual(self.w.hoverSlot(3),
                         "Next upgrade: Mooncloth Shoulders|r +4.6%\n  Crafted: Tailoring (Binds when equipped)")
        # Any other is for a tailor alone: one that binds when used, to the account, or when picked up.
        for bind in (3, 7, 1):
            self.boot(level=58)
            self.item(14139, bind=bind, **shoulders)
            self.assertEqual(self.w.hoverSlot(3), "")
        self.w.known[3910] = True
        self.w.fire("SKILL_LINES_CHANGED")
        self.w.runTimers()
        self.assertEqual(self.w.hoverSlot(3), "Next upgrade: Mooncloth Shoulders|r +4.6%\n  Crafted: Tailoring")

    def test_below_60_a_spec_is_weighed_as_its_level_was_measured(self):
        self.boot(**{"class": "WARRIOR", "classID": 1})

        def weights(level):
            return self.ns.WeightsFor("WARRIOR", 1, None, level)

        # What was measured at 60 is what it was, and agility is worth an Arms warrior less at 30.
        self.assertEqual(weights(60)[AGI], 1.57)
        self.assertIsNone(weights(60).NONE)
        self.assertLess(weights(30)[AGI], weights(60)[AGI])
        # Between two levels measured a weight is straight from one to the other, and so is the
        # worth of no gear; the last level measured runs on to 60's.
        for stat in (AGI, "MDPS", "NONE"):
            self.assertAlmostEqual(weights(25)[stat], (weights(20)[stat] + weights(30)[stat]) / 2)
        self.assertAlmostEqual(weights(55)[AGI], (weights(50)[AGI] + weights(60)[AGI]) / 2)
        self.assertAlmostEqual(weights(55).NONE, (weights(50).NONE + weights(60).BASE) / 2)
        # Below the first level measured: its weights, and the share of its worth the level has.
        self.assertEqual(weights(10)[AGI], weights(20)[AGI])
        self.assertAlmostEqual(weights(10).NONE, weights(20).NONE / 2)
        # Stamina was not measured, and is worth what it is at 60.
        self.assertEqual(weights(30)["ITEM_MOD_STAMINA_SHORT"], weights(60)["ITEM_MOD_STAMINA_SHORT"])
        # A tank's worth is told by their health at every level: a bear's is a Dire Bear's from 40.
        self.boot(**{"class": "DRUID", "classID": 11})
        self.assertEqual([self.ns.WeightsFor("DRUID", 2, "bear", level).LIFE for level in (39, 40, 60)], [7.5, 9, 9])
        # Only the character's own class is kept: the others' weights are let go.
        self.assertIsNone(self.ns.WeightsFor("WARRIOR", 1, None, 60))
        self.assertEqual(len(list(self.ns.Specs("WARRIOR"))), 0)

    def test_a_level_gained_is_weighed_anew(self):
        # 99001 Plain Shirt: 2 agility, over nothing worn.
        self.boot(level=30)
        self.open_panel()
        before = self.w.hoverItem(99001)
        # The client says the level is gained while it still gives the old one, and the open
        # panel is drawn again: the gear is weighed when it gives the new one.
        self.w.fire("PLAYER_LEVEL_UP", 40)
        self.w.level = 40
        self.w.runTimers()
        after = self.w.hoverItem(99001)
        self.assertNotEqual(after, before)
        self.boot(level=40)
        self.assertEqual(after, self.w.hoverItem(99001))

    def test_gear_of_a_creature_that_is_gone_is_not_offered(self):
        # 289294: the Thunderfury that Super Hogger dropped at the end of the beta, to wear at 1.
        # Item level 45 with nothing to say a level, the data has it for 40; the event is over.
        self.assertIn("289294:D278256", dict(self.ns_items())[40])
        self.boot(level=40)
        self.item(289294, name="Thunderfury, Blessed Blade of the Windseeker", req=1, stats={AGI: 30},
                  loc="INVTYPE_WEAPON", **{"class": 2, "sub": 7})
        self.assertEqual(self.w.hoverSlot(16), "")

    def test_sold_gear_that_asks_no_level_opens_at_the_level_it_is_made_for(self):
        # 226772 Feralheart Sash, of the upgraded dungeon set: item level 65, sold, and asking no
        # level. It was offered to a character of level 1.
        items = dict(self.ns_items())
        self.assertIn("226772:V", items[60])
        self.assertNotIn("226772:V", items[1])

    def ns_items(self):
        self.boot()
        return self.ns["items"].items()

    def boot_ns_crafts(self):
        self.boot()
        return dict(self.ns["crafts"].items())

    # QuestieDB installed -------------------------------------------------

    def read_questie(self):
        """Let the frames pass in which QuestieDB's items are read through."""
        frames = 0
        while len(self.w.timers) > 0:
            self.w.runTimers()
            frames += 1
        return frames

    def slot_at_once(self, slot):
        """A slot's advice with all the time a frame could want: these tests' clock gives it next to none."""
        self.w.stuckClock = True
        text = self.w.hoverSlot(slot)
        self.w.stuckClock = False
        return text

    def test_gear_is_gathered_over_as_many_frames_as_it_takes(self):
        built_from = (ADDON / "Data.lua").read_text(encoding="utf-8").split('ns.questieBuild = ')[1].split('"')[3]
        self.boot(questie=True, questieBuild=built_from)
        self.equip(s5=99001)
        # The clock says each frame's time is soon spent: the gear to look through is not all
        # gathered in the first, and the slot says nothing until it is.
        text, frames = self.w.hoverSlot(5), 0
        self.assertEqual(text, "")
        while not text and frames < 500:
            text, frames = self.w.runTimers(), frames + 1
        self.assertGreaterEqual(frames, 1)
        self.assertTrue(text.startswith("Next upgrade: Blackened Defias Armor"), text)

    def test_questiedb_is_read_in_place_of_the_data_when_it_is_installed(self):
        self.boot(questie=True)
        self.item(99100, name="Tailored Vest", req=12, stats={AGI: 20}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.equip(s5=99001)
        shipped = self.ns["items"]
        # Until its items are read through, the gear is the data's, named as QuestieDB names it.
        self.assertEqual(self.slot_at_once(5),
                         "Next upgrade: Blackened Defias Armor|r +4.7%\n  Drop: Edwin der Echte, Area1581")
        self.assertGreater(self.read_questie(), 2)  # over several frames, not in one
        self.assertFalse(self.lua.eval("rawequal")(self.ns["items"], shipped))
        # An item is listed for the level each faction can first get it.
        self.assertEqual(dict(self.ns["items"].items()),
                         {12: "99100:Q90002,V90010", 14: "99100:Q90002,V90010", 17: "10399:D639", 60: "99102:V90010"})
        # A quest with no zone of its own is where it starts, and its chain is counted.
        self.assertEqual(self.ns.quests[90002], "The Last Vest^14^A^0^14^90000,90001")
        # A quest behind one of a single side is that side's, and each side has its own way.
        self.assertEqual(self.ns.quests[90003], "Theirs^0^A^0^9^90004")
        self.assertEqual(self.ns.quests[90008], "Behind^0^A^0^0^90003,90004")
        self.assertEqual(self.ns.quests[90006], "Either^0^^0^0^90004/90005^164^")
        self.assertEqual(self.ns.quests[90007], "Group^0^^0^0^90000,90004/90000,90005^^529:9000")
        self.assertEqual(self.settled(5), "Next upgrade: Tailored Vest|r +9.5%\n  Quest: The Last Vest, Area14 (chain of 3, 3 left)")

    def settled(self, slot):
        """A slot's tooltip once every piece for it is looked through, however many frames that takes."""
        shown = self.w.hoverSlot(slot)
        for _ in range(50):
            if not self.w.timers:
                break
            shown = self.w.runTimers()
        return shown

    def test_gear_is_read_in_the_background_after_the_game_starts(self):
        # A while after the game starts the gear to look through is read, a few pieces to a
        # frame, so that opening the panel finds it read. What the client does not hold is left.
        self.boot(background=True)
        for n in range(25):
            self.item(99300 + n, name=f"Vest {n}", req=12, stats={AGI: 20 + n}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.w.loaded[99324] = False
        self.ns["items"][15] = ";".join(f"{99300 + n}:D639" for n in range(25))
        self.equip(s5=99001)
        frames = 0
        while self.w.timers and frames < 50:
            self.w.runTimers()
            frames += 1
        self.assertGreater(frames, 2)
        self.assertEqual(list(self.w.requests.values()), [])
        read = self.w.statReads
        self.assertGreater(read, 20)
        self.assertTrue(self.w.hoverSlot(5).startswith("Next upgrade: Vest 23"))
        self.assertLess(self.w.statReads - read, 5)  # the worn piece, and the one not held

    def test_looking_through_gear_is_spread_over_frames(self):
        # With a clock that finds a frame's time used up at every look, a frame looks through a
        # piece or two and leaves the rest for the next: a character at 60 has thousands.
        self.boot(questie=True, questieVersion="0.9.0")
        for n in range(8):
            self.item(99300 + n, name=f"Vest {n}", req=12, stats={AGI: 20 + n}, loc="INVTYPE_CHEST", **{"class": 4, "sub": 2})
        self.ns["items"][15] = ";".join(f"{99300 + n}:D639" for n in range(8))
        self.equip(s5=99001)
        first, frames = self.w.hoverSlot(5), 0
        self.assertNotIn("Vest 7", first)
        while self.w.timers and frames < 50:
            shown, frames = self.w.runTimers(), frames + 1
        self.assertGreater(frames, 2)
        self.assertTrue(shown.startswith("Next upgrade: Vest 7"), shown)

    def test_reading_questiedb_through_is_spread_over_frames_whatever_the_clock_says(self):
        # A clock that never moves must not let one frame read everything: that is a frozen game.
        self.boot(questie=True, many=200, stuckClock=True)
        self.assertGreater(self.read_questie(), 5)
        self.assertEqual(self.ns["items"][17], "10399:D639")

    def test_the_data_is_used_when_questiedb_cannot_be(self):
        # One this was not written for, one that fails, and one older than the data was built from.
        for world in ({"contract": 4}, {"broken": True}, {"questieVersion": "0.9.0"}):
            self.boot(questie=True, **world)
            self.equip(s5=99001)
            shipped = self.ns["items"]
            self.read_questie()
            self.assertTrue(self.lua.eval("rawequal")(self.ns["items"], shipped))
            self.assertEqual(self.slot_at_once(5),
                             "Next upgrade: Blackened Defias Armor|r +4.7%\n  Drop: Edwin VanCleef, Area1581")

    def test_items_are_not_read_from_the_questiedb_the_data_was_built_from(self):
        built_from = (ADDON / "Data.lua").read_text(encoding="utf-8").split('ns.questieBuild = ')[1].split('"')[3]
        self.boot(questie=True, questieBuild=built_from)
        self.equip(s5=99001)
        shipped = self.ns["items"]
        self.assertEqual(self.read_questie(), 0)  # nothing to wait for
        self.assertTrue(self.lua.eval("rawequal")(self.ns["items"], shipped))
        # Its names are still the ones shown: they are in the client's language.
        self.assertEqual(self.slot_at_once(5),
                         "Next upgrade: Blackened Defias Armor|r +4.7%\n  Drop: Edwin der Echte, Area1581")


if __name__ == "__main__":
    unittest.main()
