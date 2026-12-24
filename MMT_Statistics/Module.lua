-- MMT module: Statistics.
--
-- Gold: every character on this WoW account that logs in with MMT records
-- its gold (after login and on every change; not at logout: 0 there) in the module's
-- account-wide store, so it doesn't depend on the profile. One record per
-- day and character, kept for 60 days.
--
-- Accounts: each WoW account has its own saved variables, so the store is
-- the account. It gets a random id once. Every client sends a summary of its
-- account to the team (characters with gold and kills, the daily total of
-- the account, its top kills and killers); the others keep the latest one
-- per account, together with the team member that sent it ("account of X").
--
-- Messages (long texts via MMT.SendLong, compressed when the client can;
-- never in combat, at most every few minutes: see "Sending" below):
--   STA:<packed summary>   this account's summary
--   STQ                    please send your summary
--
-- Kills and deaths: see Kills.lua.

local _, mod = ...
local MMT = MMT

local M = MMT.NewModule({
    name = "Statistics",
    title = "Statistics",
    description = "Gold of every character and account over 60 days, NPCs killed and what killed you, quests.",
    sync = true,
    positions = { "livePoint", "liveDock", "liveDockWin", "sessionDetailsPos" },   -- also sent with the core profile sync
    syncExclude = { "chartScope", "killScope", "exportKind", "exportScope", "exportSep", "questScope", "levelScope", "zoneScope", "zoneView", "killKind", "killZone", "profScope", "profFilter" },
    defaults = {
        trackGold   = true,
        trackFlow   = true,      -- earnings and expenses (Money.lua)
        trackKills  = true,
        trackQuests = true,     -- accepted / completed / abandoned (Quests.lua)
        share       = true,     -- send and receive account summaries
        guildBank   = false,    -- Gold tab: the guild banks' gold too (read when a guild bank is opened)
        money       = "SHORT",  -- SHORT 5g 32s 1c | GOLD 5g | COINS icons
        chartScope  = "TEAM",   -- TEAM | ACCOUNT | ALL | acc:<id>
        killScope   = "CHAR",   -- Kills tab: CHAR | ACCOUNT | char:<key>
        killKind    = "ALL",    -- Kills tab, top kills: ALL | rare | dboss | big | critter
        killZone    = "ALL",    -- Kills tab, top kills: ALL | name:<zone> | i:<map>
        sendEvery   = 5,        -- minutes: at most one summary per this time
        questScope  = "CHAR",   -- Quests tab: CHAR | ACCOUNT | char:<key>
        trackLeveling = true,   -- time per level / zone / instance, xp (Leveling.lua)
        askSameInstance = true, -- re-entered instance: ask whether it is the same copy
        instanceNotes = true,   -- chat: instance new / same, instances in the last hour
        levelScope  = "CHAR",   -- Leveling tab: CHAR | char:<key> | ACCOUNT (average)
        zoneScope   = "CHAR",   -- Zones tab: CHAR | ACCOUNT | char:<key>
        zoneView    = "ZONES",  -- ZONES | INSTANCES
        instJunk    = true,     -- Instances: Money includes the vendor trash looted
        trackProfessions = true, -- profession skill-ups (Professions.lua), this account only
        trackCraftCD = true,    -- craft cooldowns: Transmute, Mooncloth, Salt Shaker (CraftCD.lua), shared with the team
        craftCDAlert = false,   -- "<type> is ready on <name>"
        profScope   = "CHAR",   -- Professions tab: CHAR | ACCOUNT | char:<key>
        profFilter  = "ALL",    -- Professions tab: ALL | profession name
        liveTracker = false,    -- the MMT Live Statistics window (LiveTracker.lua)
        liveView    = "SIMPLE", -- SIMPLE | EXTENDED
        liveXPRep   = "XP",     -- XP | REP: what its XP / Rep rows show
        liveShare   = true,     -- send this character's session events (loot, coins, XP, reputation) to the team (LiveData.lua)
        liveLocked  = false,
        liveFont    = "Friz Quadrata",
        liveSize    = 10,
        liveLook    = "MMT",    -- MMT | METER (like EllesmereUI's damage meter: header, background, font)
        liveDock    = "OFF",    -- OFF | ABOVE | BELOW | LEFT | RIGHT: on a damage meter window (HUF's / EllesmereUI's)
        liveDockWin = 1,        -- ... that window (1 = the first)
        liveFill    = true,     -- docked: stretched to line up with the meter window beside it
        exportKind  = "GOLD_CHAR",   -- CSV export (Export.lua)
        exportScope = "ALL",
        exportSep   = ",",       -- , | ; (decimal comma)
    },
})
mod.M = M
mod.DAYS = 60

---------------------------------------------------------------------------
-- Store
---------------------------------------------------------------------------
-- M.store.accountId, .chars[key], .accounts[id], .memberAccount[teamKey]
local function NewId(old)
    local id
    repeat
        id = ("%04x%04x"):format(math.random(0, 0xffff), math.random(0, 0xffff))
    until id ~= old
    return id
end

local function Store()
    local s = M.store
    if not s.accountId then s.accountId = NewId() end
    s.chars = s.chars or {}
    s.accounts = s.accounts or {}
    s.memberAccount = s.memberAccount or {}
    return s
end
mod.Store = Store

function mod.AccountId() return Store().accountId end

-- the 60 dates of the chart, oldest first ("2026-10-29")
function mod.Days()
    local t = date("*t")
    local noon = time({ year = t.year, month = t.month, day = t.day, hour = 12 })
    local list = {}
    for i = mod.DAYS - 1, 0, -1 do list[#list + 1] = date("%Y-%m-%d", noon - i * 86400) end
    return list
end

function mod.Today() return date("%Y-%m-%d") end

-- this character's record
function mod.Char(key)
    key = key or MMT.PlayerFull()
    if not key then return nil end
    local chars = Store().chars
    local c = chars[key]
    if not c then
        c = { days = {}, kills = {}, deaths = {}, killTotal = 0, deathTotal = 0 }
        chars[key] = c
    end
    c.acc = Store().accountId   -- logged in on this account
    c.days = c.days or {}
    c.kills = c.kills or {}
    c.deaths = c.deaths or {}
    c.killTotal = c.killTotal or 0
    c.deathTotal = c.deathTotal or 0
    return c
end

-- Characters count for this account only once they logged in here (c.acc
-- is this account's id). Records without it came with saved variables copied
-- from another account, or from before 1.0.10: they are dropped. The
-- character that is logged in now is always kept.
function mod.CleanChars()
    local s, me = Store(), MMT.PlayerFull()
    if not me then return 0 end
    local n = 0
    for key, c in pairs(s.chars) do
        if key ~= me and c.acc ~= s.accountId then s.chars[key] = nil; n = n + 1 end
    end
    if s.chars[me] then s.chars[me].acc = s.accountId end
    return n
end

---------------------------------------------------------------------------
-- Deleting a character that no longer exists (Dashboard). Its statistics go on
-- every client: the deletion is sent to the team (SCX) and goes along with the
-- account summaries (del), so the account it is on drops it too, also when that
-- account was offline. Characters that log in again come back: a summary
-- that saw them after the deletion revives them.
-- Store().deletedChars[key] = time of the deletion (kept 60 days)
---------------------------------------------------------------------------
local DELETE_KEEP = 60 * 86400
local function Deleted()
    local s = Store()
    s.deletedChars = s.deletedChars or {}
    local old = time() - DELETE_KEEP
    for k, t in pairs(s.deletedChars) do if t < old then s.deletedChars[k] = nil end end
    return s.deletedChars
end
-- remove everything this client keeps of a character (statistics, craft cooldowns, mail count)
local function Drop(key)
    local s = Store()
    if key ~= MMT.PlayerFull() then s.chars[key] = nil end
    for _, a in pairs(s.accounts) do if a.chars then a.chars[key] = nil end end
    if s.craftcd then s.craftcd[key] = nil end
    s.memberAccount[key] = nil
    if MMTDB and MMTDB.mailCount then MMTDB.mailCount[key] = nil end
end
local function Changed()
    if mod.Redraw then mod.Redraw() end
    if MMT.Fire then MMT.Fire("DASHBOARD_CHANGED") end
end
-- why a character can't be deleted, or nil
function mod.CannotDelete(key)
    if MMT.IsSelf(key) then return "This is the character you are playing." end
    if MMT.ProfilesOf and #MMT.ProfilesOf(key) > 0 then return "It is in a profile: remove it from the team first." end
end
function mod.DeleteChar(key)
    local why = mod.CannotDelete(key)
    if why then return false, why end
    local at = time()
    Deleted()[key] = at
    Drop(key)
    MMT.SendToTeam(("SCX:%d:%s"):format(at, key), true, "NORMAL")
    if mod.SendSoon then mod.SendSoon() end
    Changed()
    M:Debug("character %s deleted", MMT.Repr(key))
    return true
end
-- deletions from the team: { [key] = time }
function mod.ApplyDeletions(list)
    if type(list) ~= "table" then return end
    local d, any = Deleted(), false
    for key, at in pairs(list) do
        at = tonumber(at)
        if type(key) == "string" and at and key ~= MMT.PlayerFull() and (d[key] or 0) < at then
            local c = Store().chars[key]
            if not (c and (c.seen or 0) > at) then   -- seen here after the deletion: it exists
                d[key] = at
                Drop(key)
                any = true
            end
        end
    end
    if any then Changed() end
end
-- a summary's characters: drop the deleted ones, unless seen after the deletion (then revived)
local function FilterDeleted(chars)
    local d = Deleted()
    for key, c in pairs(chars) do
        local at = d[key]
        if at then
            if (tonumber(c.s) or 0) > at then d[key] = nil else chars[key] = nil end
        end
    end
    return chars
end

local function Prune(days, first)
    for d in pairs(days) do if d < first then days[d] = nil end end
end

---------------------------------------------------------------------------
-- Gold
---------------------------------------------------------------------------
-- Undermine Real (currency 3469 on Forever): this character's count, nil when unreadable
local REAL_CURRENCY = 3469
function mod.RealCount()
    local C = C_CurrencyInfo
    if not (C and C.GetCurrencyInfo) then return nil end
    local ok, info = pcall(C.GetCurrencyInfo, REAL_CURRENCY)
    local q = ok and type(info) == "table" and info.quantity
    if q == nil or MMT.IsSecret(q) then return nil end
    return tonumber(q)
end

function mod.RecordGold()
    if not (M.enabled and M.db.trackGold) then return end
    local key = MMT.PlayerFull()
    local c = key and mod.Char(key)
    if not c then return end
    local money = GetMoney and GetMoney()
    if not money or MMT.IsSecret(money) then return end
    local _, class = UnitClass("player")
    c.class = class or c.class
    c.gold = money
    c.reals = mod.RealCount() or c.reals
    c.seen = time()
    if Store().deletedChars then Store().deletedChars[key] = nil end
    c.days[mod.Today()] = money
    Prune(c.days, mod.Days()[1])
end

-- Guild bank gold: the game only knows it while the guild bank is open, so it is
-- read then (and on every change there). Per guild, account-wide:
--   store.guilds[guild] = { m = copper, at = time(), by = character, days = { [date] = copper } }
function mod.RecordGuildBank(opened)
    if not (M.enabled and M.db.trackGold) then return end
    local guild = IsInGuild and IsInGuild() and GetGuildInfo and GetGuildInfo("player")
    if type(guild) ~= "string" or MMT.IsSecret(guild) or guild == "" then return end
    local m = GetGuildBankMoney and GetGuildBankMoney()
    if type(m) ~= "number" or MMT.IsSecret(m) then return end
    if opened and m == 0 then return end   -- just opened: not loaded yet (GUILDBANK_UPDATE_MONEY follows)
    local s = Store()
    s.guilds = s.guilds or {}
    local g = s.guilds[guild] or {}
    s.guilds[guild] = g
    g.days = g.days or {}
    g.m, g.at, g.by = m, time(), MMT.PlayerFull()
    g.days[mod.Today()] = m
    Prune(g.days, mod.Days()[1])
    mod.SendSoon()
    if mod.Redraw then mod.Redraw() end
end

-- the guild banks known to the accounts of a scope, the newest record of each guild:
-- { { name, m, at, by, days }, ... } by name
function mod.GuildBanks(scope)
    local byName = {}
    for _, id in ipairs(mod.ScopeAccounts(scope)) do
        local a = mod.Account(id)
        for name, g in pairs(type(a and a.guilds) == "table" and a.guilds or {}) do
            if type(g) == "table" and type(g.m) == "number" then
                local had = byName[name]
                if not had or (g.at or 0) > (had.at or 0) then
                    byName[name] = { name = name, m = g.m, at = g.at, by = g.by, days = type(g.days) == "table" and g.days or {} }
                end
            end
        end
    end
    local out = {}
    for _, g in pairs(byName) do out[#out + 1] = g end
    table.sort(out, function(x, y) return x.name < y.name end)
    return out
end

-- value of a series on each of the chart's days: the last record on or before
-- that day (nil before the first record)
local function Carry(days, list)
    local out, last = {}, nil
    local earlier = nil
    for d, v in pairs(days or {}) do
        if d < list[1] and (not earlier or d > earlier) then earlier = d end
    end
    if earlier then last = days[earlier] end
    for i, d in ipairs(list) do
        if days[d] ~= nil then last = days[d] end
        out[i] = last
    end
    return out
end

-- daily total of this account: { [date] = copper } for the days with data
function mod.OwnDayTotals()
    local list = mod.Days()
    local sum, any = {}, {}
    for _, c in pairs(Store().chars) do
        local series = Carry(c.days, list)
        for i = 1, #list do
            if series[i] then sum[i] = (sum[i] or 0) + series[i]; any[i] = true end
        end
    end
    local out = {}
    for i, d in ipairs(list) do if any[i] then out[d] = sum[i] end end
    return out
end

---------------------------------------------------------------------------
-- Accounts: this one and the ones the team sent
---------------------------------------------------------------------------
local function Top(map, n)
    local list = {}
    for name, count in pairs(map) do list[#list + 1] = { name, count } end
    table.sort(list, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    local out = {}
    for i = 1, math.min(n, #list) do out[list[i][1]] = list[i][2] end
    return out
end
mod.Top = Top

-- kills / deaths of all characters of this account together
local function OwnSums(field)
    local sum = {}
    for _, c in pairs(Store().chars) do
        for name, n in pairs(c[field] or {}) do sum[name] = (sum[name] or 0) + n end
    end
    return sum
end

-- this account in the same shape as a received one
function mod.OwnAccount()
    local chars = {}
    for key, c in pairs(Store().chars) do
        local we, ws = mod.CharWeek and mod.CharWeek(c)
        chars[key] = { c = c.class, g = c.gold, r = c.reals, we = we, ws = ws, k = c.killTotal or 0, d = c.deathTotal or 0, s = c.seen,
            lv = mod.CompactLevels and mod.CompactLevels(c) or nil }
    end
    return {
        id = mod.AccountId(), owner = MMT.PlayerFull(), own = true, at = time(),
        chars = chars, days = mod.OwnDayTotals(),
        kills = OwnSums("kills"), deaths = OwnSums("deaths"),
        flow = mod.OwnFlowRecord and mod.OwnFlowRecord() or nil,
        guilds = Store().guilds,
    }
end

function mod.Account(id)
    if id == mod.AccountId() then return mod.OwnAccount() end
    return Store().accounts[id]
end

-- account id of a team member (nil: never heard from)
function mod.AccountOf(key)
    if MMT.IsSelf(key) then return mod.AccountId() end
    return Store().memberAccount[key]
end

-- all known accounts, this one first
function mod.AccountIds()
    local ids = { mod.AccountId() }
    for id in pairs(Store().accounts) do if id ~= ids[1] then ids[#ids + 1] = id end end
    table.sort(ids, function(a, b)
        if a == mod.AccountId() then return true elseif b == mod.AccountId() then return false end
        return mod.AccountLabel(a) < mod.AccountLabel(b)
    end)
    return ids
end

---------------------------------------------------------------------------
-- Account names: "WoW1", "WoW2", ... like the game licenses of a Battle.net
-- account. Each account takes the lowest free one and sends it with its summary
-- (nm), so the others know it is taken; the user can rename it (nmc = renamed,
-- never moves). Two accounts with the same automatic name: the lower id keeps it.
---------------------------------------------------------------------------
local NAME_MAX = 16
-- Every client works the names out the same way from what the accounts claim, so
-- all show the same even before a changed name has arrived: renamed accounts first,
-- then by account id; each keeps the name it claims while that is free, else takes
-- the lowest free "WoW<n>". Accounts of older versions (no claim) get no WoW name.
local function Resolve()
    local s, own = Store(), mod.AccountId()
    local list = { { id = own, nm = s.accountNameCustom or s.accountName, nmc = s.accountNameCustom and true } }
    for id, a in pairs(s.accounts) do
        if id ~= own and type(a.nm) == "string" and a.nm ~= "" then list[#list + 1] = { id = id, nm = a.nm, nmc = a.nmc } end
    end
    table.sort(list, function(a, b)
        if (a.nmc and 1 or 0) ~= (b.nmc and 1 or 0) then return a.nmc and true or false end
        return a.id < b.id
    end)
    local used, names = {}, {}
    for _, e in ipairs(list) do
        local name = e.nm
        if e.nmc and type(name) == "string" and name ~= "" then
            names[e.id] = name   -- a renamed account keeps its name
        else
            if type(name) ~= "string" or name == "" or used[name:lower()] then
                local n = 1
                while used[("wow" .. n)] do n = n + 1 end
                name = "WoW" .. n
            end
            names[e.id] = name
        end
        used[names[e.id]:lower()] = true
    end
    return names
end

function mod.OwnAccountName()
    local s = Store()
    if type(s.accountNameCustom) == "string" and s.accountNameCustom ~= "" then return s.accountNameCustom, true end
    local name = Resolve()[mod.AccountId()]
    if s.accountName ~= name then
        if s.accountName then
            M:Debug("account name %s is taken: now %s", tostring(s.accountName), name)
            -- the team should know at once, not with the next regular summary
            if mod.SendSoon then mod.SendSoon(true) end
        end
        s.accountName = name
    end
    return name, false
end
-- rename this account ("" = back to the automatic name)
function mod.SetAccountName(text)
    text = type(text) == "string" and text:gsub("|", ""):match("^%s*(.-)%s*$") or ""
    if #text > NAME_MAX then text = text:sub(1, NAME_MAX) end
    Store().accountNameCustom = text ~= "" and text or nil
    if mod.SendNow then mod.SendNow() end
    if mod.Redraw then mod.Redraw() end
    if MMT.Fire then MMT.Fire("DASHBOARD_CHANGED") end
end
-- the plain name of an account ("WoW2"; older versions without names: "Account of <name>")
function mod.AccountName(id)
    if id == mod.AccountId() then return (mod.OwnAccountName()) end
    local a = Store().accounts[id]
    local name = a and type(a.nm) == "string" and a.nm ~= "" and Resolve()[id]
    if name then return name end
    return "Account of " .. ((a and a.owner) and MMT.ShownName(a.owner) or "?")
end

function mod.AccountLabel(id)
    if id == mod.AccountId() then return mod.AccountName(id) .. " (this account)" end
    return mod.AccountName(id)
end

-- accounts of a scope: TEAM | ACCOUNT | ALL | acc:<id>
function mod.ScopeAccounts(scope)
    if scope == "ACCOUNT" then return { mod.AccountId() } end
    if scope == "ALL" then return mod.AccountIds() end
    local id = scope and scope:match("^acc:(.+)$")
    if id then return mod.Account(id) and { id } or {} end
    local seen, list = {}, {}
    local members = MMT.SortedMembers()
    local me = MMT.PlayerFull()
    if me then table.insert(members, 1, me) end
    for _, key in ipairs(members) do
        local acc = mod.AccountOf(key)
        if acc and not seen[acc] and mod.Account(acc) then seen[acc] = true; list[#list + 1] = acc end
    end
    return list
end

function mod.ScopeChoices()
    local l = {
        { value = "TEAM", text = "Current team" },
        { value = "ACCOUNT", text = "Current account" },
    }
    for _, id in ipairs(mod.AccountIds()) do
        if id ~= mod.AccountId() then l[#l + 1] = { value = "acc:" .. id, text = mod.AccountLabel(id) } end
    end
    l[#l + 1] = { value = "ALL", text = "All accounts" }
    return l
end

-- combined gold of the scope per chart day: { {date, copper|nil}, ... }
function mod.GoldSeries(scope)
    local list = mod.Days()
    local total, any = {}, {}
    for _, id in ipairs(mod.ScopeAccounts(scope)) do
        local a = mod.Account(id)
        local series = Carry(a and a.days, list)
        for i = 1, #list do
            if series[i] then total[i] = (total[i] or 0) + series[i]; any[i] = true end
        end
    end
    if M.db.guildBank then
        for _, g in ipairs(mod.GuildBanks(scope)) do
            local series = Carry(g.days, list)
            for i = 1, #list do
                if series[i] then total[i] = (total[i] or 0) + series[i]; any[i] = true end
            end
        end
    end
    local out = {}
    for i, d in ipairs(list) do out[i] = { d, any[i] and total[i] or nil } end
    return out
end

---------------------------------------------------------------------------
-- Names (privacy): team members by the privacy setting, other characters of
-- an account by the same rule ("Class X" / "Slot X" become "Druid (alt)")
---------------------------------------------------------------------------
function mod.CharName(key, class)
    if MMT.db.team[key] or MMT.IsSelf(key) then return MMT.ShownName(key) end
    local mode = MMT.db.privacy and MMT.db.privacy.nameMode or "FIRST"
    if mode == "CLASS" or mode == "SLOT" then
        -- its class / slot in another profile, else its class (core: ns.OutsideName)
        local name = MMT.OutsideName and MMT.OutsideName(key, mode)
        if name and name ~= "Character (alt)" then return name end
        local label = class and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or "Character"
        return label .. " (alt)"
    end
    return MMT.NameFor(key, mode)
end

---------------------------------------------------------------------------
-- Character scopes for kills, quests, leveling and zones: this account's
-- characters only (never sent to the team)
--   "CHAR" = the character logged in | "ACCOUNT" = all of this account |
--   "char:<key>" = one character
---------------------------------------------------------------------------
function mod.InScope(scope, key)
    if scope == "ACCOUNT" then return true end
    if type(scope) == "string" and scope:sub(1, 5) == "char:" then return scope:sub(6) == key end
    return key == MMT.PlayerFull()
end

-- dropdown choices: this character, the other characters of this account,
-- then the account (accountText: "This account" or "Average of account")
function mod.CharChoices(accountText)
    local me = MMT.PlayerFull()
    local l = { { value = "CHAR", text = "This character" } }
    local others = {}
    for key, c in pairs(Store().chars) do
        if key ~= me then others[#others + 1] = { value = "char:" .. key, text = mod.CharName(key, c.class), key = key } end
    end
    table.sort(others, function(a, b) return a.text < b.text end)
    for _, o in ipairs(others) do l[#l + 1] = o end
    l[#l + 1] = { value = "ACCOUNT", text = accountText or "This account" }
    return l
end

function mod.Money(copper)
    if not copper then return "-" end
    copper = math.floor(copper)
    local style = M.db.money
    if style == "COINS" then
        -- this client has C_CurrencyInfo's; the old global may be missing
        local coins = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
        if coins then
            local ok, text = pcall(coins, copper)
            if ok and type(text) == "string" then return text end
        end
    end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if style == "GOLD" then return ("%dg"):format(g) end
    return ("%dg %ds %dc"):format(g, s, c)
end

---------------------------------------------------------------------------
-- Team: send and receive account summaries
---------------------------------------------------------------------------
function mod.SendSummary()
    if not (M.enabled and M.db.share) then return end
    local a = mod.OwnAccount()
    -- gold only: kills, quests, levels and zones stay on this account
    local chars = {}
    local mail = MMT.MailCounts and MMT.MailCounts() or {}
    for key, c in pairs(a.chars) do
        local m = mail[key]
        chars[key] = { c = c.c, g = c.g, r = c.r, we = c.we, ws = c.ws, s = c.s, m = m and m.n, ma = m and m.at,
            fd = mod.FlowText and mod.FlowText(Store().chars[key]) or nil }   -- earned / spent per day (31 days)
    end
    -- the character logged in: earned / spent since its login / reload
    local me = chars[MMT.PlayerFull() or ""]
    if me and mod.sessionFlow then me.se, me.ss = mod.sessionFlow.e, mod.sessionFlow.s end
    local name, custom = mod.OwnAccountName()
    local summary = { id = a.id, chars = chars, days = a.days, flow = a.flow, gb = a.guilds,
        cc = mod.OwnCraftCD and mod.OwnCraftCD() or nil, nm = name, nmc = custom or nil,
        ch = mod.OwnCraftHistory and mod.OwnCraftHistory() or nil,
        del = next(Deleted()) and Deleted() or nil }
    MMT.SendLong("STA:" .. MMT.Pack(MMT.Serialize(summary)))
end

-- Sending is never real time: a change (gold, a kill, a death) only marks
-- the summary as changed. It goes out
--   * never in combat: the next check after combat ends,
--   * at most once every "sendEvery" minutes (setting, default 5),
--   * as a large transfer (lowest priority), so it never delays alerts.
-- An answer to a request (STQ) may come sooner, but at most every 20 s.
local dirty, wanted = false, false   -- changed / someone asked for it
local lastSent = -math.huge
local timer
local ANSWER_GAP = 20

local function InCombat()
    return (InCombatLockdown and InCombatLockdown()) or MMT.Safe(UnitAffectingCombat, "player") or false
end

local Check
local timerAt = 0
local function Schedule(delay)
    delay = math.max(1, delay)
    if timer then
        if timerAt <= GetTime() + delay then return end   -- an earlier check is already planned
        timer:Cancel()
    end
    timerAt = GetTime() + delay
    timer = C_Timer.NewTimer(delay, function() timer = nil Check() end)
end

Check = function()
    if not (M.enabled and M.db.share) or not (dirty or wanted) then return end
    if InCombat() then return end   -- PLAYER_REGEN_ENABLED checks again
    local gap = wanted and ANSWER_GAP or (M.db.sendEvery or 5) * 60
    local wait = lastSent + gap - GetTime()
    if wait > 0 then Schedule(wait) return end
    dirty, wanted = false, false
    lastSent = GetTime()
    mod.SendSummary()
end

-- something changed (answer = a team member asked for it)
function mod.SendSoon(answer)
    if answer == true then wanted = true else dirty = true end
    Schedule(answer == true and 2 or 5)
end

M:On("PLAYER_REGEN_ENABLED", function() C_Timer.After(3, Check) end)

-- the next summary as soon as allowed (login, sharing switched on)
function mod.SendNow()
    wanted = true
    lastSent = -math.huge
    Check()
end

-- "Request update" button: every team member sends its summary (out of
-- combat, within 20 s), and this account's goes out too
local lastRequest = 0
function mod.RequestUpdate()
    if not (M.enabled and M.db.share) then
        MMT.Print("Statistics: sharing with the team is switched off (Settings tab).")
        return
    end
    if GetTime() - lastRequest < 10 then return end
    lastRequest = GetTime()
    MMT.SendToTeam("STQ", true, "NORMAL")
    mod.SendNow()
    MMT.Print("Statistics: asked the team for their gold statistics.")
end

-- joining a group: exchange summaries 20 s later
M:On("GROUP_JOINED", function()
    C_Timer.After(20, function()
        if not (M.enabled and M.db.share) or not IsInGroup() then return end
        MMT.SendToTeam("STQ", true, "NORMAL")
        mod.SendNow()
    end)
end)

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if not M.db.share then return end
    if text == "STQ" then mod.SendSoon(true) return end
    local delAt, delKey = text:match("^SCX:(%d+):(.+)$")
    if delAt then mod.ApplyDeletions({ [delKey] = tonumber(delAt) }) return end
    local body = text:match("^STA:(.*)$")
    if not body then return end
    local plain = MMT.Unpack(body)
    local t = plain and MMT.Deserialize(plain)
    if type(t) ~= "table" or type(t.id) ~= "string" then
        M:Debug("STA from %s could not be read", MMT.Repr(key))
        return
    end
    local s = Store()
    if t.id == s.accountId then
        -- Only one character of a game account can be online, so another
        -- client sending our id means its saved variables were copied from
        -- ours. The client with the later name takes a new id and answers.
        local me = MMT.PlayerFull()
        if me and key ~= me and me > key then
            s.accountId = NewId(s.accountId)
            mod.CleanChars()   -- the old list is the other account's as well
            M:Debug("account id shared with %s (copied saved variables): new id %s", MMT.Repr(key), s.accountId)
            MMT.Print("Statistics: this account had the same id as %s's (copied settings) and got a new one.", MMT.ShownName(key))
            mod.SendNow()
            MMT.SendToTeam("STQ", true, "NORMAL")
        else
            M:Debug("account id shared with %s: waiting for its new id", MMT.Repr(key))
        end
        return
    end
    mod.ApplyDeletions(t.del)
    s.memberAccount[key] = t.id
    s.accounts[t.id] = {
        id = t.id, owner = key, at = time(),
        chars = type(t.chars) == "table" and FilterDeleted(t.chars) or {},
        days = type(t.days) == "table" and t.days or {},
        kills = type(t.kills) == "table" and t.kills or {},
        deaths = type(t.deaths) == "table" and t.deaths or {},
        flow = type(t.flow) == "table" and t.flow or nil,
        guilds = type(t.gb) == "table" and t.gb or nil,
        nm = type(t.nm) == "string" and t.nm:sub(1, NAME_MAX) or nil, nmc = t.nmc and true or nil,
    }
    mod.OwnAccountName()   -- our automatic name may have to move (sent soon when it does)
    if mod.MergeCraftCD then mod.MergeCraftCD(t.cc) end
    if mod.MergeCraftHistory then mod.MergeCraftHistory(t.ch, t.id) end
    if mod.Redraw then mod.Redraw() end
end)

-- gold
local redrawSoon = MMT.Coalesce(function() if mod.Redraw then mod.Redraw() end end, 0.2)   -- (at a vendor: once selling pauses)
M:On("PLAYER_MONEY", function() mod.RecordGold() mod.SendSoon() redrawSoon() end)
-- an Undermine Real more or less: recorded with the gold, shared with the next summary
M:On("CURRENCY_DISPLAY_UPDATE", function(id)
    if id ~= nil and id ~= REAL_CURRENCY then return end
    local c = MMT.PlayerFull() and Store().chars[MMT.PlayerFull()]
    local n = mod.RealCount()
    if c and n and n ~= c.reals then
        mod.RecordGold() mod.SendSoon() redrawSoon()
        if MMT.Fire then MMT.Fire("DASHBOARD_CHANGED") end
    end
end)
-- Right after login the money may not be known yet: recorded a moment later.
-- Not at logout: the client already reports 0 then (every change before is
-- recorded by PLAYER_MONEY anyway).
M:On("PLAYER_ENTERING_WORLD", function() C_Timer.After(3, mod.RecordGold) end)
-- guild bank gold: when it is known (opened, deposits, withdrawals)
M:On("GUILDBANK_UPDATE_MONEY", function() mod.RecordGuildBank() end)
local function GuildBankOpened() C_Timer.After(2, function() mod.RecordGuildBank(true) end) end
M:On("GUILDBANKFRAME_OPENED", GuildBankOpened)
M:On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)   -- newer clients open it this way
    local E = Enum and Enum.PlayerInteractionType
    if E and E.GuildBanker and kind == E.GuildBanker then GuildBankOpened() end
end)

M.OnEnable = function()
    Store()
    mod.CleanChars()
    C_Timer.After(3, mod.RecordGold)
    C_Timer.After(8, function()
        if not (M.enabled and M.db.share) then return end
        mod.SendNow()   -- waits for the end of combat if needed
        MMT.SendToTeam("STQ", true, "NORMAL")
    end)
end

-- the team's accounts again (Gold / Kills tab opened, data older than 10 min)
function mod.RequestIfOld()
    if not (M.enabled and M.db.share) then return end
    local newest = 0
    for _, a in pairs(Store().accounts) do newest = math.max(newest, a.at or 0) end
    if time() - newest > 600 then MMT.SendToTeam("STQ", true, "NORMAL") end
end

M.Report = function(_, add)
    local s = Store()
    local nChars, nAcc = 0, 0
    for _ in pairs(s.chars) do nChars = nChars + 1 end
    for _ in pairs(s.accounts) do nAcc = nAcc + 1 end
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ver = getMeta and getMeta("MMT_Statistics", "Version") or "?"
    add(("-- Statistics %s  account=%s characters=%d otherAccounts=%d gold=%s kills=%s share=%s"):format(
        tostring(ver), s.accountId, nChars, nAcc, tostring(M.db.trackGold), tostring(M.db.trackKills), tostring(M.db.share)))
    if mod.OwnFlowRecord then
        local f = mod.OwnFlowRecord()
        local function Sum(t) local n = 0 for _, v in pairs(t or {}) do n = n + v end return n end
        add(("  money: tracking=%s since=%s  today earned=%d spent=%d  60 days earned=%d spent=%d (copper)"):format(
            tostring(M.db.trackFlow ~= false), f.since and date("%Y-%m-%d", f.since) or "-",
            Sum(f.today and f.today.e), Sum(f.today and f.today.s), Sum(f.cats.e), Sum(f.cats.s)))
    end
    for key, c in pairs(s.chars) do
        local n = 0
        for _ in pairs(c.days or {}) do n = n + 1 end
        add(("  char %s: gold=%s days=%d kills=%d deaths=%d"):format(MMT.Repr(key), tostring(c.gold), n,
            c.killTotal or 0, c.deathTotal or 0))
    end
    for id, a in pairs(s.accounts) do
        add(("  account %s from %s, %d s ago"):format(id, MMT.Repr(a.owner), time() - (a.at or 0)))
    end
    for key, id in pairs(s.memberAccount) do
        add(("  member %s: account %s"):format(MMT.Repr(key), tostring(id)))
    end
    if mod.KillReport then mod.KillReport(add) end
    if M.QuestReport then M.QuestReport(add) end
    if mod.CraftCDReport then mod.CraftCDReport(add) end
    if mod.InstancesLastHour then
        add(("  instances entered in the last hour (account): %d"):format(#mod.InstancesLastHour()))
    end
end

---------------------------------------------------------------------------
-- For the MMT next Dashboard (core): totals over every known account
---------------------------------------------------------------------------
MMT.StatsDashboard = {
    -- gold of all characters of all known accounts (copper), and the number of characters
    Gold = function()
        local total, n = 0, 0
        for _, id in ipairs(mod.AccountIds()) do
            local a = mod.Account(id)
            for _, c in pairs(a and a.chars or {}) do
                if tonumber(c.g) then total = total + c.g; n = n + 1 end
            end
        end
        return total, n
    end,
    -- mails of the other accounts' characters: { [key] = { n, at } } (this account: MMT.MailCounts)
    OtherMail = function()
        local out = {}
        for _, id in ipairs(mod.AccountIds()) do
            if id ~= mod.AccountId() then
                local a = mod.Account(id)
                for key, c in pairs(a and a.chars or {}) do
                    if tonumber(c.m) then out[key] = { n = c.m, at = c.ma } end
                end
            end
        end
        return out
    end,
    -- this account's id (the MMT next ledger uses the same one)
    AccountId = function() return mod.AccountId() end,
    -- the level history of this account's characters (the MMT next ledger imports it once)
    LevelHistory = function()
        local out = {}
        for key, c in pairs(Store().chars or {}) do if type(c.levels) == "table" then out[key] = c.levels end end
        return out
    end,
    -- an NPC's name from its GUID (learned from targets, nameplates, kills)
    NpcNameForGuid = function(guid) return mod.NpcNameForGuid and mod.NpcNameForGuid(guid) end,
    -- every use of a craft cooldown, newest first: { { t, key, type, made, account, own }, ... }
    CraftHistory = function() return mod.CraftHistory and mod.CraftHistory() or {} end,
    -- craft cooldowns of every known character: { { key, type, readyAt (0 = ready), t }, ... }
    CraftCooldowns = function() return mod.CraftCooldowns and mod.CraftCooldowns() or {} end,
    Money = function(copper) return mod.Money(copper) end,
    -- every known account and character, for the Dashboard's filters and periods:
    -- { first = first day kept,
    --   accounts = { { id, name, own, days = { [date] = { e, s } } }, ... } (this one first),
    --   chars = { { key, id, days = { [date] = { e, s } } or nil (older version: not sent),
    --               we, ws = the last 7 days, se, ss = its current session (online only) }, ... } }
    FlowData = function()
        local own, out = mod.AccountId(), { first = mod.Days()[1], accounts = {}, chars = {} }
        for _, id in ipairs(mod.AccountIds()) do
            local a = mod.Account(id)
            if a then
                out.accounts[#out.accounts + 1] = { id = id, name = mod.AccountName(id), own = id == own, days = a.flow and a.flow.days or {} }
                for key, c in pairs(a.chars or {}) do
                    local e = { key = key, id = id, we = tonumber(c.we), ws = tonumber(c.ws) }
                    if id == own then
                        e.days = mod.CharFlow(Store().chars[key] or {})
                        if key == MMT.PlayerFull() then e.se, e.ss = mod.sessionFlow.e, mod.sessionFlow.s end
                    else
                        if type(c.fd) == "string" then e.days = mod.FlowFromText(c.fd) end
                        if MMT.IsOnline(key) then e.se, e.ss = tonumber(c.se), tonumber(c.ss) end
                    end
                    out.chars[#out.chars + 1] = e
                end
            end
        end
        return out
    end,
    -- this account's instance entries in [from, before), newest first:
    -- { { enter, leave, t = seconds inside, name, key }, ... } (at most 300 kept per character)
    InstanceRuns = function(from, before)
        local list = {}
        for key, c in pairs(mod.Store().chars) do
            for _, r in ipairs(c.runs or {}) do
                if (r.enter or 0) >= from and (not before or r.enter < before) then
                    list[#list + 1] = { enter = r.enter, leave = r.leave, t = r.t, name = r.n, key = key }
                end
            end
        end
        table.sort(list, function(a, b) return a.enter > b.enter end)
        return list
    end,
    -- this account's instance entries of the last hour (the game allows `cap` per hour):
    -- cap, { { enter, name, key }, ... } oldest first
    Instances = function()
        local list, since = {}, time() - 3600
        for key, c in pairs(mod.Store().chars) do
            for _, r in ipairs(c.runs or {}) do
                if (r.enter or 0) > since then list[#list + 1] = { enter = r.enter, name = r.n, key = key } end
            end
            for _, t in ipairs(c.removedRuns or {}) do
                if t > since then list[#list + 1] = { enter = t, key = key } end
            end
        end
        table.sort(list, function(a, b) return a.enter < b.enter end)
        return mod.INSTANCES_PER_HOUR or 5, list
    end,
    -- gold of every known character: { { key, g, class, own = this account, account = name }, ... }
    -- by account (this one first), then richest first
    GoldByChar = function()
        local out, own = {}, mod.AccountId()
        for i, id in ipairs(mod.AccountIds()) do
            local a = mod.Account(id)
            for key, c in pairs(a and a.chars or {}) do
                if tonumber(c.g) then
                    out[#out + 1] = { key = key, g = c.g, r = tonumber(c.r), we = tonumber(c.we), ws = tonumber(c.ws), class = c.c,
                        own = id == own, account = mod.AccountName(id), id = id, order = i }
                end
            end
        end
        table.sort(out, function(a, b)
            if a.order ~= b.order then return a.order < b.order end
            return a.g > b.g
        end)
        return out
    end,
    -- class of a character of any known account (privacy names of characters outside the team)
    ClassOf = function(key)
        for _, id in ipairs(mod.AccountIds()) do
            local a = mod.Account(id)
            local c = a and a.chars and a.chars[key]
            if c and type(c.c) == "string" and c.c ~= "" then return c.c end
        end
    end,
    -- delete a character that no longer exists (true, or false and why); why it can't be (nil = it can)
    DeleteChar = function(key) return mod.DeleteChar(key) end,
    CannotDelete = function(key) return mod.CannotDelete(key) end,
    -- the account a character is on: name ("WoW2"), whether it is this one, its id; nil = unknown
    AccountOfChar = function(key)
        local own = mod.AccountId()
        if MMT.IsSelf(key) or (Store().chars[key]) then return mod.AccountName(own), true, own end
        for id, a in pairs(Store().accounts) do
            if a.chars and a.chars[key] then return mod.AccountName(id), id == own, id end
        end
        local id = Store().memberAccount[key]
        if id and Store().accounts[id] then return mod.AccountName(id), id == own, id end
    end,
    -- this account's name ("WoW1"), whether it was renamed, and renaming it ("" = automatic)
    AccountName = function() return mod.OwnAccountName() end,
    SetAccountName = function(text) mod.SetAccountName(text) end,
    -- quick settings: Statistics options
    Get = function(key) return M.db[key] end,
    Set = function(key, v) M.db[key] = v end,
}
