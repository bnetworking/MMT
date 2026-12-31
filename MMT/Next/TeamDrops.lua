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
--   #x\t<NPC>\t<times>: its kills in instances told by the experience line (exact names; older
--   versions skip the line)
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

local SAME, KILLS, EPOCH = 3, 300, 1.7e9
-- names of unnamed kills (below). The user's choice: from this day on, older dungeon runs stay as they are
local NAMES_FROM = "2026-12-30"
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
    local by, items, exact = {}, {}, {}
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
            elseif e.k == "xp" then
                if e.st == "kill" and group == 1 and day >= NAMES_FROM and tostring(e.z):sub(1, 2) == "i:" then
                    exact[name] = exact[name] or {}
                    table.insert(exact[name], e.t)
                end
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
    for name, list in pairs(exact) do out[#out + 1] = "#x\t" .. name .. "\t" .. Times(list) end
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
-- (apart: seconds that the same one may be apart, SAME if not told)
local function More(ours, lists, apart)
    apart = apart or SAME
    local union, more = {}, 0
    for i, t in ipairs(ours) do union[i] = t end
    for _, list in ipairs(lists) do
        table.sort(union)
        local j, new = 1, {}
        for _, t in ipairs(list) do
            while union[j] and union[j] < t - apart do j = j + 1 end
            if union[j] and union[j] <= t + apart then j = j + 1 else new[#new + 1] = t end
        end
        for _, t in ipairs(new) do union[#union + 1] = t end
        more = more + #new
    end
    return more
end
Drops.More = More   -- (tests)
function Drops.TextOf(day) return Own(day)[1] end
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
        -- a kill named by its corpse has the time of another kill of the last minutes: the same NPC
        -- within KILLS seconds is the same kill, but never fewer kills than corpses with coins
        local corpses = More(me[4], coins)
        Into(out, name, k + math.max(More(me[2], kills, KILLS), #me[4] + corpses - #me[2]), 0, mt + corpses)
    end
    return out
end

local cache, fresh, sum = {}, {}, nil   -- [day] = its extra; is it up to date; all of them with the older days

---------------------------------------------------------------------------
-- Names for the kills in instances
---------------------------------------------------------------------------
-- Inside an instance the game hides who died; only the experience line tells. Without experience a
-- name comes from a looted corpse, which doesn't tell which kill it was (the oldest unnamed one gets
-- it): such a name is a guess. The experience lines of the accounts that get experience name the
-- kills by their second, guesses included.
-- { { n = NPC, t = time }, ... }, { [NPC] = how many this account tells itself }: a kill told by two accounts (by one, if no other one tells any)
local function TeamNames(day)
    local by, tellers = {}, 0   -- [NPC] = { { time, teller }, ... }
    local told = {}   -- [NPC] = how many this account tells itself
    local function Teller(text, ours)
        local any
        for name, times in (text or ""):gmatch("#x\t([^\t\n]+)\t([^\n]*)") do
            if not any then any, tellers = true, tellers + 1 end
            by[name] = by[name] or {}
            local list = FromTimes(times)
            if ours then told[name] = #list end
            for _, t in ipairs(list) do table.insert(by[name], { t, tellers }) end
        end
    end
    Teller(Own(day)[1], true)
    for _, days in pairs(DB().td) do Teller(days[day]) end
    local out = {}
    for name, list in pairs(by) do
        table.sort(list, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[2] < b[2] end)
        local i = 1
        while i <= #list do
            local start, count = list[i][1], {}
            while list[i] and list[i][1] - start <= SAME do count[list[i][2]] = (count[list[i][2]] or 0) + 1 i = i + 1 end
            local n = {}
            for _, c in pairs(count) do n[#n + 1] = c end
            table.sort(n, function(a, b) return a > b end)
            for _ = 1, n[tellers > 1 and 2 or 1] or 0 do out[#out + 1] = { n = name, t = start } end
        end
    end
    table.sort(out, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.n < b.n end)
    return out, told
end
-- the nearest one of a list (sorted by time) within some seconds that fits
local function Nearest(list, t, within, fits)
    local lo, hi = 1, #list + 1
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if list[mid].t < t - within then lo = mid + 1 else hi = mid end
    end
    local best
    for i = lo, #list do
        local e = list[i]
        if e.t > t + within then break end
        if (not best or math.abs(e.t - t) < math.abs(best.t - t)) and fits(e) then best = e end
    end
    return best
end
local UNKNOWN = "(unknown NPC)"
local function State(day)
    local out = { Own(day)[2] }
    for acc, days in pairs(DB().td) do if days[day] then out[#out + 1] = acc .. Check(days[day]) end end
    table.sort(out)
    return table.concat(out, " ")
end
-- names this account's kills of a day; returns how many changed
function Drops.NameKills(day)
    if day < NAMES_FROM then return 0 end
    local done = DB().named or {}   -- [day] = the data it was done with
    DB().named = done
    if done[day] == State(day) then return 0 end
    local team, ownTold = TeamNames(day)
    local mine, ids, count, told, fixed = {}, {}, {}, {}, 0
    for _, e in ipairs(#team > 0 and Ledger.KillsOf(day) or {}) do
        if e.g ~= "s" and e.st ~= "dungeon boss" and tostring(e.z):sub(1, 2) == "i:" then
            e.n = e.n or UNKNOWN
            mine[#mine + 1] = e
            ids[e.n], count[e.n] = ids[e.n] or e.s, (count[e.n] or 0) + 1
        end
    end
    table.sort(mine, function(a, b) return a.t < b.t end)
    local function Rename(e, name)
        count[e.n], count[name] = (count[e.n] or 1) - 1, (count[name] or 0) + 1
        fixed = fixed + 1
        Ledger.RenameKill(e, name, ids[name])
    end
    for _, x in ipairs(team) do
        told[x.n] = (told[x.n] or 0) + 1
        if Ledger.KindOf(x.n, "normal") == "dungeon boss" then x.done = true end
    end
    -- the kills with the right name already, then the others of that moment (a kill can be counted some
    -- seconds late): the unnamed ones first, of the same kind if possible
    local function Pass(within, fits)
        for _, x in ipairs(team) do
            local e = not x.done and Nearest(mine, x.t, within, function(e) return not e.right and fits(e, x) end)
            if e then
                x.done, e.right = true, true
                if e.n ~= x.n then Rename(e, x.n) end
            end
        end
    end
    local function Same(e, x) return e.n == x.n end
    for _, within in ipairs({ SAME, 12 }) do
        Pass(within, Same)
        Pass(within, function(e, x) return e.n == UNKNOWN and e.st == Ledger.KindOf(x.n, "normal", nil, e.z) end)
        Pass(within, function(e) return e.n == UNKNOWN and e.st == "normal" end)
        Pass(within, function() return true end)
    end
    -- what is left had no experience (a critter, a summoned NPC): a guessed name that is one too many,
    -- or that no corpse and nobody's experience line knows, goes
    local looted = {}
    for _, e in ipairs(#team > 0 and Ledger.DayEvents(day, { "\tcorpse\t" }) or {}) do looted[(e.k == "loot" and e.r or e.n) or ""] = true end
    for _, days in pairs(DB().td) do
        for name, x in pairs(#team > 0 and Read(days[day]) or {}) do if x.m > 0 or next(x.i) then looted[name] = true end end
    end
    for _, e in ipairs(mine) do
        if not e.right and e.n ~= UNKNOWN and ((told[e.n] and count[e.n] > told[e.n]) or (not told[e.n] and not e.s and not looted[e.n]))
            and count[e.n] > (ownTold[e.n] or 0) and Nearest(team, e.t, 120, function() return true end) then
            Rename(e, UNKNOWN)
        end
    end
    Ledger.NameReps(day)
    if fixed > 0 then own[day], fresh[day], sum = nil, nil, nil end
    done[day] = State(day)
    return fixed
end
function Drops.NameAll()
    local n = 0
    for _, day in ipairs(Ledger.Days()) do n = n + Drops.NameKills(day) if day >= NAMES_FROM then Ledger.NameReps(day) end end
    if n > 0 then ns.Debug("ledger: %d kills got their name from the team's experience lines", n) ns.Fire("LEDGER_IMPORTED") end
    return n
end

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
    if open < asked then DB().tdAt = time() Drops.NameAll() end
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
