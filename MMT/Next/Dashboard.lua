-- MMT next: the Dashboard page.
--   * tiles: total gold (all characters of all known accounts), mails in the inbox
--     (as counted at each character's last mailbox visit), craft cooldowns ready
--   * a small chart: gold earned / spent per day over the last 7 days (all accounts)
-- Clicking the craft cooldown tile opens a list below the tiles: Character |
-- Cooldown type | Remaining | Available (date and time).
-- Gold, craft cooldowns and earned / spent come from the Statistics module (MMT.StatsDashboard);
-- without it those show a dash and a hint.

local _, ns = ...
local UI = ns.UI
local Next = ns.Next

local TILE_W, TILE_H, TILE_GAP = 180, 58, 10
local CHART_H = 190
local DAYS = 7
local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local EARN, SPEND = { 0.4, 0.85, 0.4 }, { 0.93, 0.4, 0.4 }

local function Stats() return rawget(_G, "MMT") and MMT.StatsDashboard end

-- 1234567 -> "1,234,567"
local function Group(n)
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

---------------------------------------------------------------------------
-- Tiles (like Statistics > Kills)
---------------------------------------------------------------------------
local function Tile(parent, i, label)
    local t = CreateFrame("Frame", nil, parent)
    t:SetSize(TILE_W, TILE_H)
    t:SetPoint("TOPLEFT", (i - 1) * (TILE_W + TILE_GAP), 0)
    UI.Fill(t, 1, 1, 1, 0.03)
    UI.Border(t, 1, 1, 1, 0.08)
    t.number = UI.Label(t, "-", "GameFontHighlightLarge")
    pcall(t.number.SetFont, t.number, STANDARD_TEXT_FONT, 22, "")
    t.number:SetPoint("TOP", 0, -9)
    t.label = UI.Label(t, label)
    t.label:SetPoint("TOP", t.number, "BOTTOM", 0, -3)
    t.label:SetTextColor(0.6, 0.6, 0.6)
    t.border = CreateFrame("Frame", nil, t)   -- accent frame while its list is open
    t.border:SetAllPoints()
    UI.Border(t.border, ns.UI.ACCENT[1], ns.UI.ACCENT[2], ns.UI.ACCENT[3], 0.9)
    t.border:Hide()
    t:EnableMouse(true)
    t:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        self.tip(GameTooltip)
        GameTooltip:Show()
    end)
    t:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return t
end

local function Value(t, text, r, g, b)
    t.number:SetText(text)
    t.number:SetTextColor(r or 1, g or 1, b or 1)
end

local function FillGold(t)
    local S = Stats()
    if not S then
        Value(t, "-", 0.5, 0.5, 0.5)
        t.tip = function(tt)
            tt:SetText("Total gold", 1, 1, 1)
            tt:AddLine("Needs the Statistics module (it records the gold of every character).", 0.9, 0.9, 0.9, true)
        end
        return
    end
    local copper, chars = S.Gold()
    Value(t, Group(math.floor(copper / 10000)) .. " " .. GOLD_ICON, 1, 0.82, 0)
    t.tip = function(tt)
        tt:SetText("Total gold", 1, 1, 1)
        tt:AddLine(("%s on %d characters of all your accounts (as Statistics last saw them)."):format(Money(copper), chars), 0.9, 0.9, 0.9, true)
    end
end

local function FillMail(t)
    local list = {}   -- { key, n, at }
    for key, m in pairs(ns.MailCounts()) do list[#list + 1] = { key, m.n, m.at } end
    local S = Stats()
    if S and S.OtherMail then
        for key, m in pairs(S.OtherMail()) do list[#list + 1] = { key, m.n, m.at } end
    end
    local total = 0
    for _, e in ipairs(list) do total = total + (e[2] or 0) end
    -- team members online with mail waiting that arrived after their last count
    local waiting = {}
    for _, key in ipairs(ns.SortedMembers()) do
        if ns.HasMail and ns.HasMail(key) then waiting[#waiting + 1] = key end
    end
    if #list == 0 then
        Value(t, "-", 0.5, 0.5, 0.5)
    else
        Value(t, Group(total) .. (#waiting > 0 and " |cff4fb3ff+|r" or ""))
    end
    table.sort(list, function(a, b) return (a[2] or 0) > (b[2] or 0) end)
    t.tip = function(tt)
        tt:SetText("Mails in inbox", 1, 1, 1)
        tt:AddLine("The game only tells the count at a mailbox: each character's count is from its last visit.", 0.9, 0.9, 0.9, true)
        if #list == 0 then
            tt:AddLine("No counts yet: open a mailbox once on each character.", 0.6, 0.6, 0.6, true)
        end
        for _, e in ipairs(list) do
            if (e[2] or 0) > 0 then
                tt:AddDoubleLine(ns.ShownName(e[1]), ("%d  |cff888888(%s)|r"):format(e[2], Ago(e[3])), 0.85, 0.85, 0.85, 1, 1, 1)
            end
        end
        if #waiting > 0 then
            tt:AddLine(" ")
            tt:AddLine("+ new mail waiting:", 0.31, 0.7, 1)
            for _, key in ipairs(waiting) do tt:AddLine("  " .. ns.ShownName(key), 0.85, 0.85, 0.85) end
        end
        if not S then tt:AddLine("Other accounts' counts need the Statistics module.", 0.6, 0.6, 0.6, true) end
    end
end

local function Remaining(sec)
    if sec <= 0 then return "Ready" end
    local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
    if d > 0 then return ("%dd %dh"):format(d, h) end
    if h > 0 then return ("%dh %dm"):format(h, m) end
    return ("%dm"):format(math.max(1, m))
end

local function FillCrafts(t, open)
    local S = Stats()
    local list = S and S.CraftCooldowns and S.CraftCooldowns() or nil
    local ready = 0
    for _, e in ipairs(list or {}) do if e.readyAt == 0 then ready = ready + 1 end end
    if not list then
        Value(t, "-", 0.5, 0.5, 0.5)
    elseif #list == 0 then
        Value(t, "0", 0.5, 0.5, 0.5)
    else
        Value(t, ("%d|cff888888 / %d|r"):format(ready, #list), ready > 0 and 0.4 or 1, ready > 0 and 0.85 or 1, ready > 0 and 0.4 or 1)
    end
    t.border:SetShown(open)
    t.tip = function(tt)
        tt:SetText("Craft cooldowns available", 1, 1, 1)
        if not list then
            tt:AddLine("Needs the Statistics module (it reads and shares the cooldowns).", 0.9, 0.9, 0.9, true)
        elseif #list == 0 then
            tt:AddLine("None known yet: Transmute, Mooncloth and the Salt Shaker are read after login and shared by every team member with Statistics.", 0.9, 0.9, 0.9, true)
        else
            tt:AddLine(("%d of %d ready."):format(ready, #list), 0.9, 0.9, 0.9)
            tt:AddLine(open and "Click to hide the list." or "Click for the list.", 0.31, 0.7, 1)
        end
    end
    return list
end

-- the list below the tiles: Character | Cooldown type | Remaining | Available
local ROW_H, MAX_ROWS = 20, 12
local COLS = { 0, 220, 380, 520 }
local function CraftTable(parent, width)
    local f = CreateFrame("Frame", nil, parent)
    f:SetWidth(width)
    UI.Fill(f, 1, 1, 1, 0.02)
    UI.Border(f, 1, 1, 1, 0.06)
    local heads = { "Character", "Cooldown type", "Remaining", "Available" }
    for i, text in ipairs(heads) do
        local l = UI.Label(f, text, "GameFontNormal")
        l:SetPoint("TOPLEFT", COLS[i] + 10, -6)
        l:SetTextColor(ns.UI.ACCENT[1], ns.UI.ACCENT[2], ns.UI.ACCENT[3])
    end
    f.rows = {}
    for r = 1, MAX_ROWS do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(width - 2, ROW_H)
        row:SetPoint("TOPLEFT", 1, -6 - ROW_H * r)
        if r % 2 == 0 then UI.Fill(row, 1, 1, 1, 0.025) end
        row.cells = {}
        for c = 1, 4 do
            local l = UI.Label(row, "")
            l:SetPoint("LEFT", COLS[c] + 9, 0)
            row.cells[c] = l
        end
        f.rows[r] = row
    end
    f.more = UI.Label(f, "")
    f.more:SetTextColor(0.55, 0.55, 0.55)
    function f:Fill(list)
        local now, n = time(), math.min(#list, MAX_ROWS)
        for r, row in ipairs(self.rows) do
            local e = list[r]
            row:SetShown(e ~= nil and r <= MAX_ROWS)
            if e then
                local left = e.readyAt > 0 and e.readyAt - now or 0
                row.cells[1]:SetText(ns.ShownName(e.key))
                row.cells[2]:SetText(e.type)
                row.cells[3]:SetText(Remaining(left))
                row.cells[4]:SetText(left > 0 and date("%Y-%m-%d %H:%M", e.readyAt) or "now")
                for c = 1, 4 do
                    if left > 0 then row.cells[c]:SetTextColor(0.8, 0.8, 0.8) else row.cells[c]:SetTextColor(0.4, 0.85, 0.4) end
                end
                row.cells[1]:SetTextColor(1, 1, 1)
            end
        end
        if #list == 0 then
            self.more:SetText("No craft cooldowns known yet.")
        elseif #list > MAX_ROWS then
            self.more:SetText(("+ %d more"):format(#list - MAX_ROWS))
        else
            self.more:SetText("")
        end
        local shown = math.max(n, #list == 0 and 1 or 0)
        self.more:ClearAllPoints()
        self.more:SetPoint("TOPLEFT", 10, -6 - ROW_H * (shown + (#list == 0 and 0 or 1)) - 2)
        local extra = (#list == 0 or #list > MAX_ROWS) and ROW_H or 0
        self:SetHeight(12 + ROW_H * (n + 1) + extra)
    end
    return f
end

---------------------------------------------------------------------------
-- The chart: earned (green) and spent (red) per day, side by side
---------------------------------------------------------------------------
local function NiceTop(v)
    local g = math.max(1, v / 10000)
    local p = 10 ^ math.floor(math.log10(g))
    for _, m in ipairs({ 1, 2, 2.5, 5, 10 }) do
        if m * p >= g then return m * p * 10000 end
    end
    return 10 * p * 10000
end

local function Chart(parent, width)
    local c = CreateFrame("Frame", nil, parent)
    c:SetSize(width, CHART_H)
    UI.Fill(c, 1, 1, 1, 0.02)
    UI.Border(c, 1, 1, 1, 0.06)
    local PAD_L, PAD_R, PAD_T, PAD_B = 56, 10, 12, 22
    local plotW, plotH = width - PAD_L - PAD_R, CHART_H - PAD_T - PAD_B
    c.grid, c.groups = {}, {}
    for i = 1, 3 do   -- 0, half, top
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
    local slot = plotW / DAYS
    local barW = math.min(26, math.floor(slot * 0.3))
    for i = 1, DAYS do
        local grp = CreateFrame("Frame", nil, c)
        grp:SetSize(slot, plotH)
        grp:SetPoint("BOTTOMLEFT", PAD_L + (i - 1) * slot, PAD_B)
        local cx = slot / 2
        local function Bar(colour, dx)
            local b = grp:CreateTexture(nil, "ARTWORK")
            b:SetColorTexture(colour[1], colour[2], colour[3], 0.8)
            b:SetWidth(barW)
            b:SetPoint("BOTTOMLEFT", cx + dx, 0)
            return b
        end
        grp.earn = Bar(EARN, -barW - 1)
        grp.spend = Bar(SPEND, 1)
        grp.day = UI.Label(c, "")
        grp.day:SetPoint("TOP", grp, "BOTTOM", 0, -5)
        grp.day:SetTextColor(0.6, 0.6, 0.6)
        local hl = grp:CreateTexture(nil, "BACKGROUND")
        hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04); hl:Hide()
        grp:EnableMouse(true)
        grp:SetScript("OnEnter", function(self)
            hl:Show()
            local d = self.data
            if not d then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(d[1], 1, 1, 1)
            GameTooltip:AddDoubleLine("Earned", Money(d[2]), 0.85, 0.85, 0.85, EARN[1], EARN[2], EARN[3])
            GameTooltip:AddDoubleLine("Spent", Money(d[3]), 0.85, 0.85, 0.85, SPEND[1], SPEND[2], SPEND[3])
            local net = d[2] - d[3]
            GameTooltip:AddDoubleLine("Net", (net < 0 and "-" or "") .. Money(math.abs(net)), 0.85, 0.85, 0.85, 1, 1, 1)
            GameTooltip:Show()
        end)
        grp:SetScript("OnLeave", function() hl:Hide() GameTooltip:Hide() end)
        c.groups[i] = grp
    end
    c.empty = UI.Label(c, "", "GameFontHighlight")
    c.empty:SetPoint("CENTER")
    c.empty:SetTextColor(0.5, 0.5, 0.5)

    function c:SetData(days)
        local hi = 0
        for _, d in ipairs(days) do hi = math.max(hi, d[2], d[3]) end
        local top = NiceTop(hi)
        self.grid[1]:SetText("0")
        self.grid[2]:SetText(Group(top / 2 / 10000) .. "g")
        self.grid[3]:SetText(Group(top / 10000) .. "g")
        for i, grp in ipairs(self.groups) do
            local d = days[i]
            grp.data = d
            local function H(v) return math.max(1, plotH * (v or 0) / top) end
            grp.earn:SetHeight(H(d and d[2]))
            grp.spend:SetHeight(H(d and d[3]))
            grp.earn:SetShown(d ~= nil and d[2] > 0)
            grp.spend:SetShown(d ~= nil and d[3] > 0)
            -- "Mon 14"
            local y, m, dd = (d and d[1] or ""):match("^(%d+)-(%d+)-(%d+)$")
            local label = ""
            if y then label = date("%a", time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })) .. " " .. tonumber(dd) end
            grp.day:SetText(label)
        end
        self.empty:SetText(hi == 0 and "Nothing earned or spent in the last 7 days." or "")
    end
    return c
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
Next.RegisterPage("dashboard", function(body)
    local width = Next.PAGE_W
    local tiles = CreateFrame("Frame", nil, body)
    tiles:SetPoint("TOPLEFT")
    tiles:SetSize(width, TILE_H)
    local gold = Tile(tiles, 1, "Total gold")
    local mail = Tile(tiles, 2, "Mails in inbox")
    local crafts = Tile(tiles, 3, "Craft cooldowns available")

    -- the craft cooldown list (click the tile), between the tiles and the chart
    local crafts_open = false
    local list = CraftTable(body, width)
    list:SetPoint("TOPLEFT", tiles, "BOTTOMLEFT", 0, -12)
    list:Hide()

    local head = UI.Label(body, "Earned and spent, last 7 days", "GameFontNormal")
    head:SetTextColor(ns.UI.ACCENT[1], ns.UI.ACCENT[2], ns.UI.ACCENT[3])
    local function Place()
        head:ClearAllPoints()
        if crafts_open then head:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -20)
        else head:SetPoint("TOPLEFT", tiles, "BOTTOMLEFT", 0, -24) end
    end
    local sums = UI.Label(body, "")
    sums:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    local chart = Chart(body, width)
    chart:SetPoint("TOPLEFT", sums, "BOTTOMLEFT", 0, -8)
    local noStats = UI.Label(body, "The chart needs the Statistics module.", "GameFontHighlight")
    noStats:SetPoint("CENTER", chart)
    noStats:SetTextColor(0.5, 0.5, 0.5)

    local function RefreshCrafts()
        local l = FillCrafts(crafts, crafts_open)
        if crafts_open and l then list:Fill(l) end
        list:SetShown(crafts_open and l ~= nil)
        Place()
    end
    crafts:SetScript("OnMouseUp", function(self)
        if not (Stats() and Stats().CraftCooldowns) then return end
        crafts_open = not crafts_open
        RefreshCrafts()
        if crafts_open then
            if list.slide then list.slide:Stop() end
            ns.Next.SlideIn(list)
        end
        if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
    end)

    -- live: a craft cooldown read here or received from the team redraws the tile (and the
    -- list); the remaining times count down every 30 seconds while the Dashboard is shown
    ns.Listen("CRAFT_CD_CHANGED", function()
        if body:IsVisible() then RefreshCrafts() end
    end)
    local tick = 0
    body:SetScript("OnUpdate", function(_, elapsed)
        tick = tick + elapsed
        if tick < 30 then return end
        tick = 0
        RefreshCrafts()
    end)

    body.Refresh = function()
        FillGold(gold)
        FillMail(mail)
        RefreshCrafts()
        local S = Stats()
        chart:SetShown(S ~= nil)
        noStats:SetShown(S == nil)
        if not S then sums:SetText("") return end
        local days = S.Flow(DAYS)
        chart:SetData(days)
        local e, s = 0, 0
        for _, d in ipairs(days) do e, s = e + d[2], s + d[3] end
        sums:SetText(("|cff66dd66Earned %s|r   |cffee6666Spent %s|r   Net %s   |cff888888(all accounts)|r"):format(
            Money(e), Money(s), (e >= s and "" or "-") .. Money(math.abs(e - s))))
    end
end)
