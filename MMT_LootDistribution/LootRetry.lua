-- MMT Loot Distribution: loot retry. When several team members open the same corpse at
-- once (a quest item each of them can loot), the game lets only one of them loot it;
-- the others get an empty loot window or an error and have to close it and loot again.
-- Addons can't open a loot window (that needs your key press), so MMT makes the next
-- press work at once and tells you who still has to loot:
--   1. a failed try (an empty loot window on a corpse, or the game's "busy" error):
--      the empty window is closed at once, and the team is told "I want to loot it":
--        LRW:<guid or ->:<name>
--   2. the member whose window is open on that corpse, when it isn't the character you
--      play (the FTL leader) and its master loot is handed out, takes its own quest
--      items and closes the window, so the corpse is free sooner (lrYield)
--   3. a window on the corpse closed (the corpse is free):   LRF:<guid or ->
--      a member that got its loot after a failed try:          LRS:<guid or ->
--   4. where the reminders show (Boss Loot > "Show the reminder"): "Loot again:
--      Monika, Elsa" as raid warning text with a sound, when the corpse is free (or 3
--      seconds after the first failed try), until they have looted it (20 s at most).
--      "Only for bosses" (lrCueBoss): only tries on a boss's corpse - the try sends ":B"
--      after the name (LRW:<guid>:<name>:B), as the trying character knows the corpse.
-- Instances hide GUIDs in combat: then a try and a free corpse are matched by time.
-- /mmt debug and the debug log: every loot window (items, source, target, what the
-- game says about the corpse), the game's errors near looting, and the messages.

local _, mod = ...
local MMT = MMT
local M = mod.M

local WAIT = 20          -- s: a failed try waits this long for its retry
local CUE_FALLBACK = 3   -- s: no free corpse reported by then: the reminder anyway
local lrs = { opened = 0, empty = 0, busyErr = 0, closedEmpty = 0, wants = 0, frees = 0, got = 0, yielded = 0, cues = 0, recv = 0 }
mod.lrs = lrs

local function Plain(v) if v == nil or MMT.IsSecret(v) then return nil end return v end
local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then return nil end
    return Plain(a), Plain(b), Plain(c)
end
local function On() return M.enabled and M.db.lrOn ~= false end
local function Short(guid) return type(guid) == "string" and (guid:match("%-(%d+%-%x+)$") or guid) or "-" end

-- the dead NPC looted now: the target, else what the interact key picks (followers
-- loot with it), else the mouseover; guid (or "-": hidden), name, unit
local function TargetCorpse()
    for _, unit in ipairs({ "target", "softinteract", "mouseover" }) do
        if Safe(UnitExists, unit) and not Safe(UnitIsPlayer, unit) and Safe(UnitIsDead, unit) then
            return Safe(UnitGUID, unit) or "-", Safe(UnitName, unit), unit
        end
    end
end

-- what the game says about a corpse: "loot left / mine" text for the log, hasLoot, canLoot
local function CorpseState(guid)
    if type(CanLootUnit) ~= "function" or not guid or guid == "-" then return "?", nil, nil end
    local ok, has, can = pcall(CanLootUnit, guid)
    if not ok then return "error", nil, nil end
    has, can = Plain(has), Plain(can)
    return ("has=%s can=%s"):format(tostring(has), tostring(can)), has, can
end

-- the corpse a loot window shows (its first creature source), else the target
local function WindowCorpse()
    local n = Safe(GetNumLootItems) or 0
    for slot = 1, n do
        local r = type(GetLootSourceInfo) == "function" and { pcall(GetLootSourceInfo, slot) } or {}
        local guid = r[1] and Plain(r[2])
        if type(guid) == "string" and guid:find("^Creature%-") then return guid end
    end
    local g = TargetCorpse()
    return g
end

local function SameCorpse(a, b) return a == nil or b == nil or a == "-" or b == "-" or a == b end

-- a boss's corpse? (Boss Loot's known boss corpses; the dead unit's boss flag / level;
-- a hidden GUID right after a boss kill counts as the boss)
local BOSS_RECENT = 90
local function IsBossCorpse(guid, unit)
    if guid and guid ~= "-" and mod.BossLootKnown and mod.BossLootKnown(guid) then return true end
    if unit and (Safe(UnitIsBossMob, unit) or Safe(UnitClassification, unit) == "worldboss" or Safe(UnitLevel, unit) == -1) then return true end
    if (not guid or guid == "-") and mod.BossLootRecentKill and mod.BossLootRecentKill(BOSS_RECENT) then return true end
    return false
end

---------------------------------------------------------------------------
-- This character's tries
---------------------------------------------------------------------------
local lastWantHeard        -- GetTime() a team member (or this one) last had a failed try
local want                 -- { at, guid, name }: a failed try, waiting for the retry
local window               -- { at, guid, items, fromItem }: the loot window open now
local waiting = {}         -- [key] = { at, guid, name }: team members that want to loot again (reminder side)

local function Send(tag, guid, name, boss)
    local body = ("%s:%s"):format(tag, guid or "-")
    if name or boss then body = body .. ":" .. mod.Esc(name or "") end
    if boss then body = body .. ":B" end
    MMT.SendToTeam(body, true, "ALERT")
    M:Debug("loot retry: sent %s", body)
end

local OnWant, OnGot, OnFree   -- (reminder side, below)

local function Want(guid, name, why, unit)
    local now = GetTime()
    if want and now - want.at < 1.5 and SameCorpse(want.guid, guid) then return end   -- (error and empty window of one try)
    local boss = IsBossCorpse(guid, unit)
    want = { at = now, guid = guid, name = name }
    lrs.wants = lrs.wants + 1
    M:Debug("loot retry: try failed (%s) on %s %s%s - waiting to loot again", why, tostring(name), Short(guid), boss and " (boss)" or "")
    Send("LRW", guid, name, boss)
    OnWant(MMT.PlayerFull(), guid, name, boss)
end

local function LootLog(event, autoLoot, fromItem)
    local n = Safe(GetNumLootItems) or 0
    local tg, tn = TargetCorpse()
    local wg = n > 0 and WindowCorpse() or nil
    local parts = {}
    for slot = 1, math.min(n, 6) do
        local link = Safe(GetLootSlotLink, slot)
        local ok, _, name, qty, _, _, locked, isQuest = pcall(GetLootSlotInfo, slot)
        parts[#parts + 1] = ("%d:%s%s%s%s"):format(slot, tostring(link or (ok and Plain(name)) or "coins?"),
            ok and Plain(qty) and Plain(qty) > 1 and ("x" .. Plain(qty)) or "",
            ok and Plain(locked) and " locked" or "", ok and Plain(isQuest) and " quest" or "")
    end
    local _, _, unit = TargetCorpse()
    M:Debug("loot retry: %s items=%d autoLoot=%s fromItem=%s corpse=%s dead unit=%s %s %s (%s) %s", event, n, tostring(autoLoot), tostring(fromItem),
        Short(wg), tostring(unit), tostring(tn), Short(tg), CorpseState(tg or wg), #parts > 0 and ("[" .. table.concat(parts, ", ") .. "]") or "")
    return n, tg, tn, wg
end

M:On("LOOT_READY", function(autoLoot) LootLog("LOOT_READY", Plain(autoLoot)) end)

M:On("LOOT_OPENED", function(autoLoot, fromItem)
    autoLoot, fromItem = Plain(autoLoot), Plain(fromItem)
    local n, tg, tn, wg = LootLog("LOOT_OPENED", autoLoot, fromItem)
    lrs.opened = lrs.opened + 1
    local guid = wg or tg
    window = { at = GetTime(), guid = guid, name = tn, items = n, fromItem = fromItem }
    if not On() or fromItem then return end
    if n == 0 then
        -- an empty window on a corpse that still has loot (or the game won't say): busy
        local _, has = CorpseState(tg)
        if has ~= false then
            lrs.empty = lrs.empty + 1
            Want(tg or "-", tn, "empty loot window", select(3, TargetCorpse()))
            C_Timer.After(0.1, function()
                if window and window.items == 0 then
                    lrs.closedEmpty = lrs.closedEmpty + 1
                    M:Debug("loot retry: closing the empty loot window")
                    pcall(CloseLoot)
                end
            end)
        end
        return
    end
    -- the loot after a failed try
    if n > 0 and want and SameCorpse(want.guid, guid) then
        lrs.got = lrs.got + 1
        M:Debug("loot retry: looting %s now (after %.1f s)", tostring(want.name or tn), GetTime() - want.at)
        Send("LRS", want.guid ~= "-" and want.guid or guid)
        OnGot(MMT.PlayerFull())
        want = nil
    end
end)

M:On("LOOT_CLOSED", function()
    local w = window
    window = nil
    local _, tn = TargetCorpse()
    M:Debug("loot retry: LOOT_CLOSED after %.1f s (items at opening %s) target=%s", w and (GetTime() - w.at) or -1, tostring(w and w.items), tostring(tn))
    if not On() or not w or w.fromItem or (w.items or 0) == 0 then return end
    -- the corpse is free again: tell the team when one of them waits for it
    local anyWaits = false
    for _, e in pairs(waiting) do if GetTime() - e.at < WAIT and SameCorpse(e.guid, w.guid) then anyWaits = true end end
    if anyWaits or (GetTime() - (lastWantHeard or 0) < WAIT) then
        lrs.frees = lrs.frees + 1
        Send("LRF", w.guid)
        OnFree(w.guid)
    end
end)

-- the game's error messages near looting (logged; "busy" ones count as a failed try)
local BUSY = {}
for _, key in ipairs({ "ERR_LOOT_LOCKED", "ERR_OBJECT_IS_BUSY", "ERR_LOOT_BUSY", "ERR_LOOT_IN_USE", "ERR_ALREADY_LOOTING",
    "ERR_LOOT_SOMEONE_ELSE", "ERR_LOOT_GONE" }) do
    if type(_G[key]) == "string" then BUSY[_G[key]] = key end
end
M:On("UI_ERROR_MESSAGE", function(id, msg)
    id, msg = Plain(id), Plain(msg)
    local tg, tn = TargetCorpse()
    local near = tg or window or (want and GetTime() - want.at < 5)
    if not near then return end
    local key = type(msg) == "string" and BUSY[msg]
    local low = type(msg) == "string" and msg:lower() or ""
    local busy = (key and key ~= "ERR_LOOT_GONE") or low:find("busy", 1, true) or low:find("already loot", 1, true)
        or low:find("someone else", 1, true)
    M:Debug("loot retry: game error %s \"%s\"%s (target %s %s, window %s)", tostring(id), tostring(msg), key and (" = " .. key) or "",
        tostring(tn), Short(tg), window and ("open, " .. tostring(window.items) .. " items") or "closed")
    if busy and On() then
        lrs.busyErr = lrs.busyErr + 1
        Want(tg or "-", tn, "game error", select(3, TargetCorpse()))
        if window and (window.items or 0) == 0 then pcall(CloseLoot) end
    end
end)

---------------------------------------------------------------------------
-- A team member waits for the corpse in my window: take my quest items, close it
---------------------------------------------------------------------------
local function Played()
    local leader = MMT.FTLLeader and MMT.FTLLeader()
    return leader and MMT.IsSelf(leader) or false
end

local function Yield(from)
    if not (On() and M.db.lrYield ~= false and window and not window.fromItem and (window.items or 0) > 0) then return end
    if Played() then M:Debug("loot retry: %s waits, but this is the character you play: the window stays", MMT.Repr(from)) return end
    if mod.LootBusy and mod.LootBusy() then
        M:Debug("loot retry: %s waits - handing out master loot first", MMT.Repr(from))
        C_Timer.After(0.5, function() Yield(from) end)
        return
    end
    -- my own quest items first (free for everyone: they are mine to take)
    local n = Safe(GetNumLootItems) or 0
    for slot = 1, n do
        local ok, _, _, _, _, _, locked, isQuest = pcall(GetLootSlotInfo, slot)
        if ok and Plain(isQuest) and not Plain(locked) then pcall(LootSlot, slot) end
    end
    C_Timer.After(0.2, function()
        if window then
            lrs.yielded = lrs.yielded + 1
            M:Debug("loot retry: closing my loot window for %s", MMT.Repr(from))
            pcall(CloseLoot)
        end
    end)
end

---------------------------------------------------------------------------
-- The reminder: who has to loot again
---------------------------------------------------------------------------
local cueAt = 0
local function Who(key) return MMT.ShownName and MMT.ShownName(key) or (key:match("^[^-]+")) end

local function Prune()
    local now = GetTime()
    for key, e in pairs(waiting) do if now - e.at > WAIT then waiting[key] = nil end end
end

local function Cue(why)
    Prune()
    if not (On() and M.db.lrCue ~= false and mod.BossLootShowsHere and mod.BossLootShowsHere()) then return end
    if GetTime() - cueAt < 1.5 then return end
    local names = {}
    local bossOnly = M.db.lrCueBoss == true
    for key, e in pairs(waiting) do
        if not bossOnly or e.boss then names[#names + 1] = Who(key) end
    end
    if #names == 0 then
        if bossOnly and next(waiting) then M:Debug("loot retry: no reminder (%s): not a boss's corpse", why) end
        return
    end
    table.sort(names)
    cueAt = GetTime()
    lrs.cues = lrs.cues + 1
    local text = "Loot again: " .. table.concat(names, ", ")
    M:Debug("loot retry: reminder (%s): %s", why, text)
    if RaidNotice_AddMessage and RaidWarningFrame then pcall(RaidNotice_AddMessage, RaidWarningFrame, text, { r = 1, g = 0.82, b = 0.2 }) end
    if PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_OPEN or 875, "Master") end
end

OnWant = function(key, guid, name, boss)
    lastWantHeard = GetTime()
    -- (a try from an older client says nothing about bosses: checked here)
    if boss == nil then boss = IsBossCorpse(guid) end
    local e = { at = GetTime(), guid = guid, name = name, boss = boss }
    waiting[key] = e
    -- my open window holds that corpse: free it
    if not MMT.IsSelf(key) and window and SameCorpse(window.guid, guid) then Yield(key) end
    -- nobody with MMT reports the corpse free (an outsider loots it): remind anyway
    C_Timer.After(CUE_FALLBACK, function() if waiting[key] == e then Cue("no free corpse reported") end end)
end
OnGot = function(key) waiting[key] = nil end
OnFree = function(guid)
    local any = false
    for _, e in pairs(waiting) do if SameCorpse(e.guid, guid) then any = true end end
    if any then Cue("corpse free") end
end

M:Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or MMT.IsSelf(key) then return end
    local tag, guid, rest = text:match("^(LR[WSF]):([^:]*):?(.*)$")
    if not tag then return end
    lrs.recv = lrs.recv + 1
    if guid == "" then guid = "-" end
    M:Debug("loot retry: got %s from %s (%s)", tag, MMT.Repr(key), Short(guid))
    if not On() then return end
    if tag == "LRW" then
        local name, flag = rest:match("^(.-):(B)$")
        if not flag then name = rest end
        OnWant(key, guid, name ~= "" and mod.Unesc(name) or nil, flag and true or nil)
    elseif tag == "LRS" then OnGot(key)
    else OnFree(guid) end
end)

function mod.LootRetryReport(add)
    Prune()
    local names = {}
    for key, e in pairs(waiting) do names[#names + 1] = ("%s (%.0fs, %s)"):format(MMT.Repr(key), GetTime() - e.at, Short(e.guid)) end
    add(("loot retry: on=%s yield=%s cue=%s bossOnly=%s windows=%d empty=%d busyErrors=%d closedEmpty=%d tries=%d lootedAfter=%d frees=%d yielded=%d reminders=%d received=%d waiting=[%s]%s"):format(
        tostring(M.db.lrOn ~= false), tostring(M.db.lrYield ~= false), tostring(M.db.lrCue ~= false), tostring(M.db.lrCueBoss == true), lrs.opened, lrs.empty, lrs.busyErr,
        lrs.closedEmpty, lrs.wants, lrs.got, lrs.frees, lrs.yielded, lrs.cues, lrs.recv, table.concat(names, ", "),
        want and (" myTry=%.0fs ago"):format(GetTime() - want.at) or ""))
    local errs = {}
    for text, key in pairs(BUSY) do errs[#errs + 1] = key end
    table.sort(errs)
    add("  busy errors known to this client: " .. (#errs > 0 and table.concat(errs, ", ") or "none"))
end

-- for the tests
mod.LootRetry = { waiting = waiting, Want = function(...) return Want(...) end, Cue = Cue }
