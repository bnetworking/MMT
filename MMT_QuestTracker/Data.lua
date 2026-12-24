-- MMT Quest Tracker: the quest log of every team member, synced between
-- the clients over the core's team communication.
--
-- Stored account-wide in M.store.quests[teamKey] = { quests = { [questID] = rec },
-- hash = n, time = unix time }. A record:
--   { id, level, zone, title, state (0 in progress, 1 ready for turn-in, -1 failed),
--     obj = { { have, need, done, text, counted }, ... } }
--   counted: the count was taken from the bags (by item name) because the game
--   reported fewer than are there (seen after trading quest items)
--
-- Traffic (same scheme as Item Compare):
--   * the core heartbeat carries "qt=<hash of your quest log>",
--   * a member whose stored hash differs asks once for a snapshot (QTREQ),
--     the answer comes in chunks (QTS:<id>:<i>:<n>:<data>),
--   * when your quest log changes, only the changed quests are sent
--     (QTD:<hash>#<record>~<record>~-<removed questID>).

local _, mod = ...
local MMT = MMT
local M = mod.M

local CHUNK = 200
local REQUEST_COOLDOWN = 30

mod.ownOrder = {}     -- own quest IDs in quest log order
mod.ownWatched = {}   -- [questID] = true for quests you track
mod.revealQuests = {} -- [questID] = true: tracked just now, to be shown (zone and quest opened)

---------------------------------------------------------------------------
-- Encoding
---------------------------------------------------------------------------
-- separators: ^ between fields, ~ between records, # after the hash
local function Clean(s)
    s = tostring(s or "")
    if MMT.IsSecret(s) then return "" end
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[%^~|#\n]", " "))
end

-- field 6 "E": an elite / group quest (the "+" after the level). Older
-- versions skip it (it isn't an objective).
local function EncodeRecord(rec)
    local parts = { rec.id, rec.level or 0, rec.state or 0, Clean(rec.zone), Clean(rec.title) }
    if rec.elite then parts[#parts + 1] = "E" end
    for _, o in ipairs(rec.obj or {}) do
        -- flags: 1 = done, 2 = counted from the bags by MMT (the game's count was lower)
        local flags = (o.done and 1 or 0) + (o.counted and 2 or 0)
        parts[#parts + 1] = ("%d,%d,%d,%s"):format(o.have or 0, o.need or 0, flags, Clean(o.text))
    end
    return table.concat(parts, "^")
end
mod.EncodeRecord = EncodeRecord

local function DecodeRecord(s)
    local f = { strsplit("^", s) }
    local id = tonumber(f[1])
    if not id then return nil end
    local rec = { id = id, level = tonumber(f[2]) or 0, state = tonumber(f[3]) or 0, zone = f[4] or "", title = f[5] or "", obj = {} }
    for i = 6, #f do
        if f[i] == "E" then rec.elite = true end
        local have, need, flags, text = f[i]:match("^(%-?%d+),(%-?%d+),([0-3]),(.*)$")
        if have then
            flags = tonumber(flags)
            rec.obj[#rec.obj + 1] = { have = tonumber(have), need = tonumber(need), done = flags % 2 == 1,
                counted = flags >= 2 or nil, text = text }
        end
    end
    return rec
end

local function SortedIDs(quests)
    local ids = {}
    for id in pairs(quests) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

local function Hash(quests)
    local h = 5381
    for _, id in ipairs(SortedIDs(quests)) do
        local s = EncodeRecord(quests[id])
        for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
        h = (h * 33 + 126) % 2147483647
    end
    return h
end
mod.Hash = Hash

---------------------------------------------------------------------------
-- Database
---------------------------------------------------------------------------
local function DB()
    M.store.quests = M.store.quests or {}
    return M.store.quests
end

function mod.QuestsOf(key)
    return M.store and DB()[key]
end

function mod.AllData() return DB() end

local function Store(key, quests)
    local rec = { quests = quests, hash = Hash(quests), time = time() }
    DB()[key] = rec
    MMT.Fire("QUESTS_CHANGED", key)
    return rec
end

---------------------------------------------------------------------------
-- Reading your own quest log
---------------------------------------------------------------------------
-- "3/8 Kobold Vermin slain" / "Kobold Vermin slain: 3/8" -> "Kobold Vermin slain"
function mod.ObjectiveName(text)
    text = tostring(text or "")
    local s = text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("%s*:?%s*%d+%s*/%s*%d+%s*$", "")
    s = s:gsub("%s*%(%d+%%%)%s*$", "")
    return s ~= "" and s or text
end

local function ParseCounts(text)
    local have, need = tostring(text or ""):match("(%d+)%s*/%s*(%d+)")
    return tonumber(have), tonumber(need)
end

-- items of that name in the bags (nil when the game can't say)
local function BagCount(name)
    if type(name) ~= "string" or name == "" then return nil end
    local get = (C_Item and C_Item.GetItemCount) or GetItemCount
    if not get then return nil end
    local ok, n = pcall(get, name)
    if ok and type(n) == "number" and not MMT.IsSecret(n) then return n end
end

-- an item objective the game counts lower than the bags hold (after a trade the
-- game was seen counting only the new stack): the bag count, up to the need
local function FixCount(entry, isItem)
    if not isItem or entry.done or not entry.need or entry.need <= 0 then return entry end
    local n = BagCount(entry.text)
    if n and n > (entry.have or 0) then
        entry.have = math.min(n, entry.need)
        entry.done = entry.have >= entry.need
        entry.counted = true
    end
    return entry
end

local function Objectives(questID, logIndex)
    local list = {}
    if C_QuestLog and C_QuestLog.GetQuestObjectives then
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
            local have, need = o.numFulfilled, o.numRequired
            local h, n = ParseCounts(o.text)
            if not need or need == 0 then
                have, need = h or (o.finished and 1 or 0), n or 1
            elseif h and n and (h ~= have or n ~= need) then
                -- the text is what the game's own tracker shows; the numbers
                -- were seen lagging behind it (item objectives)
                have, need = h, n
            end
            list[#list + 1] = FixCount({ have = have or 0, need = need or 1, done = o.finished and true or false,
                text = mod.ObjectiveName(o.text) }, o.type == "item")
        end
    elseif GetNumQuestLeaderBoards and logIndex then
        for j = 1, (GetNumQuestLeaderBoards(logIndex) or 0) do
            local text, kind, finished = GetQuestLogLeaderBoard(j, logIndex)
            local have, need = ParseCounts(text)
            list[#list + 1] = FixCount({ have = have or (finished and 1 or 0), need = need or 1, done = finished and true or false,
                text = mod.ObjectiveName(text) }, kind == "item")
        end
    end
    return list
end

local function StateOf(questID, isComplete)
    if C_QuestLog and C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) then return -1 end
    if isComplete == -1 then return -1 end
    local ready = (C_QuestLog and C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID))
        or (C_QuestLog and C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID))
        or isComplete == 1 or isComplete == true
    return ready and 1 or 0
end

local function IsWatched(questID, logIndex)
    if C_QuestLog and C_QuestLog.GetQuestWatchType then return C_QuestLog.GetQuestWatchType(questID) ~= nil end
    if IsQuestWatched and logIndex then return IsQuestWatched(logIndex) and true or false end
    return true
end

-- elite or group quest: the "+" after the level, as the game's quest log
-- shows it. Elite from the quest's tag info (isElite, or the "Elite" tag; the
-- same check as HUF's quest log), group from the suggested group size.
-- Cached per quest once the game answered.
local eliteCache = {}
function mod.IsEliteQuest(id, group)
    if group and group > 1 then return true end
    if not id then return false end
    if eliteCache[id] ~= nil then return eliteCache[id] end
    local elite, known = false, false
    local function IsEliteTag(name)
        return type(name) == "string" and not MMT.IsSecret(name)
            and ((ELITE and name == ELITE) or name:lower() == "elite")
    end
    if C_QuestLog and C_QuestLog.GetQuestTagInfo then
        local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
        if ok and type(info) == "table" then
            known = true
            elite = info.isElite == true or IsEliteTag(info.tagName)
        end
    elseif GetQuestTagInfo then
        local ok, _, tagName = pcall(GetQuestTagInfo, id)
        if ok then known, elite = true, IsEliteTag(tagName) end
    end
    if known then eliteCache[id] = elite end
    return elite
end

-- returns quests { [id] = rec }, order { id, ... }, watched { [id] = true }
function mod.ReadQuestLog()
    local quests, order, watched = {}, {}, {}
    local zone = ""
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, (C_QuestLog.GetNumQuestLogEntries() or 0) do
            local info = C_QuestLog.GetInfo(i)
            if info then
                if info.isHeader then
                    zone = info.title or ""
                elseif info.questID and info.questID > 0 and not info.isHidden and not info.isTask and not info.isBounty then
                    local id = info.questID
                    quests[id] = { id = id, level = info.level or 0, zone = zone, title = info.title or ("Quest " .. id),
                        state = StateOf(id, info.isComplete), obj = Objectives(id, i),
                        elite = mod.IsEliteQuest(id, tonumber(info.suggestedGroup)) or nil }
                    order[#order + 1] = id
                    if IsWatched(id, i) then watched[id] = true end
                end
            end
        end
    elseif GetNumQuestLogEntries then
        for i = 1, (GetNumQuestLogEntries() or 0) do
            local title, level, group, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
            if isHeader then
                zone = title or ""
            elseif title and questID then
                quests[questID] = { id = questID, level = level or 0, zone = zone, title = title,
                    state = StateOf(questID, isComplete), obj = Objectives(questID, i),
                    elite = mod.IsEliteQuest(questID, tonumber(group)) or nil }
                order[#order + 1] = questID
                if IsWatched(questID, i) then watched[questID] = true end
            end
        end
    end
    return quests, order, watched
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local function SendChunks(payload, target)
    local id = tostring(math.random(100000, 999999))
    local total = math.max(1, math.ceil(#payload / CHUNK))
    for i = 1, total do
        local msg = ("QTS:%s:%d:%d:%s"):format(id, i, total, payload:sub((i - 1) * CHUNK + 1, i * CHUNK))
        -- the core queue paces the parts (bulk prefix, low priority)
        if target then MMT.SendAddon(msg, "WHISPER", target, "BULK", nil, MMT.bulkPrefix)
        else MMT.SendToTeam(msg, true, "BULK", MMT.bulkPrefix) end
    end
end

local function Payload(rec)
    local parts = {}
    for _, id in ipairs(SortedIDs(rec.quests)) do parts[#parts + 1] = EncodeRecord(rec.quests[id]) end
    return rec.hash .. "#" .. table.concat(parts, "~")
end

function mod.SendQuests(target)
    local rec = DB()[MMT.PlayerFull()]
    if not rec then return end
    local payload = Payload(rec)
    M:Debug("quest snapshot to %s (%d bytes)", target and MMT.Repr(target) or "team", #payload)
    SendChunks(payload, target)
end

function mod.OwnHash()
    local key = MMT.PlayerFull()
    local rec = key and DB()[key]
    return rec and rec.hash
end
M:Heartbeat("qt", mod.OwnHash)

---------------------------------------------------------------------------
-- Scanning (debounced) and sending changes
---------------------------------------------------------------------------
local scanned = false   -- first scan done (no announcements for the login state)
local listeners = {}

-- fn(changes, firstScan): changes = { { id, old = rec|nil, new = rec|nil }, ... }
function mod.OnOwnQuestsChanged(fn) listeners[#listeners + 1] = fn end

function mod.Scan(announce)
    local key = MMT.PlayerFull()
    if not key then return end
    local quests, order, watched = mod.ReadQuestLog()
    local old = (DB()[key] and DB()[key].quests) or {}
    -- a quest tracked since the last scan: the tracker shows it (opens its zone,
    -- Tracker.lua). Only with "Only quests you track" (otherwise it shows already),
    -- and not when its progress changed too: the game tracks a quest by itself
    -- on progress, which must not open collapsed zones and quests.
    if scanned and M.db.onlyWatched then
        for id in pairs(watched) do
            if not mod.ownWatched[id] and (not old[id] or EncodeRecord(old[id]) == EncodeRecord(quests[id])) then
                mod.revealQuests[id] = true
            end
        end
    end
    mod.ownOrder, mod.ownWatched = order, watched
    local changes, parts = {}, {}
    for id, rec in pairs(quests) do
        local enc = EncodeRecord(rec)
        if not old[id] or EncodeRecord(old[id]) ~= enc then
            changes[#changes + 1] = { id = id, old = old[id], new = rec }
            parts[#parts + 1] = enc
        end
    end
    for id, rec in pairs(old) do
        if not quests[id] then
            changes[#changes + 1] = { id = id, old = rec }
            parts[#parts + 1] = "-" .. id
        end
    end
    local first = not scanned
    scanned = true
    if #changes == 0 and DB()[key] then
        MMT.Fire("QUESTS_CHANGED", key) -- watched list may have changed
        return
    end
    local rec = Store(key, quests)
    for _, fn in ipairs(listeners) do pcall(fn, changes, first) end
    if announce == false or first then return end
    local msg = "QTD:" .. rec.hash .. "#" .. table.concat(parts, "~")
    if #msg <= 250 then
        MMT.SendToTeam(msg, true)
    else
        mod.SendQuests() -- many quests changed: send a snapshot instead
    end
end

-- (at a vendor: once selling pauses, MMT.Coalesce)
mod.ScanSoon = MMT.Coalesce(function() if M.enabled then mod.Scan() end end, 0.5)

-- A quest tracked or untracked (Shift-click, the menu, the quest log) is read
-- on the next frame instead of after ScanSoon's half second, so the tracker
-- reacts right away. One read per frame, however many events arrive.
local scanNextFrame = false
function mod.ScanNow()
    if scanNextFrame then return end
    scanNextFrame = true
    C_Timer.After(0, function()
        scanNextFrame = false
        if M.enabled then mod.Scan() end
    end)
end

for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_WATCH_UPDATE", "QUEST_WATCH_LIST_CHANGED", "QUEST_ACCEPTED",
    "QUEST_REMOVED", "QUEST_TURNED_IN", "UNIT_QUEST_LOG_CHANGED" }) do
    local valid = C_EventUtils and C_EventUtils.IsEventValid
    if not valid or valid(event) then
        M:On(event, function(unit)
            if event == "UNIT_QUEST_LOG_CHANGED" and unit ~= "player" then return end
            if event == "QUEST_WATCH_LIST_CHANGED" then mod.ScanNow() return end
            mod.ScanSoon()
        end)
    end
end

-- item objectives: looked at again when the bags change too, in case the
-- game's quest log events lag behind the items picked up
M:On("BAG_UPDATE_DELAYED", function() mod.ScanSoon() end)

function mod.OnEnableData()
    scanned = false
    C_Timer.After(2, function()
        if not M.enabled then return end
        mod.Scan(false)
        MMT.BroadcastXP(true) -- tell the team the new hash right away
    end)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local lastRequest = {}
local function Request(key, sender)
    if lastRequest[key] and GetTime() - lastRequest[key] < REQUEST_COOLDOWN then return end
    lastRequest[key] = GetTime()
    M:Debug("quest request to %s", MMT.Repr(sender))
    MMT.SendAddon("QTREQ", "WHISPER", sender)
end

function mod.RequestAll()
    wipe(lastRequest)
    MMT.SendToTeam("QTREQ", true)
end

M:Listen("XP_RECEIVED", function(key, sender, s)
    local hash = tonumber(s.ext and s.ext.qt)
    if not hash then return end
    local rec = DB()[key]
    if not rec or rec.hash ~= hash then Request(key, sender) end
end)

local buffers, lastReply = {}, {}

local function Decode(data)
    local quests = {}
    for s in (data or ""):gmatch("[^~]+") do
        local rec = DecodeRecord(s)
        if rec then quests[rec.id] = rec end
    end
    return quests
end

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if text == "QTREQ" then
        if lastReply[key] and GetTime() - lastReply[key] < 5 then return end
        lastReply[key] = GetTime()
        mod.SendQuests(sender)
        return
    end

    local hash, list = text:match("^QTD:(%d+)#(.*)$")
    if hash then
        local rec = DB()[key]
        local quests = rec and MMT.CopyTable(rec.quests) or {}
        for s in list:gmatch("[^~]+") do
            local removed = s:match("^%-(%d+)$")
            if removed then
                quests[tonumber(removed)] = nil
            else
                local q = DecodeRecord(s)
                if q then quests[q.id] = q end
            end
        end
        rec = Store(key, quests)
        M:Debug("quest delta from %s (%d bytes)", MMT.Repr(sender), #list)
        if rec.hash ~= tonumber(hash) then Request(key, sender) end
        return
    end

    local id, idx, total, chunk = text:match("^QTS:(%d+):(%d+):(%d+):(.*)$")
    if id then
        idx, total = tonumber(idx), tonumber(total)
        if total < 1 or total > 60 or idx < 1 or idx > total then return end
        local buf = buffers[key]
        if not buf or buf.id ~= id then
            buf = { id = id, total = total, got = 0, parts = {} }
            buffers[key] = buf
        end
        if not buf.parts[idx] then buf.parts[idx] = chunk; buf.got = buf.got + 1 end
        if buf.got == buf.total then
            buffers[key] = nil
            local h, data = table.concat(buf.parts):match("^(%d+)#(.*)$")
            if h then
                local rec = Store(key, Decode(data))
                M:Debug("quest snapshot from %s: hash %s / %s", MMT.Repr(sender), h, tostring(rec.hash))
            end
        end
    end
end)

function mod.Clear()
    wipe(DB())
    mod.Scan(false)
end

function mod.QuestCount(rec)
    local n = 0
    if rec then for _ in pairs(rec.quests) do n = n + 1 end end
    return n
end

---------------------------------------------------------------------------
-- Completed elsewhere: quests a team member has open that this character
-- already completed (the game's completed flag, as the Statistics module's
-- quest scan reads it). Each client checks the team's open quests against
-- its own flags and sends the list when it changes:
--   QTC:<id>,<id>,...   (the whole list; QTC+: continues a long one)
-- Stored in M.store.questsDone[teamKey] = { [questID] = true }.
---------------------------------------------------------------------------
local function DoneDB()
    M.store.questsDone = M.store.questsDone or {}
    return M.store.questsDone
end

local FullSet   -- (below: a character's whole list of completed quests)
function mod.CompletedBy(key, questID)
    local d = M.store and M.store.questsDone and M.store.questsDone[key]
    if d and d[questID] then return true end
    local full = FullSet(key)
    return full and full[questID] or false
end

local function FlaggedCompleted(id)
    local f = (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) or IsQuestFlaggedCompleted
    if not f then return false end
    local ok, done = pcall(f, id)
    return ok and done == true
end

mod.FlaggedCompleted = FlaggedCompleted

-- this character's completed quests among the team's open ones
local function OwnDone()
    local me = MMT.PlayerFull()
    local own = me and DB()[me] and DB()[me].quests or {}
    local ids = {}
    for key, rec in pairs(DB()) do
        if key ~= me then
            for id in pairs(rec.quests or {}) do
                if not own[id] and not ids[id] and FlaggedCompleted(id) then ids[id] = true end
            end
        end
    end
    return ids
end

local function ListText(set)
    local t = {}
    for id in pairs(set) do t[#t + 1] = id end
    table.sort(t)
    return t
end

local function SendDone(list, target)
    local parts, cur = {}, ""
    for _, id in ipairs(list) do
        local s = tostring(id)
        if #cur + #s + 1 > 230 then parts[#parts + 1] = cur; cur = s
        else cur = (cur == "") and s or (cur .. "," .. s) end
    end
    parts[#parts + 1] = cur
    for i, p in ipairs(parts) do
        local msg = (i == 1 and "QTC:" or "QTC+:") .. p
        if target then MMT.SendAddon(msg, "WHISPER", target, "BULK", nil, MMT.bulkPrefix)
        else MMT.SendToTeam(msg, true, "BULK", MMT.bulkPrefix) end
    end
end

local lastSent   -- the list sent last ("1,2,3")
function mod.CheckCompleted(force, target)
    local me = MMT.PlayerFull()
    if not me then return end
    local set = OwnDone()
    DoneDB()[me] = set
    local list = ListText(set)
    local text = table.concat(list, ",")
    if target then SendDone(list, target) return end
    if text == lastSent and not force then return end
    lastSent = text
    M:Debug("completed quests the team has open: %s", text ~= "" and text or "none")
    SendDone(list)
    MMT.Fire("QUESTS_CHANGED", me)
end

-- the team's quests changed: check again (debounced)
local checkPending = false
M:Listen("QUESTS_CHANGED", function(key)
    if checkPending or key == "__done" then return end
    checkPending = true
    C_Timer.After(2, function()
        checkPending = false
        if M.enabled then mod.CheckCompleted() end
    end)
end)

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if text == "QTREQ" then
        C_Timer.After(1, function() if M.enabled then mod.CheckCompleted(false, sender) end end)
        return
    end
    local more, list = text:match("^QTC(%+?):(.*)$")
    if not list then return end
    local set = (more == "+" and DoneDB()[key]) or {}
    for id in list:gmatch("%d+") do set[tonumber(id)] = true end
    DoneDB()[key] = set
    MMT.Fire("QUESTS_CHANGED", "__done")
end)

---------------------------------------------------------------------------
-- The whole list: every quest a character ever completed, so a quest someone else
-- picks up while it is offline isn't "missing" for it. Read after login, kept in
-- M.store.questsFull[teamKey] = { h = hash, s = "the IDs, each as the difference to the
-- one before", t }, and given to the team when their copy differs:
--   QFH:<hash>    mine (QFH?: = and tell me yours)     QFR   send me your list
--   QFL:<packed>  the list                             QFA:<id>:<hash>  one more
---------------------------------------------------------------------------
local fullSets = {}   -- [team key] = { [quest ID] = true } (read from the text when needed)
local function FullDB()
    M.store.questsFull = M.store.questsFull or {}
    return M.store.questsFull
end
local function TextOf(set)
    local out, last = {}, 0
    for _, id in ipairs(ListText(set)) do out[#out + 1] = id - last last = id end
    return table.concat(out, ",")
end
local function HashOf(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return ("%08x"):format(h)
end
function FullSet(key)
    local rec = M.store and M.store.questsFull and M.store.questsFull[key]
    if not rec then return nil end
    if not fullSets[key] then
        local set, last = {}, 0
        for d in rec.s:gmatch("%d+") do last = last + tonumber(d) set[last] = true end
        fullSets[key] = set
    end
    return fullSets[key]
end
local function KeepFull(key, set)
    local text = TextOf(set)
    FullDB()[key], fullSets[key] = { h = HashOf(text), s = text, t = time() }, set
    return FullDB()[key].h
end
local function ReadFull()
    local get = C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs
    if not get then return nil end
    local ok, all = pcall(get)
    if not ok or type(all) ~= "table" or #all == 0 then return nil end
    local set = {}
    for _, id in ipairs(all) do if type(id) == "number" then set[id] = true end end
    return set
end
-- is it known what a member completed? (not known: it is never called "missing" a quest)
function mod.CompletedKnown(key)
    return MMT.IsSelf(key) or FullSet(key) ~= nil or MMT.IsOnline(key)
end

local function MyHash()
    local rec = M.store and FullDB()[MMT.PlayerFull() or ""]
    return rec and rec.h
end
M:On("PLAYER_ENTERING_WORLD", function(login, reload)
    if not (login or reload) then return end
    C_Timer.After(15, function()
        local me = MMT.PlayerFull()
        if not (M.enabled and me) then return end
        local set = ReadFull()
        if set then KeepFull(me, set) end
        MMT.SendToTeam("QFH?:" .. (MyHash() or ""), true, "BULK", MMT.bulkPrefix)
        M:Debug("completed quests: %d", set and #ListText(set) or 0)
    end)
end)
M:On("QUEST_TURNED_IN", function(id)
    id = tonumber(id)
    C_Timer.After(3, function()
        local me = MMT.PlayerFull()
        local set = me and FullSet(me)
        if not (M.enabled and set and id) or set[id] or not FlaggedCompleted(id) then return end
        set[id] = true
        MMT.SendToTeam(("QFA:%d:%s"):format(id, KeepFull(me, set)), true, "BULK", MMT.bulkPrefix)
    end)
end)
local asked = {}   -- [team key] = GetTime() of the last QFR
local function Compare(key, sender, hash)
    local rec = FullDB()[key]
    if hash == "" or (rec and rec.h == hash) then return end
    if asked[key] and GetTime() - asked[key] < 60 then return end
    asked[key] = GetTime()
    MMT.SendAddon("QFR", "WHISPER", sender, "BULK", nil, MMT.bulkPrefix)
end
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "QF" or MMT.IsSelf(key) then return end
    if text == "QFR" then
        local rec = FullDB()[MMT.PlayerFull() or ""]
        if rec then MMT.SendLong("QFL:" .. MMT.Pack(rec.s), sender, "BULK") end
        return
    end
    local ask, hash = text:match("^QFH(%??):(%x*)$")
    if hash then
        Compare(key, sender, hash)
        if ask == "?" and MyHash() then
            C_Timer.After(math.random() * 5, function() MMT.SendAddon("QFH:" .. MyHash(), "WHISPER", sender, "BULK", nil, MMT.bulkPrefix) end)
        end
        return
    end
    local id, after = text:match("^QFA:(%d+):(%x+)$")
    if id then
        local set = FullSet(key)
        if set then set[tonumber(id)] = true KeepFull(key, set) end
        Compare(key, sender, after)   -- (something else differs: the whole list)
    else
        local list = text:match("^QFL:(.*)$")
        list = list and MMT.Unpack(list)
        if type(list) ~= "string" or not list:match("^[%d,]+$") then return end
        FullDB()[key], fullSets[key] = { h = HashOf(list), s = list, t = time() }, nil
    end
    MMT.Fire("QUESTS_CHANGED", "__done")
end)

---------------------------------------------------------------------------
-- The members' levels, kept for the time they are offline: M.store.memberLevels[teamKey]
---------------------------------------------------------------------------
local function KeepLevel(key, level)
    level = tonumber(level)
    if not (key and level and level > 0 and M.store) then return end
    M.store.memberLevels = M.store.memberLevels or {}
    M.store.memberLevels[key] = level
end
M:Listen("XP_RECEIVED", function(key, _, s) KeepLevel(key, s and s.level) end)
M:On("PLAYER_ENTERING_WORLD", function() KeepLevel(MMT.PlayerFull(), UnitLevel("player")) end)
M:On("PLAYER_LEVEL_UP", function(level) KeepLevel(MMT.PlayerFull(), level) end)

-- a member's level (the last known one while it is offline), nil: never seen
function mod.MemberLevel(key)
    if MMT.IsSelf(key) then return UnitLevel("player") end
    local s = MMT.status and MMT.status[key]
    if s and (s.level or 0) > 0 then return s.level end
    return M.store and M.store.memberLevels and M.store.memberLevels[key]
end

-- is a quest of this level grey for a character of that level (it gives next to nothing)?
-- The game only answers this for your own character; this is its rule by level. An unknown
-- level isn't grey.
local function GreyFor(questLevel, level)
    if not (questLevel and questLevel > 0 and level and level > 5) then return false end
    if level < 40 then return questLevel <= level - 5 - math.floor(level / 10) end
    if level < 60 then return questLevel <= level - 1 - math.floor(level / 5) end
    return questLevel <= level - 9
end
mod.GreyFor = GreyFor

---------------------------------------------------------------------------
-- For the MMT next Dashboard (core): the team's quests at a glance
---------------------------------------------------------------------------
MMT.QuestDashboard = {
    -- per team member: { key, ready = n, total = n, readyTitles = { ... }, known = synced? }
    Members = function()
        local out = {}
        for _, key in ipairs(MMT.SortedMembers()) do
            local rec = mod.QuestsOf(key)
            local e = { key = key, ready = 0, total = 0, readyTitles = {}, known = rec ~= nil }
            for _, q in pairs(rec and rec.quests or {}) do
                e.total = e.total + 1
                if q.state == 1 then
                    e.ready = e.ready + 1
                    e.readyTitles[#e.readyTitles + 1] = q.title
                end
            end
            table.sort(e.readyTitles)
            out[#out + 1] = e
        end
        return out
    end,
    -- quests some members of a profile (nil: the active one) have and others of the same
    -- profile neither have nor completed: { { id, title, have = n, holders = { key, ... },
    -- missing = { key, ... } }, ... }, most missing first. A member whose completed quests
    -- aren't known isn't listed as missing, nor one the quest is grey for (hideGreyMissing).
    Unshared = function(profile)
        local members, byID = nil, {}
        if profile and profile ~= MMT.profileName then
            local p = MMTDB.profiles and MMTDB.profiles[profile]
            local team = p and p.team or {}
            members = {}
            for key in pairs(team) do members[#members + 1] = key end
            table.sort(members, function(a, b)
                local x, y = team[a].order or 999, team[b].order or 999
                if x ~= y then return x < y end
                return a < b
            end)
        else
            members = MMT.SortedMembers()
        end
        for _, key in ipairs(members) do
            local rec = mod.QuestsOf(key)
            for id, q in pairs(rec and rec.quests or {}) do
                byID[id] = byID[id] or { id = id, title = q.title, level = 0, holders = {} }
                byID[id].level = math.max(byID[id].level, q.level or 0)
                byID[id].holders[key] = true
            end
        end
        local out = {}
        for id, e in pairs(byID) do
            local missing = {}
            local function Grey(key) return M.db.hideGreyMissing ~= false and GreyFor(e.level, mod.MemberLevel(key)) end
            for _, key in ipairs(members) do
                if not e.holders[key] and not Grey(key) and mod.QuestsOf(key) and mod.CompletedKnown(key) and not mod.CompletedBy(key, id)
                    and not (MMT.IsSelf(key) and FlaggedCompleted(id)) then missing[#missing + 1] = key end
            end
            if #missing > 0 then
                local holders = {}
                for _, key in ipairs(members) do if e.holders[key] then holders[#holders + 1] = key end end
                out[#out + 1] = { id = id, title = e.title, have = #holders, holders = holders, missing = missing }
            end
        end
        table.sort(out, function(a, b)
            if #a.missing ~= #b.missing then return #a.missing > #b.missing end
            return tostring(a.title) < tostring(b.title)
        end)
        return out
    end,
    -- quick settings: the automation options of Quest Tracker
    Get = function(key) return M.db[key] end,
    Set = function(key, v) M.db[key] = v end,
}
