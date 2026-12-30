-- MMT next: Team Inventory - what every character of the team and of this account wears, has in
-- its bags and in its bank, and what is in the guild bank. Always recorded, whatever modules are
-- on; the tooltip, the comparison and the settings are in InventoryTips.lua. (The old module Item
-- Compare keeps its own data and messages, both work side by side.)
--
-- For modules and other addons (MMT.Inventory; CreateModules.md, "Reading MMT's data"):
-- Characters, Counts, CountsOf, Items, Equipped, GuildBank, GuildBanks, ItemID, Listen, Request.
--
-- Saved account-wide, so it is there while the others are offline:
--   MMTInventoryDB.chars[full name] = { own = true: a character of this account, at = last change
--       (own) or last heard (others), h = checksum the team has, acc = id of its account (others,
--       see Data.lua), f = the snapshot }
--   A snapshot is a flat list of texts, so two of them are easy to compare and to send:
--       c = class, g = guild, B = "1" bags read, K = the bank as of then (nil: never seen)
--       U, V = used and all slots, "62/80", of the bags (without keyring) and the bank
--       e<slot> = item, b<item> = count in the bags (with keyring), k<item> = count in the bank
--       item = the item string without "item:", e.g. "2589" or "4567:0:0:0:0:0:-17"
--   MMTInventoryDB.guilds[guild] = { t = last change, seen = last looked at, f = { ["<tab>:<item>"] = count } }
--
-- The team: of the character logged in only what changed is sent. The account's other characters
-- can't change meanwhile: the others hear their checksums and ask for those they don't have.
--   TIH:<checksum>:<checksum of yours I know>:<t of my guild's bank>:<guild>   hello: to a member that came
--                                  online, and to all every 10 minutes ("-": not said)
--   TIR | TIR:<guild>              please send your snapshot | that guild's bank
--   TIS:<packed snapshot>          the whole snapshot
--   TID:<checksum before>:<checksum after>:<key>=<value>;...    what changed (no value: gone)
--   TIG:<packed guild, t, items>   the guild bank; the newest one counts
--   TIA:<account>:<full name>=<checksum>;...    the account's other characters (with every hello)
--   TIN:<full name>;...            please send these
--   TIO:<packed name, account, at, snapshot>    one of them

local _, ns = ...
local Inv = {}
ns.Inventory = Inv

local HELLO, ASK_AGAIN = 600, 30
local function Plain(v) if v == nil or ns.IsSecret(v) then return nil end return v end
local function N(v) return tonumber(v) or 0 end
local function Me() return ns.PlayerFull() end

function Inv.DB()
    MMTInventoryDB = MMTInventoryDB or {}
    MMTInventoryDB.chars = MMTInventoryDB.chars or {}
    MMTInventoryDB.guilds = MMTInventoryDB.guilds or {}
    return MMTInventoryDB
end
local DB = Inv.DB

-- the settings (profile). The first time in a profile they start with the old module's
local TAKE = { mode = "mode", includeSelf = "includeSelf", showDelta = "showDelta", showStale = "showStale", scale = "scale", perRow = "perRow" }
function Inv.Settings()
    local s = ns.db.inventory
    if not s.taken then
        local old = ns.db.modules and ns.db.modules.ItemCompare
        for new, key in pairs(TAKE) do if type(old) == "table" and old[key] ~= nil then s[new] = old[key] end end
        s.taken = true
    end
    return s
end
local S = Inv.Settings

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
-- Link -> item string. The level and spec in it (fields 9 and 10) are the character's, not the item's
function Inv.ItemString(link)
    if type(link) ~= "string" or ns.IsSecret(link) then return nil end
    local s = link:match("item:([%-%d:]+)")
    if not s then return nil end
    local f = { strsplit(":", s) }
    for i = 9, 10 do if f[i] then f[i] = "" end end
    local n = #f
    while n > 1 and (f[n] == "" or f[n] == "0") do n = n - 1 end
    return table.concat(f, ":", 1, n)
end
-- an item ID, item string or link -> item ID
function Inv.ItemID(item)
    item = Plain(item)
    if type(item) == "number" then return item end
    if type(item) ~= "string" then return nil end
    return tonumber(item:match("item:(%d+)") or item:match("^(%d+)"))
end

---------------------------------------------------------------------------
-- Snapshots
---------------------------------------------------------------------------
local function Text(f)
    local list = {}
    for k, v in pairs(f) do list[#list + 1] = k .. "=" .. tostring(v) end
    table.sort(list)
    return table.concat(list, ";")
end
local function Hash(f)
    local s, h = Text(f), 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    return ("%x"):format(h)
end
Inv.Hash = Hash   -- (tests)
local function FromText(s)
    local f = {}
    for k, v in s:gmatch("([^;=]+)=([^;]*)") do f[k] = v end
    return f
end

local index = {}   -- [full name] = { b, k, e = { [item ID] = count } }; ["\1" .. guild] = { [item ID] = count }
local function Index(key)
    if index[key] then return index[key] end
    local rec = DB().chars[key]
    if not rec then return nil end
    local x = { b = {}, k = {}, e = {} }
    for k, v in pairs(rec.f) do
        local kind, item = k:match("^([bk])(%d+)")
        if not kind and k:match("^e%d") then kind, item = "e", tostring(v):match("^(%d+)") end
        item = tonumber(item)
        if kind and item then x[kind][item] = (x[kind][item] or 0) + (kind == "e" and 1 or N(v)) end
    end
    index[key] = x
    return x
end
local function GuildIndex(guild)
    local key = "\1" .. guild
    if index[key] then return index[key] end
    local rec = DB().guilds[guild]
    if not rec then return nil end
    local x = {}
    for k, v in pairs(rec.f) do
        local item = tonumber(k:match("^%d+:(%d+)"))
        if item then x[item] = (x[item] or 0) + N(v) end
    end
    index[key] = x
    return x
end
local function Changed(key, guild)
    if key then index[key] = nil end
    if guild then index["\1" .. guild] = nil end
    ns.Fire("INVENTORY_CHANGED", key, guild)
end

---------------------------------------------------------------------------
-- Reading this character
---------------------------------------------------------------------------
local function BagIDs()
    local BI, list = Enum and Enum.BagIndex, {}
    for bag = 0, (NUM_BAG_SLOTS or 4) do list[#list + 1] = bag end
    if BI and BI.ReagentBag and BI.ReagentBag > (NUM_BAG_SLOTS or 4) then list[#list + 1] = BI.ReagentBag end
    local keys = (BI and BI.Keyring) or KEYRING_CONTAINER
    if keys then list[#list + 1] = keys end
    return list
end
local function BankIDs()
    local BI, list, bags = Enum and Enum.BagIndex, {}, {}
    for _, bag in ipairs(BagIDs()) do bags[bag] = true end
    -- (-1, the bank of older clients, is the keyring on Forever)
    local function Take(bag) if bag and not bags[bag] then bags[bag] = true list[#list + 1] = bag end end
    Take((BI and BI.Bank) or BANK_CONTAINER or -1)
    if BI and BI.CharacterBankTab_1 then
        for i = 1, 9 do Take(BI["CharacterBankTab_" .. i]) end
    else
        for bag = (NUM_BAG_SLOTS or 4) + 1, (NUM_BAG_SLOTS or 4) + (NUM_BANKBAGSLOTS or 7) do Take(bag) end
    end
    return list
end
-- adds the items of these bags to f; false: no bag has a slot (not loaded, or not at the bank)
local function ReadBags(ids, kind, f)
    local any, used, all = false, 0, 0
    local keys = (Enum and Enum.BagIndex and Enum.BagIndex.Keyring) or KEYRING_CONTAINER
    if not C_Container then return false end
    for _, bag in ipairs(ids) do
        local slots = N(Plain(ns.Safe(C_Container.GetContainerNumSlots, bag)))
        any = any or slots > 0
        if bag ~= keys then all = all + slots end
        for slot = 1, slots do
            local info = Plain(ns.Safe(C_Container.GetContainerItemInfo, bag, slot))
            if type(info) == "table" then
                if bag ~= keys then used = used + 1 end
                local id = Plain(info.itemID)
                local item = Inv.ItemString(info.hyperlink) or (id and tostring(id))
                if item then f[kind .. item] = tostring(N(f[kind .. item]) + math.max(1, N(Plain(info.stackCount)))) end
            end
        end
    end
    return any, used .. "/" .. all
end

local bankOpen, dirty, started = false, true, false
local sent        -- the snapshot the team has (its checksum: rec.h), nil: unknown since the login
local due, lastSent = nil, -math.huge
local function Due(seconds)
    local at = GetTime() + seconds
    if not due or at < due then due = at end
end

local function Keep(old, f, kind) for k, v in pairs(old) do if k:match("^" .. kind .. "%d") then f[k] = v end end end
-- the snapshot of the character logged in, read again if something changed
local function Own()
    local key = Me()
    if not key then return nil end
    local rec = DB().chars[key]
    if rec and rec.own and not dirty then return rec end
    if not started then return rec end
    dirty = false
    local old = rec and rec.f or {}
    local f = { c = Plain((select(2, UnitClass("player")))), g = Plain((ns.Safe(GetGuildInfo, "player"))) }
    if f.g then f.g = f.g:gsub("[;=]", " ") elseif ns.Safe(IsInGuild) then f.g = old.g end
    for slot = 1, 19 do f["e" .. slot] = Inv.ItemString(GetInventoryItemLink("player", slot)) end
    local any, slots = ReadBags(BagIDs(), "b", f)
    if any then f.B, f.U = "1", slots else Keep(old, f, "b") f.B, f.U = old.B, old.U end
    any = false
    if bankOpen then any, slots = ReadBags(BankIDs(), "k", f) end
    if any then f.K, f.V = tostring(time()), slots else Keep(old, f, "k") f.K, f.V = old.K, old.V end
    -- (looked at the bank and nothing changed there: only a new time, not worth a message)
    local gear, other = false, false
    for k, v in pairs(f) do if old[k] ~= v and k ~= "K" then if k:sub(1, 1) == "e" then gear = true else other = true end end end
    for k in pairs(old) do if f[k] == nil then if k:sub(1, 1) == "e" then gear = true else other = true end end end
    if not (gear or other) and old.K and f.K then f.K = old.K end
    if rec and rec.own and not (gear or other) and old.K == f.K then return rec end
    rec = { own = true, at = time(), f = f, h = rec and rec.own and rec.h or nil }
    DB().chars[key] = rec
    Changed(key)
    -- gear right away (as Item Compare does), the bags at most every "every" seconds
    if gear then Due(2) end
    if other or old.K ~= f.K then Due(math.max(5, lastSent + N(S().every) - GetTime())) end
    return rec
end

local Look = ns.Coalesce(function() if started then Own() end end, 1)
local function Touched() dirty = true Look() end
for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_GUILD_UPDATE" }) do ns.On(ev, Touched) end
-- (an enchant put on a worn item fires only this one)
ns.On("UNIT_INVENTORY_CHANGED", function(unit) if unit == "player" then Touched() end end)
ns.On("BANKFRAME_OPENED", function() bankOpen = true C_Timer.After(0.5, Touched) end)
ns.On("BANKFRAME_CLOSED", function() bankOpen = false end)

---------------------------------------------------------------------------
-- The guild bank: read while it is open. The game sends a tab only when asked for it, so each
-- tab this character may see is asked for once per visit.
---------------------------------------------------------------------------
local gbOpen = false
local gb   -- { tabs = { [tab] = arrived }, ask = { tabs still to ask for }, waiting = tab, at }
local GuildSend
local function Guild() return (Plain((ns.Safe(GetGuildInfo, "player"))) or ""):gsub("[;=]", " ") end
local function ReadGuildBank()
    local guild = Guild()
    if not gb or guild == "" or not next(gb.tabs) then return end
    local rec = DB().guilds[guild] or { t = 0, f = {} }
    local f = {}
    for k, v in pairs(rec.f) do
        local tab = tonumber(k:match("^(%d+):"))
        if not gb.tabs[tab] and tab <= gb.count then f[k] = v end   -- (not seen this time: as it was)
    end
    for tab in pairs(gb.tabs) do
        for slot = 1, (MAX_GUILDBANK_SLOTS_PER_TAB or 98) do
            local item = Inv.ItemString(Plain(ns.Safe(GetGuildBankItemLink, tab, slot)))
            if item then
                local _, n = ns.Safe(GetGuildBankItemInfo, tab, slot)
                local k = tab .. ":" .. item
                f[k] = tostring(N(f[k]) + math.max(1, N(Plain(n))))
            end
        end
    end
    local new = rec.t == 0 or Text(f) ~= Text(rec.f)
    DB().guilds[guild] = { t = new and time() or rec.t, seen = time(), f = f }
    if new then Changed(nil, guild) gb.changed = guild end
end
local ReadSoon
ReadSoon = ns.Coalesce(function()
    if not gb then return end
    if gb.waiting then ReadSoon() return end   -- (only once every tab was asked for)
    gb.read = false
    ReadGuildBank()
end, 1.5)
local function AskTab()
    if not gb then return end
    gb.waiting = table.remove(gb.ask, 1)
    gb.at = GetTime()
    if gb.waiting then ns.Safe(QueryGuildBankTab, gb.waiting) end
end
local function OpenGuildBank()
    if gb or not gbOpen or not S().guildBank or not GetGuildBankItemLink then return end
    gb = { tabs = {}, ask = {}, count = N(Plain((ns.Safe(GetNumGuildBankTabs)))) }
    for tab = 1, gb.count do
        local _, _, visible = ns.Safe(GetGuildBankTabInfo, tab)
        if Plain(visible) then gb.ask[#gb.ask + 1] = tab end
    end
    AskTab()
end
local function CloseGuildBank()
    gbOpen = false
    if not gb then return end
    if gb.read and not gb.waiting then ReadGuildBank() end
    local guild = gb.changed
    gb = nil
    if guild then GuildSend(guild) end
end
ns.On("GUILDBANKBAGSLOTS_CHANGED", function()
    if not gb then return end
    if gb.waiting then gb.tabs[gb.waiting] = true AskTab() end
    gb.read = true
    ReadSoon()
end)
ns.On("GUILDBANKFRAME_OPENED", function() gbOpen = true C_Timer.After(0.5, OpenGuildBank) end)
ns.On("GUILDBANKFRAME_CLOSED", CloseGuildBank)
local GB_TYPE = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(what) if GB_TYPE and what == GB_TYPE then gbOpen = true C_Timer.After(0.5, OpenGuildBank) end end)
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(what) if GB_TYPE and what == GB_TYPE then CloseGuildBank() end end)

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local wanted, wantedAt = {}, nil       -- [team key] = true: gets the whole snapshot
local wantedO = {}                     -- { at, list = { [own character] = { [team key] = true } } }
local wantedG = {}                     -- [guild] = { at, keys = { [team key] = true } }
local function Shares() return S().share ~= false end
local function Want(key) if Shares() then wanted[key] = true wantedAt = wantedAt or GetTime() end end
-- one asked: to that one; several: to the whole team
local function SendTo(text, keys)
    local one, n = nil, 0
    for key in pairs(keys) do if ns.IsOnline(key) then one, n = key, n + 1 end end
    if n > 0 then ns.SendLong(text, n == 1 and ns.WhisperTarget(one) or nil, "BULK") end
end
local function Everyone()
    local all = {}
    for key in pairs(ns.db.team) do if not ns.IsSelf(key) then all[key] = true end end
    return all
end
local function Short(text) ns.SendToTeam(text, true, "BULK", ns.bulkPrefix) end

local function Publish()
    local rec = Own()
    due = nil
    if not rec or not Shares() then return end
    local h = Hash(rec.f)
    if rec.h == h then sent = sent or ns.CopyTable(rec.f) return end
    local list = {}
    if sent and rec.h then
        for k, v in pairs(rec.f) do if sent[k] ~= v then list[#list + 1] = k .. "=" .. v end end
        for k in pairs(sent) do if rec.f[k] == nil then list[#list + 1] = k .. "=" end end
    end
    local text = "TID:" .. tostring(rec.h) .. ":" .. h .. ":" .. table.concat(list, ";")
    rec.h, sent, lastSent = h, ns.CopyTable(rec.f), GetTime()
    if #list == 0 or #text > 660 then   -- (first time, or so much that the whole is no longer)
        for key in pairs(Everyone()) do wanted[key] = true end
        wantedAt = GetTime()
    elseif #text <= 240 then Short(text)
    else SendTo(text, Everyone()) end
end
GuildSend = function(guild, key)
    if not (Shares() and S().guildBank) then return end
    wantedG[guild] = wantedG[guild] or { at = GetTime() + 1 + math.random() * 5, keys = {} }
    if key then wantedG[guild].keys[key] = true
    else wantedG[guild].at, wantedG[guild].keys = 0, Everyone() end
end

local function HelloText(key)
    local rec = Own()
    local mine = rec and Shares() and rec.h or "-"
    local known = key and DB().chars[key]
    local guild = rec and rec.f.g or ""
    local bank = S().guildBank and DB().guilds[guild]
    return ("TIH:%s:%s:%d:%s"):format(mine, key and (known and known.h or "0") or "-", bank and bank.t or 0, S().guildBank and guild or "")
end
-- the account's characters that aren't logged in: their snapshots stay as they are
local altHash = {}
local function AltHash(key)
    altHash[key] = altHash[key] or Hash(DB().chars[key].f)
    return altHash[key]
end
local function AltsText()
    local list = {}
    if Shares() then
        for key, rec in pairs(DB().chars) do if rec.own and not ns.IsSelf(key) then list[#list + 1] = key .. "=" .. AltHash(key) end end
        table.sort(list)
    end
    return "TIA:" .. ns.Data.AccountId() .. ":" .. table.concat(list, ";")
end
local seen, hello, helloAt = {}, {}, nil   -- said hello to; to say hello to
ns.Listen("XP_RECEIVED", function(key)
    if not key or ns.IsSelf(key) or seen[key] then return end
    seen[key], hello[key] = true, true
    helloAt = helloAt or GetTime() + 5
end)
local lastAll = 0
local function Fighting() return Plain(ns.Safe(UnitAffectingCombat, "player")) ~= false end
C_Timer.NewTicker(1, function()
    if not (ns.ready and started and ns.db) then return end
    local now = GetTime()
    if gb and gb.waiting and now - gb.at > 3 then AskTab() end   -- (a tab that didn't come)
    if Fighting() then return end
    if due and now >= due then Publish() end
    if helloAt and now >= helloAt and not due then
        for key in pairs(hello) do
            if ns.IsOnline(key) then ns.SendAddon(HelloText(key), "WHISPER", ns.WhisperTarget(key), "BULK", nil, ns.bulkPrefix) end
        end
        SendTo(AltsText(), hello)
        hello, helloAt = {}, nil
    end
    if now - lastAll > HELLO then
        lastAll = now
        for key in pairs(seen) do if not ns.IsOnline(key) then seen[key] = nil end end
        Short(HelloText())
        SendTo(AltsText(), Everyone())
    end
    if wantedAt and now - wantedAt >= 3 then
        local rec, keys = Own(), wanted
        wanted, wantedAt = {}, nil
        if rec and rec.h and sent then SendTo("TIS:" .. ns.Pack(Text(sent)), keys) end
    end
    if wantedO.at and now - wantedO.at >= 3 then
        local list = wantedO.list
        wantedO = {}
        for key, keys in pairs(list) do
            local rec = DB().chars[key]
            if rec and rec.own then SendTo("TIO:" .. ns.Pack(table.concat({ key, ns.Data.AccountId(), rec.at or 0, Text(rec.f) }, "\n")), keys) end
        end
    end
    for guild, w in pairs(wantedG) do
        if now >= w.at then
            wantedG[guild] = nil
            local bank = DB().guilds[guild]
            if bank then SendTo("TIG:" .. ns.Pack(guild .. "\n" .. bank.t .. "\n" .. Text(bank.f)), w.keys) end
        end
    end
end)

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local asked = {}
local accountOf = {}   -- [team key] = its account's id, as heard
local function Ask(key, guild)
    local what = key .. "\1" .. (guild or "")
    if asked[what] and GetTime() - asked[what] < ASK_AGAIN then return end
    asked[what] = GetTime()
    ns.SendAddon(guild and "TIR:" .. guild or "TIR", "WHISPER", ns.WhisperTarget(key), "BULK", nil, ns.bulkPrefix)
end
local function Store(key, f, h)
    local old = DB().chars[key]
    DB().chars[key] = { at = time(), f = f, h = h, own = old and old.own, acc = old and old.acc }
    Changed(key)
end
ns.Listen("TEAM_MESSAGE", function(key, _, text)
    if type(text) ~= "string" or text:sub(1, 2) ~= "TI" or ns.IsSelf(key) or not started then return end
    local rec = DB().chars[key]
    if text == "TIR" then Want(key) return end

    local acc, others = text:match("^TIA:([^:]*):(.*)$")
    if acc then
        if acc == "" or acc == ns.Data.AccountId() then return end
        accountOf[key] = acc
        if rec then rec.acc = acc end
        local need = {}
        for name, sum in others:gmatch("([^;=]+)=(%x+)") do
            local c = DB().chars[name]
            if c and c.h == sum then c.acc = acc
            elseif not (c and c.own) and not ns.IsSelf(name) and not (asked["\2" .. name] and GetTime() - asked["\2" .. name] < ASK_AGAIN) then
                asked["\2" .. name] = GetTime()
                need[#need + 1] = name
            end
        end
        if #need > 0 then ns.SendLong("TIN:" .. table.concat(need, ";"), ns.WhisperTarget(key), "BULK") end
        return
    end
    others = text:match("^TIN:(.+)$")
    if others then
        for name in others:gmatch("[^;]+") do
            local c = DB().chars[name]
            if Shares() and c and c.own and not ns.IsSelf(name) then
                wantedO.at, wantedO.list = wantedO.at or GetTime(), wantedO.list or {}
                wantedO.list[name] = wantedO.list[name] or {}
                wantedO.list[name][key] = true
            end
        end
        return
    end

    local h, known, t, guild = text:match("^TIH:([^:]*):([^:]*):(%d+):(.*)$")
    if h then
        if h ~= "-" and not (rec and rec.h == h) then Ask(key) end
        local own = Own()
        if known ~= "-" and own and own.h and own.h ~= known then Want(key) end
        if guild ~= "" and S().guildBank then
            local mine = DB().guilds[guild]
            if N(t) > (mine and mine.t or 0) then Ask(key, guild)
            elseif mine and mine.t > N(t) then GuildSend(guild, key) end
        end
        return
    end

    local before, after, list = text:match("^TID:([^:]*):([^:]*):(.*)$")
    if before then
        if rec and rec.h == after then return end
        if not rec or rec.h ~= before then Ask(key) return end
        local f = ns.CopyTable(rec.f)
        for k, v in list:gmatch("([^;=]+)=([^;]*)") do f[k] = v ~= "" and v or nil end
        if Hash(f) == after then Store(key, f, after) else Ask(key) end
        return
    end

    guild = text:match("^TIR:(.+)$")
    if guild then GuildSend(guild, key) return end
    local what, body = text:match("^(TI[SGO]):(.*)$")
    local plain = what and ns.Unpack(body)
    if not plain then return end
    if what == "TIS" then
        local f = FromText(plain)
        Store(key, f, Hash(f))
        DB().chars[key].acc = DB().chars[key].acc or accountOf[key]
    elseif what == "TIO" then
        local name, id, at, items = plain:match("^([^\n]+)\n([^\n]+)\n(%d+)\n(.*)$")
        local old = name and DB().chars[name]
        if name and not (old and old.own) and not ns.IsSelf(name) then
            local f = FromText(items)
            DB().chars[name] = { at = N(at), f = f, h = Hash(f), acc = id }
            Changed(name)
        end
    elseif S().guildBank then
        local name, at, items = plain:match("^([^\n]+)\n(%d+)\n(.*)$")
        local mine = name and DB().guilds[name]
        if name and N(at) >= (mine and mine.t or 0) then
            wantedG[name] = nil   -- (somebody was faster with the same)
            if not mine or N(at) > mine.t then
                DB().guilds[name] = { t = N(at), seen = N(at), f = FromText(items) }
                Changed(nil, name)
            end
        end
    end
end)

---------------------------------------------------------------------------
-- Reading it (the public part)
---------------------------------------------------------------------------
-- how many of an item (ID, item string or link) a character has: bags, bank, worn, guild bank of its
-- guild. nil: not known (never seen). No values at all: nothing known of this character
function Inv.CountsOf(key, item)
    local id = Inv.ItemID(item)
    if key and ns.IsSelf(key) then Own() end
    local rec = key and DB().chars[key]
    if not (id and rec) then return nil end
    local x, guild = Index(key), rec.f.g and GuildIndex(rec.f.g)
    return rec.f.B and (x.b[id] or 0) or nil, rec.f.K and (x.k[id] or 0) or nil, x.e[id] or 0, guild and (guild[id] or 0) or nil
end
-- everybody known: { { key, own = of this account, team = in the active profile's team, account = its account's
-- name (nil: unknown), accountId, class, guild, online,
-- at = last change / heard, bank = its bank as of then, known = false: nothing yet }, ... },
-- the team in its order, then the others of all accounts, by account and name
function Inv.Characters()
    local out, chars, done = {}, DB().chars, {}
    Own()
    local names = {}
    local function Account(key, rec)
        local id = rec and rec.own and ns.Data.AccountId() or rec and rec.acc or select(3, ns.Data.AccountOfChar(key))
        if id and names[id] == nil then names[id] = ns.Data.AccountNameOf(id) or false end
        return id, id and names[id] or nil
    end
    local function Add(key, team, id, account)
        if not id then id, account = Account(key, chars[key]) end
        local rec, m = chars[key], ns.db.team[key]
        done[key] = true
        out[#out + 1] = { key = key, own = rec and rec.own or false, team = team, account = account, accountId = id, class = rec and rec.f.c or m and m.class or nil,
            guild = rec and rec.f.g, online = ns.IsOnline(key) and true or false, at = rec and rec.at,
            bank = rec and tonumber(rec.f.K), known = rec ~= nil }
    end
    for _, key in ipairs(ns.SortedMembers()) do Add(key, true) end
    local rest = {}
    -- (someone whose account isn't known only counts while in one of the profiles)
    for key, rec in pairs(chars) do
        if not done[key] then
            local id, account = Account(key, rec)
            if id or #ns.ProfilesOf(key) > 0 then rest[#rest + 1] = { key, id, account } end
        end
    end
    table.sort(rest, function(a, b)
        if (a[3] or "~") ~= (b[3] or "~") then return (a[3] or "~") < (b[3] or "~") end
        return a[1] < b[1]
    end)
    for _, e in ipairs(rest) do Add(e[1], false, e[2], e[3]) end
    return out
end
-- the same list for one item, with bags, bank, worn, total (bags + bank), guildBank
function Inv.Counts(item)
    local out = Inv.Characters()
    for _, c in ipairs(out) do
        c.bags, c.bank, c.worn, c.guildBank = Inv.CountsOf(c.key, item)
        c.total = (c.bags or 0) + (c.bank or 0)
    end
    return out
end
-- all items at a place, "BAGS" or "BANK": { [item string] = count }; nil: never seen
function Inv.Items(key, where)
    if key and ns.IsSelf(key) then Own() end
    local rec, kind = key and DB().chars[key], where == "BANK" and "k" or "b"
    if not rec or not rec.f[where == "BANK" and "K" or "B"] then return nil end
    local out = {}
    for k, v in pairs(rec.f) do if k:match("^" .. kind .. "%d") then out[k:sub(2)] = N(v) end end
    return out
end
-- used and all slots of the bags (without the keyring) or the bank; nil: not known
function Inv.Slots(key, where)
    if key and ns.IsSelf(key) then Own() end
    local rec = key and DB().chars[key]
    local used, all = tostring(rec and rec.f[where == "BANK" and "V" or "U"] or ""):match("^(%d+)/(%d+)$")
    return tonumber(used), tonumber(all)
end
-- what it wears: { [inventory slot] = item string }, and when that was last heard; nil: not known
function Inv.Equipped(key)
    if key and ns.IsSelf(key) then Own() end
    local rec = key and DB().chars[key]
    if not rec then return nil end
    local out = {}
    for slot = 1, 19 do out[slot] = rec.f["e" .. slot] end
    return out, rec.at
end
-- { { name, at = last looked at, changed }, ... }
function Inv.GuildBanks()
    local out = {}
    for name, g in pairs(DB().guilds) do out[#out + 1] = { name = name, at = g.seen, changed = g.t } end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
-- { [item string] = count }, or of one tab; nil: never seen
function Inv.GuildBank(name, tab)
    local rec = name and DB().guilds[name]
    if not rec then return nil end
    local out = {}
    for k, v in pairs(rec.f) do
        local at, item = k:match("^(%d+):(.+)$")
        if item and (not tab or tonumber(at) == tab) then out[item] = (out[item] or 0) + N(v) end
    end
    return out
end
-- fn(full name) after a character's items changed, fn(nil, guild) after a guild bank did
function Inv.Listen(fn) if type(fn) == "function" then ns.Listen("INVENTORY_CHANGED", fn) end end
-- asks the team members online for all they have
function Inv.Request()
    wipe(asked)
    wipe(seen)   -- (and the hello again, for the accounts' other characters)
    local n = 0
    for key in pairs(Everyone()) do if ns.IsOnline(key) then n = n + 1 Ask(key) end end
    return n
end

-- "Share" was switched on again: what changed in the meantime
function Inv.ShareNow() dirty = true Due(1) end
-- a character deleted on the Dashboard (Data.lua)
function Inv.Forget(key) if DB().chars[key] then DB().chars[key] = nil Changed(key) end end

function Inv.Report(add)
    add(("-- Team Inventory: bank ids %s, bag ids %s, HUF counts %s"):format(table.concat(BankIDs(), ","), table.concat(BagIDs(), ","), tostring(Inv.HUFCounts and Inv.HUFCounts())))
    for key, rec in pairs(DB().chars) do
        local n = { b = 0, k = 0, e = 0 }
        for k in pairs(rec.f) do local kind = k:match("^([bke])%d") if kind then n[kind] = n[kind] + 1 end end
        add(("  %s%s acc=%s: worn %d, bags %d, bank %s, h=%s, %s"):format(ns.Repr(key), rec.own and " (own)" or "", tostring(rec.acc), n.e, n.b, rec.f.K and n.k or "never", tostring(rec.h), ns.Ago(rec.at)))
    end
    for i, g in ipairs(Inv.GuildBanks()) do add(("  guild bank %d: seen %s, changed %s"):format(i, ns.Ago(g.at), ns.Ago(g.changed))) end
end

-- the bags aren't there right after the login. Characters only the old module knows start with
-- what they wore, until they are heard
ns.OnLogin(function()
    C_Timer.After(5, function()
        local old = MMTDB.moduleData and MMTDB.moduleData.ItemCompare and MMTDB.moduleData.ItemCompare.equipment
        for key, e in pairs(type(old) == "table" and not DB().taken and old or {}) do
            if not DB().chars[key] and type(e) == "table" and type(e.items) == "table" and not ns.IsSelf(key) then
                local f = {}
                for slot, item in pairs(e.items) do f["e" .. slot] = item end
                DB().chars[key] = { at = e.time or time(), f = f, h = "old" }
            end
        end
        DB().taken = true
        started, dirty, lastAll = true, true, GetTime()
        Due(3)
        Own()
    end)
end)
-- the last changes: the team gets them after the next login
ns.On("PLAYER_LOGOUT", function() if started then pcall(Own) end end)
