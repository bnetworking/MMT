-- MMT next: brings what the old Statistics and Quest Tracker recorded into the ledger,
-- once per account, in the background.
--
-- It reads their saved data directly (MMTDB.moduleData), so it works with the modules
-- switched off or not installed any more, and whatever version they were: everything is
-- optional, a part that can't be read is skipped and tried again at the next logins (3
-- times). What is done is kept in MMTLedgerDB.import:
--   done[step] = time, cut[character] = when the ledger itself began for it (older data only
--   is imported, so nothing counts twice), tries[step]
-- A new step gets a new name in STEPS: accounts that skipped versions run all they miss.
--
-- Old data stays where it is. What becomes what:
--   at login (small, the Dashboard needs it): characters, accounts, names, gold per day,
--     craft cooldowns and their history, quest logs, NPC names and kinds, kills per NPC
--   in the background, one character at a time:
--     instance visits -> runs (im = 1)
--     MMT Live Statistics (30 days) -> events: items, coins, XP, reputation, auctions
--     quests -> turn-ins with XP, money and rewards (60 days), and qhist (all of them)
--     gold per day and kind -> what those events don't explain: one money event per day and
--       kind ("day total")
--     profession skill-ups -> events and prof; levels -> levels; totals -> life.before
--   last: the totals kept for good, from what the ledger itself had recorded before it kept
--     them (Core 1.4.105)
-- Imported events carry im = 1.

local _, ns = ...
local Ledger, Data = ns.Ledger, ns.Data

local EVENT_DAYS, RUN_DAYS, MAX_TRIES = 60, 180, 3
local BUDGET = 4   -- ms of work per step (16 ms = one frame)
local function Today(t) return date("%Y-%m-%d", t or time()) end
local function T(v) return type(v) == "table" and v or {} end
local function N(v) return tonumber(v) or 0 end
local function Copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = Copy(v) end
    return o
end
local function State()
    local d = Ledger.DB()
    d.import = d.import or {}
    for _, k in ipairs({ "done", "cut", "tries" }) do d.import[k] = d.import[k] or {} end
    return d.import
end
local function Stats() return Ledger.StatsStore("Statistics") end
local function Tracker() return Ledger.StatsStore("QuestTracker") end

-- this account's characters. Records of another account (copied saved variables) carry its
-- id, or none when the others have one.
local function OwnChars()
    local S, out, any = Stats(), {}, false
    for _, c in pairs(T(S.chars)) do if type(c) == "table" and c.acc then any = true end end
    for key, c in pairs(T(S.chars)) do
        if type(key) == "string" and type(c) == "table" and (c.acc == S.accountId or (not any and not c.acc)) then out[key] = c end
    end
    return out
end

---------------------------------------------------------------------------
-- At login
---------------------------------------------------------------------------
local function Sum(t) local n = 0 for _, v in pairs(T(t)) do n = n + N(v) end return n end
local function Fill(into, from) for k, v in pairs(T(from)) do if into[k] == nil then into[k] = Copy(v) end end end

local function ImportRoster()
    local S, r, d = Stats(), Data.Roster(), Ledger.DB()
    for key, c in pairs(OwnChars()) do
        local o = Data.Char(key)
        o.class, o.g, o.r, o.seen, o.ccKnown = o.class or c.class, o.g or tonumber(c.gold), o.r or tonumber(c.reals), o.seen or tonumber(c.seen), o.ccKnown or Copy(c.ccKnown)
        Fill(o.days, c.days)
        for day, f in pairs(T(c.flow)) do
            if type(f) == "table" and not o.flow[day] then o.flow[day] = { e = Sum(f.e), s = Sum(f.s) } end
        end
    end
    for id, a in pairs(T(S.accounts)) do
        if type(a) == "table" and id ~= d.acc and not r.accounts[id] then
            local o = {}
            for _, k in ipairs({ "id", "owner", "at", "chars", "days", "guilds", "nm", "nmc" }) do o[k] = Copy(a[k]) end
            o.id = id
            o.flow = type(a.flow) == "table" and { days = Copy(T(a.flow.days)) } or nil
            for _, c in pairs(T(o.chars)) do c.lv = nil end   -- (level lists of old versions)
            r.accounts[id] = o
        end
    end
    r.custom, r.name = r.custom or S.accountNameCustom, r.name or S.accountName
    Fill(r.members, S.memberAccount)
    Fill(r.deleted, S.deletedChars)
    Fill(r.guilds, S.guilds)
    Fill(r.levels, Tracker().memberLevels)
    Data.TakeCooldowns(S.craftcd)
    Data.TakeHistory(S.craftHist)
    -- the instances of the last hours, for the hourly limit
    d.entries = d.entries or {}
    for key, c in pairs(OwnChars()) do
        local function Entry(t, n, map) if N(t) > time() - 3600 then d.entries[#d.entries + 1] = { t = t, c = key, n = n, map = map } end end
        for _, x in ipairs(T(c.runs)) do if type(x) == "table" then Entry(x.enter, x.n, x.map) end end
        for _, t in ipairs(T(c.removedRuns)) do Entry(t) end
    end
    table.sort(d.entries, function(a, b) return a.t < b.t end)
end
local function ImportNpcs()
    local S, d = Stats(), Ledger.DB()
    for _, k in ipairs({ "npcs", "npcIds", "xpNeed" }) do d[k] = d[k] or {} Fill(d[k], S[k]) end
    d.life = d.life or {}
    -- kills per NPC as they stand (both counted the same ones until now)
    for key, c in pairs(OwnChars()) do
        local l = d.life[key] or { sec = 0, rested = 0, n = {} }
        d.life[key] = l
        l.npc, l.npcd, l.kd, l.dd = l.npc or Copy(T(c.kills)), l.npcd or Copy(T(c.deaths)), l.kd or Copy(T(c.killDetail)), l.dd or Copy(T(c.deathDetail))
    end
end
local function ImportQuestLogs()
    local Q, d = Tracker(), Ledger.DB()
    for mine, theirs in pairs({ qlog = "quests", qdone = "questsDone", qfull = "questsFull" }) do
        d[mine] = d[mine] or {}
        Fill(d[mine], Q[theirs])
    end
end

---------------------------------------------------------------------------
-- In the background: one character
---------------------------------------------------------------------------
local startedAt = 0
local function Breathe()
    if debugprofilestop and debugprofilestop() - startedAt > BUDGET then coroutine.yield() end
end
-- over a table the modules may add to while this waits (the keys as they are now)
local function Each(t)
    local keys, i = {}, 0
    for k in pairs(T(t)) do keys[#keys + 1] = k end
    return function()
        i = i + 1
        while keys[i] ~= nil and t[keys[i]] == nil do i = i + 1 end
        if keys[i] ~= nil then return keys[i], t[keys[i]] end
    end
end

-- Statistics' kinds of money -> the ledger's sources, and back
local EARN = { Looted = "loot", Quests = "quest", ["Vendor sales"] = "vendor", ["Auction house"] = "auction", Mail = "mail", Trade = "trade", ["Guild bank"] = "guildbank", Other = "other" }
local SPEND = { ["Vendor purchases"] = "vendor", Repairs = "repair", Flights = "flight", Training = "training", ["Auction house"] = "auction", Mail = "mail", Trade = "trade", ["Guild bank"] = "guildbank", Other = "other" }
local LOOTED = { corpse = true, gathered = true, chest = true, container = true }
local function Kind(st) return LOOTED[st or ""] and "loot" or st or "other" end
local LIVE = { C = "corpse", G = "gathered", Q = "quest", V = "vendor", T = "trade", M = "mail", A = "auction", O = "other" }
-- battlegrounds and arenas aren't instance runs
local PVP = { [30] = true, [489] = true, [529] = true, [566] = true, [607] = true, [559] = true, [562] = true, [572] = true }

-- visits per instance and the levels they began on, from before `cut`
function Ledger.OldVisits(c, cut)
    local by, levels = {}, {}
    for _, r in ipairs(T(c.runs)) do
        local at = type(r) == "table" and tonumber(r.enter)
        if at and at < cut and r.map and not PVP[r.map] then
            by[r.map] = by[r.map] or { n = 0 }
            by[r.map].n, by[r.map].last = by[r.map].n + 1, math.max(by[r.map].last or 0, at)
            if tonumber(r.lvIn) then levels[r.lvIn] = (levels[r.lvIn] or 0) + 1 end
        end
    end
    return by, levels
end
local function Runs(key, c, cut)
    local d, out = Ledger.DB(), {}
    local first = time() - RUN_DAYS * 86400
    local profile = ns.ProfilesOf and ns.ProfilesOf(key)[1] or nil
    for _, r in ipairs(T(c.runs)) do
        local enter = type(r) == "table" and tonumber(r.enter)
        if enter and enter < cut and enter > first and r.map and not PVP[r.map] then
            local sec = math.floor(N(r.t))
            local leave = tonumber(r.leave) or enter + sec
            if sec <= 0 then sec = math.max(0, leave - enter) end
            out[#out + 1] = { c = key, map = r.map, n = r.n, prof = profile, s = enter, e = math.max(leave, enter + sec), seg = { { enter, enter + sec } },
                lvS = r.lvIn, lvE = r.lvOut, reset = r.reset, im = 1,
                sum = { xp = N(r.xp), money = N(r.cp), kills = N(r.k), deaths = N(r.d), quests = N(r.q), loot = N(r.junk), sec = sec,
                    kx = tonumber(r.kx), junk = N(r.junk), pr = Copy(r.pr) } }
        end
    end
    table.sort(out, function(a, b) return a.s < b.s end)
    for _, r in ipairs(out) do d.runSeq = d.runSeq + 1 r.id = d.runSeq end
    return out
end

local function Events(key, c, cut, runs)
    local out, first = {}, math.max(0, time() - EVENT_DAYS * 86400)
    local function LevelAt(t)
        local best
        for L, r in pairs(T(c.levels)) do if type(r) == "table" and N(r.start) <= t and (not best or L > best) then best = L end end
        return best
    end
    local function Add(e)
        if not e.t or e.t >= cut or e.t < first then return end
        e.c = key
        e.lv = e.lv or LevelAt(e.t)
        for _, r in ipairs(runs) do
            if e.t >= r.s and e.t <= r.e and not e.d2 then e.i, e.z = r.id, "i:" .. r.map break end
        end
        out[#out + 1] = e
    end
    -- quests: Statistics' own record is the best one
    local turned = {}   -- [quest ID] = time
    for id, q in Each(c.quests) do
        if type(q) == "table" then
            local z = type(q.z) == "string" and q.z or nil
            if N(q.ta) > 0 then Add({ t = q.ta, k = "quest", st = "accept", s = id, n = q.n, a = 0 }) end
            if N(q.tx) > 0 then Add({ t = q.tx, k = "quest", st = "abandon", s = id, n = q.n, a = 0 }) end
            if N(q.tc) > 0 then
                turned[id] = q.tc
                Add({ t = q.tc, k = "quest", st = "turnin", s = id, n = q.n, a = 1, lv = q.cl, z = z })
                if N(q.xp) > 0 then Add({ t = q.tc, k = "xp", st = "quest", s = id, n = q.n, a = q.xp, lv = q.cl, z = z }) end
                if N(q.cp) > 0 then Add({ t = q.tc, k = "money", st = "quest", s = id, n = q.n, a = q.cp, lv = q.cl, z = z }) end
            end
        end
        Breathe()
    end
    -- MMT Live Statistics: { t, kind, source, source name, amount, character, link | faction, vendor
    -- price, quality, equippable, quest ID, worth, worth from, counted part, not counted, ... }
    local gotRewards = {}
    for _, b in Each(T(Stats().live).days) do
        for _, ev in ipairs(T(T(b).ev)) do
            if type(ev) == "table" and ev[6] == key and tonumber(ev[1]) and tonumber(ev[5]) then
                local kind, st, name = ev[2], LIVE[ev[3]] or "other", type(ev[4]) == "string" and ev[4] or nil
                local e = { t = ev[1], st = st, a = ev[5] }
                local id = tonumber(ev[11])
                local known = id and turned[id] and math.abs(turned[id] - ev[1]) <= 30
                if kind == "i" and type(ev[7]) == "string" then
                    e.k, e.s, e.n = "loot", tonumber(ev[7]:match("item:(%d+)")), ev[7]:match("%[(.-)%]")
                    e.v, e.q = tonumber(ev[8]), tonumber(ev[9])
                    if ev[13] == "A" or ev[13] == "a" then e.ah = tonumber(ev[12]) end
                    if st == "trade" or st == "mail" then e.d, e.p, e.tm = "received", name, ev[15] and 1 or nil
                    elseif st == "auction" then e.d = name == "Returned" and "returned" or "won"
                    else e.r = name end
                    if st == "quest" and name then gotRewards[name] = true end
                elseif kind == "m" then
                    e.k = "money"
                    if st == "trade" or st == "mail" then e.d, e.p, e.tm = "received", name, ev[15] and 1 or nil
                    elseif st == "auction" then
                        local what, item = tostring(name or ""):match("^(%a+): (.*)$")
                        e.d, e.r = what == "Sold" and "sold" or what == "Outbid" and "outbid" or "auction", item
                    elseif st == "vendor" then e.d, e.p = "sold", name
                    else e.n, e.s = name, id end
                    if known then e = nil end
                elseif kind == "x" then
                    e.k, e.st = "xp", st == "corpse" and "kill" or st == "quest" and "quest" or "explore"
                    e.n, e.s = name, id
                    if known then e = nil end
                elseif kind == "r" then
                    e.k, e.st, e.n, e.r = "rep", st == "corpse" and "kill" or st == "quest" and "quest" or "other", type(ev[7]) == "string" and ev[7] or name, name
                elseif kind == "q" then
                    e.k, e.st, e.n, e.s = "quest", "turnin", name, id
                    if known then e = nil end
                else e = nil end
                if e then Add(e) end
            end
            Breathe()
        end
    end
    -- reward items of older quests
    for id, q in pairs(T(c.quests)) do
        if type(q) == "table" and N(q.tc) > 0 and not (q.n and gotRewards[q.n]) then
            for _, it in ipairs(T(q.items)) do
                local v = it.id and C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(it.id)) or nil
                Add({ t = q.tc, k = "loot", st = "quest", s = it.id, n = it.n, a = it.c or 1, q = it.q, r = q.n, v = tonumber(v), lv = q.cl })
            end
        end
    end
    -- profession skill-ups
    for _, h in ipairs(T(T(c.prof).hist)) do
        if type(h) == "table" then Add({ t = tonumber(h.h), k = "prof", st = h.p, n = h.p, s = h.e, a = h.n or 1, lv = h.lv }) end
    end
    -- the gold of each day that none of it explains (nor the ledger, on the day it began)
    local have = {}   -- [day] = { e = { [source] = copper }, s = { ... } }
    local function Have(e)
        if e.k ~= "money" or not e.a or e.a == 0 then return end
        local day, side, st = Today(e.t), e.a > 0 and "e" or "s", Kind(e.st)
        have[day] = have[day] or { e = {}, s = {} }
        have[day][side][st] = (have[day][side][st] or 0) + math.abs(e.a)
    end
    for _, e in ipairs(out) do Have(e) end
    local cutDay = Today(cut)
    for _, e in ipairs(Ledger.DayEvents(cutDay, { "\tmoney\t" })) do if e.c == key and not e.im then Have(e) end end
    for day, f in Each(c.flow) do
        local y, m, dd = tostring(day):match("^(%d+)%-(%d+)%-(%d+)$")
        if y and day <= cutDay and type(f) == "table" then
            local noon = time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })
            for side, names in pairs({ e = EARN, s = SPEND }) do
                local known = have[day] and have[day][side] or {}
                local rest = Sum(f[side]) - Sum(known)   -- never more than the day's total
                for cat, amount in pairs(T(f[side])) do
                    local st = names[cat] or "other"
                    local n = math.min(rest, math.floor(N(amount) - N(known[st])))
                    if n > 0 then
                        rest = rest - n
                        Add({ t = math.min(noon, cut - 1), k = "money", st = st, a = side == "e" and n or -n, d = "day total", d2 = true })
                    end
                end
            end
        end
        Breathe()
    end
    return out
end

-- the totals from before the ledger: Statistics' own less what the ledger has counted since
local function Before(key, c, cut)
    local d = Ledger.DB()
    local l = d.life[key] or { n = {} }
    local b = { at = time(), since = tonumber(c.flowSince), kills = 0, deaths = 0, quests = 0, sec = 0, earned = {}, spent = {}, zones = {} }
    b.v = 2   -- (1: falls and quests per zone counted some twice: corrected by Totals)
    b.fall = math.max(0, N(c.gravity) - N(T(l.death).fall))
    b.visits = Ledger.OldVisits(c, cut)
    b.kills = math.max(0, N(c.killTotal) - N(l.n.kill))
    b.deaths = math.max(0, math.max(N(c.deathAll), N(c.deathTotal)) - N(l.n.death))
    for _, q in pairs(T(c.quests)) do if type(q) == "table" and q.st == "C" and N(q.tc) < cut then b.quests = b.quests + 1 end end
    for _, r in pairs(T(c.levels)) do if type(r) == "table" and r.start and (not b.since or r.start < b.since) then b.since = r.start end end
    local e, s, zones = {}, {}, {}
    for day, chars in Each(d.daily) do
        local r = chars[key]
        if r and day >= Today(cut) then
            if d.ev[day] then
                for _, x in ipairs(Ledger.DayEvents(day, { "\tmoney\t" })) do
                    if x.c == key and not x.im and x.a then
                        local t, st = x.a > 0 and e or s, Kind(x.st)
                        t[st] = N(t[st]) + math.abs(x.a)
                    end
                end
            else
                for st, a in pairs(T(r.money)) do local t = a > 0 and e or s t[Kind(st)] = N(t[Kind(st)]) + math.abs(a) end
            end
            for z, v in pairs(T(r.z)) do
                zones[z] = zones[z] or { sec = 0, kill = 0, death = 0, quest = 0, xp = 0 }
                for k in pairs(zones[z]) do zones[z][k] = zones[z][k] + N(v[k]) end
            end
        end
        Breathe()
    end
    for cat, n in pairs(T(T(c.flowTotal).e)) do local st = EARN[cat] or "other" b.earned[st] = N(b.earned[st]) + N(n) end
    for cat, n in pairs(T(T(c.flowTotal).s)) do local st = SPEND[cat] or "other" b.spent[st] = N(b.spent[st]) + N(n) end
    for st, n in pairs(b.earned) do b.earned[st] = math.max(0, n - N(e[st])) end
    for st, n in pairs(b.spent) do b.spent[st] = math.max(0, n - N(s[st])) end
    for z, v in pairs(T(c.zones)) do
        if type(v) == "table" then
            local o = zones[z] or {}
            if v.n and not d.zones[z] then d.zones[z] = v.n end
            local t = { sec = math.max(0, math.floor(N(v.t) - N(o.sec))), kill = math.max(0, N(v.k) - N(o.kill)),
                death = math.max(0, N(v.d) - N(o.death)), quest = math.max(0, N(v.q) - N(o.quest)), xp = math.max(0, N(v.xp) - N(o.xp)) }
            b.sec = b.sec + t.sec
            if t.sec > 0 or t.kill > 0 or t.xp > 0 then b.zones[z] = t end
        end
    end
    return b
end

-- time online and kills per day (Live Statistics' sessions)
local function Sessions(key, cut)
    local d, last = Ledger.DB(), Today(cut)
    for day, b in pairs(T(T(Stats().live).days)) do
        if type(day) == "string" and day < last then
            for _, x in ipairs(T(T(b).sess)) do
                if type(x) == "table" and x.c == key then
                    d.daily[day] = d.daily[day] or {}
                    local r = d.daily[day][key] or { n = {}, z = {}, sec = 0 }
                    d.daily[day][key] = r
                    r.sec = N(r.sec) + math.floor(N(x.dur))
                    if N(x.kills) > 0 then
                        r.kill = r.kill or {}
                        r.kill.elite = N(r.kill.elite) + N(x.elites)
                        r.kill.normal = N(r.kill.normal) + math.max(0, N(x.kills) - N(x.elites))
                        r.n.kill = N(r.n.kill) + N(x.kills)
                    end
                end
            end
        end
    end
end

local function ImportChar(key, c)
    local d, st = Ledger.DB(), State()
    local cut = st.cut[key] or time()
    for z, v in pairs(T(c.zones)) do if type(v) == "table" and v.n and not d.zones[z] then d.zones[z] = v.n end end
    for id, q in Each(c.quests) do
        if tonumber(id) and type(q) == "table" then Data.OldQuest(key, tonumber(id), q) end   -- (fills gaps only: harmless when repeated)
        Breathe()
    end
    local runs = Runs(key, c, cut)
    local events = Events(key, c, cut, runs)
    local before = Before(key, c, cut)
    -- from here on in one go: an interruption before this starts the character over
    return function()
        Ledger.Insert(events)
        if #runs > 0 then
            local all = {}
            for _, r in ipairs(runs) do all[#all + 1] = r end
            for _, r in ipairs(d.runs) do all[#all + 1] = r end
            table.sort(all, function(a, b) if a.s ~= b.s then return a.s < b.s end return a.id < b.id end)
            for i, r in ipairs(all) do d.runs[i] = r end
        end
        Sessions(key, cut)
        d.life[key] = d.life[key] or { sec = 0, rested = 0, n = {} }
        d.life[key].before = before
        if st.done.drops then   -- (this character came later: a failed try before)
            local old = { nl = {} }
            for _, e in ipairs(events) do if e.k == "loot" or e.k == "money" then Ledger.LifeAdd(old, e, e.a or 0) end end
            before.nl = old.nl
        end
        d.levels, d.levelsImported, d.prof = d.levels or {}, d.levelsImported or {}, d.prof or {}
        if not d.levelsImported[key] and type(c.levels) == "table" then
            local mine = d.levels[key] or {}
            d.levels[key] = mine
            for L, r in pairs(c.levels) do
                if type(r) == "table" then
                    if mine[L] then
                        -- begun here already: Statistics' record beside it, and what this one had
                        -- by then (both counted that)
                        local m = mine[L]
                        m.stats, m.base = Copy(r), { t = N(m.t), q = N(m.q), k = N(m.k), d = N(m.d) }
                    else mine[L] = Copy(r) mine[L].imported = true end
                end
            end
            local _, at = Ledger.OldVisits(c, cut)
            for L, n in pairs(at) do if mine[L] then mine[L].i = N(mine[L].i) + n end end
            d.levelsImported[key] = time()
        end
        local p = d.prof[key] or {}
        d.prof[key] = p
        local hist = Copy(T(T(c.prof).hist))
        local has = {}
        for _, h in ipairs(hist) do has[tostring(h.h) .. tostring(h.p)] = true end
        for _, h in ipairs(p.hist or {}) do if not has[tostring(h.h) .. tostring(h.p)] then hist[#hist + 1] = h end end
        p.hist, p.cur = hist, p.cur or Copy(T(c.prof).cur)
        return #events + #runs
    end
end

---------------------------------------------------------------------------
-- Running it
---------------------------------------------------------------------------
local LOGIN = { { "roster", ImportRoster }, { "npcs", ImportNpcs }, { "questlogs", ImportQuestLogs } }
local function Failed(st, name, err)
    st.tries[name] = N(st.tries[name]) + 1
    ns.Debug("ledger import: %s failed (%d): %s", name, st.tries[name], tostring(err))
end
local function Open(st, name) return not st.done[name] and N(st.tries[name]) < MAX_TRIES end

ns.On("PLAYER_LOGIN", function()
    local st, d = State(), Ledger.DB()
    -- when the ledger began per character: its first record, else now
    d.life = d.life or {}
    for key in pairs(OwnChars()) do
        if not st.cut[key] and not st.done["char:" .. key] then st.cut[key] = d.life[key] and d.life[key].since or time() end
    end
    for _, step in ipairs(LOGIN) do
        if Open(st, step[1]) then
            local ok, err = pcall(step[2])
            if ok then st.done[step[1]] = time() else Failed(st, step[1], err) end
        end
    end
end)

-- One coroutine per character (it catches its errors; no pcall around a yield: Lua 5.1).
-- Never in combat, a few milliseconds at a time.
local queue, job, inserted = nil, nil, 0
local Tick
local function Finish()
    queue, job = nil, nil
    local st = State()
    if not st.untold then return end
    st.untold = nil
    Ledger.DB().hv = time()   -- the team asks for the older days again
    ns.Debug("ledger import: %d older events and instance runs", inserted)
    ns.Fire("LEDGER_IMPORTED")
    ns.Fire("DASHBOARD_CHANGED")
end
-- kills recorded as "normal" before the kinds were built in (Core 1.4.104)
local function FixKinds()
    local n = 0
    for day in Each(Ledger.DB().ev) do
        n = n + Ledger.FixKinds(day)
        coroutine.yield()
    end
    ns.Debug("ledger: the kind of %d kills corrected", n)
    return 0
end
-- disenchants recorded as "used" / "container" before Core 1.4.109
local function FixDisenchants()
    local n, names = 0, {}
    for day in Each(Ledger.DB().ev) do Ledger.DisenchantedNames(day, names) coroutine.yield() end
    if next(names) then
        for day in Each(Ledger.DB().ev) do n = n + Ledger.FixDisenchants(day, names) coroutine.yield() end
    end
    ns.Debug("ledger: %d rows of disenchants corrected", n)
    return 0
end
local function FixSales()
    local n = 0
    for day in Each(Ledger.DB().ev) do n = n + Ledger.FixSales(day) coroutine.yield() end
    ns.Debug("ledger: %d rows of vendor sales corrected", n)
    return 0
end
local function FixQuestCosts()
    local n = 0
    for day in Each(Ledger.DB().ev) do n = n + Ledger.FixQuestCosts(day) coroutine.yield() end
    ns.Debug("ledger: %d payments for quests corrected", n)
    return 0
end
local function FixKills()
    local d, n, runs = Ledger.DB(), 0, {}
    for day in Each(d.ev) do n = n + Ledger.FixKills(day, runs) coroutine.yield() end
    for _, r in ipairs(d.runs or {}) do
        if runs[r.id] and r.e and r.sum and not r.im and d.ev[Today(r.s)] then
            local new = Ledger.RunSum(r)
            r.sum.kills, r.sum.deaths = new.kills, new.deaths
        end
    end
    if Ledger.TeamDrops then Ledger.TeamDrops.Renew() end
    ns.Debug("ledger: %d kills, deaths and reputation gains corrected", n)
    return 0
end
local function FixFlights()
    local n = 0
    for day in Each(Ledger.DB().ev) do n = n + Ledger.FixFlights(day) coroutine.yield() end
    ns.Debug("ledger: %d flights without their time now", n)
    return 0
end
-- The totals kept for good since Core 1.4.105 (life.earned / spent / zn / visits, level.i):
-- counted from the first login with it (d.totals); what the ledger had recorded before is
-- added here, once.
local ZK = { "kill", "death", "quest", "xp" }
local function Totals()
    local d, st = Ledger.DB(), State()
    local from = d.totals and d.totals.from
    if not from then return 0 end
    local add = {}   -- [char] = { earned, spent, zn }
    local function Of(key)
        add[key] = add[key] or { earned = {}, spent = {}, zn = {}, falls = 0, quests = {}, base = {} }
        return add[key]
    end
    local function Zone(a, z) a.zn[z] = a.zn[z] or { sec = 0 } return a.zn[z] end
    for day in Each(d.ev) do
        for _, e in ipairs(Ledger.DayEvents(day, { "\tmoney\t", "\tkill\t", "\tdeath\t", "\tquest\t", "\txp\t" })) do
            if e.c and e.t and not e.im and e.t < from then
                local a = Of(e.c)
                Ledger.LifeAdd(a, e, e.a or 0)
                -- counted twice by an import before 1.4.105, or in a level's two records
                local l = d.life[e.c]
                local b = l and l.before
                if b and not b.v and e.t < N(b.at) then
                    if e.k == "death" and e.st == "fall" then a.falls = a.falls + 1
                    elseif e.k == "quest" and e.st == "turnin" and e.z then a.quests[e.z] = N(a.quests[e.z]) + 1 end
                end
                local lv = e.lv and T(T(d.levels)[e.c])[e.lv]
                if lv and lv.stats and not lv.base and e.t < N(T(d.levelsImported)[e.c]) then
                    local x = a.base[e.lv] or { q = 0, k = 0, d = 0 }
                    a.base[e.lv] = x
                    if e.k == "kill" then x.k = x.k + 1 elseif e.k == "death" then x.d = x.d + 1
                    elseif e.k == "quest" and e.st == "turnin" then x.q = x.q + 1 end
                end
            end
            Breathe()
        end
    end
    -- days whose events are gone already: from the day records
    for day, chars in Each(d.daily) do
        for key, r in pairs(chars) do
            if not d.ev[day] and day < Today(from) and day > Today(N(st.cut[key])) then
                local a = Of(key)
                for z, v in pairs(T(r.z)) do local o = Zone(a, z) for _, k in ipairs(ZK) do if v[k] then o[k] = N(o[k]) + v[k] end end end
                for k, n in pairs(T(r.money)) do local side = n < 0 and "spent" or "earned" a[side][k] = N(a[side][k]) + math.abs(n) end
            end
        end
        Breathe()
    end
    local chars, old = OwnChars(), {}
    for key, c in pairs(chars) do
        for _, r in ipairs(T(c.runs)) do if type(r) == "table" and r.enter then old[key .. "|" .. tostring(r.map) .. "|" .. r.enter] = r end end
    end
    -- from here on in one go
    return function()
        for key, a in pairs(add) do
            local l = d.life[key]
            if l then
                for _, side in ipairs({ "earned", "spent" }) do
                    l[side] = l[side] or {}
                    for k, n in pairs(a[side]) do l[side][k] = N(l[side][k]) + n end
                end
                l.zn = l.zn or {}
                for z, v in pairs(a.zn) do
                    l.zn[z] = l.zn[z] or { sec = 0 }
                    for _, k in ipairs(ZK) do if v[k] then l.zn[z][k] = N(l.zn[z][k]) + v[k] end end
                end
                local b = l.before
                if b and not b.v then
                    b.fall = math.max(0, N(b.fall) - a.falls)
                    for z, n in pairs(a.quests) do if T(b.zones)[z] then b.zones[z].quest = math.max(0, N(b.zones[z].quest) - n) end end
                end
                for L, x in pairs(a.base) do
                    local lv = d.levels[key][L]
                    -- (the time isn't known per level: what both can have seen at most)
                    x.t = math.min(N(lv.t), N(lv.stats.t), math.max(0, N(d.levelsImported[key]) - N(lv.start)))
                    lv.base = x
                end
            end
        end
        for key, c in pairs(chars) do
            local b = d.life[key] and d.life[key].before
            if b and not b.v then
                local by, levels = Ledger.OldVisits(c, st.cut[key] or b.at)
                b.visits, b.v = by, 2
                for L, n in pairs(levels) do local lv = T(T(d.levels)[key])[L] if lv then lv.i = N(lv.i) + n end end
            end
        end
        for _, r in ipairs(d.runs) do
            local sum = r.sum
            if sum and sum.kx == nil and r.e then
                if r.im then
                    local o = old[tostring(r.c) .. "|" .. tostring(r.map) .. "|" .. tostring(r.s)]
                    if o then sum.kx, sum.junk, sum.pr = tonumber(o.kx), N(o.junk), Copy(o.pr) end
                elseif d.ev[Today(r.s)] then
                    local new = Ledger.RunSum(r)
                    for _, k in ipairs({ "kx", "junk", "tm", "pr" }) do sum[k] = new[k] end
                end
            end
        end
        d.totals.done = time()
        return 0
    end
end
-- what the NPCs dropped (life.nl, kept since Core 1.4.106): from the events up to then
local function DropsBefore()
    local d = Ledger.DB()
    local from, add = d.dropsFrom, {}
    if not from then return 0 end
    for day in Each(d.ev) do
        for _, e in ipairs(Ledger.DayEvents(day, { "\tcorpse\t", "\tkill\t" })) do
            if e.c and e.t and e.t < from and d.life[e.c] then
                local a = add[e.c] or { new = { nl = {} }, old = { nl = {} } }
                add[e.c] = a
                local l = e.im and a.old or a.new
                if e.k == "kill" and e.n and not e.im then local x = Ledger.Drops(l, e.n) x.k = N(x.k) + 1
                elseif e.k == "loot" or e.k == "money" then Ledger.LifeAdd(l, e, e.a or 0) end
            end
            Breathe()
        end
    end
    return function()
        for key, a in pairs(add) do
            local l = d.life[key]
            for name, x in pairs(a.new.nl) do
                local t = Ledger.Drops(l, name)
                for _, k in ipairs({ "k", "m", "mt" }) do if x[k] then t[k] = N(t[k]) + x[k] end end
                for id, n in pairs(x.i) do t.i[id] = N(t.i[id]) + n end
            end
            if next(a.old.nl) then
                l.before = l.before or { v = 2 }
                l.before.nl = a.old.nl
            end
        end
        return 0
    end
end
ns.On("PLAYER_LOGIN", function() local d = Ledger.DB() d.dropsFrom = d.dropsFrom or time() end)
-- the first login with these totals: from now on they are counted; the time per zone and the
-- visits so far are added at once
ns.On("PLAYER_LOGIN", function()
    local d = Ledger.DB()
    if d.totals then return end
    d.totals = { from = time() }
    d.life = d.life or {}
    for _, chars in pairs(d.daily) do
        for key, r in pairs(chars) do
            local l = d.life[key]
            if l then
                l.zn = l.zn or {}
                for z, v in pairs(T(r.z)) do
                    if N(v.sec) > 0 then l.zn[z] = l.zn[z] or { sec = 0 } l.zn[z].sec = l.zn[z].sec + v.sec end
                end
            end
        end
    end
    for _, r in ipairs(d.runs) do if r.c and r.map and not r.im and not r.same and d.life[r.c] then Ledger.CountVisit(r, 1) end end
end)
function Tick()
    local fight = UnitAffectingCombat("player")
    if ns.IsSecret(fight) or fight then C_Timer.After(3, Tick) return end
    local st = State()
    if not job then
        local key = table.remove(queue, 1)
        if not key then Finish() return end
        if key == "totals" then job = { name = key, co = coroutine.create(function() local apply = Totals() return type(apply) == "function" and apply() or 0 end) }
        elseif key == "drops" then job = { name = key, co = coroutine.create(function() local apply = DropsBefore() return type(apply) == "function" and apply() or 0 end) }
        elseif key == "kinds2" then job = { name = key, co = coroutine.create(FixKinds) }
        elseif key == "disenchant" then job = { name = key, co = coroutine.create(FixDisenchants) }
        elseif key == "names" then job = { name = key, co = coroutine.create(function() if Ledger.TeamDrops then Ledger.TeamDrops.NameAll() end return 0 end) }
        elseif key == "kills" then job = { name = key, co = coroutine.create(FixKills) }
        elseif key == "questcosts" then job = { name = key, co = coroutine.create(FixQuestCosts) }
        elseif key == "sales" then job = { name = key, co = coroutine.create(FixSales) }
        elseif key == "flights" then job = { name = key, co = coroutine.create(FixFlights) }
        else job = { name = "char:" .. key, co = coroutine.create(function() return N(ImportChar(key, OwnChars()[key])()) end) } end
    end
    startedAt = debugprofilestop and debugprofilestop() or 0
    local ok, n = coroutine.resume(job.co)
    if not ok then
        Failed(st, job.name, n)
        job = nil
    elseif coroutine.status(job.co) == "dead" then
        st.done[job.name] = time()
        inserted = inserted + n
        if job.name == "totals" or job.name == "drops" then ns.Fire("LEDGER_TOTALS") end
        if n > 0 then st.untold = true end   -- (kept: a logout before Finish)
        job = nil
    end
    C_Timer.After(0.05, Tick)
end
ns.On("PLAYER_LOGIN", function()
    C_Timer.After(15, function()
        local st = State()
        queue = {}
        -- (a character without a cut came to Statistics after the ledger: complete already)
        for key in pairs(OwnChars()) do if Open(st, "char:" .. key) and st.cut[key] then queue[#queue + 1] = key end end
        table.sort(queue)
        -- everything done, but never told (1.4.102 / 1.4.103)
        if #queue == 0 and not Ledger.DB().hv then
            for name in pairs(st.done) do if name:find("^char:") then st.untold = true end end
        end
        if Open(st, "kinds2") then queue[#queue + 1] = "kinds2" end   -- (kinds: 1.4.104, fewer NPCs)
        if Open(st, "flights") then queue[#queue + 1] = "flights" end
        if Open(st, "sales") then queue[#queue + 1] = "sales" end
        if Open(st, "questcosts") then queue[#queue + 1] = "questcosts" end
        if Open(st, "kills") then queue[#queue + 1] = "kills" end
        if Open(st, "names") then queue[#queue + 1] = "names" end
        if Open(st, "disenchant") then queue[#queue + 1] = "disenchant" end
        if Open(st, "totals") then queue[#queue + 1] = "totals" end
        if Open(st, "drops") then queue[#queue + 1] = "drops" end
        Tick()
    end)
end)
function Ledger.Importing() return queue ~= nil end

-- /mmt debug dump
function Ledger.ImportReport(add)
    local st, n, bad = State(), 0, {}
    for _ in pairs(st.done) do n = n + 1 end
    for name, tries in pairs(st.tries) do if not st.done[name] then bad[#bad + 1] = ns.Repr(name) .. " (" .. tries .. "x)" end end
    add(("  import from the old modules: %d parts done%s%s%s"):format(n, queue and ", running" or "",
        Ledger.DB().hv and date(", last %Y-%m-%d %H:%M", Ledger.DB().hv) or "", #bad > 0 and (", failed: " .. table.concat(bad, ", ")) or ""))
end
