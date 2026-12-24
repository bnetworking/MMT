-- MMT Statistics: craft cooldowns (Transmute, Mooncloth, Salt Shaker).
--
-- Only the professions a character has are looked at, and only their few
-- cooldowns:
--   Alchemy        "Transmute": Arcanite and the essence transmutes share one
--                  cooldown in Forever (Iron to Gold / Mithril to Truesilver have
--                  their own 1-hour cooldowns: not tracked)
--   Tailoring      "Mooncloth"
--   Leatherworking "Salt Shaker" (an item: its cooldown, when the character owns one)
-- Read after login, every hour, after one of them is used and when the
-- profession window opens; out of combat, hidden (secret) values are skipped.
-- The game gives the time left; the date and time it is ready again (readyAt,
-- unix time) is worked out from it, so it stays right while the character is offline.
--
-- Store().craftcd[key] = { t = time read, cd = { [type] = readyAt (0 = ready now) } }
-- Team: "SCD:<t>:Transmute=<readyAt>;Mooncloth=0" after each read when it changed,
-- after login and every hour; "SCQ" asks the others for theirs (after login).
-- Other accounts' offline characters come with the account summary (field cc).

local _, mod = ...
local MMT = MMT
local M = mod.M
local Safe, IsSecret = MMT.Safe, MMT.IsSecret

local TYPES = { "Transmute", "Mooncloth", "Salt Shaker" }
mod.CRAFT_CD_TYPES = TYPES
local PROFESSION = { Transmute = "Alchemy", Mooncloth = "Tailoring", ["Salt Shaker"] = "Leatherworking" }
-- spells per type (one shared cooldown: the first one known / cooling down counts)
local SPELLS = {
    Transmute = { 17187,                                    -- Arcanite
        17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566 },   -- the essence transmutes
    Mooncloth = { 18560 },
}
local SALT_SHAKER = 15846
-- what a use makes when the cast wasn't seen (Transmute: unknown without the cast)
local DEFAULT_MADE = { Mooncloth = "Mooncloth", ["Salt Shaker"] = "Refined Deeprock Salt" }
-- the cooldowns on Forever (to date a use whose cast wasn't seen)
local DURATION = { Transmute = 47 * 3600, Mooncloth = 95 * 3600, ["Salt Shaker"] = 71 * 3600 }
local HIST_KEEP, HIST_MAX, HIST_SHARE = 365 * 86400, 1000, 300
local lastCast = {}   -- [type] = { t = time(), made = "Arcanite" }: the cast just seen
local MIN_CD = 60          -- shorter is the global cooldown, not a craft cooldown
local EVERY = 3600         -- read and share every hour

local function Plain(v) if v == nil or IsSecret(v) then return nil end return v end
local function Store()
    local s = mod.Store()
    s.craftcd = s.craftcd or {}
    return s
end
local function On() return M.enabled and M.db.trackCraftCD ~= false end
-- something changed (own read, a team member's, an account summary): the Dashboard redraws
local function Changed() if MMT.Fire then MMT.Fire("CRAFT_CD_CHANGED") end end

-- seconds left of a cooldown (start, duration from the game), nil when unreadable
-- A long cooldown that started before this login can come with its start time
-- wrapped by 2^32 milliseconds (it then lies in the future): seen on Mooncloth,
-- 51 days instead of 1 day 17 hours. Such a start is moved back by that much.
local WRAP = 2 ^ 32 / 1000
local function Left(start, duration)
    start, duration = tonumber(Plain(start)), tonumber(Plain(duration))
    if not start or not duration then return nil end
    if start <= 0 or duration <= MIN_CD then return 0 end
    local now = GetTime()
    while start > now + 1 do start = start - WRAP end
    return math.min(duration, math.max(0, start + duration - now))
end

local function SpellLeft(id)
    if C_Spell and C_Spell.GetSpellCooldown then
        local info = Safe(C_Spell.GetSpellCooldown, id)
        if type(info) == "table" then return Left(info.startTime, info.duration) end
    elseif GetSpellCooldown then
        return Left(Safe(GetSpellCooldown, id))
    end
end

local function Knows(id)
    if IsPlayerSpell and Plain(Safe(IsPlayerSpell, id)) then return true end
    if IsSpellKnown and Plain(Safe(IsSpellKnown, id)) then return true end
    return false
end

-- the recipes the profession window shows as learned (remembered per character)
local function NoteKnownFromWindow(c)
    local T = C_TradeSkillUI
    if not (T and T.GetRecipeInfo) then return end
    for kind, ids in pairs(SPELLS) do
        for _, id in ipairs(ids) do
            local info = Safe(T.GetRecipeInfo, id)
            if type(info) == "table" and Plain(info.learned) then
                c.ccKnown = c.ccKnown or {}
                c.ccKnown[kind] = true
            end
        end
    end
end

local function OwnsShaker()
    local count = (C_Item and C_Item.GetItemCount) and Safe(C_Item.GetItemCount, SALT_SHAKER, true)
        or (GetItemCount and Safe(GetItemCount, SALT_SHAKER, true))
    return (tonumber(Plain(count)) or 0) > 0
end

-- this character's cooldowns now: { [type] = readyAt (0 = ready) }; nil = nothing readable
local last = { reads = 0, hidden = 0, report = {} }
local function Read()
    local c = mod.Char()
    if not c then return nil end
    local profs = mod.ReadProfessions()
    local now, out, report = time(), {}, {}
    for _, kind in ipairs(TYPES) do
        local prof = profs[PROFESSION[kind]]
        if prof then
            local left, known
            if kind == "Salt Shaker" then
                known = OwnsShaker()
                if known and C_Container and C_Container.GetItemCooldown then
                    left = Left(Safe(C_Container.GetItemCooldown, SALT_SHAKER))
                end
            else
                known = c.ccKnown and c.ccKnown[kind] or false
                for _, id in ipairs(SPELLS[kind]) do
                    local l = SpellLeft(id)
                    if Knows(id) then known = true end
                    if l and l > 0 then left = math.max(left or 0, l); known = true
                    elseif l == 0 and left == nil then left = 0 end
                end
                if known then c.ccKnown = c.ccKnown or {}; c.ccKnown[kind] = true end
            end
            if known and left then
                out[kind] = left > 0 and math.floor(now + left + 0.5) or 0
            elseif known then
                last.hidden = last.hidden + 1
            end
            report[#report + 1] = ("%s (%s %s): known=%s left=%s"):format(kind, PROFESSION[kind], tostring(prof.r),
                tostring(known), left and math.floor(left) or "?")
        end
    end
    last.report = report
    last.reads = last.reads + 1
    return out
end

-- "Transmute=<readyAt>/Arcanite" (older versions read the number and skip the rest)
local function Encode(e)
    local parts = {}
    for _, kind in ipairs(TYPES) do
        if e.cd[kind] then
            local made = e.made and e.made[kind]
            parts[#parts + 1] = kind .. "=" .. e.cd[kind] .. (made and ("/" .. made:gsub("[;=/:]", "")) or "")
        end
    end
    return ("SCD:%d:%s"):format(e.t, table.concat(parts, ";"))
end

local lastSent
local function Send(force)
    local key = MMT.PlayerFull()
    local e = key and Store().craftcd[key]
    if not e then return end
    local msg = Encode(e)
    -- only a change, unless it is the login / hourly share
    local body = msg:gsub("^SCD:%d+:", "")
    if not force and body == lastSent then return end
    lastSent = body
    MMT.SendToTeam(msg, true, "BULK")
end

---------------------------------------------------------------------------
-- History: every use of these cooldowns (when, what was made, character, account),
-- kept a year. Store().craftHist = { { t, k = key, ty = type, m = made, a = account id }, ... }
-- Own uses go to the team at once (SCH) and with the account summary (ch).
---------------------------------------------------------------------------
local function History()
    local s = Store()
    s.craftHist = s.craftHist or {}
    return s.craftHist
end
local function HistId(e) return ("%s|%s|%d"):format(e.k, e.ty, math.floor((e.t or 0) / 600)) end
local function AddHistory(e)
    if type(e) ~= "table" or type(e.k) ~= "string" or not PROFESSION[e.ty] or not tonumber(e.t) then return false end
    local h = History()
    local id = HistId(e)
    for _, x in ipairs(h) do
        if HistId(x) == id then
            if not x.m and e.m then x.m = e.m return true end   -- what was made, learned later
            return false
        end
    end
    h[#h + 1] = { t = tonumber(e.t), k = e.k, ty = e.ty, m = e.m, a = e.a }
    table.sort(h, function(a, b) return a.t < b.t end)
    local old = time() - HIST_KEEP
    while #h > 0 and (h[1].t < old or #h > HIST_MAX) do table.remove(h, 1) end
    return true
end
function mod.MergeCraftHistory(list, account)
    if type(list) ~= "table" then return end
    local any = false
    for _, e in ipairs(list) do
        if type(e) == "table" then
            e.a = e.a or account
            if AddHistory(e) then any = true end
        end
    end
    if any then Changed() end
end
-- this account's uses (for the summary)
function mod.OwnCraftHistory()
    local own, out = mod.AccountId(), {}
    local h = History()
    for i = math.max(1, #h - HIST_SHARE * 2), #h do
        local e = h[i]
        if e and e.a == own then out[#out + 1] = e end
    end
    while #out > HIST_SHARE do table.remove(out, 1) end
    return out
end
-- every use, newest first: { { t, key, type, made, account (name), own }, ... }
function mod.CraftHistory()
    local out, own = {}, mod.AccountId()
    local h = History()
    for i = #h, 1, -1 do
        local e = h[i]
        out[#out + 1] = { t = e.t, key = e.k, type = e.ty, made = e.m,
            account = e.a and mod.AccountName(e.a) or nil, id = e.a, own = e.a == own }
    end
    return out
end

function mod.ReadCraftCooldowns(share)
    if not On() then return end
    if (InCombatLockdown and InCombatLockdown()) then return end
    local cd = Read()
    local key = MMT.PlayerFull()
    if not (cd and key) then return end
    local old = Store().craftcd[key]
    local now, made = time(), {}
    for kind, at in pairs(cd) do
        local before = old and old.cd and old.cd[kind]
        local cast = lastCast[kind]
        if cast and now - cast.t > 300 then cast = nil end
        -- a new use: the cooldown runs now and didn't before (or ran to an earlier time)
        local isNew = at > 0 and ((before and (before == 0 or before < now or at > before + 600)) or (not before and cast ~= nil))
        if isNew then
            made[kind] = (cast and cast.made) or DEFAULT_MADE[kind]
            local e = { t = cast and cast.t or math.max(at - DURATION[kind], now - 3600), k = key, ty = kind, m = made[kind], a = mod.AccountId() }
            if AddHistory(e) then
                MMT.SendToTeam(("SCH:%d:%s:%s"):format(e.t, kind, (e.m or ""):gsub("[:]", "")), true, "BULK")
                M:Debug("craft cooldown used: %s %s (%s)", kind, tostring(e.m), MMT.Repr(key))
            end
            lastCast[kind] = nil
        elseif at > 0 and old and old.made and old.made[kind] then
            made[kind] = old.made[kind]   -- the same cooldown as before: what it made
        end
    end
    Store().craftcd[key] = { t = now, cd = cd, made = next(made) and made or nil }
    Send(share)
    Changed()
end

-- after login, then every hour
local ticker
M:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
    C_Timer.After(8, function()
        mod.ReadCraftCooldowns(true)
        if On() then MMT.SendToTeam("SCQ", true, "BULK") end
    end)
    if not ticker and C_Timer.NewTicker then
        ticker = C_Timer.NewTicker(EVERY, function() mod.ReadCraftCooldowns(true) end)
    end
end)
-- after using one of them (the cooldown starts a moment later), and when the profession window opens
local watched = {}
for _, ids in pairs(SPELLS) do for _, id in ipairs(ids) do watched[id] = true end end
local spellType = {}
for kind, ids in pairs(SPELLS) do for _, id in ipairs(ids) do spellType[id] = kind end end
local function SpellName(id)
    local n = C_Spell and C_Spell.GetSpellName and Safe(C_Spell.GetSpellName, id)
    if not n and GetSpellInfo then n = Safe(GetSpellInfo, id) end
    return Plain(n)
end
M:On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
    if unit ~= "player" then return end
    spellID = Plain(spellID)
    if not (spellID and watched[spellID]) then return end
    -- "Transmute: Arcanite" -> "Arcanite"
    local name = SpellName(spellID)
    local made = type(name) == "string" and (name:match("^[^:]+:%s*(.+)$") or name) or nil
    lastCast[spellType[spellID]] = { t = time(), made = made }
    C_Timer.After(1, function() mod.ReadCraftCooldowns() end)
end)
local shakerSoon
M:On("BAG_UPDATE_COOLDOWN", function()
    if shakerSoon or not On() then return end
    shakerSoon = true
    C_Timer.After(2, function() shakerSoon = nil mod.ReadCraftCooldowns() end)
end)
M:On("TRADE_SKILL_SHOW", function()
    C_Timer.After(1, function()
        local c = mod.Char()
        if c then NoteKnownFromWindow(c) end
        mod.ReadCraftCooldowns()
    end)
end)

-- the team's
M:Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or MMT.IsSelf(key) then return end
    if text == "SCQ" then
        if On() then Send(true) end
        return
    end
    local ht, hty, hm = text:match("^SCH:(%d+):([^:]+):(.*)$")
    if ht then
        local acc = mod.AccountOf and mod.AccountOf(key)
        if AddHistory({ t = tonumber(ht), k = key, ty = hty, m = hm ~= "" and hm or nil, a = acc }) then Changed() end
        return
    end
    local t, body = text:match("^SCD:(%d+):(.*)$")
    if not t then return end
    local cd, made = {}, {}
    for part in body:gmatch("[^;]+") do
        local kind, v, m = part:match("^([^=]+)=(%d+)/?(.*)$")
        if kind and PROFESSION[kind] then
            cd[kind] = tonumber(v)
            if m and m ~= "" then made[kind] = m end
        end
    end
    local old = Store().craftcd[key]
    if old and (old.t or 0) > tonumber(t) then return end
    Store().craftcd[key] = { t = tonumber(t), cd = cd, made = next(made) and made or nil }
    Changed()
end)

-- account summaries: this account's characters go along (field cc); theirs are kept if newer
function mod.OwnCraftCD()
    local out, chars = {}, mod.Store().chars
    for key, e in pairs(Store().craftcd) do
        if chars[key] and chars[key].acc == mod.AccountId() then out[key] = e end
    end
    return out
end
function mod.MergeCraftCD(cc)
    if type(cc) ~= "table" then return end
    local s, any = Store().craftcd, false
    for key, e in pairs(cc) do
        local deleted = mod.Store().deletedChars and mod.Store().deletedChars[key]
        if deleted and tonumber(e.t) and e.t > deleted then deleted = nil end   -- read after the deletion: it exists
        if not deleted and type(key) == "string" and type(e) == "table" and type(e.cd) == "table" and tonumber(e.t) then
            if not s[key] or (s[key].t or 0) < e.t then s[key] = { t = e.t, cd = e.cd, made = type(e.made) == "table" and e.made or nil }; any = true end
        end
    end
    if any then Changed() end
end

-- every known cooldown: { { key, type, readyAt (0 = ready), t = read }, ... }, ready first, then soonest
function mod.CraftCooldowns()
    local list, now = {}, time()
    for key, e in pairs(Store().craftcd) do
        for kind, at in pairs(e.cd or {}) do
            list[#list + 1] = { key = key, type = kind, readyAt = (at > 0 and at > now) and at or 0, t = e.t,
                made = e.made and e.made[kind] }
        end
    end
    table.sort(list, function(a, b)
        if a.readyAt ~= b.readyAt then return a.readyAt < b.readyAt end
        if a.key ~= b.key then return a.key < b.key end
        return a.type < b.type
    end)
    return list
end

---------------------------------------------------------------------------
-- Alert: "<type> is ready on <name>" (option, off by default). Shown by the FTL
-- leader's client for the whole team; without an FTL leader every client only
-- for its own character. Each ready time is announced once (also across reloads).
---------------------------------------------------------------------------
local function AlertsHere(key)
    local leader = MMT.FTLLeader and MMT.FTLLeader()
    if leader and MMT.IsOnline(leader) then return MMT.IsFTLLeader(MMT.PlayerFull()) end
    return MMT.IsSelf(key)
end

local function CheckAlerts()
    if not (On() and M.db.craftCDAlert) then return end
    local s = Store()
    s.ccAlerted = s.ccAlerted or {}   -- [key|type] = true: "ready" said, until it cools down again
    local now = time()
    for key, e in pairs(s.craftcd) do
        for kind, at in pairs(e.cd or {}) do
            local id = key .. "|" .. kind
            if at > now then
                s.ccAlerted[id] = nil
            elseif not s.ccAlerted[id] and AlertsHere(key) then
                s.ccAlerted[id] = true
                local text = ("%s is ready on %s."):format(kind, MMT.ShownName(key))
                MMT.Print(text)
                if RaidNotice_AddMessage and RaidWarningFrame then
                    pcall(RaidNotice_AddMessage, RaidWarningFrame, text, ChatTypeInfo and ChatTypeInfo.RAID_WARNING)
                end
            end
        end
    end
end
C_Timer.NewTicker(60, CheckAlerts)
mod.CheckCraftCDAlerts = CheckAlerts

function mod.CraftCDReport(add)
    add(("  craft cooldowns: on=%s alert=%s reads=%d hidden=%d  known characters=%d"):format(tostring(On()),
        tostring(M.db.craftCDAlert), last.reads, last.hidden,
        (function() local n = 0 for _ in pairs(Store().craftcd) do n = n + 1 end return n end)()))
    for _, line in ipairs(last.report) do add("    " .. line) end
    for _, e in ipairs(mod.CraftCooldowns()) do
        add(("    %s %s: %s (read %s)"):format(MMT.Repr(e.key), e.type,
            e.readyAt == 0 and "ready" or date("%Y-%m-%d %H:%M", e.readyAt), date("%Y-%m-%d %H:%M", e.t or 0)))
    end
end
