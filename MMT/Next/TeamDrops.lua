-- MMT next: the kills and loot of the team's other accounts, for the drop chances (the tooltip of
-- an NPC, the loot table "Whole team, everything recorded"). Every account sends what it recorded
-- per day; each one works out for itself what the others add to its own data.
--
-- A kill made together is recorded by every account: the same NPC within SAME seconds is one kill
-- (in the recorded data nearly all are in the same second). Kills made alone are never the same as
-- another account's. Loot is recorded only by who got it, so it adds up.
--
-- A day of an account is a text, one line per NPC (sorted, so the same data is the same text):
--   <NPC>\t<times killed alone>\t<times killed in a group>\t<the same two for its coins>\t<copper>\t<item>:<n>,...
--   times: the first since EPOCH, then the seconds in between; n = corpses with it * 1e6 + pieces
--   #<item>\t<quality>\t<vendor price>\t<name>
-- Only on request (the user's wish): the button "Sync now" (Settings > Data) lets every team member
-- online ask the others for the days that are different. What came is saved and stays as it is until
-- the next sync:
--   MMTLedgerDB.td[account][day] = the text, as long as the own single events are kept (60 days);
--   MMTLedgerDB.tdb[NPC] = { k, m, mt, i }: what the others had more than this account in older days;
--   MMTLedgerDB.tdAt = when the last sync ended
--
--   TDS                                                  every client: sync now
--   TDQ:<packed { [account] = "<day>=<checksum>;..." }>   ask the team: what is known of each
--   TDD:<packed { acc, day, text, left }>                 a day that is different (none: no day);
--                                                         left = days still to come

local _, ns = ...
local Ledger = ns.Ledger
local Drops = {}
Ledger.TeamDrops = Drops

local SAME, EPOCH = 3, 1.7e9
local function N(v) return tonumber(v) or 0 end
local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local function DB()
    local d = Ledger.DB()
    d.td, d.tdb = d.td or {}, d.tdb or {}
    return d
end

---------------------------------------------------------------------------
-- A day as text
---------------------------------------------------------------------------
local function Times(list)
    table.sort(list)
    local out, last = {}, EPOCH
    for i, t in ipairs(list) do out[i], last = ("%d"):format(t - last), t end
    return table.concat(out, ",")
end
local function FromTimes(text)
    local out, last = {}, EPOCH
    for v in text:gmatch("%-?%d+") do last = last + tonumber(v) out[#out + 1] = last end
    return out
end
local function Clean(s) return (tostring(s):gsub("[\t\n]", " ")) end
-- this account's day, from its events
local function Write(day)
    local by, items = {}, {}
    local function Npc(name)
        local x = by[name] or { {}, {}, {}, {}, m = 0, i = {} }
        by[name] = x
        return x
    end
    for _, e in ipairs(Ledger.DayEvents(day, { "\tcorpse\t", "\tkill\t" })) do
        local name = e.k == "loot" and e.r or e.n
        -- (not the old Statistics' events; an unknown NPC says nothing)
        if e.t and name and not e.im and tostring(name) ~= "(unknown NPC)" then
            name = Clean(name)
            local group = e.g ~= "s" and 1 or 0   -- (no group kind: the first events, both possible)
            if e.k == "kill" then table.insert(Npc(name)[1 + group], e.t)
            elseif e.k == "money" and e.st == "corpse" and (e.a or 0) > 0 then
                local x = Npc(name)
                table.insert(x[3 + group], e.t)
                x.m = x.m + e.a
            elseif e.k == "loot" and e.st == "corpse" and (e.a or 0) > 0 and tonumber(e.s) then
                local x, id = Npc(name), tonumber(e.s)
                x.i[id] = (x.i[id] or 0) + 1e6 + e.a
                local known = (Ledger.DB().items or {})[id] or {}
                items[id] = ("#%d\t%s\t%s\t%s"):format(id, known.q or e.q or "", known.v or e.v or "", Clean(known.n or e.n or ""))
            end
        end
    end
    local out = {}
    for name, x in pairs(by) do
        local ids, list = {}, {}
        for id in pairs(x.i) do ids[#ids + 1] = id end
        table.sort(ids)
        for j, id in ipairs(ids) do list[j] = ("%d:%.0f"):format(id, x.i[id]) end
        out[#out + 1] = table.concat({ name, Times(x[1]), Times(x[2]), Times(x[3]), Times(x[4]), ("%.0f"):format(x.m), table.concat(list, ",") }, "\t")
    end
    for _, line in pairs(items) do out[#out + 1] = line end
    table.sort(out)
    return table.concat(out, "\n")
end
-- { [NPC] = { kills alone, in a group, coins alone, in a group, m, i } }
local function Read(text)
    local by = {}
    for line in (text or ""):gmatch("[^\n]+") do
        if line:sub(1, 1) ~= "#" then
            local name, a, b, c, d, m, items = line:match("^([^\t]+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(%d+)\t(.*)$")
            if name then
                local x = { FromTimes(a), FromTimes(b), FromTimes(c), FromTimes(d), m = tonumber(m), i = {} }
                for id, n in items:gmatch("(%d+):(%d+)") do x.i[tonumber(id)] = tonumber(n) end
                by[name] = x
            end
        end
    end
    return by
end
local sums = {}   -- [text] = its checksum
local function Check(text)
    if sums[text] then return sums[text] end
    local h = 7
    for i = 1, #text do h = (h * 31 + text:byte(i)) % 2147483647 end
    sums[text] = ("%x"):format(h)
    return sums[text]
end

local own = {}   -- [day] = { text, checksum } of this account; today's is made again each time
local function Own(day)
    if day == date("%Y-%m-%d") or not own[day] then
        local text = Write(day)
        own[day] = { text, Check(text) }
    end
    return own[day]
end

function Drops.Renew() wipe(own) end   -- (older days were corrected: Import.lua)

---------------------------------------------------------------------------
-- What the others add
---------------------------------------------------------------------------
-- how many of the others' times are not among ours already: each of ours stands for one of theirs
local function More(ours, lists)
    local union, more = {}, 0
    for i, t in ipairs(ours) do union[i] = t end
    for _, list in ipairs(lists) do
        table.sort(union)
        local j, new = 1, {}
        for _, t in ipairs(list) do
            while union[j] and union[j] < t - SAME do j = j + 1 end
            if union[j] and union[j] <= t + SAME then j = j + 1 else new[#new + 1] = t end
        end
        for _, t in ipairs(new) do union[#union + 1] = t end
        more = more + #new
    end
    return more
end
Drops.More = More   -- (tests)
local function Into(sum, name, k, m, mt, items)
    local x = sum[name] or { k = 0, m = 0, mt = 0, i = {} }
    sum[name] = x
    x.k, x.m, x.mt = x.k + N(k), x.m + N(m), x.mt + N(mt)
    for id, n in pairs(items or {}) do x.i[id] = (x.i[id] or 0) + n end
end
-- a day: { [NPC] = { k, m, mt, i } }
local function DayExtra(day)
    local accs, out = {}, {}
    for acc, days in pairs(DB().td) do if days[day] then accs[#accs + 1] = acc end end
    if #accs == 0 then return out end
    table.sort(accs)
    local mine, theirs, names = Read(Own(day)[1]), {}, {}
    for i, acc in ipairs(accs) do
        theirs[i] = Read(DB().td[acc][day])
        for name in pairs(theirs[i]) do names[name] = true end
    end
    for name in pairs(names) do
        local me = mine[name] or { {}, {}, {}, {} }
        local kills, coins, k, mt = {}, {}, 0, 0
        for i in ipairs(accs) do
            local x = theirs[i][name]
            if x then
                k, mt = k + #x[1], mt + #x[3]
                kills[#kills + 1], coins[#coins + 1] = x[2], x[4]
                Into(out, name, 0, x.m, 0, x.i)
            end
        end
        Into(out, name, k + More(me[2], kills), 0, mt + More(me[4], coins))
    end
    return out
end

local cache, fresh, sum = {}, {}, nil   -- [day] = its extra; is it up to date; all of them with the older days
local function Changed(day) if day then fresh[day] = nil else fresh = {} end end
-- one day that isn't up to date; false: all are (a day at a time, weeks at once would be felt)
local function Work()
    for _, days in pairs(DB().td) do
        for day in pairs(days) do
            if not fresh[day] then
                cache[day], fresh[day], sum = DayExtra(day), true, nil
                return true
            end
        end
    end
    for day in pairs(cache) do if not fresh[day] then cache[day], sum = nil, nil return true end end   -- (nobody has it any more)
    return false
end
Drops.Work = Work   -- (tests)
local function Add(into, from) for name, x in pairs(from) do Into(into, name, x.k, x.m, x.mt, x.i) end end
-- { [NPC] = { k = kills, m = copper, mt = corpses with coins, i = { [item] = corpses with it * 1e6 + pieces } } }
-- the other accounts have more than this one
function Drops.Extra()
    if sum then return sum end
    sum = {}
    Add(sum, DB().tdb)
    for _, x in pairs(cache) do Add(sum, x) end
    return sum
end
-- the own events before this day are about to go (Ledger's Prune): the others' days with them,
-- what they had more stays
function Ledger.FoldTeam(first)
    local d, old = DB(), {}
    for _, days in pairs(d.td) do for day in pairs(days) do if day < first then old[day] = true end end end
    for day in pairs(old) do
        Add(d.tdb, DayExtra(day))
        for _, days in pairs(d.td) do days[day] = nil end
        own[day], cache[day], fresh[day] = nil, nil, nil
    end
    if next(old) then sum = nil end
end
ns.Listen("LEDGER_IMPORTED", function() own = {} Changed() end)

---------------------------------------------------------------------------
-- The exchange
---------------------------------------------------------------------------
local function Fighting() return Plain(ns.Safe(UnitAffectingCombat, "player")) ~= false end
local function FirstDay() return date("%Y-%m-%d", time() - (Ledger.EVENT_DAYS or 60) * 86400) end
local wanted, since = {}, nil   -- [day] = { [team key] = true }, to be sent; when the first asked
-- the sync going on: { at = last sign of life, mine = clicked here, left = { [team key] = days to come, true = no answer yet }, got = days }
local sync
local function Changes() ns.Fire("TEAM_DROPS") if ns.Refresh then ns.Refresh() end end
local function Ask()
    sync = { at = GetTime(), mine = sync and sync.mine, left = {}, got = 0 }
    for key in pairs(ns.db and ns.db.team or {}) do if not ns.IsSelf(key) and ns.IsOnline(key) then sync.left[key] = true end end
    local known = {}
    for acc, days in pairs(DB().td) do
        local list = {}
        for day, text in pairs(days) do list[#list + 1] = day .. "=" .. Check(text) end
        table.sort(list)
        known[acc] = table.concat(list, ";")
    end
    ns.SendLong("TDQ:" .. ns.Pack(ns.Serialize(known)), nil, "BULK")
    Changes()
end
-- the button: this client and every other one online
function Drops.Sync()
    if sync then return end
    local any = false
    for key in pairs(ns.db and ns.db.team or {}) do any = any or (not ns.IsSelf(key) and ns.IsOnline(key)) end
    if not any then ns.Print("No other team member is online to sync with.") return end
    ns.SendToTeam("TDS", true, "NORMAL")
    sync = { mine = true }
    Ask()
end
-- "28 Dec 17:20, 4 accounts" or what is going on
function Drops.State()
    if sync then
        local left, waiting = 0, 0
        for _, n in pairs(sync.left) do if n == true then waiting = waiting + 1 else left = left + n end end
        return waiting > 0 and ("Syncing ... waiting for %d member%s"):format(waiting, waiting == 1 and "" or "s") or ("Syncing ... %d days to come"):format(left), true
    end
    local d, n = DB(), 0
    for _ in pairs(d.td) do n = n + 1 end
    if not d.tdAt then return "Never synced" end
    return ("Last sync %s, data of %d other account%s"):format(date("%Y-%m-%d %H:%M", d.tdAt), n, n == 1 and "" or "s")
end
local function Finish()
    local s = sync
    local open, asked = 0, 0
    for _, n in pairs(s.left) do asked = asked + 1 if n ~= 0 then open = open + 1 end end
    sync = nil
    if open < asked then DB().tdAt = time() end
    if s.mine then
        ns.Print(open == 0 and "The loot data of the team is synced."
            or ("The loot data of the team is synced, %d of %d members didn't answer completely. Sync again later to get the rest."):format(open, asked))
    end
    Changes()
end
local function Asked(key, known)
    local have, first, any = {}, FirstDay(), false
    local function Want(day)
        since, any = since or GetTime(), true
        wanted[day] = wanted[day] or {}
        wanted[day][key] = true
    end
    for day, sumOf in tostring(known[DB().acc] or ""):gmatch("([%d%-]+)=(%x+)") do have[day] = sumOf end
    for _, day in ipairs(Ledger.Days()) do
        if day >= first then
            if (have[day] or Check("")) ~= Own(day)[2] then Want(day) end
            have[day] = nil
        end
    end
    for day in pairs(have) do if day >= first then Want(day) end end   -- (nothing there any more)
    if not any then ns.SendLong("TDD:" .. ns.Pack(ns.Serialize({ acc = DB().acc, left = 0 })), ns.WhisperTarget(key), "BULK") end
end
-- the newest day first; one that several want goes to the whole team at once: the first one waits
-- a moment, as all clients ask at the same time
local function SendNext()
    if not since or GetTime() - since < 6 or Fighting() then return end
    local day
    for d in pairs(wanted) do if not day or d > day then day = d end end
    if not day then since = nil return end
    local keys = {}
    for key in pairs(wanted[day]) do if ns.IsOnline(key) then keys[#keys + 1] = key end end
    wanted[day] = nil
    local left = 0
    for _ in pairs(wanted) do left = left + 1 end
    if #keys == 0 then return end
    local text = "TDD:" .. ns.Pack(ns.Serialize({ acc = DB().acc, day = day, text = Own(day)[1], left = left }))
    ns.SendLong(text, #keys == 1 and ns.WhisperTarget(keys[1]) or nil, "BULK")
end
local function Got(key, t)
    local d = DB()
    if type(t) ~= "table" or type(t.acc) ~= "string" or t.acc == d.acc then return end
    if sync then sync.at, sync.left[key], sync.got = GetTime(), tonumber(t.left) or 0, sync.got + 1 end
    local day = type(t.day) == "string" and t.day:match("^%d%d%d%d%-%d%d%-%d%d$")
    if day and type(t.text) == "string" and day >= FirstDay() then
        d.td[t.acc] = d.td[t.acc] or {}
        d.td[t.acc][day] = t.text ~= "" and t.text or nil
        d.items = d.items or {}
        for id, q, v, name in t.text:gmatch("#(%d+)\t(%d*)\t(%d*)\t([^\n]*)") do
            id = tonumber(id)
            local it = d.items[id] or {}
            d.items[id] = it
            it.n, it.q, it.v = it.n or (name ~= "" and name or nil), it.q or tonumber(q), it.v or tonumber(v)
        end
        Changed(day)
    end
    if sync then Changes() end
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or ns.IsSelf(key) then return end
    if text == "TDS" then
        if not sync then C_Timer.After(1, function() if not sync then Ask() end end) end
        return
    end
    local what, body = text:match("^(TD[QD]):(.*)$")
    if not what then return end
    local plain = ns.Unpack(body)
    local t = plain and ns.Deserialize(plain)
    if type(t) ~= "table" then return end
    if what == "TDQ" then Asked(key, t) else Got(key, t) end
end)
C_Timer.NewTicker(1, function() if ns.ready and not Fighting() then Work() end end)
C_Timer.NewTicker(2, function()
    if not ns.ready then return end
    SendNext()
    if not sync then return end
    local open = false
    for key, n in pairs(sync.left) do if n ~= 0 and ns.IsOnline(key) then open = true end end
    -- (a member in a fight answers after it; an older version never does)
    if not open or GetTime() - sync.at > 180 then Finish() end
end)
