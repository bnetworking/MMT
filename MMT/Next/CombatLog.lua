-- MMT next: switches the game's combat log on inside instances, only on the client whose
-- character leads the group (or plays there alone). Off by default (Statistics & Data > Settings).
--
-- Addons can't read that log: the game writes it to a file (Logs\WoWCombatLog-<date>.txt), for
-- sites like Warcraft Logs or to check MMT's own data with. So this only turns the switch:
--   * on inside a dungeon or raid, while leading,
--   * off a minute after leaving it (a corpse run or the next run stay in one file), or as soon as
--     somebody else leads or the option is switched off,
--   * only what it switched on itself is switched off; switched off by hand it stays off until
--     the next instance.
-- The game allows 5 calls of LoggingCombat in 10 seconds for all addons, so it is only asked when
-- something changes. It switches the log off by itself at a logout, but not at a /reload.

local _, ns = ...
local Log = {}
ns.CombatLog = Log

local LEAVE, AGAIN = 60, 11
local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
-- account-wide: want = the option, on = MMT switched the log on (kept over a /reload)
local function State()
    MMTDB.next = MMTDB.next or {}
    MMTDB.next.combatLog = MMTDB.next.combatLog or {}
    return MMTDB.next.combatLog
end
function Log.On() return State().want == true end

local function Inside()
    local inside, kind = ns.Safe(IsInInstance)
    kind = Plain(kind)
    return Plain(inside) and (kind == "party" or kind == "raid") and true or false
end
local function Leads()
    if not Plain(ns.Safe(IsInGroup)) then return true end
    return Plain(ns.Safe(UnitIsGroupLeader, "player")) and true or false
end

local handled   -- this visit: switched on, or it was on already
local leftAt, nextTry
-- true / false: it is so now; nil: the game didn't let us (too many calls), later again
local function Switch(on)
    local now = Plain(ns.Safe(LoggingCombat, on))
    if now == nil then nextTry = GetTime() + AGAIN return nil end
    return (now and true or false) == on
end
local function Off(why)
    if Switch(false) == nil then return end
    State().on, leftAt = nil, nil
    ns.Print("Combat log off" .. (why and ": " .. why or "") .. ".")
end
local function Check()
    if not (ns.ready and MMTDB and LoggingCombat) or nextTry and GetTime() < nextTry then return end
    nextTry = nil
    local state, want, inside = State(), Log.On(), Inside()
    if state.on then
        if not want then Off() handled = nil return end
        if inside then
            leftAt = nil
            handled = true
            if not Leads() then Off("somebody else leads the group") handled = nil end
        else
            leftAt = leftAt or GetTime()
            if GetTime() - leftAt >= LEAVE then Off() handled = nil end
        end
        return
    end
    if not (want and inside) then handled = nil return end
    if handled or not Leads() then return end
    local already = Plain(ns.Safe(LoggingCombat))
    if already == nil then nextTry = GetTime() + AGAIN return end
    if already then handled = true return end   -- (by hand or another addon: theirs)
    local ok = Switch(true)
    if ok == nil then return end
    handled = true
    if ok then
        state.on = true
        ns.Print("Combat log on (Logs\\WoWCombatLog).")
    end
end
Log.Check = Check
function Log.Set(on) State().want = on and true or nil nextTry = nil Check() end
-- the game's "Advanced Combat Logging" (System > Network); nil: not known
function Log.Advanced()
    local v = Plain(ns.Safe(C_CVar and C_CVar.GetCVar or GetCVar, "advancedCombatLogging"))
    if v == nil then return nil end
    return tostring(v) == "1"
end

ns.On("PLAYER_ENTERING_WORLD", function(login)
    if login and MMTDB then State().on, handled = nil, nil end   -- (the game switched it off at the logout)
    C_Timer.After(2, Check)
end)
C_Timer.NewTicker(3, Check)
