-- MMT next, Summon Me: the section with the rides on offer, and the small window that follows a
-- booked ride. What is known and sent: SummonNet.lua.
--   * Tab "Rides": everybody who offers a summon, with place and price; search, filters, and a click
--     on a column's title sorts by it. Nobody is put first, except your favorites if you want that. A click
--     on a ride closes this window and opens the small one.
--   * The small window: the chosen ride with "Request summon" (nothing is sent before that), then
--     each step until the driver is paid. No addon may put gold into a trade: the player types it.
--   * The summon button (off by default): a small icon on the screen that opens the list.

local _, ns = ...
local Next, S, UI = ns.Next, ns.Summon, ns.UI
local Kit = Next.Kit
local A = UI.ACCENT
local DB = S.DB
local GREEN, YELLOW, RED, GREY = "|cff66dd66", "|cffffcc33", "|cffff6666", "|cff999999"

local function Money(v) return v > 0 and ns.FormatMoney(v) or "free" end
local function Seen(at)
    local s = math.max(0, GetTime() - at)
    return s < 60 and "now" or ("%d min"):format(s / 60)
end

---------------------------------------------------------------------------
-- The small window
---------------------------------------------------------------------------
local LOOK = { font = "Friz Quadrata", size = 11, scale = 1, alpha = 0.9, align = "LEFT", sound = true, btnSize = 36, btnCount = true }
local function Look(key) local v = DB()[key] if v == nil then return LOOK[key] end return v end
local PAD, WIDTH = 10, 250
local Redraw
local f, pick, note, preview     -- pick: the offer looked at, before it is booked
local shutFor                    -- the ride whose window the player closed

local STEPS = { "Requested", "In the driver's group", "Summoned", "Arrived", "Paid" }
-- how many steps are done
local DONE = { asking = 0, waiting = 1, invited = 1, group = 2, summoning = 2, summon = 2, coming = 3, arrived = 4, paid = 5 }
local DECLINED = {
    busy = "The driver is busy right now.", full = "The driver's line is full.", closed = "The driver stopped offering rides.",
    price = "The driver asks more than what was shown, so MMT didn't accept.", hold = "The driver takes a break.",
    group = "The driver couldn't invite you: you are in a group.", invite = "The invite didn't work.",
}
-- text and the two buttons ({ text, click }) for how things are
local function State()
    local r = S.ride
    if preview then
        return { place = "Ratchet", zone = "The Barrens", name = "Monika Songspike", price = 20000 }, 3, "Example: accept the summon.", { "Accept summon" }, { "Cancel" }
    end
    if pick and not (r and not r.over) then
        local gone = true
        for _, o in ipairs(S.Offers()) do if o.key == pick.key then pick, gone = o, false end end
        local text = note or "Nothing is sent before you request it."
        if gone then text = YELLOW .. "This ride isn't offered any more.|r"
        elseif not note and pick.state == "busy" then text = "The driver is busy: you get a place in the line." end
        return pick, nil, text, not gone and { "Request summon", function()
            local ok, why = S.Book(pick)
            if ok then pick, note = nil, nil else note = YELLOW .. why .. "|r" end
        end } or nil, { "Back to the list", function() f:Hide() Next.Open("summon", "rides") end }
    end
    if not r then return end
    local done = DONE[r.state] or 0
    if r.over then
        local why = r.over == "done" and GREEN .. "Done. Have a good trip!|r"
            or r.over == "cancelled" and "You cancelled the ride."
            or r.over == "silent" and "No answer from the driver. The ride is cancelled."
            or r.over == "offline" and "The driver is offline."
            or r.over == "left" and "You are no longer in the driver's group. The ride is over."
            or DECLINED[r.reason] or "The driver declined."
        return r, done, r.over == "done" and why or YELLOW .. why .. "|r", { "Close", function() S.Close() f:Hide() end },
            r.over ~= "done" and { "Back to the list", function() S.Close() f:Hide() Next.Open("summon", "rides") end } or nil
    end
    local cancel = { "Cancel ride", S.Cancel }
    local st = r.state
    if st == "asking" then return r, done, "Asking the driver ...", nil, cancel
    elseif st == "waiting" then
        local text = r.line and ("You are number %d in line."):format(r.line) or "Accepted. The invite comes soon."
        if r.eta and r.eta >= 60 then text = text .. (" About %d min."):format(math.ceil(r.eta / 60)) end
        return r, done, text, nil, cancel
    elseif st == "invited" then
        return r, done, DB().invite and "The driver invites you ..." or "Accept the group invite.", nil, cancel
    elseif st == "group" then
        return r, done, r.failed and "The summon didn't work. The driver tries again." or "In the group. Wait for the summon.", nil, cancel
    elseif st == "summoning" then return r, done, "The summon is being cast ...", nil, cancel
    elseif st == "summon" then
        return r, done, InCombatLockdown() and YELLOW .. "Leave combat to accept the summon.|r" or GREEN .. "Your summon is here!|r", { "Accept summon", function()
            local ok, why = S.AcceptSummon()
            note = not ok and YELLOW .. why .. "|r" or nil
        end }, cancel
    elseif st == "coming" then return r, done, "On your way ..."
    elseif st == "arrived" then
        local unit, near = S.PayUnit()
        local left = math.max(0, r.price - (r.given or 0))
        local text = TradeFrame and TradeFrame:IsShown() and ("Type %s into the trade window and accept the trade."):format(Money(left))
            or not unit and "You arrived, but the driver isn't in your group."
            or not near and ("You arrived. Go to the driver to pay %s."):format(Money(left))
            or ("You arrived. Pay the driver %s."):format(Money(left))
        return r, done, text, unit and near and { "Open trade", function()
            local ok, why = S.OpenTrade()
            note = not ok and YELLOW .. why .. "|r" or nil
        end } or nil, { "Finish", S.Finish, "Ends the ride here, also when MMT didn't notice that you paid. You stay in the group." }
    end
    return r, done, GREEN .. "Paid. Thank you!|r", { "Leave group", function() S.Leave() S.Finish() end }, { "Close", S.Finish }
end

local function SavePoint()
    local point, _, rel, x, y = f:GetPoint()
    DB().point = { point, rel, math.floor(x + 0.5), math.floor(y + 0.5) }
end
local function Place()
    local p = type(DB().point) == "table" and DB().point or { "CENTER", "CENTER", 0, 160 }
    f:ClearAllPoints()
    f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end
local function Build()
    f = CreateFrame("Frame", "MMTSummonFrame", UIParent)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if not DB().locked then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() SavePoint() end)
    f:Hide()
    f.bg = UI.Fill(f, 0.05, 0.05, 0.06, 1)
    UI.Border(f, 0.22, 0.22, 0.24, 1)
    f.text = {}
    local function Text(r, g, b)
        local fs = UI.Label(f, "")
        fs:SetTextColor(r, g, b)
        fs:SetWidth(WIDTH - 2 * PAD)
        f.text[#f.text + 1] = fs
        return fs
    end
    f.title = Text(A[1], A[2], A[3])
    f.title:SetText("Summon Me")
    f.place, f.zone, f.driver, f.status = Text(1, 1, 1), Text(0.6, 0.6, 0.6), Text(0.85, 0.85, 0.85), Text(0.85, 0.85, 0.85)
    f.steps = {}
    for i, text in ipairs(STEPS) do
        local s = Text(1, 1, 1)
        s:SetText(text)
        s.dot = f:CreateTexture(nil, "ARTWORK")
        s.dot:SetSize(6, 6)
        f.steps[i] = s
    end
    local function Click(b) if b.click then b.click() Redraw() end end
    f.main, f.other = UI.Button(f, 10, "", Click), UI.Button(f, 10, "", Click)
    f.main.label:SetTextColor(A[1], A[2], A[3])
    f.close = UI.TextButton(f, "x", function()
        shutFor = S.ride and S.ride.id
        if S.ride and S.ride.over then S.Close() end
        pick, note, preview = nil, nil, nil
        f:Hide()
    end)
    UI.Tooltip(f.close, "Close", "A running ride goes on. The window comes back when you have to do something, or from the list of rides.")
    f.close:SetPoint("TOPRIGHT", -3, -3)
    Place()
end
local function Button(b, def)
    b:SetShown(def ~= nil)
    b.click = def and def[2]
    if not def then return end
    b.label:SetText(def[1])
    if def[3] then UI.Tooltip(b, def[1], def[3]) else b:SetScript("OnEnter", nil) end
end
function Redraw()
    if not f then return end
    local o, done, text, main, other = State()
    if not o then f:Hide() return end
    if note and not pick then text = note end
    local size, align = Look("size"), Look("align")
    for _, fs in ipairs(f.text) do ns.ApplyFont(fs, Look("font"), fs == f.place and size + 3 or size, "") fs:SetJustifyH(align) end
    for _, b in ipairs({ f.main, f.other }) do ns.ApplyFont(b.label, Look("font"), size, "") end
    f.bg:SetAlpha(Look("alpha"))
    f:SetScale(Look("scale"))
    f.place:SetText(o.place)
    f.zone:SetText(o.zone and o.zone ~= o.place and o.zone or "")
    f.driver:SetText(("%s, %s"):format(o.name, Money(o.price)))
    f.status:SetText(text)
    local y = -PAD
    local function Put(fs, gap, x)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", PAD + (x or 0), y)
        fs:SetWidth(WIDTH - 2 * PAD - (x or 0))
        y = y - math.max(size, fs:GetStringHeight() or size) - gap
    end
    Put(f.title, 6) Put(f.place, 2)
    f.zone:SetShown(f.zone:GetText() ~= "" and f.zone:GetText() ~= nil)
    if f.zone:IsShown() then Put(f.zone, 2) end
    Put(f.driver, 8)
    for i, s in ipairs(f.steps) do
        s:SetShown(done ~= nil) s.dot:SetShown(done ~= nil)
        if done then
            s:SetJustifyH("LEFT")
            local now = i == done + 1 and not (S.ride and S.ride.over)
            local c = i <= done and { 0.4, 0.87, 0.4 } or now and { 1, 1, 1 } or { 0.45, 0.45, 0.45 }
            s:SetTextColor(c[1], c[2], c[3])
            if now then c = A end
            s.dot:SetColorTexture(c[1], c[2], c[3], 1)
            s.dot:ClearAllPoints()
            s.dot:SetPoint("TOPLEFT", PAD + 2, y - size / 2 + 3)
            Put(s, 3, 16)
        end
    end
    if done then y = y - 5 end
    Put(f.status, 10)
    Button(f.main, main) Button(f.other, other)
    local each = main and other and (WIDTH - 2 * PAD - 6) / 2 or WIDTH - 2 * PAD
    f.main:SetSize(each, size + 11) f.other:SetSize(each, size + 11)
    f.main:ClearAllPoints() f.other:ClearAllPoints()
    f.main:SetPoint("TOPLEFT", PAD, y)
    f.other:SetPoint("TOPRIGHT", -PAD, y)
    f:SetSize(WIDTH, -y + ((main or other) and size + 11 + PAD or 0))
end
local function Show()
    if not f then Build() end
    f:Show()
    Redraw()
end
-- a ride of the list: its details, or the ride that is running
function S.Pick(offer)
    preview = nil
    local running = S.ride and not S.ride.over
    if not running then
        if S.ride then S.Close() end
        pick, note = offer, nil
        if offer and DB().oneClick then
            local ok, why = S.Book(offer)
            if ok then pick = nil else note = YELLOW .. why .. "|r" end
        end
    end
    shutFor = nil
    local w = Next.Window()
    if w then w:Hide() end
    Show()
end
local last
ns.Listen("SUMMON_RIDE", function(r)
    if not r then Redraw() return end
    preview = nil
    if not r.over then pick = nil end
    local state = r.over or r.state
    if state ~= last then
        last, note = state, nil
        if state == "summon" and Look("sound") and PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.READY_CHECK or 8960, "Master") end
        -- closed by the player: back only when there is something to do or to know
        local call = state == "summon" or state == "arrived" or state == "invited" and not DB().invite or (r.over and r.over ~= "cancelled" and r.over ~= "done")
        if call then shutFor = nil end
        if shutFor ~= r.id then Show() return end
    end
    Redraw()
end)
ns.Listen("SUMMON_OFFERS", function() if f and f:IsShown() and pick then Redraw() end end)
C_Timer.NewTicker(1, function() if f and f:IsShown() then Redraw() end end)

---------------------------------------------------------------------------
-- The tab "Rides"
---------------------------------------------------------------------------
-- does an offer fit what was typed: every word in place, zone, driver or service, or the start
-- of one of the place's short names ("bb", "uc")
function S.Fits(o, text)
    text = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return true end
    local p = S.PlaceInfo(o.place)
    local short = " " .. (p and p.words or ""):lower() .. " "
    if short:find(" " .. text .. " ", 1, true) then return true end
    local hay = (o.place .. " " .. (o.zone or "") .. " " .. o.name .. " " .. (o.service or "")):lower()
    for word in text:gmatch("%S+") do
        if not hay:find(word, 1, true) and not short:find(" " .. word, 1, true) then return false end
    end
    return true
end
local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12:0:0|t "
local RANK = { open = 0, busy = 1, paused = 2 }
local SORT = {
    place = function(o) return o.place:lower() end, zone = function(o) return (o.zone or ""):lower() end, price = function(o) return o.price end,
    name = function(o) return o.name:lower() end, state = function(o) return RANK[o.state] * 100 + o.queue end, at = function(o) return -o.at end,
}
-- the offers for a search, a zone ("" = all), show = "ALL" | "OPEN" (free now) | "FAV"; sorted, the
-- cheapest first among equals
function S.Filtered(text, zone, show, by, down)
    local out, get = {}, SORT[by] or SORT.price
    for _, o in ipairs(S.Offers()) do
        if (zone == "" or o.zone == zone) and (show == "ALL" or show == "OPEN" and o.state == "open" or show == "FAV" and S.IsFavorite(o.key)) and S.Fits(o, text) then out[#out + 1] = o end
    end
    local fav = {}
    if DB().favTop then for _, o in ipairs(out) do fav[o] = S.IsFavorite(o.key) end end
    table.sort(out, function(a, b)
        if fav[a] ~= fav[b] then return fav[a] end
        local x, y = get(a), get(b)
        if x ~= y then if down then return x > y end return x < y end
        if a.price ~= b.price then return a.price < b.price end
        return a.key < b.key
    end)
    return out
end
local function StateText(o)
    if o.state == "paused" then return GREY .. "paused|r" end
    if o.queue > 0 then return YELLOW .. o.queue .. " in line|r" end
    return o.state == "open" and GREEN .. "available|r" or YELLOW .. "busy|r"
end
local STATUS = {
    join = YELLOW .. "Connecting to the Wuber network ...|r",
}
local listBody     -- the tab's frame, once built
local function StatusText()
    local st = S.Status()
    if st == "wait" then return YELLOW .. (IsInInstance() and "Rides can't be listed inside an instance." or "This character isn't listening right now.") .. "|r" end
    return STATUS[st] or GREEN .. "Connected|r"
end

Next.AddSection({ key = "summon", title = "Summon Me", tabs = {}, before = "alerts" })
Next.AddTab("summon", { key = "rides", title = "Rides", figures = true, sync = false,
    desc = "Warlocks of the Wuber network who sell a summon right now. Click a ride to book it.", build = function(b)
    local search, zone, show, by, down = "", "", "ALL", "price", false
    local live = CreateFrame("Frame", nil, b)
    live:SetAllPoints()
    local list, status, empty
    local function Render()
        local rows = S.Filtered(search, zone, show, by, down)
        list:Render(rows)
        local all = #S.Offers()
        status:SetText(StatusText() .. GREY .. ("   %d of %d rides|r"):format(#rows, all) .. (S.ride and not S.ride.over and "   " .. YELLOW .. "You have a ride: click any row to see it.|r" or ""))
        empty:SetShown(#rows == 0)
        empty:SetText(all > 0 and show == "FAV" and "None of your favorites offers a ride right now. A driver becomes one after a few rides, or right-click a ride."
            or all > 0 and "No ride fits the search and the filters." or S.Status() == "on" and "Nobody offers a summon right now. New rides show up by themselves."
            or "The rides show up here once MMT is connected. That takes a few seconds.")
    end
    local box = UI.EditBox(live, 250, "Search place, zone or driver")
    box:SetPoint("TOPLEFT", 0, 0)
    box:HookScript("OnTextChanged", function(self) search = self:GetText() or "" if list then list.offset = 0 Render() end end)
    local zones = UI.Dropdown(live, 200, "Zone", function()
        local n, out = {}, { { value = "", text = "All" } }
        for _, o in ipairs(S.Offers()) do if o.zone then n[o.zone] = (n[o.zone] or 0) + 1 end end
        if zone ~= "" then n[zone] = n[zone] or 0 end
        local names = {}
        for name in pairs(n) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do out[#out + 1] = { value = name, text = ("%s (%d)"):format(name, n[name]) } end
        return out
    end, function() return zone end, function(v) zone = v list.offset = 0 Render() end)
    zones:SetPoint("LEFT", box, "RIGHT", 8, 0)
    local avail = UI.Dropdown(live, 180, "Show", { { value = "ALL", text = "All rides" }, { value = "OPEN", text = "Available now" }, { value = "FAV", text = "Favorites" } },
        function() return show end, function(v) show = v list.offset = 0 Render() end)
    avail:SetPoint("LEFT", zones, "RIGHT", 8, 0)
    local again = UI.Button(live, 90, "Refresh", function() S.Refresh() end)
    again:SetPoint("TOPRIGHT", 0, 0)
    UI.Tooltip(again, "Refresh", "Asks one of the drivers for the newest list. MMT does that by itself every minute while this tab is open.")

    -- the table
    local W = Kit.WIDTH
    local COLS = { { "place", "Place", 0, 0.23 }, { "zone", "Zone", 0.23, 0.20 }, { "price", "Price", 0.43, 0.13 }, { "name", "Driver", 0.57, 0.23 },
        { "state", "Status", 0.80, 0.11 }, { "at", "Seen", 0.91, 0.09 } }
    local heads = {}
    local function Heads()
        for _, h in ipairs(heads) do
            h.label:SetText(h.title .. (h.key == by and (down and " -" or " +") or ""))
            local on = h.key == by
            h.label:SetTextColor(on and A[1] or 0.6, on and A[2] or 0.6, on and A[3] or 0.6)
        end
    end
    for i, c in ipairs(COLS) do
        local h = CreateFrame("Button", nil, live)
        h:SetSize(W * c[4], 18)
        h:SetPoint("TOPLEFT", W * c[3], -34)
        h.key, h.title = c[1], c[2]
        h.label = UI.Label(h, "")
        h.label:SetPoint("LEFT", 8, 0)
        h:SetScript("OnClick", function(self)
            if by == self.key then down = not down else by, down = self.key, false end
            Heads() Render()
        end)
        heads[i] = h
    end
    Heads()
    local ROWS, ROW_H = 20, 24
    list = Kit.List(live, W, ROWS, ROW_H, function(parent, i)
        local row = CreateFrame("Button", nil, parent)
        ns.ConfigHelpers.RowBackground(row, i)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.07)
        for n, c in ipairs(COLS) do
            local fs = UI.Label(row, "")
            fs:SetPoint("LEFT", W * c[3] + 8, 0)
            fs:SetWidth(W * c[4] - 12)
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            row[n] = fs
        end
        row[2]:SetTextColor(0.7, 0.7, 0.7)
        row[6]:SetTextColor(0.6, 0.6, 0.6)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            GameTooltip:Hide()
            if button == "RightButton" then S.SetFavorite(self.offer, not S.IsFavorite(self.offer.key)) else S.Pick(self.offer) end
        end)
        row:SetScript("OnEnter", function(self)
            local o = self.offer
            if not o then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(o.place)
            if o.zone and o.zone ~= o.place then GameTooltip:AddLine(o.zone, 0.6, 0.6, 0.6) end
            GameTooltip:AddLine(o.name .. (o.service and " (" .. o.service .. ")" or ""), 1, 1, 1)
            GameTooltip:AddLine(Money(o.price) .. ", " .. StateText(o), 1, 1, 1)
            local n, at = S.Rides(o.key)
            if n > 0 then GameTooltip:AddLine(("%d ride%s with this driver, the last one %s."):format(n, n == 1 and "" or "s", ns.Ago(at)), 1, 1, 1) end
            GameTooltip:AddLine("Right-click: " .. (S.IsFavorite(o.key) and "no favorite any more" or "make it a favorite"), A[1], A[2], A[3])
            GameTooltip:AddLine(o.told and "Heard from another driver." or "Heard from the driver.", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return row
    end, function(row, o)
        row.offer = o
        row[1]:SetText(o.place) row[2]:SetText(o.zone or "") row[3]:SetText(Money(o.price))
        row[4]:SetText((S.IsFavorite(o.key) and STAR or "") .. o.name .. (o.service and GREY .. " (" .. o.service .. ")|r" or "")) row[5]:SetText(StateText(o)) row[6]:SetText(Seen(o.at))
    end)
    list:SetPoint("TOPLEFT", 0, -56)
    empty = UI.Label(live, "")
    empty:SetPoint("TOPLEFT", 8, -66)
    empty:SetTextColor(0.55, 0.55, 0.55)
    status = UI.Label(live, "")
    status:SetPoint("TOPLEFT", 0, -56 - ROWS * ROW_H - 18)

    -- instead of it: switched off, or another addon in the way
    local off = CreateFrame("Frame", nil, b)
    off:SetAllPoints()
    local tile, c = Kit.GroupTile(off, { title = "Summon Me", icon = "Interface\\Icons\\Spell_Shadow_Twilight", w = Kit.TileW(1) })
    c:Note("Lists Warlocks who sell summons, and books one for you: the request, the invite, the summon and the payment, step by step. It works without the addon Wuber.")
    c:Note("For this MMT joins the hidden chat channel of the Wuber network, run by other players. They see the name of this character when it asks for the list or books a ride. MMT only asks for rides, it never offers any. It can't check who the drivers are, so look at the price before you pay.")
    local why = UI.Label(tile, "")
    why:SetWidth(Kit.TileW(1) - 2 * Kit.PAD)
    why:SetJustifyH("LEFT")
    local on = UI.Button(tile, 160, "Switch on", function() DB().on = true S.Tick() ns.Refresh() end)
    c:Add(on, 28) 
    why:SetPoint("LEFT", on, "LEFT", 0, 0)
    tile:Fit()

    local function Draw()
        local blocked, active = S.Blocked(), S.On()
        live:SetShown(active and not blocked)
        off:SetShown(not active or blocked ~= nil)
        on:SetShown(not blocked)
        why:SetText(blocked and YELLOW .. ("%s is running on this character. Both would answer the same messages, so MMT stays out of its way: use %s, or switch it off and /reload.|r"):format(blocked, blocked) or "")
        if active and not blocked then Render() end
    end
    b.OnRefresh = Draw
    listBody = b
    b:HookScript("OnShow", function() S.SetOpen(true) end)
    b:HookScript("OnHide", function() S.SetOpen(false) end)
    if b:IsVisible() then S.SetOpen(true) end
    ns.Listen("SUMMON_OFFERS", function() if b:IsVisible() then Draw() end end)
    C_Timer.NewTicker(5, function() if b:IsVisible() then Draw() end end)
end })

---------------------------------------------------------------------------
-- The summon button: a click opens the list (or closes it), a right-click the settings
---------------------------------------------------------------------------
local BTN = "summonbutton"
local btn
ns.TeamWindow(BTN, "Summon button")
local function PlaceButton()
    local p = type(DB().btnPoint) == "table" and DB().btnPoint or { "CENTER", "CENTER", 260, 0 }
    btn:ClearAllPoints()
    btn:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end
local function SaveButton()
    local point, _, rel, x, y = btn:GetPoint()
    DB().btnPoint = { point, rel, math.floor(x + 0.5), math.floor(y + 0.5) }
end
local function BuildButton()
    btn = CreateFrame("Button", "MMTSummonButton", UIParent)
    btn:SetFrameStrata("MEDIUM")
    btn:SetClampedToScreen(true)
    btn:SetMovable(true)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexture("Interface\\Icons\\Spell_Shadow_Twilight")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn.icon = icon
    UI.Border(btn, 0.22, 0.22, 0.24, 1)
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.15)
    btn.count = btn:CreateFontString(nil, "OVERLAY")
    btn.count:SetPoint("BOTTOMRIGHT", -2, 2)
    btn:SetScript("OnDragStart", function(self) if not DB().btnLocked then GameTooltip:Hide() self:StartMoving() end end)
    btn:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() SaveButton() end)
    btn:SetScript("OnClick", function(_, button)
        GameTooltip:Hide()
        if button == "RightButton" then Next.Open("summon", "settings")
        elseif listBody and listBody:IsVisible() then Next.Window():Hide()
        else Next.Open("summon", "rides") end
    end)
    btn:SetScript("OnEnter", function(self)
        local blocked = S.Blocked()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Summon Me")
        GameTooltip:AddLine(blocked and blocked .. " is running: MMT does nothing here." or not S.On() and "Switched off. The list has a button to switch it on."
            or ("%d rides"):format(#S.Offers()), 1, 1, 1, true)
        GameTooltip:AddLine("Click: list of rides", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Right-click: settings", 0.6, 0.6, 0.6)
        if not DB().btnLocked then GameTooltip:AddLine("Drag: move", 0.6, 0.6, 0.6) end
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    btn:Hide()
    PlaceButton()
end
local function DrawButton()
    if not ns.ready or not MMTDB then return end
    local show = Look("btn") and ns.ShowHere(BTN) or false
    if not btn then if not show then return end BuildButton() end
    btn:SetShown(show)
    if not show then return end
    local size, active = Look("btnSize"), S.On() and not S.Blocked()
    btn:SetSize(size, size)
    btn.icon:SetDesaturated(not active)
    ns.ApplyFont(btn.count, Look("font"), math.max(8, math.floor(size / 3 + 0.5)), "OUTLINE")
    local n = active and #S.Offers() or 0
    btn.count:SetText(Look("btnCount") and n > 0 and n or "")
end
S.DrawButton = DrawButton
ns.Listen("SUMMON_OFFERS", DrawButton)
ns.Listen("LEAD_CHANGED", DrawButton)
ns.OnLogin(DrawButton)
ns.OnRefresh(DrawButton)
C_Timer.NewTicker(10, function() if btn and btn:IsShown() then DrawButton() end end)   -- (offers run out without a message)

---------------------------------------------------------------------------
-- The tab "Settings"
---------------------------------------------------------------------------
Next.AddTab("summon", { key = "settings", title = "Settings", sync = false, desc = "For all characters of this account.", build = function(b)
    local w = Kit.TileW(2)
    local function Bind(key, after)
        return function() return Look(key) end, function(v) DB()[key] = v if after then after(v) end Redraw() DrawButton() end
    end
    local t, c = Kit.GroupTile(b, { title = "Network", icon = "Interface\\Icons\\Spell_Shadow_Twilight", w = w })
    local get, set = Bind("on", function() S.Tick() end)
    c:Check("Use the Wuber network", function() return S.On() end, set, "Joins the network's hidden chat channel to hear who sells summons. Works without the addon Wuber. MMT only asks for rides, it never offers any.")
    c:Depends(get)
    get, set = Bind("listen", function() S.Tick() end)
    c:Option({ label = "Listen", tip = "Who keeps the list of rides up to date. With the tab \"Rides\" open or a ride booked a character always listens.", choice = { get = get, set = set, list = {
        { value = "LEADER", text = "Leader, or alone" }, { value = "ALWAYS", text = "Every character" }, { value = "OPEN", text = "Only with the list open" } } } })
    get, set = Bind("share")
    c:Check("Share the list with the team", get, set, "Whoever opens the list or logs in gets it from the team member who knows the most rides. Goes through MMT's team messages, not through the network.")
    c:Depends()
    c:Status(function()
        local blocked = S.Blocked()
        return blocked and YELLOW .. blocked .. " is running: MMT does nothing here.|r" or not S.On() and GREY .. "Switched off|r" or StatusText() .. GREY .. ("   %d rides|r"):format(#S.Offers())
    end)

    local t2, r = Kit.GroupTile(b, { title = "Booking", icon = "Interface\\Icons\\INV_Misc_GroupLooking", w = w })
    get, set = Bind("oneClick")
    r:Check("Book with one click", get, set, "A click on a ride requests it right away. Off: the small window shows the ride first, with a button to request it.")
    get, set = Bind("invite")
    r:Check("Accept the driver's invite", get, set, "Only the invite of the driver you booked.")
    get, set = Bind("summon")
    r:Check("Accept the summon", get, set, "Right when it comes, only for a booked ride. Never in combat.")
    get, set = Bind("sound")
    r:Check("Sound when the summon is there", get, set)
    r:Note("You pay by trade when you arrived. Addons can't fill in gold, so you type the amount yourself.")

    local t4, v = Kit.GroupTile(b, { title = "Favorites", icon = "Interface\\Icons\\INV_Misc_Note_02", x = Kit.TileX(2, 2), w = w })
    get, set = Bind("favorites")
    local nget, nset = Bind("favAfter")
    v:Option({ label = "Favorite after (rides)", tip = "A driver you rode with this often gets a star, and the list can show only those. Counted for this account. A right-click on a ride makes its driver a favorite, or takes that back.",
        get = get, set = set, number = { get = nget, set = nset, min = 1, max = 20, slider = false } })
    get, set = Bind("favTop")
    v:Check("Favorites on top of the list", get, set, "Off: they are sorted like everybody else.")
    v:Status(function()
        local n, all = 0, 0
        for key, r in pairs(DB().rides) do all = all + (r.n > 0 and 1 or 0) if S.IsFavorite(key) then n = n + 1 end end
        return GREY .. ("%d favorite%s, rode with %d driver%s|r"):format(n, n == 1 and "" or "s", all, all == 1 and "" or "s")
    end)

    local t3, l = Kit.GroupTile(b, { title = "Status window", icon = "Interface\\Icons\\INV_Misc_Gear_01", x = Kit.TileX(2, 2), w = w })
    get, set = Bind("font")
    l:Option({ label = "Font", choice = { get = get, set = set, list = function()
        local out = {}
        for _, font in ipairs(ns.fonts) do out[#out + 1] = { value = font.name, text = font.name } end
        return out
    end } })
    get, set = Bind("size")
    l:Option({ label = "Font size", number = { get = get, set = set, min = 8, max = 16 } })
    get, set = Bind("align")
    l:Option({ label = "Text", choice = { get = get, set = set, list = { { value = "LEFT", text = "Left" }, { value = "CENTER", text = "Center" }, { value = "RIGHT", text = "Right" } } } })
    get, set = Bind("scale")
    l:Option({ label = "Scale", number = { get = get, set = set, min = 0.6, max = 1.8, step = 0.05 } })
    get, set = Bind("alpha")
    l:Option({ label = "Background", number = { get = get, set = set, min = 0, max = 1, step = 0.05 } })
    get, set = Bind("locked")
    l:Check("Lock its position", get, set, "Unlocked, drag the window to move it.")
    l:Option({ label = "Show an example", tip = "To see the look and to place the window.", button = { text = "Show / hide", width = 90, onClick = function()
        if S.ride or pick then return end
        preview = not (preview and f and f:IsShown()) or nil
        if preview then Show() elseif f then f:Hide() end
    end } })
    l:Option({ label = "Position", button = { text = "Reset", width = 90, onClick = function() DB().point = nil if f then Place() end end } })
    b:HookScript("OnHide", function() if preview then preview = nil if f then f:Hide() end end end)

    local t5, q = Kit.GroupTile(b, { title = "Summon button", icon = "Interface\\Icons\\Spell_Shadow_Twilight", w = w })
    get, set = Bind("btn")
    q:Check("Show the button", get, set, "A small icon on the screen: a click opens the list of rides, another one closes it. A right-click opens these settings.")
    q:Depends(get)
    get, set = ns.TeamWindowOpt(BTN)
    q:Option({ label = "Shown on", tip = "Team setting: like the other team windows (/mmt > FTL).", choice = { get = get, set = set, list = {
        { value = "DEFAULT", text = "Team setting" }, { value = "ALL", text = "Every client" }, { value = "LEAD", text = "Lead client only" } } } })
    get, set = Bind("btnSize")
    q:Option({ label = "Size", number = { get = get, set = set, min = 20, max = 80 } })
    get, set = Bind("btnCount")
    q:Check("Number of rides on it", get, set)
    get, set = Bind("btnLocked")
    q:Check("Lock its position", get, set, "Unlocked, drag the button to move it.")
    q:Option({ label = "Position", button = { text = "Reset", width = 90, onClick = function() DB().btnPoint = nil if btn then PlaceButton() end end } })
    q:Depends()
    Kit.Stack({ { t, t2, t5 }, { t4, t3 } })
end })

ns.OnLogin(function()
    if not ns.HUFMover then return end
    ns.HUFMover("nextsummon", "Summon Me", function() if not f then Build() end return f end, SavePoint, nil, nil,
        function() return DB().point end, function(v) if type(v) == "table" and type(v[1]) == "string" then DB().point = v if f then Place() end end end,
        function(on) if on and not (S.ride or pick) then preview = true Show() elseif not on and preview then preview = nil if f then f:Hide() end end end)
    ns.HUFMover(BTN, "Summon button", function() if not btn then BuildButton() end return btn end, SaveButton, function() return Look("btn") and true or false end, nil,
        function() return DB().btnPoint end, function(v) if type(v) == "table" and type(v[1]) == "string" then DB().btnPoint = v if btn then PlaceButton() end end end)
end)
