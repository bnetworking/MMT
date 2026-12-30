-- MMT next: the Dashboard page.
--
-- One row of up to 5 tiles, the categories, each one number about its current status.
-- Clicking a tile shows its panel below (Gold when the Dashboard opens): details as
-- tables and charts, with the same filters on every panel (Filters.lua: character /
-- account, date). A panel's settings are behind "Quick Settings" (top right of the
-- panel): they open over its right half and are put away again there. The cogwheel
-- (above the tiles, right) chooses which tiles are shown and their order. Modules add
-- tiles of their own to it with Next.AddTile (DesignGuide.md).
--
-- Tiles: Gold, Craft cooldowns, Instances, Quests (shown by default), Mail.
-- Character names follow the privacy setting, also of characters outside the
-- active profile (ns.OutsideName: their class / slot in their own profile).
-- Data: the core's own, no module needed - MMT.Data (Data.lua: characters, accounts, gold,
-- craft cooldowns, instance limit, mails; QuestData.lua: quest logs) and MMT.Ledger.
--
-- Saved account-wide in MMTDB.next: dashOrder (all tile keys, in order) and
-- dashOn ([key] = true for the shown ones, at most MAX_TILES).

local _, ns = ...
local UI = ns.UI
local Next = ns.Next
local A = UI.ACCENT

local MAX_TILES, TILE_GAP, TILE_H = 5, 10, 58
local TILE_W = math.floor((Next.PAGE_W - (MAX_TILES - 1) * TILE_GAP) / MAX_TILES)
local CHART_H = 160
local PANEL_H = 537   -- a full panel (Gold: down to the bottom of its last table); the page area clips at 545
local ROW_H = 20
local EARN, SPEND = { 0.4, 0.85, 0.4 }, { 0.93, 0.4, 0.4 }
local GREEN, AMBER, RED, GREY = { 0.4, 0.85, 0.4 }, { 1, 0.8, 0.2 }, { 1, 0.4, 0.4 }, { 0.5, 0.5, 0.5 }

local function Stats() return ns.Data end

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
-- "WoW2", "WoW1 (this)", or "-" when the account isn't known
local function AccountCell(key)
    local S = Stats()
    local name, own
    if S and S.AccountOfChar then name, own = S.AccountOfChar(key) end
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
    t.border = CreateFrame("Frame", nil, t)   -- accent frame while selected
    t.border:SetAllPoints()
    UI.Border(t.border, A[1], A[2], A[3], 0.9)
    t.border:Hide()
    local hl = t:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.03)
    t:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        self.tip(GameTooltip)
        if not self.border:IsShown() then GameTooltip:AddLine("Click for details.", 0.31, 0.7, 1) end
        GameTooltip:Show()
    end)
    t:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- an icon next to the number is a texture of its own: number and icon are centered together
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
-- sort = { value per column }, pin = 1 / -1: always first / last, tt = function(GameTooltip): the row's tooltip }. sortable: clicking a heading sorts by it, ascending,
-- then descending, then back to the order the rows came in.
-- Nested rows: a row with children = { row, ... } and an id gets a + in front; a click on
-- it shows its children below (indented; sorted by the same column), another hides them.
local function Table(parent, width, columns, maxRows, sortable, scroll)
    local f = CreateFrame("Frame", nil, parent)
    f.offset = 0
    f.open = {}   -- [id] = true: nested rows folded open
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
        row.sign = UI.Label(row, "", "GameFontNormal")   -- + / - of a row with children
        row.sign:SetPoint("LEFT", 7, 0)
        row.sign:SetWidth(12)
        row.sign:SetTextColor(A[1], A[2], A[3])
        row.hit = CreateFrame("Button", nil, row)   -- over the character's name (reveal)
        row.hit:SetHeight(ROW_H)
        row.hit:SetScript("OnClick", function()
            if row.onClick then row.onClick() elseif row.key then Reveal(row.key) end
        end)
        row.hit:SetScript("OnDoubleClick", function() if row.onDouble then row.onDouble() end end)
        row.hit:SetScript("OnEnter", function(self)
            if row.tt then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                row.tt(GameTooltip)
                GameTooltip:Show()
                return
            end
            if row.onClick then
                if row.link then
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    pcall(GameTooltip.SetHyperlink, GameTooltip, row.link)
                    if row.linkTip then GameTooltip:AddLine(row.linkTip, 0.8, 0.8, 0.8, true) end
                    GameTooltip:Show()
                elseif row.clickTip then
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
            local nextX = columns[c + 1] and columns[c + 1][2] or (width - (columns.noAction and 0 or 24))   -- room for the row action
            l:SetWidth(nextX - col[2] - 14)
            l:SetJustifyH("LEFT")
            l:SetWordWrap(false)
            row.cells[c] = l
        end
        f.rows[r] = row
    end
    -- show at most n rows (never more than it was built with)
    local built = maxRows
    function f:Limit(n) maxRows = math.max(1, math.min(n, built)) end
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
            local maxOff = math.max(0, (self.count or #list) - maxRows)
            local off = math.max(0, math.min(maxOff, self.offset + step))
            if off ~= self.offset then self.offset = off self:Fill(list, self.lastEmpty, true) end
        end
    end
    function f:Fill(list, emptyText, scrolled)
        self.lastList, self.lastEmpty = list, emptyText
        for c, h in ipairs(self.heads) do
            h.label:SetText(columns[c][1] .. (self.sortCol == c and (self.sortDesc and "  v" or "  ^") or ""))
        end
        local function Sorted(from)
            if not self.sortCol then return from end
            local col, desc, idx = self.sortCol, self.sortDesc, {}
            for i, e in ipairs(from) do idx[e] = i end
            local sorted = {}
            for i, e in ipairs(from) do sorted[i] = e end
            table.sort(sorted, function(a, b)
                if (a.pin or 0) ~= (b.pin or 0) then return (a.pin or 0) > (b.pin or 0) end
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
            return sorted
        end
        list = Sorted(list)
        -- the children of the rows folded open, right below them
        local flat
        for i, e in ipairs(list) do
            if e.children and not flat then
                flat = {}
                for k = 1, i - 1 do flat[k] = list[k] end
            end
            if flat then
                flat[#flat + 1] = e
                if e.children and self.open[e.id] then
                    for _, child in ipairs(Sorted(e.children)) do child.isChild = true flat[#flat + 1] = child end
                end
            end
        end
        list = flat or list
        self.count = #list
        local n = math.min(#list, maxRows)
        local off = 0
        if scroll then
            self.offset = math.max(0, math.min(self.offset, #list - maxRows))
            off = self.offset
            self.sortedList = list
        end
        for r, row in ipairs(self.rows) do
            local e = list[off + r]
            if r > maxRows then e = nil end
            row:SetShown(e ~= nil)
            row.key, row.tt = e and e.reveal, e and e.tt
            row.link, row.linkTip = e and e.link, e and e.linkTip   -- hover: the item's tooltip
            row.onClick, row.onDouble, row.clickTip = e and (e.onClick or e.link and function() end), e and e.onDouble, e and e.clickTip
            local nested = e and (e.children and 16 or e.isChild and (columns.childIndent or 34)) or 0
            if (row.nested or 0) ~= nested then   -- the first cell moves in
                row.nested = nested
                local nextX = columns[2] and columns[2][2] or (width - 24)
                row.cells[1]:SetPoint("LEFT", columns[1][2] + 9 + nested, 0)
                row.cells[1]:SetWidth(nextX - columns[1][2] - 14 - nested)
            end
            row.sign:SetText(e and e.children and (self.open[e.id] and "-" or "+") or "")
            if e and e.children then
                row.onClick = function()
                    self.open[e.id] = not self.open[e.id] or nil
                    if self.onToggle then self.onToggle() else self:Fill(self.lastList, self.lastEmpty) end
                end
                row.onDouble = row.onClick   -- (a quick second click comes as a double-click)
                row.clickTip = ("Click to %s its %s"):format(self.open[e.id] and "hide" or "show", e.what or "characters") .. (e.tip and "\n" .. e.tip or "")
            end
            row.hit:SetShown((row.key ~= nil or row.onClick ~= nil or row.tt ~= nil) and r <= maxRows)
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
                if row.onClick or row.tt then   -- the whole row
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

Next.DataTile, Next.Table = Tile, Table   -- for other sections (DesignGuide.md)

-- a panel: title (+ a summary next to it), the filters, then the content from panel.top
-- down. quick = { { text, get, set, tip }, ... }, or function(parent, width) -> frame with
-- Refresh(): the settings behind the "Quick Settings" button, over the right half.
local HALF = math.floor((Next.PAGE_W - 20) / 2)
local function QuickChecks(parent, width, list)
    local q = CreateFrame("Frame", nil, parent)
    q:SetSize(width, #list * 24)
    local checks = {}
    for i, o in ipairs(list) do
        local c = UI.Check(q, width, o[1], o[2], function(v) o[3](v) ns.Fire("DASHBOARD_CHANGED") end, o[4])
        c:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
        checks[i] = c
    end
    function q:Refresh() for _, c in ipairs(checks) do c.Refresh() end end
    return q
end
-- a drawer over the right (or left) half of a panel: d.title, d.width (for its content, from
-- (14, -44) down), d:Open(), d:Close(), d.onToggle(open). One open at a time.
local function Drawer(p, left, width)
    width = width or HALF + 10
    local d = CreateFrame("Frame", nil, p)
    d:SetFrameLevel(p:GetFrameLevel() + 40)
    d:SetSize(width, (p.panelH or PANEL_H) + p.top)
    d:SetPoint(left and "TOPLEFT" or "TOPRIGHT", 0, p.top)
    d:EnableMouse(true)
    d:EnableMouseWheel(true)   -- (the table below doesn't scroll along)
    d:SetScript("OnMouseWheel", function() end)
    UI.Fill(d, 0.07, 0.07, 0.08, 1)
    UI.Border(d, A[1], A[2], A[3], 0.5)
    d.width = width - 28
    d.title = UI.Label(d, "", "GameFontNormalLarge")
    d.title:SetPoint("TOPLEFT", 14, -12)
    d.title:SetTextColor(1, 1, 1)
    d.title:SetWidth(d.width - 80)
    d.title:SetJustifyH("LEFT")
    d.title:SetWordWrap(false)
    local close = UI.TextButton(d, left and "<  Minimize" or "Minimize  >", function() d:Close() end, 74)
    close:SetPoint("TOPRIGHT", -8, -10)
    d:Hide()
    function d:Close()
        self:Hide()
        if p.drawer == self then p.drawer = nil end
        if self.onToggle then self.onToggle(false) end
    end
    function d:Open()
        if p.drawer and p.drawer ~= self then p.drawer:Close() end
        local new = not self:IsShown()
        p.drawer = self
        self:Show()
        if self.onToggle then self.onToggle(true) end
        if new then Next.SlideIn(self, left and 40 or -40) end
    end
    return d
end
-- title nil: no title line, the filters are in the row of the Quick Settings button
local function Panel(parent, title, quick)
    local p = CreateFrame("Frame", nil, parent)
    p:SetWidth(Next.PAGE_W)
    p.title = UI.Label(p, title or "", "GameFontNormal")
    p.title:SetPoint("TOPLEFT", 0, -4)
    p.title:SetTextColor(A[1], A[2], A[3])
    p.summary = UI.Label(p, "")
    p.summary:SetPoint("LEFT", p.title, "RIGHT", 12, 0)
    p.summary:SetTextColor(0.75, 0.75, 0.75)
    p.bar = Next.FilterBar(p)
    p.bar:SetPoint("TOPLEFT", 0, title and -26 or 0)
    p.top = title and -58 or -32   -- where the content starts
    function p:RefreshQuick() end
    if quick and (type(quick) == "function" or #quick > 0) then
        local d   -- the drawer, built when first opened
        local btn = UI.Button(p, 110, "Quick Settings", nil)
        btn:SetPoint("TOPRIGHT", 0, 0)
        p.quickBtn = btn
        local edge = CreateFrame("Frame", nil, btn)   -- accent frame while open
        edge:SetAllPoints()
        UI.Border(edge, A[1], A[2], A[3], 0.9)
        edge:Hide()
        btn:SetScript("OnClick", function()
            if not d then
                d = Drawer(p)
                d.title:SetText("Quick Settings")
                d.content = type(quick) == "function" and quick(d, d.width) or QuickChecks(d, d.width, quick)
                d.content:SetPoint("TOPLEFT", 14, -44)
                d.onToggle = function(open) edge:SetShown(open) end
            end
            if d:IsShown() then d:Close() else d.content:Refresh() d:Open() end
        end)
        function p:RefreshQuick() if d and d:IsShown() then d.content:Refresh() end end
    end
    return p
end

-- the loot table of an NPC, over the half where nothing was clicked: an NPC's opens on
-- the left, an item's (of the NPC it dropped from; several: a dropdown) on the right.
-- In it a click on an item shows every NPC that dropped it, a click on one of those its
-- loot table; "Back" goes the same way back.
-- p: the panel (p.top = where its content starts). opts, optional: width of the drawer; rows of its table; source =
-- another source of the drops: { NpcLoot(name) -> kills, seen, list, text over the table, note
-- below it, ItemDrops(id), NpcZones(name) -> { { n, a = kills or nil, inst }, ... } (optional: a line
-- with the zones), choice = { list, get, set } (a drop-down over the table) }
function Next.LootTable(p, left, opts)
    local v = {}
    opts = opts or {}
    local L = opts.source or ns.Ledger
    local drawer, drops, killText, pick, choice, note, zoneLine
    local names, name, key
    local item          -- { id, text }: the NPCs of this item are shown instead
    local by, back      -- their table, the Back button
    local trail = {}    -- what was shown before: { names, name, item }, ...
    local Fill
    local function Go(newNames, newName, newItem)
        trail[#trail + 1] = { names, name, item }
        names, name, item = newNames, newName, newItem
        drops.offset, by.offset = 0, 0
        Fill()
    end
    local function FillNpcs()
        local kills, list, below = L.ItemDrops(item.id)
        note:SetText(type(below) == "string" and below or "")
        drawer.title:SetText(item.text)
        killText:SetText(("Total kills: |cffffffff%d|r   |cff888888(%s)|r"):format(kills,
            #list == 1 and "of the NPC that dropped it" or ("of the %d NPCs that dropped it"):format(#list)))
        local rows = {}
        for i, e in ipairs(list) do
            local pct = e.kills > 0 and e.new ~= 0 and math.min(100, (e.new or e.times) / e.kills * 100) or nil
            rows[i] = { e.n, tostring(e.times), pct and (pct < 10 and pct % 1 ~= 0 and ("%.1f%%"):format(pct) or ("%.0f%%"):format(pct)) or "|cff888888-|r",
                e.zones[1] .. (#e.zones > 1 and ("|cff888888 +%d|r"):format(#e.zones - 1) or ""),
                first = { 1, 1, 1 }, sort = { e.n, e.times, pct or 0, e.zones[1] },
                onClick = function() Go({ e.n }, e.n) end,
                clickTip = ("%d looted from %d of %d kills"):format(e.a, e.times, e.kills)
                    .. (#e.zones > 1 and "\nIn: " .. table.concat(e.zones, ", ") or "") .. "\nClick for its loot table" }
        end
        by:Fill(rows, "No NPC recorded with it.")
    end
    local waiting   -- item names / prices asked for: filled again a moment later
    function Fill(again)
        back:SetShown(#trail > 0)
        drops:SetShown(item == nil)
        by:SetShown(item ~= nil)
        if choice then choice:SetShown(item == nil) choice.Refresh() end
        note:SetText("")
        if zoneLine then zoneLine:SetShown(item == nil) end
        if item then pick:Hide() FillNpcs() return end
        local kills, seen, list, over, below = L.NpcLoot(name)
        drawer.title:SetText(name)
        killText:SetText(over or ("Total kills: |cffffffff%d|r   |cff888888(in the last %d instance%s with it)|r"):format(kills, seen, seen == 1 and "" or "s"))
        if zoneLine then
            local zones = L.NpcZones(name)
            local z = zones[1]
            zoneLine.zones = zones
            zoneLine.text:SetText(z and ("Zone: |cffffffff%s|r%s%s"):format(z.n, z.inst and " |cff888888(instance)|r" or "",
                #zones > 1 and (" |cff888888+%d more|r"):format(#zones - 1) or "") or "Zone: |cff888888not recorded|r")
        end
        pick:SetShown(#names > 1)
        pick.Refresh()
        drops:ClearAllPoints()
        drops:SetPoint("TOPLEFT", 14, (#names > 1 and -86 or choice and -88 or -58) - (zoneLine and 16 or 0))
        note:SetText(below or "")
        local rows, missing = {}, false
        local function Row(text, times, worth, sortName, new)
            local pct = kills > 0 and new ~= 0 and math.min(100, (new or times) / kills * 100) or nil
            local row = { text, tostring(times), pct and (pct < 10 and pct % 1 ~= 0 and ("%.1f%%"):format(pct) or ("%.0f%%"):format(pct)) or "|cff888888-|r",
                worth and worth > 0 and Money(worth) or "|cff888888-|r", sort = { sortName, times, pct or 0, worth or 0 } }
            rows[#rows + 1] = row
            return row
        end
        if list.money.times > 0 then Row("|cffffd100Money|r", list.money.times, list.money.a, "money", list.money.new) end
        local GetInfo = C_Item and C_Item.GetItemInfo
        for _, e in ipairs(list) do
            if GetInfo and (not e.n or not e.v) then
                -- (the game's own item data: name, quality, vendor price)
                local ok, n, _, q, _, _, _, _, _, _, _, price = pcall(GetInfo, e.id)
                if ok and n then e.n, e.q, e.v = e.n or n, e.q or q, e.v or price else missing = true end
            end
            local text = Next.FeedText.Item({ s = e.id, n = e.n, q = e.q, a = 1 }):gsub("^1 x ", "")
            local row = Row(text, e.times, e.v and e.v * e.a, e.n or "", e.new)
            row.link, row.linkTip = ns.Ledger.ItemString(e.id, e.n), ("%d looted from %d corpses\nClick to see every NPC that dropped it"):format(e.a, e.times)
            row.onClick = function() Go(nil, nil, { id = e.id, text = text }) end
        end
        table.sort(rows, function(a, b) if a.sort[2] ~= b.sort[2] then return a.sort[2] > b.sort[2] end return tostring(a.sort[1]) < tostring(b.sort[1]) end)
        drops:Fill(rows, "No loot recorded from it yet.")
        if missing and not again and not waiting then
            waiting = true
            C_Timer.After(1.5, function() waiting = false if drawer:IsShown() then Fill(true) end end)
        end
    end
    -- list: the NPCs to choose from; id: what was clicked (again: closes it)
    function v.Show(list, id)
        if not drawer then
            drawer = Drawer(p, left, opts.width)
            killText = UI.Label(drawer, "")
            killText:SetPoint("TOPLEFT", 14, -38)
            killText:SetTextColor(0.75, 0.75, 0.75)
            killText:SetWidth(drawer.width - 60)
            killText:SetJustifyH("LEFT")
            killText:SetWordWrap(false)
            pick = UI.Dropdown(drawer, drawer.width, "Dropped by", function()
                local l = {}
                for i, n in ipairs(names or {}) do l[i] = { value = n, text = n } end
                return l
            end, function() return name end, function(n) name = n Fill() end)
            local down = L.NpcZones and 16 or 0
            if L.NpcZones then
                zoneLine = CreateFrame("Frame", nil, drawer)
                zoneLine:SetSize(drawer.width, 16)
                zoneLine:SetPoint("TOPLEFT", 14, -53)
                zoneLine.text = UI.Label(zoneLine, "")
                zoneLine.text:SetPoint("LEFT")
                zoneLine.text:SetWidth(drawer.width)
                zoneLine.text:SetJustifyH("LEFT")
                zoneLine.text:SetWordWrap(false)
                zoneLine.text:SetTextColor(0.75, 0.75, 0.75)
                zoneLine:EnableMouse(true)
                zoneLine:SetScript("OnEnter", function(self)
                    if #(self.zones or {}) < 2 then return end
                    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
                    GameTooltip:SetText("Killed in", 1, 1, 1)
                    for i, z in ipairs(self.zones) do
                        if i > 15 then GameTooltip:AddLine(("+%d more"):format(#self.zones - 15), 0.6, 0.6, 0.6) break end
                        GameTooltip:AddDoubleLine(z.n, z.a and Group(z.a) or "", 0.85, 0.85, 0.85, 1, 1, 1)
                    end
                    GameTooltip:Show()
                end)
                zoneLine:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            pick:SetPoint("TOPLEFT", 14, -56 - down)
            local w = drawer.width
            drops = Table(drawer, w, { { "Item", 0 }, { "Times", w - 200 }, { "% drop", w - 155 }, { "Vendor worth", w - 100 }, noAction = true }, opts.rows or 17, true, true)
            note = UI.Label(drawer, "")
            note:SetPoint("BOTTOMLEFT", 14, 12)
            note:SetWidth(w)
            note:SetJustifyH("LEFT")
            note:SetTextColor(AMBER[1], AMBER[2], AMBER[3])
            if L.choice then
                choice = UI.Dropdown(drawer, w, "Loot of", L.choice.list, L.choice.get, function(x) L.choice.set(x) drops.offset = 0 Fill() end)
                choice:SetPoint("TOPLEFT", 14, -58 - down)
            end
            by = Table(drawer, w, { { "NPC", 0 }, { "Times", w - 220 }, { "% drop", w - 175 }, { "Zone", w - 123 }, noAction = true }, opts.rows or 18, true, true)
            by:SetPoint("TOPLEFT", 14, -58)
            back = UI.TextButton(drawer, "<  Back", function()
                local t = table.remove(trail)
                if t then names, name, item = t[1], t[2], t[3] Fill() end
            end, 60)
            back:SetPoint("TOPRIGHT", -8, -32)
        end
        -- the same line again closes it (after following links: back to that line first)
        if drawer:IsShown() and key == id and #trail == 0 then drawer:Close() return end
        names, name, key, item = list, list[1], id, nil
        trail = {}
        drops.offset = 0
        Fill()
        drawer:Open()
    end
    function v.Refresh() if drawer and drawer:IsShown() then Fill() end end
    return v
end

---------------------------------------------------------------------------
-- The gold chart: one column per day, earned (green) up and spent (red) down from the
-- zero line, and a line through the result (earned - spent)
---------------------------------------------------------------------------
local function NiceTop(v)
    local g = math.max(0.1, v / 10000)
    local p = 10 ^ math.floor(math.log10(g) + 1e-9)
    for _, m in ipairs({ 1, 2, 2.5, 5, 10 }) do
        if m * p >= g - 1e-9 then return m * p * 10000 end
    end
    return 10 * p * 10000
end
local function AxisText(copper)
    local g = math.abs(copper) / 10000
    local text = copper == 0 and "0" or g < 1 and ("%ds"):format(math.floor(g * 100 + 0.5)) or g % 1 ~= 0 and ("%.1fg"):format(g) or (Group(g) .. "g")
    return copper < 0 and ("-" .. text) or text
end

local MAX_BARS = 62   -- (60 days are kept)
local function Chart(parent, width, height)
    local CHART_H = height or CHART_H
    local c = CreateFrame("Frame", nil, parent)
    c:SetSize(width, CHART_H)
    UI.Fill(c, 1, 1, 1, 0.02)
    UI.Border(c, 1, 1, 1, 0.06)
    local PAD_L, PAD_R, PAD_T, PAD_B = 56, 10, 12, 22
    local plotW, plotH = width - PAD_L - PAD_R, CHART_H - PAD_T - PAD_B
    c.grid, c.groups = {}, {}
    for i = 1, 5 do   -- up to 2 steps up and 2 down (placed in SetBars)
        local g = c:CreateTexture(nil, "BORDER")
        g:SetHeight(1)
        g:SetWidth(plotW)
        local l = UI.Label(c, "")
        l:SetPoint("RIGHT", g, "LEFT", -6, 0)
        l:SetTextColor(0.55, 0.55, 0.55)
        c.grid[i] = { line = g, label = l }
    end
    -- the result line, over the columns
    local over = CreateFrame("Frame", nil, c)
    over:SetAllPoints()
    over:SetFrameLevel(c:GetFrameLevel() + 10)
    c.segments, c.dots = {}, {}
    local function Dot(i)
        if not c.dots[i] then
            local t = over:CreateTexture(nil, "OVERLAY")
            t:SetColorTexture(1, 1, 1, 1)
            c.dots[i] = t
        end
        return c.dots[i]
    end
    local function Segment(i)
        if not c.segments[i] and over.CreateLine then
            local l = over:CreateLine(nil, "ARTWORK")
            l:SetThickness(2)
            l:SetColorTexture(A[1], A[2], A[3], 0.9)
            c.segments[i] = l
        end
        return c.segments[i]
    end
    local function Bar(i)   -- built when first needed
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
            GameTooltip:AddDoubleLine("Result", (net < 0 and "-" or "") .. Money(math.abs(net)), 0.85, 0.85, 0.85, A[1], A[2], A[3])
            if d.note then GameTooltip:AddLine(d.note, 0.6, 0.6, 0.6, true) end
            GameTooltip:Show()
        end)
        grp:SetScript("OnLeave", function() hl:Hide() GameTooltip:Hide() end)
        c.groups[i] = grp
    end
    c.empty = UI.Label(c, "", "GameFontHighlight")
    c.empty:SetPoint("CENTER")
    c.empty:SetTextColor(0.5, 0.5, 0.5)
    -- bars = { { label, e, s, title, note }, ... } (up to MAX_BARS), one column each; joined:
    -- a line through the results (days); else only a dot each (characters, profiles)
    function c:SetBars(bars, emptyText, joined)
        local n = math.min(#bars, MAX_BARS)
        for i = #self.groups + 1, n do Bar(i) end
        local maxE, maxS = 0, 0
        for i = 1, n do maxE, maxS = math.max(maxE, bars[i].e or 0), math.max(maxS, bars[i].s or 0) end
        local hi = math.max(maxE, maxS)
        -- the same scale both ways, in steps of half a round number; only as far as needed
        local unit = NiceTop(hi) / 2
        local up, down = math.max(1, math.ceil(maxE / unit - 1e-9)), math.ceil(maxS / unit - 1e-9)
        local perCopper = plotH / ((up + down) * unit)
        local zero = plotH * down / (up + down)
        for i, g in ipairs(self.grid) do
            local k = i - 1 - down
            local on = k <= up
            g.line:SetShown(on)
            g.label:SetShown(on)
            if on then
                g.line:ClearAllPoints()
                g.line:SetPoint("BOTTOMLEFT", PAD_L, PAD_B + zero + k * unit * perCopper)
                g.line:SetColorTexture(1, 1, 1, k == 0 and 0.25 or 0.05)
                g.label:SetText(AxisText(k * unit))
            end
        end
        local slot = plotW / math.max(1, n)
        local barW = math.max(3, math.min(34, math.floor(slot * 0.5)))
        local step = math.max(1, math.ceil((bars.labelW or 0) / slot))   -- many days: only every n-th label
        local dot = slot >= 12 and 6 or 3
        local lastX, lastY
        for i = 1, math.max(n, #self.dots, #self.groups) do
            local grp, d = self.groups[i], i <= n and bars[i] or nil
            if grp then grp:SetShown(d ~= nil) grp.day:SetShown(d ~= nil) end
            if self.dots[i] and not d then self.dots[i]:Hide() end
            if self.segments[i] then self.segments[i]:Hide() end
            if d then
                grp.data = d
                grp:ClearAllPoints()
                grp:SetPoint("BOTTOMLEFT", PAD_L + (i - 1) * slot, PAD_B)
                grp:SetWidth(slot)
                local function Place(tex, v, isUp)
                    local h = math.max(1, (v or 0) * perCopper)
                    tex:ClearAllPoints()
                    tex:SetSize(barW, h)
                    tex:SetPoint("BOTTOMLEFT", (slot - barW) / 2, isUp and zero or zero - h)
                    tex:SetShown((v or 0) > 0)
                end
                Place(grp.earn, d.e, true)
                Place(grp.spend, d.s, false)
                grp.day:SetText((i - 1) % step == 0 and d.label or "")
                grp.day:SetWidth(slot * step - 2)
                -- the result
                local x, y = PAD_L + (i - 0.5) * slot, PAD_B + zero + ((d.e or 0) - (d.s or 0)) * perCopper
                local t = Dot(i)
                t:ClearAllPoints()
                t:SetSize(dot, dot)
                t:SetPoint("CENTER", self, "BOTTOMLEFT", x, y)
                t:SetShown(hi > 0)
                if joined and lastX and hi > 0 then
                    local l = Segment(i)
                    if l then
                        l:SetStartPoint("BOTTOMLEFT", over, lastX, lastY)
                        l:SetEndPoint("BOTTOMLEFT", over, x, y)
                        l:Show()
                    end
                end
                lastX, lastY = x, y
            end
        end
        self.empty:SetText(hi == 0 and (emptyText or "Nothing earned or spent in this period.") or "")
    end
    -- days = { { "YYYY-MM-DD", earned, spent }, ... }
    function c:SetData(days)
        local bars = { labelW = 44 }
        for i, d in ipairs(days) do
            local y, m, dd = Next.DayParts(d[1])
            bars[i] = { label = date(#days <= 10 and "%a " or "%b ", time({ year = y, month = m, day = dd, hour = 12 })) .. dd,
                e = d[2], s = d[3], title = d[1] }
        end
        self:SetBars(bars, nil, true)
    end
    return c
end

-- the chart with its heading and totals line, as one block
local function FlowBlock(parent, width, height)
    width, height = width or Next.PAGE_W, height or CHART_H
    local b = CreateFrame("Frame", nil, parent)
    b:SetSize(width, height + 40)
    local head = UI.Label(b, "", "GameFontNormal")
    head:SetPoint("TOPLEFT")
    head:SetTextColor(A[1], A[2], A[3])
    local sums = UI.Label(b, "")
    sums:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    sums:SetWidth(width)
    sums:SetJustifyH("LEFT")
    sums:SetWordWrap(false)
    local chart = Chart(b, width, height)
    chart:SetPoint("TOPLEFT", sums, "BOTTOMLEFT", 0, -8)
    local none = UI.Label(b, "No gold recorded yet.", "GameFontHighlight")
    none:SetPoint("CENTER", chart)
    none:SetTextColor(0.5, 0.5, 0.5)
    -- flow = FlowOf(...) (its totals); bars: one pair per entry, or nil: one pair per day
    function b:Draw(title, flow, bars, note)
        chart:SetShown(flow ~= nil)
        none:SetShown(flow == nil)
        head:SetText(title)
        if not flow then sums:SetText("") return end
        if bars then chart:SetBars(bars) else chart:SetData(flow.list) end
        local e, s = flow.e, flow.s
        sums:SetText(("|cff66dd66Earned %s|r   |cffee6666Spent %s|r   |cff4fb3ffResult %s|r%s"):format(
            Money(e), Money(s), (e >= s and "" or "-") .. Money(math.abs(e - s)), note and ("   |cff888888(" .. note .. ")|r") or ""))
    end
    return b
end

-- Gold earned / spent in the chosen period by the chosen characters:
-- { e, s, list = { { day, e, s }, ... }, byChar = { [key] = { e, s } }, byAccount = { [id] = { e, s } },
--   missing = characters whose account runs an older version (no figures per character) }
local function FlowOf(range)
    local S = Stats()
    local data = S and S.FlowData and S.FlowData()
    if not data then return nil end
    local kind = Next.FilterKind()
    local match = Next.FilterMatcher()
    local out = { e = 0, s = 0, list = {}, byChar = {}, byAccount = {}, missing = 0 }
    local perDay = {}
    local function In(day) return day >= range.d1 and day <= range.d2 end
    local function Acc(id) out.byAccount[id] = out.byAccount[id] or { e = 0, s = 0 } return out.byAccount[id] end
    local function AddTo(t, e, s) t.e, t.s = t.e + (e or 0), t.s + (s or 0) end
    -- whole accounts: their own daily totals (complete, also from older versions and
    -- characters deleted since); single characters / profiles: added up per character
    local whole = not range.session and (kind == "ALL" or kind == "acc")
    for _, c in ipairs(data.chars) do
        if match(c.key, c.id) then
            local r
            if range.session then
                if c.se or c.ss then r = { e = c.se or 0, s = c.ss or 0 } end
            elseif c.days then
                r = { e = 0, s = 0 }
                for day, t in pairs(c.days) do
                    if In(day) then
                        AddTo(r, t.e, t.s)
                        if not whole then perDay[day] = perDay[day] or { e = 0, s = 0 } AddTo(perDay[day], t.e, t.s) end
                    end
                end
            else
                out.missing = out.missing + 1
                if Next.filter.date == "7D" and (c.we or c.ws) then r = { e = c.we or 0, s = c.ws or 0 } end
            end
            if r then
                out.byChar[c.key] = r
                if not whole then AddTo(Acc(c.id), r.e, r.s) AddTo(out, r.e, r.s) end
            end
        end
    end
    if whole then
        for _, a in ipairs(data.accounts) do
            if match(nil, a.id) then
                for day, t in pairs(a.days) do
                    if In(day) then
                        perDay[day] = perDay[day] or { e = 0, s = 0 }
                        AddTo(perDay[day], t.e, t.s) AddTo(Acc(a.id), t.e, t.s) AddTo(out, t.e, t.s)
                    end
                end
            end
        end
    end
    -- every day of the period that is kept
    local day, last = range.d1 < data.first and data.first or range.d1, range.d2
    while day <= last and #out.list < MAX_BARS do
        local t = perDay[day]
        out.list[#out.list + 1] = { day, t and t.e or 0, t and t.s or 0 }
        day = Next.AddDays(day, 1)
    end
    return out
end

-- ledger events of the chosen period (own ones, and the team's when requested in Live
-- Feed), newest first. Read once per period and kept until such an event is added.
local feeds = {}
local function Feed(name, wanted, range)
    local L = ns.Ledger
    if not L then return {} end
    local f = feeds[name]
    if not f then
        f = {}
        feeds[name] = f
        L.Listen(function(e) if wanted(e) then f.key = nil end end)
        ns.Listen("LEDGER_TEAM", function() f.key = nil end)
    end
    local key = range.from .. "|" .. tostring(range.before)
    if f.key ~= key then
        local list = L.Events(wanted, range.from, range.before)
        for _, e in ipairs(L.TeamEvents(wanted, range.from, range.before)) do list[#list + 1] = e end
        for i, e in ipairs(list) do e._o = i end
        table.sort(list, function(a, b) if a.t ~= b.t then return a.t > b.t end return a._o > b._o end)
        f.key, f.list = key, list
    end
    return f.list
end

-- "Updated 5 min ago": when the other accounts' figures came last; hover: per account,
-- click: ask now. at() = { [account] = time }, ask(), since() = first day recorded or nil
local function TeamNote(parent, title, at, ask, since)
    local upd = UI.TextButton(parent, "", nil, 150)
    upd.label:ClearAllPoints()
    upd.label:SetPoint("RIGHT")
    local function Age(t) return time() - t < 60 and "just now" or Ago(t) end
    local function Times() return ns.Ledger and at() or {} end
    function upd.Update()
        local newest
        for _, t in pairs(Times()) do if not newest or t > newest then newest = t end end
        upd.label:SetText(newest and ("Updated " .. Age(newest)) or "No team data yet")
        upd:SetWidth(upd.label:GetStringWidth() + 4)
    end
    upd:SetScript("OnClick", function()
        if not ns.Ledger then return end
        ask()
        upd.label:SetText("Asking the team ...")
        C_Timer.After(4, upd.Update)   -- (nobody answered: the old time again)
    end)
    upd:HookScript("OnEnter", function(self)
        local times, first = Times(), since and since()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title, 1, 1, 1)
        GameTooltip:AddLine("Received from the other accounts and kept, so they count while offline too.", 0.8, 0.8, 0.8, true)
        local S = Stats()
        for _, a in ipairs(S and S.FlowData and S.FlowData().accounts or {}) do
            local t = times[a.id]
            GameTooltip:AddDoubleLine(a.name, a.own and "this account" or t and (Age(t) .. date("  (%Y-%m-%d %H:%M)", t)) or "nothing received yet",
                1, 1, 1, 0.75, 0.75, 0.75)
        end
        if first then GameTooltip:AddLine("Recorded on this account since " .. first .. ".", 0.6, 0.6, 0.6, true) end
        GameTooltip:AddLine("Click to ask the team now.", A[1], A[2], A[3])
        GameTooltip:Show()
    end)
    upd:HookScript("OnLeave", function() GameTooltip:Hide() end)
    return upd
end

-- Gold by source (the ledger): one line per source with its earned, spent and total of
-- the period; the biggest ones, the rest added up in "Other". A line folds open into the
-- profiles / accounts / characters (as the panel's "Aggregate by") its gold is from.
local SOURCE_ROWS = 8
local function SourceBlock(parent, width)
    local b = CreateFrame("Frame", nil, parent)
    b:SetWidth(width)
    b.head = UI.Label(b, "", "GameFontNormal")
    b.head:SetPoint("TOPLEFT")
    b.head:SetTextColor(A[1], A[2], A[3])
    b.note = UI.Label(b, "")
    b.note:SetTextColor(0.55, 0.55, 0.55)
    local since
    local upd = TeamNote(b, "Gold by source", function() return ns.Ledger.MoneySourcesAt() end, function() ns.Ledger.AskMoneySources(true) end,
        function() return since end)
    local tbl = Table(b, width, { { "Source", 0 }, { "Earned", 110 }, { "Spent", 202 }, { "Total", 294 }, noAction = true, childIndent = 26 }, SOURCE_ROWS, true, true)
    b.table = tbl
    local function Signed(v) return (v < 0 and "-" or "") .. Money(math.abs(v)) end
    -- heading: above the table (beside the chart), else none (beside the gold table)
    -- aggregate: PROFILE | ACCOUNT | CHAR
    function b:Draw(range, heading, aggregate)
        local L = ns.Ledger
        local by, first = {}, nil
        if L and L.MoneySources then
            L.AskMoneySources()
            by, first = L.MoneySources(range, Next.FilterMatcher())
        end
        local names = Next.FeedText and Next.FeedText.SOURCE or {}
        local list, other = {}, { 0, 0, n = 0, names = {}, chars = {} }
        local function ToOther(e, name)
            other[1], other[2], other.n = other[1] + e[1], other[2] + e[2], other.n + 1
            other.names[#other.names + 1] = name
            for char, x in pairs(e.chars) do
                local c = other.chars[char] or { 0, 0, acc = x.acc }
                other.chars[char] = c
                c[1], c[2] = c[1] + x[1], c[2] + x[2]
            end
        end
        for st, e in pairs(by) do
            if st == "other" then ToOther(e)
            else list[#list + 1] = { e[1], e[2], chars = e.chars, name = st == "team" and "Team transfer" or st == "loot" and "Looted" or names[st] or st } end
        end
        table.sort(list, function(x, y)
            if x[1] + x[2] ~= y[1] + y[2] then return x[1] + x[2] > y[1] + y[2] end
            return x.name < y.name
        end)
        -- more than fit (with a line for Other when there is one): the smallest go to Other
        while #list + (other.n > 0 and 1 or 0) > SOURCE_ROWS do
            local e = table.remove(list)
            ToOther(e, e.name)
        end
        local rows = {}
        local function Line(name, e, last)
            local total = e[1] - e[2]
            return { name, e[1] > 0 and Money(e[1]) or "|cff888888-|r", e[2] > 0 and Money(e[2]) or "|cff888888-|r",
                (total < 0 and "|cffee6666" or "|cff66dd66") .. Signed(total) .. "|r", first = { 1, 1, 1 },
                sort = { last and "\255" or name, e[1], e[2], total } }
        end
        -- where a source's gold is from: its characters, added up per profile / account
        local accounts = {}
        local S = Stats()
        for _, a in ipairs(aggregate == "ACCOUNT" and S and S.FlowData and S.FlowData().accounts or {}) do accounts[a.id] = a.name end
        local function Children(e)
            local groups, byName = {}, {}
            local function AddTo(name, x, key)
                local g = byName[key or name]
                if not g then g = { 0, 0, name = name, key = key } byName[key or name] = g groups[#groups + 1] = g end
                g[1], g[2] = g[1] + x[1], g[2] + x[2]
            end
            for char, x in pairs(e.chars) do
                if aggregate == "ACCOUNT" then AddTo(accounts[x.acc] or (L and L.AccountName(x.acc)) or "?", x)
                elseif aggregate == "PROFILE" then
                    local profiles = ns.ProfilesOf(char)
                    for _, name in ipairs(profiles) do AddTo(name, x) end
                    if #profiles == 0 then AddTo("No profile", x) end
                else AddTo(ns.ShownName(char), x, char) end
            end
            table.sort(groups, function(x, y)   -- the biggest first
                if x[1] + x[2] ~= y[1] + y[2] then return x[1] + x[2] > y[1] + y[2] end
                return x.name < y.name
            end)
            local out = {}
            for i, g in ipairs(groups) do
                out[i] = Line(g.name, g)
                out[i].first, out[i].color, out[i].reveal = nil, { 0.72, 0.72, 0.72 }, g.key
            end
            return out
        end
        local function Row(name, e, last)
            local row = Line(name, e, last)
            row.id, row.children = name, Children(e)
            row.what = aggregate == "ACCOUNT" and "accounts" or aggregate == "PROFILE" and "profiles" or "characters"
            rows[#rows + 1] = row
            return row
        end
        for _, e in ipairs(list) do Row(e.name, e) end
        if other.n > 0 then
            local row = Row("Other", other, true)
            table.sort(other.names)
            if #other.names > 0 then row.tip = "Includes: " .. table.concat(other.names, ", ") end
        end
        tbl:Fill(rows, "Nothing recorded in this period.")
        self.head:SetText(heading and ("By source, " .. range.text) or "")
        since = first
        upd.Update()
        -- (beside the chart there is only room for the update note; its tooltip tells since when)
        self.note:SetText(not heading and first and range.d1 < first and ("Recorded since " .. first) or "")
        self.note:ClearAllPoints()
        upd:ClearAllPoints()
        tbl:ClearAllPoints()
        tbl:SetPoint("TOPLEFT", 0, heading and -18 or 0)
        self.note:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 2, -4)
        if heading then upd:SetPoint("BOTTOMRIGHT", tbl, "TOPRIGHT", 0, 1)
        else upd:SetPoint("TOPRIGHT", tbl, "BOTTOMRIGHT", 0, -1) end
        self:SetHeight(tbl:GetHeight() + 18)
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

-- quick settings of the gold panel: loot (Loot Distribution) and trading / buying (core)
local function GoldQuickSettings(parent, width)
    local q = CreateFrame("Frame", nil, parent)
    q:SetWidth(width)
    local L = rawget(_G, "MMT") and MMT.LootDashboard
    local S = Stats()
    local y = 0
    local refresh = {}
    local function Head(text)
        local h = UI.Label(q, text, "GameFontNormal")
        h:SetPoint("TOPLEFT", 0, y)
        h:SetTextColor(A[1], A[2], A[3])
        y = y - 20
    end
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
Def({ key = "gold", label = "Total gold",
    Fill = function(t)
        local S = Stats()
        local copper, chars = S.Gold()
        t:Value(Group(math.floor(copper / 10000)), { 1, 0.82, 0 }, "Interface\\MoneyFrame\\UI-GoldIcon")
        t.tip = function(tt)
            tt:SetText("Total gold", 1, 1, 1)
            tt:AddLine(("%s on %d characters of all your accounts (as last heard from them)."):format(Money(copper), chars), 0.9, 0.9, 0.9, true)
        end
    end,
    Panel = function(parent)
        local S = Stats()
        local p = Panel(parent, "Gold, loot and goblins", GoldQuickSettings)
        local aggregate = "PROFILE"
        local agg = Next.Views(p, { { "PROFILE", "Profile" }, { "ACCOUNT", "Account" }, { "CHAR", "Characters" } },
            function() return aggregate end, function(v) aggregate = v p:Refresh() end,
            "Profile / Account: one row each with its gold, Reals, earned and spent added up; click it (+) to see its characters. The chart shows a column per day; for a single day or the session one per profile or account. Characters: one row each.")
        agg:ClearAllPoints()
        agg:SetPoint("RIGHT", p.quickBtn, "LEFT", -8, 0)
        agg:SetShown(S ~= nil)

        local top = p.top
        -- one table per view (Characters / by account / by profile), the one in use is shown;
        -- gold and Reals are the current ones, earned / spent those of the chosen period
        local byChar = Table(p, Next.PAGE_W, { { "Slot #", 0 }, { "Character", 50 }, { "Gold", 190 }, { "Reals", 300 }, { "Earned", 350 }, { "Spent", 455 }, { "Account", 560 }, { "Profiles", 665 } }, 11, true, true)
        byChar:SetPoint("TOPLEFT", 0, top)
        -- by account / by profile: all rows folded = only the first 3 columns, the sources beside
        -- it and the chart below over the full width; one folded open (or the characters) = every
        -- column, chart and sources side by side below
        local function Grouped(what, last)
            local cols = { { what, 0 }, { "Gold", 210 }, { "Reals", 320 } }
            local small = Table(p, HALF, cols, 9, true, true)
            local wide = Table(p, Next.PAGE_W, { { what, 0 }, { "Gold", 230 }, { "Reals", 340 }, { "Earned", 395 }, { "Spent", 500 }, { last, 605 } }, 11, true, true)
            small:SetPoint("TOPLEFT", 0, top)
            wide:SetPoint("TOPLEFT", 0, top)
            small.open = wide.open
            small.onToggle = function() p:Refresh() end
            wide.onToggle = small.onToggle
            return { small = small, wide = wide }
        end
        local byAcc, byProf = Grouped("Account", "Profiles"), Grouped("Profile", "Account")
        local wideFlow, halfFlow = FlowBlock(p, Next.PAGE_W, 200), FlowBlock(p, HALF)
        local sources = SourceBlock(p, HALF)
        sources.table.onToggle = function() p:Refresh() end   -- (its height changes)
        local flow = wideFlow   -- the one in use
        local range, sum   -- of the last Refresh: the period and FlowOf(range)

        -- a character's place in the order of a profile's team
        local function SlotIn(name, key)
            if name == ns.profileName then
                for i, k in ipairs(ns.SortedMembers()) do if k == key then return i end end
                return nil
            end
            local team = MMTDB.profiles[name] and MMTDB.profiles[name].team
            if type(team) ~= "table" or not team[key] then return nil end
            local n, mine = 1, team[key].order or 999
            for k, m in pairs(team) do
                local o = m.order or 999
                if k ~= key and (o < mine or (o == mine and k < key)) then n = n + 1 end
            end
            return n
        end
        -- the slot of a character and the profile it counts in: the active profile, else the
        -- first other profile it is in (by name); also that profile's place in the order
        local function SlotOf(key)
            local slot = SlotIn(ns.profileName, key)
            if slot then return slot, ns.profileName, 0 end
            local others = {}
            for name in pairs(MMTDB.profiles or {}) do if name ~= ns.profileName then others[#others + 1] = name end end
            table.sort(others)
            for pi, name in ipairs(others) do
                slot = SlotIn(name, key)
                if slot then return slot, name, pi end
            end
        end

        -- the characters shown (the filter), with their profiles and slot
        local function Characters()
            local out, match = {}, Next.FilterMatcher()
            for i, e in ipairs(S and S.GoldByChar() or {}) do
                if match(e.key, e.id) then
                    e.profiles, e.index = ns.ProfilesOf(e.key), i
                    e.slot, e.inProfile, e.profileIndex = SlotOf(e.key)
                    local f = sum and sum.byChar[e.key]
                    e.earned, e.spent = f and f.e, f and f.s
                    out[#out + 1] = e
                end
            end
            return out
        end
        local DASH = "|cff888888-|r"
        local function Earned(v) return v and v > 0 and ("|cff66dd66%s|r"):format(Money(v)) or DASH end
        local function Spent(v) return v and v > 0 and ("|cffee6666%s|r"):format(Money(v)) or DASH end
        local function Title(by) return "Earned and spent, " .. range.text .. (by and (", by " .. by) or "") end
        local function Note()
            return sum and sum.missing > 0 and ("%d character(s) without own figures: older version"):format(sum.missing) or nil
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
                local row = { slot and (active and tostring(slot) or ("|cff888888%d|r"):format(slot)) or DASH,
                    ns.ShownName(e.key), Money(e.g), e.r and tostring(e.r) or DASH, Earned(e.earned), Spent(e.spent),
                    e.account .. (e.own and "  |cff888888(this)|r" or ""),
                    #e.profiles > 0 and table.concat(e.profiles, ", ") or DASH,
                    sort = { slot and (e.profileIndex * 1000 + slot) or 99999, ns.ShownName(e.key), e.g, e.r or -1, e.earned or 0, e.spent or 0, e.account, e.profiles[1] },
                    reveal = e.key, revealCol = 2,
                    -- default order: the active profile's team in slot order, then each other profile's
                    -- team (by name) in slot order, then characters in no profile by account and gold
                    order = slot and (e.profileIndex * 1000 + slot) or (100000 + e.index) }
                DeleteAction(row, e)
                rows[#rows + 1] = row
            end
            table.sort(rows, function(a, b) return a.order < b.order end)
            byChar:Fill(rows, S and (Next.FilterKind() == "ALL" and "No gold recorded yet." or "No character matches."))
            -- one day / the session: a bar pair per character instead of a single one
            if sum and range.single then
                local bars = {}
                for _, e in ipairs(chars) do
                    if (e.earned or 0) > 0 or (e.spent or 0) > 0 then
                        bars[#bars + 1] = { label = ns.ShownName(e.key), title = ns.ShownName(e.key), e = e.earned or 0, s = e.spent or 0 }
                    end
                end
                table.sort(bars, function(a, b) return a.e + a.s > b.e + b.s end)
                for i = #bars, 13, -1 do bars[i] = nil end
                flow:Draw(Title("character"), sum, bars)
            else
                flow:Draw(Title(), sum)
            end
        end

        -- groups: { { name, title, chars = { e, ... }, e, s, order } } -> table rows and chart bars
        local function FillGroups(tables, groups, what)
            local rows, bars = {}, {}
            for _, gr in ipairs(groups) do
                local gold, reals, anyReal, children = 0, 0, false, {}
                local lasts, seen = {}, {}   -- the accounts of a profile / the profiles of an account
                local function Last(text) if text and not seen[text] then seen[text] = true lasts[#lasts + 1] = text end end
                for i, e in ipairs(gr.chars) do
                    gold = gold + (e.g or 0)
                    if e.r then reals, anyReal = reals + e.r, true end
                    local last
                    if what == "profile" then
                        last = e.account .. (e.own and "  |cff888888(this)|r" or "")
                        Last(e.account)
                    else
                        last = #e.profiles > 0 and table.concat(e.profiles, ", ") or nil
                        for _, name in ipairs(e.profiles) do Last(name) end
                    end
                    -- in a profile: by slot; in an account: richest first (as they come)
                    local order = what == "profile" and SlotIn(gr.name, e.key) or i
                    local child = { ns.ShownName(e.key), Money(e.g), e.r and tostring(e.r) or DASH, Earned(e.earned), Spent(e.spent), last or DASH,
                        color = { 0.72, 0.72, 0.72 }, reveal = e.key, order = order,
                        sort = { ns.ShownName(e.key), e.g, e.r or -1, e.earned or 0, e.spent or 0, last } }
                    DeleteAction(child, e)
                    children[i] = child
                end
                table.sort(children, function(a, b) return a.order < b.order end)
                table.sort(lasts)
                rows[#rows + 1] = { ("%s  |cff888888%d|r"):format(gr.title, #children), Money(gold), anyReal and tostring(reals) or DASH, Earned(gr.e), Spent(gr.s),
                    #lasts > 0 and table.concat(lasts, ", ") or DASH, color = { 1, 1, 1 }, id = gr.name, children = children,
                    sort = { gr.title, gold, reals, gr.e, gr.s, lasts[1] } }
                bars[#bars + 1] = { label = gr.name, title = gr.title, e = gr.e, s = gr.s }
            end
            local open = false
            for _, gr in ipairs(groups) do if tables.wide.open[gr.name] then open = true end end
            local tbl, before = tables.small, tables.wide
            if open then tbl, before = before, tbl end
            if before:IsShown() then   -- the sorting comes along (by one of the first 3 columns)
                tbl.sortCol, tbl.sortDesc = before.sortCol, before.sortDesc
                if not open and (tbl.sortCol or 0) > 3 then tbl.sortCol, tbl.sortDesc = nil, false end
            end
            tbl:Show()
            before:Hide()
            tbl:Fill(rows, S and ("No " .. what .. " to show."))
            flow = open and halfFlow or wideFlow
            -- one day / the session: a column per group instead of a single one
            flow:Draw(Title(range.single and what or nil), sum, range.single and bars or nil, not open and Note() or nil)
            return tbl
        end

        local function FillAccounts(chars)
            local groups, byName = {}, {}
            for _, e in ipairs(chars) do
                local gr = byName[e.account]
                if not gr then
                    local f = sum and sum.byAccount[e.id]
                    gr = { name = e.account, title = e.account .. (e.own and " (this)" or ""), chars = {}, order = e.order or #groups + 1,
                        e = f and f.e or 0, s = f and f.s or 0 }
                    byName[e.account] = gr
                    groups[#groups + 1] = gr
                end
                gr.chars[#gr.chars + 1] = e
            end
            return FillGroups(byAcc, groups, "account")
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
                for _, e in ipairs(chars) do
                    if InList(e.profiles, name) then
                        gr.chars[#gr.chars + 1] = e
                        gr.e, gr.s = gr.e + (e.earned or 0), gr.s + (e.spent or 0)
                    end
                end
                if #gr.chars > 0 then groups[#groups + 1] = gr end
            end
            -- characters in no profile
            local rest = { name = "No profile", title = "No profile", chars = {}, order = #names + 1, e = 0, s = 0 }
            for _, e in ipairs(chars) do
                if #e.profiles == 0 then
                    rest.chars[#rest.chars + 1] = e
                    rest.e, rest.s = rest.e + (e.earned or 0), rest.s + (e.spent or 0)
                end
            end
            if #rest.chars > 0 then groups[#groups + 1] = rest end
            return FillGroups(byProf, groups, "profile")
        end

        function p:Refresh()
            byChar:SetShown(aggregate == "CHAR")
            if aggregate ~= "ACCOUNT" then byAcc.small:Hide() byAcc.wide:Hide() end
            if aggregate ~= "PROFILE" then byProf.small:Hide() byProf.wide:Hide() end
            range = Next.FilterRange()
            sum = FlowOf(range)
            local chars = Characters()
            local tbl = byChar
            if aggregate == "ACCOUNT" then tbl = FillAccounts(chars)
            elseif aggregate == "PROFILE" then tbl = FillProfiles(chars)
            else flow = halfFlow FillChars(chars) end
            local beside = flow == halfFlow   -- chart and sources side by side, below the table
            wideFlow:SetShown(not beside)
            halfFlow:SetShown(beside)
            sources:Draw(range, beside, aggregate)
            sources:ClearAllPoints()
            flow:ClearAllPoints()
            local tableH, h = tbl:GetHeight(), nil
            if beside then
                flow:SetPoint("TOPLEFT", 0, top - tableH - 16)
                sources:SetPoint("TOPLEFT", HALF + 20, top - tableH - 16)
                h = tableH + 16 + math.max(flow:GetHeight(), sources:GetHeight())
            else
                sources:SetPoint("TOPLEFT", HALF + 20, top)
                local upper = math.max(tableH, sources:GetHeight())
                flow:SetPoint("TOPLEFT", 0, top - upper - 16)
                h = upper + 16 + flow:GetHeight()
            end
            if S then agg.Refresh() end
            p:SetHeight(-top + h)
        end
        return p
    end,
})

-- shared by the panels below
local NONE = "|cff888888-|r"
local function Signed(v)   -- green / red with a sign, "-" for nothing
    v = v and math.floor(v + 0.5) or 0
    if v == 0 then return NONE end
    return v > 0 and ("|cff66dd66%s|r"):format(Money(v)) or ("|cffee6666-%s|r"):format(Money(-v))
end
local function Plus(v) return v and v >= 0.5 and Money(math.floor(v + 0.5)) or NONE end
local function ItemText(id, n, q) return (Next.FeedText.Item({ s = id ~= 0 and id or nil, n = n, q = q, a = 1 }):gsub("^1 x ", "")) end
local function Heading(p, text)
    local h = UI.Label(p, text or "", "GameFontNormal")
    h:SetTextColor(A[1], A[2], A[3])
    return h
end
local function ReportNote(p, title)   -- "Updated ... ago" of the shared reports (Reports.lua)
    return TeamNote(p, title, function() return ns.Ledger.ReportsAt() end, function() ns.Ledger.AskReports(true) end)
end
-- a report of the ledger for the filters of now ({} without it)
local function Report(name, extra)
    local L = ns.Ledger
    if not (L and L[name]) then return {} end
    L.AskReports()
    return L[name](Next.FilterRange(), Next.FilterMatcher(), extra)
end

-- Craft cooldowns -------------------------------------------------------------
-- what the crafts with a cooldown make: Arcanite Bar, the essences and Living Essence
-- (they share the Transmute cooldown), Mooncloth, Refined Deeprock Salt
local COOLDOWN = { [12360] = "Transmute", [7076] = "Transmute", [7078] = "Transmute", [7080] = "Transmute", [7082] = "Transmute",
    [12808] = "Transmute", [12803] = "Transmute", [14342] = "Mooncloth", [15409] = "Salt Shaker" }
local MADE_BY = { Mooncloth = 14342, ["Salt Shaker"] = 15409 }   -- cooldowns that always make the same
Def({ key = "crafts", label = "Craft cooldowns ready",
    Fill = function(t)
        local S = Stats()
        local list = S and S.CraftCooldowns and S.CraftCooldowns()
        local ready = 0
        for _, e in ipairs(list or {}) do if e.readyAt == 0 then ready = ready + 1 end end
        if #list == 0 then t:Value("0", GREY)
        else t:Value(("%d|cff888888 / %d|r"):format(ready, #list), ready > 0 and GREEN or nil) end
        t.tip = function(tt)
            tt:SetText("Craft cooldowns available", 1, 1, 1)
            if #list == 0 then tt:AddLine("None known yet: Transmute, Mooncloth and the Salt Shaker are read after login and shared by the team.", 0.9, 0.9, 0.9, true)
            else tt:AddLine(("%d of %d ready."):format(ready, #list), 0.9, 0.9, 0.9) end
        end
    end,
    Panel = function(parent)
        local S = Stats()
        local p = Panel(parent, nil, S and {
            { "Alert when ready", function() return S.Get("craftCDAlert") end, function(v) S.Set("craftCDAlert", v) end,
              "A chat line and a raid warning once a cooldown is ready (by the FTL leader's client for the team)." },
        })
        local tbl = Table(p, Next.PAGE_W, { { "Character", 0 }, { "Account", 170 }, { "Cooldown type", 290 }, { "Crafted last", 410 }, { "Remaining", 560 }, { "Available", 650 } }, 6, true, true)
        tbl:SetPoint("TOPLEFT", 0, p.top)
        -- what the crafts of the period earned: the worth of what was made less its materials
        local earnHead = Heading(p)
        earnHead:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 0, -16)
        local upd = ReportNote(p, "Crafts")
        -- an item folded open shows its crafts: the table takes the room of the history then
        local EARN_ROWS, EARN_OPEN = 5, 13
        local earn = Table(p, Next.PAGE_W, { { "Crafted", 0 }, { "Uses", 250 }, { "Worth/use", 295 }, { "Materials/use", 390 }, { "Profit/use", 495 }, { "Profit total", 595 }, { "Cooldown", 700 }, noAction = true }, EARN_OPEN, true, true)
        earn:SetPoint("TOPLEFT", earnHead, "BOTTOMLEFT", 0, -6)
        upd:SetPoint("BOTTOMRIGHT", earn, "TOPRIGHT", 0, 1)
        earn.onToggle = function() p:Refresh() end

        -- history: every use in the chosen period; own filter: cooldown type or what was made
        local head = UI.Label(p, "History", "GameFontNormal")
        head:SetTextColor(A[1], A[2], A[3])
        local summary = UI.Label(p, "")
        summary:SetPoint("LEFT", head, "RIGHT", 12, 0)
        summary:SetTextColor(0.75, 0.75, 0.75)
        local filter = "ALL"
        local function Choices()
            local l = { { value = "ALL", text = "All" } }
            local types, made, seenT, seenM = {}, {}, {}, {}
            for _, e in ipairs(S and S.CraftHistory() or {}) do
                if not seenT[e.type] then seenT[e.type] = true types[#types + 1] = e.type end
                if e.made and not seenM[e.made] then seenM[e.made] = true made[#made + 1] = e.made end
            end
            table.sort(types) table.sort(made)
            local function Section(title, list, prefix)
                if #list == 0 then return end
                l[#l + 1] = { header = true, text = title }
                for _, v in ipairs(list) do l[#l + 1] = { value = prefix .. v, text = v } end
            end
            Section("Cooldown type", types, "type:")
            Section("Crafted", made, "made:")
            return l
        end
        local dd = UI.Dropdown(p, 260, "Show", Choices, function() return filter end, function(v) filter = v p:Refresh() end)
        local hist = Table(p, Next.PAGE_W, { { "Date", 0 }, { "Character", 130 }, { "Account", 300 }, { "Cooldown type", 420 }, { "Crafted", 560 } }, 5, true, true)
        local function Match(e)
            if filter == "ALL" then return true end
            local kind, v = filter:match("^(%a+):(.*)$")
            return (kind == "type" and e.type == v) or (kind == "made" and e.made == v)
        end

        function p:Refresh()
            local now, rows = time(), {}
            local range, match = Next.FilterRange(), Next.FilterMatcher()
            for _, e in ipairs(S and S.CraftCooldowns() or {}) do if match(e.key) then
                local left = e.readyAt > 0 and e.readyAt - now or 0
                rows[#rows + 1] = { ns.ShownName(e.key), (AccountCell(e.key)), e.type, e.made or "|cff888888-|r", Remaining(left),
                    left > 0 and When(e.readyAt) or "now",
                    color = left > 0 and { 0.8, 0.8, 0.8 } or GREEN, first = { 1, 1, 1 }, reveal = e.key,
                    sort = { ns.ShownName(e.key), select(2, AccountCell(e.key)), e.type, e.made, left, e.readyAt } }
            end end
            tbl:Fill(rows, "No craft cooldowns known yet.")

            -- cooldown uses the ledger may have missed (what was made is always the same item)
            local uses = {}
            for _, e in ipairs(S and S.CraftHistory() or {}) do
                local id = MADE_BY[e.type]
                if id and e.t >= range.from and (not range.before or e.t < range.before) and match(e.key, e.id) then
                    uses[#uses + 1] = { t = e.t, c = e.key, id = id, n = e.made }
                end
            end
            local erows, total, open = {}, 0, false
            for _, e in ipairs(Report("CraftReport", uses)) do
                local cd = COOLDOWN[e.id]
                -- (nothing recorded as used, no cooldown: conjured things and the like)
                if e.profit or cd then
                    local worth, cost = e.worth / e.uses, e.profit and e.cost / e.known
                    local each = e.profit and e.profit / e.known
                    total = total + (e.profit or 0)
                    local id = "craft:" .. tostring(e.id ~= 0 and e.id or e.n)
                    open = open or earn.open[id]
                    local children = {}
                    for i, x in ipairs(e.crafts) do   -- one line per craft
                        local w, c = x.worth / x.uses, x.cost and x.cost / x.uses
                        local tip = { "Materials:" }
                        for _, m in ipairs(x.mats) do
                            local n = m.a / x.uses
                            tip[#tip + 1] = (n % 1 < 0.05 and "%.0f x " or "%.1f x "):format(n) .. ItemText(m.id, m.n, m.q) .. "  " .. Plus(m.worth / x.uses)
                        end
                        if #x.mats == 0 then tip[1] = "Materials not recorded." end
                        children[i] = { (x.day or date("%Y-%m-%d %H:%M", x.t)) .. "  |cffffffff" .. ns.ShownName(x.c) .. "|r",
                            x.uses > 1 and tostring(x.uses) or x.made > 1 and ("x" .. x.made) or "", Plus(w), c and Plus(c) or "|cff888888not recorded|r",
                            c and Signed(w - c) or NONE, c and Signed(x.worth - x.cost) or NONE, "",
                            color = { 0.72, 0.72, 0.72 }, clickTip = table.concat(tip, "\n"), onClick = function() end,
                            sort = { x.t, x.made, w, c or 0, c and w - c or 0, c and x.worth - x.cost or 0, "" } }
                    end
                    erows[#erows + 1] = { ItemText(e.id, e.n, e.q) .. (e.made > e.uses and ("|cff888888  %d made|r"):format(e.made) or ""), tostring(e.uses), Plus(worth),
                        cost and Plus(cost) or "|cff888888not recorded|r", each and Signed(each) or NONE, e.profit and Signed(e.profit) or NONE, cd or NONE,
                        id = id, children = children, what = "crafts",
                        sort = { e.n or "", e.uses, worth, cost or 0, each or 0, e.profit or 0, cd or "" } }
                end
            end
            table.sort(erows, function(a, b) return a.sort[6] > b.sort[6] end)
            earnHead:SetText("Earned by crafting, " .. range.text .. (total ~= 0 and ":  " .. Signed(total) or ""))
            upd.Update()
            local room = PANEL_H + p.top - tbl:GetHeight() - 34   -- below the heading
            earn:Limit(open and math.max(EARN_ROWS, math.min(EARN_OPEN, math.floor((room - 16) / ROW_H) - 1)) or EARN_ROWS)
            earn:Fill(erows, "Nothing crafted in this period.")
            for _, w in ipairs({ head, summary, dd, hist }) do w:SetShown(not open) end
            if open then p:SetHeight(-p.top + tbl:GetHeight() + 34 + earn:GetHeight()) return end

            -- the history below the list
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", earn, "BOTTOMLEFT", 0, -20)
            dd:ClearAllPoints()
            dd:SetPoint("RIGHT", p, "RIGHT", 0, 0)
            dd:SetPoint("TOP", head, "TOP", 0, 4)
            hist:ClearAllPoints()
            hist:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -10)
            local hrows, count, byMade = {}, 0, {}
            for _, e in ipairs(S and S.CraftHistory() or {}) do
                if Match(e) and e.t >= range.from and (not range.before or e.t < range.before) and match(e.key, e.id) then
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
            head:SetText("History, " .. range.text)
            summary:SetText(count > 0 and (("%d used: %s%s"):format(count, table.concat(txt, ", "), #parts > 4 and ", ..." or "")) or "")
            hist:Fill(hrows, "No Transmute, Mooncloth or Salt Shaker used in this period.")
            if S then dd.Refresh() end
            p:SetHeight(-p.top + tbl:GetHeight() + 34 + earn:GetHeight() + 42 + hist:GetHeight())
        end
        return p
    end,
})

-- Instances (the hourly limit) -----------------------------------------------------
Def({ key = "instances", label = "Instances this hour",
    Fill = function(t)
        local S = Stats()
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
        local p = Panel(parent, nil, S and {
            { "Ask if a re-entered instance is the same", function() return S.Get("askSameInstance") end, function(v) S.Set("askSameInstance", v) end,
              "After entering an instance again: a question whether it is the same one. The answer decides whether it counts for the hourly limit, and whether both visits are one run here." },
            { "Chat line on entering an instance", function() return S.Get("instanceNotes") end, function(v) S.Set("instanceNotes", v) end,
              "How many instances this account entered in the last hour, and when the next one can be entered at the limit." },
        })
        local L = ns.Ledger
        local COUNT, TOP = 5, 5
        -- two versions of each table: with XP, and for level 60 / grey mobs (no XP at all in
        -- the instances shown) with kills and items instead
        local function Runs(c4, c5)
            local t = Table(p, Next.PAGE_W, { { "Instance", 0 }, { "Entered", 190 }, { "Duration", 290 }, { c4, 365 }, { c5, 440 }, { "Gold", 520 }, { "Gold/Hr", 610 }, { "Profile", 700 }, noAction = true }, 11, true, true)
            t:SetPoint("TOPLEFT", 0, p.top)
            t.onToggle = function() p:Refresh() end
            return t
        end
        local withXP, noXP = Runs("XP", "XP/Hr"), Runs("Kills", "Items looted")
        noXP.open = withXP.open
        local upd = TeamNote(p, "Instances", function() return L.RunsAt() end, function() L.AskRuns(true) end)
        local function Heading(text)
            local h = UI.Label(p, text, "GameFontNormal")
            h:SetTextColor(A[1], A[2], A[3])
            return h
        end
        local itemHead, npcHead = Heading("Most valuable items"), Heading("Most killed NPCs")
        local clickNote = UI.Label(p, "Click any of the lines below to see the loot table of that NPC (for an item: of the NPC that dropped it).")
        clickNote:SetTextColor(0.55, 0.55, 0.55)
        local itemNote = UI.Label(p, "")
        itemNote:SetTextColor(0.55, 0.55, 0.55)
        local items = Table(p, HALF, { { "Item", 0 }, { "Value", 185 }, { "Source", 270 }, noAction = true }, TOP)
        items:SetPoint("TOPLEFT", itemHead, "BOTTOMLEFT", 0, -6)
        itemNote:SetPoint("TOPLEFT", items, "BOTTOMLEFT", 2, -5)
        local function Npcs(c3)
            local t = Table(p, HALF, { { "NPC", 0 }, { "Kills", 170 }, { c3, 225 }, { "Gold", 300 }, noAction = true }, TOP, true)
            t:SetPoint("TOPLEFT", npcHead, "BOTTOMLEFT", 0, -6)
            return t
        end
        local npcXP, npcNoXP = Npcs("XP"), Npcs("Items")
        local npcLoot, itemLoot = Next.LootTable(p, true), Next.LootTable(p, false)
        -- the instances compared, over every recorded run: for gold or for XP
        local mode   -- "GOLD" | "XP" once chosen; until then by the character's level
        local function Mode()
            if mode then return mode end
            local level = ns.Safe(UnitLevel, "player")
            return (not ns.IsSecret(level) and (tonumber(level) or 0) >= 60) and "GOLD" or "XP"
        end
        local compare = Next.Views(p, { { "GOLD", "Gold Making" }, { "XP", "Leveling" } }, Mode, function(v) mode = v p:Refresh() end)
        local compareNote = UI.Label(p, "")
        compareNote:SetPoint("LEFT", compare, "RIGHT", 10, 0)
        compareNote:SetTextColor(0.55, 0.55, 0.55)
        local FIT = 5
        local goldTbl = Table(p, Next.PAGE_W, { { "Instance", 0 }, { "Runs", 180 }, { "Avg. duration", 225 }, { "Gold/Hr", 315 }, { "Loot/Hr", 405 }, { "Total/Hr", 495 }, { "Most valuable item", 590 }, noAction = true }, FIT, true, true)
        local xpTbl = Table(p, Next.PAGE_W, { { "Instance", 0 }, { "Runs", 180 }, { "Avg. duration", 225 }, { "Kills/run", 315 }, { "XP/run", 395 }, { "XP/Hr", 485 }, { "Avg. NPC level", 575 }, { "To next level", 690 }, noAction = true }, FIT, true, true)
        for _, t in ipairs({ goldTbl, xpTbl }) do t:SetPoint("TOPLEFT", compare, "BOTTOMLEFT", 0, -4) end
        -- (adding up every run takes a moment: kept for 30 seconds per character filter)
        local stats, statsFor, statsAt
        local function Compared()
            if not (L and L.InstanceStats) then return {} end
            if not stats or statsFor ~= Next.filter.char or GetTime() - statsAt > 30 then
                stats, statsFor, statsAt = L.InstanceStats(Next.FilterMatcher()), Next.filter.char, GetTime()
            end
            return stats
        end
        local DrawCompare   -- (below) DrawCompare(room): room = the height left for its table
        local function PerHour(v, sec) return sec >= 60 and math.floor(v / sec * 3600 + 0.5) or nil end
        local DASH = "|cff888888-|r"
        local function Gold(v) return v == 0 and DASH or (v < 0 and "|cffee6666-" or "") .. Money(math.abs(v)) .. (v < 0 and "|r" or "") end
        function DrawCompare(room)
            local gold = Mode() == "GOLD"
            local list = Compared()
            local rows = {}
            if gold then
                for _, e in ipairs(list) do if e.runs > 0 then
                    e.gh, e.lh = PerHour(e.g, e.sec) or 0, PerHour(e.loot, e.sec) or 0
                    local b = e.best
                    rows[#rows + 1] = { e.n, tostring(e.runs), Remaining(e.sec / e.runs), Gold(e.gh), Gold(e.lh), "|cffffffff" .. Gold(e.gh + e.lh) .. "|r",
                        b and Next.FeedText.Item({ s = b.id, n = b.n, q = b.q, a = 1 }):gsub("^1 x ", "") or DASH, first = { 1, 1, 1 },
                        link = b and ns.Ledger.ItemString(b.id, b.n) or nil, linkTip = b and ((b.auction and "Auctionator" or "Vendor price") .. ": " .. Money(b.each)) or nil,
                        sort = { e.n, e.runs, e.sec / e.runs, e.gh, e.lh, e.gh + e.lh, b and b.each or 0 } }
                end end
                table.sort(rows, function(a, b) return a.sort[6] > b.sort[6] end)
            else
                -- how many runs the character logged in needs for its next level
                local xp, max = ns.Safe(UnitXP, "player"), ns.Safe(UnitXPMax, "player")
                local need = not ns.IsSecret(xp) and not ns.IsSecret(max) and tonumber(max) and tonumber(xp) and max > 0 and max - xp or nil
                local level = ns.Safe(UnitLevel, "player")
                if ns.IsSecret(level) or (tonumber(level) or 60) >= 60 then need = nil end
                for _, e in ipairs(list) do
                    local x = e.xp
                    if x.runs > 0 then
                        local hr = PerHour(x.x, x.sec) or 0
                        local runs = need and e.mine and math.max(1, math.ceil(need / e.mine)) or nil
                        rows[#rows + 1] = { e.n, tostring(x.runs), Remaining(x.sec / x.runs), tostring(math.floor(x.k / x.runs + 0.5)), Group(x.x / x.runs), "|cffffffff" .. Group(hr) .. "|r",
                            e.level and ("%.1f"):format(e.level) or DASH, runs and ("%d run%s"):format(runs, runs == 1 and "" or "s") or DASH, first = { 1, 1, 1 },
                            sort = { e.n, x.runs, x.sec / x.runs, x.k / x.runs, x.x / x.runs, hr, e.level or 0, runs or 1e9 } }
                    end
                end
                table.sort(rows, function(a, b) return a.sort[6] > b.sort[6] end)
            end
            -- as many rows as fit (with more: room for the scroll arrow); an instance folded open
            -- above may leave none
            local function Fits(h) return math.floor((h - 12) / ROW_H) - 1 end
            local fit = math.min(FIT, Fits(room))
            if #rows > fit then fit = math.min(FIT, Fits(room - 12)) end
            local tbl, other = gold and goldTbl or xpTbl, gold and xpTbl or goldTbl
            other:Hide()
            compare:SetShown(fit >= 1)
            compareNote:SetShown(fit >= 1)
            tbl:SetShown(fit >= 1)
            if fit < 1 then return end
            compare.Refresh()
            compareNote:SetText(gold and "Every recorded run, whatever the date. Loot: Auctionator price at that time, else vendor price."
                or "Every recorded run that gave XP, whatever the date. XP: whole team. Next level: this character.")
            tbl:Limit(fit)
            tbl:Fill(rows, "No finished run recorded yet.")
        end
        -- the profile an instance was run with: most of its characters say; older runs didn't
        -- keep it: the profile most of the characters are in (the active one first)
        local function ProfileOf(inst)
            local count, best = {}, nil
            for _, r in ipairs(inst.runs) do if r.p then count[r.p] = (count[r.p] or 0) + 1 end end
            if not next(count) then
                for _, r in ipairs(inst.runs) do for _, name in ipairs(ns.ProfilesOf(r.c)) do count[name] = (count[name] or 0) + 1 end end
            end
            for name, n in pairs(count) do
                if not best or n > count[best] or (n == count[best] and (name == ns.profileName or (best ~= ns.profileName and name < best))) then best = name end
            end
            return best
        end
        function p:Refresh()
            local range = Next.FilterRange()
            local list = {}
            if L and L.Instances then
                L.AskRuns()
                list = L.Instances(Next.FilterMatcher(), range.from, range.before, COUNT)
            end
            local anyXP = false
            for _, inst in ipairs(list) do if inst.x > 0 then anyXP = true end end
            local tbl, other = withXP, noXP
            if not anyXP then tbl, other = noXP, withXP end
            tbl:Show() other:Hide()
            local rows = {}
            for i, inst in ipairs(list) do
                -- an instance without XP among others with XP: its kills and items in the XP columns
                local function Cells(name, t, last)
                    local c4, c5, s4, s5
                    if not anyXP then c4, c5, s4, s5 = tostring(t.k), tostring(t.i), t.k, t.i
                    elseif inst.x > 0 then
                        local hr = PerHour(t.x, t.sec)
                        c4, c5, s4, s5 = t.x > 0 and Group(t.x) or DASH, hr and hr > 0 and Group(hr) or DASH, t.x, hr or 0
                    else c4, c5, s4, s5 = ("|cffaaaaaa%d kills|r"):format(t.k), ("|cffaaaaaa%d items|r"):format(t.i), 0, 0 end
                    local gh = PerHour(t.g, t.sec)
                    return { name, date("%m-%d %H:%M", t.s), t.sec >= 60 and Remaining(t.sec) or "< 1m", c4, c5, Gold(t.g), gh and Gold(gh) or DASH, last or DASH,
                        sort = { name, t.s, t.sec, s4, s5, t.g, gh or 0, last } }
                end
                local byChar, children = {}, {}
                for _, r in ipairs(inst.runs) do
                    local c = byChar[r.c]
                    if not c then
                        c = { c = r.c, s = r.s, sec = 0, x = 0, g = 0, k = 0, i = 0 }
                        byChar[r.c] = c
                        children[#children + 1] = c
                    end
                    c.s = math.min(c.s, r.s)
                    c.sec, c.x, c.g, c.k, c.i = c.sec + r.sec, c.x + r.x, c.g + r.g, c.k + r.k, c.i + r.i
                end
                table.sort(children, function(a, b) return ns.ShownName(a.c) < ns.ShownName(b.c) end)
                for j, c in ipairs(children) do
                    children[j] = Cells(ns.ShownName(c.c), c, select(2, AccountCell(c.c)))
                    children[j].color, children[j].reveal = { 0.72, 0.72, 0.72 }, c.c
                end
                local row = Cells((inst.n or "?") .. (inst.e and "" or "  |cff66dd66now|r"), inst, ProfileOf(inst))
                row.id, row.children, row.color = (inst.map or 0) .. ":" .. inst.s, children, { 1, 1, 1 }
                rows[i] = row
            end
            tbl:Fill(rows, L and "No instance entered in this period (recorded since mmtnext)." or "")
            local h = -p.top + tbl:GetHeight()
            upd:ClearAllPoints()
            upd:SetPoint("TOPRIGHT", tbl, "BOTTOMRIGHT", 0, -1)
            upd.Update()
            itemHead:ClearAllPoints()
            itemHead:SetPoint("TOPLEFT", 0, -h - 40)
            clickNote:ClearAllPoints()
            clickNote:SetPoint("TOPLEFT", 0, -h - 22)
            npcHead:ClearAllPoints()
            npcHead:SetPoint("TOPLEFT", HALF + 20, -h - 40)
            -- below: of the instances above
            local npcs, loot = {}, {}
            if L and L.InstanceDetails then npcs, loot = L.InstanceDetails(list) end
            local irows = {}
            local T = Next.FeedText
            for i = 1, math.min(TOP, #loot) do
                local e = loot[i]
                local src = e.r[1] and (T.SOURCE[e.r[1]] or e.r[1]) or DASH
                irows[i] = { T.Item({ s = e.id, n = e.n, q = e.q, a = e.a }), e.each > 0 and ((e.auction and "|cffffffff" or "|cff999999") .. Money(e.each) .. "|r") or DASH,
                    src .. (#e.r > 1 and ("|cff888888 +%d|r"):format(#e.r - 1) or ""),
                    link = ns.Ledger.ItemString(e.id, e.n), linkTip = (e.auction and "Auctionator" or "Vendor price") .. ": " .. Money(e.each) .. " each"
                        .. (#e.r > 1 and "\nFrom: " .. table.concat(e.r, ", ") or "")
                        .. (e.npcs[1] and "\nClick for the loot table of " .. (#e.npcs > 1 and "these NPCs" or e.npcs[1]) or ""),
                    onClick = e.npcs[1] and function() itemLoot.Show(e.npcs, e.id) end or nil }
            end
            items:Fill(irows, "Nothing looted.")
            itemNote:SetText(#irows > 0 and "Grey: vendor price / white: Auctionator price at that time" or "")
            local anyNpcXP = false
            for i = 1, math.min(TOP, #npcs) do if npcs[i].x > 0 then anyNpcXP = true end end
            local ntbl, nother = npcXP, npcNoXP
            if not anyNpcXP then ntbl, nother = npcNoXP, npcXP end
            ntbl:Show() nother:Hide()
            local nrows = {}
            for i = 1, math.min(TOP, #npcs) do
                local e = npcs[i]
                local mid = not anyNpcXP and tostring(e.i) or e.x > 0 and Group(e.x) or ("|cffaaaaaa%d items|r"):format(e.i)
                nrows[i] = { e.n, tostring(e.k), mid, Gold(e.g), first = { 1, 1, 1 }, sort = { e.n, e.k, anyNpcXP and e.x or e.i, e.g },
                    onClick = function() npcLoot.Show({ e.n }, e.n) end, clickTip = "Click for its loot table" }
            end
            ntbl:Fill(nrows, "Nothing killed.")
            npcLoot.Refresh()
            itemLoot.Refresh()
            local below = h + 40 + 18 + math.max(items:GetHeight() + 18, ntbl:GetHeight()) + 8
            compare:ClearAllPoints()
            compare:SetPoint("TOPLEFT", 0, -below)
            DrawCompare(545 - below - UI.ROW - 4)   -- (the page area is 545 high)
            p:SetHeight(545)
        end
        return p
    end,
})

-- Quests ---------------------------------------------------------------------------
Def({ key = "quests", label = "Quests to turn in",
    Fill = function(t)
        local ready, unshared = 0, #ns.Data.UnsharedQuests()
        for _, e in ipairs(ns.Data.QuestMembers()) do ready = ready + e.ready end
        t:Value(tostring(ready) .. (unshared > 0 and " |cffffcc00!|r" or ""), ready > 0 and GREEN or nil)
        t.tip = function(tt)
            tt:SetText("Quests ready to turn in", 1, 1, 1)
            tt:AddLine(("%d ready across the team."):format(ready), 0.9, 0.9, 0.9)
            if unshared > 0 then tt:AddLine(("! %d quest(s) not everyone has."):format(unshared), AMBER[1], AMBER[2], AMBER[3]) end
        end
    end,
    Panel = function(parent)
        local D = ns.Data
        local quick = {}
        local Q = MMT.QuestDashboard   -- (its automation options, when the module is there)
        if Q then
            local function Opt(text, key, tip) return { text, function() return Q.Get(key) end, function(v) Q.Set(key, v) end, tip } end
            quick = { Opt("Accept from NPCs", "acceptNPC"), Opt("Accept shared", "acceptShared"), Opt("Turn in completed", "turnIn"),
                Opt("Share new quests", "autoShare", "Share newly accepted quests with the group.") }
        end
        quick[#quick + 1] = { "Hide low-level quests", function() return D.Get("hideGreyMissing") end, function(v) D.Set("hideGreyMissing", v) end,
            "\"Not everyone has\" leaves out members a quest is grey (far too low) for." }
        local p = Panel(parent, nil, quick)
        local members = Table(p, Next.PAGE_W, { { "Character", 0 }, { "Account", 170 }, { "Ready", 300 }, { "Quests", 370 }, { "Ready to turn in", 440 } }, 5, false, true)
        members:SetPoint("TOPLEFT", 0, p.top)
        -- side by side: quests not everyone has, and the period by zone; below the quests turned in
        local missHead, zoneHead, doneHead = Heading(p), Heading(p), Heading(p)
        missHead:SetPoint("TOPLEFT", members, "BOTTOMLEFT", 0, -16)
        zoneHead:SetPoint("TOPLEFT", members, "BOTTOMLEFT", HALF + 20, -16)
        local unshared = Table(p, HALF, { { "Quest", 0 }, { "Missing", 210 }, noAction = true }, 4, false, true)
        unshared:SetPoint("TOPLEFT", missHead, "BOTTOMLEFT", 0, -6)
        local zones = Table(p, HALF, { { "Zone", 0 }, { "Quests", 140 }, { "XP", 195 }, { "Gold", 265 }, noAction = true }, 4, true, true)
        zones:SetPoint("TOPLEFT", zoneHead, "BOTTOMLEFT", 0, -6)
        local done = Table(p, Next.PAGE_W, { { "Turned in", 0 }, { "Quest", 130 }, { "Characters", 370 }, { "Zone", 445 }, { "XP", 565 }, { "Gold", 620 }, { "Reward items", 695 }, noAction = true }, 8, true, true)
        done:SetPoint("TOPLEFT", doneHead, "BOTTOMLEFT", 0, -6)
        local function Names(list)
            local out = {}
            for i, key in ipairs(list or {}) do out[i] = ns.ShownName(key) end
            return table.concat(out, ", ")
        end
        done.onToggle = function() p:Refresh() end
        local upd = ReportNote(p, "Quests turned in")
        upd:SetPoint("BOTTOMRIGHT", done, "TOPRIGHT", 0, 1)
        function p:Refresh()
            local range, match = Next.FilterRange(), Next.FilterMatcher()
            local rows, rows2, rows3 = {}, {}, {}
            do
                for _, e in ipairs(D.QuestMembers()) do if match(e.key) then
                    rows[#rows + 1] = { ns.ShownName(e.key), (AccountCell(e.key)), e.known and tostring(e.ready) or "-", e.known and tostring(e.total) or "-",
                        e.known and table.concat(e.readyTitles, ", ") or "not synced yet",
                        color = e.ready > 0 and GREEN or nil, first = { 1, 1, 1 }, reveal = e.key }
                end end
                -- within one profile: the one chosen in the filter, else the active one
                local kind, value = Next.FilterKind()
                local profile = kind == "prof" and value or ns.profileName
                missHead:SetText(("Not everyone has  |cffbfbfbf(%s)|r"):format(tostring(profile)))
                for _, e in ipairs(D.UnsharedQuests(profile)) do
                    local names, any = {}, false
                    for _, key in ipairs(e.missing) do names[#names + 1] = ns.ShownName(key) any = any or match(key) end
                    if any then rows2[#rows2 + 1] = { e.title or ("#" .. e.id), table.concat(names, ", "), first = { 1, 1, 1 },
                        onClick = function() end, clickTip = "Has it: " .. Names(e.holders) .. "\nMissing: " .. table.concat(names, ", ") } end
                end
            end
            members:Fill(rows, "No team member matches.")
            unshared:Fill(rows2, "No quest is missing.")
            -- one line per quest and day (the team turns it in together), folding open into the characters
            local byZone, zoneList, groups, byQuest = {}, {}, {}, {}
            local sumX, sumG, count = 0, 0, 0
            for _, e in ipairs(Report("QuestReport")) do
                count, sumX, sumG = count + 1, sumX + e.x, sumG + e.g
                local z = byZone[e.zone]
                if not z then z = { n = e.zone, count = 0, x = 0, g = 0 } byZone[e.zone] = z zoneList[#zoneList + 1] = z end
                z.count, z.x, z.g = z.count + 1, z.x + e.x, z.g + e.g
                local key = e.id .. "|" .. date("%Y-%m-%d", e.t)
                local g = byQuest[key]
                if not g then g = { key = key, n = e.n, zone = e.zone, t = e.t, x = 0, g = 0, w = 0, list = {} } byQuest[key] = g groups[#groups + 1] = g end
                g.x, g.g, g.w = g.x + e.x, g.g + e.g, g.w + e.w
                g.list[#g.list + 1] = e
            end
            for i, g in ipairs(groups) do
                local function Cells(name, who, t)
                    return { When(t.t), name, who, t.zone, t.x > 0 and Group(t.x) or NONE, Plus(t.g), Plus(t.w), sort = { t.t, name, #g.list, t.zone, t.x, t.g, t.w } }
                end
                local children = {}
                for j, e in ipairs(g.list) do
                    children[j] = Cells(ns.ShownName(e.c), "", e)
                    children[j].color, children[j].reveal, children[j].revealCol = { 0.72, 0.72, 0.72 }, e.c, 2
                end
                local row = Cells(g.n, tostring(#g.list), g)
                row.color, row.id, row.children = { 1, 1, 1 }, g.key, children
                rows3[i] = row
            end
            table.sort(zoneList, function(a, b) if a.x ~= b.x then return a.x > b.x end if a.g ~= b.g then return a.g > b.g end return a.n < b.n end)
            local zrows = {}
            for i, z in ipairs(zoneList) do
                zrows[i] = { z.n, tostring(z.count), z.x > 0 and Group(z.x) or NONE, Plus(z.g), first = { 1, 1, 1 }, sort = { z.n, z.count, z.x, z.g } }
            end
            zoneHead:SetText("By zone, " .. range.text)
            zones:Fill(zrows, "No quest turned in.")
            doneHead:ClearAllPoints()
            doneHead:SetPoint("TOPLEFT", 0, p.top - members:GetHeight() - 34 - math.max(unshared:GetHeight(), zones:GetHeight()) - 16)
            doneHead:SetText(("Turned in, %s: %d%s"):format(range.text, count, count > 0 and ("  |cffbfbfbf(%s XP, %s)|r"):format(Group(sumX), Money(sumG)) or ""))
            upd.Update()
            done:Fill(rows3, "No quest turned in in this period.")
            p:SetHeight(-p.top + members:GetHeight() + math.max(unshared:GetHeight(), zones:GetHeight()) + done:GetHeight() + 68)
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
        local p = Panel(parent, nil)
        local tbl = Table(p, HALF, { { "Character", 0 }, { "Account", 130 }, { "Mails", 215 }, { "Counted", 265 }, { "New", 345 }, noAction = true }, 5, true, true)
        tbl:SetPoint("TOPLEFT", 0, p.top)
        -- the auctions of the period: the totals beside the mail counts, below per item
        local totals = Table(p, HALF, { { "Auctions", 0 }, { "Count", 150 }, { "Gold", 230 }, noAction = true }, 5)
        totals:SetPoint("TOPLEFT", HALF + 20, p.top)
        local aucHead = Heading(p)
        local upd = ReportNote(p, "Auctions")
        local auc = Table(p, Next.PAGE_W, { { "Item", 0 }, { "Posted", 215 }, { "Sold", 270 }, { "Not sold", 320 }, { "Sold %", 385 }, { "Per sale", 440 }, { "Revenue", 530 }, { "Deposits", 625 }, { "Result", 710 }, noAction = true }, 7, true, true)
        auc:SetPoint("TOPLEFT", aucHead, "BOTTOMLEFT", 0, -6)
        upd:SetPoint("BOTTOMRIGHT", auc, "TOPRIGHT", 0, 1)
        auc.onToggle = function() p:Refresh() end
        local head = UI.Label(p, "", "GameFontNormal")
        head:SetPoint("TOPLEFT", auc, "BOTTOMLEFT", 0, -16)
        head:SetTextColor(A[1], A[2], A[3])
        local hist = Table(p, Next.PAGE_W, { { "Date", 0 }, { "Character", 130 }, { "Account", 270 }, { "Item / money", 380 }, { "Details", 590 } }, 5, true, true)
        hist:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
        -- everything taken from or put into a mail (auction mails too); money shown by its item's row is skipped
        local AUCTION = { sold = true, won = true, outbid = true, returned = true }
        local function Mailed(e)
            return (e.k == "loot" or (e.k == "money" and not e.lk)) and (e.st == "mail" or (e.st == "auction" and AUCTION[e.d or ""] or false))
        end
        function p:Refresh()
            local range, match = Next.FilterRange(), Next.FilterMatcher()
            local list, waiting = MailList()
            local rows = {}
            for _, e in ipairs(list) do if match(e[1]) then
                rows[#rows + 1] = { ns.ShownName(e[1]), (AccountCell(e[1])), tostring(e[2] or 0), Ago(e[3]), waiting[e[1]] and "|cff4fb3ffyes|r" or "",
                    first = { 1, 1, 1 }, reveal = e[1], sort = { ns.ShownName(e[1]), select(2, AccountCell(e[1])), e[2] or 0, e[3] or 0, waiting[e[1]] and 1 or 0 } }
            end end
            tbl:Fill(rows, "Open a mailbox once on each character.")
            local sum, arows = { posted = 0, sold = 0, rev = 0, back = 0, dep = 0, lost = 0 }, {}
            for _, e in ipairs(Report("AuctionReport")) do
                for k in pairs(sum) do sum[k] = sum[k] + (e[k] or 0) end
                -- (which deposit an unsold auction had isn't told: the item's average)
                if e.posted > 0 then sum.lost = sum.lost + e.dep / e.posted * math.min(e.back, e.posted) end
                local function Cells(name, t)
                    local ended = t.sold + t.back
                    return { name, tostring(t.posted), tostring(t.sold), tostring(t.back), ended > 0 and ("%.0f%%"):format(t.sold / ended * 100) or NONE,
                        t.sold > 0 and Plus(t.rev / t.sold) or NONE, Plus(t.rev), Plus(t.dep), Signed(t.rev - t.dep),
                        sort = { name, t.posted, t.sold, t.back, ended > 0 and t.sold / ended or -1, t.sold > 0 and t.rev / t.sold or 0, t.rev, t.dep, t.rev - t.dep } }
                end
                local row = Cells(e.n and ItemText(e.id, e.n, e.q) or "|cff888888Unknown item|r", e)
                row.sort[1] = e.n or ""
                row.id, row.children = "auction:" .. (e.n or ""), {}
                for char, c in pairs(e.chars) do
                    local child = Cells(ns.ShownName(char), c)
                    child.color, child.reveal = { 0.72, 0.72, 0.72 }, char
                    table.insert(row.children, child)
                end
                table.sort(row.children, function(a, b) return a.sort[7] > b.sort[7] or (a.sort[7] == b.sort[7] and a.sort[1] < b.sort[1]) end)
                arows[#arows + 1] = row
            end
            table.sort(arows, function(a, b) if a.sort[7] ~= b.sort[7] then return a.sort[7] > b.sort[7] end return a.sort[1] < b.sort[1] end)
            local white = { 1, 1, 1 }
            totals:Fill({
                { "Sold", tostring(sum.sold), Signed(sum.rev), first = white },
                { "Not sold", tostring(sum.back), NONE, first = white },
                { "Posted (deposits)", tostring(sum.posted), Signed(-sum.dep), first = white },
                { "Deposits lost, about", "", Signed(-math.floor(sum.lost + 0.5)), first = { 0.7, 0.7, 0.7 } },
                { "Result", "", Signed(sum.rev - sum.dep), first = white },
            })
            aucHead:ClearAllPoints()
            aucHead:SetPoint("TOPLEFT", 0, p.top - math.max(tbl:GetHeight(), totals:GetHeight()) - 16)
            aucHead:SetText("Auctions by item, " .. range.text)
            upd.Update()
            auc:Fill(arows, "No auction posted, sold or returned in this period.")
            local hrows, T = {}, Next.FeedText
            for _, e in ipairs(Feed("mail", Mailed, range)) do
                if match(e.c, e.acct) then
                    local what = e.k == "money" and T.Money(e.a) or T.Item(e)
                    local deal = T.Deal(e)
                    if deal and e.st == "auction" then deal = "|cff888888auction |r" .. deal end   -- "auction won"
                    hrows[#hrows + 1] = { When(e.t), ns.ShownName(e.c), (AccountCell(e.c)), what, deal or ((e.a or 0) < 0 and "|cff888888sent|r" or "|cff888888received|r"),
                        first = { 1, 1, 1 }, reveal = e.c, revealCol = 2,
                        sort = { e.t, ns.ShownName(e.c), select(2, AccountCell(e.c)), e.k == "money" and "" or (e.n or ""), (e.d or "") .. (e.p or "") } }
                end
            end
            head:SetText(("Sent and received, %s: %d"):format(range.text, #hrows))
            hist:Fill(hrows, "Nothing sent or received by mail in this period (this account).")
            p:SetHeight(-p.top + math.max(tbl:GetHeight(), totals:GetHeight()) + auc:GetHeight() + 68 + hist:GetHeight())
        end
        return p
    end,
})

---------------------------------------------------------------------------
-- Tiles of modules (DesignGuide.md, "Adding a Dashboard tile"). They are listed in the
-- cogwheel menu, switched off until the user picks them.
-- d = { key =, label =, module = M, fill = function(tile), panel = function(body),
--       filters = true: the character and date filters above the panel,
--       quick = { { label, get, set, tip }, ... }: a "Quick Settings" button }
---------------------------------------------------------------------------
local AREA_H = 545   -- room below the tiles
local function ModulePanel(d, parent)
    local p = Panel(parent, nil, d.quick)
    local top = (d.filters or d.quick) and -p.top or 0
    p.bar:SetShown(d.filters and true or false)
    p:SetHeight(AREA_H)
    local body = CreateFrame("Frame", nil, p)
    body:SetPoint("TOPLEFT", 0, -top)
    body:SetSize(Next.PAGE_W, AREA_H - top)
    local redraw = Next.AddHost(body)
    function body.Redraw() if body:IsVisible() then redraw() end end
    if d.panel then
        local ok, err = pcall(d.panel, body)
        if not ok then
            local l = UI.Label(body, "This panel could not be built: " .. tostring(err))
            l:SetPoint("TOPLEFT", 0, -8)
            l:SetWidth(Next.PAGE_W)
            l:SetJustifyH("LEFT")
            l:SetTextColor(1, 0.4, 0.4)
        end
    else
        local l = UI.Label(body, "No details for this tile.")
        l:SetPoint("TOPLEFT", 0, -8)
        l:SetTextColor(0.55, 0.55, 0.55)
    end
    if d.module then body.widgets[#body.widgets + 1] = { Refresh = Next.OffCover(body, d.module) } end
    function p:Refresh() redraw() end
    return p
end
function Next.AddTile(d)
    if type(d) ~= "table" or type(d.key) ~= "string" or type(d.label) ~= "string" or type(d.fill) ~= "function" or BY_KEY[d.key] then
        ns.Debug("mmtnext: tile %s not added", tostring(type(d) == "table" and d.key or d))
        return false
    end
    Def({ key = d.key, label = d.label, module = d.module,
        Fill = function(t)
            if d.module and not d.module.enabled then
                t:Value("-", GREY)
                t.tip = function(tt) tt:SetText(d.label, 1, 1, 1) tt:AddLine(d.module.title .. " is switched off.", 0.9, 0.9, 0.9) end
                return
            end
            t.tip = nil
            local ok, err = pcall(d.fill, t)
            if not ok then
                t:Value("?", RED)
                t.tip = function(tt) tt:SetText(d.label, 1, 1, 1) tt:AddLine(tostring(err), 1, 0.4, 0.4, true) end
            end
        end,
        Panel = function(parent) return ModulePanel(d, parent) end,
    })
    ns.Fire("DASHBOARD_CHANGED")
    return true
end
-- a module's figures changed: the tiles and the open panel redraw (if they are seen)
function Next.RefreshDashboard() ns.Fire("DASHBOARD_CHANGED") end

---------------------------------------------------------------------------
-- Which tiles are shown (MMTDB.next)
---------------------------------------------------------------------------
local DEFAULT_ON = { gold = true, crafts = true, instances = true, quests = true, mail = true }
local function Saved()
    MMTDB.next = MMTDB.next or {}
    local s = MMTDB.next
    if type(s.dashOrder) ~= "table" then s.dashOrder = {} end
    -- drop doubled keys; tiles added later go to the end. Unknown ones stay: the tile of a
    -- module that isn't loaded right now keeps its place
    local seen = {}
    for i = #s.dashOrder, 1, -1 do
        local k = s.dashOrder[i]
        if seen[k] then table.remove(s.dashOrder, i) else seen[k] = true end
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
        if BY_KEY[k] and s.dashOn[k] and #out < MAX_TILES then out[#out + 1] = k end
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
    local open = "gold"                 -- the selected tile
    local row = CreateFrame("Frame", nil, body)
    row:SetPoint("TOPLEFT")
    row:SetSize(Next.PAGE_W, TILE_H)
    local area = CreateFrame("Frame", nil, body)   -- below the tiles: the selected one's panel
    area:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -16)
    area:SetPoint("BOTTOMRIGHT")

    local Refresh
    local function Layout()
        local shown = Shown()
        for _, t in pairs(tiles) do t:Hide() end
        for i, k in ipairs(shown) do
            local t = tiles[k]
            if not t then
                t = Tile(row, BY_KEY[k].label)
                t:SetScript("OnClick", function()
                    if open == k then return end
                    open = k
                    Refresh()
                    if panels[open] then Next.SlideIn(panels[open]) end
                    if GameTooltip:IsOwned(t) then t:GetScript("OnEnter")(t) end
                end)
                tiles[k] = t
            end
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", (i - 1) * (TILE_W + TILE_GAP), 0)
            t:Show()
        end
        -- the selected tile was switched off: the first one
        local still = false
        for _, k in ipairs(shown) do if k == open then still = true end end
        if not still then open = shown[1] end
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
            if ok and p then p:SetPoint("TOPLEFT") panels[open] = p
            else ns.Debug("Dashboard panel %s: %s", open, tostring(p)) end
        end
        for k, p in pairs(panels) do p:SetShown(k == open) end
        local p = open and panels[open]
        if p then
            local ok, err = pcall(function() p.bar.Refresh() p:Refresh() p:RefreshQuick() end)
            if not ok then ns.Debug("Dashboard panel %s: %s", open, tostring(err)) end
        end
    end
    body.Refresh = Refresh

    -- live: new data and the quick settings redraw; every
    -- 30 seconds the times count on while the Dashboard is shown
    local function Live() if body:IsVisible() then Refresh() end end
    ns.Listen("CRAFT_CD_CHANGED", Live)
    ns.Listen("LEDGER_QUESTS", ns.Coalesce and ns.Coalesce(Live, 1) or Live)
    ns.Listen("DASHBOARD_CHANGED", Live)
    ns.Listen("DASHBOARD_FILTER", Live)
    ns.Listen("REFRESH", ns.Coalesce and ns.Coalesce(Live, 0.2) or Live)   -- e.g. a module switched on or off
    -- (money, a mail, a quest: the open panel follows within 3 seconds)
    if ns.Ledger and ns.Coalesce then
        local soon = ns.Coalesce(Live, 3)
        ns.Ledger.Listen(function(e)
            if body:IsVisible() and (e.k == "money" or e.k == "quest" or (open == "instances" and (e.k == "loot" or e.k == "kill" or e.k == "xp")) or (e.k == "loot" and (e.st == "mail" or e.st == "auction" or e.st == "create"))) then soon() end
        end)
    end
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
    cog:SetPoint("TOPRIGHT", -2, -27)   -- below the search box, in line with the last tile
    local icon = cog:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    icon:SetVertexColor(0.7, 0.7, 0.7)
    cog:SetScript("OnEnter", function(self)
        icon:SetVertexColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Dashboard tiles", 1, 1, 1)
        GameTooltip:AddLine("Choose which tiles are shown, and their order. Modules can add tiles of their own.", 0.9, 0.9, 0.9)
        GameTooltip:Show()
    end)
    cog:SetScript("OnLeave", function() icon:SetVertexColor(0.7, 0.7, 0.7) GameTooltip:Hide() end)

    local cfg = CreateFrame("Frame", nil, page)
    cfg:SetFrameLevel(page:GetFrameLevel() + 90)   -- (over an open Quick Settings)
    cfg:SetPoint("TOPRIGHT", cog, "BOTTOMRIGHT", 0, -6)
    cfg:SetWidth(300)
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
    local FillCfg
    local function Move(k, dir)   -- past the next listed tile (tiles of unloaded modules aren't)
        local o, at = Saved().dashOrder, nil
        for i, v in ipairs(o) do if v == k then at = i end end
        local to = at and at + dir
        while to and o[to] and not BY_KEY[o[to]] do to = to + dir end
        if to and o[to] then o[at], o[to] = o[to], o[at] end
        FillCfg()
        Refresh()
    end
    local function CfgRow(i)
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
        r.up = UI.TextButton(r, "^", function() Move(r.key, -1) end, 20)
        r.up:SetPoint("RIGHT", -22, 0)
        r.down = UI.TextButton(r, "v", function() Move(r.key, 1) end, 20)
        r.down:SetPoint("RIGHT", 0, 0)
        return r
    end
    FillCfg = function()
        local list = {}
        for _, k in ipairs(Saved().dashOrder) do if BY_KEY[k] then list[#list + 1] = k end end
        for i, k in ipairs(list) do
            local r, d = cfg.rows[i] or CfgRow(i), BY_KEY[k]
            cfg.rows[i] = r
            r.key = k
            local note = ""
            if d.module and not d.module.enabled then
                note = "  |cff888888(module off)|r"
            end
            r.check.label:SetText(d.label .. note)
            r.check.Refresh()
            r.up:SetShown(i > 1)
            r.down:SetShown(i < #list)
        end
        cfg:SetHeight(54 + #list * 24)
    end
    cog:SetScript("OnClick", function()
        if cfg:IsShown() then cfg:Hide() else FillCfg() cfg:Show() end
    end)
    body:HookScript("OnHide", function() cfg:Hide() end)
end)
