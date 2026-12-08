-- MMT Quest Tracker: quest automation.
--   * accept quests from NPCs and from group members, turn in completed ones
--     (moved here from Core > Automations; Shift skips it, see Core),
--   * announce "[Quest] is ready for turn-in." in party chat,
--   * share newly accepted quests with the group, or announce that a quest
--     can't be shared, and share the quest log with members who join later,
--   * abandoning a quest asks whether to abandon it on the whole team,
--   * announce looted items that start a quest in party chat.

local _, mod = ...
local MMT = MMT
local M = mod.M

local recent = {}
local function Recently(key)
    local t = recent[key]
    return t and (GetTime() - t) < 5
end
local function Mark(key) recent[key] = GetTime() end
-- The marks only stop a loop when picking up / turning in didn't work (the
-- gossip comes back with the same quest). Once a quest was accepted or
-- turned in, the talk moved on: clear them, so a repeatable quest (e.g.
-- "Crate Return") works again on the next talk, even seconds later.
M:On("QUEST_TURNED_IN", function() wipe(recent) end)
M:On("QUEST_ACCEPTED", function() wipe(recent) end)

local function OfferedByPlayer()
    return MMT.Safe(UnitIsPlayer, "questnpc") == true
end

---------------------------------------------------------------------------
-- Gossip window: turn in / pick up quests (runs before Core's vendor step)
---------------------------------------------------------------------------
MMT.AddGossipHandler(function()
    if not M.enabled then return false end
    local q = M.db
    if q.turnIn then
        for _, info in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
            if info.isComplete and Recently("active" .. info.questID) then
                M:Debug("Turn-in skipped (tried %.1f s ago): %s", GetTime() - recent["active" .. info.questID], tostring(info.title))
            elseif info.isComplete then
                Mark("active" .. info.questID)
                M:Debug("Turning in: %s", tostring(info.title))
                C_GossipInfo.SelectActiveQuest(info.questID)
                return true
            end
        end
    end
    if q.acceptNPC then
        for _, info in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
            local skip = (q.skipTrivial and info.isTrivial) or info.isIgnored
            if not skip and Recently("avail" .. info.questID) then
                M:Debug("Pick-up skipped (tried %.1f s ago): %s", GetTime() - recent["avail" .. info.questID], tostring(info.title))
            elseif not skip then
                Mark("avail" .. info.questID)
                M:Debug("Picking up: %s", tostring(info.title))
                C_GossipInfo.SelectAvailableQuest(info.questID)
                return true
            end
        end
    end
    return false
end)

-- old-style quest greeting (NPC with several quests, no gossip)
M:On("QUEST_GREETING", function()
    if MMT.IsBypassed() or (MMT.NPCReplayHas and MMT.NPCReplayHas()) then return end
    local q = M.db
    if q.turnIn then
        for i = 1, GetNumActiveQuests() do
            local title, isComplete = GetActiveTitle(i)
            if isComplete and not Recently("gactive" .. tostring(title)) then
                Mark("gactive" .. tostring(title))
                SelectActiveQuest(i)
                return
            end
        end
    end
    if q.acceptNPC then
        for i = 1, GetNumAvailableQuests() do
            local isTrivial, _, _, _, questID = GetAvailableQuestInfo(i)
            local key = "gavail" .. tostring(questID or GetAvailableTitle(i))
            if not (q.skipTrivial and isTrivial) and not Recently(key) then
                Mark(key)
                SelectAvailableQuest(i)
                return
            end
        end
    end
end)

---------------------------------------------------------------------------
-- Accept
---------------------------------------------------------------------------
local sharedOffer = {} -- [questID] = time a group member offered it (those aren't shared again)

-- NPC Replay plays a recorded talk with this NPC: it does these pages
local function Replaying() return MMT.NPCReplayHas and MMT.NPCReplayHas() end

M:On("QUEST_DETAIL", function()
    local shared = OfferedByPlayer()
    if shared and GetQuestID then
        local id = GetQuestID()
        if id and id > 0 then sharedOffer[id] = GetTime() end
    end
    if MMT.IsBypassed() or Replaying() then return end
    local q = M.db
    if shared and not q.acceptShared then return end
    if not shared and not q.acceptNPC then return end
    M:Debug("Accepting %s quest: %s", shared and "shared" or "NPC", tostring(GetTitleText()))
    if QuestGetAutoAccept and QuestGetAutoAccept() and AcknowledgeAutoAcceptQuest then
        AcknowledgeAutoAcceptQuest()
    else
        AcceptQuest()
    end
end)

-- escort quests started by a group member ask for confirmation
M:On("QUEST_ACCEPT_CONFIRM", function(_, questTitle)
    if not M.db.acceptShared then return end
    M:Debug("Confirming escort quest: %s", tostring(questTitle))
    ConfirmAcceptQuest() -- Blizzard's popup is left alone (closing it from addon code taints)
end)

---------------------------------------------------------------------------
-- Turn in
---------------------------------------------------------------------------
M:On("QUEST_PROGRESS", function()
    if MMT.IsBypassed() or Replaying() or not M.db.turnIn then return end
    if not IsQuestCompletable() then return end
    if GetQuestMoneyToGet and (GetQuestMoneyToGet() or 0) > 0 then -- never hand over gold automatically
        M:Debug("Quest costs money, left manual")
        return
    end
    CompleteQuest()
end)

M:On("QUEST_COMPLETE", function()
    if MMT.IsBypassed() or Replaying() or not M.db.turnIn then return end
    local choices = GetNumQuestChoices() or 0
    if choices > 1 then
        -- NPC Replay "Quest rewards only": the leader's choice is taken here
        if MMT.NPCRewardsHandles and MMT.NPCRewardsHandles() then return end
        MMT.Print("Choose your quest reward.")
        return
    end
    GetQuestReward(choices)
end)

---------------------------------------------------------------------------
-- Announce quests that become ready for turn-in
---------------------------------------------------------------------------
mod.OnOwnQuestsChanged(function(changes, first)
    if first or not M.enabled or not M.db.announce then return end
    for _, c in ipairs(changes) do
        -- only quests we saw unfinished before, so a login or reload announces nothing
        if c.new and c.old and c.new.state == 1 and c.old.state ~= 1 then
            local msg = ("%s is ready for turn-in."):format(mod.QuestLink(c.id, c.new.title))
            M:Debug("QUEST ready: %s", tostring(c.new.title))
            mod.SayGroup(msg)
        end
    end
end)

---------------------------------------------------------------------------
-- Share new quests / announce quests that can't be shared
---------------------------------------------------------------------------
local function LogIndex(questID)
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then return C_QuestLog.GetLogIndexForQuestID(questID) end
    if GetQuestLogIndexByID then return GetQuestLogIndexByID(questID) end
    return nil
end

local function Select(questID)
    if C_QuestLog and C_QuestLog.SetSelectedQuest then
        C_QuestLog.SetSelectedQuest(questID)
        return true
    end
    local index = LogIndex(questID)
    if index and index > 0 and SelectQuestLogEntry then SelectQuestLogEntry(index) return true end
    return false
end

local function IsPushable(questID)
    if C_QuestLog and C_QuestLog.IsPushableQuest then return C_QuestLog.IsPushableQuest(questID) and true or false end
    if Select(questID) and GetQuestLogPushable then return GetQuestLogPushable() and true or false end
    return false
end

mod.IsPushable = IsPushable

-- quests the user chose to ignore (can't be shared, or just not wanted):
-- never shared automatically and left out of the sharing window and warning.
-- [questID] = title
function mod.IgnoredQuests()
    M.db.shareIgnored = M.db.shareIgnored or {}
    return M.db.shareIgnored
end
function mod.IsIgnored(questID) return mod.IgnoredQuests()[questID] ~= nil end

-- Pushes quests of your log to the group one after another (the game drops
-- pushes that come too fast). stale() (optional) cancels a push that is due;
-- onPush(id) (optional) runs when a quest was really pushed. A push that comes
-- due in combat waits for the end of combat.
local PUSH_GAP = 1.5
local deferred = {}

local function PushOne(id, stale, onPush)
    if (stale and stale()) or not IsInGroup() or not LogIndex(id) then return end
    if InCombatLockdown() then
        deferred[#deferred + 1] = { id = id, stale = stale, onPush = onPush }
        return
    end
    if Select(id) and QuestLogPushQuest then
        local ok, err = pcall(QuestLogPushQuest)
        M:Debug("QuestLogPushQuest(%s) -> %s %s", tostring(id), tostring(ok), tostring(err or ""))
        if ok and onPush then onPush(id) end
    end
end

function mod.PushQuests(list, stale, onPush)
    for i, id in ipairs(list) do
        C_Timer.After((i - 1) * PUSH_GAP, function() PushOne(id, stale, onPush) end)
    end
end

M:On("PLAYER_REGEN_ENABLED", function()
    if #deferred == 0 then return end
    local list = deferred
    deferred = {}
    M:Debug("combat over: %d push(es) resume", #list)
    for i, d in ipairs(list) do
        C_Timer.After(1 + (i - 1) * PUSH_GAP, function() PushOne(d.id, d.stale, d.onPush) end)
    end
end)

local function GroupUnits()
    local n = GetNumGroupMembers() or 0
    local units, raid = {}, IsInRaid()
    local prefix = raid and "raid" or "party"
    for i = 1, (raid and n or n - 1) do
        local unit = prefix .. i
        -- offline group members don't count: no quest log to share with or compare
        if UnitExists(unit) and not UnitIsUnit(unit, "player") and UnitIsConnected(unit) then units[#units + 1] = unit end
    end
    return units
end

local function GuidOf(unit)
    local ok, guid = pcall(UnitGUID, unit)
    if ok and type(guid) == "string" and not MMT.IsSecret(guid) then return guid end
end

-- A team member's synced quest log counts only while it is current: the
-- member is online and the quest hash they advertise in their heartbeat is the
-- one we hold. Otherwise the log may be old and we treat the member as unknown.
local function Trusted(key)
    local rec = key and mod.QuestsOf(key)
    if not rec or not MMT.IsOnline(key) then return false end
    local s = MMT.status and MMT.status[key]
    local advertised = s and s.ext and tonumber(s.ext.qt)
    return advertised ~= nil and advertised == rec.hash
end

-- group members that may still need the quest (their GUID, or the unit when it
-- has none): members who completed it, or whose current synced log has it,
-- don't; everybody
-- else (no data, old data, not in the team) might.
-- only     = optional set of GUIDs: look at those members alone (new joiners)
-- verified = only members whose current log shows they lack it
local function NeedingUnits(questID, only, verified)
    local out = {}
    for _, unit in ipairs(GroupUnits()) do
        local guid = GuidOf(unit)
        if not only or only[guid or ""] then
            local _, _, key = MMT.SplitUnit(unit)
            key = key and MMT.Resolve(key)
            local trusted = Trusted(key)
            -- a completed quest can't be taken again, and completion never
            -- goes stale, so this holds even when their log data is old
            local done = key and mod.CompletedBy(key, questID)
            if not done and not (trusted and mod.QuestsOf(key).quests[questID]) and (trusted or not verified) then
                out[#out + 1] = guid or unit
            end
        end
    end
    return out
end

local function SomeoneNeeds(questID, only)
    return #NeedingUnits(questID, only) > 0
end

local function ShareNew(questID)
    if not M.enabled or not IsInGroup() then return end
    local cfg = M.db
    if not (cfg.autoShare or cfg.announceNoShare) then return end
    if mod.IsIgnored(questID) then return end
    if sharedOffer[questID] and GetTime() - sharedOffer[questID] < 120 then
        M:Debug("quest %s came from a group member, not shared again", tostring(questID))
        return
    end
    if not SomeoneNeeds(questID) then M:Debug("quest %s: the whole group has it", tostring(questID)) return end
    local rec = mod.QuestsOf(MMT.PlayerFull())
    local title = rec and rec.quests[questID] and rec.quests[questID].title
    local link = mod.QuestLink(questID, title)
    if IsPushable(questID) then
        if cfg.autoShare and Select(questID) and QuestLogPushQuest then
            local ok, err = pcall(QuestLogPushQuest)
            M:Debug("QuestLogPushQuest(%s) -> %s %s", tostring(questID), tostring(ok), tostring(err or ""))
            if ok then MMT.Print("Shared %s with your group.", link) end
        end
    elseif cfg.announceNoShare then
        mod.SayGroup(("%s can't be shared."):format(link))
    end
end

M:On("QUEST_ACCEPTED", function(a, b)
    -- Mainline: (questID); Classic: (questLogIndex, questID)
    local questID = (type(b) == "number" and b > 0) and b or a
    if type(questID) ~= "number" then return end
    C_Timer.After(1, function() ShareNew(questID) end) -- let the quest log and the team data settle
end)

---------------------------------------------------------------------------
-- Share quests when the group forms or changes (option shareOnJoin, off)
--
-- Accepting a quest only shares it with the people in the group at that
-- moment. When the group forms or somebody joins, the team works out together
-- who shares what, so every missing quest is offered once, by one character:
--   1. wait until the group has been unchanged for JOIN_WAIT seconds,
--   2. every team client in the group sends its quest list with a shareable
--      flag per quest: QTJS:<id>:<0|1>,<id>:<0|1>,... (QTJS: alone = none),
--   3. LIST_WAIT seconds later every client looks at the lists it got: a quest
--      counts when at least one holder can share it and at least one member
--      lacks it (having completed it counts as having it),
--   4. its sharer is the first holder that can share it, in the order FTL
--      leader > group leader > team order. Only the sharer pushes it.
-- Players who aren't on the team (no list) count only with "only team
-- members" (shareJoinTeamOnly) off; they then count as lacking every quest.
-- One chat line, on the leader's client only.
---------------------------------------------------------------------------
local JOIN_WAIT, LIST_WAIT, LIST_FRESH = 5, 3, 20
local lists = {}        -- [team key] = { t = GetTime(), quests = { [id] = shareable } }
local roster            -- [guid] = true: group members at the last look (nil until the first look)
local joinToken = 0     -- newest wait wins
local armed = false     -- roster changes only count a few seconds after login (units load in gradually)

local function OwnList()
    local rec = mod.QuestsOf(MMT.PlayerFull())
    local quests = {}
    for id in pairs(rec and rec.quests or {}) do quests[id] = IsPushable(id) end
    return quests
end

local function SendList()
    local quests = OwnList()
    lists[MMT.PlayerFull()] = { t = GetTime(), quests = quests }
    local parts = {}
    for id, ok in pairs(quests) do parts[#parts + 1] = id .. ":" .. (ok and 1 or 0) end
    table.sort(parts)
    MMT.SendLong("QTJS:" .. table.concat(parts, ","), nil, "NORMAL")
end

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local body = text:match("^QTJS:(.*)$")
    if not body then return end
    local quests = {}
    for id, ok in body:gmatch("(%d+):([01])") do quests[tonumber(id)] = ok == "1" end
    lists[key] = { t = GetTime(), quests = quests }
end)

local function Fresh(key)
    local l = lists[key]
    return l and GetTime() - l.t <= LIST_FRESH and l or nil
end

-- has completed the quest (completed counts as having it)
local function Completed(key, id)
    if MMT.IsSelf(key) then
        local f = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted or IsQuestFlaggedCompleted
        return f and f(id) and true or false
    end
    return mod.CompletedBy(key, id) and true or false
end

-- sharing order: FTL leader > group leader > team order
local function SharerOrder(present)
    local order, seen = {}, {}
    local function Add(key) if key and present[key] and not seen[key] then seen[key] = true order[#order + 1] = key end end
    Add(MMT.FTLLeader and MMT.FTLLeader() and MMT.Resolve(MMT.FTLLeader()))
    if UnitIsGroupLeader("player") then Add(MMT.PlayerFull()) end
    for _, unit in ipairs(GroupUnits()) do
        if UnitIsGroupLeader(unit) then
            local _, _, key = MMT.SplitUnit(unit)
            Add(key and MMT.Resolve(key))
        end
    end
    for _, key in ipairs(MMT.SortedMembers()) do Add(key) end
    return order
end

-- the plan: { { id, sharer, lacking = { names } } ... } for every quest to share
function mod.JoinSharePlan()
    local me = MMT.PlayerFull()
    local present, outsiders = { [me] = true }, 0   -- team members in the group with a fresh list
    for _, unit in ipairs(GroupUnits()) do
        local _, _, key = MMT.SplitUnit(unit)
        key = key and MMT.Resolve(key)
        if key and Fresh(key) then present[key] = true
        elseif not key and not M.db.shareJoinTeamOnly then outsiders = outsiders + 1 end
    end
    lists[me] = lists[me] or { t = GetTime(), quests = OwnList() }
    local order = SharerOrder(present)
    local all = {}
    for key in pairs(present) do
        for id in pairs((Fresh(key) or lists[key]).quests) do all[id] = true end
    end
    local plan = {}
    for id in pairs(all) do
        if not mod.IsIgnored(id) then
            local sharer
            for _, key in ipairs(order) do
                local l = Fresh(key) or (MMT.IsSelf(key) and lists[key])
                if l and l.quests[id] then sharer = key break end
            end
            if sharer then
                local lacking = {}
                for key in pairs(present) do
                    local l = Fresh(key) or lists[key]
                    if l.quests[id] == nil and not Completed(key, id) then lacking[#lacking + 1] = key end
                end
                if #lacking > 0 or outsiders > 0 then
                    plan[#plan + 1] = { id = id, sharer = sharer, lacking = lacking, outsiders = outsiders }
                end
            end
        end
    end
    table.sort(plan, function(a, b) return a.id < b.id end)
    return plan
end

local function RunPlan()
    if not (M.enabled and M.db.autoShare and M.db.shareOnJoin and IsInGroup()) then return end
    local plan = mod.JoinSharePlan()
    local mine, bySharer, names = {}, {}, {}
    for _, p in ipairs(plan) do
        if MMT.IsSelf(p.sharer) then mine[#mine + 1] = p.id end
        bySharer[p.sharer] = (bySharer[p.sharer] or 0) + 1
        for _, key in ipairs(p.lacking) do names[key] = true end
    end
    M:Debug("join share: %d quest(s) to share, %d of them by this character", #plan, #mine)
    if #mine > 0 then mod.PushQuests(mine) end
    if #plan > 0 and MMT.IsNoticeLeaderHere() then
        local who, by = {}, {}
        for key in pairs(names) do who[#who + 1] = MMT.ShownName(key) end
        table.sort(who)
        if plan[1].outsiders > 0 then who[#who + 1] = "other group members" end
        for key, n in pairs(bySharer) do by[#by + 1] = ("%s %d"):format(MMT.ShownName(key), n) end
        table.sort(by)
        MMT.Print("Quest sharing: %d quest%s for %s (shared by %s).", #plan, #plan == 1 and "" or "s",
            MMT.AndList(who), table.concat(by, ", "))
    end
end

local function CheckRoster()
    if not armed then return end
    if not IsInGroup() then roster = {} return end
    local now, added = {}, false
    for _, unit in ipairs(GroupUnits()) do
        local guid = GuidOf(unit)
        if guid then
            now[guid] = true
            -- with "only team members", a player who isn't on the team joining changes nothing
            local counts = not M.db.shareJoinTeamOnly or (function()
                local _, _, key = MMT.SplitUnit(unit)
                return key and MMT.Resolve(key) ~= nil
            end)()
            if roster and not roster[guid] and counts then added = true end
        end
    end
    local first = roster == nil
    roster = now
    -- the first look (login or reload) only records who is there; somebody leaving changes nothing
    if first or not added or not (M.enabled and M.db.autoShare and M.db.shareOnJoin) then return end
    -- wait until the group has been unchanged for JOIN_WAIT seconds
    joinToken = joinToken + 1
    local token = joinToken
    C_Timer.After(JOIN_WAIT, function()
        if token ~= joinToken or not IsInGroup() then return end
        SendList()
        C_Timer.After(LIST_WAIT, function() if token == joinToken then RunPlan() end end)
    end)
end

M:On("GROUP_ROSTER_UPDATE", CheckRoster)
-- switched off: the next look after switching on only records who is there
function mod.OnDisableAutomation()
    roster = nil
    wipe(deferred)
end
MMT.OnLogin(function() C_Timer.After(5, function() armed = true CheckRoster() end) end)

-- a teammate asks you to share a quest (button in the sharing window)
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local id, target = text:match("^QTSH:(%d+):(.+)$")
    if not id or not MMT.IsSelf(target) then return end
    id = tonumber(id)
    if Recently("qtsh" .. id) then return end   -- (a request is answered once per 5 seconds)
    Mark("qtsh" .. id)
    if not (M.enabled and IsInGroup() and LogIndex(id) and IsPushable(id)) then
        M:Debug("QTSH %d from %s: can't share", id, MMT.Repr(key))
        return
    end
    MMT.Print("%s asked you to share %s.", MMT.FullDisplay(key), mod.QuestLink(id))
    mod.PushQuests({ id })
end)

---------------------------------------------------------------------------
-- Abandon on the whole team
---------------------------------------------------------------------------
local abandoning          -- { id, title } of the quest set up for abandoning
local remoteAbandon = false

local function OthersOnline()
    for _, key in ipairs(MMT.SortedMembers()) do
        if not MMT.IsSelf(key) and MMT.IsOnline(key) then return true end
    end
    return false
end

local function RememberAbandon()
    if remoteAbandon then return end
    local id, title
    if C_QuestLog and C_QuestLog.GetAbandonQuest then id = C_QuestLog.GetAbandonQuest() end
    if (not id or id == 0) and C_QuestLog and C_QuestLog.GetSelectedQuest then id = C_QuestLog.GetSelectedQuest() end
    if (not id or id == 0) and GetQuestLogSelection and GetQuestLogTitle then
        local _, _, _, _, _, _, _, qid = GetQuestLogTitle(GetQuestLogSelection())
        id = qid
    end
    if GetAbandonQuestName then title = GetAbandonQuestName() end
    if (not title or title == "") and id and C_QuestLog and C_QuestLog.GetTitleForQuestID then
        title = C_QuestLog.GetTitleForQuestID(id)
    end
    if id and id > 0 then abandoning = { id = id, title = title } end
end

local function OnAbandoned()
    if remoteAbandon or not abandoning then return end
    local q = abandoning
    abandoning = nil
    if not (M.enabled and M.db.abortTeam) or not OthersOnline() then return end
    local link = mod.QuestLink(q.id, q.title)
    MMT.UI.Confirm(("You abandoned %s.\n\nDo you want to abort this quest on your entire team?"):format(link),
        "Yes", function()
            MMT.SendToTeam("QTAB:" .. q.id, true, "ALERT")
            MMT.Print("Asked your team to abandon %s.", link)
        end, "No")
end

if hooksecurefunc then
    if C_QuestLog and C_QuestLog.SetAbandonQuest then hooksecurefunc(C_QuestLog, "SetAbandonQuest", RememberAbandon) end
    if C_QuestLog and C_QuestLog.AbandonQuest then hooksecurefunc(C_QuestLog, "AbandonQuest", OnAbandoned) end
    if SetAbandonQuest then hooksecurefunc("SetAbandonQuest", RememberAbandon) end
    if AbandonQuest then hooksecurefunc("AbandonQuest", OnAbandoned) end
end

---------------------------------------------------------------------------
-- Tracker actions: open a quest in the quest log, abandon one
---------------------------------------------------------------------------
function mod.OpenInQuestLog(questID)
    if InCombatLockdown() then
        MMT.Print("The quest log is opened from the tracker outside combat only.")
        return
    end
    local ok, err = pcall(function()
        if QuestMapFrame_OpenToQuestDetails then              -- quest log in the world map
            QuestMapFrame_OpenToQuestDetails(questID)
            return
        end
        local index = LogIndex(questID)
        if not index or index <= 0 then return end
        if QuestLog_OpenToQuest then QuestLog_OpenToQuest(index) return end
        if QuestLogFrame and not QuestLogFrame:IsShown() and ToggleQuestLog then ToggleQuestLog() end
        if SelectQuestLogEntry then SelectQuestLogEntry(index) end
        if QuestLog_Update then QuestLog_Update() end
    end)
    M:Debug("open quest %s in log -> %s %s", tostring(questID), tostring(ok), tostring(err or ""))
end

-- Shift-right-click in the tracker. Abandoning goes through the game's normal
-- abandon calls, so "Abandon quests on the whole team" asks afterwards as usual.
function mod.AskAbandon(questID, title)
    local link = mod.QuestLink(questID, title)
    MMT.UI.Confirm(("Abandon %s?"):format(link), "Yes", function()
        local ok, err = pcall(function()
            Select(questID)
            if C_QuestLog and C_QuestLog.SetAbandonQuest and C_QuestLog.AbandonQuest then
                C_QuestLog.SetAbandonQuest()
                C_QuestLog.AbandonQuest()
            else
                SetAbandonQuest()
                AbandonQuest()
            end
        end)
        M:Debug("abandon %s from tracker -> %s %s", tostring(questID), tostring(ok), tostring(err or ""))
        if ok then MMT.Print("Abandoned %s.", link) else MMT.Print("Couldn't abandon %s: %s", link, tostring(err)) end
        mod.ScanSoon()
    end, "No")
end

-- a teammate asks to abandon a quest
local function AbandonHere(questID, key)
    local index = LogIndex(questID)
    if not index or index <= 0 then M:Debug("QTAB %s: not in my quest log", tostring(questID)) return end
    local rec = mod.QuestsOf(MMT.PlayerFull())
    local title = rec and rec.quests[questID] and rec.quests[questID].title
    remoteAbandon = true
    local ok, err = pcall(function()
        Select(questID)
        if C_QuestLog and C_QuestLog.SetAbandonQuest and C_QuestLog.AbandonQuest then
            C_QuestLog.SetAbandonQuest()
            C_QuestLog.AbandonQuest()
        else
            SetAbandonQuest()
            AbandonQuest()
        end
    end)
    remoteAbandon = false
    M:Debug("abandon %s for %s -> %s %s", tostring(questID), MMT.Repr(key), tostring(ok), tostring(err or ""))
    if ok then
        MMT.Print("Abandoned %s (requested by %s).", mod.QuestLink(questID, title), MMT.FullDisplay(key))
    else
        MMT.Print("Couldn't abandon %s: %s", mod.QuestLink(questID, title), tostring(err))
    end
    mod.ScanSoon()
end

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local id = text:match("^QTAB:(%d+)$")
    if not id then return end
    if not M.db.abortTeam then
        MMT.Print("%s asked to abandon a quest, but \"Abandon on the whole team\" is off here.", MMT.FullDisplay(key))
        return
    end
    AbandonHere(tonumber(id), key)
end)

---------------------------------------------------------------------------
-- Announce looted items that start a quest
--
-- The bags are compared with the last look: an item that is new in the bags
-- and starts a quest (that isn't in the quest log yet) is posted in party
-- chat as "Looted [Item] - it starts a quest!" (not in a group: only for you).
-- What is in the bags at login is not announced.
---------------------------------------------------------------------------
local known          -- [itemID] = true: items in the bags at the last look
local NUM_BAGS = NUM_BAG_SLOTS or 4

local Container = C_Container or {}
local NumSlots  = Container.GetContainerNumSlots or GetContainerNumSlots
local ItemIDAt  = Container.GetContainerItemID or GetContainerItemID
local LinkAt    = Container.GetContainerItemLink or GetContainerItemLink
local QuestInfoAt = Container.GetContainerItemQuestInfo or GetContainerItemQuestInfo

-- questID (or true if only known to start one) and whether that quest is in the log
local function StartsQuest(bag, slot)
    if QuestInfoAt then
        local ok, a, b, c = pcall(QuestInfoAt, bag, slot)
        if not ok then return nil end
        if type(a) == "table" then return a.questID, a.isActive end
        return b, c   -- isQuestItem, questID, isActive
    end
    -- no API: the tooltip line "This Item Begins a Quest"
    if C_TooltipInfo and C_TooltipInfo.GetBagItem and ITEM_STARTS_QUEST then
        local data = C_TooltipInfo.GetBagItem(bag, slot)
        for _, line in ipairs(data and data.lines or {}) do
            if line.leftText == ITEM_STARTS_QUEST then return true, false end
        end
    end
    return nil
end

local function LookAtBags(announce)
    if not (NumSlots and ItemIDAt) then return end
    local now = {}
    for bag = 0, NUM_BAGS do
        for slot = 1, (NumSlots(bag) or 0) do
            local id = ItemIDAt(bag, slot)
            if id and not now[id] then
                now[id] = true
                if announce and known and not known[id] then
                    local questID, active = StartsQuest(bag, slot)
                    if questID and not active then
                        local link = LinkAt and LinkAt(bag, slot) or ("item " .. id)
                        local msg = ("Looted %s - it starts a quest!"):format(link)
                        M:Debug("quest starter %s (quest %s)", link, tostring(questID))
                        if not mod.SayGroup(msg) then MMT.Print(msg) end
                    end
                end
            end
        end
    end
    known = now
end

-- (at a vendor: once selling pauses, MMT.Coalesce)
M:On("BAG_UPDATE_DELAYED", MMT.Coalesce(function() LookAtBags(M.enabled and M.db.announceStarter) end, 0.2))
-- the bags at login are only remembered
MMT.OnLogin(function() C_Timer.After(2, function() LookAtBags(false) end) end)
