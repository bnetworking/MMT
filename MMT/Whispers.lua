-- MMT: Whisper-Relay (formerly the MMT_Whispers module by Quiding, now part of
-- the core). Whispers your alts get show up on the character you play (the
-- receiver), and you answer them through the alt. Idea from EMA's Talk module.
-- Settings: Automations > "Whisper-Relay" (side window), ns.db.whispers.
--
-- The alts' side: a whisper from outside the team goes on to the receiver(s).
-- A whisper FROM a receiver is passed on to whoever last whispered this alt;
-- "@Name text" (or "@First Last: text") picks someone else. Messages, only when
-- a whisper comes in or goes out:
--   MWF:<id>:<part>:<total>:<data>   data = "<kind>:<flags>:<name>:<text>"
--     kind  W whisper to this alt     I this alt whispered <name>
--           B Battle.net whisper      b this alt whispered a Battle.net friend
--           N a note for the receiver (nobody to pass the text on to, ...)
--     flags G = from a Game Master
-- The receiver's side puts them in the chosen chat window; the R key (reply)
-- goes to the alt, which passes the text on, or straight to the sender.
-- Texts and names can be "secret" (chat lockdown): those stay on the alt.
--
-- The old module (MMT_Whispers) still installed and switched on: it is switched
-- off in the AddOns list (from the next login on) and this core part stays idle
-- until then, so nothing is forwarded twice.

local _, ns = ...
local W = {}
ns.Whispers = W

local CHUNK = 200
local RECENT = 5
local SHOWN = 10

W.recentSenders = {}   -- newest first: { name, bn = bnetAccountID }
W.sent = 0             -- whispers forwarded this session
W.shown = {}           -- the last lines shown: { time, alt, kind, name }

local function Cfg() return ns.db and ns.db.whispers end
local function Secret(v) return v ~= nil and ns.IsSecret(v) end

---------------------------------------------------------------------------
-- The old module
---------------------------------------------------------------------------
local OLD = "MMT_Whispers"
local function OldLoaded()
    local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    return f and f(OLD) and true or false
end
W.oldLoaded = false
-- idle while the old module runs (until the next login)
local function Active() return Cfg() ~= nil and not W.oldLoaded end
function W.Active() return Active() end

ns.OnLogin(function()
    W.oldLoaded = OldLoaded()
    local disable = (C_AddOns and C_AddOns.DisableAddOn) or DisableAddOn
    local state = (C_AddOns and C_AddOns.GetAddOnEnableState) or GetAddOnEnableState
    local enabled = W.oldLoaded
    if not enabled and state then
        local ok, s = pcall(state, OLD, UnitName("player"))
        if not ok then ok, s = pcall(state, UnitName("player"), OLD) end
        enabled = ok and (tonumber(s) or 0) > 0
    end
    if enabled and disable then
        pcall(disable, OLD)
        ns.Print("The Whispers module (MMT_Whispers) is part of MMT now as the Whisper-Relay (Automations > Whisper-Relay). "
            .. "The old module was switched off in the AddOns list%s; you can delete its folder.",
            W.oldLoaded and " and runs for the last time until you /reload" or "")
    end
    -- the old module's settings, once per profile
    W.Migrate()
end)

function W.Migrate()
    local c = Cfg()
    if not c or c.migrated then return end
    local old = ns.db.modules and ns.db.modules.Whispers
    if type(old) == "table" then
        for k, v in pairs(old) do
            if c[k] ~= nil and k ~= "migrated" then c[k] = ns.CopyTable(v) end
        end
    end
    if c.to == "FTL" and old and not old.toLeader then c.to = "LEADER" end
    c.migrated = true
end
ns.Listen("PROFILE_CHANGED", function() W.Migrate() end)

---------------------------------------------------------------------------
-- Who gets the whispers
---------------------------------------------------------------------------
function W.LeaderKey()
    if not IsInGroup() then return nil end
    local units = { "player" }
    if IsInRaid() then
        for i = 1, 40 do units[#units + 1] = "raid" .. i end
    else
        for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    for _, u in ipairs(units) do
        if UnitExists(u) and ns.Safe(UnitIsGroupLeader, u) then
            if UnitIsUnit(u, "player") then return ns.PlayerFull() end
            local _, _, key = ns.SplitUnit(u)
            return key and ns.Resolve(key)
        end
    end
end

-- set of team keys (yourself included) the whispers go to
function W.Receivers()
    local to, out = Cfg() and Cfg().to or "LEADER", {}
    if to == "FTL" then
        local key = ns.FTLLeader and ns.FTLLeader()
        if type(key) == "string" then out[ns.IsSelf(key) and ns.PlayerFull() or key] = true end
    elseif to == "LEADER" then
        local key = W.LeaderKey()
        if key then out[key] = true end
    elseif to:sub(1, 5) == "CHAR:" then
        out[to:sub(6)] = true
    elseif to:sub(1, 5) == "ROLE:" then
        local role = to:sub(6)
        for _, key in ipairs(ns.SortedMembers()) do
            for _, r in ipairs(ns.MemberRoleList(key)) do
                if r == role then out[key] = true end
            end
        end
    end
    return out
end

function W.IAmReceiver()
    for key in pairs(W.Receivers()) do
        if ns.IsSelf(key) then return true end
    end
    return false
end

function W.ReceiverNames()
    local t = {}
    for key in pairs(W.Receivers()) do t[#t + 1] = ns.IsSelf(key) and "you" or ns.FirstName(key) end
    table.sort(t)
    if #t > 0 then return table.concat(t, ", ") end
    return Cfg() and Cfg().to == "FTL" and "nobody (no FTL leader set: /mmt leader)" or "nobody (not in a group?)"
end

---------------------------------------------------------------------------
-- Sending on (the alts)
---------------------------------------------------------------------------
function W.SendOn(kind, flags, name, text)
    local data = ("%s:%s:%s:%s"):format(kind, flags or "", ((name or ""):gsub(":", "")), text)
    local id = tostring(math.random(1000, 9999))
    local total = math.max(1, math.ceil(#data / CHUNK))
    local n = 0
    local function Part(i) return ("MWF:%s:%d:%d:%s"):format(id, i, total, data:sub((i - 1) * CHUNK + 1, i * CHUNK)) end
    if Cfg().to == "FTL" and ns.SendToLeader then
        for i = 1, total do
            if ns.SendToLeader(Part(i), "ALERT") ~= true then return 0 end
        end
        if kind ~= "N" then W.sent = W.sent + 1 end
        return 1
    end
    for key in pairs(W.Receivers()) do
        if not ns.IsSelf(key) and ns.IsOnline(key) then
            n = n + 1
            local target = ns.WhisperTarget and ns.WhisperTarget(key) or key
            for i = 1, total do ns.SendAddon(Part(i), "WHISPER", target) end
        end
    end
    if n > 0 and kind ~= "N" then W.sent = W.sent + 1 end
    return n
end

-- whispers that stay on the alt
function W.Skip(text)
    local c = Cfg()
    if c.skipAddon and text:find("^%s*<[^>]+>") then return true end
    local low = text:lower()
    for word in (c.ignore or ""):gmatch("[^,]+") do
        word = word:gsub("^%s+", ""):gsub("%s+$", ""):lower()
        if word ~= "" and low:find(word, 1, true) then return true end
    end
    return false
end

local function Remember(name, bn)
    local list = W.recentSenders
    for i = #list, 1, -1 do
        if list[i].name == name then table.remove(list, i) end
    end
    table.insert(list, 1, { name = name, bn = bn })
    while #list > RECENT do table.remove(list) end
end

local function Recent(name)
    local want = ns.NormKey(name)
    for _, s in ipairs(W.recentSenders) do
        if ns.NormKey(s.name):sub(1, #want) == want then return s end
    end
end

local function Member(name)
    local key = ns.Resolve and ns.Resolve(name)
    if key then return { name = ns.WhisperTarget and ns.WhisperTarget(key) or name } end
end

local function Pick(name) return Recent(name) or Member(name) or { name = name } end

local SendChat = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage

-- the receiver whispered this alt: pass it on
function W.PassOn(text)
    local name, rest = text:match("^@([^:]+):%s*(.+)$")
    if not name then
        local first, last, more = text:match("^@(%S+)%s+(%S+)%s+(.+)$")
        local two = first and (first .. " " .. last)
        if two and (Recent(two) or Member(two)) then name, rest = two, more
        else name, rest = text:match("^@(%S+)%s+(.+)$") end
    end
    local target = name and Pick(name) or W.recentSenders[1]
    local msg = name and rest or text
    if not target then
        W.SendOn("N", "", "", "Nobody has whispered me yet. Start with @Name to choose who gets it.")
        return false
    end
    local ok
    if target.bn and BNSendWhisper then ok = pcall(BNSendWhisper, target.bn, msg)
    else ok = pcall(SendChat, msg, "WHISPER", nil, target.name) end
    if ok then Remember(target.name, target.bn) end
    return ok
end

-- Battle.net friend -> a name that can travel (never the real name)
local function BNName(id)
    local info = id and C_BattleNet and C_BattleNet.GetAccountInfoByID and ns.Safe(C_BattleNet.GetAccountInfoByID, id)
    if type(info) ~= "table" then return "Battle.net friend" end
    local game = info.gameAccountInfo
    local name = game and game.characterName
    if not name or name == "" or Secret(name) then
        name = info.battleTag and not Secret(info.battleTag) and info.battleTag:match("^[^#]+") or "Battle.net friend"
    end
    return name .. " (BN)"
end

ns.On("CHAT_MSG_WHISPER", function(text, sender, _, _, _, flag)
    if not Active() or Secret(text) or Secret(sender) or not text or not sender then return end
    local c = Cfg()
    if ns.Resolve(sender) or ns.IsSelf(sender) then
        if c.relay and W.Receivers()[ns.Resolve(sender)] and not W.IAmReceiver() then W.PassOn(text) end
        return
    end
    if W.Skip(text) then return end
    Remember(sender)
    if not c.forward or W.IAmReceiver() then return end
    W.SendOn("W", (flag == "GM" or flag == "DEV") and "G" or "", sender, text)
end)

ns.On("CHAT_MSG_WHISPER_INFORM", function(text, target)
    if not Active() or Secret(text) or Secret(target) or not text or not target then return end
    local c = Cfg()
    if ns.Resolve(target) or not (c.forward and c.informs) or W.IAmReceiver() then return end
    W.SendOn("I", "", target, text)
end)

ns.On("CHAT_MSG_BN_WHISPER", function(text, ...)
    if not Active() then return end
    local c = Cfg()
    if not (c.forward and c.bn) or Secret(text) or not text then return end
    local id = select(12, ...)
    if Secret(id) or W.Skip(text) then return end
    local name = BNName(id)
    Remember(name, id)
    if W.IAmReceiver() then return end
    W.SendOn("B", "", name, text)
end)

ns.On("CHAT_MSG_BN_WHISPER_INFORM", function(text, ...)
    if not Active() then return end
    local c = Cfg()
    if not (c.forward and c.bn and c.informs) or Secret(text) or not text then return end
    local id = select(12, ...)
    if Secret(id) or W.IAmReceiver() then return end
    W.SendOn("b", "", BNName(id), text)
end)

---------------------------------------------------------------------------
-- The receiver
---------------------------------------------------------------------------
local KINDS = { W = "WHISPER", I = "WHISPER_INFORM", B = "BN_WHISPER", b = "BN_WHISPER_INFORM", N = "WHISPER" }

local function PlayerLink(name, text) return ("|Hplayer:%s|h[%s]|h"):format(name, text) end
local function Pretty(name) return (ns.StripRealm(name):gsub("-", " ")) end
local function Stamp()
    local fmt = CHAT_TIMESTAMP_FORMAT
    if type(fmt) ~= "string" or fmt == "" then fmt = "%H:%M " end
    return BetterDate and BetterDate(fmt, time()) or date(fmt)
end

function W.ChatFrame()
    return _G["ChatFrame" .. (tonumber(Cfg().chatFrame) or 1)] or DEFAULT_CHAT_FRAME
end

function W.SetReply(name)
    if not name or name == "" or ns.IsSecret(name) then return end
    local set = (ChatFrameUtil and ChatFrameUtil.SetLastTellTarget) or ChatEdit_SetLastTellTarget
    if set then pcall(set, name, "WHISPER") end
end

function W.Show(altKey, altName, kind, flags, name, text, noReply)
    local c = Cfg()
    local info = ChatTypeInfo and ChatTypeInfo[KINDS[kind] or "WHISPER"] or { r = 1, g = 0.5, b = 1 }
    local alt = PlayerLink(altName, ns.FirstName(altKey))
    local bn = kind == "B" or kind == "b"
    local other = bn and ("[" .. name .. "]") or PlayerLink(name, Pretty(name))
    local gm = flags and flags:find("G", 1, true) and "<GM> " or ""
    local line
    if kind == "W" or kind == "B" then line = ("%s%s to %s: %s"):format(gm, other, alt, text)
    elseif kind == "I" or kind == "b" then line = ("%s to %s: %s"):format(alt, other, text)
    else line = ("%s: %s"):format(alt, text) end
    ns.Fire("MMT_RELAY", line)
    if c.stamp then line = Stamp() .. line end
    W.ChatFrame():AddMessage(line, info.r, info.g, info.b)
    if kind == "W" or kind == "B" then
        if c.sound and PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081) end
        if not noReply then
            if c.reply == "ALT" then W.SetReply(altName)
            elseif c.reply == "DIRECT" and not bn then W.SetReply(name) end
        end
    end
    table.insert(W.shown, 1, { time = time(), alt = altKey, kind = kind, name = name })
    while #W.shown > SHOWN do table.remove(W.shown) end
end

local buffers = {}   -- [team key] = { id, total, got, parts }
ns.Listen("TEAM_MESSAGE", function(key, sender, text)
    if not Active() then return end
    local id, idx, total, chunk = text:match("^MWF:(%d+):(%d+):(%d+):(.*)$")
    if not id or ns.IsSelf(key) then return end
    idx, total = tonumber(idx), tonumber(total)
    if total < 1 or total > 10 or idx < 1 or idx > total then return end
    local buf = buffers[key]
    if not buf or buf.id ~= id then
        buf = { id = id, total = total, got = 0, parts = {} }
        buffers[key] = buf
    end
    if not buf.parts[idx] then buf.parts[idx] = chunk; buf.got = buf.got + 1 end
    if buf.got < buf.total then return end
    buffers[key] = nil
    local kind, flags, name, msg = table.concat(buf.parts):match("^(%a):(%a*):([^:]*):(.*)$")
    if kind and KINDS[kind] then W.Show(key, sender, kind, flags, name, msg) end
end)

-- two example lines in the chat window
function W.Test()
    local own = ns.PlayerFull()
    W.Show(own, UnitName("player"), "W", "", "Somebody", "This is how a forwarded whisper looks.", true)
    W.Show(own, UnitName("player"), "I", "", "Somebody", "And this is what your alt answered.", true)
end

-- /mmtw (as before): test lines, else the settings
SLASH_MMTWHISPERS1 = "/mmtw"
SLASH_MMTWHISPERS2 = "/mmtwhispers"
SlashCmdList.MMTWHISPERS = function(msg)
    msg = (msg or ""):lower()
    if msg == "test" then W.Test() return end
    ns.Print("Whisper-Relay: /mmtw test shows two example lines. Settings: /mmt > Automations > Whisper-Relay.")
    if ns.OpenWhisperRelay then ns.OpenWhisperRelay() end
end

function ns.WhispersReport(add)
    local c = Cfg() or {}
    add(("-- Whisper-Relay  active=%s oldModule=%s forward=%s to=%s receivers=%s me=%s relay=%s reply=%s bn=%s sent=%d"):format(
        tostring(Active()), tostring(W.oldLoaded), tostring(c.forward), tostring(c.to), W.ReceiverNames(), tostring(W.IAmReceiver()),
        tostring(c.relay), tostring(c.reply), tostring(c.bn), W.sent))
    local senders = {}
    for _, s in ipairs(W.recentSenders) do senders[#senders + 1] = s.name .. (s.bn and "*" or "") end
    add("  recent senders: " .. (#senders > 0 and table.concat(senders, ", ") or "-"))
    for _, s in ipairs(W.shown) do
        add(("  shown %s ago: %s from %s (%s)"):format(ns.Ago(s.time), s.kind, ns.FirstName(s.alt), s.name))
    end
end
