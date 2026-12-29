-- MMT next: what the ledger's events don't say - the characters and accounts of the
-- team, their gold, craft cooldowns, instance limit and mails. The core's own record, so
-- it works without the old Statistics module. Modules read it as MMT.Data.
--
-- Saved in MMTLedgerDB.roster:
--   chars[key] = { class, g = gold, r = Undermine Reals, seen, ccKnown,
--                  days = { [date] = gold at the end of the day },
--                  flow = { [date] = { e = earned, s = spent } } }   this account's characters
--   accounts[id] = the other accounts as they sent themselves (STA), kept while offline
--   members[key] = account id      levels[key] = the last known level
--   deleted[key] = time            characters deleted (60 days)
--   name / custom                  this account's name: automatic / renamed
--   guilds[guild] = { m = gold, at, by, days }
--   cd[key] = { t, cd = { [type] = ready at (0 = ready) }, made }     craft cooldowns
--   hist = { { t, k = key, ty = type, m = made, a = account }, ... }  every use, one year
--
-- Team messages: the same as Statistics', so both understand each other whichever of
-- them runs. While Statistics runs here it sends them, else the core does:
--   STA:<packed account>  STQ  SCX:<time>:<key>  SCD:... SCH:... SCQ (craft cooldowns)

local _, ns = ...
local Ledger = ns.Ledger
local Safe, IsSecret = ns.Safe, ns.IsSecret
local Data = {}
ns.Data = Data

local DAYS, SHARE_DAYS, DELETE_KEEP, NAME_MAX = 60, 31, 60 * 86400, 16
local function Plain(v) if v == nil or IsSecret(v) then return nil end return v end
local function Me() return ns.PlayerFull() end
local function Today(t) return date("%Y-%m-%d", t or time()) end
local function Noon() local t = date("*t") return time({ year = t.year, month = t.month, day = t.day, hour = 12 }) end
local function DayBefore(n) return date("%Y-%m-%d", Noon() - n * 86400) end
local function InFight() return Plain(Safe(UnitAffectingCombat, "player")) and true or false end

local function R()
    local d = Ledger.DB()
    d.roster = d.roster or {}
    local r = d.roster
    for _, k in ipairs({ "chars", "accounts", "members", "levels", "deleted", "guilds", "cd", "hist" }) do r[k] = r[k] or {} end
    return r
end
Data.Roster = R
local function Own() return Ledger.DB().acc end
local function Char(key)
    key = key or Me()
    if not key then return nil end
    local chars = R().chars
    local c = chars[key] or {}
    chars[key] = c
    c.days, c.flow = c.days or {}, c.flow or {}
    return c
end
Data.Char = Char
local changed = ns.Coalesce(function() ns.Fire("DASHBOARD_CHANGED") end, 0.3)
local function Prune(t, first) for day in pairs(t) do if day < first then t[day] = nil end end end

---------------------------------------------------------------------------
-- Settings. While the old module runs its setting counts (one place), else the core's
-- (MMTDB.next.track, account-wide). What shows on the screen (question, chat line, alert) is
-- off there until switched on in the Dashboard's Quick Settings.
---------------------------------------------------------------------------
local DEFAULTS = { money = "SHORT", askSameInstance = false, instanceNotes = false, craftCDAlert = false, hideGreyMissing = true }
local MODULE = { hideGreyMissing = "QuestTracker" }
local function Setting(key)
    local name = MODULE[key] or "Statistics"
    if Ledger.ModuleOn(name) then return ns.modules[name].db end
    MMTDB.next = MMTDB.next or {}
    MMTDB.next.track = MMTDB.next.track or {}
    return MMTDB.next.track
end
function Data.Get(key)
    local v = Setting(key)[key]
    if v == nil then return DEFAULTS[key] end
    return v
end
function Data.Set(key, v)
    if type(v) ~= "string" then v = v and true or false end
    Setting(key)[key] = v
end

---------------------------------------------------------------------------
-- Accounts and their names: "WoW1", "WoW2", ... Every client works them out the same way
-- from what the accounts claim: renamed ones first, then by id; each keeps its name while
-- that is free, else takes the lowest free one.
---------------------------------------------------------------------------
local function Names()
    local r, own = R(), Own()
    local list = { { id = own, nm = r.custom or r.name, nmc = r.custom and true } }
    for id, a in pairs(r.accounts) do
        if id ~= own and type(a.nm) == "string" and a.nm ~= "" then list[#list + 1] = { id = id, nm = a.nm, nmc = a.nmc } end
    end
    table.sort(list, function(a, b)
        if (a.nmc and 1 or 0) ~= (b.nmc and 1 or 0) then return a.nmc and true or false end
        return a.id < b.id
    end)
    local used, names = {}, {}
    for _, e in ipairs(list) do
        local name = e.nm
        if not e.nmc and (type(name) ~= "string" or name == "" or used[name:lower()]) then
            local n = 1
            while used["wow" .. n] do n = n + 1 end
            name = "WoW" .. n
        end
        names[e.id] = name
        used[name:lower()] = true
    end
    return names
end
local SendSoon   -- (below)
-- this account's name, whether it was renamed
function Data.AccountName()
    local r = R()
    if Ledger.ModuleOn("Statistics") and ns.StatsDashboard then   -- (one name in both)
        local name, custom = ns.StatsDashboard.AccountName()
        if type(name) == "string" then
            r.custom = custom and name or nil
            if not custom then r.name = name end
            return name, custom
        end
    end
    if type(r.custom) == "string" and r.custom ~= "" then return r.custom, true end
    local name = Names()[Own()]
    if r.name ~= name then
        r.name = name
        SendSoon(true)
    end
    return name, false
end
function Data.SetAccountName(text)   -- "" = the automatic name again
    text = type(text) == "string" and text:gsub("|", ""):match("^%s*(.-)%s*$") or ""
    text = text:sub(1, NAME_MAX)
    R().custom = text ~= "" and text or nil
    local S = Ledger.StatsStore()
    S.accountNameCustom = R().custom
    if Ledger.ModuleOn("Statistics") and ns.StatsDashboard then ns.StatsDashboard.SetAccountName(text) else SendSoon(true) end
    ns.Fire("DASHBOARD_CHANGED")
end
-- an account's plain name; nil: unknown account
function Data.AccountNameOf(id)
    if id == Own() then return (Data.AccountName()) end
    local a = R().accounts[id]
    if not a then return nil end
    return type(a.nm) == "string" and a.nm ~= "" and Names()[id] or "Account of " .. (a.owner and ns.ShownName(a.owner) or "?")
end
function Data.AccountId() return Own() end
-- all accounts: this one first, then by name
function Data.AccountIds()
    local own, ids = Own(), {}
    for id in pairs(R().accounts) do if id ~= own then ids[#ids + 1] = id end end
    table.sort(ids, function(a, b)
        local x, y = Data.AccountNameOf(a), Data.AccountNameOf(b)
        if x ~= y then return x < y end
        return a < b
    end)
    table.insert(ids, 1, own)
    return ids
end
-- the account a character is on: name, whether it is this one, its id; nil: unknown
function Data.AccountOfChar(key)
    local r, own = R(), Own()
    if ns.IsSelf(key) or r.chars[key] then return Data.AccountName(), true, own end
    for id, a in pairs(r.accounts) do if a.chars and a.chars[key] then return Data.AccountNameOf(id), false, id end end
    local id = r.members[key]
    if id and r.accounts[id] then return Data.AccountNameOf(id), false, id end
end
function Data.ClassOf(key)
    local r = R()
    if r.chars[key] and r.chars[key].class then return r.chars[key].class end
    for _, a in pairs(r.accounts) do
        local c = a.chars and a.chars[key]
        if c and type(c.c) == "string" and c.c ~= "" then return c.c end
    end
end
-- a character's level (the last known one while offline)
function Data.LevelOf(key)
    if ns.IsSelf(key) then return tonumber(Plain(Safe(UnitLevel, "player"))) end
    local s = ns.status and ns.status[key]
    if s and (tonumber(s.level) or 0) > 0 then return s.level end
    return R().levels[key]
end
local function KeepLevel(key, level)
    level = tonumber(Plain(level))
    if key and level and level > 0 then R().levels[key] = level end
end
ns.Listen("XP_RECEIVED", function(key, _, s) KeepLevel(key, s and s.level) end)
ns.On("PLAYER_ENTERING_WORLD", function() KeepLevel(Me(), Safe(UnitLevel, "player")) end)
ns.On("PLAYER_LEVEL_UP", function(level) KeepLevel(Me(), level) end)

---------------------------------------------------------------------------
-- Gold of this account's characters: the amount, and earned / spent per day
---------------------------------------------------------------------------
local REAL = 3469   -- Undermine Real
local session = { e = 0, s = 0 }   -- since the login / reload
local last
local function Record()
    local c, money = Char(), tonumber(Plain(Safe(GetMoney)))
    if not c or not money then return end
    local _, class = Safe(UnitClass, "player")
    c.class = Plain(class) or c.class
    local info = C_CurrencyInfo and Safe(C_CurrencyInfo.GetCurrencyInfo, REAL)
    c.g, c.seen, c.r = money, time(), type(info) == "table" and tonumber(Plain(info.quantity)) or c.r
    c.days[Today()] = money
    Prune(c.days, DayBefore(DAYS))
    R().deleted[Me()] = nil
end
ns.On("PLAYER_MONEY", function()
    local now, c = tonumber(Plain(Safe(GetMoney))), Char()
    if not now or not c then return end
    if last and now ~= last then
        local side, n = now > last and "e" or "s", math.abs(now - last)
        session[side] = session[side] + n
        local day = c.flow[Today()] or { e = 0, s = 0 }
        c.flow[Today()] = day
        day[side] = day[side] + n
        Prune(c.flow, DayBefore(DAYS))
    end
    last = now
    Record()
    SendSoon()
    changed()
end)
-- (the money isn't known right after login; at logout the client says 0)
ns.On("PLAYER_ENTERING_WORLD", function()
    C_Timer.After(1, function() last = tonumber(Plain(Safe(GetMoney))) or last end)
    C_Timer.After(3, Record)
end)
ns.On("CURRENCY_DISPLAY_UPDATE", function(id) if id == nil or id == REAL then Record() SendSoon() changed() end end)

local function GuildBank(opened)
    local guild = Plain(Safe(IsInGuild)) and Plain(Safe(GetGuildInfo, "player"))
    local m = tonumber(Plain(Safe(GetGuildBankMoney)))
    if type(guild) ~= "string" or guild == "" or not m or (opened and m == 0) then return end
    local g = R().guilds[guild] or {}
    R().guilds[guild] = g
    g.days = g.days or {}
    g.m, g.at, g.by = m, time(), Me()
    g.days[Today()] = m
    Prune(g.days, DayBefore(DAYS))
    SendSoon()
end
ns.On("GUILDBANK_UPDATE_MONEY", function() GuildBank() end)
ns.On("GUILDBANKFRAME_OPENED", function() C_Timer.After(2, function() GuildBank(true) end) end)

-- { [date] = { e, s } } as text for the team (the last 31 days), and back
local function FlowText(flow)
    local out, first = {}, DayBefore(SHARE_DAYS - 1)
    for day, t in pairs(flow or {}) do
        if day >= first and (t.e > 0 or t.s > 0) then out[#out + 1] = ("%s:%d:%d"):format(day, t.e, t.s) end
    end
    table.sort(out)
    return table.concat(out, ";")
end
local function FlowFrom(text)
    local out = {}
    for day, e, s in text:gmatch("(%d+%-%d+%-%d+):(%d+):(%d+)") do out[day] = { e = tonumber(e), s = tonumber(s) } end
    return out
end
local function Week(flow)
    local e, s, first = 0, 0, DayBefore(6)
    for day, t in pairs(flow or {}) do if day >= first then e, s = e + t.e, s + t.s end end
    return e, s
end
-- this account's earned / spent per day
local function AccountFlow()
    local out = {}
    for _, c in pairs(R().chars) do
        for day, t in pairs(c.flow or {}) do
            local o = out[day] or { e = 0, s = 0 }
            out[day] = o
            o.e, o.s = o.e + t.e, o.s + t.s
        end
    end
    return out
end
-- this account's gold per day (a character's last amount counts on)
local function GoldDays()
    local out = {}
    for _, c in pairs(R().chars) do
        local at, first = nil, DayBefore(DAYS)
        for i = DAYS, 0, -1 do
            local day = DayBefore(i)
            at = (c.days or {})[day] or at
            if at and day > first then out[day] = (out[day] or 0) + at end
        end
    end
    return out
end

Data.GoldDays = GoldDays
-- gold of all known characters (copper), and how many they are
function Data.Gold()
    local total, n = 0, 0
    for _, e in ipairs(Data.GoldByChar()) do total, n = total + e.g, n + 1 end
    return total, n
end
-- { { key, g, r, we, ws = earned / spent in 7 days, class, own, account = name, id, order }, ... }
-- by account (this one first), the richest first
function Data.GoldByChar()
    local out, own, r = {}, Own(), R()
    for i, id in ipairs(Data.AccountIds()) do
        local name = Data.AccountNameOf(id)
        local function Add(key, g, reals, we, ws, class)
            if tonumber(g) then
                out[#out + 1] = { key = key, g = tonumber(g), r = tonumber(reals), we = tonumber(we), ws = tonumber(ws), class = class,
                    own = id == own, account = name, id = id, order = i }
            end
        end
        if id == own then
            for key, c in pairs(r.chars) do local we, ws = Week(c.flow) Add(key, c.g, c.r, we, ws, c.class) end
        else
            for key, c in pairs(r.accounts[id].chars or {}) do Add(key, c.g, c.r, c.we, c.ws, c.c) end
        end
    end
    table.sort(out, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        if a.g ~= b.g then return a.g > b.g end
        return a.key < b.key
    end)
    return out
end
-- { first = first day kept, accounts = { { id, name, own, days = { [date] = { e, s } } }, ... },
--   chars = { { key, id, days (nil: not sent), we, ws, se, ss = its current session }, ... } }
function Data.FlowData()
    local own, r = Own(), R()
    local out = { first = DayBefore(DAYS - 1), accounts = {}, chars = {} }
    for _, id in ipairs(Data.AccountIds()) do
        local a = r.accounts[id]
        out.accounts[#out.accounts + 1] = { id = id, name = Data.AccountNameOf(id), own = id == own,
            days = id == own and AccountFlow() or a and type(a.flow) == "table" and a.flow.days or {} }
        if id == own then
            for key, c in pairs(r.chars) do
                local e = { key = key, id = id, days = c.flow or {} }
                e.we, e.ws = Week(c.flow)
                if ns.IsSelf(key) then e.se, e.ss = session.e, session.s end
                out.chars[#out.chars + 1] = e
            end
        else
            for key, c in pairs(a and a.chars or {}) do
                local e = { key = key, id = id, we = tonumber(c.we), ws = tonumber(c.ws) }
                if type(c.fd) == "string" then e.days = FlowFrom(c.fd) end
                if ns.IsOnline(key) then e.se, e.ss = tonumber(c.se), tonumber(c.ss) end
                out.chars[#out.chars + 1] = e
            end
        end
    end
    return out
end
-- the guild banks known, the newest record of each: { { name, m, at, by, days }, ... }
function Data.GuildBanks()
    local by, out, r = {}, {}, R()
    local function Take(list)
        for name, g in pairs(type(list) == "table" and list or {}) do
            if type(g) == "table" and tonumber(g.m) and (not by[name] or (g.at or 0) > (by[name].at or 0)) then
                by[name] = { name = name, m = g.m, at = g.at, by = g.by, days = type(g.days) == "table" and g.days or {} }
            end
        end
    end
    Take(r.guilds)
    for _, a in pairs(r.accounts) do Take(a.guilds) end
    for _, g in pairs(by) do out[#out + 1] = g end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
-- mails of the other accounts' characters: { [key] = { n, at } } (this account: MMT.MailCounts)
function Data.OtherMail()
    local out = {}
    for id, a in pairs(R().accounts) do
        if id ~= Own() then for key, c in pairs(a.chars or {}) do if tonumber(c.m) then out[key] = { n = c.m, at = c.ma } end end end
    end
    return out
end
-- copper as text (setting "money": SHORT 5g 32s 1c | GOLD 5g | COINS icons)
function Data.Money(copper)
    if not copper then return "-" end
    copper = math.floor(copper)
    local style = Data.Get("money")
    if style == "COINS" then
        local coins = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
        local text = coins and Plain(Safe(coins, copper))
        if type(text) == "string" then return text end
    end
    local g = math.floor(copper / 10000)
    if style == "GOLD" then return ("%dg"):format(g) end
    return ("%dg %ds %dc"):format(g, math.floor(copper / 100) % 100, copper % 100)
end
-- how many instances may be entered per hour, and those entered in the last hour: { { enter, name, key }, ... }
function Data.Instances()
    local out = {}
    for i, e in ipairs(Ledger.Entries()) do out[i] = { enter = e.t, name = e.n, key = e.c } end
    return Ledger.PER_HOUR, out
end

---------------------------------------------------------------------------
-- Deleting a character that no longer exists: on every client; one that was offline
-- hears it with the next account summary. Seen again after it, the character is back.
---------------------------------------------------------------------------
local function Drop(key)
    local r = R()
    r.chars[key], r.cd[key], r.members[key], r.levels[key] = nil, nil, nil, nil
    for _, a in pairs(r.accounts) do if a.chars then a.chars[key] = nil end end
    if MMTDB.mailCount then MMTDB.mailCount[key] = nil end
    if ns.Inventory then ns.Inventory.Forget(key) end
end
local function Deletions(list)
    if type(list) ~= "table" then return end
    local r, any = R(), false
    for key, at in pairs(list) do
        at = tonumber(at)
        if type(key) == "string" and at and at > time() - DELETE_KEEP and key ~= Me() and (r.deleted[key] or 0) < at
            and not (r.chars[key] and (r.chars[key].seen or 0) > at) then
            r.deleted[key] = at
            Drop(key)
            any = true
        end
    end
    if any then changed() end
end
function Data.CannotDelete(key)   -- why not, or nil
    if ns.IsSelf(key) then return "This is the character you are playing." end
    if #ns.ProfilesOf(key) > 0 then return "It is in a profile: remove it from the team first." end
end
function Data.DeleteChar(key)
    local why = Data.CannotDelete(key)
    if why then return false, why end
    local at = time()
    if Ledger.ModuleOn("Statistics") and ns.StatsDashboard then
        ns.StatsDashboard.DeleteChar(key)   -- (tells the team)
    else
        ns.SendToTeam(("SCX:%d:%s"):format(at, key), true, "NORMAL")
        SendSoon()
    end
    Deletions({ [key] = at })
    return true
end

---------------------------------------------------------------------------
-- The account summary. Never in combat; a change goes out after at most 5 minutes, an
-- answer sooner. A switched-off "share" of Statistics is respected.
---------------------------------------------------------------------------
local EVERY, ANSWER = 300, 20
local dirty, wanted, sentAt, timer, timerAt = false, false, -math.huge, nil, 0
local function Sends()   -- is it the core's turn to send?
    if Ledger.ModuleOn("Statistics", "share") then return false end
    local m = ns.modules and ns.modules.Statistics
    return not (m and m.db and m.db.share == false)
end
local OwnCooldowns, OwnHistory, TakeCooldowns, TakeHistory   -- (below)
function Data.Summary()
    local r, chars, mail = R(), {}, ns.MailCounts and ns.MailCounts() or {}
    for key, c in pairs(r.chars) do
        local we, ws = Week(c.flow)
        local m = mail[key]
        chars[key] = { c = c.class, g = c.g, r = c.r, we = we, ws = ws, s = c.seen, m = m and m.n, ma = m and m.at, fd = FlowText(c.flow) }
    end
    local me = chars[Me() or ""]
    if me then me.se, me.ss = session.e, session.s end
    local name, custom = Data.AccountName()
    return { id = Own(), chars = chars, days = GoldDays(), flow = { days = AccountFlow() }, gb = r.guilds, nm = name, nmc = custom or nil,
        cc = OwnCooldowns(), ch = OwnHistory(), del = next(r.deleted) and r.deleted or nil }
end
local function Check()
    if not (dirty or wanted) or not Sends() or not Me() then return end
    local wait = InFight() and 10 or sentAt + (wanted and ANSWER or EVERY) - GetTime()
    if wait > 0 then
        if timer and timerAt > GetTime() and timerAt <= GetTime() + wait then return end
        if timer then timer:Cancel() end
        timerAt = GetTime() + wait
        timer = C_Timer.NewTimer(wait, function() timer = nil Check() end)
        return
    end
    dirty, wanted, sentAt = false, false, GetTime()
    ns.SendLong("STA:" .. ns.Pack(ns.Serialize(Data.Summary())))
end
function SendSoon(answer)
    if answer then wanted = true else dirty = true end
    C_Timer.After(answer and 2 or 5, Check)
end
local function Ask()
    if not Sends() then return end
    ns.SendToTeam("STQ", true, "NORMAL")
    SendSoon(true)
end
ns.On("PLAYER_LOGIN", function()
    C_Timer.After(9, Ask)
    -- the old Statistics may have changed something on its own
    if C_Timer.NewTicker then C_Timer.NewTicker(60, function() Data.PullStatistics() end) end
end)
ns.On("GROUP_JOINED", function() C_Timer.After(20, Ask) end)
ns.On("MAIL_CLOSED", function() SendSoon() end)

-- what the old module decides on its own while both run: a new account id (copied saved
-- variables), characters deleted in its window
function Data.PullStatistics()
    local S, d = Ledger.StatsStore(), Ledger.DB()
    if type(S.accountId) == "string" and S.accountId ~= d.acc then d.acc = S.accountId changed() end
    if type(S.deletedChars) == "table" then Deletions(S.deletedChars) end
end

local function Account(key, t)
    if type(t) ~= "table" or type(t.id) ~= "string" then return end
    local r, own = R(), Own()
    if t.id == own then
        -- another client with our id: its saved variables were copied. The later name takes a
        -- new one (Statistics does it while it runs: PullStatistics)
        local me = Me()
        if me and me > key and not Ledger.ModuleOn("Statistics") then
            local new
            repeat new = ("%04x%04x"):format(math.random(0, 0xffff), math.random(0, 0xffff)) until new ~= own
            Ledger.DB().acc = new
            Ledger.StatsStore().accountId = new
            for k in pairs(r.chars) do if k ~= me then r.chars[k] = nil end end
            r.name = nil
            SendSoon(true)
        end
        return
    end
    Deletions(t.del)
    local chars = {}
    for k, c in pairs(type(t.chars) == "table" and t.chars or {}) do
        if type(k) == "string" and type(c) == "table" then
            local gone = r.deleted[k]
            if gone and (tonumber(c.s) or 0) > gone then r.deleted[k], gone = nil, nil end
            if not gone then chars[k] = c end
        end
    end
    r.members[key] = t.id
    r.accounts[t.id] = { id = t.id, owner = key, at = time(), chars = chars,
        days = type(t.days) == "table" and t.days or {},
        flow = type(t.flow) == "table" and { days = type(t.flow.days) == "table" and t.flow.days or {} } or nil,
        guilds = type(t.gb) == "table" and t.gb or nil,
        nm = type(t.nm) == "string" and t.nm:sub(1, NAME_MAX) or nil, nmc = t.nmc and true or nil }
    Data.AccountName()   -- (ours may have to move)
    TakeCooldowns(t.cc)
    TakeHistory(t.ch, t.id)
    changed()
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or ns.IsSelf(key) then return end
    if text == "STQ" then if Sends() then SendSoon(true) end return end
    local at, name = text:match("^SCX:(%d+):(.+)$")
    if at then Deletions({ [name] = at }) return end
    local body = text:match("^STA:(.*)$")
    if body then
        local plain = ns.Unpack(body)
        Account(key, plain and ns.Deserialize(plain))
    end
end)

do
---------------------------------------------------------------------------
-- Craft cooldowns: Transmute (Arcanite and the essence transmutes share one), Mooncloth and
-- the Salt Shaker. Read after login, every hour and after one is used, out of combat. The
-- game tells the time left; kept is when it is ready.
---------------------------------------------------------------------------
local TYPES = { "Transmute", "Mooncloth", "Salt Shaker" }
local PROFESSION = { Transmute = "Alchemy", Mooncloth = "Tailoring", ["Salt Shaker"] = "Leatherworking" }
local LINE = { [171] = "Alchemy", [197] = "Tailoring", [165] = "Leatherworking" }
local SPELLS = { Transmute = { 17187, 17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566 }, Mooncloth = { 18560 } }
local SHAKER = 15846
local MADE = { Mooncloth = "Mooncloth", ["Salt Shaker"] = "Refined Deeprock Salt" }
local DURATION = { Transmute = 47 * 3600, Mooncloth = 95 * 3600, ["Salt Shaker"] = 71 * 3600 }
local MIN_CD, KEEP, MAX, SHARE = 60, 365 * 86400, 1000, 300
local WRAP = 2 ^ 32 / 1000   -- a long cooldown's start can come wrapped (then it lies in the future)
local lastCast, spellType = {}, {}
for kind, ids in pairs(SPELLS) do for _, id in ipairs(ids) do spellType[id] = kind end end
local Changed = ns.Coalesce(function() ns.Fire("CRAFT_CD_CHANGED") end, 0.2)

local function Left(start, duration)
    start, duration = tonumber(Plain(start)), tonumber(Plain(duration))
    if not start or not duration then return nil end
    if start <= 0 or duration <= MIN_CD then return 0 end
    while start > GetTime() + 1 do start = start - WRAP end
    return math.min(duration, math.max(0, start + duration - GetTime()))
end
local function SpellLeft(id)
    if C_Spell and C_Spell.GetSpellCooldown then
        local info = Safe(C_Spell.GetSpellCooldown, id)
        if type(info) == "table" then return Left(info.startTime, info.duration) end
    elseif GetSpellCooldown then return Left(Safe(GetSpellCooldown, id)) end
end
local function Knows(id)
    return Plain(IsPlayerSpell and Safe(IsPlayerSpell, id)) or Plain(IsSpellKnown and Safe(IsSpellKnown, id)) or false
end
local function Professions()   -- { [name] = true } of the three
    local out = {}
    if GetProfessions and GetProfessionInfo then
        local list = { Safe(GetProfessions) }
        for i = 1, 6 do
            if Plain(list[i]) then
                local r = { pcall(GetProfessionInfo, list[i]) }
                if r[1] then out[LINE[Plain(r[8])] or Plain(r[2]) or "?"] = true end
            end
        end
    end
    if GetNumSkillLines and GetSkillLineInfo then
        for i = 1, tonumber(Plain(Safe(GetNumSkillLines))) or 0 do
            local ok, name, header = pcall(GetSkillLineInfo, i)
            if ok and not header and Plain(name) then out[name] = true end
        end
    end
    return out
end
local function ReadNow()
    local c = Char()
    if not c then return nil end
    c.ccKnown = c.ccKnown or {}
    local profs, out = Professions(), {}
    for _, kind in ipairs(TYPES) do
        if profs[PROFESSION[kind]] then
            local left, known
            if kind == "Salt Shaker" then
                local count = C_Item and C_Item.GetItemCount or GetItemCount
                known = (tonumber(Plain(Safe(count, SHAKER, true))) or 0) > 0
                if known and C_Container and C_Container.GetItemCooldown then left = Left(Safe(C_Container.GetItemCooldown, SHAKER)) end
            else
                known = c.ccKnown[kind]
                for _, id in ipairs(SPELLS[kind]) do
                    local l = SpellLeft(id)
                    if Knows(id) then known = true end
                    if l and l > 0 then left, known = math.max(left or 0, l), true elseif l == 0 and not left then left = 0 end
                end
                if known then c.ccKnown[kind] = true end
            end
            if known and left then out[kind] = left > 0 and math.floor(time() + left + 0.5) or 0 end
        end
    end
    return out
end

local function Same(a, b) return a.k == b.k and a.ty == b.ty and math.abs((a.t or 0) - (b.t or 0)) < 900 end
local function Remember(e)
    if type(e) ~= "table" or type(e.k) ~= "string" or not PROFESSION[e.ty] or not tonumber(e.t) then return false end
    local h = R().hist
    for i = #h, 1, -1 do
        if Same(h[i], e) then
            if e.m and not h[i].m then h[i].m = e.m return true end
            return false
        end
    end
    h[#h + 1] = { t = tonumber(e.t), k = e.k, ty = e.ty, m = e.m, a = e.a }
    table.sort(h, function(a, b) return a.t < b.t end)
    while #h > 0 and (h[1].t < time() - KEEP or #h > MAX) do table.remove(h, 1) end
    return true
end
function TakeHistory(list, account)
    local any = false
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" and Remember({ t = e.t, k = e.k, ty = e.ty, m = e.m, a = e.a or account }) then any = true end
    end
    if any then Changed() end
end
Data.TakeHistory = TakeHistory
function OwnHistory()
    local out, own = {}, Own()
    for _, e in ipairs(R().hist) do if e.a == own then out[#out + 1] = e end end
    while #out > SHARE do table.remove(out, 1) end
    return out
end
-- { [key] = { t, cd, made } } of an account summary: kept where newer
function TakeCooldowns(list)
    local r, any = R(), false
    for key, e in pairs(type(list) == "table" and list or {}) do
        if type(key) == "string" and type(e) == "table" and type(e.cd) == "table" and tonumber(e.t)
            and not (r.deleted[key] and e.t <= r.deleted[key]) and (not r.cd[key] or (r.cd[key].t or 0) < e.t) then
            r.cd[key] = { t = e.t, cd = e.cd, made = type(e.made) == "table" and e.made or nil }
            any = true
        end
    end
    if any then Changed() end
end
Data.TakeCooldowns = TakeCooldowns
function OwnCooldowns()
    local out, r = {}, R()
    for key, e in pairs(r.cd) do if r.chars[key] then out[key] = e end end
    return out
end

local function CoreSends() return not Ledger.ModuleOn("Statistics", "trackCraftCD") end
local lastSent
local function Send(force)
    local e = Me() and R().cd[Me()]
    if not e or not CoreSends() then return end
    local parts = {}
    for _, kind in ipairs(TYPES) do
        if e.cd[kind] then
            local made = e.made and e.made[kind]
            parts[#parts + 1] = kind .. "=" .. e.cd[kind] .. (made and ("/" .. made:gsub("[;=/:]", "")) or "")
        end
    end
    local body = table.concat(parts, ";")
    if body == lastSent and not force then return end
    lastSent = body
    ns.SendToTeam(("SCD:%d:%s"):format(e.t, body), true, "BULK")
end
local function Read(share)
    if InCombatLockdown and InCombatLockdown() then return end
    local cd, key, now = ReadNow(), Me(), time()
    if not (cd and key) then return end
    local old, made = R().cd[key], {}
    -- (the time left varies by a second or two: the same cooldown, nothing new to send)
    for kind, at in pairs(cd) do
        local before = old and old.cd and old.cd[kind]
        if at > 0 and before and math.abs(at - before) <= 5 then cd[kind] = before end
    end
    for kind, at in pairs(cd) do
        local before, cast = old and old.cd and old.cd[kind], lastCast[kind]
        if cast and now - cast.t > 300 then cast = nil end
        -- a use: the cooldown runs now and didn't before (or ran to an earlier time)
        if at > 0 and ((before and (before == 0 or before < now or at > before + 600)) or (not before and cast)) then
            made[kind] = cast and cast.made or MADE[kind]
            local e = { t = cast and cast.t or math.max(at - DURATION[kind], now - 3600), k = key, ty = kind, m = made[kind], a = Own() }
            if Remember(e) and CoreSends() then
                ns.SendToTeam(("SCH:%d:%s:%s"):format(e.t, kind, ((e.m or ""):gsub(":", ""))), true, "BULK")
            end
            lastCast[kind] = nil
        elseif at > 0 and old and old.made then made[kind] = old.made[kind] end
    end
    R().cd[key] = { t = now, cd = cd, made = next(made) and made or nil }
    Send(share)
    Changed()
end
ns.On("PLAYER_ENTERING_WORLD", function()
    C_Timer.After(8, function()
        Read(true)
        if CoreSends() then ns.SendToTeam("SCQ", true, "BULK") end
    end)
end)
ns.On("PLAYER_LOGIN", function() if C_Timer.NewTicker then C_Timer.NewTicker(3600, function() Read(true) end) end end)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, id)
    if unit ~= "player" then return end
    id = Plain(id)
    local kind = id and spellType[id]
    if not kind then return end
    local name = Plain(C_Spell and C_Spell.GetSpellName and Safe(C_Spell.GetSpellName, id) or GetSpellInfo and Safe(GetSpellInfo, id))
    lastCast[kind] = { t = time(), made = type(name) == "string" and (name:match("^[^:]+:%s*(.+)$") or name) or nil }
    C_Timer.After(1, function() Read() end)
end)
local soon
ns.On("BAG_UPDATE_COOLDOWN", function()
    if soon then return end
    soon = true
    C_Timer.After(2, function() soon = nil Read() end)
end)
-- the recipes the profession window shows as learned
ns.On("TRADE_SKILL_SHOW", function()
    C_Timer.After(1, function()
        local c, T = Char(), C_TradeSkillUI
        if c and T and T.GetRecipeInfo then
            for id, kind in pairs(spellType) do
                local info = Safe(T.GetRecipeInfo, id)
                if type(info) == "table" and Plain(info.learned) then c.ccKnown = c.ccKnown or {} c.ccKnown[kind] = true end
            end
        end
        Read()
    end)
end)
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or ns.IsSelf(key) then return end
    if text == "SCQ" then Send(true) return end
    local ht, kind, m = text:match("^SCH:(%d+):([^:]+):(.*)$")
    if ht then
        if Remember({ t = tonumber(ht), k = key, ty = kind, m = m ~= "" and m or nil, a = R().members[key] }) then Changed() end
        return
    end
    local t, body = text:match("^SCD:(%d+):(.*)$")
    if not t then return end
    local cd, made = {}, {}
    for part in body:gmatch("[^;]+") do
        local k, v, what = part:match("^([^=]+)=(%d+)/?(.*)$")
        if k and PROFESSION[k] then
            cd[k] = tonumber(v)
            if what ~= "" then made[k] = what end
        end
    end
    TakeCooldowns({ [key] = { t = tonumber(t), cd = cd, made = next(made) and made or nil } })
end)

-- every known cooldown: { { key, type, readyAt (0 = ready), t = read, made }, ... }, ready first
function Data.CraftCooldowns()
    local list, now = {}, time()
    for key, e in pairs(R().cd) do
        for kind, at in pairs(e.cd or {}) do
            list[#list + 1] = { key = key, type = kind, readyAt = at > now and at or 0, t = e.t, made = e.made and e.made[kind] }
        end
    end
    table.sort(list, function(a, b)
        if a.readyAt ~= b.readyAt then return a.readyAt < b.readyAt end
        if a.key ~= b.key then return a.key < b.key end
        return a.type < b.type
    end)
    return list
end
-- every use, newest first: { { t, key, type, made, account = name, id, own }, ... }
function Data.CraftHistory()
    local out, own, h = {}, Own(), R().hist
    for i = #h, 1, -1 do
        local e = h[i]
        out[#out + 1] = { t = e.t, key = e.k, type = e.ty, made = e.m, id = e.a, account = e.a and Data.AccountNameOf(e.a) or nil, own = e.a == own }
    end
    return out
end

-- "<type> is ready on <name>" (option, off by default; Statistics' own while it runs): the FTL
-- leader's client for the whole team, else every client for its own character, once each
local function Here(key)
    local leader = ns.FTLLeader and ns.FTLLeader()
    if leader and ns.IsOnline(leader) then return ns.IsFTLLeader(Me()) end
    return ns.IsSelf(key)
end
local function Alerts()
    if Ledger.ModuleOn("Statistics") or not Data.Get("craftCDAlert") then return end
    local r, now = R(), time()
    r.told = r.told or {}
    for key, e in pairs(r.cd) do
        for kind, at in pairs(e.cd or {}) do
            local id = key .. "|" .. kind
            if at > now then r.told[id] = nil
            elseif not r.told[id] and Here(key) then
                r.told[id] = true
                local text = ("%s is ready on %s."):format(kind, ns.ShownName(key))
                ns.Print("%s", text)
                if RaidNotice_AddMessage and RaidWarningFrame then
                    pcall(RaidNotice_AddMessage, RaidWarningFrame, text, ChatTypeInfo and ChatTypeInfo.RAID_WARNING)
                end
            end
        end
    end
end
if C_Timer.NewTicker then C_Timer.NewTicker(60, function() if ns.ready then Alerts() end end) end
end

---------------------------------------------------------------------------
-- Profession skill-ups, kept for good (MMTLedgerDB.prof[key].hist, as Statistics kept them):
-- { { h = the hour, lv, p = profession, s = rank before, e = rank after, n = skill-ups,
-- g1 / g2 = gold at the first / last one }, ... }; prof[key].cur[profession] = { r = rank, m =
-- highest possible, k = "P" primary | "S" secondary }: the professions now
---------------------------------------------------------------------------
Ledger.Listen(function(e)
    local rank = tonumber(e.s)
    if e.k ~= "prof" or e.im or not rank or not e.n then return end
    local d = Ledger.DB()
    d.prof = d.prof or {}
    d.prof[e.c] = d.prof[e.c] or {}
    local h = d.prof[e.c].hist or {}
    d.prof[e.c].hist = h
    local gold = tonumber(Plain(Safe(GetMoney)))
    local hour, gain = math.floor(e.t / 3600) * 3600, math.max(1, e.a or 1)
    for i = #h, math.max(1, #h - 20), -1 do
        local x = h[i]
        if x.h == hour and x.p == e.n and x.lv == e.lv then
            if rank > (x.e or 0) then x.e, x.n, x.g2 = rank, (x.n or 0) + gain, gold end
            return
        end
    end
    h[#h + 1] = { h = hour, lv = e.lv, p = e.n, s = rank - gain, e = rank, n = gain, g1 = gold, g2 = gold }
    while #h > 3000 do table.remove(h, 1) end
end)
-- skill line IDs -> English names (the names the records use)
local LINES = { [171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting", [202] = "Engineering", [182] = "Herbalism",
    [165] = "Leatherworking", [186] = "Mining", [393] = "Skinning", [197] = "Tailoring", [755] = "Jewelcrafting", [773] = "Inscription",
    [185] = "Cooking", [356] = "Fishing", [129] = "First Aid" }
Data.SECONDARY = { "Cooking", "Fishing", "First Aid" }
local PROF_KIND = { Cooking = "S", Fishing = "S", ["First Aid"] = "S" }
for _, name in pairs(LINES) do PROF_KIND[name] = PROF_KIND[name] or "P" end
local function ReadProfessions()
    local me, now = Me(), {}
    if not me then return end
    local function Add(name, rank, max)
        name, rank = Plain(name), tonumber(Plain(rank))
        local kind = type(name) == "string" and PROF_KIND[name]
        if kind and rank and not now[name] then now[name] = { r = rank, m = tonumber(Plain(max)), k = kind } end
    end
    if type(GetProfessions) == "function" and GetProfessionInfo then
        local list = { Safe(GetProfessions) }
        for i = 1, 6 do
            local index = Plain(list[i])
            if index then
                local ok, name, _, rank, max, _, _, line = pcall(GetProfessionInfo, index)
                if ok then Add(LINES[Plain(line) or 0] or name, rank, max) end
            end
        end
    end
    -- the skill list: First Aid and anything GetProfessions leaves out
    if type(GetNumSkillLines) == "function" and GetSkillLineInfo then
        for i = 1, tonumber(Plain(Safe(GetNumSkillLines))) or 0 do
            local ok, name, header, _, rank, _, _, max = pcall(GetSkillLineInfo, i)
            if ok and not Plain(header) then Add(name, rank, max) end
        end
    end
    if next(now) == nil then return end   -- (right after login the lists can be empty)
    local d = Ledger.DB()
    d.prof = d.prof or {}
    d.prof[me] = d.prof[me] or {}
    d.prof[me].cur = now
end
local readSoon = ns.Coalesce(ReadProfessions, 1)
for _, event in ipairs({ "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL" }) do ns.On(event, function() readSoon() end) end
ns.On("PLAYER_ENTERING_WORLD", function() C_Timer.After(4, ReadProfessions) end)
function Data.Professions(key)
    local p = Ledger.DB().prof
    p = p and p[key or Me() or ""]
    return p and p.cur or {}
end
function Data.ProfessionHistory(key)
    local p = Ledger.DB().prof
    p = p and p[key or Me() or ""]
    return p and p.hist or {}
end

-- /mmt debug dump
function Data.Report(add)
    local r, n, o = R(), 0, 0
    for _ in pairs(r.chars) do n = n + 1 end
    for _ in pairs(r.accounts) do o = o + 1 end
    add(("  data: characters here %d, other accounts %d, cooldowns %d, cooldown uses %d; the core sends: accounts %s, cooldowns %s, quests %s"):format(
        n, o, #Data.CraftCooldowns(), #r.hist, tostring(Sends()), tostring(not Ledger.ModuleOn("Statistics", "trackCraftCD")), tostring(not Ledger.ModuleOn("QuestTracker"))))
end
