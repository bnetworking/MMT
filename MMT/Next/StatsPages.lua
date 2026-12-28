-- MMT next: the section "Statistics & Data" - Gold, Kills, Quests, Leveling, Zones and
-- Professions. The figures come from Stats.lua (the ledger); Live Feed, Export and Settings are
-- tabs of their own files.
--
-- What is picked in the drop-downs is kept in MMTDB.next.stats (account-wide). The character
-- picked counts for all tabs.

local _, ns = ...
local UI, Next, Stats, Data, Ledger = ns.UI, ns.Next, ns.Stats, ns.Data, ns.Ledger
local Kit = Next.Kit
local A = UI.ACCENT
local W, ROW_H = Next.PAGE_W, 20
local WHITE, GREY, MUTED = { 1, 1, 1 }, { 0.5, 0.5, 0.5 }, Kit.MUTED
local Money = Data.Money

local PICK = { scope = "CHAR", accounts = "ALL", gold = "OVERVIEW", guildBank = false, kind = "ALL", zone = "ALL", zones = "ZONES", junk = true, prof = "ALL", lootOf = "OWN",
    tipLoot = false, tipItems = 5 }   -- (the tooltip of an NPC, below: tab Settings)
local function S()
    MMTDB.next = MMTDB.next or {}
    MMTDB.next.stats = MMTDB.next.stats or {}
    local s = MMTDB.next.stats
    for k, v in pairs(PICK) do if s[k] == nil then s[k] = v end end
    return s
end
Next.StatsPick = S

---------------------------------------------------------------------------
-- Building blocks
---------------------------------------------------------------------------
local function Num(n)
    n = math.floor((n or 0) + 0.5)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end
local function Avg(n)   -- averages: one decimal below 10
    if n < 10 and math.floor(n) ~= n then return ("%.1f"):format(n) end
    return Num(n)
end
local function Duration(sec)   -- "2d 3h", "3h 12m", "12m"
    local m = math.floor((sec or 0) / 60)
    if m < 60 then return ("%dm"):format(m) end
    if m < 1440 then return ("%dh %02dm"):format(math.floor(m / 60), m % 60) end
    return ("%dd %dh"):format(math.floor(m / 1440), math.floor(m / 60) % 24)
end
local function Signed(copper) return (copper < 0 and "-" or "") .. Money(math.abs(copper)) end
local function When(t) return date("%Y-%m-%d %H:%M", t) end
local function Ago(at) return SecondsToTime(math.max(60, time() - at), true) end

-- small buttons that switch what a tab shows: list = { { key, text }, ... }; title, tip: their tooltip
function Next.Views(parent, list, get, set, title, tip)
    local f = CreateFrame("Frame", nil, parent)
    f:SetPoint("TOPLEFT")
    f:SetHeight(UI.ROW - 2)
    local x, all = 0, {}
    for i, v in ipairs(list) do
        local b = UI.Button(f, 60, v[2], function() if get() ~= v[1] then set(v[1]) f.Refresh() end end)
        b:SetWidth(math.max(60, (b.label:GetStringWidth() or 0) + 22))
        b:SetPoint("LEFT", x, 0)
        x = x + b:GetWidth() + 4
        if title then UI.Tooltip(b, title, tip) end
        all[i] = b
    end
    f:SetWidth(x)
    f.Refresh = function()
        for i, v in ipairs(list) do
            if get() == v[1] then all[i].label:SetTextColor(A[1], A[2], A[3]) else all[i].label:SetTextColor(0.6, 0.6, 0.6) end
        end
    end
    f.Refresh()
    if type(rawget(parent, "widgets")) == "table" then table.insert(parent.widgets, f) end
    return f
end
local Views = Next.Views

-- a figure with a word below it
local function Box(parent, x, y, w, label, color, tip, icon)
    local b = CreateFrame("Frame", nil, parent)
    b:SetSize(w, 52)
    b:SetPoint("TOPLEFT", x, y)
    UI.Fill(b, 1, 1, 1, 0.03)
    UI.Border(b, 1, 1, 1, 0.08)
    b.number = UI.Label(b, "-", "GameFontHighlightLarge")
    pcall(b.number.SetFont, b.number, STANDARD_TEXT_FONT, 20, "")
    b.number:SetPoint("TOP", icon and 12 or 0, -8)
    b.number:SetTextColor(color[1], color[2], color[3])
    b.label = UI.Label(b, label)
    b.label:SetPoint("BOTTOM", 0, 7)
    b.label:SetWidth(w - 8)
    b.label:SetWordWrap(false)
    b.label:SetTextColor(0.6, 0.6, 0.6)
    if icon then
        local t = b:CreateTexture(nil, "ARTWORK")
        t:SetTexture(icon)
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        t:SetSize(20, 20)
        t:SetPoint("RIGHT", b.number, "LEFT", -6, 0)
    end
    if tip then b:EnableMouse(true) UI.Tooltip(b, label, tip) end
    return b
end
local function Boxes(parent, y, list)
    local out, w = {}, math.floor((W - (#list - 1) * 8) / #list)
    for i, b in ipairs(list) do out[b[1]] = Box(parent, (i - 1) * (w + 8), y, w, b[2], b[3], b[4], b[5]) end
    return out
end
local function Head(parent, text, x, y)
    local l = UI.Label(parent, text, "GameFontNormal")
    l:SetPoint("TOPLEFT", x, y)
    l:SetTextColor(A[1], A[2], A[3])
    return l
end
local function Note(parent, text, y)
    local l = UI.Label(parent, text or "")
    l:SetPoint("TOPLEFT", 0, y)
    l:SetWidth(W)
    l:SetJustifyH("LEFT")
    l:SetWordWrap(false)
    l:SetTextColor(MUTED[1], MUTED[2], MUTED[3])
    return l
end
local function ScopeBox(parent, choices)
    local d = UI.Dropdown(parent, 260, "Character", choices or Stats.ScopeChoices, function()
        local v = S().scope
        if v:sub(1, 5) == "char:" and not Data.Roster().chars[v:sub(6)] then v = "CHAR" S().scope = v end   -- (deleted since)
        return v
    end, function(v) S().scope = v end)
    return d
end
-- a tab redraws itself a moment after something was recorded, while it is seen
local bodies = {}
local function Tab(def, draw)
    local build = def.build
    def.figures = true
    def.build = function(body)
        body.mmtNoSearch = true
        build(body)
        body.OnRefresh = function() if body:IsVisible() then draw(body) end end
        bodies[#bodies + 1] = body
    end
    Next.AddTab("stats", def)
end
local soon = ns.Coalesce(function() for _, b in ipairs(bodies) do b.Redraw() end end, 3)
local function Soon() for _, b in ipairs(bodies) do if b:IsVisible() then soon() return end end end
Ledger.Listen(Soon)
for _, e in ipairs({ "DASHBOARD_CHANGED", "LEDGER_IMPORTED", "LEDGER_TOTALS", "LEDGER_RUNS", "LEDGER_QUESTS" }) do ns.Listen(e, Soon) end

---------------------------------------------------------------------------
-- Gold
---------------------------------------------------------------------------
Tab({ key = "gold", title = "Gold", desc = "Gold of all accounts of the team, and where it came from and went to (up to 60 days).", build = function(b)
    b.views = Views(b, { { "OVERVIEW", "Overview" }, { "SOURCES", "By source" } }, function() return S().gold end, function(v) S().gold = v ns.Refresh() end)
    b.pick = UI.Dropdown(b, 260, "Show", Stats.AccountChoices, function()
        local v = S().accounts
        if v ~= "ALL" and not Data.AccountNameOf(v) then v = "ALL" S().accounts = v end
        return v
    end, function(v) S().accounts = v end)
    b.pick:SetPoint("TOPRIGHT")
    -- overview
    local o = CreateFrame("Frame", nil, b)
    o:SetPoint("TOPLEFT", 0, -32)
    o:SetSize(W, 550)
    b.over = o
    local bank = UI.Check(b, 170, "Include guild banks", function() return S().guildBank end, function(v) S().guildBank = v end,
        "Lists the gold in your guild banks and adds it to the chart. The game only tells it while a guild bank is open: it is read then and shared with the team.")
    bank:SetPoint("RIGHT", b.pick, "LEFT", -16, 0)
    b.bank = bank
    o.table = Next.Table(o, W, { { "Account", 0 }, { "Team characters", 300 }, { "Other characters", 460 }, { "Together", 620 }, noAction = true }, 8, true, true)
    o.table:SetPoint("TOPLEFT")
    o.head = Head(o, "", 0, -214)
    o.chart = Next.LineChart(o, W, 312)
    o.chart:SetPoint("TOPLEFT", 0, -236)
    -- by source
    local s = CreateFrame("Frame", nil, b)
    s:SetPoint("TOPLEFT", 0, -32)
    s:SetSize(W, 550)
    b.src = s
    local cols = { { "Source", 0 }, { "Today", 230 }, { "Last 7 days", 370 }, { "Last 60 days", 510 }, { "Since tracking", 650 }, noAction = true }
    Head(s, "Earned", 0, 0)
    s.e = Next.Table(s, W, cols, 9, true, true)
    s.e:SetPoint("TOPLEFT", 0, -20)
    Head(s, "Spent", 0, -254)
    s.s = Next.Table(s, W, cols, 9, true, true)
    s.s:SetPoint("TOPLEFT", 0, -274)
    s.game = UI.Label(s, "")
    s.game:SetPoint("TOPLEFT", 0, -508)
    s.game:SetWidth(W)
    s.game:SetJustifyH("LEFT")
    s.game:SetSpacing(3)
    s.game:SetTextColor(MUTED[1], MUTED[2], MUTED[3])
end }, function(b)
    local over = S().gold ~= "SOURCES"
    b.over:SetShown(over)
    b.src:SetShown(not over)
    b.bank:SetShown(over)
    local scope = S().accounts
    if over then
        local rows = {}
        for _, a in ipairs(Stats.GoldAccounts(scope)) do
            local kids = {}
            for _, c in ipairs(a.chars) do
                kids[#kids + 1] = { Stats.CharName(c.key), c.team and Money(c.g) or "", not c.team and Money(c.g) or "", Money(c.g), sort = { Stats.CharName(c.key), c.team and c.g, not c.team and c.g, c.g },
                    tt = function(t)
                        t:SetText(Stats.CharName(c.key), 1, 1, 1)
                        t:AddLine(c.team and "In the active profile." or "Not in the active profile.", 0.8, 0.8, 0.8)
                        if c.seen then t:AddLine(("Seen %s ago."):format(Ago(c.seen)), 0.6, 0.6, 0.6) end
                    end }
            end
            rows[#rows + 1] = { a.name .. (a.own and " |cff888888(this one)|r" or ""), Money(a.team), Money(a.others), Money(a.team + a.others), id = a.id, children = #kids > 0 and kids or nil,
                first = WHITE, sort = { a.name, a.team, a.others, a.team + a.others }, tip = a.at and ("Received " .. Ago(a.at) .. " ago") or nil }
        end
        if S().guildBank then
            local banks = Stats.GuildBanks(scope)
            for _, g in ipairs(banks) do
                rows[#rows + 1] = { "Guild bank: " .. g.name, "", "", Money(g.m), first = WHITE, sort = { g.name, nil, nil, g.m }, tt = function(t)
                    t:SetText("Guild bank: " .. g.name, 1, 1, 1)
                    if g.at then t:AddLine(("Seen %s ago%s."):format(Ago(g.at), g.by and (" by " .. ns.ShownName(g.by)) or ""), 0.8, 0.8, 0.8) end
                end }
            end
            if #banks == 0 then rows[#rows + 1] = { "Guild bank: open one once to read its gold", color = GREY, first = GREY } end
        end
        b.over.table:Fill(rows, "No gold recorded yet.")
        local points, flows = Stats.GoldSeries(scope, S().guildBank)
        local e, s = 0, 0
        for _, f in ipairs(flows) do e, s = e + f.e, s + f.s end
        b.over.head:SetText(("Gold per day   |cff66dd66Earned %s|r   |cffee6666Spent %s|r   |cffbbbbbbResult %s|r"):format(Money(e), Money(s), Signed(e - s)))
        b.over.chart:SetData(points, Money)
        b.over.chart:SetFlows(flows, Money)
        return
    end
    Ledger.AskMoneySources()
    local by, since = Stats.GoldSources(scope)
    local own = scope == Data.AccountId()
    for _, side in ipairs({ "e", "s" }) do
        local rows, sum = {}, { 0, 0, 0, 0 }
        for _, st in ipairs(Stats.SOURCES) do
            local v = by[st] and by[st][side]
            if v and (v[1] > 0 or v[2] > 0 or v[3] > 0 or v[4] > 0) then
                for i = 1, 4 do sum[i] = sum[i] + v[i] end
                rows[#rows + 1] = { Stats.SOURCE_NAMES[st], Money(v[1]), Money(v[2]), Money(v[3]), own and Money(v[4]) or "-", sort = { Stats.SOURCE_NAMES[st], v[1], v[2], v[3], v[4] },
                    tt = st == "team" and function(t) t:SetText("Own characters", 1, 1, 1) t:AddLine("Gold traded or mailed between characters of your team: not really earned or spent.", 0.8, 0.8, 0.8, true) end or nil }
            end
        end
        if #rows > 0 then
            table.insert(rows, 1, { "Total", Money(sum[1]), Money(sum[2]), Money(sum[3]), own and Money(sum[4]) or "-", color = WHITE, first = WHITE, pin = 1 })
        end
        b.src[side]:Fill(rows, side == "e" and "Nothing earned in this time." or "Nothing spent in this time.")
    end
    local game = {}
    for _, g in ipairs(Stats.GameGold()) do if g[3] then game[#game + 1] = ("%s |cffffffff%s|r"):format(g[1], Money(g[3])) end end
    b.src.game:SetText((own and since and ("Tracked since %s."):format(date("%Y-%m-%d", since)) or "\"Since tracking\" is only known of this account: pick it above.")
        .. (#game > 0 and ("\nThe game's own count of this character:  " .. table.concat(game, "   ")) or ""))
end)

---------------------------------------------------------------------------
-- Kills
---------------------------------------------------------------------------
local LEFT_W, RIGHT_X = 428, 438
Tab({ key = "kills", title = "Kills", desc = "Everything killed since tracking began, by this account's characters. The loot tables can count the whole team.", build = function(b)
    b.scope = ScopeBox(b)
    b.scope:SetPoint("TOPLEFT")
    b.boxes = Boxes(b, -32, {
        { "all", "NPCs", WHITE, "Every NPC killed by the character or its group." },
        { "rare", "Rares", { 0.75, 0.75, 1 }, "Rare and rare elite NPCs." },
        { "dboss", "Dungeon bosses", { 1, 0.6, 0.2 }, "Bosses of dungeons. Raid bosses count as big baddies." },
        { "big", "Big baddies", { 1, 0.3, 0.3 }, "Raid bosses, world bosses and skull level (??) bosses." },
        { "deaths", "Deaths", { 0.9, 0.9, 0.9 }, "Every death." },
        { "gravity", "By gravity", { 0.6, 0.8, 1 }, "Deaths right after a fall." },
        { "critter", "Cuddly kills", { 0.5, 1, 0.55 }, "Rabbits, squirrels, toads... They had it coming.", "Interface\\Icons\\Spell_Nature_Polymorph" },
    })
    local kind = UI.Dropdown(b, 200, "Type", Stats.KINDS, function() return S().kind end, function(v) S().kind = v end)
    kind:SetPoint("TOPLEFT", 0, -96)
    local zone = UI.Dropdown(b, 220, "Zone", function()
        local l = { { value = "ALL", text = "All zones" } }
        for _, z in ipairs(Stats.KillZones(S().scope)) do l[#l + 1] = { value = z.value, text = z.text } end
        table.sort(l, function(x, y) if x.value == "ALL" or y.value == "ALL" then return x.value == "ALL" and y.value ~= "ALL" end return x.text < y.text end)
        return l
    end, function() return S().zone end, function(v) S().zone = v end)
    zone:SetPoint("TOPLEFT", 208, -96)
    b.npcs = Next.Table(b, LEFT_W, { { "NPC", 0 }, { "Type", 150 }, { "Kills", 226 }, { "Killed you", 276 }, { "Looted", 350 }, noAction = true }, 20, true, true)
    b.npcs:SetPoint("TOPLEFT", 0, -136)
    -- the Dungeon Journal
    local t = Kit.GroupTile(b, { title = "Dungeon Journal", icon = "Interface\\Icons\\INV_Misc_Book_11", x = RIGHT_X, y = -96, w = W - RIGHT_X, h = 326 })
    local tw = W - RIGHT_X - 20
    b.inst = UI.Dropdown(t, tw, "Instance", function() return b.choices or {} end, function() return b.journal end, function(v) b.picked = v end)
    b.inst:SetPoint("TOPLEFT", 10, -44)
    b.visits = UI.Label(t, "")
    b.visits:SetPoint("TOPLEFT", 10, -76)
    b.visits:SetWidth(tw)
    b.visits:SetJustifyH("LEFT")
    b.visits:SetSpacing(4)
    b.visits:SetTextColor(MUTED[1], MUTED[2], MUTED[3])
    b.bosses = Next.Table(t, tw, { { "Boss", 0 }, { "Killed", 200 }, { "Killed you", 262 }, noAction = true }, 7, true, true)
    b.bosses:SetPoint("TOPLEFT", 10, -138)
    -- zones
    Head(b, "Zones with the most kills", RIGHT_X, -432)
    b.top = Next.Table(b, W - RIGHT_X, { { "Zone", 0 }, { "Kills", 276 }, noAction = true }, 4, true, true)   -- (4 rows: the loot table covers all of it)
    b.top:SetPoint("TOPLEFT", RIGHT_X, -450)
    -- the loot table of an NPC clicked, over the right half
    local OLD = "Includes loot from the old MMT statistics (%s). Its kills aren't known, so it doesn't count for the drop rate."
    local function Old(old)
        local text = old and OLD:format("up to 30 days before the import") or nil
        if S().lootOf == "ALL" then
            text = "|cff999999Other accounts: " .. Ledger.TeamDrops.State():lower() .. " (Settings > Data).|r" .. (text and "\n" .. text or "")
        end
        return text
    end
    local function Team() return S().lootOf == "TEAM" end
    local function LootScope() return S().lootOf == "ALL" and "TEAM" or S().scope end
    local host = CreateFrame("Frame", nil, b)   -- (what the drawer lies over)
    host:SetPoint("TOPLEFT")
    host:SetSize(W, Kit.HEIGHT)
    host:SetFrameLevel(b:GetFrameLevel())
    host.top, host.panelH = -96, Kit.HEIGHT - 8   -- (the page clips at Kit.HEIGHT: a border there would be cut off)
    b.loot = Next.LootTable(host, false, { width = W - RIGHT_X, rows = 14, source = {
        choice = { list = { { value = "OWN", text = "The characters picked" }, { value = "ALL", text = "Whole team, everything recorded" }, { value = "TEAM", text = "Whole team, last 30 instances" } },
            get = function() return S().lootOf end, set = function(v) S().lootOf = v end },
        NpcLoot = function(name)
            if Team() then return Ledger.NpcLoot(name) end
            local kills, old, list = Stats.NpcLoot(LootScope(), name)
            return kills, 0, list, ("Kills: |cffffffff%s|r   |cff888888(%s)|r"):format(Num((Stats.NpcZones(LootScope(), name))),
                kills > 0 and Num(kills) .. " with their loot recorded" or "none since loot is recorded"), Old(old)
        end,
        NpcZones = function(name)
            if Team() then return Ledger.NpcZones(name) end
            return select(2, Stats.NpcZones(LootScope(), name))
        end,
        ItemDrops = function(id)
            if Team() then return Ledger.ItemDrops(id) end
            local kills, list, old = Stats.ItemDrops(LootScope(), id)
            return kills, list, Old(old)
        end } })
end }, function(b)
    local scope = b.scope and S().scope
    for key, n in pairs(Stats.KillTotals(scope)) do b.boxes[key].number:SetText(Num(n)) end
    local zones = Stats.KillZones(scope)
    local known = S().zone == "ALL"
    for _, z in ipairs(zones) do if z.value == S().zone then known = true end end
    if not known then S().zone = "ALL" end   -- (another character)
    local rows = {}
    local looted = Stats.Looted(scope)
    for i, e in ipairs(Stats.Npcs(scope, S().kind, S().zone)) do
        local kind, gold, unknown = Stats.KindText(e[1], e.zone), looted[e[1]] or 0, e[1] == Stats.UNKNOWN
        if unknown then kind = "" end
        rows[i] = { e[1], kind, Num(e[2]), e[3] > 0 and Num(e[3]) or "", gold > 0 and (Money(gold):gsub(" %d+c$", "")) or "", first = unknown and GREY or WHITE, sort = { e[1], kind, e[2], e[3], gold },
            pin = unknown and -1 or nil,
            onClick = not unknown and function() b.loot.Show({ e[1] }, e[1]) end or nil,
            clickTip = "Click for its loot table\nLooted: coins and the vendor value of its items, by the characters picked"
                .. (kind == "?" and "\nIts type isn't known yet: target it once and MMT learns it" or ""),
            tt = unknown and function(t) t:SetText("Unknown NPCs", 1, 1, 1) t:AddLine("In instances the game hides the names of dying NPCs. The name is known once a corpse is looted.", 0.8, 0.8, 0.8, true) end or nil }
    end
    b.npcs:Fill(rows, "No kills recorded yet.")
    b.loot.Refresh()
    rows = {}
    for i, z in ipairs(zones) do rows[i] = { z.text .. (z.value:sub(1, 2) == "i:" and " |cff888888(instance)|r" or ""), Num(z.n), first = WHITE, sort = { z.text, z.n } } end
    b.top:Fill(rows, "No kills recorded yet.")
    b.choices = Stats.JournalChoices(scope)
    b.journal = nil
    for _, c in ipairs(b.choices) do if c.value == b.picked then b.journal = b.picked end end
    b.journal = b.journal or Stats.JournalDefault(scope, b.choices)
    b.inst.Refresh()
    local maps = 0
    for _ in pairs(Stats.VisitedMaps(scope)) do maps = maps + 1 end
    if not b.journal then
        b.visits:SetText("No instance visited yet.")
        b.bosses:Fill({}, "")
        return
    end
    local j = Stats.Journal(scope, b.journal)
    b.visits:SetText(("%s\nNPCs killed |cffffffff%s|r   Bosses killed |cffffffff%s|r\nDifferent instances visited |cffffffff%d|r"):format(
        j.visits > 0 and ("Visited |cffffffff%s|r, last on %s"):format(j.visits == 1 and "once" or Num(j.visits) .. " times", When(j.last)) or "No visit recorded",
        Num(j.npcs), Num(j.bossKills), maps))
    rows = {}
    for i, e in ipairs(j.bosses) do rows[i] = { e[1], Num(e[2]), e[3] > 0 and Num(e[3]) or "", first = WHITE, sort = e } end
    b.bosses:Fill(rows, "No boss known here yet.")
end)

---------------------------------------------------------------------------
-- Quests
---------------------------------------------------------------------------
Tab({ key = "quests", title = "Quests", desc = "Quests taken and completed. This account's characters only, not shared with the team.", build = function(b)
    b.scope = ScopeBox(b)
    b.scope:SetPoint("TOPLEFT")
    b.boxes = Boxes(b, -32, {
        { "taken", "Taken", { 1, 0.82, 0 }, "Quests taken since tracking began: the ones in the quest log, the completed and the abandoned ones." },
        { "done", "Completed", { 0.4, 1, 0.4 }, "Quests turned in since tracking began, listed below." },
        { "dropped", "Abandoned", { 1, 0.4, 0.4 }, "Quests abandoned and not taken again since." },
        { "before", "Completed before", { 0.6, 0.6, 0.6 }, "Quests the game lists as completed, from before MMT saw them: no date, experience or money is known." },
    })
    b.list = Next.Table(b, W, { { "Completed", 0 }, { "Character", 122 }, { "Quest", 236 }, { "Quest level", 496 }, { "At level", 578 }, { "XP", 642 }, { "Money", 700 }, noAction = true }, 22, true, true)
    b.list:SetPoint("TOPLEFT", 0, -98)
end }, function(b)
    local t, list = Stats.Quests(S().scope)
    for key, n in pairs(t) do b.boxes[key].number:SetText(Num(n)) end
    local rows = {}
    for i, q in ipairs(list) do
        local name, who = q.n or ("Quest " .. q.id), Stats.CharName(q.c)
        rows[i] = { When(q.tc), who, name, q.l and q.l > 0 and tostring(q.l) or "", q.cl and tostring(q.cl) or "", q.xp and Num(q.xp) or "", q.cp and Money(q.cp) or "",
            sort = { q.tc, who, name, q.l, q.cl, q.xp or 0, q.cp or 0 }, tt = function(tt)
                tt:SetText(name)
                tt:AddLine(who .. (q.cl and (", level " .. q.cl) or ""), 1, 1, 1)
                local zone = q.z and Ledger.ZoneName(q.z)
                if zone then tt:AddLine("Turned in: " .. zone, 0.8, 0.8, 0.8) end
                if q.ta and q.tc > q.ta then tt:AddLine("Taken " .. When(q.ta) .. " (" .. Duration(q.tc - q.ta) .. " before)", 0.8, 0.8, 0.8) end
                for _, e in ipairs(Stats.QuestRewards(q)) do tt:AddLine(Next.FeedText.Item(e)) end
                tt:AddLine("Quest ID " .. q.id, 0.5, 0.5, 0.5)
            end }
    end
    b.list:Fill(rows, "No completed quests recorded yet.")
end)

---------------------------------------------------------------------------
-- Leveling
---------------------------------------------------------------------------
Tab({ key = "leveling", title = "Leveling", desc = "What each level took. This account's characters only, not shared with the team.", build = function(b)
    b.scope = ScopeBox(b, function()
        local l = Stats.ScopeChoices()
        l[2].text = "Average of this account"
        return l
    end)
    b.scope:SetPoint("TOPLEFT")
    b.cols = { { "Level", 0 }, { "Time", 62 }, { "Finished", 152 }, { "Quests", 280 }, { "Kills", 342 }, { "Deaths", 404 }, { "Instances", 462 }, { "Skill-ups", 536 }, { "Most time in", 614 }, noAction = true }
    b.list = Next.Table(b, W, b.cols, 24, true, true)
    b.list:SetPoint("TOPLEFT", 0, -36)
    b.note = Note(b, "", -566)
end }, function(b)
    local average, rows = S().scope == "ACCOUNT", {}
    b.cols[3][1] = average and "Characters" or "Finished"
    local sum, zones = { t = 0, q = 0, k = 0, d = 0, i = 0, pf = 0 }, {}
    local function Count(r)
        for k in pairs(sum) do sum[k] = sum[k] + (r[k] or 0) end
        if r.z then zones[r.z] = (zones[r.z] or 0) + 1 end
    end
    if average then
        for _, r in ipairs(Stats.LevelAverages()) do
            Count(r)
            rows[#rows + 1] = { tostring(r.L), r.t and Duration(r.t) or "-", ("%d %s"):format(r.n, r.n == 1 and "character" or "characters"), Avg(r.q), Avg(r.k), Avg(r.d), Avg(r.i), Avg(r.pf), r.z or "",
                sort = { r.L, r.t, r.n, r.q, r.k, r.d, r.i, r.pf, r.z } }
        end
    else
        local key = S().scope == "CHAR" and ns.PlayerFull() or S().scope:sub(6)
        local gap   -- levels without a record: one row for all next to each other
        for _, r in ipairs(Stats.LevelRows(key)) do
            if r.missing then
                if gap then gap.low = r.L gap[1] = gap.low .. "-" .. gap.high
                else
                    gap = { tostring(r.L), "not recorded", high = r.L, low = r.L, color = GREY, first = GREY, sort = { r.L } }
                    rows[#rows + 1] = gap
                end
            else
                gap = nil
                Count(r)
                local open = r.partial or r.current or r.est
                rows[#rows + 1] = { tostring(r.L), Duration(r.t) .. (open and " *" or ""), r.current and "current level" or r.done and ((r.est and "~ " or "") .. When(r.done)) or "?",
                    Num(r.q), Num(r.k), Num(r.d), Num(r.i), Num(r.pf), r.z or "", color = r.current and WHITE or nil, sort = { r.L, r.t, r.done or time(), r.q, r.k, r.d, r.i, r.pf, r.z },
                    tt = (open or #r.pr > 0) and function(t)
                        t:SetText("Level " .. r.L, 1, 1, 1)
                        if r.partial then t:AddLine("Tracking began during this level: time and counts are only from then on.", 0.8, 0.8, 0.8, true) end
                        if r.est then t:AddLine("The level-up wasn't recorded: the time shown is when the next level began.", 0.8, 0.8, 0.8, true) end
                        for _, p in ipairs(r.pr) do t:AddDoubleLine(p[1], ("%d - %d"):format(p[2] or 0, p[3] or 0), 0.8, 0.8, 0.8, 1, 1, 1) end
                    end or nil }
            end
        end
    end
    if #rows > 0 then
        local most
        for z, n in pairs(zones) do if not most or n > zones[most] or (n == zones[most] and z < most) then most = z end end
        local F = average and Avg or Num
        table.insert(rows, 1, { "All", Duration(sum.t), "", F(sum.q), F(sum.k), F(sum.d), F(sum.i), F(sum.pf), most or "", color = A, first = A, pin = 1 })
    end
    b.list:Fill(rows, "No levels recorded yet.")
    b.note:SetText(average and "Average per level of the characters that finished it. Time counts while logged in."
        or "Time counts while logged in. * = the current level, or not recorded from its first to its last second.")
end)

---------------------------------------------------------------------------
-- Zones and instances
---------------------------------------------------------------------------
Tab({ key = "zones", title = "Zones", desc = "Time, kills and experience per zone, and every instance visit (180 days). This account's characters only.", build = function(b)
    b.views = Views(b, { { "ZONES", "Zones" }, { "INSTANCES", "Instance visits" } }, function() return S().zones end, function(v) S().zones = v ns.Refresh() end)
    b.scope = ScopeBox(b)
    b.scope:SetPoint("TOPRIGHT")
    b.junk = UI.Check(b, 200, "Money with vendor trash", function() return S().junk end, function(v) S().junk = v end,
        "Money also counts what the grey items looted are worth at a vendor.")
    b.junk:SetPoint("RIGHT", b.scope, "LEFT", -16, 0)
    b.zones = Next.Table(b, W, { { "Zone", 0 }, { "Time", 250 }, { "Kills", 360 }, { "Deaths", 450 }, { "Quests", 540 }, { "XP", 630 }, noAction = true }, 24, true, true)
    b.zones:SetPoint("TOPLEFT", 0, -36)
    b.visits = Next.Table(b, W, { { "Instance", 0 }, { "Character", 140 }, { "Entered", 236 }, { "Level", 356 }, { "Time", 408 }, { "Kills", 474 }, { "XP/kill", 520 }, { "XP", 578 }, { "XP %", 632 }, { "Money", 686 } }, 24, true, true)
    b.visits:SetPoint("TOPLEFT", 0, -36)
    b.note = Note(b, "", -566)
end }, function(b)
    local inst = S().zones == "INSTANCES"
    b.zones:SetShown(not inst)
    b.visits:SetShown(inst)
    b.junk:SetShown(inst)
    local rows = {}
    if not inst then
        local time_, kills
        for _, z in pairs(Stats.Zones(S().scope)) do
            if z.sec > 0 and (not time_ or z.sec > time_.sec) then time_ = z end
            if z.kill > 0 and (not kills or z.kill > kills.kill) then kills = z end
            if z.sec > 0 or z.kill > 0 or z.xp > 0 or z.quest > 0 then
                rows[#rows + 1] = { z.n .. (z.inst and " |cff888888(instance)|r" or ""), Duration(z.sec), Num(z.kill), Num(z.death), Num(z.quest), Num(z.xp), first = WHITE, sort = { z.n, z.sec, z.kill, z.death, z.quest, z.xp } }
            end
        end
        table.sort(rows, function(x, y) if x.sort[2] ~= y.sort[2] then return x.sort[2] > y.sort[2] end return x.sort[1] < y.sort[1] end)
        b.zones:Fill(rows, "No zones recorded yet.")
        b.note:SetText(time_ and ("Favourite zone: |cffffffff%s|r%s. A town counts for its zone; time counts while logged in."):format(time_.n, kills and ("   Most kills in: |cffffffff" .. kills.n .. "|r") or "") or "")
        return
    end
    local junk = S().junk
    for i, v in ipairs(Stats.Visits(S().scope)) do
        local who, money = Stats.CharName(v.c), v.gold + (junk and (v.junk or 0) or 0)
        local lv = v.lvS and (v.lvE and v.lvE ~= v.lvS and (v.lvS .. "-" .. v.lvE) or tostring(v.lvS)) or ""
        rows[i] = { v.name .. " |cff888888#" .. v.nr .. "|r", who, When(v.s), lv, v.e and Duration(v.sec) or Duration(v.sec) .. " *", Num(v.kills), v.perKill and Num(v.perKill) or "-", Num(v.xp),
            v.share and ("%d%%"):format(math.floor(v.share + 0.5)) or "-", (Signed(money):gsub(" %d+c$", "")), first = WHITE,
            sort = { v.name, who, v.s, v.lvS, v.sec, v.kills, v.perKill, v.xp, v.share, money },
            tt = function(t)
                local function Line(a, x) t:AddDoubleLine(a, x, 0.7, 0.7, 0.7, 1, 1, 1) end
                local function Per(x, text) return v.hour and ("%s  |cff999999(%s per hour)|r"):format(text(x), text(x / math.max(1, v.sec) * 3600)) or text(x) end
                t:SetText(("%s, visit %d of %s"):format(v.name, v.nr, who), 1, 1, 1)
                Line("Entered", When(v.s) .. (v.lvS and (", level " .. v.lvS) or ""))
                Line("Left", (v.e and When(v.e) or "still inside") .. (v.lvE and (", level " .. v.lvE) or ""))
                Line("XP", Per(v.xp or 0, Num))
                if v.share then Line("XP of a level", ("%.1f%% of level %d"):format(v.share, v.lvS)) end
                Line("Money", Per(v.gold, Signed))
                Line("Vendor trash", Per(v.junk or 0, Signed))
                Line("Deaths", Num(v.deaths))
                Line("Quests completed", Num(v.quests))
                local ups, list = Stats.ProfSum(v.pr)
                if ups > 0 then
                    Line("Skill-ups", Num(ups))
                    for _, p in ipairs(list) do Line("   " .. p[1], ("%d - %d"):format(p[2] or 0, p[3] or 0)) end
                end
                if v.prof then Line("Profile", v.prof) end
                if v.im then t:AddLine("Imported from the old statistics.", 0.5, 0.5, 0.5) end
            end,
            actionTip = v.e and "Remove this visit" or nil,
            action = v.e and function()
                UI.Confirm(("Remove this visit of %s (%s)?\n\nIts kills, gold and experience stay in the other statistics, and it still counts for the hourly limit."):format(v.name, When(v.s)),
                    "Remove", function() Ledger.RemoveVisit(v) ns.Refresh() end, "Cancel")
            end or nil }
    end
    b.visits:Fill(rows, "No instance visits recorded yet.")
    local cap, list = Data.Instances()
    b.note:SetText(("Instances entered in the last hour on this account: |cffffffff%d of %d|r. XP %% = of what the entry level needed. * = still inside."):format(#list, cap))
end)

---------------------------------------------------------------------------
-- Professions
---------------------------------------------------------------------------
Tab({ key = "professions", title = "Professions", desc = "Skills now, and every skill-up by the hour. This account's characters only, not shared with the team.", build = function(b)
    b.scope = ScopeBox(b)
    b.scope:SetPoint("TOPLEFT")
    b.prof = UI.Dropdown(b, 260, "Profession", function() return Stats.ProfessionChoices(S().scope) end, function() return S().prof end, function(v) S().prof = v end)
    b.prof:SetPoint("LEFT", b.scope, "RIGHT", 8, 0)
    b.boxes = {}
    local w = math.floor((W - 32) / 5)
    for i = 1, 5 do b.boxes[i] = Box(b, (i - 1) * (w + 8), -32, w, "", A) end
    b.list = Next.Table(b, W, { { "Character", 0 }, { "Level", 140 }, { "Profession", 210 }, { "When", 340 }, { "Skill-ups", 470 }, { "Gold before", 590 }, { "Gold after", 695 }, noAction = true }, 22, true, true)
    b.list:SetPoint("TOPLEFT", 0, -98)
end }, function(b)
    local scope = S().scope
    local ok = false
    for _, c in ipairs(Stats.ProfessionChoices(scope)) do if c.value == S().prof then ok = true end end
    if not ok then S().prof = "ALL" b.prof.Refresh() end
    -- the skills of the character picked; of the one logged in for the whole account
    for i, p in ipairs(Stats.Professions(scope:sub(1, 5) == "char:" and scope:sub(6) or ns.PlayerFull())) do
        local box = b.boxes[i]
        box.label:SetText(p[2] or p[1])
        box.number:SetText(p[3] and (p[4] and p[4] > 0 and ("%d / %d"):format(p[3], p[4]) or tostring(p[3])) or "-")
    end
    local rows = {}
    for i, h in ipairs(Stats.SkillUps(scope, S().prof)) do
        local who = Stats.CharName(h.c)
        rows[i] = { who, tostring(h.lv or ""), h.p, date("%Y-%m-%d %H:00", h.h), ("+%d  (%d - %d)"):format(h.n, h.s, h.e), h.g1 and Money(h.g1) or "-", h.g2 and Money(h.g2) or "-",
            sort = { who, h.lv, h.p, h.h, h.n, h.g1, h.g2 } }
    end
    b.list:Fill(rows, "No skill-ups recorded yet.")
end)

---------------------------------------------------------------------------
-- The tooltip of an NPC: how often it was killed, its coins and the items it dropped most often
-- (option "Update tooltip with loot data", the whole team)
---------------------------------------------------------------------------
local TIP_KILLS = 15   -- fewer kills say little about a drop chance
local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
-- the name the ledger knows it by; nil: not an NPC, or hidden by the game
local function TipNpc(tip, data)
    local _, unit = ns.Safe(tip.GetUnit, tip)
    unit = Plain(unit)
    local guid = Plain(type(data) == "table" and data.guid or nil) or unit and Plain(ns.Safe(UnitGUID, unit))
    if type(guid) ~= "string" then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return unit and Plain(ns.Safe(UnitName, unit)) or ns.NpcName(id)
end
function Stats.AddToTooltip(tip, data)
    if tip ~= GameTooltip or not (ns.ready and MMTDB) or not S().tipLoot then return end
    local name = TipNpc(tip, data)
    if not name then return end
    local total, kills, coins, list = Stats.NpcTip(name)
    if total < 1 then return end
    -- a block of its own: a blank line around it, the kills as its title, the loot indented
    tip:AddLine(" ")
    tip:AddDoubleLine("Killed", total == 1 and "once" or total .. " times", A[1], A[2], A[3], A[1], A[2], A[3])
    if total >= TIP_KILLS and kills < TIP_KILLS then
        tip:AddLine(("  Loot is shown from %d recorded kills (%d so far)"):format(TIP_KILLS, kills), 0.5, 0.5, 0.5)
    elseif total >= TIP_KILLS then
        if coins then tip:AddDoubleLine("  Money (average)", Money(math.floor(coins + 0.5)), 1, 0.82, 0, 1, 1, 1) end
        for i = 1, math.min(#list, S().tipItems) do
            local e = list[i]
            local n, q = e.n, e.q
            if not n and C_Item and C_Item.GetItemInfo then
                local _
                n, _, q = ns.Safe(C_Item.GetItemInfo, e.id)
            end
            local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
            local pct = math.min(100, e.times / kills * 100)
            tip:AddDoubleLine("  " .. (n or "Item " .. e.id), (pct < 10 and pct % 1 ~= 0 and "%.1f%%" or "%.0f%%"):format(pct), c and c.r or 1, c and c.g or 1, c and c.b or 1, 1, 1, 1)
        end
    end
    tip:AddLine(" ")   -- (quest addons add their lines below)
    tip:Show()   -- (its size)
end
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tip, data) ns.Safe(Stats.AddToTooltip, tip, data) end)
end
