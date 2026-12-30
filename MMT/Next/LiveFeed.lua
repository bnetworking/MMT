-- MMT next: the tab "Live Feed" of "Statistics & Data" - the ledger's events (Ledger.lua) as
-- they happen:
--   Items/Gold:     Time | Source | Source Name | Item or coins | Worth | Character
--   XP/Reputation:  Time | Type | Source | Source Name | Gained | Bonus | Faction | Character
--   All events:     Time | Type | Source | Name | Amount | Zone | Level | Character
-- Newest first. Filters: period (this session, today, an earlier day), source, type,
-- character, rarity. This account's characters, and the team's of today and yesterday once
-- their data was requested.

local _, ns = ...
local Next = ns.Next
local UI = ns.UI
local A = UI.ACCENT

local ROW_H, ROWS = 17, 28
local W = Next.PAGE_W

local state = { tab = "ITEMS", period = "session", src = "ALL", kind = "ALL", char = "ALL", rarity = "ALL", offset = 0 }
local page

local COLS = {
    ITEMS = {
        { "Time", 0, 58 }, { "Source", 62, 70 }, { "Source Name", 136, 180 }, { "Item", 320, 258 },
        { "Worth", 582, 90, "RIGHT" }, { "Character", 684, 110 },
    },
    XP = {
        { "Time", 0, 58 }, { "Type", 62, 36 }, { "Source", 102, 70 }, { "Source Name", 176, 196 },
        { "Gained", 376, 70, "RIGHT" }, { "Bonus", 456, 112 }, { "Faction", 572, 108 }, { "Character", 684, 110 },
    },
    ALL = {
        { "Time", 0, 58 }, { "Type", 62, 70 }, { "Source", 136, 84 }, { "Name", 224, 206 },
        { "Amount", 434, 86, "RIGHT" }, { "Zone", 530, 120 }, { "Lvl", 652, 26, "RIGHT" }, { "Character", 684, 110 },
    },
}
local MAX_COLS = 8

local KIND = { xp = "XP", rep = "Rep", money = "Money", cur = "Currency", level = "Level", prof = "Profession", wskill = "Weapon skill", roll = "Loot roll", ml = "Master loot", flight = "Flight",
    kill = "Kill", death = "Death", quest = "Quest", loot = "Item" }
local SOURCE = { kill = "Kill", quest = "Quest", explore = "Exploring", other = "Other", loot = "Looted",
    corpse = "Corpse", gathered = "Gathered", chest = "Chest/object", container = "Container", destroyed = "Destroyed", used = "Used", need = "Need", greed = "Greed",
    pass = "Pass", disenchant = "Disenchant", master = "Given out", vendor = "Vendor",
    repair = "Repair", flight = "Flight", training = "Training", auction = "Auction", mail = "Mail", trade = "Trade",
    guildbank = "Guild bank", create = "Created", turnin = "Turned in", accept = "Accepted", abandon = "Abandoned",
    npc = "NPC", fall = "Fall", level = "Level up", normal = "Normal", elite = "Elite", rare = "Rare", boss = "Boss",
    ["dungeon boss"] = "Dungeon boss", critter = "Critter" }
-- the kind a row is shown (and filtered) as: disenchanting is "Profession - Disenchant"
local function KindOf(e) return e.k == "loot" and e.st == "disenchant" and "prof" or e.k end
-- the source a row is filtered by: a skill-up's is the skill's name, all of them are one choice
local function SourceKey(e)
    if e.k == "prof" or e.k == "wskill" then return "skillup" end
    return e.st ~= nil and tostring(e.st) or nil
end
local function SourceText(e)
    local st = e.st
    if e.k == "cur" then return st == "other" and "Other" or ("Game (" .. tostring(st) .. ")") end
    if e.k == "prof" or e.k == "wskill" then return "Skill up" end
    return SOURCE[st] or tostring(st or "")
end

local function Group(n)
    n = math.floor((n or 0) + 0.5)
    local s = tostring(math.abs(n))
    local k
    repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
    return (n < 0 and "-" or "") .. s
end
local function Money(c)
    c = c or 0
    local text = ns.Data.Money(math.abs(c))
    return (c < 0 and "-" or "") .. text
end
local GREY = "|cff888888%s|r"
local function Grey(s) return GREY:format(s) end

local function ItemName(e)
    -- (a row recorded before the item was loaded: its name from the game now)
    local name = e.n
    if not name and e.s and C_Item and C_Item.GetItemInfo then
        local n = ns.Safe(C_Item.GetItemInfo, e.s)
        if type(n) == "string" and n ~= "" then name = n end
    end
    name = name or ("item " .. tostring(e.s or "?"))
    local c = e.q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.q]
    local hex = c and c.hex or "|cffffffff"
    return ("%s[%s]|r"):format(hex, name) .. (e.qi and Grey(" quest item") or "")
end
-- what a disenchant gave: its auction price (Auctionator), all pieces and one; nil: not such a
-- row, or no price known. The price of that time, for rows without one the price of today.
local function AuctionWorth(e)
    if e.k ~= "loot" or e.st ~= "disenchant" or (e.a or 1) <= 0 then return nil end
    local each = (e.ah or 0) > 0 and e.ah or ns.Ledger.AuctionPrice(tonumber(e.s))
    if not each then return nil end
    return each * (e.a or 1), each
end
-- "3 x [Linen Cloth]"; items that left: "-3 x" in red
local function ItemCount(e)
    local a = e.a or 1
    return a < 0 and ("|cffff7070%d x|r "):format(a) or (a .. " x ")
end

-- what happened (vendor, auction house, mail, trade) and with whom
local DETAIL = { sold = "sold", bought = "bought", posted = "posted", deposit = "deposit", bid = "bid",
    ["won roll"] = "won roll:", share = "share:", ["master loot"] = "master loot:", ["used for"] = "used for", ["handed in"] = "handed in for", ["given with"] = "given with", ["abandoned"] = "quest abandoned:",
    won = "won", outbid = "outbid", returned = "not sold", received = "from", sent = "to", given = "to", trade = "with" }
local function PartnerText(e)
    if not e.p then return nil end
    if e.tm then return ns.ShownName(e.p) .. Grey(" (team)") end
    return e.p
end
-- the Source Name of a vendor / auction / mail / trade row (nil: none of these)
local function DealText(e)
    if not e.d then return nil end
    local who = PartnerText(e)
    local what = who or (e.k == "money" and (e.r or e.n)) or (e.k == "loot" and e.r) or nil
    local label = DETAIL[e.d] or e.d
    -- auction mail: "sold: Linen Cloth"; vendor: "sold to Farley"
    if e.st == "auction" and what then return Grey(label .. ": ") .. what end
    if e.st == "vendor" and what then return Grey(label .. (e.d == "sold" and " to " or " from ")) .. what end
    return what and (Grey(label .. " ") .. what) or Grey(label)
end
-- (also used by the Dashboard's mail panel)
ns.Next.FeedText = { Item = function(e) return ItemCount(e) .. ItemName(e) end, Money = Money, Deal = DealText, SOURCE = SOURCE }
local equipCache = {}
local function IsEquip(id)
    if not id then return false end
    if equipCache[id] == nil then
        local loc = C_Item and C_Item.GetItemInfoInstant and select(4, ns.Safe(C_Item.GetItemInfoInstant, id))
        equipCache[id] = type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE" and loc ~= "INVTYPE_BAG" or false
    end
    return equipCache[id]
end

---------------------------------------------------------------------------
-- Periods and rows
---------------------------------------------------------------------------
local function DayStart(day)
    local y, m, d = day:match("(%d+)-(%d+)-(%d+)")
    return time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0 })
end
local function Range()
    local L = ns.Ledger
    if state.period == "session" then return L.sessionStart, nil end
    local day = state.period == "today" and date("%Y-%m-%d") or state.period
    local s = DayStart(day)
    return s, s + 86400 + 3600   -- (+1 h: a day with a clock change)
end
local function PeriodChoices()
    local L = ns.Ledger
    local l = { { value = "session", text = "This session (since " .. date("%H:%M", L.sessionStart) .. ")" },
                { value = "today", text = "Today" } }
    local today = date("%Y-%m-%d")
    for _, day in ipairs(L.Days()) do
        if day ~= today then l[#l + 1] = { value = day, text = day } end
    end
    return l
end

local function InTab(e)
    if state.tab == "ITEMS" then return e.k == "loot" or e.k == "money" end
    if state.tab == "XP" then return e.k == "xp" or e.k == "rep" end
    return true
end
local function Matches(e)
    if not InTab(e) then return false end
    -- money told by its item's row (a vendor sale / purchase): shown there, unless money only is asked for
    if e.k == "money" and e.lk and state.kind ~= "MONEY" and state.kind ~= "money" then return false end
    if state.char ~= "ALL" then
        local acc = state.char:match("^acc:(.+)$")
        if acc then
            if tostring(e.acct) ~= acc then return false end
        elseif e.c ~= state.char then return false end
    end
    if state.src ~= "ALL" then
        -- "auction:sold": a source and its detail
        local st, d = state.src:match("^(.-):(.+)$")
        if st then
            if SourceKey(e) ~= st or e.d ~= d then return false end
        elseif SourceKey(e) ~= state.src then return false end
    end
    if state.tab == "ITEMS" then
        if state.rarity ~= "ALL" and (e.k ~= "loot" or e.q ~= state.rarity) then return false end
        if state.kind == "MONEY" then return e.k == "money" end
        if state.kind == "EQUIP" or state.kind == "OTHER" then
            return e.k == "loot" and IsEquip(e.s) == (state.kind == "EQUIP")
        end
        if state.kind == "QUEST" then return e.k == "loot" and e.qi ~= nil end
        if state.kind == "NOQUEST" then return e.qi == nil end
        if state.kind == "IN" then return (e.a or 0) > 0 end
        if state.kind == "OUT" then return (e.a or 0) < 0 end
        if state.kind == "TEAM" then return e.tm ~= nil end
        if state.kind == "NOTEAM" then return e.tm == nil end
        return true
    end
    if state.kind == "questitem" then return e.k == "loot" and e.qi ~= nil end
    if state.kind == "noquestitem" then return e.qi == nil end
    if state.kind ~= "ALL" then return KindOf(e) == state.kind end
    return true
end

-- The period's events (this client's and, once requested, the team's; newest
-- last) and the filtered rows are kept until something changes (new events, team
-- data, the period or a filter): scrolling only draws the rows again.
local cache = {}
local function Invalidate() cache = {} end
local function AllEvents()
    if cache.all and cache.period == state.period then return cache.all end
    local s, b = Range()
    local list = ns.Ledger.Events(nil, s, b)
    local teamList = ns.Ledger.TeamEvents(nil, s, b)
    if #teamList > 0 then
        for _, e in ipairs(teamList) do list[#list + 1] = e end
        for i, e in ipairs(list) do e._o = i end
        table.sort(list, function(a, b) if a.t ~= b.t then return a.t < b.t end return a._o < b._o end)
    end
    cache = { all = list, period = state.period }
    return list
end
local function PeriodEvents(match)
    local all = AllEvents()
    if not match then return all end
    local out = {}
    for _, e in ipairs(all) do if match(e) then out[#out + 1] = e end end
    return out
end
local function FilterKey()
    return table.concat({ state.period, state.tab, tostring(state.src), tostring(state.kind), tostring(state.char), tostring(state.rarity) }, "|")
end
local function Rows()
    local key = FilterKey()
    AllEvents()
    if cache.rows and cache.rowsKey == key then return cache.rows end
    local list = PeriodEvents(Matches)
    local out = {}
    for i = #list, 1, -1 do out[#out + 1] = list[i] end
    cache.rows, cache.rowsKey, cache.totals = out, key, nil
    return out
end
local function ZoneOf(e) return ns.Ledger.ZoneName(e.z) or ns.Ledger.TeamZoneName(e) end

-- the details a source can be narrowed to (auction: sold / not sold, ...)
local DETAIL_FILTER = { sold = "sold", returned = "not sold (returned)", won = "won", outbid = "outbid",
    posted = "posted", deposit = "deposit", bid = "bid / buyout", bought = "bought", received = "received",
    sent = "sent", given = "given", trade = "money" }
local DETAILED = { auction = true, vendor = true, mail = true, trade = true }
local function SourceChoices()
    local l = { { value = "ALL", text = "All" } }
    local seen = {}
    for _, e in ipairs(PeriodEvents(InTab)) do
        local v = SourceKey(e)
        if v and not seen[v] then
            seen[v] = true
            l[#l + 1] = { value = v, text = SourceText(e) }
        end
        if e.d and DETAILED[v] and DETAIL_FILTER[e.d] then
            local dv = v .. ":" .. e.d
            if not seen[dv] then
                seen[dv] = true
                l[#l + 1] = { value = dv, text = SourceText(e) .. " - " .. DETAIL_FILTER[e.d] }
            end
        end
    end
    table.sort(l, function(a, b)
        if a.value == "ALL" then return true elseif b.value == "ALL" then return false end
        return a.text < b.text
    end)
    return l
end
local function KindChoices()
    if state.tab == "ITEMS" then
        return { { value = "ALL", text = "All" }, { value = "IN", text = "Gains" }, { value = "OUT", text = "Losses (spent, sold, sent)" },
                 { value = "TEAM", text = "Team transfers" }, { value = "NOTEAM", text = "Without team transfers" },
                 { value = "MONEY", text = "Money" }, { value = "EQUIP", text = "Equipment" }, { value = "OTHER", text = "Other Items" },
                 { value = "QUEST", text = "Quest items" }, { value = "NOQUEST", text = "Without quest items" } }
    end
    if state.tab == "XP" then
        return { { value = "ALL", text = "All" }, { value = "xp", text = "Experience" }, { value = "rep", text = "Reputation" } }
    end
    local l = { { value = "ALL", text = "All" } }
    for _, k in ipairs({ "kill", "xp", "money", "loot", "quest", "rep", "cur", "death", "level", "prof", "wskill", "roll", "ml", "flight" }) do
        l[#l + 1] = { value = k, text = KIND[k] }
    end
    l[#l + 1] = { value = "questitem", text = "Quest items" }
    l[#l + 1] = { value = "noquestitem", text = "Without quest items" }
    return l
end
local RARITY = { { 0, "Poor" }, { 1, "Common" }, { 2, "Uncommon" }, { 3, "Rare" }, { 4, "Epic" }, { 5, "Legendary" } }
local function RarityChoices()
    local l = { { value = "ALL", text = "All" } }
    for _, r in ipairs(RARITY) do
        local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[r[1]]
        l[#l + 1] = { value = r[1], text = c and c.hex and (c.hex .. r[2] .. "|r") or r[2] }
    end
    return l
end
-- accounts first (once there is more than one: the team's data), then the characters
local function CharChoices()
    local seen, accs, l = {}, {}, {}
    for _, e in ipairs(PeriodEvents()) do
        if e.c and not seen[e.c] then seen[e.c] = true l[#l + 1] = { value = e.c, text = ns.ShownName(e.c) } end
        if e.acct and not accs[tostring(e.acct)] then accs[tostring(e.acct)] = true end
    end
    table.sort(l, function(a, b) return a.text < b.text end)
    local a = {}
    for acc in pairs(accs) do a[#a + 1] = { value = "acc:" .. acc, text = "Account: " .. ns.Ledger.AccountName(acc) } end
    if #a > 1 then
        table.sort(a, function(x, y) return x.text < y.text end)
        for i = #a, 1, -1 do table.insert(l, 1, a[i]) end
    end
    table.insert(l, 1, { value = "ALL", text = "All" })
    return l
end

---------------------------------------------------------------------------
-- Cells
---------------------------------------------------------------------------
local function Cells(e)
    local t = { date("%H:%M:%S", e.t) }
    local char = e.c and ns.ShownName(e.c) or "?"
    local unknown = Grey("unknown")
    if state.tab == "ITEMS" then
        t[2] = SourceText(e)
        local looted = e.st == "loot" or e.st == "corpse" or e.st == "gathered" or e.st == "chest" or e.st == "container"
        if e.k == "money" then
            -- coins: "Money", the amount in the Worth column
            t[3] = DealText(e) or e.n or (looted and unknown or "")
            t[4] = "|cffffd100Money|r"
            t[5] = (e.a or 0) < 0 and ("|cffff7070%s|r"):format(Money(e.a)) or Money(e.a)
        else
            t[3] = DealText(e) or (e.r and not (e.r):find("|H") and e.r) or (looted and unknown)
                or (e.st == "disenchant" and Grey((e.a or 0) < 0 and "disenchanted" or "unknown")) or ""
            t[4] = ItemCount(e) .. ItemName(e)
            if e.m then
                -- the money paid / received for it
                t[5] = e.m < 0 and ("|cffff7070%s|r"):format(Money(e.m)) or Money(e.m)
            else
                local ah = AuctionWorth(e)
                local w = (e.v or 0) * (e.a or 1)
                t[5] = ah and Money(ah) or w ~= 0 and Grey(Money(w)) or "-"
            end
        end
        t[6] = char
    elseif state.tab == "XP" then
        t[2] = e.k == "xp" and "XP" or "Rep"
        t[3] = SourceText(e)
        t[4] = e.k == "xp" and (e.n or (e.st == "other" and Grey("not told by the game") or unknown))
            or (e.r or (e.st ~= "other" and unknown) or "")
        local a = e.a or 0
        t[5] = (e.k == "rep" and a > 0) and ("+" .. Group(a)) or Group(a)
        -- part of the amount gained, not on top of it
        local bonus = {}
        if e.rb then bonus[#bonus + 1] = Group(e.rb) .. " rested" end
        if e.gb then bonus[#bonus + 1] = Group(e.gb) .. " group" end
        t[6] = #bonus > 0 and Grey("includes " .. table.concat(bonus, ", ")) or ""
        t[7] = e.k == "rep" and (e.n or "?") or ""
        t[8] = char
    else
        t[2] = KIND[KindOf(e)] or tostring(e.k)
        t[3] = SourceText(e)
        if e.k == "roll" or e.k == "ml" then
            -- the item, and how it went: "won", "lost to <name>", "to <name>"
            local who = PartnerText(e)
            local how = e.k == "ml" and (who and ("to " .. who) or "")
                or (e.d == "lost" and who and ("lost to " .. who)) or e.d or ""
            t[4] = ItemName(e) .. Grey("  " .. how)
        elseif e.k == "death" then
            local bits = {}
            if e.d then bits[#bits + 1] = e.d .. (e.p and (" by " .. (PartnerText(e) or e.p)) or "") end
            if e.dur then bits[#bits + 1] = ("%dm %02ds dead"):format(math.floor(e.dur / 60), e.dur % 60) end
            if e.dl then bits[#bits + 1] = "-" .. e.dl .. "% durability" end
            t[4] = (e.n or Grey("killer unknown")) .. (#bits > 0 and Grey("  " .. table.concat(bits, ", ")) or "")
        elseif e.k == "loot" then
            local deal = e.d and DETAIL[e.d]
            local who = PartnerText(e)
            t[4] = (deal and DETAILED[tostring(e.st)]) and (Grey(deal .. " ") .. (who and (who .. Grey(": ")) or "") .. ItemName(e)) or ItemName(e)
            local ah = AuctionWorth(e)
            if ah then t[4] = t[4] .. "  " .. Money(ah) end
            if e.st == "disenchant" and e.r then t[4] = t[4] .. Grey(" from ") .. e.r end
        else
            t[4] = (e.k == "money" and DealText(e)) or (e.n or "")
        end
        if e.k == "roll" then t[5] = (e.st == "pass") and "-" or Group(e.a or 0)
        elseif e.k == "ml" then t[5] = Group(e.a or 1) .. " x"
        elseif e.k == "flight" then t[5] = e.dur and ("%dm %02ds"):format(math.floor(e.dur / 60), e.dur % 60) or ""
        elseif e.k == "money" then t[5] = Money(e.a)
        elseif e.k == "loot" then t[5] = Group(e.a or 1) .. " x"
        elseif e.k == "prof" or e.k == "wskill" then t[5] = Group(e.s or 0)
        elseif (e.k == "xp" or e.k == "rep") and (e.a or 0) > 0 then t[5] = "+" .. Group(e.a)
        else t[5] = Group(e.a or 0) end
        t[6] = Grey(ZoneOf(e) or e.z or "")
        t[7] = e.lv and tostring(e.lv) or ""
        t[8] = char
    end
    return t
end

local function Totals(rows)
    if #rows == 0 then return Grey("Nothing in this period yet.") end
    local n = ("%d %s"):format(#rows, #rows == 1 and "entry" or "entries")
    local function L(s) return "   |cffaaaaaa" .. s .. "|r " end
    if state.tab == "ITEMS" then
        local mIn, mOut, items, itemsOut, worth, dis = 0, 0, 0, 0, 0, 0
        for _, e in ipairs(rows) do
            if e.k == "money" then
                if (e.a or 0) > 0 then mIn = mIn + e.a else mOut = mOut - (e.a or 0) end
            elseif (e.a or 1) < 0 then
                itemsOut = itemsOut - e.a
                if e.m then if e.m > 0 then mIn = mIn + e.m else mOut = mOut - e.m end end
            else
                items = items + (e.a or 1)
                if e.m then
                    if e.m > 0 then mIn = mIn + e.m else mOut = mOut - e.m end
                else
                    local ah = AuctionWorth(e)
                    if ah then dis = dis + ah else worth = worth + (e.v or 0) * (e.a or 1) end
                end
            end
        end
        local function Out(s) return " |cffaaaaaaout|r " .. s end
        return n .. L("Money in") .. Money(mIn) .. Out(Money(mOut)) .. L("Items in") .. Group(items) .. (itemsOut > 0 and Out(Group(itemsOut)) or "")
            .. L("Worth (vendor)") .. Money(worth) .. (dis > 0 and (L("Disenchant (AH)") .. Money(dis)) or "")
            .. L("Total in") .. Money(mIn + worth + dis)
    elseif state.tab == "XP" then
        local xp, rested, group, rep = 0, 0, 0, 0
        for _, e in ipairs(rows) do
            if e.k == "xp" then
                xp, rested, group = xp + (e.a or 0), rested + (e.rb or 0), group + (e.gb or 0)
            else rep = rep + (e.a or 0) end
        end
        local text = n .. L("Experience") .. Group(xp) .. L("of it rested") .. Group(rested) .. L("group") .. Group(group)
            .. L("Reputation") .. Group(rep)
        -- this character's rested experience used since the new tracking began
        local life = ns.Ledger.Lifetime(state.char ~= "ALL" and state.char or ns.PlayerFull())
        if life and (life.rested or 0) > 0 then
            text = text .. L("Rested used since " .. date("%Y-%m-%d", life.since)) .. Group(life.rested)
        end
        return text
    end
    local count = {}
    for _, e in ipairs(rows) do local k = KindOf(e) count[k] = (count[k] or 0) + 1 end
    local parts = {}
    for _, k in ipairs({ "kill", "xp", "money", "loot", "quest", "rep", "cur", "death", "level", "prof", "wskill", "roll", "ml", "flight" }) do
        if count[k] then parts[#parts + 1] = "|cffaaaaaa" .. KIND[k] .. "|r " .. count[k] end
    end
    return n .. "   " .. table.concat(parts, "   ")
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local DrawRows
-- opened from MMT Live Statistics: the running session
function Next.ShowSession() state.period, state.char, state.src, state.offset = "session", "ALL", "ALL", 0 Next.Open("stats", "livefeed") end
local function Redraw()
    if not (page and page:IsVisible()) then return end
    for _, b in ipairs(page.tabs) do b.Refresh() end
    do
        local T, members, events, waiting = ns.Ledger.team, 0, 0, false
        for _, m in pairs(T.members) do
            members, events = members + 1, events + m.count
            if m.got < m.n then waiting = true end
        end
        page.teamBtn.label:SetText(not T.at and "Request team data"
            or (members == 0 and "Requesting...")
            or ("Team data: %d%s"):format(members, waiting and "..." or ""))
    end
    page.fRarity:SetShown(state.tab == "ITEMS")
    for _, d in ipairs({ page.period, page.fSrc, page.fKind, page.fChar, page.fRarity }) do d.Refresh() end
    local cols = COLS[state.tab]
    for i = 1, MAX_COLS do
        local h, col = page.head[i], cols[i]
        h:ClearAllPoints()
        if col then
            h:SetPoint("TOPLEFT", page.table, "TOPLEFT", col[2] + 4, 0)
            h:SetWidth(col[3]) h:SetJustifyH(col[4] or "LEFT") h:SetText(col[1])
        else h:SetText("") end
    end
    DrawRows()
end

-- the visible rows only (scrolling)
function DrawRows()
    if not (page and page:IsVisible()) then return end
    local cols = COLS[state.tab]
    local rows = Rows()
    state.offset = math.max(0, math.min(state.offset, #rows - ROWS))
    -- the columns' places: only when the tab changed
    if page.layout ~= state.tab then
        page.layout = state.tab
        for _, row in ipairs(page.rows) do
            for i = 1, MAX_COLS do
                local fs, col = row.cells[i], cols[i]
                fs:ClearAllPoints()
                if col then
                    fs:SetPoint("LEFT", row, "LEFT", col[2] + 4, 0)
                    fs:SetWidth(col[3]) fs:SetJustifyH(col[4] or "LEFT")
                    fs:Show()
                else fs:Hide() end
                fs.shown = nil
            end
        end
    end
    -- the texts: only those that changed
    for r, row in ipairs(page.rows) do
        local e = rows[r + state.offset]
        row.e = e
        local cells = e and Cells(e) or {}
        for i = 1, #cols do
            local fs, text = row.cells[i], cells[i] or ""
            if fs.shown ~= text then fs.shown = text fs:SetText(text) end
        end
    end
    page.up:SetShown(state.offset > 0)
    page.down:SetShown(state.offset + ROWS < #rows)
    if not cache.totals then cache.totals = Totals(rows) end
    page.total:SetText(cache.totals)
    page.count:SetText(#rows > ROWS and Grey(("%d-%d of %d"):format(state.offset + 1, math.min(#rows, state.offset + ROWS), #rows)) or "")
end
local redrawSoon = ns.Coalesce(Redraw, 0.5)

-- the wheel's steps of one frame drawn once
local scrollPending
local function Scroll(delta)
    local offset = math.max(0, state.offset - delta * 3)
    if cache.rows then offset = math.min(offset, math.max(0, #cache.rows - ROWS)) end
    if offset == state.offset then return end
    state.offset = offset
    if scrollPending then return end
    scrollPending = true
    C_Timer.After(0, function() scrollPending = false DrawRows() end)
end

local function Tooltip(row)
    local e = row.e
    if not e then return end
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    if e.k == "loot" and e.s then
        GameTooltip:SetHyperlink(ns.Ledger.ItemString(e.s, e.n))
    else
        GameTooltip:SetText((KIND[e.k] or e.k) .. ": " .. SourceText(e))
    end
    GameTooltip:AddLine(date("%Y-%m-%d %H:%M:%S", e.t), 1, 1, 1)
    local zone = ZoneOf(e)
    GameTooltip:AddLine(("%s, level %s%s"):format(ns.ShownName(e.c or "?"), tostring(e.lv or "?"), zone and (" - " .. zone) or ""), 0.8, 0.8, 0.8)
    local GROUP = { s = "Solo", t = "With team members", p = "In a group with others" }
    if e.im then GameTooltip:AddLine("Imported from the old statistics" .. (e.d == "day total" and ": what the whole day adds up to besides the single rows." or "."), 0.6, 0.6, 0.6, true) end
    if e.g and GROUP[e.g] then GameTooltip:AddLine(GROUP[e.g], 0.6, 0.6, 0.6) end
    if e.from then GameTooltip:AddLine("Team data from " .. ns.Ledger.AccountName(e.acct) .. " (this session only)", 0.6, 0.6, 0.6) end
    if e.m then
        GameTooltip:AddLine((e.d == "posted" and "Deposit: " or e.m < 0 and "Paid: " or "Sold for: ") .. Money(math.abs(e.m)), 1, 1, 1)
    end
    local ah, each = AuctionWorth(e)
    if ah then
        GameTooltip:AddLine("Auction price: " .. Money(ah) .. ((e.a or 1) > 1 and (" (" .. e.a .. " x " .. Money(each) .. ")") or ""), 1, 1, 1)
        if (e.ah or 0) <= 0 then GameTooltip:AddLine("Today's price: none was known when it was disenchanted.", 0.6, 0.6, 0.6, true) end
    end
    if e.p and e.k == "roll" then
        GameTooltip:AddLine((e.d == "won" and "Won" or "Won by: " .. PartnerText(e)), 1, 1, 1)
    elseif e.p and e.k == "ml" then
        GameTooltip:AddLine("To: " .. PartnerText(e), 1, 1, 1)
    elseif e.p and e.k ~= "death" then
        GameTooltip:AddLine((e.d == "sent" or e.d == "given") and "To: " .. PartnerText(e) or (e.d == "trade" and "With: " or "From: ") .. PartnerText(e), 1, 1, 1)
        if e.tm then GameTooltip:AddLine("Between your own characters: not income.", 0.6, 0.6, 0.6, true) end
    end
    if e.qi then
        local title = e.qi > 0 and C_QuestLog and C_QuestLog.GetTitleForQuestID and ns.Safe(C_QuestLog.GetTitleForQuestID, e.qi)
        GameTooltip:AddLine("Quest item" .. (title and (": " .. title) or (e.qi > 0 and (" (quest " .. e.qi .. ")") or "")), 1, 0.82, 0)
    end
    if e.k == "death" then
        GameTooltip:AddLine("Killed by: " .. (e.n or e.st == "fall" and "falling" or "unknown (no enemy targeting you)"), 1, 1, 1)
        if e.d then GameTooltip:AddLine("Back to life: " .. e.d .. (e.p and (" by " .. (PartnerText(e) or e.p)) or ""), 1, 1, 1) end
        if e.dur then GameTooltip:AddLine(("Dead for: %dm %02ds"):format(math.floor(e.dur / 60), e.dur % 60), 1, 1, 1) end
        if e.dl then GameTooltip:AddLine("Durability lost: " .. e.dl .. "%", 1, 1, 1) end
    end
    if e.r and e.k == "quest" then GameTooltip:AddLine("Rewards: " .. e.r:gsub("|", " "):gsub("  +", " "), 0.8, 0.8, 0.8, true) end
    if e.i and not e.from then   -- (a team event's run is in its own data)
        for _, run in ipairs(ns.Ledger.Runs()) do
            if run.id == e.i then GameTooltip:AddLine("In the instance run: " .. tostring(run.n), A[1], A[2], A[3]) break end
        end
    end
    if e.s and e.k ~= "loot" and e.k ~= "prof" and e.k ~= "wskill" and e.k ~= "level" then GameTooltip:AddLine("Source ID: " .. tostring(e.s), 0.6, 0.6, 0.6) end
    GameTooltip:Show()
end

Next.AddTab("stats", { key = "livefeed", title = "Live Feed", figures = true, build = function(body)
    page = body
    body.mmtNoSearch = true
    body.tabs = { Next.Views(body, { { "ITEMS", "Items/Gold" }, { "XP", "XP/Reputation" }, { "ALL", "All events" } },
        function() return state.tab end, function(v)
            state.tab, state.src, state.kind, state.rarity, state.offset = v, "ALL", "ALL", "ALL", 0
            Redraw()
        end) }
    body.period = UI.Dropdown(body, 260, "Period", PeriodChoices, function() return state.period end,
        function(v) state.period, state.char, state.src, state.offset = v, "ALL", "ALL", 0 Redraw() end)
    body.period:SetPoint("TOPRIGHT", 0, -1)

    -- the team's data (today and yesterday), for this session only
    body.teamBtn = UI.Button(body, 150, "Request team data", function()
        ns.Ledger.RequestTeam()
        state.offset = 0
    end)
    body.teamBtn:SetPoint("RIGHT", body.period, "LEFT", -8, 0)
    body.teamBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Team data")
        GameTooltip:AddLine("The online team members send their tracking of today and yesterday, to see it all here. "
            .. "Kept for this session only: a reload or logout drops it again.", 1, 1, 1, true)
        local T = ns.Ledger.team
        if T.at then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Requested " .. date("%H:%M:%S", T.at), A[1], A[2], A[3])
            local any = false
            for key, m in pairs(T.members) do
                any = true
                GameTooltip:AddDoubleLine(ns.ShownName(key) .. Grey(" (" .. ns.Ledger.AccountName(m.acc) .. ")"),
                    ("%d events%s"):format(m.count, m.got < m.n and (" - part %d of %d"):format(m.got, m.n) or ""), 1, 1, 1, 0.8, 0.8, 0.8)
            end
            if not any then GameTooltip:AddLine("No answer yet.", 0.6, 0.6, 0.6) end
        end
        GameTooltip:Show()
    end)
    body.teamBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    UI.Tooltip(body.period, "Period", "This session (since the last login or /reload), today, or an earlier day. Kept for 60 days.")

    -- filters
    body.fSrc = UI.Dropdown(body, 190, "Source", SourceChoices, function() return state.src end,
        function(v) state.src, state.offset = v, 0 Redraw() end)
    body.fSrc:SetPoint("TOPLEFT", 0, -34)
    body.fKind = UI.Dropdown(body, 190, "Type", KindChoices, function() return state.kind end,
        function(v) state.kind, state.offset = v, 0 Redraw() end)
    body.fKind:SetPoint("LEFT", body.fSrc, "RIGHT", 8, 0)
    body.fChar = UI.Dropdown(body, 190, "Character", CharChoices, function() return state.char end,
        function(v) state.char, state.offset = v, 0 Redraw() end)
    body.fChar:SetPoint("LEFT", body.fKind, "RIGHT", 8, 0)
    body.fRarity = UI.Dropdown(body, 190, "Rarity", RarityChoices, function() return state.rarity end,
        function(v) state.rarity, state.offset = v, 0 Redraw() end)
    body.fRarity:SetPoint("LEFT", body.fChar, "RIGHT", 8, 0)
    UI.Tooltip(body.fSrc, "Source", "Where it came from, as the new tracking sees it (only the sources in this period are listed).")
    UI.Tooltip(body.fChar, "Character", "This account's characters, and the team's once their data was requested.")

    -- table
    local tbl = CreateFrame("Frame", nil, body)
    tbl:SetPoint("TOPLEFT", 0, -70)
    tbl:SetSize(W, ROW_H * (ROWS + 1))
    body.table = tbl
    body.head = {}
    for i = 1, MAX_COLS do
        local h = UI.Label(tbl, "", "GameFontNormalSmall")
        h:SetTextColor(A[1], A[2], A[3])
        h:SetWordWrap(false)
        body.head[i] = h
    end
    body.rows = {}
    for r = 1, ROWS do
        local row = CreateFrame("Button", nil, tbl)
        row:SetPoint("TOPLEFT", 0, -ROW_H * r + 3)
        row:SetSize(W, ROW_H)
        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, r % 2 == 0 and 0.03 or 0)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints() hl:SetColorTexture(1, 1, 1, 0.05)
        row.cells = {}
        for i = 1, MAX_COLS do
            local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetWordWrap(false)
            fs.mmtShowsReal = true   -- privacy names already (MMT's privacy filter skips it)
            row.cells[i] = fs
        end
        row:SetScript("OnEnter", Tooltip)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnClick", function(self)
            local e = self.e
            if e and e.k == "loot" and e.s and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
                local link = select(2, ns.Safe((C_Item and C_Item.GetItemInfo) or GetItemInfo, e.s))
                if link then ChatEdit_InsertLink(link) end
            end
        end)
        body.rows[r] = row
    end
    tbl:EnableMouseWheel(true)
    tbl:SetScript("OnMouseWheel", function(_, delta) Scroll(delta) end)
    body.up = UI.ScrollArrow(body, "UP", function() Scroll(1) end)
    body.up:SetPoint("BOTTOM", tbl, "TOP", 0, 1)
    body.down = UI.ScrollArrow(body, "DOWN", function() Scroll(-1) end)
    body.down:SetPoint("TOP", tbl, "BOTTOM", 0, -1)

    local sep = body:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(1, 1, 1, 0.12)
    sep:SetHeight(1)
    sep:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 0, -14) sep:SetPoint("TOPRIGHT", tbl, "BOTTOMRIGHT", 0, -14)
    body.total = UI.Label(body, "", "GameFontHighlightSmall")
    body.total:SetPoint("TOPLEFT", sep, "BOTTOMLEFT", 4, -6)
    body.total:SetPoint("TOPRIGHT", sep, "BOTTOMRIGHT", -4, -6)
    body.total:SetJustifyH("LEFT")
    body.total:SetWordWrap(false)
    body.count = UI.Label(body, "", "GameFontHighlightSmall")
    body.count:SetPoint("BOTTOMRIGHT", sep, "TOPRIGHT", -4, 2)   -- (above the line: the totals need all of it)

    body:SetScript("OnShow", function() Invalidate() Redraw() end)
end })

-- new events: redrawn twice a second at most, while the page is shown
ns.Ledger.Listen(function() Invalidate() if page and page:IsVisible() then redrawSoon() end end)
ns.Listen("LEDGER_TEAM", function() Invalidate() if page and page:IsVisible() then redrawSoon() end end)
