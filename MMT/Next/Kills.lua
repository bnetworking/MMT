-- MMT next: kills - which NPCs this character or its group killed, for the ledger - and
-- what kind of NPC they were. The core's own copy of what the old Statistics module does
-- (its Kills.lua / KillTypes.lua), so it works without that module.
--
-- WoW: Forever hides some combat information from addons (secret values), and the combat
-- log is reserved for the Blizzard UI. So kills come from several signals:
--   1. NPCs in combat with this character (threat) that die, tapped by it or its group,
--   2. the target dying (PLAYER_TARGET_DIED), nameplates dying, dungeon encounters won,
--   3. a kill a team member near you reports ("STK:<name>"),
--   4. the experience line, "X dies." / "You have slain X!", PARTY_KILL and UNIT_DIED.
-- One kill counts once (Count). Names the game hides come from the NPC ID memory, a later
-- line, or the corpse; until then it is "(unknown NPC)".
-- Told to the ledger: LEDGER_KILL (name, guid, kind), LEDGER_KILL_NAMED (name, guid).
--
-- Kept account-wide (MMTLedgerDB):
--   npcs[name]  = { c = classification, b = big baddie, rb = raid boss, d = dungeon boss,
--                   cr = critter, z = zone key of its instance }
--   npcIds[id]  = name
--   npcLv[id]   = lowest * 1000 + highest level seen (no database online has all of them)

local _, ns = ...
local MMT, Ledger = ns, ns.Ledger
local Safe, IsSecret = ns.Safe, ns.IsSecret
local mod = {}
local M = {}
function M:On(event, fn) ns.On(event, fn) end
function M:Listen(name, fn) ns.Listen(name, fn) end
function M:Debug(fmt, ...) ns.Debug("ledger: " .. fmt, ...) end
local function Plain(v) if v == nil or IsSecret(v) then return nil end return v end
mod.UNKNOWN_NPC = "(unknown NPC)"
local unknown = 0   -- kills of this session counted without a name

-- the zone's key, whether it is an instance
local function CurrentZone()
    local key = Ledger.Zone()
    return key, key ~= nil and key:sub(1, 2) == "i:"
end

---------------------------------------------------------------------------
-- What kind of NPC
---------------------------------------------------------------------------
local CRITTER = { Critter = true, Kleintier = true, Bestiole = true, ["Alimaña"] = true, Animale = true,
    ["Животное"] = true, ["Bicho"] = true, ["동물"] = true, ["小动物"] = true, ["小動物"] = true }

local function Npcs()
    local d = Ledger.DB()
    d.npcs = d.npcs or {}
    return d.npcs
end

-- encounters the game calls otherwise than their NPC. Others are learned when a kill tells both
-- names at once (MMTLedgerDB.bossNames)
local BOSS_NAMES = { ["Kirtonos"] = "Kirtonos the Herald", ["Ras Frostwhisperer"] = "Ras Frostwhisper" }
function Ledger.BossName(name)
    local learned = Ledger.DB().bossNames
    return name and (learned and learned[name] or BOSS_NAMES[name]) or name
end
local encounterUnits = {}   -- names of the current encounter's boss units

-- NPC ID -> name for the whole account (MMTLedgerDB.npcIds): learned from every
-- NPC whose GUID and name are readable (target, mouseover, nameplates, the
-- group's targets, boss units). A kill whose name the game hides but whose
-- GUID it shows gets its name from here (Kills.lua).
local function NpcIds()
    local d = Ledger.DB()
    d.npcIds = d.npcIds or {}
    return d.npcIds
end
local function NpcIdOf(guid)
    if type(guid) ~= "string" then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return tonumber(id)
end
-- an NPC's name by its ID: learned here first, else MMT's built-in names (core
-- NpcNames.lua, which also asks Questie when it is loaded)
function mod.NpcNameForId(id)
    id = tonumber(id)
    if not id then return nil end
    return NpcIds()[id] or (MMT.NpcName and MMT.NpcName(id))
end
-- the core asks this memory first (names learned in game are the newest). The old
-- Statistics puts its own there when it loads: then this one, else that one.
local function Learned(id) return NpcIds()[id] end
ns.npcLearned = Learned
ns.On("PLAYER_LOGIN", function()
    local other = ns.npcLearned
    if other ~= Learned then ns.npcLearned = function(id) return Learned(id) or other(id) end end
end)
function mod.NpcNameForGuid(guid)
    guid = Plain(guid)
    return mod.NpcNameForId(NpcIdOf(guid))
end
-- the levels an NPC was seen with
local levelOf   -- [name] = the middle of its range (made when asked for)
local function LearnLevel(id, level)
    if not (id and level and level > 0) then return end   -- (-1: a skull)
    local d = Ledger.DB()
    d.npcLv = d.npcLv or {}
    local v = d.npcLv[id]
    local lo, hi = v and math.floor(v / 1000) or level, v and v % 1000 or level
    local now = math.min(lo, level) * 1000 + math.max(hi, level)
    if now ~= v then d.npcLv[id], levelOf = now, nil end
end
function ns.npcLevelLearned(name)
    if not levelOf then
        levelOf = {}
        for id, v in pairs(Ledger.DB().npcLv or {}) do
            local n = mod.NpcNameForId(id)
            if n then levelOf[n] = (math.floor(v / 1000) + v % 1000) / 2 end
        end
    end
    return name and levelOf[name] or nil
end
function mod.NpcIdCount()
    local n = 0
    for _ in pairs(NpcIds()) do n = n + 1 end
    return n
end

-- remembers what kind of NPC the unit is
local function InRaid()
    local inInstance, kind = Safe(IsInInstance)
    return inInstance and kind == "raid"
end

-- text for the debug log: "rare, big baddie (raid boss)"
local function KindText(n)
    local t = {}
    if n.c == "rare" or n.c == "rareelite" then t[#t + 1] = "rare" end
    if n.d then t[#t + 1] = "dungeon boss" end
    if n.b then t[#t + 1] = n.rb and "big baddie (raid boss)" or "big baddie" end
    if n.cr then t[#t + 1] = "critter" end
    return #t > 0 and table.concat(t, ", ") or ("normal" .. (n.c and (" (" .. n.c .. ")") or ""))
end
mod.NpcKindText = function(name) local n = Npcs()[name] return n and KindText(n) or "unknown" end

-- marks a boss of an encounter: a dungeon boss, or in a raid a big baddie
local function MarkBoss(n, zk)
    n.z = zk
    if InRaid() then n.b, n.rb, n.d = true, true, nil else n.d = true end
end

local function Learn(unit)
    if not Safe(UnitExists, unit) or Safe(UnitIsPlayer, unit) then return end
    local name = Plain(Safe(UnitName, unit))
    local guid = Plain(Safe(UnitGUID, unit))
    local id = NpcIdOf(guid)
    local level = tonumber(Plain(Safe(UnitLevel, unit)))
    local own = Plain(Safe(UnitPlayerControlled, unit))
    if not own then LearnLevel(id, level) end   -- (also when the game hides the name)
    if type(name) ~= "string" or name == "" then return end
    if id and not own then
        if NpcIds()[id] ~= name then NpcIds()[id], levelOf = name, nil end
        -- a corpse counted as an unknown NPC: its name now
        if Safe(UnitIsDead, unit) and mod.CorpseName then mod.CorpseName(guid, name) end
    end
    local n = Npcs()[name] or {}
    local before = Npcs()[name] and KindText(n) or nil
    local cls = Plain(Safe(UnitClassification, unit))
    if type(cls) == "string" then n.c = cls end
    local bossFlag = Safe(UnitIsBossMob, unit) or cls == "worldboss" or level == -1
    local ctype = Plain(Safe(UnitCreatureType, unit))
    if type(ctype) == "string" and CRITTER[ctype] then n.cr = true end
    local zk, inst = CurrentZone()
    if inst and (encounterUnits[name] or unit:match("^boss%d") or bossFlag) then
        -- a boss inside an instance: dungeon boss (raid: big baddie)
        MarkBoss(n, zk)
    elseif bossFlag then
        n.b = true   -- world boss / skull level outside instances
    end
    Npcs()[name] = n
    local now = KindText(n)
    if now ~= before and not now:match("^normal") then   -- special kinds only (no log spam)
        M:Debug("npc %s: %s (%s, level %s)", name, now, unit, tostring(level))
    end
end
mod.LearnUnit = Learn

-- the classification last seen for a name ("normal", "elite", "rareelite", ...; nil: never seen)
function mod.NpcClassification(name)
    local n = name and Npcs()[name]
    return n and n.c or nil
end

-- "rare" | "dboss" | "big" | "critter" | nil for a name
function mod.NpcKinds(name)
    local n = Npcs()[name]
    if not n then return {} end
    return { rare = n.c == "rare" or n.c == "rareelite" or nil, dboss = n.d or nil, big = n.b or nil, critter = n.cr or nil }
end

M:On("PLAYER_TARGET_CHANGED", function() Learn("target") end)
M:On("UPDATE_MOUSEOVER_UNIT", function() Learn("mouseover") end)
M:On("PLAYER_SOFT_ENEMY_CHANGED", function() Learn("softenemy") end)
M:On("PLAYER_SOFT_INTERACT_CHANGED", function() Learn("softinteract") end)   -- corpses to loot
-- the group's targets (names the healer never targets itself)
M:On("UNIT_TARGET", function(unit)
    if type(unit) == "string" and (unit:match("^party%d$") or unit:match("^raid%d+$")) then Learn(unit .. "target") end
end)
M:On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", function()
    for i = 1, 5 do
        local unit = "boss" .. i
        local name = Plain(Safe(UnitName, unit))
        if type(name) == "string" then encounterUnits[name] = true end
        Learn(unit)
    end
end)

---------------------------------------------------------------------------
-- Nameplate kills
---------------------------------------------------------------------------
local alive = {}   -- [nameplate unit] = name (false: name hidden), while alive
local plateGuid = {}   -- [nameplate unit] = GUID, when readable
-- an NPC of this name has a living nameplate (Kills.lua: "X dies." lines)
function mod.PlateAlive(name)
    for _, n in pairs(alive) do if n == name then return true end end
    return false
end
local plateHiddenSaid
local function PlateCheck(unit)
    if type(unit) ~= "string" or not unit:match("^nameplate%d") then return end
    if Safe(UnitIsDead, unit) then
        local name = alive[unit]
        local guid = plateGuid[unit]
        alive[unit], plateGuid[unit] = nil, nil
        if name == nil then return end
        local D = mod.killDiag
        if D then D.plateDead = D.plateDead + 1 end
        if not name then
            -- the name was hidden all along: the target path counts the target; any
            -- other one (AoE, a pet, cleave) counts as an unknown NPC if ours
            if D then D.plateHidden = D.plateHidden + 1 end
            if not plateHiddenSaid then plateHiddenSaid = true M:Debug("nameplate death: the game hides the NPC's name") end
            -- the target's nameplate dies too (and the target may already be
            -- cleared): a target death within 1.5 s of it is the same kill
            if guid and Safe(UnitIsTapDenied, unit) == false and mod.CountKill then
                -- the GUID tells which kill it is (and maybe its name)
                mod.CountKill(mod.UNKNOWN_NPC, "nameplate", guid)
            elseif Safe(UnitIsTapDenied, unit) == false and mod.CountKill then
                local at = GetTime()
                C_Timer.After(2, function()
                    if mod.ClaimTargetDeath and mod.ClaimTargetDeath(at) then return end
                    mod.CountKill(mod.UNKNOWN_NPC, "nameplate", nil, at)
                end)
            end
            return
        end
        if not Safe(UnitIsTapDenied, unit) and mod.CountKill then
            mod.CountKill(name, "nameplate", guid)
        end
        return
    end
    if Safe(UnitIsPlayer, unit) or not Safe(UnitCanAttack, "player", unit) then alive[unit] = nil return end
    local name = Plain(Safe(UnitName, unit))
    local guid = Plain(Safe(UnitGUID, unit))
    if guid then plateGuid[unit] = guid end
    if type(name) == "string" and name ~= "" then alive[unit] = name
    elseif alive[unit] == nil then alive[unit] = false end
end
M:On("NAME_PLATE_UNIT_ADDED", function(unit) alive[unit], plateGuid[unit] = nil, nil Learn(unit) PlateCheck(unit) end)
M:On("NAME_PLATE_UNIT_REMOVED", function(unit) Learn(unit) PlateCheck(unit) alive[unit], plateGuid[unit] = nil, nil end)
M:On("UNIT_HEALTH", function(unit) if type(unit) == "string" and unit:match("^nameplate%d") then PlateCheck(unit) end end)

---------------------------------------------------------------------------
-- Dungeon encounters
---------------------------------------------------------------------------
local lastEncounter   -- debug report
function mod.LastEncounter() return lastEncounter end
local encounter       -- { name, zk, raid, endedAt } the current / just ended encounter
local lastTargetDied  -- GetTime() of the last target death with a hidden name

local function Won(success)
    return success == 1 or success == true or success == "1"
end

-- marks the encounter's bosses (its name, its boss units) as dungeon bosses
-- (raid: big baddies)
local function MarkEncounter(e, extra)
    local names = {}
    if e.name then names[#names + 1] = e.name end
    for unitName in pairs(encounterUnits) do names[#names + 1] = unitName end
    if extra then names[#names + 1] = extra end
    for _, nm in ipairs(names) do
        local n = Npcs()[nm] or {}
        MarkBoss(n, e.zk)
        Npcs()[nm] = n
    end
    return names
end

M:On("ENCOUNTER_START", function(_, name)
    for k in pairs(encounterUnits) do encounterUnits[k] = nil end
    local zk = CurrentZone()
    encounter = { name = Ledger.BossName(Plain(name)), zk = zk, raid = InRaid() }   -- counted: its boss kill is counted
    M:Debug("encounter started: %s (%s, %s)", tostring(encounter.name), encounter.raid and "raid" or "dungeon", tostring(zk))
    lastEncounter = ("%s, started %s"):format(tostring(encounter.name), date("%H:%M"))
end)

M:On("ENCOUNTER_END", function(id, name, difficulty, size, success)
    name = Ledger.BossName(Plain(name))
    local args = ("id %s, %s, difficulty %s, size %s, success %s"):format(tostring(Plain(id)), tostring(name),
        tostring(Plain(difficulty)), tostring(Plain(size)), tostring(Plain(success)))
    local e = encounter or { name = name, zk = CurrentZone(), raid = InRaid() }
    e.name = e.name or name
    e.endedAt = GetTime()
    encounter = e
    if not Won(Plain(success)) then
        -- WoW: Forever reports success 0 even for a kill: a target that died
        -- within 3 s of the end while this character lives means the boss died
        if lastTargetDied and math.abs(GetTime() - lastTargetDied) <= 3 and not Safe(UnitIsDeadOrGhost, "player") then
            M:Debug("encounter ended (success %s), a target died with it: counted as won", tostring(Plain(success)))
        else
            M:Debug("encounter ended without a win: %s", args)
            lastEncounter = ("%s, ended %s without a win (%s)"):format(tostring(e.name), date("%H:%M"), args)
            return
        end
    end
    local _, inst = CurrentZone()
    if not inst and not e.zk then
        M:Debug("encounter won outside an instance (ignored): %s", args)
        return
    end
    -- the bosses; a kill counted in the last seconds isn't counted again
    local names = MarkEncounter(e)
    for k in pairs(encounterUnits) do encounterUnits[k] = nil end
    if mod.CountKill then
        for _, n2 in ipairs(names) do mod.CountKill(n2, "encounter") end
    end
    e.counted = true
    M:Debug("encounter won: %s (%s) -> %s", tostring(e.name), e.raid and "raid: big baddies" or "dungeon bosses",
        table.concat(names, ", "))
    lastEncounter = ("%s, won %s (%s)"):format(tostring(e.name), date("%H:%M"), args)
end)

-- a target with a hidden name died at this GetTime() (from Kills.lua)
local targetDeaths = {}   -- times not yet matched with a nameplate death
function mod.TargetDiedAt(t)
    lastTargetDied = t
    targetDeaths[#targetDeaths + 1] = t
    while #targetDeaths > 20 do table.remove(targetDeaths, 1) end
end

-- a nameplate death at time t that is the target's death: true (and used up)
function mod.ClaimTargetDeath(t)
    for i, td in ipairs(targetDeaths) do
        if math.abs(td - t) <= 1.5 then table.remove(targetDeaths, i) return true end
    end
    return false
end

-- the encounter's boss name if a target that died at time t died with the
-- end of that encounter (within 3 s)
function mod.EncounterBossAt(t)
    local e = encounter
    if not e or not e.name or not e.endedAt or not t then return nil end
    if math.abs(e.endedAt - t) > 3 then return nil end
    local n = Npcs()[e.name] or {}
    if not (n.d or n.rb) then MarkBoss(n, e.zk) Npcs()[e.name] = n end
    local already = e.counted
    e.counted = true
    return e.name, already
end

-- a kill during an encounter (or up to 10 s after it): the encounter's NPC
-- itself is its boss even when ENCOUNTER_END doesn't come or doesn't say
-- "won" (from Kills.lua)
function mod.OnEncounterKill(name)
    local e = encounter
    if not e or not e.name then return end
    if e.endedAt and GetTime() - e.endedAt > 10 then return end
    if name == e.name or encounterUnits[name] then
        local n = Npcs()[name] or {}
        if not (n.d or n.rb) then
            MarkBoss(n, e.zk)
            Npcs()[name] = n
            M:Debug("encounter boss killed: %s (%s)", name, e.raid and "raid: big baddie" or "dungeon boss")
        end
    end
end

---------------------------------------------------------------------------
-- Falling: a death right after it has no killer
---------------------------------------------------------------------------
local lastFalling = 0
local fallWatch, elapsedSum = CreateFrame("Frame"), 0
fallWatch:SetScript("OnUpdate", function(_, elapsed)
    elapsedSum = elapsedSum + elapsed
    if elapsedSum < 0.2 then return end
    elapsedSum = 0
    if Plain(Safe(IsFalling)) then lastFalling = GetTime() end
end)
function Ledger.JustFell() return GetTime() - lastFalling < 2 end

---------------------------------------------------------------------------
-- Counting
---------------------------------------------------------------------------
-- debug report: kills per signal (a kill seen by several counts for the first)
local sources = { threat = 0, target = 0, team = 0, nameplate = 0, encounter = 0, xp = 0, death = 0, party = 0, died = 0 }
local engaged = {}      -- [guid] = name: NPCs in combat with this character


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
-- "Kirtonos" (the encounter) and "Kirtonos the Herald" (its NPC): one of them is the encounter's name
local function Twins(a, b)
    local e, n = encounter and encounter.name, math.min(#a, #b)
    return a ~= b and (a == e or b == e) and n >= 6 and a:sub(1, n) == b:sub(1, n)
end
local WINDOW = 3
local PAIR = 8    -- the second line of a kill can come several seconds later
local kills = {}  -- { t, last (newest signal), name (nil: unknown), guid, src = { [source] = true } }
local laterNames = {}   -- [guid] = GetTime(): kills counted unknown that have a GUID: renamed when the corpse shows its name
local diag = { joined = 0, renamedPair = 0, renamedCorpse = 0, guidNames = 0, diesLines = 0, diesSkipped = 0,
               partyKills = 0, partyHidden = 0, unitDied = 0, unitDiedSkipped = 0, diesEvents = 0, unitDiedEvents = 0 }
mod.killJoinDiag = diag

-- a remembered name for the NPC of this GUID
local function NameFor(guid)
    local n = guid and mod.NpcNameForGuid and mod.NpcNameForGuid(guid)
    if n then diag.guidNames = diag.guidNames + 1 end
    return n
end

-- the ledger's kind of kill for an NPC: as seen in game, else by its ID / name from the
-- built-in list (NpcNames.lua), else `else_`
-- (zone: its key; a name can be of another kind in an instance than elsewhere)
function Ledger.KindOf(name, else_, id, zone)
    local n = name ~= mod.UNKNOWN_NPC and Npcs()[name] or nil
    local there = zone and n and not (n.d or n.b) and ns.NpcRank and ns.NpcRank(nil, name, zone)
    if there and there ~= "normal" and n.c == "normal" then n = nil end
    if not (n and (n.c or n.d or n.b or n.cr)) then
        local c = name ~= mod.UNKNOWN_NPC and ns.NpcRank and ns.NpcRank(id, name, zone)
        if not c or (c == "normal" and else_) then return else_ end
        n = { c = c, b = c == "worldboss" or nil }
    end
    return (n.d and "dungeon boss") or (n.b and "boss") or ((n.c == "rare" or n.c == "rareelite") and "rare") or (n.cr and "critter")
        or (n.c == "elite" and "elite") or "normal"
end
-- a target that died with its name hidden: its classification, read while it was targeted
local function TellHiddenKind(c)
    local kind = (c == "elite" and "elite") or ((c == "rare" or c == "rareelite") and "rare") or (c == "worldboss" and "boss") or nil
    if kind then ns.Fire("LEDGER_KILL_KIND", kind) end
end
-- the ledger named an unknown kill by its looted corpse: nothing left to rename here
function Ledger.CorpseNamed(name)
    if unknown > 0 then unknown = unknown - 1 end
    diag.renamedCorpse = diag.renamedCorpse + 1
    for _, e in ipairs(kills) do if not e.name then e.name = name break end end
end
-- the unknown kill was this NPC: its event in the ledger gets the name
local function RenameUnknown(name, guid)
    if unknown <= 0 then return false end
    unknown = unknown - 1
    ns.Fire("LEDGER_KILL_NAMED", name, guid)
    if mod.OnEncounterKill then mod.OnEncounterKill(name) end
    return true
end

-- at: when the death happened, for a signal that comes later (the target's
-- name is retried for up to 10 s, a hidden nameplate death waits 2 s)
local KEEP = PAIR + 12
local function Count(name, guid, source, at)
    name, guid = Plain(name), Plain(guid)
    if name == "" or name == mod.UNKNOWN_NPC then name = nil end
    if guid and not IsNPCGuid(guid) then return end
    if not name and guid then name = NameFor(guid) end
    if name and mod.NpcKinds and mod.NpcKinds(name).critter and (source == "party" or source == "died" or source == "death") then return end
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
        Find(function(e) return e.name ~= nil and Twins(e.name, name) and Near(e, WINDOW) end)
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
        if name and join.name and Twins(join.name, name) then
            local old, real = encounter.name, join.name == encounter.name and name or join.name
            local d, n = Ledger.DB(), Npcs()[real] or {}
            d.bossNames = d.bossNames or {}
            d.bossNames[old], encounter.name = real, real
            MarkBoss(n, encounter.zk)
            Npcs()[real] = n
            M:Debug("encounter %s is the NPC %s", old, real)
            if join.name == old then
                join.name = real
                ns.Fire("LEDGER_KILL_RENAMED", old, real)
            else
                ns.Fire("LEDGER_KILL_RENAMED", real, real)   -- (its kind: a dungeon boss)
            end
        end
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
    if not name then unknown = unknown + 1 end
    if mod.OnEncounterKill then mod.OnEncounterKill(counted) end   -- an encounter's boss
    ns.Fire("LEDGER_KILL", counted, guid, Ledger.KindOf(counted, "normal", nil, (CurrentZone())), source)
    sources[source] = sources[source] + 1
    M:Debug("kill %s (%s): %s", counted, source, mod.NpcKindText and mod.NpcKindText(counted) or "?")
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

-- for the nameplate kills and encounters above
function mod.CountKill(name, source, guid, at) return Count(name, guid, source, at) end

---------------------------------------------------------------------------
-- 1. Threat: NPCs in combat with this character that die
---------------------------------------------------------------------------
local function Watch(unit)
    if not Safe(UnitExists, unit) or Safe(UnitIsPlayer, unit) then return end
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
local targetClass  -- its classification (never hidden, but gone with the target right after its death)
local TellTeam     -- below (1c)
local function ReadTarget()
    targetClass = nil
    if not Safe(UnitExists, "target") then targetName = nil return end
    if Safe(UnitIsPlayer, "target") then targetName = nil return end
    targetClass = Plain(Safe(UnitClassification, "target"))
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
    D.targetDied = D.targetDied + 1
    if Safe(UnitIsPlayer, "target") then return end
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
    local class = Plain(Safe(UnitClassification, "target")) or targetClass
    M:Debug("target died: name hidden (%s), trying again", tostring(class))
    C_Timer.After(0.1, function() TellHiddenKind(class) end)   -- (the kill event of the same death may come just after)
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
            if Count(mod.UNKNOWN_NPC, deadGuid, "target", diedAt) then TellHiddenKind(class) end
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
    if not IsInGroup() or Ledger.ModuleOn("Statistics", "trackKills") then return end   -- (it tells them)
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
    if not name then return end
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
    end
end)

---------------------------------------------------------------------------
-- 3. "Ghoul dies." / "You have slain Ghoul!" (CHAT_MSG_COMBAT_HOSTILE_DEATH):
--    the name also for kills without experience (level 60, grey NPCs).
--    "You have slain" is always ours; "X dies." also comes for other
--    players' kills nearby, so it counts only inside an instance during (or
--    right after) a fight of this character or its group, or for an NPC this
--    character fought (inside an instance also: had as a nameplate / target).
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

local function Fought(name, inst)
    for _, n in pairs(engaged) do if n == name then return true end end
    -- in the open world a stranger's kill beside another one of the same name says the same
    if not inst then return false end
    if name == targetName then return true end
    return mod.PlateAlive and mod.PlateAlive(name) or false
end

-- this client has no UNITDIESOTHER / SELFKILLOTHER strings: the English lines then
local DIES_TEXT = function() return UNITDIESOTHER or "%s dies." end
local SLAIN_TEXT = function() return SELFKILLOTHER or "You have slain %s!" end
M:On("CHAT_MSG_COMBAT_HOSTILE_DEATH", function(msg)
    diag.diesEvents = diag.diesEvents + 1
    msg = Plain(msg)
    if type(msg) ~= "string" then return end
    diesPattern = diesPattern or ChatPattern(DIES_TEXT()) or false
    slainPattern = slainPattern or ChatPattern(SLAIN_TEXT()) or false
    local name = slainPattern and msg:match(slainPattern)
    local mine = name ~= nil
    name = name or (diesPattern and msg:match(diesPattern))
    if not name then return end
    diag.diesLines = diag.diesLines + 1
    local _, inst = CurrentZone()
    if not mine and not Fought(name, inst) and not (inst and GroupInFight()) then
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
--    the name comes from the names remembered above per NPC; hidden
--    ones count unknown and join a named line of the same kill. UNIT_DIED
--    also comes for others' kills: only NPCs this character fought, or
--    inside an instance during a fight of its group.
---------------------------------------------------------------------------
M:On("PARTY_KILL", function(attacker, target)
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
    guid = Plain(guid)
    if not IsNPCGuid(guid) then return end
    diag.unitDied = diag.unitDied + 1
    local name = engaged[guid]
    local _, inst = CurrentZone()
    if not name and not (inst and GroupInFight()) then
        diag.unitDiedSkipped = diag.unitDiedSkipped + 1
        return
    end
    Count(name, guid, "died")
end)

-- for modules and the debug dump
function Ledger.NpcKind(name) return mod.NpcKinds(name), mod.NpcClassification(name) end
function Ledger.KillReport(add)
    local parts = {}
    for name, n in pairs(sources) do if n > 0 then parts[#parts + 1] = name .. " " .. n end end
    table.sort(parts)
    add(("  kills, first counted by: %s; the same kill seen again %d, named later %d; unknown now %d; NPCs known %d; last encounter: %s"):format(
        #parts > 0 and table.concat(parts, ", ") or "none", diag.joined, diag.renamedPair + diag.renamedCorpse, unknown, mod.NpcIdCount(), tostring(mod.LastEncounter())))
end
