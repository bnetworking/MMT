-- MMT: addon messages between the team's game clients (from MMT 0.1.x,
-- tested on WoW: Forever), extended with rested XP and layer.
--
-- Every client runs its own copy of MMT. Characters that play at the same
-- time are on different accounts, so every client has its own saved team.
-- A client only accepts XP messages from characters in ITS team.
--
-- Sending (see "Send queue" below): every message goes through one queue
-- with three priorities (ALERT, NORMAL, BULK). The game allows each addon
-- prefix about 10 messages, then 1 per second, on party/raid/guild (and on
-- whispers inside instances); the queue keeps to that, keeps a data-rate cap
-- (800 bytes/s, 1200 with "faster sending") and sends again what the game
-- throttled. Large transfers use their own prefix "MMTB", so they can't
-- delay heartbeats and alerts, and outside instances they go by whisper to
-- each team member (whispers aren't throttled there).
-- Team messages go to the party/raid (or the guild in guild mode), and by
-- whisper to team members who aren't reached that way.
--
-- Lockdown: during instance boss fights (and other restricted moments) the
-- game blocks addon messages (result AddOnMessageLockdown). The queue then
-- holds everything and sends it when the restriction ends: no message is
-- lost, it only comes late. Alerts older than ALERT_STALE seconds are dropped
-- then (they'd report a moment that is over).
--
-- Leader tag (FTL): a message can be meant only for the FTL leader ("@L:")
-- or only for everybody but the leader ("@F:"). Each receiving client checks
-- against the leader IT knows, drops the message if it isn't meant for it,
-- and passes it on without the tag. See ns.SendToLeader / scope below.

local _, ns = ...

ns.status = {}   -- [teamKey] = { level, cur, max, rested, class, layer, layerKey, isMax, last, online, sender }
ns.recent = {}   -- last received addon messages (debug report)

local RegisterPrefix = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
local SendAddon = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage

local ONLINE_TIMEOUT = 90
local HEARTBEAT = 30

-- result names: the game's own enum when it has one (the numbers moved in 12.0)
local RESULT = {
    [0] = "Success", [1] = "InvalidPrefix", [2] = "InvalidMessage", [3] = "AddonMessageThrottle",
    [4] = "InvalidChatType", [5] = "NotInGroup", [6] = "TargetRequired", [7] = "InvalidChannel",
    [8] = "ChannelThrottle", [9] = "GeneralError", [10] = "NotInGuild", [11] = "AddOnMessageLockdown",
    [12] = "TargetOffline",
}
if Enum and type(Enum.SendAddonMessageResult) == "table" then
    RESULT = {}
    for name, v in pairs(Enum.SendAddonMessageResult) do RESULT[v] = name end
end

ns.bulkPrefix = ns.prefix .. "B"   -- "MMTB": large transfers
-- The game counts the group/guild allowance (10 messages, then 1 per second)
-- per prefix, so large transfers on those channels are spread over four
-- prefixes: up to 4 messages per second (the data-rate cap still applies).
ns.bulkPrefixes = { ns.bulkPrefix, ns.bulkPrefix .. "2", ns.bulkPrefix .. "3", ns.bulkPrefix .. "4" }
local isBulk, isOurs = {}, { [ns.prefix] = true }
for _, p in ipairs(ns.bulkPrefixes) do isBulk[p], isOurs[p] = true, true end
function ns.IsOurPrefix(prefix) return isOurs[prefix] == true end

---------------------------------------------------------------------------
-- Send queue
---------------------------------------------------------------------------
local PRIOS = { "ALERT", "NORMAL", "BULK" }
local queues = { ALERT = {}, NORMAL = {}, BULK = {} }
local ALLOWANCE, REGEN = 10, 1        -- per prefix (the game's defaults)
local OVERHEAD = 40                   -- bytes counted per message besides the text
local BURST = 4000                    -- bytes that may go out at once
local MAX_TRIES = 8

local buckets = {}                    -- [prefix] = { tokens, t }
local bytesAvail, bytesTime = BURST, 0
local whisperThrottledUntil = 0       -- the game throttled a whisper: count whispers too for a while
local pumpScheduled, pumping = false, false
ns.commStats = { sent = 0, bytes = 0, throttled = 0, failed = 0, maxQueued = 0 }

local function Rate()
    return (ns.db and ns.db.comm and ns.db.comm.fast) and 1200 or 800
end
ns.CommRate = Rate

local function IsSuccess(res) return res == 0 or res == true or res == nil end
local function IsThrottle(res) return RESULT[res] == "AddonMessageThrottle" or RESULT[res] == "ChannelThrottle" end
local function IsLockdown(res) return RESULT[res] == "AddOnMessageLockdown" end

-- Lockdown (instance boss fights etc.): addon messages are blocked
local ALERT_STALE = 60          -- seconds: older alerts are dropped when it ends
local lockedSeen = 0            -- GetTime() of the last lockdown answer
local lockdown = { since = nil, count = 0, held = 0, dropped = 0, last = nil }
ns.commLockdown = lockdown
local function GameSaysLocked()
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
        local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
        if ok and locked then return true end
    end
    local RA, T = C_RestrictedActions, Enum and Enum.AddOnRestrictionType
    if RA and RA.GetAddOnRestrictionState and T and T.Chat then
        local ok, state = pcall(RA.GetAddOnRestrictionState, T.Chat)
        local S = Enum.AddOnRestrictionState
        if ok and state and S and state == S.Active then return true end
    end
    return false
end
local function Locked()
    return GameSaysLocked() or GetTime() - lockedSeen < 2
end
ns.CommLocked = Locked

-- is this message counted against the prefix allowance?
local function Counted(channel)
    if channel ~= "WHISPER" then return true end
    return (IsInInstance and IsInInstance()) or GetTime() < whisperThrottledUntil
end

local function Bucket(prefix)
    local b = buckets[prefix]
    local now = GetTime()
    if not b then b = { tokens = ALLOWANCE, t = now }; buckets[prefix] = b end
    b.tokens = math.min(ALLOWANCE, b.tokens + (now - b.t) * REGEN)
    b.t = now
    return b
end

local function RawSend(item)
    local ok, res = pcall(SendAddon, item.prefix, item.msg, item.channel, item.target)
    if not ok then res = "error: " .. tostring(res) end
    ns.Debug("SEND %s%s %s %s -> %s %s", item.prefix == ns.prefix and "" or (item.prefix .. " "), item.channel or "?",
        item.target and ns.Repr(item.target) or "", item.msg:sub(1, 40), tostring(res), RESULT[res] or "")
    return res
end

local Pump

local function Schedule(delay)
    if pumpScheduled then return end
    pumpScheduled = true
    C_Timer.After(delay or 0.1, function() pumpScheduled = false; Pump() end)
end

local function LockStart()
    if lockdown.since then return end
    lockdown.since = GetTime()
    lockdown.count = lockdown.count + 1
    ns.Debug("COMM lockdown: the game blocks addon messages, holding the queue")
end
-- while held: alerts that waited too long are dropped
local function DropStale()
    local now, q = GetTime(), queues.ALERT
    for i = #q, 1, -1 do
        if not q[i].done and now - (q[i].t or now) > ALERT_STALE then
            table.remove(q, i)
            lockdown.dropped = lockdown.dropped + 1
            lockdown.droppedNow = (lockdown.droppedNow or 0) + 1
        end
    end
end
-- the first message got through again
local function LockEnd()
    if not lockdown.since then return end
    local secs = GetTime() - lockdown.since
    lockdown.since = nil
    local held = #queues.ALERT + #queues.NORMAL + #queues.BULK
    lockdown.last = ("%ds, %d more waiting, %d stale alerts dropped"):format(math.floor(secs + 0.5), held, lockdown.droppedNow or 0)
    lockdown.droppedNow = 0
    ns.Debug("COMM lockdown over after %s", lockdown.last)
end

Pump = function()
    if pumping then return end
    if Locked() then
        LockStart()
        Schedule(2)
        return
    end
    if lockdown.since then DropStale() end
    pumping = true
    local now = GetTime()
    bytesAvail = math.min(BURST, bytesAvail + (now - bytesTime) * Rate())
    bytesTime = now
    local left = 0
    for _, prio in ipairs(PRIOS) do
        local q = queues[prio]
        while q[1] do
            local item = q[1]
            local size = #item.msg + #item.prefix + OVERHEAD
            if bytesAvail < size then break end
            -- large transfers on group/guild: the bulk prefix with most allowance left
            if isBulk[item.prefix] and Counted(item.channel) then
                local best, most = item.prefix, -1
                for _, p in ipairs(ns.bulkPrefixes) do
                    local t = Bucket(p).tokens
                    if t > most then best, most = p, t end
                end
                item.prefix = best
            end
            local b = Counted(item.channel) and Bucket(item.prefix)
            if b and b.tokens < 1 then break end
            local res = RawSend(item)
            if IsLockdown(res) then
                -- blocked (boss fight): keep it, try again when it's over
                lockedSeen = GetTime()
                lockdown.held = lockdown.held + 1
                LockStart()
                pumping = false
                Schedule(2)
                return
            elseif IsThrottle(res) then
                ns.commStats.throttled = ns.commStats.throttled + 1
                if b then
                    b.tokens = 0
                    -- if the game counts the bulk prefixes together after all, wait for all of them
                    if isBulk[item.prefix] then for _, p in ipairs(ns.bulkPrefixes) do Bucket(p).tokens = 0 end end
                else
                    whisperThrottledUntil = GetTime() + 15
                end
                item.tries = (item.tries or 0) + 1
                if item.tries < MAX_TRIES then break end
                table.remove(q, 1)
                ns.commStats.failed = ns.commStats.failed + 1
                if item.done then pcall(item.done, false, res) end
            else
                table.remove(q, 1)
                if IsSuccess(res) then LockEnd() end
                bytesAvail = bytesAvail - size
                if b then b.tokens = b.tokens - 1 end
                ns.commStats.sent = ns.commStats.sent + 1
                ns.commStats.bytes = ns.commStats.bytes + size
                if not IsSuccess(res) then ns.commStats.failed = ns.commStats.failed + 1 end
                if item.done then pcall(item.done, IsSuccess(res), res) end
            end
        end
        left = left + #q
    end
    pumping = false
    if left > 0 then Schedule(0.1) end
end

-- Queue one message. prio: "ALERT" | "NORMAL" (default) | "BULK";
-- done(ok, result) is called once it was sent (or given up); prefix defaults to "MMT".
-- Goes out right away when the limits allow it.
local function Send(msg, channel, target, prio, done, prefix)
    prio = queues[prio] and prio or "NORMAL"
    local q = queues[prio]
    -- a heartbeat replaces one still waiting for the same channel and target:
    -- an old one going out late would report an old state (e.g. "not following"
    -- after the FOL message said otherwise)
    if type(msg) == "string" and msg:sub(1, 4) == "XP2:" and not done then
        for i = #q, 1, -1 do
            local it = q[i]
            if it.channel == channel and it.target == target and not it.done
                and type(it.msg) == "string" and it.msg:sub(1, 4) == "XP2:" then
                table.remove(q, i)
            end
        end
    end
    q[#q + 1] = { msg = msg, channel = channel, target = target, done = done, prefix = prefix or ns.prefix, t = GetTime() }
    local n = #queues.ALERT + #queues.NORMAL + #queues.BULK
    if n > ns.commStats.maxQueued then ns.commStats.maxQueued = n end
    Pump()
end

ns.SendAddon = Send

-- messages waiting per priority (debug report, sync progress)
function ns.CommQueued()
    return #queues.ALERT, #queues.NORMAL, #queues.BULK
end

-- rough seconds for sending `messages` messages with `bytes` bytes in total
---------------------------------------------------------------------------
-- Compression for large transfers (when the client has C_EncodingUtil):
-- Deflate, then Base64 (addon messages stay plain text). "Z1:" marks it.
---------------------------------------------------------------------------
local function Enc() return C_EncodingUtil end
local function Method() return Enum and Enum.CompressionMethod and Enum.CompressionMethod.Deflate end

function ns.CanCompress()
    local e = Enc()
    return (e and e.CompressString and e.DecompressString and e.EncodeBase64 and e.DecodeBase64) and true or false
end

-- the text compressed when that makes it shorter, else as it is
function ns.Pack(text)
    if not ns.CanCompress() or #text < 200 then return text end
    local e = Enc()
    local ok, z = pcall(e.CompressString, text, Method())
    if not ok or type(z) ~= "string" then return text end
    local ok2, b = pcall(e.EncodeBase64, z)
    if ok2 and type(b) == "string" and #b + 3 < #text then return "Z1:" .. b end
    return text
end

-- the original text; nil if it can't be unpacked here
function ns.Unpack(text)
    if text:sub(1, 3) ~= "Z1:" then return text end
    if not ns.CanCompress() then return nil end
    local e = Enc()
    local ok, z = pcall(e.DecodeBase64, text:sub(4))
    if not ok or type(z) ~= "string" then return nil end
    local ok2, plain = pcall(e.DecompressString, z, Method())
    if ok2 and type(plain) == "string" then return plain end
end

-- (counted: on group/guild channels; prefixes: how many prefixes share them)
function ns.CommEstimate(messages, bytes, counted, prefixes)
    local p = prefixes or 1
    local byRate = (bytes + messages * OVERHEAD) / Rate()
    local byAllowance = counted and math.max(0, messages - ALLOWANCE * p) / (REGEN * p) or 0
    return math.max(1, math.ceil(math.max(byRate, byAllowance)))
end

---------------------------------------------------------------------------
-- Long texts: split into parts on the bulk prefix and put back together on
-- the other side ("MPT:<id>:<part>:<parts>:<text>"). The whole text then
-- arrives like any other message (TEAM_MESSAGE for modules).
---------------------------------------------------------------------------
local MPT_CHUNK = 220

-- leader tag: scope "LEADER" = only the FTL leader handles the message,
-- "FOLLOWERS" = everybody but the leader. nil = everybody.
local SCOPE_TAG = { LEADER = "@L:", FOLLOWERS = "@F:" }
local SCOPE_NAME = { L = "LEADER", F = "FOLLOWERS" }
local function Scoped(msg, scope)
    local tag = scope and SCOPE_TAG[scope]
    return tag and (tag .. msg) or msg
end

local function Parts(text)
    local id = tostring(math.random(100000, 999999))
    local n = math.max(1, math.ceil(#text / MPT_CHUNK))
    local list = {}
    for i = 1, n do
        list[i] = ("MPT:%s:%d:%d:%s"):format(id, i, n, text:sub((i - 1) * MPT_CHUNK + 1, i * MPT_CHUNK))
    end
    return list
end

-- to one character (target = whisper name) or, without target, to the team
function ns.SendLong(text, target, prio, scope)
    text = Scoped(text, scope)   -- the tag is in the whole text, checked after it is put together
    for _, part in ipairs(Parts(text)) do
        if target then Send(part, "WHISPER", target, prio or "BULK", nil, ns.bulkPrefix)
        else ns.SendToTeam(part, true, prio or "BULK", ns.bulkPrefix) end
    end
end

local function Note(line)
    local r = ns.recent
    r[#r + 1] = date("%H:%M:%S") .. " " .. line
    if #r > 15 then table.remove(r, 1) end
end

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
function ns.IsOnline(key)
    if ns.IsSelf(key) then return true end
    local s = ns.status[key]
    return s ~= nil and s.online and (GetTime() - s.last) < ONLINE_TIMEOUT
end

-- Is this equipped bag a plain bag? Quivers / ammo pouches, soul, herb,
-- enchanting, mining, ... bags take only one kind of item: not counted.
-- The game's bag family says so; the bag item itself (class Quiver, or a
-- Container that isn't a plain Bag) too, in case the family reads 0.
-- The reagent bag (bag 5, crafting reagents only) lies past NUM_BAG_SLOTS
-- and isn't counted either.
local function PlainBag(bag)
    local _, family = C_Container.GetContainerNumFreeSlots(bag)
    if family ~= nil and family ~= 0 then return false, "family " .. tostring(family) end
    if bag == 0 then return true end
    local inv = C_Container.ContainerIDToInventoryID and ns.Safe(C_Container.ContainerIDToInventoryID, bag)
    local id = inv and ns.Safe(GetInventoryItemID, "player", inv)
    if not id then return true end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, _, _, classID, subclassID = ns.Safe(getInstant, id)
    if classID == 11 then return false, "quiver" end                         -- Enum.ItemClass.Quiver
    if classID == 1 and subclassID and subclassID ~= 0 then return false, "special bag " .. subclassID end
    return true
end
ns.PlainBag = PlainBag

-- free slots in plain bags (profession / ammo / reagent bags don't count) and total slots
local function BagSpace()
    local free, total = 0, 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        if slots > 0 and PlainBag(bag) then
            local f = C_Container.GetContainerNumFreeSlots(bag)
            free, total = free + (f or 0), total + slots
        end
    end
    return free, total
end

-- average (all items) and lowest durability in percent, nil without items
local function Durability()
    local cur, max, lowest = 0, 0, nil
    for slot = 1, 18 do
        local c, m = GetInventoryItemDurability(slot)
        if c and m and m > 0 then
            cur, max = cur + c, max + m
            local pct = c / m * 100
            if not lowest or pct < lowest then lowest = pct end
        end
    end
    if max == 0 then return nil, nil end
    return math.floor(cur / max * 100 + 0.5), math.floor(lowest + 0.5)
end

-- the faction watched on the reputation bar: { name, standing (1-8), cur, max }
-- (cur/max within the current standing), or nil
function ns.WatchedFaction()
    if C_Reputation and C_Reputation.GetWatchedFactionData then
        local ok, d = pcall(C_Reputation.GetWatchedFactionData)
        if ok and type(d) == "table" and d.name and not ns.IsSecret(d.name) then
            local lo, hi = d.currentReactionThreshold or 0, d.nextReactionThreshold or 0
            return { name = d.name, standing = d.reaction or 4,
                cur = math.max(0, (d.currentStanding or lo) - lo), max = math.max(0, hi - lo) }
        end
        return nil
    end
    if GetWatchedFactionInfo then
        local name, standing, lo, hi, value = GetWatchedFactionInfo()
        if name and not ns.IsSecret(name) then
            return { name = name, standing = standing or 4, cur = (value or 0) - (lo or 0), max = (hi or 0) - (lo or 0) }
        end
    end
    return nil
end

local function EncodeRep(r)
    if not r then return "" end
    return ("%d,%d,%d,%s"):format(r.standing or 0, r.cur or 0, r.max or 0, (tostring(r.name):gsub("[:|]", " ")))
end

local function DecodeRep(v)
    local standing, cur, max, name = (v or ""):match("^(%d+),(%-?%d+),(%-?%d+),(.*)$")
    if not standing then return nil end
    return { standing = tonumber(standing), cur = tonumber(cur), max = tonumber(max), name = name }
end

function ns.UpdateOwnStatus()
    local level = UnitLevel("player") or 0
    local cur, max = UnitXP("player") or 0, UnitXPMax("player") or 0
    local _, class = UnitClass("player")
    local maxLevel = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
    local isMax = level >= maxLevel or (IsXPUserDisabled and IsXPUserDisabled()) or false
    local s = {
        level = level, cur = cur, max = max, rested = GetXPExhaustion() or 0,
        class = class, layer = ns.layer, layerKey = ns.layerKey, isMax = isMax,
        last = GetTime(), online = true,
    }
    s.money = GetMoney()
    s.free, s.slots = BagSpace()
    s.durAvg, s.durMin = Durability()
    s.rep = ns.WatchedFaction()
    local key = ns.PlayerFull()
    if key then ns.status[key] = s end
    return s
end

-- The name to whisper: exactly as the game reported the sender last time
-- (that spelling is known to work), otherwise "First Last".
function ns.WhisperTarget(key)
    local s = ns.status[key]
    if s and s.sender then return s.sender end
    local m = ns.db.team[key]
    if m and m.name and m.last then return m.name .. " " .. m.last end
    return key
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
-- (the bare first name only when no other team member has it: "Bob Crasher"
-- and "Bob Builder" would both match "Bob")
local function FirstNameUnique(key)
    local first = ns.NormKey(ns.RealFirst(key))
    for other in pairs(ns.db.team) do
        if other ~= key and ns.NormKey(ns.RealFirst(other)) == first then return false end
    end
    return true
end
local function UnitInGroupByKey(key)
    local name = ns.RealName(key)
    if UnitInParty(name) or UnitInRaid(name) then return true end
    if not FirstNameUnique(key) then return ns.UnitForMember(key) ~= nil end
    return UnitInParty(ns.RealFirst(key)) or UnitInRaid(ns.RealFirst(key))
end

---------------------------------------------------------------------------
-- Guild mode: one message on the guild channel reaches every team member in
-- the guild, grouped or not. The guild roster also tells who is online.
---------------------------------------------------------------------------
ns.guildRoster = {}   -- [teamKey] = online (true/false) for team members in your guild

function ns.GuildMode()
    return ns.db and ns.db.comm and ns.db.comm.guild and IsInGuild() and true or false
end

local function RosterKey(name)
    if not name or ns.IsSecret(name) then return nil end
    return ns.Resolve(name) or ns.Resolve((name:gsub("%-[^%-]+$", "")))
end

local function ReadRoster()
    wipe(ns.guildRoster)
    if not IsInGuild() or not GetNumGuildMembers then return end
    for i = 1, (GetNumGuildMembers() or 0) do
        local name, _, _, _, _, _, _, _, online = GetGuildRosterInfo(i)
        local key = RosterKey(name)
        if key then
            ns.guildRoster[key] = online and true or false
            -- the roster knows when a member logs off before the heartbeat times out
            local st = ns.status[key]
            if st and not online and st.online then st.online = false; ns.Fire("STATUS_CHANGED") end
        end
    end
end
ns.ReadGuildRoster = ReadRoster

ns.On("GUILD_ROSTER_UPDATE", function() if ns.db and ns.db.comm and ns.db.comm.guild then ReadRoster() end end)

-- guild mode without a guild (left it, or a profile from another character):
-- checked after login (the guild is known a moment later), switched off with a note
ns.OnLogin(function()
    local function Check(final)
        if not (ns.db and ns.db.comm and ns.db.comm.guild) or IsInGuild() then return end
        if not final then
            if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
            C_Timer.After(15, function() Check(true) end)
            return
        end
        ns.db.comm.guild = false
        ns.Print("\"Use guild channel\" is off now: this character isn't in a guild (Team page).")
        ns.Refresh()
    end
    C_Timer.After(15, function() Check(false) end)
end)
ns.OnLogin(function()
    C_Timer.NewTicker(60, function()
        if ns.GuildMode() then
            if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
        end
    end)
end)

-- Which guild this client is in, with guild comm on: a short key of guild name and
-- realm, sent in the heartbeat (field "gc"). A team member is reached over the guild
-- channel only when both sides have guild comm on in the same guild and the roster
-- shows them online; checked anew with every heartbeat and roster update.
local function Hash(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
    return ("%08x"):format(h)
end
-- the guild this character is in (key), with or without guild comm
function ns.OwnGuildKey()
    if not IsInGuild() or not GetGuildInfo then return nil end
    local name, _, _, realm = GetGuildInfo("player")
    if not name or name == "" or ns.IsSecret(name) then return nil end
    if ns.IsSecret(realm) then realm = nil end
    return Hash(name .. "@" .. (realm or (GetNormalizedRealmName and GetNormalizedRealmName()) or ""))
end
function ns.OwnGuildComm()
    if not ns.GuildMode() then return nil end
    return ns.OwnGuildKey()
end
ns.CoreHeartbeat("gc", function() return ns.OwnGuildComm() end)
-- the guild for the Team page ("-" = no guild), also with guild comm off
ns.CoreHeartbeat("gk", function() return ns.OwnGuildKey() or "-" end)

-- a team member's guild: key, false = no guild, nil = not known (no heartbeat yet)
function ns.MemberGuild(key)
    if ns.IsSelf(key) then return ns.OwnGuildKey() or false end
    local s = ns.status[key]
    local gk = s and s.ext and s.ext.gk
    if gk == nil then return nil end
    return gk ~= "-" and gk or false
end

function ns.SameGuild(key)
    if ns.IsSelf(key) then return false end
    local mine = ns.OwnGuildComm()
    if not mine then return false end
    local s = ns.status[key]
    return s and s.ext and s.ext.gc == mine and ns.guildRoster[key] == true or false
end

-- team members the guild channel doesn't reach (party/raid/whisper instead)
function ns.TeamOutsideGuild()
    local list = {}
    if not IsInGuild() then return list end
    for key in pairs(ns.db.team) do
        if not ns.IsSelf(key) and not ns.SameGuild(key) then list[#list + 1] = key end
    end
    table.sort(list)
    return list
end

local function GroupChannel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
        return "INSTANCE_CHAT"
    end
    if IsInRaid() then return "RAID" elseif IsInGroup() then return "PARTY" end
end
ns.TeamGroupChannel = GroupChannel

-- Send to the team. onlyOnline: whisper only members believed to be online.
-- prio "BULK" (large transfers) outside instances: one whisper per member,
-- whispers aren't throttled there. Otherwise one message on the guild channel
-- (guild mode) or the party/raid, plus whispers for members it doesn't reach.
function ns.SendToTeam(msg, onlyOnline, prio, prefix, scope)
    if not ns.db then return end
    msg = Scoped(msg, scope)
    local function Whisper(key)
        if not ns.IsSelf(key) and (not onlyOnline or ns.IsOnline(key)) then
            Send(msg, "WHISPER", ns.WhisperTarget(key), prio, nil, prefix)
        end
    end
    local guild = ns.GuildMode()
    if prio == "BULK" and not (IsInInstance and IsInInstance()) then
        -- whispers cost the data rate once per member; one guild message
        -- reaches every member in the guild (worth it from 3 of them on)
        local inGuild = 0
        if guild then
            for key in pairs(ns.db.team) do
                if ns.SameGuild(key) then inGuild = inGuild + 1 end
            end
        end
        if inGuild < 3 then
            for key in pairs(ns.db.team) do Whisper(key) end
            return
        end
    end
    -- guild channel first: for members with guild comm on in the same guild (both
    -- sides, see SameGuild); the rest on party/raid when grouped, else by whisper
    local group = GroupChannel()
    local viaGuild, grouped = {}, {}
    for key in pairs(ns.db.team) do
        if not ns.IsSelf(key) then
            if guild and ns.SameGuild(key) then viaGuild[key] = true
            elseif group and UnitInGroupByKey(key) then grouped[key] = true end
        end
    end
    if next(viaGuild) then Send(msg, "GUILD", nil, prio, nil, prefix) end
    if group and next(grouped) then Send(msg, group, nil, prio, nil, prefix) end
    for key in pairs(ns.db.team) do
        if not ns.IsSelf(key) and not viaGuild[key] and not grouped[key] then Whisper(key) end
    end
end

-- XP2:level:cur:max:class:rested:isMax:layerKey:layer:moduleData:money:freeSlots:slots:durAvg:durMin:follow:rep
-- rep = "standing,cur,max,faction name" (watched faction)
-- moduleData is "key=value,..." from modules (e.g. eq=<equipment hash>)
function ns.BuildXPMessage()
    local s = ns.UpdateOwnStatus()
    return ("XP2:%d:%d:%d:%s:%d:%d:%s:%s:%s:%d:%d:%d:%s:%s:%s:%s"):format(s.level, s.cur, s.max, s.class or "",
        s.rested, s.isMax and 1 or 0, s.layerKey or "", s.layer or "", ns.HeartbeatExtra(),
        s.money or 0, s.free or 0, s.slots or 0, s.durAvg or "", s.durMin or "",
        ns.OwnFollowField and ns.OwnFollowField() or "", EncodeRep(s.rep))
end

-- Only for the FTL leader: whispered to the leader this client knows (if
-- online), else sent to the team with the leader tag; whichever client is the
-- leader handles it. Returns "self" (and sends nothing) when this character is
-- the leader: handle it yourself then.
function ns.SendToLeader(msg, prio, prefix)
    if not ns.db then return false end
    local leader = ns.FTLLeader and ns.FTLLeader()
    if leader and ns.IsSelf(leader) then return "self" end
    if leader and ns.IsOnline(leader) then
        Send(Scoped(msg, "LEADER"), "WHISPER", ns.WhisperTarget(leader), prio, nil, prefix)
    else
        ns.SendToTeam(msg, true, prio, prefix, "LEADER")
    end
    return true
end

-- Alerts (follow, crowd control, layer hop): the FTL leader first, then the
-- rest of the team. Both at ALERT priority: the whisper "@L:" to the leader
-- leaves the queue first; the team copy carries "@F:", so the leader (who
-- already has it) ignores it. Without a leader known (or online), or when this
-- character leads, it is one plain team message.
function ns.SendAlert(msg, prefix)
    if not ns.db then return end
    local leader = ns.FTLLeader and ns.FTLLeader()
    if leader and not ns.IsSelf(leader) and ns.IsOnline(leader) then
        Send(Scoped(msg, "LEADER"), "WHISPER", ns.WhisperTarget(leader), "ALERT", nil, prefix)
        ns.SendToTeam(msg, true, "ALERT", prefix, "FOLLOWERS")
    else
        ns.SendToTeam(msg, true, "ALERT", prefix)
    end
end

-- Notes for the leader's chat (flights taken, items sold, repairs, warnings):
-- who gets them, in this order:
--   1. the FTL leader, when online,
--   2. the group leader, if a team member,
--   3. the first online team member in team order.
-- Returns the team key (nil only without a team).
function ns.NoticeLeader()
    local leader = ns.FTLLeader and ns.FTLLeader()
    leader = leader and (ns.Resolve(leader) or leader)
    if leader and ns.IsOnline(leader) then return leader end
    if IsInGroup() then
        if UnitIsGroupLeader("player") then
            local me = ns.Resolve(ns.PlayerFull())
            if me then return me end
        else
            for _, unit in ipairs(ns.GroupUnits()) do
                if UnitIsGroupLeader(unit) and not UnitIsUnit(unit, "player") then
                    local _, _, key = ns.SplitUnit(unit)
                    key = key and ns.Resolve(key)
                    if key then return key end
                    break
                end
            end
        end
    end
    for _, key in ipairs(ns.SortedMembers()) do
        if ns.IsOnline(key) then return key end
    end
end

-- true when this character gets the notes (no team: always)
function ns.IsNoticeLeaderHere()
    local key = ns.NoticeLeader()
    return key == nil or ns.IsSelf(key)
end

-- receiving a note: whispered notes were meant for this client (the sender
-- picked it); notes to the whole team are handled by the notice leader
function ns.AcceptNotice(channel)
    return channel == "WHISPER" or ns.IsNoticeLeaderHere()
end

-- prio: "ALERT" for what can't wait (drowning), else "NORMAL"
function ns.TellLeader(msg, prio)
    if not ns.db then return end
    local key = ns.NoticeLeader()
    if not key or ns.IsSelf(key) then return "self" end
    Send(msg, "WHISPER", ns.WhisperTarget(key), prio or "NORMAL")
    return true
end

function ns.BroadcastXP(onlyOnline)
    if not ns.db then return end
    ns.SendToTeam(ns.BuildXPMessage(), onlyOnline, "NORMAL")
    ns.Fire("STATUS_CHANGED")
end

---------------------------------------------------------------------------
-- System messages: "No player named X is currently playing" for a team member
-- means they logged off: they count as offline at once (no more whispers to
-- them until they are heard from again), and the message is hidden. It is
-- only shown while pinging; with the debug log on it is logged.
---------------------------------------------------------------------------
local notFound
if ERR_CHAT_PLAYER_NOT_FOUND_S then
    notFound = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)") .. "$"
end

-- "player not found" although the member is online: in our group and
-- connected, or heard from a moment ago over party / raid / guild. Then only
-- whispers don't reach it (seen with characters from another server): it stays
-- online, and answers go over the group channel.
local function ReachableOtherwise(key)
    local unit = ns.UnitForMember and ns.UnitForMember(key)
    if unit and ns.Safe(UnitIsConnected, unit) then return true end
    local s = ns.status[key]
    return s and s.last and GetTime() - s.last < 8 and s.channel and s.channel ~= "WHISPER"
end

function ns.MarkOffline(key)
    local s = ns.status[key]
    if not (s and s.online) then return end
    if ReachableOtherwise(key) then
        if not s.noWhisper then
            ns.Debug("%s: whispers don't reach it ('player not found'), but it is online in the group / guild: stays online", ns.Repr(key))
        end
        s.noWhisper = GetTime()
        return
    end
    s.online = false
    ns.Debug("%s is offline (player not found): no more whispers until heard from", ns.Repr(key))
    ns.Fire("STATUS_CHANGED")
end

local function SystemFilter(_, _, msg)
    if not ns.db or type(msg) ~= "string" or ns.IsSecret(msg) then return end
    local window = ns.noFilterUntil and GetTime() < ns.noFilterUntil
    if window then ns.Debug("SYSTEM %s", msg:sub(1, 160)) end
    local who = notFound and msg:match(notFound)
    if not who then return end
    local key = ns.Resolve(who)
    if MMTDB.debug or window then
        ns.Debug("  'player not found' for %s -> team key %s", ns.Repr(who), ns.Repr(key))
    end
    if not key then return end
    ns.MarkOffline(key)
    if window then return end   -- pinging: shown
    return true
end
local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
if addFilter then addFilter("CHAT_MSG_SYSTEM", SystemFilter) end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local hinted = {}

local function HandleXP(key, sender, s, channel)
    local old = ns.status[key]
    local wasOnline = old and old.online and (GetTime() - old.last) < ONLINE_TIMEOUT
    s.last, s.online, s.sender, s.channel = GetTime(), true, sender, channel
    s.noWhisper = old and old.noWhisper
    if s.class and s.class ~= "" then ns.db.team[key].class = s.class end
    ns.status[key] = s
    ns.Fire("XP_RECEIVED", key, sender, s)
    if not wasOnline then
        -- they just came online: answer so they see us right away (in our
        -- group over the group channel: whispers may not reach every server)
        local group = GroupChannel()
        if group and UnitInGroupByKey(key) then
            Send(ns.BuildXPMessage(), group, nil, "NORMAL")
        else
            Send(ns.BuildXPMessage(), "WHISPER", sender, "NORMAL")
        end
        ns.Fire("MEMBER_ONLINE", key, sender)
    end
    ns.Fire("STATUS_CHANGED")
end

local function ParseXP(text)
    local level, cur, max, class = text:match("^XP:(%d+):(%d+):(%d+):(%a*)$") -- MMT 0.1.x
    if level then
        level, cur, max = tonumber(level), tonumber(cur), tonumber(max)
        return { level = level, cur = cur, max = max, rested = 0, class = class, isMax = max == 0 }
    end
    local f = { strsplit(":", text) }
    if f[1] ~= "XP2" then return nil end
    return {
        level = tonumber(f[2]) or 0, cur = tonumber(f[3]) or 0, max = tonumber(f[4]) or 0,
        class = f[5], rested = tonumber(f[6]) or 0, isMax = f[7] == "1",
        layerKey = (f[8] ~= "" and f[8]) or nil, layer = (f[9] ~= "" and f[9]) or nil,
        ext = ns.ParseHeartbeatExtra(f[10]),
        money = tonumber(f[11]), free = tonumber(f[12]), slots = tonumber(f[13]),
        durAvg = tonumber(f[14]), durMin = tonumber(f[15]),
        follow = f[16],   -- "1" following, "0" not (missing from MMT before 0.8)
        rep = DecodeRep(f[17]),   -- watched faction (from 0.8.3)
    }
end

local function HintUnknown(sender)
    if hinted[sender] then return end
    hinted[sender] = true
    ns.Print("%s (in your group) runs MMT but is not in the team stored on THIS account.", sender)
    ns.Print("Open /mmt > Team > \"Add group\" here too, or accept a profile sent with /mmt sync from the other client.")
end

local longParts = {}   -- [sender .. id] = { n, got, parts }

local Receive

-- a multipart text: collect the parts, then handle the whole text
local function ReceivePart(text, channel, sender)
    local id, i, n, chunk = text:match("^MPT:(%d+):(%d+):(%d+):(.*)$")
    i, n = tonumber(i), tonumber(n)
    if not id or not i or not n or n < 1 or n > 400 or i < 1 or i > n then return end
    local k = sender .. ":" .. id
    local buf = longParts[k]
    if not buf then
        buf = { n = n, got = 0, parts = {} }
        longParts[k] = buf
        -- forget unfinished texts after 2 minutes
        C_Timer.After(120, function() if longParts[k] == buf then longParts[k] = nil end end)
    end
    if not buf.parts[i] then buf.parts[i] = chunk; buf.got = buf.got + 1 end
    if buf.got >= buf.n then
        longParts[k] = nil
        Receive(ns.prefix, table.concat(buf.parts), channel, sender)
    end
end

-- receive counters for the debug report: does the game deliver anything at all,
-- and where do MMT's own messages get dropped?
ns.recvStats = { events = 0, ours = 0, secretText = 0, secretSender = 0, self = 0 }
ns.recentRaw = {}
ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
    local rs = ns.recvStats
    rs.events = rs.events + 1
    if isOurs[prefix] then
        rs.ours = rs.ours + 1
        if ns.IsSecret(text) then rs.secretText = rs.secretText + 1 end
        if ns.IsSecret(sender) then rs.secretSender = rs.secretSender + 1
        elseif ns.IsSelf(sender) then rs.self = rs.self + 1
        else
            local raw = ns.recentRaw
            raw[#raw + 1] = ("%s %s %s"):format(date("%H:%M:%S"), tostring(channel), ns.Repr(sender))
            if #raw > 8 then table.remove(raw, 1) end
        end
    end
    if isOurs[prefix] and type(text) == "string" and not ns.IsSecret(text)
        and text:sub(1, 4) == "MPT:" then
        if ns.db and not ns.IsSelf(sender) then ReceivePart(text, channel, sender) end
        return
    end
    Receive(prefix, text, channel, sender)
end)

Receive = function(prefix, text, channel, sender)
    if not isOurs[prefix] or not ns.db or type(text) ~= "string" or ns.IsSecret(text) then return end
    if ns.IsSelf(sender) then return end
    local fromGroup = channel == "PARTY" or channel == "RAID" or channel == "INSTANCE_CHAT"
    local key = ns.Resolve(sender)
    Note(("%s %s %s %s"):format(tostring(channel), ns.Repr(sender), key and "(team)" or "(NOT in team)", text:sub(1, 30)))
    ns.Debug("RECV %s from %s %s %s", channel or "?", ns.Repr(sender),
        key and ("-> team key " .. ns.Repr(key)) or "-> not in team", text:sub(1, 40))

    -- leader tag: drop what isn't meant for this client, pass the rest on without it
    local scope
    local tag, rest = text:match("^@([LF]):(.*)$")
    if tag then
        scope = SCOPE_NAME[tag]
        local lead = ns.IsFTLLeader ~= nil and ns.IsFTLLeader(ns.PlayerFull())
        if (scope == "LEADER") ~= lead then
            ns.Debug("  ignored: only for %s", scope == "LEADER" and "the FTL leader" or "non-leaders")
            return
        end
        text = rest
    end

    -- connectivity test, answered for everybody
    local pv = text:match("^PING:(%d+)$")
    if pv then Send("PONG:" .. pv, "WHISPER", sender, "ALERT") return end
    local ov = text:match("^PONG:(%d+)$")
    if ov then ns.OnPong(key, sender, tonumber(ov)) return end

    local isSync = text:match("^SYNC") ~= nil   -- SYNC, SYNCHI, SYNCACK (Sync.lua)
    if not key then
        if fromGroup then HintUnknown(sender) end
        if not (isSync and fromGroup) then return end -- settings sync from group members is allowed
    end
    if isSync then ns.OnSyncMessage(key, sender, text, channel) return end

    local s = ParseXP(text)
    if s then
        if key then HandleXP(key, sender, s, channel) end
        return
    end
    if text == "BYE" then
        local st = ns.status[key or sender]
        if st then st.online = false end
        ns.Fire("STATUS_CHANGED")
        return
    end
    -- item compare data etc.; scope: nil | "LEADER" | "FOLLOWERS"; channel: WHISPER, PARTY, ...
    if key then ns.Fire("TEAM_MESSAGE", key, sender, text, scope, channel) end
end

---------------------------------------------------------------------------
-- Ping: whispers every team member under three spellings of the name
-- and reports which one got an answer.
---------------------------------------------------------------------------
local VARIANT_LABEL = { "team key", "First Last (space)", "first name only" }
local pending

local function Variants(key)
    local m = ns.db.team[key]
    local first = (m and m.name) or key:match("^([^-]+)") or key
    local last = m and m.last
    return { key, last and (first .. " " .. last) or false, first }
end

function ns.OnPong(key, sender, variant)
    ns.Debug("PONG from %s variant %s %s", ns.Repr(sender), tostring(variant),
        key and ("-> team key " .. ns.Repr(key)) or "-> not in team")
    if key and pending and pending[key] and variant and pending[key][variant] ~= nil then
        pending[key][variant] = true
    end
    ns.Print("PONG from %s%s", key and ns.ShownName(key) or tostring(sender), key and "" or " (not in this team)")
end

function ns.Ping()
    if not ns.db then return end
    pending = {}
    ns.noFilterUntil = GetTime() + 8
    local n = 0
    if IsInGroup() then Send("PING:0", IsInRaid() and "RAID" or "PARTY", nil, "ALERT") end
    for key in pairs(ns.db.team) do
        if not ns.IsSelf(key) then
            n = n + 1
            pending[key] = {}
            for i, name in ipairs(Variants(key)) do
                if name then
                    pending[key][i] = false
                    Send("PING:" .. i, "WHISPER", name, "ALERT")
                end
            end
        end
    end
    if n == 0 and not IsInGroup() then
        ns.Print("No other team members to ping.")
        return
    end
    ns.Print("Ping sent to %d team member(s)%s, waiting for answers...", n, IsInGroup() and " and your group" or "")
    C_Timer.After(5, function()
        for key, vars in pairs(pending or {}) do
            local ok = {}
            for i = 1, 3 do if vars[i] then ok[#ok + 1] = VARIANT_LABEL[i] end end
            ns.Print("%s: %s", ns.FullDisplay(key), #ok > 0 and ("answered via " .. table.concat(ok, ", ")) or "NO answer")
        end
        ns.Print("No answer = other client offline, no MMT there, or the name was not accepted. Run /mmt debug dump on both clients.")
    end)
end

---------------------------------------------------------------------------
-- Events / heartbeat
---------------------------------------------------------------------------
ns.OnLogin(function()
    if RegisterPrefix then
        local ok = RegisterPrefix(ns.prefix)
        local res = {}
        for _, p in ipairs(ns.bulkPrefixes) do res[#res + 1] = p .. " -> " .. tostring(RegisterPrefix(p)) end
        ns.Debug("RegisterAddonMessagePrefix %s -> %s, %s", ns.prefix, tostring(ok), table.concat(res, ", "))
    end
    if ns.GuildMode() then
        if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
    end
    C_Timer.NewTicker(HEARTBEAT, function() ns.BroadcastXP(true) end)
end)

local lastBroadcast = 0
local function SoonBroadcast()
    if GetTime() - lastBroadcast < 1 then return end
    lastBroadcast = GetTime()
    ns.BroadcastXP(true)
end

-- gold, bags and durability change often: update the window now, tell the team a bit later
local soon = false
local function StatusChanged()
    ns.Fire("STATUS_CHANGED")
    if soon then return end
    soon = true
    C_Timer.After(5, function()
        soon = false
        ns.BroadcastXP(true)
    end)
end
ns.On("PLAYER_MONEY", StatusChanged)
ns.On("BAG_UPDATE_DELAYED", StatusChanged)
ns.On("UPDATE_INVENTORY_DURABILITY", StatusChanged)
ns.On("UPDATE_FACTION", StatusChanged)

ns.On("PLAYER_ENTERING_WORLD", function() ns.BroadcastXP(false) end)
ns.On("PLAYER_XP_UPDATE", SoonBroadcast)
ns.On("UPDATE_EXHAUSTION", SoonBroadcast)
ns.On("PLAYER_LEVEL_UP", function() C_Timer.After(1, function() ns.BroadcastXP(true) end) end)
ns.On("PLAYER_LOGOUT", function() if ns.db then ns.SendToTeam("BYE", true, "ALERT") end end)
-- the restriction ended (or starts): send what waits
ns.On("ADDON_RESTRICTION_STATE_CHANGED", function() C_Timer.After(0.2, Pump) end)
ns.On("ENCOUNTER_END", function() C_Timer.After(0.5, Pump) end)
ns.Listen("TEAM_CHANGED", function() if ns.ready then ns.BroadcastXP(false) end end)
ns.Listen("LAYER_CHANGED", function() if ns.ready then ns.BroadcastXP(true) end end)

---------------------------------------------------------------------------
-- Team loot (for HUF's loot feed, "my MMT team"): each client sends the team
-- what it loots itself (its own loot lines it can read, also in instances,
-- where the others' lines are secret); the others' clients hand it on:
--   MMT.OnTeamLoot(fn)   fn(key, itemString, count) for each team member's loot
---------------------------------------------------------------------------
local lootListeners = {}
function ns.OnTeamLoot(fn) if type(fn) == "function" then lootListeners[#lootListeners + 1] = fn end end
local SELF_LOOT = { "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF" }
local selfPats = {}
local function SelfPattern(key)
    if selfPats[key] == nil then
        local fmt = _G[key]
        selfPats[key] = type(fmt) == "string" and ("^" .. fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
            :gsub("%%%d?%$?s", "(.-)"):gsub("%%%d?%$?d", "(%%d+)") .. "$") or false
    end
    return selfPats[key]
end
ns.On("CHAT_MSG_LOOT", function(text)
    if not ns.db or type(text) ~= "string" or ns.IsSecret(text) or not IsInGroup() then return end
    for _, key in ipairs(SELF_LOOT) do
        local pat = SelfPattern(key)
        local item, count = pat and text:match(pat)
        if item then
            local link = item:match("|H(item:[^|]+)|h")
            if link then ns.SendToTeam(("LOOT:%d:%s"):format(tonumber(count) or 1, link), true, "BULK") end
            return
        end
    end
end)
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" then return end
    local n, link = text:match("^LOOT:(%d+):(item:.+)$")
    if not n then return end
    for _, fn in ipairs(lootListeners) do pcall(fn, key, link, tonumber(n)) end
end)
