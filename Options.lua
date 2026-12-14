-- The addon's options, in the game's own Options window, under AddOns. Every
-- one is on until the player turns it off; nothing has to be set.
--   tooltips = the lines on item tooltips, the character panel's slots included
--   auction  = the gain on the rows of the auction house's browse list
-- Kept for the account: what the player wants to see is the same on every
-- character.
local _, ns = ...

local NAME = "Better Gear Upgrades"
local OPTIONS = {
    { key = "tooltips", label = "Show on tooltips",
      tip = "Say on an item's tooltip whether it is an upgrade, and by how much." },
    { key = "auction", label = "Show in the auction house",
      tip = "Write the gain on each upgrade in the auction house's browse list." },
}

-- Asked for each time: the client fills the saved table in after this file
-- has run.
local function Saved()
    BetterGearUpgradesOptions = BetterGearUpgradesOptions or {}
    return BetterGearUpgradesOptions
end

function ns.Showing(key)
    return Saved()[key] ~= false
end

function ns.SetShowing(key, on)
    -- Only what is turned off is kept: an option added later starts on.
    if on then Saved()[key] = nil else Saved()[key] = false end
    if key == "auction" and ns.RewriteMarket then ns.RewriteMarket() end
end

-- Clients without the Settings API get no panel, and every option stays on.
if Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterProxySetting
    and Settings.CreateCheckbox and Settings.RegisterAddOnCategory then
    local category = Settings.RegisterVerticalLayoutCategory(NAME)
    for _, option in ipairs(OPTIONS) do
        local setting = Settings.RegisterProxySetting(category, "BETTERGEARUPGRADES_" .. option.key:upper(),
            Settings.VarType.Boolean, option.label, true,
            function() return ns.Showing(option.key) end,
            function(on) ns.SetShowing(option.key, on) end)
        Settings.CreateCheckbox(category, setting, option.tip)
    end
    Settings.RegisterAddOnCategory(category)
end
