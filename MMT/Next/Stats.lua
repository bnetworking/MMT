-- MMT next: the figures of the section "Statistics & Data", worked out from the ledger. No
-- frames here (StatsPages.lua shows them, StatsExport.lua writes them as text). Modules read it
-- as MMT.Stats.
--
-- Sources: the totals kept for good (Ledger.Lifetime: life + life.before, what the old
-- Statistics module had from before the ledger), Ledger.Levels, Ledger.Visits, the events
-- (60 days) and Data.lua (gold, professions, quests).
--
-- Characters: only gold is known of the other accounts; everything else is this account's.
--   scope = "CHAR" (the one logged in) | "ACCOUNT" | "char:<key>"
-- Zones: land zones by name ("name:<zone>": one read once without its map ID is the same),
-- instances by their key ("i:<instance map>").

local _, ns = ...
local Ledger, Data = ns.Ledger, ns.Data
local Stats = {}
ns.Stats = Stats

local DAYS, MAX_LEVEL = 60, 59   -- (59: the last level one gains experience on)
Stats.DAYS = DAYS
local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local function N(v) return tonumber(v) or 0 end
local function T(v) return type(v) == "table" and v or {} end
local function DayBefore(n)
    local t = date("*t")
    return date("%Y-%m-%d", time({ year = t.year, month = t.month, day = t.day, hour = 12 }) - n * 86400)
end
Stats.DayBefore = DayBefore

---------------------------------------------------------------------------
-- Characters
---------------------------------------------------------------------------
-- a name as the privacy setting wants it; for characters outside the team too
function Stats.CharName(key)
    if ns.db.team[key] or ns.IsSelf(key) then return ns.ShownName(key) end
    local mode = ns.db.privacy and ns.db.privacy.nameMode or "FIRST"
    if mode == "CLASS" or mode == "SLOT" then
        local name = ns.OutsideName and ns.OutsideName(key, mode)
        if name and name ~= "Character (alt)" then return name end
        local class = Data.ClassOf(key)
        return (class and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or "Character") .. " (alt)"
    end
    return ns.NameFor(key, mode)
end
-- this account's characters, by name
function Stats.Chars()
    local out = {}
    for key in pairs(Data.Roster().chars) do out[#out + 1] = key end
    table.sort(out, function(a, b)
        local x, y = Stats.CharName(a), Stats.CharName(b)
        if x ~= y then return x < y end
        return a < b
    end)
    return out
end
function Stats.InScope(scope, key)
    if scope == "ACCOUNT" or scope == "TEAM" then return true end   -- (TEAM: only what NPCs dropped, EachDrop)
    if type(scope) == "string" and scope:sub(1, 5) == "char:" then return scope:sub(6) == key end
    return key == ns.PlayerFull()
end
local function Scoped(scope)
    local out = {}
    for _, key in ipairs(Stats.Chars()) do if Stats.InScope(scope, key) then out[#out + 1] = key end end
    return out
end
Stats.Scoped = Scoped
function Stats.ScopeChoices()
    local l = { { value = "CHAR", text = "This character" }, { value = "ACCOUNT", text = "All of this account" } }
    for _, key in ipairs(Stats.Chars()) do
        if not ns.IsSelf(key) then l[#l + 1] = { value = "char:" .. key, text = Stats.CharName(key) } end
    end
    return l
end
local EMPTY = {}
local function Life(key) return Ledger.Lifetime(key) or EMPTY end

---------------------------------------------------------------------------
-- Gold. Accounts: scope = "ALL" | an account's id
---------------------------------------------------------------------------
function Stats.AccountChoices()
    local l = { { value = "ALL", text = "All accounts" } }
    for _, id in ipairs(Data.AccountIds()) do l[#l + 1] = { value = id, text = Data.AccountNameOf(id) .. (id == Data.AccountId() and " (this one)" or "") } end
    return l
end
local function Accounts(scope)
    local out = {}
    for _, id in ipairs(Data.AccountIds()) do if scope == "ALL" or scope == id then out[#out + 1] = id end end
    return out
end
-- { { id, name, own, at = received (other accounts), team, others, chars = { { key, g, seen, team = in the
-- active profile }, ... } }, ... }
function Stats.GoldAccounts(scope)
    local by, out, r = {}, {}, Data.Roster()
    for _, id in ipairs(Accounts(scope)) do
        by[id] = { id = id, name = Data.AccountNameOf(id), own = id == Data.AccountId(), at = r.accounts[id] and r.accounts[id].at, team = 0, others = 0, chars = {} }
        out[#out + 1] = by[id]
    end
    for _, e in ipairs(Data.GoldByChar()) do
        local a = by[e.id]
        if a then
            local inTeam = ns.db.team[e.key] ~= nil
            local c = e.own and r.chars[e.key] or T(T(r.accounts[e.id]).chars)[e.key]
            a.chars[#a.chars + 1] = { key = e.key, g = e.g, seen = c and (c.seen or c.s), team = inTeam }
            if inTeam then a.team = a.team + e.g else a.others = a.others + e.g end
        end
    end
    return out
end
-- a day without a record has the one before
local function Carry(days, list)
    local out, last, before = {}, nil, nil
    for day, v in pairs(days or EMPTY) do
        if day < list[1] and (not before or day > before) then before, last = day, v end
    end
    for i, day in ipairs(list) do
        last = days and days[day] or last
        out[i] = last
    end
    return out
end
-- the last 60 days: { { date, gold or nil }, ... } and { { e, s }, ... }; from the first day with data on
function Stats.GoldSeries(scope, guildBanks)
    local list, total, flows = {}, {}, {}
    for i = DAYS - 1, 0, -1 do list[#list + 1] = DayBefore(i) end
    local function Add(days)
        for i, v in pairs(Carry(days, list)) do total[i] = (total[i] or 0) + v end
    end
    local r, flowOf = Data.Roster(), {}
    for _, a in ipairs(Data.FlowData().accounts) do flowOf[a.id] = a.days end
    for i in ipairs(list) do flows[i] = { e = 0, s = 0 } end
    for _, id in ipairs(Accounts(scope)) do
        Add(id == Data.AccountId() and Data.GoldDays() or T(T(r.accounts[id]).days))
        for i, day in ipairs(list) do
            local f = T(flowOf[id])[day]
            if f then flows[i].e, flows[i].s = flows[i].e + N(f.e), flows[i].s + N(f.s) end
        end
    end
    if guildBanks then for _, g in ipairs(Stats.GuildBanks(scope)) do Add(g.days) end end
    local first = #list
    for i in ipairs(list) do if total[i] or flows[i].e > 0 or flows[i].s > 0 then first = i break end end
    first = math.max(1, math.min(first, #list - 1))
    local points, days = {}, {}
    for i = first, #list do points[#points + 1], days[#days + 1] = { list[i], total[i] }, flows[i] end
    return points, days
end
function Stats.GuildBanks(scope)
    if scope == "ALL" then return Data.GuildBanks() end
    local r, out = Data.Roster(), {}
    for name, g in pairs(T(scope == Data.AccountId() and r.guilds or T(r.accounts[scope]).guilds)) do
        if type(g) == "table" and tonumber(g.m) then out[#out + 1] = { name = name, m = g.m, at = g.at, by = g.by, days = T(g.days) } end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local LOOTED = { corpse = true, gathered = true, chest = true, container = true }
Stats.SOURCES = { "loot", "quest", "vendor", "auction", "mail", "trade", "repair", "flight", "training", "guildbank", "team", "other" }
Stats.SOURCE_NAMES = { loot = "Looted", quest = "Quests", vendor = "Vendor", auction = "Auction house", mail = "Mail", trade = "Trade",
    repair = "Repairs", flight = "Flights", training = "Training", guildbank = "Guild bank", team = "Own characters", other = "Other" }
local function Source(st) return LOOTED[st] and "loot" or Stats.SOURCE_NAMES[st] and st or "other" end
-- gold per source: { [source] = { e = { today, 7 days, 60 days, since tracking }, s = { ... } } }, and
-- when tracking began. Since tracking: this account only (nil for the others)
function Stats.GoldSources(scope)
    local out, today = {}, DayBefore(0)
    local ids = {}
    for _, id in ipairs(Accounts(scope)) do ids[id] = true end
    local function Of(st)
        st = Source(st)
        out[st] = out[st] or { e = { 0, 0, 0, 0 }, s = { 0, 0, 0, 0 } }
        return out[st]
    end
    for i, first in ipairs({ today, DayBefore(6), DayBefore(DAYS - 1) }) do
        local by = Ledger.MoneySources({ d1 = first, d2 = today }, function(_, acc) return ids[acc] end)
        for st, x in pairs(by) do local o = Of(st) o.e[i], o.s[i] = o.e[i] + x[1], o.s[i] + x[2] end
    end
    if scope ~= Data.AccountId() then return out end
    local since
    for _, key in ipairs(Stats.Chars()) do
        local l = Life(key)
        local b = T(l.before)
        for side, field in pairs({ e = "earned", s = "spent" }) do
            for _, src in ipairs({ T(l[field]), T(b[field]) }) do
                for st, n in pairs(src) do local o = Of(st) o[side][4] = o[side][4] + n end
            end
        end
        local from = b.since or l.since
        if from and (not since or from < since) then since = from end
    end
    -- the days can know more than the totals: quests were recorded before the gold was, and
    -- gold between own characters was "trade" or "mail" then
    for side in pairs({ e = 1, s = 1 }) do
        local team = out.team and out.team[side]
        local missing = team and team[3] - team[4] or 0
        if missing > 0 then
            team[4] = team[3]
            for _, st in ipairs({ "trade", "mail" }) do
                local v = out[st] and out[st][side]
                local n = v and math.max(0, math.min(missing, v[4] - v[3])) or 0
                if n > 0 then v[4], missing = v[4] - n, missing - n end
            end
        end
        for _, o in pairs(out) do o[side][4] = math.max(o[side][4], o[side][3]) end
    end
    return out, since
end

-- the game's own statistics of the character logged in: { { label, side "e" | "s" | "o", copper or nil }, ... }
local GAME = { { 328, "Gold acquired", "e" }, { 333, "Gold looted", "e" }, { 326, "Quest rewards", "e" }, { 921, "Vendor sales", "e" },
    { 919, "Auction sales", "e" }, { 1146, "Spent on travel", "s" }, { 334, "Most gold owned", "o" } }
local function ParseMoney(raw)   -- a number, or "12|TInterface\MoneyFrame\UI-GoldIcon...|t 3|T..."
    raw = Plain(raw)
    if tonumber(raw) then return tonumber(raw) end
    if type(raw) ~= "string" or #raw > 400 then return nil end
    local total, found = 0, false
    for amount, icon in raw:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("([%d%.,]+)%s*|[TA]([^|]+)|[ta]") do
        local metal = icon:lower():match("ui%-(%a+)icon") or icon:lower():match("coin%-(%a+)")
        local worth = ({ gold = 10000, silver = 100, copper = 1 })[metal or ""]
        local n = tonumber((amount:gsub("[%.,]", "")))
        if worth and n then total, found = total + n * worth, true end
    end
    return found and total or nil
end
function Stats.GameGold()
    local out = {}
    for i, s in ipairs(GAME) do out[i] = { s[2], s[3], type(GetStatistic) == "function" and ParseMoney(ns.Safe(GetStatistic, s[1])) or nil } end
    return out
end

---------------------------------------------------------------------------
-- Zones
---------------------------------------------------------------------------
local function ZoneValue(zk)
    local name = Ledger.ZoneName(zk)
    if zk:sub(1, 2) == "i:" then return zk, name or zk end
    name = name or zk:gsub("^%a:", "")
    return "name:" .. name, name
end
Stats.ZoneValue = ZoneValue
-- { [zone] = { n = name, inst = is an instance, sec, kill, death, quest, xp } }
function Stats.Zones(scope)
    local out = {}
    for _, key in ipairs(Scoped(scope)) do
        local l = Life(key)
        for _, zones in ipairs({ T(l.zn), T(T(l.before).zones) }) do
            for zk, z in pairs(zones) do
                local v, name = ZoneValue(zk)
                local o = out[v] or { n = name, inst = v:sub(1, 2) == "i:", sec = 0, kill = 0, death = 0, quest = 0, xp = 0 }
                out[v] = o
                for _, k in ipairs({ "sec", "kill", "death", "quest", "xp" }) do o[k] = o[k] + N(z[k]) end
            end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Kills
---------------------------------------------------------------------------
Stats.KINDS = { { value = "ALL", text = "All kills" }, { value = "rare", text = "Rares" }, { value = "dboss", text = "Dungeon bosses" },
    { value = "big", text = "Big baddies" }, { value = "critter", text = "Critters" } }
-- the type of an NPC as text; zone (a zone value): where it was met; "?" = not known
function Stats.KindText(name, zone)
    local kinds, class = Ledger.NpcKind(name)
    if kinds.big then return "Big baddie" elseif kinds.dboss then return "Boss" elseif kinds.critter then return "Critter" end
    class = (class and class ~= "normal") and class or ns.NpcRank and ns.NpcRank(nil, name, zone) or class
    return ({ elite = "Elite", rareelite = "Rare elite", rare = "Rare", worldboss = "World boss", normal = "Normal" })[class or ""] or "?"
end
local function IsKind(name, kind) return kind == "ALL" or not kind or (Ledger.NpcKind(name))[kind] == true end
-- { all, rare, dboss, big, critter, deaths, gravity }
function Stats.KillTotals(scope)
    local t = { all = 0, rare = 0, dboss = 0, big = 0, critter = 0, deaths = 0, gravity = 0 }
    for _, key in ipairs(Scoped(scope)) do
        local l = Life(key)
        local b, n = T(l.before), T(l.n)
        t.all = t.all + N(n.kill) + N(b.kills)
        t.deaths = t.deaths + N(n.death) + N(b.deaths)
        t.gravity = t.gravity + N(T(l.death).fall) + N(b.fall)
        for name, count in pairs(T(l.npc)) do
            local kinds = Ledger.NpcKind(name)
            for _, k in ipairs({ "rare", "dboss", "big", "critter" }) do if kinds[k] then t[k] = t[k] + count end end
        end
    end
    return t
end
-- calls fn(name, zone value, zone name, level, count) for each record of kd (kills) / dd (killed by)
local function Details(scope, field, fn)
    for _, key in ipairs(Scoped(scope)) do
        for name, map in pairs(T(Life(key)[field])) do
            for lk, count in pairs(map) do
                local level, zk = lk:match("^(%-?%d+)|(.+)$")
                local v, text
                if zk and zk ~= "?" then v, text = ZoneValue(zk) end
                fn(name, v, text, tonumber(level), count, key)
            end
        end
    end
end
Stats.Details = Details
Stats.UNKNOWN = "(unknown NPC)"
-- every NPC: { { name, kills, deaths by it, zone = where most of the kills were }, ... }, most kills
-- first, the unknown ones last (zone: "ALL" or a zone value)
function Stats.Npcs(scope, kind, zone)
    local by, out = {}, {}
    local function Add(name, i, n)
        if not IsKind(name, kind) then return end
        local e = by[name]
        if not e then e = { name, 0, 0 } by[name] = e out[#out + 1] = e end
        e[i] = e[i] + n
    end
    if zone == "ALL" then   -- (all of history: the oldest kills have no zone)
        for _, key in ipairs(Scoped(scope)) do
            for name, n in pairs(T(Life(key).npc)) do Add(name, 2, n) end
            for name, n in pairs(T(Life(key).npcd)) do Add(name, 3, n) end
        end
    else
        Details(scope, "kd", function(name, v, _, _, n) if v == zone then Add(name, 2, n) end end)
        Details(scope, "dd", function(name, v, _, _, n) if v == zone then Add(name, 3, n) end end)
    end
    if zone == "ALL" then
        local most = {}
        Details(scope, "kd", function(name, v, _, _, n)
            local m = v and by[name] and (most[name] or {})
            if not m then return end
            most[name] = m
            m[v] = (m[v] or 0) + n
        end)
        for name, m in pairs(most) do
            local e = by[name]
            for v, n in pairs(m) do if not e.zone or n > m[e.zone] or (n == m[e.zone] and v < e.zone) then e.zone = v end end
        end
    else for _, e in ipairs(out) do e.zone = zone end end
    table.sort(out, function(a, b)
        if (a[1] == Stats.UNKNOWN) ~= (b[1] == Stats.UNKNOWN) then return b[1] == Stats.UNKNOWN end
        if a[2] ~= b[2] then return a[2] > b[2] end
        if a[3] ~= b[3] then return a[3] > b[3] end
        return a[1] < b[1]
    end)
    return out
end
-- what the NPCs dropped for the characters (Ledger.Drops): fn(name, record, old = from the old Statistics)
local function EachDrop(scope, fn)
    for _, key in ipairs(Scoped(scope)) do
        local l = Life(key)
        for name, x in pairs(T(l.nl)) do fn(name, x, false) end
        for name, x in pairs(T(T(l.before).nl)) do fn(name, x, true) end
    end
    if scope == "TEAM" then for name, x in pairs(Ledger.TeamDrops.Extra()) do fn(name, x, false) end end
end
local function Price(id) return N(T(T(Ledger.DB().items)[id]).v) end
-- { [name] = copper }: coins and the items' vendor value
function Stats.Looted(scope)
    local out = {}
    EachDrop(scope, function(name, x)
        local sum = N(x.m)
        for id, n in pairs(T(x.i)) do sum = sum + n % 1e6 * Price(id) end
        out[name] = (out[name] or 0) + sum
    end)
    return out
end
-- the loot table of an NPC (as Ledger.NpcLoot): kills, whether some of it is from the old
-- Statistics, { money = { times, a }, { id, n, q, v, times, a, new = times without the old ones }, ... }
function Stats.NpcLoot(scope, name)
    local kills, old, by, list = 0, false, {}, { money = { times = 0, a = 0, new = 0 } }
    EachDrop(scope, function(who, x, before)
        if who ~= name then return end
        kills = kills + N(x.k)
        if before then old = true end
        list.money.times, list.money.a = list.money.times + N(x.mt), list.money.a + N(x.m)
        if not before then list.money.new = list.money.new + N(x.mt) end
        for id, n in pairs(T(x.i)) do
            local it = T(T(Ledger.DB().items)[id])
            local e = by[id]
            if not e then e = { id = id, n = it.n, q = it.q, v = it.v, times = 0, a = 0, new = 0 } by[id] = e list[#list + 1] = e end
            local times = math.floor(n / 1e6)
            e.times, e.a = e.times + times, e.a + n % 1e6
            if not before then e.new = e.new + times end
        end
    end)
    return kills, old, list
end
-- for the tooltip (looked up directly, it is asked for again and again): all kills of this
-- account's characters and what the team's other accounts add (TeamDrops.lua), those with their
-- loot recorded, the average coins of a corpse that had some (nil: none), and
-- { { id, times, n, q }, ... }, the items most often dropped first
function Stats.NpcTip(name)
    local total, kills, m, mt, by, list = 0, 0, 0, 0, {}, {}
    local function Take(x)
        kills, m, mt = kills + N(x.k), m + N(x.m), mt + N(x.mt)
        for id, n in pairs(T(x.i)) do
            local e = by[id]
            if not e then
                local it = T(T(Ledger.DB().items)[id])
                e = { id = id, n = it.n, q = it.q, times = 0 }
                by[id] = e
                list[#list + 1] = e
            end
            e.times = e.times + math.floor(n / 1e6)
        end
    end
    for _, key in ipairs(Scoped("ACCOUNT")) do
        local l = Life(key)
        total = total + N(T(l.npc)[name])
        Take(T(T(l.nl)[name]))   -- (not the old Statistics' loot: the kills it came from aren't known)
    end
    local x = T(Ledger.TeamDrops.Extra()[name])
    total = total + N(x.k)
    Take(x)
    table.sort(list, function(a, b)
        if a.times ~= b.times then return a.times > b.times end
        if N(a.q) ~= N(b.q) then return N(a.q) > N(b.q) end
        return a.id < b.id
    end)
    return total, kills, mt > 0 and m / mt or nil, list
end
-- where an NPC was killed: all its kills, { { n = zone, a = kills or nil, inst = is an instance }, ... }
-- most first (fewer than all kills: the oldest have no zone)
function Stats.NpcZones(scope, name)
    local total, by, out = 0, {}, {}
    for _, key in ipairs(Scoped(scope)) do
        total = total + N(T(Life(key).npc)[name])
        for lk, n in pairs(T(T(Life(key).kd)[name])) do
            local zk = lk:match("^%-?%d+|(.+)$")
            if zk and zk ~= "?" then
                local v, text = ZoneValue(zk)
                if not by[v] then by[v] = { n = text, a = 0, inst = v:sub(1, 2) == "i:" } out[#out + 1] = by[v] end
                by[v].a = by[v].a + n
            end
        end
    end
    if scope == "TEAM" then total = total + N(T(Ledger.TeamDrops.Extra()[name]).k) end   -- (their zones aren't sent)
    table.sort(out, function(a, b) if a.a ~= b.a then return a.a > b.a end return a.n < b.n end)
    local z = #out == 0 and T(T(Ledger.DB().npcs)[name]).z   -- (known as an NPC of this instance)
    if z then out[1] = { n = (select(2, ZoneValue(z))), inst = z:sub(1, 2) == "i:" } end
    return total, out
end
-- the NPCs an item dropped from: kills of them all, { { n, kills, times, a, new, zones }, ... }, old
function Stats.ItemDrops(scope, id)
    local by, out, all, old = {}, {}, 0, false
    EachDrop(scope, function(name, x, before)
        local n = T(x.i)[id]
        if not n then return end
        local e = by[name]
        if not e then e = { n = name, kills = 0, times = 0, a = 0, new = 0, zones = {} } by[name] = e out[#out + 1] = e end
        local times = math.floor(n / 1e6)
        e.times, e.a = e.times + times, e.a + n % 1e6
        if before then old = true else e.new = e.new + times end
    end)
    EachDrop(scope, function(name, x) if by[name] then by[name].kills = by[name].kills + N(x.k) all = all + N(x.k) end end)
    local seen = {}
    Details(scope, "kd", function(name, v, text) if by[name] and v and not seen[name .. v] then seen[name .. v] = true table.insert(by[name].zones, text) end end)
    for _, e in ipairs(out) do if #e.zones == 0 then e.zones[1] = "?" end end
    table.sort(out, function(a, b) if a.times ~= b.times then return a.times > b.times end return a.n < b.n end)
    return all, out, old
end
-- zones with kills: { { value, text, n }, ... }, most kills first
function Stats.KillZones(scope)
    local by, out = {}, {}
    Details(scope, "kd", function(_, v, text, _, n)
        if not v then return end
        if not by[v] then by[v] = { value = v, text = text, n = 0 } out[#out + 1] = by[v] end
        by[v].n = by[v].n + n
    end)
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.text < b.text end)
    return out
end
-- an instance's boss: known as one there, or killed there before
local function BossOf(name) local n = T(Ledger.DB().npcs)[name] return n and (n.d or n.rb) and n or nil end
-- { visits, last, npcs, bossKills, bosses = { { name, kills, deaths }, ... } }
function Stats.Journal(scope, inst)
    local map, j, by = tonumber(inst:match("^i:(%d+)$")), { visits = 0, last = 0, npcs = 0, bossKills = 0, bosses = {} }, {}
    local function Boss(name)
        if not by[name] then by[name] = { name, 0, 0 } j.bosses[#j.bosses + 1] = by[name] end
        return by[name]
    end
    for name, n in pairs(T(Ledger.DB().npcs)) do if (n.d or n.rb) and n.z == inst then Boss(name) end end
    for _, key in ipairs(Scoped(scope)) do
        local l = Life(key)
        for _, visits in ipairs({ T(l.visits), T(T(l.before).visits) }) do
            local v = visits[map]
            if v then j.visits, j.last = j.visits + N(v.n), math.max(j.last, N(v.last)) end
        end
    end
    Details(scope, "kd", function(name, v, _, _, n)
        if v ~= inst then return end
        j.npcs = j.npcs + n
        if BossOf(name) then local b = Boss(name) j.bossKills, b[2] = j.bossKills + n, b[2] + n end
    end)
    Details(scope, "dd", function(name, v, _, _, n) if v == inst and BossOf(name) then local b = Boss(name) b[3] = b[3] + n end end)
    table.sort(j.bosses, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    return j
end
-- the instances with kills or visits: { { value, text }, ... } by name
function Stats.JournalChoices(scope)
    local seen, out = {}, {}
    local function Add(v)
        if seen[v] then return end
        seen[v] = true
        out[#out + 1] = { value = v, text = select(2, ZoneValue(v)) }
    end
    for _, z in ipairs(Stats.KillZones(scope)) do if z.value:sub(1, 2) == "i:" then Add(z.value) end end
    for map in pairs(Stats.VisitedMaps(scope)) do Add("i:" .. map) end
    table.sort(out, function(a, b) return a.text < b.text end)
    return out
end
-- { [map] = visits }
function Stats.VisitedMaps(scope)
    local out = {}
    for _, key in ipairs(Scoped(scope)) do
        local l = Life(key)
        for _, visits in ipairs({ T(l.visits), T(T(l.before).visits) }) do
            for map, v in pairs(visits) do if N(v.n) > 0 then out[map] = (out[map] or 0) + v.n end end
        end
    end
    return out
end
-- the instance to show first: the one the character is in, else the last one visited
function Stats.JournalDefault(scope, choices)
    local valid = {}
    for _, e in ipairs(choices) do valid[e.value] = true end
    local zk = Ledger.Zone()
    if zk and valid[zk] then return zk end
    for _, v in ipairs(Ledger.Visits(function(c) return Stats.InScope(scope, c) end)) do
        if valid["i:" .. tostring(v.map)] then return "i:" .. v.map end
    end
    return choices[1] and choices[1].value or nil
end

---------------------------------------------------------------------------
-- Instance visits (180 days): Ledger.Visits with what is worked out of them
---------------------------------------------------------------------------
-- + name, nr = the character's n-th visit of it on record, share = % of the XP the entry
-- level needed, perKill = XP per kill, hour = { xp, money } per hour
function Stats.Visits(scope)
    local list = Ledger.Visits(function(c) return Stats.InScope(scope, c) end)
    local count, need = {}, T(Ledger.DB().xpNeed)
    for i = #list, 1, -1 do
        local v = list[i]
        local k = tostring(v.c) .. "|" .. tostring(v.map)
        count[k] = (count[k] or 0) + 1
        v.nr = count[k]
        v.name = v.n or Ledger.ZoneName("i:" .. tostring(v.map)) or ("Instance " .. tostring(v.map))
        if not v.e and v.lvS then v.lvE = Data.LevelOf(v.c) end
        v.gold = N(v.money) - N(v.tm)
        v.share = v.lvS and N(need[v.lvS]) > 0 and N(v.xp) / need[v.lvS] * 100 or nil
        v.perKill = v.kx and N(v.kills) > 0 and v.kx / v.kills or nil
        local hours = N(v.sec) / 3600
        v.hour = N(v.sec) >= 60 and { xp = N(v.xp) / hours, money = v.gold / hours, junk = N(v.junk) / hours } or nil
    end
    return list
end

---------------------------------------------------------------------------
-- Quests
---------------------------------------------------------------------------
-- { taken, done, dropped, before = completed before MMT saw it }, and the completed ones with a
-- date, newest first: { { id, c, n, l, cl, xp, cp, tc, z }, ... }
function Stats.Quests(scope)
    local t, list = { taken = 0, done = 0, dropped = 0, before = 0 }, {}
    for _, key in ipairs(Scoped(scope)) do
        local hist = Data.QuestHistory(key)
        for id, q in pairs(hist) do
            if q.st == "C" and not q.tc then t.before = t.before + 1
            elseif q.ta or q.tc or q.tx then
                t.taken = t.taken + 1
                if q.st == "C" then t.done = t.done + 1 elseif q.st == "X" then t.dropped = t.dropped + 1 end
                if q.tc then
                    q.id, q.c = id, key
                    list[#list + 1] = q
                end
            end
        end
        -- the game's own list
        for id in pairs(Data.CompletedQuests(key) or EMPTY) do
            local q = hist[id]
            if not q or (q.st ~= "C") then t.before = t.before + 1 end
        end
    end
    table.sort(list, function(a, b) if a.tc ~= b.tc then return a.tc > b.tc end return a.id > b.id end)
    return t, list
end
-- the items a quest gave (60 days): { { s = item ID, n, q, a }, ... }
function Stats.QuestRewards(q)
    local out = {}
    if not (q.tc and q.n) then return out end
    for _, day in ipairs({ Ledger.Today(q.tc), Ledger.Today(q.tc + 60) }) do
        if day ~= out.day then
            for _, e in ipairs(Ledger.DayEvents(day, { "\tloot\tquest\t" })) do
                if e.c == q.c and e.r == q.n and (e.a or 0) > 0 and math.abs(e.t - q.tc) <= 60 then out[#out + 1] = e end
            end
        end
        out.day = day
    end
    return out
end

---------------------------------------------------------------------------
-- Leveling
---------------------------------------------------------------------------
local function ProfSum(pr)
    local total, list = 0, {}
    for name, x in pairs(T(pr)) do
        local n = N(x.e) - N(x.s)
        if n > 0 then total = total + n list[#list + 1] = { name, x.s, x.e } end
    end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    return total, list
end
Stats.ProfSum = ProfSum
-- a level's record as one: { t, q, k, d, i, z = zone most of it was spent in, start, done, partial, pr }
local function Level(r, below)
    local s, b = r.stats, r.base
    local out = { start = r.start, done = r.done, i = N(r.i), z = nil }
    if s then   -- Statistics' record, and what came after it
        b = b or r
        out.start, out.done, out.partial = s.start or r.start, r.done or s.done, s.partial
        for _, k in ipairs({ "t", "q", "k", "d" }) do out[k] = N(s[k]) + math.max(0, N(r[k]) - N(b[k])) end
    else
        for _, k in ipairs({ "t", "q", "k", "d" }) do out[k] = N(r[k]) end
        if r.imported then out.partial = r.partial
        elseif not r.from then out.partial = not (below and below.done and r.start and math.abs(r.start - below.done) < 600) end
    end
    local sum, best = {}, nil
    for _, z in ipairs({ T(r.z), T(s and s.z) }) do
        for zk, sec in pairs(z) do
            local _, name = ZoneValue(tostring(zk))
            sum[name] = (sum[name] or 0) + N(sec)
        end
    end
    for name, sec in pairs(sum) do if not best or sec > sum[best] or (sec == sum[best] and name < best) then best = name end end
    out.z = best
    return out
end
-- { [level] = record } of a character; est: its end is the next level's start
local function Levels(key)
    local raw, out, top = T(Ledger.Levels(key)), {}, 0
    for L in pairs(raw) do if type(L) == "number" and L <= MAX_LEVEL and L > top then top = L end end
    for L = 1, top do if raw[L] then out[L] = Level(raw[L], raw[L - 1]) end end
    local nextStart
    for L = top, 1, -1 do
        local r = out[L]
        if r then
            if not r.done and L < top then r.done, r.est = nextStart or r.start, true end
            nextStart = r.start or nextStart
            local rec = raw[L]
            r.pr = rec.stats and rec.stats.pr or rec.pr
        end
    end
    -- skill-ups per level: the history has them all
    local by = {}
    for _, h in ipairs(Data.ProfessionHistory(key)) do
        if h.lv and h.p then
            by[h.lv] = by[h.lv] or {}
            local p = by[h.lv][h.p]
            by[h.lv][h.p] = { s = p and math.min(p.s, N(h.s)) or N(h.s), e = p and math.max(p.e, N(h.e)) or N(h.e) }
        end
    end
    for L, r in pairs(out) do r.pr = by[L] or r.pr end
    return out, top
end
Stats.Levels = Levels
-- rows, highest level first: { L, t, done, est, q, k, d, i, z, pf = skill-ups, pr = { { name, from, to }, ... },
-- partial, current } or { L, missing = true }
function Stats.LevelRows(key)
    local lv, top = Levels(key)
    if ns.IsSelf(key) then top = math.max(top, math.min(N(Data.LevelOf(key)), MAX_LEVEL)) end
    local rows, first = {}, true
    for L = top, 1, -1 do
        local r = lv[L]
        if r then
            r.L, r.current = L, first and not r.done
            r.pf, r.pr = ProfSum(r.pr)
            rows[#rows + 1] = r
            first = false
        else rows[#rows + 1] = { L = L, missing = true } end
    end
    return rows
end
-- averages per level over this account's characters: { { L, n = characters, t (nil: nobody finished it), q, k, d, i, pf, z }, ... }
function Stats.LevelAverages()
    local chars, rows = {}, {}
    for _, key in ipairs(Stats.Chars()) do chars[#chars + 1] = (Levels(key)) end
    for L = MAX_LEVEL, 1, -1 do
        local done, any = {}, {}
        for _, lv in ipairs(chars) do
            local r = lv[L]
            if r then
                any[#any + 1] = r
                if r.done and not r.partial then done[#done + 1] = r end
            end
        end
        local use = #done > 0 and done or any
        if #use > 0 then
            local o, zones = { L = L, n = #use, t = 0, q = 0, k = 0, d = 0, i = 0, pf = 0 }, {}
            for _, r in ipairs(use) do
                for _, k in ipairs({ "t", "q", "k", "d", "i" }) do o[k] = o[k] + r[k] / #use end
                o.pf = o.pf + ProfSum(r.pr) / #use
                if r.z then zones[r.z] = (zones[r.z] or 0) + 1 end
            end
            if #done == 0 then o.t = nil end
            for z, n in pairs(zones) do if not o.z or n > zones[o.z] or (n == zones[o.z] and z < o.z) then o.z = z end end
            rows[#rows + 1] = o
        end
    end
    return rows
end

---------------------------------------------------------------------------
-- Professions
---------------------------------------------------------------------------
-- the five of a character: { { kind, name, rank or nil (not learned), highest possible }, ... }
function Stats.Professions(key)
    local cur, prim, out = Data.Professions(key), {}, {}
    for name, p in pairs(cur) do if p.k == "P" then prim[#prim + 1] = name end end
    table.sort(prim)
    for i = 1, 2 do local p = cur[prim[i] or ""] out[i] = { "Primary " .. i, prim[i], p and p.r, p and p.m } end
    for _, name in ipairs(Data.SECONDARY) do local p = cur[name] out[#out + 1] = { "Secondary", name, p and p.r, p and p.m } end
    return out
end
-- skill-ups by the hour, newest first: { { c = character, h, lv, p, s, e, n, g1, g2 }, ... }
function Stats.SkillUps(scope, prof)
    local out = {}
    for _, key in ipairs(Scoped(scope)) do
        for _, h in ipairs(Data.ProfessionHistory(key)) do
            if prof == "ALL" or prof == h.p then
                out[#out + 1] = { c = key, h = N(h.h), lv = h.lv, p = h.p or "?", s = N(h.s), e = N(h.e), n = N(h.n), g1 = h.g1, g2 = h.g2 }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.h ~= b.h then return a.h > b.h end
        if a.c ~= b.c then return a.c < b.c end
        return a.p < b.p
    end)
    return out
end
function Stats.ProfessionChoices(scope)
    local seen, out = {}, {}
    local function Add(name) if name and not seen[name] then seen[name] = true out[#out + 1] = { value = name, text = name } end end
    for _, key in ipairs(Scoped(scope)) do
        for name in pairs(Data.Professions(key)) do Add(name) end
        for _, h in ipairs(Data.ProfessionHistory(key)) do Add(h.p) end
    end
    table.sort(out, function(a, b) return a.text < b.text end)
    table.insert(out, 1, { value = "ALL", text = "All professions" })
    return out
end
