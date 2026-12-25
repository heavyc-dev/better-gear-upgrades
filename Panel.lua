-- The Upgrades panel: one list of upgrades, docked to the character panel and
-- opened by a button in its title bar. Tabs down its right edge, as the
-- journal's and the spellbook's, choose what it shows: every slot's best few,
-- the same by the location they come from, all there is at the one best
-- location, a route to every slot, or what is worn, weakest first. A dropdown holds the spec to
-- score as and a second to hear about on tooltips, which the lists can be
-- turned to. Its Browse button opens the journal, which is where gear is
-- searched. Built from the game's own frame, list, dropdown, button and font
-- templates.
local _, ns = ...

local TITLE, NONE = "Upgrades", "No known upgrades"
ns.NO_UPGRADES = NONE
-- The panel's title once it knows the spec it scores for: "Upgrades: Arms".
local SCORED = "%s: %s"
local BROWSE = "Browse"
local LOADING = SEARCH_LOADING_TEXT or "Loading..."
local LEVEL_WORD = LEVEL or "Level"
-- What the list can show, in the order of the tabs, top to bottom: name, what
-- it is for, and icon.
local BY_SLOT, BY_PLACE, BEST_PLACE, ROUTE, WEAKEST = 1, 2, 3, 4, 5
local VIEWS = {
    { "By slot", "The best three upgrades for every slot.", "Interface\\Icons\\INV_Chest_Chain_05" },
    { "By location", "Upgrades by where they come from, the location worth the most first.",
        "Interface\\Icons\\INV_Misc_Map_01" },
    { "Best location", "The one location worth the most to you now, with every upgrade to be had there.",
        "Interface\\Icons\\INV_Misc_Spyglass_03" },
    { "Route", "Every slot that can be improved now or within three levels, in the order to go.",
        "Interface\\Icons\\Ability_Mount_RidingHorse" },
    { "Weakest", "What you wear, weakest first: each piece as a share of the best three you can get for its"
        .. " slot at your level, with what the best upgrade for the slot gains.", "Interface\\Icons\\Ability_Warrior_Sunder" },
}
-- The dropdown, each opening a list of the class's specs: the one everything
-- is scored as, which is the one the talents make unless another is chosen,
-- and a second, which tooltips say a piece is an upgrade for.
local SPECS, SCORE_AS, AUTO, ALSO_FOR, NO_SECOND = "Specs", "Score as", "Auto (%s)", "Also show for", "None"
-- Above them all once there is a second spec, one for each of the two: which
-- the lists are for, here and in the journal.
local LIST_FOR = "For %s"
-- Under the best location or a route: what it gains in all, and how many
-- locations it takes.
local TOTAL, TOTAL_ONE = "Total: %s in %d locations", "Total: %s in 1 location"
local PANEL_WIDTH, ROW_HEIGHT, HEADER_HEIGHT, ICON_SIZE = 320, 40, 24, 32
local TOP_PER_SLOT = 3
-- One slot's upgrades, asked for from a piece's menu: as many as this.
local ONE_SLOT = 10
-- The menu on a piece of gear, or on an empty slot: its one entry.
local SHOW_SLOT = "Show upgrades for this slot"
local TITLE_BAR_HEIGHT = 24
-- A tab whose left edge is within this of the frame's right edge is a side tab.
local SIDE_TAB_TOLERANCE = 12
-- The panel's own tabs: the spellbook's side tab, and how they are spaced.
local SIDE_TAB = "Interface\\SpellBook\\SpellBook-SkillLineTab"
local TABS_TOP, TAB_SPACING = TITLE_BAR_HEIGHT + 36, 40

-- The game's own name for each inventory slot.
local SLOT_NAME = {
    HEADSLOT, NECKSLOT, SHOULDERSLOT, nil, CHESTSLOT, WAISTSLOT, LEGSSLOT, FEETSLOT, WRISTSLOT, HANDSSLOT,
    FINGER0SLOT, FINGER1SLOT, TRINKET0SLOT, TRINKET1SLOT, BACKSLOT, MAINHANDSLOT, SECONDARYHANDSLOT, RANGEDSLOT,
}
ns.SLOT_NAME = SLOT_NAME

local panel = CreateFrame("Frame", "BetterGearUpgradesPanel", PaperDollFrame, "BasicFrameTemplateWithInset")
panel:SetWidth(PANEL_WIDTH)
panel:EnableMouse(true)
panel:Hide()
if panel.TitleText then panel.TitleText:SetText(TITLE) end

-- Dock to the character panel's right edge, past any of its tabs that hang
-- off that edge. Where the tabs sit differs between interfaces, so this is
-- measured each time the panel opens.
local function Dock()
    local edge, overhang, index = CharacterFrame:GetRight(), 0, 1
    local tab = _G["CharacterFrameModeTab" .. index]
    while tab do
        local left, right = tab:GetLeft(), tab:GetRight()
        if edge and left and tab:IsShown() and left >= edge - SIDE_TAB_TOLERANCE and right - edge > overhang then
            overhang = right - edge
        end
        index = index + 1
        tab = _G["CharacterFrameModeTab" .. index]
    end
    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", overhang, 0)
    panel:SetPoint("BOTTOMLEFT", CharacterFrame, "BOTTOMRIGHT", overhang, 0)
end

-- Laid out from the panel's own edges, below its title bar: the dropdown of
-- specs, and the journal's button.
local specs = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
specs:SetWidth(150)
specs:SetPoint("TOPLEFT", 12, -TITLE_BAR_HEIGHT - 4)

local browse = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
browse:SetSize(80, 22)
browse:SetPoint("TOPRIGHT", -10, -TITLE_BAR_HEIGHT - 4)
browse:SetText(BROWSE)
browse:SetScript("OnClick", function() ns.ToggleJournal() end)

local function RowEnter(row)
    -- An empty slot has no item to show.
    if not (row.link or row.itemID) then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    -- A piece in the bags is that very piece, with its suffix and enchants.
    if row.link then
        GameTooltip:SetHyperlink(row.link)
    else
        GameTooltip:SetItemByID(row.itemID)
    end
    -- The row has no room for a standing and where the piece comes from too.
    if row.standing then GameTooltip:AddLine(row.source:GetText(), 1, 1, 1, true) end
    GameTooltip:Show()
end

-- What a row of gear does when the mouse leaves it and when it is clicked,
-- here and in the journal.
function ns.HideTooltip()
    GameTooltip:Hide()
end

-- Shift-click links the item in chat and Ctrl-click previews it, as on any item.
-- Right-click opens the menu for the row's slot: see ns.SlotMenu.
function ns.RowClick(row, button)
    if button == "RightButton" then
        if row.slotID then ns.SlotMenu(row, row.slotID, row.name and row.name:GetText()) end
        return
    end
    local link = row.link
    if not link and row.itemID then _, link = C_Item.GetItemInfo(row.itemID) end
    if link then HandleModifiedItemClick(link) end
end

local function BuildRow(row)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON_SIZE, ICON_SIZE)
    row.icon:SetPoint("LEFT", 2, 0)
    row.gain = row:CreateFontString(nil, "ARTWORK", "GameFontGreenSmall")
    row.gain:SetPoint("TOPRIGHT", -4, -6)
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, -2)
    row.name:SetPoint("RIGHT", row.gain, "LEFT", -4, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.source = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.source:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6, 2)
    row.source:SetPoint("RIGHT", -4, 0)
    row.source:SetJustifyH("LEFT")
    row.source:SetWordWrap(false)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnEnter", RowEnter)
    row:SetScript("OnLeave", ns.HideTooltip)
    row:SetScript("OnClick", ns.RowClick)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
end

local function FillRow(row, upgrade)
    if not row.icon then BuildRow(row) end
    local itemID, gain, source = upgrade[2], upgrade[3], ns.SourceLine(upgrade)
    local name, quality
    if upgrade[10] or itemID then name, _, quality = C_Item.GetItemInfo(upgrade[10] or itemID) end
    local color = ITEM_QUALITY_COLORS[quality]
    row.itemID, row.link, row.slotID, row.standing = itemID, upgrade[10], upgrade[1], upgrade.standing
    -- An empty slot, in the Weakest list, shows the slot's own empty art.
    row.icon:SetTexture(upgrade.icon or (itemID and C_Item.GetItemIconByID(itemID)))
    -- A row is used again for other items: every part of it is set each time.
    -- Two pieces for the two hands are named together.
    row.name:SetText(upgrade.pair or name or upgrade[5])
    if color then
        row.name:SetTextColor(color.r, color.g, color.b)
    else
        row.name:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
    end
    row.gain:SetText(gain)
    -- In Weakest the number is how a worn piece measures up, not what it gains
    -- or loses: white, where a gain is green and a loss red.
    local gainColor = upgrade[6] < 0 and RED_FONT_COLOR or GREEN_FONT_COLOR
    if upgrade.share then gainColor = HIGHLIGHT_FONT_COLOR end
    row.gain:SetTextColor(gainColor:GetRGB())
    row.source:SetText(source)
end

-- A line of text above or below upgrades: a slot's name, a place's name and
-- how many upgrades are there, or a total.
local function FillHeader(header, element)
    if not header.label then
        header.label = header:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        header.label:SetPoint("BOTTOMLEFT", 4, 3)
    end
    header.label:SetText(element.count and (element.header .. " (" .. element.count .. ")") or element.header)
end

-- The list holds two kinds of element: { header = text } and an entry of
-- ns.AllUpgrades.
local scrollBox = CreateFrame("Frame", nil, panel, "WowScrollBoxList")
scrollBox:SetPoint("TOPLEFT", 8, -TITLE_BAR_HEIGHT - 32)
scrollBox:SetPoint("BOTTOMRIGHT", -26, 8)
local scrollBar = CreateFrame("EventFrame", nil, panel, "MinimalScrollBar")
scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, 0)
scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 0)
local view = CreateScrollBoxListLinearView()
view:SetElementExtentCalculator(function(_, element)
    return element.header and HEADER_HEIGHT or ROW_HEIGHT
end)
view:SetElementFactory(function(factory, element)
    if element.header then
        factory("Frame", FillHeader)
    else
        factory("Button", FillRow)
    end
end)
ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)

-- The level a piece takes, when that is not yet the player's: "Level 21".
local function LevelOf(upgrade)
    return upgrade[8] and (LEVEL_WORD .. " " .. upgrade[8])
end

-- Fill the list by slot: each slot's name over its upgrades.
local function ShowBySlot(list)
    local elements, last = {}, nil
    for _, upgrade in ipairs(list) do
        local slot = SLOT_NAME[upgrade[1]] or ""
        if slot ~= last then
            last = slot
            elements[#elements + 1] = { header = slot }
        end
        elements[#elements + 1] = upgrade
    end
    scrollBox:SetDataProvider(CreateDataProvider(elements), ScrollBoxConstants.RetainScrollPosition)
end

-- Fill the list by place: each place's name and how many upgrades it has over
-- them, and after the last, with `total`, what they all gain. On a route a
-- place is named with the level it takes. Where a route has two pieces for a
-- slot, a reward to turn in now and a better piece to go and get, the total
-- counts the better. So it does at the best location, where a lesser piece for
-- a slot is listed too but only the best is counted.
local function ShowByPlace(list, total)
    local elements, last, header, best, seen, places = {}, nil, nil, {}, {}, 0
    for _, upgrade in ipairs(list) do
        local place, level = upgrade[7], LevelOf(upgrade)
        local stop = level and (place .. " - " .. level) or place
        if stop ~= last then
            last = stop
            header = { header = stop, count = 0 }
            elements[#elements + 1] = header
        end
        -- A place is one place however many levels send the player back.
        if not seen[place] then
            seen[place] = true
            places = places + 1
        end
        header.count = header.count + 1
        if not upgrade.lesser then best[upgrade[1]] = math.max(best[upgrade[1]] or 0, upgrade[6]) end
        elements[#elements + 1] = upgrade
    end
    if total and #list > 0 then
        local gain = 0
        for _, most in pairs(best) do gain = gain + most end
        elements[#elements + 1] = {
            header = (places == 1 and TOTAL_ONE or TOTAL):format(ns.Listed(ns.GainText, gain), places),
        }
    end
    scrollBox:SetDataProvider(CreateDataProvider(elements), ScrollBoxConstants.RetainScrollPosition)
end

local status = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
status:SetPoint("CENTER")

-- True while the list on screen may still improve as items load.
local loading = false

-- By slot until a tab says otherwise; not remembered.
local shown = BY_SLOT
-- The one slot By slot is showing, when a piece's menu asked for it, until a
-- tab is chosen. A ring is either ring, and a trinket either trinket.
local onlySlot
local function SlotGroup(slot)
    return (slot == 12 and 11) or (slot == 14 and 13) or slot
end
local function InOnlySlot(slot)
    return SlotGroup(slot) == SlotGroup(onlySlot)
end

-- Fill the list with what is worn, weakest first, as ns.Weakest has it.
local function ShowWeakest(list)
    scrollBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
end

-- The panel lists upgrades as the tabs say: each slot's best few; each
-- location's best piece for each slot; every upgrade at the one best location; a
-- route, in the order to go; or what is worn, weakest first. Best location and
-- the route end with what they gain in all.
local function Refresh()
    -- The title says which spec the numbers are scored for.
    local spec = ns.ListedSpec()
    local title = spec and SCORED:format(TITLE, spec) or TITLE
    -- One slot's upgrades say so: "Upgrades: Arms - Wrist".
    if onlySlot and shown == BY_SLOT then title = title .. " - " .. (SLOT_NAME[onlySlot] or "") end
    if panel.TitleText then panel.TitleText:SetText(title) end
    local list
    if shown == WEAKEST then
        list, loading = ns.Listed(ns.Weakest)
    elseif shown == ROUTE then
        list, loading = ns.Listed(ns.Route)
    elseif shown == BEST_PLACE then
        list, loading = ns.Listed(ns.BestPlace)
    elseif shown == BY_PLACE then
        list, loading = ns.Listed(ns.UpgradesByPlace)
    else
        if onlySlot then
            list, loading = ns.Listed(ns.AllUpgrades, ONE_SLOT, InOnlySlot, nil, true, true)
        else
            list, loading = ns.Listed(ns.AllUpgrades, TOP_PER_SLOT, nil, nil, true, true)
        end
    end
    if shown == WEAKEST then
        ShowWeakest(list)
    elseif shown == BY_SLOT then
        ShowBySlot(list)
    else
        ShowByPlace(list, shown ~= BY_PLACE)
    end
    status:SetText(#list > 0 and "" or (loading and LOADING or NONE))
end

panel:SetScript("OnShow", function()
    Dock()
    Refresh()
end)

-- The spec chosen to score as, or as the second: a key of ns.Specs, or false
-- for what the menu offers first, the talents' own and none.
local function IsSpec(choice)
    return ns.DB()[choice[1]] == (choice[2] or nil)
end
local function SetSpec(choice)
    ns.DB()[choice[1]] = choice[2] or nil
    -- A list for the second spec goes back to the spec played.
    ns.ListSecond(false)
    ns.ResetWeights()
    ns.ResetUpgrades()
    Refresh()
    ns.RefreshJournal()
end
-- Whether the lists, here and in the journal, are for the second spec.
local function IsFor(second)
    return select(2, ns.ListedSpec()) == second
end
local function ListFor(second)
    ns.ListSecond(second)
    Refresh()
    ns.RefreshJournal()
    scrollBox:ScrollToBegin()
end
specs:SetupMenu(function(_, root)
    -- With a second spec, the lists can be turned to it: "For Protection".
    local second = ns.SecondSpec()
    if second then
        root:CreateRadio(LIST_FOR:format(ns.ScoredAs()), IsFor, ListFor, false)
        root:CreateRadio(LIST_FOR:format(second), IsFor, ListFor, true)
        root:CreateDivider()
    end
    local choices, auto = ns.SpecChoices()
    if #choices == 0 then return end
    for _, menu in ipairs({ { SCORE_AS, "spec", AUTO:format(auto) }, { ALSO_FOR, "second", NO_SECOND } }) do
        local list = root:CreateButton(menu[1])
        list:CreateRadio(menu[3], IsSpec, SetSpec, { menu[2], false })
        for _, spec in ipairs(choices) do list:CreateRadio(spec.name, IsSpec, SetSpec, { menu[2], spec.key }) end
    end
end)
-- The button names what it holds: the spec is in the panel's title.
if specs.SetSelectionText then
    specs:SetSelectionText(function() return SPECS end)
end

-- The tabs, hanging off the right edge as the journal's do.
local tabs = {}
for index, entry in ipairs(VIEWS) do
    local button = CreateFrame("CheckButton", nil, panel)
    button:SetSize(32, 32)
    button:SetPoint("TOPLEFT", panel, "TOPRIGHT", 0, -TABS_TOP - (index - 1) * TAB_SPACING)
    local back = button:CreateTexture(nil, "BACKGROUND")
    back:SetTexture(SIDE_TAB)
    back:SetSize(64, 64)
    back:SetPoint("TOPLEFT", -3, 11)
    button:SetNormalTexture(entry[3])
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button:SetCheckedTexture("Interface\\Buttons\\CheckButtonHilight")
    local checked = button:GetCheckedTexture()
    if type(checked) == "table" and checked.SetBlendMode then checked:SetBlendMode("ADD") end
    button:SetChecked(index == shown)
    button.view = entry[1]
    button:SetScript("OnClick", function()
        shown, onlySlot = index, nil
        for other, otherButton in ipairs(tabs) do otherButton:SetChecked(other == index) end
        Refresh()
        scrollBox:ScrollToBegin()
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
-- For the tests, which pick a tab as the player would.
panel.tabs = tabs

-- Open the panel on one slot's upgrades, the best ONE_SLOT of them, in the By
-- slot list. The character panel opens on its gear tab with it when it is
-- closed or on another tab, such as Reputation, unless in a fight, when the
-- game does not let it.
function ns.ShowSlotUpgrades(slot)
    if not PaperDollFrame:IsVisible() then
        if InCombatLockdown and InCombatLockdown() then return end
        ToggleCharacter("PaperDollFrame")
    end
    shown, onlySlot = BY_SLOT, slot
    for index, tab in ipairs(panel.tabs) do tab:SetChecked(index == BY_SLOT) end
    if panel:IsShown() then Refresh() else panel:Show() end
    scrollBox:ScrollToBegin()
end

-- The menu on a piece of gear, worn or listed, or on an empty slot: its name,
-- and the one thing to do, show that slot's upgrades.
function ns.SlotMenu(owner, slot, title)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return ns.ShowSlotUpgrades(slot) end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle(title or SLOT_NAME[slot] or "")
        root:CreateButton(SHOW_SLOT, function() ns.ShowSlotUpgrades(slot) end)
    end)
end

-- Right-click on a slot of the character panel opens that menu, unless what
-- is in the slot has a use, which right-click is for: a trinket to set off.
-- Nor while the click is for something else: a sharpening stone or an enchant
-- waiting for the piece it goes on, an item on the cursor, a repair.
local function SlotClicked(button, mouse)
    if mouse ~= "RightButton" or IsModifiedClick() then return end
    if (SpellIsTargeting and SpellIsTargeting()) or (CursorHasItem and CursorHasItem())
        or (InRepairMode and InRepairMode()) then
        return
    end
    local slot = button:GetID()
    if not SLOT_NAME[slot] then return end
    local link = GetInventoryItemLink("player", slot)
    if link and C_Item.GetItemSpell(link) then return end
    ns.SlotMenu(button, slot, link and C_Item.GetItemInfo(link) or SLOT_NAME[slot])
end
local SLOT_BUTTONS = {
    "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet", "Finger0", "Finger1",
    "Trinket0", "Trinket1", "MainHand", "SecondaryHand", "Ranged",
}
for _, name in ipairs(SLOT_BUTTONS) do
    local button = _G["Character" .. name .. "Slot"]
    if button then button:HookScript("OnClick", SlotClicked) end
end

-- Redraw the open lists. loadedOnly: items finished loading, which matters
-- only to a list that is waiting for some.
function ns.RefreshPanel(loadedOnly)
    if panel:IsVisible() and (loading or not loadedOnly) then Refresh() end
    ns.RefreshJournal(loadedOnly)
end

function ns.PanelIsLoading()
    return (loading and panel:IsVisible()) or ns.JournalIsLoading()
end

local toggle = CreateFrame("Button", nil, PaperDollFrame, "UIPanelButtonTemplate")
toggle:SetSize(80, 20)
toggle:SetText(TITLE)
-- In the title bar beside the close button, clear of the tabs along the
-- bottom, and above the title bar's own art. Where the close button has no
-- name of its own, the title bar's corner does.
local closeButton = CharacterFrameCloseButton or CharacterFrame.CloseButton
if closeButton then
    toggle:SetPoint("RIGHT", closeButton, "LEFT", -2, 0)
    toggle:SetFrameLevel(closeButton:GetFrameLevel() + 1)
else
    toggle:SetPoint("TOPRIGHT", CharacterFrame, "TOPRIGHT", -30, -1)
end
toggle:SetScript("OnClick", function() panel:SetShown(not panel:IsShown()) end)
