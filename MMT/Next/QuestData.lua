-- MMT next: the quest logs of the team and what everybody completed. The core's own
-- record, so it works without the Quest Tracker module. Modules read it as ns.Data
-- (Quests, QuestMembers, UnsharedQuests, QuestDone, QuestHistory).
--
-- Saved in MMTLedgerDB:
--   qlog[key]  = { quests = { [quest ID] = { id, level, zone, title, state (0 in progress,
--                1 ready to turn in, -1 failed), elite, obj = { { have, need, done, text }, ... } } },
--                hash, time }
--   qdone[key] = { [quest ID] = true }: completed ones among the team's open quests
--   qfull[key] = { h = hash, s = every completed quest ID (each as the difference to the one before), t }
--   qhist[character of this account][quest ID] = every quest it ever had: one line, tab-separated:
--                status (A accepted | C completed | X abandoned), title, quest level, character
--                level, XP, money, accepted, completed, abandoned, zone key
--
-- Team messages: the same as Quest Tracker's, so both understand each other whichever of them
-- runs. While Quest Tracker runs here it sends them, else the core does:
--   heartbeat qt=<hash>, QTREQ, QTS:<id>:<i>:<n>:<data>, QTD:<hash>#<changes>
--   QTC:<ids>  QFH[?]:<hash>  QFR  QFL:<list>  QFA:<id>:<hash>

local _, ns = ...
local Ledger, Data = ns.Ledger, ns.Data
local mod, M = {}, {}
function M:Debug(fmt, ...) ns.Debug("ledger: " .. fmt, ...) end
local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local function CoreSends() return not Ledger.ModuleOn("QuestTracker") end
local function Changed(key) ns.Fire("LEDGER_QUESTS", key) end
local CHUNK, REQUEST_COOLDOWN = 200, 30

---------------------------------------------------------------------------
-- Encoding
---------------------------------------------------------------------------
-- separators: ^ between fields, ~ between records, # after the hash
local function Clean(s)
    s = tostring(s or "")
    if ns.IsSecret(s) then return "" end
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

---------------------------------------------------------------------------
-- Database
---------------------------------------------------------------------------
local function Part(name)
    local d = Ledger.DB()
    d[name] = d[name] or {}
    return d[name]
end
local function DB() return Part("qlog") end
local function Store(key, quests)
    local rec = { quests = quests, hash = Hash(quests), time = time() }
    DB()[key] = rec
    Changed(key)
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
    if ok and type(n) == "number" and not ns.IsSecret(n) then return n end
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
        return type(name) == "string" and not ns.IsSecret(name)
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

-- quests { [id] = rec }
function mod.ReadLog()
    local quests = {}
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
            end
        end
    end
    return quests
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
        if target then ns.SendAddon(msg, "WHISPER", target, "BULK", nil, ns.bulkPrefix)
        else ns.SendToTeam(msg, true, "BULK", ns.bulkPrefix) end
    end
end

local function Payload(rec)
    local parts = {}
    for _, id in ipairs(SortedIDs(rec.quests)) do parts[#parts + 1] = EncodeRecord(rec.quests[id]) end
    return rec.hash .. "#" .. table.concat(parts, "~")
end

function mod.SendQuests(target)
    local rec = DB()[ns.PlayerFull()]
    if not rec then return end
    local payload = Payload(rec)
    M:Debug("quest snapshot to %s (%d bytes)", target and ns.Repr(target) or "team", #payload)
    SendChunks(payload, target)
end

-- (while Quest Tracker runs, the heartbeat carries its hash)
ns.CoreHeartbeat("qt", function()
    local rec = CoreSends() and ns.PlayerFull() and DB()[ns.PlayerFull()]
    return rec and rec.hash or nil
end)

---------------------------------------------------------------------------
-- Reading (debounced; later while Quest Tracker reads it too) and sending changes
---------------------------------------------------------------------------
local scanned = false
local function Scan()
    local key = ns.PlayerFull()
    if not key then return end
    local quests = mod.ReadLog()
    local old, parts = DB()[key] and DB()[key].quests or {}, {}
    for id, rec in pairs(quests) do
        local enc = EncodeRecord(rec)
        if not old[id] or EncodeRecord(old[id]) ~= enc then parts[#parts + 1] = enc end
    end
    for id in pairs(old) do if not quests[id] then parts[#parts + 1] = "-" .. id end end
    local first = not scanned
    scanned = true
    if #parts == 0 and DB()[key] then return end
    local rec = Store(key, quests)
    if first or not CoreSends() then return end
    local msg = "QTD:" .. rec.hash .. "#" .. table.concat(parts, "~")
    if #msg <= 250 then ns.SendToTeam(msg, true) else mod.SendQuests() end
end
local fast, slow = ns.Coalesce(Scan, 0.5), ns.Coalesce(Scan, 2)
local function ScanSoon() if CoreSends() then fast() else slow() end end
for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "BAG_UPDATE_DELAYED" }) do ns.On(event, ScanSoon) end
ns.On("UNIT_QUEST_LOG_CHANGED", function(unit) if unit == "player" then ScanSoon() end end)
ns.On("PLAYER_LOGIN", function()
    C_Timer.After(3, function()
        Scan()
        if CoreSends() then ns.BroadcastXP(true) end   -- the team knows the new hash right away
    end)
end)

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local lastRequest = {}
local function Request(key, sender, hash)
    if not CoreSends() then   -- (it asks, the answer reaches both; what it has already is taken from it)
        local list = Ledger.StatsStore("QuestTracker").quests
        local rec = type(list) == "table" and list[key]
        if type(rec) == "table" and rec.hash == hash and type(rec.quests) == "table" then Store(key, ns.CopyTable(rec.quests)) end
        return
    end
    if lastRequest[key] and GetTime() - lastRequest[key] < REQUEST_COOLDOWN then return end
    lastRequest[key] = GetTime()
    M:Debug("quest request to %s", ns.Repr(sender))
    ns.SendAddon("QTREQ", "WHISPER", sender)
end

ns.Listen("XP_RECEIVED", function(key, sender, s)
    local hash = tonumber(s.ext and s.ext.qt)
    if not hash then return end
    local rec = DB()[key]
    if not rec or rec.hash ~= hash then Request(key, sender, hash) end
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

ns.Listen("TEAM_MESSAGE", function(key, sender, text)
    if type(text) ~= "string" or ns.IsSelf(key) then return end
    if text == "QTREQ" then
        if not CoreSends() then return end
        if lastReply[key] and GetTime() - lastReply[key] < 5 then return end
        lastReply[key] = GetTime()
        mod.SendQuests(sender)
        return
    end

    local hash, list = text:match("^QTD:(%d+)#(.*)$")
    if hash then
        local rec = DB()[key]
        local quests = rec and ns.CopyTable(rec.quests) or {}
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
        M:Debug("quest delta from %s (%d bytes)", ns.Repr(sender), #list)
        if rec.hash ~= tonumber(hash) then Request(key, sender, tonumber(hash)) end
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
                M:Debug("quest snapshot from %s: hash %s / %s", ns.Repr(sender), h, tostring(rec.hash))
            end
        end
    end
end)

---------------------------------------------------------------------------
-- Completed elsewhere: quests a team member has open that this character
-- already completed (the game's completed flag). Each client checks the team's open quests against
-- its own flags and sends the list when it changes:
--   QTC:<id>,<id>,...   (the whole list; QTC+: continues a long one)
-- Stored in qdone[key] = { [questID] = true }.
---------------------------------------------------------------------------
local function DoneDB()
    return Part("qdone")
end

local FullSet   -- (below: a character's whole list of completed quests)
function mod.CompletedBy(key, questID)
    local d = DoneDB()[key]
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
    local me = ns.PlayerFull()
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
        if target then ns.SendAddon(msg, "WHISPER", target, "BULK", nil, ns.bulkPrefix)
        else ns.SendToTeam(msg, true, "BULK", ns.bulkPrefix) end
    end
end

local lastSent   -- the list sent last ("1,2,3")
function mod.CheckCompleted(force, target)
    local me = ns.PlayerFull()
    if not me then return end
    local set = OwnDone()
    DoneDB()[me] = set
    local list = ListText(set)
    local text = table.concat(list, ",")
    if target then SendDone(list, target) return end
    if text == lastSent and not force then return end
    lastSent = text
    M:Debug("completed quests the team has open: %s", text ~= "" and text or "none")
    if CoreSends() then SendDone(list) end
    Changed(me)
end

-- the team's quests changed: check again (debounced)
local checkPending = false
ns.Listen("LEDGER_QUESTS", function(key)
    if checkPending or key == "__done" then return end
    checkPending = true
    C_Timer.After(2, function()
        checkPending = false
        mod.CheckCompleted()
    end)
end)

ns.Listen("TEAM_MESSAGE", function(key, sender, text)
    if text == "QTREQ" then
        C_Timer.After(1, function() if CoreSends() then mod.CheckCompleted(false, sender) end end)
        return
    end
    local more, list = text:match("^QTC(%+?):(.*)$")
    if not list then return end
    local set = (more == "+" and DoneDB()[key]) or {}
    for id in list:gmatch("%d+") do set[tonumber(id)] = true end
    DoneDB()[key] = set
    Changed("__done")
end)

---------------------------------------------------------------------------
-- The whole list: every quest a character ever completed, so a quest someone else
-- picks up while it is offline isn't "missing" for it. Read after login, kept in
-- qfull[key] = { h = hash, s = "the IDs, each as the difference to the
-- one before", t }, and given to the team when their copy differs:
--   QFH:<hash>    mine (QFH?: = and tell me yours)     QFR   send me your list
--   QFL:<packed>  the list                             QFA:<id>:<hash>  one more
---------------------------------------------------------------------------
local fullSets = {}   -- [team key] = { [quest ID] = true } (read from the text when needed)
local function FullDB()
    return Part("qfull")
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
    local rec = Part("qfull")[key]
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
    return ns.IsSelf(key) or FullSet(key) ~= nil or ns.IsOnline(key)
end

local function MyHash()
    local rec = FullDB()[ns.PlayerFull() or ""]
    return rec and rec.h
end
ns.On("PLAYER_ENTERING_WORLD", function(login, reload)
    if not (login or reload) then return end
    C_Timer.After(15, function()
        local me = ns.PlayerFull()
        if not me then return end
        local set = ReadFull()
        if set then KeepFull(me, set) end
        if CoreSends() then ns.SendToTeam("QFH?:" .. (MyHash() or ""), true, "BULK", ns.bulkPrefix) end
        M:Debug("completed quests: %d", set and #ListText(set) or 0)
    end)
end)
ns.On("QUEST_TURNED_IN", function(id)
    id = tonumber(id)
    C_Timer.After(3, function()
        local me = ns.PlayerFull()
        local set = me and FullSet(me)
        if not (set and id) or set[id] or not FlaggedCompleted(id) then return end
        set[id] = true
        local hash = KeepFull(me, set)
        if CoreSends() then ns.SendToTeam(("QFA:%d:%s"):format(id, hash), true, "BULK", ns.bulkPrefix) end
    end)
end)
local asked = {}   -- [team key] = GetTime() of the last QFR
local function Compare(key, sender, hash)
    local rec = FullDB()[key]
    if hash == "" or (rec and rec.h == hash) then return end
    if not CoreSends() then
        local list = Ledger.StatsStore("QuestTracker").questsFull
        local theirs = type(list) == "table" and list[key]
        if type(theirs) == "table" and theirs.h == hash and type(theirs.s) == "string" then
            FullDB()[key], fullSets[key] = { h = theirs.h, s = theirs.s, t = theirs.t }, nil
        end
        return
    end
    if asked[key] and GetTime() - asked[key] < 60 then return end
    asked[key] = GetTime()
    ns.SendAddon("QFR", "WHISPER", sender, "BULK", nil, ns.bulkPrefix)
end
ns.Listen("TEAM_MESSAGE", function(key, sender, text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "QF" or ns.IsSelf(key) then return end
    if text == "QFR" then
        local rec = FullDB()[ns.PlayerFull() or ""]
        if rec and CoreSends() then ns.SendLong("QFL:" .. ns.Pack(rec.s), sender, "BULK") end
        return
    end
    local ask, hash = text:match("^QFH(%??):(%x*)$")
    if hash then
        Compare(key, sender, hash)
        if ask == "?" and MyHash() and CoreSends() then
            C_Timer.After(math.random() * 5, function() ns.SendAddon("QFH:" .. MyHash(), "WHISPER", sender, "BULK", nil, ns.bulkPrefix) end)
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
        list = list and ns.Unpack(list)
        if type(list) ~= "string" or not list:match("^[%d,]+$") then return end
        FullDB()[key], fullSets[key] = { h = HashOf(list), s = list, t = time() }, nil
    end
    Changed("__done")
end)

---------------------------------------------------------------------------
-- Every quest of this account's characters (qhist, never pruned)
---------------------------------------------------------------------------
local QF = { "st", "n", "l", "cl", "xp", "cp", "ta", "tc", "tx", "z" }
local TEXT = { st = true, n = true, z = true }
local function PackQ(q)
    local out = {}
    for i, f in ipairs(QF) do out[i] = q[f] == nil and "" or (tostring(q[f]):gsub("[\t\n]", " ")) end
    return (table.concat(out, "\t"):gsub("\t+$", ""))
end
local function UnpackQ(line)
    local q, i = {}, 1
    for v in (line .. "\t"):gmatch("([^\t]*)\t") do
        local f = QF[i]
        if f and v ~= "" then q[f] = TEXT[f] and v or tonumber(v) end
        i = i + 1
    end
    return q
end
local function History(key)
    local h = Part("qhist")
    h[key] = h[key] or {}
    return h[key]
end
local function Note(id, fields)
    local me = ns.PlayerFull()
    id = tonumber(Plain(id))
    if not me or not id then return end
    local h = History(me)
    local q = h[id] and UnpackQ(h[id]) or {}
    for k, v in pairs(fields) do q[k] = v end
    local rec = DB()[me] and DB()[me].quests[id]
    if rec then q.n, q.l = q.n or rec.title, q.l or rec.level end
    q.n = q.n or C_QuestLog and C_QuestLog.GetTitleForQuestID and Plain(ns.Safe(C_QuestLog.GetTitleForQuestID, id)) or nil
    h[id] = PackQ(q)
end
Ledger.Listen(function(e)
    if e.k ~= "quest" or e.im or not e.s then return end
    if e.st == "accept" then Note(e.s, { st = "A", ta = e.t, n = e.n })
    elseif e.st == "abandon" then Note(e.s, { st = "X", tx = e.t, n = e.n })
    elseif e.st == "turnin" then Note(e.s, { st = "C", tc = e.t, cl = e.lv, z = e.z, n = e.n }) end
end)
ns.On("QUEST_TURNED_IN", function(id, xp, money)
    local x, m = tonumber(Plain(xp)), tonumber(Plain(money))
    C_Timer.After(0.1, function() Note(id, { xp = x, cp = m }) end)
end)
-- an older record of a quest (Import.lua): fills what isn't known yet
function Data.OldQuest(key, id, old)
    local h = History(key)
    local q = h[id] and UnpackQ(h[id]) or {}
    for _, f in ipairs(QF) do if q[f] == nil then q[f] = old[f] end end
    h[id] = PackQ(q)
end
-- a character's quests: { [quest ID] = { st, n, l, cl, xp, cp, ta, tc, tx, z } }
function Data.QuestHistory(key)
    local out = {}
    for id, line in pairs(Part("qhist")[key or ns.PlayerFull() or ""] or {}) do out[id] = UnpackQ(line) end
    return out
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------
-- is a quest of this level grey for a character of that level (it gives next to nothing)?
-- The game only answers this for your own character; this is its rule by level. An unknown
-- level isn't grey.
local function GreyFor(questLevel, level)
    if not (questLevel and questLevel > 0 and level and level > 5) then return false end
    if level < 40 then return questLevel <= level - 5 - math.floor(level / 10) end
    if level < 60 then return questLevel <= level - 1 - math.floor(level / 5) end
    return questLevel <= level - 9
end

Data.GreyFor = GreyFor
-- a team member's quest log as last heard: { quests, hash, time }, nil: not synced
function Data.Quests(key) return DB()[key] end
-- did a character complete a quest? true / false, nil: its completed quests aren't known
function Data.QuestDone(key, id)
    if ns.IsSelf(key) and FlaggedCompleted(id) then return true end
    if mod.CompletedBy(key, id) then return true end
    if mod.CompletedKnown(key) then return false end
end
-- every completed quest of a character as the game lists them: { [quest ID] = true }, nil: not known
function Data.CompletedQuests(key) return FullSet(key) end
-- per team member: { { key, ready, total, readyTitles = { ... }, known = synced? }, ... }
function Data.QuestMembers()
    local out = {}
    for _, key in ipairs(ns.SortedMembers()) do
        local rec = DB()[key]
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
end
-- quests some members of a profile (nil: the active one) have and others of it neither have
-- nor completed: { { id, title, have, holders = { key, ... }, missing = { key, ... } }, ... },
-- most missing first. Left out: members whose completed quests aren't known, and those the
-- quest is grey for (setting hideGreyMissing).
function Data.UnsharedQuests(profile)
    local members, byID = nil, {}
    if profile and profile ~= ns.profileName then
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
        members = ns.SortedMembers()
    end
    for _, key in ipairs(members) do
        for id, q in pairs(DB()[key] and DB()[key].quests or {}) do
            local e = byID[id] or { id = id, title = q.title, level = 0, holders = {} }
            byID[id] = e
            e.level = math.max(e.level, q.level or 0)
            e.holders[key] = true
        end
    end
    local out, hide = {}, Data.Get("hideGreyMissing") ~= false
    for id, e in pairs(byID) do
        local missing, holders = {}, {}
        for _, key in ipairs(members) do
            if e.holders[key] then holders[#holders + 1] = key
            elseif DB()[key] and not (hide and GreyFor(e.level, Data.LevelOf(key))) and Data.QuestDone(key, id) == false then missing[#missing + 1] = key end
        end
        if #missing > 0 then out[#out + 1] = { id = id, title = e.title, have = #holders, holders = holders, missing = missing } end
    end
    table.sort(out, function(a, b)
        if #a.missing ~= #b.missing then return #a.missing > #b.missing end
        return tostring(a.title) < tostring(b.title)
    end)
    return out
end
