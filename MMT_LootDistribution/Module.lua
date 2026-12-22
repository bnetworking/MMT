-- MMT module: Loot Distribution.
--
-- 1. Loot method: when a group forms or one of your team characters becomes
--    leader, that character's client sets the chosen loot method and
--    threshold (only the leader is allowed to). It is set once per group /
--    leader change, so a manual change afterwards is respected.
-- 2. Master loot by roles: the master looter's client gives items at or
--    above the threshold to the team member whose roles want them. Several
--    members with that role: the first one in team order who still has more
--    free bag slots than the reserve. Bind on Pickup items are announced in
--    group chat for manual assignment; with "Bind on Pickup on a role's item
--    list" (bopRoles) one that a role lists as an item goes to that role.
-- 3. Quest items (only the master looter can hand them out on Forever): given
--    round robin across the team, to the next member in team order that the
--    game offers as a candidate (= on the quest and able to receive it).
--    The "keep free bag slots" reserve does NOT apply to quest items: one free
--    slot is enough, and with full bags they are still tried (the item may go
--    onto a stack the member already has).
--    Addons can pick the receiver first: MMT.RegisterLootChooser (see below,
--    "Loot choosers"); an item no chooser takes goes by the roles as usual.
-- 4. Items no role or rule wants (not quest items): left for manual
--    assignment, given to the master looter, or given round robin across the
--    team (keeping the reserve), with an optional chat line saying so.
-- 5. Loot rolls (Need/Greed): optionally passed automatically on every
--    character except the group leader (or the FTL leader). Also optional:
--    the game's "Pass on Loot" while in a group, with the same exception.
-- 6. Sparkles (Sparkles.lua): sparkles or a beam of light on the herb, ore
--    vein, skinnable corpse or other object in front of you.
-- 7. Never loot: items ticked "in Loot" on MMT's Exclusion List, and what
--    other addons ask for (MMT.RegisterLootSkip), are left on the corpse (not
--    handed out, not looted).
-- 9. Loot retry (LootRetry.lua): several team members opening one corpse at once -
--    the empty windows close, the corpse is freed sooner and "Loot again: ..." names who
--    still has to loot it.
-- 8. Boss loot reminder (BossLoot.lua, BossLootWindow.lua, QuestLoot.lua): after a
--    dungeon or raid boss dies, the leader is told who of the team still has loot on
--    it (also the daily Tarnished Undermine Real and quest items), with a small
--    window of the team, until everyone has looted it.

local _, mod = ...
local MMT = MMT

local M = MMT.NewModule({
    name = "LootDistribution",
    title = "Loot Distribution",
    description = "Sets the group loot method and gives master loot to team members by their roles.",
    sync = true,   -- /mmt sync <module> and the Sync button share M.db with the team
    defaults = {
        autoMethod   = true,
        outsiderGroup = false,     -- Group Loot while a player outside the team is in the group
        keepRaid     = false,      -- in a raid: keep the chosen method even with outsiders
        method       = "master",   -- freeforall | roundrobin | master
        threshold    = 0,          -- item quality (0 = Poor, 2 = Uncommon)
        looter       = "LEADER",   -- master looter: "LEADER" or a team key
        byRoles      = true,
        bopRoles     = false,      -- Bind on Pickup items a role lists as an item go to that role (else manual)
        reserve      = 2,          -- free bag slots every member keeps
        dejunkFull   = false,      -- Dejunk: destroy the cheapest item at the free-slot limit (Dejunk.lua)
        dejunkMaxQuality = 1,      -- Dejunk: never above this quality (unless an "Always destroy" role lists it)
        dejunkTeam   = true,       -- Dejunk: offer / accept destroying the same item on the team
        dejunkChat   = true,       -- Dejunk: say what was destroyed
        dejunkAlwaysLooted = true, -- Dejunk: items of "Always destroy" roles go right after looting
        dejunkNever  = {},         -- Dejunk: roles whose items are never destroyed
        dejunkAlways = {},         -- Dejunk: roles whose items are always destroyed
        unassigned   = "RR",       -- items no role wants: LEAVE | SELF | RR (round robin)
        rrNotice     = true,       -- chat line when an item without rule goes round robin
        multiRole    = "FILL",     -- several members with the role: FILL (team order) | RR (in turns) | ML (master looter first)
        noRoom       = "RR",       -- no role member has room: LEAVE | RR (next with room) | SELF
        autoPass     = false,      -- pass on loot rolls (Need/Greed) ...
        optOut       = true,       -- "Pass on Loot" (SetOptOutOfLoot) while in a group ...
        passExcept   = "GROUP",    -- ... both except on the GROUP leader or the FTL leader
        optOutOutsider = true,     -- ... but not while a player outside the team is in the group
        questRR      = true,       -- quest items round robin across the team
        questMLLast  = true,       -- ... with the master looter's turn last (else in team order)
        questNobody  = "LOOT",     -- a quest item no member needs any more: LOOT (roles / round robin, like other items) | LEAVE
        questCache   = true,       -- quest needs (refreshed every 2 min) and the stack room of full bags from caches instead of asking per loot window
        worthOn      = false,      -- never-loot items worth at least worthMin are handed out anyway
        worthMin     = 10000,      -- copper (sell price x the slot's count)
        worthStack   = false,      -- stackable items: a full stack's price instead
        skipTip      = true,       -- item tooltips say when the team never loots the item
        report       = true,
        -- sparkles on the node / corpse / object in front of you (Sparkles.lua)
        sparkles       = false,        -- off by default
        sparkleSync    = "LEADER",     -- LEADER: only the team's leader sparkles | TEAM: all, synced | MANUAL: all, interact key left to you
        sparkleStyle   = "SPARKLES",   -- SPARKLES | BEAM
        sparkleHerbs   = true,
        sparkleOre     = true,
        sparkleCorpses = true,         -- corpses to skin (or gather with Herbalism / Mining)
        sparkleObjects = false,        -- any other object the interact key picks ...
        sparkleKinds   = { quest = true, mailbox = true, chest = true, fishing = true, loot = true, other = true },  -- ... by kind
        sparkleColors  = true,         -- colour by skill; else sparkleColor
        sparkleColor   = { r = 1, g = 0.84, b = 0.36 },
        sparkleSize    = 100,          -- percent
        sparkleHeight  = 0,            -- pixels up (+) or down (-)
        sparkleHideIcon = true,        -- the game's interact icon see-through (not with a controller)
        -- boss loot reminder (BossLoot.lua)
        bossLoot  = true,
        blMobs    = true,              -- also quest items on ordinary mobs (QuestLoot.lua)
        blFirst   = 15,                -- first reminder this many seconds after the kill
        blRepeat  = 30,                -- then again every ... s (0 = once)
        blShow    = "LEADER",          -- show the reminders: LEADER (FTL leader) | ALL | OFF
        blWindow  = true,              -- the loot window (BossLootWindow.lua)
        blRaid    = true,              -- raid warning text
        blSound   = true,              -- raid warning sound
        -- loot retry (LootRetry.lua)
        lrOn      = true,              -- a failed loot try (corpse busy): close the empty window, tell the team
        lrYield   = true,              -- a team member waits for my corpse: take my quest items, close my window (not on the FTL leader)
        lrCue     = true,              -- "Loot again: ..." where the boss loot reminders show
        lrCueBoss = false,             -- ... only for tries on a boss's corpse (not trash)
    },
})
-- per character, not shared by the settings sync: today's Reals, the learned quest drops
M.syncExclude = { "blDaily", "qlLearn" }
M.positions = { "blWinPos" }
mod.M = M

local BOP = (Enum and Enum.ItemBind and Enum.ItemBind.OnAcquire) or 1
local RECIPE = (Enum and Enum.ItemClass and Enum.ItemClass.Recipe) or 9
local QUEST_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Questitem) or 12

-- quest item: the loot window says so, the item's class is "Quest", or it is
-- an item objective of a quest in your log or a teammate's (quest cache): the
-- loot window flag is missing for some quest items, and some objectives (e.g.
-- "Jungle Remedy") are ordinary items
local function IsQuestLoot(slot, link)
    if select(7, GetLootSlotInfo(slot)) then return true end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if link and instant then
        local ok, _, _, _, _, _, classID = pcall(instant, link)
        if ok and classID == QUEST_CLASS then return true end
    end
    local name = link and link:match("%[(.-)%]")
    return name and mod.IsObjectiveItem and mod.IsObjectiveItem(name) or false
end
local ITEM_SLOT = (Enum and Enum.LootSlotType and Enum.LootSlotType.Item) or 1
mod.ITEM_SLOT = ITEM_SLOT   -- (debug report)
-- an item slot: the game says so, or the slot holds an item link (a client patch changed
-- the slot type numbers once, and every item was silently left in the window)
local function SlotType(slot, link)
    if type(link) == "string" and link:find("|Hitem:", 1, true) then return ITEM_SLOT end
    return GetLootSlotType and GetLootSlotType(slot) or ITEM_SLOT
end

---------------------------------------------------------------------------
-- Loot method API (classic globals or C_PartyInfo, whichever exists)
---------------------------------------------------------------------------
local NAMES = { [0] = "freeforall", [1] = "roundrobin", [2] = "master", [3] = "group", [4] = "needbeforegreed", [5] = "personal" }
local ENUM_KEYS = { freeforall = "Freeforall", roundrobin = "Roundrobin", master = "Masterlooter",
    group = "Group", needbeforegreed = "Needbeforegreed" }
local NUMBERS = { freeforall = 0, roundrobin = 1, master = 2, group = 3, needbeforegreed = 4 }

mod.METHOD_TEXT = { freeforall = "Free for All", roundrobin = "Round Robin", master = "Master Looter",
    group = "Group Loot", needbeforegreed = "Need before Greed", personal = "Personal" }

-- returns method name, master looter party index (0 = you), raid index
function mod.GetMethod()
    local fn = GetLootMethod or (C_PartyInfo and C_PartyInfo.GetLootMethod)
    if not fn then return nil end
    local ok, m, partyIndex, raidIndex = pcall(fn)
    if not ok then return nil end
    if type(m) == "number" then
        for name, key in pairs(ENUM_KEYS) do
            if Enum and Enum.LootMethod and Enum.LootMethod[key] == m then m = name break end
        end
        if type(m) == "number" then m = NAMES[m] end
    end
    return m, partyIndex, raidIndex
end

local function SetMethod(method, masterName)
    if SetLootMethod then return pcall(SetLootMethod, method, masterName) end
    if C_PartyInfo and C_PartyInfo.SetLootMethod then
        local value = (Enum and Enum.LootMethod and Enum.LootMethod[ENUM_KEYS[method]]) or NUMBERS[method]
        return pcall(C_PartyInfo.SetLootMethod, value, masterName)
    end
    return false, "no SetLootMethod API"
end

function mod.GetThreshold()
    local fn = GetLootThreshold or (C_PartyInfo and C_PartyInfo.GetLootThreshold)
    return fn and select(2, pcall(fn)) or nil
end

local function SetThreshold(q)
    local fn = SetLootThreshold or (C_PartyInfo and C_PartyInfo.SetLootThreshold)
    if fn then return pcall(fn, q) end
    return false, "no SetLootThreshold API"
end

function mod.IsMasterLooter()
    if IsMasterLooter then
        local ok, r = pcall(IsMasterLooter)
        if ok then return r and true or false end
    end
    local m, partyIndex, raidIndex = mod.GetMethod()
    if m ~= "master" then return false end
    if partyIndex == 0 then return true end
    if raidIndex and raidIndex > 0 then return UnitIsUnit("raid" .. raidIndex, "player") end
    return false
end

local function IsLeader()
    return IsInGroup() and UnitIsGroupLeader("player")
end

---------------------------------------------------------------------------
-- 1. Set the loot method
---------------------------------------------------------------------------
-- Names the game may take for a group member, best first. Characters here have
-- a first and a last name, and two of them can share the first name ("Bob
-- Crasher", "Bob Builder"): the bare first name ("Bob", what UnitName gives) is
-- then taken by the game as the first "Bob" it finds. So the full name comes
-- first, then the unit ("player" / "party2"), then the group frame spelling;
-- ApplyLootSettings checks who became master looter and tries the next one.
local function GroupNames(key)
    local list, seen = {}, {}
    local function Add(n) if n and n ~= "" and not seen[n] and not MMT.IsSecret(n) then seen[n] = true list[#list + 1] = n end end
    local unit = MMT.IsSelf(key) and "player" or MMT.UnitForMember(key)
    if not unit then return list, nil end
    Add(MMT.RealName(key))
    Add(unit)
    Add(GetUnitName(unit, true))
    return list, unit
end

-- the master looter: names to try (see GroupNames), its team key and unit
function mod.MasterLooterName()
    local key = M.db.looter
    if key ~= "LEADER" and MMT.db.team[key] then
        local names, unit = GroupNames(key)
        if names[1] then return names[1], key, names, unit end
    end
    local me = MMT.PlayerFull()
    local names = GroupNames(me)
    return names[1] or (UnitName("player")), me, names, "player"
end

-- is unit the master looter the game has now?
local function LooterIs(unit)
    local m, partyIndex, raidIndex = mod.GetMethod()
    if m ~= "master" or not unit then return false end
    if raidIndex and raidIndex > 0 then return UnitIsUnit("raid" .. raidIndex, unit) end
    if partyIndex == 0 then return UnitIsUnit(unit, "player") end
    return partyIndex and partyIndex > 0 and UnitIsUnit("party" .. partyIndex, unit) or false
end

-- set master loot to the first name the game gives to the right character
local function SetMaster(names, unit, i)
    i = i or 1
    local name = names[i]
    if not name then
        M:Debug("master looter: none of %s became master looter", table.concat(names, " / "))
        return
    end
    local ok, err = SetMethod("master", name)
    M:Debug("SetLootMethod(master, %s) -> %s %s", tostring(name), tostring(ok), tostring(err or ""))
    if not names[i + 1] then return end
    C_Timer.After(1.5, function()
        if not IsLeader() or LooterIs(unit) or mod.WantedMethod() ~= "master" then return end
        M:Debug("master looter: %s went to someone else, trying %s", tostring(name), tostring(names[i + 1]))
        SetMaster(names, unit, i + 1)
    end)
end

-- a player in the group who isn't in the team list
function mod.HasOutsider()
    if not IsInGroup() then return false end
    local units = {}
    if IsInRaid() then
        for i = 1, (GetNumGroupMembers() or 0) do units[#units + 1] = "raid" .. i end
    else
        for i = 1, (GetNumSubgroupMembers() or 0) do units[#units + 1] = "party" .. i end
    end
    for _, unit in ipairs(units) do
        if UnitExists(unit) and not UnitIsUnit(unit, "player") then
            local name = MMT.NameFromGUID(MMT.Safe(UnitGUID, unit), MMT.Safe(UnitName, unit))
            if name and name ~= "?" and not MMT.Resolve(name) then return true, name end
        end
    end
    return false
end

-- the method to use now: Group Loot with an outsider (option; not in a raid with
-- "Keep loot settings in raid"), else the chosen one
function mod.WantedMethod()
    if M.db.outsiderGroup and not (M.db.keepRaid and IsInRaid()) and mod.HasOutsider() then return "group" end
    return M.db.method
end

-- the threshold to use now: Uncommon while an outsider makes it Group Loot, else the chosen one
mod.OUTSIDER_THRESHOLD = 2
function mod.WantedThreshold(method)
    if (method or mod.WantedMethod()) == "group" and M.db.method ~= "group" then return mod.OUTSIDER_THRESHOLD end
    return M.db.threshold
end

-- force: apply even if this group/leader situation was handled already
function mod.ApplyLootSettings(force)
    if not (M.enabled and M.db.autoMethod) then return false, "off" end
    if not IsLeader() then return false, "You need to be the group leader." end
    if InCombatLockdown() then return false, "Not in combat." end
    local method = mod.WantedMethod()
    local cfg = setmetatable({ method = method, threshold = mod.WantedThreshold(method) }, { __index = M.db })
    local current, partyIndex = mod.GetMethod()
    local masterName, masterKey, masterNames, masterUnit = nil, nil, nil, nil
    if cfg.method == "master" then masterName, masterKey, masterNames, masterUnit = mod.MasterLooterName() end
    local changed = false
    -- the right character, not only "me or not me": two can share a first name
    local wrongLooter = cfg.method == "master" and current == "master" and not LooterIs(masterUnit)
    if force or current ~= cfg.method or wrongLooter then
        if cfg.method == "master" and masterNames and masterNames[1] then
            SetMaster(masterNames, masterUnit)
        else
            local ok, err = SetMethod(cfg.method, masterName)
            M:Debug("SetLootMethod(%s, %s) -> %s %s", cfg.method, tostring(masterName), tostring(ok), tostring(err or ""))
        end
        changed = true
    end
    if cfg.method ~= "freeforall" and (force or mod.GetThreshold() ~= cfg.threshold) then
        -- the game needs a moment after a method change before the threshold sticks
        local want = cfg.threshold
        C_Timer.After(changed and 0.8 or 0, function()
            local ok, err = SetThreshold(want)
            M:Debug("SetLootThreshold(%s) -> %s %s", tostring(want), tostring(ok), tostring(err or ""))
            -- check that the game kept it; set it once more if not
            C_Timer.After(2, function()
                local now = mod.GetThreshold()
                if now ~= nil and now ~= want and IsLeader() then
                    local ok2, err2 = SetThreshold(want)
                    M:Debug("threshold is %s, not %s: set again -> %s %s", tostring(now), tostring(want), tostring(ok2), tostring(err2 or ""))
                end
            end)
        end)
        changed = true
    end
    return true, changed
end

-- once per group / leader situation. The roster settles a moment after a player joins or
-- leaves (a leaving player can still be listed when the event fires), so the method is
-- decided after a short wait, and checked once more a little later.
local handledFor, pending
local function Evaluate()
    pending = nil
    if not (M.enabled and M.db.autoMethod) then return end
    if not IsInGroup() or not IsLeader() then handledFor = nil return end
    local method = mod.WantedMethod()
    local outsider, who = mod.HasOutsider()
    M:Debug("group check: outsider=%s%s wanted=%s from %s, game has %s from %s, handled=%s",
        tostring(outsider), who and (" (" .. MMT.Repr(who) .. ")") or "", tostring(method),
        tostring(mod.WantedThreshold(method)), tostring((mod.GetMethod())), tostring(mod.GetThreshold()), tostring(handledFor))
    -- an outsider joining or leaving changes the method, and so does converting
    -- between party and raid (the game resets the loot settings then): apply again
    local situation = method .. (IsInRaid() and ":raid" or ":party")
    if handledFor and handledFor == situation then return end
    local ok, changed = mod.ApplyLootSettings(false)
    if not ok then M:Debug("group check: not applied (%s)", tostring(changed)) return end   -- e.g. in combat: tried again later
    handledFor = situation
    if changed and M.db.report then
        MMT.Print("Loot set to %s%s%s.", mod.METHOD_TEXT[method] or method,
            method ~= "freeforall" and (" from " .. MMT.QualityName(mod.WantedThreshold(method))) or "",
            (method ~= M.db.method) and " (a player outside the team is in the group)" or "")
    end
end
local function CheckGroup()
    if not (M.enabled and M.db.autoMethod) then return end
    if not IsInGroup() then handledFor = nil return end
    if not IsLeader() then handledFor = nil return end
    if pending then return end
    pending = true
    C_Timer.After(1, Evaluate)
    C_Timer.After(4, function() if not pending then Evaluate() end end)
end
mod.CheckGroup = CheckGroup
-- leaving combat: a change the fight held back is made now
M:On("PLAYER_REGEN_ENABLED", function() if IsInGroup() then CheckGroup() end end)

M:On("GROUP_ROSTER_UPDATE", CheckGroup)
M:On("PARTY_LEADER_CHANGED", function() handledFor = nil CheckGroup() end)
M:On("GROUP_JOINED", function() handledFor = nil CheckGroup() end)

---------------------------------------------------------------------------
-- 2. Master loot by roles
---------------------------------------------------------------------------
-- free bag slots: live for you, from the team heartbeat for the others,
-- minus what was given to them since their last update
local given = {}  -- [key] = { count, time }

-- a member the loot questions can reach: heard from lately (MMT.IsOnline), or
-- connected in our group. A late heartbeat must not make a member in the group
-- look offline: its stack room and quest needs would never be asked for, and a
-- full-bagged member with room on a stack would be skipped.
local function Reachable(key)
    if MMT.IsOnline(key) then return true end
    local unit = MMT.UnitForMember and MMT.UnitForMember(key)
    return unit ~= nil and MMT.Safe(UnitIsConnected, unit) == true
end

local function FreeSlots(key)
    if MMT.IsSelf(key) then return (MMT.UpdateOwnStatus().free) end
    local s = MMT.status[key]
    if not s or not s.free then return nil end
    local g = given[key]
    if g and g.time > s.last then return s.free - g.count end
    given[key] = nil
    return s.free
end

local NoteStackGiven   -- (stack room cache, below)
local function NoteGiven(key, link)
    if NoteStackGiven then NoteStackGiven(key, link) end
    local g = given[key]
    if not g or (MMT.status[key] and MMT.status[key].last > g.time) then g = { count = 0 } end
    g.count, g.time = g.count + 1, GetTime()
    given[key] = g
end

-- does the game offer this slot for master loot at all? Not for gathering (mining,
-- herbs, skinning), containers or anything else that is only yours: those loot normally
local function MasterLootSlot(slot)
    for i = 1, 40 do
        if GetMasterLootCandidate(slot, i) then return true end
    end
    return false
end
mod.MasterLootSlot = MasterLootSlot

-- classes an item is limited to ("Classes: Mage" on its tooltip, e.g. Forever's mage
-- scrolls): { [CLASS] = true }, or false for any class. The game refuses to give such an
-- item to anyone else ("can't grant"), which blocked that member and left the item for
-- the next loot window - one wrong member per opening.
local classesOf = {}   -- [itemID] = table | false
local CLASS_LINE = ITEM_CLASSES_ALLOWED and ("^" .. ITEM_CLASSES_ALLOWED:gsub("%%s", "(.+)") .. "$")
local function ItemClasses(link)
    local id = link and tonumber(link:match("item:(%d+)"))
    if not id or not CLASS_LINE then return false end
    if classesOf[id] ~= nil then return classesOf[id] end
    if not (C_TooltipInfo and C_TooltipInfo.GetHyperlink) then return false end
    local ok, data = pcall(C_TooltipInfo.GetHyperlink, link)
    if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return false end   -- not cached: next time
    local found = false
    for _, line in ipairs(data.lines) do
        local text = line.leftText
        local list = type(text) == "string" and not (MMT.IsSecret and MMT.IsSecret(text)) and text:match(CLASS_LINE)
        if list then
            found = {}
            for token, localized in pairs(LOCALIZED_CLASS_NAMES_MALE or {}) do
                if list:find(localized, 1, true) then found[token] = true end
            end
            for token, localized in pairs(LOCALIZED_CLASS_NAMES_FEMALE or {}) do
                if list:find(localized, 1, true) then found[token] = true end
            end
            if not next(found) then found = false end
            break
        end
    end
    -- "no class line" only counts once the item is loaded (a tooltip read before that has
    -- no lines yet, and a cached false let every class have it for the whole session)
    local loaded = not (C_Item and C_Item.IsItemDataCachedByID) or C_Item.IsItemDataCachedByID(id)
    if found or loaded then classesOf[id] = found
    elseif C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    M:Debug("classes of %s: %s%s", link, found and table.concat((function() local t = {} for c in pairs(found) do t[#t + 1] = c end return t end)(), ",") or "any",
        (found or loaded) and "" or " (item not loaded yet)")
    return found
end

-- can this team member take an item limited to classes? (unknown class: yes, the game decides)
local function ClassMayHave(key, link)
    local classes = ItemClasses(link)
    if not classes then return true end
    local m = MMT.db and MMT.db.team and MMT.db.team[key]
    local class = m and m.class
    if not class then return true end
    return classes[class] and true or false
end
mod.ClassMayHave = ClassMayHave

-- is anyone in the loot window of a class the item allows? (no class limit: yes)
local function AnyCandidateMayHave(slot, link)
    if not ItemClasses(link) then return true end
    for i = 1, 40 do
        local name = GetMasterLootCandidate(slot, i)
        local key = name and MMT.Resolve(name)
        if key and ClassMayHave(key, link) then return true end
    end
    return false
end

-- loot window candidate index for a team member; nil also for a member whose class the
-- item doesn't allow (so roles, round robin and quest items all pass them by) - but
-- only while someone of an allowed class is there: with nobody of those classes in the
-- group the item goes by the other rules (round robin, roles) like any other
local function CandidateIndex(slot, key)
    local link = GetLootSlotLink and GetLootSlotLink(slot)
    if link and not ClassMayHave(key, link) and AnyCandidateMayHave(slot, link) then return nil end
    for i = 1, 40 do
        local name = GetMasterLootCandidate(slot, i)
        if name and MMT.Resolve(name) == key then return i end
    end
    return nil
end

-- only the members the game offers for this slot: in the group, online and in
-- range. Everybody else (offline, a bank character that never logs in, too far
-- away) is left out of roles, quest items and round robin alike.
local function HereOnly(slot, keys)
    local out = {}
    for _, key in ipairs(keys) do
        if CandidateIndex(slot, key) then out[#out + 1] = key end
    end
    return out
end

local announced = {}
local function AnnounceBoP(link)
    local now = GetTime()
    if announced[link] and now - announced[link] < 60 then return end
    announced[link] = now
    local channel = IsInRaid() and "RAID" or "PARTY"
    local msg = ("MMT: %s is BOP. Master Looter > please assign"):format(link)
    M:Debug("BOP %s: left for the master looter to assign by hand", link)
    local ok, err = pcall(SendChatMessage, msg, channel)
    if not ok then MMT.Print(msg) M:Debug("SendChatMessage failed: %s", tostring(err)) end
end

-- free slots, minus what is already planned for you in this loot window
local function Free(key, planned)
    local free = FreeSlots(key)
    if free and MMT.IsSelf(key) then free = free - (planned[key] or 0) end
    return free
end

-- the plan for one item: returns key, candidateIndex, reason
-- planned[key]: items already planned for that member in this loot window
local NextRoundRobin
---------------------------------------------------------------------------
-- Room on a stack: a full bag can still take a stackable item that fits onto
-- a stack the character carries (that needs no free slot). The master
-- looter asks the team (RMQ:<id>:<itemID>x<qty>;...) and every client
-- answers per item (RMA:<id>:<1|0...>); its own bags it checks itself.
---------------------------------------------------------------------------
local stackRoom = {}   -- [teamKey] = { [itemID] = true } for the open loot window

local function MaxStack(id)
    local stack = select(8, MMT.ItemInfo(id))
    return stack or 1
end

-- can this character put qty of the item onto its stacks?
function mod.OwnStackRoom(id, qty)
    local max = MaxStack(id)
    if max <= 1 then return false end
    local room = 0
    for bag = 0, MMT.BAGS do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID == id and (info.stackCount or 1) < max then
                room = room + max - (info.stackCount or 1)
            end
        end
    end
    return room >= (qty or 1)
end

local function CanStack(key, link)
    local id = tonumber(tostring(link):match("item:(%d+)"))
    if not id then return false end
    if MMT.IsSelf(key) then return mod.OwnStackRoom(id, stackRoom.qty and stackRoom.qty[id] or 1) end
    return stackRoom[key] and stackRoom[key][id] or false
end

-- room for the item: more free slots than the reserve, or a stack to add to
local function HasRoom(key, link, planned, reserve)
    local free = Free(key, planned)
    if free and free > reserve then return true, free end
    return CanStack(key, link), free
end

-- answer the master looter
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local ask, list = text:match("^RMQ:(%d+):(.+)$")
    if not ask then return end
    local bits = {}
    for id, qty in list:gmatch("(%d+)x(%d+)") do
        bits[#bits + 1] = mod.OwnStackRoom(tonumber(id), tonumber(qty)) and "1" or "0"
    end
    MMT.SendAddon(("RMA:%s:%s"):format(ask, table.concat(bits)), "WHISPER", sender, "ALERT")
end)

local roomAsks = {}
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local ask, bits = text:match("^RMA:(%d+):([01]*)$")
    local a = ask and roomAsks[ask]
    if not a then return end
    stackRoom[key] = {}
    for i, item in ipairs(a.items) do
        if bits:sub(i, i) == "1" then stackRoom[key][item.id] = true end
    end
    M:Debug("stack room from %s: %s", MMT.Repr(key), bits)
    for _, k in ipairs(a.waitFor) do if not stackRoom[k] then return end end
    a.finish()
end)

---------------------------------------------------------------------------
-- Stack room cache (same option as the quest item cache): after
-- the master looter's first stack room question (RMQ), a member whose bags are
-- full (free slots <= reserve + 2) sends what its stacks can still take
-- (RMS:<itemID>x<spare>;...) by itself whenever its bags change, for 10
-- minutes; with room again it sends "RMS:" once. A loot window then uses that
-- instead of asking (while the members still push: until 30 s before the 10
-- minutes after the last question run out), and only asks members without one.
---------------------------------------------------------------------------
local STACK_PUSH_FOR = 600
local lastStackAsk, windowStart = -1e9, -1e9   -- last question; start of the members' unbroken push time
local scache = {}   -- [key] = { t, spare = { [itemID] = count } }
local stackStats = { asked = 0, snapshots = 0, hits = 0 }

local function StackCacheOn() return M.enabled and M.db.questCache and IsInGroup() end

-- this client's stacks that can take more: "2592x18;4306x3" ("" with room in the bags)
local function OwnStackSnapshot()
    local free = MMT.UpdateOwnStatus().free
    if free and free > (M.db.reserve or 0) + 2 then return "" end
    local spare = {}
    for bag = 0, MMT.BAGS do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id then
                local max = MaxStack(id)
                if max > 1 and (info.stackCount or 1) < max then
                    spare[id] = (spare[id] or 0) + max - (info.stackCount or 1)
                end
            end
        end
    end
    local ids = {}
    for id in pairs(spare) do ids[#ids + 1] = id end
    table.sort(ids)
    local parts = {}
    for _, id in ipairs(ids) do parts[#parts + 1] = id .. "x" .. spare[id] end
    return table.concat(parts, ";")
end

-- every client: push changes to whoever asked about stack room (the master looter)
local stackAsker, stackAskedAt, stackPushed = nil, -1e9, nil
local function PushStacks(force)
    if not stackAsker or GetTime() - stackAskedAt > STACK_PUSH_FOR then return end
    local snap = OwnStackSnapshot()
    if not force and snap == stackPushed then return end
    stackPushed = snap
    MMT.SendLong("RMS:" .. snap, MMT.WhisperTarget(stackAsker), "NORMAL")
end
local stackSoon = false
M:On("BAG_UPDATE_DELAYED", function()
    if stackSoon or not stackAsker then return end
    stackSoon = true
    C_Timer.After(1, function() stackSoon = false PushStacks() end)
end)
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if text:match("^RMQ:") then
        if not M.db.questCache then return end
        stackAsker, stackAskedAt = key, GetTime()
        PushStacks(true)   -- asked: the cache had no fresh entry, so refresh it
        return
    end
    local snap = text:match("^RMS:(.*)$")
    if not snap then return end
    local spare = {}
    for id, n in snap:gmatch("(%d+)x(%d+)") do spare[tonumber(id)] = tonumber(n) end
    scache[key] = { t = GetTime(), spare = spare, empty = snap == "" }
    stackStats.snapshots = stackStats.snapshots + 1
    M:Debug("stack cache: %s %s", MMT.Repr(key), snap == "" and "has room in the bags" or ("stacks " .. snap))
end)

-- a stackable item given to a member uses up its cached stack room
NoteStackGiven = function(key, link)
    local e = scache[key]
    local id = e and link and tonumber(tostring(link):match("item:(%d+)"))
    if id and e.spare[id] then
        e.spare[id] = e.spare[id] - 1
        if e.spare[id] <= 0 then e.spare[id] = nil end
    end
end

-- the cached answer for a member, or nil (no fresh entry)
local function CachedStackRoom(key, items)
    local e = scache[key]
    if not (StackCacheOn() and e and e.t >= windowStart and GetTime() - lastStackAsk < STACK_PUSH_FOR - 30) then return nil end
    local room = {}
    for _, item in ipairs(items) do
        if (e.spare[item.id] or 0) >= (item.qty or 1) then room[item.id] = true end
    end
    return room
end

function mod.StackCacheReport(add)
    local parts = {}
    for key, e in pairs(scache) do
        local n = 0
        for _ in pairs(e.spare) do n = n + 1 end
        parts[#parts + 1] = ("%s %s %ds ago"):format(MMT.Repr(key), e.empty and "room" or (n .. " stack(s)"), math.floor(GetTime() - e.t))
    end
    add(("stack cache: on=%s asked=%d snapshots=%d used=%d  %s"):format(tostring(M.db.questCache),
        stackStats.asked, stackStats.snapshots, stackStats.hits, #parts > 0 and table.concat(parts, ", ") or "(empty)"))
end

-- asks the team about stackable items when someone is short of free slots
local function AskStackRoom(items, done)
    wipe(stackRoom)
    stackRoom.qty = {}
    for _, item in ipairs(items) do stackRoom.qty[item.id] = item.qty end
    local waitFor, fromCache = {}, 0
    for _, key in ipairs(MMT.SortedMembers()) do
        if not MMT.IsSelf(key) and Reachable(key) then
            local free = FreeSlots(key)
            if free == nil or free <= M.db.reserve then
                local cached = #items > 0 and CachedStackRoom(key, items)
                if cached then
                    stackRoom[key] = cached
                    fromCache = fromCache + 1
                else
                    waitFor[#waitFor + 1] = key
                end
            end
        end
    end
    if fromCache > 0 then
        stackStats.hits = stackStats.hits + 1
        M:Debug("stack cache: used for %d member(s), asking %d", fromCache, #waitFor)
    end
    if #items == 0 or #waitFor == 0 then done() return end
    stackStats.asked = stackStats.asked + 1
    -- the members push for 10 minutes after this; entries from before it are kept
    -- only while the old push window is still open
    if GetTime() - lastStackAsk >= STACK_PUSH_FOR - 30 then windowStart = GetTime() end
    lastStackAsk = GetTime()
    local ask = tostring(math.random(100000, 999999))
    local finished = false
    roomAsks[ask] = { items = items, waitFor = waitFor, finish = function()
        if finished then return end
        finished = true
        roomAsks[ask] = nil
        done()
    end }
    local parts = {}
    for _, item in ipairs(items) do parts[#parts + 1] = item.id .. "x" .. item.qty end
    MMT.SendToTeam(("RMQ:%s:%s"):format(ask, table.concat(parts, ";")), true, "ALERT")
    C_Timer.After(0.8, function() if roomAsks[ask] then roomAsks[ask].finish() end end)
end
mod.AskStackRoom, mod.CanStack = AskStackRoom, function(key, link) return CanStack(key, link) end   -- (tests)

-- bopOnly: a Bind on Pickup item - only members whose role lists this very
-- item (not a quality, item group or class rule), and nobody else if they can't
local IsBlocked   -- (defined with the refusal memory below)
local function Choose(slot, link, planned, isQuest, bopOnly)
    local cfg = M.db
    -- quest items only need one free slot, whatever the reserve
    local reserve = isQuest and 0 or cfg.reserve
    local all, roles = MMT.MembersForItem(link)
    if bopOnly then
        local listed = {}
        for _, key in ipairs(all) do
            local _, how = MMT.RoleWantsItem(roles[key], link)
            if how == 4 then listed[#listed + 1] = key end   -- 4 = an item rule (Team.lua SPECIFIC)
        end
        all = listed
    end
    -- role members who aren't here (offline, out of range) don't count: with none
    -- of them here, the item is treated like one no role wants
    local keys = HereOnly(slot, all)
    if #keys < #all then
        M:Debug("%s: role members not here left out (%d of %d here)", link, #keys, #all)
    end
    -- "give by roles" off: items a role wants stay for manual assignment
    if not cfg.byRoles and #keys > 0 then return nil, nil, "roles off" end
    -- several members want it: in team order (fill up), in turns from the
    -- one after the last receiver of this group (round robin), or the master
    -- looter first when it is one of them
    local order = keys
    local group = table.concat(keys, "|")
    if cfg.multiRole == "RR" and #keys > 1 then
        M.store.roleRR = M.store.roleRR or {}
        local last, start = M.store.roleRR[group], 1
        for i, key in ipairs(keys) do if key == last then start = i + 1 end end
        order = {}
        for n = 0, #keys - 1 do order[#order + 1] = keys[(start - 1 + n) % #keys + 1] end
    elseif cfg.multiRole == "ML" and #keys > 1 then
        -- prioritize the master looter (the one handing out: this character),
        -- then the others in team order (also when its bags are full)
        order = {}
        for _, key in ipairs(keys) do if MMT.IsSelf(key) then order[#order + 1] = key end end
        for _, key in ipairs(keys) do if not MMT.IsSelf(key) then order[#order + 1] = key end end
    end
    for _, key in ipairs(order) do
        local index = CandidateIndex(slot, key)
        local room, free = HasRoom(key, link, planned, reserve)
        -- the game refused this item to them a moment ago (e.g. a unique item they already
        -- carry): the next role member, else like a role whose members have no room
        local isBlocked = IsBlocked(link, key)
        if index and room and not isBlocked then
            if cfg.multiRole == "RR" and #keys > 1 then M.store.roleRR[group] = key end
            return key, index, roles[key]
        end
        M:Debug("skip %s for %s: candidate=%s free=%s reserve=%d%s", MMT.Repr(key), link,
            tostring(index), tostring(free), reserve, isBlocked and " - the game refused it to them" or "")
    end
    if bopOnly then return nil, nil, (#keys == 0) and "no role lists it" or "no space" end
    if #keys == 0 and cfg.unassigned == "SELF" then
        local me = MMT.PlayerFull()
        local index = CandidateIndex(slot, me)
        if index and HasRoom(me, link, planned, reserve) then return me, index, nil end
    end
    if #keys == 0 and cfg.unassigned == "RR" and not isQuest then
        local key, index = NextRoundRobin(slot, link, planned)
        if key then return key, index, "round robin", true end
        return nil, nil, "no rule, nobody with room"
    end
    -- a role wants it but none of its members has room
    if #keys > 0 and not isQuest then
        if cfg.noRoom == "RR" then
            local key, index = NextRoundRobin(slot, link, planned)
            if key then return key, index, "role members full, round robin" end
        elseif cfg.noRoom == "SELF" then
            local me = MMT.PlayerFull()
            local index = CandidateIndex(slot, me)
            if index and HasRoom(me, link, planned, reserve) then return me, index, "role members full" end
        end
    end
    return nil, nil, (#keys == 0) and "no role" or "no space"
end

---------------------------------------------------------------------------
-- Quest items: who still needs them
--
-- When a corpse holds quest items, the master looter asks the team
-- (QNQ:<id>:<name;name>) and every client checks its own quest log and
-- answers (QNA:<id>:<codes>), one code per item name:
--   Y = an objective for it is not finished yet
--   N = the objective is already complete (skip this character)
--   U = no objective for it (e.g. an item that starts a quest)
-- Members who don't answer within a moment count as U.
---------------------------------------------------------------------------
local function ItemName(link) return link and link:match("%[(.-)%]") end

-- item objectives of your quest log: { text, done }
local function ItemObjectives()
    local list = {}
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetQuestObjectives then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID then
                for _, o in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
                    if o.type == "item" then list[#list + 1] = { text = o.text or "", done = o.finished } end
                end
            end
        end
    elseif GetNumQuestLogEntries then
        for i = 1, GetNumQuestLogEntries() do
            local _, _, _, isHeader = GetQuestLogTitle(i)
            if not isHeader then
                for j = 1, (GetNumQuestLeaderBoards(i) or 0) do
                    local text, kind, done = GetQuestLogLeaderBoard(j, i)
                    if kind == "item" then list[#list + 1] = { text = text or "", done = done } end
                end
            end
        end
    end
    return list
end

function mod.NeedCode(name)
    if not name then return "U" end
    local lower, code = name:lower(), "U"
    for _, o in ipairs(ItemObjectives()) do
        if o.text:lower():find(lower, 1, true) then
            if not o.done then return "Y" end
            code = "N"
        end
    end
    return code
end

-- answer the master looter
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local id, names = text:match("^QNQ:(%d+):(.+)$")
    if not id then return end
    local codes = {}
    for name in names:gmatch("[^;]+") do codes[#codes + 1] = mod.NeedCode(name) end
    MMT.SendAddon(("QNA:%s:%s"):format(id, table.concat(codes)), "WHISPER", sender, "ALERT")
    M:Debug("quest need asked by %s: %s -> %s", MMT.Repr(sender), names, table.concat(codes))
end)

local asks = {}  -- [id] = { names = {...}, answers = {[key] = "YNU"}, done = fn }
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local id, codes = text:match("^QNA:(%d+):(%a*)$")
    local ask = id and asks[id]
    if not ask then return end
    ask.answers[key] = codes
    M:Debug("quest need from %s: %s", MMT.Repr(key), codes)
    for _, k in ipairs(ask.waitFor) do if not ask.answers[k] then return end end
    ask.finish()
end)

-- asks the online team about these item names; calls done(needOf) with
-- needOf(key, name) -> "Y" | "N" | "U"
local function AskQuestNeed(names, done)
    local id = tostring(math.random(100000, 999999))
    local waitFor = {}
    for _, key in ipairs(MMT.SortedMembers()) do
        if not MMT.IsSelf(key) and Reachable(key) then waitFor[#waitFor + 1] = key end
    end
    local index = {}
    for i, n in ipairs(names) do index[n] = i end
    local function needOf(key, name)
        if MMT.IsSelf(key) then return mod.NeedCode(name) end
        local codes = asks[id] and asks[id].answers[key]
        local c = codes and codes:sub(index[name], index[name])
        return (c and c ~= "") and c or "U"
    end
    local finished = false
    asks[id] = { names = names, answers = {}, waitFor = waitFor, finish = function()
        if finished then return end
        finished = true
        -- items nobody needs: not asked about again for a while (quest cache)
        for _, name in ipairs(names) do
            local any = mod.NeedCode(name) == "Y"
            for _, key in ipairs(waitFor) do if needOf(key, name) == "Y" then any = true break end end
            if not any and mod.NobodyNeeds then mod.NobodyNeeds(name) end
        end
        done(needOf)
        asks[id] = nil
    end }
    if #waitFor == 0 then asks[id].finish() return end
    MMT.SendToTeam(("QNQ:%s:%s"):format(id, table.concat(names, ";")), true, "ALERT")
    C_Timer.After(0.8, function() if asks[id] then asks[id].finish() end end)
end

---------------------------------------------------------------------------
-- Quest item cache (option "Speed up assignment by caching quest items"):
-- the master looter keeps every member's item objectives instead of asking on
-- each loot window. It asks the team every 2 minutes (QNR); every client
-- answers with its item objectives (QNC:<objective>=Y|N;...), and again by
-- itself when they change, for 10 minutes after a request. A member's entry
-- is refreshed after it got a quest item. A loot window only uses the cache
-- when every present member's entry is fresh (5 min) and somebody needs every
-- quest item in it; otherwise it asks the team as before (fallback).
---------------------------------------------------------------------------
local CACHE_EVERY, CACHE_FRESH, PUSH_FOR = 120, 300, 600
local ASK_GAP, DUP_GAP = 20, 3   -- team-wide requests at most every 20 s; a request seen twice (party + guild) within 3 s is answered once
local qcache = {}        -- [key] = { t = GetTime(), list = { { text, done } } }
local NOBODY_FOR = 120   -- an item the team said nobody needs is not asked about again for 2 minutes
local nobody = {}        -- [item name] = GetTime() of that answer
local cacheStats = { asked = 0, answers = 0, hits = 0, fallbacks = 0 }

-- this client's item objectives as text: "red wool bandana=Y;head of targorr=N"
local function OwnSnapshot()
    local parts = {}
    for _, o in ipairs(ItemObjectives()) do
        local text = (o.text or ""):lower():gsub("%d+%s*/%s*%d+", ""):gsub("[:;=]", " "):gsub("%s+", " ")
        text = text:match("^%s*(.-)%s*$")
        if text ~= "" then parts[#parts + 1] = text .. "=" .. (o.done and "N" or "Y") end
    end
    return table.concat(parts, ";")
end

local function ParseSnapshot(s)
    local list = {}
    for item in (s or ""):gmatch("[^;]+") do
        local text, code = item:match("^(.-)=([YN])$")
        if text then list[#list + 1] = { text = text, done = code == "N" } end
    end
    return list
end

-- the cached code of one member for an item name (same rule as NeedCode)
local function CachedCode(key, name)
    local e = qcache[key]
    if not (e and name) then return "U" end
    local lower, code = name:lower(), "U"
    for _, o in ipairs(e.list) do
        if o.text:find(lower, 1, true) then
            if not o.done then return "Y" end
            code = "N"
        end
    end
    return code
end

local function CacheOn() return M.enabled and M.db.questCache and IsInGroup() end

function mod.NobodyNeeds(name) nobody[name] = GetTime() end
-- every one of these items: the team said nobody needs it a moment ago
function mod.NobodyNeedsAll(names)
    for _, name in ipairs(names) do
        if not (nobody[name] and GetTime() - nobody[name] < NOBODY_FOR) or mod.NeedCode(name) == "Y" then return false end
    end
    return true
end

-- an item objective of your quest log, or of a teammate's (fresh cache entry)
function mod.IsObjectiveItem(name)
    if not name or name == "" then return false end
    if mod.NeedCode(name) ~= "U" then return true end
    if not CacheOn() then return false end
    for key, e in pairs(qcache) do
        if GetTime() - e.t <= CACHE_FRESH and CachedCode(key, name) ~= "U" then return true end
    end
    return false
end

-- master looter: ask the team (or one member) for their objectives
local lastAsk = -1e9
local function RequestCache(key)
    if not CacheOn() then return end
    if not key then
        if GetTime() - lastAsk < ASK_GAP then return end
        lastAsk = GetTime()
    end
    cacheStats.asked = cacheStats.asked + 1
    if key then
        MMT.SendAddon("QNR", "WHISPER", MMT.WhisperTarget(key), "NORMAL")
    else
        MMT.SendToTeam("QNR", true, "NORMAL")
    end
    M:Debug("quest cache: asked %s", key and MMT.Repr(key) or "the team")
end
mod.RequestQuestCache = RequestCache

-- every client: answer requests, and push changes for a while after one
local requester, requestedAt, lastPushed = nil, -1e9, nil
local function SendSnapshot(to)
    local snap = OwnSnapshot()
    lastPushed = snap
    MMT.SendLong("QNC:" .. snap, MMT.WhisperTarget(to), "NORMAL")
end
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if text == "QNR" then
        if requester == key and GetTime() - requestedAt < DUP_GAP then return end   -- same request on another channel
        requester, requestedAt = key, GetTime()
        SendSnapshot(key)
        return
    end
    local snap = text:match("^QNC:(.*)$")
    if snap then
        qcache[key] = { t = GetTime(), list = ParseSnapshot(snap) }
        cacheStats.answers = cacheStats.answers + 1
        M:Debug("quest cache: %s has %d item objective(s)", MMT.Repr(key), #qcache[key].list)
    end
end)
local pushSoon = false
M:On("QUEST_LOG_UPDATE", function()
    if not requester or GetTime() - requestedAt > PUSH_FOR or pushSoon then return end
    pushSoon = true
    C_Timer.After(2, function()
        pushSoon = false
        if requester and OwnSnapshot() ~= lastPushed then
            SendSnapshot(requester)
            M:Debug("quest cache: objectives changed, sent to %s", MMT.Repr(requester))
        end
    end)
end)
C_Timer.NewTicker(CACHE_EVERY, function()
    if CacheOn() and mod.IsMasterLooter() then RequestCache() end
end)
-- the roster changed: ask only when a present member has no entry yet (the
-- event also fires for loot method, leader and zone changes)
local rosterSoon = false
M:On("GROUP_ROSTER_UPDATE", function()
    if rosterSoon or not (CacheOn() and mod.IsMasterLooter()) then return end
    rosterSoon = true
    C_Timer.After(3, function()
        rosterSoon = false
        for _, key in ipairs(MMT.SortedMembers()) do
            if not MMT.IsSelf(key) and Reachable(key) and not qcache[key] then
                RequestCache()
                return
            end
        end
    end)
end)

-- a loot window: the cached needOf when it can be trusted, else nil (ask the team)
local function CachedNeed(names)
    if not CacheOn() then return nil end
    local now = GetTime()
    local present = {}
    for _, key in ipairs(MMT.SortedMembers()) do
        if not MMT.IsSelf(key) and Reachable(key) then
            local e = qcache[key]
            if not e or now - e.t > CACHE_FRESH then
                cacheStats.fallbacks = cacheStats.fallbacks + 1
                M:Debug("quest cache: no fresh entry for %s, asking the team", MMT.Repr(key))
                RequestCache()
                return nil
            end
            present[#present + 1] = key
        end
    end
    local function needOf(key, name)
        if MMT.IsSelf(key) then return mod.NeedCode(name) end
        return CachedCode(key, name)
    end
    -- somebody must still need every quest item, else ask (the cache may be behind);
    -- not when the cache knows the objective as complete (N) or the team said
    -- nobody needs it a moment ago
    for _, name in ipairs(names) do
        local own = mod.NeedCode(name)
        local any, known = own == "Y", own == "N"
        for _, key in ipairs(present) do
            local c = needOf(key, name)
            if c == "Y" then any = true break end
            if c == "N" then known = true end
        end
        local recent = nobody[name] and now - nobody[name] < NOBODY_FOR
        if not any and (known or recent) then
            M:Debug("quest cache: nobody needs %s (%s), not asking", name, known and "objectives complete" or "asked a moment ago")
        elseif not any then
            cacheStats.fallbacks = cacheStats.fallbacks + 1
            M:Debug("quest cache: nobody needs %s by the cache, asking the team (and refreshing the cache)", name)
            RequestCache()
            return nil
        end
    end
    cacheStats.hits = cacheStats.hits + 1
    M:Debug("quest cache: used for %s", table.concat(names, ", "))
    return needOf
end
mod.CachedQuestNeed = CachedNeed

-- a quest item was given: that member's entry is refreshed in a moment
function mod.QuestItemGiven(key)
    if not CacheOn() or MMT.IsSelf(key) then return end
    C_Timer.After(1.5, function() RequestCache(key) end)
end

function mod.QuestCacheReport(add)
    local parts = {}
    for key, e in pairs(qcache) do
        parts[#parts + 1] = ("%s %d obj %ds ago"):format(MMT.Repr(key), #e.list, math.floor(GetTime() - e.t))
    end
    add(("quest cache: on=%s asked=%d answers=%d used=%d fallbacks=%d  %s"):format(tostring(M.db.questCache),
        cacheStats.asked, cacheStats.answers, cacheStats.hits, cacheStats.fallbacks,
        #parts > 0 and table.concat(parts, ", ") or "(empty)"))
end

---------------------------------------------------------------------------
-- 7. Never loot: items left on the corpse. One lookup per item, done while the
--    window is gone through anyway (no extra loot time).
--    - MMT's Exclusion List: items ticked "in Loot".
--    - Loot skips other addons register (MMT.RegisterLootSkip):
--        MMT.RegisterLootSkip({
--            name = "MyAddon",                 -- unique; registering it again replaces it
--            title = "My Addon",               -- header of its options on the Never Loot tab
--            skip = function(link) ... end,    -- a reason (text) to leave the item, else nil
--            options = {                       -- optional: checkboxes on the Never Loot tab
--                { text = "...", tip = "...", get = function() end, set = function(v) end,
--                  usable = function() return ok, whyNot end,     -- greyed out when not ok
--                  shown = function() return bool end },          -- false: not on the tab at all
--                                                                  -- (asked when the tab is built)
--            },
--        })
--      Asked for every master loot item (not gathering), in the order registered.
--    - "Loot anyway when worth at least" (worthOn / worthMin): an item one of
--      these would leave is handed out as usual when its vendor sell price
--      times the count in the loot slot reaches the amount (worthStack: a
--      full stack's price for stackable items). Item data not loaded yet (no
--      price): left.
---------------------------------------------------------------------------
local skips = {}
mod.skips = skips

function MMT.RegisterLootSkip(s)
    if type(s) ~= "table" or type(s.name) ~= "string" or type(s.skip) ~= "function" then
        error("MMT.RegisterLootSkip: needs { name = string, skip = function }", 2)
    end
    for i, c in ipairs(skips) do
        if c.name == s.name then skips[i] = s return end
    end
    skips[#skips + 1] = s
end

local function Reason(link)
    if MMT.ExcludedItem and MMT.ExcludedItem(link, "loot") then return "Exclusion List" end
    for _, s in ipairs(skips) do
        local ok, reason = pcall(s.skip, link)
        if not ok then
            M:Debug("loot skip %s failed: %s", s.name, tostring(reason))
        elseif reason then
            return type(reason) == "string" and reason or s.title or s.name
        end
    end
    return nil
end

-- vendor value of count of the item (copper), nil while its data isn't loaded;
-- fullStack: a full stack of a stackable item instead
function mod.Worth(link, count, fullStack)
    local info = { MMT.ItemInfo(link) }
    local price, stack = info[11], info[8]
    if type(price) ~= "number" then return nil end
    count = math.max(1, tonumber(count) or 1)
    if fullStack and type(stack) == "number" and stack > count then count = stack end
    return price * count
end

-- reason (nil: looted as usual), worth (copper; nil: "loot anyway" off or no
-- price), anyway (true: worth enough, looted after all)
function mod.SkipInfo(link, count)
    if not link then return nil end
    local reason = Reason(link)
    if not reason then return nil end
    local worth = M.db.worthOn and mod.Worth(link, count, M.db.worthStack) or nil
    return reason, worth, worth ~= nil and worth >= (M.db.worthMin or 0)
end

-- why the team never loots this item (count = how many are in the slot), else nil
function mod.SkipReason(link, count)
    local reason, worth, anyway = mod.SkipInfo(link, count)
    if anyway then
        M:Debug("%s x%s is worth %s (%s): looted anyway", link, tostring(count or 1), MMT.FormatMoney(worth), reason)
        return nil
    end
    return reason
end

-- Item tooltips (skipTip): "Never looted (reason)", or "Looted anyway" when
-- "Loot anyway when worth at least" lets it through. The count is the loot
-- slot's or the bag slot's stack when the tooltip is for one, else 1.
local function LinkID(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end

local function TipCount(tip, link)
    local owner = tip.GetOwner and tip:GetOwner()
    if type(owner) ~= "table" then return 1 end
    local id = LinkID(link)
    local lf = _G.LootFrame
    if lf and lf:IsShown() and type(rawget(owner, "slot")) == "number" then
        local ok, _, _, qty = pcall(GetLootSlotInfo, owner.slot)
        if ok and type(qty) == "number" and qty > 0 and LinkID(GetLootSlotLink(owner.slot)) == id then return qty end
    end
    if C_Container and C_Container.GetContainerItemInfo and owner.GetID and owner.GetParent then
        local ok, bag, slot = pcall(function() return owner:GetParent():GetID(), owner:GetID() end)
        if ok and type(bag) == "number" and type(slot) == "number" then
            local okI, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            if okI and type(info) == "table" and info.itemID == id and type(info.stackCount) == "number" then
                return info.stackCount
            end
        end
    end
    return 1
end

function mod.AddSkipTip(tip, link)
    if not (M.enabled and M.db.skipTip) or type(link) ~= "string" or MMT.IsSecret(link) then return end
    local count = TipCount(tip, link)
    local reason, worth, anyway = mod.SkipInfo(link, count)
    if not reason then return end
    local valued = ""
    if worth then
        local stack = M.db.worthStack and select(8, MMT.ItemInfo(link))
        local what = (type(stack) == "number" and stack > count) and (" (a full stack of " .. stack .. ")")
            or (count > 1 and (" (" .. count .. ")")) or ""
        valued = MMT.FormatMoney(worth) .. what
    end
    if anyway then
        tip:AddLine("MMT: looted anyway, worth " .. valued .. " (at least " .. MMT.FormatMoney(M.db.worthMin or 0) .. ")", 0.4, 1, 0.4, true)
        tip:AddLine("  else never looted: " .. reason, 0.6, 0.6, 0.6, true)
    else
        tip:AddLine("MMT: never looted (" .. reason .. ")", 1, 0.5, 0.25, true)
        if worth then
            tip:AddLine("  worth " .. valued .. ", looted from " .. MMT.FormatMoney(M.db.worthMin or 0), 0.6, 0.6, 0.6, true)
        end
    end
    tip:Show()
end

local function InstallTip()
    if mod.tipHooked then return end
    mod.tipHooked = true
    local function Valid(tip) return tip == GameTooltip or tip == ItemRefTooltip end
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip)
            if not Valid(tip) then return end
            local link
            if TooltipUtil and TooltipUtil.GetDisplayedItem then link = select(2, TooltipUtil.GetDisplayedItem(tip)) end
            if not link and tip.GetItem then link = select(2, tip:GetItem()) end
            local ok, err = pcall(mod.AddSkipTip, tip, link)
            if not ok then M:Debug("never loot tooltip: %s", tostring(err)) end
        end)
    else
        for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
            if tip and tip.HookScript then
                tip:HookScript("OnTooltipSetItem", function(self) pcall(mod.AddSkipTip, self, select(2, self:GetItem())) end)
            end
        end
    end
end
if IsLoggedIn and IsLoggedIn() then
    InstallTip()
else
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", function(self) self:UnregisterAllEvents() InstallTip() end)
end

---------------------------------------------------------------------------
-- Failed hand-outs: if the game refuses an item (the loot window closes
-- before the slot empties), that member is skipped for that item for a while.
-- Mostly a passing reason (too far away from the corpse), so only for a minute,
-- and a quest item somebody needs still goes to them when nobody else can take it.
---------------------------------------------------------------------------
local BLOCK_TIME = 60
local blocked = {}   -- [itemID] = { [key] = time }
local pending = {}   -- [slot] = { link, key }  (open loot window)
local CloseAssignWindow   -- below
local closing = {}   -- pending of the window that just closed

local function ItemID(link) return tonumber(link:match("item:(%d+)")) or link end

IsBlocked = function(link, key)
    local t = blocked[ItemID(link)] and blocked[ItemID(link)][key]
    return t and (GetTime() - t) < BLOCK_TIME
end

M:On("LOOT_SLOT_CLEARED", function(slot)
    M:Debug("loot slot %s cleared", tostring(slot))
    pending[slot] = nil; closing[slot] = nil
    C_Timer.After(0, CloseAssignWindow)
end)

---------------------------------------------------------------------------
-- Chat summary of hand-outs: the first item given starts a 5 second window;
-- everything given in it is printed together, grouped:
--   one member of a role:   Given [A], [B] to Name (Role)
--   several of a role:      Role: Given [A] to Name1 and [B] to Name2 (Rule: Fill Up)
--   quest items:            Quest Item: [A] to Name1x2 and Name2x1
--   no role (round robin):  Given [A] to Name1 and [B] to Name2 (no Role; Rule: RR)
-- A hand-out the game refuses (CheckFailed) is taken out again.
---------------------------------------------------------------------------
local SUMMARY_DELAY = 5
local RULE_TEXT = { FILL = "Fill Up", RR = "RR", ML = "ML prio", SELF = "ML" }
local summary, summaryTimer = {}, false

local function Yellow(text) return "|cffffd100" .. text .. "|r" end

-- [A], [B]x2 for one receiver (repeats of an item counted)
local function ItemList(items)
    local order, count = {}, {}
    for _, link in ipairs(items) do
        if not count[link] then order[#order + 1] = link count[link] = 0 end
        count[link] = count[link] + 1
    end
    for i, link in ipairs(order) do
        if count[link] > 1 then order[i] = link .. "x" .. count[link] end
    end
    return table.concat(order, ", ")
end

-- "x and y", "x, y and z"
local function AndList(parts)
    if #parts <= 1 then return parts[1] or "" end
    return table.concat(parts, ", ", 1, #parts - 1) .. Yellow(" and ") .. parts[#parts]
end

-- entries -> receivers in order of first appearance: { { key, items = { link, ... } }, ... }
local function ByReceiver(entries)
    local list, at = {}, {}
    for _, e in ipairs(entries) do
        if e.key then   -- "left" entries have no receiver
            local r = at[e.key]
            if not r then r = { key = e.key, items = {} } list[#list + 1] = r at[e.key] = r end
            r.items[#r.items + 1] = e.link
        end
    end
    return list
end

-- "[A], [B] to Name1 and [C] to Name2"
local function GivenText(receivers)
    local parts = {}
    for _, r in ipairs(receivers) do
        parts[#parts + 1] = ItemList(r.items) .. Yellow(" to ") .. MMT.FullDisplay(r.key)
    end
    return AndList(parts)
end

local function FlushSummary()
    summaryTimer = false
    local entries = summary
    summary = {}
    if #entries == 0 then return end
    -- groups in order of first appearance: one per role / reason / rule / quest item
    local groups, at = {}, {}
    for _, e in ipairs(entries) do
        local id = e.kind .. "\1" .. (e.label or "") .. "\1" .. (e.rule or "")
        local g = at[id]
        if not g then g = { kind = e.kind, label = e.label, rule = e.rule, entries = {} } groups[#groups + 1] = g at[id] = g end
        g.entries[#g.entries + 1] = e
    end
    for _, g in ipairs(groups) do
        local receivers = ByReceiver(g.entries)
        if g.kind == "quest" then
            -- per quest item: Quest Item: [A] to Name1x2 and Name2x1
            local parts = {}
            for _, r in ipairs(receivers) do parts[#parts + 1] = MMT.FullDisplay(r.key) .. "x" .. #r.items end
            MMT.Print("%s %s%s %s", Yellow("Quest Item:"), g.label, Yellow(" to"), AndList(parts))
        elseif g.kind == "role" or g.kind == "chooser" then
            if #receivers == 1 then
                MMT.Print("%s %s %s", Yellow("Given"), GivenText(receivers), Yellow("(" .. g.label .. ")"))
            else
                local rule = g.kind == "role" and RULE_TEXT[M.db.multiRole] or nil
                MMT.Print("%s %s %s%s", Yellow(g.label .. ":"), Yellow("Given"), GivenText(receivers),
                    rule and (" " .. Yellow("(Rule: " .. rule .. ")")) or "")
            end
        elseif g.kind == "left" then
            -- stays for manual assignment: Left in the loot window: [A], [B] (no room)
            local items = {}
            for _, e in ipairs(g.entries) do items[#items + 1] = e.link end
            MMT.Print("%s %s %s", Yellow("Left in the loot window:"), ItemList(items), Yellow("(" .. g.label .. ")"))
        elseif g.kind == "failed" then
            MMT.Print("%s %s%s", Yellow("Not received (too far away or bags full?):"), (GivenText(receivers):gsub(" to ", " for ")),
                Yellow(". Loot the corpse again: it goes to the next one, or to them again if nobody else can take it."))
        else   -- "norole" / "full": round robin or the master looter
            local what = g.kind == "full" and "role members full" or "no Role"
            MMT.Print("%s %s %s", Yellow("Given"), GivenText(receivers),
                Yellow(("(%s; Rule: %s)"):format(what, RULE_TEXT[g.rule] or g.rule or "?")))
        end
    end
end

-- one hand-out for the summary; p = the plan entry
local function AddToSummary(p, always)
    local cfg = M.db
    local wanted = always or ((p.kind == "norole" or p.kind == "full") and (cfg.rrNotice or cfg.report) or cfg.report)
    if not wanted then return end
    summary[#summary + 1] = { kind = p.kind, label = p.label, rule = p.rule, link = p.link, key = p.key, slot = p.slot }
    if not summaryTimer then
        summaryTimer = true
        C_Timer.After(SUMMARY_DELAY, FlushSummary)
    end
end

-- the game refused it: not part of the summary
local function RemoveFromSummary(link, key)
    for i = #summary, 1, -1 do
        local e = summary[i]
        if e.link == link and e.key == key then table.remove(summary, i) return end
    end
end

-- what a plan entry is, for the summary: kind, label, rule
local function Classify(role, rr, fromHook)
    if fromHook then return "chooser", role or "loot chooser" end
    if rr then return "norole", nil, "RR" end
    if role == nil then return "norole", nil, "SELF" end
    if role == "role members full, round robin" then return "full", nil, "RR" end
    if role == "role members full" then return "full", nil, "SELF" end
    return "role", role
end

local function CheckFailed()
    for slot, p in pairs(closing) do
        local id = ItemID(p.link)
        blocked[id] = blocked[id] or {}
        blocked[id][p.key] = GetTime()
        M:Debug("give failed: %s to %s (blocked for %d s)", p.link, MMT.Repr(p.key), BLOCK_TIME)
        RemoveFromSummary(p.link, p.key)
        AddToSummary({ kind = "failed", link = p.link, key = p.key, slot = slot }, true)
        closing[slot] = nil
    end
end

---------------------------------------------------------------------------
-- Quest items: round robin
---------------------------------------------------------------------------
-- next team member after the last receiver of this item who is a loot
-- candidate, still needs it and isn't blocked. Members who said "needs it"
-- (Y) go first; "no objective" (U, e.g. quest starters) only if nobody has Y.
-- Stacks usually fit, so one free slot is enough.
local function NextQuestReceiver(slot, link, planned, needOf, needersOnly)
    M.store.questRR = M.store.questRR or {}
    local itemID = ItemID(link)
    local name = ItemName(link)
    local order = HereOnly(slot, MMT.SortedMembers())
    if #order == 0 then return nil end
    -- the master looter (this client) takes its turn last: the first drop of an item
    -- goes to the next member, not straight into the master looter's bags
    if M.db.questMLLast ~= false then
        for i, key in ipairs(order) do
            if MMT.IsSelf(key) then table.insert(order, table.remove(order, i)) break end
        end
    end
    local start = 1
    local last = M.store.questRR[itemID]
    for i, key in ipairs(order) do if key == last then start = i + 1 end end
    -- passes: needs it + has a free slot, no objective + free slot, then the
    -- same with full bags (the item may still fit on a stack they carry).
    -- The "keep free bag slots" reserve doesn't count for quest items.
    -- last pass: a member who needs it but failed to receive it a moment ago (e.g. was
    -- too far away) gets another try rather than the item staying in the window
    for _, pass in ipairs({ { "Y", true }, { "U", true }, { "Y", false }, { "U", false }, { "Y", false, true } }) do
        local wanted, needRoom, retry = pass[1], pass[2], pass[3]
        if needersOnly and wanted ~= "Y" then wanted = nil end   -- (Bind on Pickup: only who needs it)
        for n = 0, #order - 1 do
            local key = order[(start - 1 + n) % #order + 1]
            local need = needOf(key, name)
            local index = CandidateIndex(slot, key)
            local free = Free(key, planned)
            local room = free == nil or free > 0 or CanStack(key, link)
            local isBlocked = IsBlocked(link, key)
            if wanted and need == wanted and index and (room or not needRoom) and (retry or not isBlocked) then
                M.store.questRR[itemID] = key
                M:Debug("quest %s -> %s (need %s%s)", link, MMT.Repr(key), need, retry and ", tried again after a failed hand-out" or "")
                return key, index
            end
            if not retry and wanted then
                M:Debug("quest %s skip %s: need=%s candidate=%s free=%s blocked=%s", link, MMT.Repr(key),
                    tostring(need), tostring(index), tostring(free), tostring(isBlocked))
            end
        end
    end
    return nil
end

-- a role lists this very item (an item rule, not a quality / group / class rule)
local function ListedByRole(link)
    local all, roles = MMT.MembersForItem(link)
    for _, key in ipairs(all or {}) do
        local _, how = MMT.RoleWantsItem(roles[key], link)
        if how == 4 then return true, key end   -- 4 = an item rule (Team.lua SPECIFIC)
    end
    return false
end

-- a team member here needs the item for a quest (said "Y")
local function AnyoneNeeds(slot, link, needOf)
    local name = ItemName(link)
    for _, key in ipairs(HereOnly(slot, MMT.SortedMembers())) do
        if needOf(key, name) == "Y" then return true end
    end
    return false
end
mod.ListedByRole = ListedByRole   -- (tests)

---------------------------------------------------------------------------
-- Items no role or rule wants: round robin across the team (keeps the reserve)
---------------------------------------------------------------------------
NextRoundRobin = function(slot, link, planned)
    local order = HereOnly(slot, MMT.SortedMembers())
    if #order == 0 then return nil end
    local start = 1
    for i, key in ipairs(order) do if key == M.store.lootRR then start = i + 1 end end
    for n = 0, #order - 1 do
        local key = order[(start - 1 + n) % #order + 1]
        local index = CandidateIndex(slot, key)
        local room, free = HasRoom(key, link, planned, M.db.reserve)
        if index and room and not IsBlocked(link, key) then
            M.store.lootRR = key
            M:Debug("no rule %s -> %s (round robin)", link, MMT.Repr(key))
            return key, index
        end
        M:Debug("round robin %s skip %s: candidate=%s free=%s blocked=%s", link, MMT.Repr(key),
            tostring(index), tostring(free), tostring(IsBlocked(link, key)))
    end
    return nil
end

---------------------------------------------------------------------------
-- Loot choosers: other addons can pick the receiver of an item first (e.g. by
-- who it is the biggest upgrade for). MMT.RegisterLootChooser(chooser) with
--   chooser.name    unique id (registering the same name again replaces it)
--   chooser.title   shown in the debug report and the settings page
--   chooser.active  optional fn() -> true while it wants to choose
--   chooser.choose  fn(link, candidates, info) -> key, reason
--     candidates = team keys in team order that can take the item now (the game
--     offers them as loot candidates, they have room keeping the reserve, and no
--     hand-out to them failed a moment ago); info = { slot = slot, isQuest = bool }.
--     Return one of the candidates (reason = text for the chat line), or nil to
--     leave the item to the rules below (roles, round robin, ...).
-- Asked for items Choose() handles (at or above the threshold, not Bind on Pickup,
-- not the quest item round robin), in the order registered; the first answer counts.
---------------------------------------------------------------------------
local choosers = {}
mod.choosers = choosers

function MMT.RegisterLootChooser(chooser)
    if type(chooser) ~= "table" or type(chooser.name) ~= "string" or type(chooser.choose) ~= "function" then
        error("MMT.RegisterLootChooser: needs { name = string, choose = function }", 2)
    end
    for i, c in ipairs(choosers) do
        if c.name == chooser.name then choosers[i] = chooser return end
    end
    choosers[#choosers + 1] = chooser
end

local function ChooserActive(c)
    if not c.active then return true end
    local ok, on = pcall(c.active)
    return ok and on and true or false
end

function mod.ActiveChoosers()
    local list = {}
    for _, c in ipairs(choosers) do if ChooserActive(c) then list[#list + 1] = c end end
    return list
end

local function ChooseByHook(slot, link, planned, isQuest)
    if #choosers == 0 then return nil end
    local reserve = isQuest and 0 or M.db.reserve
    local candidates, index = nil, {}
    for _, c in ipairs(choosers) do
        if ChooserActive(c) then
            if not candidates then
                candidates = {}
                for _, key in ipairs(MMT.SortedMembers()) do
                    local i = CandidateIndex(slot, key)
                    if i and HasRoom(key, link, planned, reserve) and not IsBlocked(link, key) then
                        candidates[#candidates + 1] = key
                        index[key] = i
                    end
                end
                if #candidates == 0 then return nil end
            end
            local ok, key, reason = pcall(c.choose, link, { unpack(candidates) }, { slot = slot, isQuest = isQuest and true or false })
            if not ok then
                M:Debug("loot chooser %s failed: %s", c.name, tostring(key))
            elseif key and index[key] then
                M:Debug("loot chooser %s: %s -> %s (%s)", c.name, link, MMT.Repr(key), tostring(reason))
                return key, index[key], reason or c.title or c.name
            elseif key then
                M:Debug("loot chooser %s picked %s for %s, not a candidate: ignored", c.name, MMT.Repr(key), link)
            end
        end
    end
    return nil
end

local busy = false
function mod.LootBusy() return busy end   -- (LootRetry.lua: master loot is being handed out)
local loggedFrames = false   -- the frame / addon details are logged once per loot window
local handedOut = {}   -- [slot] = true: MMT gave this slot away in the open loot window
local retried = {}     -- [slot] = true: handed out again after the game refused it (UI_ERROR_MESSAGE)
local skipped = {}     -- [slot] = true: never looted (Exclusion List / loot skips)

-- Blizzard's master loot assignment window (opened by Auto Loot or a click):
-- closed when its item was handed out by MMT or is gone; left open for
-- items that stay manual (e.g. Bind on Pickup)
-- Which slot the window is for isn't always known (f.slot / LootFrame.selectedSlot):
-- then it is closed only when every item left is one MMT handed out or skips, so a
-- window the master looter opened for a BOP item stays.
local function AllHandled()
    for slot = 1, GetNumLootItems() do
        if GetLootSlotLink(slot) and not (handedOut[slot] or skipped[slot]) then return false end
    end
    return true
end
CloseAssignWindow = function()
    local f = _G.MasterLooterFrame
    if not (f and f:IsShown()) then return end
    local slot = f.slot or (_G.LootFrame and _G.LootFrame.selectedSlot)
    local why
    if slot == nil then why = AllHandled() and "slot not known, nothing manual left" or nil
    elseif handedOut[slot] then why = "handed out by MMT"
    elseif skipped[slot] then why = "never loot"
    elseif not GetLootSlotLink(slot) then why = "item gone" end
    if why then
        f:Hide()
        M:Debug("closed the master loot window (slot %s: %s)", tostring(slot), why)
    else
        M:Debug("master loot window left open (slot %s)", tostring(slot))
    end
end

local function Plan(needOf)
    local cfg = M.db
    local threshold = mod.GetThreshold() or cfg.threshold
    local plan, planned = {}, {}
    for slot = 1, GetNumLootItems() do
        local link = GetLootSlotLink(slot)
        local slotType = SlotType(slot, link)
        local _, _, count, _, quality, locked = GetLootSlotInfo(slot)
        local isQuestItem = link and IsQuestLoot(slot, link)
        local bind = link and select(14, MMT.ItemInfo(link))
        local skip = slotType == ITEM_SLOT and link and mod.SkipReason(link, count)
        -- roles, loot choosers, round robin: like any item at or above the threshold
        local function Give(key, index, role, rr, fromHook)
            local kind, label, rule = Classify(role, rr, fromHook)
            plan[#plan + 1] = { slot = slot, link = link, key = key, index = index, role = role, rr = rr,
                kind = kind, label = label, rule = rule }
            planned[key] = (planned[key] or 0) + 1
            if not MMT.IsSelf(key) then NoteGiven(key, link) end
        end
        -- asLoot: a quest item nobody needs any more counts as ordinary loot (round robin, the
        -- normal bag reserve), not as a quest item
        local function HandOut(asLoot)
            local questFlag = isQuestItem and not asLoot
            if bind == BOP then
                -- only to a role that lists the item (bopRoles), else by hand; never looted.
                -- Recipes (patterns, plans, ...) always by hand: the master looter decides who learns it
                local key, index, role
                local recipe = select(12, MMT.ItemInfo(link)) == RECIPE
                if cfg.bopRoles and not recipe then key, index, role = Choose(slot, link, planned, questFlag, true) end
                if recipe and cfg.bopRoles then role = "a recipe: the master looter assigns it" end
                if key then
                    M:Debug("BOP %s: on the item list of %s -> %s", link, tostring(role), MMT.Repr(key))
                    Give(key, index, role)
                else
                    if cfg.bopRoles then M:Debug("BOP %s: %s", link, tostring(role)) end
                    AnnounceBoP(link)
                end
            elseif bind == nil then
                M:Debug("left %s: item data not loaded yet, can't rule out Bind on Pickup", link)
            else
                local key, index, role, rr = ChooseByHook(slot, link, planned, questFlag)
                local fromHook = key ~= nil
                if not key then key, index, role, rr = Choose(slot, link, planned, questFlag) end
                if key then
                    Give(key, index, role, rr, fromHook)
                else
                    M:Debug("left %s in the loot window (%s)", link, tostring(role))
                    if role == "no space" then
                        AddToSummary({ kind = "left", label = "its role's members have no room", link = link, slot = slot })
                    elseif role == "no rule, nobody with room" then
                        AddToSummary({ kind = "left", label = "no team member has room", link = link, slot = slot })
                    end
                end
            end
        end
        if slotType == ITEM_SLOT and link and not MasterLootSlot(slot) then
            -- gathering, a container, ...: only yours, the game loots it as usual
            M:Debug("%s is not master loot (gathering or your own loot): left to the game", link)
        elseif skip then
            skipped[slot] = true
            M:Debug("never loot %s (%s): left on the corpse", link, skip)
        elseif slotType == ITEM_SLOT and link and not locked and isQuestItem and cfg.questRR and bind == BOP
            and AnyoneNeeds(slot, link, needOf) then
            -- a Bind on Pickup quest item a team member needs for a quest: to the members
            -- who need it, in turns (nobody else: it would be bound to them for nothing)
            local key, index = NextQuestReceiver(slot, link, planned, needOf, true)
            if key then
                M:Debug("BOP quest item %s: needed for a quest -> %s", link, MMT.Repr(key))
                plan[#plan + 1] = { slot = slot, link = link, key = key, index = index, role = "quest (Bind on Pickup)",
                    kind = "quest", label = link }
                planned[key] = (planned[key] or 0) + 1
                if not MMT.IsSelf(key) then NoteGiven(key, link) end
            else
                HandOut()
            end
        elseif slotType == ITEM_SLOT and link and not locked and isQuestItem and cfg.questRR and bind ~= BOP
            and cfg.byRoles and ListedByRole(link) and not AnyoneNeeds(slot, link, needOf) then
            -- the game files it under "Quest", but a role lists this very item and nobody
            -- needs it for a quest: the role gets it (quest round robin only when someone needs it)
            M:Debug("quest item %s: on a role's item list and no team member needs it for a quest - by roles", link)
            HandOut(true)
        elseif slotType == ITEM_SLOT and link and not locked and isQuestItem and cfg.questRR and bind ~= BOP then
            local key, index = NextQuestReceiver(slot, link, planned, needOf)
            if key then
                plan[#plan + 1] = { slot = slot, link = link, key = key, index = index, role = "quest, round robin",
                    kind = "quest", label = link }
                planned[key] = (planned[key] or 0) + 1
                if not MMT.IsSelf(key) then NoteGiven(key, link) end
            elseif cfg.questNobody ~= "LEAVE" and (cfg.byRoles or cfg.unassigned == "RR") then
                -- nobody's objective needs it (all done, e.g. Un'Goro Soil collected): it is
                -- still loot - roles and round robin decide, like any other item
                M:Debug("quest item %s: no team member needs it for a quest - handed out like other loot", link)
                HandOut(true)
            else
                M:Debug("left quest item %s: no team member needs or can receive it", link)
            end
        elseif slotType == ITEM_SLOT and link and not locked and (cfg.byRoles or cfg.unassigned == "RR")
            and (isQuestItem or (quality or 0) >= threshold) then
            HandOut()
        elseif link then
            M:Debug("left %s: not handled (slot type %s, locked=%s, quality %s, threshold %s)", link,
                tostring(slotType), tostring(locked), tostring(quality), tostring(threshold))
        end
    end
    if next(skipped) then C_Timer.After(0.2, CloseAssignWindow) end
    if #plan == 0 then busy = false return end
    for i, p in ipairs(plan) do
        C_Timer.After((i - 1) * 0.25, function()
            if busy and GetLootSlotLink(p.slot) == p.link and not handedOut[p.slot] then
                pending[p.slot] = { link = p.link, key = p.key, time = GetTime() }
                handedOut[p.slot] = true
                mmtGiving = true
                pcall(GiveMasterLoot, p.slot, p.index)
                mmtGiving = false
                if p.kind == "quest" and mod.QuestItemGiven then mod.QuestItemGiven(p.key) end
                C_Timer.After(0.2, CloseAssignWindow)
                M:Debug("GiveMasterLoot(%d, %d) %s -> %s", p.slot, p.index, p.link, MMT.Repr(p.key))
                AddToSummary(p)   -- printed together after 5 seconds
            end
            if i == #plan then busy = false end
        end)
    end
end

local function Distribute()
    local cfg = M.db
    if busy or not M.enabled or not (cfg.byRoles or cfg.questRR or cfg.unassigned == "RR") then
        M:Debug("loot window: not handled (busy=%s enabled=%s)", tostring(busy), tostring(M.enabled))
        return
    end
    if not mod.IsMasterLooter() then
        local method, partyIndex = mod.GetMethod()
        M:Debug("loot window: not the master looter (method=%s partyML=%s)", tostring(method), tostring(partyIndex))
        return
    end
    busy = true
    -- what the window holds (debug)
    for slot = 1, GetNumLootItems() do
        local link = GetLootSlotLink(slot)
        local _, name, qty, _, quality, locked, isQuestItem = GetLootSlotInfo(slot)
        local classID = link and select(6, ((C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant)(link))
        local bind = link and select(14, MMT.ItemInfo(link))
        M:Debug("loot slot %d: %s x%s quality=%s locked=%s questFlag=%s class=%s type=%s bind=%s master=%s", slot, tostring(link or name),
            tostring(qty), tostring(quality), tostring(locked), tostring(isQuestItem), tostring(classID),
            tostring(GetLootSlotType and GetLootSlotType(slot)) .. "/" .. tostring(ITEM_SLOT), tostring(bind), tostring(link and MasterLootSlot(slot)))
    end
    -- quest items in this corpse? ask the team first who still needs them
    local names, seen = {}, {}
    if cfg.questRR then
        for slot = 1, GetNumLootItems() do
            local link = GetLootSlotLink(slot)
            local name = link and IsQuestLoot(slot, link) and ItemName(link)
            if name and not seen[name] then seen[name] = true; names[#names + 1] = name end
        end
    end
    -- stackable items: who can still put them onto a stack (full bags)
    local stackables, seenID = {}, {}
    for slot = 1, GetNumLootItems() do
        local link = GetLootSlotLink(slot)
        local id = link and tonumber(link:match("item:(%d+)"))
        local _, _, qty = GetLootSlotInfo(slot)
        if id and not seenID[id] and MaxStack(id) > 1 then
            seenID[id] = true
            stackables[#stackables + 1] = { id = id, qty = qty or 1 }
        end
    end
    AskStackRoom(stackables, function()
        if not busy then return end
        if #names == 0 then
            Plan(function() return "U" end)
        else
            local cached = mod.CachedQuestNeed(names)
            if cached then
                Plan(cached)
            elseif mod.NobodyNeedsAll(names) then
                -- (quest cache off) asked a moment ago: nobody needs them
                M:Debug("quest need: nobody needed %s a moment ago, not asking", table.concat(names, ", "))
                Plan(function(key, name) if MMT.IsSelf(key) then return mod.NeedCode(name) end return "U" end)
            else
                AskQuestNeed(names, function(needOf) if busy then Plan(needOf) end end)
            end
        end
    end)
end

M:On("LOOT_OPENED", function(autoLoot)
    loggedFrames = false
    M:Debug("loot window opened: items=%d autoLoot=%s", GetNumLootItems() or 0, tostring(autoLoot))
    wipe(pending)
    wipe(handedOut)
    wipe(retried)
    wipe(skipped)
    C_Timer.After(0.1, Distribute)
end)

---------------------------------------------------------------------------
-- 5. Loot rolls: pass automatically, except on the leader
--    (group leader, or the FTL leader = the character you play)
---------------------------------------------------------------------------
local ROLL_PASS = 0

function mod.KeepsRolls()
    if M.db.passExcept == "FTL" then
        return MMT.IsFTLLeader ~= nil and MMT.IsFTLLeader(MMT.PlayerFull()) or false
    end
    return UnitIsGroupLeader("player") and true or false
end

-- "Passed on [A], [B]." for the rolls of 3 seconds
local passed = MMT.ChatBatch(3, function(list)
    local order, count = {}, {}
    for _, link in ipairs(list) do
        if not count[link] then order[#order + 1] = link count[link] = 0 end
        count[link] = count[link] + 1
    end
    for i, link in ipairs(order) do if count[link] > 1 then order[i] = link .. "x" .. count[link] end end
    MMT.Print("Passed on %s.", table.concat(order, ", "))
end)

M:On("START_LOOT_ROLL", function(rollID)
    local cfg = M.db
    if not (M.enabled and cfg.autoPass) or not rollID then return end
    if mod.KeepsRolls() then return end
    local link = GetLootRollItemLink and GetLootRollItemLink(rollID)
    -- a moment later: the roll window must exist before passing closes it
    C_Timer.After(0.2, function()
        local roll = RollOnLoot or (C_Loot and C_Loot.RollOnLoot)
        if not roll then return end
        local ok, err = pcall(roll, rollID, ROLL_PASS)
        M:Debug("pass on roll %s %s -> %s %s", tostring(rollID), tostring(link), tostring(ok), tostring(err or ""))
        if ok and cfg.report and link then passed.Add(link) end
    end)
end)
---------------------------------------------------------------------------
-- Debug log of the manual side (for "can't assign BOP items" reports): the
-- master loot list opening, every GiveMasterLoot (MMT's and the player's),
-- the game's confirm popups and its error messages while the loot window is open
---------------------------------------------------------------------------
local mmtGiving = false
local function Candidates(slot)
    local names = {}
    for i = 1, 40 do
        local ok, name = pcall(GetMasterLootCandidate, slot, i)
        if ok and name and not MMT.IsSecret(name) then names[#names + 1] = i .. "=" .. MMT.Repr(MMT.Resolve(name) or name) end
    end
    return table.concat(names, " ")
end
-- numbers and frames a frame carries (to find where this client keeps the slot)
local function FrameInfo(f)
    if type(f) ~= "table" then return "none" end
    local parts = {}
    for k, v in pairs(f) do
        if type(k) == "string" and (type(v) == "number" or type(v) == "boolean" or type(v) == "string") and #parts < 12 then
            parts[#parts + 1] = k .. "=" .. tostring(v)
        end
    end
    table.sort(parts)
    local name = f.GetName and f:GetName() or "?"
    return ("%s shown=%s {%s}"):format(tostring(name), tostring(f.IsShown and f:IsShown()), table.concat(parts, " "))
end
for _, e in ipairs({ "OPEN_MASTER_LOOT_LIST", "UPDATE_MASTER_LOOT_LIST" }) do
    M:On(e, function()
        local f = _G.MasterLooterFrame
        local slot = (f and f.slot) or (_G.LootFrame and _G.LootFrame.selectedSlot)
        M:Debug("%s: slot=%s item=%s frame=%s candidates: %s", e, tostring(slot),
            tostring(slot and GetLootSlotLink(slot)), tostring(f and f:IsShown()), slot and Candidates(slot) or "-")
        if not slot then
            -- slot not known here: the candidates of every item in the window
            for i = 1, GetNumLootItems() do
                local link = GetLootSlotLink(i)
                if link then M:Debug("  slot %d %s candidates: %s", i, link, Candidates(i) ~= "" and Candidates(i) or "none") end
            end
        end
        if not loggedFrames then
            loggedFrames = true
            M:Debug("  MasterLooterFrame: %s", FrameInfo(f))
            M:Debug("  LootFrame: %s", FrameInfo(_G.LootFrame))
            local addons = {}
            local n = (C_AddOns and C_AddOns.GetNumAddOns or GetNumAddOns)()
            for i = 1, n do
                local name = (C_AddOns and C_AddOns.GetAddOnInfo or GetAddOnInfo)(i)
                local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)(i)
                if loaded and type(name) == "string" and (name:lower():find("loot") or name:find("ElvUI") or name:find("Ellesmere")) then
                    addons[#addons + 1] = name
                end
            end
            M:Debug("  loot related addons: %s", #addons > 0 and table.concat(addons, ", ") or "none")
        end
    end)
end
-- blocked actions (taint) are logged whenever they happen
for _, e in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
    M:On(e, function(addon, fn) M:Debug("%s: %s %s", e, tostring(addon), tostring(fn)) end)
end
if hooksecurefunc and GiveMasterLoot then
    hooksecurefunc("GiveMasterLoot", function(slot, index)
        if mmtGiving then return end   -- MMT's own: logged where it is called
        local ok, name = pcall(GetMasterLootCandidate, slot, index)
        M:Debug("GiveMasterLoot(%s, %s) by hand: %s -> %s", tostring(slot), tostring(index),
            tostring(GetLootSlotLink(slot)), ok and MMT.Repr(name and MMT.Resolve(name) or name) or "?")
    end)
end
if hooksecurefunc and StaticPopup_Show then
    hooksecurefunc("StaticPopup_Show", function(which, a1, a2)
        if type(which) == "string" and (which:find("LOOT") or which:find("BIND")) then
            M:Debug("game popup %s (%s, %s)", which, tostring(a1), tostring(a2))
        end
    end)
end
-- the game refused one of MMT's hand-outs right away ("Can't assign item to that player"):
-- that member is blocked for the item and the window is handed out once more, so the next
-- member gets it now instead of at the next opening (once per slot and window: retried)
M:On("UI_ERROR_MESSAGE", function(_, msg)
    if not (_G.LootFrame and _G.LootFrame:IsShown()) then return end
    M:Debug("game error while looting: %s", tostring(msg))
    local slot, last
    for s, p in pairs(pending) do
        if p.time and GetTime() - p.time < 1 and (not last or p.time > last.time) then slot, last = s, p end
    end
    if not slot or retried[slot] then return end
    retried[slot] = true
    local id = ItemID(last.link)
    blocked[id] = blocked[id] or {}
    blocked[id][last.key] = GetTime()
    pending[slot] = nil
    handedOut[slot] = nil
    RemoveFromSummary(last.link, last.key)
    M:Debug("give refused: %s to %s - handing out again", last.link, MMT.Repr(last.key))
    local function Again()
        if not (_G.LootFrame and _G.LootFrame:IsShown()) then return end
        if busy then C_Timer.After(0.3, Again) return end
        Distribute()
    end
    C_Timer.After(0.3, Again)
end)

M:On("LOOT_CLOSED", function()
    busy = false
    -- hand-outs still not cleared a moment after the window closed were refused by the game
    closing, pending = pending, {}
    C_Timer.After(0.3, CheckFailed)
end)

M.OnEnable = function() handledFor = nil; CheckGroup(); if mod.UpdatePassOnLoot then mod.UpdatePassOnLoot() end end
M.OnDisable = function() busy = false; if mod.UpdatePassOnLoot then mod.UpdatePassOnLoot() end end

---------------------------------------------------------------------------
-- The game's "Pass on Loot" (opt out of loot) while in a group, except on
-- the leader. MMT only switches it off again if it switched it on.
---------------------------------------------------------------------------
function mod.UpdatePassOnLoot()
    local GetOptOut = GetOptOutOfLoot or (C_PartyInfo and C_PartyInfo.GetOptOutOfLoot)
    local SetOptOut = SetOptOutOfLoot or (C_PartyInfo and C_PartyInfo.SetOptOutOfLoot)
    if not (GetOptOut and SetOptOut) then return end
    M.store.optOutSet = M.store.optOutSet or false
    local cfg = M.db
    local outsider = cfg.optOutOutsider ~= false and mod.HasOutsider()
    local want = M.enabled and cfg.optOut and IsInGroup() and not mod.KeepsRolls() and not outsider
    local now = GetOptOut() and true or false
    if want and not now then
        pcall(SetOptOut, true)
        M.store.optOutSet = true
        M:Debug("Pass on Loot on")
        if cfg.report then MMT.Print("Pass on Loot is on (this character isn't the %s).", cfg.passExcept == "FTL" and "FTL leader" or "group leader") end
    elseif not want and now and M.store.optOutSet then
        pcall(SetOptOut, false)
        M.store.optOutSet = false
        M:Debug("Pass on Loot off")
        if cfg.report then MMT.Print(outsider and "Pass on Loot is off (a player outside the team is in the group)." or "Pass on Loot is off.") end
    elseif not now then
        M.store.optOutSet = false   -- switched off elsewhere (e.g. by hand)
    end
end

local function UpdateSoon() C_Timer.After(0.5, mod.UpdatePassOnLoot) end
M:On("GROUP_ROSTER_UPDATE", UpdateSoon)
M:On("PARTY_LEADER_CHANGED", UpdateSoon)
M:On("PLAYER_ENTERING_WORLD", UpdateSoon)
M:Listen("FTL_LEADER", UpdateSoon)
-- a changed setting applies at once
MMT.OnRefresh(function() if M.db and MMT.ready then mod.UpdatePassOnLoot() end end)

---------------------------------------------------------------------------
-- For the MMT next Dashboard (core): the loot settings as quick settings
---------------------------------------------------------------------------
MMT.LootDashboard = {
    Get = function(key) return M.db[key] end,
    Set = function(key, v) M.db[key] = v MMT.Refresh() end,
    -- sets method and threshold now (the group leader only): ok, error text
    Apply = function() return mod.ApplyLootSettings(true) end,
}
