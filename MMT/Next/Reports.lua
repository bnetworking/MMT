-- MMT next: crafts, quests and auctions summed up per day and character, from the
-- ledger (the Dashboard's craft, quest and mail panels).
--
-- rec = { [character] = {
--   q = { { quest ID, name, XP, money, worth of the reward items, zone name, time }, ... },
--   c = { { item ID, name, quality, uses, made, auction price, vendor price,
--           { { item ID, name, quality, used, auction price, vendor price }, ... },
--           { { time, made, auction price, vendor price, { used of each material above } }, ... } }, ... },
--   a = { { item name, item ID, quality, posted, sold, revenue, not sold, deposits }, ... } } }
-- (one entry per crafted / auctioned item and day; prices per item: Auctionator's at that
-- time, 0 = none; auctions count whole auctions, not items)
--
-- The other accounts send theirs on request; they are kept (teamRec, teamRecAt; teamRecV =
-- the version of the sender's format: 2 = with every single craft):
--   LXQ:<packed { [account] = the last day known from it }>
--   LXD:<packed { v = 2, acc, days = { [day] = rec }, ses = rec of the session }>

local _, ns = ...
local Ledger = ns.Ledger

local KEEP_DAYS, SEND_DAYS = 60, 31
local MATERIALS_BEFORE, MATERIALS_AFTER = 15, 135   -- seconds: a craft around its materials' event (one event per 2 minutes)

local function Today(t) return date("%Y-%m-%d", t or time()) end

---------------------------------------------------------------------------
-- This account
---------------------------------------------------------------------------
local FORMAT = 2
local SALT, SALT_RAW = Ledger.SALT, Ledger.SALT_RAW
local WANTED = { "\tquest\t", "\tcreate\t", "\tauction\t", "\tused\t", "\t" .. SALT .. "\t" }
-- Refined Deeprock Salt that came from nowhere else was made with the Salt Shaker (it is an
-- item, so older events don't say "create")
local ELSEWHERE = { mail = true, trade = true, vendor = true, auction = true, quest = true }
local function Made(e)
    if e.k ~= "loot" or (e.a or 0) <= 0 then return false end
    return e.st == "create" or (tonumber(e.s) == SALT and not ELSEWHERE[e.st or ""])
end
local function Price(e) return e.ah or (e.s and Ledger.AuctionPrice(tonumber(e.s))) or 0 end

local function Build(events)
    local rec = {}
    local function Char(c)
        rec[c] = rec[c] or { q = {}, c = {}, a = {}, items = {}, crafts = {} }
        return rec[c]
    end
    local quests, made, mats = {}, {}, {}
    for _, e in ipairs(events) do
        if e.c then
            local a = e.a or 0
            if e.k == "quest" and e.st == "turnin" then
                local q = { e.s or 0, e.n or "", 0, 0, 0, Ledger.ZoneName(e.z) or "", e.t }
                quests[#quests + 1] = { e = e, q = q }
                table.insert(Char(e.c).q, q)
            elseif e.st == "auction" and (e.k == "loot" or e.k == "money") and not (e.k == "money" and e.lk) then
                local name = e.k == "loot" and e.n or e.d == "sold" and e.r or nil
                if e.d == "posted" or e.d == "sold" or e.d == "returned" or e.d == "deposit" then
                    name = name or ""
                    local c = Char(e.c)
                    local t = c.items[name]
                    if not t then t = { name, 0, 1, 0, 0, 0, 0, 0 } c.items[name] = t c.a[#c.a + 1] = t end
                    if e.k == "loot" then t[2], t[3] = tonumber(e.s) or t[2], e.q or t[3] end
                    if e.d == "posted" then t[4], t[8] = t[4] + 1, t[8] + math.abs(e.m or 0)
                    elseif e.d == "deposit" then t[8] = t[8] - a
                    elseif e.d == "sold" and a > 0 then t[5], t[6] = t[5] + 1, t[6] + a
                    elseif e.d == "returned" then t[7] = t[7] + 1 end
                end
            elseif Made(e) then made[#made + 1] = e
            elseif e.k == "loot" and a < 0 and ((e.st == "create" and e.d == "used for") or (e.st == "used" and (e.mk or tonumber(e.s) == SALT_RAW))) then mats[#mats + 1] = e end
        end
    end
    -- a quest's XP, money and reward items (told right after or before it)
    for _, e in ipairs(events) do
        if e.st == "quest" and (e.a or 0) > 0 and (e.k == "xp" or e.k == "money" or e.k == "loot") then
            local best
            for _, x in ipairs(quests) do
                if x.e.c == e.c and math.abs(x.e.t - e.t) <= 10 and (e.k == "loot" and e.r == x.e.n or e.k ~= "loot" and (e.s == x.e.s or e.n == x.e.n)) then best = x end
            end
            if best then
                local q = best.q
                if e.k == "xp" then q[3] = q[3] + e.a elseif e.k == "money" then q[4] = q[4] + e.a
                else q[5] = q[5] + (e.v or 0) * e.a end
            end
        end
    end
    -- the materials go to the crafts of the same spell (older events: the same profession)
    -- around them, by how many each made
    local cost = {}
    for _, m in ipairs(mats) do
        local list, sum = {}, 0
        for _, c in ipairs(made) do
            local same
            if tonumber(c.s) == SALT or tonumber(m.s) == SALT_RAW then same = tonumber(c.s) == SALT and tonumber(m.s) == SALT_RAW
            elseif c.mk and m.mk then same = c.mk == m.mk else same = c.r ~= nil and c.r == m.r end
            if same and c.c == m.c and c.t >= m.t - MATERIALS_BEFORE and c.t <= m.t + MATERIALS_AFTER then
                list[#list + 1] = c
                sum = sum + c.a
            end
        end
        for _, c in ipairs(list) do
            cost[c] = cost[c] or {}
            table.insert(cost[c], { m, -m.a * c.a / sum })
        end
    end
    for _, e in ipairs(made) do
        local c = Char(e.c)
        local key = e.s or e.n or "?"
        local t = c.crafts[key]
        if not t then
            t = { tonumber(e.s) or 0, e.n or "", e.q or 1, 0, 0, 0, 0, {}, {}, by = {} }
            c.crafts[key] = t
        end
        t[4], t[5] = t[4] + 1, t[5] + e.a
        t[6], t[7] = math.max(t[6], Price(e)), math.max(t[7], e.v or 0)
        local one = { e.t, e.a, Price(e), e.v or 0, {} }
        table.insert(t[9], one)
        for _, x in ipairs(cost[e] or {}) do
            local m = x[1]
            local id = m.s or m.n or "?"
            local y = t.by[id]
            if not y then y = { tonumber(m.s) or 0, m.n or "", m.q or 1, 0, 0, 0 } t.by[id] = y table.insert(t[8], y) y.at = #t[8] end
            one[5][y.at] = (one[5][y.at] or 0) + x[2]
            y[4], y[5], y[6] = y[4] + x[2], math.max(y[5], Price(m)), math.max(y[6], m.v or 0)
        end
    end
    for _, c in pairs(rec) do
        for _, t in pairs(c.crafts) do
            for i, y in ipairs(t[8]) do
                y[4], y.at = math.floor(y[4] * 100 + 0.5) / 100, nil
                for _, one in ipairs(t[9]) do one[5][i] = math.floor((one[5][i] or 0) * 100 + 0.5) / 100 end
            end
            t.by = nil
            c.c[#c.c + 1] = t
        end
        table.sort(c.c, function(a, b) return a[2] < b[2] end)
        c.crafts, c.items = nil, nil
    end
    return rec
end

local days, session = {}, nil
Ledger.Listen(function(e)
    if e.t and (e.k == "quest" or e.st == "quest" or e.st == "create" or e.st == "auction" or (e.st == "used" and e.mk) or tonumber(e.s) == SALT or tonumber(e.s) == SALT_RAW) then
        days[Today(e.t)], session = nil, nil
    end
end)
ns.Listen("LEDGER_IMPORTED", function() days, session = {}, nil end)
local function Day(day)
    if not days[day] then days[day] = Build(Ledger.DayEvents(day, WANTED)) end
    return days[day]
end
local function Session()
    if not session then
        local list = {}
        for day in pairs(Ledger.DB().ev) do
            if day >= Today(Ledger.sessionStart) then
                for _, e in ipairs(Ledger.DayEvents(day, WANTED)) do if e.t >= Ledger.sessionStart then list[#list + 1] = e end end
            end
        end
        session = Build(list)
    end
    return session
end

---------------------------------------------------------------------------
-- The other accounts
---------------------------------------------------------------------------
local askedAt
local whole = {}   -- [account] = true: answered since login (an older version: not asked for everything again)
function Ledger.AskReports(now)   -- now: asked for by a click
    if askedAt and GetTime() - askedAt < (now and 5 or 60) then return end
    askedAt = GetTime()
    local known = {}
    local versions = Ledger.DB().teamRecV or {}
    for acc, t in pairs(Ledger.DB().teamRec or {}) do
        -- (kept in an older format: everything once more)
        for day in pairs((versions[acc] == FORMAT or whole[acc]) and t or {}) do if not known[acc] or day > known[acc] then known[acc] = day end end
    end
    known.h = Ledger.HistoryKnown("rec")
    ns.SendLong("LXQ:" .. ns.Pack(ns.Serialize(known)), nil, "BULK")
end
function Ledger.ReportsAt() return Ledger.DB().teamRecAt or {} end
ns.On("PLAYER_LOGIN", function()
    C_Timer.After(50, function() Ledger.AskReports() end)
    if C_Timer.NewTicker then
        C_Timer.NewTicker(600, function()
            local fight = ns.Safe(UnitAffectingCombat, "player")
            if ns.IsSecret(fight) or not fight then Ledger.AskReports() end
        end)
    end
end)

local sessions = {}   -- [account] = rec of its session
-- a list of rows as received: text where text belongs, numbers elsewhere
local function Rows(list, text, count)
    local out = {}
    for _, r in ipairs(type(list) == "table" and list or {}) do
        if type(r) == "table" then
            local row = {}
            for i = 1, count do
                if text[i] then row[i] = type(r[i]) == "string" and r[i] or tostring(r[i] or "") else row[i] = tonumber(r[i]) or 0 end
            end
            out[#out + 1] = row
        end
    end
    return out
end
local function WithPrice(row, at)   -- the sender knew no auction price: this client's now
    if row[at] == 0 and row[1] > 0 then row[at] = Ledger.AuctionPrice(row[1]) or 0 end
    return row
end
local function Clean(rec)
    local out = {}
    for char, r in pairs(type(rec) == "table" and rec or {}) do
        if type(char) == "string" and type(r) == "table" then
            local t = { q = Rows(r.q, { [2] = true, [6] = true }, 7), a = Rows(r.a, { true }, 8), c = Rows(r.c, { [2] = true }, 7) }
            for i, row in ipairs(t.c) do
                row[8] = Rows(type(r.c[i]) == "table" and r.c[i][8], { [2] = true }, 6)
                row[9] = {}
                local ones = type(r.c[i]) == "table" and r.c[i][9]
                for n, one in ipairs(Rows(ones, {}, 4)) do
                    one[5] = {}
                    local used = type(ones[n]) == "table" and ones[n][5]
                    for m = 1, #row[8] do one[5][m] = type(used) == "table" and tonumber(used[m]) or 0 end
                    row[9][n] = one
                end
                WithPrice(row, 6)
                for _, m in ipairs(row[8]) do WithPrice(m, 5) end
            end
            out[char] = t
        end
    end
    return out
end

ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" then return end
    local kind, body = text:match("^(LX[QD]):(.*)$")
    if not kind then return end
    local plain = ns.Unpack(body)
    local t = plain and ns.Deserialize(plain)
    if type(t) ~= "table" then return end
    local db = Ledger.DB()
    if kind == "LXQ" then
        -- from the last day it has on (that one again: it may have been going on)
        local from, list = t[db.acc], {}
        if type(from) ~= "string" or Ledger.HistoryAsked(t) then from = Today(time() - SEND_DAYS * 86400) end
        for day in pairs(db.ev) do
            if day >= from and next(Day(day)) then list[day] = Day(day) end
        end
        ns.SendLong("LXD:" .. ns.Pack(ns.Serialize({ v = FORMAT, acc = db.acc, hv = db.hv, days = list, ses = Session() })), ns.WhisperTarget(key), "BULK")
        return
    end
    if type(t.acc) ~= "string" or t.acc == db.acc then return end
    db.teamRec, db.teamRecAt = db.teamRec or {}, db.teamRecAt or {}
    local own = db.teamRec[t.acc] or {}
    db.teamRec[t.acc] = own
    for day, rec in pairs(type(t.days) == "table" and t.days or {}) do
        if type(day) == "string" and day:match("^%d+%-%d+%-%d+$") then own[day] = Clean(rec) end
    end
    local first = Today(time() - KEEP_DAYS * 86400)
    for day in pairs(own) do if day < first then own[day] = nil end end
    db.teamRecAt[t.acc] = time()
    Ledger.HistoryGot("rec", t)
    db.teamRecV = db.teamRecV or {}
    db.teamRecV[t.acc] = tonumber(t.v) or 1
    whole[t.acc] = true
    sessions[t.acc] = Clean(t.ses)
    ns.Fire("DASHBOARD_CHANGED")
end)

---------------------------------------------------------------------------
-- Reading: fn(character, its record) for every character match(key, account) accepts, of
-- each day in the range (Next.FilterRange)
---------------------------------------------------------------------------
local function Each(range, match, fn)
    local db = Ledger.DB()
    local function Take(rec, acc, online, day)
        for char, r in pairs(rec or {}) do
            if match(char, acc) and (not online or ns.IsOnline(char)) then fn(char, r, day) end
        end
    end
    if range.session then
        Take(Session(), db.acc)
        for acc, rec in pairs(sessions) do if acc ~= db.acc then Take(rec, acc, true) end end
        return
    end
    for day in pairs(db.ev) do if day >= range.d1 and day <= range.d2 then Take(Day(day), db.acc, nil, day) end end
    for acc, list in pairs(db.teamRec or {}) do
        if acc ~= db.acc then
            for day, rec in pairs(list) do if day >= range.d1 and day <= range.d2 then Take(rec, acc, nil, day) end end
        end
    end
end

-- quests turned in, newest first: { { id, n, x, g, w = worth of the reward items, zone, t, c }, ... }
function Ledger.QuestReport(range, match)
    local out = {}
    Each(range, match, function(char, r)
        for _, q in ipairs(r.q) do
            out[#out + 1] = { id = q[1], n = q[2] ~= "" and q[2] or ("Quest #" .. q[1]), x = q[3], g = q[4], w = q[5], zone = q[6] ~= "" and q[6] or "?", t = q[7], c = char }
        end
    end)
    table.sort(out, function(a, b) if a.t ~= b.t then return a.t > b.t end return a.c < b.c end)
    return out
end

-- crafts per item: { { id, n, q, uses, made, worth (of all made), known = crafts with their
-- materials recorded, profit (of those), kworth, cost (of those), crafts = { { t, c =
-- character, uses, made, worth, cost (nil: not recorded), mats = { { id, n, q, a, worth },
-- ... }, day = only the day is known (maybe several uses) }, ... } newest first }, ... }
-- extra: uses known from elsewhere (craft cooldowns: { { t, c, id }, ... }), listed when the
-- ledger has no craft of that item and character around that time
local SAME_USE = 900
function Ledger.CraftReport(range, match, extra)
    local by, out = {}, {}
    local function Item(id, n, q)
        local key = id ~= 0 and id or n
        local t = by[key]
        if not t then
            t = { id = id, n = n ~= "" and n or nil, q = q, uses = 0, made = 0, worth = 0, cost = 0, kworth = 0, known = 0, crafts = {} }
            by[key] = t
            out[#out + 1] = t
        end
        return t
    end
    local function Add(t, x)
        t.uses, t.made, t.worth = t.uses + x.uses, t.made + x.made, t.worth + x.worth
        if x.cost then t.known, t.kworth, t.cost = t.known + x.uses, t.kworth + x.worth, t.cost + x.cost end
        t.crafts[#t.crafts + 1] = x
    end
    Each(range, match, function(char, r, day)
        for _, c in ipairs(r.c) do
            local t = Item(c[1], c[2], c[3])
            local function Craft(at, uses, made, price, amounts, only)
                local x = { t = at, c = char, uses = uses, made = made, worth = made * price, mats = {}, day = only }
                for i, m in ipairs(c[8]) do
                    local a = amounts and amounts[i] or not amounts and m[4] or 0
                    if a > 0 then
                        local worth = a * (m[5] > 0 and m[5] or m[6])
                        x.mats[#x.mats + 1] = { id = m[1], n = m[2] ~= "" and m[2] or nil, q = m[3], a = a, worth = worth }
                        x.cost = (x.cost or 0) + worth
                    end
                end
                table.sort(x.mats, function(a, b) if a.worth ~= b.worth then return a.worth > b.worth end return a.id < b.id end)
                Add(t, x)
            end
            local price = c[6] > 0 and c[6] or c[7]
            if c[9] and #c[9] > 0 then
                for _, one in ipairs(c[9]) do Craft(one[1], 1, one[2], one[3] > 0 and one[3] or price, one[5]) end
            else   -- from an older version: the day's crafts together
                local y, m, d = tostring(day or ""):match("^(%d+)%-(%d+)%-(%d+)$")
                Craft(y and time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) or time(), c[4], c[5], price, nil, day)
            end
        end
    end)
    for _, u in ipairs(extra or {}) do
        local t, found = by[u.id], false
        for _, x in ipairs(t and t.crafts or {}) do
            if x.c == u.c and (math.abs(x.t - u.t) <= SAME_USE or (x.day and x.day == Today(u.t))) then found = true break end
        end
        if not found then
            local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
            local all = GetInfo and { GetInfo(u.id) } or {}
            t = Item(u.id, all[1] or u.n or "", tonumber(all[3]) or 1)
            Add(t, { t = u.t, c = u.c, uses = 1, made = 1, worth = Ledger.AuctionPrice(u.id) or tonumber(all[11]) or 0, mats = {} })
        end
    end
    for _, t in ipairs(out) do
        t.profit = t.known > 0 and t.kworth - t.cost or nil
        table.sort(t.crafts, function(a, b) if a.t ~= b.t then return a.t > b.t end return a.c < b.c end)
    end
    return out
end

-- auctions per item: { { n (nil: unknown), id, q, posted, sold, rev, back, dep, chars = {
-- [character] = the same numbers } }, ... }
function Ledger.AuctionReport(range, match)
    local by, out = {}, {}
    local KEYS = { [4] = "posted", [5] = "sold", [6] = "rev", [7] = "back", [8] = "dep" }
    local function Zero() return { posted = 0, sold = 0, rev = 0, back = 0, dep = 0 } end
    Each(range, match, function(char, r)
        for _, a in ipairs(r.a) do
            local t = by[a[1]]
            if not t then
                t = Zero()
                t.n, t.id, t.q, t.chars = a[1] ~= "" and a[1] or nil, 0, 1, {}
                by[a[1]] = t
                out[#out + 1] = t
            end
            if a[2] ~= 0 then t.id, t.q = a[2], a[3] end
            local c = t.chars[char] or Zero()
            t.chars[char] = c
            for i, k in pairs(KEYS) do t[k], c[k] = t[k] + a[i], c[k] + a[i] end
        end
    end)
    return out
end
