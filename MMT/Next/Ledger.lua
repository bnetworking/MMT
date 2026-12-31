-- MMT next: the ledger - one detailed record of everything a character gains or
-- loses, running in the background next to the old Statistics (which stay as
-- they are). The MMT next statistics are built on it. It needs no module: kills come from
-- Kills.lua, characters / accounts / craft cooldowns from Data.lua, quest logs from
-- QuestData.lua; Import.lua brings in what the old modules recorded before. Modules read it
-- as MMT.Ledger and MMT.Data (CreateModules.md).
--
-- Saved separately (MMTLedgerDB, per WoW account):
--   ev    = { [date] = { packed event, ... } }  oldest first, kept 60 days
--           (one text line per event, its fields tab-separated in FIELDS order; the
--           character as a number into chars - small saved files, quick logins)
--   chars = { team key, ... }
--   daily = { [date] = { [char key] = day record } }  added up from the events, kept 180 days
--   runs  = { run, ... }  instance visits, kept 180 days
--   zones = { [zone key] = name }
--   life  = { [char key] = { since, sec = seconds online, rested = rested experience used,
--             n = { [kind] = events }, [kind] = { [source type] = amount } } }
--           totals since the ledger began, never pruned
--             earned / spent = { [money source; "team" = between own characters] = copper },
--             zn = { [zone key] = { sec, kill, death, quest, xp } }, visits = { [instance map] = { n, last } },
--             npc / npcd = { [NPC] = kills / deaths by it }, kd / dd = { [NPC] = { ["<level>|<zone>"] = count } },
--             before = the totals of Statistics from before the ledger began (Import.lua)
--   acc   = this account's id (the same as Statistics', when it has one)
--   entries = { { t, c, n, map, again }, ... }  instances entered in the last hours (the limit per hour)
--   hv    = when old data was imported last (the team then asks for the older days again)
--
-- An event - the same fields for every kind, the ones that don't apply stay empty:
--   t   time (unix)              c   character (team key)     z   zone key ("z:<uiMap>", "i:<instance map>", "n:<name>")
--   lv  character level          k   kind (below)             st  source type (below)
--   s   source (NPC ID, quest ID, item ID, currency ID, rank, ...)
--   n   name (NPC, quest, item, faction, currency, profession, killer, ...)
--   a   amount (negative = lost / spent)
--   r   quests: rewards (item links, "|"-separated); items, reputation: what it came
--       from (the looted NPC, the quest, the killed NPC)
--   q   item quality             v   worth: vendor price per item (copper)
--   rb  rested bonus (xp)        gb  group bonus (xp)       i   instance run id
--   qi  a quest item: its quest's ID, 0 when the game doesn't tell which quest
--   d   detail: vendor sold / bought, auction posted / deposit / bid / sold / won / outbid /
--       returned, mail received / sent, trade received / given
--   p   the partner: a mail's sender or recipient, the trade partner (a team member's
--       full name, else the name as the game gives it)
--   tm  1 = with a team member (moved between your own characters, not income)
--   m   items: the money paid / received for them (a vendor sale or purchase)
--   lk  money: 1 = also told by its item event (m) - shown as one row with the item
--   g   group: "s" solo, "t" with team members only, "p" with others (a pickup group / raid)
--   dur seconds: dead (deaths), in the air (flights)
--   dl  durability lost in % (deaths)
--   The account is the ledger's (acc); events of other accounts will carry it (later).
-- Kinds and source types:
--   xp     kill | quest | explore | other (the rest of what the game added)
--   money  corpse | gathered | chest | container | loot (looted, source unknown) | quest | vendor | repair | flight | training | auction | mail | trade | guildbank | other
--   rep    kill | quest | other                         cur    the game's source number, or "other"
--   level  level                                         prof   the profession (n), s = rank reached
--   wskill a weapon skill or Defense (n), s = rank reached
--   roll   a loot roll of this character: st = need | greed | disenchant | pass, a = its roll,
--          s / n = the item, p = the winner, d = won | lost | all passed
--   ml     master loot given out by this character: s / n = the item, a = count, p = to whom
--   flight st = flight, n = "<from> - <to>", dur = seconds in the air (its cost: the money event)
--   im  1 = imported from the old modules (Import.lua); d = "day total": only the day is known
--   kill   normal | elite | rare | boss | dungeon boss | critter (Kills.lua)
--   death  npc | fall | other                                   quest  turnin | accept | abandon
--   loot   (items; a negative amount: items that left - sold, posted, sent, given)
--          corpse | gathered (herbs, ore, skinning, fishing) | chest (chests and other objects) |
--          container (clams, sacks, lockboxes) | loot (looted, source unknown) | quest | create |
--          destroyed (deleted on purpose: a negative amount) |
--          disenchant (the item, negative; its materials, r = the item) |
--          vendor | mail | trade | auction | other
--
-- Day record: { [kind] = { [source type] = amount }, n = { [kind] = events },
--               sec = seconds online, z = { [zone key] = { sec = seconds, [kind] = amount } } }
-- Run: { id, c, map, n = name, ty = instance type, s = start, e = end (nil while inside),
--        seg = { { s, e }, ... } (time inside), lvS, lvE, xpS, xpE, reset = true,
--        sum = { xp, money, kills, deaths, quests, loot = value, sec } (when it ends) }
--   The run's events carry its id (i); re-entering the same instance within 30 minutes
--   (and no reset) continues it. A reset by the group's leader counts (told to the team),
--   and so does the answer to the question after entering: "Same instance" links the
--   run to the earlier one (same = its id), "New instance" splits it.

local _, ns = ...
local Next = ns.Next

local EVENT_DAYS, DAILY_DAYS = 60, 180
local REENTER = 30 * 60
local TICK = 10

local Ledger = {}
ns.Ledger = Ledger

local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local function Safe(f, ...) if not f then return nil end return ns.Safe(f, ...) end
-- the n-th value of f(...) (ns.Safe gives only 7)
local function Nth(n, f, ...)
    if type(f) ~= "function" then return nil end
    local r = { pcall(f, ...) }
    if not r[1] then return nil end
    return Plain(r[n + 1])
end

-- what a module saved (also when it is switched off or not installed any more)
function Ledger.StatsStore(name)
    local all = MMTDB and MMTDB.moduleData
    local t = type(all) == "table" and all[name or "Statistics"]
    return type(t) == "table" and t or {}
end
-- is an old module running here, with that option on? It then sends the team messages both
-- understand, so the core doesn't send them a second time
function Ledger.ModuleOn(name, option)
    local m = ns.modules and ns.modules[name]
    return m ~= nil and m.enabled == true and (not option or (m.db or {})[option] ~= false)
end

local function DB()
    MMTLedgerDB = MMTLedgerDB or {}
    local d = MMTLedgerDB
    d.v = d.v or 1
    if type(d.ev) ~= "table" or d.ev[1] then d.ev = {} end
    d.chars = d.chars or {}
    d.daily = d.daily or {}
    d.runs = d.runs or {}
    d.zones = d.zones or {}
    d.runSeq = d.runSeq or 0
    if not d.acc then
        d.acc = Ledger.StatsStore().accountId or ("%04x%04x"):format(math.random(0, 0xffff), math.random(0, 0xffff))
    end
    return d
end

Ledger.DB = DB

-- Auctionator's price of an item (link or ID) now, nil when it isn't loaded or knows none
function Ledger.AuctionPrice(item)
    local A = rawget(_G, "Auctionator")
    local api = type(A) == "table" and type(A.API) == "table" and A.API.v1
    if type(api) ~= "table" or not item then return nil end
    local get = type(item) == "number" and api.GetAuctionPriceByItemID or api.GetAuctionPriceByItemLink
    if type(get) ~= "function" then return nil end
    local ok, p = pcall(get, "MMT", item)
    if ok and type(p) == "number" and p > 0 then return p end
end

local function Me() return ns.PlayerFull() end
local function Level() return Plain(Safe(UnitLevel, "player")) end
local function Today(t) return date("%Y-%m-%d", t or time()) end
local GroupKind, Explained   -- (below: the group, items that left the bags for a known reason)
local LootLater   -- (below: an item looted before its "You won" line)
local LootMark, FlightDest   -- (below: master loot / roll won, the flight being taken)
local ItemFrom   -- (below: an item's source from the loot window)
local LOOTED_FROM = { corpse = true, chest = true, gathered = true, container = true, loot = true }   -- (their auction price is kept)
local lastKill

---------------------------------------------------------------------------
-- Zone: the instance, else the main zone of the map (Goldshire -> Elwynn Forest)
---------------------------------------------------------------------------
local function Zone()
    local inInstance, kind = Safe(IsInInstance)
    if inInstance and kind ~= "none" and GetInstanceInfo then
        local name, mapID = Nth(1, GetInstanceInfo), Nth(8, GetInstanceInfo)
        if mapID then
            local key = "i:" .. mapID
            if name then DB().zones[key] = name end
            return key
        end
    end
    local map = C_Map and C_Map.GetBestMapForUnit and Plain(Safe(C_Map.GetBestMapForUnit, "player"))
    local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
    local guard = 0
    while map and guard < 10 do
        local info = Safe(C_Map.GetMapInfo, map)
        if type(info) ~= "table" then break end
        if info.mapType == zoneType or not info.parentMapID or info.parentMapID == 0 then
            local key = "z:" .. map
            if Plain(info.name) then DB().zones[key] = info.name end
            return key
        end
        map, guard = info.parentMapID, guard + 1
    end
    local name = Plain(Safe(GetRealZoneText))
    if name and name ~= "" then
        local key = "n:" .. name
        DB().zones[key] = name
        return key
    end
end

Ledger.Zone, Ledger.Today = Zone, Today

---------------------------------------------------------------------------
-- Adding an event (and its day record)
---------------------------------------------------------------------------
local run   -- the instance run going on now (below)
local lastQuest   -- { e = the quest event, t }: rewards, money and reputation that follow belong to it
local listeners = {}

-- packing: one line per event
local FIELDS = { "t", "c", "z", "lv", "k", "st", "s", "n", "a", "r", "q", "v", "rb", "gb", "i", "qi", "d", "p", "tm", "m", "lk", "g", "dur", "dl", "ah", "mk", "im" }
local NUMERIC = { t = true, lv = true, a = true, q = true, v = true, rb = true, gb = true, i = true, qi = true, tm = true, m = true, lk = true, dur = true, dl = true, ah = true, im = true }
local charIndex
local function CharNo(key)
    local d = DB()
    if not charIndex then
        charIndex = {}
        for i, k in ipairs(d.chars) do charIndex[k] = i end
    end
    if not charIndex[key] then
        d.chars[#d.chars + 1] = key
        charIndex[key] = #d.chars
    end
    return charIndex[key]
end
local function Pack(e)
    local out = {}
    for i, f in ipairs(FIELDS) do
        local v = e[f]
        if f == "c" then v = CharNo(v) end
        out[i] = v == nil and "" or tostring(v):gsub("[\t\n]", " ")
    end
    return (table.concat(out, "\t"):gsub("\t+$", ""))
end
-- chars: the character list the line's number points into (another client's, for team data)
local function Unpack(line, chars)
    chars = chars or DB().chars
    local e, i = {}, 1
    for v in (line .. "\t"):gmatch("([^\t]*)\t") do
        local f = FIELDS[i]
        if not f then break end
        if v ~= "" then
            if f == "c" then e.c = chars[tonumber(v)]
            elseif NUMERIC[f] then e[f] = tonumber(v)
            else e[f] = tonumber(v) or v end
        end
        i = i + 1
    end
    if e.st then e.st = tostring(e.st) end
    if e.n then e.n = tostring(e.n) end
    if e.p then e.p = tostring(e.p) end
    if e.r then e.r = tostring(e.r) end
    return e
end
-- an event changed after it was added (a later name, a quest's rewards)
-- (its place can have moved: imported events are put in between, by time)
local function Save(e)
    local list = e._day and DB().ev[e._day]
    if not list then return end
    if list[e._idx] ~= e._line then
        e._idx = nil
        for i = #list, 1, -1 do if list[i] == e._line then e._idx = i break end end
    end
    if e._idx then e._line = Pack(e) list[e._idx] = e._line end
end

local LevelRec   -- (below: a character's record of a level)
-- lifetime totals per character since the ledger began (never pruned):
-- life[char] = { since, sec, rested, n = { [kind] = events }, [kind] = { [source type] = amount } }
local function Life(c)
    local d = DB()
    d.life = d.life or {}
    local l = d.life[c]
    if not l then l = { sec = 0, rested = 0, n = {} } d.life[c] = l end
    l.since = l.since or time()
    return l
end
-- an amount in the lifetime totals per zone and per money source; the sign of the event says
-- whether it was earned or spent (delta: how much its amount changes these)
-- what an NPC dropped for a character, kept for good: life[char].nl[NPC] = { k = kills since it is
-- kept, m = copper, mt = corpses with coins, i = { [item ID] = corpses with it * 1e6 + count } };
-- life[char].before.nl = the same from the old Statistics (its kills aren't known).
-- Names, quality and vendor price of the items: MMTLedgerDB.items[id] = { n, q, v }
function Ledger.Drops(l, name)
    l.nl = l.nl or {}
    local x = l.nl[name] or { i = {} }
    l.nl[name] = x
    return x
end
function Ledger.LifeAdd(l, e, delta)
    if (e.k == "kill" or e.k == "death" or e.k == "quest" or e.k == "xp") and e.z then
        l.zn = l.zn or {}
        local z = l.zn[e.z] or { sec = 0 }
        l.zn[e.z] = z
        z[e.k] = (z[e.k] or 0) + delta
    elseif e.k == "money" then
        local side, st = (e.a or 0) < 0 and "spent" or "earned", e.tm and "team" or e.st or "other"
        l[side] = l[side] or {}
        l[side][st] = (l[side][st] or 0) + (side == "spent" and -delta or delta)
        if e.st == "corpse" and e.n and (e.a or 0) > 0 then
            local x = Ledger.Drops(l, e.n)
            x.m, x.mt = (x.m or 0) + delta, (x.mt or 0) + (delta > 0 and 1 or delta < 0 and -1 or 0)
        end
    elseif e.k == "loot" and e.st == "corpse" and e.r and tonumber(e.s) and (e.a or 0) > 0 then
        local x, id = Ledger.Drops(l, e.r), tonumber(e.s)
        local n = (x.i[id] or 0) + (delta > 0 and 1 or -1) * 1e6 + delta
        x.i[id] = n > 0 and n or nil
        local d = DB()
        d.items = d.items or {}
        local it = d.items[id] or {}
        d.items[id] = it
        it.n, it.q, it.v = it.n or e.n, it.q or e.q, e.v or it.v
    end
end
-- a kill's rested bonus (known with the event or a moment later): day and lifetime
local function AddRested(e, amount)
    if not (amount and amount > 0 and e.c) then return end
    local day = DB().daily[Today(e.t)]
    local r = day and day[e.c]
    if r then r.rested = (r.rested or 0) + amount end
    local l = Life(e.c)
    l.rested = (l.rested or 0) + amount
    local lr = LevelRec(e.c, e.lv)
    if lr then lr.rested = (lr.rested or 0) + amount end
end

-- moves `delta` of an event's amount in its day and lifetime totals (an event changed later)
local function Shift(e, delta)
    local st = e.st or "other"
    local day = DB().daily[Today(e.t)]
    local r = day and day[e.c]
    if r and r[e.k] then
        r[e.k][st] = (r[e.k][st] or 0) + delta
        if e.z and r.z[e.z] then r.z[e.z][e.k] = (r.z[e.z][e.k] or 0) + delta end
    end
    local l = Life(e.c)
    l[e.k] = l[e.k] or {}
    l[e.k][st] = (l[e.k][st] or 0) + delta
    Ledger.LifeAdd(l, e, delta)
end

-- details told around a change of money (a mail taken, a trade done), put on the
-- money event they belong to: the one of the next / last seconds of that sign
local notes = {}        -- { { k, sign, a, fields, t } }
local recentEvents = {} -- the last events added (to put a late note on)
local function Fits(n, e)
    return n.k == e.k and (not n.sign or ((e.a or 0) > 0) == (n.sign > 0)) and (not n.a or n.a == e.a)
end

-- a character's record of a level (levels[char][L]; never pruned): start, done, t =
-- seconds online on it, q / k / d = quests / kills / deaths, xp = { [source] = amount },
-- money (without team transfers), rested, z = { [zone] = seconds }; imported = from
-- Statistics' level history (Statistics' own fields, as it kept them)
function LevelRec(c, L)
    if not (c and L) then return nil end
    local d = DB()
    d.levels = d.levels or {}
    d.levels[c] = d.levels[c] or {}
    local r = d.levels[c][L]
    if not r then r = { start = time(), t = 0, q = 0, k = 0, d = 0, xp = {}, money = 0, rested = 0, z = {} } d.levels[c][L] = r end
    r.xp, r.z = r.xp or {}, r.z or {}
    return r
end
local function LevelAdd(e)
    local r = LevelRec(e.c, e.lv)
    if not r then return end
    if e.k == "kill" then r.k = (r.k or 0) + 1
    elseif e.k == "death" then r.d = (r.d or 0) + 1
    elseif e.k == "quest" and e.st == "turnin" then r.q = (r.q or 0) + 1
    elseif e.k == "xp" then r.xp[e.st or "other"] = (r.xp[e.st or "other"] or 0) + (e.a or 0)
    elseif e.k == "money" and not e.tm then r.money = (r.money or 0) + (e.a or 0) end
end

local function AddDay(e)
    local d = DB().daily
    local day = Today(e.t)
    d[day] = d[day] or {}
    local r = d[day][e.c]
    if not r then r = { n = {}, z = {}, sec = 0 } d[day][e.c] = r end
    r[e.k] = r[e.k] or {}
    local st = e.st or "other"
    r[e.k][st] = (r[e.k][st] or 0) + (e.a or 0)
    r.n[e.k] = (r.n[e.k] or 0) + 1
    if e.z then
        local z = r.z[e.z] or { sec = 0 }
        r.z[e.z] = z
        z[e.k] = (z[e.k] or 0) + (e.a or 0)
    end
end
local function AddDaily(e)
    LevelAdd(e)
    local l = Life(e.c)
    l[e.k] = l[e.k] or {}
    l[e.k][e.st or "other"] = (l[e.k][e.st or "other"] or 0) + (e.a or 0)
    l.n[e.k] = (l.n[e.k] or 0) + 1
    Ledger.LifeAdd(l, e, e.a or 0)
    AddDay(e)
    if e.rb then AddRested(e, e.rb) end
end
-- older events (Import.lua), put in by time: they count for their day, not for the totals
-- since the ledger began (life). The reports start over (LEDGER_IMPORTED).
function Ledger.Insert(list)
    local d, days = DB(), {}
    local first = Today(time() - EVENT_DAYS * 86400)
    for _, e in ipairs(list) do
        local day = Today(e.t)
        e.im = 1
        AddDay(e)
        if day >= first then
            days[day] = days[day] or {}
            table.insert(days[day], { e.t, Pack(e) })
        end
    end
    for day, new in pairs(days) do
        for _, line in ipairs(d.ev[day] or {}) do new[#new + 1] = { tonumber(line:match("^%d+")) or 0, line } end
        for i, x in ipairs(new) do x[3] = i end
        table.sort(new, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[3] < b[3] end)
        local out = {}
        for i, x in ipairs(new) do out[i] = x[2] end
        d.ev[day] = out
    end
end

-- e = { k = kind, st, s, n, a, r, q, v, rb, gb } (time, character, zone, level, run are added)
function Ledger.Add(e)
    local me = Me()
    if not me or type(e) ~= "table" or not e.k then return nil end
    e.t = e.t or time()
    e.c = e.c or me
    local now = GetTime()
    for i = #notes, 1, -1 do
        local n = notes[i]
        if now - n.t > 5 then table.remove(notes, i)
        elseif Fits(n, e) then
            for k, v in pairs(n.fields) do e[k] = v end
            table.remove(notes, i)
            break
        end
    end
    e.z = e.z or Zone()
    e.lv = e.lv or Level()
    if e.c == me and GroupKind then e.g = e.g or GroupKind() end
    if run and not run.e and e.c == me then e.i = run.id end
    -- items that left the bags for a known reason: not "used" (Consumables below)
    if e.k == "loot" and (e.a or 0) < 0 and e.s and not e._used and Explained then Explained(e._key or e.s, -e.a, e.s) end
    local d = DB()
    local day = Today(e.t)
    d.ev[day] = d.ev[day] or {}
    local list = d.ev[day]
    if e._link then Ledger.LearnItem(e._link, e.n) end
    list[#list + 1] = Pack(e)
    e._day, e._idx, e._line = day, #list, list[#list]
    AddDaily(e)
    recentEvents[#recentEvents + 1] = { e = e, t = now }
    if #recentEvents > 20 then table.remove(recentEvents, 1) end
    for _, fn in ipairs(listeners) do pcall(fn, e) end
    return e
end
Ledger.EVENT_DAYS = EVENT_DAYS
function Ledger.Listen(fn) listeners[#listeners + 1] = fn end

-- details for a money event: put on the matching one of the last 3 seconds, else on
-- the next within 5 seconds. sign: 1 / -1 (nil: either), a: the exact amount (or nil)
local function Note(k, sign, a, fields)
    local now = GetTime()
    for i = #recentEvents, 1, -1 do
        local r = recentEvents[i]
        if now - r.t > 3 then break end
        local e = r.e
        if not e.d and Fits({ k = k, sign = sign, a = a }, e) then
            local amount = e.a or 0
            Shift(e, -amount)
            for key, v in pairs(fields) do e[key] = v end
            Shift(e, amount)
            Save(e)
            for _, fn in ipairs(listeners) do pcall(fn, e) end
            return
        end
    end
    notes[#notes + 1] = { k = k, sign = sign, a = a, fields = fields, t = now }
end

-- old events / days / runs go
local function Prune()
    local d = DB()
    local firstEventDay = Today(time() - EVENT_DAYS * 86400)
    if Ledger.FoldTeam then ns.Safe(Ledger.FoldTeam, firstEventDay) end   -- (TeamDrops.lua: compares with these events)
    for day in pairs(d.ev) do if day < firstEventDay then d.ev[day] = nil end end
    local firstDay = Today(time() - DAILY_DAYS * 86400)
    for day in pairs(d.daily) do if day < firstDay then d.daily[day] = nil end end
    local runCut = time() - DAILY_DAYS * 86400
    for j = #d.runs, 1, -1 do if (d.runs[j].e or d.runs[j].s or 0) < runCut then table.remove(d.runs, j) end end
end

---------------------------------------------------------------------------
-- What is open: the source of money and items
---------------------------------------------------------------------------
local open, closedAt = {}, {}
local LATE = 3
local hint, hintAt
local function Recent(ctx) return open[ctx] or (closedAt[ctx] and GetTime() - closedAt[ctx] < LATE) end
local function Hint(what) hint, hintAt = what, GetTime() end
local function Track(ctx, showEvent, hideEvent)
    ns.On(showEvent, function() open[ctx] = true end)
    ns.On(hideEvent, function() open[ctx] = nil closedAt[ctx] = GetTime() end)
end
Track("vendor", "MERCHANT_SHOW", "MERCHANT_CLOSED")
Track("flight", "TAXIMAP_OPENED", "TAXIMAP_CLOSED")
Track("mail", "MAIL_SHOW", "MAIL_CLOSED")
Track("auction", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED")
Track("trade", "TRADE_SHOW", "TRADE_CLOSED")
Track("training", "TRAINER_SHOW", "TRAINER_CLOSED")
Track("guildbank", "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED")
Track("loot", "LOOT_OPENED", "LOOT_CLOSED")
Track("quest", "QUEST_COMPLETE", "QUEST_FINISHED")
local INTERACTION = {}
if Enum and Enum.PlayerInteractionType then
    local E = Enum.PlayerInteractionType
    for name, ctx in pairs({ Merchant = "vendor", TaxiNode = "flight", MailInfo = "mail", Auctioneer = "auction",
        TradePartner = "trade", Trainer = "training", GuildBanker = "guildbank", Banker = "bank" }) do
        if E[name] then INTERACTION[E[name]] = ctx end
    end
end
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind) local ctx = INTERACTION[kind] if ctx then open[ctx] = true end end)
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
    local ctx = INTERACTION[kind]
    if ctx then open[ctx] = nil closedAt[ctx] = GetTime() end
end)
-- (its cost: the money can be told in one with what was just sold - Ledger.repair)
if RepairAllItems then hooksecurefunc("RepairAllItems", function(guild)
    if Plain(guild) == true then return end   -- (the guild bank pays)
    Hint("repair")
    local cost = tonumber(Plain((Safe(GetRepairAllCost)))) or 0
    Ledger.repair = cost > 0 and { cost = cost, t = GetTime() } or nil
end) end

local ShareMoney, ShareTold, OtherMoney, LooterMoney, TeamItemSource, TeamItemLater   -- (below: a group's looted coins / items, Team loot)

local shop = {}   -- the vendor open now: { name, bags, last = { name, t } }
-- the vendor's name: the one open, or the one closed a moment ago (money of a sale
-- can arrive just after the window closed)
local function VendorName()
    if shop.name then return shop.name end
    if shop.last and GetTime() - shop.last.t < 5 then return shop.last.name end
end
local MailMoneyFields, MailItemFields   -- (below: the mail a mailbox money change / item came from)
local VendorMoney, VendorItem, AuctionDeposit   -- (below)
local bidAt      -- an auction bid / buyout was placed (GetTime())

local function MoneySource(delta)
    local earned = delta > 0
    if hint and GetTime() - hintAt < LATE then
        local h = hint
        if (h == "loot" or h == "quest") and earned then hint = nil return h end
        if h == "repair" and not earned then hint = nil return h end
    end
    for _, ctx in ipairs({ "trade", "auction", "guildbank", "mail", "vendor" }) do
        if Recent(ctx) then return ctx end
    end
    if Recent("flight") and not earned then return "flight" end
    if Recent("training") and not earned then return "training" end
    if Recent("loot") and earned then return "loot" end
    if Recent("quest") and earned then return "quest" end
    return "other"
end

-- the loot window's sources: each slot's corpse / object (GetLootSourceInfo), else
-- a dead target or mouseover, else the kill of a moment ago. Read at LOOT_READY,
-- before a fast-loot addon (HUF's Faster Looting) takes the slots, and again at
-- LOOT_OPENED, adding only what is new.
local lootFrom          -- { n, s }: the window's first source (coins)
local recentKills = {}  -- the last kill events (a later name: Statistics, a looted corpse)
local lootItems = {}    -- [item ID] = { n, s, t }
local lootReadyAt
local guidNames = {}    -- [GUID] = name (kills)
local function NpcIDOf(guid)
    return type(guid) == "string" and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")) or nil
end
local function GuidName(guid)
    if not guid then return nil end
    if guidNames[guid] then return guidNames[guid] end
    local n = ns.NpcName and ns.NpcName(NpcIDOf(guid))   -- learned (Kills.lua), else built in (NpcNames.lua)
    if n then return n end
    for _, unit in ipairs({ "target", "mouseover", "softinteract" }) do
        if Plain(Safe(UnitGUID, unit)) == guid then return Plain(Safe(UnitName, unit)) end
    end
end
-- the last spell cast: a gathering spell, "Opening" a chest - and on what
local cast   -- { t, target, name, prof, done }
local craft = {}   -- the crafting window: { name, open, closedAt }
-- disenchanting: the item and its materials are "disenchant", not "used" and "container"
Ledger.DISENCHANT = 13262
function Ledger.DisenchantName()
    return C_Spell and C_Spell.GetSpellName and Plain(Safe(C_Spell.GetSpellName, Ledger.DISENCHANT)) or "Disenchant"
end
-- a weapon or armor (nil: the game doesn't say)
function Ledger.IsGear(item)
    local class = item and C_Item and C_Item.GetItemInfoInstant and Plain(select(6, Safe(C_Item.GetItemInfoInstant, item)))
    if class == nil then return nil end
    return class == 2 or class == 4
end
ns.On("UNIT_SPELLCAST_SENT", function(unit, target, _, spellID)
    if unit ~= "player" then return end
    spellID = Plain(spellID)
    local name = spellID and C_Spell and C_Spell.GetSpellName and Plain(Safe(C_Spell.GetSpellName, spellID))
    target = Plain(target)
    if target == "" then target = nil end
    -- an object opened: some casts tell the unit targeted at the time instead
    local unit = target and target == Plain(Safe(UnitName, "target"))
    cast = { t = GetTime(), target = target, name = name, id = spellID, unit = unit or nil, soft = Plain(Safe(UnitName, "softinteract")),
        prof = craft and craft.open and craft.name or nil,   -- a craft: its profession
        de = spellID == Ledger.DISENCHANT or (name ~= nil and name == Ledger.DisenchantName()) or nil }
end)
ns.On("UNIT_SPELLCAST_INTERRUPTED", function(unit) if unit == "player" and cast and cast.de then cast = nil end end)
-- one loot window per disenchant (a clam opened right after it is a container again)
ns.On("LOOT_CLOSED", function() if cast then cast.looted = true end end)
-- the cast's end (a long craft: what it makes comes then)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit)
    if unit == "player" and cast then cast.done = GetTime() end
end)
local GATHER = { "skinning", "herb gathering", "herbalism", "mining", "fishing" }
-- a cast of the last few seconds: "gathered" | "chest", its target (or the spell's name)
local function CastKind()
    if not cast or GetTime() - cast.t > 8 then return nil end
    local low = (cast.name or ""):lower()
    for _, w in ipairs(GATHER) do
        if low:find(w, 1, true) then return "gathered", cast.target or cast.name end
    end
    return "chest", cast.target
end

-- an item's ID and what sets it apart from others of that ID: "15238::12725" is a "Warlord's
-- Axe of the Boar" (the suffix is a bonus ID in the link); the plain ID (a number) without any
function Ledger.ItemKey(link, id)
    local item = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not item then return id end
    local f = {}
    for v in (item .. ":"):gmatch("([^:]*):") do f[#f + 1] = v end
    id = tonumber(f[1]) or id
    local suffix, bonus = f[7] ~= "0" and f[7] or "", tonumber(f[13]) or 0
    if suffix == "" and bonus == 0 then return id end
    return id .. ":" .. suffix .. ":" .. table.concat(f, ":", 14, math.min(#f, 13 + bonus))
end
-- An event has the item's ID and its name; what makes it "... of the Elder" is only in the link.
-- itemKeys["<ID>:<name>"] = ItemKey keeps that, for the tooltips (ItemString)
function Ledger.LearnItem(link, name, key)
    key = key or Ledger.ItemKey(link)
    if type(key) ~= "string" then return end   -- (a plain item)
    name = name or type(link) == "string" and link:match("%[(.-)%]")
    if type(name) ~= "string" or name == "" then return end
    local d = DB()
    d.itemKeys = d.itemKeys or {}
    d.itemKeys[key:match("^%d+") .. ":" .. name] = key
end
-- the bonus IDs of the suffixes, for items recorded before that (Core 1.4.133) or by others.
-- (of Healing, Magic, Spirit and Stamina have several, depending on the item: not here)
Ledger.SUFFIX = {
    ["of Agility"] = 12728, ["of Arcane Protection"] = 12740, ["of Arcane Wrath"] = 12756, ["of Defense"] = 12736,
    ["of Frost Protection"] = 12742, ["of Holy Wrath"] = 12759, ["of Intellect"] = 12729, ["of Nature Protection"] = 12743,
    ["of Nature's Wrath"] = 12760, ["of Power"] = 12733, ["of Shadow Protection"] = 12744, ["of Shadow Wrath"] = 12761,
    ["of Strength"] = 12732, ["of the Bandit"] = 12751, ["of the Bear"] = 12722, ["of the Beast"] = 12752, ["of the Boar"] = 12725,
    ["of the Champion"] = 12753, ["of the Channeler"] = 12747, ["of the Defender"] = 12754, ["of the Eagle"] = 12718,
    ["of the Elder"] = 12746, ["of the Falcon"] = 12724, ["of the Gorilla"] = 12723, ["of the Hierophant"] = 12750,
    ["of the Monkey"] = 12721, ["of the Owl"] = 12720, ["of the Physician"] = 12748, ["of the Prophet"] = 12749,
    ["of the Sorcerer"] = 12745, ["of the Tiger"] = 12727, ["of the Whale"] = 12719, ["of the Wolf"] = 12726,
}
-- "item:..." for a tooltip or a link, with the suffix the name tells
function Ledger.ItemString(id, name)
    id = tonumber(id) or 0
    local keys = DB().itemKeys
    local key = keys and name and keys[id .. ":" .. name]
    if not key and type(name) == "string" and name:find(" of ", 1, true) then
        -- (only if the item itself is called otherwise: "Elixir of Agility" has no suffix)
        local base = Nth(1, (C_Item and C_Item.GetItemInfo) or GetItemInfo, id)
        if type(base) == "string" and base ~= "" and #name > #base and name:sub(1, #base + 1) == base .. " " then
            local bonus = Ledger.SUFFIX[name:sub(#base + 2)]
            key = bonus and id .. "::" .. bonus
        end
    end
    if not key then return "item:" .. id end
    local suffix, list = key:match("^%d+:([^:]*):(.*)$")
    local n = list ~= "" and select(2, list:gsub(":", "")) + 1 or 0
    return "item:" .. id .. "::::::" .. suffix .. "::::::" .. (n > 0 and n .. ":" .. list or "")
end
-- the same item, as far as known (one of the two may only have its ID)
function Ledger.SameItem(keyA, idA, keyB, idB)
    return idA == idB and (keyA == keyB or keyA == idA or keyB == idB)
end
-- what is gone between two looks at the bags (Bags): { { key, id, link, n }, ... }
function Ledger.Gone(before, now)
    local out = {}
    local function Total(t, id)
        local n, other = 0, false
        for key, b in pairs(t) do if b.id == id then n = n + b.n other = other or key ~= id end end
        return n, other
    end
    for key, b in pairs(before) do
        local gone = b.n - (now[key] and now[key].n or 0)
        if gone > 0 then
            -- its link was missing in one of the two looks: only the number tells
            local total, others = Total(now, b.id)
            if (key ~= b.id and now[b.id]) or (key == b.id and others) then gone = math.min(gone, Total(before, b.id) - total) end
        end
        if gone > 0 then out[#out + 1] = { key = key, id = b.id, link = b.link or ("item:" .. b.id), n = gone } end
    end
    return out
end
-- did this item leave the bags by disenchanting? (the item the loot window came from; not
-- known: a weapon or armor gone right after the cast)
-- (who asks: one item per cast for each)
function Ledger.Disenchanted(id, key, who)
    if not (cast and cast.de) or cast[who] then return false end
    local since, yes = GetTime() - (cast.done or cast.t)
    if cast.deID then yes = Ledger.SameItem(key or id, id, cast.deKey, cast.deID) and (Recent("loot") or since < 6)
    else yes = since < 3 and Ledger.IsGear(id) ~= false end
    if yes then cast[who] = true end
    return yes
end

-- a node, a chest: its name and whether it is gathered, by its object ID - kept, as a later
-- loot window of the same node may come without a cast that tells it
function Ledger.ObjectFrom(guid, castKind, target)
    local id = tonumber((select(6, strsplit("-", guid))))
    local d = DB()
    d.objs = d.objs or {}
    if target and cast and cast.unit and castKind ~= "gathered" then target = cast.soft ~= target and cast.soft or nil end
    if id and target and castKind then d.objs[id] = (castKind == "gathered" and "g" or "c") .. target end
    local known = id and d.objs[id]
    if not known then return castKind == "gathered" and "gathered" or "chest", target end
    return known:sub(1, 1) == "g" and "gathered" or "chest", known:sub(2)
end

-- what left the bags at a vendor / the auction house, without what is known to be disenchanted
-- or destroyed (who asks: each one counts it once)
function Ledger.LeftBags(before, now, who)
    local out, t = {}, GetTime()
    for _, g in ipairs(Ledger.Gone(before, now)) do
        if Ledger.Disenchanted(g.id, g.key, who) then g.n = 0 end
        for i = #(Ledger.destroyed or {}), 1, -1 do
            local x = Ledger.destroyed[i]
            if t - x.t > 10 then table.remove(Ledger.destroyed, i)
            elseif g.n > 0 and Ledger.SameItem(g.key, g.id, x.key, x.id) then
                local take = math.min(g.n, x.n - (x.took[who] or 0))
                g.n, x.took[who] = g.n - take, (x.took[who] or 0) + take
            end
        end
        if g.n > 0 then out[#out + 1] = g end
    end
    return out
end

-- a slot's source: { kind = "corpse" | "gathered" | "chest" | "container", n, s }
local function SlotFrom(slot)
    local guid
    if type(GetLootSourceInfo) == "function" then guid = Nth(1, GetLootSourceInfo, slot) end
    local kind = type(guid) == "string" and guid:match("^(%a+)%-")
    local castKind, castTarget = CastKind()
    if kind == "Creature" or kind == "Vehicle" then
        local n = GuidName(guid)
        if not n and lastKill and GetTime() - lastKill.t < 30 then n = lastKill.n end
        -- skinning (a gathering cast on it): gathered
        -- (not when it was a node mined a moment ago, or the corpse skinned before)
        local skinned = castKind == "gathered" and not cast.looted and (not n or not castTarget or castTarget == n or castTarget == cast.name)
        return { kind = skinned and "gathered" or "corpse", n = n or castTarget, s = NpcIDOf(guid), guid = guid }
    end
    if kind == "GameObject" then
        local what, n = Ledger.ObjectFrom(guid, castKind, castTarget)
        return { kind = what, n = n }
    end
    local de = cast and cast.de and not cast.looted and GetTime() - (cast.done or cast.t) < 6
    if kind == "Item" then
        local link = C_Item and C_Item.GetItemLinkByGUID and Plain(Safe(C_Item.GetItemLinkByGUID, guid))
        if de and Ledger.IsGear(link) == false then de = nil end
        if de and type(link) == "string" then cast.deID, cast.deKey = tonumber(link:match("item:(%d+)")), Ledger.ItemKey(link) end
        return { kind = de and "disenchant" or "container", n = type(link) == "string" and link:match("%[(.-)%]") or nil }
    end
    if de then return { kind = "disenchant", n = castTarget } end
    -- hidden: a gathering cast, a dead target / mouseover, the kill of a moment ago, "Opening" something
    if castKind == "gathered" then return { kind = "gathered", n = castTarget } end
    for _, unit in ipairs({ "target", "mouseover" }) do
        if Plain(Safe(UnitIsDead, unit)) and not Plain(Safe(UnitIsPlayer, unit)) then
            return { kind = "corpse", n = Plain(Safe(UnitName, unit)), s = NpcIDOf(Plain(Safe(UnitGUID, unit))) }
        end
    end
    if lastKill and GetTime() - lastKill.t < 30 then return { kind = "corpse", n = lastKill.n, s = lastKill.s } end
    if castKind == "chest" and castTarget then return { kind = "chest", n = castTarget } end
end
-- a kill counted unknown (the game hid its name and GUID) gets the name of a corpse
-- looted a little later: each corpse once, the oldest unnamed kill of the last minutes
local corpsesSeen = {}   -- [GUID] = true
-- mark: "corpse" = looted here, "told" = the looter told it: both can tell of the same corpse
function Ledger.NameCorpse(n, s, mark)
    local now = time()
    -- the corpse of a kill that has its name already (a boss, one with experience): nothing to name
    for _, e in ipairs(recentKills) do
        if now - e.t <= 300 and e.n == n and not e[mark] and (not e.s or not s or e.s == s) then
            e[mark] = true
            if s and not e.s then e.s = s Save(e) end
            return
        end
    end
    for _, e in ipairs(recentKills) do
        if now - e.t <= 300 and (e.n == nil or e.n == "(unknown NPC)") and not e.named then
            e.named, e[mark] = true, true
            Ledger.NameKill(e, n, s)
            if Ledger.CorpseNamed then Ledger.CorpseNamed(n) end
            for _, fn in ipairs(listeners) do pcall(fn, e) end
            return
        end
    end
end
local function NameKillFrom(from)
    if not (from and from.kind == "corpse" and from.guid and from.n and from.n ~= "(unknown NPC)") then return end
    if corpsesSeen[from.guid] then return end
    corpsesSeen[from.guid] = true
    Ledger.NameCorpse(from.n, from.s, "corpse")
end

local function ScanLoot(fresh)
    if fresh then lootFrom = nil wipe(lootItems) Ledger.unread = nil end
    local now = GetTime()
    local coins = Enum and Enum.LootSlotType and Enum.LootSlotType.Money or 2
    for slot = 1, tonumber(Plain(Safe(GetNumLootItems))) or 0 do
        local from = SlotFrom(slot)
        NameKillFrom(from)
        if from and (not lootFrom or (not lootFrom.n and from.n)) then lootFrom = from end
        from = from or {}
        local link = Plain(Safe(GetLootSlotLink, slot))
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if not id and Plain(Safe(GetLootSlotType, slot)) ~= coins then Ledger.unread = true end   -- (an item the game doesn't name)
        -- a quest item (GetLootSlotInfo: ..., isQuestItem, questID)
        local isQuest, questID = Nth(7, GetLootSlotInfo, slot), tonumber(Nth(8, GetLootSlotInfo, slot))
        local qi = (questID and questID > 0 and questID) or (isQuest and 0) or nil
        local old = id and lootItems[id]
        if id and (fresh or not old or (not old.n and from.n) or (qi and not old.qi)) then
            lootItems[id] = { kind = from.kind or (old and old.kind), n = from.n or (old and old.n),
                s = from.s or (old and old.s), qi = qi or (old and old.qi), t = now }
        end
    end
end
ns.On("LOOT_READY", function()
    lootReadyAt = GetTime()
    open.loot = true
    ScanLoot(true)
end)
ns.On("LOOT_OPENED", function() ScanLoot(not (lootReadyAt and GetTime() - lootReadyAt < 2)) end)

do
---------------------------------------------------------------------------
-- Team loot: in a group, the looter tells the others what its loot window held and
-- where from (LLS:<packed { c = the coins' corpse, i = { { item ID, corpse }, ... } }>):
-- the others' share of the coins ("Your share of the loot is ...", no loot window
-- of theirs) and items given to them (master loot, a roll won) get that corpse.
-- Without the looter's message they stay without a name (rather than a wrong one).
---------------------------------------------------------------------------
local WAIT = 30           -- seconds a money / item here waits for the looter's message
local shares = {}         -- GetTime() of "Your share" lines whose money is not here yet
local pend = {}           -- { { e, t } } money here waiting for its corpse: unnamed shares, unexplained money
local teamCoins = {}      -- { { n, a, t } } corpses told by the looter (with its share), no money matched yet
local byTeam = {}         -- GetTime() of shares found by the looter's message alone (their chat line may still come)
local teamItems = {}      -- [item ID] = { n, t }
local waitingItems = {}   -- [item ID] = { { e, t }, ... }: items here before the looter's message, oldest first
local SHARE_PATS
local function SharePats()
    if SHARE_PATS then return SHARE_PATS end
    SHARE_PATS = {}
    for _, key in ipairs({ "LOOT_MONEY_SPLIT", "LOOT_MONEY_SPLIT_GUILD" }) do
        local fmt = _G[key]
        if type(fmt) == "string" then
            SHARE_PATS[#SHARE_PATS + 1] = "^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%d?%$?s", ".+")
        end
    end
    if #SHARE_PATS == 0 then SHARE_PATS[1] = "^Your share of the loot is" end
    return SHARE_PATS
end
-- a share line waiting for its money (each line one money change)
function ShareMoney()
    local now = GetTime()
    while shares[1] and now - shares[1] > 3 do table.remove(shares, 1) end
    if shares[1] then table.remove(shares, 1) return true end
end
local function Prune(list, age)
    local now = GetTime()
    while list[1] and now - (type(list[1]) == "table" and list[1].t or list[1]) > age do table.remove(list, 1) end
    return list[1]
end
local function Notify(e)
    Save(e)
    for _, fn in ipairs(listeners) do pcall(fn, e) end
end
local function MakeShare(e, name)
    local amount = e.a or 0
    Shift(e, -amount)
    e.st, e.d = "corpse", "share"
    if name then e.n = name end
    Shift(e, amount)
    Notify(e)
end
-- the best of list for an amount: the same amount (an unnamed share before other
-- money), else 1 copper off (the split's remainder); without an amount: the oldest
local function Best(list, amount, get, maxAge)
    local now = GetTime()
    for pass = 1, 4 do
        for i, x in ipairs(list) do
            local a, isShare = get(x)
            if amount and a then
                local diff = math.abs(a - amount)
                if (pass == 1 and diff == 0 and isShare) or (pass == 2 and diff == 0)
                    or (pass == 3 and diff <= 1 and isShare) or (pass == 4 and diff <= 1) then return i end
            elseif pass == 4 and (not maxAge or now - x.t <= maxAge) then
                return i
            end
        end
    end
end
-- a corpse told by the looter for money here (or nil)
local function TakeCoin(e)
    Prune(teamCoins, WAIT)
    local i = Best(teamCoins, e.a, function(c) return c.a, true end, 5)
    return i and table.remove(teamCoins, i)
end
-- a share here (its line was read): the looter's corpse, or wait for it
function ShareTold(e)
    local c = TakeCoin(e)
    if c then Shift(e, -(e.a or 0)) e.n = c.n Shift(e, e.a or 0) Notify(e) else pend[#pend + 1] = { e = e, t = GetTime() } end
end
-- money not explained ("other"): a share whose "Your share" line is late or
-- unreadable (in an instance the game may hide chat text from addons)
function OtherMoney(e)
    local c = e.st == "other" and Plain(Safe(IsInGroup)) and TakeCoin(e)
    if c then
        MakeShare(e, c.n)
        byTeam[#byTeam + 1] = GetTime()
    else
        pend[#pend + 1] = { e = e, t = GetTime() }
    end
end
ns.On("CHAT_MSG_MONEY", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    for _, p in ipairs(SharePats()) do
        if text:find(p) then
            -- its share was found already by the looter's message
            if Prune(byTeam, 4) then table.remove(byTeam, 1) return end
            -- its money came first (booked as "other"): the oldest such is the share
            Prune(pend, WAIT)
            local now = GetTime()
            for i, x in ipairs(pend) do
                if x.e.st == "other" and now - x.t <= 3 then
                    table.remove(pend, i)
                    MakeShare(x.e)
                    ShareTold(x.e)
                    return
                end
            end
            shares[#shares + 1] = now
            return
        end
    end
end)
function TeamItemSource(id)
    local x = id and teamItems[id]
    -- (one line tells all of this item from this NPC: several of it can come, one after the other)
    if x and GetTime() - x.t < (x.used and 3 or WAIT) then x.used = true return x end
end
function TeamItemLater(id, e)
    if not id then return end
    waitingItems[id] = waitingItems[id] or {}
    table.insert(waitingItems[id], { e = e, t = GetTime() })
end

-- The looter: the corpses of a looting burst (and its own share of each one's coins)
-- go out as one message, 2 s after the last loot (team messages go out at about one a
-- second): LL2:<packed { n = { corpse names }, c = { { name index, share } }, i = { { item ID, name index, receiver } }, o = { [name] = true } }>
-- (o: names that are no corpse: a node, a chest; i: one entry per corpse and slot, in the order looted; receiver = team key, if master looted)
local batch, batchAt
local function BatchName(name)
    for i, n in ipairs(batch.n) do if n == name then return i end end
    batch.n[#batch.n + 1] = name
    return #batch.n
end
local function Flush()
    local b = batch
    batch = nil
    if not b or (#b.c == 0 and #b.i == 0) then return end
    local c = {}
    for _, x in ipairs(b.c) do c[#c + 1] = { x[1], x[2] } end
    local msg = "LL2:" .. ns.Pack(ns.Serialize({ n = b.n, c = c, i = b.i, o = next(b.o) and b.o or nil }))
    if #msg <= 240 then ns.SendToTeam(msg, true, "ALERT") else ns.SendLong(msg, nil, "ALERT") end
end
local function Later()
    batchAt = GetTime()
    C_Timer.After(2, function() if batchAt and GetTime() - batchAt >= 1.9 then pcall(Flush) end end)
end
-- handing out what is in a slot: its entry in the message, for the receiver (Ledger.Given)
function Ledger.BatchEntry(slot, id)
    if not batch or not id then return nil end
    local from = SlotFrom(slot)
    local name = (from and from.n) or (lootFrom and lootFrom.n)
    return name and batch.seen[table.concat({ id, from and from.guid or name, slot }, ":")] or nil
end
-- read the window right away (fast loot empties it within the frame)
local function ReadLoot()
    if not Plain(Safe(IsInGroup)) then return end
    batch = batch or { n = {}, c = {}, i = {}, o = {}, seen = {} }
    local moneyType = Enum and Enum.LootSlotType and Enum.LootSlotType.Money or 2
    for slot = 1, tonumber(Plain(Safe(GetNumLootItems))) or 0 do
        local from = SlotFrom(slot)
        local name = (from and from.n) or (lootFrom and lootFrom.n)
        local kind = (from and from.n and from.kind) or (lootFrom and lootFrom.kind)
        if name and kind and kind ~= "corpse" then batch.o[name] = true end
        if Plain(Safe(GetLootSlotType, slot)) == moneyType then
            if name then batch.c[#batch.c + 1] = { BatchName(name) } end   -- its share: below
        else
            local link = Plain(Safe(GetLootSlotLink, slot))
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            name = name or (id and lootItems[id] and lootItems[id].n)
            -- (the same window is read more than once)
            local seen = id and name and table.concat({ id, from and from.guid or name, slot }, ":")
            if seen and not batch.seen[seen] and #batch.i < 60 then
                batch.i[#batch.i + 1] = { id, BatchName(name) }
                batch.seen[seen] = batch.i[#batch.i]
            end
        end
    end
    Later()
end
ns.On("LOOT_READY", function() pcall(ReadLoot) end)
-- the looter's own coins from a corpse: its share (the others get the same, give or take 1 copper)
function LooterMoney(e)
    if not batch then return end
    for _, x in ipairs(batch.c) do
        if not x[2] and batch.n[x[1]] == e.n then x[2] = e.a Later() return end
    end
    for _, x in ipairs(batch.c) do
        if not x[2] then x[2] = e.a Later() return end
    end
end

-- the others: name the shares and items here
local function TeamCorpse(n, a)
    Prune(pend, WAIT)
    local i = Best(pend, a, function(x) return x.e.a, x.e.st == "corpse" end, 10)
    local x = i and pend[i]
    if x and (a or x.e.st == "corpse" or GetTime() - x.t <= 10) then
        table.remove(pend, i)
        if x.e.st == "other" then
            MakeShare(x.e, n)
            byTeam[#byTeam + 1] = GetTime()
        else
            Shift(x.e, -(x.e.a or 0))
            x.e.n = n
            Shift(x.e, x.e.a or 0)
            Notify(x.e)
        end
    else
        teamCoins[#teamCoins + 1] = { n = n, a = a, t = GetTime() }
    end
end
-- only: no other NPC of the message had this item, so all of it waiting here is from this one
local function TeamItem(id, n, only)
    local now = GetTime()
    local list, named = waitingItems[id] or {}, false
    while list[1] and (only or not named) do
        local w = table.remove(list, 1)
        if now - w.t < WAIT and w.e.st == "loot" then
            local amount = w.e.a or 0
            Shift(w.e, -amount)
            w.e.st, w.e.r, named = "corpse", n, true
            Shift(w.e, amount)
            Notify(w.e)
        end
    end
    if not list[1] then waitingItems[id] = nil end
    if only or not named then teamItems[id] = { n = n, t = now, used = named or nil } end
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or key == Me() then return end
    local body = text:match("^LL2:(.*)$")
    if not body then return end
    local plain = ns.Unpack(body)
    local t = plain and ns.Deserialize(plain)
    if type(t) ~= "table" or type(t.n) ~= "table" then return end
    for _, c in ipairs(type(t.c) == "table" and t.c or {}) do
        local n = type(c) == "table" and t.n[tonumber(c[1]) or 0]
        if type(n) == "string" then TeamCorpse(n, tonumber(c[2])) end
    end
    -- inside an instance the game hides who died: the looter's corpses name the kills here too
    -- (a boss has its name from its encounter)
    if tostring(Zone()):sub(1, 2) == "i:" then
        local coins = {}   -- (one entry per corpse with coins; items tell of a name only once)
        local function Tell(n)
            if n ~= "(unknown NPC)" and not (type(t.o) == "table" and t.o[n]) and Ledger.KindOf(n, nil, nil, (Zone())) ~= "dungeon boss" then Ledger.NameCorpse(n, nil, "told") end
        end
        for _, c in ipairs(type(t.c) == "table" and t.c or {}) do
            local n = type(c) == "table" and t.n[tonumber(c[1]) or 0]
            if type(n) == "string" then coins[n] = true Tell(n) end
        end
        for _, n in ipairs(t.n) do if type(n) == "string" and not coins[n] then Tell(n) end end
    end
    -- the items: only those handed to this character, if the message says so of an item
    local list, mine, from = {}, {}, {}   -- from[item ID] = { n = how many NPCs, [NPC] = true }
    for _, it in ipairs(type(t.i) == "table" and t.i or {}) do
        local id = type(it) == "table" and tonumber(it[1])
        local n = id and t.n[tonumber(it[2]) or 0]
        local to = id and type(it[3]) == "string" and it[3] or nil
        if type(n) == "string" and not (type(t.o) == "table" and t.o[n]) and (not to or ns.IsSelf(to)) then
            list[#list + 1] = { id = id, n = n, to = to }
            if to then mine[id] = true end
        end
    end
    for i = #list, 1, -1 do if mine[list[i].id] and not list[i].to then table.remove(list, i) end end
    for _, x in ipairs(list) do
        local f = from[x.id] or { n = 0 }
        from[x.id] = f
        if not f[x.n] then f[x.n], f.n = true, f.n + 1 end
    end
    for _, x in ipairs(list) do TeamItem(x.id, x.n, from[x.id].n == 1) end
end)
ns.On("LOOT_CLOSED", function()
    local now = GetTime()
    for _, e in pairs(lootItems) do e.t = now end
end)
-- an item's source: from this window, or one closed a moment ago
function ItemFrom(id)
    local e = id and lootItems[id]
    if e and (Recent("loot") or GetTime() - e.t < 15) then return e end
end

end

---------------------------------------------------------------------------
-- Money
---------------------------------------------------------------------------
local lastMoney
local function Money()
    local m = Plain(Safe(GetMoney))
    return tonumber(m)
end
ns.On("PLAYER_MONEY", function()
    local m = Money()
    if not m then return end
    if lastMoney and m ~= lastMoney then
        local delta = m - lastMoney
        local st = MoneySource(delta)
        local n, src
        if st == "loot" and lootFrom then n, src, st = lootFrom.n, lootFrom.s, lootFrom.kind or "loot"
        elseif st == "quest" and lastQuest and GetTime() - lastQuest.t < 5 and lastQuest.e then n, src = lastQuest.e.n, lastQuest.e.s
        -- a quest that costs money: paid with the turn-in (told before it: QuestLater)
        elseif st == "other" and delta < 0 and lastQuest and GetTime() - lastQuest.t < 2 and lastQuest.e then st, n, src = "quest", lastQuest.e.n, lastQuest.e.s end
        local d
        if st == "vendor" then n, d = VendorName(), delta > 0 and "sold" or "bought"
        elseif st == "repair" then n = VendorName()
        elseif st == "flight" and FlightDest then n = FlightDest()
        elseif st == "auction" and delta < 0 then d = (bidAt and GetTime() - bidAt < 5) and "bid" or "deposit" end
        -- a group's looted coins: the looter's corpse money is shared - the others get
        -- their share without a loot window ("Your share of the loot is ...")
        local share = delta > 0 and (st == "other" or st == "loot") and not d and ShareMoney and ShareMoney()
        if share then st, d, n = "corpse", "share", nil end
        -- repaired and sold told as one sum: both on their own (the positive case: Flush)
        local rep, sold = Ledger.repair, nil
        if st == "repair" and rep and GetTime() - rep.t < 10 then
            if rep.cost + delta > 0 then
                sold = rep.cost + delta
                delta = -rep.cost
            end
            Ledger.repair = nil
        end
        local fields = { k = "money", st = st, a = delta, n = n, s = src, d = d }
        -- money taken from a mail: its mail's details (auction sold / outbid, the sender);
        -- several mails' money told at once: one event per mail
        local parts = st == "mail" and delta > 0 and MailMoneyFields and MailMoneyFields(delta)
        if parts then
            for _, part in ipairs(parts) do
                local f = { k = "money", st = st, a = part.money }
                for k, v in pairs(part.fields) do f[k] = v end
                -- (its note from the hook is not needed any more)
                for i = #notes, 1, -1 do
                    if notes[i].k == "money" and notes[i].a == part.money then table.remove(notes, i) break end
                end
                Ledger.Add(f)
            end
        else
            local e = Ledger.Add(fields)
            if e and ((st == "quest" and not n) or (st == "other" and delta < 0)) then Ledger.QuestLater(e) end
            if e and share then ShareTold(e) end
            if e and not share and (st == "other" or st == "loot") and not d and delta > 0 and OtherMoney then OtherMoney(e) end
            if e and not share and (st == "corpse" or st == "loot") and not d and delta > 0 and LooterMoney then LooterMoney(e) end
            if e and st == "vendor" and VendorMoney then VendorMoney(e) end
            if sold then
                local s = Ledger.Add({ k = "money", st = "vendor", a = sold, n = n, d = "sold" })
                if s and VendorMoney then VendorMoney(s) end
            end
            if e and st == "auction" and d == "deposit" and AuctionDeposit then AuctionDeposit(e) end
        end
    end
    lastMoney = m
end)

---------------------------------------------------------------------------
-- Experience: the messages tell kills, quests and exploring; what the game added
-- beyond them in the same moment is "other" (so the day adds up)
---------------------------------------------------------------------------
local lastXP, lastMax, lastLevel
local observed, explained = 0, 0
local reconcile
local function ReadXP()
    local xp, max, lv = tonumber(Plain(Safe(UnitXP, "player"))), tonumber(Plain(Safe(UnitXPMax, "player"))), Level()
    if lv and max and max > 0 then   -- (what each level needs, as seen on this account)
        local d = DB()
        d.xpNeed = d.xpNeed or {}
        d.xpNeed[lv] = max
    end
    return xp, max, lv
end
local Reconcile
local recentOther = {}  -- { { e, t } } experience booked as "other" a moment ago
local questXP           -- { a, t }: a quest's experience just counted (its chat line is not counted again)
-- the rested bonus of kills when the chat line doesn't tell it: the rested pool
-- (GetXPExhaustion) before and after a moment of experience; its drop is the bonus.
-- (Depending on the game's rules the pool shrinks by the bonus or by all of the
-- experience gained: learned from a kill that didn't empty the pool.)
local pool              -- the rested pool before this moment of experience
local pending = {}      -- kill experience of this moment without a known bonus
local function ReadPool() return tonumber(Plain(Safe(GetXPExhaustion))) or 0 end
local function RestedBonus()
    local now = ReadPool()
    local before = pool
    pool = now
    if not before or #pending == 0 then return end
    local drop = before - now
    local total = 0
    for _, e in ipairs(pending) do total = total + (e.a or 0) end
    if drop <= 0 or total <= 0 then return end
    local d = DB()
    -- one kill, pool left: how the pool shrinks (1 = by the bonus, 0.5 = by everything gained)
    if #pending == 1 and now > 0 then
        local r = drop / total
        if r > 0.9 and r < 1.1 then d.restFactor = 0.5
        elseif r > 0.45 and r < 0.55 then d.restFactor = 1 end
    end
    local bonus = d.restFactor and drop * d.restFactor or drop
    bonus = math.min(bonus, total / 2)   -- the bonus is never more than the kill's own experience
    for _, e in ipairs(pending) do
        e.rb = math.floor(bonus * (e.a or 0) / total + 0.5)
        if e.rb > 0 then
            AddRested(e, e.rb)
            Save(e)
            for _, fn in ipairs(listeners) do pcall(fn, e) end
        else e.rb = nil end
    end
end
-- the pool changed without experience (resting): taken a moment later, so a change
-- that comes just before a kill's experience still counts as that kill's
ns.On("UPDATE_EXHAUSTION", function()
    C_Timer.After(3, function() if not reconcile then pool = ReadPool() end end)
end)
local function Later()
    if not reconcile and not pool then pool = ReadPool() end
    if reconcile then reconcile:Cancel() end
    reconcile = C_Timer.NewTimer(2, Reconcile)
end
local function Explain(amount) explained = explained + (amount or 0) Later() end
function Reconcile()
    reconcile = nil
    RestedBonus()
    wipe(pending)
    local rest = observed - explained
    if rest > 0 then
        local e = Ledger.Add({ k = "xp", st = "other", a = rest })
        if e then
            recentOther[#recentOther + 1] = { e = e, t = GetTime() }
            if #recentOther > 10 then table.remove(recentOther, 1) end
        end
    end
    observed, explained = 0, 0
end
-- experience told late (a quest's turn-in can come seconds after its experience):
-- taken from an "other" of the last seconds; true when it was there
local function Claim(amount, fields)
    local now = GetTime()
    for i = #recentOther, 1, -1 do
        local o = recentOther[i]
        if now - o.t <= 10 and (o.e.a or 0) >= amount then
            local e = o.e
            Shift(e, -amount)
            if e.a == amount then
                -- all of it: the event becomes this one
                for k, v in pairs(fields) do e[k] = v end
                table.remove(recentOther, i)
                Shift(e, amount)
                Save(e)
                for _, fn in ipairs(listeners) do pcall(fn, e) end
            else
                e.a = e.a - amount
                Save(e)
                Ledger.Add(fields)
            end
            return true
        end
    end
end
ns.On("PLAYER_XP_UPDATE", function(unit)
    if unit and unit ~= "player" then return end
    local xp, max, lv = ReadXP()
    if not (xp and max and lv) then return end
    if lastXP and lastLevel then
        local gained
        if lv == lastLevel then gained = xp - lastXP
        elseif lv > lastLevel and lastMax then gained = (lastMax - lastXP) + xp end
        if gained and gained > 0 then
            observed = observed + gained
            Later()
        end
    end
    lastXP, lastMax, lastLevel = xp, max, lv
end)

-- "Kobold dies, you gain 120 experience. (+60 exp Rested bonus, +12 group bonus)"
local xpPat
local function XPPattern()
    if xpPat == nil then
        local fmt = COMBATLOG_XPGAIN_FIRSTPERSON
        xpPat = type(fmt) == "string" and ("^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
            :gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)")) or "^(.-) dies, you gain (%d+) experience"
        xpPat = xpPat:gsub("%%%.$", "")   -- the bonus part may follow the full stop
    end
    return xpPat
end
ns.On("CHAT_MSG_COMBAT_XP_GAIN", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    local name, xp = text:match(XPPattern())
    xp = tonumber(xp)
    if not (name and xp) then
        xp = tonumber(text:match("(%d+)"))   -- "You gain 120 experience." (unnamed)
        if not xp then return end
    end
    local rb = tonumber(text:match("%+(%d+) exp [Rr]ested")) or tonumber(text:match("%+(%d+)[^,%)]*[Rr]ested"))
    local gb = tonumber(text:match("%+(%d+) [Gg]roup")) or tonumber(text:match("%+(%d+)[^,%)]*[Gg]roup"))
    -- a quest's experience told once more in the chat (unnamed): already counted
    if not name and questXP and questXP.a == xp and GetTime() - questXP.t < 5 then
        questXP = nil
        return
    end
    local s = lastKill and name and lastKill.n == name and GetTime() - lastKill.t < 3 and lastKill.s or nil
    Explain(xp)
    local e = Ledger.Add({ k = "xp", st = name and "kill" or "other", n = name, s = s, a = xp, rb = rb, gb = gb })
    if e and not rb and name then pending[#pending + 1] = e end
    -- unnamed: a quest told a moment later takes it over (Claim)
    if e and not name then
        recentOther[#recentOther + 1] = { e = e, t = GetTime() }
        if #recentOther > 10 then table.remove(recentOther, 1) end
    end
end)

-- exploring: "Discovered Goldshire: 120 experience gained"
local explorePat
ns.On("CHAT_MSG_SYSTEM", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    if explorePat == nil then
        local fmt = ERR_ZONE_EXPLORED_XP
        explorePat = type(fmt) == "string" and ("^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
            :gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)")) or false
    end
    if explorePat then
        local place, xp = text:match(explorePat)
        xp = tonumber(xp)
        if xp and xp > 0 then
            Explain(xp)
            Ledger.Add({ k = "xp", st = "explore", n = place, a = xp })
            return
        end
    end
    -- "Blackrock Depths has been reset.": its runs can't be continued
    local reset = INSTANCE_RESET_SUCCESS and text:match("^" .. INSTANCE_RESET_SUCCESS:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%d?%$?s", "(.-)") .. "$")
    if reset then
        for _, r in ipairs(DB().runs) do if r.n == reset then r.reset = true end end
    end
end)

---------------------------------------------------------------------------
-- Level, professions, quests
---------------------------------------------------------------------------
ns.On("PLAYER_LEVEL_UP", function(level)
    level = tonumber(Plain(level))
    if level and Me() then
        local old = LevelRec(Me(), level - 1)
        if old and not old.done then old.done = time() end
        LevelRec(Me(), level).from = 1   -- (recorded from its first second)
    end
    if level then Ledger.Add({ k = "level", st = "level", n = "Level " .. level, s = level, a = 1, lv = level }) end
end)

-- weapon skills and Defense (the same message as professions): the skill list's
-- "Weapon Skills" section, else the known names
local WEAPON = {}
for _, n in ipairs({ "Swords", "Two-Handed Swords", "Axes", "Two-Handed Axes", "Maces", "Two-Handed Maces",
    "Daggers", "Staves", "Polearms", "Fist Weapons", "Unarmed", "Bows", "Guns", "Crossbows", "Thrown", "Wands",
    "Defense", "Dual Wield" }) do WEAPON[n] = true end
local function IsWeaponSkill(name)
    if WEAPON[name] then return true end
    if type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" then return false end
    local header
    for i = 1, tonumber(Plain(Safe(GetNumSkillLines))) or 0 do
        local skill, isHeader = Safe(GetSkillLineInfo, i)
        skill = Plain(skill)
        if isHeader then header = skill
        elseif skill == name then
            local h = type(header) == "string" and header or ""
            local weaponHeader = _G.SKILL_TYPE_WEAPON or "Weapon Skills"
            return h == weaponHeader or h:lower():find("weapon", 1, true) ~= nil
        end
    end
    return false
end

-- "Your skill in Mining has increased to 248."
local skillPat
ns.On("CHAT_MSG_SKILL", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    if skillPat == nil then
        local fmt = ERR_SKILL_UP_SI
        skillPat = type(fmt) == "string" and ("^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
            :gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)")) or false
    end
    if not skillPat then return end
    local prof, rank = text:match(skillPat)
    rank = tonumber(rank)
    if prof and rank then
        local d = DB()
        d.ranks = d.ranks or {}
        local key = Me() .. "|" .. prof
        local before = d.ranks[key]
        d.ranks[key] = rank
        Ledger.Add({ k = IsWeaponSkill(prof) and "wskill" or "prof", st = prof, n = prof, s = rank,
            a = before and math.max(1, rank - before) or 1 })
    end
end)

local function QuestTitle(id)
    local t = C_QuestLog and C_QuestLog.GetTitleForQuestID and Plain(Safe(C_QuestLog.GetTitleForQuestID, id))
    return t
end
-- rewards told before their quest (the order varies): they wait here for it
Ledger.early = {}   -- { { e, link, t } }
function Ledger.QuestLater(e, link)
    local early = Ledger.early
    early[#early + 1] = { e = e, link = link, t = GetTime() }
    if #early > 10 then table.remove(early, 1) end
end
-- quest: its event; given: items handed out with an accepted quest, not rewards
function Ledger.TakeEarly(quest, given)
    local now, early = GetTime(), Ledger.early
    for i = #early, 1, -1 do
        local x, e = early[i], early[i].e
        if now - x.t > 1.5 then table.remove(early, i)
        elseif e.k == "loot" or not given then
            table.remove(early, i)
            Ledger.SetKind(e, "quest")
            if e.k == "money" then e.n, e.s = quest.n, quest.s
            else e.r = quest.n if e.k == "rep" then e.s = quest.s end end
            if given then e.d = "given with"
            elseif x.link then quest.r = quest.r and (quest.r .. "|" .. x.link) or x.link Save(quest) end
            Save(e)
            for _, fn in ipairs(listeners) do pcall(fn, e) end
        end
    end
end
-- Ledger.lastAbandon = { n, t }
-- an item that left just before its quest was told as turned in / with an abandoned quest
function Ledger.LeftWithQuest(p)
    if lastQuest and lastQuest.e and lastQuest.t >= p.t and lastQuest.t - p.t < 1.5 then return { st = "quest", d = "handed in", r = lastQuest.e.n } end
    local class = C_Item and C_Item.GetItemInfoInstant and select(6, Safe(C_Item.GetItemInfoInstant, p.id))
    if Ledger.lastAbandon and math.abs(Ledger.lastAbandon.t - p.t) < 2 and Plain(class) == (Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12) then
        return { st = "quest", d = "abandoned", r = Ledger.lastAbandon.n }
    end
end
ns.On("QUEST_TURNED_IN", function(questID, xp, money)
    questID, xp, money = tonumber(Plain(questID)), tonumber(Plain(xp)), tonumber(Plain(money))
    if not questID then return end
    Hint("quest")
    local e = Ledger.Add({ k = "quest", st = "turnin", s = questID, n = QuestTitle(questID), a = 1 })
    lastQuest = { e = e, t = GetTime() }
    if e then Ledger.TakeEarly(e) end
    if xp and xp > 0 then
        local fields = { k = "xp", st = "quest", s = questID, n = e and e.n, a = xp }
        if not Claim(xp, fields) then
            Explain(xp)
            Ledger.Add(fields)
            questXP = { a = xp, t = GetTime() }
        end
    end
end)
ns.On("QUEST_ACCEPTED", function(a, b)
    local questID = tonumber(Plain(b)) or tonumber(Plain(a))   -- (logIndex, questID) on older clients
    local e = questID and Ledger.Add({ k = "quest", st = "accept", s = questID, n = QuestTitle(questID), a = 0 })
    if e then
        Ledger.TakeEarly(e, true)
        C_Timer.After(1, function() Ledger.TakeEarly(e, true) end)   -- (an item that comes just after it)
    end
end)
-- abandoned: removed from the log without being turned in
local turnedIn = {}
ns.On("QUEST_TURNED_IN", function(questID) questID = tonumber(Plain(questID)) if questID then turnedIn[questID] = GetTime() end end)
ns.On("QUEST_REMOVED", function(questID)
    questID = tonumber(Plain(questID))
    if not questID then return end
    local t = GetTime()
    C_Timer.After(1, function()
        if turnedIn[questID] and GetTime() - turnedIn[questID] < 5 then return end
        local done = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and Plain(Safe(C_QuestLog.IsQuestFlaggedCompleted, questID))
        if not done then Ledger.lastAbandon = { n = QuestTitle(questID), t = t } end
        if not done then Ledger.Add({ k = "quest", st = "abandon", s = questID, n = QuestTitle(questID), a = 0 }) end
    end)
end)

---------------------------------------------------------------------------
-- Reputation and currencies
---------------------------------------------------------------------------
local repPats
ns.On("CHAT_MSG_COMBAT_FACTION_CHANGE", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    if not repPats then
        repPats = {}
        for _, g in ipairs({ { "FACTION_STANDING_INCREASED", 1 }, { "FACTION_STANDING_DECREASED", -1 },
            { "FACTION_STANDING_INCREASED_GENERIC", 1 }, { "FACTION_STANDING_DECREASED_GENERIC", -1 } }) do
            local fmt = _G[g[1]]
            if type(fmt) == "string" then
                repPats[#repPats + 1] = { "^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
                    :gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)") .. "$", g[2] }
            end
        end
    end
    for _, p in ipairs(repPats) do
        local faction, amount = text:match(p[1])
        if faction then
            amount = (tonumber(amount) or 0) * p[2]
            local now = GetTime()
            local st, src, from = "other", nil, nil
            if lastQuest and now - lastQuest.t < 3 then st, src, from = "quest", lastQuest.e and lastQuest.e.s, lastQuest.e and lastQuest.e.n
            elseif lastKill and now - lastKill.t < 3 then st, src, from = "kill", lastKill.s, lastKill.n end
            local e = Ledger.Add({ k = "rep", st = st, s = src, n = faction, a = amount, r = from })
            if e and st == "other" then Ledger.QuestLater(e) end
            return
        end
    end
end)

ns.On("CURRENCY_DISPLAY_UPDATE", function(id, quantity, change, gainSource)
    id, change = tonumber(Plain(id)), tonumber(Plain(change))
    if not (id and change and change ~= 0) then return end
    local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Safe(C_CurrencyInfo.GetCurrencyInfo, id)
    local name = type(info) == "table" and Plain(info.name) or nil
    gainSource = Plain(gainSource)
    Ledger.Add({ k = "cur", st = gainSource and tostring(gainSource) or "other", s = id, n = name, a = change,
        q = type(info) == "table" and Plain(info.quality) or nil })
end)

---------------------------------------------------------------------------
-- Items: "You receive loot: [Linen Cloth]x2." / "You receive item: ..." / "You create: ..."
---------------------------------------------------------------------------
local MadeBy, CraftSpell
Ledger.SALT, Ledger.SALT_RAW = 15409, 8150   -- Refined Deeprock Salt, only made with the Salt Shaker, from Deeprock Salt
local expectItem = {}   -- [item ID] = { t, n }: n recorded from a mail / trade, their chat lines are skipped
local function Expect(id)
    local x = expectItem[id]
    if x and GetTime() - x.t < 5 then x.n, x.t = x.n + 1, GetTime()
    else expectItem[id] = { t = GetTime(), n = 1 } end
end

-- what made a created item: the profession of the crafting window (open, or closed a
-- moment ago), else the spell cast a moment ago (conjuring and the like)
local function ProfessionName()
    local T = C_TradeSkillUI
    if T and T.GetBaseProfessionInfo then
        local info = Safe(T.GetBaseProfessionInfo)
        if type(info) == "table" and Plain(info.professionName) and info.professionName ~= "" then return Plain(info.professionName) end
    end
    if T and T.GetTradeSkillLine then
        local name = Nth(2, T.GetTradeSkillLine)
        if type(name) == "string" and name ~= "" then return name end
    end
    for _, f in ipairs({ "GetTradeSkillLine", "GetCraftDisplaySkillLine" }) do
        local name = Nth(1, _G[f])
        if type(name) == "string" and name ~= "" and name ~= "UNKNOWN" then return name end
    end
end
local function CraftOpen() craft.open = true craft.name = ProfessionName() or craft.name end
local function CraftClosed() craft.open, craft.closedAt = false, GetTime() end
for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "CRAFT_SHOW", "CRAFT_UPDATE" }) do ns.On(ev, CraftOpen) end
for _, ev in ipairs({ "TRADE_SKILL_CLOSE", "CRAFT_CLOSE" }) do ns.On(ev, CraftClosed) end
-- the spell that is making something now: on the created item and on its materials (mk)
function CraftSpell()
    if cast and GetTime() - (cast.done or cast.t) < 10 then return cast.name end
end
function MadeBy()
    if craft.name and (craft.open or (craft.closedAt and GetTime() - craft.closedAt < 10)) then return craft.name end
    -- the cast of a moment ago (counted from its end: a long craft), its profession if it was a craft
    if cast and GetTime() - (cast.done or cast.t) < 10 then return cast.prof or cast.name end
end

-- an item event from a link: quality and vendor price (filled in a moment later when not cached)
local function AddItem(link, count, fields)
    if type(link) ~= "string" then return end
    local id = tonumber(link:match("item:(%d+)"))
    local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    -- (a link of an item not loaded yet may come without its name: "[]")
    local name = link:match("%[(.-)%]")
    if name == "" then name = nil end
    local key = Ledger.ItemKey(link)
    local ref = key == id and id or link   -- (the ID alone gives a name without its suffix)
    local e = { k = "loot", s = id, _key = key, _link = link, n = name or Nth(1, GetInfo, ref), a = count,
        q = tonumber(Nth(3, GetInfo, link)), v = tonumber(Nth(11, GetInfo, link)) }
    for k, v in pairs(fields) do e[k] = v end
    e = Ledger.Add(e)
    if e and (e.v == nil or e.q == nil or not e.n) then
        local tries = 0
        local function Fill()
            tries = tries + 1
            local v, q, n = Nth(11, GetInfo, ref), Nth(3, GetInfo, ref), Nth(1, GetInfo, ref)
            if v ~= nil or q ~= nil or n ~= nil then
                e.v, e.q = e.v or tonumber(v), e.q or tonumber(q)
                if not e.n and type(n) == "string" and n ~= "" then e.n = n end
                Save(e)
                for _, fn in ipairs(listeners) do pcall(fn, e) end
            end
            if (e.v == nil or e.q == nil or not e.n) and tries < 8 then C_Timer.After(1, Fill) end
        end
        if id and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
        C_Timer.After(0.5, Fill)
    end
    return e
end

local lootPats
local function LootPatterns()
    if lootPats then return lootPats end
    lootPats = {}
    for _, g in ipairs({ { "LOOT_ITEM_SELF_MULTIPLE", "loot" }, { "LOOT_ITEM_SELF", "loot" },
        { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "pushed" }, { "LOOT_ITEM_PUSHED_SELF", "pushed" },
        { "LOOT_ITEM_CREATED_SELF_MULTIPLE", "create" }, { "LOOT_ITEM_CREATED_SELF", "create" } }) do
        local fmt = _G[g[1]]
        if type(fmt) == "string" then
            lootPats[#lootPats + 1] = { "^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
                :gsub("%%%d?%$?s", "(.+)"):gsub("%%%d?%$?d", "(%%d+)") .. "$", g[2] }
        end
    end
    return lootPats
end
ns.On("CHAT_MSG_LOOT", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    for _, p in ipairs(LootPatterns()) do
        local link, count = text:match(p[1])
        if link then
            count = tonumber(count) or 1
            local id = tonumber(link:match("item:(%d+)"))
            local name = link:match("%[(.-)%]")
            local quality, value
            if id and C_Item and C_Item.GetItemQualityByID then quality = Plain(Safe(C_Item.GetItemQualityByID, id)) end
            local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
            value = Nth(11, GetInfo, link)
            quality = quality or Nth(3, GetInfo, link)
            local st = p[2]
            local now = GetTime()
            -- taken from a mail / received in a trade: recorded there already
            local x = id and expectItem[id]
            if x and now - x.t < 5 and st == "pushed" then
                x.n = x.n - 1
                if x.n <= 0 then expectItem[id] = nil end
                return
            end
            -- an item at the mailbox the hook couldn't read (the game emptied the mail
            -- at once): the mail that held it, from the inbox list
            if st == "pushed" and id and Recent("mail") and MailItemFields then
                local f = MailItemFields(id)
                if f then
                    f.a = count
                    AddItem(link, count, f)
                    return
                end
            end
            local fromQuest = lastQuest and now - lastQuest.t < (st == "pushed" and 5 or 3)
            if st == "pushed" or st == "loot" then
                if fromQuest then st = "quest"
                elseif st == "loot" or Recent("loot") then st = "loot"
                elseif Recent("vendor") then st = "vendor"
                elseif Recent("mail") then st = "mail"
                elseif Recent("trade") then st = "trade"
                elseif Recent("auction") then st = "auction"
                else st = "other" end
            end
            -- made with an item (Salt Shaker): the game says "You receive ...", not "You create ..."
            if (st == "loot" or st == "other") and id == Ledger.SALT then st = "create" end
            local slotInfo = ItemFrom(id)
            -- (not in the last window: given by the master looter, a roll won - not from that window's source)
            local from = st == "loot" and (slotInfo and slotInfo.kind and slotInfo or (Ledger.unread and Recent("loot") and lootFrom))
            -- a quest item: told by the loot window, else the item's class "Quest"
            local qi = slotInfo and slotInfo.qi
            if qi == nil and id and C_Item and C_Item.GetItemInfoInstant then
                local classID = select(6, ns.Safe(C_Item.GetItemInfoInstant, id))
                if classID == (Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12) then qi = 0 end
            end
            if from and from.kind then st = from.kind end
            -- not looted here (master loot, a roll won): the looter told its corpse
            local teamSrc = st == "loot" and TeamItemSource and TeamItemSource(id)
            if teamSrc then st = "corpse" end
            local d, r, mk
            if st == "other" and qi and cast and cast.done and now - cast.done < 1.5 then r = cast.name end   -- (a sample taken, ...)
            if st == "create" and CraftSpell then mk = CraftSpell() end
            if st == "vendor" then d, r = "bought", VendorName()
            elseif st == "create" then r = MadeBy()
            elseif (st == "corpse" or st == "loot") and LootMark then d = LootMark(id, quality) end
            local e = Ledger.Add({ k = "loot", st = st, s = id, _link = link, n = name, a = count, q = quality, v = tonumber(Plain(value)), qi = qi, d = d,
                ah = (LOOTED_FROM[st] or st == "create" or st == "disenchant") and Ledger.AuctionPrice(link) or nil, mk = mk,
                r = r or (teamSrc and teamSrc.n) or (from and from.n) or (st == "quest" and lastQuest.e and lastQuest.e.n) or nil })
            if e and st == "other" then Ledger.QuestLater(e, link) end
            if e and st == "loot" and TeamItemLater then TeamItemLater(id, e) end
            if e and id and (st == "corpse" or st == "loot") and d == nil and LootLater then LootLater(id, e) end
            if e and d == "bought" and VendorItem then VendorItem(e) end
            -- price / quality not known yet (item not in the cache): filled in a moment later
            if e and id and (e.v == nil or e.q == nil) then
                local tries = 0
                local function Fill()
                    tries = tries + 1
                    local v, q = Nth(11, GetInfo, link), Nth(3, GetInfo, link)
                    if v ~= nil or q ~= nil then
                        e.v, e.q = e.v or tonumber(v), e.q or tonumber(q)
                        Save(e)
                        for _, fn in ipairs(listeners) do pcall(fn, e) end
                    elseif tries < 5 then C_Timer.After(1, Fill) end
                end
                C_Timer.After(0.5, Fill)
            end
            -- a quest's reward: noted on the quest too
            if st == "quest" and lastQuest.e then
                lastQuest.e.r = lastQuest.e.r and (lastQuest.e.r .. "|" .. link) or link
                Save(lastQuest.e)
            end
            return
        end
    end
end)

---------------------------------------------------------------------------
-- Vendors, the auction house, mail and trades
---------------------------------------------------------------------------
-- a partner's name: a team member's full name (and true), else the name as given
local function Partner(name)
    name = Plain(name)
    if type(name) ~= "string" or name == "" then return nil, false end
    local key = ns.Resolve and ns.Resolve(name)
    if key then return key, true end
    return name, false
end

-- bag contents: [Ledger.ItemKey] = { id, n = count, link }
local function Bags()
    local out = {}
    local GetSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
    local GetInfo = C_Container and C_Container.GetContainerItemInfo
    -- (the reagent bag too: ns.BAGS is the last equipped bag)
    for bag = 0, (ns.BAGS or NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
        for slot = 1, (tonumber((Safe(GetSlots, bag))) or 0) do
            local info = GetInfo and Safe(GetInfo, bag, slot)
            local id = type(info) == "table" and Plain(info.itemID)
            if id then
                local link = Plain(info.hyperlink)
                local key = Ledger.ItemKey(link, id)
                local b = out[key] or { id = id, n = 0, link = link }
                b.n = b.n + (tonumber(Plain(info.stackCount)) or 1)
                out[key] = b
            end
        end
    end
    return out
end
-- Which sold items a sum of money was for. Sold quickly, the game tells the money of several
-- items at once, and in another order than the items leave the bags: so they are matched by
-- the vendor's prices, not by their order.
--   moneys = { { a }, ... }; items = { { w = its vendor price for all pieces or nil }, ... }
--   final: nothing more is coming. Sets x.m on the items and x.used on the moneys.
function Ledger.MatchSales(moneys, items, final)
    -- items left (known prices, 14 at most) that add up to the sum exactly, the fewest
    local function Subset(sum)
        local list = {}
        for _, it in ipairs(items) do if not it.m and it.w and it.w > 0 and #list < 14 then list[#list + 1] = it end end
        local function Try(from, rest, count, out)
            if count == 0 then return rest == 0 end
            for i = from, #list - count + 1 do
                if list[i].w <= rest then
                    out[count] = list[i]
                    if Try(i + 1, rest - list[i].w, count - 1, out) then return true end
                end
            end
            return false
        end
        for count = 1, #list do
            local out = {}
            if Try(1, sum, count, out) then return out end
        end
    end
    Ledger.SalesSubset = Subset
    for pass = 1, 2 do   -- single items first
        for _, mo in ipairs(moneys) do
            if not mo.used then
                if pass == 1 then
                    for _, it in ipairs(items) do if not it.m and it.w == mo.a then it.m, mo.used = it.w, true break end end
                else
                    local set = Subset(mo.a)
                    if set then mo.used = true for _, it in ipairs(set) do it.m = it.w end end
                end
            end
        end
    end
    if not final then return end
    -- all that is left of both adds up
    local sumM, sumW, left = 0, 0, 0
    for _, mo in ipairs(moneys) do if not mo.used then sumM = sumM + mo.a end end
    for _, it in ipairs(items) do if not it.m then sumW, left = sumW + (it.w or -1e12), left + 1 end end
    if left > 0 and sumM > 0 and sumM == sumW then
        for _, mo in ipairs(moneys) do mo.used = true end
        for _, it in ipairs(items) do it.m = it.m or it.w end
        return
    end
    -- a price not known, or a little less (damaged): the nearest one; one of both left: these
    local open = 0
    for _, mo in ipairs(moneys) do if not mo.used then open = open + 1 end end
    local one = open == 1 and left == 1
    for _, mo in ipairs(moneys) do
        if not mo.used then
            local best, off
            for _, it in ipairs(items) do
                if not it.m then
                    local d = it.w and math.abs(it.w - mo.a) or mo.a * 0.31
                    if (one or not it.w or d <= it.w * 0.3) and (not off or d < off) then best, off = it, d end
                end
            end
            if best then best.m, mo.used = mo.a, true end
        end
    end
end
-- vendor: each sale / purchase as it happens. A sale: the money (PLAYER_MONEY) and
-- what left the bags (BAG_UPDATE_DELAYED) are matched (Ledger.MatchSales) within a few
-- seconds; the item event gets its money (m), the money event is marked (lk) - one
-- row per item. A purchase: the money and the item ("You receive item"), in order.
local sale = { money = {}, items = {} }   -- not paired yet: { e = money event, a, t } / { link, n, t, w = its price }
local buy = { money = {}, items = {}, bag = {} }   -- money events / item events / { id, link, n, t } come into the bags
local BUY_LATE = 0.7   -- a purchase without its chat line (a buyback): its bag change after this
local PAIR_WAIT = 3
local function Link(money, item)
    item.m = money.a
    money.lk = 1
    Save(item)
    Save(money)
    for _, fn in ipairs(listeners) do pcall(fn, item) pcall(fn, money) end
end
local function SoldItem(it, money)
    local e = AddItem(it.link, -it.n, { st = "vendor", d = "sold", r = VendorName() or it.vendor })
    if e and money then e.m = money Save(e) for _, fn in ipairs(listeners) do pcall(fn, e) end end
end
-- final: these waited long enough, what doesn't match stays on its own
function Ledger.PairSales(final)
    if #sale.items == 0 then return end
    Ledger.MatchSales(sale.money, sale.items)
    -- a repair told in one sum with a sale: the sale is that much more
    local rep = Ledger.repair
    if final and rep and GetTime() - rep.t < 10 then
        for _, mo in ipairs(sale.money) do
            local set = not mo.used and Ledger.SalesSubset(mo.a + rep.cost)
            if set then
                mo.used = true
                for _, it in ipairs(set) do it.m = it.w end
                local add = Ledger.Add({ k = "money", st = "vendor", a = rep.cost, n = mo.e.n, d = "sold", lk = 1 })
                if add then Ledger.Add({ k = "money", st = "repair", a = -rep.cost, n = mo.e.n }) end
                Ledger.repair = nil
                break
            end
        end
    end
    if final then Ledger.MatchSales(sale.money, sale.items, true) end
    for i = #sale.money, 1, -1 do
        local mo = sale.money[i]
        if mo.used then
            table.remove(sale.money, i)
            mo.e.lk = 1
            Save(mo.e)
            for _, fn in ipairs(listeners) do pcall(fn, mo.e) end
        end
    end
    local i = 1
    while sale.items[i] do
        if sale.items[i].m then
            local it = table.remove(sale.items, i)
            SoldItem(it, it.m)
        else i = i + 1 end
    end
end
local function PairUp()
    Ledger.PairSales()
    while #buy.money > 0 and #buy.items > 0 do
        Link(table.remove(buy.money, 1).e, table.remove(buy.items, 1).e)
    end
    -- money paid without an item told (a buyback has no chat line): what came into the bags
    local now = GetTime()
    while #buy.money > 0 and #buy.bag > 0 and now - buy.money[1].t >= BUY_LATE do
        local b = table.remove(buy.bag, 1)
        local e = AddItem(b.link, b.n, { st = "vendor", d = "bought", r = VendorName() })
        local m = table.remove(buy.money, 1).e
        if e then Link(m, e) end
    end
end
-- an item told by its chat line / the buyback: not again from the bags
-- (its bag change may come later: then it is skipped there - buy.told)
local function BagTaken(id)
    for i, b in ipairs(buy.bag) do if b.id == id then table.remove(buy.bag, i) return end end
    if id then
        buy.told = buy.told or {}
        local x = buy.told[id]
        buy.told[id] = { n = (x and GetTime() - x.t < 5 and x.n or 0) + 1, t = GetTime() }
    end
end
-- what is left unpaired after a while: items sold on their own, money stays as it is
local function Flush(all)
    local now = GetTime()
    -- (something still coming in: the older ones wait for it, a sum can be for both)
    local newest = 0
    for _, q in ipairs({ sale.money, sale.items }) do for _, x in ipairs(q) do newest = math.max(newest, x.t) end end
    if all or now - newest > PAIR_WAIT then
        Ledger.PairSales(true)
        for _, it in ipairs(sale.items) do SoldItem(it) end
        sale.money, sale.items = {}, {}
    end
    for _, q in ipairs({ buy.money, buy.items, buy.bag }) do
        for i = #q, 1, -1 do if all or now - q[i].t > PAIR_WAIT then table.remove(q, i) end end
    end
end
local function FlushSoon() C_Timer.After(PAIR_WAIT + 0.5, function() Flush(false) end) end
-- bags compared with the last look: what left them goes to the sales
local function BagCheck()
    if not shop.bags then return end
    local now, t = Bags(), GetTime()
    for _, g in ipairs(Ledger.LeftBags(shop.bags, now, "sale")) do
        local price = tonumber(Nth(11, (C_Item and C_Item.GetItemInfo) or GetItemInfo, g.link))
        sale.items[#sale.items + 1] = { link = g.link, n = g.n, t = t, vendor = shop.name, w = price and price * g.n }
    end
    for key, b in pairs(now) do
        local id = b.id
        local came = b.n - (shop.bags[key] and shop.bags[key].n or 0)
        local told = buy.told and buy.told[id]
        if came > 0 and told and t - told.t < 5 and told.n > 0 then
            told.n = told.n - 1   -- (a purchase told by its chat line already)
        elseif came > 0 then
            buy.bag[#buy.bag + 1] = { id = id, link = b.link or ("item:" .. id), n = came, t = t }
        end
    end
    shop.bags = now
    PairUp()
    FlushSoon()
end
function VendorMoney(e)
    local q = (e.a or 0) > 0 and sale.money or buy.money
    q[#q + 1] = { e = e, a = e.a, t = GetTime() }
    PairUp()
    if (e.a or 0) < 0 then C_Timer.After(BUY_LATE + 0.1, PairUp) end
    FlushSoon()
end
function VendorItem(e)
    BagTaken(e.s)
    buy.items[#buy.items + 1] = { e = e, t = GetTime() }
    PairUp()
    FlushSoon()
end
-- a buyback: its item, read from the buyback slot (when the game still tells it)
if type(BuybackItem) == "function" then
    hooksecurefunc("BuybackItem", function(index)
        local link = Plain(Safe(GetBuybackItemLink, index))
        if type(link) ~= "string" then return end   -- (then from the bags)
        local _, _, _, count = Safe(GetBuybackItemInfo, index)
        count = tonumber(Plain(count)) or 1
        local id = tonumber(link:match("item:(%d+)"))
        if id then Expect(id) end   -- (a chat line, if one comes, is not counted again)
        local e = AddItem(link, count, { st = "vendor", d = "bought", r = VendorName() })
        if e then VendorItem(e) end
    end)
end
ns.On("MERCHANT_SHOW", function()
    shop.name = Plain(Safe(UnitName, "npc"))
    shop.last = nil
    shop.bags = Bags()
end)
ns.On("BAG_UPDATE_DELAYED", function() if shop.bags then BagCheck() end end)
ns.On("MERCHANT_CLOSED", function()
    if not shop.bags then return end   -- (the game may tell it twice)
    if shop.name then shop.last = { name = shop.name, t = GetTime() + 1 } end
    -- a last look (the bags may update late), then what is left
    C_Timer.After(1, function()
        BagCheck()
        Flush(true)
        shop.bags, shop.name = nil, nil   -- (its name stays a few seconds: shop.last)
    end)
end)

-- items destroyed on purpose (by the player or an addon, e.g. MMT's Dejunk - Source
-- Name tells which): the item on the cursor (which one, how many - picked
-- up whole or split) when the game's delete step runs (DeleteCursorItem)
local cursor = {}   -- { link, id, n, t (picked up), clearedAt }
local function CursorItem()
    local kind, id, link = Safe(GetCursorInfo)
    if Plain(kind) == "item" then return tonumber(Plain(id)), Plain(link) end
end
local function OnCursor()
    local id, link = CursorItem()
    if id then
        if cursor.id ~= id then cursor.n = nil end   -- (an item not picked up through the hooks below)
        cursor.id, cursor.link, cursor.clearedAt = id, link, nil
    elseif cursor.id and not cursor.clearedAt then
        cursor.clearedAt = GetTime()   -- (kept a moment: the delete clears it before its hook runs)
    end
end
ns.On("CURSOR_CHANGED", OnCursor)
ns.On("CURSOR_UPDATE", OnCursor)
local function Picked(n)
    local id, link = CursorItem()
    cursor.id, cursor.link, cursor.n, cursor.t, cursor.clearedAt = id, link, n, GetTime(), nil
end
local C = C_Container
if C and type(C.PickupContainerItem) == "function" then
    hooksecurefunc(C, "PickupContainerItem", function(bag, slot)
        local info = Safe(C.GetContainerItemInfo, bag, slot)
        Picked(type(info) == "table" and tonumber(Plain(info.stackCount)) or 1)
    end)
end
if C and type(C.SplitContainerItem) == "function" then
    hooksecurefunc(C, "SplitContainerItem", function(_, _, count) Picked(tonumber(Plain(count)) or 1) end)
end
if type(PickupInventoryItem) == "function" then hooksecurefunc("PickupInventoryItem", function() Picked(1) end) end
-- who destroyed it: the addon that called the delete (from the call stack), nil for the
-- player (the game's own confirmation dialog). MMT's Dejunk (Loot Distribution) by name.
local ADDON_NAMES = { MMT_LootDistribution = "MMT Dejunk" }
local function DestroyedBy()
    if type(debugstack) ~= "function" then return nil end
    local ok, stack = pcall(debugstack, 2, 20, 0)
    if not ok or type(stack) ~= "string" then return nil end
    for line in stack:gmatch("[^\n]+") do
        local addon = line:match("AddOns[/\\]([^/\\]+)[/\\]")
        if addon and not line:find("Ledger.lua", 1, true) and not addon:match("^Blizzard_") then
            return ADDON_NAMES[addon] or addon
        end
    end
end
if type(DeleteCursorItem) == "function" then
    hooksecurefunc("DeleteCursorItem", function()
        local id, link = CursorItem()
        local n = cursor.n
        if not id and cursor.id and cursor.clearedAt and GetTime() - cursor.clearedAt < 1 then
            id, link = cursor.id, cursor.link
        elseif id ~= cursor.id then
            n = nil
        end
        cursor.id, cursor.link, cursor.n, cursor.clearedAt = nil, nil, nil, nil
        if not id then return end
        Ledger.destroyed = Ledger.destroyed or {}
        table.insert(Ledger.destroyed, { id = id, key = Ledger.ItemKey(link, id), n = n or 1, t = GetTime(), took = {} })
        AddItem(link or ("item:" .. id), -(n or 1), { st = "destroyed", r = DestroyedBy() })
    end)
end

-- auction house: each auction posted as it happens - its deposit (PLAYER_MONEY) and
-- what left the bags (BAG_UPDATE_DELAYED) are paired in order, like a vendor sale:
-- one row, the item event with the deposit (m), the money event marked (lk).
-- Bids and buyouts below.
local ahBags
local post = { money = {}, items = {} }   -- not paired yet: deposit events / { link, n, t }
local function PostedItem(it, money)
    local e = AddItem(it.link, -it.n, { st = "auction", d = "posted" })
    if e and money then Link(money, e) end
end
local function PostPair()
    while #post.money > 0 and #post.items > 0 do
        PostedItem(table.remove(post.items, 1), table.remove(post.money, 1).e)
    end
end
local function PostFlush(all)
    local now = GetTime()
    for i = #post.money, 1, -1 do if all or now - post.money[i].t > PAIR_WAIT then table.remove(post.money, i) end end
    for i = #post.items, 1, -1 do
        if all or now - post.items[i].t > PAIR_WAIT then PostedItem(table.remove(post.items, i)) end
    end
end
local function PostCheck()
    if not ahBags then return end
    local now, t = Bags(), GetTime()
    for _, g in ipairs(Ledger.LeftBags(ahBags, now, "post")) do post.items[#post.items + 1] = { link = g.link, n = g.n, t = t } end
    ahBags = now
    PostPair()
    C_Timer.After(PAIR_WAIT + 0.5, function() PostFlush(false) end)
end
function AuctionDeposit(e)
    post.money[#post.money + 1] = { e = e, t = GetTime() }
    PostPair()
    C_Timer.After(PAIR_WAIT + 0.5, function() PostFlush(false) end)
end
ns.On("AUCTION_HOUSE_SHOW", function() ahBags = Bags() end)
ns.On("BAG_UPDATE_DELAYED", function() if ahBags then PostCheck() end end)
ns.On("AUCTION_HOUSE_CLOSED", function()
    if not ahBags then return end   -- (the game may tell it twice)
    C_Timer.After(1, function()
        PostCheck()
        PostFlush(true)
        ahBags = nil
    end)
end)
local function Bid() bidAt = GetTime() end
if type(PlaceAuctionBid) == "function" then hooksecurefunc("PlaceAuctionBid", Bid) end
if C_AuctionHouse then
    for _, f in ipairs({ "PlaceBid", "ConfirmCommoditiesPurchase" }) do
        if type(C_AuctionHouse[f]) == "function" then hooksecurefunc(C_AuctionHouse, f, Bid) end
    end
end

-- mail taken: auction house mail (sold / won / outbid / returned) or from a player
local AH_SUBJECTS
local function AHSubject(subject)
    if not AH_SUBJECTS then
        AH_SUBJECTS = {}
        for key, kind in pairs({ AUCTION_SOLD_MAIL_SUBJECT = "sold", AUCTION_WON_MAIL_SUBJECT = "won",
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
local function MailHeader(index)
    local ok, _, _, sender, subject, money, _, _, hasItem = pcall(GetInboxHeaderInfo, index)
    if not ok then return nil end
    return Plain(sender), Plain(subject), tonumber(Plain(money)) or 0, tonumber(Plain(hasItem)) or 0
end
-- a mail's fields: { st, d, n (the auction's item), p, tm }
local function MailFields(index)
    local sender, subject = MailHeader(index)
    local kind, item = AHSubject(subject)
    local invoice, invoiceItem = Safe(GetInboxInvoiceInfo, index)
    invoice = Plain(invoice)
    if invoice == "seller" then kind = "sold" elseif invoice == "buyer" then kind = "won" end
    if kind then return { st = "auction", d = kind, n = Plain(invoiceItem) or item } end
    local who, team = Partner(sender)
    return { st = "mail", d = "received", p = who, tm = team and 1 or nil }
end
-- the same mail told twice in one frame (two hooks of one action: AutoLootMailItem and
-- TakeInboxMoney / TakeInboxItem). Only that frame: "Open All" takes the next mail a
-- moment later at the same inbox position (the taken one is gone), and identical
-- mails (the same item sold at the same price) are separate mails.
local takenAt = {}   -- [mail index .. part] = GetTime() (constant within a frame)
local function Once(key)
    local now = GetTime()
    if takenAt[key] == now then return false end
    takenAt[key] = now
    return true
end
-- the inbox's mails with money, read whenever it changes: money taken at the
-- mailbox is matched to the mail of that amount (however fast "Open All" takes
-- them - the game may show a mail empty already when its take is told)
local inboxMoney = {}   -- { { key, money, fields, gone = GetTime() when it left the inbox } }
local inboxItems = {}   -- { { key, id, fields, gone } }: the attachments, likewise
-- what is listed now, plus what left the list less than 10 s ago (the game may drop
-- a mail / attachment before its money / item arrives)
local function Merge(old, list)
    local now, left = GetTime(), {}
    for _, m in ipairs(list) do left[m.key] = (left[m.key] or 0) + 1 end
    for _, o in ipairs(old) do
        if (left[o.key] or 0) > 0 then
            left[o.key] = left[o.key] - 1
        else
            o.gone = o.gone or now
            if now - o.gone < 10 then list[#list + 1] = o end
        end
    end
    return list
end
local function ReadInbox()
    local list, items = {}, {}
    for i = 1, tonumber(Plain(Safe(GetInboxNumItems))) or 0 do
        local sender, subject, money, hasItem = MailHeader(i)
        local base = tostring(sender) .. "|" .. tostring(subject)
        local f
        if money and money > 0 then
            f = MailFields(i)
            list[#list + 1] = { key = base .. "|" .. money, money = money,
                fields = { st = f.st, d = f.d, r = f.n, p = f.p, tm = f.tm } }
        end
        do   -- (the slots are looked at: "has item" may be a count or just true)
            f = f or MailFields(i)
            for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
                local link = Plain(Safe(GetInboxItemLink, i, a))
                local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
                if id then
                    items[#items + 1] = { key = base .. "|" .. a .. "|" .. id, id = id,
                        fields = { st = f.st, d = f.d, p = f.p, tm = f.tm } }
                end
            end
        end
    end
    inboxMoney = Merge(inboxMoney, list)
    inboxItems = Merge(inboxItems, items)
end
-- an item of this ID came at the mailbox: the details of the mail that held it (taken ones first)
function MailItemFields(id)
    local pick
    for i, m in ipairs(inboxItems) do
        if m.id == id and (m.gone or not pick) then pick = i if m.gone then break end end
    end
    if pick then return table.remove(inboxItems, pick).fields end
end
ns.On("MAIL_SHOW", function() inboxMoney, inboxItems = {}, {} ReadInbox() end)
ns.On("MAIL_INBOX_UPDATE", ReadInbox)
-- money of this amount came at the mailbox: the details of its mail
-- money of this amount came at the mailbox: its mail, or - when "Open All" takes
-- mails faster than the game tells the money - the 2 to 4 mails that add up to it
-- exactly (taken ones first). Returns { { money, fields }, ... } or nil.
local function Take(list)
    for _, m in ipairs(list) do
        for i, x in ipairs(inboxMoney) do if x == m then table.remove(inboxMoney, i) break end end
    end
    return list
end
function MailMoneyFields(amount)
    for _, m in ipairs(inboxMoney) do
        if m.money == amount then return Take({ m }) end
    end
    local cand = {}
    for _, m in ipairs(inboxMoney) do if m.gone and m.money < amount then cand[#cand + 1] = m end end
    for _, m in ipairs(inboxMoney) do if not m.gone and m.money < amount then cand[#cand + 1] = m end end
    while #cand > 24 do table.remove(cand) end
    local n, pick = #cand, {}
    local function Search(start, left, depth)
        if left == 0 then return depth > 1 end
        if depth == 4 then return false end
        for i = start, n do
            local m = cand[i]
            if m.money <= left then
                pick[depth + 1] = m
                if Search(i + 1, left - m.money, depth + 1) then return true end
                pick[depth + 1] = nil
            end
        end
        return false
    end
    if Search(1, amount, 0) then return Take(pick) end
end
local function MailMoney(index)
    local _, _, money = MailHeader(index)
    if not money or money <= 0 or not Once(index .. ":m") then return end
    local f = MailFields(index)
    -- the money event (PLAYER_MONEY) gets the mail's details; an auction's item name goes to r
    Note("money", 1, money, { st = f.st, d = f.d, r = f.n, p = f.p, tm = f.tm })
end
local function MailItem(index, attach)
    if not Once(index .. ":" .. attach) then return end
    local link = Plain(Safe(GetInboxItemLink, index, attach))
    if type(link) ~= "string" then return end
    local _, _, _, count = Safe(GetInboxItem, index, attach)
    count = tonumber(Plain(count)) or 1
    local f = MailFields(index)
    local id = tonumber(link:match("item:(%d+)"))
    if id then
        Expect(id)
        MailItemFields(id)   -- (recorded here: not again from the inbox list)
    end
    AddItem(link, count, { st = f.st, d = f.d, p = f.p, tm = f.tm })
end
if type(TakeInboxMoney) == "function" then hooksecurefunc("TakeInboxMoney", function(i) pcall(MailMoney, i) end) end
if type(TakeInboxItem) == "function" then hooksecurefunc("TakeInboxItem", function(i, a) pcall(MailItem, i, a or 1) end) end
if type(AutoLootMailItem) == "function" then
    hooksecurefunc("AutoLootMailItem", function(i)
        for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
            if Plain(Safe(GetInboxItemLink, i, a)) then pcall(MailItem, i, a) end
        end
        pcall(MailMoney, i)
    end)
end

-- mail sent: its items and money (recorded when the game says it was sent)
local sending
if type(SendMail) == "function" then
    hooksecurefunc("SendMail", function(recipient)
        local who, team = Partner(recipient)
        local items = {}
        for i = 1, (ATTACHMENTS_MAX_SEND or 12) do
            local link = Plain(Safe(GetSendMailItemLink, i))
            if type(link) == "string" then
                local _, _, _, count = Safe(GetSendMailItem, i)
                items[#items + 1] = { link = link, n = tonumber(Plain(count)) or 1 }
            end
        end
        sending = { p = who, tm = team and 1 or nil, items = items, t = GetTime() }
        -- the money and postage leave now
        Note("money", -1, nil, { st = "mail", d = "sent", p = who, tm = team and 1 or nil })
    end)
end
ns.On("MAIL_SEND_SUCCESS", function()
    local m = sending
    sending = nil
    if not m or GetTime() - m.t > 30 then return end
    for _, it in ipairs(m.items) do AddItem(it.link, -it.n, { st = "mail", d = "sent", p = m.p, tm = m.tm }) end
end)
ns.On("MAIL_FAILED", function() sending = nil end)

-- trades: both sides, recorded when the trade is done
local trade
local function TradeSnapshot()
    if not trade then return end
    local mine, theirs = {}, {}
    for i = 1, (MAX_TRADABLE_ITEMS or 6) do
        local link = Plain(Safe(GetTradeTargetItemLink, i))
        if type(link) == "string" then
            local _, _, n = Safe(GetTradeTargetItemInfo, i)
            theirs[#theirs + 1] = { link = link, n = tonumber(Plain(n)) or 1 }
        end
        link = Plain(Safe(GetTradePlayerItemLink, i))
        if type(link) == "string" then
            local _, _, n = Safe(GetTradePlayerItemInfo, i)
            mine[#mine + 1] = { link = link, n = tonumber(Plain(n)) or 1 }
        end
    end
    trade.mine, trade.theirs = mine, theirs
end
ns.On("TRADE_SHOW", function()
    local _, _, key = ns.SplitUnit("npc")
    local who, team = Partner(key or Safe(UnitName, "npc"))
    trade = { p = who, tm = team and 1 or nil, mine = {}, theirs = {} }
end)
for _, ev in ipairs({ "TRADE_PLAYER_ITEM_CHANGED", "TRADE_TARGET_ITEM_CHANGED", "TRADE_MONEY_CHANGED" }) do
    ns.On(ev, TradeSnapshot)
end
-- an accept (by either side): what is in the window now is what will be traded (a
-- change of items takes the accepts back) - kept, because the game empties the window
-- when the trade completes, which may come before "Trade complete"
ns.On("TRADE_ACCEPT_UPDATE", function(playerAccepted, targetAccepted)
    TradeSnapshot()
    if trade and (Plain(playerAccepted) == 1 or Plain(targetAccepted) == 1) and (#trade.mine > 0 or #trade.theirs > 0) then
        trade.final = { mine = trade.mine, theirs = trade.theirs }
    end
end)
ns.On("TRADE_CLOSED", function()
    local t = trade
    C_Timer.After(3, function() if trade == t then trade = nil end end)
end)
ns.On("UI_INFO_MESSAGE", function(_, msg)
    if not trade or Plain(msg) ~= ERR_TRADE_COMPLETE then return end
    local t = trade
    trade = nil
    -- (the window may be empty already: what was there at the last accept)
    if t.final then
        if #t.mine == 0 then t.mine = t.final.mine end
        if #t.theirs == 0 then t.theirs = t.final.theirs end
    end
    local f = { st = "trade", p = t.p, tm = t.tm }
    for _, it in ipairs(t.theirs) do
        local id = tonumber(it.link:match("item:(%d+)"))
        if id then Expect(id) end
        f.d = "received"
        AddItem(it.link, it.n, f)
    end
    for _, it in ipairs(t.mine) do
        f.d = "given"
        AddItem(it.link, -it.n, f)
    end
    Note("money", nil, nil, { st = "trade", d = "trade", p = t.p, tm = t.tm })
end)

---------------------------------------------------------------------------
-- Kills and deaths (Kills.lua finds them, despite the hidden names)
---------------------------------------------------------------------------
local function NpcID(guid)
    guid = Plain(guid)
    return type(guid) == "string" and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")) or nil
end
-- counts per NPC, never pruned: life[char].npc / npcd (kills / deaths by it), and with level
-- and zone kd / dd (the same shape as Statistics' killDetail / deathDetail)
function Ledger.CountNpc(field, detail, e, n)
    if not (e and e.c and e.n) then return end
    local l = Life(e.c)
    l[field], l[detail] = l[field] or {}, l[detail] or {}
    local v = (l[field][e.n] or 0) + n
    l[field][e.n] = v > 0 and v or nil
    local x, key = l[detail][e.n] or {}, (e.lv or 0) .. "|" .. (e.z or "?")
    v = (x[key] or 0) + n
    x[key] = v > 0 and v or nil
    l[detail][e.n] = next(x) and x or nil
    if field == "npc" then
        local d = Ledger.Drops(l, e.n)
        d.k = math.max(0, (d.k or 0) + n)
        if d.k == 0 and not d.m and not next(d.i) then l.nl[e.n] = nil end
    end
end
-- another kind (elite, dungeon boss, ...) for a kill: its totals move along
local function SetKind(e, kind)
    if not kind or kind == e.st then return end
    Shift(e, -(e.a or 0))
    e.st = kind
    Shift(e, e.a or 0)
end
Ledger.SetKind = SetKind
-- a kill counted unknown gets its name; what kind of NPC it was is known by the name too
function Ledger.NameKill(e, name, id)
    Ledger.CountNpc("npc", "kd", e, -1)
    e.n, e.s = name, e.s or id
    Ledger.CountNpc("npc", "kd", e, 1)
    SetKind(e, Ledger.KindOf and Ledger.KindOf(name, e.st, e.s, e.z))
    Save(e)
    if e._day and e.t and time() - e.t < 600 then Ledger.NameReps(e._day, e) end
end
-- a kill with a wrong name: another one, or none (the reputation told with it follows: NameReps)
function Ledger.RenameKill(e, name, id)
    for _, r in ipairs(e.n and e.n ~= "(unknown NPC)" and Ledger.KillReps(e) or {}) do
        r.r, r.s = "(unknown NPC)", nil
        Save(r)
        break
    end
    Ledger.CountNpc("npc", "kd", e, -1)
    e.n, e.s = name, id
    Ledger.CountNpc("npc", "kd", e, 1)
    SetKind(e, name == "(unknown NPC)" and "normal" or Ledger.KindOf(name, "normal", id, e.z))
    Save(e)
end
-- a day's kills recorded as "normal" for want of anything better: their kind by the NPC
function Ledger.FixKinds(day)
    local fixed = 0
    for i, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tkill\tnormal\t", 1, true) then
            local e = Unpack(line)
            local kind = e.n and Ledger.KindOf(e.n, nil, e.s, e.z)
            if kind and kind ~= e.st and not e.im then
                e._day, e._idx, e._line = day, i, line
                SetKind(e, kind)
                Save(e)
                fixed = fixed + 1
            end
        end
    end
    return fixed
end
-- disenchants recorded before Core 1.4.109 as "used" and "container": first all disenchanted
-- items (names: [character] = { [item] = true }), then these and their materials change
function Ledger.IsDisenchant(e, spell)
    return e.mk == spell and (e.a or 0) < 0 and (e.st == "used" or e.st == "create") and Ledger.IsGear(e.s) ~= false
end
-- disenchanted at the auction house or a vendor: told as posted / sold, without any money, right
-- after its materials (last: [character|container] = time)
function Ledger.NotPosted(e, last)
    if e.st == "container" and e.r and e.c then last[e.c .. "|" .. e.r] = e.t return false end
    if not ((e.st == "auction" and e.d == "posted" or e.st == "vendor" and e.d == "sold") and not e.m and e.a == -1 and e.n and e.c) then return false end
    local t = last[e.c .. "|" .. e.n]
    return t ~= nil and e.t - t <= 10 and Ledger.IsGear(e.s) ~= false
end
function Ledger.DisenchantedNames(day, names)
    local spell, last = Ledger.DisenchantName(), {}
    for _, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tloot\t", 1, true) then
            local e = Unpack(line)
            if e.c and e.n and (Ledger.IsDisenchant(e, spell) or Ledger.NotPosted(e, last)) then
                names[e.c] = names[e.c] or {}
                names[e.c][e.n] = true
            end
        end
    end
end
-- flights before Core 1.4.111 could end long after the landing: their time isn't known
function Ledger.FixFlights(day)
    local fixed = 0
    for i, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tflight\tflight\t", 1, true) then
            local e = Unpack(line)
            if (e.dur or 0) > 1500 then
                e._day, e._idx, e._line, e.dur = day, i, line, nil
                Save(e)
                fixed = fixed + 1
            end
        end
    end
    return fixed
end
-- vendor sales before Core 1.4.119 were paired with the money by their order: matched again by
-- their prices, visit by visit
function Ledger.FixSales(day)
    local fixed, visits = 0, {}
    local function Done(v)
        local wrong = false
        for _, it in ipairs(v.items) do if it.w and it.e.m ~= it.w then wrong = true end end
        if not wrong or #v.moneys == 0 then return end
        Ledger.MatchSales(v.moneys, v.items, true)
        for _, it in ipairs(v.items) do
            if it.e.m ~= it.m then it.e.m = it.m Save(it.e) fixed = fixed + 1 end
        end
        for _, mo in ipairs(v.moneys) do
            local lk = mo.used and 1 or nil
            if mo.e.lk ~= lk then mo.e.lk = lk Save(mo.e) fixed = fixed + 1 end
        end
    end
    for i, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tvendor\t", 1, true) then
            local e = Unpack(line)
            if e.st == "vendor" and e.d == "sold" and not e.im and e.c and e.t and e.t < (Ledger.sessionStart or 0) then
                e._day, e._idx, e._line = day, i, line
                local v = visits[e.c]
                if v and e.t - v.t > 4 then Done(v) v = nil end
                v = v or { moneys = {}, items = {} }
                visits[e.c], v.t = v, e.t
                if e.k == "money" then v.moneys[#v.moneys + 1] = { e = e, a = e.a or 0 }
                elseif e.k == "loot" then v.items[#v.items + 1] = { e = e, w = e.v and e.v * -(e.a or 0) } end
            end
        end
    end
    for _, v in pairs(visits) do Done(v) end
    return fixed
end
function Ledger.FixDisenchants(day, names)
    local fixed, spell, last = 0, Ledger.DisenchantName(), {}
    for i, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tloot\t", 1, true) then
            local e = Unpack(line)
            local item = Ledger.IsDisenchant(e, spell) or Ledger.NotPosted(e, last)
            if item or (e.st == "container" and e.r and names[e.c] and names[e.c][e.r]) then
                e._day, e._idx, e._line = day, i, line
                SetKind(e, "disenchant")
                if item then e.r, e.d, e.mk = nil, nil, spell end
                Save(e)
                fixed = fixed + 1
            end
        end
    end
    return fixed
end
-- quests that cost money: paid within 2 seconds of the turn-in, "other" before Core 1.4.129
function Ledger.FixQuestCosts(day)
    local fixed, turned, paid = 0, {}, {}
    for i, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tturnin\t", 1, true) then turned[#turned + 1] = Unpack(line)
        elseif line:find("\tmoney\tother\t", 1, true) then
            local e = Unpack(line)
            if (e.a or 0) < 0 and not e.im and e.t and e.t < (Ledger.sessionStart or 0) then
                e._day, e._idx, e._line = day, i, line
                paid[#paid + 1] = e
            end
        end
    end
    for _, e in ipairs(paid) do
        for _, q in ipairs(turned) do
            if q.c == e.c and q.t and math.abs(q.t - e.t) <= 2 then
                SetKind(e, "quest")
                e.n, e.s = q.n, q.s
                Save(e)
                fixed = fixed + 1
                break
            end
        end
    end
    return fixed
end
-- an event that never happened: out of the day's list and every total
function Ledger.Remove(e)
    local d = DB()
    local list = d.ev[e._day]
    local at
    for i = 1, #(list or {}) do if list[i] == e._line then at = i break end end
    if not at then return end
    table.remove(list, at)
    Shift(e, -(e.a or 0))
    local day, l, lr = d.daily[Today(e.t)], Life(e.c), LevelRec(e.c, e.lv)
    local r = day and day[e.c]
    if r and r.n and r.n[e.k] then r.n[e.k] = math.max(0, r.n[e.k] - 1) end
    if l.n[e.k] then l.n[e.k] = math.max(0, l.n[e.k] - 1) end
    if e.k == "kill" then Ledger.CountNpc("npc", "kd", e, -1) if lr then lr.k = math.max(0, (lr.k or 0) - 1) end
    elseif e.k == "death" then Ledger.CountNpc("npcd", "dd", e, -1) if lr then lr.d = math.max(0, (lr.d or 0) - 1) end end
end
-- bosses, deaths and reputation recorded before Core 1.4.134:
--   * a boss's corpse gave its name to an unnamed kill before it: unnamed again
--   * a boss counted by its encounter's name and by its own: one kill
--   * a death told twice, or again after a /reload: one death
--   * reputation told just before its kill: from that kill
-- runs: { [run] = true } those changed
function Ledger.FixKills(day, runs)
    local kills, deaths, reps, fixed = {}, {}, {}, 0
    for i, line in ipairs(DB().ev[day] or {}) do
        local list = line:find("\tkill\t", 1, true) and kills or line:find("\tdeath\t", 1, true) and deaths or line:find("\trep\tother\t", 1, true) and reps
        if list then
            local e = Unpack(line)
            if e.t and not e.im and e.t < (Ledger.sessionStart or 0) and (e.k == "kill" or e.k == "death" or e.k == "rep") then
                e._day, e._idx, e._line = day, i, line
                list[#list + 1] = e
            end
        end
    end
    local function Fixed(e) fixed = fixed + 1 if e.i and runs then runs[e.i] = true end end
    for _, e in ipairs(kills) do
        if e.st == "dungeon boss" and Ledger.BossName(e.n) ~= e.n then
            local real, twin = Ledger.BossName(e.n), nil
            for _, o in ipairs(kills) do if o ~= e and not o.gone and o.c == e.c and o.n == real and math.abs(o.t - e.t) <= 3 then twin = o end end
            if twin then twin.gone = true Ledger.Remove(twin) end
            Ledger.CountNpc("npc", "kd", e, -1)
            e.n = real
            Ledger.CountNpc("npc", "kd", e, 1)
            Save(e)
            Fixed(e)
        end
    end
    for _, e in ipairs(kills) do
        if e.st == "dungeon boss" and not e.s and not e.gone then
            for _, o in ipairs(kills) do
                if o ~= e and not o.gone and o.c == e.c and o.n == e.n and o.s and math.abs(o.t - e.t) <= 300 then
                    e.s = o.s
                    Save(e)
                    Ledger.CountNpc("npc", "kd", o, -1)
                    o.n, o.s, o.gone = "(unknown NPC)", nil, true
                    Ledger.CountNpc("npc", "kd", o, 1)
                    SetKind(o, "normal")
                    Save(o)
                    Fixed(o)
                    break
                end
            end
        end
    end
    local open = {}   -- [character] = its death without an end
    for _, e in ipairs(deaths) do
        local x = open[e.c]
        if x and e.t - (x.last or x.t) <= 120 then
            if e.dur then
                x.dur, x.dl, x.d, x.p, x.tm = e.t - x.t + e.dur, e.dl, e.d, e.p, e.tm
                Save(x)
                open[e.c] = nil
            else x.last = e.t end
            Ledger.Remove(e)
            Fixed(x)
        else open[e.c] = not e.dur and e or nil end
    end
    for _, e in ipairs(reps) do
        for _, o in ipairs(kills) do
            if o.c == e.c and not o.gone and o.t >= e.t and o.t - e.t <= 1 then
                SetKind(e, "kill")
                e.r, e.s = o.n, o.s
                Save(e)
                fixed = fixed + 1
                break
            end
        end
    end
    return fixed
end
-- the kind of the kill just counted unknown (the game hides the name, not the kind)
ns.Listen("LEDGER_KILL_KIND", function(kind)
    local e = recentKills[#recentKills]
    if not e or time() - e.t > 3 or e.st ~= "normal" or (e.n and e.n ~= "(unknown NPC)") then return end
    SetKind(e, kind)
    Save(e)
    for _, fn in ipairs(listeners) do pcall(fn, e) end
end)
ns.Listen("LEDGER_KILL", function(name, guid, kind, source)
    -- (mk: the signal that counted it, to check kills by)
    local e = Ledger.Add({ k = "kill", st = kind or "normal", n = name, s = NpcID(guid), a = 1, mk = source ~= "xp" and source or nil })
    Ledger.CountNpc("npc", "kd", e, 1)
    lastKill = { n = name, s = e and e.s, t = GetTime(), e = e }
    guid = Plain(guid)
    if guid and name and name ~= "(unknown NPC)" then guidNames[guid] = name end
    -- reputation told just before its kill
    for i = #Ledger.early, 1, -1 do
        local x = Ledger.early[i]
        if e and x.e.k == "rep" and x.e.st == "other" and GetTime() - x.t <= 1.5 then
            table.remove(Ledger.early, i)
            Ledger.SetKind(x.e, "kill")
            x.e.r, x.e.s = e.n, e.s
            Save(x.e)
            for _, fn in ipairs(listeners) do pcall(fn, x.e) end
            break
        end
    end
    if e then
        recentKills[#recentKills + 1] = e
        if #recentKills > 40 then table.remove(recentKills, 1) end
    end
end)
-- a boss counted by its encounter's name ("Kirtonos"): the NPC's own name
ns.Listen("LEDGER_KILL_RENAMED", function(old, name)
    for i = #recentKills, 1, -1 do
        local e = recentKills[i]
        if time() - e.t > 15 then break end
        if e.n == old then
            Ledger.NameKill(e, name)
            for _, fn in ipairs(listeners) do pcall(fn, e) end
            return
        end
    end
end)
-- an unknown kill got its name: the latest unknown kill of the last seconds
ns.Listen("LEDGER_KILL_NAMED", function(name, guid)
    local now = time()
    for i = #recentKills, 1, -1 do
        local e = recentKills[i]
        if now - e.t > 15 then break end
        if e.n == nil or e.n == "(unknown NPC)" then
            Ledger.NameKill(e, name, NpcID(guid))
            for _, fn in ipairs(listeners) do pcall(fn, e) end   -- (the live window moves it to its name)
            guid = Plain(guid)
            if guid then guidNames[guid] = name end
            return
        end
    end
end)
-- who killed you: an NPC targeting you at that moment
local function TargetsMe(unit)
    return Plain(Safe(UnitExists, unit)) and not Plain(Safe(UnitIsPlayer, unit)) and Plain(Safe(UnitCanAttack, "player", unit))
        and Plain(Safe(UnitIsUnit, unit .. "target", "player"))
end
local function FindKiller()
    if TargetsMe("target") then return Plain(Safe(UnitName, "target")) end
    for i = 1, 40 do
        local unit = "nameplate" .. i
        if TargetsMe(unit) then return Plain(Safe(UnitName, unit)) end
    end
end
-- who offers a resurrection (RESURRECT_REQUEST: the name; ResurrectGetOfferer when accepted)
local offerer
ns.On("RESURRECT_REQUEST", function(name) offerer = Plain(name) end)
-- a death's details, put on its event once alive again: dur = seconds dead, dl =
-- durability lost (%), d = corpse run | spirit healer | resurrected (p = by whom)
local death
local function Durability()
    local cur, max = 0, 0
    for slot = 1, 19 do
        local c, m = Safe(GetInventoryItemDurability, slot)
        c, m = tonumber(Plain(c)), tonumber(Plain(m))
        if c and m and m > 0 then cur, max = cur + c, max + m end
    end
    return max > 0 and (cur / max * 100) or nil
end
-- dead at the login: the death recorded before it goes on
function Ledger.DeathBefore()
    if time() - (Ledger.sessionStart or 0) > 60 then return nil end
    local day, me = Today(time()), Me()
    local list = DB().ev[day] or {}
    for i = #list, 1, -1 do
        if list[i]:find("\tdeath\t", 1, true) then
            local e = Unpack(list[i])
            if e.c == me then
                if e.dur or time() - e.t > 1800 then return nil end
                e._day, e._idx, e._line = day, i, list[i]
                return e
            end
        end
    end
end
ns.On("PLAYER_DEAD", function()
    if death then return end   -- (told twice)
    local before = Ledger.DeathBefore()
    if before then death = { t0 = GetTime() - (time() - before.t), e = before } return end
    death = { t0 = GetTime(), dur0 = Durability() }
    offerer = nil
    local this = death
    local own = FindKiller()
    local fell = Ledger.JustFell and Ledger.JustFell()
    C_Timer.After(0.3, function()
        this.e = Ledger.Add({ k = "death", st = own and "npc" or fell and "fall" or "other", n = own, a = 1 })
        Ledger.CountNpc("npcd", "dd", this.e, 1)
    end)
end)
if type(AcceptResurrect) == "function" then
    hooksecurefunc("AcceptResurrect", function()
        if death then death.how, death.p = "resurrected", Plain(Safe(ResurrectGetOfferer)) or offerer end
    end)
end
if type(AcceptXPLoss) == "function" then
    hooksecurefunc("AcceptXPLoss", function() if death then death.how = "spirit healer" end end)
end
-- the spirit healer's offer (also below level 10, without a penalty to confirm):
-- back to life within 15 s of it = its resurrection
ns.On("CONFIRM_XP_LOSS", function() if death then death.healerAt = GetTime() end end)
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)
    local types = Enum and Enum.PlayerInteractionType
    if death and types and types.SpiritHealer and Plain(kind) == types.SpiritHealer then death.healerAt = GetTime() end
end)
local function Revived()
    if not death or not death.e or Plain(Safe(UnitIsDeadOrGhost, "player")) then return end
    local this = death
    death = nil
    -- (durability changes a moment after a spirit healer's resurrection)
    C_Timer.After(1.5, function()
        local e = this.e
        e.dur = math.floor(GetTime() - this.t0 + 0.5)
        local now = Durability()
        if this.dur0 and now and this.dur0 - now >= 0.5 then e.dl = math.floor(this.dur0 - now + 0.5) end
        local healer = this.healerAt and GetTime() - 1.5 - this.healerAt < 15
        e.d = this.how or (healer and "spirit healer") or (this.ghost and "corpse run") or "resurrected"
        if this.p then
            local who, team = Partner(this.p)
            e.p, e.tm = who, team and 1 or nil
        end
        Save(e)
        for _, fn in ipairs(listeners) do pcall(fn, e) end
    end)
end
ns.On("PLAYER_ALIVE", function()
    -- released: a ghost now (the corpse run starts), or alive again
    if death and Plain(Safe(UnitIsGhost, "player")) then death.ghost = true return end
    Revived()
end)
ns.On("PLAYER_UNGHOST", Revived)
ns.On("PLAYER_REGEN_DISABLED", Revived)   -- (its event missed: fighting again)

do
---------------------------------------------------------------------------
-- The group: solo, with team members only, or with others (on every event: g)
---------------------------------------------------------------------------
local groupKind = "s"
local function ReadGroup()
    if not Plain(Safe(IsInGroup)) then groupKind = "s" return end
    local raid = Plain(Safe(IsInRaid))
    local n = tonumber(Plain(Safe(GetNumGroupMembers))) or 0
    local allTeam = true
    for i = 1, raid and n or (n - 1) do
        local unit = (raid and "raid" or "party") .. i
        if Plain(Safe(UnitExists, unit)) and not Plain(Safe(UnitIsUnit, unit, "player")) then
            local name, realm = Safe(UnitName, unit)
            name, realm = Plain(name), Plain(realm)
            local full = name and ((realm and realm ~= "") and (name .. "-" .. realm) or name)
            if not (full and ns.Resolve and ns.Resolve(full)) then allTeam = false break end
        end
    end
    groupKind = allTeam and "t" or "p"
end
function GroupKind() return groupKind end
ns.On("GROUP_ROSTER_UPDATE", function() C_Timer.After(0.5, ReadGroup) end)
ns.On("PLAYER_ENTERING_WORLD", function() C_Timer.After(2, ReadGroup) end)

end

do
---------------------------------------------------------------------------
-- Consumables: items that left the bags (or the equipment) with no other reason
-- told (sold, posted, sent, given, destroyed, ...): "used" - a potion, food, ammo,
-- or the reagents of a craft ("create", d = used for, r = the profession) or items
-- handed in for a quest ("quest", d = handed in, r = the quest). The same item used
-- again within 2 minutes adds to its event (ammo: one row, not hundreds). Not looked
-- at while the mailbox, the bank or the guild bank is open (items move there).
---------------------------------------------------------------------------
local held            -- [item key] = { id, n, link }: bags + equipped items + bags worn
local pendingUsed = {}   -- { { key, id, link, n, t, ctx } }
local explained = {}  -- [item key] = { n, t }: left for a known reason (an event told it)
local lastUsed = {}   -- [key .. source] = the used event to add to
local USED_WAIT, USED_MERGE = 3.5, 120
local function Holdings()
    local out = Bags()
    for slot = 1, 23 do
        local id = tonumber(Plain(Safe(GetInventoryItemID, "player", slot)))
        if id then
            local link = Plain(Safe(GetInventoryItemLink, "player", slot))
            local key = Ledger.ItemKey(link, id)
            local b = out[key] or { id = id, n = 0, link = link }
            b.n = b.n + 1
            out[key] = b
        end
    end
    return out
end
local function Suspended() return open.mail or open.bank or open.guildbank end
function Explained(key, n, id)
    -- a decrease waiting already: this is its reason
    for i = #pendingUsed, 1, -1 do
        local p = pendingUsed[i]
        if n > 0 and p.ctx.st ~= "disenchant" and Ledger.SameItem(p.key, p.id, key, id) then
            local take = math.min(n, p.n)
            p.n, n = p.n - take, n - take
            if p.n <= 0 then table.remove(pendingUsed, i) end
        end
    end
    if n <= 0 then return end
    local x = explained[key]
    if x and GetTime() - x.t < 15 then x.n, x.t = x.n + n, GetTime()
    else explained[key] = { n = n, t = GetTime() } end
end
-- did the last cast use this item? Not a mount called at the same time, nor another item's spell
function Ledger.CastUses(id)
    local MJ = C_MountJournal
    if cast.id and MJ and MJ.GetMountFromSpell and Plain(Safe(MJ.GetMountFromSpell, cast.id)) then return false end
    local fn = C_Item and C_Item.GetItemSpell or GetItemSpell
    local spell = fn and Plain(Safe(fn, id))
    return type(spell) ~= "string" or spell == cast.name
end
-- why it left, as far as the moment tells
local function UseContext(id, key)
    local now = GetTime()
    if Ledger.Disenchanted(id, key, "used") then
        return { st = "disenchant", mk = cast.name }
    end
    if lastQuest and now - lastQuest.t < 3 then
        return { st = "quest", d = "handed in", r = lastQuest.e and lastQuest.e.n }
    end
    if cast and cast.prof and (not cast.done or now - cast.done < 3) and now - cast.t < 600 then
        return { st = "create", d = "used for", r = cast.prof, mk = cast.name }
    end
    if craft and craft.open and craft.name then return { st = "create", d = "used for", r = craft.name } end
    if cast and not cast.de and now - (cast.done or cast.t) < 3 and Ledger.CastUses(id) then return { st = "used", r = cast.name, mk = cast.name } end
    return { st = "used" }
end
local function UsedEvent(p)
    local key = p.key .. "|" .. p.ctx.st .. "|" .. tostring(p.ctx.r) .. "|" .. tostring(p.ctx.mk)
    local last = lastUsed[key]
    if last and time() - last.t < USED_MERGE then
        last.a = (last.a or 0) - p.n
        Shift(last, -p.n)
        Save(last)
        for _, fn in ipairs(listeners) do pcall(fn, last) end
        return
    end
    local e = AddItem(p.link or ("item:" .. p.id), -p.n, { st = p.ctx.st, d = p.ctx.d, r = p.ctx.r, mk = p.ctx.mk, _used = true,
        ah = p.ctx.mk and Ledger.AuctionPrice(p.link or p.id) or nil })
    if e then lastUsed[key] = e end
end
local function ResolveUsed()
    local now = GetTime()
    for i = #pendingUsed, 1, -1 do
        local p = pendingUsed[i]
        if now - p.t >= USED_WAIT then
            table.remove(pendingUsed, i)
            if p.ctx.st == "used" then p.ctx = Ledger.LeftWithQuest(p) or p.ctx end
            for key, x in pairs(explained) do
                if p.n > 0 and p.ctx.st ~= "disenchant" and now - x.t < 15 and Ledger.SameItem(p.key, p.id, key, tonumber(tostring(key):match("^%d+"))) then
                    local take = math.min(x.n, p.n)
                    p.n, x.n = p.n - take, x.n - take
                    if x.n <= 0 then explained[key] = nil end
                end
            end
            if p.n > 0 then UsedEvent(p) end
        end
    end
end
local function HeldCheck()
    if not held or Suspended() then return end
    local now, t = Holdings(), GetTime()
    for _, g in ipairs(Ledger.Gone(held, now)) do
        g.t, g.ctx = t, UseContext(g.id, g.key)
        pendingUsed[#pendingUsed + 1] = g
    end
    held = now
    C_Timer.After(USED_WAIT + 0.2, ResolveUsed)
end
local function Rebase() held = Holdings() end
ns.On("BAG_UPDATE_DELAYED", HeldCheck)
ns.On("PLAYER_EQUIPMENT_CHANGED", function() C_Timer.After(0.2, HeldCheck) end)
ns.On("BANKFRAME_OPENED", function() open.bank = true end)
ns.On("BANKFRAME_CLOSED", function() open.bank = nil C_Timer.After(1, Rebase) end)
for _, ev in ipairs({ "MAIL_CLOSED", "GUILDBANKFRAME_CLOSED" }) do ns.On(ev, function() C_Timer.After(1, Rebase) end) end
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function() C_Timer.After(1, function() if not Suspended() then Rebase() end end) end)
ns.On("PLAYER_LOGIN", function() C_Timer.After(5, Rebase) end)

end

do
---------------------------------------------------------------------------
-- Loot rolls (group loot) and master loot
---------------------------------------------------------------------------
-- (the roll lines start with a loot history link, "|HlootHistory:<roll ID>|h[Loot]|h: ":
-- left out of the pattern, taken off the line - its roll ID kept)
local HISTORY = "^|HlootHistory:(%d+)|h.-|h:%s*"
local function Pat(fmt)
    if type(fmt) ~= "string" then return nil end
    fmt = fmt:gsub("^|HlootHistory:%%d|h.-|h:%s*", "")
    local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
    local count = select(2, p:gsub("%%%d?%$?[sd]", ""))
    local n = 0
    p = p:gsub("%%(%d?%$?)([sd])", function(_, kind)
        n = n + 1
        if kind == "d" then return "(%d+)" end
        return n == count and "(.+)" or "(.-)"
    end)
    return "^" .. p .. "$"
end
local ROLL = {}
local function RollPatterns()
    if ROLL.done then return ROLL end
    ROLL.done = true
    ROLL.choice = {}
    for key, choice in pairs({ LOOT_ROLL_NEED_SELF = "need", LOOT_ROLL_GREED_SELF = "greed",
        LOOT_ROLL_DISENCHANT_SELF = "disenchant", LOOT_ROLL_PASSED_SELF = "pass", LOOT_ROLL_PASSED_SELF_AUTO = "pass" }) do
        local p = Pat(_G[key])
        if p then ROLL.choice[#ROLL.choice + 1] = { p, choice } end
    end
    ROLL.rolled = {}
    for _, key in ipairs({ "LOOT_ROLL_ROLLED_NEED", "LOOT_ROLL_ROLLED_GREED", "LOOT_ROLL_ROLLED_DE",
        "LOOT_ROLL_ROLLED_NEED_ROLE_BONUS" }) do
        local p = Pat(_G[key])
        if p then ROLL.rolled[#ROLL.rolled + 1] = p end
    end
    ROLL.won, ROLL.youWon, ROLL.allPassed = Pat(LOOT_ROLL_WON), Pat(LOOT_ROLL_YOU_WON), Pat(LOOT_ROLL_ALL_PASSED)
    return ROLL
end
local rolls = {}      -- [roll ID or item link] = { choice, roll, t }
local wonItems = {}   -- [item ID] = GetTime(): won a moment ago (its loot is marked)
local lootedItems = {}   -- [item ID] = { e, t }: looted unmarked (its "You won" line may come after)
function LootLater(id, e) lootedItems[id] = { e = e, t = GetTime() } end
local function PlainName(who)
    if type(who) ~= "string" then return who end
    return who:match("|Hplayer:([^:|]+)") or who:match("^%[(.-)%]$") or who
end
local doneRolls = {}   -- [roll ID or item link] = { e, t }: its own roll number may come after
local function IsMe(who)
    if type(who) ~= "string" then return false end
    who = PlainName(who)
    if who == YOU or who == "You" then return true end
    local me = Plain(Safe(UnitName, "player"))
    if who == me or who:match("^([^%-]+)") == me then return true end
    local key = ns.Resolve and ns.Resolve(who)
    return key ~= nil and key == Me()
end
local function RollDone(key, link, winner, how)
    local r = rolls[key]
    rolls[key] = nil
    if not r then return end
    winner = PlainName(winner)
    local id = tonumber(link:match("item:(%d+)"))
    local who, team = Partner(winner)
    Ledger.LearnItem(link)
    local e = Ledger.Add({ k = "roll", st = r.choice or "need", s = id, n = link:match("%[(.-)%]"), a = r.roll or 0,
        p = who, tm = team and 1 or nil, d = how,
        q = id and C_Item and C_Item.GetItemQualityByID and tonumber(Plain(Safe(C_Item.GetItemQualityByID, id))) or nil })
    if e and not r.roll then doneRolls[key] = { e = e, t = GetTime() } end
end
ns.On("CHAT_MSG_LOOT", function(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    local hist = text:match(HISTORY)
    text = text:gsub(HISTORY, "")
    local function Key(link) return hist and ("#" .. hist) or link end
    local P = RollPatterns()
    for _, c in ipairs(P.choice) do
        local link = text:match(c[1])
        if link then rolls[Key(link)] = { choice = c[2], t = GetTime() } return end
    end
    for _, p in ipairs(P.rolled) do
        local roll, link, who = text:match(p)
        if roll then
            if IsMe(who) then
                local r = rolls[Key(link)]
                local x = doneRolls[Key(link)]
                if r then
                    r.roll = tonumber(roll)
                elseif x and GetTime() - x.t < 30 then
                    -- the roll is over already ("You won" came first)
                    doneRolls[Key(link)] = nil
                    x.e.a = tonumber(roll) or 0
                    Save(x.e)
                    for _, fn in ipairs(listeners) do pcall(fn, x.e) end
                end
            end
            return
        end
    end
    local link = P.youWon and text:match(P.youWon)
    if link then
        local id = tonumber(link:match("item:(%d+)"))
        local x = id and lootedItems[id]
        if x and GetTime() - x.t < 10 and x.e.d == nil then
            lootedItems[id] = nil
            x.e.d = "won roll"
            Save(x.e)
            for _, fn in ipairs(listeners) do pcall(fn, x.e) end
        elseif id then
            wonItems[id] = GetTime()
        end
        RollDone(Key(link), link, Me(), "won")
        return
    end
    if P.won then
        local winner, l = text:match(P.won)
        if winner and l then RollDone(Key(l), l, winner, "lost") return end
    end
    link = P.allPassed and text:match(P.allPassed)
    if link then RollDone(Key(link), link, nil, "all passed") return end
    if hist and ns.Debug then ns.Debug("ledger: roll line not read: %s", (text:gsub("|", "||"))) end
end)
-- the loot method: master loot items marked on their loot event (also a roll won)
local function Method()
    local fn = GetLootMethod or (C_PartyInfo and C_PartyInfo.GetLootMethod)
    if not fn then return nil end
    local m = Plain(Safe(fn))
    if type(m) == "number" and Enum and Enum.LootMethod then
        for name, v in pairs(Enum.LootMethod) do if v == m then m = name:lower() end end
    end
    return m
end
function LootMark(id, quality)
    if id and wonItems[id] and GetTime() - wonItems[id] < 30 then
        wonItems[id] = nil
        return "won roll"
    end
    local m = Method()
    if m == "master" or m == "masterlooter" then
        local threshold = tonumber(Plain(Safe(GetLootThreshold))) or 2
        if quality and quality >= threshold then return "master loot" end
    end
end
-- items this character gives out as master looter (MMT's Loot Distribution or by hand)
if type(GiveMasterLoot) == "function" then
    -- given only when the slot is cleared. The game can refuse it (bags full, too far away): then it
    -- stays in the window, or the window closes without a word; "... receives loot" tells the rest
    local giving, unsure = {}, {}   -- [slot] = { e, entry }; { e, entry, t }: the window closed first
    local function Given(x)
        if x.entry and x.e.tm then x.entry[3] = x.e.p end
        Ledger.Add(x.e)
    end
    ns.On("LOOT_SLOT_CLEARED", function(slot)
        slot = Plain(slot)
        local x = slot and giving[slot]
        if x then giving[slot] = nil Given(x) end
    end)
    ns.On("LOOT_CLOSED", function()
        for slot, x in pairs(giving) do
            giving[slot], x.t = nil, GetTime()
            unsure[#unsure + 1] = x
        end
    end)
    ns.On("CHAT_MSG_LOOT", function(text)
        if not unsure[1] then return end
        text = Plain(text)
        for i = #unsure, 1, -1 do if GetTime() - unsure[i].t > 5 then table.remove(unsure, i) end end
        for i, x in ipairs(unsure) do
            -- (a line hidden by the game: the oldest one, better than none)
            if text == nil or (text:find("item:" .. tostring(x.e.s) .. ":", 1, true)
                and (ns.IsSelf(x.e.p or "") or text:find((tostring(x.e.p):gsub("%-", " ")), 1, true))) then
                table.remove(unsure, i)
                Given(x)
                return
            end
        end
    end)
    hooksecurefunc("GiveMasterLoot", function(slot, index)
        local link = Plain(Safe(GetLootSlotLink, slot))
        if type(link) ~= "string" then return end
        local name = Plain(Safe(GetMasterLootCandidate, slot, index))
        local who, team = Partner(name)
        local id = tonumber(link:match("item:(%d+)"))
        Ledger.LearnItem(link)
        -- (tried again: the one before was refused)
        giving[slot] = { entry = Ledger.BatchEntry(slot, id), e = { k = "ml", st = "master", s = id, n = link:match("%[(.-)%]"),
            a = tonumber(Nth(3, GetLootSlotInfo, slot)) or 1, q = tonumber(Nth(5, GetLootSlotInfo, slot)), p = who, tm = team and 1 or nil, t = time() } }
    end)
end

end

do
---------------------------------------------------------------------------
-- Flights: from where, to where, how long (the cost: the money event, named by its
-- destination)
---------------------------------------------------------------------------
local flight   -- { from, to, taken, t0 }
if type(TakeTaxiNode) == "function" then
    hooksecurefunc("TakeTaxiNode", function(index)
        local from
        for i = 1, tonumber(Plain(Safe(NumTaxiNodes))) or 0 do
            if Plain(Safe(TaxiNodeGetType, i)) == "CURRENT" then from = Plain(Safe(TaxiNodeName, i)) break end
        end
        local f = { from = from, to = Plain(Safe(TaxiNodeName, index)), taken = GetTime() }
        flight = f
        -- looked at every second: no event tells the landing reliably
        local function Look()
            if flight ~= f then return end
            local now = GetTime()
            if Plain(Safe(UnitOnTaxi, "player")) then f.t0 = f.t0 or now
            elseif f.t0 then
                flight = nil
                local function Short(n) return n and (n:match("^([^,]+)") or n) end
                Ledger.Add({ k = "flight", st = "flight", n = (Short(f.from) or "?") .. " - " .. (Short(f.to) or "?"), a = 1,
                    dur = math.floor(now - f.t0 + 0.5) })
                return
            elseif now - f.taken > 15 then flight = nil return end   -- (not taken: no money, in combat)
            C_Timer.After(1, Look)
        end
        C_Timer.After(1, Look)
    end)
end
function FlightDest() return flight and GetTime() - flight.taken < 10 and flight.to or nil end

end

-- the record of every level of a character (LevelRec above; older ones: Import.lua)
function Ledger.Levels(c) local d = DB() d.levels = d.levels or {} if c then return d.levels[c] end return d.levels end

---------------------------------------------------------------------------
-- Instance runs
---------------------------------------------------------------------------
-- what happened in a run, from its events: { xp, kx = of it from kills, money, tm = of it
-- moved between own characters, kills, deaths, quests, loot = the items' vendor value, junk =
-- of it grey ones, pr = { [profession] = { s, e } }, sec = time inside }
function Ledger.RunSum(r)
    local now = time()
    local sum = { xp = 0, kx = 0, money = 0, tm = 0, kills = 0, deaths = 0, quests = 0, loot = 0, junk = 0, sec = 0 }
    for _, s in ipairs(r.seg or {}) do sum.sec = sum.sec + math.max(0, (s[2] or r.e or now) - s[1]) end
    for _, e in ipairs(Ledger.RunEvents(r.id, r.s - 5, (r.e or now) + 120)) do
        local a = e.a or 0
        if e.k == "xp" then
            sum.xp = sum.xp + a
            if e.st == "kill" then sum.kx = sum.kx + a end
        elseif e.k == "money" then
            sum.money = sum.money + a
            if e.tm then sum.tm = sum.tm + a end
        elseif e.k == "kill" then sum.kills = sum.kills + 1
        elseif e.k == "death" then sum.deaths = sum.deaths + 1
        elseif e.k == "quest" and e.st == "turnin" then sum.quests = sum.quests + 1
        elseif e.k == "loot" then
            sum.loot = sum.loot + (e.v or 0) * (e.a or 1)
            if e.q == 0 and LOOTED_FROM[e.st or ""] and a > 0 then sum.junk = sum.junk + (e.v or 0) * a end
        elseif e.k == "prof" and tonumber(e.s) and e.n then
            sum.pr = sum.pr or {}
            local p = sum.pr[e.n] or { s = e.s - a, e = e.s }
            sum.pr[e.n] = p
            p.s, p.e = math.min(p.s, e.s - a), math.max(p.e, e.s)
        end
    end
    return sum
end
-- visits of an instance (never pruned) and per level: a new one, or one taken back
function Ledger.CountVisit(r, n)
    local l = Life(r.c)
    l.visits = l.visits or {}
    local v = l.visits[r.map] or { n = 0 }
    l.visits[r.map] = v
    v.n = math.max(0, v.n + n)
    if n > 0 then v.last = r.s end
    local lr = LevelRec(r.c, r.lvS)
    if lr then lr.i = math.max(0, (lr.i or 0) + n) end
end
-- this account's visits, newest first: { { c, map, n, s, e (nil: inside), lvS, lvE, prof,
-- im, xp, kx, money, tm, kills, deaths, quests, loot, junk, pr, sec, runs }, ... }; runs that
-- are the same instance (r.same) are one visit
function Ledger.Visits(match)
    local out, byId = {}, {}
    local function Take(v, r)
        local sum = r.e and r.sum or Ledger.RunSum(r)
        for _, k in ipairs({ "xp", "kx", "money", "tm", "kills", "deaths", "quests", "loot", "junk", "sec" }) do
            if sum[k] then v[k] = (v[k] or 0) + sum[k] end
        end
        for name, p in pairs(sum.pr or {}) do
            v.pr = v.pr or {}
            local x = v.pr[name]
            v.pr[name] = { s = x and math.min(x.s, p.s) or p.s, e = x and math.max(x.e, p.e) or p.e }
        end
        v.runs[#v.runs + 1] = r
        if r.s >= v.last then v.last, v.e, v.lvE = r.s, r.e, r.lvE end
    end
    local later = {}
    for _, r in ipairs(DB().runs) do
        if match(r.c) then
            if r.same then later[#later + 1] = r
            else
                local v = { c = r.c, map = r.map, n = r.n, s = r.s, last = r.s, lvS = r.lvS, prof = r.prof, im = r.im, runs = {} }
                byId[r.id] = v
                Take(v, r)
                out[#out + 1] = v
            end
        end
    end
    for _, r in ipairs(later) do
        local v = byId[r.same]
        if v then Take(v, r)
        else   -- (the first one is gone)
            v = { c = r.c, map = r.map, n = r.n, s = r.s, last = r.s, lvS = r.lvS, prof = r.prof, runs = {} }
            byId[r.same] = v
            Take(v, r)
            out[#out + 1] = v
        end
    end
    table.sort(out, function(a, b) if a.s ~= b.s then return a.s > b.s end return tostring(a.c) < tostring(b.c) end)
    return out
end
-- a visit removed from the list by the player (its events stay)
function Ledger.RemoveVisit(v)
    if not v.e then return false end
    local gone = {}
    for _, r in ipairs(v.runs) do gone[r] = true end
    local d = DB()
    for i = #d.runs, 1, -1 do if gone[d.runs[i]] then table.remove(d.runs, i) end end
    local l = Life(v.c)
    local t = l.visits and l.visits[v.map]
    if v.im then t = l.before and l.before.visits and l.before.visits[v.map] or nil end
    if t then t.n = math.max(0, t.n - 1) end
    ns.Fire("LEDGER_RUNS")
    ns.Fire("DASHBOARD_CHANGED")
    return true
end
local function CloseRun()
    if not run or run.e then return end
    local now = time()
    local seg = run.seg[#run.seg]
    if seg and not seg[2] then seg[2] = now end
    run.e = now
    local xp, max, lv = ReadXP()
    run.lvE, run.xpE = lv, xp
    local sum = Ledger.RunSum(run)
    run.sum = sum
    run = nil
end

-- The instances entered lately, for the hourly limit of the whole account. Every entry
-- counts, except the answer "Same instance" and being back after a /reload or a login.
local ENTRY_KEEP = 4 * 3600
local function Entries()
    local d = DB()
    d.entries = d.entries or {}
    local cut = time() - ENTRY_KEEP
    for i = #d.entries, 1, -1 do if (d.entries[i].t or 0) < cut then table.remove(d.entries, i) end end
    return d.entries
end
Ledger.PER_HOUR = 5    -- WoW: Forever (was 10 until November 2026)
-- the entries of the last hour, oldest first
function Ledger.Entries()
    local out, since = {}, time() - 3600
    for _, e in ipairs(Entries()) do if e.t > since then out[#out + 1] = e end end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end
-- The chat line and the question after entering (Statistics' own while it runs)
local ASK_GAP = 3 * 3600   -- entered again within 3 hours, no reset: ask whether it is the same
local freshUI, reloaded = true, false   -- nothing entered since this UI loaded / it was a /reload
ns.On("PLAYER_ENTERING_WORLD", function(_, reload) if reload == true then reloaded = true end end)
local function Entered(name, last)   -- last: the earlier visit it may be (its end: last.e)
    local ask, back = ns.Data and ns.Data.Get("askSameInstance") ~= false, freshUI and last ~= nil
    local gap = last and time() - last.at or 0
    if last and last.reset then last, back = nil, false end
    if gap >= ASK_GAP then back = false end
    if back and reloaded and gap < 3600 then return end
    if not back then table.insert(Entries(), { t = time(), c = Me(), n = name, map = run and run.map }) end
    local this = run
    if Ledger.ModuleOn("Statistics") then return end
    if ns.Data and ns.Data.Get("instanceNotes") ~= false then
        local list = Ledger.Entries()
        local text = ("Entered %s. Instances entered in the last hour: %d of %d."):format(tostring(name), #list, Ledger.PER_HOUR)
        if #list >= Ledger.PER_HOUR then
            text = text .. (" |cffff6666Limit reached:|r the next one can be entered at %s."):format(date("%H:%M", list[#list - Ledger.PER_HOUR + 1].t + 3600))
        end
        ns.Print(text)
    end
    if not (last and ask and gap < ASK_GAP) then return end
    C_Timer.After(2, function()
        if run ~= this or not run or run.e then return end
        ns.UI.Confirm(("You %s %s again.\n\nIs this the same instance as your visit until %s? If it was reset meanwhile, choose \"New instance\"."):format(
                back and "logged in inside" or "entered", name or "the instance", date("%H:%M", last.at)),
            "Same instance", function() ns.Fire("INSTANCE_ANSWER", "same") end,
            "New instance", function() ns.Fire("INSTANCE_ANSWER", "new") end)
    end)
end

local function CheckRun()
    local me = Me()
    if not me then return end
    local inInstance, kind = Safe(IsInInstance)
    if not (inInstance and (kind == "party" or kind == "raid")) then
        CloseRun()
        freshUI = false
        return
    end
    local name, mapID = Nth(1, GetInstanceInfo), tonumber(Nth(8, GetInstanceInfo))
    if not mapID then return end
    if run and run.map == mapID and run.c == me then return end
    CloseRun()
    local now = time()
    -- the same instance again soon after leaving it (and no reset): its run continues
    local runs = DB().runs
    local before   -- the last visit of it by this character
    for i = #runs, 1, -1 do
        local r = runs[i]
        if r.c == me and r.map == mapID then before = { at = r.e or r.s, reset = r.reset } break end
    end
    for i = #runs, math.max(1, #runs - 10), -1 do
        local r = runs[i]
        if r.c == me and r.map == mapID and r.e and now - r.e < REENTER and not r.reset then
            r.e, r.sum = nil, nil
            r.seg[#r.seg + 1] = { now }
            run = r
            Entered(name, before)
            freshUI = false
            return
        end
    end
    local d = DB()
    d.runSeq = d.runSeq + 1
    local xp, _, lv = ReadXP()
    run = { id = d.runSeq, c = me, map = mapID, n = name, ty = kind, prof = ns.profileName, s = now, seg = { { now } }, lvS = lv, xpS = xp }
    runs[#runs + 1] = run
    Ledger.CountVisit(run, 1)
    Entered(name, before)
    freshUI = false
end
ns.On("PLAYER_ENTERING_WORLD", function() C_Timer.After(1, CheckRun) end)
ns.On("ZONE_CHANGED_NEW_AREA", function() C_Timer.After(1, CheckRun) end)

local function MarkReset(name)
    for _, r in ipairs(DB().runs) do if r.n == name and r ~= run then r.reset = true end end
end
-- "Deadmines has been reset.": the group's leader also tells the team (SIR)
local resetPattern
ns.On("CHAT_MSG_SYSTEM", function(msg)
    msg = Plain(msg)
    if resetPattern == nil then
        local fmt = Plain(INSTANCE_RESET_SUCCESS)
        resetPattern = type(fmt) == "string" and ("^" .. fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)") .. "$") or false
    end
    local name = resetPattern and type(msg) == "string" and msg:match(resetPattern)
    if not name then return end
    MarkReset(name)
    if not Ledger.ModuleOn("Statistics") and Plain(Safe(IsInGroup)) and Plain(Safe(UnitIsGroupLeader, "player")) then
        ns.SendToTeam("SIR:" .. name, true, "ALERT")
    end
end)
-- the group's leader reset an instance: the next entry is new
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    local name = type(text) == "string" and text:match("^SIR:(.+)$")
    if not name or key == Me() then return end
    local unit = ns.UnitForMember and ns.UnitForMember(key)
    if not unit or not Plain(Safe(UnitIsGroupLeader, unit)) then return end
    MarkReset(name)
end)
-- the player's answer to the question after entering an instance again
ns.Listen("INSTANCE_ANSWER", function(answer)
    if not run or run.e then return end
    local d = DB()
    local list = Entries()
    local last = list[#list]
    local seg1 = run.seg[#run.seg][1]
    local counted = last and last.c == run.c and last.map == run.map and math.abs(last.t - seg1) <= 5
    if answer == "same" and counted then table.remove(list)
    elseif answer == "new" and not counted then list[#list + 1] = { t = seg1, c = run.c, n = run.n, map = run.map } end
    if answer == "same" and #run.seg == 1 and not run.same then
        for i = #d.runs, 1, -1 do
            local r = d.runs[i]
            if r ~= run and r.c == run.c and r.map == run.map then
                run.same = r.same or r.id
                Ledger.CountVisit(run, -1)
                break
            end
        end
    elseif answer == "new" and run.same then
        run.same = nil
        Ledger.CountVisit(run, 1)
    elseif answer == "new" and #run.seg > 1 then
        -- it was continued: the visit going on becomes a run of its own, with its events
        local old, seg = run, table.remove(run.seg)
        old.e = old.seg[#old.seg][2] or seg[1]
        d.runSeq = d.runSeq + 1
        local xp, _, lv = ReadXP()
        run = { id = d.runSeq, c = old.c, map = old.map, n = old.n, ty = old.ty, prof = ns.profileName, s = seg[1], seg = { seg }, lvS = lv, xpS = xp }
        d.runs[#d.runs + 1] = run
        Ledger.CountVisit(run, 1)
        for _, e in ipairs(Ledger.Events(function(e) return e.i == old.id end, seg[1])) do
            e.i = run.id
            Save(e)
        end
        for _, r in ipairs(recentEvents) do if r.e.i == old.id and (r.e.t or 0) >= seg[1] then r.e.i = run.id end end
    end
    ns.Fire("LEDGER_RUNS")
    ns.Fire("DASHBOARD_CHANGED")
end)

---------------------------------------------------------------------------
-- Time online per day and zone (for "per hour")
---------------------------------------------------------------------------
local lastTick
C_Timer.NewTicker(TICK, function()
    local me = Me()
    if not (ns.ready and me) then return end
    local now = time()
    local step = lastTick and math.min(now - lastTick, 3 * TICK) or 0
    lastTick = now
    if step <= 0 then return end
    local d = DB().daily
    local day = Today(now)
    d[day] = d[day] or {}
    local r = d[day][me]
    if not r then r = { n = {}, z = {}, sec = 0 } d[day][me] = r end
    r.sec = (r.sec or 0) + step
    local life = Life(me)
    life.sec = (life.sec or 0) + step
    local lr = LevelRec(me, Level())
    if lr then
        lr.t = (lr.t or 0) + step
        local zk = Zone()
        if zk then lr.z[zk] = (lr.z[zk] or 0) + step end
    end
    local z = Zone()
    if z then
        r.z[z] = r.z[z] or { sec = 0 }
        r.z[z].sec = (r.z[z].sec or 0) + step
        life.zn = life.zn or {}
        life.zn[z] = life.zn[z] or { sec = 0 }
        life.zn[z].sec = (life.zn[z].sec or 0) + step
    end
end)

-- the old Statistics and the ledger use the same account id: an account without one there
-- gets the ledger's, before the module makes its own
ns.On("ADDON_LOADED", function(name)
    if name ~= "MMT" or not MMTDB then return end
    MMTDB.moduleData = MMTDB.moduleData or {}
    MMTDB.moduleData.Statistics = MMTDB.moduleData.Statistics or {}
    local S = MMTDB.moduleData.Statistics
    local d = DB()
    if S.accountId then d.acc = S.accountId else S.accountId = d.acc end
end)
ns.On("PLAYER_LOGIN", function()
    DB()
    C_Timer.After(5, function()
        Prune()
        lastMoney = Money()
        lastXP, lastMax, lastLevel = ReadXP()
        pool = ReadPool()
    end)
end)
ns.On("PLAYER_LOGOUT", function() CloseRun() end)

---------------------------------------------------------------------------
-- Reading (for the MMT next statistics)
---------------------------------------------------------------------------
-- events (oldest first) that `match(e)` accepts, since `since` (unix time); the
-- account is filled in for this account's events
-- (before: only events before that time)
function Ledger.Events(match, since, before)
    local d = DB()
    local days = {}
    local first, last = since and Today(since), before and Today(before - 1)
    for day in pairs(d.ev) do
        if (not first or day >= first) and (not last or day <= last) then days[#days + 1] = day end
    end
    table.sort(days)
    local out = {}
    for _, day in ipairs(days) do
        for idx, line in ipairs(d.ev[day]) do
            local e = Unpack(line)
            e.acct, e._day, e._idx, e._line = d.acc, day, idx, line   -- (before the match: it may filter by account)
            if (not since or (e.t or 0) >= since) and (not before or (e.t or 0) < before) and (not match or match(e)) then
                out[#out + 1] = e
            end
        end
    end
    return out
end
-- the events of one instance run (only lines that can be its are unpacked)
function Ledger.RunEvents(id, since, before)
    local out, first, last, find = {}, Today(since), Today(before), "\t" .. id
    for day, list in pairs(DB().ev) do
        if day >= first and day <= last then
            for _, line in ipairs(list) do
                if line:find(find, 1, true) then
                    local e = Unpack(line)
                    if e.i == id then out[#out + 1] = e end
                end
            end
        end
    end
    return out
end
-- a day's events whose line has one of the texts in it (only those are unpacked)
function Ledger.DayEvents(day, texts)
    local out = {}
    for _, line in ipairs(DB().ev[day] or {}) do
        for _, text in ipairs(texts) do
            if line:find(text, 1, true) then out[#out + 1] = Unpack(line) break end
        end
    end
    return out
end
-- a day's kills as events that can be changed (NameKill, Save); not those of the old modules
function Ledger.KillsOf(day)
    local out = {}
    for i, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tkill\t", 1, true) then
            local e = Unpack(line)
            if e.k == "kill" and e.t and not e.im then
                e._day, e._idx, e._line = day, i, line
                out[#out + 1] = e
            end
        end
    end
    return out
end
-- the reputation told with a kill
function Ledger.KillReps(k)
    local out, list = {}, DB().ev[k._day] or {}
    for i = math.max(1, k._idx - 6), math.min(#list, k._idx + 6) do
        if list[i]:find("\trep\tkill\t", 1, true) then
            local e = Unpack(list[i])
            if not e.im and e.r == k.n and e.c == k.c and math.abs(e.t - k.t) <= 1 then
                e._day, e._idx, e._line = k._day, i, list[i]
                out[#out + 1] = e
            end
        end
    end
    return out
end
-- reputation told with a kill that got its name only later: a day's, or (kill) that one's
function Ledger.NameReps(day, kill)
    local list, reps, fixed = DB().ev[day] or {}, {}, 0
    for i = #list, 1, -1 do
        local line = list[i]
        if kill and (tonumber(line:match("^%d+")) or 0) < kill.t - 1 then break end
        if line:find("(unknown NPC)", 1, true) and line:find("\trep\tkill\t", 1, true) then
            local e = Unpack(line)
            if not e.im then e._day, e._idx, e._line = day, i, line reps[#reps + 1] = e end
        end
    end
    if #reps == 0 then return 0 end
    for _, k in ipairs(kill and { kill } or Ledger.KillsOf(day)) do
        if k.n and k.n ~= "(unknown NPC)" then
            local best
            for _, e in ipairs(reps) do
                if not e.used and e.c == k.c and math.abs(e.t - k.t) <= 1 and (not best or math.abs(e.t - k.t) < math.abs(best.t - k.t)) then best = e end
            end
            if best then
                best.used, best.r, best.s = true, k.n, k.s
                Save(best)
                fixed = fixed + 1
            end
        end
    end
    return fixed
end
function Ledger.Daily() return DB().daily end
-- the days with events, newest first
function Ledger.Days()
    local l = {}
    for day in pairs(DB().ev) do l[#l + 1] = day end
    table.sort(l, function(a, b) return a > b end)
    return l
end
-- this login / reload (as a session of MMT Live Statistics)
Ledger.sessionStart = time()
function Ledger.Runs() return DB().runs end
-- a character's totals since the ledger began (nil: nothing yet); all characters with no key
-- (before = Statistics' totals from before that: { since, kills, deaths, fall, quests, sec,
-- earned = { [source] = copper }, spent, zones = { [zone key] = { sec, kill, death, quest, xp } },
-- visits = { [instance map] = { n, last } } })
function Ledger.Lifetime(c) local d = DB() d.life = d.life or {} if c then return d.life[c] end return d.life end
function Ledger.ZoneName(key) return key and DB().zones[key] or nil end
function Ledger.Account() return DB().acc end

---------------------------------------------------------------------------
-- Team data (Live Feed): the other online members send their events of today and
-- yesterday on request. Kept in memory for this session only - never saved, so
-- the own data stays the own (a reload or logout drops it).
--   LFQ:<request id>                      ask the team
--   LFD:<packed { r = request id, i = part, n = parts, acc, nm = account name,
--        chars = { team key, ... }, zones = { [zone key] = name }, ev = { line, ... } }>
---------------------------------------------------------------------------
local LINES_PER_PART = 400
local team = { events = {}, members = {} }   -- members[key] = { got, n, count, acc, nm, at }
Ledger.team = team

local function TeamChanged() ns.Fire("LEDGER_TEAM") end

function Ledger.RequestTeam()
    team.request = tostring(math.random(100000, 999999))
    team.events, team.members, team.at = {}, {}, time()
    ns.SendToTeam("LFQ:" .. team.request, true, "NORMAL")
    TeamChanged()
end

-- the answer: today's and yesterday's lines, in parts
local function Answer(key, request)
    local d = DB()
    local lines = {}
    for _, day in ipairs({ Today(time() - 86400), Today() }) do
        for _, line in ipairs(d.ev[day] or {}) do lines[#lines + 1] = line end
    end
    local zones = {}
    for _, line in ipairs(lines) do
        local z = line:match("^[^\t]*\t[^\t]*\t([^\t]*)")
        if z and z ~= "" then zones[z] = d.zones[z] end
    end
    local nm = ns.Data and ns.Data.AccountName() or nil
    local n = math.max(1, math.ceil(#lines / LINES_PER_PART))
    local target = ns.WhisperTarget(key)
    for i = 1, n do
        local part = {}
        for j = (i - 1) * LINES_PER_PART + 1, math.min(#lines, i * LINES_PER_PART) do part[#part + 1] = lines[j] end
        local payload = { r = request, i = i, n = n, acc = d.acc, nm = nm, chars = d.chars, ev = part,
            zones = i == 1 and zones or nil }
        ns.SendLong("LFD:" .. ns.Pack(ns.Serialize(payload)), target, "BULK")
    end
end

local function Receive(key, t)
    if type(t) ~= "table" or t.r ~= team.request or type(t.ev) ~= "table" or type(t.chars) ~= "table" then return end
    if t.acc == DB().acc then return end   -- (this account's data is here already)
    local m = team.members[key] or { got = 0, count = 0 }
    team.members[key] = m
    m.n, m.acc, m.nm, m.at = tonumber(t.n) or 1, t.acc, type(t.nm) == "string" and t.nm or nil, time()
    m.got = m.got + 1
    if type(t.zones) == "table" then m.zones = t.zones end
    for _, line in ipairs(t.ev) do
        if type(line) == "string" then
            local e = Unpack(line, t.chars)
            if e.k and e.t then
                e.acct, e.from = t.acc, key
                team.events[#team.events + 1] = e
                m.count = m.count + 1
            end
        end
    end
    TeamChanged()
end

ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" then return end
    local request = text:match("^LFQ:(%d+)$")
    if request then
        Answer(key, request)
        return
    end
    local body = text:match("^LFD:(.*)$")
    if body then
        local plain = ns.Unpack(body)
        Receive(key, plain and ns.Deserialize(plain))
    end
end)

-- the team's events (oldest first per member) that `match` accepts, in [since, before)
function Ledger.TeamEvents(match, since, before)
    local out = {}
    for _, e in ipairs(team.events) do
        if (not since or e.t >= since) and (not before or e.t < before) and (not match or match(e)) then out[#out + 1] = e end
    end
    return out
end
-- a team event's zone name (sent along: the zone list of its member)
function Ledger.TeamZoneName(e)
    local m = e.from and team.members[e.from]
    return m and m.zones and e.z and m.zones[e.z] or nil
end
-- an account's name (Data.lua), or as its member sent it
function Ledger.AccountName(acc)
    local name = ns.Data and ns.Data.AccountNameOf(acc)
    if name then return name end
    if acc == DB().acc then return "This account" end
    for _, m in pairs(team.members) do if m.acc == acc and m.nm then return m.nm end end
    return "Account " .. tostring(acc):sub(1, 4)
end

do
---------------------------------------------------------------------------
-- Money by source (the Dashboard's gold panel): earned / spent per day, character
-- and source type, from the money events. Money moved between own characters is a
-- source of its own ("team"). The other accounts send theirs on request - only these
-- sums, never single events - and they are kept (teamMoney, teamMoneyAt = when they
-- came), so an account that is offline still counts. Asked for after login, every 10
-- minutes out of combat, and when the Dashboard shows them (at most once a minute):
--   LMQ:<packed { [account] = the last day known from it }>   ask the team
--   LMD:<packed { acc, days = { [day] = { [char] = { [source] = { e, s } } } }, ses = the same of the session }>
---------------------------------------------------------------------------
local days = {}     -- [day] = the sums of this account's day (made when first asked for)
local session       -- the sums since the login / reload
local sessions = {} -- [account] = { [char] = ... } of the others' sessions
ns.Listen("LEDGER_IMPORTED", function() days, session = {}, nil end)
-- Older days imported on an account (Import.lua): its answers carry when (hv). Requests tell
-- the one known per account (h); when it differs, everything is sent once more.
--   kind: "money" | "runs" | "rec"
function Ledger.HistoryKnown(kind)
    local h = {}
    for id, v in pairs(DB().teamHv or {}) do
        local acc, k = id:match("^(.*):(%a+)$")
        if k == kind then h[acc] = v end
    end
    return h
end
function Ledger.HistoryAsked(t)   -- t: a request; must this account send everything?
    local d = DB()
    return d.hv ~= nil and type(t.h) == "table" and t.h[d.acc] ~= d.hv
end
function Ledger.HistoryGot(kind, t)   -- t: an answer
    if type(t.acc) ~= "string" or not tonumber(t.hv) then return end
    local d = DB()
    d.teamHv = d.teamHv or {}
    d.teamHv[t.acc .. ":" .. kind] = tonumber(t.hv)
end
Ledger.Listen(function(e) if e.k == "money" and e.t then days[Today(e.t)], session = nil, nil end end)

local function AddUp(into, e)
    local a = e.a or 0
    if not e.c or a == 0 then return end
    local c = into[e.c] or {}
    into[e.c] = c
    local st = e.tm and "team" or e.st or "other"
    local x = c[st] or { 0, 0 }
    c[st] = x
    if a > 0 then x[1] = x[1] + a else x[2] = x[2] - a end
end
local function Sums(day, since, into)
    for _, line in ipairs(DB().ev[day] or {}) do
        if line:find("\tmoney\t", 1, true) then   -- (only these are unpacked)
            local e = Unpack(line)
            if e.k == "money" and (not since or (e.t or 0) >= since) then AddUp(into, e) end
        end
    end
    return into
end
local function DaySums(day)
    if not days[day] then days[day] = Sums(day, nil, {}) end
    return days[day]
end
local function SessionSums()
    if not session then
        session = {}
        for day in pairs(DB().ev) do
            if day >= Today(Ledger.sessionStart) then Sums(day, Ledger.sessionStart, session) end
        end
    end
    return session
end

-- { [source] = { earned, spent, chars = { [character] = { earned, spent, acc } } } } of the range (Next.FilterRange) for the characters
-- match(key, account) accepts, and the first day anything was recorded
function Ledger.MoneySources(range, match)
    local d = DB()
    local out, first = {}, nil
    local function Take(sums, acc)
        for char, by in pairs(sums) do
            if match(char, acc) then
                for st, x in pairs(by) do
                    local o = out[st] or { 0, 0, chars = {} }
                    out[st] = o
                    o[1], o[2] = o[1] + x[1], o[2] + x[2]
                    local c = o.chars[char] or { 0, 0, acc = acc }
                    o.chars[char] = c
                    c[1], c[2] = c[1] + x[1], c[2] + x[2]
                end
            end
        end
    end
    for day in pairs(d.ev) do
        if not first or day < first then first = day end
        if not range.session and day >= range.d1 and day <= range.d2 then Take(DaySums(day), d.acc) end
    end
    if range.session then Take(SessionSums(), d.acc) end
    for acc, t in pairs(d.teamMoney or {}) do
        if acc ~= d.acc then
            if range.session then
                for char, by in pairs(sessions[acc] or {}) do if ns.IsOnline(char) then Take({ [char] = by }, acc) end end
            else
                for day, sums in pairs(t) do if day >= range.d1 and day <= range.d2 then Take(sums, acc) end end
            end
        end
    end
    return out, first
end

-- { [account] = unix time its sums came last }
function Ledger.MoneySourcesAt() return DB().teamMoneyAt or {} end

local askedAt
function Ledger.AskMoneySources(now)   -- now: asked for by a click
    if askedAt and GetTime() - askedAt < (now and 5 or 60) then return end
    askedAt = GetTime()
    local known = {}
    for acc, t in pairs(DB().teamMoney or {}) do
        for day in pairs(t) do if not known[acc] or day > known[acc] then known[acc] = day end end
    end
    known.h = Ledger.HistoryKnown("money")
    ns.SendLong("LMQ:" .. ns.Pack(ns.Serialize(known)), nil, "BULK")
end
ns.On("PLAYER_LOGIN", function()
    C_Timer.After(30, function() Ledger.AskMoneySources() end)
    if C_Timer.NewTicker then
        C_Timer.NewTicker(600, function()
            if not Plain(Safe(UnitAffectingCombat, "player")) then Ledger.AskMoneySources() end
        end)
    end
end)

-- a received list of sums, checked
local function Clean(t)
    local out = {}
    for char, by in pairs(type(t) == "table" and t or {}) do
        if type(char) == "string" and type(by) == "table" then
            out[char] = {}
            for st, x in pairs(by) do
                if type(x) == "table" and tonumber(x[1]) and tonumber(x[2]) then out[char][tostring(st)] = { tonumber(x[1]), tonumber(x[2]) } end
            end
        end
    end
    return out
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" then return end
    local kind, body = text:match("^(LM[QD]):(.*)$")
    if not kind then return end
    local plain = ns.Unpack(body)
    local t = plain and ns.Deserialize(plain)
    if type(t) ~= "table" then return end
    local d = DB()
    if kind == "LMQ" then
        -- from the last day it has of us on (that one again: it may have been going on)
        local from, list = t[d.acc], {}
        if Ledger.HistoryAsked(t) then from = nil end
        for day in pairs(d.ev) do
            if (type(from) ~= "string" or day >= from) and next(DaySums(day)) then list[day] = DaySums(day) end
        end
        ns.SendLong("LMD:" .. ns.Pack(ns.Serialize({ acc = d.acc, hv = d.hv, days = list, ses = SessionSums() })), ns.WhisperTarget(key), "BULK")
        return
    end
    if type(t.acc) ~= "string" or t.acc == d.acc then return end
    d.teamMoney = d.teamMoney or {}
    local own = d.teamMoney[t.acc] or {}
    d.teamMoney[t.acc] = own
    for day, sums in pairs(type(t.days) == "table" and t.days or {}) do
        if type(day) == "string" and day:match("^%d+%-%d+%-%d+$") then own[day] = Clean(sums) end
    end
    local first = Today(time() - EVENT_DAYS * 86400)
    for day in pairs(own) do if day < first then own[day] = nil end end
    d.teamMoneyAt = d.teamMoneyAt or {}
    d.teamMoneyAt[t.acc] = time()
    Ledger.HistoryGot("money", t)
    sessions[t.acc] = Clean(t.ses)
    ns.Fire("DASHBOARD_CHANGED")
end)
end

-- /mmt debug dump
function ns.LedgerReport(add)
    local d = DB()
    local kinds, total, bytes = {}, 0, 0
    for _, list in pairs(d.ev) do
        total = total + #list
        for _, line in ipairs(list) do bytes = bytes + #line end
    end
    local recent = Ledger.Events(nil, time() - 86400)
    for _, e in ipairs(recent) do kinds[e.k] = (kinds[e.k] or 0) + 1 end
    local parts = {}
    for k, n in pairs(kinds) do parts[#parts + 1] = k .. "=" .. n end
    table.sort(parts)
    local days = 0
    for _ in pairs(d.daily) do days = days + 1 end
    add(("-- Ledger (mmtnext)  events=%d (%d KB)  last 24 h: %s  days=%d  runs=%d%s  account=%s"):format(total, math.floor(bytes / 1024),
        #parts > 0 and table.concat(parts, " ") or "none", days, #d.runs, run and (" (in run " .. run.id .. ")") or "", tostring(d.acc)))
    for i = math.max(1, #recent - 11), #recent do
        local e = recent[i]
        add(("  %s %s %s/%s %s n=%s s=%s a=%s%s%s z=%s lv=%s%s"):format(date("%H:%M:%S", e.t), ns.Repr(e.c), e.k, tostring(e.st),
            "", ns.Repr(e.n), tostring(e.s), tostring(e.a), e.q and (" q=" .. e.q) or "", e.v and (" v=" .. e.v) or "",
            tostring(e.z), tostring(e.lv), e.i and (" run=" .. e.i) or ""))
    end
    if Ledger.KillReport then Ledger.KillReport(add) end
    if ns.Data then ns.Data.Report(add) end
    if ns.Inventory then ns.Inventory.Report(add) end
    if Ledger.ImportReport then Ledger.ImportReport(add) end
    local life = d.life and d.life[Me()]
    if life and life.since then
        local xp = 0
        for _, a in pairs(life.xp or {}) do xp = xp + a end
        add(("  lifetime since %s: xp=%d rested used=%d kills=%d online=%dh"):format(date("%Y-%m-%d", life.since), xp,
            life.rested or 0, (life.n or {}).kill or 0, math.floor((life.sec or 0) / 3600)))
    end
    local r = d.runs[#d.runs]
    if r then
        add(("  last run %d: %s %s %s-%s lv %s-%s%s"):format(r.id, ns.Repr(r.c), tostring(r.n), date("%H:%M", r.s), r.e and date("%H:%M", r.e) or "now",
            tostring(r.lvS), tostring(r.lvE), r.sum and (" xp=%d money=%d kills=%d quests=%d loot=%d sec=%d"):format(r.sum.xp, r.sum.money, r.sum.kills, r.sum.quests, r.sum.loot, r.sum.sec) or ""))
    end
end
