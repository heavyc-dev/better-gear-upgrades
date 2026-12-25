-- Reads where gear comes from out of the installed QuestieDB, in place
-- of the copy of it in Data.lua. The installed one is the newer, has its
-- corrections applied, and names creatures and objects in the client's
-- language. Data.lua stays the answer when QuestieDB is older than the one it
-- was built from or its API has changed, for anything QuestieDB does not know,
-- and until its items have been read through.
--
-- pipeline/build_data.py makes Data.lua by these same rules: change both.
local _, ns = ...

-- The version of QuestieDB's API this is written against.
local CONTRACT = 5
local db = LibQuestieDB
if not (db and db.RequireContract and db.RequireContract(CONTRACT)) then return end
local Item, Quest, Npc, Object = db.Item, db.Quest, db.Npc, db.Object
local sides = db.Enum and db.Enum.factionRaceMasks
if not (Item and Quest and Npc and Object and sides) then return end

-- "1.2.3" as a number that orders versions.
local function Version(text)
    local major, minor, patch = (text or ""):match("(%d+)%.(%d+)%.?(%d*)")
    return major and major * 1e6 + minor * 1e3 + (tonumber(patch) or 0) or 0
end

-- Data.lua is the newer when the installed QuestieDB is older than the one it
-- was built from: then there is nothing here to read.
local GetMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
local addon = db.addonName or "QuestieDB"
if Version(GetMetadata(addon, "Version")) < Version(ns.questieVersion) then return end

local MAX_LEVEL = 60
-- An item dropped by more creatures (or found in more objects) than this is a
-- world drop: there is no one place to send the player, so it is left out,
-- unless they are all in one place: then the place is the source, "Z" with
-- its area's number times a hundred and the level of the least of them.
local MAX_DROPPERS = 3
local MAX_SOURCES = 3
-- A creature this many levels above the player is not a realistic kill.
local DROP_LEVEL_SLACK = 3
-- A piece's item level is about this far over the level it is made for. Where
-- nothing says a level for a piece, and its item level makes it for one more
-- than FAR_OVER above the first, it opens at the level it is made for, as in
-- pipeline/build_data.py.
local MADE_FOR, FAR_OVER = 5, 10
local GEAR = { [2] = true, [4] = true }  -- weapon, armor
-- Reading the items through must never be felt. A frame spends no longer on
-- it than this, in seconds, and reads no more items than that whatever the
-- clock says; it waits for the game to have started, and stands back in a
-- fight.
local FRAME_BUDGET, FRAME_ITEMS = 0.002, 25
local START_DELAY, FIGHT_DELAY = 10, 2

-- Names are kept "^"-separated, so the separator cannot appear in one.
local function Clean(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("%^", ""):match("^%s*(.-)%s*$")
    return name ~= "" and name or nil
end

-- Whether two race masks share a race. The masks run past 32 bits, which is
-- more than the client's bit library keeps.
local function Overlap(a, b)
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then return true end
        a, b = math.floor(a / 2), math.floor(b / 2)
    end
    return false
end

-- The faction a quest is for: "A", "H", or "" for both.
local function Side(questID)
    local races = Quest.Get(questID, "requiredRaces") or 0
    local alliance, horde = Overlap(races, sides.Alliance), Overlap(races, sides.Horde)
    if alliance and not horde then return "A" end
    if horde and not alliance then return "H" end
    return ""
end

-- [npcID] = { name, areaID, friendly faction, level }, or false for none.
local npcs = {}
local function NpcInfo(id)
    local info = npcs[id]
    if info == nil then
        local name = Clean(Npc.Get(id, "name"))
        info = name and { name, Npc.Get(id, "zoneID") or 0, Npc.Get(id, "friendlyToFaction") or "",
            Npc.Get(id, "minLevel") or 0 } or false
        npcs[id] = info
    end
    return info
end

local function Sorted(set)
    local list = {}
    for id in pairs(set) do list[#list + 1] = id end
    table.sort(list)
    return list
end

-- Of two ways to a quest, the one with fewer quests in it.
local function Shorter(a, b)
    if #a ~= #b then return #a < #b end
    for i = 1, #a do
        if a[i] ~= b[i] then return a[i] < b[i] end
    end
    return false
end

-- The quests a player of a side, "A" or "H", has to finish before this one, as
-- a set, and whether they can: all of a required group, or for one of the
-- group the quest that stands in for it, and of quests where any one will do,
-- the one with the shortest way to it. A quest of the other side is never on
-- the way, nor is one behind such a quest. `walking` holds the quests on the
-- way down to this one, so that a loop in the data ends. The same quests lie
-- on the way to many others, and by many ways: an answer is kept, unless a
-- loop was cut short for it, as that one holds only for the way it was met by.
local chains, loops = { A = {}, H = {} }, 0
local function Chain(id, side, walking)
    local kept = chains[side][id]
    if kept then return kept[1], kept[2] end
    if walking[id] then loops = loops + 1 end
    if walking[id] or not Quest.Exists(id) then return {}, true end
    local before, can, loopsBefore = {}, true, loops
    walking[id] = true

    -- The shortest way through one of the quests, nil when none of them is a
    -- way, and whether any was there to take.
    local function Shortest(firsts)
        local best, known = nil, false
        for _, first in ipairs(firsts or {}) do
            if type(first) == "number" and first > 0 and Quest.Exists(first) then
                known = true
                local other = Side(first)
                if other == "" or other == side then
                    local before, opens = Chain(first, side, walking)
                    if opens then
                        local way = { [first] = true }
                        for quest in pairs(before) do way[quest] = true end
                        local list = Sorted(way)
                        if not best or Shorter(list, best) then best = list end
                    end
                end
            end
        end
        return best, known
    end
    local function Add(way)
        for _, quest in ipairs(way or {}) do before[quest] = true end
    end

    for _, first in ipairs(Quest.Get(id, "preQuestGroup") or {}) do
        local way, known = Shortest({ first })
        if known and not way then
            way = Shortest(Quest.Get(first, "exclusiveTo"))
            can = can and way ~= nil
        end
        Add(way)
    end
    local way, known = Shortest(Quest.Get(id, "preQuestSingle"))
    Add(way)
    if known and not way then can = false end
    before[id] = nil
    walking[id] = nil
    if loops == loopsBefore then chains[side][id] = { before, can } end
    return before, can
end

-- [questID] = { name, required level, faction, quests to do first }, or false
-- for none. The faction is the side whose races it is for and who can do the
-- quests before it, or "" for both. Where the data has neither able to, it is
-- mistaken, and the races stand alone.
local quests = {}
local function QuestInfo(id)
    local info = quests[id]
    if info == nil then
        local name = Clean(Quest.Get(id, "name"))
        if name then
            local side, open, chains = Side(id), "", {}
            for each in (side ~= "" and side or "AH"):gmatch(".") do
                local before, can = Chain(id, each, {})
                chains[each] = table.concat(Sorted(before), ",")
                if can then open = open .. each end
            end
            if #open == 1 then side = open end
            local chain = chains[side] or (chains.A == chains.H and chains.A) or (chains.A .. "/" .. chains.H)
            info = { name, math.min(Quest.Get(id, "requiredLevel") or 0, 255), side, chain }
        end
        quests[id] = info or false
    end
    return quests[id]
end

-- The rows Upgrades.lua reads, in Data.lua's own form.
local function NpcRow(id)
    local info = NpcInfo(id)
    return info and table.concat(info, "^")
end

local function QuestRow(id)
    local info = QuestInfo(id)
    if not info then return nil end
    local zone = Quest.Get(id, "zoneOrSort") or 0
    if zone <= 0 then
        -- A sort category, not a place: use where the quest starts.
        local startedBy = Quest.Get(id, "startedBy")
        local starter = startedBy and startedBy[1] and startedBy[1][1]
        local npc = starter and NpcInfo(starter)
        zone = npc and npc[2] or 0
    end
    local row = { info[1], zone, info[3], Quest.Get(id, "requiredClasses") or 0, info[2], info[4] }
    -- The profession it asks for, and the standing with a faction.
    local skill, reputation = Quest.Get(id, "requiredSkill"), Quest.Get(id, "requiredMinRep")
    if skill or reputation then
        row[7] = skill and skill[1] or ""
        row[8] = reputation and (reputation[1] .. ":" .. (reputation[2] or 0)) or ""
    end
    return table.concat(row, "^")
end

local function ObjectRow(id)
    local name = Clean(Object.Get(id, "name"))
    return name and (name .. "^" .. (Object.Get(id, "zoneID") or 0))
end

-- A table that answers from QuestieDB, and from Data.lua for a row QuestieDB
-- cannot give. An answer is kept: it is asked for at every redraw.
local function Live(shipped, row)
    return setmetatable({}, { __index = function(self, id)
        local ok, text = pcall(row, id)
        text = ok and text or shipped[id]
        self[id] = text
        return text
    end })
end
ns.npcs, ns.quests, ns.objects = Live(ns.npcs, NpcRow), Live(ns.quests, QuestRow), Live(ns.objects, ObjectRow)

-- Built from this very QuestieDB, Data.lua lists the same gear already.
if GetMetadata(addon, "X-BUILD-COMMIT") == ns.questieBuild then return end

-- QuestieDB is kept by item, and the addon asks by level: which gear can a
-- player of this level go and get. That takes one reading through of every
-- item. Nothing of it is saved: it is read again each time the game starts.
local buckets = {}

-- File an item under the level each faction can first get it, when it is gear
-- with somewhere to send a player for it.
local function AddItem(id)
    -- QuestieDB keeps every row read with Get, and most items are not gear:
    -- the kind of item is read past that, so that only gear is kept.
    if not GEAR[Item.GetRaw(id, "class")] then return end
    local required = Item.Get(id, "requiredLevel") or 0
    local madeFor = math.min(MAX_LEVEL, (Item.Get(id, "itemLevel") or 0) - MADE_FOR)
    -- { code, id, level a player can first get it here, factions it is open to }
    local sources = {}
    local function Add(code, sourceID, level, open)
        if level <= 1 and madeFor - level > FAR_OVER then level = madeFor end
        if level <= MAX_LEVEL and #sources < MAX_SOURCES then
            sources[#sources + 1] = { code, sourceID, level, open }
        end
    end

    for _, questID in ipairs(Item.Get(id, "questRewards") or {}) do
        local quest = QuestInfo(questID)
        if quest then Add("Q", questID, math.max(required, quest[2]), quest[3] ~= "" and quest[3] or "AH") end
    end
    -- One vendor per faction is enough to send anyone somewhere.
    local sold = {}
    for _, npcID in ipairs(Item.Get(id, "vendors") or {}) do
        local npc = NpcInfo(npcID)
        if npc and not sold[npc[3]] then
            sold[npc[3]] = true
            Add("V", npcID, required, npc[3] ~= "" and npc[3] or "AH")
        end
    end
    local droppers = Item.Get(id, "npcDrops") or {}
    if #droppers <= MAX_DROPPERS then
        for _, npcID in ipairs(droppers) do
            local npc = NpcInfo(npcID)
            if npc then Add("D", npcID, math.max(required, npc[4] - DROP_LEVEL_SLACK), "AH") end
        end
    else
        local area, least
        for _, npcID in ipairs(droppers) do
            local npc = NpcInfo(npcID)
            if not npc or npc[2] <= 0 or (area and npc[2] ~= area) then
                area = nil
                break
            end
            area, least = npc[2], math.min(least or npc[4], npc[4])
        end
        if area then
            least = math.max(0, math.min(99, least))
            Add("Z", area * 100 + least, math.max(required, least - DROP_LEVEL_SLACK), "AH")
        end
    end
    local objects = Item.Get(id, "objectDrops") or {}
    if #objects <= MAX_DROPPERS then
        for _, objectID in ipairs(objects) do
            if Clean(Object.Get(objectID, "name")) then Add("O", objectID, required, "AH") end
        end
    end
    if #sources == 0 then return end

    local codes, first = {}, {}
    for i, source in ipairs(sources) do
        codes[i] = source[1] .. source[2]
        for side in source[4]:gmatch(".") do
            first[side] = math.max(1, math.min(first[side] or source[3], source[3]))
        end
    end
    -- Where the factions differ the item goes in both buckets, so that neither
    -- side finds it listed for a level long before a source of its own opens.
    local entry = id .. ":" .. table.concat(codes, ",")
    local function File(level)
        buckets[level] = buckets[level] or {}
        table.insert(buckets[level], entry)
    end
    if first.A then File(first.A) end
    if first.H and first.H ~= first.A then File(first.H) end
end

local ids, at = Item.GetAllIds(), 0
local Read

-- A clock no other addon can set back. debugprofilestop is one any addon may
-- restart, after which a frame's time never seems to run out.
local Now = GetTimePreciseSec or GetTime

-- Read on from where the last frame stopped. Returns true when every item is read.
local function ReadSome()
    local started, stop = Now(), math.min(at + FRAME_ITEMS, #ids)
    while at < stop do
        at = at + 1
        AddItem(ids[at])
        if Now() - started > FRAME_BUDGET then break end
    end
    return at >= #ids
end

function Read()
    if InCombatLockdown and InCombatLockdown() then return C_Timer.After(FIGHT_DELAY, Read) end
    local ok, done = pcall(ReadSome)
    -- QuestieDB could not be read: Data.lua's items stay.
    if not ok then return end
    if not done then return C_Timer.After(0, Read) end
    local items = {}
    for level, entries in pairs(buckets) do items[level] = table.concat(entries, ";") end
    ns.items, buckets = items, nil
    ns.ResetCandidates()
    ns.RefreshPanel()
end
C_Timer.After(START_DELAY, Read)
