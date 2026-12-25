-- MMT: class reagents in the Info window (Ankh, Symbol of Kings, candles, ...) and a
-- warning when a character runs low on them.
--
-- Every client counts its own character's reagents (bags) and sends them with the
-- heartbeat: "rg=<itemID>x<count>[.<itemID>x<count>...][.e]"; ".e" = the character has
-- the Legacy perk "Reagent Economy" (class abilities need no vendor reagents). Only
-- reagents of abilities the character knows count (or that it carries).
-- Colours and warnings come from the settings of the client that shows them
-- (ns.db.xp.reagent...: cogwheel of the column). The warning is shown by the client that
-- gets the notes (FTL leader, see ns.NoticeLeader), once when a character gets down to its
-- limit and once when it has none left; it warns again only after a refill. It also works
-- while the column is off.

local _, ns = ...

-- per class: { item ID, name (until the client has it), spells that use it (any known
-- one counts; not = a higher rank that uses something else instead), kind (druid) }
local REAGENTS = {
    PALADIN = {
        { 21177, "Symbol of Kings", { 25782, 25916, 25894, 25918, 25890, 25895, 25898, 25899 } },   -- greater blessings
    },
    SHAMAN = {
        { 17030, "Ankh", { 20608, 21169 } },                            -- Reincarnation
    },
    PRIEST = {
        { 17028, "Holy Candle", { 21562 }, without = 21564 },           -- Prayer of Fortitude, rank 1
        { 17029, "Sacred Candle", { 21564, 27681, 27683 } },            -- rank 2, Prayers of Spirit and Shadow Protection
    },
    DRUID = {
        { 17034, "Maple Seed", { 20484 }, without = 20739, kind = "SEED" },          -- Rebirth, rank 1 to 5
        { 17035, "Stranglethorn Seed", { 20739 }, without = 20742, kind = "SEED" },
        { 17036, "Ashwood Seed", { 20742 }, without = 20747, kind = "SEED" },
        { 17037, "Hornbeam Seed", { 20747 }, without = 20748, kind = "SEED" },
        { 17038, "Ironwood Seed", { 20748 }, kind = "SEED" },
        { 17021, "Wild Berries", { 21849 }, without = 21850, kind = "GIFT" },        -- Gift of the Wild, rank 1 and 2
        { 17026, "Wild Thornroot", { 21850 }, kind = "GIFT" },
    },
    MAGE = {
        { 17020, "Arcane Powder", { 23028 } },                          -- Arcane Brilliance
    },
}
local BY_ID = {}   -- [item ID] = { class, name, kind }
for class, list in pairs(REAGENTS) do
    for _, r in ipairs(list) do BY_ID[r[1]] = { class = class, name = r[2], kind = r.kind } end
end
ns.REAGENT_DEFAULTS = { PALADIN = 20, SHAMAN = 2, PRIEST = 10, DRUID = 5, MAGE = 0 }

-- the Legacy perk "Reagent Economy": its spell, and the Legacy tree it is in ("Resourcefulness")
local PERK_SPELL = 1225503
local PERK_TREE = 1189

---------------------------------------------------------------------------
-- Own character
---------------------------------------------------------------------------
local function Knows(id)
    local SB = C_SpellBook
    if SB and SB.IsSpellKnown then
        local ok, k = pcall(SB.IsSpellKnown, id)
        if ok and not ns.IsSecret(k) and k then return true end
    end
    if IsPlayerSpell then
        local ok, k = pcall(IsPlayerSpell, id)
        if ok and not ns.IsSecret(k) and k then return true end
    end
    return false
end

local function SpellName(id)
    if not (id and C_Spell and C_Spell.GetSpellName) then return nil end
    local ok, n = pcall(C_Spell.GetSpellName, id)
    return ok and not ns.IsSecret(n) and n or nil
end

-- is this Legacy node the perk, with its point really spent (not only planned)?
local function IsPerkNode(config, node)
    local T = C_Traits
    local info = ns.Safe(T.GetNodeInfo, config, node)
    if type(info) ~= "table" then return false end
    local name = SpellName(PERK_SPELL)
    for _, entry in ipairs(info.entryIDsWithCommittedRanks or {}) do
        local e = ns.Safe(T.GetEntryInfo, config, entry)
        local d = type(e) == "table" and e.definitionID and ns.Safe(T.GetDefinitionInfo, e.definitionID)
        if type(d) == "table" and d.spellID then
            if d.spellID == PERK_SPELL or (name and SpellName(d.spellID) == name) then return true end
        end
    end
    return false
end

local function FindPerk()
    if Knows(PERK_SPELL) then return true end
    local T = C_Traits
    if not (T and T.GetConfigIDByTreeID and T.GetTreeNodes and T.GetNodeInfo and T.GetEntryInfo and T.GetDefinitionInfo) then return false end
    local config = ns.Safe(T.GetConfigIDByTreeID, PERK_TREE)
    if not config then return false end
    for _, node in ipairs(ns.Safe(T.GetTreeNodes, PERK_TREE) or {}) do
        if IsPerkNode(config, node) then return true end
    end
    return false
end

local perk = false
local ready = false  -- false: just logged in, bags and perks may not be loaded yet (nothing is sent)
local own          -- { list = { { id, n }, ... }, perk }, nil: count again
local function Own()
    if own then return own end
    local _, class = UnitClass("player")
    local count = (C_Item and C_Item.GetItemCount) or GetItemCount
    own = { list = {}, perk = perk }
    for _, r in ipairs(REAGENTS[class] or {}) do
        local n = count and ns.Safe(count, r[1])
        n = not ns.IsSecret(n) and tonumber(n) or 0
        local uses = false
        for _, spell in ipairs(r[3]) do uses = uses or Knows(spell) end
        if uses and r.without and Knows(r.without) then uses = false end
        if uses then own.list[#own.list + 1] = { id = r[1], n = n } end
    end
    return own
end

ns.CoreHeartbeat("rg", function()
    if not ready then return nil end
    local o = Own()
    if #o.list == 0 then return nil end
    local parts = {}
    for i, e in ipairs(o.list) do parts[i] = e.id .. "x" .. e.n end
    if o.perk then parts[#parts + 1] = "e" end
    return table.concat(parts, ".")
end)

---------------------------------------------------------------------------
-- Any member: { list = { { id, n, at = limit }, ... } scarcest first, perk, quiet = the
-- perk makes the count unimportant }, nil: needs none / not known
---------------------------------------------------------------------------
local function Limit(class)
    local at = ns.db.xp.reagentAt
    return tonumber(at and at[class]) or ns.REAGENT_DEFAULTS[class] or 0
end

function ns.ReagentsOf(key, s)
    local got
    if ns.IsSelf(key) then got = Own()
    else
        local v = s and s.ext and s.ext.rg
        if not v then return nil end
        got = { list = {}, perk = false }
        for part in v:gmatch("[^%.]+") do
            local id, n = part:match("^(%d+)x(%d+)$")
            if id then got.list[#got.list + 1] = { id = tonumber(id), n = tonumber(n) }
            elseif part == "e" then got.perk = true end
        end
    end
    local out = { list = {}, perk = got.perk, quiet = got.perk and ns.db.xp.reagentPerk ~= false }
    local druid = ns.db.xp.reagentDruid or "BOTH"
    for _, e in ipairs(got.list) do
        local r = BY_ID[e.id]
        if r and (not r.kind or druid == "BOTH" or druid == r.kind) then
            out.list[#out.list + 1] = { id = e.id, n = e.n, at = Limit(r.class) }
        end
    end
    if #out.list == 0 then return nil end
    table.sort(out.list, function(a, b) if a.n ~= b.n then return a.n < b.n end return a.id < b.id end)
    return out
end

local function Name(id)
    local n = C_Item and C_Item.GetItemNameByID and ns.Safe(C_Item.GetItemNameByID, id)
    return n or (BY_ID[id] and BY_ID[id].name) or ("item " .. id)
end
local function Icon(id)
    local tex = C_Item and C_Item.GetItemIconByID and ns.Safe(C_Item.GetItemIconByID, id)
    return ("|T%s:0:0:0:0:64:64:6:58:6:58|t"):format(tostring(tex or "Interface\\Icons\\INV_Misc_QuestionMark"))
end

-- 0 enough, 1 at or below the limit, 2 none left (limit 0: never)
local function Level(e)
    if e.at <= 0 or e.n > e.at then return 0 end
    return e.n == 0 and 2 or 1
end
local COLOUR = { [1] = { 1, 0.85, 0.2 }, [2] = { 1, 0.3, 0.3 } }

---------------------------------------------------------------------------
-- The column
---------------------------------------------------------------------------
local function XGet(key, default)
    return function() local v = ns.db.xp[key] if v == nil then return default end return v end,
           function(v) ns.db.xp[key] = v ns.UpdateXPWindow() end
end
local function LimitSlider(class, label, max)
    return { "Slider", label, 0, max, 1, function() return Limit(class) end, function(v)
        ns.db.xp.reagentAt = ns.db.xp.reagentAt or {}
        ns.db.xp.reagentAt[class] = v
        ns.UpdateXPWindow()
    end }
end
local function Check(text, key, tip)
    local get, set = XGet(key, true)
    return { "Check", text, get, set, tip }
end
local druidGet, druidSet = XGet("reagentDruid", "BOTH")

ns.RegisterXPPiece{ id = "reagents", title = "Class Reagents", side = "LEFT", on = false, before = "gold", icon = "START",
    sample = "|TInterface\\Icons\\INV_Jewelry_Talisman_06:0:0:0:0:64:64:6:58:6:58|t 5",
    tip = "The reagents a character needs for its class abilities, e.g. Ankh or Symbol of Kings (several: the one it has the fewest of). Limits and the warning: cogwheel.",
    options = {
        Check("Warn when low on reagents", "reagentWarn",
            "The leader's client warns once when a character gets down to the limit below, and once more when it has none left. Also works while this column is off."),
        Check("Not with \"Reagent Economy\"", "reagentPerk",
            "No warning and a grey number for characters with the Legacy perk \"Reagent Economy\": their abilities need no reagents from vendors."),
        { "Note", "Low at or below (0 = no warning):" },
        LimitSlider("PALADIN", "Paladin", 100),
        LimitSlider("SHAMAN", "Shaman", 20),
        LimitSlider("PRIEST", "Priest", 60),
        LimitSlider("DRUID", "Druid", 60),
        LimitSlider("MAGE", "Mage", 60),
        { "Cycle", "Druid counts", { { value = "BOTH", text = "Rebirth and Gift of the Wild" }, { value = "SEED", text = "Only Rebirth" },
            { value = "GIFT", text = "Only Gift of the Wild" } }, druidGet, druidSet },
        { "Note", "Raid warning and sound: Alerts page, as for bags and quest log." },
    },
    hidden = function()
        for _, key in ipairs(ns.SortedMembers()) do
            if ns.ReagentsOf(key, ns.status[key]) then return false end
        end
        return true
    end,
    text = function(key, s)
        local r = ns.ReagentsOf(key, s)
        local e = r and r.list[1]
        if not e then return nil end
        local c = r.quiet and { 0.6, 0.6, 0.6 } or COLOUR[Level(e)]
        return Icon(e.id) .. " " .. (c and (ns.XPHex(c[1], c[2], c[3]) .. e.n .. "|r") or e.n)
    end }

-- lines of the row's tooltip
function ns.ReagentTooltip(tip, key, s)
    local r = ns.ReagentsOf(key, s)
    if not r then return end
    for _, e in ipairs(r.list) do
        local c = r.quiet and { 0.6, 0.6, 0.6 } or COLOUR[Level(e)] or { 1, 1, 1 }
        tip:AddDoubleLine(Name(e.id), tostring(e.n), 1, 1, 1, c[1], c[2], c[3])
    end
    if r.perk then tip:AddDoubleLine("Legacy perk", "Reagent Economy", 1, 1, 1, 0.6, 0.6, 0.6) end
end

---------------------------------------------------------------------------
-- The warning. Levels are followed on every client (the leader may change), shown only by
-- the one that gets the notes.
---------------------------------------------------------------------------
local levels = {}          -- [team key .. item ID] = level last seen
local started = false      -- false: the first seconds after login (the team isn't known yet)
local quietUntil = 0       -- after a /reload: what is low already was told before

local function CheckMember(key)
    if not (started and ns.ready and key) then return end
    local r = ns.ReagentsOf(key, ns.status[key])
    for _, e in ipairs(r and r.list or {}) do
        local id = key .. ":" .. e.id
        local level = r.quiet and 0 or Level(e)
        local old = levels[id]
        levels[id] = level
        if level > (old or 0) and (old or GetTime() >= quietUntil) and ns.db.xp.reagentWarn ~= false and ns.IsNoticeLeaderHere() then
            ns.AddWarning(key, "REAG", e.n, Name(e.id))
        end
    end
end
ns.CheckReagents = CheckMember

ns.Listen("XP_RECEIVED", function(key) CheckMember(key) end)
local function CheckOwn()
    own = nil
    CheckMember(ns.Resolve(ns.PlayerFull()) or ns.PlayerFull())
end
local CheckSoon = ns.Coalesce(CheckOwn, 0.5)
ns.On("BAG_UPDATE_DELAYED", function() own = nil CheckSoon() end)

-- spells learned, the perk taken or reset
local function Refresh()
    local now, first = FindPerk(), not ready
    ready = true
    if now ~= perk or first then
        perk, own = now, nil
        ns.Debug("reagents: Legacy perk Reagent Economy %s", now and "active" or "not active")
        if ns.ready then ns.BroadcastXP(true) end
    end
    CheckOwn()
    if ns.ready then ns.UpdateXPWindow() end
end
local RefreshSoon = ns.Coalesce(Refresh, 1)
ns.On("SPELLS_CHANGED", function() RefreshSoon() end)
ns.On("TRAIT_CONFIG_UPDATED", function() RefreshSoon() end)
ns.On("TRAIT_TREE_CURRENCY_INFO_UPDATED", function() RefreshSoon() end)

ns.On("PLAYER_ENTERING_WORLD", function(login, reload)
    if not (login or reload) then RefreshSoon() return end
    if reload then quietUntil = GetTime() + 60 end
    C_Timer.After(3, Refresh)
    C_Timer.After(12, function()
        Refresh()
        started = true
        for _, key in ipairs(ns.SortedMembers()) do
            if ns.IsSelf(key) or ns.IsOnline(key) then CheckMember(key) end
        end
    end)
end)
