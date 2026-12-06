-- MMT Loot Distribution: boss loot reminder, part 2 - quest items on ordinary mobs
-- (option blMobs of the boss loot reminder, BossLoot.lua).
--
-- When a character has looted a creature (not a watched boss), it tells the team which
-- corpse it was:
--   QLG:<guid> :<name>:<itemID>=<item>;...   (the quest items in the looter's own window)
-- Which creature drops which quest item, from three sources (Questie isn't needed):
--   - the quest items in the looter's window (when it is on the quest too: the first kill);
--   - a list learned from every loot window of the team (saved, M.db.qlLearn[npc][item] = name);
--   - Questie's drop list, when Questie is loaded.
-- Each team member that still needs one of them (an unfinished item objective in its quest
-- log) asks the game whether that corpse still has loot for it, and tells the team while the
-- answer changes:
--   QLK:<guid> :<1|0>:<item>:<name>     1 = loot left for me on it, 0 = looted
-- The reminder character names them once, a moment later, and once more if still not looted.
--
-- One copy for the whole group or one for each? The game's answer per character tells: a
-- quest item someone else took is no longer loot for the others, so they aren't named.

local _, mod = ...
local MMT = MMT
local M = mod.M

local CHECK_EVERY = 3        -- s: my corpse check while one has loot for me
local KEEP = 120             -- s: a corpse is watched this long
local FIRST, AGAIN = 3, 30   -- s: the reminder after the first report, and once more
local qls = { shared = 0, got = 0, sent = 0, shown = 0, needs = 0, learned = 0, questie = false }
mod.qls = qls

local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or v == nil or MMT.IsSecret(v) then return nil end
    return v
end

local function On()
    return mod.BossLootActive and mod.BossLootActive() and M.db.blMobs and true or false
end

local function Wipe(t) for k in pairs(t) do t[k] = nil end end

local function NpcOf(guid)
    return tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
end

---------------------------------------------------------------------------
-- What I need: [creature ID] = item name (my unfinished quest items, by Questie)
---------------------------------------------------------------------------
local function DB()
    local L = rawget(_G, "QuestieLoader")
    if type(L) ~= "table" or type(L.ImportModule) ~= "function" then return nil end
    local ok, db = pcall(L.ImportModule, L, "QuestieDB")
    if ok and type(db) == "table" and type(db.QueryItemSingle) == "function" and type(db.QueryQuestSingle) == "function" then
        return db
    end
end

local need, dirty = {}, true  -- [npc] = item name (by Questie)
local wanted = {}            -- [item name, lower case] = item name: my unfinished item objectives

local function GameObjectives(questID)
    if C_QuestLog and C_QuestLog.GetQuestObjectives then
        local ok, list = pcall(C_QuestLog.GetQuestObjectives, questID)
        if ok and type(list) == "table" then return list end
    end
    return {}
end

local function Query(db, fn, id, key)
    local ok, v = pcall(db[fn], id, key)
    if ok then return v end
end

local function AddQuest(db, questID, complete)
    questID = tonumber(questID)
    if not questID or questID <= 0 or complete == 1 or complete == true then return end
    local objectives = Query(db, "QueryQuestSingle", questID, "objectives")
    local items = type(objectives) == "table" and objectives[3]
    if type(items) ~= "table" then return end
    local game = GameObjectives(questID)
    for _, it in pairs(items) do
        local itemID = type(it) == "table" and tonumber(it[1])
        if itemID then
            local name = Query(db, "QueryItemSingle", itemID, "name")
            name = type(name) == "string" and name or nil
            local done = false
            if name then
                for _, o in ipairs(game) do
                    if type(o) == "table" and type(o.text) == "string" and not MMT.IsSecret(o.text) and o.text:find(name, 1, true) then
                        done = o.finished == true
                    end
                end
            end
            if not done then
                local npcs = Query(db, "QueryItemSingle", itemID, "npcDrops")
                if type(npcs) == "table" then
                    for _, npc in pairs(npcs) do
                        npc = tonumber(npc)
                        if npc then need[npc] = name or ("item " .. itemID) end
                    end
                end
            end
        end
    end
end

-- my quest log's item objectives that aren't done ("Red Bandana: 2/10")
local function AddWanted(questID)
    for _, o in ipairs(GameObjectives(questID)) do
        if type(o) == "table" and not o.finished and type(o.text) == "string" and not MMT.IsSecret(o.text)
            and (o.type == "item" or o.type == nil) then
            local name = o.text:match("^(.-):%s*%d+%s*/%s*%d+") or (o.type == "item" and o.text) or nil
            if name and name ~= "" then wanted[name:lower()] = name end
        end
    end
end

local function Rebuild()
    dirty = false
    Wipe(need)
    Wipe(wanted)
    local db = DB()
    qls.questie = db ~= nil
    local function Add(id, complete)
        id = tonumber(id)
        if not id or id <= 0 or complete == 1 or complete == true then return end
        AddWanted(id)
        if db then AddQuest(db, id, complete) end
    end
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, (Safe(C_QuestLog.GetNumQuestLogEntries) or 0) do
            local info = Safe(C_QuestLog.GetInfo, i)
            if type(info) == "table" and not info.isHeader then Add(info.questID, info.isComplete) end
        end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
        for i = 1, (Safe(GetNumQuestLogEntries) or 0) do
            local ok, _, _, _, isHeader, _, complete, _, id = pcall(GetQuestLogTitle, i)
            if ok and not isHeader then Add(id, complete) end
        end
    end
    local n = 0
    for _ in pairs(need) do n = n + 1 end
    qls.needs = n
end

function mod.QuestLootNeed()
    if dirty then Rebuild() end
    return need
end
function mod.QuestLootDirty() dirty = true end
function mod.QuestLootWanted() if dirty then Rebuild() end return wanted end

-- learned: which creature dropped which quest item (any team member's loot window)
local function Learn(npc, itemID, name)
    if not (npc and itemID and type(name) == "string" and name ~= "") then return end
    M.db.qlLearn = M.db.qlLearn or {}
    local t = M.db.qlLearn[npc]
    if not t then t = {}; M.db.qlLearn[npc] = t end
    if t[itemID] ~= name then t[itemID] = name; qls.learned = qls.learned + 1 end
end
mod.QuestLootLearn = Learn

local function Learned(npc) return M.db.qlLearn and M.db.qlLearn[npc] end

M:On("QUEST_LOG_UPDATE", function() dirty = true end)
M:On("QUEST_ACCEPTED", function() dirty = true end)
M:On("QUEST_REMOVED", function() dirty = true end)

---------------------------------------------------------------------------
-- The looter: which corpse it was
---------------------------------------------------------------------------
local opened = {}            -- [guid] = { name, items = { [itemID] = name } }, of my open loot window
local function E(s) return (mod.Esc(s):gsub(":", "%%3A")) end
local sharedAt = {}          -- [guid] = GetTime(): told the team already

local function OnLootOpened()
    Wipe(opened)
    if not On() or not GetNumLootItems or not GetLootSourceInfo then return end
    local tname, tguid = Safe(UnitName, "target"), Safe(UnitGUID, "target")
    for i = 1, (Safe(GetNumLootItems) or 0) do
        -- a quest item in this slot?
        local itemID, itemName
        local link = Safe(GetLootSlotLink, i)
        if GetLootSlotInfo then
            local ok, _, n, _, _, _, _, isQuest, questID = pcall(GetLootSlotInfo, i)
            if ok and ((isQuest == true and not MMT.IsSecret(isQuest)) or (type(questID) == "number" and not MMT.IsSecret(questID) and questID > 0)) then
                itemID = type(link) == "string" and tonumber(link:match("item:(%d+)"))
                itemName = type(link) == "string" and link:match("%[(.-)%]") or (type(n) == "string" and not MMT.IsSecret(n) and n) or nil
            end
        end
        local src = { pcall(GetLootSourceInfo, i) }
        for s = 2, #src, 2 do
            local guid = src[s]
            if type(guid) == "string" and not MMT.IsSecret(guid) and guid:find("^Creature%-")
                and not (mod.BossLootKnown and mod.BossLootKnown(guid)) then
                local o = opened[guid] or { name = (guid == tguid and tname) or "", items = {} }
                opened[guid] = o
                if itemID and itemName then
                    o.items[itemID] = itemName
                    Learn(NpcOf(guid), itemID, itemName)
                end
            end
        end
    end
end

local function OnLootClosed()
    if not next(opened) then return end
    local now = GetTime()
    for guid, t in pairs(sharedAt) do if now - t > KEEP then sharedAt[guid] = nil end end
    for guid, o in pairs(opened) do
        if not sharedAt[guid] then
            sharedAt[guid] = now
            local items = {}
            for id, n in pairs(o.items) do items[#items + 1] = ("%d=%s"):format(id, E(n)) end
            table.sort(items)
            MMT.SendToTeam(("QLG:%s:%s:%s"):format(guid, E(o.name), table.concat(items, ";")), true)
            qls.shared = qls.shared + 1
        end
    end
    Wipe(opened)
end

---------------------------------------------------------------------------
-- Each member: a corpse with a quest item I need
---------------------------------------------------------------------------
local watch = {}             -- [guid] = { at, item, name, left, sent }
local ticker
local OnReport               -- (below)

local function NpcName(npc)
    local db = DB()
    local n = db and Query(db, "QueryNPCSingle", npc, "name")
    return type(n) == "string" and n or nil
end

local function CheckWatch()
    local now = GetTime()
    for guid, w in pairs(watch) do
        if now - w.at > KEEP then
            watch[guid] = nil
        else
            local ok, left = pcall(CanLootUnit, guid)
            if ok and left ~= nil and not MMT.IsSecret(left) and left ~= w.left then
                w.left = left and true or false
                if w.left then w.sent = true end
                if w.sent then
                    local body = ("%s:%d:%s:%s"):format(guid, w.left and 1 or 0, mod.Esc(w.item), mod.Esc(w.name))
                    MMT.SendToTeam("QLK:" .. body, true)
                    qls.sent = qls.sent + 1
                    OnReport(MMT.PlayerFull(), nil, body)
                end
                if not w.left then watch[guid] = nil end
            end
        end
    end
    if not next(watch) and ticker then ticker:Cancel(); ticker = nil end
end
mod.QuestLootCheck = CheckWatch

local function OnCorpse(key, _, body)
    if not On() or type(CanLootUnit) ~= "function" then return end
    local guid, rest = body:match("^([^:]+):?(.*)$")
    if not guid or not guid:find("^Creature%-") or watch[guid] then return end
    local npc = NpcOf(guid)
    if not npc then return end
    local name, list = rest:match("^([^:]*):?(.*)$")
    -- the looter's quest items: learn them, and they are candidates
    local cands = {}
    for id, n in (list or ""):gmatch("(%d+)=([^;]+)") do
        n = mod.Unesc(n)
        Learn(npc, tonumber(id), n)
        cands[#cands + 1] = n
    end
    for _, n in pairs(Learned(npc) or {}) do cands[#cands + 1] = n end
    local want = mod.QuestLootWanted()
    local item
    for _, n in ipairs(cands) do if want[n:lower()] then item = want[n:lower()] break end end
    item = item or mod.QuestLootNeed()[npc]        -- (Questie's list)
    if not item then return end
    qls.got = qls.got + 1
    name = name ~= "" and mod.Unesc(name) or NpcName(npc) or "a mob"
    watch[guid] = { at = GetTime(), item = item, name = name }
    C_Timer.After(0.5, CheckWatch)
    if not ticker and C_Timer.NewTicker then ticker = C_Timer.NewTicker(CHECK_EVERY, CheckWatch) end
end

---------------------------------------------------------------------------
-- The reminder
---------------------------------------------------------------------------
local corpses = {}           -- [guid] = { at, name, left = { [key] = item }, n }

local function Who(key) return MMT.ShownName and MMT.ShownName(key) or (key:match("^[^-]+")) end

function mod.QuestLootLeft(guid)
    local c = corpses[guid]
    local out = {}
    if not c then return out end
    for key, item in pairs(c.left) do out[#out + 1] = { key = key, item = item } end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
end

local function Remind(guid)
    local c = corpses[guid]
    if not c or not (mod.BossLootShowsHere and mod.BossLootShowsHere()) then return end
    local list = mod.QuestLootLeft(guid)
    if #list == 0 then return end
    local parts = {}
    for i, e in ipairs(list) do parts[i] = ("%s (%s)"):format(Who(e.key), e.item) end
    MMT.Print("|cffffff4dQuest loot on %s:|r %s", c.name, table.concat(parts, ", "))
    if M.db.blSound and PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_OPEN or 875, "Master") end
    qls.shown = qls.shown + 1
end
mod.QuestLootRemind = Remind

OnReport = function(key, _, body)
    local guid, left, item, name = body:match("^([^:]+):([01]):([^:]*):?(.*)$")
    if not guid then return end
    local now = GetTime()
    for g, c in pairs(corpses) do if now - c.at > KEEP then corpses[g] = nil end end
    local c = corpses[guid]
    if not c then
        if left ~= "1" then return end
        c = { at = now, name = name ~= "" and mod.Unesc(name) or "a mob", left = {} }
        corpses[guid] = c
        C_Timer.After(FIRST, function() if corpses[guid] == c then Remind(guid) end end)
        C_Timer.After(FIRST + AGAIN, function() if corpses[guid] == c then Remind(guid) end end)
    end
    c.left[key] = left == "1" and mod.Unesc(item) or nil
    if not next(c.left) then corpses[guid] = nil end
end

M:On("LOOT_OPENED", function() local ok, err = pcall(OnLootOpened) if not ok then M:Debug("quest loot: %s", tostring(err)) end end)
M:On("LOOT_CLOSED", function()
    C_Timer.After(0.3, function() pcall(OnLootClosed) end)
    if next(watch) then C_Timer.After(0.5, CheckWatch) end
end)

mod.QuestLootTags = { QLG = OnCorpse, QLK = function(...) return OnReport(...) end }

function mod.QuestLootReport(add)
    local n = 0
    for _ in pairs(watch) do n = n + 1 end
    local mobs, w = 0, 0
    for _ in pairs(M.db.qlLearn or {}) do mobs = mobs + 1 end
    for _ in pairs(mod.QuestLootWanted()) do w = w + 1 end
    add(("Quest loot: on=%s wanted=%d learnedMobs=%d questie=%s questieMobs=%d shared=%d got=%d watching=%d sent=%d shown=%d"):format(tostring(On()),
        w, mobs, tostring(qls.questie), qls.needs, qls.shared, qls.got, n, qls.sent, qls.shown))
end

-- for the tests
mod.QuestLoot = { watch = watch, corpses = corpses, OnCorpse = OnCorpse, OnReport = function(...) return OnReport(...) end,
    Rebuild = Rebuild, sharedAt = sharedAt }
