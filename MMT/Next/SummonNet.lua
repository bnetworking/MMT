-- MMT next, Summon Me: the passenger's side of the Wuber network (Warlocks who sell summons).
--
-- Works by itself, no other addon needed. It only ever asks for a ride. It never offers one: no
-- driver message (D, X), no answer to anybody's question (Q) or request (R) exists in this file,
-- and Send refuses every kind that isn't in MAY.
-- While Wuber or Wyft runs on this character it does nothing at all: both would answer the same
-- messages, and Wuber cancels a booking it doesn't know.
--
-- The protocol ("kind~1~field~field...", prefix WUBER) is the one of Wuber 4.2.0 by Anita Lift
-- (github.com/WuberAddon/wuber, GPL-3.0-only); reading the packed list (kind Z) follows its
-- Net/RingList.lua.
--   heard:  D  a driver's offer (channel or whisper)     X  a driver closed
--           Z  the offers one driver knows of            A / N  request accepted / declined
--           P  place in the line                         S  invited, summoning, portal, arrived, paid
--   sent:   Q  who is there? (channel once, then one driver after the other by whisper)
--           R  request    C  cancel    Y  summon accepted
--
-- ns.Summon: On(), Listening(), Blocked(), Offers(), Book(offer), Cancel(), Close(), AcceptSummon(),
-- PayUnit(), ride. Fires SUMMON_OFFERS and SUMMON_RIDE.

local _, ns = ...
local S = {}
ns.Summon = S

local PREFIX = "WUBER"
local LIST = "3.0.0"            -- the list format this file reads (field 7 of a question), no more than that
local WORDS = { "Ride", "Lift", "Road", "Trip", "Fare", "Route", "Wheel", "Lane", "Mile", "Path", "Hop", "Way" }
local MAY = { Q = true, R = true, C = true, Y = true }
local KEEP, KEEP_TOLD = 660, 200        -- seconds an offer counts: told by the driver, by another driver
local ASK_EVERY, ASK_SLOW = 60, 240     -- seconds between two questions: with the list open, in the background
local ECHO, JOIN_WAIT, NAME_REST = 6, 6, 300
local RESEND, NO_ANSWER, SILENCE = 8, 40, 150
local MAX_PRICE = 99999999
local RESTORE = 900                     -- seconds a ride is picked up again after a /reload

local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local function Call(fn, ...) return Plain(ns.Safe(fn, ...)) end
-- account-wide: on, listen ("LEADER" | "ALWAYS" | "OPEN"), invite, summon, known = { [key] = { name, at } }
function S.DB()
    MMTDB.next = MMTDB.next or {}
    local d = MMTDB.next.summon or {}
    MMTDB.next.summon = d
    if d.listen == nil then d.listen = "LEADER" end
    if d.invite == nil then d.invite = true end
    d.known = d.known or {}
    return d
end
function S.On() return MMTDB ~= nil and S.DB().on == true end
-- the addon that is in the way, or nil
function S.Blocked()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    for _, name in ipairs({ "Wuber", "Wyft", "Wride" }) do if Call(loaded, name) then return name end end
end

---------------------------------------------------------------------------
-- Names and texts
---------------------------------------------------------------------------
-- "First Last" in lower letters, however the game wrote it ("First-Last", "First Last-Realm")
local function Key(name)
    name = Plain(name)
    if type(name) ~= "string" or name == "" then return nil end
    name = name:match("^(%S+ %S+)%-.+$") or name
    local base, tail = name:match("^(.-)%-([^%-]+)$")
    if base and base ~= "" and tail:find("%d") then name = base end
    if not name:find(" ", 1, true) then name = name:gsub("^(.+)%-([^%-]+)$", "%1 %2") end
    name = name:lower():gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return name ~= "" and name or nil
end
S.Key = Key
-- a name as it is shown: "First Last"
local function Nice(name) return (name:gsub("^(%S+)%-(%S+)$", "%1 %2")) end
-- texts of others: no codes, no line breaks, not endless
local function Clean(text, max)
    text = tostring(text or ""):gsub("|", ""):gsub("[%c~]+", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    max = max or 40
    while #text > max do text = text:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") end
    return text
end
local function Whole(v, lo, hi)
    local n = type(v) == "string" and v:match("^%d+$") and #v <= 9 and tonumber(v) or nil
    return n and n >= lo and n <= hi and n or nil
end
local function Encode(kind, ...)
    local parts = { kind, "1" }
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        parts[#parts + 1] = v == nil and "" or type(v) == "number" and ("%d"):format(v) or Clean(v, 60)
    end
    return table.concat(parts, "~")
end
local function Decode(text)
    if type(text) ~= "string" or #text > 255 then return nil end
    local f = {}
    for v in (text .. "~"):gmatch("(.-)~") do f[#f + 1] = v end
    if not (f[1] and f[1]:match("^%u+$")) or f[2] ~= "1" then return nil end
    local kind = f[1]
    table.remove(f, 1) table.remove(f, 1)
    return kind, f
end

local places   -- [lower name] = entry of SummonPlaces
function S.PlaceInfo(name)
    if not places then
        places = {}
        for _, p in ipairs(ns.SummonPlaces or {}) do places[p.name:lower()] = places[p.name:lower()] or p end
    end
    return name and places[name:lower()] or nil
end
local function ZoneOf(place, map)
    local p = S.PlaceInfo(place)
    if p then return p.zone or p.name end
    local info = map and C_Map and C_Map.GetMapInfo and ns.Safe(C_Map.GetMapInfo, map)
    return type(info) == "table" and Plain(info.name) or nil
end

---------------------------------------------------------------------------
-- Sending: about one message a second, at most four in a row
---------------------------------------------------------------------------
local queue, tokens, filled, holdTill = {}, 4, 0, 0
local whispered = {}   -- [key] = GetTime(): to hide the game's "No player named ..." for them
S.sent = {}            -- (tests, /mmt debug: how many of each kind)
local OfferGone, Offline   -- below
local function Results()
    local E = Enum and Enum.SendAddonMessageResult or {}
    return { [E.AddonMessageThrottle or 3] = "later", [E.ChannelThrottle or 8] = "later", [E.TargetOffline or 12] = "offline", [E.InvalidChannel or 7] = "channel" }
end
local function Flush()
    local now = GetTime()
    tokens, filled = math.min(4, tokens + (now - filled)), now
    while queue[1] and tokens >= 1 and now >= holdTill do
        local m = table.remove(queue, 1)
        local target = m.target
        if m.channel then target = Call(GetChannelName, m.channel) end
        if (not m.channel or (target and target > 0)) and now - m.at < 30 then
            tokens = tokens - 1
            if not m.channel then whispered[Key(target) or ""] = now end
            local out = { pcall(C_ChatInfo.SendAddonMessage, PREFIX, m.text, m.channel and "CHANNEL" or "WHISPER", target) }
            local res = out[1] and Results()[Plain(out[#out])] or nil
            if res == "later" and (m.tries or 0) < 5 then
                m.tries, holdTill = (m.tries or 0) + 1, now + 3
                table.insert(queue, 1, m)
            elseif res == "offline" then Offline(Key(target))
            else S.sent[m.kind] = (S.sent[m.kind] or 0) + 1 end
        end
    end
end
-- ride messages go before questions
local function Send(kind, to, ...)
    if not MAY[kind] or S.Blocked() then return false end
    local m = { kind = kind, text = Encode(kind, ...), at = GetTime() }
    if #m.text > 255 then return false end
    if type(to) == "table" then m.channel = to.channel else m.target = to end
    table.insert(queue, kind ~= "Q" and 1 or #queue + 1, m)
    Flush()
    return true
end

---------------------------------------------------------------------------
-- The offers
---------------------------------------------------------------------------
local offers = {}   -- [key] = { key, name, addr, place, zone, map, x, y, price, state, queue, seats, team, service, at, told }
local closed = {}   -- [key] = GetTime(): said so themselves
local Changed = ns.Coalesce(function() ns.Fire("SUMMON_OFFERS") end, 0.3)
local function Faction() local f = Call(UnitFactionGroup, "player") return f == "Horde" and "H" or f == "Alliance" and "A" or nil end
function OfferGone(key)
    if offers[key] then offers[key] = nil Changed() end
end
function Offline(key)
    if not key then return end
    OfferGone(key)
    S.DB().known[key] = nil
    if S.ride and S.ride.key == key and S.RideLost then S.RideLost("offline") end
end
-- the realm types share no channel, but a whisper may come from anywhere: another type than mine is no offer
local myType
local STATES = { open = true, busy = true, paused = true }
local function HeardOffer(name, key, f, whisper)
    local price, state = Whole(f[5], 0, MAX_PRICE), f[7]
    if not (price and STATES[state]) or f[10] ~= Faction() then return end
    local kind = f[29] ~= "" and f[29] or nil
    if kind and myType and kind ~= myType then return end
    local map, place = Whole(f[2], 1, 999999), Clean(f[1], 32)
    if place == "" then place = ZoneOf(nil, map) or "Unknown" end
    local service = Clean(f[6], 32)
    offers[key] = { key = key, name = Nice(name), addr = name, place = place, zone = ZoneOf(place, map), map = map,
        x = Whole(f[3], 0, 1000), y = Whole(f[4], 0, 1000), price = price, state = state, team = Whole(f[8], 1, 3), seats = Whole(f[9], 0, 40),
        queue = (Whole(f[13], 0, 40) or 0) + (Whole(f[28], 0, 2) or 0), service = service ~= "" and Key(service) ~= key and service or nil,
        at = GetTime(), whisper = whisper }
    closed[key] = nil
    S.DB().known[key] = { name = name, at = time() }
    Changed()
end

-- the packed list: numbers in base 62, a place by its number in SummonPlaces ("#05") or as text
local function From62(s)
    if s == "" or s:find("[^0-9A-Za-z]") then return nil end
    local n = 0
    for i = 1, #s do
        local b = s:byte(i)
        n = n * 62 + (b <= 57 and b - 48 or b <= 90 and b - 55 or b - 61)
    end
    return n
end
local LETTER = { "open", "busy", "paused", "gone" }
-- { { name, place, state, price, age }, ... } of a Z
function S.ReadList(f)
    if f[2] ~= "f" and f[2] ~= "c" and f[2] ~= "s" then return {} end
    local where, rows, prev = {}, {}, nil
    for seg in ((f[3] or "") .. ";"):gmatch("([^;]*);") do
        local code = seg:match("^#(%w%w)$")
        local p = code and (ns.SummonPlaces or {})[From62(code) or 0]
        where[#where + 1] = code and (p and p.name or false) or Clean(seg, 32)
    end
    for i = 5, math.min(#f, 16) do
        local text = f[i]
        local head, index, age = From62(text:sub(1, 1)), From62(text:sub(2, 2)), From62(text:sub(3, 4))
        if not (head and index and age) or #text < 5 or #text > 60 or head > 55 then break end   -- (the next prices build on it)
        local digits, state = math.floor(head / 8), LETTER[math.floor(head % 8 / 2) + 1]
        local price = prev
        if digits > 0 then price = From62(text:sub(5, 4 + digits)) end
        local name = Clean(text:sub(5 + digits), 48)
        if state == "gone" then price = 0 else prev = price end
        if name:find("^[%a\128-\255][%a\128-\255'%-]* [%a\128-\255][%a\128-\255'%-]*$") and price and price <= MAX_PRICE and where[index] then
            rows[#rows + 1] = { name = name, place = where[index], state = state, price = price, age = age }
        end
    end
    return rows
end
local function HeardList(f)
    local now = GetTime()
    for _, r in ipairs(S.ReadList(f)) do
        local key = Key(r.name)
        local old = key and offers[key]
        local at = now - r.age
        if not key or key == Key(Call(ns.PlayerFull)) or (old and not old.told and old.at >= at) or (closed[key] and closed[key] >= at) then -- (newer word of their own)
        elseif r.state == "gone" then OfferGone(key)
        else
            offers[key] = { key = key, name = r.name, addr = r.name, place = r.place, zone = ZoneOf(r.place), price = r.price, state = r.state,
                queue = 0, at = at, heard = now, told = true }
        end
    end
    Changed()
end
-- the offers that count now
function S.Offers()
    local out, now = {}, GetTime()
    for key, o in pairs(offers) do
        if now - (o.told and o.heard or o.at) > (o.told and KEEP_TOLD or KEEP) then offers[key] = nil
        else out[#out + 1] = o end
    end
    return out
end

---------------------------------------------------------------------------
-- The channel: WuberRideH / WuberRideA, the next name when one doesn't work
---------------------------------------------------------------------------
local place, askedAt, joinedAt, questionAt, echoAt = 1, nil, nil, nil, nil
local restTill, known = {}, {}   -- [place] = passed over until
local lastAsk, turn = 0, {}      -- [driver key] = GetTime() of the last question to them
local loginAt = 0
local function ChannelAt(i)
    local f = Faction()
    return f and "Wuber" .. WORDS[i] .. f or nil
end
local function PlaceOfName(name)
    name = Plain(name)
    if type(name) ~= "string" then return nil end
    name = name:lower():gsub("^%d+%.%s*", "")
    for i = 1, #WORDS do
        local n = ChannelAt(i)
        if n and n:lower() == name then return i end
    end
end
S.IsOurChannel = function(name) return PlaceOfName(name) ~= nil end
local function InChannel(name) local id = Call(GetChannelName, name) return type(id) == "number" and id > 0 end
local function Hide(name)
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local frame = _G["ChatFrame" .. i]
        if frame then
            local remove = ChatFrame_RemoveChannel or (ChatFrameUtil and ChatFrameUtil.RemoveChannel)
            if remove then pcall(remove, frame, name) elseif frame.RemoveChannel then pcall(frame.RemoveChannel, frame, name) end
        end
    end
end
-- how many channels are joined, and whether the game's own came already (they take /1 and /2)
local function Channels()
    local list = { pcall(GetChannelList) }
    local n, game = 0, false
    for i = 2, #list, 3 do
        n = n + 1
        local name = Plain(list[i + 1])
        if type(name) == "string" and not PlaceOfName(name) then game = true end
    end
    return n, game
end
local function Leave(all)
    for i = 1, #WORDS do
        local name = ChannelAt(i)
        if name and (all or i ~= place) and InChannel(name) then pcall(LeaveChannelByName, name) end
    end
    if all then askedAt, joinedAt, questionAt, echoAt = nil, nil, nil, nil end
end
local function Away() return Call(IsInInstance) and true or false end

-- whether this client wants the offers now
S.open = false   -- the tab is open (SummonMe.lua)
local openTill = 0
function S.SetOpen(on)
    if S.open and not on then openTill = GetTime() + 60 end
    S.open = on
    if on then S.Tick() end
end
function S.Listening()
    if not (ns.ready and S.On()) or S.Blocked() then return false end
    if S.open or GetTime() < openTill or S.ride and not S.ride.over then return true end
    local how = S.DB().listen
    if how == "ALWAYS" then return true end
    return how == "LEADER" and (not Call(IsInGroup) or Call(UnitIsGroupLeader, "player")) and true or false
end
-- "off" | "blocked" | "wait" | "join" | "on"
function S.Status()
    if not S.On() then return "off" end
    if S.Blocked() then return "blocked" end
    if not S.Listening() or Away() then return "wait" end
    return echoAt and "on" or "join"
end

-- the question everybody new asks: two drivers answer, each with the offers it knows
local function Question(list, id)
    if list then return "1", "", "", "", "l", "", LIST end
    return "", "", "", "", "", "", LIST, id
end
local function AskChannel()
    local id = {}
    for i = 1, 4 do local k = math.random(1, 36) id[i] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(k, k) end
    questionAt, lastAsk = GetTime(), GetTime()
    Send("Q", { channel = ChannelAt(place) }, Question(false, table.concat(id)))
end
-- one open driver after the other, the one asked longest ago first; nobody listed: drivers known from before
local function AskDriver()
    local now, best = GetTime(), nil
    for _, o in ipairs(S.Offers()) do
        if o.state ~= "paused" and now - (turn[o.key] or -1e9) > 90 and (not best or (turn[o.key] or 0) < (turn[best.key] or 0)) then best = o end
    end
    if best then turn[best.key], lastAsk = now, now Send("Q", best.addr, Question(true)) return true end
    return false
end
local function AskKnown()
    local list = {}
    for key, k in pairs(S.DB().known) do
        if time() - (k.at or 0) > 14 * 86400 then S.DB().known[key] = nil
        elseif GetTime() - (turn[key] or -1e9) > 300 then list[#list + 1] = { key = key, name = k.name, at = k.at } end
    end
    table.sort(list, function(a, b) return a.at > b.at end)
    for i = 41, #list do S.DB().known[list[i].key] = nil end
    for i = 1, math.min(3, #list) do turn[list[i].key] = GetTime() Send("Q", list[i].name, Question(true)) end
    lastAsk = GetTime()
end
function S.Refresh() if GetTime() - lastAsk >= 10 and not AskDriver() then if echoAt then AskChannel() else AskKnown() end end end

local function NextName()
    restTill[place] = GetTime() + NAME_REST
    local old = ChannelAt(place)
    for step = 1, #WORDS do
        local i = (place + step - 1) % #WORDS + 1
        if (restTill[i] or 0) < GetTime() then place = i break end
    end
    askedAt, joinedAt, questionAt, echoAt = nil, nil, nil, nil
    if old and InChannel(old) then pcall(LeaveChannelByName, old) end
end
local listeningWas
function S.Tick()
    if not ns.ready or not MMTDB then return end
    local now, want = GetTime(), S.Listening()
    if want ~= listeningWas then listeningWas = want Changed() end
    if S.TickRide then S.TickRide(now) end
    if not want then
        if joinedAt or askedAt then if not InCombatLockdown() and not S.Blocked() then Leave(true) end end
        return
    end
    if Away() or InCombatLockdown() or not Faction() then return end
    local name = ChannelAt(place)
    if not InChannel(name) then
        joinedAt, echoAt, questionAt = nil, nil, nil
        if (restTill[place] or 0) > now then   -- every name failed a moment ago
            if #S.Offers() == 0 and now - lastAsk > ASK_EVERY then AskKnown() end
            for i = 1, #WORDS do if (restTill[i] or 0) < now then place = i break end end
            return
        end
        if askedAt and now - askedAt > JOIN_WAIT then return NextName() end
        local n, game = Channels()
        if n >= 18 or (not game and now - loginAt < 30) then return end   -- (/1 and /2 are General's and Trade's)
        if not askedAt then
            askedAt = now
            pcall(JoinTemporaryChannel or JoinChannelByName, name)
            Hide(name)
        end
        return
    end
    askedAt = nil
    if not joinedAt then joinedAt = now Hide(name) Leave(false) end
    -- joined: one question; its echo proves that the name works
    if not echoAt and now - joinedAt >= 1 then
        if not questionAt then return AskChannel() end
        if now - questionAt > ECHO then return NextName() end
    end
    if echoAt and now - lastAsk >= (S.open and ASK_EVERY or ASK_SLOW) then
        if not AskDriver() then AskChannel() end
    elseif #S.Offers() == 0 and now - lastAsk > 15 and not S.askedKnown then S.askedKnown = true AskKnown() end
end

---------------------------------------------------------------------------
-- The ride
-- state: asking, waiting (in line), invited, group, summoning, summon (the game's box is up),
-- coming (accepted), arrived, paid; over = why it ended: done, declined, cancelled, silent, offline, left
---------------------------------------------------------------------------
local REASONS = { busy = "busy", full = "full", closed = "closed", blocked = "declined", price = "price", hold = "hold", group = "group", invite = "invite" }
local function Save()
    local r = S.ride
    S.DB().ride = r and not r.over and { r = r, me = Key(Call(ns.PlayerFull)), at = time() } or nil
end
local function RideChanged() Save() ns.Fire("SUMMON_RIDE", S.ride) end
local function Set(state, more)
    local r = S.ride
    if not r or r.over then return end
    if r.state ~= state then r.state, r.changed = state, GetTime() end
    for k, v in pairs(more or {}) do r[k] = v end
    RideChanged()
end
local function End(why, reason)
    local r = S.ride
    if not r or r.over then return end
    r.over, r.reason, r.changed = why, reason, GetTime()
    RideChanged()
end
local function Mine(key, id) local r = S.ride return r and not r.over and r.key == key and r.id == id and r or nil end
local function UnitOf(key)
    if not Call(IsInGroup) then return nil end
    local raid = Call(IsInRaid)
    for i = 1, raid and 40 or 4 do
        local unit = (raid and "raid" or "party") .. i
        if Call(UnitExists, unit) then
            local first, last = ns.Safe(UnitName, unit)
            first, last = Plain(first), Plain(last)
            local k = Key(first)
            if k and (k == key or last and last ~= "" and Key(first .. " " .. last) == key) then return unit end
        end
    end
end
S.UnitOf = UnitOf
local function SummonLeft() return Call(C_SummonInfo and C_SummonInfo.GetSummonConfirmTimeLeft or GetSummonConfirmTimeLeft) or 0 end
local BEFORE_SUMMON = { asking = true, waiting = true, invited = true, group = true }

function S.Ask(r)
    Send("R", r.addr, r.id, r.place, r.price, 0, 0, "")
end
-- books an offer; returns false and why it can't
function S.Book(o)
    local blocked = S.Blocked()
    if blocked then return false, blocked .. " is running on this character. Switch it off first." end
    if S.ride and not S.ride.over then return false, "You have a ride already." end
    if Call(IsInGroup) then return false, "Leave your group first: the driver has to invite you." end
    if Call(GetMoney) and Call(GetMoney) < o.price then return false, "You don't have enough gold for this ride." end
    if o.state == "paused" then return false, "This driver takes nobody right now." end
    local id = {}
    for i = 1, 6 do local k = math.random(1, 52) id[i] = ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"):sub(k, k) end
    local now = GetTime()
    S.ride = { id = table.concat(id), key = o.key, name = o.name, addr = o.addr, place = o.place, zone = o.zone, price = o.price,
        state = "asking", at = now, changed = now, heard = now }
    S.Ask(S.ride)
    RideChanged()
    return true
end
function S.Leave()
    local r = S.ride
    if r and UnitOf(r.key) then pcall(C_PartyInfo and C_PartyInfo.LeaveParty or LeaveParty) end
end
function S.Cancel()
    local r = S.ride
    if not r or r.over then return end
    Send("C", r.addr, r.id)
    if BEFORE_SUMMON[r.state] or r.state == "summoning" then S.Leave() end
    End("cancelled")
end
-- the player is done with it (paid, or arrived and settled in another way)
function S.Finish() if S.ride and not S.ride.over then End("done") end end
function S.Close() if S.ride and S.ride.over then S.ride = nil RideChanged() end end
function S.RideLost(why)
    local r = S.ride
    if r and (r.state == "asking" or r.state == "waiting") then End(why) end
end

-- the player's click (or the option): the game's summon box
function S.AcceptSummon()
    if SummonLeft() <= 0 then return false, "There is no summon right now." end
    if InCombatLockdown() then return false, "Leave combat first." end
    pcall(C_SummonInfo and C_SummonInfo.ConfirmSummon or ConfirmSummon)
    return true
end
local function SummonTaken()
    local r = S.ride
    if r and not r.over and (r.state == "summon" or r.state == "summoning" or r.state == "group") then
        Send("Y", r.addr, r.id)
        Set("coming")
    end
end
-- who takes the fare: the unit of the driver, or of the one they named; is it near enough for a trade?
function S.PayUnit()
    local r = S.ride
    if not r then return nil end
    local unit = r.payee and UnitOf(r.payee) or UnitOf(r.key)
    if not unit then return nil end
    return unit, Call(CheckInteractDistance, unit, 2) ~= false
end
function S.OpenTrade()
    local unit, near = S.PayUnit()
    if not unit then return false, "The driver isn't in your group." end
    if not near then return false, "Too far away to trade." end
    pcall(InitiateTrade, unit)
    return true
end
-- gold that left with a finished trade with them
local trade
local function CheckPaid()
    local r = S.ride
    if not (trade and trade.done and r and not r.over) then return end
    local spent = trade.money - (Call(GetMoney) or trade.money)
    if spent <= 0 then return end
    trade = nil
    r.given = (r.given or 0) + spent
    if r.given >= r.price then
        if BEFORE_SUMMON[r.state] or r.state == "summoning" or r.state == "summon" then Set(r.state, { paid = true }) else Set("paid", { paid = true }) end
    else RideChanged() end
end

local RIDE = {}
function RIDE.A(key, f)
    local r = Mine(key, f[1])
    if not r then return end
    local price = Whole(f[2], 0, MAX_PRICE) or r.price
    if price > r.price then   -- never more than what was agreed
        Send("C", r.addr, r.id)
        return End("declined", "price")
    end
    Set(r.state == "asking" and "waiting" or r.state, { price = price, eta = Whole(f[3], 0, 3600), heard = GetTime() })
end
function RIDE.N(key, f)
    local r = Mine(key, f[1])
    if not r or not BEFORE_SUMMON[r.state] then return end
    if (f[2] == "closed" or f[2] == "paused") and f[3] ~= "closed" and (r.state == "invited" or r.state == "group") then return end   -- (they keep whom they invited)
    if f[2] == "closed" then closed[key] = GetTime() OfferGone(key) end
    End("declined", REASONS[f[2]] or "declined")
end
function RIDE.P(key, f)
    local r, n = Mine(key, f[1]), Whole(f[2], 1, 40)
    if not (r and n) then return end
    local eta = Whole(f[3], 0, 3600)
    Set(r.state == "asking" and "waiting" or r.state, { line = math.max(n, math.min(40, math.floor((eta or 0) / 60) + 1)), eta = eta, heard = GetTime() })
end
local STAGE = { invited = "invited", summoning = "summoning", portal = "summoning", waiting = "summoning" }
function RIDE.S(key, f)
    local r = Mine(key, f[1])
    if not r then return end
    r.heard = GetTime()
    if f[3] and f[3] ~= "" then r.payee = Key(Clean(f[3], 48)) end
    r.crew = {}
    for i = 3, math.min(#f, 9) do local k = Key(Clean(f[i], 48)) if k then r.crew[k] = true end end
    local stage = f[2]
    if stage == "failed" then
        if r.state == "summoning" then Set(UnitOf(key) and "group" or "waiting", { failed = true }) end
    elseif stage == "arrived" then
        if r.state == "coming" or r.state == "summon" then Set("arrived") end
    elseif stage == "paid" or stage == "done" then
        r.paid = r.paid or stage == "paid"
        if r.state == "arrived" or r.state == "coming" then Set("paid") else RideChanged() end
    elseif STAGE[stage] and (BEFORE_SUMMON[r.state] or r.state == "summoning") then
        if stage == "invited" then Set((r.state == "group" or r.state == "summoning") and r.state or "invited")
        else Set(SummonLeft() > 0 and "summon" or "summoning", { failed = false }) end
    end
end

function S.TickRide(now)
    local r = S.ride
    if not r or r.over then return end
    if r.state == "asking" then
        if not r.again and now - r.at >= RESEND then r.again = true S.Ask(r) end
        if now - r.at >= NO_ANSWER then Send("C", r.addr, r.id, "t") return End("silent") end
    end
    if Away() or InCombatLockdown() then r.heard = math.max(r.heard, now - SILENCE + 30) end
    if (r.state == "waiting" or r.state == "invited") and now - r.heard >= SILENCE then Send("C", r.addr, r.id, "t") return End("silent") end
    local unit = UnitOf(r.key)
    if unit and (r.state == "waiting" or r.state == "invited" or r.state == "asking") then Set("group") end
    if unit then r.wasIn = true
    elseif r.wasIn and not Call(IsInGroup) then
        if r.state == "paid" then return End("done") end
        if BEFORE_SUMMON[r.state] or r.state == "summoning" then return End("left") end
    end
    if r.state == "summon" and SummonLeft() <= 0 then Set("summoning") end
    if r.state == "coming" and now - r.changed > 25 and not r.moved then Set("summoning") end   -- (it didn't go through)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
ns.On("CHAT_MSG_ADDON", function(prefix, text, chan, sender, _, _, _, chanName)
    prefix, text, sender, chan, chanName = Plain(prefix), Plain(text), Plain(sender), Plain(chan), Plain(chanName)
    if prefix ~= PREFIX or not sender or not S.Listening() then return end
    local kind, f = Decode(text)
    local key = Key(sender)
    if not (kind and key) then return end
    if chan == "CHANNEL" then
        local at = PlaceOfName(chanName)
        if at and at == place then if not echoAt then echoAt = GetTime() Changed() end end   -- (anybody's word, or our own question back)
    elseif chan ~= "WHISPER" then return end
    if key == Key(Call(ns.PlayerFull)) then return end
    if kind == "D" then HeardOffer(sender, key, f, chan == "WHISPER")
    elseif kind == "X" then closed[key] = GetTime() OfferGone(key)
    elseif chan == "WHISPER" then
        if kind == "Z" then HeardList(f) elseif RIDE[kind] then RIDE[kind](key, f) end
    end
    if S.ride and S.ride.key == key then S.ride.heard = GetTime() end
end)
-- the driver (or one of the crew they named) invites
ns.On("PARTY_INVITE_REQUEST", function(name)
    local r, key = S.ride, Key(name)
    if not (r and not r.over and key and (key == r.key or r.crew and r.crew[key])) then return end
    if r.state == "asking" or r.state == "waiting" then Set("invited") end
    if S.DB().invite then pcall(AcceptGroup) end
end)
ns.On("GROUP_ROSTER_UPDATE", function() S.TickRide(GetTime()) end)
ns.On("CONFIRM_SUMMON", function()
    local r = S.ride
    if not r or r.over or not (r.state == "group" or r.state == "summoning" or r.state == "summon") then return end
    Set("summon")
    if S.DB().summon then C_Timer.After(0.3, S.AcceptSummon) end
end)
local function Moved()
    local r = S.ride
    if r and not r.over and r.state == "coming" then r.moved = true Set("arrived") if r.paid or r.price == 0 then Set("paid") end end
end
ns.On("PLAYER_ENTERING_WORLD", function() loginAt = loginAt == 0 and GetTime() or loginAt C_Timer.After(1, Moved) end)
ns.On("ZONE_CHANGED_NEW_AREA", function() C_Timer.After(1, Moved) end)
ns.On("ZONE_CHANGED", function() C_Timer.After(1, Moved) end)
ns.On("TRADE_SHOW", function()
    local r = S.ride
    if not r or r.over then return end
    local first, last = ns.Safe(UnitName, "NPC")
    local key = Plain(first) and Key(Plain(last) and last ~= "" and first .. " " .. last or first)
    trade = key and (key == r.key or key == r.payee or r.crew and r.crew[key]) and { money = Call(GetMoney) or 0 } or nil
end)
ns.On("UI_INFO_MESSAGE", function(_, msg)
    if trade and Plain(msg) and msg == ERR_TRADE_COMPLETE then trade.done = true CheckPaid() C_Timer.After(1, CheckPaid) end
end)
ns.On("PLAYER_MONEY", function() if trade and trade.done then CheckPaid() end end)
ns.On("TRADE_CLOSED", function() local t = trade C_Timer.After(5, function() if trade == t then trade = nil end end) end)

ns.OnLogin(function()
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    loginAt = loginAt == 0 and GetTime() or loginAt
    if C_SummonInfo and C_SummonInfo.ConfirmSummon and hooksecurefunc then pcall(hooksecurefunc, C_SummonInfo, "ConfirmSummon", SummonTaken) end
    -- a ride from before a /reload goes on
    local d = S.DB()
    local saved = d.ride
    d.ride = nil
    if type(saved) == "table" and type(saved.r) == "table" and saved.me == Key(Call(ns.PlayerFull)) and time() - (saved.at or 0) < RESTORE and not S.Blocked() then
        local r, now = saved.r, GetTime()
        r.at, r.changed, r.heard, r.again = now, now, now, true
        S.ride = r
        RideChanged()
    end
end)
C_Timer.NewTicker(1, function() Flush() S.Tick() end)

-- the game's own lines about this: joining the hidden channel, a driver who went offline
local function Filter(add)
    add("CHAT_MSG_CHANNEL_NOTICE", function(_, _, _, _, _, chanString, _, _, _, _, chanBase)
        return (PlaceOfName(chanBase) or PlaceOfName(chanString)) and true or false
    end)
    add("CHAT_MSG_SYSTEM", function(_, _, text)
        text = Plain(text)
        local pattern = Plain(ERR_CHAT_PLAYER_NOT_FOUND_S)
        if type(text) ~= "string" or type(pattern) ~= "string" then return false end
        local name = text:match("^" .. pattern:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.-)") .. "$")
        local key = Key(name)
        return key ~= nil and whispered[key] ~= nil and GetTime() - whispered[key] < 10
    end)
end
local add = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
if add then Filter(add) end
ns.On("CHAT_MSG_SYSTEM", function(text)
    local pattern = Plain(ERR_CHAT_PLAYER_NOT_FOUND_S)
    text = Plain(text)
    if type(text) ~= "string" or type(pattern) ~= "string" then return end
    local key = Key(text:match("^" .. pattern:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.-)") .. "$"))
    if key and whispered[key] and GetTime() - whispered[key] < 10 then Offline(key) end
end)
