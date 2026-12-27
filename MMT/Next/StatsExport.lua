-- MMT next: the tab "Export" of "Statistics & Data" - the figures as CSV text, and a backup
-- of this account's record. Addons can't write files, so the text goes into a box to copy.
-- Names follow the privacy setting in the CSV; the backup has the real ones.
--   Stats.CSV(kind, scope, sep, days) -> text, rows
--   Stats.Backup() -> text, characters        Stats.Restore(text) -> characters (or nil, why)

local _, ns = ...
local UI, Next, Stats, Data, Ledger = ns.UI, ns.Next, ns.Stats, ns.Data, ns.Ledger
local Kit = Next.Kit
local function N(v) return tonumber(v) or 0 end
local function T(v) return type(v) == "table" and v or {} end
local MAX_ROWS = 20000   -- (more is hard to copy out of the game)

---------------------------------------------------------------------------
-- CSV
---------------------------------------------------------------------------
local KINDS = {
    { value = "DAYS", text = "Days (per character)" },
    { value = "GOLD_CHAR", text = "Gold per day and character" },
    { value = "GOLD_ACC", text = "Gold per day and account" },
    { value = "SOURCES", text = "Gold by source" },
    { value = "KILLS", text = "Kills and deaths by zone and level" },
    { value = "LOOT", text = "Loot per NPC" },
    { value = "SUMMARY", text = "Kill summary" },
    { value = "JOURNAL", text = "Dungeon Journal" },
    { value = "QUESTS", text = "Quests" },
    { value = "LEVELING", text = "Leveling" },
    { value = "ZONES", text = "Zones" },
    { value = "INSTANCES", text = "Instance visits" },
    { value = "PROFESSIONS", text = "Profession skill-ups" },
    { value = "ITEMS", text = "Events: items and gold" },
    { value = "XP", text = "Events: XP and reputation" },
    { value = "EVENTS", text = "Events: all" },
}
local EVENTS = { ITEMS = { loot = true, money = true }, XP = { xp = true, rep = true }, EVENTS = true }

local function Sorted(map)
    local keys = {}
    for k in pairs(T(map)) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end
local function When(t) return N(t) > 0 and date("%Y-%m-%d %H:%M", t) or "" end
local function Clock(sec) sec = math.floor(N(sec)) return ("%02d:%02d:%02d"):format(math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60) end
local function Round(n) return n and math.floor(n + 0.5) or "" end

function Stats.CSV(kind, scope, sep, days)
    sep = sep == ";" and ";" or ","
    local lines, cut = {}, false
    local function Row(...)
        if #lines > MAX_ROWS then cut = true return end
        local out = {}
        for i = 1, select("#", ...) do
            local v = select(i, ...)
            v = tostring(v == nil and "" or v)
            if v:find('["\r\n]') or v:find(sep, 1, true) or v ~= v:match("^%s*(.-)%s*$") then v = '"' .. v:gsub('"', '""') .. '"' end
            out[i] = v
        end
        lines[#lines + 1] = table.concat(out, sep)
    end
    local function Gold(copper)   -- 1234.5678 gold (decimal comma with ";")
        if not copper then return "" end
        local a = math.floor(math.abs(copper))
        local text = (copper < 0 and "-" or "") .. ("%d.%04d"):format(math.floor(a / 10000), a % 10000)
        return sep == ";" and (text:gsub("%.", ",")) or text
    end
    local Name, chars, own = Stats.CharName, Stats.Scoped(scope), Data.AccountName()

    if kind == "DAYS" then
        Row("Date", "Account", "Character", "Time online", "Seconds", "Kills", "Deaths", "Quests", "XP", "Gold in / out", "Copper")
        local daily = Ledger.Daily()
        for _, day in ipairs(Sorted(daily)) do
            for _, key in ipairs(chars) do
                local r = daily[day][key]
                if r then
                    local xp, money = 0, 0
                    for _, n in pairs(T(r.xp)) do xp = xp + n end
                    for _, n in pairs(T(r.money)) do money = money + n end
                    Row(day, own, Name(key), Clock(r.sec), math.floor(N(r.sec)), N(T(r.n).kill), N(T(r.n).death), N(T(r.quest).turnin), xp, Gold(money), money)
                end
            end
        end
    elseif kind == "GOLD_CHAR" then
        Row("Date", "Account", "Character", "Gold", "Copper", "Earned", "Spent")
        local r, all = Data.Roster().chars, {}
        for _, key in ipairs(chars) do for day in pairs(T(T(r[key]).days)) do all[day] = true end end
        for _, day in ipairs(Sorted(all)) do
            for _, key in ipairs(chars) do
                local g, f = T(T(r[key]).days)[day], T(T(T(r[key]).flow)[day])
                if g then Row(day, own, Name(key), Gold(g), g, Gold(f.e), Gold(f.s)) end
            end
        end
    elseif kind == "GOLD_ACC" then
        Row("Date", "Account", "Gold", "Copper", "Earned", "Spent")
        for _, id in ipairs(Data.AccountIds()) do
            local points, flows = Stats.GoldSeries(id)
            for i, p in ipairs(points) do if p[2] then Row(p[1], Data.AccountNameOf(id), Gold(p[2]), p[2], Gold(flows[i].e), Gold(flows[i].s)) end end
        end
    elseif kind == "SOURCES" then
        Row("Account", "Source", "Side", "Today", "Last 7 days", "Last 60 days", "Since tracking")
        for _, id in ipairs(Data.AccountIds()) do
            local by = Stats.GoldSources(id)
            for _, st in ipairs(Stats.SOURCES) do
                for _, side in ipairs({ "e", "s" }) do
                    local v = by[st] and by[st][side]
                    if v and (v[1] > 0 or v[2] > 0 or v[3] > 0 or v[4] > 0) then
                        Row(Data.AccountNameOf(id), Stats.SOURCE_NAMES[st], side == "e" and "earned" or "spent", Gold(v[1]), Gold(v[2]), Gold(v[3]), id == Data.AccountId() and Gold(v[4]) or "")
                    end
                end
            end
        end
    elseif kind == "KILLS" then
        Row("Account", "Character", "What", "NPC", "Type", "Zone", "Instance", "Character level", "Count")
        for field, what in pairs({ kd = "Killed", dd = "Killed by" }) do
            local list = {}
            Stats.Details(scope, field, function(name, v, zone, level, n, key) list[#list + 1] = { Name(key), name, zone or "", v and v:sub(1, 2) == "i:" and "yes" or "no", level or "", n, v } end)
            table.sort(list, function(a, b)
                for i = 1, 3 do if a[i] ~= b[i] then return a[i] < b[i] end end
                return tostring(a[5]) < tostring(b[5])
            end)
            for _, e in ipairs(list) do Row(own, e[1], what, e[2], Stats.KindText(e[2], e[7]), e[3], e[4], e[5], e[6]) end
        end
    elseif kind == "LOOT" then
        Row("NPC", "Type", "Kills with loot recorded", "Item", "Item ID", "Times looted", "Count", "Vendor value (gold)", "Partly from the old statistics")
        for _, e in ipairs(Stats.Npcs(scope, "ALL", "ALL")) do
            local kills, old, list = Stats.NpcLoot(scope, e[1])
            local type_ = Stats.KindText(e[1], e.zone)
            if list.money.times > 0 then Row(e[1], type_, kills, "Money", "", list.money.times, "", Gold(list.money.a), old and "yes" or "") end
            table.sort(list, function(a, b) if a.times ~= b.times then return a.times > b.times end return a.id < b.id end)
            for _, i in ipairs(list) do Row(e[1], type_, kills, i.n, i.id, i.times, i.a, i.v and Gold(i.v * i.a), old and "yes" or "") end
        end
    elseif kind == "SUMMARY" then
        Row("Account", "Character", "NPCs", "Rares", "Dungeon bosses", "Big baddies", "Critters", "Deaths", "By gravity", "Different instances", "Instance visits")
        for _, key in ipairs(chars) do
            local t, maps, visits = Stats.KillTotals("char:" .. key), 0, 0
            for _, n in pairs(Stats.VisitedMaps("char:" .. key)) do maps, visits = maps + 1, visits + n end
            Row(own, Name(key), t.all, t.rare, t.dboss, t.big, t.critter, t.deaths, t.gravity, maps, visits)
        end
    elseif kind == "JOURNAL" then
        Row("Instance", "Visits", "Last visit", "NPCs killed", "Bosses killed", "Boss", "Killed", "Killed you")
        for _, c in ipairs(Stats.JournalChoices(scope)) do
            local j = Stats.Journal(scope, c.value)
            if #j.bosses == 0 then Row(c.text, j.visits, When(j.last), j.npcs, j.bossKills, "", "", "") end
            for _, b in ipairs(j.bosses) do Row(c.text, j.visits, When(j.last), j.npcs, j.bossKills, b[1], b[2], b[3]) end
        end
    elseif kind == "QUESTS" then
        Row("Account", "Character", "Quest ID", "Quest", "Quest level", "Status", "Character level", "XP", "Money (gold)", "Copper", "Taken", "Completed / abandoned", "Zone")
        for _, key in ipairs(chars) do
            local hist, ids = Data.QuestHistory(key), {}
            for id in pairs(hist) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                local q = hist[id]
                Row(own, Name(key), id, q.n, q.l, ({ A = "taken", C = "completed", X = "abandoned" })[q.st or ""], q.cl, q.xp, Gold(q.cp), q.cp, When(q.ta), When(q.tc or q.tx), q.z and Ledger.ZoneName(q.z))
            end
        end
    elseif kind == "LEVELING" then
        Row("Account", "Character", "Level", "Started", "Finished", "Note", "Time played", "Seconds", "Quests", "Kills", "Deaths", "Instances", "Skill-ups", "Most time in")
        for _, key in ipairs(chars) do
            for _, r in ipairs(Stats.LevelRows(key)) do
                if r.missing then Row(own, Name(key), r.L, "", "", "not recorded", "", "", "", "", "", "", "", "")
                else
                    Row(own, Name(key), r.L, When(r.start), When(r.done), r.current and "current level" or r.est and "level-up not recorded" or r.partial and "tracking began during it" or "",
                        Clock(r.t), math.floor(r.t), r.q, r.k, r.d, r.i, r.pf, r.z)
                end
            end
        end
    elseif kind == "ZONES" then
        Row("Account", "Character", "Zone", "Instance", "Time spent", "Seconds", "Kills", "Deaths", "Quests", "XP")
        for _, key in ipairs(chars) do
            local zones = Stats.Zones("char:" .. key)
            for _, v in ipairs(Sorted(zones)) do
                local z = zones[v]
                Row(own, Name(key), z.n, z.inst and "yes" or "no", Clock(z.sec), math.floor(z.sec), z.kill, z.death, z.quest, z.xp)
            end
        end
    elseif kind == "INSTANCES" then
        Row("Account", "Character", "Instance", "Visit", "Entered", "Left", "Level in", "Level out", "Time spent", "Seconds", "Kills", "XP/kill", "Deaths", "Quests",
            "XP", "XP % of level", "XP/hour", "Money (gold)", "Money/hour (gold)", "Vendor trash (gold)", "Skill-ups", "Profile")
        for _, v in ipairs(Stats.Visits(scope)) do
            Row(own, Name(v.c), v.name, v.nr, When(v.s), When(v.e), v.lvS, v.lvE, Clock(v.sec), math.floor(N(v.sec)), v.kills, Round(v.perKill), v.deaths, v.quests,
                v.xp, v.share and Round(v.share), v.hour and Round(v.hour.xp), Gold(v.gold), v.hour and Gold(v.hour.money), Gold(v.junk), (Stats.ProfSum(v.pr)), v.prof)
        end
    elseif kind == "PROFESSIONS" then
        Row("Account", "Character", "Character level", "Profession", "Hour", "Skill-ups", "From", "To", "Gold before", "Gold after")
        for _, h in ipairs(Stats.SkillUps(scope, "ALL")) do Row(own, Name(h.c), h.lv, h.p, date("%Y-%m-%d %H:00", h.h), h.n, h.s, h.e, Gold(h.g1), Gold(h.g2)) end
    elseif EVENTS[kind] then
        Row("Date", "Time", "Account", "Character", "Level", "Zone", "Kind", "Source", "Detail", "Name", "Amount", "Money (gold)", "Worth each (gold)", "Auction price (gold)", "From / to", "Item / quest / NPC ID", "Quality", "Imported")
        local list = Ledger.Events(function(e)
            return (EVENTS[kind] == true or EVENTS[kind][e.k]) and Stats.InScope(scope, e.c)
        end, time() - (days or 7) * 86400)
        for i = #list, 1, -1 do   -- newest first
            if cut then break end
            local e = list[i]
            local money = e.k == "money"
            Row(date("%Y-%m-%d", e.t), date("%H:%M:%S", e.t), own, Name(e.c), e.lv, Ledger.ZoneName(e.z) or e.z, e.k, e.st, e.d, e.n or e.r, not money and e.a or "", Gold(money and e.a or e.m), Gold(e.v), Gold(e.ah),
                e.tm and e.p and ns.ShownName(e.p) or e.p, e.s, e.q and (_G["ITEM_QUALITY" .. e.q .. "_DESC"] or e.q), e.im and "yes" or "")
        end
    end
    return table.concat(lines, "\n"), #lines - 1, cut
end

---------------------------------------------------------------------------
-- Backup: this account's record without the single events, as one text, for another computer
-- or a new installation
---------------------------------------------------------------------------
local TAG = "MMTLEDGER1:"
local BY_CHAR = { "life", "levels", "prof", "qhist" }
function Stats.Backup()
    local d, chars, n = Ledger.DB(), Data.Roster().chars, 0
    local t = { v = 1, at = time(), acc = d.acc, chars = chars, zones = d.zones, npcs = d.npcs, npcIds = d.npcIds, npcLv = d.npcLv, xpNeed = d.xpNeed, items = d.items, runs = {} }
    for _, k in ipairs(BY_CHAR) do t[k] = {} end
    for key in pairs(chars) do
        n = n + 1
        for _, k in ipairs(BY_CHAR) do t[k][key] = T(d[k])[key] end
    end
    for _, r in ipairs(d.runs) do if r.e and chars[r.c] then t.runs[#t.runs + 1] = r end end
    return TAG .. ns.Pack(ns.Serialize(t)), n
end
-- numbers add up, the rest fills gaps
local function AddUp(into, from)
    for k, v in pairs(from) do
        if type(v) == "table" then
            if type(into[k]) ~= "table" then into[k] = {} end
            AddUp(into[k], v)
        elseif k == "since" then into[k] = math.min(N(into[k]) > 0 and into[k] or v, v)
        elseif k == "last" or k == "at" or k == "v" then into[k] = math.max(N(into[k]), N(v))
        elseif type(v) == "number" and (into[k] == nil or type(into[k]) == "number") then into[k] = N(into[k]) + v
        elseif into[k] == nil then into[k] = v end
    end
end
local function Fill(into, from) for k, v in pairs(T(from)) do if into[k] == nil then into[k] = v end end end
function Stats.Restore(text)
    text = tostring(text or ""):match("^%s*(.-)%s*$")
    if text:sub(1, #TAG) ~= TAG then return nil, "That text is not a backup of these statistics." end
    local plain = ns.Unpack(text:sub(#TAG + 1))
    local t = plain and ns.Deserialize(plain)
    if type(t) ~= "table" or type(t.chars) ~= "table" or not tonumber(t.at) then return nil, "The backup could not be read (incomplete copy?)." end
    local d, chars = Ledger.DB(), Data.Roster().chars
    for _, k in ipairs({ "zones", "npcs", "npcIds", "npcLv", "xpNeed", "items" }) do d[k] = d[k] or {} Fill(d[k], t[k]) end
    for _, k in ipairs(BY_CHAR) do d[k] = d[k] or {} end
    local n, kept = 0, 0
    local take = {}
    for key, c in pairs(t.chars) do
        if type(key) == "string" and type(c) == "table" then
            local l = d.life[key]
            local own = l and (l.before and l.before.since or l.since)
            -- recorded here while the backup was made (or before): it is in here already
            if own and own < t.at then kept = kept + 1
            else
                n = n + 1
                take[key] = true
                chars[key] = chars[key] or {}
                local r = chars[key]
                r.days, r.flow = r.days or {}, r.flow or {}
                Fill(r.days, c.days) Fill(r.flow, c.flow)
                Fill(r, c)
                if T(t.life)[key] then
                    d.life[key] = l or { sec = 0, rested = 0, n = {} }
                    d.life[key].since = d.life[key].since or t.life[key].since
                    AddUp(d.life[key], t.life[key])
                end
                d.levels[key] = d.levels[key] or {}
                for L, r2 in pairs(T(T(t.levels)[key])) do
                    local mine = d.levels[key][L]
                    if not mine then d.levels[key][L] = r2
                    else   -- the level it was on: both parts together
                        for _, f in ipairs({ "t", "q", "k", "d", "i", "money", "rested" }) do mine[f] = N(mine[f]) + N(r2[f]) end
                        mine.start, mine.partial, mine.from = r2.start or mine.start, r2.partial, r2.from
                        mine.stats, mine.base = mine.stats or r2.stats, mine.base or r2.base
                        mine.z = mine.z or {}
                        AddUp(mine.z, T(r2.z))
                    end
                end
                d.qhist[key] = d.qhist[key] or {}
                Fill(d.qhist[key], T(t.qhist)[key])
                local p, old = d.prof[key] or {}, T(T(t.prof)[key])
                d.prof[key] = p
                p.cur = p.cur or old.cur
                local hist = {}
                for _, h in ipairs(T(old.hist)) do hist[#hist + 1] = h end
                for _, h in ipairs(T(p.hist)) do hist[#hist + 1] = h end
                p.hist = hist
            end
        end
    end
    local newId, all = {}, {}
    for _, r in ipairs(T(t.runs)) do
        if take[r.c] then
            d.runSeq = d.runSeq + 1
            newId[r.id or 0] = d.runSeq
            r.id, r.im = d.runSeq, 1   -- (its events stay on the other computer: the sums count)
            all[#all + 1] = r
        end
    end
    for _, r in ipairs(all) do if r.same then r.same = newId[r.same] end end
    for _, r in ipairs(d.runs) do all[#all + 1] = r end
    table.sort(all, function(a, b) if a.s ~= b.s then return a.s < b.s end return a.id < b.id end)
    for i, r in ipairs(all) do d.runs[i] = r end
    ns.Fire("LEDGER_RUNS")
    ns.Fire("LEDGER_IMPORTED")
    ns.Fire("DASHBOARD_CHANGED")
    return n, kept
end

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------
Next.AddTab("stats", { key = "export", title = "Export", desc = "The recorded data as text for a spreadsheet, and a backup for another computer.", build = function(b)
    local W, S = Next.PAGE_W, Next.StatsPick
    local function Pick(key, default)
        return function() local v = S()[key] if v == nil then return default end return v end, function(v) S()[key] = v end
    end
    local t, c = Kit.GroupTile(b, { title = "Export (CSV)", icon = "Interface\\Icons\\INV_Misc_Note_02", w = Kit.TileW(2) })
    local get, set = Pick("exportKind", "KILLS")
    c:Option({ label = "Data", choice = { get = get, set = set, list = KINDS, width = 236 } })
    local sget, sset = Pick("exportScope", "ACCOUNT")
    c:Option({ label = "Characters", choice = { get = sget, set = sset, list = Stats.ScopeChoices, width = 236 }, tip = "Only this account's characters: the others keep their data on their own account.",
        when = function() return get() ~= "GOLD_ACC" and get() ~= "SOURCES", "This data is per account." end })
    local dget, dset = Pick("exportDays", 7)
    c:Option({ label = "Days", number = { get = dget, set = dset, min = 1, max = 60 }, tip = "How far back single events go. They are kept for 60 days.",
        when = function() return EVENTS[get()] ~= nil, "Only for events." end })
    local pget, pset = Pick("exportSep", ",")
    c:Option({ label = "Separator", choice = { get = pget, set = pset, list = { { value = ",", text = "Comma (1234.56)" }, { value = ";", text = "Semicolon (1234,56)" } }, width = 236 } })
    local area, status
    local function Put(text)
        area.edit:SetText(text)
        area.edit:SetFocus()
        area.edit:HighlightText()
    end
    c:Button("Export", function()
        local text, rows, cut = Stats.CSV(get(), sget(), pget(), dget())
        Put(text)
        status:SetText(rows == 0 and "Nothing recorded for this yet." or ("%d %s%s. Copy with Ctrl+C and paste into a spreadsheet or a .csv file."):format(rows, rows == 1 and "row" or "rows",
            cut and " (the newest, there are more: pick fewer days or characters)" or ""))
    end, "Addons can't write files: the text goes into the box below, ready to copy. Names follow the privacy setting.")

    local t2, k = Kit.GroupTile(b, { title = "Backup", icon = "Interface\\Icons\\INV_Misc_Coin_01", x = Kit.TileX(2, 2), w = Kit.TileW(2) })
    k:Note("For another computer or a new installation. Has everything except the single events of the Live Feed: characters, gold per day, kills, levels, zones, instance visits, quests and professions of this account, with real names.")
    k:Button("Make a backup", function()
        local text, n = Stats.Backup()
        Put(text)
        status:SetText(("Backup of %d characters. Copy it with Ctrl+C and keep it in a text file."):format(n))
    end)
    k:Button("Restore from the box below", function()
        local n, kept = Stats.Restore(area.edit:GetText())
        if not n then status:SetText("|cffff6666" .. kept .. "|r") return end
        status:SetText(("%d characters restored%s."):format(n, kept > 0 and (", %d left as they are (recorded here already)"):format(kept) or ""))
        ns.Refresh()
    end, "Paste a backup into the box first. A character that was recorded here before the backup was made is left as it is.")
    local used = Kit.Stack({ { t }, { t2 } })
    area = UI.TextArea(b, W, Kit.HEIGHT - used - Kit.GAP - 24)
    area:SetPoint("TOPLEFT", 0, -used - Kit.GAP)
    area.mmtNoSearch = true
    area.edit:SetMaxLetters(0)
    status = UI.Label(b, "")
    status:SetPoint("TOPLEFT", area, "BOTTOMLEFT", 0, -8)
    status:SetTextColor(Kit.MUTED[1], Kit.MUTED[2], Kit.MUTED[3])
end })
