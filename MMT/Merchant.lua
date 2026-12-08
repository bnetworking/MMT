-- MMT: at a vendor: repair, sell grey items and the items of the sell list,
-- never the items of the never-sell list, and buy the items of the buy list
-- up to their count (Trade / Mail / Vendor page).
--
-- The sell and never-sell lists are roles (Roles page): all their items and
-- rules (item, quality, Bind on Equip, item group) count.

local _, ns = ...

local POOR = (Enum and Enum.ItemQuality and Enum.ItemQuality.Poor) or 0
-- The server drops sales that come too fast (the item just stays in the bag),
-- so items go out a few at a time, and the bags are checked again after each
-- pass: what is still there is sold in another pass (at most MAX_PASSES).
local BATCH, INTERVAL, MAX_PASSES, PASS_WAIT = 2, 0.2, 6, 1

local merchantOpen = false
local ticker
local ownSale = false   -- MMT itself is selling (UseContainerItem): no team sale for it

local function SellPrice(info)
    local price = select(11, ns.ItemInfo(info.hyperlink or info.itemID))
    return price or 0
end

-- role of the list, or nil when none is chosen / the role was deleted
local function ListRole(name)
    if name and name ~= "" and ns.db.roles[name] then return name end
end

-- should this bag item be sold?
local function ToSell(info)
    local m = ns.db.merchant
    local link = info.hyperlink or info.itemID
    if ns.ExcludedItem(info.itemID or link, "sell") then return false end   -- Never Sell List
    local never = ListRole(m.neverRole)
    if never and ns.RoleWantsItem(never, link) then return false end
    if m.sellGrey and info.quality == POOR then return true end
    local sell = ListRole(m.sellRole)
    return sell ~= nil and ns.RoleWantsItem(sell, link)
end

local function CollectJunk()
    local list = {}
    for bag = 0, ns.BAGS do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and not info.hasNoValue and not info.isLocked and ToSell(info) then
                local price = SellPrice(info)
                if price > 0 then
                    list[#list + 1] = {
                        bag = bag, slot = slot, itemID = info.itemID,
                        count = info.stackCount or 1,
                        value = price * (info.stackCount or 1),
                    }
                end
            end
        end
    end
    return list
end

-- tell the leader's chat (another character's client)
local function Tell(msg)
    if ns.db.merchant.tellLeader and ns.TellLeader then ns.TellLeader(msg) end
end

---------------------------------------------------------------------------
-- Chat: one line per character and vendor visit
--   Vendor: John sold 12 items for 1g 20s and repaired for 3g 10s
-- r = { sold = { count, value }, repair = { cost, how = "o"|"g"|"x" },
--       bought = { "20 x Water", ... }, short = { "20 x Water", ... } }
---------------------------------------------------------------------------
local RED = "|cffff6666"
local function VisitLine(who, r, reportOn)
    local parts = {}
    if r.sold and reportOn then
        local n = r.sold[1]
        parts[#parts + 1] = ("sold %d %s for %s"):format(n, n == 1 and "item" or "items", ns.FormatMoney(r.sold[2]))
    end
    if r.repair then
        if r.repair.how == "x" then
            parts[#parts + 1] = RED .. ("couldn't repair (%s needed)"):format(ns.FormatMoney(r.repair.cost)) .. "|r"
        elseif reportOn then
            parts[#parts + 1] = ("repaired for %s%s"):format(ns.FormatMoney(r.repair.cost), r.repair.how == "g" and " (guild bank)" or "")
        end
    end
    if r.bought and #r.bought > 0 and reportOn then parts[#parts + 1] = "bought " .. table.concat(r.bought, ", ") end
    if r.short and #r.short > 0 then
        parts[#parts + 1] = RED .. "not enough money to buy " .. table.concat(r.short, ", ") .. "|r"
    end
    if #parts == 0 then return end
    ns.Print("Vendor: %s %s", who, ns.AndList(parts))
end

-- this character: collected while selling / repairing / buying, printed when all is done
local own, ownGen = nil, 0
local function OwnVisit()
    own = own or {}
    return own
end
local ownTicker   -- the sell ticker (below) still running: wait
local function OwnFlush()
    ownGen = ownGen + 1
    local mine = ownGen
    C_Timer.After(1, function()
        if mine ~= ownGen or not own then return end
        if ownTicker and ownTicker() then OwnFlush() return end   -- still selling
        local r = own
        own = nil
        VisitLine(ns.ShownName(ns.PlayerFull()), r, ns.db.merchant.report)
    end)
end

local function Report(count, value)
    if count == 0 then return end
    OwnVisit().sold = { count, value }
    OwnFlush()
    Tell(("NOTE:SELL:%d:%d"):format(count, value))
end

ownTicker = function() return ticker ~= nil end

local function Totals(list)
    local n, v = 0, 0
    for _, item in ipairs(list) do n, v = n + item.count, v + item.value end
    return n, v
end

local function SellGrey()
    if ticker then return end
    local list = CollectJunk()
    if #list == 0 then return end
    local startN, startV = Totals(list)
    local pass, index = 1, 1

    local function Finish()
        ticker = nil
        -- sold = what was there at the start and is gone now (dropped sales don't count)
        local leftN, leftV = Totals(CollectJunk())
        local n, v = math.max(0, startN - leftN), math.max(0, startV - leftV)
        if pass > 1 then ns.Debug("Vendor: %d pass(es), %d item(s) left unsold", pass, leftN) end
        Report(n, v)
    end

    local function Step(self)
        for _ = 1, BATCH do
            if not merchantOpen then self:Cancel() Finish() return end
            local item = list[index]
            if not item then
                -- pass done: look again in a moment (locks clear, dropped sales show)
                self:Cancel()
                ticker = C_Timer.NewTimer(PASS_WAIT, function()
                    local again = merchantOpen and pass < MAX_PASSES and CollectJunk() or {}
                    if #again == 0 then Finish() return end
                    pass, list, index = pass + 1, again, 1
                    ns.Debug("Vendor: pass %d, %d item(s) still to sell", pass, #again)
                    ticker = C_Timer.NewTicker(INTERVAL, Step)
                end)
                return
            end
            index = index + 1
            local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
            if info and info.itemID == item.itemID and not info.isLocked then
                ownSale = true
                C_Container.UseContainerItem(item.bag, item.slot)
                ownSale = false
            end
        end
    end
    ticker = C_Timer.NewTicker(INTERVAL, Step)
end

local function Repair()
    if not CanMerchantRepair() then return end
    local cost, canRepair = GetRepairAllCost()
    if not canRepair or not cost or cost <= 0 then return end

    local m = ns.db.merchant
    if m.guildRepair and CanGuildBankRepair and CanGuildBankRepair() then
        local limit = GetGuildBankWithdrawMoney and GetGuildBankWithdrawMoney() or 0
        if limit == -1 or limit >= cost then
            RepairAllItems(true)
            OwnVisit().repair = { cost = cost, how = "g" } OwnFlush()
            Tell(("NOTE:REPAIR:%d:g"):format(cost))
            return
        end
    end

    if GetMoney() < cost then
        OwnVisit().repair = { cost = cost, how = "x" } OwnFlush()
        Tell(("NOTE:REPAIR:%d:x"):format(cost))
        return
    end
    RepairAllItems()
    OwnVisit().repair = { cost = cost, how = "o" } OwnFlush()
    Tell(("NOTE:REPAIR:%d:o"):format(cost))
end

---------------------------------------------------------------------------
-- Buy list: { itemID, name, count, who } bought up to count (who: only that
-- character, nil = every character)
---------------------------------------------------------------------------
local function MerchantItem(i)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local info = C_MerchantFrame.GetItemInfo(i)
        if info then return info.name, info.price, info.stackCount, info.numAvailable, info.hasExtendedCost end
    end
    if GetMerchantItemInfo then
        local name, _, price, stack, available, _, _, extended = GetMerchantItemInfo(i)
        return name, price, stack, available, extended
    end
end

local function ItemCount(id)
    local count = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id)) or (GetItemCount and GetItemCount(id)) or 0
    return count
end

-- buy list entry: the characters it is for (a list of team keys), nil = every character
function ns.BuyEntryChars(entry)
    if type(entry.chars) == "table" and #entry.chars > 0 then return entry.chars end
    if type(entry.who) == "string" and entry.who ~= "" then return { entry.who } end   -- before 0.9.60
    return nil
end

-- is the entry for this character?
function ns.BuyEntryFor(entry, key)
    local chars = ns.BuyEntryChars(entry)
    if not chars then return true end
    for _, k in ipairs(chars) do
        if ns.IsSelf(k) or (key and ns.NormKey(k) == ns.NormKey(key)) then return true end
    end
    return false
end

local function BuyList()
    local m = ns.db.merchant
    if not m.buy then return end
    local bought = {}
    for _, entry in ipairs(m.buyList or {}) do
        local id, want = entry.itemID, entry.count or 0
        -- an item for some characters is bought only on those
        if not ns.BuyEntryFor(entry, ns.PlayerFull()) then id = nil end
        local need = id and (want - ItemCount(id)) or 0
        if need > 0 then
            for i = 1, (GetMerchantNumItems and GetMerchantNumItems() or 0) do
                if GetMerchantItemID and GetMerchantItemID(i) == id then
                    local name, price, stack, available, extended = MerchantItem(i)
                    stack = (stack and stack > 0) and stack or 1
                    if extended then break end   -- costs something other than gold
                    if available and available >= 0 then need = math.min(need, available * stack) end
                    local cost = math.ceil(need / stack) * (price or 0)
                    if cost > GetMoney() then
                        local v = OwnVisit()
                        v.short = v.short or {}
                        v.short[#v.short + 1] = ("%d x %s"):format(need, name or ("item " .. id))
                        break
                    end
                    -- the game sells at most one max stack per call
                    local max = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(i)) or need
                    local left = need
                    while left > 0 do
                        local n = math.min(left, max)
                        pcall(BuyMerchantItem, i, n)
                        left = left - n
                    end
                    bought[#bought + 1] = ("%d x %s"):format(need, name or ("item " .. id))
                    break
                end
            end
        end
    end
    if #bought > 0 then OwnVisit().bought = bought end
    if own then OwnFlush() end
end

ns.On("MERCHANT_SHOW", function()
    merchantOpen = true
    local m = ns.db.merchant
    if m.repair then Repair() end
    if m.sellGrey or ListRole(m.sellRole) then SellGrey() end
    if m.buy then C_Timer.After(0.5, function() if merchantOpen then BuyList() end end) end
end)

ns.On("MERCHANT_CLOSED", function()
    merchantOpen = false
end)

---------------------------------------------------------------------------
-- Never Sell List: an item of it sold anyway (by hand, another addon) is
-- bought back right away from the vendor's buyback tab, with a chat line.
-- The game has no way to stop the sale itself, so the newest buyback entry
-- is watched: when it changes and is a Never Sell item, it is bought back.
---------------------------------------------------------------------------
local lastBuyback   -- "count|link" of the newest buyback entry
local function NewestBuyback()
    local n = GetNumBuybackItems and GetNumBuybackItems() or 0
    if n == 0 then return 0, nil end
    return n, GetBuybackItemLink(n)
end
local function CheckBuyback()
    local n, link = NewestBuyback()
    local now = n .. "|" .. tostring(link)
    if now == lastBuyback then return end
    lastBuyback = now
    if not (merchantOpen and link and ns.ExcludedItem(link, "sell")) then return end
    BuybackItem(n)
    ns.Print("%s is on the Never Sell List: not sold (bought back).", link)
    C_Timer.After(0.3, function() lastBuyback = nil CheckBuyback() end)
end
ns.On("MERCHANT_SHOW", function()
    local n, link = NewestBuyback()
    lastBuyback = n .. "|" .. tostring(link)
end)
ns.On("MERCHANT_UPDATE", function() if merchantOpen then CheckBuyback() end end)

---------------------------------------------------------------------------
-- Alt + selling an item by hand (option merchant.altSell, #47): the team
-- sells the same item too - every team character with a vendor open sells all
-- its stacks of it (VSELL:<itemID>; never Never Sell List items).
---------------------------------------------------------------------------
local teamSelling = {}   -- [itemID] = true while a team sale of it runs here
local function SellAllOf(itemID, from)
    if teamSelling[itemID] or not merchantOpen then return end
    if ns.ExcludedItem(itemID, "sell") then return end
    local list = {}
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID == itemID and not info.isLocked and SellPrice(info) > 0 then
                list[#list + 1] = { bag = bag, slot = slot, count = info.stackCount or 1, value = SellPrice(info) * (info.stackCount or 1) }
            end
        end
    end
    if #list == 0 then return end
    ns.Debug("Vendor: selling %d stack(s) of item %d (Alt + sell on %s)", #list, itemID, ns.Repr(from))
    teamSelling[itemID] = true
    local i, n, v = 1, 0, 0
    C_Timer.NewTicker(INTERVAL, function(self)
        for _ = 1, BATCH do
            local item = list[i]
            if not item or not merchantOpen then
                self:Cancel()
                teamSelling[itemID] = nil
                Report(n, v)
                return
            end
            i = i + 1
            local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
            if info and info.itemID == itemID and not info.isLocked then
                ownSale = true
                C_Container.UseContainerItem(item.bag, item.slot)
                ownSale = false
                n, v = n + item.count, v + item.value
            end
        end
    end)
end
local lastAlt = { t = -1, id = nil }   -- one team sale per click (both hooks below may see it)
local function TellTeam(id)
    if GetTime() - lastAlt.t < 0.5 and lastAlt.id == id then return end
    lastAlt.t, lastAlt.id = GetTime(), id
    if ns.SendToTeam then ns.SendToTeam("VSELL:" .. id, true, "ALERT") end
end
-- a bag addon that sells on Alt + right-click itself
hooksecurefunc(C_Container, "UseContainerItem", function(bag, slot)
    if ownSale or not merchantOpen or not IsAltKeyDown() then return end
    if not (ns.ready and ns.db.merchant.altSell ~= false) then return end
    local id = C_Container.GetContainerItemID(bag, slot)
    if not id or ns.IsSecret(id) then return end
    TellTeam(id)
end)
-- The game's bags (and most bag addons) treat a click with Alt held as a
-- "modified click" (HandleModifiedItemClick) and don't sell: so MMT sells the
-- clicked item itself on Alt + right-click, then tells the team.
local function FindInBags(link)
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.hyperlink == link and not info.isLocked then return bag, slot end
        end
    end
end
if HandleModifiedItemClick then
    hooksecurefunc("HandleModifiedItemClick", function(link, loc)
        if not (merchantOpen and IsAltKeyDown()) or IsShiftKeyDown() or IsControlKeyDown() then return end
        if GetMouseButtonClicked and GetMouseButtonClicked() ~= "RightButton" then return end
        if not (ns.ready and ns.db.merchant.altSell ~= false) or type(link) ~= "string" then return end
        -- Alt + right-click on the vendor's own item is a buy (below), not a sale
        -- of the same item from the bags
        local foci = GetMouseFoci and GetMouseFoci()
        local focus = (type(foci) == "table" and foci[1]) or (GetMouseFocus and GetMouseFocus())
        local fname = focus and focus.GetName and focus:GetName()
        if type(fname) == "string" and fname:match("^MerchantItem%d+ItemButton") then return end
        local bag, slot
        if type(loc) == "table" and loc.IsBagAndSlot and loc:IsBagAndSlot() then bag, slot = loc:GetBagAndSlot() end
        if not bag then bag, slot = FindInBags(link) end
        if not bag then return end
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if not info or info.isLocked or not info.itemID then return end
        local id = info.itemID
        if ns.ExcludedItem(id, "sell") then
            ns.Print("%s is on the Never Sell List: not sold.", info.hyperlink or link)
            return
        end
        if SellPrice(info) <= 0 then return end
        ns.Debug("Vendor: Alt + right-click sells %s (bag %d slot %d)", tostring(info.hyperlink), bag, slot)
        ownSale = true
        C_Container.UseContainerItem(bag, slot)
        ownSale = false
        TellTeam(id)
    end)
end
ns.Listen("TEAM_MESSAGE", function(key, sender, text)
    local id = tonumber(text:match("^VSELL:(%d+)$"))
    if id and ns.db.merchant.altSell ~= false then SellAllOf(id, key) end
end)

---------------------------------------------------------------------------
-- Alt + buying an item by hand (option merchant.altBuy, #55): the team buys
-- the same item too, as many as you bought, at the vendor each has open.
-- Only items that cost gold. The character that bought it decides who gets
-- how many, because vendors can have limited stock (Strange Dust (3)):
--   VBUYQ:<rid>:<itemID>:<count>:<npcGUID>   who bought, to the team
--   VBUYA:<rid>:<available>:<npcGUID>        every online member: items left at
--                                            its vendor (-1 = no limit), N = no
--                                            vendor open, X = not sold there
--   VBUYGO:<rid>:<itemID>:<count>:<member>   buy this many (member: full name)
--   VBUYR:<rid>:<itemID>:<count>:<how>       what the member bought (how: ok |
--                                            money = not enough gold | gone)
-- Members at the same vendor (same NPC) share its stock; a member at another
-- vendor with limited stock uses that one's. Who comes first when there isn't
-- enough: the character that bought it (it already has), the FTL leader,
-- the group leader, then the team order.
-- Chat: the buyer gets "requesting team to buy [item]" (once per item and
-- vendor visit) and an overview per member when its vendor window closes;
-- a member gets one line per buyer when its own vendor window closes
-- ("<buyer> requested to buy 3 x [item]"). The overview lists the buyer too.
---------------------------------------------------------------------------
local ownBuy = false     -- MMT itself is buying: no team buy for it
local lastBuyAt = -1     -- GetTime() of the last buy seen (one team buy per click)
local buyRequests = {}   -- [rid] = { id, count, stack, guid, link, replies = { [key] = { avail, guid } } }
-- the buyer, this vendor visit: items asked for, and per member and item what happened
--   [key] = { order = { itemID, ... }, [itemID] = { got = n, how = "novendor" | "nostock" | "money" | nil } }
local asked, results = {}, {}
local askedOrder = {}
local rids = {}          -- [rid] = itemID: requests of this visit (results come in later)
-- a member, this vendor visit: what it bought for whom
--   received[requesterKey] = { order = { itemID, ... }, [itemID] = { want = n, got = n, money = bool } }
local received, receivedOrder = {}, {}

local function NpcGUID()
    local g = UnitGUID and ns.Safe(UnitGUID, "npc")
    if type(g) ~= "string" or ns.IsSecret(g) then return "" end
    return g
end

local function ItemLink(id)
    local name, link = ns.ItemInfo(id)
    return link or name or ("item " .. tostring(id))
end

-- the item at the open vendor: index, price, stack, items left (-1 = no limit), name
-- (nil when the vendor doesn't have it or it costs something other than gold)
local function VendorItem(id)
    if not merchantOpen then return end
    for i = 1, (GetMerchantNumItems and GetMerchantNumItems() or 0) do
        if GetMerchantItemID and GetMerchantItemID(i) == id then
            local name, price, stack, available, extended = MerchantItem(i)
            if extended then return end
            stack = (stack and stack > 0) and stack or 1
            local left = (available and available >= 0) and available * stack or -1
            return i, price or 0, stack, left, name
        end
    end
end

-- buy count items of the vendor's item i (the game sells at most one max stack per call)
local function BuyCount(i, count)
    local max = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(i)) or count
    if not max or max < 1 then max = count end
    local left = count
    ownBuy = true
    while left > 0 do
        local n = math.min(left, max)
        pcall(BuyMerchantItem, i, n)
        left = left - n
    end
    ownBuy = false
end

-- members in the order they get limited stock: FTL leader, group leader, team order
local function BuyOrder()
    local order, seen = {}, {}
    local function Add(key)
        local k = key and ns.NormKey(key)
        if k and not seen[k] then seen[k] = true order[#order + 1] = key end
    end
    local ftl = ns.FTLLeader and ns.FTLLeader()
    if ftl and ftl ~= "" then Add(ns.Resolve(ftl) or ftl) end
    if IsInGroup() then
        for _, unit in ipairs(ns.GroupUnits()) do
            if UnitIsGroupLeader(unit) then
                local _, _, key = ns.SplitUnit(unit)
                if key then Add(ns.Resolve(key) or key) end
                break
            end
        end
    end
    for _, key in ipairs(ns.SortedMembers()) do Add(key) end
    return order
end

-- the buyer's overview: what happened for member key with item id
local function Result(key, id, got, how)
    key = ns.NormKey(key)
    local r = results[key]
    if not r then r = { order = {} } results[key] = r end
    local e = r[id]
    if not e then e = { got = 0 } r[id] = e r.order[#r.order + 1] = id end
    e.got = e.got + (got or 0)
    if how then e.how = how end
end

local function Decide(rid)
    local r = buyRequests[rid]
    buyRequests[rid] = nil
    if not r then return end
    -- stock per vendor: what each member there saw (the lowest), at my
    -- vendor what is left after my own buy
    local stock = {}
    local _, _, _, myLeft = VendorItem(r.id)
    if r.guid ~= "" and myLeft then stock[r.guid] = myLeft end
    for key, a in pairs(r.replies) do
        if a.avail then
            local g = a.guid ~= "" and a.guid or ("?" .. key)    -- vendor unknown: its own stock
            local s = stock[g]
            if s == nil or (a.avail >= 0 and (s < 0 or a.avail < s)) then stock[g] = a.avail end
        end
    end
    for _, key in ipairs(BuyOrder()) do
        local a = r.replies[ns.NormKey(key)]
        if a and a.none then
            Result(key, r.id, 0, a.none)
        elseif a then
            local g = a.guid ~= "" and a.guid or ("?" .. ns.NormKey(key))
            local give = r.count
            if stock[g] >= 0 then
                give = math.min(give, stock[g])
                give = give - give % r.stack
                stock[g] = stock[g] - give
            end
            if give > 0 then
                ns.SendToTeam(("VBUYGO:%s:%d:%d:%s"):format(rid, r.id, give, key), true, "ALERT")
                Result(key, r.id, 0)      -- the count comes with its VBUYR
            else
                Result(key, r.id, 0, "nostock")
            end
        elseif not ns.IsSelf(key) and ns.IsOnline(key) then
            Result(key, r.id, 0, "novendor")   -- no answer: no vendor open (or an old MMT)
        end
    end
end

-- I bought count of item id by hand with Alt held: ask the team
local function TeamBuy(id, count, stack)
    if GetTime() - lastBuyAt < 0.3 then return end
    lastBuyAt = GetTime()
    if not (ns.ready and ns.db.merchant.altBuy ~= false) or not ns.SendToTeam then return end
    if not asked[id] then
        asked[id] = true
        askedOrder[#askedOrder + 1] = id
        ns.Print("Vendor Team-Buy: requesting team to buy %s", ItemLink(id))
    end
    Result(ns.PlayerFull(), id, count)        -- the buyer's own line in the overview
    local rid = tostring(math.random(100000, 999999))
    rids[rid] = id
    buyRequests[rid] = { id = id, count = count, stack = stack or 1, guid = NpcGUID(), replies = {} }
    ns.SendToTeam(("VBUYQ:%s:%d:%d:%s"):format(rid, id, count, buyRequests[rid].guid), true, "ALERT")
    C_Timer.After(1.5, function() Decide(rid) end)
end

-- another addon (or the game) buys while Alt is held
hooksecurefunc("BuyMerchantItem", function(i, quantity)
    if ownBuy or not merchantOpen or not IsAltKeyDown() then return end
    if not (ns.ready and ns.db.merchant.altBuy ~= false) then return end
    local id = GetMerchantItemID and GetMerchantItemID(i)
    if not id or ns.IsSecret(id) then return end
    local _, _, stack, _, extended = MerchantItem(i)
    if extended then return end
    stack = (stack and stack > 0) and stack or 1
    TeamBuy(id, tonumber(quantity) or stack, stack)
end)

-- The game's vendor window does nothing on Alt + right-click (a "modified
-- click"): MMT buys one (as a plain right-click would), then tells the team.
if MerchantItemButton_OnModifiedClick then
    hooksecurefunc("MerchantItemButton_OnModifiedClick", function(self, button)
        if button ~= "RightButton" or not (merchantOpen and IsAltKeyDown()) or IsShiftKeyDown() or IsControlKeyDown() then return end
        if MerchantFrame and MerchantFrame.selectedTab ~= 1 then return end
        if not (ns.ready and ns.db.merchant.altBuy ~= false) then return end
        if GetTime() - lastBuyAt < 0.3 then return end     -- already bought by the click itself
        local i = self and self.GetID and self:GetID()
        local id = i and GetMerchantItemID and GetMerchantItemID(i)
        if not id then return end
        local _, price, stack, _, extended = MerchantItem(i)
        if extended then ns.Print("Vendor Team-Buy: only items that cost gold are bought by the team.") return end
        stack = (stack and stack > 0) and stack or 1
        if (price or 0) > GetMoney() then return end
        ns.Debug("Vendor: Alt + right-click buys item %d (%d)", id, stack)
        ownBuy = true
        pcall(BuyMerchantItem, i)
        ownBuy = false
        TeamBuy(id, stack, stack)
    end)
end

-- the vendor window closed: the buyer's overview, a member's lines
local function Overview()
    if #askedOrder == 0 then return end
    local res = results
    asked, askedOrder, results, rids = {}, {}, {}, {}
    local lines = {}
    for _, key in ipairs(ns.SortedMembers()) do
        local k = ns.NormKey(key)
        local r = res[k]
        if r then
            local parts, novendor = {}, 0
            for _, id in ipairs(r.order) do
                local e, link = r[id], ItemLink(id)
                if e.how == "novendor" then
                    novendor = novendor + 1
                elseif e.how == "nostock" then
                    parts[#parts + 1] = (e.got > 0 and ("bought %d x %s, "):format(e.got, link) or "") .. "no stock for " .. link
                elseif e.how == "money" then
                    parts[#parts + 1] = (e.got > 0 and ("bought %d x %s, "):format(e.got, link) or "") .. "not enough money for " .. link
                elseif e.got > 0 then
                    parts[#parts + 1] = ("bought %d x %s"):format(e.got, link)
                else
                    parts[#parts + 1] = "no answer for " .. link
                end
            end
            local who = ns.ShownName(key)
            if #parts == 0 then
                lines[#lines + 1] = ("- %s was not interacting with a vendor"):format(who)
            else
                if novendor > 0 then parts[#parts + 1] = "was not at a vendor for the rest" end
                lines[#lines + 1] = ("- %s %s"):format(who, table.concat(parts, ", "))
            end
        end
    end
    if #lines == 0 then return end
    ns.Print("Vendor Team-Buy Overview, the team bought:")
    for _, l in ipairs(lines) do DEFAULT_CHAT_FRAME:AddMessage(l) end
end

local function ReceivedLines()
    local got, order = received, receivedOrder
    received, receivedOrder = {}, {}
    for _, from in ipairs(order) do
        local r, parts = got[from], {}
        for _, id in ipairs(r.order) do
            local e, link = r[id], ItemLink(id)
            if e.want > 0 then
                parts[#parts + 1] = ("%d x %s"):format(e.want, link) .. (e.money and " (not enough money)" or "")
            end
        end
        if #parts > 0 then
            ns.Print("Vendor Team-Buy: %s requested to buy %s", ns.ShownName(r.key), table.concat(parts, ", "))
        end
    end
end

ns.On("MERCHANT_CLOSED", function()
    ReceivedLines()
    -- the last results may still be on their way
    if #askedOrder > 0 then C_Timer.After(2, function() if not merchantOpen then Overview() end end) end
end)
ns.On("MERCHANT_SHOW", function()
    -- a new visit (an overview still waiting is printed first)
    if #askedOrder > 0 then Overview() end
end)

ns.Listen("TEAM_MESSAGE", function(key, sender, text)
    if text:sub(1, 4) ~= "VBUY" then return end
    local rid, id, count, guid = text:match("^VBUYQ:(%d+):(%d+):(%d+):(.*)$")
    if rid then
        if ns.db.merchant.altBuy == false then return end
        local left
        if not merchantOpen then left = "N"
        else
            local i, _, _, n = VendorItem(tonumber(id))
            left = i and tostring(n) or "X"
        end
        ns.SendToTeam(("VBUYA:%s:%s:%s"):format(rid, left, NpcGUID()), true, "ALERT")
        return
    end
    local avail
    rid, avail, guid = text:match("^VBUYA:(%d+):([%-%dNX]+):(.*)$")
    if rid then
        local r = buyRequests[rid]
        if not r then return end
        local k = ns.NormKey(key)
        if avail == "N" then r.replies[k] = { none = "novendor" }
        elseif avail == "X" then r.replies[k] = { none = "nostock" }
        else r.replies[k] = { avail = tonumber(avail) or 0, guid = guid or "" } end
        return
    end
    local how
    rid, id, count, how = text:match("^VBUYR:(%d+):(%d+):(%d+):(%a+)$")
    if rid then
        if not rids[rid] then return end
        Result(key, tonumber(id), tonumber(count) or 0, how ~= "ok" and (how == "money" and "money" or "nostock") or nil)
        return
    end
    local who
    rid, id, count, who = text:match("^VBUYGO:(%d+):(%d+):(%d+):(.+)$")
    if not rid or ns.NormKey(who) ~= ns.NormKey(ns.PlayerFull()) then return end
    id, count = tonumber(id), tonumber(count)
    local function Reply(n, h) ns.SendToTeam(("VBUYR:%s:%d:%d:%s"):format(rid, id, n, h), true, "ALERT") end
    local i, price, stack, left = VendorItem(id)
    if not i then Reply(0, "gone") return end
    if left >= 0 then count = math.min(count, left) end
    if count <= 0 then Reply(0, "gone") return end
    local from = ns.NormKey(key)
    local r = received[from]
    if r then r.key = key end
    if not r then r = { order = {}, key = key } received[from] = r receivedOrder[#receivedOrder + 1] = from end
    local e = r[id]
    if not e then e = { got = 0, want = 0 } r[id] = e r.order[#r.order + 1] = id end
    e.want = e.want + count
    if math.ceil(count / stack) * price > GetMoney() then
        e.money = true
        Reply(0, "money")
    else
        ns.Debug("Vendor: buying %d x item %d (Alt + buy on %s)", count, id, ns.Repr(key))
        BuyCount(i, count)
        e.got = e.got + count
        Reply(count, "ok")
    end
end)

-- the leader's client: notes from the team (NOTE:SELL and NOTE:REPAIR), one line
-- per character: when both arrived, else 4 seconds after the first
local visits = {}   -- [key] = { r, gen }
local function TeamFlush(key)
    local v = visits[key]
    visits[key] = nil
    if v then VisitLine(ns.ShownName(key), v.r, true) end
end
ns.Listen("TEAM_MESSAGE", function(key, sender, text, _, channel)
    local kind, a, b = text:match("^NOTE:(%u+):(%d+):?(%w*)")
    if not (kind == "SELL" or kind == "REPAIR") or not ns.AcceptNotice(channel) then return end
    local v = visits[key]
    if not v then
        v = { r = {} }
        visits[key] = v
        C_Timer.After(4, function() if visits[key] == v then TeamFlush(key) end end)
    end
    if kind == "SELL" then
        v.r.sold = { tonumber(a) or 0, tonumber(b) or 0 }
    else
        v.r.repair = { cost = tonumber(a) or 0, how = (b == "x" or b == "g") and b or "o" }
    end
    if v.r.sold and v.r.repair then TeamFlush(key) end
end)
