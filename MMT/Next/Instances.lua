-- MMT next: the team's instances (the Dashboard's instance panel), from the ledger.
--
-- Every client records its own character's instance runs (Ledger.lua). Here they are
-- summed up - time inside, XP, gold, kills, items, per NPC and per item - and put
-- together: runs of the same instance by different characters at the same time are one
-- instance of the team.
--
-- The other accounts send the sums of their latest runs on request; they are kept
-- (teamRuns, teamRunsAt), so an account that is offline still counts:
--   LRQ:<packed { [account] = end of the last finished run known from it }>
--   LRD:<packed { acc, runs = { run, ... } }>
-- run = { c = character, map, n = name, s = start, e = end (nil: still inside),
--   sec = time inside, p = its profile, x = XP, g = gold (without gold moved between own
--   characters), k = kills, i = items looted,
--   im = 1: imported from the old Statistics (no kills per NPC; il = 1: with its items),
--   npc = { { name, kills, XP, gold, items, corpses with coins, { { item ID, times, count }, ... } }, ... },
--   loot = { { item ID, name, quality, count, vendor price, auction price, source }, ... } }
-- Item prices: Auctionator's when it was looted; the looter's account has none: this
-- client's when the run arrives; none at all: the vendor price.

local _, ns = ...
local Ledger = ns.Ledger

local KEEP_RUNS, KEEP_DAYS = 30, 60   -- runs kept per other account
local SEND_RUNS = 6
local MAX_NPC, MAX_LOOT = 40, 40
local LOOTED = { corpse = true, chest = true, gathered = true, container = true, loot = true }

---------------------------------------------------------------------------
-- This account's runs
---------------------------------------------------------------------------
local details = {}   -- [run id] = the sums, until an event of the run is added or changed
Ledger.Listen(function(e) if e.i then details[e.i] = nil end end)
ns.Listen("LEDGER_RUNS", function() details = {} end)   -- (a run was split or linked)
ns.Listen("LEDGER_IMPORTED", function() details = {} end)

-- the run and those that continue it (r.same)
local function Roots()
    local list, byId = {}, {}
    for _, r in ipairs(Ledger.Runs()) do
        if not r.same then
            local g = { r }
            byId[r.id] = g
            list[#list + 1] = g
        end
    end
    for _, r in ipairs(Ledger.Runs()) do
        if r.same and byId[r.same] then table.insert(byId[r.same], r) end
    end
    return list
end

local function Sums(r)
    if details[r.id] then return details[r.id] end
    local d = { x = 0, g = 0, k = 0, i = 0, npc = {}, loot = {} }
    local function Npc(name)
        name = name or "Unknown NPC"
        d.npc[name] = d.npc[name] or { 0, 0, 0, 0, 0, l = {} }
        return d.npc[name]
    end
    for _, e in ipairs(Ledger.RunEvents(r.id, r.s - 5, (r.e or time()) + 120)) do
        local a = e.a or 0
        if e.k == "xp" then
            d.x = d.x + a
            if e.st == "kill" then local n = Npc(e.n) n[2] = n[2] + a end
        elseif e.k == "money" then
            if not e.tm then d.g = d.g + a end
            if e.st == "corpse" and a > 0 and e.n then local n = Npc(e.n) n[3], n[5] = n[3] + a, n[5] + 1 end
        elseif e.k == "kill" then
            d.k = d.k + 1
            local n = Npc(e.n)
            n[1] = n[1] + 1
        elseif e.k == "loot" and a > 0 and LOOTED[e.st or ""] then
            d.i = d.i + a
            if e.st == "corpse" and e.r then
                local n = Npc(e.r)
                n[4] = n[4] + a
                if e.s then
                    local l = n.l[e.s] or { 0, 0 }
                    n.l[e.s] = l
                    l[1], l[2] = l[1] + 1, l[2] + a
                end
            end
            if e.s then
                local l = d.loot[e.s]
                if not l then l = { n = e.n, q = e.q, a = 0, v = e.v, r = e.r or e.st } d.loot[e.s] = l end
                l.a, l.n, l.q, l.v = l.a + a, l.n or e.n, l.q or e.q, l.v or e.v
                if e.ah and e.ah > (l.ah or 0) then l.ah, l.r = e.ah, e.r or l.r end
            end
        end
    end
    if r.im and r.sum then   -- (imported: Statistics' own totals)
        d.x, d.g, d.k = r.sum.xp or 0, r.sum.money or 0, r.sum.kills or 0
    end
    details[r.id] = d
    return d
end

-- a run as it is sent (with the runs that continue it)
local function Summary(group)
    local first, now = group[1], time()
    local out = { c = first.c, map = first.map, n = first.n, s = first.s, p = first.prof, sec = 0, x = 0, g = 0, k = 0, i = 0, npc = {}, loot = {} }
    local npc, loot = {}, {}
    local last = first
    for _, r in ipairs(group) do
        if r.s >= last.s then last = r end
        for _, seg in ipairs(r.seg or {}) do out.sec = out.sec + math.max(0, (seg[2] or r.e or now) - seg[1]) end
        local d = Sums(r)
        out.x, out.g, out.k, out.i = out.x + d.x, out.g + d.g, out.k + d.k, out.i + d.i
        for name, v in pairs(d.npc) do
            local t = npc[name] or { name, 0, 0, 0, 0, 0, {}, by = {} }
            npc[name] = t
            for j = 1, 5 do t[j + 1] = t[j + 1] + v[j] end
            for id, l in pairs(v.l) do
                local x = t.by[id]
                if not x then x = { id, 0, 0 } t.by[id] = x table.insert(t[7], x) end
                x[2], x[3] = x[2] + l[1], x[3] + l[2]
            end
        end
        for id, l in pairs(d.loot) do
            local t = loot[id] or { id = id, a = 0 }
            loot[id] = t
            t.a, t.n, t.q, t.v = t.a + l.a, t.n or l.n, t.q or l.q, t.v or l.v
            t.r = t.r or l.r
            if l.ah and l.ah > (t.ah or 0) then t.ah, t.r = l.ah, l.r end
        end
    end
    out.e = last.e
    if first.im then out.im, out.il = 1, next(loot) and 1 or nil end
    for _, t in pairs(npc) do t.by = nil out.npc[#out.npc + 1] = t end
    table.sort(out.npc, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    for j = #out.npc, MAX_NPC + 1, -1 do out.npc[j] = nil end
    local list = {}
    for _, t in pairs(loot) do
        t.ah = t.ah or Ledger.AuctionPrice(t.id)
        list[#list + 1] = t
    end
    -- the most valuable ones; without an auction price better items first (the other
    -- client may know their price)
    table.sort(list, function(a, b)
        local x, y = a.ah or (a.v or 0) + ((a.q or 0) >= 2 and 1e6 or 0), b.ah or (b.v or 0) + ((b.q or 0) >= 2 and 1e6 or 0)
        if x ~= y then return x > y end
        return a.id < b.id
    end)
    for j = 1, math.min(#list, MAX_LOOT) do
        local t = list[j]
        out.loot[j] = { t.id, t.n or "", t.q or 1, t.a, t.v or 0, t.ah or 0, t.r or "" }
    end
    return out
end

---------------------------------------------------------------------------
-- The other accounts
---------------------------------------------------------------------------
local askedAt
function Ledger.AskRuns(now)   -- now: asked for by a click
    if askedAt and GetTime() - askedAt < (now and 5 or 60) then return end
    askedAt = GetTime()
    local known = {}
    for acc, runs in pairs(Ledger.DB().teamRuns or {}) do
        for _, r in pairs(runs) do if r.e and r.e > (known[acc] or 0) then known[acc] = r.e end end
    end
    known.h = Ledger.HistoryKnown("runs")
    ns.SendLong("LRQ:" .. ns.Pack(ns.Serialize(known)), nil, "BULK")
end
function Ledger.RunsAt() return Ledger.DB().teamRunsAt or {} end
ns.On("PLAYER_LOGIN", function()
    C_Timer.After(40, function() Ledger.AskRuns() end)
    if C_Timer.NewTicker then
        C_Timer.NewTicker(600, function()
            local fight = ns.Safe(UnitAffectingCombat, "player")
            if ns.IsSecret(fight) or not fight then Ledger.AskRuns() end
        end)
    end
end)

local function Num(v) return tonumber(v) or 0 end
local function Clean(r)
    if type(r) ~= "table" or type(r.c) ~= "string" or not tonumber(r.s) then return nil end
    local out = { c = r.c, map = tonumber(r.map), n = type(r.n) == "string" and r.n or nil, s = tonumber(r.s), e = tonumber(r.e),
        p = type(r.p) == "string" and r.p or nil, sec = Num(r.sec), x = Num(r.x), g = Num(r.g), k = Num(r.k), i = Num(r.i), npc = {}, loot = {}, at = time(),
        im = tonumber(r.im), il = tonumber(r.il) }
    for _, t in ipairs(type(r.npc) == "table" and r.npc or {}) do
        if type(t) == "table" and type(t[1]) == "string" then
            local l = {}
            for _, x in ipairs(type(t[7]) == "table" and t[7] or {}) do
                if type(x) == "table" and tonumber(x[1]) then l[#l + 1] = { tonumber(x[1]), Num(x[2]), Num(x[3]) } end
            end
            out.npc[#out.npc + 1] = { t[1], Num(t[2]), Num(t[3]), Num(t[4]), Num(t[5]), Num(t[6]), l }
        end
    end
    for _, t in ipairs(type(r.loot) == "table" and r.loot or {}) do
        if type(t) == "table" and tonumber(t[1]) then
            local ah = Num(t[6])
            if ah == 0 then ah = Ledger.AuctionPrice(tonumber(t[1])) or 0 end
            out.loot[#out.loot + 1] = { tonumber(t[1]), tostring(t[2] or ""), Num(t[3]), Num(t[4]), Num(t[5]), ah, tostring(t[7] or "") }
        end
    end
    return out
end

ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" then return end
    local kind, body = text:match("^(LR[QD]):(.*)$")
    if not kind then return end
    local plain = ns.Unpack(body)
    local t = plain and ns.Deserialize(plain)
    if type(t) ~= "table" then return end
    local db = Ledger.DB()
    if kind == "LRQ" then
        -- the runs finished since the last one it has, and the one going on
        local from, groups, list = tonumber(t[db.acc]) or 0, Roots(), {}
        local all = Ledger.HistoryAsked(t)
        if all then from = 0 end
        for j = #groups, 1, -1 do
            local open, last = false, 0
            for _, r in ipairs(groups[j]) do
                if not r.e then open = true elseif r.e > last then last = r.e end
            end
            if (open or last > from) and #list < (all and KEEP_RUNS or SEND_RUNS) then list[#list + 1] = Summary(groups[j]) end
        end
        for i = 1, math.max(1, #list), SEND_RUNS do   -- (a few per message)
            local part = {}
            for j = i, math.min(#list, i + SEND_RUNS - 1) do part[#part + 1] = list[j] end
            ns.SendLong("LRD:" .. ns.Pack(ns.Serialize({ acc = db.acc, hv = db.hv, runs = part })), ns.WhisperTarget(key), "BULK")
        end
        return
    end
    if type(t.acc) ~= "string" or t.acc == db.acc then return end
    db.teamRuns, db.teamRunsAt = db.teamRuns or {}, db.teamRunsAt or {}
    local own = db.teamRuns[t.acc] or {}
    for _, raw in ipairs(type(t.runs) == "table" and t.runs or {}) do
        local r = Clean(raw)
        if r then
            -- replaces what was known of it, also runs that turned out to be a part of it
            for j = #own, 1, -1 do
                local o = own[j]
                if o.c == r.c and o.map == r.map and o.s >= r.s and o.s <= (r.e or r.at) then table.remove(own, j) end
            end
            own[#own + 1] = r
        end
    end
    table.sort(own, function(a, b) return a.s > b.s end)
    local cut = time() - KEEP_DAYS * 86400
    for j = #own, 1, -1 do if j > KEEP_RUNS or own[j].s < cut then table.remove(own, j) end end
    db.teamRuns[t.acc] = own
    db.teamRunsAt[t.acc] = time()
    Ledger.HistoryGot("runs", t)
    ns.Fire("DASHBOARD_CHANGED")
end)

---------------------------------------------------------------------------
-- The team's instances, newest first: at most `count` that began in [from, before),
-- with a run of a character that match(key, account) accepts (only those count):
-- { { n, map, s, e (nil: going on), sec, x, g, k, i, runs = { run, ... } (acc = its account) }, ... }
---------------------------------------------------------------------------
function Ledger.Instances(match, from, before, count)
    local all, db = {}, Ledger.DB()
    -- (own runs are only summed up when they are shown)
    for _, g in ipairs(Roots()) do
        local r, last = g[1], g[1]
        for _, x in ipairs(g) do if x.s > last.s then last = x end end
        all[#all + 1] = { c = r.c, map = r.map, n = r.n, s = r.s, e = last.e, till = last.e or time(), acc = db.acc, group = g }
    end
    for acc, runs in pairs(db.teamRuns or {}) do
        if acc ~= db.acc then
            for _, r in ipairs(runs) do
                all[#all + 1] = { c = r.c, map = r.map, n = r.n, s = r.s, e = r.e, till = r.e or r.at or r.s, acc = acc, run = r }
            end
        end
    end
    table.sort(all, function(a, b) if a.s ~= b.s then return a.s < b.s end return a.c < b.c end)
    -- the same instance while another run of it was going on: together
    local groups, lastOf = {}, {}
    for _, r in ipairs(all) do
        local g = lastOf[r.map or 0]
        if g and r.s < g.till then
            g.till = math.max(g.till, r.till)
        else
            g = { n = r.n, map = r.map, s = r.s, till = r.till, all = {} }
            lastOf[r.map or 0] = g
            groups[#groups + 1] = g
        end
        g.all[#g.all + 1] = r
        g.n = g.n or r.n
    end
    local out = {}
    for j = #groups, 1, -1 do
        local g = groups[j]
        if #out >= count then break end
        if g.s >= from and (not before or g.s < before) then
            local runs, open = {}, false
            for _, r in ipairs(g.all) do
                if match(r.c, r.acc) then
                    local run = r.run or Summary(r.group)
                    run.acc = r.acc
                    runs[#runs + 1] = run
                    if not r.e and (r.group or time() - (r.till or 0) < 900) then open = true end
                end
            end
            if #runs > 0 then
                local t = { n = g.n, map = g.map, s = g.s, e = not open and g.till or nil, sec = 0, x = 0, g = 0, k = 0, i = 0, runs = runs }
                -- a character's own runs in it add up; the team's time and kills are those of
                -- the one with the most (each client counts the same kills)
                local byChar = {}
                for _, r in ipairs(runs) do
                    local c = byChar[r.c] or { 0, 0 }
                    byChar[r.c] = c
                    c[1], c[2] = c[1] + r.sec, c[2] + r.k
                    t.x, t.g, t.i = t.x + r.x, t.g + r.g, t.i + r.i
                end
                for _, c in pairs(byChar) do t.sec, t.k = math.max(t.sec, c[1]), math.max(t.k, c[2]) end
                out[#out + 1] = t
            end
        end
    end
    return out
end

-- of those instances: every NPC { n, k, x, g, i } (most kills first) and every item
-- { id, n, q, a = count, each = price, auction = from Auctionator, r = { source, ... },
--   npcs = { those that are NPCs, the one it dropped from most often first } }
-- (most valuable first)
function Ledger.InstanceDetails(list)
    local npc, items = {}, {}
    local drops = {}   -- [item ID] = { [npc] = times }
    for _, inst in ipairs(list) do
        local kills = {}   -- [npc] = { [character] = kills }
        for _, r in ipairs(inst.runs) do
            for _, v in ipairs(r.npc) do
                local t = npc[v[1]] or { n = v[1], k = 0, x = 0, g = 0, i = 0 }
                npc[v[1]] = t
                t.x, t.g, t.i = t.x + v[3], t.g + v[4], t.i + v[5]
                for _, x in ipairs(v[7] or {}) do
                    drops[x[1]] = drops[x[1]] or {}
                    drops[x[1]][v[1]] = (drops[x[1]][v[1]] or 0) + x[2]
                end
                kills[v[1]] = kills[v[1]] or {}
                kills[v[1]][r.c] = (kills[v[1]][r.c] or 0) + v[2]
            end
            for _, v in ipairs(r.loot) do
                local t = items[v[1]] or { id = v[1], n = v[2] ~= "" and v[2] or nil, q = v[3], a = 0, v = 0, ah = 0, r = {}, seen = {} }
                items[v[1]] = t
                t.a, t.v, t.ah = t.a + v[4], math.max(t.v, v[5]), math.max(t.ah, v[6])
                if v[7] ~= "" and not t.seen[v[7]] then t.seen[v[7]] = true t.r[#t.r + 1] = v[7] end
            end
        end
        for name, by in pairs(kills) do
            local most = 0
            for _, k in pairs(by) do most = math.max(most, k) end
            npc[name].k = npc[name].k + most
        end
    end
    local npcs, list2 = {}, {}
    for _, t in pairs(npc) do if t.k > 0 then npcs[#npcs + 1] = t end end
    table.sort(npcs, function(a, b) if a.k ~= b.k then return a.k > b.k end if a.x ~= b.x then return a.x > b.x end return a.n < b.n end)
    for _, t in pairs(items) do
        t.auction = t.ah > 0
        t.each = t.auction and t.ah or t.v
        t.npcs = {}
        local by = drops[t.id] or {}
        for name in pairs(by) do t.npcs[#t.npcs + 1] = name end
        table.sort(t.npcs, function(a, b) if by[a] ~= by[b] then return by[a] > by[b] end return a < b end)
        -- the sources: the NPCs, then what else it came from (a chest, ...)
        local all = {}
        for i, name in ipairs(t.npcs) do all[i] = name end
        for _, name in ipairs(t.r) do if not by[name] then all[#all + 1] = name end end
        t.r = all
        list2[#list2 + 1] = t
    end
    table.sort(list2, function(a, b) if a.each ~= b.each then return a.each > b.each end return a.id < b.id end)
    return npcs, list2
end

-- every NPC of the last recorded instances, all characters (what one character got alone
-- says nothing about the drops): [name] = { kills, seen = instances with it, money = {
-- times, a }, items = { [id] = { id, n, q, v = vendor price or nil, times, a = count } },
-- zones = { instance name, ... } the latest first }
local LOOT_INSTANCES = 30
local function AllDrops()
    local npcs = {}
    for _, inst in ipairs(Ledger.Instances(function() return true end, 0, nil, LOOT_INSTANCES)) do
        local k, m = {}, {}   -- [npc] = { [character] = kills / corpses with coins }
        for _, r in ipairs(inst.runs) do if not r.im then   -- (imported: kills per NPC unknown)
            local info = {}
            for _, l in ipairs(r.loot) do info[l[1]] = l end
            for _, v in ipairs(r.npc) do
                local name = v[1]
                local npc = npcs[name]
                if not npc then npc = { kills = 0, seen = 0, money = { times = 0, a = 0 }, items = {}, zones = {} } npcs[name] = npc end
                k[name], m[name] = k[name] or {}, m[name] or {}
                k[name][r.c], m[name][r.c] = (k[name][r.c] or 0) + v[2], (m[name][r.c] or 0) + (v[6] or 0)
                npc.money.a = npc.money.a + v[4]
                for _, x in ipairs(v[7] or {}) do
                    local t = npc.items[x[1]] or { id = x[1], times = 0, a = 0 }
                    npc.items[x[1]] = t
                    t.times, t.a = t.times + x[2], t.a + x[3]
                    local l = info[x[1]]
                    if l then t.n, t.q, t.v = t.n or (l[2] ~= "" and l[2] or nil), t.q or l[3], t.v or l[5] end
                end
            end
        end end
        for name, by in pairs(k) do
            local npc, most, coins = npcs[name], 0, 0
            -- every client counts the same kills, and gets its share of the same coins
            for _, n in pairs(by) do most = math.max(most, n) end
            for _, n in pairs(m[name]) do coins = math.max(coins, n) end
            npc.kills, npc.money.times, npc.seen = npc.kills + most, npc.money.times + coins, npc.seen + 1
            local zone, known = inst.n or "?", false
            for _, z in ipairs(npc.zones) do if z == zone then known = true end end
            if not known then npc.zones[#npc.zones + 1] = zone end
        end
    end
    return npcs
end

local function ByTimes(a, b)
    if a.times ~= b.times then return a.times > b.times end
    return tostring(a.id or a.n) < tostring(b.id or b.n)
end
-- the loot table of an NPC: kills, number of instances with it, { money = { times, a }, item, ... }
function Ledger.NpcLoot(name)
    local npc = AllDrops()[name]
    local out = { money = npc and npc.money or { times = 0, a = 0 } }
    for _, t in pairs(npc and npc.items or {}) do out[#out + 1] = t end
    table.sort(out, ByTimes)
    return npc and npc.kills or 0, npc and npc.seen or 0, out
end
-- the instances it was killed in, the latest first: { { n = name, inst = true }, ... }
function Ledger.NpcZones(name)
    local npc, out = AllDrops()[name], {}
    for i, z in ipairs(npc and npc.zones or {}) do out[i] = { n = z, inst = true } end
    return out
end
-- the NPCs an item dropped from: their kills together, { { n, kills, times, a, zones }, ... }
function Ledger.ItemDrops(id)
    local kills, out = 0, {}
    for name, npc in pairs(AllDrops()) do
        local t = npc.items[id]
        if t then
            kills = kills + npc.kills
            out[#out + 1] = { n = name, kills = npc.kills, times = t.times, a = t.a, zones = npc.zones }
        end
    end
    table.sort(out, ByTimes)
    return kills, out
end

-- the instances compared, over every finished run on record (visits without a kill or
-- under 2 minutes don't count): { { n, runs, sec, g = gold, loot = worth of the items,
-- best = { id, n, q, each, auction } or nil,
-- xp = { runs, sec, x, k } (only runs that gave XP), level = average NPC level or nil,
-- mine = average XP per run of the character logged in or nil }, ... }
function Ledger.InstanceStats(match)
    local by, out, me = {}, {}, ns.PlayerFull()
    for _, inst in ipairs(Ledger.Instances(match, 0, nil, 1000)) do
        if inst.e and inst.k > 0 and inst.sec >= 120 then
            local key = inst.map or inst.n or "?"
            local t = by[key]
            if not t then
                t = { n = inst.n or "?", runs = 0, sec = 0, g = 0, loot = 0, xp = { runs = 0, sec = 0, x = 0, k = 0 }, lv = { 0, 0 }, own = { 0, 0 } }
                by[key] = t
                out[#out + 1] = t
            end
            -- (an imported visit whose items weren't recorded says nothing about the gold per hour)
            local items = false
            for _, r in ipairs(inst.runs) do if not r.im or r.il then items = true end end
            if items then t.runs, t.sec, t.g = t.runs + 1, t.sec + inst.sec, t.g + inst.g end
            if inst.x > 0 then
                local x = t.xp
                x.runs, x.sec, x.x, x.k = x.runs + 1, x.sec + inst.sec, x.x + inst.x, x.k + inst.k
            end
            local mine = 0
            for _, r in ipairs(inst.runs) do
                if r.c == me then mine = mine + r.x end
                for _, v in ipairs(r.npc) do
                    local l = v[2] > 0 and ns.NpcLevel and ns.NpcLevel(v[1])
                    if l then t.lv[1], t.lv[2] = t.lv[1] + l * v[2], t.lv[2] + v[2] end
                end
                for _, v in ipairs(r.loot) do
                    local each = v[6] > 0 and v[6] or v[5]
                    t.loot = t.loot + each * v[4]
                    if each > 0 and (not t.best or each > t.best.each) then
                        t.best = { id = v[1], n = v[2] ~= "" and v[2] or nil, q = v[3], each = each, auction = v[6] > 0 }
                    end
                end
            end
            if mine > 0 then t.own[1], t.own[2] = t.own[1] + mine, t.own[2] + 1 end
        end
    end
    for _, t in ipairs(out) do
        t.level = t.lv[2] > 0 and t.lv[1] / t.lv[2] or nil
        t.mine = t.own[2] > 0 and t.own[1] / t.own[2] or nil
    end
    return out
end
