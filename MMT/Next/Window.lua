-- MMT next (the 2.0 design, work in progress): the new settings window.
-- Hidden from normal use: only /mmtnext opens it, and nothing is built before that.
-- Reads and writes the same settings as /mmt once its pages are filled in; for now
-- the pages are empty placeholders.
--
-- Phase 1: the window (15% larger than /mmt), the CORE navigation, the selected
-- entry in the accent colour, and the page sliding in from the left.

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
local BODY_TOP = -46   -- page content starts below the title and its description
-- the page sliding in: how far it comes from (left) and how long it takes
local SLIDE_FROM, SLIDE_TIME = 40, 0.22

-- CORE navigation, in this order; tabs = sub-pages shown as tabs at the top of the page
local CORE = {
    { key = "dashboard",   title = "Dashboard", desc = "Everything you need to know about all your current teams." },
    { key = "livefeed",    title = "Live Feed", desc = "Everything this character gains or loses, as it happens (the new MMT next tracking)." },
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

---------------------------------------------------------------------------
-- The page sliding in: a moment out of sight to the left, then moving right
-- into place while fading in (one animation group, played on every select)
---------------------------------------------------------------------------
local function SlideIn(frame, from)   -- from: how far left it starts (negative: from the right)
    from = from or SLIDE_FROM
    if not frame.slide then
        local g = frame:CreateAnimationGroup()
        local jump = g:CreateAnimation("Translation")   -- out of place at once
        jump:SetOffset(-from, 0)
        jump:SetDuration(0)
        jump:SetOrder(1)
        local hide = g:CreateAnimation("Alpha")
        hide:SetFromAlpha(0); hide:SetToAlpha(0)
        hide:SetDuration(0)
        hide:SetOrder(1)
        local move = g:CreateAnimation("Translation")   -- back into place
        move:SetOffset(from, 0)
        move:SetDuration(SLIDE_TIME)
        move:SetSmoothing("OUT")
        move:SetOrder(2)
        local fade = g:CreateAnimation("Alpha")
        fade:SetFromAlpha(0); fade:SetToAlpha(1)
        fade:SetDuration(SLIDE_TIME)
        fade:SetSmoothing("OUT")
        fade:SetOrder(2)
        frame.slide = g
    end
    frame.slide:Stop()
    frame.slide:Play()
end
Next.SlideIn = SlideIn

---------------------------------------------------------------------------
-- Legacy pages: an /mmt page built as it is (its own 698 x 564 layout) inside a
-- page or tab of this window, until it gets its new design. Same settings, same
-- widgets: changes show in both windows.
---------------------------------------------------------------------------
local legacyHosts = {}
local function RefreshLegacy(host)
    for _, w in ipairs(host.widgets) do pcall(w.Refresh) end
    if host.OnRefresh then pcall(host.OnRefresh) end
end
function Next.Legacy(parent, key)
    local page = ns.configPages and ns.configPages[key]
    if not page then return nil end
    local host = CreateFrame("Frame", nil, parent)
    host:SetPoint("TOPLEFT")
    host:SetSize(698, 564)
    host.widgets = {}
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
local function RefreshShownLegacy()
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

local function BuildTabs(page, frame)
    local def = page.def
    local bar = CreateFrame("Frame", nil, frame)
    bar:SetPoint("TOPLEFT", 0, BODY_TOP)
    bar:SetPoint("TOPRIGHT", 0, BODY_TOP)
    bar:SetHeight(26)
    local line = bar:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    page.tabs, page.tabFrames = {}, {}
    local x = 0
    for _, t in ipairs(def.tabs) do
        local b = CreateFrame("Button", nil, bar)
        local label = UI.Label(b, t.title, "GameFontNormal")
        label:SetPoint("CENTER", 0, 1)
        b:SetSize(label:GetStringWidth() + 28, 26)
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
        content:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -12)
        content:SetPoint("BOTTOMRIGHT")
        if not (t.legacy and Next.Legacy(content, t.legacy)) then
            Placeholder(content, t.title .. ": not built yet.")
        end
        content:Hide()
        page.tabFrames[t.key] = content
        b:SetScript("OnClick", function() Next.SelectTab(page, t.key) end)
        page.tabs[#page.tabs + 1] = b
    end
    Next.SelectTab(page, def.tabs[1].key, true)
end

function Next.SelectTab(page, key, quiet)
    page.tab = key
    for k, f in pairs(page.tabFrames) do f:SetShown(k == key) end
    for _, b in ipairs(page.tabs) do b.Update() end
    if not quiet then SlideIn(page.tabFrames[key]) end
end

local function BuildPage(page)
    local frame = CreateFrame("Frame", nil, window.content)
    frame:SetAllPoints()
    local title = UI.Label(frame, page.def.title, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 0, 0)
    title:SetTextColor(1, 1, 1)
    -- the description row below the title (slightly smaller)
    local desc = UI.Label(frame, page.def.desc or "", "GameFontHighlight")
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    desc:SetTextColor(0.6, 0.6, 0.6)
    if page.def.tabs then
        BuildTabs(page, frame)
    else
        local body = CreateFrame("Frame", nil, frame)
        body:SetPoint("TOPLEFT", 0, BODY_TOP - 8)
        body:SetPoint("BOTTOMRIGHT")
        local build = Next.builders[page.def.key]
        if build then
            build(body)
            page.refresh = body.Refresh
        else
            Placeholder(body, "Not built yet.")
        end
    end
    page.frame = frame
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
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04)
    b.Update = function()
        local selected = current == def.key
        if selected then
            bg:SetColorTexture(A[1], A[2], A[3], 0.28)
            label:SetTextColor(1, 1, 1)
        else
            bg:SetColorTexture(0, 0, 0, 0)
            label:SetTextColor(0.7, 0.7, 0.7)
        end
    end
    b:SetScript("OnClick", function() Next.Select(def.key) end)
    return b
end

function Next.Select(key, quiet)
    if not pages[key] then key = CORE[1].key end
    local changed = current ~= key
    current = key
    for k, page in pairs(pages) do
        if k == key and not page.frame then BuildPage(page) end
        if page.frame then page.frame:SetShown(k == key) end
    end
    for _, b in ipairs(window.nav) do b.Update() end
    if pages[key].refresh then pcall(pages[key].refresh) end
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
    for _, def in ipairs(CORE) do
        pages[def.key] = { def = def }
        local b = NavItem(nav, def)
        b:SetPoint("TOPLEFT", 8, y)
        y = y - NAV_ROW - NAV_GAP
        w.nav[#w.nav + 1] = b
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

SLASH_MMTNEXT1 = "/mmtnext"
SlashCmdList.MMTNEXT = function()
    if not ns.ready then return end
    local ok, err = pcall(Next.Toggle)
    if not ok then ns.Print("mmtnext: %s", tostring(err)) end
end
