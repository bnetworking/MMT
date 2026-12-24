-- MMT next: the filters every Dashboard panel has.
--
--   Character: all, one account, one profile or one character
--   Date:      current session / today / yesterday / last 7 / last 30 days / custom
--              (custom: two date pickers, From and To, both days included)
--
-- One choice for all panels (it stays when another tile is opened), kept until the
-- next reload. A change fires DASHBOARD_FILTER.
--
--   Next.FilterBar(parent)   the row of dropdowns; bar.Refresh()
--   Next.FilterRange()       { from, before (unix times; before = nil: no end), d1, d2
--                              (days "YYYY-MM-DD"), session, single = one day or session, text }
--   Next.FilterMatcher()     function(character key, account id or nil) -> shown?
--   Next.FilterKind()        "ALL" | "acc" | "prof" | "char", and its value

local _, ns = ...
local UI = ns.UI
local Next = ns.Next
local A = UI.ACCENT

local state = { char = "ALL", date = "7D", from = nil, to = nil }
Next.filter = state

local function Stats() return rawget(_G, "MMT") and MMT.StatsDashboard end

---------------------------------------------------------------------------
-- Days
---------------------------------------------------------------------------
local function Parts(day)
    local y, m, d = day:match("^(%d+)-(%d+)-(%d+)$")
    return tonumber(y), tonumber(m), tonumber(d)
end
local function DayOf(y, m, d) return date("%Y-%m-%d", time({ year = y, month = m, day = d, hour = 12 })) end
local function Today() return date("%Y-%m-%d") end
local function AddDays(day, n)
    local y, m, d = Parts(day)
    return DayOf(y, m, d + n)
end
local function DayStart(day)
    local y, m, d = Parts(day)
    return time({ year = y, month = m, day = d, hour = 0 })
end
Next.AddDays, Next.DayParts = AddDays, Parts

---------------------------------------------------------------------------
-- The period
---------------------------------------------------------------------------
local PERIODS = {
    { value = "SESSION", text = "Current Session" },
    { value = "TODAY", text = "Today" },
    { value = "YESTERDAY", text = "Yesterday" },
    { value = "7D", text = "Last 7 Days" },
    { value = "30D", text = "Last 30 Days" },
    { value = "CUSTOM", text = "Custom" },
}
function Next.FilterRange()
    local today = Today()
    if state.date == "SESSION" then
        return { from = ns.Ledger and ns.Ledger.sessionStart or time(), d1 = today, d2 = today, session = true, single = true, text = "current session" }
    end
    local d1, d2, text = today, today, "today"
    if state.date == "YESTERDAY" then d1 = AddDays(today, -1) d2, text = d1, "yesterday"
    elseif state.date == "7D" then d1, text = AddDays(today, -6), "last 7 days"
    elseif state.date == "30D" then d1, text = AddDays(today, -29), "last 30 days"
    elseif state.date == "CUSTOM" then
        d1, d2 = state.from or today, state.to or today
        text = d1 == d2 and d1 or (d1 .. " to " .. d2)
    end
    return { from = DayStart(d1), before = DayStart(AddDays(d2, 1)), d1 = d1, d2 = d2, single = d1 == d2, text = text }
end

---------------------------------------------------------------------------
-- The characters
---------------------------------------------------------------------------
function Next.FilterKind()
    local kind, v = state.char:match("^(%a+):(.*)$")
    if kind then return kind, v end
    return "ALL"
end

function Next.FilterMatcher()
    local kind, v = Next.FilterKind()
    if kind == "char" then return function(key) return key == v end end
    if kind == "prof" then
        local p = MMTDB.profiles and MMTDB.profiles[v]
        local team = p and p.team or {}
        return function(key) return key ~= nil and team[key] ~= nil end
    end
    if kind == "acc" then
        local S = Stats()
        return function(key, id)
            if not id and key and S and S.AccountOfChar then id = select(3, S.AccountOfChar(key)) end
            return id == v
        end
    end
    return function() return true end
end

local function CharChoices()
    local l = { { value = "ALL", text = "All" } }
    local S = Stats()
    local data = S and S.FlowData and S.FlowData()
    if data and #data.accounts > 0 then
        l[#l + 1] = { header = true, text = "Account" }
        for _, a in ipairs(data.accounts) do l[#l + 1] = { value = "acc:" .. a.id, text = a.name .. (a.own and " (this)" or "") } end
    end
    local profiles = {}
    for name in pairs(MMTDB.profiles or {}) do profiles[#profiles + 1] = name end
    table.sort(profiles)
    if #profiles > 0 then
        l[#l + 1] = { header = true, text = "Profile" }
        for _, name in ipairs(profiles) do l[#l + 1] = { value = "prof:" .. name, text = name .. (name == ns.profileName and " (active)" or "") } end
    end
    -- the team in slot order, then every other known character by name
    l[#l + 1] = { header = true, text = "Character" }
    local seen, rest = {}, {}
    for _, key in ipairs(ns.SortedMembers()) do
        seen[key] = true
        l[#l + 1] = { value = "char:" .. key, text = ns.ShownName(key) }
    end
    for _, c in ipairs(data and data.chars or {}) do
        if not seen[c.key] then seen[c.key] = true rest[#rest + 1] = { value = "char:" .. c.key, text = ns.ShownName(c.key) } end
    end
    table.sort(rest, function(a, b) if a.text ~= b.text then return a.text < b.text end return a.value < b.value end)
    for _, r in ipairs(rest) do l[#l + 1] = r end
    -- the chosen one is gone (deleted character, profile): back to all
    local found = false
    for _, c in ipairs(l) do if c.value == state.char then found = true end end
    if not found then state.char = "ALL" end
    return l
end

---------------------------------------------------------------------------
-- The calendar (one for all date pickers): a month, weeks from Monday
---------------------------------------------------------------------------
local CELL_W, CELL_H = 28, 20
local WEEKDAYS = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }
local calendar
local function Calendar()
    if calendar then return calendar end
    local catcher = CreateFrame("Button", nil, UIParent)   -- a click outside closes it
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:RegisterForClicks("AnyUp")
    catcher:Hide()
    local f = CreateFrame("Frame", "MMTNextCalendar", UIParent)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetFrameLevel(catcher:GetFrameLevel() + 10)
    f:SetSize(CELL_W * 7 + 16, 54 + CELL_H * 6)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:EnableMouseWheel(true)
    UI.Fill(f, 0.07, 0.07, 0.08, 0.98)
    UI.Border(f, A[1], A[2], A[3], 0.5)
    f.title = UI.Label(f, "", "GameFontNormal")
    f.title:SetPoint("TOP", 0, -8)
    f.title:SetTextColor(1, 1, 1)
    local function Month(step)
        f.month = f.month + step
        if f.month < 1 then f.year, f.month = f.year - 1, 12 elseif f.month > 12 then f.year, f.month = f.year + 1, 1 end
        f:Render()
    end
    local prev = UI.TextButton(f, "<", function() Month(-1) end, 24)
    prev:SetPoint("TOPLEFT", 6, -5)
    f.next = UI.TextButton(f, ">", function() Month(1) end, 24)
    f.next:SetPoint("TOPRIGHT", -6, -5)
    f:SetScript("OnMouseWheel", function(_, delta)
        if delta > 0 then Month(-1) elseif f.next:IsShown() then Month(1) end
    end)
    for i, w in ipairs(WEEKDAYS) do
        local l = UI.Label(f, w)
        l:SetPoint("TOPLEFT", 8 + (i - 1) * CELL_W, -30)
        l:SetWidth(CELL_W)
        l:SetTextColor(A[1], A[2], A[3], 0.8)
    end
    f.cells = {}
    for i = 1, 42 do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(CELL_W, CELL_H)
        b:SetPoint("TOPLEFT", 8 + ((i - 1) % 7) * CELL_W, -46 - math.floor((i - 1) / 7) * CELL_H)
        b.sel = UI.Fill(b, A[1], A[2], A[3], 0.35, "BORDER")
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
        b.text = UI.Label(b, "")
        b.text:SetPoint("CENTER")
        b:SetScript("OnClick", function(self)
            if not self.day then return end
            f:Hide()
            if f.onPick then f.onPick(self.day) end
        end)
        f.cells[i] = b
    end
    function f:Render()
        local first = time({ year = self.year, month = self.month, day = 1, hour = 12 })
        self.title:SetText(date("%B %Y", first))
        local lead = (tonumber(date("%w", first)) + 6) % 7   -- days before the 1st (Monday first)
        local today = Today()
        self.next:SetShown(DayOf(self.year, self.month + 1, 1) <= today)
        for i, b in ipairs(self.cells) do
            local day = DayOf(self.year, self.month, i - lead)
            local _, m, d = Parts(day)
            local inMonth = m == self.month
            b:SetShown(inMonth)
            b.day = inMonth and day <= today and day or nil   -- (nothing recorded in the future)
            b:SetEnabled(b.day ~= nil)
            b.sel:SetShown(day == self.current)
            b.text:SetText(tostring(d))
            if not b.day then b.text:SetTextColor(0.35, 0.35, 0.35)
            elseif day == today then b.text:SetTextColor(1, 0.82, 0)
            else b.text:SetTextColor(0.9, 0.9, 0.9) end
        end
    end
    f:SetScript("OnHide", function() catcher:Hide() end)
    catcher:SetScript("OnClick", function() f:Hide() end)
    UI.CloseOnEscape(f)
    f:Hide()
    f.catcher = catcher
    calendar = f
    return f
end

-- a button showing a day; a click opens the calendar
local function DatePicker(parent, width, text, get, set)
    local b = UI.Button(parent, width, "", nil)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", 8, 0)
    b.label:SetText(text)
    local value = UI.Label(b, "")
    value:SetPoint("RIGHT", -8, 0)
    value:SetTextColor(A[1], A[2], A[3])
    b.Refresh = function() value:SetText(get()) end
    b:SetScript("OnClick", function(self)
        local f = Calendar()
        if f:IsShown() and f.owner == self then f:Hide() return end
        f.owner, f.current = self, get()
        f.year, f.month = Parts(f.current)
        f.onPick = function(day) set(day) end
        local own, base = self:GetEffectiveScale(), UIParent:GetEffectiveScale()
        f:SetScale(own and base and base > 0 and own / base or 1)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -2)
        f:Render()
        f.catcher:Show()
        f:Show()
    end)
    b:SetScript("OnHide", function(self) if calendar and calendar.owner == self then calendar:Hide() end end)
    return b
end

---------------------------------------------------------------------------
-- The row of filters
---------------------------------------------------------------------------
local CHAR_W, DATE_W, PICK_W, GAP = 220, 180, 126, 8
function Next.FilterBar(parent)
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetSize(Next.PAGE_W, UI.ROW)
    local function Changed() ns.Fire("DASHBOARD_FILTER") end
    local char = UI.Dropdown(bar, CHAR_W, "Character", CharChoices, function() return state.char end,
        function(v) state.char = v Changed() end)
    char:SetPoint("LEFT")
    local period = UI.Dropdown(bar, DATE_W, "Date", PERIODS, function() return state.date end, function(v)
        -- custom starts with the period shown until now
        if v == "CUSTOM" and state.date ~= "CUSTOM" then
            local r = Next.FilterRange()
            state.from, state.to = r.d1, r.d2
        end
        state.date = v
        Changed()
    end)
    period:SetPoint("LEFT", char, "RIGHT", GAP, 0)
    -- From after To (or the other way round): the other one moves along
    local from = DatePicker(bar, PICK_W, "From", function() return state.from or Today() end, function(day)
        state.from = day
        if (state.to or Today()) < day then state.to = day end
        Changed()
    end)
    from:SetPoint("LEFT", period, "RIGHT", GAP, 0)
    local to = DatePicker(bar, PICK_W, "To", function() return state.to or Today() end, function(day)
        state.to = day
        if (state.from or day) > day then state.from = day end
        Changed()
    end)
    to:SetPoint("LEFT", from, "RIGHT", GAP, 0)
    bar.Refresh = function()
        char.Refresh() period.Refresh()
        from:SetShown(state.date == "CUSTOM") to:SetShown(state.date == "CUSTOM")
        from.Refresh() to.Refresh()
    end
    return bar
end
