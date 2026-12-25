-- The gear journal: a window of its own for browsing all the gear the player
-- can wear that is to be had now or within the levels a route looks ahead,
-- upgrade or not. Opened by the Browse button on the Upgrades panel.
--
-- It has the Upgrades panel's frame and text colours, and the spellbook's way
-- of turning pages: sixteen entries to a page in two columns, the page arrows
-- at the foot, and tabs down the right edge that choose which of the gear to
-- show. A dropdown picks a slot and a search box looks through names and
-- sources.
local _, ns = ...

local NAME, TITLE = "BetterGearUpgradesJournal", "Gear Journal"
-- The title when the gear is weighed for the second spec: "Gear Journal: Protection".
local SCORED = "%s: %s"
local ALL_SLOTS, NOT_FOUND = "All slots", "Nothing found"
-- A slot's name with the level a piece takes, when that is not yet the
-- player's, written as the Upgrades panel writes a place's: "Chest - Level 21".
local AT_LEVEL = "%s - %s %d"
local LOADING = SEARCH_LOADING_TEXT or "Loading..."
local LEVEL_WORD = LEVEL or "Level"
local PAGE_OF = PAGE_NUMBER_WITH_MAX or "Page %d / %d"
-- How long the keys must rest before a search is made.
local SEARCH_PAUSE = 0.25

-- The spellbook's side tab and page arrows.
local SIDE_TAB = "Interface\\SpellBook\\SpellBook-SkillLineTab"
local ARROW = "Interface\\Buttons\\UI-SpellbookIcon-"
local TITLE_BAR_HEIGHT = 24
-- The page: its left edge, where entries start, and how they are spaced.
local PAGE_LEFT, PAGE_TOP = 14, TITLE_BAR_HEIGHT + 36
local PER_PAGE, COLUMN, LINE = 16, 206, 44
local ROW_WIDTH, ROW_HEIGHT, ICON_SIZE = 200, 40, 36
local FOOT = 26 -- the arrows' height above the frame's bottom edge
-- How far the Upgrades panel's tabs reach past its right edge.
local PANEL_TABS = 36
local WIDTH = PAGE_LEFT * 2 + COLUMN + ROW_WIDTH
local HEIGHT = PAGE_TOP + PER_PAGE / 2 * LINE + FOOT * 2

-- The tabs, top to bottom, the first being the one the journal opens on:
-- name, what it is for, icon, and which gear it keeps. `gain` is negative for
-- a piece worth less than what is worn.
local TABS = {
    { "Upgrades", "Only gear worth more than what you wear, to be had now or within a few levels.",
        "Interface\\Icons\\Spell_ChargePositive",
        function(gain) return gain > 0 end },
    { "All gear", "Everything you can wear, now or within a few levels.", "Interface\\Icons\\INV_Misc_Book_09",
        function() return true end },
}

local journal = CreateFrame("Frame", NAME, UIParent, "BasicFrameTemplateWithInset")
journal:Hide()
journal:SetSize(WIDTH, HEIGHT)
journal:SetPoint("TOPLEFT", 16, -116)
journal:SetToplevel(true)
journal:EnableMouse(true)
journal:SetMovable(true)
journal:SetClampedToScreen(true)
journal:RegisterForDrag("LeftButton")
journal:SetScript("OnDragStart", journal.StartMoving)
-- Until the player drags it somewhere, it opens beside the Upgrades panel.
local placed = false
journal:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    placed = true
end)
if journal.TitleText then journal.TitleText:SetText(TITLE) end
-- Escape closes it, as it does the game's own windows.
tinsert(UISpecialFrames, NAME)

local slots = CreateFrame("DropdownButton", nil, journal, "WowStyle1DropdownTemplate")
slots:SetWidth(150)
slots:SetPoint("TOPRIGHT", -PAGE_LEFT, -TITLE_BAR_HEIGHT - 4)

local search = CreateFrame("EditBox", nil, journal, "SearchBoxTemplate")
search:SetHeight(20)
search:SetPoint("TOPLEFT", PAGE_LEFT + 6, -TITLE_BAR_HEIGHT - 5)
search:SetPoint("RIGHT", slots, "LEFT", -8, 0)
search:SetAutoFocus(false)

local status = journal:CreateFontString(nil, "OVERLAY", "GameFontDisable")
status:SetPoint("CENTER")

local pageText = journal:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
pageText:SetPoint("CENTER", journal, "BOTTOM", 0, FOOT)

-- What is being looked at: the slot, 0 for all of them; the tab; the search
-- text, lower case; the page; the gear that matches, and whether more of it
-- may yet load.
local chosen, tab, wanted, page = 0, 1, "", 1
local list, loading = {}, false

local function RowEnter(row)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(row.itemID)
    -- The page has room for only the start of where a piece comes from.
    GameTooltip:AddLine(row.whence, 1, 1, 1, true)
    GameTooltip:Show()
end

-- An entry on the page, in the fonts of a row of the Upgrades panel: the
-- item's icon, its name, what it gains and the slot it goes in, and where it
-- comes from.
local rows = {}
for index = 1, PER_PAGE do
    local row = CreateFrame("Button", nil, journal)
    local column, line = (index - 1) % 2, math.floor((index - 1) / 2)
    row:SetSize(ROW_WIDTH, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", PAGE_LEFT + column * COLUMN, -PAGE_TOP - line * LINE)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON_SIZE, ICON_SIZE)
    row.icon:SetPoint("LEFT", 2, 0)
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 0)
    row.name:SetPoint("RIGHT")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.gain = row:CreateFontString(nil, "ARTWORK", "GameFontGreenSmall")
    row.gain:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -1)
    row.slot = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    row.slot:SetPoint("LEFT", row.gain, "RIGHT", 4, 0)
    row.slot:SetPoint("RIGHT")
    row.slot:SetJustifyH("LEFT")
    row.slot:SetWordWrap(false)
    row.source = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.source:SetPoint("TOPLEFT", row.gain, "BOTTOMLEFT", 0, -1)
    row.source:SetPoint("RIGHT")
    row.source:SetJustifyH("LEFT")
    row.source:SetWordWrap(false)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnEnter", RowEnter)
    row:SetScript("OnLeave", ns.HideTooltip)
    row:SetScript("OnClick", ns.RowClick)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    rows[index] = row
end

local function Arrow(direction, x)
    local art = ARROW .. direction .. "Page-"
    local button = CreateFrame("Button", nil, journal)
    button:SetSize(32, 32)
    button:SetPoint("CENTER", journal, "BOTTOM", x, FOOT)
    button:SetNormalTexture(art .. "Up")
    button:SetPushedTexture(art .. "Down")
    button:SetDisabledTexture(art .. "Disabled")
    button:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    return button
end
local previous, following = Arrow("Prev", -70), Arrow("Next", 70)

-- Draw the page being looked at.
local function Render()
    local pages = math.max(1, math.ceil(#list / PER_PAGE))
    page = math.max(1, math.min(page, pages))
    for index, row in ipairs(rows) do
        local upgrade = list[(page - 1) * PER_PAGE + index]
        row:SetShown(upgrade ~= nil)
        if upgrade then
            local itemID, gain = upgrade[2], upgrade[6]
            local name, _, quality = C_Item.GetItemInfo(itemID)
            local color = ITEM_QUALITY_COLORS[quality]
            row.itemID, row.slotID = itemID, upgrade[1]
            row.whence = ns.SourceLine(upgrade)
            row.icon:SetTexture(C_Item.GetItemIconByID(itemID))
            row.name:SetText(upgrade.pair or name or upgrade[5])
            if color then
                row.name:SetTextColor(color.r, color.g, color.b)
            else
                row.name:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
            end
            row.gain:SetText(upgrade[3])
            row.gain:SetTextColor((gain < 0 and RED_FONT_COLOR or GREEN_FONT_COLOR):GetRGB())
            local slotName = ns.SLOT_NAME[upgrade[1]]
            row.slot:SetText(upgrade[8] and AT_LEVEL:format(slotName or "", LEVEL_WORD, upgrade[8]) or slotName)
            row.source:SetText(row.whence)
        end
    end
    pageText:SetText(PAGE_OF:format(page, pages))
    previous:SetEnabled(page > 1)
    following:SetEnabled(page < pages)
    -- With nothing looked for, the first tab has no upgrades to show, as the
    -- Upgrades panel says it; a search or a slot chosen found nothing.
    local none = (tab == 1 and wanted == "" and chosen == 0) and ns.NO_UPGRADES or NOT_FOUND
    status:SetText(#list > 0 and "" or (loading and LOADING or none))
end

local function Contains(text)
    return text and text:lower():find(wanted, 1, true) ~= nil
end

-- The chosen slot and tab, and the item's name or source for a search. The
-- two rings are one choice, and so are the two trinkets.
local function Matches(slot, upgrade)
    if chosen ~= 0 and slot ~= chosen and slot ~= ns.PAIRED[chosen] then return false end
    if not TABS[tab][4](upgrade[5]) then return false end
    -- A pair of weapons is listed under both names: see ns.HandPair.
    return wanted == "" or Contains(upgrade[4]) or Contains(upgrade.pair) or Contains(upgrade[3]) or Contains(upgrade.standing)
end

-- Gather the gear again and draw it. `first`: what is looked for changed, so
-- start again from the first page.
local function Refresh(first)
    wanted = search:GetText():lower()
    -- For the spec the panel's lists are for, and named when that is the second.
    local spec, second = ns.ListedSpec()
    if journal.TitleText then journal.TitleText:SetText(second and SCORED:format(TITLE, spec) or TITLE) end
    list, loading = ns.Listed(ns.AllUpgrades, math.huge, Matches, "all", true, true)
    if first then page = 1 end
    Render()
end

local function Turn(by)
    page = page + by
    Render()
end
previous:SetScript("OnClick", function() Turn(-1) end)
following:SetScript("OnClick", function() Turn(1) end)
journal:EnableMouseWheel(true)
journal:SetScript("OnMouseWheel", function(_, delta) Turn(delta > 0 and -1 or 1) end)

journal:SetScript("OnShow", function() Refresh() end)
-- Typing gathers the gear again once the keys pause, not on every key.
local typed = 0
search:HookScript("OnTextChanged", function()
    typed = typed + 1
    local this = typed
    C_Timer.After(SEARCH_PAUSE, function()
        if this == typed then Refresh(true) end
    end)
end)

local function IsChosen(slot)
    return chosen == slot
end
local function Choose(slot)
    chosen = slot
    Refresh(true)
end
slots:SetupMenu(function(_, root)
    root:CreateRadio(ALL_SLOTS, IsChosen, Choose, 0)
    for _, slot in ipairs(ns.GEAR_SLOTS) do
        if ns.SLOT_NAME[slot] then root:CreateRadio(ns.SLOT_NAME[slot], IsChosen, Choose, slot) end
    end
end)

-- The tabs, hanging off the right edge as the spellbook's do.
local tabs = {}
for index, entry in ipairs(TABS) do
    local button = CreateFrame("CheckButton", nil, journal)
    button:SetSize(32, 32)
    button:SetPoint("TOPLEFT", journal, "TOPRIGHT", 0, -PAGE_TOP - (index - 1) * 40)
    local back = button:CreateTexture(nil, "BACKGROUND")
    back:SetTexture(SIDE_TAB)
    back:SetSize(64, 64)
    back:SetPoint("TOPLEFT", -3, 11)
    button:SetNormalTexture(entry[3])
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button:SetCheckedTexture("Interface\\Buttons\\CheckButtonHilight")
    local checked = button:GetCheckedTexture()
    if type(checked) == "table" and checked.SetBlendMode then checked:SetBlendMode("ADD") end
    button:SetChecked(index == tab)
    button:SetScript("OnClick", function()
        tab = index
        for other, otherButton in ipairs(tabs) do otherButton:SetChecked(other == index) end
        Refresh(true)
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(entry[1])
        GameTooltip:AddLine(entry[2], 1, 1, 1, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", ns.HideTooltip)
    tabs[index] = button
end

-- For the tests, which read the page as the player would.
journal.rows, journal.tabs, journal.pageText = rows, tabs, pageText
journal.previous, journal.following = previous, following

function ns.ToggleJournal()
    if not journal:IsShown() and not placed then
        -- Clear of the panel, of the tabs down its right edge, and of the
        -- button that opens it.
        journal:ClearAllPoints()
        journal:SetPoint("TOPLEFT", BetterGearUpgradesPanel, "TOPRIGHT", PANEL_TABS, 0)
    end
    journal:SetShown(not journal:IsShown())
end

-- Redraw an open journal. loadedOnly: as ns.RefreshPanel.
function ns.RefreshJournal(loadedOnly)
    if journal:IsVisible() and (loading or not loadedOnly) then Refresh() end
end

function ns.JournalIsLoading()
    return loading and journal:IsVisible()
end
