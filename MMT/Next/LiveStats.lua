-- MMT next: MMT Live Statistics - a small window with what the running session brought: of the
-- whole team while only team members are in the group, else of the character logged in. The
-- figures come from the ledger (Ledger.lua); its settings are the tab "Settings" of "Statistics
-- & Data" (MMTDB.next.live, account-wide). The old Statistics module has its own window.
-- Three tabs (liveTab):
--   Simple: Session, XP (or Rep: click it), XP / Hr, Gold, Gold / Hr; its extended view (a setting) also in
--           Combat, Kills, elites, Quests, XP / Rep from quests, raw gold, Items, Greys, ...
--   Loot:   gold and gold per hour, the raw gold, the items looted, the most valuable first
--   Kills:  XP and XP per hour, the kills, the NPCs killed, the most XP first
--   (liveItems: how many lines the lists have at most)
-- A session begins at login or /reload, and with the "New session" button.
--
-- The team: while the window is shown it asks the team members in the group for their sums:
--   LSQ:<since>            asked every minute; answered for 90 seconds, out of combat, when changed
--   LSD:<since>:<sums>     the sums (FIELDS, comma-separated)
--   LSW:<since>:<I|K>      asked too while the tab Loot (I) or Kills (K) is shown
--   LSI:<since>\n<id>\t<quality>\t<count>\t<copper>\t<name>\n...   items, only those changed
--   LSL:<since>\n<item key>\t<name>\n...     with LSI: the items with a suffix (Ledger.ItemKey)
--   LSN:<since>\n<kills>\t<XP>\t<name>\n...                          NPCs, only those changed
-- Kills and quests are what one of them counted at most (everybody sees the group's kills), the
-- rest adds up. XP is always this character's alone.
--
-- With a damage meter of HUF or EllesmereUI loaded, it can take the meter's look (liveLook
-- "METER") and sit on one of its windows (liveDock ABOVE / BELOW / LEFT / RIGHT, window
-- liveDockWin; liveFill: stretched to line up with the window beside it). Let go next to a
-- meter window it docks there. All of the meters' own things are used in pcall: anything
-- missing falls back to plain colors.

local _, ns = ...
local Next, Ledger, Data, UI = ns.Next, ns.Ledger, ns.Data, ns.UI
local Kit = Next.Kit
local Live = {}
Next.Live = Live

local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local DEFAULTS = { liveTracker = false, liveView = "SIMPLE", liveXPRep = "XP", liveLocked = false, liveFont = "Friz Quadrata", liveSize = 10,
    liveLook = "MMT", liveDock = "OFF", liveDockWin = 1, liveFill = true, liveTeam = true,
    liveTab = "SIMPLE", liveItems = 10 }
local function DB()
    MMTDB.next = MMTDB.next or {}
    local d = MMTDB.next.live
    if not d then
        d = {}
        MMTDB.next.live = d
        for k, v in pairs(DEFAULTS) do d[k] = v end
    end
    d.liveTab, d.liveItems = d.liveTab or DEFAULTS.liveTab, d.liveItems or DEFAULTS.liveItems   -- (new in Core 1.4.122)
    return d
end

---------------------------------------------------------------------------
-- The sums
---------------------------------------------------------------------------
local FIELDS = { "kills", "elites", "quests", "xp", "xpK", "xpQ", "rep", "repK", "repQ", "coins", "goldQ", "goldO", "items", "itemV",
    "greys", "greyV", "commons", "commonV", "rares", "rareV", "epics", "epicV" }
local OWN = { xp = true, xpK = true, xpQ = true }   -- (never the team's: the user's wish)
local MOST = { kills = true, elites = true, quests = true }
local LOOTED = { corpse = true, chest = true, gathered = true, container = true, loot = true }
local ELITE = { elite = true, boss = true, ["dungeon boss"] = true }
-- an item's price: greys the vendor's, others Auctionator's if it is higher than the vendor's
local function Price(e)
    local vendor = e.v or 0
    return e.q ~= 0 and math.max(e.ah or 0, vendor) or vendor
end
-- what an event counts for: { [field] = amount }, and its line in the lists of the tabs Loot and
-- Kills: { list = "I" | "K", key, a = pieces / kills, v = copper / XP, id, q, n }
local function Counts(e)
    local a, o, line = e.a or 0, {}, nil
    if e.k == "kill" then
        o.kills, o.elites = 1, ELITE[e.st or ""] and 1 or nil
        line = { list = "K", key = e.n or "(unknown NPC)", a = 1, v = 0 }
    elseif e.k == "quest" and e.st == "turnin" then o.quests = 1
    elseif e.k == "xp" then
        o.xp = a
        if e.st == "kill" then line = { list = "K", key = e.n or "(unknown NPC)", a = 0, v = a } end
        if e.st == "kill" then o.xpK = a elseif e.st == "quest" then o.xpQ = a end
    elseif e.k == "rep" then
        o.rep = a
        if e.st == "kill" then o.repK = a elseif e.st == "quest" then o.repQ = a end
    elseif e.k == "money" and not e.tm then
        if LOOTED[e.st or ""] then o.coins = a
        elseif e.st == "quest" and a > 0 then o.goldQ = a
        elseif e.st == "trade" or e.st == "mail" then o.goldO = a end
    elseif e.k == "loot" and a > 0 and (LOOTED[e.st or ""] or e.st == "quest") then
        local worth = Price(e) * a
        line = { list = "I", key = tostring(e.s or 0) .. ":" .. (e.n or ""), a = a, v = worth, id = tonumber(e.s), q = e.q, n = e.n }
        o.items, o.itemV = a, worth
        if e.q == 0 then o.greys, o.greyV = a, worth
        elseif e.q == 3 then o.rares, o.rareV = a, worth
        elseif e.q == 4 then o.epics, o.epicV = a, worth
        else o.commons, o.commonV = a, worth end
    end
    return next(o) and { sum = o, line = line } or nil
end
-- the sums of this character since a time, kept up to date with every event
local function Counter(since)
    local c = { since = since, made = time(), sum = {}, had = setmetatable({}, { __mode = "k" }),
        I = {}, K = {}, new = { I = {}, K = {} } }   -- the lists: [key] = { a, v, id, q, n }; new: changed, not sent yet
    for _, k in ipairs(FIELDS) do c.sum[k] = 0 end
    local me = ns.PlayerFull()
    local function Take(e, sign, o)
        c.changed = true
        if not o then return end
        for k, v in pairs(o.sum) do c.sum[k] = c.sum[k] + sign * v end
        local l = o.line
        if not l then return end
        local x = c[l.list][l.key] or { a = 0, v = 0, id = l.id, q = l.q, n = l.n }
        x.a, x.v, x.q = x.a + sign * l.a, x.v + sign * l.v, x.q or l.q
        c[l.list][l.key], c.new[l.list][l.key] = x, true
    end
    for _, e in ipairs(Ledger.Events(function(e) return e.c == me end, since)) do Take(e, 1, Counts(e)) end
    function c:Event(e)   -- (an event changed afterwards comes again: its old part goes first)
        if e.c ~= me or e.im or (e.t or 0) < self.since then return end
        if self.had[e] then Take(e, -1, self.had[e])
        elseif e.t < self.made then return end
        local o = Counts(e)
        self.had[e] = o or { sum = {} }
        if o then Take(e, 1, o) end
    end
    return c
end

local session = { since = Ledger.sessionStart, combat = 0 }   -- seen[key] = in the group since, team[key] = its sums
local function Restart()
    session = { since = time(), combat = 0, fight = session.fight and time() or nil }
    session.seen, session.team, session.lists = {}, {}, {}
end
session.seen, session.team, session.lists = {}, {}, {}   -- lists[key] = { I = {}, K = {} }: a member's
ns.On("PLAYER_REGEN_DISABLED", function() session.fight = session.fight or time() end)
ns.On("PLAYER_REGEN_ENABLED", function()
    if session.fight then session.combat = session.combat + time() - session.fight end
    session.fight = nil
end)
local function Mine()
    if not session.mine and ns.PlayerFull() then session.mine = Counter(session.since) end
    return session.mine
end

-- the team members in the group; whether somebody else is in it too
local function Group()
    local keys, others = {}, false
    if not Plain(ns.Safe(IsInGroup)) then return keys, false end
    local size = tonumber(Plain(ns.Safe(GetNumGroupMembers))) or 0
    for _, key in ipairs(ns.SortedMembers()) do
        if not ns.IsSelf(key) and ns.UnitForMember(key) then keys[#keys + 1] = key end
    end
    others = size > #keys + 1
    return keys, others
end
local outsiders = false
-- { [field], dur, fight, chars = { key, ... } }
local function Summary()
    local t = { dur = time() - session.since, fight = session.combat + (session.fight and time() - session.fight or 0), chars = { ns.PlayerFull() } }
    local mine = Mine()
    for _, k in ipairs(FIELDS) do t[k] = mine and mine.sum[k] or 0 end
    if DB().liveTeam ~= false and not outsiders then
        for key, s in pairs(session.team) do
            t.chars[#t.chars + 1] = key
            for i, k in ipairs(FIELDS) do if not OWN[k] then t[k] = MOST[k] and math.max(t[k], s[i] or 0) or t[k] + (s[i] or 0) end end
        end
    end
    t.gold = t.coins + t.goldQ + t.goldO + t.itemV
    return t
end
-- the list of a tab ("I" items, "K" NPCs), the most valuable first: { { key, a, v, id, q, n }, ... }
local function List(which)
    local by, out = {}, {}
    local function Merge(list, team)
        for key, x in pairs(list or {}) do
            if x.a > 0 or x.v > 0 then
                local e = by[key]
                if not e then e = { key = key, a = 0, v = 0, id = x.id, q = x.q, n = x.n } by[key] = e out[#out + 1] = e end
                e.a, e.v, e.q = which == "K" and math.max(e.a, x.a) or e.a + x.a, e.v + (team and which == "K" and 0 or x.v), e.q or x.q
            end
        end
    end
    local mine = Mine()
    Merge(mine and mine[which])
    if DB().liveTeam ~= false and not outsiders then for _, l in pairs(session.lists) do Merge(l[which], true) end end
    table.sort(out, function(a, b)
        if a.v ~= b.v then return a.v > b.v end
        if a.a ~= b.a then return a.a > b.a end
        return a.key < b.key
    end)
    return out
end
local function TabList() return DB().liveTab == "LOOT" and "I" or DB().liveTab == "KILLS" and "K" or nil end

local askers = {}   -- [key] = { since, till, counter, sent }
local f, rows
local askedAt
local function Ask()
    local keys
    keys, outsiders = Group()
    if DB().liveTeam == false or outsiders then return end
    local all = not askedAt or GetTime() - askedAt >= 60
    local which = TabList()
    for _, key in ipairs(keys) do
        local new = not session.seen[key]
        session.seen[key] = session.seen[key] or (time() - session.since < 30 and session.since or time())
        if (all or new) and ns.IsOnline(key) then 
            ns.SendAddon("LSQ:" .. session.seen[key], "WHISPER", ns.WhisperTarget(key), "BULK")
            if which then ns.SendAddon("LSW:" .. session.seen[key] .. ":" .. which, "WHISPER", ns.WhisperTarget(key), "BULK") end
        end
    end
    if all then askedAt = GetTime() end
end
-- the changed lines of a list, 40 at a time, the most valuable first
local function SendList(key, a, which)
    local c, keys = a.counter, {}
    for k in pairs(c.new[which]) do keys[#keys + 1] = k end
    if #keys == 0 then return end
    local list = c[which]
    table.sort(keys, function(x, y) if list[x].v ~= list[y].v then return list[x].v > list[y].v end return x < y end)
    local out = { (which == "I" and "LSI:" or "LSN:") .. a.since }
    for i = 1, math.min(40, #keys) do
        local k = keys[i]
        local x = list[k]
        c.new[which][k] = nil
        out[#out + 1] = which == "I" and ("%d\t%s\t%d\t%d\t%s"):format(x.id or 0, x.q or "", x.a, x.v, x.n or "") or ("%d\t%d\t%s"):format(x.a, x.v, k)
    end
    ns.SendLong(table.concat(out, "\n"), ns.WhisperTarget(key), "BULK")
    -- which "... of the Elder" it is: only the link tells, for the tooltip
    local known, exact = which == "I" and Ledger.DB().itemKeys, { "LSL:" .. a.since }
    for i = 1, known and math.min(40, #keys) or 0 do
        local x = list[keys[i]]
        local item = x.n and known[(x.id or 0) .. ":" .. x.n]
        if item then exact[#exact + 1] = item .. "\t" .. x.n end
    end
    if exact[2] then ns.SendLong(table.concat(exact, "\n"), ns.WhisperTarget(key), "BULK") end
end
local function Answer()
    if next(askers) == nil or Plain(ns.Safe(UnitAffectingCombat, "player")) ~= false then return end
    for key, a in pairs(askers) do
        if GetTime() > a.till then askers[key] = nil
        else
            if a.counter.changed then
                a.counter.changed = false
                local out = {}
                for i, k in ipairs(FIELDS) do out[i] = ("%d"):format(a.counter.sum[k]) end
                ns.SendAddon("LSD:" .. a.since .. ":" .. table.concat(out, ","), "WHISPER", ns.WhisperTarget(key), "BULK")
            end
            for _, which in ipairs({ "I", "K" }) do if (a[which] or 0) > GetTime() then SendList(key, a, which) end end
        end
    end
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "LS" or ns.IsSelf(key) then return end
    local since = tonumber(text:match("^LSQ:(%d+)$"))
    local asked, which = text:match("^LSW:(%d+):([IK])$")
    if asked then since = tonumber(asked) end
    if since then
        since = math.max(since, time() - 86400)
        local a = askers[key]
        if not a or a.since ~= since then a = { since = since, counter = Counter(since) } askers[key] = a a.counter.changed = true end
        a.till = GetTime() + 90
        if which then a[which] = a.till end
        return
    end
    local items = text:match("^LSL:%d+\n(.+)$")
    if items then
        for item, name in items:gmatch("(%d+:[%-%d:]*)\t([^\n]+)") do Ledger.LearnItem(nil, name, item) end
        return
    end
    local kind, start, body = text:match("^LS([IN]):(%d+)\n(.+)$")
    if kind and tonumber(start) == session.seen[key] then
        local l = session.lists[key] or { I = {}, K = {} }
        session.lists[key] = l
        for line in body:gmatch("[^\n]+") do
            if kind == "I" then
                local id, q, n, v, name = line:match("^(%d+)\t(%d*)\t(%-?%d+)\t(%-?%d+)\t(.*)$")
                if id then l.I[id .. ":" .. name] = { a = tonumber(n), v = tonumber(v), id = tonumber(id), q = tonumber(q), n = name ~= "" and name or nil } end
            else
                local n, x, name = line:match("^(%-?%d+)\t(%-?%d+)\t(.+)$")
                if n then l.K[name] = { a = tonumber(n), v = tonumber(x) } end
            end
        end
        Live.dirty = true
        return
    end
    local from, sums = text:match("^LSD:(%d+):([%d,%-]+)$")
    if from and tonumber(from) == session.seen[key] then
        local s = {}
        for n in sums:gmatch("%-?%d+") do s[#s + 1] = tonumber(n) end
        session.team[key] = s
        Live.dirty = true
    end
end)
Ledger.Listen(function(e)
    if session.mine then session.mine:Event(e) Live.dirty = true end
    for _, a in pairs(askers) do a.counter:Event(e) end
end)

function Live.NewSession()
    Restart()
    askedAt = nil
    Ask()
    Live.RedrawLiveTracker(true)
end
function Live.Show(on)
    DB().liveTracker = on and true or false
    Live.UpdateLiveTracker()
    if on then askedAt = nil Ask() end
end

---------------------------------------------------------------------------
-- The damage meter it can sit with
---------------------------------------------------------------------------
local A = { 0.31, 0.70, 1.00 }
local PAD = 4

---------------------------------------------------------------------------
-- The damage meter it can sit with: HUF's (when its meter is on) or EllesmereUI's.
-- Meter() describes it:
--   frames(i)      its window i (HUF_DamageMeter[i] / EllesmereUIDMFrame<i>; nil: not made yet)
--   hdrH, hdr, bg  header band height, its colour and the background's { r, g, b, a }
--   paintHdr / paintBg (optional) the meter's own painters (EllesmereUI: its Style choices)
--   title          title text { r, g, b }; line / border: an accent line under the band /
--                  an edge around the window { r, g, b, a } or nil
--   rowSize, titleSize, Font(fs, size) the meter's font (false: not set)
---------------------------------------------------------------------------
local function HufMeter()
    local H = rawget(_G, "HUF")
    local c = type(H) == "table" and type(H.db) == "table" and H.db.damageMeter
    if type(c) ~= "table" or c.enabled == false then return nil end
    local bg, tc = c.bgColor or { r = 0.04, g = 0.04, b = 0.05 }, c.titleColor or { r = 0.08, g = 0.08, b = 0.09 }
    local ta = (c.titleAlpha or -1) >= 0 and c.titleAlpha or math.min(1, (c.bgAlpha or 0.75) + 0.15)
    local a = type(H.ACCENT) == "table" and H.ACCENT or A
    return {
        kind = "HUF", frames = function(i) return rawget(_G, i == 1 and "HUF_DamageMeter" or ("HUF_DamageMeter" .. i)) end,
        hdrH = c.titleHeight or 20,
        hdr = { tc.r or 0, tc.g or 0, tc.b or 0, ta },
        bg = { bg.r or 0, bg.g or 0, bg.b or 0, c.bgAlpha or 0.75 },
        title = { 1, 1, 1 },
        line = c.titleLine ~= false and { a[1], a[2], a[3], 0.9 } or nil,
        border = c.windowBorder ~= false and { 0.15, 0.15, 0.17, 1 } or nil,
        rowSize = c.fontSize or 12, titleSize = c.titleSize or 11,
        Font = function(fs, size)
            return H.ApplyFont and pcall(H.ApplyFont, fs, c.font, size, c.outline) or false
        end,
    }
end

local function EuiMeter()
    local d = rawget(_G, "_EDM_DB")
    local dm = type(d) == "table" and type(d.profile) == "table" and d.profile.dm
    if type(dm) ~= "table" then return nil end   -- (only made while EllesmereUIDamageMeters is on)
    local eui = rawget(_G, "EllesmereUI")
    local reg = type(eui) == "table" and eui._ModuleNS
    local ns = type(reg) == "table" and reg.EllesmereUIDamageMeters or nil
    local hc = dm.hdrBgColor
    local m = {
        kind = "EUI", frames = function(i) return rawget(_G, "EllesmereUIDMFrame" .. i) end,
        hdrH = dm.hdrHeight or 22,
        hdr = { hc and hc.r or 0x1B / 255, hc and hc.g or 0x1B / 255, hc and hc.b or 0x1B / 255, dm.hdrBgAlpha or 1 },
        bg = { dm.bgR or 0, dm.bgG or 0, dm.bgB or 0, dm.bgAlpha or 0.75 },
        title = { 1, 1, 1 },
        rowSize = dm.fontSize or 11, titleSize = dm.hdrFontSize or 11,
    }
    if ns and ns.DMPaintHeaderBg then m.paintHdr = function(t, c) return pcall(ns.DMPaintHeaderBg, t, c[1], c[2], c[3], c[4]) end end
    if ns and ns.DMPaintWindowBg then m.paintBg = function(t, c) return pcall(ns.DMPaintWindowBg, t, c[1], c[2], c[3], c[4], true, dm.bgTexture) end end
    if dm.hdrTextUseAccent ~= false and ns and ns.DMTitleRGB then
        local ok, r, g, b = pcall(ns.DMTitleRGB)
        if ok and r then m.title = { r, g, b } end
    elseif type(dm.hdrTextColor) == "table" then
        m.title = { dm.hdrTextColor.r or 1, dm.hdrTextColor.g or 1, dm.hdrTextColor.b or 1 }
    end
    m.Font = function(fs, size)
        if type(eui) ~= "table" then return false end
        local ok, path = pcall(eui.GetFontPath, "damageMeters")
        if not ok or type(path) ~= "string" then return false end
        local ok2, flags = pcall(eui.GetFontOutlineFlag, "damageMeters")
        return pcall(fs.SetFont, fs, path, size, (ok2 and type(flags) == "string") and flags or "")
    end
    return m
end

local function Meter() return HufMeter() or EuiMeter() end
local MAX_WINDOWS = 8
-- the meter's windows that are made and shown: { [i] = frame }
local function MeterWindows()
    local m, out = Meter(), {}
    if not m then return out end
    for i = 1, MAX_WINDOWS do
        local w = m.frames(i)
        if w and w.IsShown and w:IsShown() then out[i] = w end
    end
    return out
end
-- the window it docks to (made, even if hidden right now)
local function MeterFrame()
    local m = Meter()
    return m and m.frames(DB().liveDockWin or 1) or nil
end
function Live.MeterLoaded() return Meter() ~= nil end
local function MeterLook() return DB().liveLook == "METER" and Meter() or nil end
local SIDES = { ABOVE = true, BELOW = true, LEFT = true, RIGHT = true }
local function DockWanted() return SIDES[DB().liveDock] == true end
local function Docked() return DockWanted() and MeterFrame() ~= nil end
local function Wide() return DB().liveDock == "ABOVE" or DB().liveDock == "BELOW" end   -- the window's width
Live.LiveMeterLook, Live.LiveDocked = MeterLook, Docked



---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
-- the rows' font size: the meter's in its look, else ours
local function Size()
    local m = MeterLook()
    if m then return m.rowSize end
    return DB().liveSize or 10
end
-- title: the header's size in the meter look
local function Font(fs, scale, title)
    local m = MeterLook()
    if m and m.Font(fs, title and m.titleSize or math.floor(Size() * (scale or 1) + 0.5)) then return end
    ns.ApplyFont(fs, DB().liveFont or "Friz Quadrata", math.floor((DB().liveSize or 10) * (scale or 1) + 0.5), "OUTLINE")
end

-- a frame's edges in the tracker's coordinates (frames may have another scale)
local function Box(w)
    local l, r, t, b = w:GetLeft(), w:GetRight(), w:GetTop(), w:GetBottom()
    if not (l and r and t and b) then return nil end
    local k = (w:GetEffectiveScale() or 1) / (f:GetEffectiveScale() or 1)
    return { l = l * k, r = r * k, t = t * k, b = b * k }
end

-- where it was let go: the meter window edge it is closest to (within SNAP px), as
-- side, window index; nil when no window is that close
local SNAP = 30
function Live.LiveSnap()
    if not f then return nil end
    local me = Box(f)
    if not me then return nil end
    local bestD, bestSide, bestWin
    local function Try(d, side, i)
        if d <= SNAP and (not bestD or d < bestD) then bestD, bestSide, bestWin = d, side, i end
    end
    for i, w in pairs(MeterWindows()) do
        local b = Box(w)
        if b then
            local overlapX = math.min(me.r, b.r) - math.max(me.l, b.l) > 10
            local overlapY = math.min(me.t, b.t) - math.max(me.b, b.b) > 10
            if overlapX then
                Try(math.abs(me.b - b.t), "ABOVE", i)
                Try(math.abs(me.t - b.b), "BELOW", i)
            end
            if overlapY then
                Try(math.abs(me.r - b.l), "LEFT", i)
                Try(math.abs(me.l - b.r), "RIGHT", i)
            end
        end
    end
    -- beside a window, with another meter window under the spot it was let go: on top of
    -- that one instead (its width, filled up to the first one's top: the free slot)
    if bestSide == "LEFT" or bestSide == "RIGHT" then
        local under, underTop
        for i, w in pairs(MeterWindows()) do
            local b = i ~= bestWin and Box(w)
            if b and math.min(me.r, b.r) - math.max(me.l, b.l) > 10 and b.t <= me.t + SNAP
                and (not underTop or b.t > underTop) then
                under, underTop = i, b.t
            end
        end
        if under then return "ABOVE", under end
    end
    return bestSide, bestWin
end

-- the window grows with its lists: always held by its upper or its lower edge
local function SavePoint()
    local point, _, relPoint, x, y = f:GetPoint()
    if not (point:find("TOP") or point:find("BOTTOM")) and f:GetLeft() and f:GetTop() then
        point, relPoint, x, y = "TOPLEFT", "BOTTOMLEFT", f:GetLeft(), f:GetTop()
    end
    DB().livePoint = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) }
end


local function Clock(sec)
    sec = math.max(0, math.floor(sec or 0))
    return ("%02d:%02d:%02d"):format(math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
end
local function Num(n)
    local s, k = ("%.0f"):format(math.abs(n)), nil
    repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
    return (n < 0 and "-" or "") .. s
end
-- "GG.SS": gold, then silver
local function GS(copper)
    local c = math.floor(math.abs(copper))
    return (copper < 0 and "-" or "") .. ("%d.%02d"):format(math.floor(c / 10000), math.floor(c / 100) % 100)
end
local function Money(copper) return (copper < 0 and "-" or "") .. Data.Money(math.abs(copper)) end

-- money of the lists in the setting "Show money as", as pieces: { text, " " (a gap) or
-- { icon = "Gold" }, ... }.
-- Gold and silver; exact: copper too
local function Coins(copper, exact)
    copper = math.floor(copper + 0.5)
    local style, out = Data.Get("money"), {}
    if copper < 0 then out[1], copper = "-", -copper end
    local function Unit(n, letter, icon)
        if #out > 0 and out[#out] ~= "-" then out[#out + 1] = " " end
        out[#out + 1] = style == "COINS" and tostring(n) or n .. letter
        if style == "COINS" then out[#out + 1] = { icon = icon } end
    end
    local g, sv, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local onlyGold = g > 0 and style == "GOLD" and not exact
    if g > 0 then Unit(g, "g", "Gold") end
    if sv > 0 and not onlyGold then Unit(sv, "s", "Silver") end
    if exact and (c > 0 or g + sv == 0) then Unit(c, "c", "Copper") end
    if not exact and g + sv == 0 then Unit(c > 0 and "<1" or 0, "s", "Silver") end
    return out
end
-- the pieces as one text (tooltips)
local function CoinText(copper, exact)
    local out = Coins(copper, exact)
    for i, p in ipairs(out) do if type(p) == "table" then out[i] = ("|TInterface\\MoneyFrame\\UI-%sIcon:0|t"):format(p.icon) end end
    return table.concat(out)
end
-- the pieces at the right edge of a row, each a text or texture of its own: icons inside a text
-- are drawn wider than the text's measured width, so the text ran over the window's edge.
-- Returns their width
local function PutValue(r, pieces)
    r.texts, r.coins = r.texts or {}, r.coins or {}
    local texts, coins, used, gap, last = 0, 0, 0, 0, nil
    for i = #pieces, 1, -1 do
        local p, w = pieces[i], nil
        if p == " " then gap = gap + math.floor(Size() * 0.4 + 0.5)   -- (a text of spaces has no reliable width)
        elseif type(p) == "table" then
            coins = coins + 1
            w = r.coins[coins] or r:CreateTexture(nil, "ARTWORK")
            r.coins[coins] = w
            w:SetTexture("Interface\\MoneyFrame\\UI-" .. p.icon .. "Icon")
            w:SetSize(Size(), Size())
            used = used + Size()
        else
            texts = texts + 1
            w = r.texts[texts]
            if not w then
                w = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                w:SetWordWrap(false)
                r.texts[texts] = w
            end
            Font(w)
            w:SetText(p)
            used = used + (w:GetStringWidth() or 0)
        end
        if w then
            w:ClearAllPoints()
            if last then w:SetPoint("RIGHT", last, "LEFT", -gap, 0) else w:SetPoint("RIGHT") end
            w:Show()
            last, used, gap = w, used + gap, 0
        end
    end
    for i = texts + 1, #r.texts do r.texts[i]:Hide() end
    for i = coins + 1, #r.coins do r.coins[i]:Hide() end
    return used
end

local function Tab() return DB().liveTab end
local function Extended() return DB().liveTab == "SIMPLE" and DB().liveView == "EXTENDED" end
local function ShowRep() return DB().liveXPRep == "REP" end
-- the rows of a tab, top to bottom; a number: a line of the list
local shownList = {}
local function RowIds()
    if TabList() then
        local ids = Tab() == "LOOT" and { "loothead", "goldraw" } or { "killhead", "kills" }
        for i = 1, math.min(#shownList, DB().liveItems) do ids[#ids + 1] = i end
        if #shownList == 0 then ids[3] = "none" end
        return ids
    end
    if not Extended() then return { "session", "xp", "xph", "gold", "goldh" } end
    return { "session", "combat", "kills", "quests", "xp", "xph", "xpq", "gold", "goldh", "goldraw", "items", "greys", "commons", "rares", "epics" }
end
local MAX_LINES = 20
local MAX_ROWS = 2 + MAX_LINES
local PAIRS = { greys = { "Greys", "greyV" }, commons = { "Whites & Greens", "commonV" }, rares = { "Rares", "rareV" }, epics = { "Epics", "epicV" } }

-- label, value of a row: a text or pieces (t: the summary)
local function RowText(id, t)
    if id == "session" then return "Session", Clock(t.dur) end
    if id == "combat" then return "in Combat", Clock(t.fight) end
    if id == "kills" then return "Kills", Extended() and ("%s (%s elites)"):format(Num(t.kills), Num(t.elites)) or Num(t.kills) end
    if id == "quests" then return "Quests", Num(t.quests) end
    if id == "loothead" then 
        local out = Coins(t.gold)
        for _, p in ipairs({ " ", " ", "\194\183", " ", " " }) do out[#out + 1] = p end
        for _, p in ipairs(t.dur >= 60 and Coins(t.gold / t.dur * 3600) or { "-" }) do out[#out + 1] = p end
        out[#out + 1] = "/h"
        return "", out
    end
    if id == "killhead" then return "", Num(t.xp) .. " XP  \194\183  " .. (t.dur >= 60 and Num(t.xp / t.dur * 3600) or "-") .. "/h" end
    if id == "none" then return Tab() == "LOOT" and "Nothing looted yet" or "Nothing killed yet", "" end
    if id == "xph" then
        local sum = ShowRep() and t.rep or t.xp
        return ShowRep() and "Rep / Hr" or "XP / Hr", t.dur >= 60 and Num(sum / t.dur * 3600) or "-"
    end
    if id == "xp" then return ShowRep() and "Rep" or "XP", Num(ShowRep() and t.rep or t.xp) end
    if id == "xpq" then return ShowRep() and "Rep from Quests" or "XP from Quests", Num(ShowRep() and t.repQ or t.xpQ) end
    if id == "gold" then return "Gold", GS(t.gold) end
    if id == "goldh" then return "Gold / Hr", t.dur >= 60 and GS(t.gold / t.dur * 3600) or "-" end
    if id == "goldraw" and Tab() == "LOOT" then return "Raw gold", Coins(t.coins) end
    if id == "goldraw" then return "Gold (raw)", GS(t.coins) end
    if id == "items" then return "Items", Num(t.items) end
    local p = PAIRS[id]
    return p[1], Num(t[id]) .. " / " .. GS(t[p[2]])
end

local function RowTip(id)
    local t = Summary()
    local function Line(a, b) GameTooltip:AddDoubleLine(a, b, 1, 1, 1, 1, 1, 1) end
    local function Text(text, grey) local c = grey and 0.7 or 1 GameTooltip:AddLine(text, c, c, c, true) end
    if type(id) == "number" then
        local e = shownList[id]
        if not e then return end
        if Tab() == "LOOT" then
            if not (e.id and pcall(GameTooltip.SetHyperlink, GameTooltip, Ledger.ItemString(e.id, e.n))) then GameTooltip:AddLine(e.n or "?", 1, 1, 1) end
            GameTooltip:AddLine(" ")
            Line("Looted", Num(e.a))
            if e.a > 0 then Line("Worth each", CoinText(e.v / e.a, true)) end
            Line("Worth", CoinText(e.v, true))
        else
            GameTooltip:AddLine(e.key, A[1], A[2], A[3])
            Line("Kills", Num(e.a))
            Line("XP", Num(e.v))
        end
        return
    end
    if id == "none" then return end
    GameTooltip:AddLine(id == "loothead" and "Gold" or id == "killhead" and "XP" or (RowText(id, t)), A[1], A[2], A[3])
    if id == "session" then
        Text("Since " .. date("%H:%M:%S", session.since))
        local names = {}
        for i, key in ipairs(t.chars) do names[i] = ns.ShownName(key) end
        table.sort(names)
        Text("Counts: " .. table.concat(names, ", "))
        if outsiders and DB().liveTeam ~= false then Text("Someone outside the team is in the group: only this character.", true) end
        Text("A session starts at login, /reload, and with the arrow button at the top.", true)
    elseif id == "combat" then Text("Time this character was in combat.")
    elseif id == "kills" then Text("NPCs killed by this character or its group. The group's kills count once.")
    elseif id == "quests" then Text("Quests turned in. One the team turned in together counts once.")
    elseif id == "xp" or id == "xpq" or id == "xph" or id == "killhead" then
        local all, kills, quests = t.xp, t.xpK, t.xpQ
        if ShowRep() and id ~= "killhead" then all, kills, quests = t.rep, t.repK, t.repQ end
        Line("from kills", Num(kills))
        Line("from quests", Num(quests))
        Line("other", Num(all - kills - quests))
        if t.dur >= 60 then Line("per hour", Num(all / t.dur * 3600)) end
        if #t.chars > 1 and (id == "killhead" or not ShowRep()) then Text("Only this character's XP, not the team's.", true) end
        if id ~= "killhead" then Text("Click: show " .. (ShowRep() and "experience" or "reputation") .. ".", true) end
    elseif id == "gold" or id == "goldh" or id == "loothead" then
        Line("coins looted", Money(t.coins))
        Line("quest rewards", Money(t.goldQ))
        if t.goldO ~= 0 then Line("trades and mail (not from the team)", Money(t.goldO)) end
        Line("items' worth", Money(t.itemV))
        if t.dur >= 60 then Line("per hour", Money(math.floor(t.gold / t.dur * 3600))) end
        Text("Items count when they are looted: greys with their vendor price, others with Auctionator's price if it is higher. So selling them later isn't counted again.", true)
    elseif id == "goldraw" then Text("Only the coins looted: no quest rewards, no items.")
    elseif id == "items" then Text("Items looted, gathered, from chests and quest rewards.")
    elseif id == "greys" then Text("Grey items and their vendor price.")
    else Text("The items and their worth: Auctionator's price when they were looted if it is higher than the vendor's.") end
end

local function FlatButton(text, onClick, tipTitle, tipText)
    local b = CreateFrame("Button", nil, f)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0.06)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self)
        self.bg:SetColorTexture(A[1], A[2], A[3], 0.25)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(type(tipTitle) == "function" and tipTitle() or tipTitle)
        GameTooltip:AddLine(type(tipText) == "function" and tipText() or tipText, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self) self.bg:SetColorTexture(1, 1, 1, 0.06) GameTooltip:Hide() end)
    return b
end

local Layout

local function Build()
    f = CreateFrame("Frame", "MMTNextLiveStats", UIParent)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if not DB().liveLocked then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        -- let go next to a meter window: docked there; anywhere else: free
        local side, win = Live.LiveSnap()
        if side then
            DB().liveDock, DB().liveDockWin = side, win
        else
            if DockWanted() then DB().liveDock = "OFF" end
            SavePoint()
        end
        Live.UpdateLiveTracker()
        if ns.RefreshConfig then ns.RefreshConfig() end
    end)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.bg:SetColorTexture(0, 0, 0, 0.6)
    f.hdr = f:CreateTexture(nil, "BACKGROUND", nil, 1)   -- the meter look's header band
    f.hdr:Hide()
    f.line = f:CreateTexture(nil, "BORDER")
    f.line:SetPoint("TOPLEFT"); f.line:SetPoint("TOPRIGHT")
    f.line:SetHeight(1)
    f.line:SetColorTexture(A[1], A[2], A[3], 0.8)

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetTexture("Interface\\Icons\\INV_Misc_PocketWatch_01")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.title:SetText("MMT Live Statistics")
    f.title:SetTextColor(A[1], A[2], A[3])
    f.title:SetWordWrap(false)
    f.close = CreateFrame("Button", nil, f)
    f.close.text = f.close:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.close.text:SetPoint("CENTER")
    f.close.text:SetText("x")
    f.close.text:SetTextColor(0.6, 0.6, 0.6)
    f.close:SetScript("OnClick", function() Live.Show(false) end)
    f.close:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Hide MMT Live Statistics")
        GameTooltip:AddLine("Show it again in /mmtnext under Statistics & Data > Settings.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    f.close:SetScript("OnLeave", function(self) self.text:SetTextColor(0.6, 0.6, 0.6) GameTooltip:Hide() end)
    -- new session (left of the x), asks first
    f.new = CreateFrame("Button", nil, f)
    f.new.icon = f.new:CreateTexture(nil, "ARTWORK")
    f.new.icon:SetAllPoints()
    f.new.icon:SetTexture("Interface\\Buttons\\UI-RefreshButton")
    f.new.icon:SetVertexColor(0.6, 0.6, 0.6)
    f.new:SetScript("OnClick", function()
        if StaticPopupDialogs and StaticPopup_Show then
            StaticPopupDialogs.MMT_NEXT_NEW_SESSION = StaticPopupDialogs.MMT_NEXT_NEW_SESSION or {
                text = "Start a new session?\nThe counters go back to zero, the recorded data stays.",
                button1 = YES or "Yes", button2 = NO or "No",
                OnAccept = function() Live.NewSession() end,
                timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
            }
            StaticPopup_Show("MMT_NEXT_NEW_SESSION")
        else
            Live.NewSession()
        end
    end)
    f.new:SetScript("OnEnter", function(self)
        self.icon:SetVertexColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("New session")
        GameTooltip:AddLine("Sets the counters back to zero (asks first). The recorded data stays.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    f.new:SetScript("OnLeave", function(self) self.icon:SetVertexColor(0.6, 0.6, 0.6) GameTooltip:Hide() end)
    -- the line below the title
    f.sep = f:CreateTexture(nil, "BORDER")
    f.sep:SetHeight(1)
    f.sep:SetColorTexture(A[1], A[2], A[3], 0.45)

    -- the tabs
    f.tabs = {}
    for i, t in ipairs({ { "SIMPLE", "Simple" }, { "LOOT", "Loot" }, { "KILLS", "Kills" } }) do
        local b = CreateFrame("Button", nil, f)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("CENTER")
        b.text:SetText(t[2])
        b.under = b:CreateTexture(nil, "ARTWORK")
        b.under:SetPoint("BOTTOMLEFT", 4, 0); b.under:SetPoint("BOTTOMRIGHT", -4, 0)
        b.under:SetHeight(1)
        b.under:SetColorTexture(A[1], A[2], A[3], 1)
        function b:Paint(over)
            local on = Tab() == t[1]
            self.under:SetShown(on)
            local c = (on or over) and 1 or 0.6
            self.text:SetTextColor(c, c, c)
        end
        b:SetScript("OnClick", function()
            if Tab() == t[1] then return end
            DB().liveTab = t[1]
            askedAt = nil   -- (the team's list)
            Ask()
            Live.RedrawLiveTracker(true, true)
        end)
        b:SetScript("OnEnter", function(self) self:Paint(true) end)
        b:SetScript("OnLeave", function(self) self:Paint() end)
        f.tabs[i] = b
    end

    -- the Live Feed (at the right of the tabs)
    f.details = FlatButton("Details", function() Next.ShowSession() end,
        "Details", "Opens the Live Feed: every item, coin, experience and reputation, when it came and from where.")
    -- the loot data of the team (TeamDrops.lua), at the left of the first row of the tab Loot
    f.sync = FlatButton("Sync now", function() Ledger.TeamDrops.Sync() end, "Sync the team's loot data", function()
        return "Every team member online gets the kills and loot the others recorded, for the drop chances in the tooltip and the loot tables. It doesn't change this window.\n\n|cff999999"
            .. Ledger.TeamDrops.State() .. "|r"
    end)
    f.sync:SetFrameLevel(f:GetFrameLevel() + 10)   -- (above the row)
    f.sync:Hide()

    rows = {}
    for i = 1, MAX_ROWS do
        local r = CreateFrame("Button", nil, f)
        r.l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.v = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.l:SetJustifyH("LEFT")
        r.l:SetTextColor(0.75, 0.75, 0.75)
        r.l:SetWordWrap(false)
        r.v:SetJustifyH("RIGHT")
        r.v:SetWordWrap(false)
        r.v:SetPoint("RIGHT")
        -- a line of a list: icon, name, count
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetPoint("LEFT")
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.n = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.n:SetPoint("LEFT", r.l, "RIGHT", 3, 0)
        r.n:SetTextColor(0.6, 0.6, 0.6)
        r:RegisterForClicks("LeftButtonUp")
        r:SetScript("OnClick", function(self)
            if self.id == "xp" or self.id == "xpq" or self.id == "xph" then
                DB().liveXPRep = ShowRep() and "XP" or "REP"
                Live.RedrawLiveTracker(true)
                if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
            end
        end)
        r:SetScript("OnEnter", function(self)
            if self.id == "none" then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            RowTip(self.id)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        -- dragging a row moves the window
        r:RegisterForDrag("LeftButton")
        r:SetScript("OnDragStart", function() f:GetScript("OnDragStart")(f) end)
        r:SetScript("OnDragStop", function() f:GetScript("OnDragStop")(f) end)
        rows[i] = r
    end
    f:Hide()
end

-- docked with liveFill: the height that lines it up with the window beside its own
-- (above: up to the highest top of a window beside it; below: down to the lowest bottom;
-- left / right: its window's height); nil = no such window
local function FillHeight()
    if not (DB().liveFill ~= false and Docked()) then return nil end
    local own = Box(MeterFrame())
    if not own then return nil end
    local side = DB().liveDock
    if side == "LEFT" or side == "RIGHT" then
        -- its window's height, but never over a meter window below it in its column
        local width = f:GetWidth() or 0
        local l = side == "RIGHT" and own.r + 1 or own.l - 1 - width
        local r = l + width
        local floor = own.b
        for _, w in pairs(MeterWindows()) do
            local b = w ~= MeterFrame() and Box(w)
            if b and math.min(r, b.r) - math.max(l, b.l) > 10 and b.t <= own.t then floor = math.max(floor, b.t + 1) end
        end
        return math.max(0, own.t - floor)
    end
    local best
    for _, w in pairs(MeterWindows()) do
        local b = w ~= MeterFrame() and Box(w)
        -- beside it: no horizontal overlap with its window
        if b and (b.l >= own.r - 2 or b.r <= own.l + 2) then
            if side == "ABOVE" and b.t > own.t + 2 then best = math.max(best or 0, b.t - own.t - 1) end
            if side == "BELOW" and b.b < own.b - 2 then best = math.max(best or 0, own.b - b.b - 1) end
        end
    end
    return best
end
Live.LiveFillHeight = FillHeight

-- an edge around the window (the meter look of HUF's meter)
local function Edges()
    if f.edges then return f.edges end
    f.edges = {}
    for i, pts in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local t = f:CreateTexture(nil, "BORDER", nil, 2)
        t:SetPoint(pts[1]); t:SetPoint(pts[2])
        if i <= 2 then t:SetHeight(1) else t:SetWidth(1) end
        f.edges[i] = t
    end
    return f.edges
end

-- the look: MMT's (black, accent line and title) or the damage meter's
local function Paint()
    local m = MeterLook()
    local hdrH = m and m.hdrH or 0
    f.icon:SetShown(not m)
    f.hdr:SetShown(m and true or false)
    f.bg:ClearAllPoints()
    f.bg:SetPoint("TOPLEFT", 0, -hdrH)
    f.bg:SetPoint("BOTTOMRIGHT")
    if f.edges or (m and m.border) then
        for _, t in ipairs(Edges()) do
            t:SetShown(m and m.border and true or false)
            if m and m.border then t:SetColorTexture(m.border[1], m.border[2], m.border[3], m.border[4]) end
        end
    end
    f.line:ClearAllPoints()
    if not m then
        -- (back from the meter's paint: plain again)
        f.bg:SetVertexColor(1, 1, 1, 1)
        f.bg:SetTexCoord(0, 1, 0, 1)
        f.bg:SetColorTexture(0, 0, 0, 0.6)
        f.line:SetPoint("TOPLEFT"); f.line:SetPoint("TOPRIGHT")
        f.line:SetColorTexture(A[1], A[2], A[3], 0.8)
        f.line:Show()
        f.title:SetTextColor(A[1], A[2], A[3])
        return 0
    end
    f.hdr:ClearAllPoints()
    f.hdr:SetPoint("TOPLEFT"); f.hdr:SetPoint("TOPRIGHT")
    f.hdr:SetHeight(hdrH)
    if not (m.paintHdr and m.paintHdr(f.hdr, m.hdr)) then f.hdr:SetColorTexture(m.hdr[1], m.hdr[2], m.hdr[3], m.hdr[4]) end
    if not (m.paintBg and m.paintBg(f.bg, m.bg)) then f.bg:SetColorTexture(m.bg[1], m.bg[2], m.bg[3], m.bg[4]) end
    -- the accent line under the band (HUF's "titleLine")
    if m.line then
        f.line:SetPoint("TOPLEFT", 0, -(hdrH - 1)); f.line:SetPoint("TOPRIGHT", 0, -(hdrH - 1))
        f.line:SetColorTexture(m.line[1], m.line[2], m.line[3], m.line[4])
    end
    f.line:SetShown(m.line and true or false)
    f.title:SetTextColor(m.title[1], m.title[2], m.title[3])
    return hdrH
end

-- places everything for the font size (and, docked, the meter's width); returns nothing

-- places everything for the font size, the view and (docked) the meter's width
local laying = false
local DoLayout
Layout = function()
    if laying or not f then return end
    laying = true
    local ok, err = pcall(DoLayout)
    laying = false
    if not ok then
        ns.Debug("live statistics layout: %s", tostring(err))
    end
end
DoLayout = function()
    local size = Size()
    local h = size + 3
    Font(f.title, 1, true)
    for _, r in ipairs(rows) do Font(r.l) Font(r.v) Font(r.n) end
    for _, b in ipairs(f.tabs) do Font(b.text) b:Paint() end
    Font(f.close.text)
    Font(f.details.text, 0.9)
    Font(f.sync.text, 0.9)
    local hdrH = Paint()

    local width = math.floor(size * 26)   -- (the same in all tabs)
    if Docked() and Wide() then
        local meter = MeterFrame()
        local mw = (meter:GetWidth() or 0) * (meter:GetEffectiveScale() or 1) / (f:GetEffectiveScale() or 1)
        if mw > 40 then width = mw end
    end
    f.icon:SetSize(size + 2, size + 2)
    f.icon:ClearAllPoints()
    f.icon:SetPoint("TOPLEFT", PAD, -PAD)
    f.title:ClearAllPoints()
    f.close:SetSize(h, h)
    f.close:ClearAllPoints()
    local y
    if hdrH > 0 then
        -- the meter's header: title at the left of the band, x at its right
        f.title:SetPoint("LEFT", f, "TOPLEFT", 6, -hdrH / 2)
        f.close:SetPoint("RIGHT", f, "TOPRIGHT", -2, -hdrH / 2)
        y = -hdrH - 4
        f.sep:Hide()   -- (the meter's header band sets the title apart)
    else
        f.title:SetPoint("LEFT", f.icon, "RIGHT", 4, 0)
        f.close:SetPoint("TOPRIGHT", -2, -PAD + 2)
        y = -PAD - (size + 2) - 3
        f.sep:ClearAllPoints()
        f.sep:SetPoint("TOPLEFT", PAD, y)
        f.sep:SetPoint("TOPRIGHT", -PAD, y)
        f.sep:Show()
        y = y - 4
    end
    f.new:SetSize(h - 3, h - 3)
    f.new:ClearAllPoints()
    f.new:SetPoint("RIGHT", f.close, "LEFT", -1, 0)
    f.title:SetPoint("RIGHT", f.new, "LEFT", -2, 0)
    f.title:SetJustifyH("LEFT")

    -- the tabs under the title, "Details" at their right
    local tabW = (width - PAD * 2) / (#f.tabs + 1)
    for i, b in ipairs(f.tabs) do
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", PAD + (i - 1) * tabW, y)
        b:SetSize(tabW, h + 2)
    end
    f.details:ClearAllPoints()
    f.details:SetPoint("TOPRIGHT", -PAD, y)
    f.details:SetSize(tabW, h + 2)
    y = y - (h + 2) - 4

    local ids = RowIds()
    f.rowCount = #ids
    for i, r in ipairs(rows) do
        r:ClearAllPoints()
        r.id = ids[i]
        if r.id then
            r:SetPoint("TOPLEFT", PAD, y)
            r:SetPoint("TOPRIGHT", -PAD, y)
            r:SetHeight(h)
            r.width = width - PAD * 2
            local line, head = type(r.id) == "number", r.id == "loothead" or r.id == "killhead" or r.id == "none"
            local icon = line and Tab() == "LOOT"
            r.icon:SetShown(icon)
            r.icon:SetSize(size + 1, size + 1)
            r.n:SetShown(line)
            r.l:ClearAllPoints()
            r.l:SetPoint("LEFT", icon and size + 5 or 0, 0)
            r.indent = icon and size + 5 or 0
            if line then r.v:SetWidth(0)   -- (each line: LineText)
            elseif head then
                r.l:SetWidth(r.id == "none" and r.width or 1)
                r.v:SetWidth(r.id == "none" and 1 or r.width)
            else
                r.l:SetWidth(math.floor(r.width * 0.48))
                r.v:SetWidth(math.floor(r.width * 0.52))
            end
            r:Show()
            y = y - h
        else
            r:Hide()
        end
    end
    y = y - PAD
    local fill = FillHeight()
    f.fillH = fill
    local height = math.max(-y, fill or 0)
    if Docked() and Wide() then f:SetHeight(height) else f:SetSize(width, height) end
end


-- a line of a list: the name gets what the count and the value leave
local function LineText(r, countW)
    local e = shownList[r.id]
    if not e then return end
    local loot = Tab() == "LOOT"
    r.v:SetText("")
    local used = PutValue(r, loot and Coins(e.v) or { e.v > 0 and Num(e.v) or "" })
    -- Loot: "18x [Gromsblood]", the counts in a column of their own; Kills: "Boar x12"
    r.n:ClearAllPoints()
    r.l:ClearAllPoints()
    if loot then
        r.n:SetPoint("LEFT", r.indent, 0)
        r.n:SetWidth(countW)
        r.n:SetJustifyH("RIGHT")
        r.l:SetPoint("LEFT", r.indent + countW + 4, 0)
    else
        r.l:SetPoint("LEFT", r.indent, 0)
        r.n:SetPoint("LEFT", r.l, "RIGHT", 3, 0)
        r.n:SetWidth(0)
    end
    r.n:SetText(loot and Num(e.a) .. "x" or "x" .. Num(e.a))
    local name = e.n or e.key
    if loot then
        local info = C_Item and C_Item.GetItemInfo
        if not (e.n and e.q) and info and e.id then
            local n, _, q = ns.Safe(info, e.id)
            name, e.q = e.n or n or "Item " .. e.id, e.q or q
        end
        local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.q or 1]
        r.l:SetTextColor(c and c.r or 1, c and c.g or 1, c and c.b or 1)
        r.icon:SetTexture(e.id and ns.Safe(C_Item and C_Item.GetItemIconByID or GetItemIcon, e.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
    else r.l:SetTextColor(1, 1, 1) end
    r.l:SetWidth(0)
    r.l:SetText(loot and "[" .. name .. "]" or name)
    local room = r.width - r.indent - used - (loot and countW or r.n:GetStringWidth() or 0) - 9
    r.l:SetWidth(math.max(10, math.min((r.l:GetStringWidth() or 0) + 1, room)))
end

-- "Sync now" on the row r, whose value takes `used`: not where it would cover it (a narrow meter)
local function PutSync(r, used)
    local w = r and Size() * 6 or 0
    f.sync:SetShown(r ~= nil and used + w + 6 <= r.width)
    if not r then return end
    local _, busy = Ledger.TeamDrops.State()
    f.sync.text:SetText(busy and "Syncing ..." or "Sync now")
    local c = busy and 0.5 or 1
    f.sync.text:SetTextColor(c, c, c)
    f.sync:ClearAllPoints()
    f.sync:SetPoint("LEFT", r, "LEFT")
    f.sync:SetSize(w, Size() + 3)
end
ns.Listen("TEAM_DROPS", function() Live.RedrawLiveTracker(true) end)

local lastDraw = 0
-- layout: another tab, everything is placed again
function Live.RedrawLiveTracker(now, layout)
    if not (f and f:IsShown()) then return end
    if not now and GetTime() - lastDraw < 1 then return end
    lastDraw, Live.dirty = GetTime(), false
    local t = Summary()
    local which = TabList()
    shownList = which and List(which) or {}
    if layout or #RowIds() ~= f.rowCount then Layout() end
    f.title:SetText("MMT Live Statistics" .. (#t.chars > 1 and " |cff999999(team)|r" or ""))
    local countW = 0   -- (the widest count of the list)
    if which == "I" then
        for _, r in ipairs(rows) do
            local e = type(r.id) == "number" and shownList[r.id]
            if e then
                r.n:SetWidth(0)
                r.n:SetText(Num(e.a) .. "x")
                countW = math.max(countW, math.ceil(r.n:GetStringWidth() or 0) + 1)
            end
        end
    end
    if which ~= "I" then PutSync() end
    for _, r in ipairs(rows) do
        if type(r.id) == "number" then LineText(r, countW)
        elseif r.id then
            local label, value = RowText(r.id, t)
            r.l:SetTextColor(0.75, 0.75, 0.75)
            r.l:SetText(label)
            r.v:SetText(type(value) == "string" and value or "")
            local used = PutValue(r, type(value) == "table" and value or {})
            if r.id == "loothead" then PutSync(r, used) end
        end
    end
end

-- shown or hidden by the setting (and with the module); placed on the meter when docked
local dockTries
function Live.UpdateLiveTracker()
    local want = DB().liveTracker and true or false
    if not want then
        if f then f:Hide() end
        return
    end
    if not f then Build() end
    f:ClearAllPoints()
    local meter = Docked() and MeterFrame()
    if meter then
        -- on the meter's window: above / below at its width (both edges anchored), beside it
        -- at its top; moved and resized with it
        local side = DB().liveDock
        if side == "ABOVE" then
            f:SetPoint("BOTTOMLEFT", meter, "TOPLEFT", 0, 1)
            f:SetPoint("BOTTOMRIGHT", meter, "TOPRIGHT", 0, 1)
        elseif side == "BELOW" then
            f:SetPoint("TOPLEFT", meter, "BOTTOMLEFT", 0, -1)
            f:SetPoint("TOPRIGHT", meter, "BOTTOMRIGHT", 0, -1)
        elseif side == "LEFT" then
            f:SetPoint("TOPRIGHT", meter, "TOPLEFT", -1, 0)
        else
            f:SetPoint("TOPLEFT", meter, "TOPRIGHT", 1, 0)
        end
        if f.followsMeter ~= meter then
            f.followsMeter = meter
            meter:HookScript("OnSizeChanged", function(self) if f:IsShown() and Docked() and MeterFrame() == self then Layout() end end)
            -- HUF dims its windows out of combat: the same for the tracker on it
            hooksecurefunc(meter, "SetAlpha", function(self, a) if Docked() and MeterFrame() == self then f:SetAlpha(a or 1) end end)
        end
        f:SetAlpha(meter:GetAlpha() or 1)
    else
        f:SetAlpha(1)
        local p = DB().livePoint or { "TOPLEFT", "TOPLEFT", 300, -200 }
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
        -- docking wanted, the meter's window not made yet (EllesmereUI builds it a moment after login)
        if DockWanted() and (dockTries or 0) < 10 then
            dockTries = (dockTries or 0) + 1
            C_Timer.After(3, Live.UpdateLiveTracker)
        end
    end
    f:Show()
    Layout()
    -- (a place saved before the lists: held in the middle, it would grow both ways)
    local p = DB().livePoint
    if not meter and type(p) == "table" and not (p[1]:find("TOP") or p[1]:find("BOTTOM")) and f:GetLeft() then
        SavePoint()
        p = DB().livePoint
        f:ClearAllPoints()
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    end
    Live.RedrawLiveTracker(true, true)
end



ns.On("PLAYER_ENTERING_WORLD", function() C_Timer.After(2, Live.UpdateLiveTracker) end)
C_Timer.NewTicker(1, function()
    if not (f and f:IsShown()) then return end
    Live.RedrawLiveTracker(true)   -- (the clocks)
    -- docked: the window beside it may have moved, been resized or hidden
    if Docked() and FillHeight() ~= f.fillH then Layout() end
end)
C_Timer.NewTicker(5, function() if f and f:IsShown() then Ask() end end)
C_Timer.NewTicker(15, Answer)

-- HUF's unlock mode moves it too, docked or not
ns.OnLogin(function()
    if not ns.HUFMover then return end
    ns.HUFMover("nextlivestats", "MMT Live Statistics (new)", function() return f end, function()
        local side, win = Live.LiveSnap()
        if side then DB().liveDock, DB().liveDockWin = side, win
        else
            if DockWanted() then DB().liveDock = "OFF" end
            SavePoint()
        end
        Live.UpdateLiveTracker()
    end, nil, nil, function()
        local p = DB().livePoint
        return { point = type(p) == "table" and { p[1], p[2], p[3], p[4] } or nil, dock = DB().liveDock, win = DB().liveDockWin }
    end, function(v)
        if type(v) ~= "table" then return end
        if type(v.point) == "table" and type(v.point[1]) == "string" then DB().livePoint = v.point end
        if type(v.dock) == "string" then DB().liveDock = v.dock end
        if v.win ~= nil then DB().liveDockWin = v.win end
        Live.UpdateLiveTracker()
    end)
end)

---------------------------------------------------------------------------
-- The tab "Settings" of "Statistics & Data"
---------------------------------------------------------------------------
Next.AddTab("stats", { key = "settings", title = "Settings", desc = "The live window, and how the data is shown.", build = function(b)
    local w = Kit.TileW(2)
    local function Bind(key) return Kit.Bind(DB, key, Live.UpdateLiveTracker) end
    local t, c = Kit.GroupTile(b, { title = "MMT Live Statistics", icon = "Interface\\Icons\\INV_Misc_PocketWatch_01", w = w })
    local on = function() return DB().liveTracker end
    c:Check("Show the live window", on, Live.Show, "A small window with what the running session brought: time, XP or reputation, gold per hour, and in its own tabs the items looted and the NPCs killed. It works with the settings window closed.")
    c:Depends(on)
    local get, set = Bind("liveTeam")
    c:Check("Count the whole team", get, set, "Adds up the team members in your group. With somebody else in the group it counts only this character.")
    get, set = Bind("liveView")
    c:Option({ label = "View in the Simple tab", choice = { get = get, set = set, list = { { value = "SIMPLE", text = "Simple" }, { value = "EXTENDED", text = "Extended" } } } })
    get, set = Bind("liveItems")
    c:Option({ label = "Lines in Loot and Kills", tip = "How many items or NPCs these tabs list at most.", number = { get = get, set = set, min = 5, max = MAX_LINES } })
    get, set = Bind("liveLocked")
    c:Check("Lock its position", get, set, "Unlocked, drag the window to move it.")
    local own = function() return not MeterLook(), "It has the look of the damage meter now." end
    get, set = Bind("liveFont")
    c:Option({ label = "Font", when = own, choice = { get = get, set = set, list = function()
        local l = {}
        for _, font in ipairs(ns.fonts) do l[#l + 1] = { value = font.name, text = font.name } end
        return l
    end } })
    get, set = Bind("liveSize")
    c:Option({ label = "Font size", when = own, number = { get = get, set = set, min = 8, max = 16 } })

    local t2, m = Kit.GroupTile(b, { title = "Damage meter", icon = "Interface\\Icons\\Ability_DualWield", w = w })
    m:Depends(function()
        if not on() then return false, "Only with the live window shown." end
        return Live.MeterLoaded(), "Needs HUF's damage meter, or EllesmereUI's."
    end)
    m:Check("Same look as the damage meter", function() return DB().liveLook == "METER" end, function(v) DB().liveLook = v and "METER" or "MMT" Live.UpdateLiveTracker() end,
        "Takes its title bar, background, edge and font.")
    get, set = Bind("liveDock")
    m:Option({ label = "Dock to it", tip = "Moves, resizes and fades with the meter. Or drag the live window next to a meter window and let go.", choice = { get = get, set = set, list = {
        { value = "OFF", text = "No" }, { value = "ABOVE", text = "Above" }, { value = "BELOW", text = "Below" }, { value = "LEFT", text = "Left" }, { value = "RIGHT", text = "Right" } } } })
    m:Depends(function() return DB().liveDock ~= "OFF", "Only while docked." end, true)
    get, set = Bind("liveDockWin")
    m:Option({ label = "Meter window", number = { get = get, set = set, min = 1, max = MAX_WINDOWS } })
    get, set = Bind("liveFill")
    m:Check("Fill the space", get, set, "Grows to line up with the meter window next to the one it is docked to.")

    local t3, d = Kit.GroupTile(b, { title = "Data", icon = "Interface\\Icons\\INV_Misc_Note_01", x = Kit.TileX(2, 2), w = w })
    d:Option({ label = "Show money as", choice = { get = function() return Data.Get("money") end, set = function(v) Data.Set("money", v) end,
        list = { { value = "SHORT", text = "5g 32s 1c" }, { value = "GOLD", text = "5g" }, { value = "COINS", text = "Coin icons" } } } })
    get, set = Kit.Bind(Next.StatsPick, "tipLoot")
    d:Check("Update tooltip with loot data", get, set, "Hovering over an NPC shows how often your team killed it (a kill made together counts once). From 15 kills on also its average money and the items it dropped most often, with their drop chance. Drop chances only count kills whose loot is recorded.")
    d:Depends(function() return Next.StatsPick().tipLoot, "Only with the loot data in the tooltip." end, true)
    get, set = Kit.Bind(Next.StatsPick, "tipItems")
    d:Option({ label = "Items shown", tip = "Money is always shown and doesn't count.", number = { get = get, set = set, min = 3, max = 10 } })
    d:Depends()
    d:Option({ label = "Loot data of the team", tip = "Gets the kills and loot the other accounts recorded, for the drop chances in the tooltip and the loot tables. One click syncs every team member online. The data is saved and stays as it is until the next sync. A kill made together counts once.",
        button = { text = "Sync now", width = 90, onClick = function() Ledger.TeamDrops.Sync() end } })
    d:Status(function() return "|cff999999" .. Ledger.TeamDrops.State() .. "|r" end)
    d:Note("What is recorded doesn't need any module. Single events are kept for 60 days, days and instance visits for 180 days, totals for good.")
    d:Status(function()
        local first
        for _, l in pairs(Ledger.Lifetime()) do
            local at = l.before and l.before.since or l.since
            if at and (not first or at < first) then first = at end
        end
        local text = first and "Recorded since " .. date("%Y-%m-%d", first) or "Nothing recorded yet"
        return text .. (Ledger.Importing() and "   |cffffcc33Older data is being read in ...|r" or "")
    end)

    local t4, i = Kit.GroupTile(b, { title = "Notices", icon = "Interface\\Icons\\INV_Misc_Bell_01", x = Kit.TileX(2, 2), w = w })
    local function Track(key, label, tip) i:Check(label, function() return Data.Get(key) ~= false end, function(v) Data.Set(key, v) end, tip) end
    Track("askSameInstance", "Ask if an instance is the same one", "Entering an instance again within 3 hours asks whether it is the same one as before. The answer counts for the visits and the hourly limit.")
    Track("instanceNotes", "Chat line when entering an instance", "How many instances this account entered in the last hour, and when the next one can be entered.")
    Track("craftCDAlert", "Alert when a craft cooldown is ready", "A chat line and a raid warning, once each time. The FTL leader's client shows it for the whole team, without one each client for its own character.")

    local t5, g = Kit.GroupTile(b, { title = "Combat log", icon = "Interface\\Icons\\INV_Scroll_03", w = w })
    local Log = ns.CombatLog
    g:Check("Combat log in instances (group leader only)", Log.On, Log.Set, "If enabled, MMT will enable the /combatlog on the leader while inside an instance and turn it off again when leaving.\n\nThe log does not provide inherent benefits for MMT ingame, but can help analyze issues with its data tracking in the aftermath (e.g. you can tell Claude to compare MMT data with the combatlog data).\n\nSpecifically useful for module creators.")
    g:Status(function()
        return Log.On() and Log.Advanced() == false and "|cffffcc33Advanced Combat Logging is off (game options, Network).|r" or ""
    end)
    Kit.Stack({ { t, t2, t5 }, { t3, t4 } })
end })
