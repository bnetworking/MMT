-- MMT module: Item Bar (after EMA's item bar).
--
-- A small bar of item slots that is the same on every team member. Drop an
-- item from your bags on a slot and it appears in that slot on every
-- character, also on those that don't have the item; Ctrl-click or "Clear"
-- removes it everywhere. The tooltip lists every character's count in bags
-- and bank (and the guild bank, option).
--
-- Using items: WoW lets an addon use an item only on the client where you
-- click or press a key. So
--   * left click: uses the item here,
--   * right click: the same (using it on the other clients from a message is
--     blocked by the game, so the bar doesn't try),
--   * key bindings per slot (Esc > Options > Keybindings > MMT (Manage My Team)): with key
--     broadcasting, one key press uses the item on every client.
--
-- Macros: a macro dropped on a slot is stored by its name ("m:<name>"); every
-- character uses its own macro of that name (character or general macro), the
-- slot stays empty-looking (question mark) on a character that has none.
--
-- Messages:
--   IBS:<slot>:<value>       slot set: an item ID, m<name> a macro (escaped), 0 = empty
--   IBA:<n>:<value,...>      the whole bar (refresh button; empty list = clear)
--   IBC:<id>,<bags>,<bank>,<guild bank>;...   this character's counts
--   IBQ:                                       "send me your counts" (after a login / reload)
--                                          (guild bank -1 = not seen)

local _, mod = ...
local MMT = MMT

local M = MMT.NewModule({
    name = "ItemBar",
    title = "Item Bar",
    description = "Item and macro slots shared by the whole team, with each character's count in bags and bank.",
    sync = true,
    syncExclude = { "items" },
    positions = { "point" },   -- also sent with the core profile sync
    defaults = {
        slots       = 4,          -- 2 .. 8
        layout      = "H",        -- H horizontal | V vertical
        scale       = 1,          -- 0.8 .. 2
        showRefresh = true,
        showClear   = true,
        guildBank   = false,      -- guild bank count in the tooltip
        teamCount   = true,       -- the number on a slot: the team's total in bags (false: this character's)
        locked      = false,
        items       = {},         -- [slot] = itemID, or "m:<macro name>"
        point       = { "CENTER", "CENTER", 0, -220 },
    },
})
mod.M = M
mod.MAX_SLOTS = 8

mod.counts = {}     -- [teamKey] = { [itemID] = { bags, bank, gbank } }

local function Send(msg, prio) MMT.SendToTeam(msg, true, prio or "NORMAL") end

---------------------------------------------------------------------------
-- Bar contents
---------------------------------------------------------------------------
function mod.Items()
    M.db.items = M.db.items or {}
    return M.db.items
end

-- a slot's value: an item ID (number) or a macro ("m:<name>")
function mod.MacroName(v) return type(v) == "string" and v:match("^m:(.+)$") or nil end
function mod.ItemID(v) return type(v) == "number" and v > 0 and v or nil end
local function Enc(t) return (t:gsub("[%%,:;|]", function(c) return ("%%%02X"):format(c:byte()) end)) end
local function Dec(t) return (t:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
local function Wire(v)
    if mod.ItemID(v) then return tostring(v) end
    local name = mod.MacroName(v)
    return name and ("m" .. Enc(name)) or "0"
end
local function FromWire(t)
    if not t or t == "" then return nil end
    local n = tonumber(t)
    if n then return n > 0 and n or nil end
    local m = t:match("^m(.+)$")
    return m and ("m:" .. Dec(m)) or nil
end

-- set a slot here (fromTeam: don't send it on); value: item ID, "m:<macro name>" or nil
function mod.SetSlot(slot, value, fromTeam)
    if slot < 1 or slot > mod.MAX_SLOTS then return end
    if not (mod.ItemID(value) or mod.MacroName(value)) then value = nil end
    mod.Items()[slot] = value
    if not fromTeam then Send(("IBS:%d:%s"):format(slot, Wire(value))) end
    local id = mod.ItemID(value)
    if id and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    mod.SendCountsSoon()
    if mod.Update then mod.Update() end
end

function mod.ClearAll(fromTeam)
    wipe(mod.Items())
    if not fromTeam then Send("IBA:0:") end
    if mod.Update then mod.Update() end
end

-- the refresh button: this bar to everyone, and everyone's counts back
function mod.SendBar()
    local ids = {}
    for slot = 1, mod.MAX_SLOTS do ids[slot] = Wire(mod.Items()[slot]) end
    Send(("IBA:%d:%s"):format(mod.MAX_SLOTS, table.concat(ids, ",")))
    mod.SendCounts(true)
end

M:Listen("TEAM_MESSAGE", function(key, sender, text)
    local slot, value = text:match("^IBS:(%d+):(.+)$")
    if slot then mod.SetSlot(tonumber(slot), FromWire(value), true) return end

    local n, list = text:match("^IBA:(%d+):(.*)$")
    if n then
        if list == "" then mod.ClearAll(true) return end
        local slotIndex = 0
        for v in (list .. ","):gmatch("([^,]*),") do
            slotIndex = slotIndex + 1
            if slotIndex <= mod.MAX_SLOTS then mod.Items()[slotIndex] = FromWire(v) end
        end
        if mod.Update then mod.Update() end
        mod.SendCountsSoon(true)
        return
    end


    if text == "IBQ:" then mod.SendCountsSoon(true) return end

    local counts = text:match("^IBC:(.*)$")
    if counts then
        local t = {}
        for id, bags, bank, gbank in counts:gmatch("(%d+),(%d+),(%d+),(%-?%d+)") do
            t[tonumber(id)] = { tonumber(bags), tonumber(bank), tonumber(gbank) }
        end
        mod.counts[key] = t
        if M.db.teamCount and mod.Update then mod.Update() end
    end
end)

---------------------------------------------------------------------------
-- Counts: bags, bank, guild bank
---------------------------------------------------------------------------
local guildBank = {}   -- [itemID] = count, from the last look into the guild bank

local function Count(id, includeBank)
    if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(id, includeBank) or 0 end
    return GetItemCount and GetItemCount(id, includeBank) or 0
end

-- this character: bags, bank, guild bank (-1 = not seen)
function mod.OwnCount(id)
    local bags = Count(id, false)
    local total = Count(id, true)
    return bags, math.max(0, total - bags), guildBank[id] or -1
end

-- the number on a slot: the whole team's count in bags (this character live, the
-- others from their last IBC message), or only this character's
function mod.ShownCount(id)
    local own = Count(id, false)
    if not M.db.teamCount then return own end
    local total = own
    for _, key in ipairs(MMT.SortedMembers()) do
        if not MMT.IsSelf(key) then
            local c = mod.counts[key] and mod.counts[key][id]
            if c then total = total + (c[1] or 0) end
        end
    end
    return total
end

-- force: also when the counts are the same as last sent (asked for, new slots); otherwise a
-- bag change that didn't touch the bar's items sends nothing (it used to send the same
-- counts after every loot, crowding MMT's one message a second in instances)
local lastSent
function mod.SendCounts(force)
    local parts = {}
    for slot = 1, mod.MAX_SLOTS do
        local id = mod.ItemID(mod.Items()[slot])
        if id then
            local b, k, g = mod.OwnCount(id)
            parts[#parts + 1] = ("%d,%d,%d,%d"):format(id, b, k, g)
        end
    end
    local me = MMT.PlayerFull()
    if me then
        mod.counts[me] = {}
        for slot = 1, mod.MAX_SLOTS do
            local id = mod.ItemID(mod.Items()[slot])
            if id then mod.counts[me][id] = { mod.OwnCount(id) } end
        end
    end
    if #parts == 0 then return end
    local msg = "IBC:" .. table.concat(parts, ";")
    if msg == lastSent and not force then return end
    lastSent = msg
    Send(msg, "BULK")
end

local countsPending, countsForce = false, false
function mod.SendCountsSoon(force)
    if force == true then countsForce = true end
    if countsPending then return end
    countsPending = true
    C_Timer.After(2, function()
        countsPending = false
        local f = countsForce
        countsForce = false
        if M.enabled then mod.SendCounts(f) end
    end)
end

M:On("BAG_UPDATE_DELAYED", function() mod.SendCountsSoon() if mod.Update then mod.Update() end end)
M:On("PLAYERBANKSLOTS_CHANGED", mod.SendCountsSoon)
M:On("BANKFRAME_CLOSED", mod.SendCountsSoon)
M:On("UPDATE_MACROS", function() if mod.Update then mod.Update() end end)   -- a macro made, renamed or deleted

-- guild bank: counted whenever it is open (only tabs the game has sent)
local function ScanGuildBank()
    if not (GetNumGuildBankTabs and GetGuildBankItemLink) then return end
    local wanted = {}
    for slot = 1, mod.MAX_SLOTS do local id = mod.ItemID(mod.Items()[slot]) if id then wanted[id] = 0 end end
    if not next(wanted) then return end
    for tab = 1, (GetNumGuildBankTabs() or 0) do
        for slot = 1, (MAX_GUILDBANK_SLOTS_PER_TAB or 98) do
            local link = GetGuildBankItemLink(tab, slot)
            local id = link and tonumber(link:match("item:(%d+)"))
            if id and wanted[id] then
                local _, count = GetGuildBankItemInfo(tab, slot)
                wanted[id] = wanted[id] + (count or 1)
            end
        end
    end
    for id, n in pairs(wanted) do guildBank[id] = n end
    mod.SendCountsSoon()
end
M:On("GUILDBANKBAGSLOTS_CHANGED", function() C_Timer.After(0.5, ScanGuildBank) end)

M.OnEnable = function()
    if mod.Update then mod.Update() end
    C_Timer.After(3, function()
        if not M.enabled then return end
        mod.SendCounts(true)
        Send("IBQ:", "BULK")   -- the others' counts: this client has none after a login / reload
    end)
end
M.OnDisable = function() if mod.Hide then mod.Hide() end end
M.OnProfileChanged = function() if mod.Update then mod.Update() end if mod.ApplyPosition then mod.ApplyPosition() end end
M.OnSyncReceived = function() if mod.Update then mod.Update() end if mod.ApplyPosition then mod.ApplyPosition() end end

M.Report = function(_, add)
    local ids = {}
    for slot = 1, mod.MAX_SLOTS do ids[#ids + 1] = tostring(mod.Items()[slot] or "-") end
    add(("-- Item Bar 1.3.7  slots=%d layout=%s scale=%s items=[%s]"):format(M.db.slots, M.db.layout,
        tostring(M.db.scale), table.concat(ids, ",")))
    for key, t in pairs(mod.counts) do
        local parts = {}
        for id, c in pairs(t) do parts[#parts + 1] = ("%d=%d/%d/%d"):format(id, c[1], c[2], c[3]) end
        add(("  counts %s: %s"):format(MMT.Repr(key), table.concat(parts, " ")))
    end
end
