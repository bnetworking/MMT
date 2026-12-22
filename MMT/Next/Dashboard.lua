-- MMT next: the Dashboard page.
--
-- One row of up to 4 tiles, each one number about all your characters. Clicking a
-- tile opens its panel below the tiles (details for every character, plus the
-- settings that belong to the topic as quick settings); clicking it again closes
-- it. With no panel open, the area below shows gold earned / spent over the last
-- 7 days. The cogwheel (top right) chooses which tiles are shown and their order.
--
-- Tiles: Gold, Craft cooldowns, Instances, Quests (shown by default), Mail.
-- Character names follow the privacy setting, also of characters outside the
-- active profile (ns.OutsideName: their class / slot in their own profile).
-- Data: Statistics (MMT.StatsDashboard: gold, craft cooldowns, instances, earned /
-- spent, mail of other accounts), Quest Tracker (MMT.QuestDashboard), the core
-- (mail counts of this account). A tile whose module is off shows a dash.
--
-- Saved account-wide in MMTDB.next: dashOrder (all tile keys, in order) and
-- dashOn ([key] = true for the shown ones, at most MAX_TILES).

local _, ns = ...
local UI = ns.UI
local Next = ns.Next
local A = UI.ACCENT

local MAX_TILES, TILE_GAP, TILE_H = 5, 10, 58
local TILE_W = math.floor((Next.PAGE_W - (MAX_TILES - 1) * TILE_GAP) / MAX_TILES)
local CHART_H, DAYS = 190, 7
local ROW_H = 20
local EARN, SPEND = { 0.4, 0.85, 0.4 }, { 0.93, 0.4, 0.4 }
local GREEN, AMBER, RED, GREY = { 0.4, 0.85, 0.4 }, { 1, 0.8, 0.2 }, { 1, 0.4, 0.4 }, { 0.5, 0.5, 0.5 }

local function Stats() return rawget(_G, "MMT") and MMT.StatsDashboard end
local GoldQuickSettings   -- (below)
local function Quests() return rawget(_G, "MMT") and MMT.QuestDashboard end

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------
local function Group(n)   -- 1234567 -> "1,234,567"
    local s = tostring(math.floor(n + 0.5))
    local sep = (type(LARGE_NUMBER_SEPARATOR) == "string" and LARGE_NUMBER_SEPARATOR ~= "") and LARGE_NUMBER_SEPARATOR or ","
    local out = s:reverse():gsub("(%d%d%d)", "%1" .. sep):reverse()
    if out:sub(1, #sep) == sep then out = out:sub(#sep + 1) end
    return out
end
local function Money(copper)
    local S = Stats()
    if S and S.Money then return S.Money(copper) end
    return Group(copper / 10000) .. "g"
end
local function Ago(at)
    if not at then return "?" end
    local s = math.max(0, time() - at)
    if s < 3600 then return ("%d min ago"):format(math.floor(s / 60)) end
    if s < 86400 then return ("%d h ago"):format(math.floor(s / 3600)) end
    return ("%d days ago"):format(math.floor(s / 86400))
end
local function Remaining(sec)
    if sec <= 0 then return "Ready" end
    local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
    if d > 0 then return ("%dd %dh"):format(d, h) end
    if h > 0 then return ("%dh %dm"):format(h, m) end
    return ("%dm"):format(math.max(1, m))
end
local function When(at) return date("%Y-%m-%d %H:%M", at) end
-- "WoW2", "WoW1 (this)", or "-" when the account isn't known (Statistics)
local function AccountCell(key)
    local S = Stats()
    local name, own = S and S.AccountOfChar and S.AccountOfChar(key)
    if not name then return "|cff888888-|r", "" end
    return name .. (own and "  |cff888888(this)|r" or ""), name
end

local function InList(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end

-- Revealing a name: a click on a character shows its first name, the next its full
-- name, the next (or 5 seconds after the last click) the privacy name again.
-- Only on this screen; everything else keeps the privacy setting.
local REVEAL_TIME = 5
local revealed = {}     -- [key] = { stage = 1 first / 2 full, at = GetTime() of the click }
local revealTables = {} -- tables to redraw when a name changes back
local function RevealText(key)
    local r = revealed[key]
    if not r then return nil end
    if r.stage == 1 then return ns.RealFirst(key) end
    return ns.RealName(key)
end
local function RedrawRevealed()
    for _, t in ipairs(revealTables) do
        if t:IsVisible() and t.lastList then t:Fill(t.lastList, t.lastEmpty) end
    end
end
local function Reveal(key)
    local r = revealed[key]
    if not r then r = { stage = 0 } revealed[key] = r end
    r.stage = r.stage + 1
    if r.stage > 2 then revealed[key] = nil RedrawRevealed() return end
    local at = GetTime()
    r.at = at
    C_Timer.After(REVEAL_TIME, function()
        if revealed[key] and revealed[key].at == at then revealed[key] = nil RedrawRevealed() end
    end)
    RedrawRevealed()
end

---------------------------------------------------------------------------
-- Building blocks: tile, table, panel
---------------------------------------------------------------------------
local function Tile(parent, label)
    local t = CreateFrame("Button", nil, parent)
    t:SetSize(TILE_W, TILE_H)
    UI.Fill(t, 1, 1, 1, 0.03)
    UI.Border(t, 1, 1, 1, 0.08)
    t.number = UI.Label(t, "-", "GameFontHighlightLarge")
    pcall(t.number.SetFont, t.number, STANDARD_TEXT_FONT, 22, "")
    t.number:SetPoint("TOP", 0, -9)
    t.label = UI.Label(t, label)
    t.label:SetPoint("TOP", 0, -37)
    t.label:SetWidth(TILE_W - 8)
    t.label:SetWordWrap(false)
    t.label:SetTextColor(0.6, 0.6, 0.6)
    t.border = CreateFrame("Frame", nil, t)   -- accent frame while its panel is open
    t.border:SetAllPoints()
    UI.Border(t.border, A[1], A[2], A[3], 0.9)
    t.border:Hide()
    local hl = t:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.03)
    t:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        self.tip(GameTooltip)
        GameTooltip:AddLine(self.border:IsShown() and "Click to close the details." or "Click for details.", 0.31, 0.7, 1)
        GameTooltip:Show()
    end)
    t:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- an icon next to the number is a texture of its own: an icon inside the text
    -- (|T...|t) doesn't fade in with the page's slide-in animation
    t.icon = t:CreateTexture(nil, "ARTWORK")
    t.icon:SetSize(20, 20)
    t.icon:SetPoint("LEFT", t.number, "RIGHT", 5, 0)
    t.icon:Hide()
    function t:Value(text, c, icon)
        self.number:SetText(text)
        c = c or { 1, 1, 1 }
        self.number:SetTextColor(c[1], c[2], c[3])
        self.icon:SetShown(icon ~= nil)
        if icon then self.icon:SetTexture(icon) end
        self.number:ClearAllPoints()
        self.number:SetPoint("TOP", icon and -12 or 0, -9)   -- number and icon centered together
    end
    return t
end

-- columns: { { title, x }, ... }; Fill(rows): row = { "cell", ..., color = {r,g,b}, first = {r,g,b},
-- sort = { value per column } }. sortable: clicking a heading sorts by it, ascending,
-- then descending, then back to the order the rows came in.
local function Table(parent, width, columns, maxRows, sortable, scroll)
    local f = CreateFrame("Frame", nil, parent)
    f.offset = 0
    f:SetWidth(width)
    UI.Fill(f, 1, 1, 1, 0.02)
    UI.Border(f, 1, 1, 1, 0.06)
    f.heads = {}
    for c, col in ipairs(columns) do
        local h = CreateFrame("Button", nil, f)
        local nextX = columns[c + 1] and columns[c + 1][2] or width
        h:SetSize(nextX - col[2], ROW_H)
        h:SetPoint("TOPLEFT", col[2], -3)
        local l = UI.Label(h, col[1], "GameFontNormal")
        l:SetPoint("LEFT", 10, 0)
        l:SetTextColor(A[1], A[2], A[3])
        h.label = l
        if sortable then
            local hl = h:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04)
            h:SetScript("OnClick", function()
                f.offset = 0   -- a new order starts at the top
                if f.sortCol ~= c then f.sortCol, f.sortDesc = c, false
                elseif not f.sortDesc then f.sortDesc = true
                else f.sortCol, f.sortDesc = nil, false end
                if f.lastList then f:Fill(f.lastList, f.lastEmpty) end
            end)
        else
            h:EnableMouse(false)
        end
        f.heads[c] = h
    end
    f.rows = {}
    for r = 1, maxRows do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(width - 2, ROW_H)
        row:SetPoint("TOPLEFT", 1, -6 - ROW_H * r)
        if r % 2 == 0 then UI.Fill(row, 1, 1, 1, 0.025) end
        row.cells = {}
        row.hit = CreateFrame("Button", nil, row)   -- over the character's name (reveal)
        row.hit:SetHeight(ROW_H)
        row.hit:SetScript("OnClick", function()
            if row.onClick then row.onClick() elseif row.key then Reveal(row.key) end
        end)
        row.hit:SetScript("OnDoubleClick", function() if row.onDouble then row.onDouble() end end)
        row.hit:SetScript("OnEnter", function(self)
            if row.onClick then
                if row.clickTip then
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:SetText(row.clickTip, 1, 1, 1)
                    GameTooltip:Show()
                end
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Click: first name, again: full name", 1, 1, 1)
            GameTooltip:AddLine(("Back to the privacy name with a third click or after %d seconds."):format(REVEAL_TIME), 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        row.hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row.hit:Hide()
        -- an action at the row's end (e.g. delete), when the row has one
        row.act = UI.TextButton(row, "x", function() if row.action then row.action() end end, 20)
        row.act:SetPoint("RIGHT", -4, 0)
        row.act:HookScript("OnEnter", function(self)
            if not row.actionTip then return end
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(row.actionTip, 1, 1, 1)
            GameTooltip:Show()
        end)
        row.act:HookScript("OnLeave", function() GameTooltip:Hide() end)
        row.act:Hide()
        for c, col in ipairs(columns) do
            local l = UI.Label(row, "")
            -- the privacy filter leaves these alone: they hold privacy names already, or a name
            -- revealed on purpose (it would put the privacy name back, or "(team member)")
            l.mmtShowsReal = true
            l:SetPoint("LEFT", col[2] + 9, 0)
            local nextX = columns[c + 1] and columns[c + 1][2] or (width - 24)   -- room for the row action
            l:SetWidth(nextX - col[2] - 14)
            l:SetJustifyH("LEFT")
            l:SetWordWrap(false)
            row.cells[c] = l
        end
        f.rows[r] = row
    end
    f.more = UI.Label(f, "")
    f.more:SetTextColor(0.55, 0.55, 0.55)
    revealTables[#revealTables + 1] = f
    -- scrolling: more rows than fit -> mouse wheel, or the arrows at the top / bottom center
    if scroll then
        local function Arrow(up)
            local b = CreateFrame("Button", nil, f)
            b:SetSize(28, 14)
            b:SetFrameLevel(f:GetFrameLevel() + 5)
            local t = b:CreateTexture(nil, "OVERLAY")
            t:SetSize(14, 14)
            t:SetPoint("CENTER")
            t:SetTexture(up and "Interface\\Buttons\\Arrow-Up-Up" or "Interface\\Buttons\\Arrow-Down-Up")
            t:SetVertexColor(A[1], A[2], A[3])
            if up then t:SetPoint("CENTER", 0, -2) else t:SetPoint("CENTER", 0, 2) end
            b:SetScript("OnClick", function() f:Scroll(up and -1 or 1) end)
            b:Hide()
            return b
        end
        f.up, f.down = Arrow(true), Arrow(false)
        -- just outside the table, so they cover neither the headings nor the last row
        f.up:SetPoint("BOTTOM", f, "TOP", 0, 0)
        f.down:SetPoint("TOP", f, "BOTTOM", 0, 0)
        f:EnableMouseWheel(true)
        f:SetScript("OnMouseWheel", function(_, delta) f:Scroll(delta > 0 and -1 or 1) end)
        function f:Scroll(step)
            local list = self.lastList
            if not list then return end
            local maxOff = math.max(0, #list - maxRows)
            local off = math.max(0, math.min(maxOff, self.offset + step))
            if off ~= self.offset then self.offset = off self:Fill(list, self.lastEmpty, true) end
        end
    end
    function f:Fill(list, emptyText, scrolled)
        self.lastList, self.lastEmpty = list, emptyText
        for c, h in ipairs(self.heads) do
            h.label:SetText(columns[c][1] .. (self.sortCol == c and (self.sortDesc and "  v" or "  ^") or ""))
        end
        if self.sortCol then
            local col, desc, idx = self.sortCol, self.sortDesc, {}
            for i, e in ipairs(list) do idx[e] = i end
            local sorted = {}
            for i, e in ipairs(list) do sorted[i] = e end
            table.sort(sorted, function(a, b)
                local x, y = a.sort and a.sort[col], b.sort and b.sort[col]
                if type(x) == "string" then x = x:lower() end
                if type(y) == "string" then y = y:lower() end
                if x == nil and y == nil or x == y or type(x) ~= type(y) then
                    if x == nil and y ~= nil then return false end
                    if y == nil and x ~= nil then return true end
                    return idx[a] < idx[b]
                end
                if desc then return x > y end
                return x < y
            end)
            list = sorted
        end
        local n = math.min(#list, maxRows)
        local off = 0
        if scroll then
            self.offset = math.max(0, math.min(self.offset, #list - maxRows))
            off = self.offset
            self.sortedList = list
        end
        for r, row in ipairs(self.rows) do
            local e = list[off + r]
            row:SetShown(e ~= nil)
            row.key = e and e.reveal
            row.onClick, row.onDouble, row.clickTip = e and e.onClick, e and e.onDouble, e and e.clickTip
            row.hit:SetShown((row.key ~= nil or row.onClick ~= nil) and r <= maxRows)
            row.action, row.actionTip = e and e.action, e and e.actionTip
            row.act:SetShown(row.action ~= nil)
            if e then
                local rc = e.revealCol or 1
                for c, cell in ipairs(row.cells) do
                    local text = e[c] or ""
                    local col = (c == 1 and e.first) or e.color or { 0.85, 0.85, 0.85 }
                    if c == rc and e.reveal then
                        local real = RevealText(e.reveal)
                        if real then text, col = real, { 1, 0.82, 0 } end
                    end
                    cell:SetText(text)
                    cell:SetTextColor(col[1], col[2], col[3])
                end
                if row.onClick then   -- the whole row
                    row.hit:ClearAllPoints()
                    row.hit:SetPoint("TOPLEFT")
                    row.hit:SetPoint("BOTTOMRIGHT", -26, 0)
                elseif row.key then
                    local x = columns[rc][2]
                    local nextX = columns[rc + 1] and columns[rc + 1][2] or width
                    row.hit:ClearAllPoints()
                    row.hit:SetPoint("LEFT", x, 0)
                    row.hit:SetWidth(nextX - x)
                end
            end
        end
        local note = (#list == 0 and (emptyText or "Nothing to show.")) or (not scroll and #list > maxRows and ("+ %d more"):format(#list - maxRows)) or ""
        if scroll then
            self.up:SetShown(off > 0)
            self.down:SetShown(off + maxRows < #list)
        end
        self.more:SetText(note)
        self.more:ClearAllPoints()
        self.more:SetPoint("TOPLEFT", 10, -6 - ROW_H * (n + 1) - 2)
        self:SetHeight(12 + ROW_H * (n + 1) + (note ~= "" and ROW_H or 0))
    end
    return f
end

-- a panel: title (+ a summary next to it), a row of quick settings, then the content
-- from panel.top down. quick = { { text, get, set, tip }, ... }
local function Panel(parent, title, quick)
    local p = CreateFrame("Frame", nil, parent)
    p:SetWidth(Next.PAGE_W)
    p.title = UI.Label(p, title, "GameFontNormal")
    p.title:SetPoint("TOPLEFT")
    p.title:SetTextColor(A[1], A[2], A[3])
    p.summary = UI.Label(p, "")
    p.summary:SetPoint("LEFT", p.title, "RIGHT", 12, 0)
    p.summary:SetTextColor(0.75, 0.75, 0.75)
    p.checks = {}
    local y = -22
    if quick and #quick > 0 then
        local x = 0
        for _, q in ipairs(quick) do
            local probe = UI.Label(p, q[1])
            local w = math.floor(probe:GetStringWidth() + 34)
            probe:Hide()
            local c = UI.Check(p, w, q[1], q[2], function(v) q[3](v) ns.Fire("DASHBOARD_CHANGED") end, q[4])
            if x > 0 and x + w > Next.PAGE_W then x, y = 0, y - 22 end
            c:SetPoint("TOPLEFT", x, y)
            x = x + w + 18
            p.checks[#p.checks + 1] = c
        end
        y = y - 28
    end
    p.top = y   -- where the content starts
    return p
end

---------------------------------------------------------------------------
-- The gold chart (earned green, spent red, per day)
---------------------------------------------------------------------------
local function NiceTop(v)
    local g = math.max(1, v / 10000)
    local p = 10 ^ math.floor(math.log10(g))
    for _, m in ipairs({ 1, 2, 2.5, 5, 10 }) do
        if m * p >= g then return m * p * 10000 end
    end
    return 10 * p * 10000
end

local MAX_BARS = 8
local function Chart(parent, width, height)
    local CHART_H = height or CHART_H
    local c = CreateFrame("Frame", nil, parent)
    c:SetSize(width, CHART_H)
    UI.Fill(c, 1, 1, 1, 0.02)
    UI.Border(c, 1, 1, 1, 0.06)
    local PAD_L, PAD_R, PAD_T, PAD_B = 56, 10, 12, 22
    local plotW, plotH = width - PAD_L - PAD_R, CHART_H - PAD_T - PAD_B
    c.grid, c.groups = {}, {}
    for i = 1, 3 do
        local g = c:CreateTexture(nil, "BORDER")
        g:SetColorTexture(1, 1, 1, i == 1 and 0.12 or 0.05)
        g:SetHeight(1)
        g:SetPoint("BOTTOMLEFT", PAD_L, PAD_B + plotH * (i - 1) / 2)
        g:SetWidth(plotW)
        local l = UI.Label(c, "")
        l:SetPoint("RIGHT", g, "LEFT", -6, 0)
        l:SetTextColor(0.55, 0.55, 0.55)
        c.grid[i] = l
    end
    for i = 1, MAX_BARS do
        local grp = CreateFrame("Frame", nil, c)
        grp:SetHeight(plotH)
        grp.earn = grp:CreateTexture(nil, "ARTWORK")
        grp.earn:SetColorTexture(EARN[1], EARN[2], EARN[3], 0.8)
        grp.spend = grp:CreateTexture(nil, "ARTWORK")
        grp.spend:SetColorTexture(SPEND[1], SPEND[2], SPEND[3], 0.8)
        grp.day = UI.Label(c, "")
        grp.day:SetPoint("TOP", grp, "BOTTOM", 0, -5)
        grp.day:SetTextColor(0.6, 0.6, 0.6)
        grp.day:SetWordWrap(false)
        local hl = grp:CreateTexture(nil, "BACKGROUND")
        hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04); hl:Hide()
        grp:EnableMouse(true)
        grp:SetScript("OnEnter", function(self)
            hl:Show()
            local d = self.data
            if not d then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(d.title or d.label, 1, 1, 1)
            GameTooltip:AddDoubleLine("Earned", Money(d.e), 0.85, 0.85, 0.85, EARN[1], EARN[2], EARN[3])
            GameTooltip:AddDoubleLine("Spent", Money(d.s), 0.85, 0.85, 0.85, SPEND[1], SPEND[2], SPEND[3])
            local net = d.e - d.s
            GameTooltip:AddDoubleLine("Net", (net < 0 and "-" or "") .. Money(math.abs(net)), 0.85, 0.85, 0.85, 1, 1, 1)
            if d.note then GameTooltip:AddLine(d.note, 0.6, 0.6, 0.6, true) end
            GameTooltip:Show()
        end)
        grp:SetScript("OnLeave", function() hl:Hide() GameTooltip:Hide() end)
        c.groups[i] = grp
    end
    c.empty = UI.Label(c, "", "GameFontHighlight")
    c.empty:SetPoint("CENTER")
    c.empty:SetTextColor(0.5, 0.5, 0.5)
    -- bars = { { label, e, s, title, note }, ... } (up to MAX_BARS), one earned / spent pair each
    function c:SetBars(bars, emptyText)
        local n = math.min(#bars, MAX_BARS)
        local hi = 0
        for i = 1, n do hi = math.max(hi, bars[i].e or 0, bars[i].s or 0) end
        local top = NiceTop(hi)
        self.grid[1]:SetText("0")
        self.grid[2]:SetText(Group(top / 2 / 10000) .. "g")
        self.grid[3]:SetText(Group(top / 10000) .. "g")
        local slot = plotW / math.max(1, n)
        local barW = math.min(26, math.floor(slot * 0.3))
        for i, grp in ipairs(self.groups) do
            local d = bars[i]
            grp:SetShown(i <= n)
            grp.day:SetShown(i <= n)
            if i <= n then
                grp.data = d
                grp:ClearAllPoints()
                grp:SetPoint("BOTTOMLEFT", PAD_L + (i - 1) * slot, PAD_B)
                grp:SetWidth(slot)
                local function Place(tex, v, dx)
                    tex:ClearAllPoints()
                    tex:SetWidth(barW)
                    tex:SetHeight(math.max(1, plotH * (v or 0) / top))
                    tex:SetPoint("BOTTOMLEFT", slot / 2 + dx, 0)
                    tex:SetShown((v or 0) > 0)
                end
                Place(grp.earn, d.e, -barW - 1)
                Place(grp.spend, d.s, 1)
                grp.day:SetText(d.label or "")
                grp.day:SetWidth(slot - 2)
            end
        end
        self.empty:SetText(hi == 0 and (emptyText or "Nothing earned or spent in the last 7 days.") or "")
    end
    -- days = { { "YYYY-MM-DD", earned, spent }, ... }
    function c:SetData(days)
        local bars = {}
        for i, d in ipairs(days) do
            local y, m, dd = (d[1] or ""):match("^(%d+)-(%d+)-(%d+)$")
            bars[i] = { label = y and (date("%a", time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })) .. " " .. tonumber(dd)) or "",
                e = d[2], s = d[3], title = d[1] }
        end
        self:SetBars(bars)
    end
    return c
end

-- the chart with its heading and totals line, as one block
local function FlowBlock(parent, width, height)
    width, height = width or Next.PAGE_W, height or CHART_H
    local b = CreateFrame("Frame", nil, parent)
    b:SetSize(width, height + 40)
    local head = UI.Label(b, "Earned and spent, last 7 days", "GameFontNormal")
    head:SetPoint("TOPLEFT")
    head:SetTextColor(A[1], A[2], A[3])
    local sums = UI.Label(b, "")
    sums:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    local chart = Chart(b, width, height)
    chart:SetPoint("TOPLEFT", sums, "BOTTOMLEFT", 0, -8)
    local none = UI.Label(b, "The chart needs the Statistics module.", "GameFontHighlight")
    none:SetPoint("CENTER", chart)
    none:SetTextColor(0.5, 0.5, 0.5)
    function b:Refresh()
        local S = Stats()
        chart:SetShown(S ~= nil)
        none:SetShown(S == nil)
        if not S then sums:SetText("") return end
        local days = S.Flow(DAYS)
        chart:SetData(days)
        local e, s = 0, 0
        for _, d in ipairs(days) do e, s = e + d[2], s + d[3] end
        head:SetText("Earned and spent, last 7 days")
        sums:SetText(("|cff66dd66Earned %s|r   |cffee6666Spent %s|r   Net %s" .. (width < Next.PAGE_W and "" or "   |cff888888(all accounts)|r")):format(
            Money(e), Money(s), (e >= s and "" or "-") .. Money(math.abs(e - s))))
    end
    -- the last 7 days as one pair of bars per group (account / profile)
    function b:ShowGroups(title, bars, emptyText)
        local S = Stats()
        chart:SetShown(S ~= nil)
        none:SetShown(S == nil)
        if not S then sums:SetText("") return end
        head:SetText(title)
        chart:SetBars(bars, emptyText)
        local e, s = 0, 0
        for _, d in ipairs(bars) do e, s = e + (d.e or 0), s + (d.s or 0) end
        sums:SetText(("|cff66dd66Earned %s|r   |cffee6666Spent %s|r   Net %s"):format(
            Money(e), Money(s), (e >= s and "" or "-") .. Money(math.abs(e - s))))
    end
    return b
end

---------------------------------------------------------------------------
-- Buy List (Vendor/Trade/Mail): the list in a small window beside the settings
-- window; Add / Edit / Delete use the same editor as /mmt.
---------------------------------------------------------------------------
local buyWin
local function BuyList() ns.db.merchant.buyList = ns.db.merchant.buyList or {} return ns.db.merchant.buyList end
local function OpenBuyList()
    local window = _G.MMTNextFrame
    local f = buyWin
    if not f then
        local W, ROWS = 360, 12
        f = CreateFrame("Frame", nil, window)
        f:SetFrameLevel(window:GetFrameLevel() + 45)
        f:SetSize(W + 24, 120 + ROWS * ROW_H)
        f:EnableMouse(true)
        UI.Fill(f, 0.05, 0.05, 0.06, 0.97)
        UI.Border(f, 0.22, 0.22, 0.24, 1)
        local t = UI.Label(f, "Buy List", "GameFontNormalLarge")
        t:SetPoint("TOPLEFT", 12, -10)
        t:SetTextColor(A[1], A[2], A[3])
        local close = UI.TextButton(f, "x", function() f:Hide() end, 20)
        close:SetPoint("TOPRIGHT", -6, -6)
        local buy = UI.Check(f, W, "Buy up to the count at vendors", function() return ns.db.merchant.buy end,
            function(v) ns.db.merchant.buy = v end,
            "At a vendor that sells them, the items below are bought until the character carries the quantity (gold only). Each item is bought by the characters chosen for it.")
        buy:SetPoint("TOPLEFT", 12, -36)
        f.buy = buy
        local sel
        local tbl = Table(f, W, { { "Item", 0 }, { "Quantity", 200 }, { "Characters", 270 } }, ROWS)
        tbl:SetPoint("TOPLEFT", 12, -64)
        f.tbl = tbl
        local function Refresh()
            buy.Refresh()
            local rows = {}
            for i, e in ipairs(BuyList()) do
                local chars = ns.BuyEntryChars(e)
                rows[#rows + 1] = { e.name or ("item " .. tostring(e.itemID)), tostring(e.count or 0),
                    not chars and "|cff999999all|r" or (#chars == 1 and ns.ShownName(chars[1])) or (#chars .. " characters"),
                    color = i == sel and { 1, 0.82, 0 } or nil, first = i == sel and { 1, 0.82, 0 } or { 1, 1, 1 },
                    onClick = function() sel = i f.Refresh() end,
                    onDouble = function() sel = i ns.OpenBuyEditor(window, i, f.Refresh) end,
                    clickTip = "Click to select, double-click to edit" }
            end
            tbl:Fill(rows, "Nothing on the buy list yet.")
        end
        f.Refresh = Refresh
        local third = math.floor((W - 12) / 3)
        local add = UI.Button(f, third, "Add Item", function()
            ns.OpenBuyEditor(window, nil, function(i) sel = i Refresh() end)
        end)
        add:SetPoint("BOTTOMLEFT", 12, 12)
        local edit = UI.Button(f, third, "Edit", function()
            if sel and BuyList()[sel] then ns.OpenBuyEditor(window, sel, Refresh) end
        end)
        edit:SetPoint("LEFT", add, "RIGHT", 6, 0)
        local del = UI.Button(f, third, "Delete", function()
            if not (sel and BuyList()[sel]) then return end
            local e = BuyList()[sel]
            UI.Confirm(("Remove %s from the buy list?"):format(e.name or "this item"), "Remove", function()
                table.remove(BuyList(), sel)
                sel = nil
                Refresh()
            end, "Cancel")
        end)
        del:SetPoint("LEFT", edit, "RIGHT", 6, 0)
        local hint = UI.Label(f, "Click a row to select it, double-click to edit it.")
        hint:SetPoint("BOTTOMLEFT", add, "TOPLEFT", 0, 6)
        hint:SetTextColor(0.5, 0.5, 0.5)
        -- bottom right of the window: the item editor opens top right
        f:SetPoint("BOTTOMLEFT", window, "BOTTOMRIGHT", 6, 0)
        buyWin = f
    end
    if f:IsShown() then f:Hide() return end
    f.Refresh()
    f:Show()
end

-- quick settings beside the gold chart: loot (Loot Distribution) and trading / buying (core)
GoldQuickSettings = function(parent, width)
    local q = CreateFrame("Frame", nil, parent)
    q:SetWidth(width)
    local L = rawget(_G, "MMT") and MMT.LootDashboard
    local S = Stats()
    local y = 0
    local refresh = {}
    local function Head(text, big)
        local h = UI.Label(q, text, big and "GameFontNormalLarge" or "GameFontNormal")
        h:SetPoint("TOPLEFT", 0, y)
        if big then h:SetTextColor(1, 1, 1) else h:SetTextColor(A[1], A[2], A[3]) end
        y = y - (big and 24 or 20)
    end
    Head("Quick Settings", true)
    local function Place(w, h)
        w:SetPoint("TOPLEFT", 0, y)
        y = y - (h or 24)
        if w.Refresh then refresh[#refresh + 1] = w end
    end
    Head("Loot")
    if L then
        local apply = UI.TextButton(q, "Apply now", function()
            local ok, err = L.Apply()
            ns.Print("%s", ok and "Loot settings applied." or (err or "Could not apply the loot settings."))
        end, 80)
        apply:SetPoint("TOPRIGHT", 0, 2)
        UI.Tooltip(apply, "Apply now", "Sets the loot method and threshold now (only the group leader can).")
        Place(UI.Dropdown(q, width, "Loot method", {
            { value = "freeforall", text = "Free for All" },
            { value = "roundrobin", text = "Round Robin" },
            { value = "master", text = "Master Looter" },
        }, function() return L.Get("method") end, function(v) L.Set("method", v) end), 24)
        local qualities = {}
        for i = 0, 5 do qualities[#qualities + 1] = { value = i, text = ns.QualityName(i) } end
        Place(UI.Dropdown(q, width, "Loot threshold", qualities, function() return L.Get("threshold") end, function(v) L.Set("threshold", v) end), 24)
        Place(UI.Dropdown(q, width, "Master looter", function()
            local l = { { value = "LEADER", text = "Group leader" } }
            for _, key in ipairs(ns.SortedMembers()) do l[#l + 1] = { value = key, text = ns.ShownName(key) } end
            return l
        end, function() return L.Get("looter") end, function(v) L.Set("looter", v) end), 24)
        Place(UI.Slider(q, width, "Keep free bag slots", 0, 20, 1, function() return L.Get("reserve") or 0 end,
            function(v) L.Set("reserve", v) end), 34)
    else
        local n = UI.Label(q, "Needs the Loot Distribution module.")
        n:SetTextColor(0.5, 0.5, 0.5)
        Place(n, 22)
    end
    y = y - 4
    Head("Trading and buying")
    local fill = UI.Check(q, width - 110, "Fill trades from role rules", function() return ns.db.trade.enabled end,
        function(v) ns.db.trade.enabled = v end,
        "When you open a trade with a team member, the items their roles ask for go into the trade window. You still accept the trade yourself.")
    local buyBtn = UI.Button(q, 100, "Buy List", OpenBuyList)
    buyBtn:SetPoint("TOPRIGHT", 0, y + 2)
    UI.Tooltip(buyBtn, "Buy List", "Items bought at vendors up to a quantity: see, add, edit and remove them.")
    Place(fill, 26)
    -- this account's name (WoW1, WoW2, ...: shared with the team), renamable
    if S then
        local row = CreateFrame("Frame", nil, q)
        row:SetSize(width, 22)
        local nl = UI.Label(row, "This account's name")
        nl:SetPoint("LEFT")
        local box = UI.EditBox(row, 110, "", function(text, b) S.SetAccountName(text) b:ClearFocus() end)
        box:SetPoint("LEFT", 130, 0)
        local hint = UI.Label(row, "")
        hint:SetPoint("LEFT", box, "RIGHT", 8, 0)
        hint:SetTextColor(0.55, 0.55, 0.55)
        UI.Tooltip(box, "Account name", "WoW1, WoW2, ...: the lowest name no other account of the team uses, like the licenses in your Battle.net account. Type your own (up to 16 characters) and press Enter to match your licenses; empty it and press Enter for the automatic name. Shared with the team.")
        row.Refresh = function()
            local name, custom = S.AccountName()
            if not box:HasFocus() then box:SetText(custom and name or "") end
            box.UpdatePlaceholder()
            hint:SetText(custom and "(renamed)" or ("automatic: " .. name))
        end
        Place(row, 26)
    end
    q:SetHeight(-y)
    function q:Refresh()
        for _, w in ipairs(refresh) do pcall(w.Refresh) end
        if buyWin and buyWin:IsShown() then buyWin.Refresh() end
    end
    return q
end

---------------------------------------------------------------------------
-- The tiles: key, label, Fill(tile) and Panel(parent) -> panel with Refresh()
---------------------------------------------------------------------------
local TILES, BY_KEY = {}, {}
local function Def(d) TILES[#TILES + 1] = d; BY_KEY[d.key] = d end

-- Gold ----------------------------------------------------------------------
Def({ key = "gold", label = "Total gold", needs = "Statistics",
    Fill = function(t)
        local S = Stats()
        if not S then
            t:Value("-", GREY)
            t.tip = function(tt) tt:SetText("Total gold", 1, 1, 1) tt:AddLine("Needs the Statistics module.", 0.9, 0.9, 0.9) end
            return
        end
        local copper, chars = S.Gold()
        t:Value(Group(math.floor(copper / 10000)), { 1, 0.82, 0 }, "Interface\\MoneyFrame\\UI-GoldIcon")
        t.tip = function(tt)
            tt:SetText("Total gold", 1, 1, 1)
            tt:AddLine(("%s on %d characters of all your accounts (as Statistics last saw them)."):format(Money(copper), chars), 0.9, 0.9, 0.9, true)
        end
    end,
    Panel = function(parent)
        local S = Stats()
        local p = Panel(parent, "Gold, loot and goblins")
        -- on the heading's row, right: aggregate by, and which account / profile to show
        local aggregate, filter = "CHAR", "ALL"
        local function Choices()
            local l = { { value = "ALL", text = "All" } }
            local seen, accounts = {}, {}
            for _, e in ipairs(S and S.GoldByChar() or {}) do
                if not seen[e.account] then seen[e.account] = true accounts[#accounts + 1] = e end
            end
            if #accounts > 0 then
                l[#l + 1] = { header = true, text = "Account" }
                for _, e in ipairs(accounts) do l[#l + 1] = { value = "acc:" .. e.account, text = e.account .. (e.own and " (this)" or "") } end
            end
            local profiles = {}
            for name in pairs(MMTDB.profiles or {}) do profiles[#profiles + 1] = name end
            table.sort(profiles)
            if #profiles > 0 then
                l[#l + 1] = { header = true, text = "Profile" }
                for _, name in ipairs(profiles) do l[#l + 1] = { value = "prof:" .. name, text = name .. (name == ns.profileName and " (active)" or "") } end
            end
            return l
        end
        local show = UI.Dropdown(p, 220, "Show", Choices, function() return filter end, function(v) filter = v p:Refresh() end)
        show:SetPoint("TOPRIGHT", 0, 3)
        local agg = UI.Dropdown(p, 230, "Aggregate by", {
            { value = "CHAR", text = "Characters" },
            { value = "ACCOUNT", text = "Account" },
            { value = "PROFILE", text = "Profile" },
        }, function() return aggregate end, function(v) aggregate = v p:Refresh() end)
        agg:SetPoint("RIGHT", show, "LEFT", -10, 0)
        show:SetShown(S ~= nil)
        agg:SetShown(S ~= nil)
        UI.Tooltip(agg, "Aggregate by", "Characters: one row each. Account / Profile: one row per account or profile with the gold and Reals added up and its characters listed; the chart shows the last 7 days per account or profile instead of per day.")

        local top = p.top - 6
        -- one table per view (Characters / by account / by profile), the one in use is shown
        local byChar = Table(p, Next.PAGE_W, { { "Slot #", 0 }, { "Character", 56 }, { "Gold", 230 }, { "Reals", 370 }, { "Account", 450 }, { "Profiles", 590 } }, 11, true, true)
        byChar:SetPoint("TOPLEFT", 0, top)
        local byAcc = Table(p, Next.PAGE_W, { { "Account", 0 }, { "Gold", 150 }, { "Reals", 290 }, { "Characters", 370 } }, 11, true, true)
        byAcc:SetPoint("TOPLEFT", 0, top)
        local byProf = Table(p, Next.PAGE_W, { { "Profile", 0 }, { "Gold", 150 }, { "Reals", 290 }, { "Characters", 370 } }, 11, true, true)
        byProf:SetPoint("TOPLEFT", 0, top)

        -- below the table: earned / spent (left half) and quick settings (right half)
        local HALF = math.floor((Next.PAGE_W - 20) / 2)
        local flow = FlowBlock(p, HALF, 140)
        local quick = GoldQuickSettings(p, HALF)

        -- the slot of a character and the profile it counts in: the active profile, else the
        -- first other profile it is in (by name); also that profile's place in the order
        local function SlotOf(key)
            for i, k in ipairs(ns.SortedMembers()) do if k == key then return i, ns.profileName, 0 end end
            local others = {}
            for name in pairs(MMTDB.profiles or {}) do if name ~= ns.profileName then others[#others + 1] = name end end
            table.sort(others)
            for pi, name in ipairs(others) do
                local team = MMTDB.profiles[name].team
                if type(team) == "table" and team[key] then
                    local n, mine = 1, team[key].order or 999
                    for k, m in pairs(team) do
                        local o = m.order or 999
                        if k ~= key and (o < mine or (o == mine and k < key)) then n = n + 1 end
                    end
                    return n, name, pi
                end
            end
        end

        -- the characters shown (the "Show" filter), with their profiles and slot
        local function Characters()
            local out = {}
            for i, e in ipairs(S and S.GoldByChar() or {}) do
                local profiles = ns.ProfilesOf(e.key)
                if filter == "ALL" or filter == "acc:" .. e.account
                    or (filter:sub(1, 5) == "prof:" and InList(profiles, filter:sub(6))) then
                    e.profiles, e.index = profiles, i
                    e.slot, e.inProfile, e.profileIndex = SlotOf(e.key)
                    out[#out + 1] = e
                end
            end
            return out
        end

        local function DeleteAction(row, e)
            if not (S.DeleteChar and not S.CannotDelete(e.key)) then return end
            local key, shown = e.key, ns.ShownName(e.key)
            row.actionTip = "Delete this character from MMT's statistics"
            row.action = function()
                UI.Confirm(("Delete %s (%s) from MMT's statistics?\n\nFor a character that no longer exists: its gold, craft cooldowns and mail count go on every client of the team. If it logs in again, it comes back."):format(shown, e.account),
                    "Delete", function()
                        local ok, why = S.DeleteChar(key)
                        if not ok then ns.Print("%s", why or "Could not delete it.") end
                    end, "Cancel")
            end
        end

        local function FillChars(chars)
            local rows = {}
            for _, e in ipairs(chars) do
                local active = e.inProfile == ns.profileName
                local slot = e.slot
                local row = { slot and (active and tostring(slot) or ("|cff888888%d|r"):format(slot)) or "|cff888888-|r",
                    ns.ShownName(e.key), Money(e.g), e.r and tostring(e.r) or "|cff888888-|r",
                    e.account .. (e.own and "  |cff888888(this)|r" or ""),
                    #e.profiles > 0 and table.concat(e.profiles, ", ") or "|cff888888-|r",
                    sort = { slot and (e.profileIndex * 1000 + slot) or 99999, ns.ShownName(e.key), e.g, e.r or -1, e.account, e.profiles[1] },
                    reveal = e.key, revealCol = 2,
                    -- default order: the active profile's team in slot order, then each other profile's
                    -- team (by name) in slot order, then characters in no profile by account and gold
                    order = slot and (e.profileIndex * 1000 + slot) or (100000 + e.index) }
                DeleteAction(row, e)
                rows[#rows + 1] = row
            end
            table.sort(rows, function(a, b) return a.order < b.order end)
            byChar:Fill(rows, S and (filter == "ALL" and "No gold recorded yet." or "No character matches.") or "Needs the Statistics module.")
            flow:Refresh()
        end

        -- groups: { { name, title, chars = { e, ... }, own, e, s, note } } -> table rows and chart bars
        local function FillGroups(tbl, groups, what)
            local rows, bars = {}, {}
            for _, gr in ipairs(groups) do
                local gold, reals, anyReal, names = 0, 0, false, {}
                for _, e in ipairs(gr.chars) do
                    gold = gold + (e.g or 0)
                    if e.r then reals, anyReal = reals + e.r, true end
                    names[#names + 1] = ns.ShownName(e.key)
                end
                rows[#rows + 1] = { gr.title, Money(gold), anyReal and tostring(reals) or "|cff888888-|r", table.concat(names, ", "),
                    first = { 1, 1, 1 }, sort = { gr.order, gold, reals, names[1] } }
                bars[#bars + 1] = { label = gr.name, title = gr.title, e = gr.e or 0, s = gr.s or 0, note = gr.note }
            end
            tbl:Fill(rows, S and ("No " .. what .. " to show.") or "Needs the Statistics module.")
            flow:ShowGroups(("Earned and spent, last 7 days, by %s"):format(what), bars,
                ("Nothing earned or spent in the last 7 days."))
        end

        local function FillAccounts(chars)
            local groups, byName = {}, {}
            for _, e in ipairs(chars) do
                local gr = byName[e.account]
                if not gr then
                    gr = { name = e.account, title = e.account .. (e.own and " (this)" or ""), chars = {}, order = e.order or #groups + 1 }
                    gr.e, gr.s = S.AccountFlow(e.id, DAYS)
                    byName[e.account] = gr
                    groups[#groups + 1] = gr
                end
                gr.chars[#gr.chars + 1] = e
            end
            FillGroups(byAcc, groups, "account")
        end

        local function FillProfiles(chars)
            local names = {}
            for name in pairs(MMTDB.profiles or {}) do names[#names + 1] = name end
            table.sort(names, function(a, b)   -- the active profile first
                if (a == ns.profileName) ~= (b == ns.profileName) then return a == ns.profileName end
                return a < b
            end)
            local groups = {}
            for i, name in ipairs(names) do
                local gr = { name = name, title = name .. (name == ns.profileName and " (active)" or ""), chars = {}, order = i, e = 0, s = 0 }
                local missing = 0
                for _, e in ipairs(chars) do
                    if InList(e.profiles, name) then
                        gr.chars[#gr.chars + 1] = e
                        if e.we or e.ws then gr.e, gr.s = gr.e + (e.we or 0), gr.s + (e.ws or 0) else missing = missing + 1 end
                    end
                end
                if missing > 0 then gr.note = ("%d of its characters sent no daily figures yet (older version)."):format(missing) end
                if #gr.chars > 0 then groups[#groups + 1] = gr end
            end
            -- characters in no profile
            local rest = { name = "No profile", title = "No profile", chars = {}, order = #names + 1, e = 0, s = 0 }
            for _, e in ipairs(chars) do
                if #e.profiles == 0 then
                    rest.chars[#rest.chars + 1] = e
                    rest.e, rest.s = rest.e + (e.we or 0), rest.s + (e.ws or 0)
                end
            end
            if #rest.chars > 0 then groups[#groups + 1] = rest end
            FillGroups(byProf, groups, "profile")
        end

        function p:Refresh()
            byChar:SetShown(aggregate == "CHAR")
            byAcc:SetShown(aggregate == "ACCOUNT")
            byProf:SetShown(aggregate == "PROFILE")
            local tbl = (aggregate == "ACCOUNT" and byAcc) or (aggregate == "PROFILE" and byProf) or byChar
            local chars = Characters()
            if aggregate == "ACCOUNT" then FillAccounts(chars)
            elseif aggregate == "PROFILE" then FillProfiles(chars)
            else FillChars(chars) end
            flow:ClearAllPoints()
            flow:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 0, -12)
            quick:ClearAllPoints()
            quick:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", HALF + 20, -12)
            if S then show.Refresh() agg.Refresh() end
            quick:Refresh()
            p:SetHeight(-top + tbl:GetHeight() + 12 + math.max(flow:GetHeight(), quick:GetHeight()))
        end
        return p
    end,
})

-- Craft cooldowns -------------------------------------------------------------
Def({ key = "crafts", label = "Craft cooldowns ready", needs = "Statistics",
    Fill = function(t)
        local S = Stats()
        local list = S and S.CraftCooldowns and S.CraftCooldowns()
        local ready = 0
        for _, e in ipairs(list or {}) do if e.readyAt == 0 then ready = ready + 1 end end
        if not list then t:Value("-", GREY)
        elseif #list == 0 then t:Value("0", GREY)
        else t:Value(("%d|cff888888 / %d|r"):format(ready, #list), ready > 0 and GREEN or nil) end
        t.tip = function(tt)
            tt:SetText("Craft cooldowns available", 1, 1, 1)
            if not list then tt:AddLine("Needs the Statistics module.", 0.9, 0.9, 0.9)
            elseif #list == 0 then tt:AddLine("None known yet: Transmute, Mooncloth and the Salt Shaker are read after login and shared by the team.", 0.9, 0.9, 0.9, true)
            else tt:AddLine(("%d of %d ready."):format(ready, #list), 0.9, 0.9, 0.9) end
        end
    end,
    Panel = function(parent)
        local S = Stats()
        local p = Panel(parent, "Craft cooldowns", S and {
            { "Track craft cooldowns", function() return S.Get("trackCraftCD") ~= false end, function(v) S.Set("trackCraftCD", v) end,
              "Transmute, Mooncloth and the Salt Shaker: read after login, every hour and after using one, and shared with the team." },
            { "Alert when ready", function() return S.Get("craftCDAlert") end, function(v) S.Set("craftCDAlert", v) end,
              "A chat line and a raid warning once a cooldown is ready (by the FTL leader's client for the team)." },
        })
        local tbl = Table(p, Next.PAGE_W, { { "Character", 0 }, { "Account", 170 }, { "Cooldown type", 290 }, { "Crafted last", 410 }, { "Remaining", 560 }, { "Available", 650 } }, 7, true, true)
        tbl:SetPoint("TOPLEFT", 0, p.top)

        -- history: every use, filtered by account, cooldown type or what was made
        local head = UI.Label(p, "History", "GameFontNormal")
        head:SetTextColor(A[1], A[2], A[3])
        local summary = UI.Label(p, "")
        summary:SetPoint("LEFT", head, "RIGHT", 12, 0)
        summary:SetTextColor(0.75, 0.75, 0.75)
        local filter = "ALL"
        local function Choices()
            local l = { { value = "ALL", text = "All" } }
            local accounts, types, made, seenA, seenT, seenM = {}, {}, {}, {}, {}, {}
            for _, e in ipairs(S and S.CraftHistory() or {}) do
                if e.account and not seenA[e.account] then seenA[e.account] = true accounts[#accounts + 1] = e.account end
                if not seenT[e.type] then seenT[e.type] = true types[#types + 1] = e.type end
                if e.made and not seenM[e.made] then seenM[e.made] = true made[#made + 1] = e.made end
            end
            table.sort(accounts) table.sort(types) table.sort(made)
            local function Section(title, list, prefix)
                if #list == 0 then return end
                l[#l + 1] = { header = true, text = title }
                for _, v in ipairs(list) do l[#l + 1] = { value = prefix .. v, text = v } end
            end
            Section("Account", accounts, "acc:")
            Section("Cooldown type", types, "type:")
            Section("Crafted", made, "made:")
            return l
        end
        local dd = UI.Dropdown(p, 260, "Show", Choices, function() return filter end, function(v) filter = v p:Refresh() end)
        local hist = Table(p, Next.PAGE_W, { { "Date", 0 }, { "Character", 130 }, { "Account", 300 }, { "Cooldown type", 420 }, { "Crafted", 560 } }, 9, true, true)
        local function Match(e)
            if filter == "ALL" then return true end
            local kind, v = filter:match("^(%a+):(.*)$")
            return (kind == "acc" and e.account == v) or (kind == "type" and e.type == v) or (kind == "made" and e.made == v)
        end

        function p:Refresh()
            local now, rows = time(), {}
            for _, e in ipairs(S and S.CraftCooldowns() or {}) do
                local left = e.readyAt > 0 and e.readyAt - now or 0
                rows[#rows + 1] = { ns.ShownName(e.key), (AccountCell(e.key)), e.type, e.made or "|cff888888-|r", Remaining(left),
                    left > 0 and When(e.readyAt) or "now",
                    color = left > 0 and { 0.8, 0.8, 0.8 } or GREEN, first = { 1, 1, 1 }, reveal = e.key,
                    sort = { ns.ShownName(e.key), AccountCell(e.key), e.type, e.made, left, e.readyAt } }
            end
            tbl:Fill(rows, S and "No craft cooldowns known yet." or "Needs the Statistics module.")
            for _, c in ipairs(p.checks) do c.Refresh() end

            -- the history below the list
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 0, -22)
            dd:ClearAllPoints()
            dd:SetPoint("RIGHT", p, "RIGHT", 0, 0)
            dd:SetPoint("TOP", head, "TOP", 0, 4)
            hist:ClearAllPoints()
            hist:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -10)
            local hrows, count, byMade = {}, 0, {}
            for _, e in ipairs(S and S.CraftHistory() or {}) do
                if Match(e) then
                    count = count + 1
                    local m = e.made or e.type
                    byMade[m] = (byMade[m] or 0) + 1
                    hrows[#hrows + 1] = { date("%Y-%m-%d %H:%M", e.t), ns.ShownName(e.key),
                        e.account and (e.account .. (e.own and "  |cff888888(this)|r" or "")) or "|cff888888-|r",
                        e.type, e.made or "|cff888888-|r", first = { 1, 1, 1 }, reveal = e.key, revealCol = 2,
                        sort = { e.t, ns.ShownName(e.key), e.account, e.type, e.made } }
                end
            end
            -- aggregated: how many of what
            local parts = {}
            for m, n in pairs(byMade) do parts[#parts + 1] = { m, n } end
            table.sort(parts, function(a, b) return a[2] > b[2] or (a[2] == b[2] and a[1] < b[1]) end)
            local txt = {}
            for i = 1, math.min(4, #parts) do txt[#txt + 1] = ("%s %d"):format(parts[i][1], parts[i][2]) end
            summary:SetText(count > 0 and (("%d used: %s%s"):format(count, table.concat(txt, ", "), #parts > 4 and ", ..." or "")) or "")
            hist:Fill(hrows, S and "No use recorded yet: from now on every Transmute, Mooncloth and Salt Shaker is kept here." or "Needs the Statistics module.")
            if S then dd.Refresh() end
            p:SetHeight(-p.top + tbl:GetHeight() + 22 + 20 + 10 + hist:GetHeight())
        end
        return p
    end,
})

-- Instances (the hourly limit) -----------------------------------------------------
Def({ key = "instances", label = "Instances this hour", needs = "Statistics",
    Fill = function(t)
        local S = Stats()
        if not (S and S.Instances) then
            t:Value("-", GREY)
            t.tip = function(tt) tt:SetText("Instances this hour", 1, 1, 1) tt:AddLine("Needs the Statistics module.", 0.9, 0.9, 0.9) end
            return
        end
        local cap, list = S.Instances()
        local n = #list
        t:Value(("%d|cff888888 / %d|r"):format(n, cap), n >= cap and RED or n == cap - 1 and AMBER or nil)
        t.tip = function(tt)
            tt:SetText("Instances this hour", 1, 1, 1)
            tt:AddLine(("This account entered %d of the %d instances the game allows per hour."):format(n, cap), 0.9, 0.9, 0.9, true)
            if n >= cap then tt:AddLine(("Limit reached: the next one at %s."):format(date("%H:%M", list[n - cap + 1].enter + 3600)), RED[1], RED[2], RED[3])
            elseif n > 0 then tt:AddLine(("The oldest entry frees up at %s."):format(date("%H:%M", list[1].enter + 3600)), 0.75, 0.75, 0.75) end
        end
    end,
    Panel = function(parent)
        local S = Stats()
        local p = Panel(parent, "Instances entered in the last hour", S and {
            { "Ask if a re-entered instance is the same", function() return S.Get("askSameInstance") ~= false end, function(v) S.Set("askSameInstance", v) end,
              "On entering an instance: new or the same one, its visit number, and how many instances this account entered in the last hour." },
        })
        local tbl = Table(p, Next.PAGE_W, { { "Entered", 0 }, { "Instance", 100 }, { "Character", 360 }, { "Account", 540 }, { "Frees up at", 680 } }, 10)
        tbl:SetPoint("TOPLEFT", 0, p.top)
        local note = UI.Label(p, "The limit is per account: these are this account's entries. Your other accounts each have their own.")
        note:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 0, -8)
        note:SetWidth(Next.PAGE_W)
        note:SetJustifyH("LEFT")
        note:SetTextColor(0.55, 0.55, 0.55)
        function p:Refresh()
            local rows = {}
            local cap, list = 5, {}
            if S then cap, list = S.Instances() end
            for _, e in ipairs(list) do
                -- an entry takes up its slot until an hour after it
                rows[#rows + 1] = { date("%H:%M", e.enter), e.name or "(removed from the list)", e.key and ns.ShownName(e.key) or "",
                    e.key and (AccountCell(e.key)) or "", date("%H:%M", e.enter + 3600), first = { 1, 1, 1 }, reveal = e.key, revealCol = 3 }
            end
            local n = #list
            p.summary:SetText(S and (("%d of %d used%s"):format(n, cap,
                n >= cap and ("; |cffff6666the next one at %s|r"):format(date("%H:%M", list[n - cap + 1].enter + 3600)) or "")) or "")
            tbl:Fill(rows, S and "No instance entered in the last hour." or "Needs the Statistics module.")
            for _, c in ipairs(p.checks) do c.Refresh() end
            p:SetHeight(-p.top + tbl:GetHeight() + 30)
        end
        return p
    end,
})

-- Quests ---------------------------------------------------------------------------
Def({ key = "quests", label = "Quests to turn in", needs = "Quest Tracker",
    Fill = function(t)
        local Q = Quests()
        if not Q then
            t:Value("-", GREY)
            t.tip = function(tt) tt:SetText("Quests ready to turn in", 1, 1, 1) tt:AddLine("Needs the Quest Tracker module.", 0.9, 0.9, 0.9) end
            return
        end
        local ready, unshared = 0, #Q.Unshared()
        for _, e in ipairs(Q.Members()) do ready = ready + e.ready end
        t:Value(tostring(ready) .. (unshared > 0 and " |cffffcc00!|r" or ""), ready > 0 and GREEN or nil)
        t.tip = function(tt)
            tt:SetText("Quests ready to turn in", 1, 1, 1)
            tt:AddLine(("%d ready across the team."):format(ready), 0.9, 0.9, 0.9)
            if unshared > 0 then tt:AddLine(("! %d quest(s) not everyone has."):format(unshared), AMBER[1], AMBER[2], AMBER[3]) end
        end
    end,
    Panel = function(parent)
        local Q = Quests()
        local quick
        if Q then
            local function Opt(text, key, tip) return { text, function() return Q.Get(key) end, function(v) Q.Set(key, v) end, tip } end
            quick = { Opt("Accept from NPCs", "acceptNPC"), Opt("Accept shared", "acceptShared"), Opt("Turn in completed", "turnIn"),
                Opt("Share new quests", "autoShare", "Share newly accepted quests with the group.") }
        end
        local p = Panel(parent, "Quests of the team", quick)
        local members = Table(p, Next.PAGE_W, { { "Character", 0 }, { "Account", 170 }, { "Ready", 300 }, { "Quests", 370 }, { "Ready to turn in", 440 } }, 6)
        members:SetPoint("TOPLEFT", 0, p.top)
        local head = UI.Label(p, "Not everyone has", "GameFontNormal")
        head:SetPoint("TOPLEFT", members, "BOTTOMLEFT", 0, -14)
        head:SetTextColor(A[1], A[2], A[3])
        local unshared = Table(p, Next.PAGE_W, { { "Quest", 0 }, { "Has it", 360 }, { "Missing", 440 } }, 6)
        unshared:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
        function p:Refresh()
            local rows, rows2 = {}, {}
            if Q then
                for _, e in ipairs(Q.Members()) do
                    rows[#rows + 1] = { ns.ShownName(e.key), (AccountCell(e.key)), e.known and tostring(e.ready) or "-", e.known and tostring(e.total) or "-",
                        e.known and table.concat(e.readyTitles, ", ") or "not synced yet",
                        color = e.ready > 0 and GREEN or nil, first = { 1, 1, 1 }, reveal = e.key }
                end
                for _, e in ipairs(Q.Unshared()) do
                    local names = {}
                    for _, key in ipairs(e.missing) do names[#names + 1] = ns.ShownName(key) end
                    rows2[#rows2 + 1] = { e.title or ("#" .. e.id), tostring(e.have), table.concat(names, ", "), first = { 1, 1, 1 } }
                end
            end
            members:Fill(rows, Q and "No team members." or "Needs the Quest Tracker module.")
            unshared:Fill(rows2, "Every team member has the same quests.")
            for _, c in ipairs(p.checks) do c.Refresh() end
            p:SetHeight(-p.top + members:GetHeight() + 34 + unshared:GetHeight())
        end
        return p
    end,
})

-- Mail ----------------------------------------------------------------------------
local function MailList()
    local list = {}
    for key, m in pairs(ns.MailCounts()) do list[#list + 1] = { key, m.n, m.at } end
    local S = Stats()
    if S and S.OtherMail then
        for key, m in pairs(S.OtherMail()) do list[#list + 1] = { key, m.n, m.at } end
    end
    table.sort(list, function(a, b) return (a[2] or 0) > (b[2] or 0) end)
    local waiting = {}
    for _, key in ipairs(ns.SortedMembers()) do
        if ns.HasMail and ns.HasMail(key) then waiting[key] = true end
    end
    return list, waiting
end
Def({ key = "mail", label = "Mails in inbox",
    Fill = function(t)
        local list, waiting = MailList()
        local total = 0
        for _, e in ipairs(list) do total = total + (e[2] or 0) end
        if #list == 0 then t:Value("-", GREY) else t:Value(Group(total) .. (next(waiting) and " |cff4fb3ff+|r" or "")) end
        t.tip = function(tt)
            tt:SetText("Mails in inbox", 1, 1, 1)
            tt:AddLine("Counted at each character's last mailbox visit; + = new mail since.", 0.9, 0.9, 0.9, true)
        end
    end,
    Panel = function(parent)
        local p = Panel(parent, "Mails per character")
        local tbl = Table(p, Next.PAGE_W, { { "Character", 0 }, { "Account", 220 }, { "Mails", 380 }, { "Counted", 470 }, { "New mail", 640 } }, 12)
        tbl:SetPoint("TOPLEFT", 0, p.top)
        function p:Refresh()
            local list, waiting = MailList()
            local rows = {}
            for _, e in ipairs(list) do
                rows[#rows + 1] = { ns.ShownName(e[1]), (AccountCell(e[1])), tostring(e[2] or 0), Ago(e[3]), waiting[e[1]] and "|cff4fb3ffyes|r" or "",
                    first = { 1, 1, 1 }, reveal = e[1] }
            end
            tbl:Fill(rows, "No counts yet: open a mailbox once on each character.")
            p:SetHeight(-p.top + tbl:GetHeight())
        end
        return p
    end,
})

---------------------------------------------------------------------------
-- Which tiles are shown (MMTDB.next)
---------------------------------------------------------------------------
local DEFAULT_ON = { gold = true, crafts = true, instances = true, quests = true, mail = true }
local function Saved()
    MMTDB.next = MMTDB.next or {}
    local s = MMTDB.next
    if type(s.dashOrder) ~= "table" then s.dashOrder = {} end
    -- drop unknown / doubled keys; tiles added later go to the end
    local seen = {}
    for i = #s.dashOrder, 1, -1 do
        local k = s.dashOrder[i]
        if not BY_KEY[k] or seen[k] then table.remove(s.dashOrder, i) else seen[k] = true end
    end
    for _, d in ipairs(TILES) do if not seen[d.key] then s.dashOrder[#s.dashOrder + 1] = d.key end end
    if type(s.dashOn) ~= "table" then
        s.dashOn = {}
        for k in pairs(DEFAULT_ON) do s.dashOn[k] = true end
    end
    -- room for a 5th tile (1.4.35): Mail comes on once, unless 5 are on already
    if not s.dashFive then
        s.dashFive = true
        local n = 0
        for k, v in pairs(s.dashOn) do if v and BY_KEY[k] then n = n + 1 end end
        if n < MAX_TILES then s.dashOn.mail = true end
    end
    return s
end
local function Shown()
    local s, out = Saved(), {}
    for _, k in ipairs(s.dashOrder) do
        if s.dashOn[k] and #out < MAX_TILES then out[#out + 1] = k end
    end
    return out
end
local function CountOn()
    local n = 0
    for k, v in pairs(Saved().dashOn) do if v and BY_KEY[k] then n = n + 1 end end
    return n
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
Next.RegisterPage("dashboard", function(body)
    local tiles, panels = {}, {}
    local open                          -- key of the open panel, or nil
    local row = CreateFrame("Frame", nil, body)
    row:SetPoint("TOPLEFT")
    row:SetSize(Next.PAGE_W, TILE_H)
    local area = CreateFrame("Frame", nil, body)   -- below the tiles: a panel, or the gold chart
    area:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -16)
    area:SetPoint("BOTTOMRIGHT")
    local flow = FlowBlock(area)
    flow:SetPoint("TOPLEFT")

    local Refresh
    local function Layout()
        local shown = Shown()
        for _, t in pairs(tiles) do t:Hide() end
        for i, k in ipairs(shown) do
            local t = tiles[k]
            if not t then
                t = Tile(row, BY_KEY[k].label)
                t:SetScript("OnClick", function()
                    open = (open ~= k) and k or nil
                    Refresh()
                    if open and panels[open] then Next.SlideIn(panels[open]) end
                    if GameTooltip:IsOwned(t) then t:GetScript("OnEnter")(t) end
                end)
                tiles[k] = t
            end
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", (i - 1) * (TILE_W + TILE_GAP), 0)
            t:Show()
        end
        -- the panel of a tile that was switched off closes
        local still = false
        for _, k in ipairs(shown) do if k == open then still = true end end
        if not still then open = nil end
    end

    Refresh = function()
        Layout()
        for k, t in pairs(tiles) do
            if t:IsShown() then
                if not pcall(BY_KEY[k].Fill, t) then t:Value("?", RED) end
                t.border:SetShown(open == k)
            end
        end
        if open and not panels[open] then
            local ok, p = pcall(BY_KEY[open].Panel, area)
            if ok and p then p:SetPoint("TOPLEFT") panels[open] = p end
        end
        for k, p in pairs(panels) do p:SetShown(k == open) end
        flow:SetShown(open == nil or not panels[open])
        if open and panels[open] then pcall(panels[open].Refresh, panels[open])
        else flow:Refresh() end
    end
    body.Refresh = Refresh

    -- live: Statistics / Quest Tracker changes and the quick settings redraw; every
    -- 30 seconds the times count on while the Dashboard is shown
    local function Live() if body:IsVisible() then Refresh() end end
    ns.Listen("CRAFT_CD_CHANGED", Live)
    ns.Listen("QUESTS_CHANGED", ns.Coalesce and ns.Coalesce(Live, 1) or Live)
    ns.Listen("DASHBOARD_CHANGED", Live)
    local tick = 0
    body:SetScript("OnUpdate", function(_, elapsed)
        tick = tick + elapsed
        if tick < 30 then return end
        tick = 0
        Refresh()
    end)

    -- the cogwheel: which tiles are shown, and their order ------------------------
    local page = body:GetParent()
    local cog = CreateFrame("Button", nil, page)
    cog:SetSize(20, 20)
    cog:SetPoint("TOPRIGHT", 0, 0)
    local icon = cog:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    icon:SetVertexColor(0.7, 0.7, 0.7)
    cog:SetScript("OnEnter", function(self)
        icon:SetVertexColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Dashboard tiles", 1, 1, 1)
        GameTooltip:AddLine("Choose which tiles are shown, and their order.", 0.9, 0.9, 0.9)
        GameTooltip:Show()
    end)
    cog:SetScript("OnLeave", function() icon:SetVertexColor(0.7, 0.7, 0.7) GameTooltip:Hide() end)

    local cfg = CreateFrame("Frame", nil, page)
    cfg:SetFrameLevel(page:GetFrameLevel() + 40)
    cfg:SetPoint("TOPRIGHT", cog, "BOTTOMRIGHT", 0, -6)
    cfg:SetSize(300, 54 + #TILES * 24)
    cfg:EnableMouse(true)
    UI.Fill(cfg, 0.07, 0.07, 0.08, 0.98)
    UI.Border(cfg, A[1], A[2], A[3], 0.6)
    cfg:Hide()
    local ct = UI.Label(cfg, "Dashboard tiles", "GameFontNormal")
    ct:SetPoint("TOPLEFT", 12, -10)
    ct:SetTextColor(A[1], A[2], A[3])
    local cnote = UI.Label(cfg, ("Up to %d; the arrows change the order."):format(MAX_TILES))
    cnote:SetPoint("TOPLEFT", ct, "BOTTOMLEFT", 0, -4)
    cnote:SetTextColor(0.55, 0.55, 0.55)
    local cclose = UI.TextButton(cfg, "x", function() cfg:Hide() end)
    cclose:SetPoint("TOPRIGHT", -4, -4)
    cfg.rows = {}
    local function FillCfg()
        local s = Saved()
        for i, k in ipairs(s.dashOrder) do
            local r, d = cfg.rows[i], BY_KEY[k]
            r.key = k
            local missing = (d.needs == "Statistics" and not Stats()) or (d.needs == "Quest Tracker" and not Quests())
            r.check.label:SetText(d.label .. (missing and ("  |cff888888(needs %s)|r"):format(d.needs) or ""))
            r.check.Refresh()
            r.up:SetShown(i > 1)
            r.down:SetShown(i < #s.dashOrder)
        end
    end
    local function Move(i, dir)
        local o = Saved().dashOrder
        if o[i + dir] then o[i], o[i + dir] = o[i + dir], o[i] end
        FillCfg()
        Refresh()
    end
    for i = 1, #TILES do
        local r = CreateFrame("Frame", nil, cfg)
        r:SetSize(276, 22)
        r:SetPoint("TOPLEFT", 12, -46 - (i - 1) * 24)
        r.check = UI.Check(r, 226, "", function() return Saved().dashOn[r.key] end, function(v)
            if v and CountOn() >= MAX_TILES then
                ns.Print(("The Dashboard shows up to %d tiles: switch one off first."):format(MAX_TILES))
                return
            end
            Saved().dashOn[r.key] = v or nil
            FillCfg()
            Refresh()
        end)
        r.check:SetPoint("LEFT")
        r.up = UI.TextButton(r, "^", function() Move(i, -1) end, 20)
        r.up:SetPoint("RIGHT", -22, 0)
        r.down = UI.TextButton(r, "v", function() Move(i, 1) end, 20)
        r.down:SetPoint("RIGHT", 0, 0)
        cfg.rows[i] = r
    end
    cog:SetScript("OnClick", function()
        if cfg:IsShown() then cfg:Hide() else FillCfg() cfg:Show() end
    end)
    body:HookScript("OnHide", function() cfg:Hide() end)
end)
