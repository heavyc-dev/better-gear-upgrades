-- The gain, written as it is on a quest reward: on the rows of the auction
-- house's browse list for each piece there that is an upgrade, and on the
-- rows of a profession's window for each recipe that makes one. Nothing is
-- bid on, bought or made for the player.
--
-- Forever's client has the auction house of the modern game: AuctionHouseFrame,
-- its browse list a ScrollBox, in Blizzard_AuctionHouseUI, which loads when
-- the auction house is first opened.
local _, ns = ...

-- The lists written on: [scrollBox] = { find = function(elementData) that
-- returns the row's link and its itemID, place = function(label, row),
-- look = function() that writes on every row shown again }.
local lists = {}
-- [itemID] = true for a piece on sale that a row waits for the client to
-- link, as one with a random suffix does.
local unlinked = {}

local function Mark(scrollBox, row, elementData)
    local list = lists[scrollBox]
    local link, itemID = list.find(elementData)
    local gain
    if list.shown and not list.shown() then
        -- Turned off in the addon's options: nothing is said.
    elseif link then
        -- An item still loading writes the list again once it has.
        gain = ns.OfferGain(link, list.look)
    elseif itemID then
        unlinked[itemID] = true
    end
    -- A row is used again for other items as the list scrolls or turns a
    -- page: say nothing where there is nothing to say now.
    ns.OfferWrite(row, gain, list.place)
end

-- Write on each row of a list as the list fills it, and on the rows it has now.
-- shown(), if given, says whether the player wants the list written on.
local function Watch(scrollBox, find, place, shown)
    if not scrollBox or lists[scrollBox] then return end
    local function look()
        -- The window may have been closed since.
        if not scrollBox:IsVisible() then return end
        scrollBox:ForEachFrame(function(row, elementData) Mark(scrollBox, row, elementData) end)
    end
    lists[scrollBox] = { find = find, place = place, look = look, shown = shown }
    scrollBox:RegisterCallback(ScrollBoxListMixin.Event.OnInitializedFrame, function(_, row, elementData)
        Mark(scrollBox, row, elementData)
    end, lists[scrollBox])
    look()
end

-- The auction house --------------------------------------------------------

-- The cell of a row that shows the item's name: its icon and its name. The
-- columns are laid out anew as the kind of item browsed changes, so it is
-- looked for each time.
local function NameCell(row)
    if type(row.cells) ~= "table" then return nil end
    for _, cell in ipairs(row.cells) do
        -- Asked for plainly: a frame answers for names of its own through its methods.
        if type(cell) == "table" and rawget(cell, "Icon") and rawget(cell, "Text") then return cell end
    end
end

-- At the right end of the name's column, the name cut short before it,
-- as the client cuts a name too long for its column: a long name would
-- otherwise run under the gain. Where the row has no such cell, at the end
-- of the item's name, clear of the columns to its right.
local function PlaceOnAuction(label, row, text)
    local cell = NameCell(row)
    label:ClearAllPoints()
    if not cell then
        label:SetPoint("RIGHT", row, "RIGHT", -210, 0)
        return
    end
    label:SetPoint("RIGHT", cell, "RIGHT", -2, 0)
    -- Only the name's right end is moved: its left stays by the icon.
    if text then
        cell.Text:SetPoint("RIGHT", label, "LEFT", -4, 0)
    else
        cell.Text:SetPoint("RIGHT", cell, "RIGHT", 1, 0)
    end
end

-- A row of the browse list is one kind of item, by its key. Its link is one
-- of those on sale; until the client has one, an item without a random suffix
-- is the item itself, and one with a suffix waits, since what it is worth
-- depends on the suffix.
local function AuctionItem(list, index)
    local result = list.getEntry and list.getEntry(index)
    local key = result and result.itemKey
    if not key or (key.battlePetSpeciesID or 0) ~= 0 then return nil end
    -- Not every client's auction house links a sample of what is on sale.
    local sample = C_AuctionHouse and C_AuctionHouse.GetItemKeySampleLink
    local link = sample and sample(key)
    if not link and (key.itemSuffix or 0) == 0 then link = "item:" .. key.itemID end
    return link, key.itemID
end

local function HookAuctionHouse()
    local list = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame and AuctionHouseFrame.BrowseResultsFrame.ItemList
    if not list then return end
    Watch(list.ScrollBox, function(index) return AuctionItem(list, index) end, PlaceOnAuction,
        function() return ns.Showing("auction") end)
end

-- A profession's window --------------------------------------------------

-- Forever's client shows every profession, enchanting too, in the
-- Professions window of the modern game, in Blizzard_Professions: its recipes
-- are a tree in a ScrollBox, a header over the recipes of each kind. There is
-- no window of its own for enchanting.

-- At the right end of the recipe's row, clear of the star of a favourite.
local function PlaceOnRecipe(label, row)
    label:SetPoint("RIGHT", row, "RIGHT", -36, 0)
end

-- The piece a row's recipe makes: as the data has it for the spell, or else
-- as the client links what the recipe makes. A header, its recipes shown
-- under it or folded away, has none.
local function Product(node)
    local data = node and node.GetData and node:GetData()
    local recipe = data and data.recipeInfo
    if not recipe then return nil end
    local made = ns.Makes(recipe.recipeID, "spell")
    if made then return select(2, C_Item.GetItemInfo(made)) or ("item:" .. made) end
    local output = C_TradeSkillUI and C_TradeSkillUI.GetRecipeOutputItemData
        and C_TradeSkillUI.GetRecipeOutputItemData(recipe.recipeID)
    if not output then return nil end
    return output.hyperlink or (output.itemID and ("item:" .. output.itemID))
end

local function HookProfessions()
    local list = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.RecipeList
    if not list then return end
    Watch(list.ScrollBox, Product, PlaceOnRecipe)
end

-- Events -----------------------------------------------------------------

-- [addon] = what to hook once the client has loaded it.
local HOOKS = { Blizzard_AuctionHouseUI = HookAuctionHouse, Blizzard_Professions = HookProfessions }

local frame = CreateFrame("Frame")
-- Registering an event this client does not have throws, so each is tried alone.
for _, event in ipairs({ "ADDON_LOADED", "ITEM_KEY_ITEM_INFO_RECEIVED" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, arg)
    if event == "ADDON_LOADED" then
        if HOOKS[arg] then HOOKS[arg]() end
    elseif unlinked[arg] then
        -- The auction house knows more of a piece on sale: perhaps a link.
        -- A page of results brings one of these for each piece on it: each
        -- list is written again once, a frame later, for all of them.
        unlinked[arg] = nil
        for _, list in pairs(lists) do ns.OfferSoon(list.look, 0) end
    end
end)

-- An option has changed: each list open is written again, as it now says.
-- With `soon`, a frame later and once for however many times it is asked: the
-- answers went stale, as they do in bursts.
function ns.RewriteMarket(soon)
    for scrollBox, list in pairs(lists) do
        if not soon then
            list.look()
        elseif scrollBox:IsVisible() then
            ns.OfferSoon(list.look, 0)
        end
    end
end

-- Loaded before this addon, as when another addon asked for it.
for addon, hook in pairs(HOOKS) do
    if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(addon) then hook() end
end
