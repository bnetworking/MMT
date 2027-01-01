-- MMT next (the 2.0 design, work in progress): the new settings window.
-- Hidden from normal use: only /mmtnext opens it, and nothing is built before that.
-- Reads and writes the same settings as /mmt. A section without its new design yet is an
-- empty placeholder, or shows the /mmt page as it is.
--
-- The parts and their names (DesignGuide.md): a section (navigation on the left) opens its
-- panel (the rest of the window): the headline row (section name in gold; "Sync to Team" and
-- the settings search in the top right corner), a row of tabs, the tab's description and
-- its content. What goes into a tab: Kit.lua. Modules add tabs with Next.AddTab.

local _, ns = ...
local UI = ns.UI
local A = UI.ACCENT

local Next = {}
ns.Next = Next

local WIDTH, HEIGHT = 1012, 713          -- /mmt is 880 x 620: +15% each way
local NAV, NAV_ROW, NAV_GAP, NAV_HEAD, NAV_TOP = 170, 26, 1, 22, -64
local PAD = 20
-- width of a page: the page area (it clips) starts 1 px in (the navigation's inset) and
-- 2 px are kept free, so a 1 px frame at the right edge is never cut off
Next.PAGE_W = WIDTH - 1 - NAV - 2 * PAD - 2
Next.GOLD = { 1, 0.82, 0 }   -- the headline
local BODY_TOP = -46   -- a panel without tabs: content starts below the headline and its description
local TABS_TOP, TAB_ROW, TAB_DESC = -30, 26, 24   -- a panel with tabs: the tab row, its height, the row of the description
-- height of a tab's content (with a description)
Next.TAB_H = HEIGHT - 2 * PAD + TABS_TOP - TAB_ROW - 8 - TAB_DESC
-- the page sliding in: how far it comes from (left) and how long it takes
local SLIDE_FROM, SLIDE_TIME = 40, 0.22

-- CORE navigation, in this order; tabs = { { key, title, desc (one row below the tabs),
-- build(body) or legacy = page of /mmt, sync = see SyncOf }, ... }
local CORE = {
    { key = "dashboard",   title = "Dashboard", desc = "Everything you need to know about all your current teams." },
    { key = "stats",       title = "Statistics & Data", tabs = {} },   -- StatsPages.lua, LiveFeed.lua, ...
    { key = "chat",        title = "Chat", tabs = {} },   -- ChatWindow.lua
    { key = "team",        title = "My Team", tabs = { { key = "team", title = "Team", legacy = "team" }, { key = "roles", title = "Roles", legacy = "roles" } } },
    { key = "automations", title = "Automations" },
    { key = "trade",       title = "Vendor/Trade/Mail" },
    { key = "alerts",      title = "Alerts" },
    { key = "ftl",         title = "FTL" },
    { key = "profiles",    title = "Profiles" },
    { key = "help",        title = "Help" },
}

local window, current
local pages = {}   -- [key] = { def, frame }
Next.builders = {}  -- [page key] = function(body): fills a page (Next/<Page>.lua); body.Refresh is called on show

function Next.RegisterPage(key, build) Next.builders[key] = build end

local function Section(key)
    for _, def in ipairs(CORE) do if def.key == key then return def end end
end
-- a section of its own (def as in CORE; hidden: not in the navigation). module = M: listed
-- under MODULES, greyed out with a "Switch on" button while the module is off; its tabs sync
-- the module's settings unless they say otherwise. before = key of the section it goes above
-- (left out: at the end). Call it while loading.
function Next.AddSection(def)
    if window or not (def and def.key and def.tabs) or Section(def.key) then
        ns.Debug("mmtnext: section %s not added", tostring(def and def.key))
        return false
    end
    local at = #CORE + 1
    for i, o in ipairs(CORE) do if def.before and o.key == def.before then at = i end end
    table.insert(CORE, at, def)
    return true
end
-- the settings window's frame, for side windows that belong to it (nil until it was opened)
function Next.Window() return window end
-- a tab in a section, e.g. a module's. Call it while loading (the window isn't built yet).
-- t = { key =, title =, desc =, build = function(body), sync = M or page key, before = tab key,
-- figures = true: a tab without settings, the search leaves it out }
function Next.AddTab(section, t)
    local def = Section(section)
    if not def or window or not (t and t.key and t.build) then
        ns.Debug("mmtnext: tab %s not added to %s", tostring(t and t.key), tostring(section))
        return false
    end
    def.tabs = def.tabs or {}
    local at = #def.tabs + 1
    for i, o in ipairs(def.tabs) do
        if o.key == t.key then return false end
        if o.key == t.before then at = i end
    end
    table.insert(def.tabs, at, t)
    return true
end

---------------------------------------------------------------------------
-- The page sliding in: from a little to the left into place while fading in. The frame
-- itself is moved and faded, no animation group: that one leaves icons inside a text
-- (|T...|t, the coins of an amount) standing where they are.
---------------------------------------------------------------------------
local slides = {}   -- [frame] = { from, t, points = { { point, relativeTo, relativePoint, x, y }, ... } }
local slider = CreateFrame("Frame")
slider:Hide()
local function PlaceSlide(frame, s, dx)
    local p, _, _, x = frame:GetPoint(1)
    -- anchored anew by its page in the meantime: that stays
    if s.points[1] and (p ~= s.points[1][1] or math.abs((x or 0) - (s.points[1][4] + (s.dx or 0))) > 0.5) then return false end
    for _, q in ipairs(s.points) do frame:SetPoint(q[1], q[2], q[3], q[4] + dx, q[5]) end
    s.dx = dx
    return true
end
local function EndSlide(frame)
    local s = slides[frame]
    if not s then return end
    slides[frame] = nil
    PlaceSlide(frame, s, 0)
    frame:SetAlpha(1)
end
slider:SetScript("OnUpdate", function(self, elapsed)
    for frame, s in pairs(slides) do
        s.t = s.t + math.min(elapsed, 0.05)   -- (a slow first frame, the page being filled, doesn't skip it)
        local rest = 1 - s.t / SLIDE_TIME
        rest = rest > 0 and rest * rest or 0   -- fast first, then slowing down
        if rest == 0 or not frame:IsVisible() or not PlaceSlide(frame, s, -s.from * rest) then EndSlide(frame)
        else frame:SetAlpha(1 - rest) end
    end
    if not next(slides) then self:Hide() end
end)
local function SlideIn(frame, from)   -- from: how far left it starts (negative: from the right)
    EndSlide(frame)
    local s = { from = from or SLIDE_FROM, t = 0, points = {} }
    for i = 1, frame:GetNumPoints() do
        local p, rel, rp, x, y = frame:GetPoint(i)
        s.points[i] = { p, rel, rp, x or 0, y or 0 }
    end
    slides[frame] = s
    PlaceSlide(frame, s, -s.from)
    frame:SetAlpha(0)
    slider:Show()
end
Next.SlideIn = SlideIn

---------------------------------------------------------------------------
-- Legacy pages: an /mmt page built as it is (its own 698 x 564 layout) inside a
-- page or tab of this window, until it gets its new design. Same settings, same
-- widgets: changes show in both windows.
---------------------------------------------------------------------------
local legacyHosts = {}   -- also the bodies of tabs built with Kit.lua: redrawn the same way
local function RefreshLegacy(host)
    for _, w in ipairs(host.widgets) do pcall(w.Refresh) end
    if host.OnRefresh then pcall(host.OnRefresh) end
end
function Next.Legacy(parent, key, onSync)
    local page = ns.configPages and ns.configPages[key]
    if not page then return nil end
    local host = CreateFrame("Frame", nil, parent)
    host:SetPoint("TOPLEFT")
    host:SetSize(698, 564)
    host.widgets = {}
    host.mmtSyncHost = onSync   -- the page's own Sync button goes to the top right (UI.SyncButton)
    local ok, err = pcall(page.build, host)
    if not ok then
        local l = UI.Label(host, "This page could not be built: " .. tostring(err))
        l:SetPoint("TOPLEFT")
        l:SetTextColor(1, 0.4, 0.4)
    end
    host:HookScript("OnShow", function() RefreshLegacy(host) end)
    legacyHosts[#legacyHosts + 1] = host
    RefreshLegacy(host)
    return host
end
-- settings, team or roles changed (here or in /mmt): the shown legacy pages redraw
local UpdateNav
local function RefreshShownLegacy()
    if window and window:IsVisible() then UpdateNav() end
    for _, host in ipairs(legacyHosts) do if host:IsVisible() then RefreshLegacy(host) end end
end
Next.RefreshLegacy = RefreshShownLegacy   -- ns.RefreshConfig (Config.lua): a page asks to redraw
ns.Listen("REFRESH", RefreshShownLegacy)
ns.Listen("TEAM_CHANGED", RefreshShownLegacy)
ns.Listen("ROLES_CHANGED", RefreshShownLegacy)

---------------------------------------------------------------------------
-- Pages (placeholders for now)
---------------------------------------------------------------------------
local function Placeholder(parent, text)
    local l = UI.Label(parent, text, "GameFontHighlight")
    l:SetPoint("TOPLEFT", 0, -8)
    l:SetTextColor(0.55, 0.55, 0.55)
    return l
end

-- what "Sync to Team" sends for a tab or section: { run, title, tip }, nil: nothing to send.
-- sync = a page of ns.PAGE_SYNC, a module (with sync = true), or that table itself
local function SyncOf(sync)
    if type(sync) == "string" then
        local spec = ns.PAGE_SYNC and ns.PAGE_SYNC[sync]
        return spec and { run = function() ns.SendPageSettings(sync) end, title = "Sync " .. spec.title .. " settings",
            tip = "Sends only these settings of your active profile to your group and online team members. Each of them gets a dialog to accept them (or accepts on its own)." }
    elseif type(sync) == "table" and sync.SyncToTeam then
        return sync.sync and { run = function() sync:SyncToTeam() end, title = "Sync " .. tostring(sync.title) .. " settings",
            tip = "Sends only the settings of this module of your active profile to your group and online team members. Each of them gets a dialog to accept them." }
    end
    return type(sync) == "table" and sync or nil
end
local function SyncSpec(page, t)
    if t.sync ~= nil then return SyncOf(t.sync) end   -- (false: nothing to send)
    return SyncOf(page.def.sync or t.module or page.def.module)
end
local function CurrentSync()
    local page = pages[current]
    if not page then return nil end
    if page.tab then return page.tabSync[page.tab] end
    return SyncOf(page.def.sync)
end
local function UpdateHead()
    if window and window.sync then window.sync:SetShown(CurrentSync() ~= nil) end
end

-- grey cover over a tab of a switched-off module
local function OffCover(content, m)
    local o = CreateFrame("Frame", nil, content)
    o.mmtNoSearch = true
    o:SetAllPoints()
    o:SetFrameLevel(content:GetFrameLevel() + 60)
    o:EnableMouse(true)
    UI.Fill(o, 0.05, 0.05, 0.06, 0.85)
    local text = UI.Label(o, m.title .. " is switched off.", "GameFontNormal")
    text:SetPoint("TOP", 0, -120)
    local sub = UI.Label(o, "Its settings are kept. Switch it on to use and change them.")
    sub:SetPoint("TOP", text, "BOTTOM", 0, -8)
    sub:SetTextColor(0.6, 0.6, 0.6)
    local on = UI.Button(o, 160, "Switch on", function()
        for _, entry in ipairs(ns.InstalledModules()) do
            if entry.module == m then ns.SetModuleEnabled(entry, true) end
        end
        ns.RefreshConfig()
    end)
    on:SetPoint("TOP", sub, "BOTTOM", 0, -14)
    return function() o:SetShown(not m.enabled) end
end
Next.OffCover = OffCover
-- a frame with Kit blocks outside of a tab (body.widgets): redrawn like a tab
function Next.AddHost(body)
    body.widgets = body.widgets or {}
    legacyHosts[#legacyHosts + 1] = body
    return function() RefreshLegacy(body) end
end

-- the content of a tab, built when it is first needed (opened, or read by the search)
local function BuildTab(page, t)
    local content = page.tabFrames[t.key]
    if content.built then return content end
    content.built = true
    page.tabSync[t.key] = SyncSpec(page, t)
    if t.legacy then
        Next.Legacy(content, t.legacy, function(spec) page.tabSync[t.key] = spec end)
    elseif t.build then
        local body = content.body
        body.widgets = {}
        -- redraws the tab while it is seen, e.g. from a game event (a changed setting does it by itself)
        function body.Redraw() if body:IsVisible() then RefreshLegacy(body) end end
        local ok, err = pcall(t.build, body)
        if not ok then
            local l = Placeholder(body, "This tab could not be built: " .. tostring(err))
            l:SetTextColor(1, 0.4, 0.4)
        end
        local m = t.module or page.def.module
        if m then body.widgets[#body.widgets + 1] = { Refresh = OffCover(content, m) } end
        body:HookScript("OnShow", function() RefreshLegacy(body) end)
        legacyHosts[#legacyHosts + 1] = body
        RefreshLegacy(body)
    else
        Placeholder(content, t.title .. ": not built yet.")
    end
    return content
end

local function BuildTabs(page, frame)
    local def = page.def
    local bar = CreateFrame("Frame", nil, frame)
    bar.mmtNoSearch = true
    bar:SetPoint("TOPLEFT", 0, TABS_TOP)
    bar:SetPoint("TOPRIGHT", 0, TABS_TOP)
    bar:SetHeight(TAB_ROW)
    local line = bar:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    page.tabs, page.tabFrames, page.tabSync = {}, {}, {}
    local x = 0
    for _, t in ipairs(def.tabs) do
        local b = CreateFrame("Button", nil, bar)
        local label = UI.Label(b, t.title, "GameFontNormal")
        label:SetPoint("CENTER", 0, 1)
        b:SetSize(label:GetStringWidth() + 28, TAB_ROW)
        b:SetPoint("BOTTOMLEFT", x, 0)
        x = x + b:GetWidth() + 4
        local under = b:CreateTexture(nil, "OVERLAY")
        under:SetColorTexture(A[1], A[2], A[3], 1)
        under:SetPoint("BOTTOMLEFT"); under:SetPoint("BOTTOMRIGHT")
        under:SetHeight(2)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04)
        b.Update = function()
            local on = page.tab == t.key
            under:SetShown(on)
            if on then label:SetTextColor(1, 1, 1) else label:SetTextColor(0.6, 0.6, 0.6) end
        end
        local content = CreateFrame("Frame", nil, frame)
        content:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
        content:SetPoint("BOTTOMRIGHT")
        content.mmtTab = { label = t.title, show = function() Next.SelectTab(page, t.key) end }   -- for the search
        content.body = content
        if t.desc then
            local desc = UI.Label(content, t.desc, "GameFontHighlight")
            desc:SetPoint("TOPLEFT", 0, -2)
            desc:SetPoint("RIGHT")
            desc:SetJustifyH("LEFT")
            desc:SetWordWrap(false)
            desc:SetTextColor(0.6, 0.6, 0.6)
            content.body = CreateFrame("Frame", nil, content)
            content.body:SetPoint("TOPLEFT", 0, -TAB_DESC)
            content.body:SetPoint("BOTTOMRIGHT")
        end
        content:Hide()
        page.tabFrames[t.key] = content
        b:SetScript("OnClick", function() Next.SelectTab(page, t.key) end)
        page.tabs[#page.tabs + 1] = b
    end
    Next.SelectTab(page, def.tabs[1].key, true)
end

function Next.SelectTab(page, key, quiet)
    if not page.tabFrames[key] then return end
    page.tab = key
    for _, t in ipairs(page.def.tabs) do if t.key == key then BuildTab(page, t) end end
    for k, f in pairs(page.tabFrames) do f:SetShown(k == key) end
    for _, b in ipairs(page.tabs) do b.Update() end
    UpdateHead()
    if not quiet then SlideIn(page.tabFrames[key]) end
end

local function BuildPage(page)
    local frame = CreateFrame("Frame", nil, window.content)
    page.frame = frame
    frame:SetAllPoints()
    if current ~= page.def.key then frame:Hide() end
    local head = CreateFrame("Frame", nil, frame)   -- the headline row
    head.mmtNoSearch = true
    head:SetPoint("TOPLEFT"); head:SetPoint("TOPRIGHT")
    head:SetHeight(20)
    local title = UI.Label(head, page.def.title, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 0, 0)
    title:SetTextColor(Next.GOLD[1], Next.GOLD[2], Next.GOLD[3])
    if page.def.tabs then
        BuildTabs(page, frame)
        return frame
    end
    -- the description row below the headline (slightly smaller)
    local desc = UI.Label(head, page.def.desc or "", "GameFontHighlight")
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    desc:SetTextColor(0.6, 0.6, 0.6)
    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", 0, BODY_TOP - 8)
    body:SetPoint("BOTTOMRIGHT")
    local build = Next.builders[page.def.key]
    if build then
        build(body)
        page.refresh = body.Refresh
    else
        body.mmtNoSearch = true
        Placeholder(body, "Not built yet.")
    end
    return frame
end

---------------------------------------------------------------------------
-- Navigation
---------------------------------------------------------------------------
local function NavItem(parent, def)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(NAV - 16, NAV_ROW)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    local label = UI.Label(b, def.title, "GameFontNormal")
    label:SetPoint("LEFT", 12, 0)
    local state = UI.Label(b, "")
    state:SetPoint("RIGHT", -8, 0)
    state:SetTextColor(0.4, 0.4, 0.4)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04)
    b.Update = function()
        local selected = current == def.key
        local off = def.module and not def.module.enabled
        state:SetText(off and "off" or "")
        if selected then
            bg:SetColorTexture(A[1], A[2], A[3], 0.28)
            label:SetTextColor(1, 1, 1)
        else
            bg:SetColorTexture(0, 0, 0, 0)
            if off then label:SetTextColor(0.4, 0.4, 0.4) else label:SetTextColor(0.7, 0.7, 0.7) end
        end
    end
    b:SetScript("OnClick", function() Next.Select(def.key) end)
    return b
end

UpdateNav = function() for _, b in ipairs(window.nav) do b.Update() end end

function Next.Select(key, quiet)
    if not pages[key] then key = CORE[1].key end
    local changed = current ~= key
    current = key
    for k, page in pairs(pages) do
        if k == key and not page.frame then BuildPage(page) end
        if page.frame then page.frame:SetShown(k == key) end
    end
    UpdateNav()
    if pages[key].refresh then pcall(pages[key].refresh) end
    UpdateHead()
    if changed and not quiet then SlideIn(pages[key].frame) end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local function Build()
    local w = CreateFrame("Frame", "MMTNextFrame", UIParent)
    w:SetSize(WIDTH, HEIGHT)
    w:SetPoint("CENTER")
    w:SetFrameStrata("DIALOG")
    w:SetToplevel(true)
    w:SetClampedToScreen(true)
    w:SetMovable(true)
    w:EnableMouse(true)
    w:RegisterForDrag("LeftButton")
    w:SetScript("OnDragStart", w.StartMoving)
    w:SetScript("OnDragStop", w.StopMovingOrSizing)
    w:Hide()
    UI.CloseOnEscape(w)
    UI.Fill(w, 0.05, 0.05, 0.06, 0.96)
    UI.Border(w, 0.22, 0.22, 0.24, 1)

    -- left: logo and navigation
    local nav = CreateFrame("Frame", nil, w)
    nav:SetPoint("TOPLEFT", 1, -1)
    nav:SetPoint("BOTTOMLEFT", 1, 1)
    nav:SetWidth(NAV)
    UI.Fill(nav, 1, 1, 1, 0.025)
    local divider = w:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, 0.06)
    divider:SetPoint("TOPLEFT", nav, "TOPRIGHT")
    divider:SetPoint("BOTTOMLEFT", nav, "BOTTOMRIGHT")
    divider:SetWidth(1)
    local logo = nav:CreateTexture(nil, "ARTWORK")
    logo:SetSize(36, 36)
    logo:SetPoint("TOPLEFT", 12, -12)
    logo:SetTexture(ns.LOGO)
    local name = UI.Label(nav, "MMT", "GameFontNormalLarge")
    name:SetPoint("TOPLEFT", 54, -16)
    name:SetTextColor(A[1], A[2], A[3])
    local sub = UI.Label(nav, "next (preview)")
    sub:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -2)
    sub:SetTextColor(0.6, 0.6, 0.6)

    local head = UI.Label(nav, "CORE")
    head:SetPoint("TOPLEFT", 20, NAV_TOP)
    head:SetTextColor(A[1], A[2], A[3], 0.8)
    w.nav = {}
    local y = NAV_TOP - NAV_HEAD
    -- MMT's own sections, then those of modules by title
    local order, mods = {}, {}
    for _, def in ipairs(CORE) do table.insert(def.module and mods or order, def) end
    table.sort(mods, function(a, b) return a.title < b.title end)
    for _, def in ipairs(mods) do order[#order + 1] = def end
    for _, def in ipairs(order) do
        pages[def.key] = { def = def, key = def.key, title = def.title, module = def.module }
        if def == mods[1] then
            local mh = UI.Label(nav, "MODULES")
            mh:SetPoint("TOPLEFT", 20, y - 12)
            mh:SetTextColor(A[1], A[2], A[3], 0.8)
            y = y - 12 - NAV_HEAD
        end
        if not def.hidden then
            local b = NavItem(nav, def)
            b:SetPoint("TOPLEFT", 8, y)
            y = y - NAV_ROW - NAV_GAP
            w.nav[#w.nav + 1] = b
        end
    end

    -- right: the page area; it clips, so a page sliding in never shows over the navigation
    local content = CreateFrame("Frame", nil, w)
    content:SetPoint("TOPLEFT", nav, "TOPRIGHT", PAD, -PAD)
    content:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    content:SetClipsChildren(true)
    w.content = content

    local close = CreateFrame("Button", nil, w)
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -6, -6)
    local x = UI.Label(close, "x", "GameFontNormalLarge")
    x:SetPoint("CENTER", 0, 1)
    x:SetTextColor(0.6, 0.6, 0.6)
    close:SetScript("OnEnter", function() x:SetTextColor(1, 1, 1) end)
    close:SetScript("OnLeave", function() x:SetTextColor(0.6, 0.6, 0.6) end)
    close:SetScript("OnClick", function() w:Hide() end)

    window = w
    -- the headline row's right side: the settings search, "Sync to Team" next to it
    local function Settings()   -- the sections with settings (no figures)
        local list = {}
        for _, def in ipairs(order) do
            if not (def.hidden or def.key == "dashboard") then list[#list + 1] = pages[def.key] end
        end
        return list
    end
    local box = ns.NewSearch({ pages = Settings, select = function(page) Next.Select(page.key) end, build = function(page)
        if not page.frame then BuildPage(page) end
        for _, t in ipairs(page.def.tabs or {}) do if not t.figures then BuildTab(page, t) end end
    end }).Box(w, 220, -40, -13)
    local sync = UI.SyncButton(w, "Sync to Team", function()
        local s = CurrentSync()
        if s and s.run then s.run() end
    end)
    sync:SetSize(126, 20)
    sync.icon:SetSize(14, 14)
    sync:ClearAllPoints()
    sync:SetPoint("RIGHT", box, "LEFT", -8, 0)
    for _, f in ipairs({ box, sync }) do f:SetFrameLevel(w:GetFrameLevel() + 60) end
    sync:SetScript("OnEnter", function(self)
        local s = CurrentSync()
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText(s.title or "Sync to Team")
        if s.tip then GameTooltip:AddLine(s.tip, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    w.sync = sync
    Next.Select(CORE[1].key, true)
end

function Next.Toggle()
    if not window then Build() end
    if window:IsShown() then
        window:Hide()
    else
        window:Show()
        local page = pages[current]
        if page and page.refresh then pcall(page.refresh) end
    end
end

-- opens the window on a section (and tab)
function Next.Open(section, tab)
    if not window then Build() end
    if not window:IsShown() then window:Show() end
    Next.Select(section, true)
    if tab and pages[current] and pages[current].tabFrames then Next.SelectTab(pages[current], tab, true) end
end

SLASH_MMTNEXT1 = "/mmtnext"
SlashCmdList.MMTNEXT = function(msg)
    if not ns.ready then return end
    local kit = (msg or ""):lower():match("^%s*kit%s*$")   -- the building blocks (Kit.lua)
    local ok, err = pcall(function()
        if not (kit and window and window:IsShown()) then Next.Toggle() end
        if kit then Next.Select("kit") end
    end)
    if not ok then ns.Print("mmtnext: %s", tostring(err)) end
end
