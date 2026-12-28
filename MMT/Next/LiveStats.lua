-- MMT next: MMT Live Statistics - a small window with what the running session brought: of the
-- whole team while only team members are in the group, else of the character logged in. The
-- figures come from the ledger (Ledger.lua); its settings are the tab "Settings" of "Statistics
-- & Data" (MMTDB.next.live, account-wide). The old Statistics module has its own window.
--   Simple view:   Session, Kills, XP (or Rep: click it), Gold, Gold / Hr
--   Extended view: also in Combat, elites, Quests, XP / Rep from quests, raw gold, Items, Greys, ...
-- A session begins at login or /reload, and with the "New session" button.
--
-- The team: while the window is shown it asks the team members in the group for their sums:
--   LSQ:<since>            asked every minute; answered for 90 seconds, out of combat, when changed
--   LSD:<since>:<sums>     the sums (FIELDS, comma-separated)
-- Kills and quests are what one of them counted at most (everybody sees the group's kills), the
-- rest adds up.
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
    liveLook = "MMT", liveDock = "OFF", liveDockWin = 1, liveFill = true, liveTeam = true }
local function DB()
    MMTDB.next = MMTDB.next or {}
    local d = MMTDB.next.live
    if not d then
        d = {}
        MMTDB.next.live = d
        for k, v in pairs(DEFAULTS) do d[k] = v end
    end
    return d
end

---------------------------------------------------------------------------
-- The sums
---------------------------------------------------------------------------
local FIELDS = { "kills", "elites", "quests", "xp", "xpK", "xpQ", "rep", "repK", "repQ", "coins", "goldQ", "goldO", "items", "itemV",
    "greys", "greyV", "commons", "commonV", "rares", "rareV", "epics", "epicV" }
local MOST = { kills = true, elites = true, quests = true }
local LOOTED = { corpse = true, chest = true, gathered = true, container = true, loot = true }
local ELITE = { elite = true, boss = true, ["dungeon boss"] = true }
-- what an event counts for: { [field] = amount }
local function Counts(e)
    local a, o = e.a or 0, {}
    if e.k == "kill" then o.kills, o.elites = 1, ELITE[e.st or ""] and 1 or nil
    elseif e.k == "quest" and e.st == "turnin" then o.quests = 1
    elseif e.k == "xp" then
        o.xp = a
        if e.st == "kill" then o.xpK = a elseif e.st == "quest" then o.xpQ = a end
    elseif e.k == "rep" then
        o.rep = a
        if e.st == "kill" then o.repK = a elseif e.st == "quest" then o.repQ = a end
    elseif e.k == "money" and not e.tm then
        if LOOTED[e.st or ""] then o.coins = a
        elseif e.st == "quest" and a > 0 then o.goldQ = a
        elseif e.st == "trade" or e.st == "mail" then o.goldO = a end
    elseif e.k == "loot" and a > 0 and (LOOTED[e.st or ""] or e.st == "quest") then
        local worth = (e.q ~= 0 and e.ah or e.v or 0) * a
        o.items, o.itemV = a, worth
        if e.q == 0 then o.greys, o.greyV = a, worth
        elseif e.q == 3 then o.rares, o.rareV = a, worth
        elseif e.q == 4 then o.epics, o.epicV = a, worth
        else o.commons, o.commonV = a, worth end
    end
    return next(o) and o or nil
end
-- the sums of this character since a time, kept up to date with every event
local function Counter(since)
    local c = { since = since, made = time(), sum = {}, had = setmetatable({}, { __mode = "k" }) }
    for _, k in ipairs(FIELDS) do c.sum[k] = 0 end
    local me = ns.PlayerFull()
    local function Take(e, sign, o)
        for k, v in pairs(o or {}) do c.sum[k] = c.sum[k] + sign * v end
        c.changed = true
    end
    for _, e in ipairs(Ledger.Events(function(e) return e.c == me end, since)) do Take(e, 1, Counts(e)) end
    function c:Event(e)   -- (an event changed afterwards comes again: its old part goes first)
        if e.c ~= me or e.im or (e.t or 0) < self.since then return end
        if self.had[e] then Take(e, -1, self.had[e])
        elseif e.t < self.made then return end
        local o = Counts(e)
        self.had[e] = o or {}
        if o then Take(e, 1, o) end
    end
    return c
end

local session = { since = Ledger.sessionStart, combat = 0 }   -- seen[key] = in the group since, team[key] = its sums
local function Restart()
    session = { since = time(), combat = 0, fight = session.fight and time() or nil }
    session.seen, session.team = {}, {}
end
session.seen, session.team = {}, {}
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
            for i, k in ipairs(FIELDS) do t[k] = MOST[k] and math.max(t[k], s[i] or 0) or t[k] + (s[i] or 0) end
        end
    end
    t.gold = t.coins + t.goldQ + t.goldO + t.itemV
    return t
end

local askers = {}   -- [key] = { since, till, counter, sent }
local f, rows
local askedAt
local function Ask()
    local keys
    keys, outsiders = Group()
    if DB().liveTeam == false or outsiders then return end
    local all = not askedAt or GetTime() - askedAt >= 60
    for _, key in ipairs(keys) do
        local new = not session.seen[key]
        session.seen[key] = session.seen[key] or (time() - session.since < 30 and session.since or time())
        if (all or new) and ns.IsOnline(key) then ns.SendAddon("LSQ:" .. session.seen[key], "WHISPER", ns.WhisperTarget(key), "BULK") end
    end
    if all then askedAt = GetTime() end
end
local function Answer()
    if next(askers) == nil or Plain(ns.Safe(UnitAffectingCombat, "player")) ~= false then return end
    for key, a in pairs(askers) do
        if GetTime() > a.till then askers[key] = nil
        elseif a.counter.changed then
            a.counter.changed = false
            local out = {}
            for i, k in ipairs(FIELDS) do out[i] = ("%d"):format(a.counter.sum[k]) end
            ns.SendAddon("LSD:" .. a.since .. ":" .. table.concat(out, ","), "WHISPER", ns.WhisperTarget(key), "BULK")
        end
    end
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "LS" or ns.IsSelf(key) then return end
    local since = tonumber(text:match("^LSQ:(%d+)$"))
    if since then
        since = math.max(since, time() - 86400)
        local a = askers[key]
        if not a or a.since ~= since then a = { since = since, counter = Counter(since) } askers[key] = a a.counter.changed = true end
        a.till = GetTime() + 90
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

local function SavePoint()
    local point, _, relPoint, x, y = f:GetPoint()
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

local function Extended() return DB().liveView == "EXTENDED" end
local function ShowRep() return DB().liveXPRep == "REP" end
-- the rows of a view, top to bottom
local function RowIds()
    if not Extended() then return { "session", "kills", "xp", "gold", "goldh" } end
    return { "session", "combat", "kills", "quests", "xp", "xpq", "gold", "goldh", "goldraw", "items", "greys", "commons", "rares", "epics" }
end
local MAX_ROWS = 14
local PAIRS = { greys = { "Greys", "greyV" }, commons = { "Whites & Greens", "commonV" }, rares = { "Rares", "rareV" }, epics = { "Epics", "epicV" } }

-- label, value of a row (t: the summary)
local function RowText(id, t)
    if id == "session" then return "Session", Clock(t.dur) end
    if id == "combat" then return "in Combat", Clock(t.fight) end
    if id == "kills" then return "Kills", Extended() and ("%s (%s elites)"):format(Num(t.kills), Num(t.elites)) or Num(t.kills) end
    if id == "quests" then return "Quests", Num(t.quests) end
    if id == "xp" then return ShowRep() and "Rep" or "XP", Num(ShowRep() and t.rep or t.xp) end
    if id == "xpq" then return ShowRep() and "Rep from Quests" or "XP from Quests", Num(ShowRep() and t.repQ or t.xpQ) end
    if id == "gold" then return "Gold", GS(t.gold) end
    if id == "goldh" then return "Gold / Hr", t.dur >= 60 and GS(t.gold / t.dur * 3600) or "-" end
    if id == "goldraw" then return "Gold (raw)", GS(t.coins) end
    if id == "items" then return "Items", Num(t.items) end
    local p = PAIRS[id]
    return p[1], Num(t[id]) .. " / " .. GS(t[p[2]])
end

local function RowTip(id)
    local t = Summary()
    local function Line(a, b) GameTooltip:AddDoubleLine(a, b, 1, 1, 1, 1, 1, 1) end
    local function Text(text, grey) local c = grey and 0.7 or 1 GameTooltip:AddLine(text, c, c, c, true) end
    GameTooltip:AddLine(RowText(id, t), A[1], A[2], A[3])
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
    elseif id == "xp" or id == "xpq" then
        local all, kills, quests = t.xp, t.xpK, t.xpQ
        if ShowRep() then all, kills, quests = t.rep, t.repK, t.repQ end
        Line("from kills", Num(kills))
        Line("from quests", Num(quests))
        Line("other", Num(all - kills - quests))
        if t.dur >= 60 then Line("per hour", Num(all / t.dur * 3600)) end
        Text("Click: show " .. (ShowRep() and "experience" or "reputation") .. ".", true)
    elseif id == "gold" or id == "goldh" then
        Line("coins looted", Money(t.coins))
        Line("quest rewards", Money(t.goldQ))
        if t.goldO ~= 0 then Line("trades and mail (not from the team)", Money(t.goldO)) end
        Line("items' worth", Money(t.itemV))
        if t.dur >= 60 then Line("per hour", Money(math.floor(t.gold / t.dur * 3600))) end
        Text("Items count when they are looted: greys with their vendor price, others with Auctionator's price (else the vendor price). So selling them later isn't counted again.", true)
    elseif id == "goldraw" then Text("Only the coins looted: no quest rewards, no items.")
    elseif id == "items" then Text("Items looted, gathered, from chests and quest rewards.")
    elseif id == "greys" then Text("Grey items and their vendor price.")
    else Text("The items and their worth: Auctionator's price when they were looted, else the vendor price.") end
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

    -- simple / extended view, Session Details
    f.view = FlatButton("", function()
        DB().liveView = Extended() and "SIMPLE" or "EXTENDED"
        Layout()
        Live.RedrawLiveTracker(true)
    end, function() return Extended() and "Simple view" or "Extended view" end,
        function() return Extended() and "Session, kills, XP (or reputation) and gold." or
            "Also time in combat, elites, quests, XP / reputation from quests, items, greys, rares and epics with their worth." end)
    f.details = FlatButton("Details", function() Next.ShowSession() end,
        "Details", "Opens the Live Feed: every item, coin, experience and reputation, when it came and from where.")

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
        r.l:SetPoint("LEFT")
        r.v:SetPoint("RIGHT")
        r:RegisterForClicks("LeftButtonUp")
        r:SetScript("OnClick", function(self)
            if self.id == "xp" or self.id == "xpq" then
                DB().liveXPRep = ShowRep() and "XP" or "REP"
                Live.RedrawLiveTracker(true)
                if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
            end
        end)
        r:SetScript("OnEnter", function(self)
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
    for _, r in ipairs(rows) do Font(r.l) Font(r.v) end
    Font(f.close.text)
    Font(f.view.text, 0.9)
    Font(f.details.text, 0.9)
    local hdrH = Paint()

    local width = math.floor(size * (Extended() and 19 or 15))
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

    -- the two buttons under the title
    f.view.text:SetText(Extended() and "Simple view" or "Extended view")
    f.view:ClearAllPoints()
    f.view:SetPoint("TOPLEFT", PAD, y)
    f.view:SetPoint("TOPRIGHT", f, "TOP", -1, y)
    f.view:SetHeight(h + 2)
    f.details:ClearAllPoints()
    f.details:SetPoint("TOPLEFT", f, "TOP", 1, y)
    f.details:SetPoint("TOPRIGHT", -PAD, y)
    f.details:SetHeight(h + 2)
    y = y - (h + 2) - 4

    local ids = RowIds()
    for i, r in ipairs(rows) do
        r:ClearAllPoints()
        r.id = ids[i]
        if r.id then
            r:SetPoint("TOPLEFT", PAD, y)
            r:SetPoint("TOPRIGHT", -PAD, y)
            r:SetHeight(h)
            r.l:SetWidth(math.floor((width - PAD * 2) * 0.48))
            r.v:SetWidth(math.floor((width - PAD * 2) * 0.52))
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


local lastDraw = 0
function Live.RedrawLiveTracker(now)
    if not (f and f:IsShown()) then return end
    if not now and GetTime() - lastDraw < 1 then return end
    lastDraw, Live.dirty = GetTime(), false
    local t = Summary()
    f.title:SetText("MMT Live Statistics" .. (#t.chars > 1 and " |cff999999(team)|r" or ""))
    for _, r in ipairs(rows) do
        if r.id then
            local label, value = RowText(r.id, t)
            r.l:SetText(label)
            r.v:SetText(value)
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
    Live.RedrawLiveTracker(true)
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
    c:Check("Show the live window", on, Live.Show, "A small window with what the running session brought: time, kills, XP or reputation, gold per hour and more. It works with the settings window closed.")
    c:Depends(on)
    local get, set = Bind("liveTeam")
    c:Check("Count the whole team", get, set, "Adds up the team members in your group. With somebody else in the group it counts only this character.")
    get, set = Bind("liveView")
    c:Option({ label = "View", choice = { get = get, set = set, list = { { value = "SIMPLE", text = "Simple" }, { value = "EXTENDED", text = "Extended" } } } })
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
    d:Check("Update tooltip with loot data", get, set, "Hovering over an NPC this account killed at least 15 times shows how often it was killed, its average money and the items it dropped most often, with their drop chance. Drop chances only count kills whose loot is recorded.")
    d:Depends(function() return Next.StatsPick().tipLoot, "Only with the loot data in the tooltip." end, true)
    get, set = Kit.Bind(Next.StatsPick, "tipItems")
    d:Option({ label = "Items shown", tip = "Money is always shown and doesn't count.", number = { get = get, set = set, min = 3, max = 10 } })
    d:Depends()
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
    Kit.Stack({ { t, t2 }, { t3, t4 } })
end })
