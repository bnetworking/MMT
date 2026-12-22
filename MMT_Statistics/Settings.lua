-- MMT Statistics: the module's page under MODULES, with the tabs Gold,
-- Kills, Quests, Leveling, Zones, Professions and Settings.

local _, mod = ...
local MMT = MMT
local M = mod.M
local UI = MMT.UI
local A = UI.ACCENT
local H = MMT.ConfigHelpers
local PAGE_W, COL_W, COL2_X = H.PAGE_W, H.COL_W, H.COL2_X

local ROWS, ROW_H = 6, 20
local COLS = { 0, 260, 420, 580 }   -- left edges: name | this character | other characters | combined
local COL_RIGHT = { nil, 400, 560, PAGE_W - 8 }

-- table: header + rows (name and three values), scrolls with the mouse wheel.
-- Row data: { name, v1, v2, v3, tip = function(tooltip) end, grey = bool }
local function Table(parent, headers)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(PAGE_W, ROW_H * (ROWS + 1) + 4)
    local head = {}
    for i, text in ipairs(headers) do
        local l = UI.Label(f, text, "GameFontNormal")
        if i == 1 then l:SetPoint("TOPLEFT", 8, -3)
        else l:SetPoint("TOPRIGHT", f, "TOPLEFT", COL_RIGHT[i], -3) end
        l:SetTextColor(A[1], A[2], A[3])
        head[i] = l
    end
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 0, -ROW_H)
    line:SetWidth(PAGE_W)
    f.list = H.List(f, PAGE_W, ROWS, ROW_H, function(list, i)
        local row = CreateFrame("Frame", nil, list)
        H.RowBackground(row, i)
        row.cells = {}
        for c = 1, 4 do
            local l = UI.Label(row, "")
            if c == 1 then
                l:SetPoint("LEFT", 8, 0)
                l:SetWidth(COLS[2] - 16)
                l:SetJustifyH("LEFT")
                l:SetWordWrap(false)
            else   -- never wider than the column: a huge amount can't run into the next one
                l:SetPoint("RIGHT", row, "LEFT", COL_RIGHT[c], 0)
                l:SetWidth(COL_RIGHT[c] - (COL_RIGHT[c - 1] or COLS[2]) - 8)
                l:SetJustifyH("RIGHT")
                l:SetWordWrap(false)
            end
            row.cells[c] = l
        end
        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if not (self.data and self.data.tip) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            self.data.tip(GameTooltip)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return row
    end, function(row, d)
        row.data = d
        for c = 1, 4 do
            row.cells[c]:SetText(d[c] or "")
            if d.grey then row.cells[c]:SetTextColor(0.5, 0.5, 0.5)
            elseif c == 4 then row.cells[c]:SetTextColor(1, 1, 1)
            else row.cells[c]:SetTextColor(0.8, 0.8, 0.8) end
        end
    end)
    f.list:SetPoint("TOPLEFT", 0, -ROW_H - 2)
    f.empty = UI.Label(f, "")
    f.empty:SetPoint("TOPLEFT", 8, -ROW_H - 8)
    f.empty:SetTextColor(0.5, 0.5, 0.5)
    function f:Show_(rows, emptyText)
        self.list:Render(rows)
        self.empty:SetText(#rows == 0 and (emptyText or "") or "")
    end
    return f
end

-- simple ranked list: "1.  Name      12"
local function RankList(parent, width, n)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width, n * 18)
    f.rows = {}
    for i = 1, n do
        local name = UI.Label(f, "")
        name:SetPoint("TOPLEFT", 8, -(i - 1) * 18)
        name:SetWidth(width - 70)
        name:SetJustifyH("LEFT")
        name:SetWordWrap(false)
        local count = UI.Label(f, "")
        count:SetPoint("TOPRIGHT", -8, -(i - 1) * 18)
        count:SetJustifyH("RIGHT")
        f.rows[i] = { name, count }
    end
    function f:Show_(list, emptyText)
        for i, r in ipairs(self.rows) do
            local e = list[i]
            r[1]:SetText(e and ("%d.  %s"):format(i, e[1]) or (i == 1 and emptyText or ""))
            r[1]:SetTextColor(e and 0.85 or 0.5, e and 0.85 or 0.5, e and 0.85 or 0.5)
            r[2]:SetText(e and tostring(e[2]) or "")
        end
    end
    return f
end

-- table with free columns, scrolling with the mouse wheel
--   cols: { { head, x = left edge | right = right edge, w = width }, ... }
--   rows: { cells = { text, ... }, grey = bool, tip = function(tooltip) end }
local function Grid(parent, cols, visible, width)
    width = width or PAGE_W
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width, ROW_H * (visible + 1) + 4)
    local function Cell(owner, col, y, template)
        local l = UI.Label(owner, "", template)
        if col.right then
            l:SetPoint("TOPRIGHT", owner, "TOPLEFT", col.right, y)
            l:SetJustifyH("RIGHT")
        else
            l:SetPoint("TOPLEFT", owner, "TOPLEFT", col.x, y)
            l:SetJustifyH("LEFT")
        end
        l:SetWidth(col.w)
        l:SetWordWrap(false)
        return l
    end
    f.heads = {}
    for i, col in ipairs(cols) do
        local l = Cell(f, col, -3, "GameFontNormal")
        l:SetText(col[1])
        l:SetTextColor(A[1], A[2], A[3])
        f.heads[i] = l
    end
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 0, -ROW_H)
    line:SetWidth(width)
    f.list = H.List(f, width, visible, ROW_H, function(list, i)
        local row = CreateFrame("Frame", nil, list)
        H.RowBackground(row, i)
        row.cells = {}
        for c, col in ipairs(cols) do row.cells[c] = Cell(row, col, -4) end
        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if not (self.data and self.data.tip) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            self.data.tip(GameTooltip)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        -- right-click: the row's own action (e.g. remove an instance visit)
        row:SetScript("OnMouseUp", function(self, button)
            if button == "RightButton" and self.data and self.data.onRightClick then self.data.onRightClick() end
        end)
        return row
    end, function(row, d)
        row.data = d
        for c = 1, #cols do
            row.cells[c]:SetText(d.cells[c] or "")
            if d.grey then row.cells[c]:SetTextColor(0.55, 0.55, 0.55)
            elseif d.accent then row.cells[c]:SetTextColor(A[1], A[2], A[3])
            else row.cells[c]:SetTextColor(0.85, 0.85, 0.85) end
        end
    end)
    f.list:SetPoint("TOPLEFT", 0, -ROW_H - 2)
    f.empty = UI.Label(f, "")
    f.empty:SetPoint("TOPLEFT", 8, -ROW_H - 8)
    f.empty:SetTextColor(0.5, 0.5, 0.5)
    function f:Show_(rows, emptyText)
        self.list:Render(rows)
        self.empty:SetText(#rows == 0 and (emptyText or "") or "")
    end
    return f
end

local function Num(n)
    if not n then return "" end
    n = math.floor(n + 0.5)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end
-- averages: one decimal below 10
local function Avg(n)
    if not n then return "" end
    if n < 10 and math.floor(n) ~= n then return ("%.1f"):format(n) end
    return Num(n)
end

---------------------------------------------------------------------------
-- Rows: you first, then the team; per member its account
---------------------------------------------------------------------------
local function Members()
    local me = MMT.PlayerFull()
    local list = { me }
    for _, key in ipairs(MMT.SortedMembers()) do
        if not MMT.IsSelf(key) then list[#list + 1] = key end
    end
    return list
end

-- one row per account of the team (characters of one game account share a row:
-- "Druid 1 + Rogue 1", in team order): the team's characters on it, its other
-- characters and both together
local function AccountRows(field, fmt)
    local rows, byAcc, order = {}, {}, {}
    for _, key in ipairs(Members()) do
        local acc = mod.AccountOf(key)
        local a = acc and mod.Account(acc)
        if not a or not a.chars[key] then
            rows[#rows + 1] = { MMT.ShownName(key), "no data", "", "", grey = true,
                tip = function(t)
                    t:SetText(MMT.ShownName(key))
                    t:AddLine("Nothing received yet: this character needs MMT with the Statistics module, and to have been online since.", 1, 1, 1, true)
                end }
        else
            if not byAcc[acc] then
                byAcc[acc] = { a = a, keys = {} }
                order[#order + 1] = acc
                rows[#rows + 1] = acc   -- placeholder, filled below
            end
            table.insert(byAcc[acc].keys, key)
        end
    end
    for i, r in ipairs(rows) do
        if type(r) == "string" then
            local acc, e = r, byAcc[r]
            local a, team, names = e.a, {}, {}
            -- team order for the label (Members() puts you first)
            local sorted = {}
            for _, k in ipairs(e.keys) do sorted[#sorted + 1] = k end
            local orderOf = {}
            for n, k in ipairs(MMT.SortedMembers()) do orderOf[k] = n end
            table.sort(sorted, function(x, y) return (orderOf[x] or 0) < (orderOf[y] or 0) end)
            local mine = 0
            for _, k in ipairs(sorted) do
                team[k] = true
                names[#names + 1] = MMT.ShownName(k)
                mine = mine + (a.chars[k][field] or 0)
            end
            local others = 0
            for k, c in pairs(a.chars) do if not team[k] then others = others + (c[field] or 0) end end
            rows[i] = { table.concat(names, " + "), fmt(mine), fmt(others), fmt(mine + others),
                tip = function(t)
                    t:SetText(mod.AccountLabel(acc))
                    local list = {}
                    for k, c in pairs(a.chars) do list[#list + 1] = { k, c } end
                    table.sort(list, function(x, y) return (x[2][field] or 0) > (y[2][field] or 0) end)
                    for _, en in ipairs(list) do
                        local c = en[2]
                        local age = c.s and ("  |cff888888" .. SecondsToTime(math.max(60, time() - c.s), true) .. " ago|r") or ""
                        local mark = team[en[1]] and "" or "  |cff888888(not in the team)|r"
                        t:AddDoubleLine(mod.CharName(en[1], c.c) .. mark .. age, fmt(c[field] or 0), 1, 1, 1, 1, 1, 1)
                    end
                    if not a.own and a.at then
                        t:AddLine(("Received %s ago."):format(SecondsToTime(math.max(60, time() - a.at), true)), 0.5, 0.5, 0.5)
                    end
                end }
        end
    end
    return rows
end

-- the guild banks of the team's accounts, one row each (Gold tab, "Include guild bank")
local function GuildBankRows(fmt)
    local rows = {}
    for _, g in ipairs(mod.GuildBanks("TEAM")) do
        rows[#rows + 1] = { "Guild bank: " .. g.name, "", "", fmt(g.m),
            tip = function(t)
                t:SetText("Guild bank: " .. g.name)
                local age = g.at and SecondsToTime(math.max(60, time() - g.at), true) or "?"
                t:AddLine(("Seen %s ago%s."):format(age, g.by and (" by " .. MMT.ShownName(g.by)) or ""), 1, 1, 1, true)
                t:AddLine("The game only tells the guild bank's gold while it is open: it is read then, and sent to the team with the gold of the characters.", 0.6, 0.6, 0.6, true)
            end }
    end
    return rows
end

---------------------------------------------------------------------------
-- Page
---------------------------------------------------------------------------
M.Page = function(_, page)
    local panels, buttons = {}, {}
    local current = "gold"
    -- notice on the tabs whose numbers stay on this account
    local LOCAL_TABS = { kills = true, quests = true, leveling = true, zones = true, professions = true }
    local NOTICE_H = 24
    local notice = CreateFrame("Frame", nil, page)
    notice:SetPoint("TOPLEFT", 0, -32)
    notice:SetSize(PAGE_W, NOTICE_H)
    UI.Fill(notice, 1, 0.82, 0, 0.10)
    UI.Border(notice, 1, 0.82, 0, 0.45)
    local noticeText = UI.Label(notice, "", "GameFontNormal")
    noticeText:SetPoint("LEFT", 10, 0)
    noticeText:SetPoint("RIGHT", -10, 0)
    noticeText:SetJustifyH("LEFT")
    noticeText:SetWordWrap(false)
    noticeText:SetTextColor(1, 0.82, 0)
    noticeText:SetText("Account / character statistics: kept for this account's characters only and not shared with the team.")
    local function Show(key)
        current = key
        notice:SetShown(LOCAL_TABS[key] == true)
        for k, p in pairs(panels) do p:SetShown(k == key) end
        for k, b in pairs(buttons) do
            if k == key then b.label:SetTextColor(A[1], A[2], A[3]) else b.label:SetTextColor(0.7, 0.7, 0.7) end
        end
        if key ~= "settings" then mod.RequestIfOld() end
        if mod.Redraw then mod.Redraw() end
    end
    local tabs = { { "gold", "Gold" }, { "kills", "Kills" }, { "quests", "Quests" }, { "leveling", "Leveling" },
        { "zones", "Zones" }, { "professions", "Professions" }, { "settings", "Settings" } }
    local TAB_STEP = math.floor((PAGE_W + 8) / #tabs)
    for i, t in ipairs(tabs) do
        local b = UI.Button(page, TAB_STEP - 8, t[2], function() Show(t[1]) end)
        b:SetPoint("TOPLEFT", (i - 1) * TAB_STEP, 0)
        buttons[t[1]] = b
        local p = CreateFrame("Frame", nil, page)
        local shift = LOCAL_TABS[t[1]] and (NOTICE_H + 8) or 0
        p:SetPoint("TOPLEFT", 0, -32 - shift)
        p:SetSize(PAGE_W, 520 - shift)
        panels[t[1]] = p
    end

    -- Gold ---------------------------------------------------------------------
    local gold = panels.gold
    -- sub tabs: Overview | Earnings | Expenses
    local goldSub, subButtons, subPanels = M.db.goldTab or "overview", {}, {}
    local SUBS = { { "overview", "Overview" }, { "earn", "Earnings" }, { "spend", "Expenses" } }
    local function ShowSub(key)
        goldSub = key
        M.db.goldTab = key
        for k, p in pairs(subPanels) do p:SetShown(k == key) end
        for k, b in pairs(subButtons) do
            if k == key then b.label:SetTextColor(A[1], A[2], A[3]) else b.label:SetTextColor(0.7, 0.7, 0.7) end
        end
        if mod.Redraw then mod.Redraw() end
    end
    for i, t in ipairs(SUBS) do
        local b = UI.Button(gold, 110, t[2], function() ShowSub(t[1]) end)
        b:SetHeight(20)
        b:SetPoint("TOPLEFT", (i - 1) * 116, 0)
        subButtons[t[1]] = b
        local p = CreateFrame("Frame", nil, gold)
        p:SetPoint("TOPLEFT", 0, -26)
        p:SetSize(PAGE_W, 494)
        subPanels[t[1]] = p
    end
    local function ScopeDropdown(parent)
        return UI.Dropdown(parent, 300, "Show", mod.ScopeChoices,
            function() return M.db.chartScope end, function(v) M.db.chartScope = v; mod.Redraw() end)
    end

    -- Overview
    local g = subPanels.overview
    local gc = UI.Column(g, 0, 0, PAGE_W)
    gc:Header("Gold per account")
    local guildCheck = UI.Check(g, 160, "Include guild bank",
        function() return M.db.guildBank end, function(v) M.db.guildBank = v; mod.Redraw() end,
        "Shows the gold in your guild banks below the accounts, and adds it to the chart. The game only tells it while a guild bank is open: it is read then (by every team member with Statistics) and shared with the team.")
    guildCheck:SetPoint("TOPRIGHT", g, "TOPLEFT", PAGE_W, -2)
    local goldTable = Table(g, { "Account", "Team Characters", "Other Characters", "Combined" })
    gc:Add(goldTable, ROW_H * (ROWS + 1) + 8)
    gc:Header("Gold, earned and spent (up to 60 days)")
    local scope = ScopeDropdown(g)
    gc:Add(scope, UI.ROW + 4)
    local flowLine = UI.Label(g, "")
    gc:Add(flowLine, 18)
    local chart = mod.CreateChart(g, PAGE_W, 190)
    gc:Add(chart, 196)

    -- Earnings / Expenses: by category, then the game's own count
    local FCOLS = { 300, 420, 540, PAGE_W - 8 }   -- right edges: today | 7 days | 60 days | since tracking
    local function FlowTable(parent, rowsN)
        local f = CreateFrame("Frame", nil, parent)
        f:SetSize(PAGE_W, ROW_H * (rowsN + 1) + 4)
        local heads = { "Category", "Today", "Last 7 days", "Last 60 days", "Since tracking" }
        for i, text in ipairs(heads) do
            local l = UI.Label(f, text, "GameFontNormal")
            if i == 1 then l:SetPoint("TOPLEFT", 8, -3) else l:SetPoint("TOPRIGHT", f, "TOPLEFT", FCOLS[i - 1], -3) end
            l:SetTextColor(A[1], A[2], A[3])
        end
        f.rows = {}
        for r = 1, rowsN do
            local row = CreateFrame("Frame", nil, f)
            row:SetSize(PAGE_W, ROW_H)
            row:SetPoint("TOPLEFT", 0, -ROW_H * r - 2)
            H.RowBackground(row, r)
            row.cells = {}
            for c = 1, 5 do
                local l = UI.Label(row, "")
                if c == 1 then l:SetPoint("LEFT", 8, 0) l:SetJustifyH("LEFT")
                else l:SetPoint("RIGHT", row, "LEFT", FCOLS[c - 1], 0) l:SetJustifyH("RIGHT") end
                row.cells[c] = l
            end
            f.rows[r] = row
        end
        function f:Fill(list)
            for r, row in ipairs(self.rows) do
                local d = list[r]
                row:SetShown(d ~= nil)
                if d then
                    for c = 1, 5 do
                        row.cells[c]:SetText(d[c] or "")
                        if d.total then row.cells[c]:SetTextColor(1, 1, 1)
                        elseif c == 1 then row.cells[c]:SetTextColor(0.85, 0.85, 0.85)
                        else row.cells[c]:SetTextColor(0.75, 0.75, 0.75) end
                    end
                end
            end
        end
        return f
    end
    local flowViews = {}
    for _, side in ipairs({ "earn", "spend" }) do
        local p = subPanels[side]
        local col = UI.Column(p, 0, 0, PAGE_W)
        col:Header(side == "earn" and "Gold earned, by category" or "Gold spent, by category")
        local sd = ScopeDropdown(p)
        col:Add(sd, UI.ROW + 4)
        local cats = side == "earn" and mod.EARN_CATS or mod.SPEND_CATS
        local ft = FlowTable(p, #cats + 1)
        col:Add(ft, ROW_H * (#cats + 2) + 6)
        local note = col:Note("")
        col:Header("The game's own count (this character, all time)")
        local gameLines = UI.Label(p, "")
        gameLines:SetJustifyH("LEFT")
        gameLines:SetSpacing(3)
        col:Add(gameLines, 100)
        flowViews[side] = { scope = sd, table = ft, note = note, game = gameLines, cats = cats }
    end
    local function DrawFlowView(side)
        local v = flowViews[side]
        v.scope.Refresh()
        local f = mod.FlowSummary(M.db.chartScope)
        local key = side == "earn" and "e" or "s"
        local rows, sums = {}, { 0, 0, 0, 0 }
        for _, cat in ipairs(v.cats) do
            local vals = { f.today[key][cat] or 0, f.week[key][cat] or 0, f.cats[key][cat] or 0, f.life[key][cat] or 0 }
            for i = 1, 4 do sums[i] = sums[i] + vals[i] end
            rows[#rows + 1] = { cat, mod.Money(vals[1]), mod.Money(vals[2]), mod.Money(vals[3]), mod.Money(vals[4]) }
        end
        rows[#rows + 1] = { "Total", mod.Money(sums[1]), mod.Money(sums[2]), mod.Money(sums[3]), mod.Money(sums[4]), total = true }
        v.table:Fill(rows)
        v.note:SetText(f.since and ("Tracked since %s. Sorted by what was open when the gold changed (vendor, mailbox, flight master, trade, ...)."):format(date("%Y-%m-%d", f.since))
            or "Nothing tracked yet: earnings and expenses are counted from this version on.")
        local lines = {}
        for _, w in ipairs(mod.GameWealth()) do
            if w[2] == key or (side == "earn" and w[2] == "o") then
                lines[#lines + 1] = ("|cffb0b0b0%s:|r  %s"):format(w[1], w[3] and mod.Money(w[3]) or "-")
            end
        end
        v.game:SetText(#lines > 0 and table.concat(lines, "\n") or "-")
    end

    -- Kills --------------------------------------------------------------------
    local k = panels.kills
    local kscope = UI.Dropdown(k, 300, "Show", function() return mod.CharChoices("This account") end,
        function() return M.db.killScope end, function(v) M.db.killScope = v; mod.Redraw() end)
    kscope:SetPoint("TOPLEFT", 0, 0)
    local ky = -(UI.ROW + 8)
    -- six boxes: NPCs | Rares | Dungeon Bosses | Big Baddies | Deaths / By Gravity | Critters
    local BOX_H, GAP = 54, 8
    local boxW = math.floor((PAGE_W - 5 * GAP) / 6)
    local kboxes = {}
    local function Box(i, key, label, colour, tip)
        local b = CreateFrame("Frame", nil, k)
        b:SetSize(boxW, BOX_H)
        b:SetPoint("TOPLEFT", k, "TOPLEFT", (i - 1) * (boxW + GAP), ky)
        b:SetFrameLevel(k:GetFrameLevel() + 5)
        UI.Fill(b, 1, 1, 1, 0.03)
        UI.Border(b, 1, 1, 1, 0.08)
        b.number = UI.Label(b, "0", "GameFontHighlightLarge")
        pcall(b.number.SetFont, b.number, STANDARD_TEXT_FONT, 22, "")
        b.number:SetPoint("TOP", 0, -8)
        b.number:SetTextColor(colour[1], colour[2], colour[3])
        b.label = UI.Label(b, label)
        b.label:SetPoint("TOP", b.number, "BOTTOM", 0, -3)
        b.label:SetTextColor(0.6, 0.6, 0.6)
        b:EnableMouse(true)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 1, 1)
            GameTooltip:AddLine(tip, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        kboxes[key] = b
        return b
    end
    Box(1, "all", "NPCs", { 1, 1, 1 }, "Every NPC killed.")
    Box(2, "rare", "Rares", { 0.75, 0.75, 1 }, "Rare and rare elite NPCs.")
    Box(3, "dboss", "Dungeon Bosses", { 1, 0.6, 0.2 }, "Bosses of dungeons: encounter bosses and NPCs with the game's boss flag inside a dungeon (raid bosses count as Big Baddies).")
    Box(4, "big", "Big Baddies", { 1, 0.3, 0.3 }, "Raid bosses, and NPCs with the game's boss flag outside instances: world bosses and skull-level (??) bosses.")
    -- deaths: split into two halves
    local dbox = CreateFrame("Frame", nil, k)
    dbox:SetSize(boxW, BOX_H)
    dbox:SetPoint("TOPLEFT", k, "TOPLEFT", 4 * (boxW + GAP), ky)
    dbox:SetFrameLevel(k:GetFrameLevel() + 5)
    UI.Fill(dbox, 1, 1, 1, 0.03)
    UI.Border(dbox, 1, 1, 1, 0.08)
    local split = dbox:CreateTexture(nil, "ARTWORK")
    split:SetColorTexture(1, 1, 1, 0.08)
    split:SetHeight(1)
    split:SetPoint("LEFT", 4, 0)
    split:SetPoint("RIGHT", -4, 0)
    local function Half(top, label)
        local n = UI.Label(dbox, "0", "GameFontHighlight")
        pcall(n.SetFont, n, STANDARD_TEXT_FONT, 15, "")
        n:SetPoint(top and "TOPLEFT" or "BOTTOMLEFT", 10, top and -6 or 6)
        local l = UI.Label(dbox, label)
        l:SetPoint("LEFT", n, "RIGHT", 6, 0)
        l:SetTextColor(0.6, 0.6, 0.6)
        return n
    end
    kboxes.deaths = { number = Half(true, "Deaths") }
    kboxes.deaths.number:SetTextColor(0.9, 0.9, 0.9)
    kboxes.gravity = { number = Half(false, "By Gravity") }
    kboxes.gravity.number:SetTextColor(0.6, 0.8, 1)
    dbox:EnableMouse(true)
    dbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Deaths", 1, 1, 1)
        GameTooltip:AddLine("Every death; \"By Gravity\": the ones right after a fall.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    dbox:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- critters: a smaller, playful box
    local cb = CreateFrame("Frame", nil, k)
    cb:SetSize(boxW, BOX_H - 10)
    cb:SetPoint("TOPLEFT", k, "TOPLEFT", 5 * (boxW + GAP), ky - 5)
    cb:SetFrameLevel(k:GetFrameLevel() + 5)
    UI.Fill(cb, 0.4, 1, 0.5, 0.06)
    UI.Border(cb, 0.4, 1, 0.5, 0.35)
    local sheep = cb:CreateTexture(nil, "ARTWORK")
    sheep:SetTexture("Interface\\Icons\\Spell_Nature_Polymorph")
    sheep:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    sheep:SetSize(26, 26)
    sheep:SetPoint("LEFT", 8, 0)
    sheep:SetRotation(math.rad(-12))
    local cn = UI.Label(cb, "0", "GameFontHighlight")
    pcall(cn.SetFont, cn, STANDARD_TEXT_FONT, 16, "")
    cn:SetPoint("TOPLEFT", sheep, "TOPRIGHT", 8, 2)
    cn:SetTextColor(0.5, 1, 0.55)
    local cl = UI.Label(cb, "cuddly kills")
    cl:SetPoint("TOPLEFT", cn, "BOTTOMLEFT", 0, -1)
    cl:SetTextColor(0.55, 0.75, 0.55)
    kboxes.critter = { number = cn }
    cb:EnableMouse(true)
    cb:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Critters", 0.5, 1, 0.55)
        GameTooltip:AddLine("Rabbits, squirrels, toads... They had it coming.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- left: top kills by kind and zone, top killers
    local below = ky - BOX_H - 14
    local KL = UI.Column(k, 0, below, COL_W)
    local KIND_CHOICES = {
        { value = "ALL", text = "All kills" },
        { value = "rare", text = "Rares" },
        { value = "dboss", text = "Dungeon Bosses" },
        { value = "big", text = "Big Baddies" },
        { value = "critter", text = "Critters" },
    }
    local kkind = UI.Dropdown(k, COL_W, "Kills", KIND_CHOICES,
        function() return M.db.killKind end, function(v) M.db.killKind = v; mod.Redraw() end)
    KL:Add(kkind, UI.ROW + 2)
    local kzone = UI.Dropdown(k, COL_W, "Zone", function() return mod.KillZoneChoices(M.db.killScope) end,
        function() return M.db.killZone end, function(v) M.db.killZone = v; mod.Redraw() end)
    KL:Add(kzone, UI.ROW + 6)
    KL:Header("Top 10 kills")
    local top = RankList(k, COL_W, 10)
    KL:Add(top, 10 * 18 + 4)
    KL:Header("Top 3 zones with most NPC kills")
    local topZones = RankList(k, COL_W, 3)
    KL:Add(topZones, 3 * 18)

    -- right: the Dungeon Journal, a box of its own with a title like a page's
    local JROWS = 7
    local jbox = CreateFrame("Frame", nil, k)
    jbox:SetPoint("TOPLEFT", k, "TOPLEFT", COL2_X - 8, below)
    jbox:SetSize(COL_W + 16, 34 + (UI.ROW + 4) + 56 + ROW_H * (JROWS + 1) + 16)
    UI.Fill(jbox, A[1], A[2], A[3], 0.04)
    UI.Border(jbox, A[1], A[2], A[3], 0.30)
    local jicon = jbox:CreateTexture(nil, "ARTWORK")
    jicon:SetTexture("Interface\\Icons\\INV_Misc_Book_11")
    jicon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    jicon:SetSize(22, 22)
    jicon:SetPoint("TOPLEFT", 8, -7)
    local jtitle = UI.Label(jbox, "Dungeon Journal", "GameFontNormalLarge")
    jtitle:SetPoint("LEFT", jicon, "RIGHT", 8, 0)
    jtitle:SetTextColor(A[1], A[2], A[3])
    local jline = jbox:CreateTexture(nil, "ARTWORK")
    jline:SetColorTexture(A[1], A[2], A[3], 0.35)
    jline:SetHeight(1)
    jline:SetPoint("TOPLEFT", 8, -34)
    jline:SetPoint("TOPRIGHT", -8, -34)
    local KR = UI.Column(jbox, 8, -40, COL_W)
    local jinst = UI.Dropdown(jbox, COL_W, "Instance", function() return mod.JournalChoices(M.db.killScope) end,
        function() return mod.JournalInstance(M.db.killScope) end, function(v) mod.journalPick = v; mod.Redraw() end)
    KR:Add(jinst, UI.ROW + 4)
    local junique = UI.Label(jbox, "")
    KR:Add(junique, 16)
    local jvisits = UI.Label(jbox, "")
    jvisits:SetTextColor(0.6, 0.6, 0.6)
    KR:Add(jvisits, 16)
    local jkills = UI.Label(jbox, "")
    jkills:SetTextColor(0.6, 0.6, 0.6)
    KR:Add(jkills, 20)
    local journal = Grid(jbox, {
        { "Boss", x = 8, w = 180 },
        { "Killed", right = 262, w = 64 },
        { "Killed me", right = COL_W - 8, w = 70 },
    }, JROWS, COL_W)
    KR:Add(journal, ROW_H * (JROWS + 1) + 6)

    -- below the journal: who killed you most
    local KB = UI.Column(k, COL2_X, below - jbox:GetHeight() - 10, COL_W)
    KB:Header("Top 3 killed by")
    local killers = RankList(k, COL_W, 3)
    KB:Add(killers, 3 * 18)

    local function DrawKills()
        kscope.Refresh() kkind.Refresh() kzone.Refresh() jinst.Refresh()
        local scope = M.db.killScope
        local t = mod.KillTotals(scope)
        for key, b in pairs(kboxes) do b.number:SetText(Num(t[key] or 0)) end
        top:Show_(mod.TopKills(scope, M.db.killKind or "ALL", M.db.killZone or "ALL", "killDetail", 10), "No kills recorded yet.")
        killers:Show_(mod.TopKills(scope, "ALL", M.db.killZone or "ALL", "deathDetail", 3), "Nobody killed you yet.")
        topZones:Show_(mod.TopKillZones(scope, 3), "No kills with a zone recorded yet.")
        local inst = mod.JournalInstance(scope)
        local j = inst and mod.Journal(scope, inst)
        local uniq = mod.UniqueInstances(scope)
        junique:SetText(("Total unique instances visited: |cffffffff%d|r"):format(uniq))
        if j then
            jvisits:SetText(j.visits > 0 and ("Visited %d %s, last on %s."):format(j.visits, j.visits == 1 and "time" or "times",
                date("%Y-%m-%d %H:%M", j.last)) or "No visits recorded.")
            jkills:SetText(("NPCs killed: |cffffffff%s|r   Dungeon bosses killed: |cffffffff%s|r"):format(Num(j.npcs), Num(j.bossKills)))
            local rows = {}
            for _, b in ipairs(j.bosses) do rows[#rows + 1] = { cells = { b.name, Num(b.kills), Num(b.deaths) } } end
            journal:Show_(rows, "No dungeon bosses recorded here yet.")
        else
            jvisits:SetText("No instance with kills recorded yet.")
            jkills:SetText("")
            journal:Show_({}, "")
        end
    end

    -- Quests -------------------------------------------------------------------
    local q = panels.quests
    local qc = UI.Column(q, 0, 0, PAGE_W)
    local qscope = UI.Dropdown(q, 300, "Show", function() return mod.CharChoices("This account") end,
        function() return M.db.questScope end, function(v) M.db.questScope = v; mod.Redraw() end)
    qc:Add(qscope, UI.ROW + 8)
    -- three tiles: large number, small label below
    local TILE_GAP = 12
    local tileW = math.floor((PAGE_W - 4 * TILE_GAP) / 5)
    local tiles = {}
    for i, t in ipairs({ { "A", "accepted" }, { "C", "completed" }, { "X", "abandoned" },
                         { "S", "scanned quests" }, { "SC", "scanned completed" } }) do
        local tile = CreateFrame("Frame", nil, q)
        tile:SetSize(tileW, 84)
        tile:SetPoint("TOPLEFT", q, "TOPLEFT", (i - 1) * (tileW + TILE_GAP), qc.y)
        UI.Fill(tile, 1, 1, 1, 0.03)
        UI.Border(tile, 1, 1, 1, 0.08)
        tile.number = UI.Label(tile, "0", "GameFontHighlightHuge")
        pcall(tile.number.SetFont, tile.number, STANDARD_TEXT_FONT, 34, "")
        tile.number:SetPoint("TOP", 0, -12)
        tile.label = UI.Label(tile, t[2])
        tile.label:SetPoint("TOP", tile.number, "BOTTOM", 0, -4)
        tile.label:SetTextColor(0.6, 0.6, 0.6)
        tile:EnableMouse(true)
        tile:SetFrameLevel(q:GetFrameLevel() + 5)
        tile:SetScript("OnEnter", function(self)
            if not self.tip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            -- (gsub returns two values: the count must not become SetText's colour)
            GameTooltip:SetText((t[2]:gsub("^%l", string.upper)), 1, 1, 1)
            GameTooltip:AddLine(self.tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        tile:SetScript("OnLeave", function() GameTooltip:Hide() end)
        tiles[t[1]] = tile
    end
    tiles.A.number:SetTextColor(1, 0.82, 0)
    tiles.C.number:SetTextColor(0.4, 1, 0.4)
    tiles.X.number:SetTextColor(1, 0.4, 0.4)
    tiles.S.number:SetTextColor(0.6, 0.6, 0.6)
    tiles.SC.number:SetTextColor(0.6, 0.8, 0.6)
    qc:Space(84 + 16)
    qc:Header("Last 10 completed quests")
    -- small table: completed | character | quest | level | XP | money
    local QCOLS = {
        { x = 8, w = 104, head = "Completed" },
        { x = 116, w = 96, head = "Character" },
        { x = 216, w = 196, head = "Quest" },
        { right = 474, w = 58, head = "Quest Lvl" },
        { right = 536, w = 58, head = "Char Lvl" },
        { right = 600, w = 60, head = "XP" },
        { right = PAGE_W - 8, w = 86, head = "Money" },
    }
    local recent = CreateFrame("Frame", nil, q)
    recent:SetSize(PAGE_W, ROW_H * 11 + 4)
    qc:Add(recent, ROW_H * 11 + 8)
    local function Cell(parent, col, y, template)
        local l = UI.Label(parent, "", template)
        if col.right then
            l:SetPoint("TOPRIGHT", parent, "TOPLEFT", col.right, y)
            l:SetJustifyH("RIGHT")
        else
            l:SetPoint("TOPLEFT", parent, "TOPLEFT", col.x, y)
            l:SetJustifyH("LEFT")
        end
        l:SetWidth(col.w)
        l:SetWordWrap(false)
        return l
    end
    for _, col in ipairs(QCOLS) do
        local l = Cell(recent, col, -3, "GameFontNormal")
        l:SetText(col.head)
        l:SetTextColor(A[1], A[2], A[3])
    end
    local qline = recent:CreateTexture(nil, "ARTWORK")
    qline:SetColorTexture(1, 1, 1, 0.08)
    qline:SetHeight(1)
    qline:SetPoint("TOPLEFT", 0, -ROW_H)
    qline:SetWidth(PAGE_W)
    local qrows = {}
    for i = 1, 10 do
        local row = CreateFrame("Frame", nil, recent)
        row:SetSize(PAGE_W, ROW_H)
        row:SetPoint("TOPLEFT", 0, -ROW_H - 2 - (i - 1) * ROW_H)
        H.RowBackground(row, i)
        row.cells = {}
        for c, col in ipairs(QCOLS) do row.cells[c] = Cell(row, col, -4) end
        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if not self.quest then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.quest.name)
            GameTooltip:AddLine(("Quest ID %d"):format(self.quest.id), 1, 1, 1)
            if self.quest.cl then GameTooltip:AddLine(("Completed at character level %d"):format(self.quest.cl), 1, 1, 1) end
            for _, it in ipairs(self.quest.items or {}) do
                local colour = it.q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[it.q]
                local r, g, b = 1, 1, 1
                if colour then r, g, b = colour.r, colour.g, colour.b end
                GameTooltip:AddDoubleLine((it.n or ("item " .. tostring(it.id))) .. (it.pick and " |cff888888(chosen)|r" or ""),
                    "x" .. (it.c or 1), r, g, b, 1, 1, 1)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        qrows[i] = row
    end
    local qempty = UI.Label(recent, "No completed quests recorded yet.")
    qempty:SetPoint("TOPLEFT", 8, -ROW_H - 8)
    qempty:SetTextColor(0.5, 0.5, 0.5)
    qc:Note("Scanned quests (Settings tab) have no completion date, so they don't show here.")

    local function DrawQuests()
        qscope.Refresh()
        local s = mod.Store()
        local me = MMT.PlayerFull()
        -- accepted / completed / abandoned: tracked by MMT; scanned: found by the scan
        local n = { A = 0, C = 0, X = 0, S = 0, SC = 0 }
        local done = {}
        for key, c in pairs(s.chars) do
            if mod.InScope(M.db.questScope, key) then
                for id, rec in pairs(c.quests or {}) do
                    if rec.scan then
                        n.S = n.S + 1
                        if rec.st == "C" then n.SC = n.SC + 1 end
                    else
                        -- accepted = every quest taken: active, completed and abandoned ones
                        n.A = n.A + 1
                        if rec.st == "C" or rec.st == "X" then n[rec.st] = n[rec.st] + 1 end
                    end
                    if rec.st == "C" and rec.tc then
                        done[#done + 1] = { id = id, rec = rec, key = key, class = c.class }
                    end
                end
            end
        end
        for k, tile in pairs(tiles) do tile.number:SetText(BreakUpLargeNumbers and BreakUpLargeNumbers(n[k]) or tostring(n[k])) end
        tiles.A.tip = "Quests this character took while MMT tracked them: the ones still active in the quest log plus the completed and abandoned ones."
        tiles.C.tip = "Quests MMT saw being turned in (with date, experience and money)."
        tiles.X.tip = "Quests MMT saw being abandoned (and not accepted again since)."
        tiles.S.tip = "Quests found by \"Scan completed quests\" (Settings tab): the completed ones plus the quest log at the time of the scan. Not counted in the three tiles on the left."
        tiles.SC.tip = "Scanned quests the game reports as completed: no date, experience or money."
        table.sort(done, function(a, b) if a.rec.tc ~= b.rec.tc then return a.rec.tc > b.rec.tc end return a.id > b.id end)
        for i, row in ipairs(qrows) do
            local e = done[i]
            row:SetShown(e ~= nil)
            if e then
                local r = e.rec
                local name = r.n or ("Quest " .. e.id)
                row.quest = { id = e.id, name = name, cl = r.cl, items = r.items }
                row.cells[1]:SetText(date("%Y-%m-%d %H:%M", r.tc))
                row.cells[2]:SetText(mod.CharName(e.key, e.class))
                row.cells[3]:SetText(name)
                row.cells[4]:SetText(r.l and tostring(r.l) or "")
                row.cells[5]:SetText(r.cl and tostring(r.cl) or "")
                row.cells[6]:SetText(r.xp and (BreakUpLargeNumbers and BreakUpLargeNumbers(r.xp) or tostring(r.xp)) or "")
                row.cells[7]:SetText(r.cp and mod.Money(r.cp) or "")
                for c = 1, 7 do row.cells[c]:SetTextColor(0.8, 0.8, 0.8) end
                row.cells[3]:SetTextColor(1, 1, 1)
            end
        end
        qempty:SetShown(#done == 0)
    end

    -- Leveling -----------------------------------------------------------------
    local lvp = panels.leveling
    local lc = UI.Column(lvp, 0, 0, PAGE_W)
    local lscope = UI.Dropdown(lvp, 300, "Show", function() return mod.CharChoices("Average of account") end,
        function() return M.db.levelScope end, function(v) M.db.levelScope = v; mod.Redraw() end)
    lc:Add(lscope, UI.ROW + 8)
    local LEVEL_ROWS = 17
    local levelGrid = Grid(lvp, {
        { "Level", right = 44, w = 40 },
        { "Time to Level", x = 56, w = 96 },
        { "Date/Time leveled", x = 156, w = 120 },
        { "Quests", right = 334, w = 54 },
        { "NPCs", right = 388, w = 50 },
        { "Deaths", right = 440, w = 48 },
        { "Instances", right = 506, w = 62 },
        { "Professions", right = 584, w = 74 },
        { "Fav. Zone", x = 596, w = PAGE_W - 600 },
    }, LEVEL_ROWS)
    lc:Add(levelGrid, ROW_H * (LEVEL_ROWS + 1) + 10)
    local levelNote = lc:Note("")

    local function DrawLeveling()
        lscope.Refresh()
        local scope = M.db.levelScope or "CHAR"
        if scope ~= "CHAR" and scope ~= "ACCOUNT" and not (scope:sub(1, 5) == "char:" and mod.Store().chars[scope:sub(6)]) then
            scope = "CHAR"   -- an old choice (team / all accounts) or a character no longer here
        end
        local rows = {}
        -- first row: the sum of every row below (time, quests, kills, deaths, instances)
        local total = { t = 0, q = 0, k = 0, d = 0, i = 0, pf = 0, zones = {}, pr = {} }
        local function Count(t, q, k, d, i, z, pf, pr)
            total.t, total.q, total.k, total.d, total.i = total.t + (t or 0), total.q + (q or 0),
                total.k + (k or 0), total.d + (d or 0), total.i + (i or 0)
            total.pf = total.pf + (pf or 0)
            if z and z ~= "" then total.zones[z] = (total.zones[z] or 0) + 1 end
            for name, x in pairs(pr or {}) do
                local tp = total.pr[name]
                if tp then tp.s, tp.e = math.min(tp.s, x.s), math.max(tp.e, x.e)
                else total.pr[name] = { s = x.s, e = x.e } end
            end
        end
        local function TotalRow(average)
            local fav, favN
            for z, n in pairs(total.zones) do if not favN or n > favN then fav, favN = z, n end end
            local F = average and Avg or Num
            return { accent = true,
                cells = { "Total", mod.Duration(total.t), "", F(total.q), F(total.k), F(total.d), F(total.i), F(total.pf), fav or "" },
                tip = function(t)
                    t:SetText("Total")
                    t:AddLine(average and "The sum of the averages below: what a character of this account takes up to the highest level listed."
                        or "The sum of every level below. Fav. Zone: the zone that was the favourite on the most levels.", 1, 1, 1, true)
                    if not average then mod.ProfessionTooltip(t, select(2, mod.ProfessionSum(total.pr))) end
                end }
        end
        if scope ~= "ACCOUNT" then
            levelGrid.heads[3]:SetText("Date/Time leveled")
            local key = scope == "CHAR" and (MMT.PlayerFull() or "") or scope:sub(6)
            local c = mod.Store().chars[key]
            for _, r in ipairs(c and mod.CharLevelRows(c, true, key) or {}) do
                if r.missing then
                    rows[#rows + 1] = {
                        cells = { tostring(r.L), "no data recorded", "(was addon disabled?)", "", "", "", "", "", "" },
                        grey = true,
                        tip = function(t)
                            t:SetText(("Level %d"):format(r.L))
                            t:AddLine("Nothing was recorded on this level: MMT, the Statistics module or its Leveling tracking was off (or not installed yet) then.", 1, 1, 1, true)
                        end,
                    }
                else
                local pf, plist = mod.ProfessionSum(r.pr)
                local share = mod.RunXPShare(r)
                rows[#rows + 1] = {
                    cells = { tostring(r.L), mod.Duration(r.t) .. ((r.partial or r.current or r.estimated) and " *" or ""),
                        r.done and ((r.estimated and "~ " or "") .. date("%Y-%m-%d %H:%M", r.done))
                            or (r.current and "(current)" or "(unknown)"),
                        Num(r.q), Num(r.k), Num(r.d), Num(r.i or 0), Num(pf), r.z or "" },
                    grey = r.current,
                    tip = (r.partial or r.current or r.estimated or r.open or #plist > 0) and function(t)
                        t:SetText(("Level %d"):format(r.L))
                        if r.current then t:AddLine("The current level: still running.", 1, 1, 1, true) end
                        if r.estimated or r.open then t:AddLine("The level-up wasn't recorded (MMT or the Leveling tracking was off then): the time shown is the next level's start.", 1, 1, 1, true) end
                        if r.partial then t:AddLine("Tracking began during this level: the time and counts are only from then on.", 1, 1, 1, true) end
                        mod.ProfessionTooltip(t, plist)
                    end or nil,
                }
                end
            end
            for _, r in ipairs(c and mod.CharLevelRows(c) or {}) do Count(r.t, r.q, r.k, r.d, r.i, r.z, (mod.ProfessionSum(r.pr)), r.pr) end
            if #rows > 0 then table.insert(rows, 1, TotalRow(false)) end
            levelNote:SetText("Time counts while this character is logged in. * = the current level, tracking began during it, or its level-up wasn't recorded (~ time). Instances: entered on that level. Professions: skill-ups on that level (hover for each).")
        else
            levelGrid.heads[3]:SetText("Characters")
            for _, r in ipairs(mod.AverageLevelRows(scope)) do
                rows[#rows + 1] = {
                    cells = { tostring(r.L), r.t and mod.Duration(r.t) or "-", tostring(r.n), Avg(r.q), Avg(r.k), Avg(r.d), Avg(r.i), Avg(r.pf or 0), r.z or "" },
                }
                Count(r.t, r.q, r.k, r.d, r.i, r.z, r.pf)
            end
            if #rows > 0 then table.insert(rows, 1, TotalRow(true)) end
            levelNote:SetText("Averages per level over this account's characters that have it; the time only over the ones that finished it (from its start).")
        end
        levelGrid:Show_(rows, scope ~= "ACCOUNT" and "No levels recorded yet for this character." or "No levels recorded yet.")
    end

    -- Zones / Instances ----------------------------------------------------------
    local zp = panels.zones
    local zscope = UI.Dropdown(zp, COL_W, "Show", function() return mod.CharChoices("This account") end,
        function() return M.db.zoneScope end, function(v) M.db.zoneScope = v; mod.Redraw() end)
    zscope:SetPoint("TOPLEFT", 0, 0)
    local zview = UI.Dropdown(zp, COL_W, "List", {
        { value = "ZONES", text = "Zones" },
        { value = "INSTANCES", text = "Instances" },
    }, function() return M.db.zoneView end, function(v) M.db.zoneView = v; mod.Redraw() end)
    zview:SetPoint("TOPLEFT", COL2_X, 0)
    local zy = -(UI.ROW + 8)
    local favTiles = {}
    for i, t in ipairs({ { "time", "favorite zone (time spent)" }, { "kills", "most NPC kills in" } }) do
        local tile = CreateFrame("Frame", nil, zp)
        local w = math.floor((PAGE_W - 12) / 2)
        tile:SetSize(w, 48)
        tile:SetPoint("TOPLEFT", zp, "TOPLEFT", (i - 1) * (w + 12), zy)
        UI.Fill(tile, 1, 1, 1, 0.03)
        UI.Border(tile, 1, 1, 1, 0.08)
        tile.value = UI.Label(tile, "-", "GameFontHighlightLarge")
        pcall(tile.value.SetFont, tile.value, STANDARD_TEXT_FONT, 18, "")
        tile.value:SetPoint("TOP", 0, -7)
        tile.value:SetWidth(w - 16)
        tile.value:SetWordWrap(false)
        tile.value:SetTextColor(A[1], A[2], A[3])
        tile.label = UI.Label(tile, t[2])
        tile.label:SetPoint("TOP", tile.value, "BOTTOM", 0, -3)
        tile.label:SetTextColor(0.6, 0.6, 0.6)
        favTiles[t[1]] = tile
    end
    zy = zy - 48 - 4
    -- Instances: count the vendor trash looted (grey items' sell value) in Money
    local junkCheck = UI.Check(zp, 230, "Include vendor trash in Money",
        function() return M.db.instJunk ~= false end, function(v) M.db.instJunk = v; mod.Redraw() end,
        "Money also counts the sell value of the grey items looted during the visit (raw money + vendor trash). Off: only the money looted.")
    junkCheck:SetPoint("TOPRIGHT", zp, "TOPLEFT", PAGE_W, zy)
    zy = zy - UI.ROW
    local ZONE_ROWS = 15
    local zoneGrid = Grid(zp, {
        { "Zone Name", x = 8, w = 250 },
        { "Time Spent", right = 380, w = 110 },
        { "NPC kills", right = 470, w = 80 },
        { "Quests completed", right = 590, w = 110 },
        { "XP Gain", right = PAGE_W - 8, w = 90 },
    }, ZONE_ROWS)
    zoneGrid:SetPoint("TOPLEFT", 0, zy)
    -- money in the instance list: gold and silver with their coin icons
    local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
    local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
    local function MoneyGS(copper)
        copper = math.floor(copper or 0)
        local g, s = math.floor(copper / 10000), math.floor(copper / 100) % 100
        if g > 0 then return ("%d%s %d%s"):format(g, GOLD_ICON, s, SILVER_ICON) end
        return ("%d%s"):format(s, SILVER_ICON)
    end
    local instGrid = Grid(zp, {
        { "Instance Name", x = 8, w = 116 },
        { "ID", right = 168, w = 38 },
        { "Lvl In", right = 214, w = 42 },
        { "Lvl Out", right = 264, w = 46 },
        { "Time Spent", right = 330, w = 62 },
        { "Kills", right = 372, w = 38 },
        { "XP/Kill", right = 424, w = 48 },
        { "Quests", right = 470, w = 44 },
        { "XP Gain", right = 528, w = 56 },
        { "XP %", right = 570, w = 40 },
        { "XP/hr", right = 618, w = 46 },
        { "Money", right = PAGE_W - 8, w = 66 },
    }, ZONE_ROWS)
    instGrid:SetPoint("TOPLEFT", 0, zy)
    local zoneNote = UI.Label(zp, "")
    zoneNote:SetPoint("TOPLEFT", 0, zy - ROW_H * (ZONE_ROWS + 1) - 12)
    zoneNote:SetWidth(PAGE_W)
    zoneNote:SetJustifyH("LEFT")
    zoneNote:SetTextColor(0.6, 0.6, 0.6)

    local function DrawZones()
        zscope.Refresh()
        zview.Refresh()
        local me = MMT.PlayerFull()
        local zones, runs = {}, {}
        for key, c in pairs(mod.Store().chars) do
            if mod.InScope(M.db.zoneScope, key) then
                for key0, z in pairs(c.zones or {}) do
                    -- land zones by name (a zone read once without its map ID counts the same)
                    local zk = z.inst and key0 or ("name:" .. tostring(z.n))
                    local sum = zones[zk] or { n = z.n, inst = z.inst, t = 0, k = 0, q = 0, xp = 0 }
                    sum.t, sum.k, sum.q, sum.xp = sum.t + (z.t or 0), sum.k + (z.k or 0), sum.q + (z.q or 0), sum.xp + (z.xp or 0)
                    zones[zk] = sum
                end
                for _, r in ipairs(c.runs or {}) do runs[#runs + 1] = { r = r, key = key, class = c.class } end
            end
        end
        local favT, favK
        for _, z in pairs(zones) do
            if z.t > 0 and (not favT or z.t > favT.t) then favT = z end
            if z.k > 0 and (not favK or z.k > favK.k) then favK = z end
        end
        favTiles.time.value:SetText(favT and favT.n or "-")
        favTiles.kills.value:SetText(favK and favK.n or "-")
        local instances = M.db.zoneView == "INSTANCES"
        zoneGrid:SetShown(not instances)
        instGrid:SetShown(instances)
        junkCheck:SetShown(instances)
        junkCheck.Refresh()
        local withJunk = M.db.instJunk ~= false
        if instances then
            -- without a readable copy ID (hidden inside instances on WoW: Forever)
            -- the runs of an instance are numbered in order: #1, #2, ...
            table.sort(runs, function(a, b) return (a.r.enter or 0) < (b.r.enter or 0) end)
            local count = {}
            for _, e in ipairs(runs) do
                local k = e.key .. ":" .. tostring(e.r.map)
                count[k] = (count[k] or 0) + 1
                e.nr = count[k]
            end
            table.sort(runs, function(a, b) return (a.r.enter or 0) > (b.r.enter or 0) end)
            local rows = {}
            for _, e in ipairs(runs) do
                local r = e.r
                local perHour = (r.t or 0) >= 60 and (r.xp or 0) / (r.t / 3600) or nil
                local share = mod.RunXPShare(r)
                local perKill = mod.RunXPPerKill(r)
                local pf, plist = mod.ProfessionSum(r.pr)
                rows[#rows + 1] = {
                    cells = { r.n or ("Instance " .. tostring(r.map)), r.uid and tostring(r.uid) or ("#" .. e.nr),
                        r.lvIn and tostring(r.lvIn) or "",
                        (r.lvOut and not (r.leave == nil and e.key == me)) and tostring(r.lvOut)
                            or ((r.leave == nil and e.key == me) and (mod.LevelNow() .. "*") or ""),
                        mod.Clock(r.t),
                        Num(r.k), perKill and Num(perKill) or "-", Num(r.q or 0), Num(r.xp),
                        share and ("%d%%"):format(math.floor(share + 0.5)) or "-",
                        perHour and Num(perHour) or "-", MoneyGS((r.cp or 0) + (withJunk and (r.junk or 0) or 0)) },
                    tip = function(t)
                        t:SetText((r.n or "Instance") .. (r.zn and (" (" .. r.zn .. ")") or ""), 1, 1, 1)
                        local lvOut = r.lvOut
                        if r.leave == nil and e.key == me then lvOut = mod.LevelNow() end
                        t:AddDoubleLine("Entered:", date("%Y-%m-%d %H:%M", r.enter or 0) .. (r.lvIn and ("  (Level: %d)"):format(r.lvIn) or ""), 0.7, 0.7, 0.7, 1, 1, 1)
                        t:AddDoubleLine("Exit:", (r.leave and date("%Y-%m-%d %H:%M", r.leave) or "still inside")
                            .. (lvOut and ("  (Level: %d)"):format(lvOut) or ""), 0.7, 0.7, 0.7, 1, 1, 1)
                        local hours = (r.t or 0) / 3600
                        local function PerHour(v) return hours > 0 and v / hours or nil end
                        local xpH, cpH, junkH = PerHour(r.xp or 0), PerHour(r.cp or 0), PerHour(r.junk or 0)
                        t:AddDoubleLine("XP gained:", Num(r.xp or 0) .. (xpH and ("  (%s / hr)"):format(Num(xpH)) or ""), 0.7, 0.7, 0.7, 1, 1, 1)
                        if share then
                            t:AddDoubleLine("XP of a level:", ("%.1f%% of level %d"):format(share, r.lvIn), 0.7, 0.7, 0.7, 1, 1, 1)
                        end
                        t:AddDoubleLine("Money gained:", mod.Money(r.cp or 0) .. (cpH and ("  (%s / hr)"):format(mod.Money(cpH)) or ""), 0.7, 0.7, 0.7, 1, 1, 1)
                        t:AddDoubleLine("Vendor trash:", mod.Money(r.junk or 0) .. (junkH and ("  (%s / hr)"):format(mod.Money(junkH)) or ""), 0.7, 0.7, 0.7, 1, 1, 1)
                        t:AddDoubleLine("Kills:", Num(r.k or 0), 0.7, 0.7, 0.7, 1, 1, 1)
                        t:AddDoubleLine("XP/Kill:", perKill and (Num(perKill) .. ("  (%s XP from kills)"):format(Num(r.kx))) or "-", 0.7, 0.7, 0.7, 1, 1, 1)
                        t:AddDoubleLine("Quests completed:", Num(r.q or 0), 0.7, 0.7, 0.7, 1, 1, 1)
                        t:AddDoubleLine("Profession skill-ups:", Num(pf), 0.7, 0.7, 0.7, 1, 1, 1)
                        if #plist > 0 then
                            for _, x in ipairs(plist) do
                                t:AddDoubleLine("   " .. x[1], ("%d - %d"):format(x[2] or 0, x[3] or 0), 0.7, 0.7, 0.7, 1, 1, 1)
                            end
                        end
                        t:AddLine(" ")
                        t:AddLine(mod.CharName(e.key, e.class), 0.7, 0.7, 0.7)
                        -- this character's visits of this instance (all / in the last 60 minutes)
                        local all, hour = 0, 0
                        for _, x in ipairs(mod.Store().chars[e.key] and mod.Store().chars[e.key].runs or {}) do
                            if x.map == r.map then
                                all = all + 1
                                if (x.enter or 0) > time() - 3600 then hour = hour + 1 end
                            end
                        end
                        t:AddLine(("This character entered this instance %d %s (%d in last 60 minutes)."):format(
                            all, all == 1 and "time" or "times", hour), 0.7, 0.7, 0.7, true)
                        t:AddLine(" ")
                        t:AddLine("Right-click: remove this visit", 0.5, 0.5, 0.5)
                    end,
                    onRightClick = function()
                        if r.leave == nil and e.key == me then
                            MMT.Print("Statistics: leave the instance first, then remove this visit.")
                            return
                        end
                        GameTooltip:Hide()
                        MMT.UI.Confirm(("Remove this visit of %s (%s)?\nIt still counts for the hourly instance limit."):format(
                            r.n or "the instance", date("%Y-%m-%d %H:%M", r.enter or 0)), "Remove", function()
                            if mod.RemoveRun(e.key, r) then mod.Redraw() end
                        end, "Cancel")
                    end,
                }
            end
            instGrid:Show_(rows, "No instance visits recorded yet.")
            zoneNote:SetText(("One row per visit; re-entering an instance asks whether it is the same one. XP includes quest rewards; XP %% = of the XP the entry level needed. %s"):format(mod.HourText()))
        else
            local list = {}
            for _, z in pairs(zones) do if not z.inst then list[#list + 1] = z end end
            table.sort(list, function(a, b) if a.t ~= b.t then return a.t > b.t end return (a.n or "") < (b.n or "") end)
            local rows = {}
            for _, z in ipairs(list) do
                rows[#rows + 1] = { cells = { z.n or "?", mod.Clock(z.t), Num(z.k), Num(z.q), Num(z.xp) } }
            end
            zoneGrid:Show_(rows, "No zones recorded yet.")
            zoneNote:SetText("Main zones only (a town counts for its zone). Time in hh:mm:ss while logged in; XP includes quest rewards.")
        end
    end

    -- Professions ------------------------------------------------------------------
    local pp = panels.professions
    local TILE_GAP, TILE_H = 8, 66
    local tileW = math.floor((PAGE_W - 4 * TILE_GAP) / 5)
    local profTiles = {}
    for i = 1, 5 do
        local tile = CreateFrame("Frame", nil, pp)
        tile:SetSize(tileW, TILE_H)
        tile:SetPoint("TOPLEFT", pp, "TOPLEFT", (i - 1) * (tileW + TILE_GAP), 0)
        UI.Fill(tile, 1, 1, 1, 0.03)
        UI.Border(tile, 1, 1, 1, 0.08)
        tile.kind = UI.Label(tile, "", "GameFontDisableSmall")
        tile.kind:SetPoint("TOP", 0, -6)
        tile.name = UI.Label(tile, "", "GameFontHighlight")
        tile.name:SetPoint("TOP", tile.kind, "BOTTOM", 0, -4)
        tile.name:SetWidth(tileW - 12) tile.name:SetWordWrap(false)
        tile.value = UI.Label(tile, "", "GameFontHighlightLarge")
        pcall(tile.value.SetFont, tile.value, STANDARD_TEXT_FONT, 18, "")
        tile.value:SetPoint("TOP", tile.name, "BOTTOM", 0, -4)
        profTiles[i] = tile
    end
    local py = -(TILE_H + 12)
    local pscope = UI.Dropdown(pp, COL_W, "Character", function() return mod.CharChoices("All Characters") end,
        function() return M.db.profScope end, function(v) M.db.profScope = v; mod.Redraw() end)
    pscope:SetPoint("TOPLEFT", 0, py)
    local pfilter = UI.Dropdown(pp, COL_W, "Profession", function() return mod.ProfessionChoices(M.db.profScope) end,
        function() return M.db.profFilter end, function(v) M.db.profFilter = v; mod.Redraw() end)
    pfilter:SetPoint("TOPLEFT", COL2_X, py)
    py = py - UI.ROW - 10
    local PROF_ROWS = 13
    local profGrid = Grid(pp, {
        { "Character", x = 8, w = 116 },
        { "Char. Lvl", right = 190, w = 60 },
        { "Profession", x = 202, w = 104 },
        { "DateTime", x = 310, w = 112 },
        { "Level Ups", right = 516, w = 90 },
        { "Gold Start", right = 604, w = 84 },
        { "Gold End", right = PAGE_W - 8, w = 84 },
    }, PROF_ROWS)
    profGrid:SetPoint("TOPLEFT", 0, py)
    local profNote = UI.Label(pp, "")
    profNote:SetPoint("TOPLEFT", 0, py - ROW_H * (PROF_ROWS + 1) - 12)
    profNote:SetWidth(PAGE_W)
    profNote:SetJustifyH("LEFT")
    profNote:SetTextColor(0.6, 0.6, 0.6)

    local function DrawProfessions()
        pscope.Refresh()
        pfilter.Refresh()
        local scope = M.db.profScope or "CHAR"
        if scope ~= "CHAR" and scope ~= "ACCOUNT" and not (scope:sub(1, 5) == "char:" and mod.Store().chars[scope:sub(6)]) then
            scope = "CHAR"
        end
        -- tiles: the chosen character, else this one
        local key = scope:sub(1, 5) == "char:" and scope:sub(6) or MMT.PlayerFull()
        local c = key and mod.Store().chars[key]
        for i, tdata in ipairs(mod.ProfessionTiles(c)) do
            local tile = profTiles[i]
            tile.kind:SetText(tdata[1])
            if tdata[2] then
                tile.name:SetText(tdata[2])
                tile.name:SetTextColor(1, 1, 1)
                tile.value:SetText(tdata[4] and tdata[4] > 0 and ("%d / %d"):format(tdata[3] or 0, tdata[4]) or tostring(tdata[3] or 0))
                tile.value:SetTextColor(A[1], A[2], A[3])
            else
                tile.name:SetText(tdata.fixed or "Primary")
                tile.name:SetTextColor(0.5, 0.5, 0.5)
                tile.value:SetText("not learned")
                tile.value:SetTextColor(0.5, 0.5, 0.5)
            end
        end
        local rows = {}
        for _, x in ipairs(mod.ProfessionRows(scope, M.db.profFilter or "ALL")) do
            local e = x.e
            rows[#rows + 1] = {
                cells = { mod.CharName(x.key, x.class), tostring(e.lv or ""), e.p or "", date("%Y-%m-%d %H:00", e.h or 0),
                    ("+%d  (%d - %d)"):format(e.n or 0, e.s or 0, e.e or 0),
                    e.g1 and mod.Money(e.g1) or "-", e.g2 and mod.Money(e.g2) or "-" },
            }
        end
        profGrid:Show_(rows, M.db.trackProfessions == false and "Profession tracking is off (Settings tab)."
            or "No profession skill-ups recorded yet.")
        profNote:SetText("Skill-ups of one profession in the same hour on the same character level are one row (by the hour). Gold: at the first and the last skill-up of the row. This account only, not sent to the team.")
    end

    -- Settings -----------------------------------------------------------------
    local s = panels.settings
    local SL = UI.Column(s, 0, 0, COL_W)
    SL:Header("Tracking")
    SL:Check("Track gold", function() return M.db.trackGold end, function(v) M.db.trackGold = v; mod.RecordGold() end,
        "Records every character's gold after login and on every change: one record per day, kept for 60 days. Saved per account, not per profile.")
    SL:Check("Track kills and deaths", function() return M.db.trackKills end, function(v) M.db.trackKills = v end)
    SL:Check("Track leveling, zones and instances", function() return M.db.trackLeveling end, function(v) M.db.trackLeveling = v end,
        "Time played per level, zone and instance copy, with the quests, kills, deaths and experience there. For the Leveling and Zones tabs.")
    SL:Check("Track professions", function() return M.db.trackProfessions ~= false end,
        function(v) M.db.trackProfessions = v if v then mod.CheckProfessions() end end,
        "Records every skill-up of the primary and secondary professions: when (by the hour), the character level, the profession and its skill, and the gold at the time. For the Professions tab and the export. This account only, not sent to the team.")
    SL:Check("Track craft cooldowns", function() return M.db.trackCraftCD ~= false end,
        function(v) M.db.trackCraftCD = v if v then mod.ReadCraftCooldowns(true) end end,
        "Transmute (Alchemy), Mooncloth (Tailoring) and the Salt Shaker (Leatherworking): read after login, every hour and after using one, and shared with the team, with the date and time each is ready again. Only the professions a character has are looked at.")
    SL:Check("Alert when a craft cooldown is ready", function() return M.db.craftCDAlert end,
        function(v) M.db.craftCDAlert = v if v and mod.CheckCraftCDAlerts then mod.CheckCraftCDAlerts() end end,
        "A chat line and a raid warning: \"Transmute is ready on <name>\", once each time a cooldown is ready. Shown by the FTL leader's client for the whole team; without an FTL leader, each client for its own character.")
    SL:Check("Ask if a re-entered instance is the same", function() return M.db.askSameInstance ~= false end,
        function(v) M.db.askSameInstance = v end,
        "Entering an instance you left within the last 3 hours (no reset since) asks whether it is the same instance as before; \"Same instance\" adds the visit to the earlier row. Off: every entry is a new row. (The game hides the instance ID from addons.)")
    SL:Check("Chat notes about instances", function() return M.db.instanceNotes ~= false end,
        function(v) M.db.instanceNotes = v end,
        "On entering an instance: new or the same one, its visit number, and how many instances this account entered in the last hour (the game allows 5 per hour).")
    SL:Check("Track quests", function() return M.db.trackQuests end, function(v) M.db.trackQuests = v end,
        "Records the quests each character accepts, completes (with its level, the experience and the money of the reward) and abandons. For the export (Quests). Not sent to the team.")
    SL:Check("Share with the team", function() return M.db.share end, function(v) M.db.share = v; if v then mod.SendNow() end end,
        "Sends this account's gold (per character and per day) to the team and keeps theirs, for the Gold tab. Kills, quests, levels and zones stay on this account. Never in combat, at most as often as set below, and with the lowest priority.")
    SL:Slider("Send at most every (minutes)", 1, 30, 1, function() return M.db.sendEvery or 5 end,
        function(v) M.db.sendEvery = v end)
    -- this account's name ("WoW1", shared with the team; rename to match your game licenses)
    do
        local row = CreateFrame("Frame", nil, s)
        row:SetSize(COL_W, UI.ROW)
        local label = UI.Label(row, "Account name")
        label:SetPoint("LEFT")
        local box = UI.EditBox(row, 120, "", function(text, b) mod.SetAccountName(text) b:ClearFocus() end)
        box:SetPoint("LEFT", 110, 0)
        local hint = UI.Label(row, "")
        hint:SetPoint("LEFT", box, "RIGHT", 8, 0)
        hint:SetTextColor(0.55, 0.55, 0.55)
        UI.Tooltip(box, "Account name", "How this game account is named for the team: WoW1, WoW2, ... (the lowest free one, like the licenses in your Battle.net account). Type a name of your own (up to 16 characters) and press Enter; empty it and press Enter for the automatic name again. Shared with the team.")
        row.Refresh = function()
            local name, custom = mod.OwnAccountName()
            if not box:HasFocus() then box:SetText(custom and name or "") end
            hint:SetText(custom and "(renamed)" or ("automatic: " .. name))
            box.UpdatePlaceholder()
        end
        -- redrawn with the page's other settings
        local page = s
        while page and type(rawget(page, "widgets")) ~= "table" do page = page:GetParent() end
        if page then table.insert(page.widgets, row) end
        SL:Add(row, UI.ROW + 2)
    end
    SL:Check("Share live statistics with the team", function() return M.db.liveShare ~= false end,
        function(v) M.db.liveShare = v end,
        "Sends this character's session events (loot, coins, experience, reputation, quests turned in) to the team, so MMT Live Statistics and Session Details can show the whole team. Out of combat, every 15 seconds at most, lowest priority. Every client keeps the team's events for 30 days.")
    SL:Header("Look")
    SL:Cycle("Money", {
        { value = "SHORT", text = "5g 32s 1c" },
        { value = "GOLD", text = "5g" },
        { value = "COINS", text = "Coin icons" },
    }, function() return M.db.money end, function(v) M.db.money = v; mod.Redraw() end)
    local SR = UI.Column(s, COL2_X, 0, COL_W)
    SR:Header("MMT Live Statistics")
    SR:Check("Show live statistics", function() return M.db.liveTracker end,
        function(v) M.db.liveTracker = v mod.UpdateLiveTracker() end,
        "A small window of its own (outside the MMT settings) with the running session: of the whole team when only team members are in the group, else of the character you play. Simple view: session, kills, XP or reputation, gold. Extended view: also time in combat, elites, quests, XP / reputation from quests, items, greys, rares and epics with their worth. \"Session Details\" lists every item, coin, experience and reputation, also of earlier sessions and days (30 days). Sessions are recorded with the window hidden too.")
    SR:Check("Lock its position", function() return M.db.liveLocked end, function(v) M.db.liveLocked = v end,
        "Unlocked, drag the window to move it.")
    SR:Cycle("Font", function()
        local l = {}
        for _, font in ipairs(MMT.fonts) do l[#l + 1] = { value = font.name, text = font.name } end
        return l
    end, function() return M.db.liveFont end, function(v) M.db.liveFont = v mod.UpdateLiveTracker() end)
    SR:Slider("Font size", 8, 16, 1, function() return M.db.liveSize or 10 end,
        function(v) M.db.liveSize = v mod.UpdateLiveTracker() end)
    -- with HUF's or EllesmereUI's damage meter: its look, and a place on its window (LiveTracker.lua).
    -- Two per row, so the page keeps its height (the Export section below has no room to spare).
    local meterTip = "Needs HUF's damage meter, or EllesmereUI's Damage Meters (EllesmereUIDamageMeters)."
    local HALF = math.floor((COL_W - 8) / 2)
    local function Pair(left, right, h)
        SR:Add(left, h)
        right:ClearAllPoints()
        right:SetPoint("LEFT", left, "LEFT", HALF + 8, 0)
    end
    local lookCheck = UI.Check(s, HALF, "Meter look", function() return M.db.liveLook == "METER" end,
        function(v) M.db.liveLook = v and "METER" or "MMT" mod.UpdateLiveTracker() end,
        "The live tracker takes the look of your damage meter (HUF's, or EllesmereUI's): its title bar (height, colour, accent line), its background and edge, and its font and font size (the two settings above are not used then). Changes in the meter's look show after reopening this page or /reload. " .. meterTip)
    local fillCheck = UI.Check(s, HALF, "Fill the space", function() return M.db.liveFill ~= false end,
        function(v) M.db.liveFill = v and true or false mod.UpdateLiveTracker() end,
        "Docked above (or below) a meter window with another one beside it, the live tracker grows to line up with that one's top (or bottom), so it fills the gap. Beside a window it takes that window's height, stopping above any window below it.")
    Pair(lookCheck, fillCheck, UI.ROW)
    local dockCycle = UI.Dropdown(s, HALF, "Dock", {
        { value = "OFF", text = "No" },
        { value = "ABOVE", text = "Above" },
        { value = "BELOW", text = "Below" },
        { value = "LEFT", text = "Left" },
        { value = "RIGHT", text = "Right" },
    }, function() return M.db.liveDock or "OFF" end, function(v) M.db.liveDock = v mod.UpdateLiveTracker() end)
    UI.Tooltip(dockCycle, "Dock to the damage meter", "On a window of your damage meter: above or below it as wide as it, or beside it. It moves, resizes and fades with the meter (move the meter to move both). Easier: drag the live tracker next to a meter window and let go - it docks there; drag it away and it is free again. " .. meterTip)
    local winCycle = UI.Dropdown(s, HALF, "Window", function()
        local l = {}
        for i = 1, 4 do l[#l + 1] = { value = i, text = tostring(i) } end
        return l
    end, function() return M.db.liveDockWin or 1 end, function(v) M.db.liveDockWin = v mod.UpdateLiveTracker() end)
    UI.Tooltip(winCycle, "Meter window", "Which of the meter's windows it docks to (1 = the first). Dragging it onto a window picks that one.")
    Pair(dockCycle, winCycle, UI.ROW + 2)
    local meterRefresh = function()
        local on = mod.MeterLoaded and mod.MeterLoaded()
        lookCheck:SetAlpha(on and 1 or 0.4)
    end
    s:HookScript("OnShow", meterRefresh)
    meterRefresh()
    SR:Header("Data")
    local accountsTip = "Every WoW account keeps its own data. Other accounts are named after the team member that sent them (\"Account of Hunter 2\")."
    local clearB = SR:Add(H.ConfirmButton(s, COL_W, "Clear this account's statistics", function()
        local st = mod.Store()
        wipe(st.chars)
        mod.RecordGold()
        mod.Redraw()
        MMT.Print("Statistics of this account cleared.")
    end), UI.ROW + 4)
    UI.Tooltip(clearB, "Clear this account's statistics", accountsTip)
    local scanButton = UI.Button(s, COL_W, "Scan completed quests", function()
        local added, updated, inLog, unnamed = mod.ScanQuests()
        MMT.Print("Statistics: %d completed %s found that MMT didn't know yet%s%s.%s", added,
            added == 1 and "quest" or "quests",
            updated > 0 and (", %d marked as completed"):format(updated) or "",
            inLog > 0 and (", %d from the quest log added as accepted"):format(inLog) or "",
            unnamed > 0 and (" %d names are still loading from the game."):format(unnamed) or "")
    end)
    SR:Add(scanButton, UI.ROW + 4)
    UI.Tooltip(scanButton, "Scan completed quests", "Asks the game which quests this character has completed (like Questie does on its first login) and adds the ones MMT doesn't know yet, without date, experience and money. Quests MMT already tracked keep their details. Names and levels come from Questie's database when it is installed, else from the game.")
    local forgetB = SR:Add(H.ConfirmButton(s, COL_W, "Forget other accounts", function()
        local st = mod.Store()
        wipe(st.accounts)
        wipe(st.memberAccount)
        mod.Redraw()
        MMT.Print("Statistics of other accounts forgotten. They come back when the team sends them again.")
    end), UI.ROW + 4)
    UI.Tooltip(forgetB, "Forget other accounts", accountsTip .. " Forgotten accounts come back when the team sends them again.")

    -- Export (CSV) ---------------------------------------------------------------
    local EX = UI.Column(s, 0, math.min(SL.y, SR.y) - 4, PAGE_W)
    EX:Header("Export (CSV)")
    local ey = EX.y
    local EL = UI.Column(s, 0, ey, COL_W)
    EL:Cycle("Data", mod.EXPORT_KINDS, function() return M.db.exportKind end, function(v) M.db.exportKind = v end)
    local escope = UI.Dropdown(s, COL_W, "Accounts", mod.ScopeChoices,
        function() return M.db.exportScope end, function(v) M.db.exportScope = v end)
    EL:Add(escope, UI.ROW + 2)
    local ER = UI.Column(s, COL2_X, ey, COL_W)
    ER:Cycle("Separator", {
        { value = ",", text = "Comma (1234.56)" },
        { value = ";", text = "Semicolon (1234,56)" },
    }, function() return M.db.exportSep end, function(v) M.db.exportSep = v end)
    local area = UI.TextArea(s, PAGE_W, 100)
    local estatus = UI.Label(s, "")
    estatus:SetTextColor(0.6, 0.6, 0.6)
    local exportButton = UI.Button(s, COL_W, "Export", function()
        local text, rows = mod.ExportCSV(M.db.exportKind, M.db.exportScope, M.db.exportSep)
        area.edit:SetText(text)
        area.edit:SetFocus()
        area.edit:HighlightText()
        if rows == 0 then
            estatus:SetText(M.db.exportKind == "GOLD_CHAR"
                and "No rows: gold per character is only kept for this account (others send daily totals)."
                or (M.db.exportKind or ""):find("^LIVE_") and "No rows: no sessions recorded yet."
                or "No rows: nothing recorded for these accounts yet.")
        else
            estatus:SetText(("%d %s. Copy with Ctrl+A, Ctrl+C and paste into a spreadsheet or a .csv file."):format(
                rows, rows == 1 and "row" or "rows"))
        end
    end)
    ER:Add(exportButton, UI.ROW + 2)
    UI.Tooltip(exportButton, "Export", "Addons can't write files: the CSV text goes into the box below to copy. Names follow the privacy setting (Team page). Other accounts only send their gold (per character, and per day as account totals); kills, quests, levels and zones are this account's only. Live Statistics / Session Details: the whole team's sessions and events of the last 30 days (\"Accounts\" doesn't apply), as Session Details shows them.")
    local backupButton = UI.Button(s, COL_W, "Backup (for import)", function()
        local text = mod.BackupText()
        area.edit:SetText(text)
        area.edit:SetFocus()
        area.edit:HighlightText()
        estatus:SetText(("Backup of this account (%d characters). Copy it with Ctrl+A, Ctrl+C and keep it in a text file."):format(
            (function() local n = 0 for _ in pairs(mod.Store().chars) do n = n + 1 end return n end)()))
    end)
    EL:Add(backupButton, UI.ROW + 2)
    UI.Tooltip(backupButton, "Backup (for import)", "All statistics of this account (real names, gold per day, kills, deaths, quests) as one text, for another computer or a reinstalled client: paste it into this box there and click \"Import backup\".")
    local importButton = UI.Button(s, COL_W, "Import backup", function()
        local chars, days, quests = mod.ImportBackup(area.edit:GetText())
        if not chars then
            estatus:SetText("|cffff6666" .. days .. "|r")
            return
        end
        estatus:SetText(("Imported: %d new characters, %d days of gold, %d quests. Data recorded here was kept."):format(chars, days, quests))
        MMT.Print("Statistics backup imported: %d new characters, %d days of gold, %d quests.", chars, days, quests)
    end)
    ER:Add(importButton, UI.ROW + 2)
    UI.Tooltip(importButton, "Import backup", "Paste a backup (made with \"Backup (for import)\") into the box below first. It is merged into this account: what was recorded here stays, missing days and quests are added, kill counts take the higher number.")
    local ay = math.min(EL.y, ER.y)
    mod.exportAreaY = ay   -- debug / harness
    area:SetPoint("TOPLEFT", s, "TOPLEFT", 0, ay)
    estatus:SetPoint("TOPLEFT", area, "BOTTOMLEFT", 0, -4)
    s:HookScript("OnShow", function() escope.Refresh() end)

    -- drawing --------------------------------------------------------------------
    function mod.Redraw()
        if not page:IsVisible() then return end
        if current == "gold" then
            if goldSub == "overview" then
                local goldRows = AccountRows("g", mod.Money)
                if M.db.guildBank then
                    local banks = GuildBankRows(mod.Money)
                    for _, r in ipairs(banks) do goldRows[#goldRows + 1] = r end
                    if #banks == 0 then
                        goldRows[#goldRows + 1] = { "Guild bank", "not seen yet", "", "", grey = true,
                            tip = function(t)
                                t:SetText("Guild bank")
                                t:AddLine("Open a guild bank once: the game only tells its gold while it is open.", 1, 1, 1, true)
                            end }
                    end
                end
                goldTable:Show_(goldRows)
                guildCheck.Refresh()
                scope.Refresh()
                local f = mod.FlowSummary(M.db.chartScope)
                local series = mod.GoldSeries(M.db.chartScope)
                -- the x axis starts at the first day with data (gold, earned or spent), at
                -- least two days wide, instead of always 60 days
                local first = #series
                for i, p in ipairs(series) do
                    local d = f.days[i]
                    if p[2] or (d and ((d.e or 0) > 0 or (d.s or 0) > 0)) then first = i break end
                end
                first = math.max(1, math.min(first, #series - 1))
                local shownSeries, shownDays = {}, {}
                for i = first, #series do
                    shownSeries[#shownSeries + 1] = series[i]
                    shownDays[#shownDays + 1] = f.days[i]
                end
                chart:SetData(shownSeries, mod.Money)
                if chart.SetFlows then chart:SetFlows(shownDays, mod.Money) end
                local span = first > 1 and ("since " .. tostring(series[first][1])) or "last 60 days"
                flowLine:SetText(("|cff66dd66Earned %s|r   |cffee6666Spent %s|r   Net %s   |cff888888(%s)|r"):format(
                    mod.Money(f.total.e), mod.Money(f.total.s), (f.total.e >= f.total.s and "" or "-") .. mod.Money(math.abs(f.total.e - f.total.s)), span))
            else
                DrawFlowView(goldSub)
            end
        elseif current == "kills" then
            DrawKills()
        elseif current == "quests" then
            DrawQuests()
        elseif current == "leveling" then
            DrawLeveling()
        elseif current == "zones" then
            DrawZones()
        elseif current == "professions" then
            DrawProfessions()
        end
    end
    page:SetScript("OnShow", function() mod.Redraw() end)
    page.OnRefresh = function() mod.Redraw() end

    -- "Request update" left of the "Sync to team" button (bottom right)
    local request = UI.Button(page, 150, "Request update", function() mod.RequestUpdate() end)
    request:SetHeight(26)
    request:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -186, 2)
    request:SetFrameLevel(page:GetFrameLevel() + 10)
    UI.Tooltip(request, "Request update", "Asks every team member for their gold statistics now (each answers out of combat, within about 20 seconds) and sends this account's too. Needs \"Share with the team\".")
    Show("gold")
    ShowSub(goldSub)
end

-- /mmtstats and a key (key binding menu > MMT (Manage My Team) > Statistics) open the page
SLASH_MMTSTATS1 = "/mmtstats"
SlashCmdList.MMTSTATS = function() MMT.ToggleConfig("mod:Statistics") end
BINDING_HEADER_MMT_STATISTICS = "Statistics"
BINDING_NAME_MMT_STATISTICS = "Open / close Statistics"
function MMT_ToggleStatistics() if M.enabled then MMT.ToggleConfig("mod:Statistics") end end
