-- MMT: layer and phasing of team members.
--
-- Layer: NPC GUIDs look like
--   Creature-0-[serverID]-[instanceID]-[zoneUID]-[npcID]-[spawnUID]
-- On Forever the serverID tells the layer (the zoneUID can differ between NPCs
-- of one layer, e.g. by sub-zone; LayerSwap compares the same way); elsewhere
-- serverID-zoneUID. Read from nearby NPCs (target, mouseover, nameplates; not
-- pets, totems or summons, which can carry their owner's layer): with no layer
-- known one NPC is enough, a change needs 2 different NPCs of the last 5 to
-- agree. NPCs seen around a zone change are not used for 10 s. Shared with the
-- team via the XP message; unknown after a zone change until an NPC is near.
--
-- Phasing: two characters can be on the same layer but still not see each
-- other (player shards inside a layer, phases, War Mode, ...). For group
-- members UnitPhaseReason(unit) says why. Values found in game on Forever:
-- 0 Phasing, 1 Sharding, 2 War Mode, 3 Chromie Time, 4 Timerunning, 5 Ruleset.

local _, ns = ...

ns.layer = nil      -- shown value (Forever: serverID, else zoneUID)
ns.layerKey = nil   -- used for comparisons (Forever: serverID, else serverID-zoneUID)

---------------------------------------------------------------------------
-- Layer
---------------------------------------------------------------------------
local TOC = select(4, GetBuildInfo()) or 0
local FOREVER = TOC >= 16000 and TOC < 20000
local VOTES, STALE_FOR = 5, 10

local function FromGUID(guid)
    if type(guid) ~= "string" or ns.IsSecret(guid) then return nil end
    local unitType, _, serverID, _, zoneUID = strsplit("-", guid)
    if unitType ~= "Creature" and unitType ~= "Vehicle" then return nil end
    if not serverID or serverID == "" or not zoneUID or zoneUID == "0" or zoneUID == "" then return nil end
    if FOREVER then return serverID, serverID end
    return zoneUID, serverID .. "-" .. zoneUID
end

local function Set(layer, key)
    if key == ns.layerKey then return end
    ns.layer, ns.layerKey = layer, key
    ns.Debug("Layer: %s (key %s)", tostring(layer), tostring(key))
    ns.Fire("LAYER_CHANGED")
    ns.Fire("STATUS_CHANGED")
end

local votes = {}            -- { { guid, key, layer } } the last NPCs read
local stale = { guid = {}, untilAt = 0 }   -- NPCs seen around a zone change

local function Check(unit)
    local guid = ns.Safe(UnitGUID, unit)
    local layer, key = FromGUID(guid)
    if not layer then return end
    local pc = ns.Safe(UnitPlayerControlled, unit)
    if not ns.IsSecret(pc) and pc == true then return end
    if GetTime() < stale.untilAt and stale.guid[guid] then return end
    for _, v in ipairs(votes) do if v.guid == guid then return end end   -- each NPC once
    votes[#votes + 1] = { guid = guid, key = key, layer = layer }
    if #votes > VOTES then table.remove(votes, 1) end
    if key == ns.layerKey then return end
    local agree = 0
    for _, v in ipairs(votes) do if v.key == key then agree = agree + 1 end end
    if ns.layerKey == nil or agree >= 2 then Set(layer, key) end
end

ns.On("PLAYER_TARGET_CHANGED", function() Check("target") end)
ns.On("UPDATE_MOUSEOVER_UNIT", function() Check("mouseover") end)
ns.On("NAME_PLATE_UNIT_ADDED", function(unit) Check(unit) end)

local function CheckAll()
    Check("target")
    for i = 1, 40 do Check("nameplate" .. i) end   -- (no unit: no GUID, skipped)
end

local function Reset(keepNear)
    -- the NPCs near now may still be the old layer's (not after a login / reload)
    local seen = {}
    for _, v in ipairs(votes) do seen[v.guid] = true end
    for _, unit in ipairs({ "target", "mouseover" }) do
        local g = ns.Safe(UnitGUID, unit)
        if type(g) == "string" and not ns.IsSecret(g) then seen[g] = true end
    end
    for i = 1, 40 do
        local g = ns.Safe(UnitGUID, "nameplate" .. i)
        if type(g) == "string" and not ns.IsSecret(g) then seen[g] = true end
    end
    stale = keepNear and { guid = {}, untilAt = 0 } or { guid = seen, untilAt = GetTime() + STALE_FOR }
    votes = {}
    Set(nil, nil)
    C_Timer.After(2, CheckAll)
    if not keepNear then C_Timer.After(STALE_FOR + 0.5, CheckAll) end
end
ns.On("PLAYER_ENTERING_WORLD", function(login, reload) Reset(login == true or reload == true) end)
ns.On("ZONE_CHANGED_NEW_AREA", function() Reset(false) end)

---------------------------------------------------------------------------
-- Phasing
---------------------------------------------------------------------------
local PRETTY = {
    Phasing = "Phased", Sharding = "Sharded", WarMode = "War Mode",
    ChromieTime = "Chromie Time", TimerunningHwt = "Timerunning", Timerunning = "Timerunning",
    Ruleset = "Ruleset",
}
local LABELS = { [0] = "Phased", [1] = "Sharded", [2] = "War Mode", [3] = "Chromie Time", [4] = "Timerunning", [5] = "Ruleset" }
if Enum and Enum.PhaseReason then
    for name, value in pairs(Enum.PhaseReason) do
        if type(value) == "number" then LABELS[value] = PRETTY[name] or name end
    end
end
ns.PHASE_LABELS = LABELS

function ns.GroupUnits()
    local units = {}
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    else
        for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    return units
end

-- group unit of a team member, or nil when not grouped with you
function ns.UnitForMember(key)
    for _, unit in ipairs(ns.GroupUnits()) do
        if not UnitIsUnit(unit, "player") then
            local _, _, unitKey = ns.SplitUnit(unit)
            if unitKey and ns.Resolve(unitKey) == key then return unit end
        end
    end
    return nil
end

-- returns label, reason (nil when together or not grouped)
function ns.PhaseOf(key)
    if not UnitPhaseReason or ns.IsSelf(key) then return nil end
    local unit = ns.UnitForMember(key)
    if not unit then return nil end
    local reason = ns.Safe(UnitPhaseReason, unit)
    if type(reason) ~= "number" then return nil end
    return LABELS[reason] or ("Phase " .. reason), reason
end

ns.On("UNIT_PHASE", function() ns.Fire("STATUS_CHANGED") end)
ns.On("GROUP_ROSTER_UPDATE", function() ns.Fire("STATUS_CHANGED") end)
