-- MMT Statistics: the data of MMT Live Statistics (LiveTracker.lua) and its
-- Session Details window (SessionDetails.lua).
--
-- Sessions: every login and /reload starts one (loading screens - instances,
-- zeppelins, ships - don't). An outsider joining the group ends the session and
-- starts a new one; that one ends (and a new one starts) when the last outsider left.
--   only team members in the group (or alone): the session counts the whole team
--   (the team members that were in the group during it); with an outsider: this
--   character only.
-- A session belongs to the day it started (also when it runs past midnight). The
-- sessions of a day stay separate until the day is over; then each character's
-- sessions of that day become one day record. The single events stay, with their
-- times. Kept for 30 days.
--
-- Store (account-wide, M.store.live):
--   days[date] = {
--     sess = { { s, e, c = char key, out = true|nil, mem = { [key] = true },
--                combat = seconds, kills, elites, quests = n,
--                agg = true|nil, win = { { s, e, mem } } (day records: the sessions) } },
--     ev   = { event, ... } }
--   event = { [1] time(), [2] kind, [3] source, [4] source name, [5] amount,
--             [6] character key, [7] item link | faction, [8] vendor price per item,
--             [9] quality, [10] 1 = equippable, [11] quest ID,
--             [12] worth per item, [13] where it came from: "A" / "V" the looter's
--             Auctionator / vendor price, "a" / "v" the recipient's (when the looter's
--             didn't arrive), [14] the counted part of a not counted money event (an
--             auction sale: price minus the item's worth when looted), [15] 1 = not
--             counted (shown only), [16] items sold (vendor visit) }
--   kind:   "m" money (copper), "i" item (count), "x" experience, "r" reputation,
--           "q" quest turned in (amount 1)
--   source: "C" corpse, "Q" quest, "G" gathered (nodes, chests, skinning, fishing), "V" vendor,
--           "T" trade, "M" mail, "A" auction house, "O" other
--   Not counted ([15]): a vendor visit (one row: the coins for everything sold - the
--   items were counted with their worth when looted), trades and mails from team
--   members (counted where they came from), auction purchases, returns and outbid
--   money. An auction sale counts only price minus the item's loot worth ([14]), when
--   MMT finds the item's loot; else it is shown only. Trades and mails from anyone
--   else count.
--
-- Each client records its own character's events and sends them to the team
-- (out of combat, every 15 seconds at most, lowest priority); every client keeps
-- the events of the whole team:
--   LSE:<packed { ev = { event without [6] } }>         this character's new events
--   LSRC:<packed { { item ID, source, name, worth, "A"|"V" }, ... }>   the sources of a
--       loot window's items and their worth by the looter (master / group loot: the item
--       reaches another character later, which may have no Auctionator)

local _, mod = ...
local MMT = MMT
local M = mod.M

local Safe, IsSecret = MMT.Safe, MMT.IsSecret
local function Plain(v) if v == nil or IsSecret(v) then return nil end return v end

mod.LIVE_DAYS = 30
local T, K, S, N, AMT, C, L, V, Q, E, QID, W, WH, CA, NC, CNT = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16
mod.EV = { T = T, K = K, S = S, N = N, A = AMT, C = C, L = L, V = V, Q = Q, E = E, QID = QID, W = W, WH = WH, CA = CA, NC = NC, CNT = CNT }
mod.SOURCE_NAMES = { C = "Corpse", Q = "Quest", G = "Gathered", V = "Vendor", T = "Trade", M = "Mail", A = "Auction", O = "Other" }

---------------------------------------------------------------------------
-- Store
---------------------------------------------------------------------------
local function Live()
    local s = mod.Store()
    if type(s.live) ~= "table" then s.live = {} end
    s.live.days = s.live.days or {}
    return s.live
end

local function Day(d)
    local days = Live().days
    local b = days[d]
    if type(b) ~= "table" then b = {} days[d] = b end
    b.sess = b.sess or {}
    b.ev = b.ev or {}
    return b
end
mod.LiveDay = function(d) local b = Live().days[d] return type(b) == "table" and b or nil end
-- the kept days, oldest first (Export.lua)
function mod.LiveDays()
    local list = {}
    for d, b in pairs(Live().days) do if type(b) == "table" then list[#list + 1] = d end end
    table.sort(list)
    return list
end

local function Cutoff()
    local t = date("*t")
    local noon = time({ year = t.year, month = t.month, day = t.day, hour = 12 })
    return date("%Y-%m-%d", noon - (mod.LIVE_DAYS - 1) * 86400)
end

local function Prune()
    local first, n = Cutoff(), 0
    for d in pairs(Live().days) do
        if d < first then Live().days[d] = nil n = n + 1 end
    end
    return n
end

-- each character's sessions of a day that is over become one day record
local function Aggregate()
    local today = date("%Y-%m-%d")
    for d, b in pairs(Live().days) do
        if d < today and type(b) == "table" and type(b.sess) == "table" then
            local byChar, order, needed = {}, {}, false
            for _, s in ipairs(b.sess) do
                local key = s.c or "?"
                if not byChar[key] then byChar[key] = {} order[#order + 1] = key end
                local list = byChar[key]
                list[#list + 1] = s
                if #list > 1 or not s.agg then needed = true end
            end
            if needed then
                local out = {}
                for _, key in ipairs(order) do
                    local r = { c = key, agg = true, win = {}, combat = 0, kills = 0, elites = 0, dur = 0 }
                    for _, s in ipairs(byChar[key]) do
                        r.s = math.min(r.s or s.s or 0, s.s or 0)
                        r.e = math.max(r.e or 0, s.e or 0)
                        r.combat = r.combat + (s.combat or 0)
                        r.kills = r.kills + (s.kills or 0)
                        r.elites = r.elites + (s.elites or 0)
                        r.dur = r.dur + (s.dur or math.max(0, (s.e or 0) - (s.s or 0)))
                        if s.win then
                            for _, w in ipairs(s.win) do r.win[#r.win + 1] = w end
                        else
                            r.win[#r.win + 1] = { s = s.s, e = s.e, mem = s.mem }
                        end
                    end
                    out[#out + 1] = r
                end
                b.sess = out
            end
        end
    end
end

---------------------------------------------------------------------------
-- The session
---------------------------------------------------------------------------
local cur, curDay          -- the running session and the day it belongs to
local combatAt             -- GetTime() this character went into combat (nil: not in combat)
local outsider = false     -- an outsider is in the group (the running session counts this character only)
local queue = {}           -- own events not sent yet
local stats = { sent = 0, received = 0, recvEvents = 0, srcSent = 0, srcReceived = 0, sessions = 0 }

local function Me() return MMT.PlayerFull() end

local function CloseCombat()
    if cur and combatAt then cur.combat = (cur.combat or 0) + math.max(0, GetTime() - combatAt) end
    combatAt = nil
end

-- the team members in the group now ({ [key] = true }) and whether an outsider is
-- in it (nil: can't tell, e.g. names hidden)
local function GroupScan()
    local keys = {}
    if not IsInGroup() then return keys, false end
    local out, unknown = false, false
    for _, unit in ipairs(MMT.GroupUnits and MMT.GroupUnits() or {}) do
        if Safe(UnitExists, unit) and not Safe(UnitIsUnit, unit, "player") then
            local _, _, key = MMT.SplitUnit(unit)
            if not key then
                unknown = true
            else
                local team = MMT.Resolve(key)
                if team then keys[team] = true else out = true end
            end
        end
    end
    if not out and unknown then return keys, nil end
    return keys, out
end

local function NewSession(why)
    local me = Me()
    if not me then return end
    if cur then
        CloseCombat()
        cur.e = time()
        cur.dur = math.max(0, cur.e - cur.s)
    end
    curDay = date("%Y-%m-%d")
    cur = { s = time(), e = time(), c = me, out = outsider or nil, mem = { [me] = true }, combat = 0, kills = 0, elites = 0 }
    if not outsider then
        local keys = GroupScan()
        for key in pairs(keys) do cur.mem[key] = true end
    end
    local list = Day(curDay).sess
    list[#list + 1] = cur
    if Safe(UnitAffectingCombat, "player") then combatAt = GetTime() end
    stats.sessions = stats.sessions + 1
    M:Debug("live statistics: new session (%s)%s", why or "?", outsider and ", outsider in the group: this character only" or "")
    if mod.OnLiveChanged then mod.OnLiveChanged(true) end
end

function mod.LiveSession() return cur, curDay end
function mod.LiveOutsider() return outsider end

-- started once the module is on (login / reload)
-- "New session" in the window: ends the running session and starts the next
function mod.LiveNewSession()
    if not cur then return end
    NewSession("started by hand")
end

function mod.LiveStart()
    if cur or not M.enabled then return end
    Prune()
    Aggregate()
    local _, out = GroupScan()
    outsider = out == true
    NewSession("login or reload")
end

local function Touch()
    if not cur then return end
    cur.e = time()
    cur.dur = math.max(0, cur.e - cur.s)
end

C_Timer.NewTicker(10, function()
    Touch()
    -- the day changed: the running session stays on its start day; old days are
    -- pruned, and the sessions of days that are over put together, at the next start
end)

M:On("PLAYER_LOGOUT", function()
    CloseCombat()
    Touch()
end)
M:On("PLAYER_REGEN_DISABLED", function() if cur and not combatAt then combatAt = GetTime() end end)
M:On("PLAYER_REGEN_ENABLED", function()
    CloseCombat()
    if next(queue) then mod.LiveSendSoon() end
end)

-- seconds in combat in the running session
function mod.LiveCombatNow()
    if not cur then return 0 end
    return (cur.combat or 0) + (combatAt and math.max(0, GetTime() - combatAt) or 0)
end

-- group changes: outsider joined / left (new session), team members joined
local function RosterCheck()
    if not cur then return end
    local keys, out = GroupScan()
    if out == nil then return end   -- can't tell now: nothing changes
    if out ~= outsider then
        outsider = out
        NewSession(out and "an outsider joined the group" or "the outsider left the group")
        return
    end
    if not outsider then
        local added = false
        for key in pairs(keys) do
            if not cur.mem[key] then cur.mem[key] = true added = true end
        end
        if added and mod.OnLiveChanged then mod.OnLiveChanged(true) end
    end
end
local rosterSoon = MMT.Coalesce(RosterCheck, 1)
M:On("GROUP_ROSTER_UPDATE", rosterSoon)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local function ItemFacts(link)
    local ok, _, _, quality, _, _, _, _, _, equipLoc, _, price = pcall(GetInfo, link)
    if not ok or quality == nil then return nil end
    local equip = type(equipLoc) == "string" and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP"
        and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" and 1 or nil
    return quality, tonumber(price) or 0, equip
end
mod.LiveItemFacts = ItemFacts

local function Changed() if mod.OnLiveChanged then mod.OnLiveChanged() end end

local function Add(ev, own)
    if not cur then return end
    local list = Day(curDay).ev
    list[#list + 1] = ev
    if own then
        queue[#queue + 1] = ev
        mod.LiveSendSoon()
    end
    Changed()
end

-- an own event; returns it
local function Record(kind, src, name, amount, extra)
    if not cur or not M.enabled then return nil end
    local ev = { time(), kind, src or "O", name, amount, Me() }
    if extra then for k, v in pairs(extra) do ev[k] = v end end
    Add(ev, true)
    return ev
end

---------------------------------------------------------------------------
-- Sources: loot windows, gathering casts, kills, quests
---------------------------------------------------------------------------
local castAt, castTarget, castSpell        -- the last spell this character cast (UNIT_SPELLCAST_SENT)
local lootOpen = false
local lootItems = {}       -- [item ID] = { s, n, t } of the open (or a recently closed) loot window
local lootMoney            -- { { s, n, share } } the coins' sources in the open loot window
local remoteSrc = {}       -- [item ID] = { s, n, t } sent by the team (LSRC)
local guidName = {}        -- [guid] = NPC name (kills of this session)
local lastKill, lastNamed  -- { name, t }
local quest                -- { id, name, t } the last quest turned in
local questTitle, questTitleAt   -- the title of the quest window (QUEST_COMPLETE)

M:On("UNIT_SPELLCAST_SENT", function(unit, target, _, spellID)
    if unit ~= "player" then return end
    castAt, castTarget, castSpell = GetTime(), Plain(target), Plain(spellID)
    if castTarget == "" then castTarget = nil end
end)

local function SpellName(id)
    if not id then return nil end
    if C_Spell and C_Spell.GetSpellName then return Plain(Safe(C_Spell.GetSpellName, id)) end
    if GetSpellInfo then return Plain(Safe(GetSpellInfo, id)) end
end
local GATHER = { "skinning", "herb gathering", "herbalism", "mining", "fishing" }
-- a gathering cast of the last few seconds: true, its target (or the spell's name)
local function GatherCast()
    if not castAt or GetTime() - castAt > 8 then return false end
    local name = SpellName(castSpell)
    local low = (name or ""):lower()
    for _, w in ipairs(GATHER) do
        if low:find(w, 1, true) then return true, castTarget or name end
    end
    return false, castTarget
end

local function RecentKill(within)
    local k = (lastNamed and GetTime() - lastNamed.t < within) and lastNamed or lastKill
    if k and GetTime() - k.t < within then return k.name end
end

local function GuidKind(guid) return type(guid) == "string" and guid:match("^(%a+)%-") or nil end

local function ItemNameFromGuid(guid)
    if C_Item and C_Item.GetItemLinkByGUID then
        local link = Plain(Safe(C_Item.GetItemLinkByGUID, guid))
        local name = type(link) == "string" and link:match("|h%[(.-)%]|h")
        if name then return name end
    end
end

-- where the loot of a slot comes from: source, name
local function SlotSource(slot)
    local guid
    if type(GetLootSourceInfo) == "function" then
        local r = { pcall(GetLootSourceInfo, slot) }
        if r[1] then guid = Plain(r[2]) end
    end
    local gather, target = GatherCast()
    local kind = GuidKind(guid)
    if kind == "GameObject" then return "G", target or "?" end
    if kind == "Item" then return "O", ItemNameFromGuid(guid) or "?" end
    if kind == "Creature" or kind == "Vehicle" then
        local name = guidName[guid] or (mod.NpcNameForGuid and mod.NpcNameForGuid(guid))
        if not name and Safe(UnitGUID, "target") == guid then name = Plain(Safe(UnitName, "target")) end
        if gather then return "G", name or target or "?" end
        return "C", name or RecentKill(30) or mod.UNKNOWN_NPC
    end
    -- no source (hidden): a gathering cast, a dead target, a kill a moment ago
    if gather then return "G", target or "?" end
    if Safe(UnitIsDead, "target") and not Safe(UnitIsPlayer, "target") then
        return "C", Plain(Safe(UnitName, "target")) or mod.UNKNOWN_NPC
    end
    local k = RecentKill(30)
    if k then return "C", k end
    if castTarget and castAt and GetTime() - castAt < 8 then return "G", castTarget end   -- e.g. "Opening" a chest
    return "O", nil
end

local function LootMethod()
    if C_PartyInfo and C_PartyInfo.GetLootMethod then
        local ok, m = pcall(C_PartyInfo.GetLootMethod)
        if ok then
            m = Plain(m)
            if type(m) == "number" and Enum and Enum.LootMethod then
                for name, v in pairs(Enum.LootMethod) do if v == m then return name:lower() end end
            end
            return m and tostring(m):lower()
        end
    end
    if type(GetLootMethod) == "function" then
        local ok, m = pcall(GetLootMethod)
        if ok then return Plain(m) end
    end
end

-- the worth of one item by this client: Auctionator's price, else the vendor price;
-- worth, "A" | "V" (nil: not known yet)
local function OwnWorth(link)
    local a = mod.AuctionPrice and mod.AuctionPrice(link)
    if a then return a, "A" end
    local q, price = ItemFacts(link)
    if q then return price or 0, "V" end
end

-- the loot window's sources. Read at LOOT_READY, before a fast-loot addon (HUF's
-- Faster Looting) takes the slots, and again at LOOT_OPENED: then only adding what
-- is still there (the slots may be gone already, the sources stay).
local readyAt
local function ScanLoot(fresh)
    lootOpen = true
    if fresh then
        wipe(lootItems)
        lootMoney = nil
    end
    local n = Plain(Safe(GetNumLootItems)) or 0
    local now, send = GetTime(), {}
    local money, byName = {}, {}
    for slot = 1, n do
        local s, name = SlotSource(slot)
        local link = Plain(Safe(GetLootSlotLink, slot))
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id and (fresh or not lootItems[id]) then
            local w, how = OwnWorth(link)
            lootItems[id] = { s = s, n = name, t = now, w = w, how = how }
            if #send < 10 then send[#send + 1] = { id, s, name, w, how } end
        end
        local kind = Plain(Safe(GetLootSlotType, slot))
        if kind == (Enum and Enum.LootSlotType and Enum.LootSlotType.Money or 2) then
            -- coins: by what each corpse had
            local r = type(GetLootSourceInfo) == "function" and { pcall(GetLootSourceInfo, slot) } or {}
            local found = false
            if r[1] then
                for i = 2, #r, 2 do
                    local guid, amount = Plain(r[i]), Plain(r[i + 1])
                    local nm = guid and (guidName[guid] or (mod.NpcNameForGuid and mod.NpcNameForGuid(guid)))
                    local key = (nm or name or "?")
                    local e = byName[key]
                    if not e then e = { s = s, n = nm or name, share = 0 } byName[key] = e money[#money + 1] = e end
                    e.share = e.share + (tonumber(amount) or 0)
                    found = true
                end
            end
            if not found then money[#money + 1] = { s = s, n = name, share = 0 } end
        end
    end
    if #money > 0 and (fresh or not lootMoney) then lootMoney = money end
    if #send == 0 then return end
    -- master / group loot: the items may go to another character, which doesn't know where they came from
    local method = LootMethod()
    if #send > 0 and IsInGroup() and M.db.liveShare ~= false and method and (method:find("master") or method:find("group")
        or method:find("need")) then
        stats.srcSent = stats.srcSent + 1
        MMT.SendToTeam("LSRC:" .. MMT.Pack(MMT.Serialize(send)), true, "NORMAL")
    end
end
M:On("LOOT_READY", function()
    readyAt = GetTime()
    ScanLoot(true)
end)
M:On("LOOT_OPENED", function()
    -- right after LOOT_READY: the same loot, keep what was read then
    ScanLoot(not (readyAt and GetTime() - readyAt < 2))
end)
M:On("LOOT_CLOSED", function()
    lootOpen = false
    local now = GetTime()
    for _, e in pairs(lootItems) do e.t = now end
    C_Timer.After(3, function() if not lootOpen then lootMoney = nil end end)
end)

local function ItemSource(link)
    local id = tonumber(link:match("item:(%d+)"))
    if not id then return "O", nil end
    local now = GetTime()
    local e = lootItems[id]
    if e and (lootOpen or now - e.t < 15) then return e.s, e.n, e.w, e.how end
    e = remoteSrc[id]
    if e and now - e.t < 180 then return e.s, e.n, e.w, e.how end
    local gather, target = GatherCast()
    if gather then return "G", target end
    return "O", nil
end

-- kills (Kills.lua)
-- Elites: the classification of the dead NPC. Instances hide names and GUIDs in
-- combat, so it is remembered by GUID whenever both can be read (nameplates,
-- targets, mouseover, the group's targets), read from the target the moment it
-- dies, and else taken from the name. Still unknown inside a dungeon or raid:
-- elite (nearly all of their NPCs are).
local clsByGuid = {}       -- [guid] = classification
local deathCls = {}        -- { { t, cls, used } } targets that died a moment ago
local unknownKills = {}    -- { { t, elite } } kills counted as an unknown NPC (renamed later)
local ELITE = { elite = true, rareelite = true, worldboss = true }
local elitesBy = { guid = 0, death = 0, name = 0, instance = 0, normal = 0 }

local function SeeClass(unit)
    if not Safe(UnitExists, unit) or Safe(UnitIsPlayer, unit) then return end
    local guid, cls = Plain(Safe(UnitGUID, unit)), Plain(Safe(UnitClassification, unit))
    if type(guid) == "string" and type(cls) == "string" then clsByGuid[guid] = cls end
end
M:On("NAME_PLATE_UNIT_ADDED", function(unit) if type(unit) == "string" then SeeClass(unit) end end)
M:On("PLAYER_TARGET_CHANGED", function() SeeClass("target") end)
M:On("UPDATE_MOUSEOVER_UNIT", function() SeeClass("mouseover") end)
M:On("PLAYER_SOFT_ENEMY_CHANGED", function() SeeClass("softenemy") end)
M:On("UNIT_TARGET", function(unit)
    if type(unit) == "string" and (unit:match("^party%d$") or unit:match("^raid%d+$")) then SeeClass(unit .. "target") end
end)

-- Kills.lua: the target died (before its kill is counted)
function mod.SessionTargetDied()
    local cls = Plain(Safe(UnitClassification, "target"))
    local now = GetTime()
    for i = #deathCls, 1, -1 do if now - deathCls[i].t > 8 then table.remove(deathCls, i) end end
    if type(cls) == "string" then deathCls[#deathCls + 1] = { t = now, cls = cls } end
end

local function InGroupInstance()
    local inside, kind = Safe(IsInInstance)
    return inside and (kind == "party" or kind == "raid")
end

-- is the kill an elite: true / false, and where that came from
local function KillIsElite(name, guid)
    local cls = guid and clsByGuid[guid]
    if cls then return ELITE[cls] or false, "guid" end
    local now = GetTime()
    for _, d in ipairs(deathCls) do
        if not d.used and now - d.t <= 8 then d.used = true return ELITE[d.cls] or false, "death" end
    end
    cls = name and name ~= mod.UNKNOWN_NPC and mod.NpcClassification and mod.NpcClassification(name)
    if cls then return ELITE[cls] or false, "name" end
    if InGroupInstance() then return true, "instance" end
    return false, "normal"
end

function mod.SessionKill(name, guid)
    if not cur or not name then return end
    cur.kills = (cur.kills or 0) + 1
    local elite, from = KillIsElite(name, guid)
    if elite then cur.elites = (cur.elites or 0) + 1 elitesBy[from] = elitesBy[from] + 1 end
    if name == mod.UNKNOWN_NPC then unknownKills[#unknownKills + 1] = { t = GetTime(), elite = elite } end
    if guid then guidName[guid] = name end
    lastKill = { name = name, t = GetTime() }
    if name ~= mod.UNKNOWN_NPC then lastNamed = lastKill end
    Changed()
end

-- an unknown kill got its name: events of the last seconds get it too
function mod.SessionRename(old, new, guid)
    if not cur or not new then return end
    -- its elite count: from the name now, unless it counted as one already
    local u = table.remove(unknownKills, 1)
    local cls = mod.NpcClassification and mod.NpcClassification(new)
    if ELITE[cls or ""] and not (u and u.elite) then cur.elites = (cur.elites or 0) + 1 end
    if guid then guidName[guid] = new end
    local list = Day(curDay).ev
    local limit = time() - 15
    for i = #list, math.max(1, #list - 40), -1 do
        local ev = list[i]
        if ev[T] < limit then break end
        if ev[N] == old and ev[C] == Me() then ev[N] = new end
    end
    if lastKill and lastKill.name == old then lastKill.name = new lastNamed = lastKill end
    Changed()
end

-- experience of a kill (Kills.lua: "X dies, you gain N experience.")
function mod.SessionKillXP(name, xp)
    if not xp or xp <= 0 then return end
    Record("x", "C", name or mod.UNKNOWN_NPC, xp)
end

-- looted coins (Money.lua): shared by the corpses of the loot window, else the
-- last kill (the share of a group's loot, instances that hide the corpse)
function mod.SessionLootMoney(copper)
    if not copper or copper <= 0 then return end
    local list = lootMoney
    if not list then
        local k = RecentKill(30)
        list = { { s = k and "C" or "O", n = k, share = 0 } }
    end
    local total = 0
    for _, e in ipairs(list) do total = total + (e.share or 0) end
    local given = 0
    for i, e in ipairs(list) do
        local part
        if i == #list then part = copper - given
        elseif total > 0 then part = math.floor(copper * e.share / total)
        else part = math.floor(copper / #list) end
        given = given + part
        if part > 0 then Record("m", e.s, e.n, part) end
    end
end

-- quests
M:On("QUEST_COMPLETE", function()
    local t = Plain(Safe(GetTitleText))
    if type(t) == "string" and t ~= "" then questTitle, questTitleAt = t, GetTime() end
end)
local function QuestName(id)
    if questTitle and questTitleAt and GetTime() - questTitleAt < 30 then return questTitle end
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local t = Plain(Safe(C_QuestLog.GetTitleForQuestID, id))
        if type(t) == "string" and t ~= "" then return t end
    end
    local q = mod.Quests and mod.Quests()
    q = q and q[id]
    return q and q.n or ("Quest " .. tostring(id))
end
M:On("QUEST_TURNED_IN", function(questID, xp, money)
    questID = Plain(questID)
    if type(questID) ~= "number" then return end
    local name = QuestName(questID)
    questTitle = nil
    quest = { id = questID, name = name, t = GetTime() }
    Record("q", "Q", name, 1, { [QID] = questID })
    xp, money = tonumber(Plain(xp)) or 0, tonumber(Plain(money)) or 0
    if xp > 0 then Record("x", "Q", name, xp, { [QID] = questID }) end
    if money > 0 then Record("m", "Q", name, money, { [QID] = questID }) end
end)
local function RecentQuest(within)
    if quest and math.abs(GetTime() - quest.t) <= within then return quest.name end
end

-- items: "You receive loot: ..." (looted, also handed over by the master looter)
-- and "You receive item: ..." (quest rewards; vendor, mail and trade are no loot)
local patterns
local function Patterns()
    if patterns then return patterns end
    patterns = {}
    local function P(key, pushed)
        local fmt = _G[key]
        if type(fmt) ~= "string" then return end
        local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)")
        patterns[#patterns + 1] = { "^" .. p .. "$", pushed }
    end
    P("LOOT_ITEM_SELF_MULTIPLE") P("LOOT_ITEM_SELF")
    P("LOOT_ITEM_PUSHED_SELF_MULTIPLE", true) P("LOOT_ITEM_PUSHED_SELF", true)
    return patterns
end

local function FillItem(ev, link, tries)
    local q, price, equip = ItemFacts(link)
    if q then
        ev[Q], ev[V], ev[E] = q, price, equip
        -- no worth from the looter: this client's (lower case: the recipient's)
        if ev[W] == nil then
            local w, how = OwnWorth(link)
            if w then ev[W], ev[WH] = w, how:lower() end
        end
        Changed()
        return
    end
    if (tries or 0) >= 3 then return end
    local id = tonumber(link:match("item:(%d+)"))
    if id and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    C_Timer.After(1, function() FillItem(ev, link, (tries or 0) + 1) end)
end

M:On("CHAT_MSG_LOOT", function(text)
    if not cur or type(text) ~= "string" or IsSecret(text) then return end
    for _, p in ipairs(Patterns()) do
        local item, count = text:match(p[1])
        if item then
            -- the whole link with its name (newer clients colour it "|cnIQ3:", not "|cffxxxxxx")
            local link = item:match("(|c[^|]*|Hitem:.-|h%[.-%]|h|r)") or item:match("(|Hitem:.-|h%[.-%]|h)")
                or item:match("(|Hitem:.-|h)")
            if not link then return end
            local s, name, w, how
            if p[2] then
                -- pushed: a quest reward, else nothing bought or sent
                local qn = RecentQuest(3) or (questTitle and questTitleAt and GetTime() - questTitleAt < 10 and questTitle)
                if qn then s, name = "Q", qn
                elseif mod.RecentWindow and (mod.RecentWindow("merchant") or mod.RecentWindow("mail")
                    or mod.RecentWindow("trade") or mod.RecentWindow("auction") or mod.RecentWindow("guildbank")) then return
                else s, name, w, how = ItemSource(link) end
            else
                s, name, w, how = ItemSource(link)
            end
            local ev = Record("i", s, name, tonumber(count) or 1, { [L] = link, [W] = w, [WH] = how })
            if ev then FillItem(ev, link) end
            return
        end
    end
end)

-- reputation: "Reputation with X increased by N." - a quest turned in a moment
-- before / after, else a kill a moment before, else other
local repPats
local function RepPatterns()
    if repPats then return repPats end
    repPats = {}
    -- (the bonus variants start the same way: the plain ones match them too)
    for _, key in ipairs({ "FACTION_STANDING_INCREASED", "FACTION_STANDING_DECREASED" }) do
        local fmt = _G[key]
        if type(fmt) == "string" then
            local si, di = fmt:find("%s", 1, true), fmt:find("%d", 1, true)
            if si and di then
                local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(.-)", 1):gsub("%%d", "(%%d+)", 1)
                repPats[#repPats + 1] = { "^" .. p, di < si, key == "FACTION_STANDING_DECREASED" }
            end
        end
    end
    return repPats
end
mod.LiveRepPatterns = RepPatterns   -- (tests)

M:On("CHAT_MSG_COMBAT_FACTION_CHANGE", function(text)
    if not cur or type(text) ~= "string" or IsSecret(text) then return end
    for _, p in ipairs(RepPatterns()) do
        local a, b = text:match(p[1])
        if a then
            local faction, amount = a, b
            if p[2] then faction, amount = b, a end
            amount = tonumber(amount)
            if not amount then return end
            if p[3] then amount = -amount end
            local at = GetTime()
            C_Timer.After(1, function()
                local s, name = "O", nil
                local qn = quest and math.abs(quest.t - at) <= 2 and quest.name
                if qn then s, name = "Q", qn
                else
                    local k = (lastKill and at - lastKill.t >= -0.5 and at - lastKill.t <= 3) and lastKill.name
                    if k then s, name = "C", k end
                end
                Record("r", s, name, amount, { [L] = faction })
            end)
            return
        end
    end
end)

-- exploring: "Discovered X: N experience gained"
local explorePat
M:On("CHAT_MSG_SYSTEM", function(text)
    if not cur or type(text) ~= "string" or IsSecret(text) then return end
    if explorePat == nil then
        local fmt = ERR_ZONE_EXPLORED_XP
        explorePat = type(fmt) == "string" and ("^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
            :gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)")) or false
    end
    if not explorePat then return end
    local zone, xp = text:match(explorePat)
    xp = tonumber(xp)
    if xp and xp > 0 then Record("x", "O", zone, xp) end
end)

---------------------------------------------------------------------------
-- Vendor visits, trades and mail
---------------------------------------------------------------------------
-- a team member's key, else the plain name
local function WhoKey(name)
    if type(name) ~= "string" or name == "" then return nil, false end
    local key = MMT.Resolve and MMT.Resolve(name)
    if key then return key, true end
    return name, false
end
mod.LiveWho = function(n)   -- shown name of a trade / mail partner (a team key: its privacy name)
    if type(n) ~= "string" then return nil end
    local key = MMT.Resolve and MMT.Resolve(n)
    if key and MMT.ShownName then return MMT.ShownName(key) end
    return n
end

-- bag contents: [item ID] = count
local function BagCounts()
    local out = {}
    local GetSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
    local GetInfo = C_Container and C_Container.GetContainerItemInfo
    -- (the reagent bag too: MMT.BAGS is the last equipped bag)
    for bag = 0, (MMT.BAGS or NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
        for slot = 1, (Safe(GetSlots, bag) or 0) do
            local info = GetInfo and Safe(GetInfo, bag, slot)
            if type(info) == "table" and info.itemID then
                out[info.itemID] = (out[info.itemID] or 0) + (info.stackCount or 1)
            end
        end
    end
    return out
end

-- one row per vendor visit: the coins for everything sold, how many items (not counted)
local visit
M:On("MERCHANT_SHOW", function()
    if not cur then return end
    visit = { name = Plain(Safe(UnitName, "npc")), bags = BagCounts(), copper = 0 }
end)
function mod.SessionVendorMoney(copper)   -- Money.lua: "Vendor sales"
    if visit and copper and copper > 0 then visit.copper = visit.copper + copper end
end
M:On("MERCHANT_CLOSED", function()
    local v = visit
    visit = nil
    if not v or v.copper <= 0 then return end
    local now, sold = BagCounts(), 0
    for id, n in pairs(v.bags) do sold = sold + math.max(0, n - (now[id] or 0)) end
    Record("m", "V", v.name, v.copper, { [NC] = 1, [CNT] = sold })
end)

-- trades: what the partner put in, once the trade is complete (a team member's: not counted)
local trade
local function TradeSnapshot()
    if not trade then return end
    local items = {}
    for i = 1, (MAX_TRADABLE_ITEMS or 6) do
        local link = Plain(Safe(GetTradeTargetItemLink, i))
        if type(link) == "string" then
            local _, _, n = Safe(GetTradeTargetItemInfo, i)
            items[#items + 1] = { link = link, n = tonumber(n) or 1 }
        end
    end
    trade.items = items
    trade.money = tonumber(Plain(Safe(GetTargetTradeMoney))) or 0
end
M:On("TRADE_SHOW", function()
    if not cur then return end
    local _, _, key = MMT.SplitUnit("npc")
    local who, team = WhoKey(key or Plain(Safe(UnitName, "npc")))
    trade = { who = who, team = team, items = {}, money = 0 }
end)
M:On("TRADE_TARGET_ITEM_CHANGED", TradeSnapshot)
M:On("TRADE_MONEY_CHANGED", TradeSnapshot)
M:On("TRADE_ACCEPT_UPDATE", TradeSnapshot)
M:On("TRADE_CLOSED", function()
    local t = trade
    C_Timer.After(2, function() if trade == t then trade = nil end end)
end)
M:On("UI_INFO_MESSAGE", function(_, msg)
    if not trade or Plain(msg) ~= ERR_TRADE_COMPLETE then return end
    local t = trade
    trade = nil
    local nc = t.team and 1 or nil
    for _, it in ipairs(t.items) do
        local ev = Record("i", "T", t.who, it.n, { [L] = it.link, [NC] = nc })
        if ev then FillItem(ev, it.link) end
    end
    if t.money > 0 then Record("m", "T", t.who, t.money, { [NC] = nc }) end
end)

-- mail: what is taken out of the mailbox
local AH_SUBJECTS
local function AHSubject(subject)
    if not AH_SUBJECTS then
        AH_SUBJECTS = {}
        for key, kind in pairs({ AUCTION_SOLD_MAIL_SUBJECT = "sold", AUCTION_WON_MAIL_SUBJECT = "bought",
            AUCTION_EXPIRED_MAIL_SUBJECT = "returned", AUCTION_REMOVED_MAIL_SUBJECT = "returned", AUCTION_OUTBID_MAIL_SUBJECT = "outbid" }) do
            local fmt = _G[key]
            if type(fmt) == "string" then
                AH_SUBJECTS[#AH_SUBJECTS + 1] = { "^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%d?%$?s", "(.+)"), kind }
            end
        end
    end
    if type(subject) ~= "string" then return nil end
    for _, p in ipairs(AH_SUBJECTS) do
        local item = subject:match(p[1])
        if item then return p[2], item end
    end
end

-- an item's worth per item when it was looted (the newest loot of it): for auction sales
local function LootWorthPerItem(itemName)
    local days = mod.LiveDays()
    local me = Me()
    for i = #days, 1, -1 do
        local list = Live().days[days[i]].ev or {}
        for j = #list, 1, -1 do
            local ev = list[j]
            if ev[K] == "i" and not ev[NC] and ev[C] == me and type(ev[L]) == "string" and ev[L]:match("%[(.-)%]") == itemName then
                local w = mod.LiveItemWorth(ev)
                if w then return w / math.max(1, ev[AMT] or 1) end
            end
        end
    end
end

-- a mail's sender, subject, money, attachments (GetInboxHeaderInfo has more returns than Safe passes on)
local function Header(index)
    local ok, _, _, sender, subject, money, _, _, hasItem = pcall(GetInboxHeaderInfo, index)
    if not ok then return nil end
    return Plain(sender), Plain(subject), tonumber(Plain(money)) or 0, tonumber(Plain(hasItem)) or 0
end

-- what a mail is: kind ("sold", "bought", "returned", "outbid" or nil), its item name, the
-- sender (team key or name), team (true: a team member's)
local function MailKind(index)
    local sender, subject = Header(index)
    local invoice, itemName = Safe(GetInboxInvoiceInfo, index)
    local kind, item = AHSubject(subject)
    invoice = Plain(invoice)
    if invoice == "seller" then kind = "sold" elseif invoice == "buyer" then kind = "bought" end
    item = Plain(itemName) or item
    if kind then return kind, item end
    local who, team = WhoKey(sender)
    return nil, nil, who or "?", team
end

local taken = {}   -- [mail index .. attachment] = GetTime(): (a click twice in a row)
local function Once(key)
    local now = GetTime()
    if taken[key] and now - taken[key] < 2 then return false end
    taken[key] = now
    return true
end

local function MailMoney(index)
    if not cur then return end
    local _, _, money = Header(index)
    money = money or 0
    if money <= 0 or not Once(index .. ":m") then return end
    local kind, item, who, team = MailKind(index)
    if kind == "sold" then
        -- counted: the price minus the item's worth when looted (when found)
        local count = tonumber(type(item) == "string" and item:match("%((%d+)%)%s*$")) or 1
        local plain = type(item) == "string" and item:gsub("%s*%(%d+%)%s*$", "") or item
        local per = plain and LootWorthPerItem(plain)
        Record("m", "A", "Sold: " .. tostring(item or "?"), money, { [NC] = 1, [CA] = per and (money - math.floor(per * count)) or nil })
    elseif kind then
        Record("m", "A", (kind == "outbid" and "Outbid: " or "Auction: ") .. tostring(item or "?"), money, { [NC] = 1 })
    else
        Record("m", "M", who, money, { [NC] = team and 1 or nil })
    end
end

local function MailItem(index, attach)
    if not cur or not Once(index .. ":" .. attach) then return end
    local link = Plain(Safe(GetInboxItemLink, index, attach))
    if type(link) ~= "string" then return end
    local _, _, _, count = Safe(GetInboxItem, index, attach)
    count = tonumber(Plain(count)) or 1
    local kind, item, who, team = MailKind(index)
    local ev
    if kind then
        ev = Record("i", "A", kind == "bought" and "Bought" or "Returned", count, { [L] = link, [NC] = 1 })
    else
        ev = Record("i", "M", who, count, { [L] = link, [NC] = team and 1 or nil })
    end
    if ev then FillItem(ev, link) end
end

-- (the hooks run as the client asks the server; the mail's data is still there)
if type(TakeInboxMoney) == "function" then hooksecurefunc("TakeInboxMoney", function(i) pcall(MailMoney, i) end) end
if type(TakeInboxItem) == "function" then hooksecurefunc("TakeInboxItem", function(i, a) pcall(MailItem, i, a or 1) end) end
if type(AutoLootMailItem) == "function" then
    hooksecurefunc("AutoLootMailItem", function(i)
        local _, _, _, hasItem = Header(i)
        local n = hasItem or 0
        for a = 1, (ATTACHMENTS_MAX_RECEIVE or 12) do
            if n <= 0 then break end
            if Plain(Safe(GetInboxItemLink, i, a)) then pcall(MailItem, i, a) n = n - 1 end
        end
        pcall(MailMoney, i)
    end)
end

---------------------------------------------------------------------------
-- Team
---------------------------------------------------------------------------
local sending = false
local function Send()
    sending = false
    if #queue == 0 then return end
    if M.db.liveShare == false then wipe(queue) return end
    if InCombatLockdown() then return end   -- PLAYER_REGEN_ENABLED sends them
    local out = {}
    for i, ev in ipairs(queue) do
        if i > 60 then break end
        local e = {}
        for k, v in pairs(ev) do if k ~= C then e[k] = v end end
        out[#out + 1] = e
    end
    for _ = 1, #out do table.remove(queue, 1) end
    stats.sent = stats.sent + 1
    MMT.SendLong("LSE:" .. MMT.Pack(MMT.Serialize({ ev = out })), nil, "BULK")
    if #queue > 0 then mod.LiveSendSoon() end
end
function mod.LiveSendSoon()
    if sending then return end
    sending = true
    C_Timer.After(15, Send)
end

M:Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or MMT.IsSelf(key) then return end
    local body = text:match("^LSE:(.*)$")
    if body then
        if not cur then return end
        local plain = MMT.Unpack(body)
        local t = plain and MMT.Deserialize(plain)
        if type(t) ~= "table" or type(t.ev) ~= "table" then return end
        local list, n = Day(curDay).ev, 0
        for _, e in ipairs(t.ev) do
            if type(e) == "table" and type(e[T]) == "number" and type(e[K]) == "string" and type(e[AMT]) == "number" then
                e[C] = key
                list[#list + 1] = e
                n = n + 1
            end
        end
        stats.received, stats.recvEvents = stats.received + 1, stats.recvEvents + n
        if n > 0 then Changed() end
        return
    end
    body = text:match("^LSRC:(.*)$")
    if body then
        local plain = MMT.Unpack(body)
        local t = plain and MMT.Deserialize(plain)
        if type(t) ~= "table" then return end
        local now = GetTime()
        for _, r in ipairs(t) do
            if type(r) == "table" and type(r[1]) == "number" and type(r[2]) == "string" then
                local e = { s = r[2], n = type(r[3]) == "string" and r[3] or nil, t = now,
                    w = type(r[4]) == "number" and r[4] or nil, how = (r[5] == "A" or r[5] == "V") and r[5] or nil }
                remoteSrc[r[1]] = e
                -- an item that got here first: the looter's source and worth now
                if cur then
                    local list, me, limit = Day(curDay).ev, Me(), time() - 120
                    for i = #list, math.max(1, #list - 60), -1 do
                        local ev = list[i]
                        if ev[T] < limit then break end
                        if ev[K] == "i" and ev[C] == me and type(ev[L]) == "string" and tonumber(ev[L]:match("item:(%d+)")) == r[1] then
                            if e.w and (ev[W] == nil or (type(ev[WH]) == "string" and ev[WH]:match("%l"))) then ev[W], ev[WH] = e.w, e.how end
                            if ev[S] == "O" and not ev[N] then ev[S], ev[N] = e.s, e.n end
                        end
                    end
                end
            end
        end
        stats.srcReceived = stats.srcReceived + 1
    end
end)

---------------------------------------------------------------------------
-- Reading: periods and sums
---------------------------------------------------------------------------
-- a period: { day, wins = { { s, e, mem } }, rec = session record, live = true|nil }
function mod.LiveCurrentPeriod()
    if not cur then return nil end
    return { day = curDay, wins = { { s = cur.s, e = math.huge, mem = cur.mem } }, rec = cur, live = true }
end

-- the periods to pick from (newest first): the running session, this character's
-- other sessions of the running session's day, then the days before
-- { { key, text, period } }
function mod.LivePeriods()
    local out, me = {}, Me()
    local function Hm(t) return date("%H:%M", t) end
    if cur then out[#out + 1] = { key = "cur", text = "Current session (since " .. Hm(cur.s) .. ")", period = mod.LiveCurrentPeriod() } end
    local days = {}
    for d in pairs(Live().days) do days[#days + 1] = d end
    table.sort(days, function(a, b) return a > b end)
    for _, d in ipairs(days) do
        local b = Live().days[d]
        local own = {}
        for _, s in ipairs(b.sess or {}) do if s.c == me and s ~= cur then own[#own + 1] = s end end
        table.sort(own, function(x, y) return (x.s or 0) > (y.s or 0) end)
        for _, s in ipairs(own) do
            local p = { day = d, rec = s, wins = s.win or { { s = s.s, e = s.e, mem = s.mem } } }
            local text
            if s.agg then
                text = date("%a %d %b", s.s or 0) .. " (day)"
            else
                text = (d == curDay and "Today" or date("%a %d %b", s.s or 0)) .. " " .. Hm(s.s or 0) .. "-" .. Hm(s.e or s.s or 0)
                    .. (s.out and " (with an outsider)" or "")
            end
            out[#out + 1] = { key = d .. ":" .. tostring(s.s), text = text, period = p }
        end
        if #own == 0 and #(b.ev or {}) > 0 and d ~= curDay then
            -- events of the team only (this character didn't play that day)
            out[#out + 1] = { key = d .. ":team", text = d .. " (team only)", period = { day = d, wins = { { s = 0, e = math.huge } } } }
        end
    end
    return out
end

local function InPeriod(p, ev)
    for _, w in ipairs(p.wins) do
        if ev[T] >= (w.s or 0) - 2 and ev[T] <= (w.e or math.huge) + 5 and (not w.mem or w.mem[ev[C]]) then return true end
    end
    return false
end

-- the period's events, oldest first; filter(ev) optional
function mod.LiveEvents(p, filter)
    local out = {}
    if not p then return out end
    local b = Live().days[p.day]
    if type(b) ~= "table" then return out end
    for _, ev in ipairs(b.ev or {}) do
        if InPeriod(p, ev) and (not filter or filter(ev)) then out[#out + 1] = ev end
    end
    return out
end

-- the characters the period counts: { key, ... }
function mod.LivePeriodChars(p)
    local seen, out = {}, {}
    for _, w in ipairs(p and p.wins or {}) do
        for key in pairs(w.mem or {}) do if not seen[key] then seen[key] = true out[#out + 1] = key end end
    end
    return out
end

-- Auctionator's price of an item, if it is loaded and knows one
function mod.AuctionPrice(link)
    local A = rawget(_G, "Auctionator")
    local api = type(A) == "table" and type(A.API) == "table" and A.API.v1
    if type(api) ~= "table" or type(api.GetAuctionPriceByItemLink) ~= "function" then return nil end
    local ok, p = pcall(api.GetAuctionPriceByItemLink, "MMT", link)
    if ok and type(p) == "number" and p > 0 then return p end
end
function mod.AuctionatorLoaded()
    local A = rawget(_G, "Auctionator")
    return type(A) == "table" and type(A.API) == "table" and type(A.API.v1) == "table"
end

-- an item event's quality, vendor price per item and equippable flag (filled in
-- when the item info arrives late)
-- a link without its name (1.5.8 saved some like that): the full link from the item info
local function FullLink(ev)
    local link = ev[L]
    if type(link) ~= "string" or link:find("|h%[") then return end
    local item = link:match("(item:[^|]+)")
    if not item then return end
    local ok, _, full = pcall(GetInfo, item)
    if ok and type(full) == "string" and full:find("|h%[") then ev[L] = full end
end

function mod.LiveItemOf(ev)
    FullLink(ev)
    if ev[Q] == nil and ev[L] then
        local q, price, equip = ItemFacts(ev[L])
        if q then ev[Q], ev[V], ev[E] = q, price, equip end
    end
    return ev[Q], ev[V] or 0, ev[E]
end

-- worth of an item event: greys their vendor price; other items the looter's worth
-- (its Auctionator price, else the vendor price), else the recipient's, else this
-- client's Auctionator / vendor price (nil: unknown); second value: "vendor" |
-- "auction", third: true when it is the looter's
function mod.LiveItemWorth(ev)
    local q, price = mod.LiveItemOf(ev)
    local n = ev[AMT] or 1
    if q == 0 then return price * n, "vendor" end
    if type(ev[W]) == "number" then
        local how = type(ev[WH]) == "string" and ev[WH] or "V"
        return ev[W] * n, how:upper() == "A" and "auction" or "vendor", how == "A" or how == "V"
    end
    local a = ev[L] and mod.AuctionPrice(ev[L])
    if a then return a * n, "auction" end
    if q then return price * n, "vendor" end
    return nil
end

-- the sums the live window shows
function mod.LiveSummary(p)
    local t = { dur = 0, combat = 0, kills = 0, elites = 0, quests = 0, xp = 0, xpQ = 0, xpC = 0, rep = 0, repQ = 0, repC = 0,
        gold = 0, goldQ = 0, goldC = 0, goldAH = 0, goldTM = 0, goldNC = 0, itemsNC = 0, itemV = 0, items = 0, commons = 0, commonV = 0, greys = 0, greyV = 0, rares = 0, rareV = 0, epics = 0, epicV = 0, chars = 0 }
    if not p then return t end
    local r = p.rec
    if p.live then
        t.dur = time() - cur.s
        t.combat = mod.LiveCombatNow()
    elseif r then
        t.dur = r.dur or math.max(0, (r.e or 0) - (r.s or 0))
        t.combat = r.combat or 0
    end
    if r then t.kills, t.elites = r.kills or 0, r.elites or 0 end
    local questBy = {}   -- [quest ID] = { [char] = n }: a quest the team turned in together counts once
    for _, ev in ipairs(mod.LiveEvents(p)) do
        local k, a = ev[K], ev[AMT] or 0
        if k == "x" then
            t.xp = t.xp + a
            if ev[S] == "Q" then t.xpQ = t.xpQ + a elseif ev[S] == "C" then t.xpC = t.xpC + a end
        elseif k == "r" then
            t.rep = t.rep + a
            if ev[S] == "Q" then t.repQ = t.repQ + a elseif ev[S] == "C" then t.repC = t.repC + a end
        elseif k == "m" and ev[NC] then
            -- shown only (vendor visits, the team's trades and mails, ...): an auction sale's difference counts
            t.goldNC = t.goldNC + a
            if type(ev[CA]) == "number" then t.gold = t.gold + ev[CA] t.goldAH = t.goldAH + ev[CA] end
        elseif k == "m" then
            t.gold = t.gold + a
            if ev[S] == "Q" then t.goldQ = t.goldQ + a elseif ev[S] == "C" then t.goldC = t.goldC + a
            elseif ev[S] == "T" or ev[S] == "M" then t.goldTM = t.goldTM + a end
        elseif k == "i" and ev[NC] then
            t.itemsNC = t.itemsNC + a
        elseif k == "q" then
            local id = ev[QID] or ev[N] or "?"
            questBy[id] = questBy[id] or {}
            questBy[id][ev[C] or "?"] = (questBy[id][ev[C] or "?"] or 0) + 1
        elseif k == "i" then
            t.items = t.items + a
            local q, price = mod.LiveItemOf(ev)
            if q == 0 then
                t.greys = t.greys + a
                t.greyV = t.greyV + price * a
                t.itemV = t.itemV + price * a
            else
                local w = mod.LiveItemWorth(ev) or 0
                t.itemV = t.itemV + w
                if q == 3 then t.rares, t.rareV = t.rares + a, t.rareV + w
                elseif q == 4 then t.epics, t.epicV = t.epics + a, t.epicV + w
                else t.commons, t.commonV = t.commons + a, t.commonV + w end   -- white, green (and better than epic)
            end
        end
    end
    for _, byChar in pairs(questBy) do
        local most = 0
        for _, n in pairs(byChar) do most = math.max(most, n) end
        t.quests = t.quests + most
    end
    t.chars = #mod.LivePeriodChars(p)
    return t
end

---------------------------------------------------------------------------
-- /mmt debug
---------------------------------------------------------------------------
function mod.LiveReport(add)
    local days, events, sess, own = 0, 0, 0, 0
    local me = Me()
    for _, b in pairs(Live().days) do
        days = days + 1
        events = events + #(b.ev or {})
        sess = sess + #(b.sess or {})
        for _, ev in ipairs(b.ev or {}) do if ev[C] == me then own = own + 1 end end
    end
    local members = 0
    for _ in pairs(cur and cur.mem or {}) do members = members + 1 end
    add(("  live statistics: session since %s (%s, %d %s), %d kills (%d elites), combat %ds; store: %d days, %d sessions, %d events (%d own); queue %d; sent %d (sources %d), received %d with %d events (sources %d); Auctionator %s"):format(
        cur and date("%H:%M:%S", cur.s) or "-", outsider and "outsider in the group: own only" or "team",
        members, members == 1 and "character" or "characters", cur and cur.kills or 0, cur and cur.elites or 0,
        math.floor(mod.LiveCombatNow()), days, sess, events, own, #queue, stats.sent, stats.srcSent, stats.received,
        stats.recvEvents, stats.srcReceived, mod.AuctionatorLoaded() and "yes" or "no"))
    add(("    elites by: guid %d, target death %d, name %d, in an instance %d"):format(elitesBy.guid, elitesBy.death, elitesBy.name, elitesBy.instance))
    -- items per character in the running session (count / worth): greys, others
    local per = {}
    for _, ev in ipairs(mod.LiveEvents(mod.LiveCurrentPeriod(), function(e) return e[K] == "i" end)) do
        local key = ev[C] or "?"
        local r = per[key] or { g = 0, gv = 0, o = 0, ov = 0, u = 0 }
        per[key] = r
        local q, price = mod.LiveItemOf(ev)
        local a = ev[AMT] or 1
        if q == nil then r.u = r.u + a
        elseif q == 0 then r.g, r.gv = r.g + a, r.gv + price * a
        else r.o, r.ov = r.o + a, r.ov + (mod.LiveItemWorth(ev) or 0) end
    end
    for key, r in pairs(per) do
        add(("    items %s: greys %d / %s, others %d / %s%s"):format(MMT.Repr(key), r.g, mod.Money(r.gv), r.o, mod.Money(r.ov),
            r.u > 0 and (", %d without item info"):format(r.u) or ""))
    end
end
