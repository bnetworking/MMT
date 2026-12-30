-- MMT next: Team Inventory, what is seen of it (the data: Inventory.lua).
--   * Tooltip: hovering over an item shows how many of it every character has:
--         Name    x | y (z total) | g        x bags, y bank ("?": never seen), z both, g guild bank
--     always the active profile's team; the other characters of all accounts only when they have one
--     (the guild bank doesn't count), with their account: "WoW3: Name"
--   * Comparison: the key (MMT_TEAM_INVENTORY) shows what each team member wears in the hovered
--     item's slot, as real item tooltips, with the stat changes. Taken over from the module Item
--     Compare, which keeps its own key and works as before.
--   * The tab "Team Inventory" of "My Team"

local _, ns = ...
local Next, Inv, UI = ns.Next, ns.Inventory, ns.UI
local Kit = Next.Kit
local S = Inv.Settings

BINDING_NAME_MMT_TEAM_INVENTORY = "Team Inventory: compare the hovered item with what the team wears"
local ACTION = "MMT_TEAM_INVENTORY"

---------------------------------------------------------------------------
-- Item counts in the tooltip
---------------------------------------------------------------------------
-- "x | y (z total) | g"; quiet: nothing there
function Inv.CountText(c)
    if not c.known then return "no data yet", true end
    local text = ("%s | %s (%d total)"):format(c.bags or "?", c.bank or "?", c.total)
    if S().guildBank and c.guildBank then text = text .. " | " .. c.guildBank end
    return text, c.total == 0
end
-- "WoW3: Name" for a character that isn't in the active team
function Inv.Label(c)
    local name = ns.ShownName(c.key)
    return not c.team and c.account and c.account .. ": " .. name or name
end
-- the rows of an item: { { name, text, class color, quiet }, ... }
function Inv.TooltipRows(item)
    local out = {}
    for _, c in ipairs(Inv.Counts(item)) do
        if c.team or (S().others and c.total > 0) then
            local text, quiet = Inv.CountText(c)
            out[#out + 1] = { Inv.Label(c), text, c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class], quiet }
        end
    end
    return out
end
local done = {}   -- [tooltip] = the item its rows were added for
local function AddCounts(tip, data)
    if not (ns.ready and ns.db and S().tooltip) or (tip ~= GameTooltip and tip ~= ItemRefTooltip) then return end
    local id = data and data.id
    if data == nil and tip.GetItem then id = Inv.ItemID((select(2, tip:GetItem()))) end   -- (a client without tooltip data)
    if ns.IsSecret(id) or type(id) ~= "number" or done[tip] == id then return end
    local rows = Inv.TooltipRows(id)
    if #rows == 0 then return end
    done[tip] = id
    tip:AddLine(" ")
    for _, r in ipairs(rows) do
        local c, v = r[3] or { r = 1, g = 1, b = 1 }, r[4] and 0.5 or 1
        tip:AddDoubleLine(r[1], r[2], c.r, c.g, c.b, v, v, v)
    end
end
for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
    if tip and tip.HookScript then tip:HookScript("OnTooltipCleared", function(self) done[self] = nil end) end
end
-- HUF has item counts of its own (HUF > Bags): both at once say it twice
function Inv.HUFCounts()
    local b = _G.HUF and type(_G.HUF.db) == "table" and _G.HUF.db.bags
    return type(b) == "table" and b.tooltipCounts and true or false
end

---------------------------------------------------------------------------
-- The comparison
---------------------------------------------------------------------------
-- equip location -> inventory slots
local SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
    INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
    INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
    INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
    INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16, 17 }, INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 },
    INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
    INVTYPE_RELIC = { 18 }, INVTYPE_TABARD = { 19 },
}
local SLOT_NAMES = { [11] = "Ring 1", [12] = "Ring 2", [13] = "Trinket 1", [14] = "Trinket 2",
    [16] = "Main Hand", [17] = "Off Hand" }

local active = false     -- key held (HOLD) or switched on (TOGGLE)
local shownLink
local tips, used = {}, 0

---------------------------------------------------------------------------
-- Tooltip pool (real item tooltips with a flat name header)
---------------------------------------------------------------------------
local function Tip(i)
    local t = tips[i]
    if t then return t end
    t = CreateFrame("GameTooltip", "MMTTeamItemTip" .. i, UIParent, "GameTooltipTemplate")
    t:SetFrameStrata("TOOLTIP")
    t:SetClampedToScreen(true)
    local h = CreateFrame("Frame", nil, t)
    h:SetHeight(18)
    h:SetPoint("BOTTOMLEFT", t, "TOPLEFT", 0, 1)
    h:SetPoint("BOTTOMRIGHT", t, "TOPRIGHT", 0, 1)
    UI.Fill(h, 0.05, 0.05, 0.06, 0.92)
    h.text = UI.Label(h, "")
    h.text:SetPoint("LEFT", 6, 0)
    h.text:SetPoint("RIGHT", -6, 0)
    h.text:SetJustifyH("LEFT")
    h.text:SetWordWrap(false)
    t.header = h
    tips[i] = t
    return t
end

local function HideAll()
    for _, t in ipairs(tips) do t:Hide() end
    used = 0
    shownLink = nil
end

---------------------------------------------------------------------------
-- Stats
---------------------------------------------------------------------------
local function Stats(link)
    if not link then return {} end
    local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
    return (fn and fn(link)) or {}
end

local function ItemLevel(link)
    if not link then return nil end
    local fn = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
    local lvl = fn and fn(link)
    if not lvl then lvl = select(4, ns.ItemInfo(link)) end
    return lvl
end

-- lines describing what changes if this member equips the hovered item
local function DeltaLines(hovered, equipped)
    local new, old = Stats(hovered), Stats(equipped)
    local keys, lines = {}, {}
    for k in pairs(new) do keys[k] = true end
    for k in pairs(old) do keys[k] = true end
    local sorted = {}
    for k in pairs(keys) do sorted[#sorted + 1] = k end
    table.sort(sorted, function(a, b) return (_G[a] or a) < (_G[b] or b) end)
    for _, k in ipairs(sorted) do
        local d = (new[k] or 0) - (old[k] or 0)
        if d ~= 0 then
            local label = _G[k] or k:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):lower()
            lines[#lines + 1] = { ("%+g %s"):format(math.floor(d * 10 + 0.5) / 10, label), d > 0 }
        end
    end
    local li, lo = ItemLevel(hovered), ItemLevel(equipped)
    if li and lo and li ~= lo then
        table.insert(lines, 1, { ("%+d item level"):format(li - lo), li > lo })
    end
    return lines
end

---------------------------------------------------------------------------
-- Building the comparison
---------------------------------------------------------------------------
local function HoveredLink()
    if not (GameTooltip and GameTooltip:IsShown()) then return nil end
    local link
    if TooltipUtil and TooltipUtil.GetDisplayedItem then
        local ok, _, l = pcall(TooltipUtil.GetDisplayedItem, GameTooltip)
        if ok then link = l end
    end
    if not link and GameTooltip.GetItem then
        local ok, _, l = pcall(GameTooltip.GetItem, GameTooltip)
        if ok then link = l end
    end
    if type(link) ~= "string" or ns.IsSecret(link) then return nil end
    return link
end

local function EquipLoc(link)
    local fn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if fn then
        local _, _, _, loc = fn(link)
        if loc then return loc end
    end
    return select(9, ns.ItemInfo(link))
end

-- entries: { key, slot, link (or nil), state = "item" | "empty" | "nodata", time }
local function Entries(slots)
    local cfg = S()
    local list = {}
    for _, key in ipairs(ns.SortedMembers()) do
        local isSelf = ns.IsSelf(key)
        if not isSelf or cfg.includeSelf then
            local items, at = Inv.Equipped(key)
            local online = ns.IsOnline(key)
            if items and (online or cfg.showStale) then
                for _, slot in ipairs(slots) do
                    local item
                    if isSelf then item = GetInventoryItemLink("player", slot)
                    else item = items[slot] and "item:" .. items[slot] or nil end
                    list[#list + 1] = { key = key, slot = slot, link = item, state = item and "item" or "empty",
                        time = (not online) and at or nil }
                end
            elseif not items and cfg.showStale then
                list[#list + 1] = { key = key, slot = slots[1], state = "nodata" }
            end
        end
    end
    return list
end

local function HeaderText(e, multi)
    local m = ns.db.team[e.key]
    local c = m and m.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[m.class]
    local name = ns.ShownName(e.key)
    if c then name = ("|cff%02x%02x%02x%s|r"):format(math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255), name) end
    local extra = {}
    if multi and SLOT_NAMES[e.slot] then extra[#extra + 1] = SLOT_NAMES[e.slot] end
    if e.time then extra[#extra + 1] = ns.Ago(e.time) end
    if #extra > 0 then name = name .. "  |cff888888" .. table.concat(extra, " · ") .. "|r" end
    return name
end

local function Render(link)
    local cfg = S()
    HideAll()
    local loc = EquipLoc(link)
    local slots = loc and SLOTS[loc]
    if not slots then return end
    local entries = Entries(slots)
    if #entries == 0 then return end
    shownLink = link

    for i, e in ipairs(entries) do
        local t = Tip(i)
        t:SetOwner(UIParent, "ANCHOR_NONE")
        t:SetScale(cfg.scale)
        if e.state == "item" then
            t:SetHyperlink(e.link)
            if cfg.showDelta then
                local lines = DeltaLines(link, e.link)
                if #lines > 0 then
                    t:AddLine(" ")
                    t:AddLine(("If %s equips the hovered item:"):format(ns.ShownName(e.key)), 0.6, 0.6, 0.6)
                    for _, l in ipairs(lines) do
                        if l[2] then t:AddLine(l[1], 0.3, 1, 0.3) else t:AddLine(l[1], 1, 0.35, 0.35) end
                    end
                end
            end
        elseif e.state == "empty" then
            t:ClearLines()
            t:AddLine("Nothing equipped", 0.6, 0.6, 0.6)
        else
            t:ClearLines()
            t:AddLine("No item data yet", 0.6, 0.6, 0.6)
            t:AddLine("Log in this character with MMT once.", 0.5, 0.5, 0.5, true)
        end
        t.header.text:SetText(HeaderText(e, #slots > 1))
        t:Show()
        used = i
    end

    -- layout: rows of cfg.perRow next to the hovered tooltip, on the side with room
    local first = tips[1]
    local rowWidth = 0
    for i = 1, math.min(used, cfg.perRow) do rowWidth = rowWidth + tips[i]:GetWidth() + 6 end
    local screenRight = UIParent:GetRight() * UIParent:GetEffectiveScale()
    -- start beyond the game's "Equipped" comparison tooltips (ShoppingTooltip1/2),
    -- they sit next to GameTooltip too
    local gs = GameTooltip:GetEffectiveScale()
    local tipLeft, tipRight = (GameTooltip:GetLeft() or 0) * gs, (GameTooltip:GetRight() or 0) * gs
    local edgeLeft, edgeRight = tipLeft, tipRight
    for _, s in ipairs({ ShoppingTooltip1, ShoppingTooltip2 }) do
        if s and s:IsShown() and s:GetLeft() then
            local ss = s:GetEffectiveScale()
            local sl, sr = s:GetLeft() * ss, s:GetRight() * ss
            if sl >= tipRight - 4 then edgeRight = math.max(edgeRight, sr)
            elseif sr <= tipLeft + 4 then edgeLeft = math.min(edgeLeft, sl) end
        end
    end
    local toRight = edgeRight + rowWidth * first:GetEffectiveScale() <= screenRight
    local fs = first:GetEffectiveScale()

    local rowStart, rowHeight = 1, 0
    for i = 1, used do
        local t = tips[i]
        t:ClearAllPoints()
        local col = (i - 1) % cfg.perRow
        if i == 1 then
            if toRight then t:SetPoint("TOPLEFT", GameTooltip, "TOPRIGHT", (edgeRight - tipRight) / fs + 6, -20)
            else t:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT", (edgeLeft - tipLeft) / fs - 6, -20) end
        elseif col == 0 then
            t:SetPoint(toRight and "TOPLEFT" or "TOPRIGHT", tips[rowStart], toRight and "TOPLEFT" or "TOPRIGHT", 0, -(rowHeight + 26))
            rowStart, rowHeight = i, 0
        elseif toRight then
            t:SetPoint("TOPLEFT", tips[i - 1], "TOPRIGHT", 6, 0)
        else
            t:SetPoint("TOPRIGHT", tips[i - 1], "TOPLEFT", -6, 0)
        end
        rowHeight = math.max(rowHeight, t:GetHeight())
    end
end

local function Update()
    if not (active) then HideAll() return end
    local link = HoveredLink()
    if not link then HideAll() return end
    Render(link)
end

---------------------------------------------------------------------------
-- Key binding (Bindings.xml calls this; keystate is "down" or "up")
---------------------------------------------------------------------------
function MMT_TeamInventoryKey(keystate)
    if not ns.ready then return end
    if S().mode == "TOGGLE" then
        if keystate == "down" then active = not active end
    else
        active = keystate == "down"
    end
    Update()
end

local function OnItemTooltip(tooltip, data)
    pcall(AddCounts, tooltip, data)
    if tooltip == GameTooltip and active then
        C_Timer.After(0, function() if HoveredLink() ~= shownLink then Update() end end)
    end
end
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnItemTooltip)
else
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
        if tip and tip.HookScript then tip:HookScript("OnTooltipSetItem", OnItemTooltip) end
    end
end
if GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnHide", function()
        C_Timer.After(0, function()
            if not GameTooltip:IsShown() then HideAll() end
        end)
    end)
end

-- the comparison tooltips can appear or move after we laid out -> lay out again
for _, s in ipairs({ ShoppingTooltip1, ShoppingTooltip2 }) do
    if s and s.HookScript then
        local function Relayout() if used > 0 then C_Timer.After(0, Update) end end
        s:HookScript("OnShow", Relayout)
        s:HookScript("OnHide", Relayout)
    end
end

-- item data arrives from the server -> redraw (tooltips fill in)
local redraw = false
ns.On("GET_ITEM_INFO_RECEIVED", function()
    if used == 0 or redraw then return end
    redraw = true
    C_Timer.After(0.2, function() redraw = false; if shownLink then Update() end end)
end)
Inv.Listen(function() if used > 0 then Update() end end)

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------
local function Bind(key, after) return Kit.Bind(S, key, after) end
Next.AddTab("team", { key = "inventory", title = "Team Inventory", sync = "inventory",
    desc = "What your characters wear, carry and have in the bank, shared with the team.", build = function(b)
    local w = Kit.TileW(2)
    local t, c = Kit.GroupTile(b, { title = "Item tooltip", icon = "Interface\\Icons\\INV_Misc_Note_01", w = w })
    local get, set = Bind("tooltip")
    c:Check("Show item counts in the tooltip", get, set, "Hovering over an item shows a line for every team member:\n\nbags | bank (total) | guild bank\n\nThe total is bags and bank. \"?\" is a bank that character didn't open yet. The guild bank is the one of its guild, once somebody looked into it.")
    c:Depends(get, true)
    get, set = Bind("others")
    c:Check("Also characters outside this team", get, set, "All other characters of every account, with the name of their account, but only if they have the item in their bags or bank. MMT knows a character once it was logged in with Team Inventory.")
    c:Depends()
    c:Status(function() return Inv.HUFCounts() and "|cffffcc33HUF shows item counts too: switch one of them off (HUF > Bags).|r" or "" end)

    local t2, k = Kit.GroupTile(b, { title = "Compare worn items", icon = "Interface\\Icons\\INV_Misc_Spyglass_02", w = w })
    k:Option({ label = "Key", tip = "Hover over an item and press it: you see what every team member wears in that slot. Click, then press the key. Right-click removes it.", key = ACTION })
    get, set = Bind("mode", function() active = false Update() end)
    k:Option({ label = "Key mode", choice = { get = get, set = set, list = { { value = "HOLD", text = "Show while held" }, { value = "TOGGLE", text = "Press for on / off" } } } })
    get, set = Bind("includeSelf")
    k:Check("Include your own character", get, set)
    get, set = Bind("showDelta")
    k:Check("Show stat changes", get, set, "Adds what changes if that character equips the hovered item: stats and item level.")
    get, set = Bind("showStale")
    k:Check("Include offline members", get, set, "Shows what they wore when last heard, with the age of that data.")
    get, set = Bind("scale")
    k:Option({ label = "Tooltip scale", number = { get = get, set = set, min = 0.5, max = 1.5, step = 0.05 } })
    get, set = Bind("perRow")
    k:Option({ label = "Tooltips per row", number = { get = get, set = set, min = 1, max = 8 } })

    local t3, d = Kit.GroupTile(b, { title = "Sharing", icon = "Interface\\Icons\\INV_Letter_15", x = Kit.TileX(2, 2), w = w })
    get, set = Bind("share", function(v) if v then Inv.ShareNow() end end)
    d:Check("Share this account's items with the team", get, set, "All characters of this account. Worn items right after a change, bags and bank from time to time. Only what changed is sent, never in combat.")
    d:Depends(get, true)
    get, set = Bind("every")
    d:Option({ label = "Send bag changes every (seconds)", number = { get = get, set = set, min = 10, max = 300, step = 10 } })
    d:Depends()
    get, set = Bind("guildBank")
    d:Check("Include the guild bank", get, set, "Reads all tabs this character may see when you open the guild bank, shares them with the team and shows the count in the tooltip.")

    local t4, l = Kit.GroupTile(b, { title = "Known items", icon = "Interface\\Icons\\INV_Chest_Chain", x = Kit.TileX(2, 2), w = w })
    l:Note("Bags and bank: used slots / all slots. Banks are read when you open them. Characters that no longer exist: delete them on the Dashboard (Total Gold).")
    local COLS = { { "Worn", 0.50 }, { "Bags", 0.65 }, { "Bank", 0.82 }, { "Updated", 1 } }
    local width = w - 2 * Kit.PAD
    local head = CreateFrame("Frame", nil, t4)
    head:SetSize(width, 16)
    local function Cells(row, color)
        for i, col in ipairs(COLS) do
            local fs = UI.Label(row, "")
            fs:SetPoint("RIGHT", row, "LEFT", math.floor(width * col[2]) - 6, 0)
            fs:SetJustifyH("RIGHT")
            if color then fs:SetText(col[1]) fs:SetTextColor(color[1], color[2], color[3]) end
            row[i] = fs
        end
    end
    Cells(head, Kit.ACCENT)
    l:Add(head, 18)
    local list = Kit.List(t4, width, 11, 20, function(parent, i)
        local row = CreateFrame("Frame", nil, parent)
        ns.ConfigHelpers.RowBackground(row, i)
        row.name = UI.Label(row, "")
        row.name:SetPoint("LEFT", 6, 0)
        row.name:SetWidth(math.floor(width * 0.40))
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        Cells(row)
        return row
    end, function(row, e)
        row.name:SetText(e[1])
        local color = e.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[e.class]
        if color then row.name:SetTextColor(color.r, color.g, color.b) else row.name:SetTextColor(1, 1, 1) end
        for i = 1, #COLS do row[i]:SetText(e[i + 1]) end
    end)
    l:Add(list, 11 * 20 + 4)
    l:Status(function()
        local names = {}
        for i, g in ipairs(Inv.GuildBanks()) do names[i] = g.name .. " (" .. ns.Ago(g.at) .. ")" end
        return "Guild bank: " .. (#names > 0 and table.concat(names, ", ") or "|cff999999not opened yet|r")
    end)
    l:Option({ label = "Everything again from the team", tip = "Not needed normally: changes come by themselves.", button = { text = "Request", width = 90, onClick = function()
        local n = Inv.Request()
        ns.Print(n > 0 and ("Asked %d team member%s for their items."):format(n, n == 1 and "" or "s") or "No other team member is online.")
    end } })
    b.OnRefresh = function()
        local rows = {}
        for _, e in ipairs(Inv.Characters()) do
            local n = { BAGS = "-", BANK = "-" }
            for where in pairs(n) do
                local used, all = Inv.Slots(e.key, where)
                if used then n[where] = used .. " / " .. all end
            end
            local worn = 0
            for _ in pairs(Inv.Equipped(e.key) or {}) do worn = worn + 1 end
            rows[#rows + 1] = { Inv.Label(e), e.known and worn or "-", n.BAGS, n.BANK, e.at and ns.Ago(e.at) or "never", class = e.class }
        end
        list:Render(rows)
    end
    local soon = ns.Coalesce(function() b.Redraw() end, 1)
    Inv.Listen(function() if b:IsVisible() then soon() end end)
    Kit.Stack({ { t, t2 }, { t3, t4 } })
end })
