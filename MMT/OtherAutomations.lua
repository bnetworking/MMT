-- MMT: Automations > Miscellaneous > Other Automations
--   * auto-open clams and sacks (ns.db.otherAuto.openContainers),
--   * Hunter: switch the creature tracking to the target's type
--     (ns.db.otherAuto.hunterTracking), out of combat only.

local _, ns = ...
local Safe, IsSecret = ns.Safe, ns.IsSecret

local function Plain(v) if v == nil or IsSecret(v) then return nil end return v end
local function InFight() return InCombatLockdown() or Safe(UnitAffectingCombat, "player") end

-- an aura of this spell's name on me (Food / Drink)
local function HasAuraOf(spellID)
    local name = C_Spell and C_Spell.GetSpellName and Plain(Safe(C_Spell.GetSpellName, spellID))
    if not name or not (C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName) then return false end
    local aura = Safe(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
    return aura ~= nil
end

---------------------------------------------------------------------------
-- Clams and sacks
-- A bag item the game says holds loot (C_Container hasLoot: clams, sacks,
-- opened lockboxes) is used from addon code - the game allows it for items
-- that only open a loot window. Out of combat, never at a vendor, bank,
-- mailbox, auction house, guild bank or trade (a "use" there sells / stores /
-- attaches it), with a free bag slot and no loot window open. Left alone:
-- quest items, lockboxes still locked, items on the Never Sell List, and an
-- item that stayed shut STRIKES times (for this session). The game's Auto
-- Loot doesn't take a window opened by addon code: MMT takes it then.
-- The first refusal by the game switches it off for the session.
---------------------------------------------------------------------------
local OPEN_DELAY = 1.0   -- after a loot window closed (and the bags took it)
local TRY_WAIT = 2.5     -- a try without a loot window: judged after this
local STRIKES = 3
local BAGS = { 0, 1, 2, 3, 4 }

local C = { lootOpen = false, at = {}, strikes = {}, blocked = false, kicked = false,
            opened = 0, tries = 0, refused = 0, lastSkip = nil }
ns.containerState = C   -- debug report

local function OpenOn()
    return ns.ready and ns.db.otherAuto and ns.db.otherAuto.openContainers and not C.blocked
end

local function AtPlace()
    for _, open in pairs(C.at) do if open then return true end end
    return false
end

local function FreeSlots()
    local free = 0
    for _, bag in ipairs(BAGS) do
        local n = Safe(C_Container.GetContainerNumFreeSlots, bag)
        if n and (not ns.PlainBag or ns.PlainBag(bag)) then free = free + n end
    end
    return free
end

local function Slot(bag, slot)
    local info = Safe(C_Container.GetContainerItemInfo, bag, slot)
    if type(info) ~= "table" then return nil end
    local ok, e = pcall(function()
        return { bag = bag, slot = slot, id = info.itemID, count = info.stackCount or 1,
                 loot = info.hasLoot == true, locked = info.isLocked == true, link = info.hyperlink }
    end)
    return ok and e or nil
end

local function QuestItem(bag, slot)
    local q = Safe(C_Container.GetContainerItemQuestInfo, bag, slot)
    return type(q) == "table" and (q.isQuestItem or q.questID) and true or false
end

-- a lockbox that still needs a key / lockpicking: its tooltip says "Locked"
local function StillLocked(bag, slot)
    if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return false end
    local word = LOCKED or "Locked"
    local ok, locked = pcall(function()
        local data = C_TooltipInfo.GetBagItem(bag, slot)
        for _, line in ipairs(data and data.lines or {}) do
            if line.leftText == word then return true end
        end
        return false
    end)
    return ok and locked == true
end

local function NextContainer()
    for _, bag in ipairs(BAGS) do
        for slot = 1, (Safe(C_Container.GetContainerNumSlots, bag) or 0) do
            local e = Slot(bag, slot)
            if e and e.loot and not e.locked and e.id and (C.strikes[e.id] or 0) < STRIKES
                and not QuestItem(bag, slot) and not (ns.ExcludedItem and ns.ExcludedItem(e.id, "sell"))
                and not StillLocked(bag, slot) then
                return e
            end
        end
    end
end

-- what the last try did: a strike when the item is still there
local function Settle()
    local last = C.last
    C.last = nil
    if not last then return end
    local now = Slot(last.bag, last.slot)
    if now and now.id == last.id and now.count >= last.count then
        C.strikes[last.id] = (C.strikes[last.id] or 0) + 1
        ns.Debug("Open containers: %s stayed shut (%d/%d)", tostring(last.link), C.strikes[last.id], STRIKES)
    else
        C.strikes[last.id] = nil
    end
end

local OpenNext
local function Kick(delay)
    if C.kicked or C.lootOpen or C.last or not OpenOn() then return end
    C.kicked = true
    C_Timer.After(delay or OPEN_DELAY, function()
        C.kicked = false
        OpenNext()
    end)
end

OpenNext = function()
    if not OpenOn() or C.lootOpen or C.last then return end
    local why = (InFight() and "combat") or (AtPlace() and "vendor/bank/mail/trade")
        or (Safe(UnitIsDeadOrGhost, "player") and "dead") or (Safe(UnitCastingInfo, "player") and "casting")
        or (Safe(UnitChannelInfo, "player") and "casting")
    local e = NextContainer()
    if not e then return end
    if not why and FreeSlots() < 1 then why = "no free bag slot" end
    if why then
        if C.lastSkip ~= why then ns.Debug("Open containers: %s waits (%s)", tostring(e.link), why) end
        C.lastSkip = why
        if why == "casting" then Kick(1.5) end
        return
    end
    C.lastSkip = nil
    C.last = { bag = e.bag, slot = e.slot, id = e.id, count = e.count, link = e.link, at = GetTime() }
    C.tries = C.tries + 1
    ns.Debug("Open containers: opening %s", tostring(e.link))
    local ok, err = pcall(C_Container.UseContainerItem, e.bag, e.slot)
    if not ok then
        C.last = nil
        C.blocked = true
        C.refused = C.refused + 1
        ns.Print("The game doesn't let MMT open clams and sacks (%s): auto-open is off until you reload.", tostring(err):sub(1, 80))
        return
    end
    local mine = C.last
    -- refused without a loot window ("internal loot error"): look again later
    C_Timer.After(TRY_WAIT, function()
        if C.last ~= mine or C.lootOpen then return end
        Settle()
        Kick()
    end)
end

ns.On("LOOT_OPENED", function()
    C.lootOpen = true
    local last = C.last
    if not last or GetTime() - last.at > TRY_WAIT then return end
    C.opened = C.opened + 1
    -- the game's Auto Loot doesn't take a window an addon opened
    local auto = C_CVar and C_CVar.GetCVarBool and C_CVar.GetCVarBool("autoLootDefault")
    if auto then
        C_Timer.After(0, function()
            if not C.lootOpen or InFight() then return end
            for i = (Safe(GetNumLootItems) or 0), 1, -1 do pcall(LootSlot, i) end
        end)
    end
end)
local waitBags
ns.On("LOOT_CLOSED", function()
    C.lootOpen = false
    if not OpenOn() then Settle() return end
    local token = {}
    waitBags = token
    C_Timer.After(1.5, function()
        if waitBags ~= token then return end
        waitBags = nil
        Settle()
        Kick()
    end)
end)
ns.On("BAG_UPDATE_DELAYED", function()
    if waitBags then waitBags = nil Settle() end
    Kick()
end)
ns.On("PLAYER_REGEN_ENABLED", function() Kick() end)
ns.On("PLAYER_ENTERING_WORLD", function() Kick(3) end)
for open, close in pairs({ MERCHANT_SHOW = "MERCHANT_CLOSED", BANKFRAME_OPENED = "BANKFRAME_CLOSED",
        MAIL_SHOW = "MAIL_CLOSED", AUCTION_HOUSE_SHOW = "AUCTION_HOUSE_CLOSED", TRADE_SHOW = "TRADE_CLOSED",
        GUILDBANKFRAME_OPENED = "GUILDBANKFRAME_CLOSED" }) do
    ns.On(open, function() C.at[open] = true end)
    ns.On(close, function() C.at[open] = nil Kick() end)
end
-- switched on in the settings: open what is waiting
function ns.ContainersChanged() C.strikes = {} Kick(0.5) end

---------------------------------------------------------------------------
-- Hunter: tracking by the target's creature type (out of combat only)
-- On a new target (0.3 s later) and after a fight: the matching "Track ..."
-- is switched on through the minimap tracking list. Not while dead,
-- mounted, on a flight, feigning death, stealthed, eating / drinking or
-- casting. Switching starts the global cooldown: it waits for it and checks
-- for up to 4 s that it took. A block by the game switches it off for the
-- session.
---------------------------------------------------------------------------
local TRACK_SPELL = {   -- creature type ID -> tracking spell
    [1] = 1494,    -- Beast
    [2] = 19879,   -- Dragonkin
    [3] = 19878,   -- Demon
    [4] = 19880,   -- Elemental
    [5] = 19882,   -- Giant
    [6] = 19884,   -- Undead
    [7] = 19883,   -- Humanoid
}
local GCD_SPELL = 61304
local H = { token = 0, blocked = false, switching = nil, switched = 0, lastSkip = nil, dungeon = nil }
ns.huntTrackState = H

local isHunter
local function TrackOn()
    if isHunter == nil then isHunter = select(2, UnitClass("player")) == "HUNTER" end
    return isHunter and ns.ready and ns.db.otherAuto and ns.db.otherAuto.hunterTracking and not H.blocked
end

local typeByName
local function TypeOf(unit)
    local name, id = Safe(UnitCreatureType, unit)
    id = Plain(id)
    if id and TRACK_SPELL[id] then return id end
    if not name then return nil end
    if not typeByName then
        typeByName = { Beast = 1, Dragonkin = 2, Demon = 3, Elemental = 4, Giant = 5, Undead = 6, Humanoid = 7 }
        for tid in pairs(TRACK_SPELL) do
            local info = C_CreatureInfo and C_CreatureInfo.GetCreatureTypeInfo and Safe(C_CreatureInfo.GetCreatureTypeInfo, tid)
            local n = type(info) == "table" and Plain(info.name)
            if n then typeByName[n] = tid end
        end
    end
    return typeByName[name]
end

-- the minimap tracking entry of a spell: index, active
local function TrackingEntry(spellID)
    if not (C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.GetTrackingInfo) then return end
    local spellName = C_Spell and C_Spell.GetSpellName and Plain(Safe(C_Spell.GetSpellName, spellID))
    for i = 1, (Safe(C_Minimap.GetNumTrackingTypes) or 0) do
        local info = Safe(C_Minimap.GetTrackingInfo, i)
        if type(info) == "table" then
            local sid, name = Plain(info.spellID), Plain(info.name)
            if sid == spellID or (spellName and name == spellName) then return i, Plain(info.active) == true end
        end
    end
end

local function GCDLeft()
    local info = C_Spell and C_Spell.GetSpellCooldown and Safe(C_Spell.GetSpellCooldown, GCD_SPELL)
    if type(info) ~= "table" then return 0 end
    local start, duration = Plain(info.startTime), Plain(info.duration)
    if not start or not duration or start == 0 then return 0 end
    return math.max(start + duration - GetTime(), 0)
end

local function SkipReason()
    if InFight() then return "combat" end
    if Safe(UnitIsDeadOrGhost, "player") then return "dead" end
    if IsMounted() then return "mounted" end
    if Safe(UnitOnTaxi, "player") then return "flight" end
    if Safe(UnitIsFeignDeath, "player") then return "feign death" end
    if IsStealthed and IsStealthed() then return "stealth" end
    if HasAuraOf(433) or HasAuraOf(430) then return "eating / drinking" end
end

local function Step(token, spellID, untilT)
    if token ~= H.token or not TrackOn() then return end
    local index, active = TrackingEntry(spellID)
    if not index then return end          -- not learned
    if active then
        if H.switching then H.switched = H.switched + 1 end
        H.switching = nil
        return
    end
    local why = SkipReason()
    if why then
        if H.lastSkip ~= why then ns.Debug("Hunter tracking: not switched (%s)", why) end
        H.lastSkip = why
        H.switching = nil
        return
    end
    H.lastSkip = nil
    if GetTime() > untilT then H.switching = nil return end
    if Safe(UnitCastingInfo, "player") or Safe(UnitChannelInfo, "player") then
        C_Timer.After(0.4, function() Step(token, spellID, untilT) end)
        return
    end
    local wait = GCDLeft()
    if wait > 0 then
        C_Timer.After(wait + 0.05, function() Step(token, spellID, untilT) end)
        return
    end
    H.switching = spellID
    pcall(C_Minimap.SetTracking, index, true)
    C_Timer.After(0.4, function() Step(token, spellID, untilT) end)
end

-- Inside instances the game hides the target's creature type from addons:
-- there a tracking per dungeon is switched on instead (on entering, and when
-- the target can't be read). Defaults: the most common NPC type of each
-- dungeon; Automations > Miscellaneous > "Dungeons" changes them
-- (ns.db.otherAuto.dungeonTracking: enabled, map[name] = type ID, 0 = off).
local BEAST, DRAGONKIN, DEMON, ELEMENTAL, GIANT, UNDEAD, HUMANOID = 1, 2, 3, 4, 5, 6, 7
ns.DUNGEON_TRACKING = {   -- in level order
    { "Ragefire Chasm", HUMANOID },
    { "Wailing Caverns", BEAST },
    { "Hall of Thanes", HUMANOID },
    { "The Deadmines", HUMANOID },
    { "Ruins of Lordaeron", UNDEAD },
    { "Shadowfang Keep", HUMANOID },
    { "Blackfathom Deeps", HUMANOID },
    { "The Stockade", HUMANOID },
    { "Excavation Site", BEAST },
    { "Gnomeregan", HUMANOID },
    { "Razorfen Kraul", HUMANOID },
    { "City of Dalaran", UNDEAD },
    { "Scarlet Monastery", HUMANOID },
    { "Razorfen Downs", UNDEAD },
    { "The Drowned City", HUMANOID },
    { "Uldaman", HUMANOID },
    { "Krol'dok Stronghold", HUMANOID },
    { "Zul'Farrak", HUMANOID },
    { "Maraudon", ELEMENTAL },
    { "Alcaz Prison", HUMANOID },
    { "Sunken Temple", HUMANOID },
    { "Blackrock Depths", HUMANOID },
    { "Blackrock Spire", HUMANOID },
    { "Dire Maul", HUMANOID },
    { "Blackmaw Hold", HUMANOID },
    { "Stratholme", UNDEAD },
    { "Scholomance", UNDEAD },
    { "Shaper's Terrace", BEAST },
    { "Zul'Gurub", HUMANOID },
    { "Molten Core", ELEMENTAL },
    { "Onyxia's Lair", DRAGONKIN },
    { "Blackwing Lair", DRAGONKIN },
}
ns.TRACK_TYPES = { BEAST, DRAGONKIN, DEMON, ELEMENTAL, GIANT, UNDEAD, HUMANOID }
ns.TRACK_TYPE_NAMES = { [BEAST] = "Track Beasts", [DRAGONKIN] = "Track Dragonkin", [DEMON] = "Track Demons",
    [ELEMENTAL] = "Track Elementals", [GIANT] = "Track Giants", [UNDEAD] = "Track Undead", [HUMANOID] = "Track Humanoids" }

-- "The Temple of Atal'Hakkar", "Excavation Site: Wetlands", "The Hall of Thanes" -> one key
local ALIASES = { ["temple of atal'hakkar"] = "sunken temple", ["stormwind stockade"] = "stockade",
                  ["deadmines"] = "deadmines", ["shaper's terrace"] = "shaper's terrace" }
function ns.DungeonKey(name)
    if type(name) ~= "string" then return nil end
    local k = name:lower():gsub(":.*$", ""):gsub("^the ", ""):gsub("%s+$", "")
    return ALIASES[k] or k
end
local defaultByKey
local function DefaultFor(key)
    if not defaultByKey then
        defaultByKey = {}
        for _, d in ipairs(ns.DUNGEON_TRACKING) do defaultByKey[ns.DungeonKey(d[1])] = d[2] end
    end
    return defaultByKey[key]
end
function ns.DungeonTrackingDB()
    local o = ns.db.otherAuto
    o.dungeonTracking = o.dungeonTracking or { enabled = true, map = {}, seen = {} }
    local d = o.dungeonTracking
    d.map, d.seen = d.map or {}, d.seen or {}
    return d
end
-- the type ID for this dungeon (nil: none)
function ns.DungeonTrackingFor(name)
    local key = ns.DungeonKey(name)
    if not key then return nil end
    local v = ns.DungeonTrackingDB().map[key]
    if v == nil then v = DefaultFor(key) end
    if v == 0 then return nil end
    return v
end

local function CurrentDungeon()
    local inside, kind = IsInInstance()
    if not inside or (kind ~= "party" and kind ~= "raid") then return nil end
    local name = Plain((GetInstanceInfo()))
    return name
end

local function DungeonPreset(token)
    if not TrackOn() then return end
    local d = ns.DungeonTrackingDB()
    if not d.enabled then return end
    local name = CurrentDungeon()
    if not name then return end
    local key = ns.DungeonKey(name)
    if DefaultFor(key) == nil and d.map[key] == nil then d.seen[key] = name end   -- listed in the settings
    local tid = ns.DungeonTrackingFor(name)
    if not tid then return end
    H.dungeon = name
    Step(token or H.token, TRACK_SPELL[tid], GetTime() + 4)
end

local function CheckTarget()
    H.token = H.token + 1
    if not TrackOn() then return end
    local token = H.token
    C_Timer.After(0.3, function()
        if token ~= H.token or not TrackOn() then return end
        local inDungeon = CurrentDungeon() ~= nil
        local live = Safe(UnitExists, "target") and not Safe(UnitIsDead, "target") and Safe(UnitCanAttack, "player", "target")
        local tid = live and TypeOf("target")
        local spellID = tid and TRACK_SPELL[tid]
        if spellID then
            Step(token, spellID, GetTime() + 4)
        elseif inDungeon then
            -- the game hides the target inside instances: the dungeon's tracking
            DungeonPreset(token)
        end
    end)
end

ns.On("PLAYER_TARGET_CHANGED", CheckTarget)
ns.On("PLAYER_REGEN_ENABLED", CheckTarget)
ns.On("PLAYER_ENTERING_WORLD", function() C_Timer.After(2, CheckTarget) end)
ns.On("ZONE_CHANGED_NEW_AREA", function() C_Timer.After(1, CheckTarget) end)
function ns.DungeonTrackingChanged() CheckTarget() end
-- the game blocks a protected call without an error for pcall: this event says so
local function Blocked(addon)
    if addon ~= "MMT" then return end
    if H.switching then
        H.blocked = true
        H.switching = nil
        ns.Print("The game blocked switching the hunter tracking: off until you reload.")
    end
    if C.last and GetTime() - C.last.at < 1 then
        C.blocked = true
        C.last = nil
        C.refused = C.refused + 1
        ns.Print("The game doesn't let MMT open clams and sacks: auto-open is off until you reload.")
    end
end
ns.On("ADDON_ACTION_BLOCKED", Blocked)
ns.On("ADDON_ACTION_FORBIDDEN", Blocked)
function ns.HunterTrackingChanged() H.blocked = false CheckTarget() end

-- debug report lines
function ns.OtherAutomationsReport(add)
    add(("-- Other automations  open containers=%s blocked=%s tries=%d opened=%d refused=%d strikes=%s waiting=%s  hunter tracking=%s hunter=%s blocked=%s switched=%d skip=%s"):format(
        tostring(ns.db.otherAuto and ns.db.otherAuto.openContainers), tostring(C.blocked), C.tries, C.opened, C.refused,
        (function() local t = {} for id, n in pairs(C.strikes) do t[#t + 1] = id .. "=" .. n end return #t > 0 and table.concat(t, ",") or "-" end)(),
        tostring(C.lastSkip or "-"), tostring(ns.db.otherAuto and ns.db.otherAuto.hunterTracking), tostring(isHunter),
        tostring(H.blocked), H.switched, tostring(H.lastSkip or "-")))
    local d = ns.db.otherAuto and ns.db.otherAuto.dungeonTracking
    local here = CurrentDungeon()
    add(("  dungeon tracking: on=%s here=%s key=%s type=%s last dungeon=%s target type=%s"):format(
        tostring(d == nil or d.enabled), tostring(here), tostring(here and ns.DungeonKey(here)),
        tostring(here and ns.DungeonTrackingFor(here)), tostring(H.dungeon),
        tostring(Safe(UnitExists, "target") and (TypeOf("target") or "hidden") or "no target")))
end
