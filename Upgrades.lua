-- Finds the gear the player can go and get, slot by slot; groups it by where
-- it comes from; and plans a route to every slot.
local _, ns = ...

-- How many levels back to look. Older gear rarely beats what is worn, and
-- every level looked at is more items for the client to load and to look
-- through.
local LEVEL_WINDOW = 5
local DROP_LEVEL_SLACK = 3
-- How many levels past the player's own a route looks.
local LOOK_AHEAD = 3
-- A route takes a piece from a place it already visits when the piece gains
-- at least this share of the best there is for the slot.
local NEAR_BEST = 0.8
-- After a quest that has others to do first: how many quests that makes with
-- it, and how many of them are still to do.
local CHAIN = "chain of %d, %d left"
-- How long the client is given to answer for an item before the lists stop
-- waiting for it.
local LOAD_TIMEOUT = 10
local MAINHAND, OFFHAND, LAST_GEAR_SLOT = 16, 17, 18
ns.LAST_GEAR_SLOT = LAST_GEAR_SLOT
-- Gear that is nearer than a trip: a piece already in the bags, one in the
-- bank, and the reward of a quest the player already has. How near it is,
-- what is said after a quest's name, and the stop it makes on the way.
-- Nearer is the smaller number.
local OWNED, BANKED, READY, HELD = 0, 1, 2, 3
local NEAR_NOTE = { [READY] = "ready to turn in", [HELD] = "in your log" }
local NEAR_PLACE = { [OWNED] = "In your bags", [BANKED] = "In your bank", [READY] = "Ready to turn in",
    [HELD] = "In your quest log" }
-- For the weapon in the off hand, when the two worn do better changing hands.
local IN_OFF_HAND = "In your off hand"
local NumSlots = C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots
local BagLink = C_Container and C_Container.GetContainerItemLink or GetContainerItemLink
local LAST_BAG = NUM_BAG_SLOTS or 4
local IsOnQuest = C_QuestLog.IsOnQuest
local IsComplete = C_QuestLog.IsComplete or C_QuestLog.ReadyForTurnIn

local _, _, classID = UnitClass("player")
local classBit = 2 ^ (classID - 1)
local faction = UnitFactionGroup("player") == "Horde" and "H" or "A"

-- The game's own words for each kind of source.
local LABEL = {
    Q = BATTLE_PET_SOURCE_2 or "Quest",
    V = BATTLE_PET_SOURCE_3 or "Vendor",
    D = BATTLE_PET_SOURCE_1 or "Drop",
    O = BATTLE_PET_SOURCE_1 or "Drop",
    C = BATTLE_PET_SOURCE_4 or "Crafted",
}
-- The professions that make gear, by the number the data has for each, with
-- the spell of each of its ranks: Apprentice to Artisan.
local PROFESSION = {
    [1] = { 2259, 3101, 3464, 11611 },    -- Alchemy
    [2] = { 2018, 3100, 3538, 9785 },     -- Blacksmithing
    [3] = { 7411, 7412, 7413, 13920 },    -- Enchanting
    [4] = { 4036, 4037, 4038, 12656 },    -- Engineering
    [8] = { 2108, 3104, 3811, 10662 },    -- Leatherworking
    [11] = { 3908, 3909, 3910, 12180 },   -- Tailoring
}
local BIND_ON_EQUIP = 2
-- The standings with a faction, for a client that has no names for them.
local STANDING_NAME = { [4] = "Neutral", [5] = "Friendly", [6] = "Honored", [7] = "Revered", [8] = "Exalted" }
local SpellName = C_Spell and C_Spell.GetSpellName or GetSpellInfo

-- [slot] = { { itemID, "Q12,D34", level first obtainable }, ... }, and what
-- they were gathered for: the player's level and whether an off hand weapon
-- is any use.
local candidates, candidatesFor
-- [slot] = that slot's gear for each of the three things asked: upgrades to
-- be had now, upgrades counting the levels a route looks ahead, and all gear
-- over those levels, upgrade or not. Each is { upgrades = best first,
-- waiting = candidates still to load, done = nothing left to wait for }.
-- Kept apart for the spec played and for the second spec: see ns.Listed.
-- pair is ns.HandPair's answer, { done = true, value = it } once it is whole.
local results = {
    main = { now = {}, ahead = {}, all = {}, pair = {} },
    second = { now = {}, ahead = {}, all = {}, pair = {} },
}
-- [itemID] = whether its tooltip says the player cannot use it, as ns.Unusable
-- reads it, for a piece to wear now and for one to wear some levels on: true,
-- false, or the line that asks a standing when that is all that is wanting.
local unusable = { now = {}, ahead = {} }
-- [itemID] = when it was asked for, and whether the client has answered.
local requested, answered = {}, {}
local timeoutQueued
-- The client is asked for this many items at a time and for the next as those
-- arrive. A character at 60 has some thousands of pieces to look through:
-- asked for all at once, the game stops while they load.
local MAX_LOADING = 40
-- [itemID] = when it was asked for, for an item not answered for yet.
local loading = {}

-- An item the client never answers for must not keep a list waiting: while
-- any is waited for, look once more when the time of those asked for runs out.
local function TimeLoads()
    if timeoutQueued then return end
    timeoutQueued = true
    C_Timer.After(LOAD_TIMEOUT, function()
        timeoutQueued = nil
        ns.RefreshPanel(true)
    end)
end

-- How many more items the client can be asked for now.
local function RoomToLoad(now)
    local room = MAX_LOADING
    for id, since in pairs(loading) do
        if now - since >= LOAD_TIMEOUT then loading[id] = nil else room = room - 1 end
    end
    return room
end

-- Looking through a slot's gear must never be felt. A character at 60 has some
-- thousands of pieces, each one read from its tooltip the first time: all in
-- one frame, the game stops for as long as that takes. A frame spends no
-- longer on it than this, in seconds, and what is left waits for the next, as
-- gear the client has yet to load does.
local FRAME_BUDGET = 0.006
-- How many pieces are listed again, when only where gear comes from changed,
-- between looks at the clock.
local RELIST_PIECES = 20
-- A clock no other addon can set back, as in Live.lua. Without one a frame's
-- time never runs out, and everything is looked through at once.
local Now = GetTimePreciseSec or GetTime
-- The frame the time is counted for, by the time the game gives it, and when
-- the looking began in it.
local frame, frameStarted
local resumeQueued

-- The slots a frame had no time to finish, { second spec or not, slot, scope },
-- each once by `queued`'s key, and when the open lists were last drawn again.
local unfinished, queued, lastDrawn = {}, {}, 0
-- While slots are being finished the open lists are drawn again this often,
-- in seconds, and once more at the end: drawing them takes time of its own.
local REDRAW = 0.25

-- Whether this frame has spent its time. The first to ask in a frame starts it.
local function OutOfTime()
    local now = GetTime()
    if now ~= frame then
        frame, frameStarted = now, Now()
        return false
    end
    return Now() - frameStarted > FRAME_BUDGET
end

-- [itemID] = true for gear of content the game has yet to release, and
-- [areaID] = true for the zones of it.
local unreleased, closed = {}, {}
for id in (ns.unreleased or ""):gmatch("%d+") do unreleased[tonumber(id)] = true end
for area in (ns.unreleasedZones or ""):gmatch("%d+") do closed[tonumber(area)] = true end

-- The pieces made for the event at the end of the beta, by the numbers the
-- game has them under, first and last: copies of Molten Core's gear at item
-- level 30 that the creatures of the starting zones dropped, and legendaries
-- anyone could wield at level 1, which Super Hogger did. The data still has
-- them, and the creatures no longer drop them.
local EVENT_FIRST, EVENT_LAST = 288823, 289334

-- Gathering the gear to look through must not be felt either: a character at
-- 60 has some thousands of pieces to ask the client about. It is done in a
-- coroutine that stands back, after each so many pieces, when the frame has
-- spent its time, and goes on in the next.
local BUILD_PIECES = 200

local function BuildCandidates(level)
    local built, count = {}, 0
    -- [itemID] = its entry, or false for gear that is not this player's to
    -- wear or is not in the game yet.
    local entries = {}
    -- Gear to go and get, then gear made with a profession.
    for _, data in ipairs({ ns.items, ns.crafts }) do
        for bucketLevel = math.max(1, level - LEVEL_WINDOW), level + LOOK_AHEAD do
            for id, sources in (data[bucketLevel] or ""):gmatch("(%d+):([^;]+)") do
                id = tonumber(id)
                count = count + 1
                if count % BUILD_PIECES == 0 and OutOfTime() then coroutine.yield() end
                local entry = entries[id]
                if entry == nil then
                    local slots = not unreleased[id] and (id < EVENT_FIRST or id > EVENT_LAST)
                        and ns.SlotsFor(id, math.max(level, bucketLevel))
                    entry = slots and { id, sources, bucketLevel } or false
                    entries[id] = entry
                    for _, slot in ipairs(slots or {}) do
                        built[slot] = built[slot] or {}
                        table.insert(built[slot], entry)
                    end
                elseif entry then
                    -- Seen before: an item with a different first level for
                    -- each faction is in the data once for each, with the
                    -- same sources, and a piece that is made as well as found
                    -- once for each way, with other sources. The lower level
                    -- is the one kept, whichever was seen first.
                    if bucketLevel < entry[3] then entry[3] = bucketLevel end
                    if not entry[2]:find(sources, 1, true) then entry[2] = entry[2] .. "," .. sources end
                end
            end
        end
    end
    return built
end

-- A source as tooltip text, and the place to go for it: its zone, or its own
-- name when it has none. `note` is added to the text in brackets.
local function Place(label, name, area, note)
    area = tonumber(area)
    local zone = area and area > 0 and C_Map.GetAreaInfo(area)
    return label .. ": " .. name .. (zone and (", " .. zone) or "") .. (note and (" (" .. note .. ")") or ""),
        zone or name
end

-- What to say of a quest with others to do first; nil for one with none.
local function ChainNote(chain)
    if not chain or chain == "" then return nil end
    local total, left = 1, 1
    for before in chain:gmatch("%d+") do
        total = total + 1
        if not C_QuestLog.IsQuestFlaggedCompleted(tonumber(before)) then left = left + 1 end
    end
    return CHAIN:format(total, left)
end

-- [profession] = whether the player has it. Kept until something changes.
local practised = {}

-- Each profession's skill line, by the number the data has for it.
local SKILL_LINE = { [1] = 171, [2] = 164, [3] = 333, [4] = 202, [8] = 165, [11] = 197 }

-- Whether the player has a skill line, by its number or, for a client that
-- gives only names, by its name. Forever's client keeps the list in
-- C_SkillInfo, an entry a table; others have the old functions, an entry its
-- name first.
local function HasSkillLine(id, name)
    local professions = GetProfessions and { GetProfessions() } or {}
    -- The two professions, then archaeology, fishing and cooking.
    for i = 1, 5 do
        if professions[i] and select(7, GetProfessionInfo(professions[i])) == id then return true end
    end
    local info = C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID and C_SkillInfo.GetSkillLineInfoByID(id)
    if type(info) == "table" and (info.rank or 0) > 0 then return true end
    local count = C_SkillInfo and C_SkillInfo.GetNumSkillLines or GetNumSkillLines
    local line = C_SkillInfo and C_SkillInfo.GetSkillLineInfo or GetSkillLineInfo
    for index = 1, count and count() or 0 do
        local entry = line(index)
        if type(entry) == "table" then
            if entry.skillID == id or (name and entry.name == name) then return true end
        elseif name and entry == name then
            return true
        end
    end
    return false
end

local function Practises(profession)
    if practised[profession] == nil then
        local ranks, has = PROFESSION[profession], false
        for _, spell in ipairs(ranks) do has = has or IsPlayerSpell(spell) end
        -- The list of skills names a profession as its spell is named.
        has = has or HasSkillLine(SKILL_LINE[profession], SpellName(ranks[1]))
        practised[profession] = has or false
    end
    return practised[profession]
end

-- Whether the player has the profession a quest asks for, by its skill line.
-- One that makes no gear, such as herbalism, is known by that alone.
local function HasSkill(line)
    for profession, skillLine in pairs(SKILL_LINE) do
        if skillLine == line then return Practises(profession) end
    end
    local key = "line" .. line
    if practised[key] == nil then practised[key] = HasSkillLine(line) end
    return practised[key]
end

-- What a standing with a faction takes, from Neutral, the fourth, to Exalted.
local NEUTRAL, STANDING_TAKES = 4, { 0, 3000, 9000, 21000, 42000 }

-- The standing a quest asks, "factionID:standing", as the game says it of an
-- item, "Requires Argent Dawn - Honored", when the player has yet to earn it.
local function MissingStanding(asked)
    local id, takes = (asked or ""):match("^(%d+):(%-?%d+)$")
    if not id then return nil end
    id, takes = tonumber(id), tonumber(takes)
    local data = C_Reputation and C_Reputation.GetFactionDataByID and C_Reputation.GetFactionDataByID(id)
    -- The client knows nothing of a faction the player has yet to meet: that
    -- one is taken to be neutral.
    if (data and data.currentStanding or 0) >= takes then return nil end
    local standing = NEUTRAL
    for step, least in ipairs(STANDING_TAKES) do
        if takes >= least then standing = NEUTRAL + step - 1 end
    end
    return ns.STANDING:format(data and data.name or REPUTATION or "Reputation",
        _G["FACTION_STANDING_LABEL" .. standing] or STANDING_NAME[standing])
end

-- A quest as a source: its text, the place to go for it, how near its reward
-- is when the player already has the quest, and the standing it asks that the
-- player has yet to earn. Nil for a quest that is not this character's to do,
-- or is done.
local function QuestSource(id, level)
    local name, area, questFaction, classes, required, chain, skill, standing = strsplit("^", ns.quests[id])
    classes = tonumber(classes)
    if (questFaction ~= "" and questFaction ~= faction) or (classes ~= 0 and bit.band(classes, classBit) == 0)
        or C_QuestLog.IsQuestFlaggedCompleted(id) then
        return nil
    end
    local title = C_QuestLog.GetTitleForQuestID(id) or name
    if IsOnQuest and IsOnQuest(id) then
        local near = IsComplete and IsComplete(id) and READY or HELD
        return Place(LABEL.Q, title, area, NEAR_NOTE[near]), NEAR_PLACE[near], near
    end
    if tonumber(required) > level or (tonumber(skill) and not HasSkill(tonumber(skill))) then return nil end
    -- Where each side has other quests to do first: the Alliance's, then the Horde's.
    local alliance, horde = strsplit("/", chain)
    local text, place = Place(LABEL.Q, title, area, ChainNote(faction == "H" and horde or alliance))
    return text, place, nil, MissingStanding(standing)
end

-- The gear a recipe or a crafting spell makes, for a player who has the
-- profession that makes it: [kind][id] = itemID, kind "recipe" for a recipe
-- item and "spell" for a trainer's crafting spell, and [itemID] = the
-- professions that make it, as ns.crafts has them. Read from the data the
-- first time a recipe is looked at.
local makes, madeWith
local RECIPE_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Recipe or 9

local function ReadMakes()
    makes, madeWith = { recipe = {}, spell = {} }, {}
    for kind, data in pairs({ recipe = ns.recipes, spell = ns.craftSpells }) do
        for id, made in (data or ""):gmatch("(%d+):(%d+)") do makes[kind][tonumber(id)] = tonumber(made) end
    end
    for _, bucket in pairs(ns.crafts or {}) do
        for id, sources in bucket:gmatch("(%d+):([^;]+)") do madeWith[tonumber(id)] = sources end
    end
end

-- The gear a recipe item teaches the player to make, or with `kind` "spell" a
-- trainer's crafting spell, or with "item" the piece itself: its itemID, when
-- it is gear and the player has a profession that makes it. Nil for anything
-- else.
function ns.Makes(id, kind)
    if not makes then ReadMakes() end
    local made
    if kind == "item" then
        made = id
    elseif kind == "spell" then
        made = makes.spell[id]
    else
        local itemID, _, _, _, _, classID = C_Item.GetItemInfoInstant(id)
        if classID ~= RECIPE_CLASS then return nil end
        made = makes.recipe[itemID]
    end
    for profession in (made and madeWith[made] or ""):gmatch("C(%d+)") do
        profession = tonumber(profession)
        if PROFESSION[profession] and Practises(profession) then return made end
    end
    return nil
end

-- A profession as a source of a piece: for a player who has it, and for
-- anyone else only when the piece binds when equipped, as one to buy or have
-- made. The place to go for it is the profession.
local function CraftSource(profession, itemID)
    local name = PROFESSION[profession] and SpellName(PROFESSION[profession][1])
    if not name then return nil end
    if Practises(profession) then return Place(LABEL.C, name) end
    if select(14, C_Item.GetItemInfo(itemID)) ~= BIND_ON_EQUIP then return nil end
    return Place(LABEL.C, name, nil, ITEM_BIND_ON_EQUIP or "Binds when equipped")
end

-- The source of an item to send this character to, as tooltip text, with the
-- place to go for it, for a quest the player has how near its reward is, and
-- the standing it asks that the player has yet to earn. A quest the player
-- has comes before any other source, then the first source open to the
-- character, and one that asks such a standing only when there is no other.
local function SourceText(sources, level, itemID)
    local text, place, near, standing
    for code, id in sources:gmatch("(%a)(%d+)") do
        id = tonumber(id)
        -- sourceArea: where a creature or an object is, to leave out one in
        -- a zone that is not open yet.
        local sourceText, sourcePlace, sourceNear, sourceArea, sourceStanding
        if code == "Q" then
            sourceText, sourcePlace, sourceNear, sourceStanding = QuestSource(id, level)
        elseif code == "C" then
            sourceText, sourcePlace = CraftSource(id, itemID)
        elseif code == "Z" then
            -- More creatures than can be named, all of one place: the place,
            -- when the least of them is within reach. See pipeline/build_data.py.
            sourceArea = math.floor(id / 100)
            local zone = C_Map.GetAreaInfo(sourceArea)
            if zone and id % 100 - DROP_LEVEL_SLACK <= level then
                sourceText, sourcePlace = LABEL.D .. ": " .. zone, zone
            end
        elseif code == "O" then
            local name, area = strsplit("^", ns.objects[id])
            sourceText, sourcePlace = Place(LABEL.O, name, area)
            sourceArea = tonumber(area)
        else
            local name, area, friendly, npcLevel = strsplit("^", ns.npcs[id])
            sourceArea = tonumber(area)
            if code == "V" then
                if friendly == "" or friendly:find(faction, 1, true) then
                    sourceText, sourcePlace = Place(LABEL.V, name, area)
                end
            elseif tonumber(npcLevel) - DROP_LEVEL_SLACK <= level then
                sourceText, sourcePlace = Place(LABEL.D, name, area)
            end
        end
        if sourceText and not closed[sourceArea] and (not text or (sourceNear and (not near or sourceNear < near))
            or (standing and not sourceStanding)) then
            text, place, near, standing = sourceText, sourcePlace, sourceNear, sourceStanding
        end
    end
    return text, place, near, standing
end

local function BetterFirst(a, b)
    if a[5] ~= b[5] then return a[5] > b[5] end
    return a[1] < b[1]
end

-- The gear in the bags, then in the bank as last seen: { { link, near, bag,
-- bagSlot }, ... }, one for each different piece, with no bag for one in the
-- bank, and `ids`, [itemID] = true for each. Looked through once and kept
-- until something changes.
local carried

-- With `sameNeeds`, nothing a piece requires was met or lost, a level, a
-- skill or a standing: what the tooltips said of that stands, and they are
-- not read again for gear that only changed hands.
local function ForgetResults(sameNeeds)
    for _, spec in pairs(results) do
        for _, cache in pairs(spec) do wipe(cache) end
    end
    wipe(practised)
    if not sameNeeds then
        wipe(unusable.now)
        wipe(unusable.ahead)
    end
    carried = nil
end

-- [itemID] = true for a piece that asks a standing with a faction: whether it
-- can be used changes as reputation is earned or lost.
local asksStanding = {}

-- Whether the player cannot use a piece, by its tooltip, and the standing it
-- asks when that is all that is wanting, as the tooltip says it. Kept: a
-- tooltip takes time to read, and what it says of this changes only with a
-- level, a skill or, for a piece that asks one, a standing with a faction.
local function Unusable(id, ahead)
    local known = unusable[ahead and "ahead" or "now"]
    if known[id] == nil then
        local data = C_TooltipInfo.GetItemByID(id)
        local cannot, _, standing = ns.Unusable(data, ahead)
        known[id] = standing or cannot
        for _, line in ipairs(data and data.lines or {}) do
            if line.leftText and line.leftText:find(ns.STANDING_LINE) then asksStanding[id] = true end
        end
    end
    local answer = known[id]
    if type(answer) == "string" then return false, answer end
    return answer
end

local function Carried()
    if carried then return carried end
    carried = { ids = {} }
    local seen = {}
    local function Add(link, near, bag, bagSlot)
        if seen[link] or not ns.SlotsFor(link) then return end
        seen[link] = true
        carried[#carried + 1] = { link, near, bag, bagSlot }
        carried.ids[C_Item.GetItemInfoInstant(link)] = true
    end
    for bag = 0, LAST_BAG do
        for bagSlot = 1, NumSlots(bag) or 0 do
            local link = BagLink(bag, bagSlot)
            if link then Add(link, OWNED, bag, bagSlot) end
        end
    end
    for _, link in ipairs(ns.Banked()) do Add(link, BANKED) end
    return carried
end

-- Add to `upgrades` the pieces in the bags and the bank that are an upgrade
-- for a slot, from `pieces` as Carried has them, or all of those. They take
-- no trip, or one to the bank: the answer to what to get next may be to put
-- one on. Returns the pieces in the bank the client has yet to load, which
-- the bank's list may name before the game has seen them this session.
local function AddCarried(upgrades, slot, pieces)
    local pending, now = {}, GetTime()
    for _, piece in ipairs(pieces or Carried()) do
        local link, near, bag, bagSlot = piece[1], piece[2], piece[3], piece[4]
        local id = C_Item.GetItemInfoInstant(link)
        if not bag and not C_Item.GetItemInfo(link) then
            if not requested[id] then
                requested[id], loading[id] = now, now
                C_Item.RequestLoadItemDataByID(id)
            end
            -- Waited for until the client answers or its time runs out.
            if not answered[id] and now - requested[id] < LOAD_TIMEOUT then
                pending[#pending + 1] = piece
                TimeLoads()
            end
        else
            local gain, _, _, _, moved, stays = ns.Compare(link, slot)
            local tooltip = gain and (bag and C_TooltipInfo.GetBagItem and C_TooltipInfo.GetBagItem(bag, bagSlot)
                or C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(link))
            if gain and not ns.Unusable(tooltip) then
                upgrades[#upgrades + 1] = { id, ns.GainText(gain), NEAR_PLACE[near], C_Item.GetItemInfo(link), gain,
                    NEAR_PLACE[near], nil, near, link, moved = moved, stays = stays }
            end
        end
    end
    return pending
end

-- The gathering under way, and who it is for.
local build, buildFor

-- Gather the gear to look through, when it is not yet gathered for the
-- player as they are. Returns the player's level, and true while the
-- gathering takes more frames than this one: ask again in the next.
local function Gather()
    local level = UnitLevel("player")
    -- Learning dual wield opens the off hand to weapons, as a level does more gear.
    local gatheredFor = level * 2 + (ns.CanDualWield() and 1 or 0)
    if candidatesFor ~= gatheredFor then
        if buildFor ~= gatheredFor then build, buildFor = coroutine.create(BuildCandidates), gatheredFor end
        local ok, built = coroutine.resume(build, level)
        if not ok then
            build, buildFor = nil, nil
            error(built, 0)
        end
        if coroutine.status(build) ~= "dead" then return level, true end
        build, buildFor = nil, nil
        candidates, candidatesFor = built, gatheredFor
        ForgetResults()
    end
    return level
end

-- Most of what looking through gear takes is reading each piece from its
-- tooltip, once: what is read is kept. So the pieces are read beforehand, a
-- little to a frame, from a while after the game starts, and by the time the
-- panel is opened there is little left to do. A frame spends no longer on it
-- than WARM_BUDGET, in seconds, and reads no more pieces than WARM_PIECES
-- whatever the clock says; it stands back in a fight. Only pieces the client
-- already holds are read: the rest are asked for when a list wants them, not
-- some thousands of them from every player who logs in.
local WARM_DELAY, WARM_BUDGET, WARM_PIECES, FIGHT_DELAY = 15, 0.002, 10, 2
local IsCached = C_Item.IsItemDataCachedByID
local warming, warmed = nil, 0
local function Warm()
    if InCombatLockdown and InCombatLockdown() then return C_Timer.After(FIGHT_DELAY, Warm) end
    if not warming then
        local _, gathering = Gather()
        if gathering then return C_Timer.After(0, Warm) end
        local seen = {}
        warming = {}
        for _, entries in pairs(candidates) do
            for _, entry in ipairs(entries) do
                if not seen[entry[1]] then
                    seen[entry[1]] = true
                    warming[#warming + 1] = entry[1]
                end
            end
        end
    end
    local started, stop = Now(), math.min(warmed + WARM_PIECES, #warming)
    while warmed < stop do
        warmed = warmed + 1
        local id = warming[warmed]
        local link = IsCached(id) and select(2, C_Item.GetItemInfo(id))
        if link then ns.ReadAhead(link) end
        if Now() - started > WARM_BUDGET then break end
    end
    if warmed < #warming then return C_Timer.After(0, Warm) end
    warming = nil
end
if IsCached then C_Timer.After(WARM_DELAY, Warm) end

-- How many of an item the player wears: two of a ring, or of a weapon, at most.
local function WornCopies(itemID)
    local copies = 0
    for slot = 1, LAST_GEAR_SLOT do
        if GetInventoryItemID("player", slot) == itemID then copies = copies + 1 end
    end
    return copies
end

local function Worn(itemID)
    return WornCopies(itemID) > 0
end

-- Every obtainable upgrade for an inventory slot, best first.
--   upgrades, loading, asking = ns.SlotUpgrades(slot [, scope])
-- Each is { itemID, gainText, sourceText, name, gain, place, level, near,
-- link }. loading
-- is true while the client is still fetching items, or the frame ran out of
-- time to look through them, so the list may grow: ask again after
-- ITEM_DATA_LOAD_RESULT, or when ns.Resume is called in the next frame. With scope "ahead", gear the player can
-- get within the next few levels counts too, and level is the level it takes;
-- level is nil for gear to be had now. near is set for a piece already in
-- the bags, which also has its link, and for the reward of a quest the player
-- already has; its place is then that, not where it first came from.
-- With scope "all", gear that is no
-- upgrade is listed as well: its gain is negative when it is worth less than
-- what is worn, and 0 with no gainText when the two cannot be compared.
-- asking is the like for gear that takes a standing with a faction the player
-- has yet to earn, to wear it or for the quest that gives it: each has
-- `standing`, the line that says so. It is not to be had yet, so it is in no
-- advice, and it is kept apart from what is.
function ns.SlotUpgrades(slot, scope)
    local level, gathering = Gather()
    if gathering then
        -- Nothing to show yet: asked again in the next frame.
        if not resumeQueued then
            resumeQueued = true
            C_Timer.After(0, ns.FinishSlots)
        end
        return {}, true, {}
    end
    local ahead, all = scope ~= nil, scope == "all"
    local second = ns.ScoringSecond()
    local cache = results[second and "second" or "main"][scope or "now"]
    local state = cache[slot]
    if state and state.done and not state.stale then return state.upgrades, false, state.asking end

    -- A piece found to be worth listing, { itemID, gainText, name, gain,
    -- sources, level it can first be worn at }, goes on the list when it has
    -- a source open to the player, is not already in the bags or bank, and
    -- has no requirement this character does not meet. The client counts
    -- the bank only once it has seen it this session, so the bank's list
    -- as last seen is asked too. Another of a piece worn is listed when it
    -- is an upgrade for the other ring or the other hand.
    local upgrades, asking
    local function List(piece)
        local id, source, place, at, where, standing = piece[1], nil, nil, nil, nil, nil
        if ahead then
            -- The first level at which the piece can be worn and one of its
            -- sources is open, one that asks no standing before one that does.
            for later = math.max(level, piece[6] or 1), level + LOOK_AHEAD do
                local text, goTo, near, asks = SourceText(piece[5], later, id)
                if text and (not source or not asks) then
                    source, place, where, standing = text, goTo, near, asks
                    at = later > level and later or nil
                end
                if source and not standing then break end
            end
        else
            source, place, where, standing = SourceText(piece[5], level, id)
        end
        if source and C_Item.GetItemCount(id, true) == WornCopies(id) and not Carried().ids[id] then
            local cannot, toWear = Unusable(id, ahead)
            if cannot then return end
            standing = toWear or standing
            local list = standing and asking or upgrades
            list[#list + 1] = { id, piece[2], source, piece[3], piece[4], place, at, where, moved = piece.moved,
                stays = piece.stays, standing = standing }
        end
    end

    -- Asked again while items load, only those still waiting are looked at:
    -- the rest keep the answer they had.
    -- held: pieces in the bank still waited for, and pieces carried that a
    -- frame had no time for. scored: the pieces found worth listing, as List
    -- takes them, kept for when only where they come from changes.
    -- late: the frame's time is spent, and the rest wait for the next.
    local held, scored
    local late = OutOfTime()
    -- Finished in the frames that follow, whether or not it is asked for again.
    local function Later()
        local key = (second and "s" or "m") .. (scope or "now") .. slot
        if not queued[key] then
            queued[key] = true
            unfinished[#unfinished + 1] = { second, slot, scope }
        end
        if not resumeQueued then
            resumeQueued = true
            C_Timer.After(0, ns.FinishSlots)
        end
    end
    if state then
        upgrades, asking, scored = state.upgrades, state.asking, state.scored
        if state.stale then
            -- The quest log or a standing changed: what each piece is worth
            -- did not. What is carried stays, and the rest is listed again
            -- with where it comes from now, with nothing compared again. A
            -- browse of all gear has thousands of pieces to list, and this
            -- comes with nearly every kill: it too keeps to the frame's time,
            -- and what was listed before is shown until it is done.
            local relist = state.relist
            if not relist then
                relist = { upgrades = {}, asking = {}, at = 1 }
                for _, upgrade in ipairs(state.upgrades) do
                    if upgrade[9] then relist.upgrades[#relist.upgrades + 1] = upgrade end
                end
                state.relist = relist
            end
            upgrades, asking = relist.upgrades, relist.asking
            while relist.at <= #scored and not late do
                List(scored[relist.at])
                relist.at = relist.at + 1
                if relist.at % RELIST_PIECES == 0 then late = OutOfTime() end
            end
            if relist.at <= #scored then
                Later()
                return state.upgrades, true, state.asking
            end
        end
        held = (#state.held > 0 and not late) and AddCarried(upgrades, slot, state.held) or state.held
    else
        upgrades, asking, scored = {}, {}, {}
        -- A browse of gear to go and get has no use for what is already held.
        if all then
            held = {}
        elseif late then
            held = Carried()
        else
            held = AddCarried(upgrades, slot)
        end
    end
    local waiting, now = {}, GetTime()
    local room = RoomToLoad(now)
    for _, entry in ipairs(state and state.waiting or candidates[slot] or {}) do
        local id = entry[1]
        local name, link, _, _, minLevel
        -- Asking the client about an item it does not hold makes it fetch the
        -- item, whatever room there is: only one it holds, or one already
        -- asked for, is asked about here.
        if not late and (not IsCached or requested[id] or IsCached(id)) then
            name, link, _, _, minLevel = C_Item.GetItemInfo(id)
        end
        if late then
            waiting[#waiting + 1] = entry
        elseif not ahead and entry[3] > level then
            -- Gear for a later level: only a route looks at it.
        elseif not link then
            if not requested[id] and room > 0 then
                requested[id], loading[id], room = now, now, room - 1
                C_Item.RequestLoadItemDataByID(id)
            end
            -- Waited for: one yet to be asked for, and one asked for that
            -- has neither been answered nor run out of time.
            if not requested[id] or (not answered[id] and now - requested[id] < LOAD_TIMEOUT) then
                waiting[#waiting + 1] = entry
                TimeLoads()
            end
        else
            local gain, _, _, _, moved, stays = ns.Compare(link, slot, ahead and math.max(level, entry[3]) or nil, all)
            local text = gain and ns.GainText(gain)
            -- Gear that cannot be compared is still gear to browse, unless
            -- it is what the player has on.
            if all and not gain and not Worn(id) then gain, text = 0, "" end
            if gain then
                local piece = { id, text, name, gain, entry[2], minLevel, moved = moved, stays = stays }
                scored[#scored + 1] = piece
                List(piece)
            end
            late = OutOfTime()
        end
    end
    if late then Later() end
    table.sort(upgrades, BetterFirst)
    table.sort(asking, BetterFirst)
    cache[slot] = { upgrades = upgrades, asking = asking, waiting = waiting, held = held, scored = scored,
        done = #waiting + #held == 0 }
    return upgrades, #waiting + #held > 0, asking
end

-- Go on with the slots a frame had no time to finish, and draw the open
-- lists again when they are done, and now and then until they are.
function ns.FinishSlots()
    resumeQueued = nil
    local slots = unfinished
    unfinished, queued = {}, {}
    for _, job in ipairs(slots) do
        if job[1] then ns.AsSecond(ns.SlotUpgrades, job[2], job[3]) else ns.SlotUpgrades(job[2], job[3]) end
    end
    local now = GetTime()
    if #unfinished == 0 or now - lastDrawn >= REDRAW then
        lastDrawn = now
        ns.Resume()
    end
end

-- What to do about a slot: the best upgrade already in the bags or the bank,
-- its place saying which, and the best to go and get when that beats it.
-- Either is nil when there is none.
--   carried, next, loading = ns.SlotAdvice(slot)
function ns.SlotAdvice(slot)
    local upgrades, loading = ns.SlotUpgrades(slot)
    -- The two weapons worn may do better in each other's hands: the piece
    -- for the main hand is then the one in the off hand.
    local swap
    if slot == MAINHAND then
        local gain, link = ns.SwapHands()
        if gain then
            swap = { C_Item.GetItemInfoInstant(link), ns.GainText(gain), IN_OFF_HAND, C_Item.GetItemInfo(link), gain,
                IN_OFF_HAND, nil, OWNED, link }
        end
    end
    -- For a hand, two pieces together may be the thing to get.
    local pair = (slot == MAINHAND or slot == OFFHAND) and ns.HandPair()
    if pair then return swap, (not swap or pair[5] > swap[5]) and pair or nil, loading end
    local inBags, next
    for _, upgrade in ipairs(upgrades) do
        if upgrade[8] == OWNED or upgrade[8] == BANKED then
            inBags = inBags or upgrade
        else
            next = next or upgrade
        end
        if inBags and next then break end
    end
    if swap and (not inBags or swap[5] >= inBags[5]) then inBags = swap end
    -- Best first: a piece to go and get that comes after the one carried gains less.
    if inBags and next and next[5] <= inBags[5] then next = nil end
    return inBags, next, loading
end

-- How many of the best pieces for each hand are tried with one another.
local PAIR_DEPTH = 6
local Pair

-- The best pieces to be had now for a hand, best first: the one in it, those
-- carried or banked, and those to go and get. Two-handers are left out: they
-- pair with nothing. Each is { link = , score = , worn = true for the one in the hand,
-- or source, place, near and id as an upgrade has them }.
local function HandPieces(slot)
    local pieces, seen = {}, {}
    local function Add(link, piece)
        if seen[link] or select(4, C_Item.GetItemInfoInstant(link)) == "INVTYPE_2HWEAPON" then return end
        seen[link] = true
        piece.link, piece.score = link, ns.PieceScore(link, slot)
        if piece.score then pieces[#pieces + 1] = piece end
    end
    local worn = ns.ComparedWith(slot)
    if worn then Add(worn, { worn = true }) end
    for _, piece in ipairs(Carried()) do
        local link, near = piece[1], piece[2]
        for _, fits in ipairs(ns.SlotsFor(link) or {}) do
            local tooltip = fits == slot and C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(link)
            if fits == slot and not ns.Unusable(tooltip) then
                Add(link, { source = NEAR_PLACE[near], place = NEAR_PLACE[near], near = near })
            end
        end
    end
    for _, upgrade in ipairs((ns.SlotUpgrades(slot, "all"))) do
        local _, link = C_Item.GetItemInfo(upgrade[1])
        -- upgrade[7] is the level it takes, when that is not yet the player's.
        if link and not upgrade[7] then
            Add(link, { id = upgrade[1], source = upgrade[3], place = upgrade[6], near = upgrade[8] })
        end
    end
    table.sort(pieces, function(a, b) return a.score > b.score end)
    for i = #pieces, PAIR_DEPTH + 1, -1 do pieces[i] = nil end
    return pieces
end

-- The two pieces that are best in the two hands together, as one upgrade,
-- when they gain more than the best change to each hand by itself does: a
-- one-hander and an off hand piece that beat a two-hander, which neither
-- does alone, or two pieces of a set whose bonus takes both. Nil when there
-- is none. The upgrade is as ns.SlotUpgrades gives them, for the piece of
-- the two to go and get, with `pair` the two pieces' names and `away` how
-- many of the two are neither worn nor carried.
function ns.HandPair()
    local spec = results[ns.ScoringSecond() and "second" or "main"]
    if spec.pair.done then return spec.pair.value end
    local value = Pair()
    -- Kept once every list it is made from is whole.
    local whole = true
    for _, slot in ipairs({ MAINHAND, OFFHAND }) do
        for _, scope in ipairs({ "now", "all" }) do
            local state = spec[scope][slot]
            whole = whole and state ~= nil and state.done
        end
    end
    if whole then spec.pair.done, spec.pair.value = true, value end
    return value
end

function Pair()
    local best, bestMain, bestOff
    local offs = HandPieces(OFFHAND)
    for _, main in ipairs(HandPieces(MAINHAND)) do
        for _, off in ipairs(offs) do
            local gain = main.link ~= off.link and not (main.worn and off.worn) and ns.ComparePair(main.link, off.link)
            if gain and (not best or gain > best) then best, bestMain, bestOff = gain, main, off end
        end
    end
    -- What the hands gain by the best single change to each. A one-hander
    -- that moves the main hand's weapon to the off hand changes both hands
    -- by itself, so it is not added to a change to the off hand: what it
    -- gains with the off hand left as it is, is. One piece cannot be in both
    -- hands, so the off hand's is the best that is not the main hand's.
    local offUpgrades = ns.SlotUpgrades(OFFHAND)
    local function OffGain(except)
        for _, upgrade in ipairs(offUpgrades) do
            if upgrade[1] ~= except then return upgrade[5] end
        end
        return 0
    end
    local alone = offUpgrades[1] and offUpgrades[1][5] or 0
    for _, upgrade in ipairs((ns.SlotUpgrades(MAINHAND))) do
        if upgrade.moved then
            alone = math.max(alone, upgrade[5], upgrade.stays and upgrade.stays + OffGain(upgrade[1]) or 0)
        else
            alone = math.max(alone, upgrade[5] + OffGain(upgrade[1]))
        end
    end
    if not best or best <= alone + 0.01 then return nil end
    local names, sources, lead, away = {}, {}, nil, 0
    for _, piece in ipairs({ bestMain, bestOff }) do
        names[#names + 1] = C_Item.GetItemInfo(piece.link)
        if not piece.worn then
            sources[#sources + 1] = piece.source
            if piece.near ~= OWNED then away = away + 1 end
            -- The piece to go and get, before one in the bank, before one
            -- that is already carried.
            if not lead or (lead.near == OWNED and piece.near ~= OWNED)
                or (lead.near == BANKED and piece.near ~= OWNED and piece.near ~= BANKED) then
                lead = piece
            end
        end
    end
    return { lead.id or C_Item.GetItemInfoInstant(lead.link), ns.GainText(best), table.concat(sources, " + "),
        names[1], best, lead.place, nil, lead.near, lead.link, pair = table.concat(names, " + "), away = away }
end

-- Inventory slots in the order the character panel reads: down the left
-- column, down the right, then the weapons. The two rings are one entry, and
-- so are the two trinkets: see PAIRED.
local GEAR_SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 13, 16, 17, 18 }
local PAIRED = { [11] = 12, [13] = 14 }
ns.GEAR_SLOTS, ns.PAIRED = GEAR_SLOTS, PAIRED

-- Upgrades across every slot, in panel order and best first within a slot.
--   list, loading = ns.AllUpgrades(perSlot [, matches [, scope [, paired [, asking]]]])
-- With `paired`, the main hand's upgrades start with ns.HandPair's, when
-- there is one: an entry with `pair`, the names of its two pieces. With
-- `paired` "one place", only a pair that takes one trip: one of its pieces is
-- worn or carried already. With `asking`, gear that takes a standing the player
-- has yet to earn is listed among the rest, with `standing` set as
-- ns.SlotUpgrades has it; it takes no place from gear to be had, so there may
-- be perSlot of each.
-- list holds { slot, itemID, gainText, sourceText, name, gain, place, level,
-- near, link }; level, near, link and scope as for ns.SlotUpgrades. At most perSlot
-- are taken from a slot. With matches(slot, upgrade), only upgrades it accepts
-- are listed. Rings are listed once, against the weaker ring worn, and
-- trinkets likewise. A weapon that fits either hand is listed for both, but
-- the main hand's best is not offered to the off hand as well: it cannot be
-- in two hands.
function ns.AllUpgrades(perSlot, matches, scope, paired, asking)
    local list, loading, mainHandBest = {}, false, nil
    local function ForSlot(slot)
        local upgrades, slotLoading, unearned = ns.SlotUpgrades(slot, scope)
        if not asking or #unearned == 0 then return upgrades, slotLoading end
        local both = {}
        for _, pieces in ipairs({ upgrades, unearned }) do
            for _, piece in ipairs(pieces) do both[#both + 1] = piece end
        end
        table.sort(both, BetterFirst)
        return both, slotLoading
    end
    for _, slot in ipairs(GEAR_SLOTS) do
        local upgrades, slotLoading = ForSlot(slot)
        local pair = paired and slot == MAINHAND and ns.HandPair()
        if pair and ((paired == "one place" and pair.away > 1) or (matches and not matches(slot, pair))) then pair = nil end
        if pair then
            list[#list + 1] = { slot, pair[1], pair[2], pair[3], pair[4], pair[5], pair[6], pair[7], pair[8], pair[9],
                pair = pair.pair }
        end
        if PAIRED[slot] then
            local other, otherLoading = ForSlot(PAIRED[slot])
            slotLoading = slotLoading or otherLoading
            -- The weaker of the pair is the one a new piece gains most over.
            if other[1] and (not upgrades[1] or other[1][5] > upgrades[1][5]) then
                slot, upgrades = PAIRED[slot], other
            end
        end
        loading = loading or slotLoading
        local taken, takenAsking = 0, 0
        for _, upgrade in ipairs(upgrades) do
            if taken == perSlot then break end
            local id, standing = upgrade[1], upgrade.standing
            if not (slot == OFFHAND and id == mainHandBest) and not (standing and takenAsking == perSlot)
                and (not matches or matches(slot, upgrade)) then
                if standing then
                    takenAsking = takenAsking + 1
                else
                    if slot == MAINHAND and taken == 0 then mainHandBest = id end
                    taken = taken + 1
                end
                list[#list + 1] = { slot, id, upgrade[2], upgrade[3], upgrade[4], upgrade[5], upgrade[6],
                    upgrade[7], upgrade[8], upgrade[9], standing = standing }
            end
        end
    end
    return list, loading
end

-- A two-hander leaves no off hand, so a plan has one or the other: the
-- two-hander when it gains at least what the best one-hander and the best
-- off-hand piece gain together, and otherwise those. `all` is a list of
-- ns.AllUpgrades, best first within a slot; the other weapons are left out.
local function OneWayToHoldWeapons(all)
    -- Two pieces offered as one speak for both hands. Only a piece for the
    -- main hand that alone gains more, at a later level, is kept beside them.
    local pair
    for _, upgrade in ipairs(all) do pair = pair or (upgrade.pair and upgrade) end
    if pair then
        local kept = {}
        for _, upgrade in ipairs(all) do
            local hand = upgrade[1] == MAINHAND or upgrade[1] == OFFHAND
            if upgrade == pair or not hand or (upgrade[1] == MAINHAND and upgrade[6] > pair[6]) then
                kept[#kept + 1] = upgrade
            end
        end
        return kept
    end
    local twoHander, oneHander, offHand, twoHanded = nil, nil, nil, {}
    for _, upgrade in ipairs(all) do
        if upgrade[1] == MAINHAND then
            if select(4, C_Item.GetItemInfoInstant(upgrade[2])) == "INVTYPE_2HWEAPON" then
                twoHanded[upgrade], twoHander = true, twoHander or upgrade[6]
            else
                oneHander = oneHander or upgrade[6]
            end
        elseif upgrade[1] == OFFHAND then
            offHand = offHand or upgrade[6]
        end
    end
    if not twoHander or not (oneHander or offHand) then return all end
    local keepTwoHander = twoHander >= (oneHander or 0) + (offHand or 0)
    local kept = {}
    for _, upgrade in ipairs(all) do
        local dropped = twoHanded[upgrade]
        if keepTwoHander then dropped = upgrade[1] == OFFHAND end
        if not dropped then kept[#kept + 1] = upgrade end
    end
    return kept
end

-- Upgrades by where they come from: the place worth the most first.
--   list, loading = ns.UpgradesByPlace()
-- list holds the same entries as ns.AllUpgrades. A place lists its best piece
-- for each slot, in panel order, and is worth the sum of their gains. After
-- those come the best that take a standing the player has yet to earn, which
-- add nothing to what it is worth.
-- ByPlace gives as well every upgrade the list was chosen from, for
-- ns.BestPlace.
local function ByPlace()
    local all, loading = ns.AllUpgrades(math.huge, nil, nil, "one place", true)
    local list, worth, order, open, asking = {}, {}, {}, {}, {}
    for _, upgrade in ipairs(all) do
        local kind = upgrade.standing and asking or open
        kind[#kind + 1] = upgrade
    end
    local function Take(upgrades)
        local taken = {}
        for _, upgrade in ipairs(upgrades) do
            local slot, place = upgrade[1], upgrade[7]
            taken[place] = taken[place] or {}
            -- Best first within a slot, so the first seen is the place's best.
            if not taken[place][slot] then
                taken[place][slot] = true
                worth[place] = (worth[place] or 0) + (upgrade.standing and 0 or upgrade[6])
                list[#list + 1] = upgrade
                order[upgrade] = #list
            end
        end
    end
    Take(OneWayToHoldWeapons(open))
    Take(asking)
    table.sort(list, function(a, b)
        local placeA, placeB = a[7], b[7]
        if placeA == placeB then return order[a] < order[b] end
        if worth[placeA] ~= worth[placeB] then return worth[placeA] > worth[placeB] end
        return placeA < placeB
    end)
    return list, loading, all
end

function ns.UpgradesByPlace()
    local list, loading = ByPlace()
    return list, loading
end

-- The one place worth the most now, as ns.UpgradesByPlace has it first, with
-- every upgrade to be had there: not only its best piece for each slot but
-- the lesser ones too, and those for a slot some other place does better.
--   list, loading = ns.BestPlace()
-- list holds the same entries as ns.AllUpgrades, in panel order and best
-- first within a slot. A piece beside the place's best for its slot has
-- `lesser` set: only one piece is worn in a slot, so what the place is worth
-- is still what its best pieces gain, as in By location. So has one that
-- takes a standing the player has yet to earn.
function ns.BestPlace()
    local list, loading, all = ByPlace()
    -- What is to be had comes first: with none first there is none anywhere.
    local place, best, counted = list[1] and not list[1].standing and list[1][7], {}, {}
    for _, upgrade in ipairs(list) do
        if upgrade[7] ~= place then break end
        counted[upgrade] = not upgrade.standing
    end
    for _, upgrade in ipairs(all) do
        if upgrade[7] == place then
            upgrade.lesser = not counted[upgrade] or nil
            best[#best + 1] = upgrade
        end
    end
    return best, loading
end

-- A route to every slot that can be improved now or within the next few
-- levels, in as few places as it takes.
--   list, loading = ns.Route()
-- list holds the same entries as ns.AllUpgrades.
-- Places are chosen one at a time: each time the place worth the most over
-- the slots still open, where a place's piece counts only when it gains
-- nearly as much as the best piece there is for the slot. The list is in the
-- order to go: what can be had now first, then level by level; within a
-- level, what is in the bags, then in the bank, then rewards ready to turn
-- in, then those of quests in the log, then the place worth the most.
function ns.Route()
    local all, loading = ns.AllUpgrades(math.huge, nil, "ahead", "one place")
    all = OneWayToHoldWeapons(all)
    local best, open, slots, pieces, places, order = {}, {}, {}, {}, {}, {}
    for index, upgrade in ipairs(all) do
        local slot, place = upgrade[1], upgrade[7]
        order[upgrade] = index
        if not best[slot] then
            best[slot], open[slot] = upgrade[6], true
            slots[#slots + 1] = slot
        end
        if not pieces[place] then
            pieces[place] = {}
            places[#places + 1] = place
        end
        pieces[place][slot] = pieces[place][slot] or upgrade
    end
    -- A place's piece for a slot still open, when it is near enough the best
    -- and is not already planned for the other hand.
    local plan, worth, planned, inHand, left = {}, {}, {}, {}, #slots
    local function Counts(place, slot)
        local upgrade = open[slot] and pieces[place][slot]
        return upgrade and not inHand[upgrade[2]] and upgrade[6] >= NEAR_BEST * best[slot] and upgrade or nil
    end

    while left > 0 do
        local pick, most
        for _, place in ipairs(places) do
            local sum = 0
            for _, slot in ipairs(slots) do
                local upgrade = Counts(place, slot)
                if upgrade then sum = sum + upgrade[6] end
            end
            if sum > 0 and (not most or sum > most or (sum == most and place < pick)) then pick, most = place, sum end
        end
        -- Nothing left counts: an off hand whose only piece went to the main hand.
        if not pick then break end
        worth[pick] = most
        for _, slot in ipairs(slots) do
            local upgrade = Counts(pick, slot)
            if upgrade then
                plan[#plan + 1], planned[upgrade], inHand[upgrade[2]] = upgrade, true, true
                open[slot], left = nil, left - 1
            end
        end
    end
    -- A piece in the bags or the bank, or the reward of a quest the player
    -- already has, is on the way whatever else there is for its slot: it
    -- costs nothing, a trip to the bank, a turn-in, or what is left of a
    -- quest under way. The best such for each
    -- slot, of each kind.
    local kept = {}
    for _, upgrade in ipairs(all) do
        local key = upgrade[9] and (upgrade[9] .. ":" .. upgrade[1])
        if key and not kept[key] then
            kept[key] = true
            if not planned[upgrade] and not inHand[upgrade[2]] then plan[#plan + 1] = upgrade end
        end
    end
    table.sort(plan, function(a, b)
        local levelA, levelB = a[8] or 0, b[8] or 0
        if levelA ~= levelB then return levelA < levelB end
        local nearA, nearB = a[9] or HELD + 1, b[9] or HELD + 1
        if nearA ~= nearB then return nearA < nearB end
        local placeA, placeB = a[7], b[7]
        if placeA == placeB then return order[a] < order[b] end
        local worthA, worthB = worth[placeA] or 0, worth[placeB] or 0
        if worthA ~= worthB then return worthA > worthB end
        return placeA < placeB
    end)
    return plan, loading
end

-- Where a listed piece comes from, for a list to show: first, in red as the
-- game has it, the standing it takes that the player has yet to earn.
function ns.SourceLine(upgrade)
    if not upgrade.standing then return upgrade[4] end
    return RED_FONT_COLOR:WrapTextInColorCode(upgrade.standing) .. " - " .. upgrade[4]
end

-- Slots the game names for their empty texture, by inventory slot.
local SLOT_KEY = {
    "HeadSlot", "NeckSlot", "ShoulderSlot", nil, "ChestSlot", "WaistSlot", "LegsSlot", "FeetSlot", "WristSlot",
    "HandsSlot", "Finger0Slot", "Finger1Slot", "Trinket0Slot", "Trinket1Slot", "BackSlot", "MainHandSlot",
    "SecondaryHandSlot", "RangedSlot",
}
local WEAKEST_SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local EMPTY_SLOT = EMPTY or "Empty"
local BEST_UPGRADE = "%s - best upgrade %s"
-- How a piece measures up to the best gear for its slot: "45% of best". Said
-- in words, so that it is not read as a gain or a loss.
local SHARE = "%d%% of best"

local function IsTwoHander(item)
    return item ~= nil and select(4, C_Item.GetItemInfoInstant(item)) == "INVTYPE_2HWEAPON"
end

-- How many of the best pieces for a slot make the bar a piece is held to.
local BAR_PIECES = 3

-- What good gear for a slot is worth at the player's level: the mean of the
-- best few pieces to be had for it now, from the last few levels, with the
-- one worn among them. The best and not the middle: most of what a class can
-- wear is made for another spec and scores next to nothing, a caster's
-- weapons most of all, and the middle of that is no bar. Counting the piece
-- worn keeps a share to three times the bar at most where nothing else for
-- the slot is any good. A main hand is held to its own kind, a two-hander
-- against two-handers and a one-hander against the rest, since a two-hander
-- is worth both hands. Nil when nothing else for the slot scores, as most
-- trinkets do not.
local function Bar(slot, twoHanded, wornScore)
    local all, loading = ns.SlotUpgrades(slot, "all")
    local scores = {}
    for _, piece in ipairs(all) do
        local _, link = C_Item.GetItemInfo(piece[1])
        -- piece[7] is the level it takes, when that is not yet the player's.
        if link and not piece[7] and (slot ~= MAINHAND or IsTwoHander(link) == twoHanded) then
            local score = ns.PieceScore(link, slot)
            if score and score > 0 then scores[#scores + 1] = score end
        end
    end
    -- With nothing else known for the slot there is nothing to hold it to.
    if #scores == 0 then return nil, loading end
    if wornScore and wornScore > 0 then scores[#scores + 1] = wornScore end
    table.sort(scores, function(a, b) return a > b end)
    local total, count = 0, math.min(BAR_PIECES, #scores)
    for i = 1, count do total = total + scores[i] end
    return total / count, loading
end

-- What the player wears, weakest first: each piece as a share of the bar for
-- its slot at the player's level, the best gear to be had for it, so that a
-- wrist is held to what wrists are and a chest to what chests are, with what
-- the best upgrade for the slot would gain. An empty slot that gear is known
-- for comes first.
--   list, loading = ns.Weakest()
-- list holds entries as ns.AllUpgrades has them, for the piece worn: { slot,
-- itemID, share as text, "Slot - best upgrade +2%", name, share less one,
-- link = [10] }, and `icon` for an empty slot. A piece with no bar to be held
-- to, a trinket that scores nothing, has no share and comes last.
function ns.Weakest()
    local list, loading = {}, false
    local mainHand = ns.ComparedWith(MAINHAND)
    local twoHanded = IsTwoHander(mainHand)
    for order, slot in ipairs(WEAKEST_SLOTS) do
        -- Nothing goes in the off hand beside a two-hander.
        if not (slot == OFFHAND and twoHanded) then
            local worn = ns.ComparedWith(slot)
            local score = worn and ns.PieceScore(worn, slot)
            if worn and not score then loading = true end
            local bar, barLoading = Bar(slot, twoHanded, score)
            local upgrades, upgradesLoading = ns.SlotUpgrades(slot)
            loading = loading or barLoading or upgradesLoading
            -- An empty slot is worth saying only where there is gear for it.
            if worn or bar then
                local share = bar and (score or 0) / bar
                local best = upgrades[1]
                local source = ns.SLOT_NAME[slot] or ""
                if best then source = BEST_UPGRADE:format(source, best[2]) end
                local entry = {
                    slot, worn and C_Item.GetItemInfoInstant(worn), share and SHARE:format(share * 100 + 0.5) or "",
                    source, worn and C_Item.GetItemInfo(worn) or EMPTY_SLOT, share and share - 1 or 0,
                    nil, nil, nil, worn, share = share, order = order,
                }
                if not worn and GetInventorySlotInfo then entry.icon = select(2, GetInventorySlotInfo(SLOT_KEY[slot])) end
                list[#list + 1] = entry
            end
        end
    end
    table.sort(list, function(a, b)
        if (a.share ~= nil) ~= (b.share ~= nil) then return a.share ~= nil end
        if a.share and a.share ~= b.share then return a.share < b.share end
        return a.order < b.order
    end)
    return list, loading
end

-- Whether the lists are for the second spec, until the player turns them
-- back; not remembered.
local listSecond = false

function ns.ListSecond(on)
    listSecond = on
end

-- The spec the lists are for: the second when it is asked for and there is
-- one, and otherwise the one scored. Nil for a class this addon does not know.
--   name, isSecond = ns.ListedSpec()
function ns.ListedSpec()
    local second = listSecond and ns.SecondSpec()
    if second then return second, true end
    return ns.ScoredAs(), false
end

-- Call one of the lists above, or ns.GainText for a total of one, for the
-- spec the lists are for. The second spec's is of gear better than the best
-- the player holds for it, worn, carried or banked.
function ns.Listed(fn, ...)
    if select(2, ns.ListedSpec()) then return ns.AsSecond(fn, ...) end
    return fn(...)
end

-- Gear, bags, level, talents or quests changed: every answer is stale.
-- `what` says how little did, so that what a tooltip took time to tell is not
-- read again for nothing: "worn" when gear only went on or came off, and
-- "held" when it only moved among bags and bank or a quest came or went, so
-- that what is worn is as it was. Neither changes what a piece requires.
function ns.ResetUpgrades(what)
    ns.ResetWorn(what == "held")
    ForgetResults(what ~= nil)
end

-- The quest log or a reputation changed, as they do with nearly every kill
-- while questing: where gear is to be had, and whether a piece that asks a
-- standing can be used. What is worn and carried, and what the rest of the
-- gear's tooltips say, stay as they were.
function ns.ResetStanding()
    for _, spec in pairs(results) do
        for scope, cache in pairs(spec) do
            if scope == "pair" then
                wipe(cache)
            else
                -- What each piece gains stands: see ns.SlotUpgrades. A listing
                -- under way starts again: what it has listed is stale too.
                for _, state in pairs(cache) do state.stale, state.relist = true, nil end
            end
        end
    end
    for id in pairs(asksStanding) do
        unusable.now[id], unusable.ahead[id] = nil, nil
    end
end

-- ns.items itself changed: the gear to look through is gathered again.
function ns.ResetCandidates()
    candidatesFor, build, buildFor = nil, nil, nil
end

function ns.ItemAnswered(itemID)
    answered[itemID], loading[itemID] = true, nil
end
