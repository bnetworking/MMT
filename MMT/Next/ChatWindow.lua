-- MMT next: the MMT chat window - chat channels, MMT's own messages and short lines on what the
-- ledger recorded, sorted by what they are. Off by default; the game's chat stays as it is. Its
-- settings are the section "Chat" (MMTDB.next.chat, account-wide).
--   Self:  this character
--   Team:  the same of the whole team (chat channels: only party by default)
--
-- Lines from the ledger: gains are collected, then told in one line. Items for WAIT seconds. XP,
-- reputation and gold for SETTLE seconds; when the first one comes in a fight, that time starts when
-- the fight is over. For gold it starts again each time something is looted.
--   XP: 1,250 from 3 kills          Rep: +75 Argent Dawn from 3 kills      Gold: 1g 5s from 4 corpses
--   Quest: The Scent of Lar'korwi completed: 5,450 XP, 65s, [Item]         Skill: Mining 248 (+1)
-- An amount of money travels and is kept as {m:<copper>}; shown in the "Show money as" setting.
--
-- The team: a client whose window is shown asks the others for their lines:
--   CWQ                    asked every 60 s; answered for 150 s
--   CWL:<lines>            "<kind>\t<text>", one per line, collected for a second (ns.SendLong)
--
-- The chat log (MMTChatLog, own saved variable): every line shown, and the game's own lines for the
-- same things (R), to compare both. Written to the disk by the game at logout or /reload:
--   MMTChatLog.days[day] = { "<time>\t<S, T, ST: the tabs it was shown in | R>\t<kind>\t<who>\t<text>", ... }
-- who: a team member's key, empty = this character's line. The lines after a START line (who = the
-- character) are that character's; the last ones are shown again in its next session (History).

local _, ns = ...
local Next, Ledger, Data, UI = ns.Next, ns.Ledger, ns.Data, ns.UI
local Kit = Next.Kit
local A = UI.ACCENT
local Chat = {}
Next.Chat = Chat

local WAIT, KEEP = 4, 1000              -- seconds collected; lines kept per tab
local SETTLE = 3                        -- seconds collected (XP, reputation, gold), a fight not counted
local RESTORE_MAX = 500                 -- lines of earlier sessions per tab, at most
local LOG_DAYS, LOG_LINES = 14, 20000   -- the log's limits
local TABS = { { "self", "Self" }, { "team", "Team" } }

-- what can be shown: chat (events = CHAT_MSG_...) and MMT's lines
local CHANNELS = {
    { value = "SAY", text = "Say" }, { value = "EMOTE", text = "Emote", events = { "EMOTE", "TEXT_EMOTE" } }, { value = "YELL", text = "Yell" },
    { value = "GUILD", text = "Guild" }, { value = "OFFICER", text = "Officer" },
    { value = "WHISPER", text = "Whisper", events = { "WHISPER", "WHISPER_INFORM" } },
    { value = "BN_WHISPER", text = "Blizzard Whisper", events = { "BN_WHISPER", "BN_WHISPER_INFORM" } },
    { value = "PARTY", text = "Party" }, { value = "PARTY_LEADER", text = "Party Leader" },
    { value = "RAID", text = "Raid" }, { value = "RAID_LEADER", text = "Raid Leader" }, { value = "RAID_WARNING", text = "Raid Warning" },
    { value = "CHANNEL", text = "General, Trade, ..." },
    { value = "SYSTEM", text = "Other system messages" },
}
local KINDS = {
    { value = "QUEST", text = "Quests" }, { value = "XP", text = "Experience" }, { value = "REP", text = "Reputation" },
    { value = "GOLD", text = "Gold looted" }, { value = "CURRENCY", text = "Currencies" }, { value = "SKILL", text = "Skill-ups" },
    { value = "ITEMS", text = "Items looted" }, { value = "MMT", text = "MMT messages" },
}
local OFF = { CHANNEL = true, SYSTEM = true }                           -- off by default in both tabs
local TEAM_CHAT = { PARTY = true, PARTY_LEADER = true }                 -- the Team tab's channels
local COLOR = { QUEST = "SYSTEM", XP = "COMBAT_XP_GAIN", REP = "COMBAT_FACTION_CHANGE", GOLD = "MONEY", CURRENCY = "CURRENCY",
    SKILL = "SKILL", ITEMS = "LOOT" }

local DEFAULTS = { on = false, tab = "self", locked = false, font = "Friz Quadrata", size = 12, align = "LEFT", stamp = true, alpha = 0.6,
    w = 430, h = 200, log = true, raw = true, restore = 150, short = true, shortHUF = true }
-- short names of the channels, HUF's defaults (%d: the number of General, Trade, ...); own ones: MMTDB.next.chat.names
local SHORT = {
    { "CHANNEL", "General, Trade, ... (%d: number)", "%d" }, { "SAY", "Say", "S" }, { "YELL", "Yell", "Y" }, { "WHISPER", "Whisper", "W" },
    { "GUILD", "Guild", "G" }, { "OFFICER", "Officer", "GO" }, { "PARTY", "Party", "P" }, { "PARTY_LEADER", "Party Leader", "PL" },
    { "RAID", "Raid", "R" }, { "RAID_LEADER", "Raid Leader", "RL" }, { "RAID_WARNING", "Raid Warning", "RW" },
}
local function DB()
    MMTDB.next = MMTDB.next or {}
    local d = MMTDB.next.chat
    if not d then d = {} MMTDB.next.chat = d end
    if not d.v then
        d.v = 1
        for k, v in pairs(DEFAULTS) do if d[k] == nil then d[k] = v end end
        d.self, d.team = {}, {}
        for _, c in ipairs(CHANNELS) do
            d.self[c.value] = not OFF[c.value]
            d.team[c.value] = TEAM_CHAT[c.value] or false
        end
        for _, c in ipairs(KINDS) do d.self[c.value], d.team[c.value] = not OFF[c.value], not OFF[c.value] end
    end
    if d.v == 1 then   -- items were off at first (Core 1.4.113)
        d.v = 2
        d.self.ITEMS, d.team.ITEMS = true, true
    end
    if d.v == 2 then d.v = 3 d.restore = d.restore or DEFAULTS.restore end
    if d.v == 3 then d.v = 4 d.short, d.shortHUF = true, true end
    if not d.names then
        d.names = {}
        for _, s in ipairs(SHORT) do d.names[s[1]] = s[3] end
    end
    return d
end
local function Wants(tab, kind) return DB()[tab][kind] == true end

---------------------------------------------------------------------------
-- Lines: kept for both tabs, drawn again when a filter changes
---------------------------------------------------------------------------
local f                     -- the window
local lines = {}            -- { kind, text, t, who (team key: a team member's), tabs }, oldest first
local started = false       -- the events are listened to (from the first time it is shown)

local function Money(text)
    return (text:gsub("{m:(%d+)}", function(c) return Data.Money(tonumber(c)) end))
end
-- without colours, links and icons; amounts as text
local function Bare(text)
    text = text:gsub("{m:(%d+)}", function(c)
        c = tonumber(c)
        local g, sv, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
        local parts = {}
        if g > 0 then parts[1] = g .. "g" end
        if sv > 0 then parts[#parts + 1] = sv .. "s" end
        if cp > 0 or #parts == 0 then parts[#parts + 1] = cp .. "c" end
        return table.concat(parts, " ")
    end)
    -- (a Battle.net name is a placeholder that means nothing later)
    return (text:gsub("|K.-|k", "Battle.net friend"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", "")
        :gsub("[\t\n\r]", " "))
end

-- with its colours and links, to show it again (a Battle.net name is a placeholder that means nothing later)
local function Saved(text)
    return (text:gsub("|K.-|k", "Battle.net friend"):gsub("[\t\n\r]", " "))
end

local history               -- lines of earlier sessions of this character, oldest first (nil: not read yet)
local Log
local function LoadHistory()
    history = {}
    local days, order = type(MMTChatLog) == "table" and MMTChatLog.days, {}
    if type(days) ~= "table" then return end
    for day in pairs(days) do order[#order + 1] = day end
    table.sort(order)
    local me = ns.PlayerFull()
    local shown, mine, list = ns.ShownName(me), false, {}
    for _, day in ipairs(order) do
        for _, l in ipairs(days[day]) do
            local owner = l:match("^[^\t]*\t[^\t]*\tSTART\t([^\t]*)")
            if owner then mine = owner == me or owner == shown   -- (Core 1.4.114 and older: the shown name)
            elseif mine and not l:find("^[^\t]*\tR\t") then list[#list + 1] = { day, l } end
        end
    end
    -- from the newest back, until both tabs have enough
    local nS, nT, back = 0, 0, {}
    for i = #list, 1, -1 do
        local day, l = list[i][1], list[i][2]
        local clock, tabs, kind, who, text = l:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$")
        local y, mo, dd = day:match("^(%d+)%-(%d+)%-(%d+)$")
        local h, mi, sec = (clock or ""):match("^(%d+):(%d+):(%d+)$")
        if y and h then
            if tabs:find("S", 1, true) then nS = nS + 1 end
            if tabs:find("T", 1, true) then nT = nT + 1 end
            back[#back + 1] = { kind = kind, text = text, day = day, chat = COLOR[kind] == nil and kind ~= "MMT",
                t = time({ year = tonumber(y), month = tonumber(mo), day = tonumber(dd), hour = tonumber(h), min = tonumber(mi), sec = tonumber(sec) }),
                who = who ~= "" and (ns.Resolve(who) or who) or nil, twice = kind == "MMT" and tabs == "S" }
        end
        if nS >= RESTORE_MAX and nT >= RESTORE_MAX then break end
    end
    for i = #back, 1, -1 do history[#history + 1] = back[i] end
end
-- once per session, before its first line is saved
local function Begin()
    if history then return end
    LoadHistory()
    Log("S", "START", ns.PlayerFull(), "MMT " .. tostring(ns.version))
end

Log = function(tabs, kind, who, text)
    local d = DB()
    if not d.log or (tabs == "R" and not d.raw) then return end
    Begin()
    MMTChatLog = type(MMTChatLog) == "table" and MMTChatLog or {}
    local L = MMTChatLog
    L.days = L.days or {}
    local day = date("%Y-%m-%d")
    if not L.days[day] then
        L.days[day] = {}
        -- old days go
        local days = {}
        for k in pairs(L.days) do days[#days + 1] = k end
        table.sort(days)
        while #days > LOG_DAYS do L.days[table.remove(days, 1)] = nil end
    end
    local list = L.days[day]
    local function Start() return table.concat({ date("%H:%M:%S"), "S", "START", ns.PlayerFull(), "MMT " .. tostring(ns.version) }, "\t") end
    if #list == 0 and kind ~= "START" then list[1] = Start() end   -- (whose lines: also after midnight)
    list[#list + 1] = table.concat({ date("%H:%M:%S"), tabs, kind, who or "",
        ns.IsSecret(text) and "(hidden by the game)" or (tabs == "R" and Bare or Saved)(text) }, "\t")
    Chat.logged = (Chat.logged or 0) + 1
    if Chat.logged % 500 == 1 then
        local n, first = 0, nil
        for k, l in pairs(L.days) do n = n + #l if not first or k < first then first = k end end
        if n > LOG_LINES then
            if first ~= day then L.days[first] = nil
            else
                local rest = { Start() }
                for i = math.floor(#list / 2), #list do rest[#rest + 1] = list[i] end
                L.days[day] = rest
            end
        end
    end
end

local function Color(kind, event)
    local c = ChatTypeInfo and ChatTypeInfo[event or COLOR[kind] or kind]
    if c and c.r then return c.r, c.g, c.b end
    return 1, 1, 1
end

local function ShownIn(line)   -- "S", "T", "ST" or ""
    return ((not line.who and Wants("self", line.kind)) and "S" or "") .. (Wants("team", line.kind) and "T" or "")
end

-- short channel names: "[Party] [Name]: " -> "[P] [Name]: ", "[Name] says: " -> "[S] [Name]: ".
-- Lines are kept and logged with the game's wording and shortened when drawn. HUF's names
-- (its chat settings) are used while HUF is loaded and "shortHUF" is on.
local LABEL = { SAY = "%s says: ", YELL = "%s yells: ", WHISPER = "%s whispers: ", WHISPER_INFORM = "To %s: ", BN_WHISPER = "%s whispers: ",
    BN_WHISPER_INFORM = "To %s: ", EMOTE = "%s " }
local SPOKEN = { SAY = { "SAY" }, YELL = { "YELL" }, WHISPER = { "WHISPER", "WHISPER_INFORM" }, BN_WHISPER = { "BN_WHISPER", "BN_WHISPER_INFORM" } }
local function Template(event)
    local fmt = _G["CHAT_" .. event .. "_GET"]
    return type(fmt) == "string" and fmt or LABEL[event] or "%s: "
end
local function HUFNames()
    local db = _G.HUF and type(_G.HUF.db) == "table" and _G.HUF.db.chat
    return type(db) == "table" and type(db.abbr) == "table" and db.abbr or nil
end
local function ShortName(kind)   -- nil: not shortened
    local d = DB()
    if not d.short then return nil end
    local s = ((d.shortHUF and HUFNames()) or d.names)[kind == "BN_WHISPER" and "WHISPER" or kind]
    return type(s) == "string" and s ~= "" and s or nil
end
local function Shorten(kind, text)
    local short = ShortName(kind)
    if not short then return text end
    if kind == "CHANNEL" then
        local num, rest = text:match("^%[(%d+)[^%]]*%](.*)$")
        return num and "[" .. short:gsub("%%d", num) .. "]" .. rest or text
    end
    if not SPOKEN[kind] then   -- the game's "[Party]", with or without its link
        local link, rest = text:match("^(|Hchannel:.-|h)%[.-%]|h(.*)$")
        if link then return link .. "[" .. short .. "]|h" .. rest end
        rest = text:match("^%[[^%]]*%](.*)$")
        return rest and "[" .. short .. "]" .. rest or text
    end
    for _, event in ipairs(SPOKEN[kind]) do
        local before, after = Template(event):match("^(.-)%%s(.*)$")
        if before and text:sub(1, #before) == before then
            local rest = text:sub(#before + 1)
            local _, stop = rest:find("^|H.-|h.-|h")
            if not stop then _, stop = rest:find("^%[[^%]]*%]") end
            if stop and rest:sub(stop + 1, stop + #after) == after then
                return "[" .. short .. "] " .. before .. rest:sub(1, stop) .. ": " .. rest:sub(stop + #after + 1)
            end
        end
    end
    return text
end

local function Draw(tab, line)
    local m = f and f.msg[tab]
    if not m then return end
    local r, g, b = Color(line.kind, line.event)
    if ns.IsSecret(line.text) then
        local shown = line.text
        if DB().stamp then
            local ok, t = pcall(string.format, "%s%s", date("|cff808080%H:%M|r ", line.t), line.text)
            if ok then shown = t end
        end
        if not pcall(m.AddMessage, m, shown, r, g, b) then pcall(m.AddMessage, m, "(hidden by the game)", 0.6, 0.6, 0.6) end
        return
    end
    local text = Money(line.text)
    if line.chat then text = Shorten(line.kind, text) end
    if tab == "team" and not line.chat then
        local key = line.who or ns.PlayerFull()
        text = ("|cff999999[|r%s|cff999999]|r %s"):format(Chat.Name(key), text)
    end
    if DB().stamp then text = date("|cff808080%H:%M|r ", line.t) .. text end
    pcall(m.AddMessage, m, text, r, g, b)
end
local function InTab(tab, line) return Wants(tab, line.kind) and (tab == "team" or not line.who) end

-- a line comes in. who: a team member's (team key), nil = this character's
local function Add(kind, text, who, chat, event)
    if not DB().on then return end
    local line = { kind = kind, text = text, t = time(), who = who, chat = chat, event = event }
    -- the same MMT message from several clients: once in the Team tab
    if kind == "MMT" then
        for i = #lines, math.max(1, #lines - 30), -1 do
            local l = lines[i]
            if l.kind == "MMT" and l.text == text and l.who ~= who and line.t - l.t <= 5 then
                if who then return end
                line.twice = true
                break
            end
        end
    end
    lines[#lines + 1] = line
    if #lines > KEEP * 2 then
        local rest = {}
        for i = KEEP, #lines do rest[#rest + 1] = lines[i] end
        lines = rest
    end
    local tabs = ShownIn(line)
    if line.twice then tabs = tabs:gsub("T", "") end
    if tabs:find("S", 1, true) then Draw("self", line) end
    if tabs:find("T", 1, true) then Draw("team", line) end
    if tabs ~= "" then Log(tabs, kind, who or "", text) end
end

local function Redraw()
    if not f then return end
    for _, t in ipairs(TABS) do
        local m = f.msg[t[1]]
        local function Shown(line) return InTab(t[1], line) and not (line.twice and t[1] == "team") end
        m:Clear()
        -- earlier sessions: the last ones, a small line in front of each day and at the end
        local old, max = {}, math.min(DB().restore or 0, RESTORE_MAX)
        for i = #(history or {}), 1, -1 do
            if #old >= max then break end
            if Shown(history[i]) then old[#old + 1] = history[i] end
        end
        local day
        for i = #old, 1, -1 do
            if old[i].day ~= day then
                day = old[i].day
                m:AddMessage("- " .. date("%A, %Y-%m-%d", old[i].t) .. " -", 0.5, 0.5, 0.5)
            end
            Draw(t[1], old[i])
        end
        if day then m:AddMessage("- This session -", 0.5, 0.5, 0.5) end
        for _, line in ipairs(lines) do if Shown(line) then Draw(t[1], line) end end
    end
end

-- a team member's shown name in its class colour
function Chat.Name(key)
    local name = ns.ShownName(key)
    local st = ns.status[key]
    local class = st and st.class
    if not class and ns.IsSelf(key) then class = select(2, ns.Safe(UnitClass, "player")) end
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    return c and ("|cff%02x%02x%02x%s|r"):format(math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5), name) or name
end

---------------------------------------------------------------------------
-- The team's lines
---------------------------------------------------------------------------
local askers, askedAt, seen = {}, nil, {}   -- [team key] = until (GetTime); when asked; who was asked
local out

local function Tell(kind, text)   -- to the clients that asked
    local now, any = GetTime(), false
    for key, till in pairs(askers) do
        if till < now or not ns.IsOnline(key) then askers[key] = nil else any = true end
    end
    if not any then return end
    if #text > 700 then return end
    if not out then
        out = {}
        C_Timer.After(1, function()
            local all = "CWL:" .. table.concat(out, "\n")
            out = nil
            for key in pairs(askers) do ns.SendLong(all, ns.WhisperTarget(key), "BULK") end
        end)
    end
    out[#out + 1] = kind .. "\t" .. (text:gsub("[\t\n\r]", " "))
end
-- MMT's lines of this character: into the window, and to the team
local function Own(kind, text)
    Add(kind, text)
    Tell(kind, text)
end

local function Ask()
    if not DB().on then return end
    local all = not askedAt or GetTime() - askedAt >= 60
    for key in pairs(ns.db and ns.db.team or {}) do
        if not ns.IsSelf(key) then
            local online = ns.IsOnline(key)
            if online and (all or not seen[key]) then ns.SendAddon("CWQ", "WHISPER", ns.WhisperTarget(key), "BULK") end
            seen[key] = online or nil
        end
    end
    if all then askedAt = GetTime() end
end
C_Timer.NewTicker(10, function() if ns.ready then Ask() end end)

ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "CW" or ns.IsSelf(key) then return end
    if text == "CWQ" then askers[key] = GetTime() + 150 return end
    local list = text:match("^CWL:(.+)$")
    if not list or not DB().on then return end
    for kind, line in list:gmatch("(%u+)\t([^\n]+)") do Add(kind, line, key) end
end)

---------------------------------------------------------------------------
-- What the ledger records
---------------------------------------------------------------------------
local LOOTED = { corpse = true, chest = true, gathered = true, container = true, loot = true }
local ITEM_FROM = { corpse = true, chest = true, gathered = true, container = true, loot = true, disenchant = true, other = true }
local waiting = {}                                     -- [event] = when it came
local told = setmetatable({}, { __mode = "k" })        -- events told already (the ledger may tell one again)
local timers = {}                                      -- [kind] = true

local function Num(n)
    local s, k = ("%.0f"):format(math.abs(n)), nil
    repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
    return (n < 0 and "-" or "") .. s
end
local function Signed(n) return (n > 0 and "+" or "") .. Num(n) end
local function Many(n, one, more) return n .. " " .. (n == 1 and one or more or one .. "s") end
local function ItemText(e)
    local link = type(e._link) == "string" and e._link:find("|H", 1, true) and not e._link:find("%[%]") and e._link
    if not link then
        local c = e.q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.q]
        link = ("%s|H%s|h[%s]|h|r"):format(c and c.hex or "|cffffffff", ns.Ledger.ItemString(e.s, e.n), e.n or "item " .. tostring(e.s or "?"))
    end
    return link .. ((e.a or 1) > 1 and " x" .. e.a or "")
end

-- which line an event belongs to: asked again when the line is made, an event's source can still change
local function KindOf(e)
    local a = e.a or 0
    if e.k == "quest" then return e.st == "turnin" and "QUEST" or nil end
    if e.k == "xp" then return e.st == "quest" and "QUEST" or "XP" end
    if e.k == "rep" then return e.st == "quest" and "QUEST" or "REP" end
    if e.k == "money" and a < 0 then return e.st == "quest" and "QUEST" or nil end   -- (a quest that costs money)
    if e.k == "money" and a > 0 then return e.st == "quest" and "QUEST" or LOOTED[e.st or ""] and "GOLD" or nil end
    if e.k == "loot" and a > 0 then
        if e.st == "quest" then return not e.d and "QUEST" or nil end
        return ITEM_FROM[e.st or ""] and "ITEMS" or nil
    end
end

local make = {}   -- [kind] = function(events) -> text or nil
function make.XP(list)
    local sum, kills, rested, more = 0, 0, 0, {}
    for _, e in ipairs(list) do
        sum = sum + (e.a or 0)
        rested = rested + (e.rb or 0)
        if e.st == "kill" then kills = kills + 1 elseif e.st == "explore" then more[#more + 1] = "exploring " .. (e.n or "?") end
    end
    if sum == 0 then return nil end
    if kills > 0 then table.insert(more, 1, Many(kills, "kill")) end
    return "XP: " .. Num(sum) .. (#more > 0 and " from " .. ns.AndList(more) or "") .. (rested > 0 and " (" .. Num(rested) .. " rested)" or "")
end
function make.REP(list)
    local by, order = {}, {}
    for _, e in ipairs(list) do
        local n = e.n or "?"
        if not by[n] then by[n] = { a = 0, kills = 0 } order[#order + 1] = n end
        by[n].a = by[n].a + (e.a or 0)
        if e.st == "kill" then by[n].kills = by[n].kills + 1 end
    end
    local parts = {}
    for _, n in ipairs(order) do
        local x = by[n]
        parts[#parts + 1] = Signed(x.a) .. " " .. n .. (x.kills > 0 and " from " .. Many(x.kills, "kill") or "")
    end
    return #parts > 0 and "Rep: " .. table.concat(parts, ", ") or nil
end
local FROM = { { "corpse", "corpse" }, { "chest", "chest" }, { "container", "container" }, { "gathered", "node" } }
function make.GOLD(list)
    local sum, n = 0, {}
    for _, e in ipairs(list) do sum = sum + e.a n[e.st] = (n[e.st] or 0) + 1 end
    local from = {}
    for _, x in ipairs(FROM) do if n[x[1]] then from[#from + 1] = Many(n[x[1]], x[2]) end end
    return ("Gold: {m:%d}"):format(sum) .. (#from > 0 and " from " .. ns.AndList(from) or "")
end
function make.ITEMS(list)
    local by, order = {}, {}
    for _, e in ipairs(list) do
        local k = e.n or e.s or "?"
        if by[k] then by[k].a = by[k].a + (e.a or 1)
        else by[k] = { a = e.a or 1, s = e.s, n = e.n, q = e.q, _link = e._link } order[#order + 1] = by[k] end
    end
    local parts = {}
    for _, x in ipairs(order) do parts[#parts + 1] = ItemText(x) end
    return "Items: " .. table.concat(parts, ", ")
end

local function Rewards(list)   -- "5,450 XP, 65s, +150 Argent Dawn, [Item]"
    local xp, copper, parts, last = 0, 0, {}, {}
    for _, e in ipairs(list) do
        if e.k == "xp" then xp = xp + e.a
        elseif e.k == "money" then copper = copper + e.a
        elseif e.k == "rep" then last[#last + 1] = Signed(e.a) .. " " .. (e.n or "?") end
    end
    for _, e in ipairs(list) do if e.k == "loot" then last[#last + 1] = ItemText(e) end end
    if xp > 0 then parts[1] = Num(xp) .. " XP" end
    if copper > 0 then parts[#parts + 1] = ("{m:%d}"):format(copper) end
    for _, p in ipairs(last) do parts[#parts + 1] = p end
    if copper < 0 then parts[#parts + 1] = ("paid {m:%d}"):format(-copper) end
    return table.concat(parts, ", ")
end

local Flush
local function Later(kind, sec)
    if timers[kind] then return end
    timers[kind] = true
    C_Timer.After(sec or WAIT, function()
        timers[kind] = nil
        Flush(kind)
    end)
end
-- XP, reputation, gold: [kind] = { due = time of its line, nil while the fight of its first event lasts }
local SETTLES, settling = { XP = true, REP = true, GOLD = true }, {}
local function Arm(kind, s)
    C_Timer.After(math.max(0.05, s.due - GetTime()), function()
        if settling[kind] ~= s then return end
        if GetTime() < s.due - 0.01 then Arm(kind, s) return end   -- (put off meanwhile)
        settling[kind] = nil
        Flush(kind)
    end)
end
local function FightOver()
    for kind, s in pairs(settling) do
        if not s.due then s.due = GetTime() + SETTLE Arm(kind, s) end
    end
end
local function Settle(kind)
    if not InCombatLockdown() then FightOver() end   -- (should its event have been missed)
    if settling[kind] then return end
    local s = {}
    settling[kind] = s
    if not InCombatLockdown() then s.due = GetTime() + SETTLE Arm(kind, s) end
end
ns.On("PLAYER_REGEN_ENABLED", FightOver)
-- what is still collected goes into the chat log
ns.On("PLAYER_LOGOUT", function() for kind in pairs(SETTLES) do if settling[kind] then settling[kind] = nil Flush(kind) end end end)
local function Take(e) waiting[e] = nil told[e] = true end

local function FlushQuests(list)
    local now, rest = GetTime(), {}
    local quests = {}
    for _, e in ipairs(list) do if e.k == "quest" then quests[#quests + 1] = { e = e, got = {} } else rest[#rest + 1] = e end end
    local again = false
    for _, e in ipairs(rest) do
        local q
        for _, x in ipairs(quests) do
            if (e.k ~= "loot" and e.s and e.s == x.e.s) or (x.e.n and (e.r == x.e.n or (e.k ~= "rep" and e.k ~= "loot" and e.n == x.e.n))) then q = x break end
        end
        if q then q.got[#q.got + 1] = e
        elseif now - waiting[e] < WAIT / 2 then again = true   -- its quest may still come
        else
            Take(e)
            local text = Rewards({ e })
            if text ~= "" then Own("QUEST", "Quest reward: " .. text) end
        end
    end
    for _, x in ipairs(quests) do
        if now - waiting[x.e] < WAIT / 2 then again = true   -- turned in just now: its rewards are still coming
        else
            Take(x.e)
            for _, e in ipairs(x.got) do Take(e) end
            local got = Rewards(x.got)
            Own("QUEST", ("Quest: %s completed%s"):format(x.e.n or "?", got ~= "" and ": " .. got or ""))
        end
    end
    if again then Later("QUEST", WAIT / 2) end
end

Flush = function(kind)
    local list = {}
    for e in pairs(waiting) do
        local k = KindOf(e)
        if k == kind then list[#list + 1] = e
        elseif not k then waiting[e] = nil end
    end
    if #list == 0 then return end
    table.sort(list, function(a, b) if waiting[a] ~= waiting[b] then return waiting[a] < waiting[b] end return (a._idx or 0) < (b._idx or 0) end)
    if kind == "QUEST" then FlushQuests(list) return end
    for _, e in ipairs(list) do Take(e) end
    local text = make[kind](list)
    if text then Own(kind, text) end
end

local function Needed()
    if DB().on then return true end
    local now = GetTime()
    for _, till in pairs(askers) do if till > now then return true end end
    return false
end

Ledger.Listen(function(e)
    if type(e) ~= "table" or told[e] or e.im or e.acct or not Needed() then return end
    if e.c and not ns.IsSelf(e.c) then return end
    if e.t and time() - e.t > 30 then return end   -- (an old event corrected)
    -- one by one
    if e.k == "quest" and (e.st == "accept" or e.st == "abandon") then
        told[e] = true
        Own("QUEST", ("Quest: %s %s"):format(e.n or "?", e.st == "accept" and "accepted" or "abandoned"))
    elseif e.k == "prof" or e.k == "wskill" then
        told[e] = true
        Own("SKILL", ("Skill: %s %s (+%d)"):format(e.n or "?", tostring(e.s or "?"), e.a or 1))
    elseif e.k == "cur" then
        told[e] = true
        if e.n then Own("CURRENCY", ("Currency: %s %s"):format(Signed(e.a or 0), e.n)) end
    elseif e.k == "level" then
        told[e] = true
        Own("XP", ("Level %s reached"):format(tostring(e.s or e.lv or "?")))
    else
        local kind = KindOf(e)
        if kind then
            local new = not waiting[e]
            waiting[e] = waiting[e] or GetTime()
            if SETTLES[kind] then Settle(kind) else Later(kind) end
            -- something looted: the gold waits for the next corpse
            local gold = settling.GOLD
            if new and LOOTED[e.st or ""] and gold and gold.due then gold.due = GetTime() + SETTLE end
        end
    end
end)

-- MMT's own messages (ns.Print)
ns.Listen("MMT_PRINT", function(text)
    if type(text) ~= "string" or ns.IsSecret(text) or not (ns.ready and MMTDB) then return end
    Own("MMT", text)
end)

-- a whisper another character got, passed on by MMT (Whispers.lua)
ns.Listen("MMT_RELAY", function(text) Add("WHISPER", text, nil, true) end)

---------------------------------------------------------------------------
-- Chat channels
---------------------------------------------------------------------------
local function Sender(name, guid, bn)
    if ns.IsSecret(name) then return name end
    if type(name) ~= "string" or name == "" then return "?" end
    if bn then return ("[%s]"):format(name) end   -- (a protected text the game fills in)
    local key = ns.Resolve(name)
    local shown = key and Chat.Name(key)
    if not shown then
        shown = (ns.StripRealm(name):gsub("-", " "))
        if guid and not ns.IsSecret(guid) and guid ~= "" then
            local class = select(2, ns.Safe(GetPlayerInfoByGUID, guid))
            local c = class and not ns.IsSecret(class) and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
            if c then shown = ("|cff%02x%02x%02x%s|r"):format(math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5), shown) end
        end
    end
    return ("|Hplayer:%s|h[%s]|h"):format(name, shown)
end

-- a system message MMT tells itself (quests, exploring): not told twice
local ownPats
local function ToldByMMT(text)
    if not ownPats then
        ownPats = {}
        for _, g in ipairs({ "ERR_QUEST_ACCEPTED_S", "ERR_QUEST_COMPLETE_S", "ERR_QUEST_REWARD_EXP_I", "ERR_QUEST_REWARD_MONEY_S", "ERR_QUEST_REWARD_ITEM_S",
            "ERR_QUEST_REWARD_ITEM_MULT_IS", "ERR_ZONE_EXPLORED_XP", "ERR_ZONE_EXPLORED" }) do
            local fmt = _G[g]
            if type(fmt) == "string" then
                ownPats[#ownPats + 1] = "^" .. fmt:gsub("[%^%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%d?%$?s", ".-"):gsub("%%%d?%$?d", "%%d+") .. "$"
            end
        end
    end
    for _, p in ipairs(ownPats) do if text:find(p) then return true end end
    return false
end

local function OnChat(kind, event, text, name, _, channel, _, _, _, _, _, _, _, guid)
    if not DB().on or not (Wants("self", kind) or Wants("team", kind)) then return end
    local secret = ns.IsSecret(text)
    if not secret then
        if type(text) ~= "string" or text == "" then return end
        if kind == "SYSTEM" and ToldByMMT(text) then return end
        local icons = C_ChatInfo and C_ChatInfo.ReplaceIconAndGroupExpressions
        if icons and kind ~= "SYSTEM" and text:find("{", 1, true) then
            local t = ns.Safe(icons, text)
            if type(t) == "string" then text = t end
        end
        text = text:gsub("{m:", "{ m:")   -- (not one of our amounts)
    end
    if kind == "SYSTEM" or event == "TEXT_EMOTE" then Add(kind, text, nil, true, event) return end
    -- the game's own wording ("[Party] %s: ")
    local fmt = Template(event)
    if event == "CHANNEL" then
        fmt = "%s: "
        if not ns.IsSecret(channel) and type(channel) == "string" then fmt = ("[%s] "):format((channel:gsub("%%", "%%%%"))) .. fmt end
    end
    -- (a hidden line can't be shortened later: its beginning is short from the start)
    if secret or ns.IsSecret(name) then
        local head = fmt:gsub("%%s", "[%%s]")
        local s = Shorten(kind, head)
        if s ~= head then fmt = s:gsub("%[%%s%]", "%%s") end
    end
    -- a hidden text or name: joined by the game if it lets us, else the text alone
    local ok, line = pcall(function() return ("%s%s"):format(fmt:format(Sender(name, guid, kind == "BN_WHISPER")), text) end)
    if not ok then line = text end   -- (no "ok and line": a hidden value can't be tested)
    Add(kind, line, nil, true, event)
end

-- the game's lines for what MMT tells itself: only into the log, to compare
local RAW = { SYSTEM = "SYSTEM", COMBAT_XP_GAIN = "XP", COMBAT_FACTION_CHANGE = "REP", MONEY = "GOLD", LOOT = "ITEMS", CURRENCY = "CURRENCY", SKILL = "SKILL" }

local function Start()
    if started then return end
    started = true
    for _, c in ipairs(CHANNELS) do
        for _, event in ipairs(c.events or { c.value }) do
            ns.On("CHAT_MSG_" .. event, function(...) OnChat(c.value, event, ...) end)
        end
    end
    for event, kind in pairs(RAW) do
        ns.On("CHAT_MSG_" .. event, function(text) if DB().on then Log("R", kind, "", text) end end)
    end
    Begin()
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local HEAD, PAD = 20, 6
local function Button(parent, text, onClick)
    local b = CreateFrame("Button", nil, parent)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b.text:SetTextColor(0.6, 0.6, 0.6)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self) self.text:SetTextColor(1, 1, 1) end)
    b:SetScript("OnLeave", function(self) if self.Paint then self:Paint() else self.text:SetTextColor(0.6, 0.6, 0.6) end end)
    return b
end
local function SavePlace()
    local point, _, rel, x, y = f:GetPoint()
    local d = DB()
    d.point = { point, rel, math.floor(x + 0.5), math.floor(y + 0.5) }
    d.w, d.h = math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5)
end
local function AtEnd(m) return not m.AtBottom or ns.Safe(m.AtBottom, m) ~= false end

local function Build()
    f = CreateFrame("Frame", "MMTNextChat", UIParent)
    f:SetFrameStrata("LOW")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(220, 90) end
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if not DB().locked then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() SavePlace() end)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    local line = f:CreateTexture(nil, "BORDER")
    line:SetPoint("TOPLEFT"); line:SetPoint("TOPRIGHT")
    line:SetHeight(1)
    line:SetColorTexture(A[1], A[2], A[3], 0.8)

    f.tabs, f.msg = {}, {}
    for i, t in ipairs(TABS) do
        local b = Button(f, t[2], function() DB().tab = t[1] Chat.Update() end)
        b:SetSize(56, HEAD)
        b:SetPoint("TOPLEFT", PAD + (i - 1) * 58, -1)
        b.under = b:CreateTexture(nil, "ARTWORK")
        b.under:SetPoint("BOTTOMLEFT", 6, 0); b.under:SetPoint("BOTTOMRIGHT", -6, 0)
        b.under:SetHeight(1)
        b.under:SetColorTexture(A[1], A[2], A[3], 1)
        function b:Paint()
            local on = DB().tab == t[1]
            self.under:SetShown(on)
            if on then self.text:SetTextColor(1, 1, 1) else self.text:SetTextColor(0.6, 0.6, 0.6) end
        end
        f.tabs[i] = b
        local m = CreateFrame("ScrollingMessageFrame", nil, f)
        m:SetPoint("TOPLEFT", PAD, -HEAD - 5)
        m:SetPoint("BOTTOMRIGHT", -PAD, PAD)
        m:SetMaxLines(KEEP)
        m:SetFading(false)
        if m.SetIndentedWordWrap then m:SetIndentedWordWrap(true) end
        m:SetHyperlinksEnabled(true)
        m:SetScript("OnHyperlinkClick", function(self, link, text, button) if SetItemRef then SetItemRef(link, text, button, self) end end)
        m:SetScript("OnHyperlinkEnter", function(self, link)
            if type(link) ~= "string" or not link:find("^item:") then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetHyperlink(link)
            GameTooltip:Show()
        end)
        m:SetScript("OnHyperlinkLeave", function() GameTooltip:Hide() end)
        m:EnableMouseWheel(true)
        m:SetScript("OnMouseWheel", function(self, dir)
            if IsShiftKeyDown() then
                if dir > 0 then self:ScrollToTop() else self:ScrollToBottom() end
            else
                for _ = 1, 3 do if dir > 0 then self:ScrollUp() else self:ScrollDown() end end
            end
            f.down:SetShown(not AtEnd(self))
        end)
        f.msg[t[1]] = m
    end

    f.close = Button(f, "x", function() Chat.Show(false) if ns.RefreshConfig then ns.RefreshConfig() end end)
    f.close:SetSize(18, HEAD)
    f.close:SetPoint("TOPRIGHT", -2, -1)
    f.close:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Hide the MMT chat window")
        GameTooltip:AddLine("Show it again in /mmtnext under Chat.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    f.close:HookScript("OnLeave", function() GameTooltip:Hide() end)
    -- scrolled up: back to the newest line
    f.down = Button(f, "newest", function()
        local m = f.msg[DB().tab]
        m:ScrollToBottom()
        f.down:Hide()
    end)
    f.down:SetSize(50, HEAD)
    f.down:SetPoint("RIGHT", f.close, "LEFT", -4, 0)
    f.down:Hide()

    f.grip = CreateFrame("Button", nil, f)
    f.grip:SetSize(14, 14)
    f.grip:SetPoint("BOTTOMRIGHT", -1, 1)
    f.grip:SetFrameLevel(f:GetFrameLevel() + 10)
    f.grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    f.grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    f.grip:SetScript("OnMouseDown", function() if not DB().locked then f:StartSizing("BOTTOMRIGHT") end end)
    f.grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing() SavePlace() end)
end

-- shows, hides and paints it by the settings
function Chat.Update()
    local d = DB()
    if not d.on then
        if f then f:Hide() end
        return
    end
    Start()
    local new = not f
    if new then Build() end
    if not (d.tab == "self" or d.tab == "team") then d.tab = "self" end
    local p = type(d.point) == "table" and d.point or { "LEFT", "LEFT", 30, 40 }
    f:ClearAllPoints()
    f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    f:SetSize(d.w or DEFAULTS.w, d.h or DEFAULTS.h)
    f.bg:SetColorTexture(0, 0, 0, d.alpha or DEFAULTS.alpha)
    f.grip:SetShown(not d.locked)
    for _, b in ipairs(f.tabs) do b:Paint() end
    for _, t in ipairs(TABS) do
        local m = f.msg[t[1]]
        m:SetFont(ns.FontPath(d.font), d.size or DEFAULTS.size, "")
        m:SetShadowColor(0, 0, 0, 1)
        m:SetShadowOffset(1, -1)
        m:SetJustifyH(d.align or "LEFT")
        m:SetShown(d.tab == t[1])
    end
    f.down:SetShown(not AtEnd(f.msg[d.tab]))
    f:Show()
    if new then Redraw() end
end
function Chat.Show(on)
    DB().on = on and true or false
    Chat.Update()
    if on then askedAt = nil Ask() end
end

ns.On("PLAYER_ENTERING_WORLD", function()
    if DB().on then Start() end
    C_Timer.After(1, Chat.Update)
end)
ns.OnLogin(function()
    ns.HUFMover("nextchat", "MMT Chat", function() return f end, function() SavePlace() end, nil, nil,
        function() local d = DB() return { point = d.point, w = d.w, h = d.h } end,
        function(v)
            if type(v) ~= "table" then return end
            local d = DB()
            if type(v.point) == "table" and type(v.point[1]) == "string" then d.point = v.point end
            d.w, d.h = tonumber(v.w) or d.w, tonumber(v.h) or d.h
            Chat.Update()
        end)
end)

---------------------------------------------------------------------------
-- The section "Chat"
---------------------------------------------------------------------------
Next.AddTab("chat", { key = "window", title = "Chat Window", desc = "A chat window of its own that sorts chat and MMT's messages. The game's chat stays as it is.", build = function(b)
    local w = Kit.TileW(2)
    local function Bind(key, after) return Kit.Bind(DB, key, after or Chat.Update) end
    local on = function() return DB().on end

    local t, c = Kit.GroupTile(b, { title = "MMT chat window", icon = "Interface\\Icons\\INV_Misc_Note_02", w = w })
    c:Check("Show the chat window", on, Chat.Show, "Drag it to move it, the lower right corner changes its size. The mouse wheel scrolls, with Shift to the first or newest line.")
    c:Depends(on)
    local get, set = Bind("locked")
    c:Check("Lock its position and size", get, set)
    get, set = Bind("stamp", Redraw)
    c:Check("Show the time", get, set)

    local t2, l = Kit.GroupTile(b, { title = "Look", icon = "Interface\\Icons\\INV_Misc_Spyglass_03", w = w })
    l:Depends(on, false)
    get, set = Bind("font")
    l:Option({ label = "Font", choice = { get = get, set = set, list = function()
        local list = {}
        for _, font in ipairs(ns.fonts) do list[#list + 1] = { value = font.name, text = font.name } end
        return list
    end } })
    get, set = Bind("size")
    l:Option({ label = "Font size", number = { get = get, set = set, min = 8, max = 20 } })
    get, set = Bind("align")
    l:Option({ label = "Alignment", choice = { get = get, set = set, list = { { value = "LEFT", text = "Left" }, { value = "CENTER", text = "Center" }, { value = "RIGHT", text = "Right" } } } })
    l:Option({ label = "Background (%)", number = { get = function() return math.floor((DB().alpha or 0) * 100 + 0.5) end,
        set = function(v) DB().alpha = v / 100 Chat.Update() end, min = 0, max = 100, step = 5 } })

    local function Filter(col, tab, label, list, tip)
        col:Option({ label = label, tip = tip, multi = { list = list, width = 190, isOn = function(v) return Wants(tab, v) end,
            toggle = function(v) DB()[tab][v] = not Wants(tab, v) Redraw() end } })
    end
    local t3, s = Kit.GroupTile(b, { title = "Tab: Self", icon = "Interface\\Icons\\INV_Misc_GroupLooking", x = Kit.TileX(2, 2), w = w })
    s:Depends(on)
    Filter(s, "self", "Chat", CHANNELS, "The chat channels shown in this tab.")
    Filter(s, "self", "MMT", KINDS, "Experience, reputation and gold are added up and told in one line: 3 seconds after the first gain, in a fight 3 seconds after it ends. Gold waits until nothing was looted for 3 seconds. A quest's rewards come in one line with the quest.")
    local t4, m = Kit.GroupTile(b, { title = "Tab: Team", icon = "Interface\\Icons\\Achievement_GuildPerk_EverybodysFriend", x = Kit.TileX(2, 2), w = w })
    m:Depends(on)
    Filter(m, "team", "Chat", CHANNELS, "The chat channels shown in this tab, as this character sees them.")
    Filter(m, "team", "MMT", KINDS, "Of every team member online with MMT. The same MMT message from several of them shows once.")

    local t5, g = Kit.GroupTile(b, { title = "Chat log", icon = "Interface\\Icons\\INV_Misc_Book_09", x = Kit.TileX(2, 2), w = w })
    g:Depends(on)
    get, set = Bind("log")
    g:Check("Save a chat log", get, set, "Every line this window shows, whispers included, in the file MMT.lua of your saved variables. The game writes it at logout or /reload.")
    g:Depends(function() return DB().log, "Only with the chat log." end, true)
    get, set = Bind("raw")
    g:Check("Also the game's own lines", get, set, "The game's messages on quests, experience, loot and so on, to compare them with MMT's.")
    get, set = Bind("restore", Redraw)
    g:Option({ label = "Lines of earlier sessions", tip = "How many lines of this character's earlier sessions each tab shows after a login or /reload, taken from the chat log. 0: none.",
        number = { get = get, set = set, min = 0, max = RESTORE_MAX, step = 10 } })
    g:Depends()
    g:Option({ label = "Delete the log", button = { text = "Delete", width = 90, onClick = function()
        UI.Confirm("Delete the saved chat log?", "Delete", function() MMTChatLog, history = nil, {} Redraw() ns.Refresh() end, "Cancel")
    end } })
    g:Status(function()
        local n, days = 0, 0
        for _, list in pairs(MMTChatLog and MMTChatLog.days or {}) do n, days = n + #list, days + 1 end
        return n == 0 and "Nothing saved yet" or ("%s %s of %s, kept for %d days"):format(Num(n), n == 1 and "line" or "lines", Many(days, "day"), LOG_DAYS)
    end)
    Kit.Stack({ { t, t2 }, { t3, t4, t5 } })
end })

Next.AddTab("chat", { key = "names", title = "Channel Names", desc = "Short names for the chat channels: [Party] becomes [P], \"Name says:\" becomes [S] Name:", build = function(b)
    local w = Kit.TileW(2)
    local t, c = Kit.GroupTile(b, { title = "Short channel names", icon = "Interface\\Icons\\INV_Misc_Note_01", w = w })
    local get, set = Kit.Bind(DB, "short", Redraw)
    c:Check("Shorten channel names", get, set)
    c:Depends(function() return DB().short, "Only with \"Shorten channel names\" on." end, true)
    get, set = Kit.Bind(DB, "shortHUF", Redraw)
    c:Option({ label = "Use HUF's names", tip = "The short names set in HUF under Chat > Lines. Without HUF, the names on the right are used.", get = get, set = set,
        when = function() return HUFNames() ~= nil, "HUF is not loaded." end })

    local t2, n = Kit.GroupTile(b, { title = "Names", icon = "Interface\\Icons\\INV_Inscription_Tradeskill01", x = Kit.TileX(2, 2), w = w })
    n:Depends(function()
        if not DB().short then return false, "Only with \"Shorten channel names\" on." end
        return not (DB().shortHUF and HUFNames()), "HUF's names are used. Change them in HUF under Chat > Lines."
    end)
    for _, s in ipairs(SHORT) do
        local key = s[1]
        n:Option({ label = s[2], tip = "Empty: the game's own wording.", text = { max = 12,
            get = function() local h = DB().shortHUF and HUFNames() return (h or DB().names)[key] or "" end,
            set = function(v) DB().names[key] = (v:gsub("[|%[%]]", "")) Redraw() end } })
    end
    Kit.Stack({ { t }, { t2 } })
end })
