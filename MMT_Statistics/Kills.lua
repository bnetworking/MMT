-- MMT Statistics: NPCs killed and NPCs that killed this character.
--
-- WoW: Forever hides some combat information from addons (secret values),
-- and the combat log is reserved for the Blizzard UI (registering
-- COMBAT_LOG_EVENT_UNFILTERED gets the addon blocked). So kills come from:
--   1. NPCs this character was in combat with (threat) that die while they
--      are its target or have a nameplate, and that it (or its group) tapped,
--   1b. the target dying (PLAYER_TARGET_DIED), also for NPCs without experience,
--   1c. NPCs with a nameplate that die tapped by this character or its group,
--       dungeon encounters won, and kills a team member near you reports
--       (KillTypes.lua and below),
--   2. the experience message "X dies, you gain N experience.",
--   3. the lines "X dies." / "You have slain X!" (also without experience),
--   4. the group's kill event (PARTY_KILL) and the unit's death (UNIT_DIED).
-- A kill seen by several sources counts once (see Count). Names the game
-- hides come from the NPC ID memory (KillTypes.lua) when the GUID is
-- readable, or later from the corpse.
-- The killer at death: the hostile target that targets this character, else
-- an NPC nameplate that does.

local _, mod = ...
local MMT = MMT
local M = mod.M

local Safe, IsSecret = MMT.Safe, MMT.IsSecret
-- debug report: kills per source (a kill seen by several sources counts once,
-- here under the source that counted it first)
local sources = { threat = 0, target = 0, team = 0, nameplate = 0, encounter = 0, xp = 0, death = 0,
                  party = 0, died = 0, deaths = 0 }
local engaged = {}      -- [guid] = name: NPCs in combat with this character

local function Plain(v) if v == nil or IsSecret(v) then return nil end return v end
mod.UNKNOWN_NPC = "(unknown NPC)"   -- a kill whose name the game kept hidden

local function IsNPCGuid(guid)
    guid = Plain(guid)
    if type(guid) ~= "string" then return false end
    local kind = guid:match("^(%a+)%-")
    return kind == "Creature" or kind == "Vehicle"
end

-- The same death comes from several sources: the experience line "Ghoul
-- dies, ...", the line "Ghoul dies." / "You have slain Ghoul!", the target /
-- a nameplate / threat, the group's kill event, the unit's death event. In
-- instances the game often hides the name (and the GUID) from some of them.
-- One kill = one entry; a new signal joins an entry of the last seconds when
--   * both have the same GUID, or
--   * that entry has no signal from this source yet and
--       - both have the same name (within WINDOW s), or
--       - one is named, the other unknown (within PAIR s; the unknown one is
--         renamed / dropped).
-- So two Oozelings dying in the same second are two kills (two experience
-- lines), and each nameplate death without a name joins one of them.
local WINDOW = 3
local PAIR = 8    -- the second line of a kill can come several seconds later
local kills = {}  -- { t, last (newest signal), name (nil: unknown), guid, src = { [source] = true } }
local laterNames = {}   -- [guid] = GetTime(): kills counted unknown that have a GUID: renamed when the corpse shows its name
local diag = { joined = 0, renamedPair = 0, renamedCorpse = 0, guidNames = 0, diesLines = 0, diesSkipped = 0,
               partyKills = 0, partyHidden = 0, unitDied = 0, unitDiedSkipped = 0, diesEvents = 0, unitDiedEvents = 0 }
mod.killJoinDiag = diag

-- a remembered name for the NPC of this GUID (KillTypes.lua learns them)
local function NameFor(guid)
    local n = guid and mod.NpcNameForGuid and mod.NpcNameForGuid(guid)
    if n then diag.guidNames = diag.guidNames + 1 end
    return n
end

-- the unknown kill was this NPC: move one count from "(unknown NPC)" to name
local function RenameUnknown(name, guid)
    local c = mod.Char()
    if not c or (c.kills[mod.UNKNOWN_NPC] or 0) <= 0 then return false end
    c.kills[mod.UNKNOWN_NPC] = c.kills[mod.UNKNOWN_NPC] - 1
    if c.kills[mod.UNKNOWN_NPC] <= 0 then c.kills[mod.UNKNOWN_NPC] = nil end
    c.kills[name] = (c.kills[name] or 0) + 1
    if mod.RenameKill then mod.RenameKill(mod.UNKNOWN_NPC, name) end   -- level / zone lists (Leveling.lua)
    if mod.SessionRename then mod.SessionRename(mod.UNKNOWN_NPC, name, guid) end   -- live statistics (LiveData.lua)
    if MMT.Fire then MMT.Fire("STAT_KILL_NAMED", name, guid) end   -- the MMT next ledger
    if mod.OnEncounterKill then mod.OnEncounterKill(name) end
    if mod.Redraw then mod.Redraw() end
    return true
end

-- at: when the death happened, for a signal that comes later (the target's
-- name is retried for up to 10 s, a hidden nameplate death waits 2 s)
local KEEP = PAIR + 12
local function Count(name, guid, source, at)
    if not M.db.trackKills then return end
    name, guid = Plain(name), Plain(guid)
    if name == "" or name == mod.UNKNOWN_NPC then name = nil end
    if guid and not IsNPCGuid(guid) then return end
    if not name and guid then name = NameFor(guid) end
    if name and mod.NpcKinds and mod.NpcKinds(name).critter and (source == "party" or source == "died" or source == "death") then return end
    local c = mod.Char()
    if not c then return end
    local now = GetTime()
    at = at or now
    for i = #kills, 1, -1 do if now - kills[i].last > KEEP then table.remove(kills, i) end end
    local function Near(e, s) return math.abs(at - e.last) <= s end

    -- an entry of the same kill (oldest first): the same GUID; else the same
    -- name, else named <-> unknown, else (unknown) another unknown one
    local join
    for _, e in ipairs(kills) do
        if guid and e.guid == guid and Near(e, KEEP) then join = e break end
    end
    local function Find(test)
        if join then return end
        for _, e in ipairs(kills) do
            if not e.src[source] and not (guid and e.guid and guid ~= e.guid) and test(e) then join = e return end
        end
    end
    if name then
        Find(function(e) return e.name == name and Near(e, WINDOW) end)
        Find(function(e) return not e.name and Near(e, PAIR) end)
    else
        Find(function(e) return e.name ~= nil and Near(e, PAIR) end)
        Find(function(e) return not e.name and Near(e, WINDOW) end)
    end

    if join then
        join.src[source] = true
        join.guid = join.guid or guid
        if at > join.last then join.last = at end
        diag.joined = diag.joined + 1
        if name and not join.name then
            join.name = name
            if join.guid then laterNames[join.guid] = nil end
            if RenameUnknown(name, join.guid) then
                diag.renamedPair = diag.renamedPair + 1
                sources[source] = sources[source] + 1
                M:Debug("kill %s (%s): was counted as an unknown NPC a moment ago, renamed", name, source)
                return true
            end
        elseif not name and join.name then
            M:Debug("kill (unknown NPC) (%s): the same as %s (already counted)", source, join.name)
        end
        return false
    end

    kills[#kills + 1] = { t = at, last = at, name = name, guid = guid, src = { [source] = true } }
    local counted = name or mod.UNKNOWN_NPC
    if not name then
        if guid then laterNames[guid] = now end
        local entry = kills[#kills]
        C_Timer.After(PAIR + 0.5, function()
            if not entry.name then
                M:Debug("kill (unknown NPC) (%s): stayed unknown, no named line within %d s", source, PAIR)
            end
        end)
    end
    c.kills[counted] = (c.kills[counted] or 0) + 1
    c.killTotal = (c.killTotal or 0) + 1
    if mod.OnKill then mod.OnKill(counted) end   -- level / zone / instance (Leveling.lua)
    if mod.SessionKill then mod.SessionKill(counted, guid) end   -- live statistics (LiveData.lua)
    if mod.OnEncounterKill then mod.OnEncounterKill(counted) end   -- an encounter's boss (KillTypes.lua)
    -- the MMT next ledger (core, Next/Ledger.lua): the kill and the NPC's kind
    if MMT.Fire then
        local k = mod.NpcKinds and mod.NpcKinds(counted) or {}
        local cl = mod.NpcClassification and mod.NpcClassification(counted)
        local kind = (k.dboss and "dungeon boss") or (k.big and "boss") or (k.rare and "rare") or (k.critter and "critter")
            or ((cl == "elite" or cl == "rareelite") and "elite") or "normal"
        MMT.Fire("STAT_KILL", counted, guid, kind)
    end
    sources[source] = sources[source] + 1
    M:Debug("kill %s (%s): %s", counted, source, mod.NpcKindText and mod.NpcKindText(counted) or "?")
    if mod.Redraw then mod.Redraw() end
    return true
end

-- a dead NPC whose name is readable now (a corpse under the mouse, the
-- target, a nameplate): if it was counted as an unknown NPC, rename it
function mod.CorpseName(guid, name)
    guid, name = Plain(guid), Plain(name)
    if not guid or type(name) ~= "string" or name == "" then return end
    local t = laterNames[guid]
    if not t then return end
    laterNames[guid] = nil
    if GetTime() - t > 600 then return end
    for _, e in ipairs(kills) do if e.guid == guid then e.name = name end end
    if RenameUnknown(name, guid) then
        diag.renamedCorpse = diag.renamedCorpse + 1
        M:Debug("kill %s: counted as an unknown NPC, its corpse shows the name now: renamed", name)
    end
end

-- for KillTypes.lua (nameplate kills, encounters)
function mod.CountKill(name, source, guid, at) return Count(name, guid, source, at) end

---------------------------------------------------------------------------
-- 1. Threat: NPCs in combat with this character that die
---------------------------------------------------------------------------
local function Watch(unit)
    if not M.db.trackKills or not Safe(UnitExists, unit) or Safe(UnitIsPlayer, unit) then return end
    local guid = Safe(UnitGUID, unit)
    if not IsNPCGuid(guid) then return end
    if Safe(UnitIsDead, unit) then
        local name = engaged[guid]
        if name then
            engaged[guid] = nil
            -- only kills this character or its group tapped
            if not Safe(UnitIsTapDenied, unit) then Count(name, guid, "threat") end
        end
        return
    end
    local threat = Safe(UnitThreatSituation, "player", unit)
    if threat then
        local name = Safe(UnitName, unit)
        if name then engaged[guid] = name end
    end
end

M:On("UNIT_THREAT_LIST_UPDATE", function(unit) if unit then Watch(unit) end end)
M:On("UNIT_HEALTH", function(unit)
    if unit == "target" or (type(unit) == "string" and unit:match("^nameplate")) then Watch(unit) end
end)
M:On("PLAYER_TARGET_CHANGED", function() Watch("target") end)
M:On("NAME_PLATE_UNIT_ADDED", function(unit) Watch(unit) end)
M:On("NAME_PLATE_UNIT_REMOVED", function(unit) Watch(unit) end)
-- forget old fights
M:On("PLAYER_REGEN_ENABLED", function()
    C_Timer.After(5, function()
        if not Safe(UnitAffectingCombat, "player") then wipe(engaged) end
    end)
end)

---------------------------------------------------------------------------
-- 1b. The target dies (PLAYER_TARGET_DIED): counts kills that give no
--     experience too (grey NPCs), and works when the game hides GUIDs and
--     threat in combat. Only NPCs this character or its group tapped.
---------------------------------------------------------------------------
local targetName   -- the target's name, read while it was readable
local TellTeam     -- below (1c)
local function ReadTarget()
    if not Safe(UnitExists, "target") then targetName = nil return end
    if Safe(UnitIsPlayer, "target") then targetName = nil return end
    local name = Plain(Safe(UnitName, "target"))
    targetName = (type(name) == "string" and name ~= "") and name or nil   -- nil: hidden (a new target)
end
M:On("PLAYER_TARGET_CHANGED", ReadTarget)
M:On("UNIT_NAME_UPDATE", function(unit)
    if unit ~= "target" then return end
    local name = Plain(Safe(UnitName, "target"))
    if type(name) == "string" and name ~= "" then targetName = name end
end)
-- diagnostics for the debug report
mod.killDiag = { targetDied = 0, hiddenName = 0, tapDenied = 0, late = 0, unknown = 0, plateDead = 0, plateHidden = 0 }
local D = mod.killDiag

local function TargetKill(name, at)
    if mod.LearnUnit then mod.LearnUnit("target") end
    if Count(name, Plain(Safe(UnitGUID, "target")), "target", at) then TellTeam(name) end
end

M:On("PLAYER_TARGET_DIED", function()
    if not M.db.trackKills then return end
    D.targetDied = D.targetDied + 1
    if Safe(UnitIsPlayer, "target") then return end
    if mod.SessionTargetDied and not Safe(UnitIsTapDenied, "target") then mod.SessionTargetDied() end
    if Safe(UnitIsTapDenied, "target") then D.tapDenied = D.tapDenied + 1 return end   -- someone else's
    local now = Plain(Safe(UnitName, "target"))
    local deadGuid = Plain(Safe(UnitGUID, "target"))
    local name = now or targetName or (deadGuid and mod.NpcNameForGuid and mod.NpcNameForGuid(deadGuid))
    if type(name) == "string" and name ~= "" then
        if not now then M:Debug("target died: name hidden now, using %s from before", name) end
        TargetKill(name)
        return
    end
    -- the game hides the name (inside instances in combat): read it again
    -- from the corpse a little later, else count an unknown NPC
    D.hiddenName = D.hiddenName + 1
    local diedAt = GetTime()
    if mod.TargetDiedAt then mod.TargetDiedAt(diedAt) end
    M:Debug("target died: name hidden, trying again")
    local tries = 0
    local function Again()
        tries = tries + 1
        local later = Plain(Safe(UnitName, "target"))
        if type(later) == "string" and later ~= "" and Safe(UnitIsDead, "target") then
            D.late = D.late + 1
            M:Debug("target died: name readable later: %s", later)
            TargetKill(later, diedAt)
        elseif tries < 20 and Safe(UnitExists, "target") then
            C_Timer.After(0.5, Again)
        else
            -- the target that died when a boss fight ended is that boss (the
            -- encounter's name is the one name the game still tells)
            local boss, already
            if mod.EncounterBossAt then boss, already = mod.EncounterBossAt(diedAt) end
            if boss then
                M:Debug("target died: name hidden, but it died as the encounter %s ended: that boss%s", boss,
                    already and " (already counted)" or "")
                if not already then Count(boss, nil, "encounter", diedAt) end
                return
            end
            D.unknown = D.unknown + 1
            M:Debug("target died: name stayed hidden, counted as an unknown NPC")
            Count(mod.UNKNOWN_NPC, deadGuid, "target", diedAt)
        end
    end
    C_Timer.After(0.5, Again)
end)

---------------------------------------------------------------------------
-- 1c. Kills the team saw: an NPC that gave no experience (grey) dies as
--     somebody's target; that client tells the team ("STK:<name>") and every
--     team member near it counts it too (a healer without that target). Kills
--     with experience need no message: everybody near gets the XP line.
---------------------------------------------------------------------------
local xpSeen = {}   -- [name] = GetTime() of the last experience line
TellTeam = function(name)
    if not IsInGroup() then return end
    C_Timer.After(1.5, function()
        if xpSeen[name] and GetTime() - xpSeen[name] < 3 then return end   -- it gave experience
        MMT.SendToTeam("STK:" .. name, true, "NORMAL")
    end)
end
mod.TellTeamKill = TellTeam

local function Near(key)
    local unit = MMT.UnitForMember and MMT.UnitForMember(key)
    if not unit then return false end
    -- CheckInteractDistance is protected in combat (ADDON_ACTION_BLOCKED, pcall doesn't stop it): range and visibility then
    if Safe(UnitInRange, unit) or (not InCombatLockdown() and Safe(CheckInteractDistance, unit, 4)) or Safe(UnitIsVisible, unit) then return true end
    -- in the same instance: near enough
    local inInstance = Safe(IsInInstance)
    return inInstance and Safe(UnitIsConnected, unit) and not Safe(UnitIsDeadOrGhost, unit) and true or false
end

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local name = text:match("^STK:(.+)$")
    if not name or not M.db.trackKills then return end
    if not Near(key) then M:Debug("team kill %s by %s: too far away", name, MMT.Repr(key)) return end
    Count(name, nil, "team")
end)

---------------------------------------------------------------------------
-- 2. Experience message
---------------------------------------------------------------------------
local xpPattern, xpFirst
local function XPPattern()
    if xpPattern ~= nil then return xpPattern end
    local fmt = COMBATLOG_XPGAIN_FIRSTPERSON   -- "%s dies, you gain %d experience."
    if type(fmt) ~= "string" then xpPattern = false return false end
    local si, di = fmt:find("%s", 1, true), fmt:find("%d", 1, true)
    xpFirst = si and di and di < si   -- the number before the name (other languages)
    local p = fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
    p = p:gsub("%%s", "(.+)", 1):gsub("%%d", "(%%d+)", 1)
    xpPattern = "^" .. p
    return xpPattern
end

M:On("CHAT_MSG_COMBAT_XP_GAIN", function(msg)
    msg = Plain(msg)
    local p = XPPattern()
    if type(msg) ~= "string" or not p then return end
    local a, b = msg:match(p)
    local name, xp = a, b
    if xpFirst then name, xp = b, a end
    if name then
        M:Debug("xp line: %s, %s XP", name, tostring(xp))
        xpSeen[name] = GetTime() Count(name, nil, "xp")
        if mod.OnKillXP then mod.OnKillXP(tonumber(xp)) end
        if mod.SessionKillXP then mod.SessionKillXP(name, tonumber(xp)) end
    end
end)

---------------------------------------------------------------------------
-- 3. "Ghoul dies." / "You have slain Ghoul!" (CHAT_MSG_COMBAT_HOSTILE_DEATH):
--    the name also for kills without experience (level 60, grey NPCs).
--    "You have slain" is always ours; "X dies." also comes for other
--    players' kills nearby, so it counts only inside an instance during (or
--    right after) a fight of this character or its group, or for an NPC this
--    character fought or had as a nameplate / target.
---------------------------------------------------------------------------
local function ChatPattern(fmt)
    if type(fmt) ~= "string" then return nil end
    local p = fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)", 1)
    return "^" .. p .. "$"
end
local diesPattern, slainPattern
local lastFight = 0   -- GetTime() the group was last in combat

local function GroupInFight()
    if Safe(UnitAffectingCombat, "player") then lastFight = GetTime() return true end
    for i = 1, 4 do
        if Safe(UnitAffectingCombat, "party" .. i) then lastFight = GetTime() return true end
    end
    return GetTime() - lastFight <= 3
end
M:On("PLAYER_REGEN_DISABLED", function() lastFight = GetTime() end)
M:On("PLAYER_REGEN_ENABLED", function() lastFight = GetTime() end)

local function Fought(name)
    if name == targetName then return true end
    for _, n in pairs(engaged) do if n == name then return true end end
    return mod.PlateAlive and mod.PlateAlive(name) or false
end

-- this client has no UNITDIESOTHER / SELFKILLOTHER strings: the English lines then
local DIES_TEXT = function() return UNITDIESOTHER or "%s dies." end
local SLAIN_TEXT = function() return SELFKILLOTHER or "You have slain %s!" end
M:On("CHAT_MSG_COMBAT_HOSTILE_DEATH", function(msg)
    diag.diesEvents = diag.diesEvents + 1
    msg = Plain(msg)
    if type(msg) ~= "string" or not M.db.trackKills then return end
    diesPattern = diesPattern or ChatPattern(DIES_TEXT()) or false
    slainPattern = slainPattern or ChatPattern(SLAIN_TEXT()) or false
    local name = slainPattern and msg:match(slainPattern)
    local mine = name ~= nil
    name = name or (diesPattern and msg:match(diesPattern))
    if not name then return end
    diag.diesLines = diag.diesLines + 1
    local _, _, inst = mod.CurrentZone()
    if not mine and not Fought(name) and not (inst and GroupInFight()) then
        diag.diesSkipped = diag.diesSkipped + 1
        M:Debug("dies line: %s (not this group's fight, not counted)", name)
        return
    end
    M:Debug("dies line: %s", name)
    Count(name, nil, "death")   -- everybody near gets this line: no team message
end)

---------------------------------------------------------------------------
-- 4. The group's kill event (PARTY_KILL: you or a group member landed the
--    killing blow) and the unit's death event (UNIT_DIED). With the GUID
--    the name comes from the names KillTypes.lua remembers per NPC; hidden
--    ones count unknown and join a named line of the same kill. UNIT_DIED
--    also comes for others' kills: only NPCs this character fought, or
--    inside an instance during a fight of its group.
---------------------------------------------------------------------------
M:On("PARTY_KILL", function(attacker, target)
    if not M.db.trackKills then return end
    diag.partyKills = diag.partyKills + 1
    local guid = Plain(target)
    if guid == nil then
        diag.partyHidden = diag.partyHidden + 1
        Count(mod.UNKNOWN_NPC, nil, "party")
        return
    end
    if not IsNPCGuid(guid) then return end   -- a player (duel, PvP)
    Count(engaged[guid], guid, "party")
end)

M:On("UNIT_DIED", function(guid)
    diag.unitDiedEvents = diag.unitDiedEvents + 1
    if not M.db.trackKills then return end
    guid = Plain(guid)
    if not IsNPCGuid(guid) then return end
    diag.unitDied = diag.unitDied + 1
    local name = engaged[guid]
    local _, _, inst = mod.CurrentZone()
    if not name and not (inst and GroupInFight()) then
        diag.unitDiedSkipped = diag.unitDiedSkipped + 1
        return
    end
    Count(name, guid, "died")
end)

---------------------------------------------------------------------------
-- Deaths: who killed this character
---------------------------------------------------------------------------
local function TargetsMe(unit)
    return Safe(UnitExists, unit) and not Safe(UnitIsPlayer, unit) and Safe(UnitCanAttack, "player", unit)
        and Safe(UnitIsUnit, unit .. "target", "player")
end

local function Killer()
    if TargetsMe("target") then return Safe(UnitName, "target") end
    for i = 1, 40 do
        local unit = "nameplate" .. i
        if TargetsMe(unit) then return Safe(UnitName, unit) end
    end
end

M:On("PLAYER_DEAD", function()
    if not M.db.trackKills then return end
    local name = Plain(Killer())
    -- every death counts for the level / zone; the killer only when an NPC is known
    if mod.OnDeath then mod.OnDeath(name) end
    if MMT.Fire then MMT.Fire("STAT_DEATH", name) end   -- the MMT next ledger: who killed you
    if not name then return end   -- fell, drowned, a player, or unknown: no killer
    local c = mod.Char()
    if not c then return end
    c.deaths[name] = (c.deaths[name] or 0) + 1
    c.deathTotal = (c.deathTotal or 0) + 1
    sources.deaths = sources.deaths + 1
    M:Debug("killed by %s", name)
    if mod.Redraw then mod.Redraw() end
end)

---------------------------------------------------------------------------
-- Scopes: totals and top lists of the accounts of a scope
---------------------------------------------------------------------------
-- field "kills" | "deaths"; top n of the characters of a scope (this
-- account only) as { {name, count}, ... }
function mod.TopList(scope, field, n)
    local sum = {}
    for key, c in pairs(mod.Store().chars) do
        if mod.InScope(scope, key) then
            for name, count in pairs(c[field] or {}) do sum[name] = (sum[name] or 0) + count end
        end
    end
    local list = {}
    for name, count in pairs(sum) do list[#list + 1] = { name, count } end
    table.sort(list, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    while #list > n do table.remove(list) end
    return list
end

function mod.KillReport(add)
    add(("  kill sources (counted first by): threat %d, target died %d, nameplate %d, encounter %d, team %d, xp line %d, dies line %d, party kill %d, unit died %d; deaths %d; xp pattern %s"):format(
        sources.threat, sources.target, sources.nameplate, sources.encounter, sources.team, sources.xp, sources.death,
        sources.party, sources.died, sources.deaths, tostring(XPPattern())))
    local J = diag
    add(("  same kill from several sources: joined %d; unknown renamed: by a named line %d, by its corpse later %d; names from the NPC memory %d (NPCs known %d, built-in %d)"):format(
        J.joined, J.renamedPair, J.renamedCorpse, J.guidNames, mod.NpcIdCount and mod.NpcIdCount() or 0,
        MMT.NpcBaselineCount and MMT.NpcBaselineCount() or 0))
    add(("  events: hostile death events %d, dies lines read %d (not this group's %d, patterns %s / %s), party kills %d (target hidden %d), unit died events %d (NPC GUID readable %d, others' %d)"):format(
        J.diesEvents, J.diesLines, J.diesSkipped, tostring(ChatPattern(DIES_TEXT())), tostring(ChatPattern(SLAIN_TEXT())),
        J.partyKills, J.partyHidden, J.unitDiedEvents, J.unitDied, J.unitDiedSkipped))
    add(("  target died events %d: name hidden %d (read later %d, unknown %d), tapped by others %d; nameplate deaths %d (name hidden %d)"):format(
        D.targetDied, D.hiddenName, D.late, D.unknown, D.tapDenied, D.plateDead, D.plateHidden))
    if mod.KillTypesReport then mod.KillTypesReport(add) end
end
