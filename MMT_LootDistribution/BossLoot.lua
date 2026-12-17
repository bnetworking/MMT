-- MMT Loot Distribution: after a boss dies, a reminder until every team member has looted it.
--
-- Each character keeps the boss's GUID while a dungeon / raid encounter runs (the
-- game's boss units, or a target / mouseover with the encounter's name or the boss
-- flag; also a dead target with that name after the end). From ENCOUNTER_END on it
-- asks the game whether that corpse still has loot for it (CanLootUnit), right after
-- the fight, after each loot window and every few seconds, and tells the team when the
-- answer changes:
--   BLK:<boss> :<1|0>[:RQ]  1 = loot left for me on it, 0 = nothing (looted, or none for me);
--                           R = a Tarnished Undermine Real among it, Q = a quest item
--                           (both seen in my own loot window - also with personal loot)
--   BLG:<boss> :<guid>,...  the boss's corpse(s), sent at the end by each character that
--                           knew them - so one that never targeted the boss checks it too
-- The character that shows the reminders (the FTL leader, else the group leader; or
-- every character, see the options) collects the answers per boss. A little after
-- the kill, and again every so often, it says who still has loot on it - chat line,
-- raid warning text and sound - until all are done (then once "everyone has looted").
-- A boss nobody reported loot on (a wipe, nothing to loot) says nothing. Who left a
-- Tarnished Undermine Real or a quest item on it is named with it (known once they
-- opened the loot). Only encounter bosses count: a dead quest mob outside never does.
--
-- The Real is confirmed by its count: when a Real is expected from a boss (a Real
-- boss, level 45+, not had today, not at the cap), MMT notes the character's Real count
-- at the fight's start; the boss counts as looted for this character only once that
-- count went up - whatever the corpse or the loot window said (a window that closed
-- "empty", or a corpse the game reports as looted, without the Real arriving).

local _, mod = ...
local MMT = MMT
local M = mod.M

-- on with the module and its option (bossLoot)
local function Active() return M.enabled ~= false and M.db and M.db.bossLoot and true or false end
mod.BossLootActive = Active

-- (team messages: ; = | % and control characters escaped)
local function Esc(s) return (tostring(s):gsub("[%%;=|%c]", function(c) return ("%%%02X"):format(c:byte()) end)) end
local function Unesc(s) return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
mod.Esc, mod.Unesc = mod.Esc or Esc, mod.Unesc or Unesc
local CHECK_EVERY = 3        -- s: my corpse check while a boss has loot for me
local ADOPT = 120            -- s: a loot window this soon after a kill with no known corpse is the boss's
local KEEP = 300             -- s: a boss is watched this long after the kill
local bls = { kills = 0, sent = 0, got = 0, shown = 0, reals = 0, quests = 0, guidsGot = 0, adopted = 0, dailies = 0 }
mod.bls = bls

-- what happened at a kill, in MMT's debug log
local function Trace(fmt, ...)
    local ok, line = pcall(string.format, fmt, ...)
    M:Debug("boss loot: %s", ok and line or fmt)
end
mod.BossLootTrace = Trace

local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or v == nil or MMT.IsSecret(v) then return nil end
    return v
end

---------------------------------------------------------------------------
-- My side: the boss corpses and whether they have loot for me
---------------------------------------------------------------------------
local encounter = nil        -- { name, guids = { [guid] = name } } while a fight runs
local mine = {}              -- [boss name] = { guids = {...}, left = bool|nil, flags = "R"|"Q"|"RQ"|"", at = GetTime(), sentLeft, sentFlags }
local REAL = "undermine real"   -- (in the item's name: "Tarnished Undermine Real")
local REAL_CURRENCY = 3469       -- on Forever the Real is a currency (as Nova Instance Tracker has it)
local REAL_ITEM = 226404         -- (the item, elsewhere)
local REAL_CAP = 165             -- (Forever's cap, when the game doesn't say)

-- the bosses that give a Real once a day to each character: encounter ID -> its creature IDs
-- (Nova Instance Tracker's list for Forever)
local REAL_BOSSES = {
    [2797] = { 11058 },   -- Ezra Grimm
    [472] = { 10516 },   -- The Unforgiven
    [2798] = { 11143 },   -- Postmaster Malown
    [474] = { 10808 },   -- Timmy the Cruel
    [476] = { 11032 },   -- Malor the Zealous
    [475] = { 10997 },   -- Cannon Master Willey
    [477] = { 10811 },   -- Archivist Galford
    [478] = { 10812 },   -- Balnazzar
    [480] = { 10437 },   -- Nerub'enkan
    [479] = { 10436 },   -- Baroness Anastari
    [481] = { 10438 },   -- Maleki the Pallid
    [482] = { 10435 },   -- Magistrate Barthilas
    [483] = { 10439 },   -- Ramstein the Gorger
    [484] = { 10440 },   -- Baron Rivendare
    [2805] = { 10506 },   -- Kirtonos the Herald
    [2804] = { 10503 },   -- Jandice Barov
    [2811] = { 11622 },   -- Rattlegore
    [2809] = { 10433 },   -- Marduk Blackpool
    [2813] = { 10432 },   -- Vectus
    [2810] = { 10508 },   -- Ras Frostwhisper
    [2803] = { 10505 },   -- Instructor Malicia
    [2802] = { 11261 },   -- Doctor Theolen Krastinov
    [2808] = { 10901 },   -- Lorekeeper Polkelt
    [2812] = { 10507 },   -- The Ravenian
    [2807] = { 10504 },   -- Lord Alexei Barov
    [2806] = { 10502 },   -- Lady Illucia Barov
    [2801] = { 1853 },   -- Darkmaster Gandling
    [235] = { 9016 },   -- Bael'Gar
    [232] = { 9017 },   -- Lord Incendius
    [234] = { 9056 },   -- Fineous Darkvire
    [236] = { 9033 },   -- General Angerforge
    [237] = { 8983 },   -- Golem Lord Argelmach
    [238] = { 9537 },   -- Hurley Blackbreath
    [239] = { 9502 },   -- Phalanx
    [242] = { 9156 },   -- Ambassador Flamelash
    [244] = { 9938 },   -- Magmus
    [2790] = { 9019 },   -- Emperor Dagran Thaurissan
    [343] = { 11490 },   -- Zevrim Thornhoof
    [344] = { 13280 },   -- Hydrospawn
    [345] = { 14327 },   -- Lethtendris
    [346] = { 11492 },   -- Alzzin the Wildshaper
    [350] = { 11489 },   -- Tendris Warpwood
    [347] = { 11488 },   -- Illyanna Ravenoak
    [348] = { 11487 },   -- Magister Kalendris
    [349] = { 11496 },   -- Immol'thar
    [361] = { 11486 },   -- Prince Tortheldrin
    [368] = { 11501 },   -- King Gordok
    [3062] = { 9816 },   -- Pyroguard Emberseer
    [3063] = { 10429 },   -- Warchief Rend Blackhand
    [3068] = { 10430 },   -- The Beast
    [3069] = { 10363 },   -- General Drakkisath
    [267] = { 9196 },   -- Highlord Omokk
    [268] = { 9236 },   -- Shadow Hunter Vosh'gajin
    [269] = { 9237 },   -- War Master Voone
    [270] = { 10596 },   -- Mother Smolderweb
    [271] = { 10584 },   -- Urok Doomhowl
    [274] = { 10220 },   -- Halycon
    [273] = { 10268 },   -- Gizrul the Slavener
    [275] = { 9568 },   -- Overlord Wyrmthalak
    [3315] = {},   -- Withermaw
    [3316] = {},   -- Impaan the Imprisoner
    [3322] = {},   -- Bonesnout the Unbroken
    [3323] = {},   -- Blackmaw Behemoth
    [3327] = {},   -- Elder Shaman Bloodmane
    [3334] = {},   -- Varrox Bleakhoof
    [3336] = {},   -- Unbound Spirit
    [3498] = { 253201 },   -- Titanosaur
    [3499] = { 261811 },   -- Ravasaur Hunters
    [3501] = { 261813 },   -- Venomridge
    [3500] = { 261812 },   -- Thunderhoof
    [3507] = { 262127 },   -- Direhorn Matriarch
    [3502] = { 261809 },   -- Nanaya
    [3582] = { 8580, 218624 },   -- Atal'alarion
    [3589] = { 5710, 218721 },   -- Jammal'an the Prophet
    [3588] = { 5721, 220833 },   -- Dreamscythe
    [3586] = { 5719, 221942 },   -- Morphaz
    [3583] = { 8443, 221394 },   -- Avatar of Hakkar
    [3584] = { 5709, 218571 },   -- Shade of Eranikus
}
local NPC_ENCOUNTER = {}
for enc, npcs in pairs(REAL_BOSSES) do for _, npc in ipairs(npcs) do NPC_ENCOUNTER[npc] = enc end end
mod.BossLootRealBosses = REAL_BOSSES

local function NpcOf(guid)
    return tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
end

local function ServerNow() return GetServerTime and GetServerTime() or (time and time()) or 0 end

-- today's Reals of this character: M.db.blDaily[me][encounter] = when the day ends (server time)
local function Daily()
    local me = MMT.PlayerFull and MMT.PlayerFull() or UnitName("player") or "?"
    M.db.blDaily = M.db.blDaily or {}
    local mine = M.db.blDaily[me] or {}
    M.db.blDaily[me] = mine
    local now = ServerNow()
    for enc, ends in pairs(mine) do if ends <= now then mine[enc] = nil end end
    return mine
end

-- Nova Instance Tracker's record of it (kept since long before ours): bossKills[encounter].looted[3469]
local function NitLooted(enc)
    local nit = rawget(_G, "NIT")
    if type(nit) ~= "table" or type(nit.data) ~= "table" or type(nit.data.myChars) ~= "table" then return false end
    local ok, me = pcall(nit.UnitName, "player")
    local char = ok and me and nit.data.myChars[me]
    local kill = type(char) == "table" and type(char.bossKills) == "table" and char.bossKills[enc]
    if type(kill) ~= "table" or type(kill.looted) ~= "table" then return false end
    if not (kill.looted[REAL_CURRENCY] or kill.looted[REAL_ITEM]) then return false end
    return type(kill.resetTime) == "number" and kill.resetTime > ServerNow()
end

local function DailyDone(enc) return enc and (Daily()[enc] ~= nil or NitLooted(enc)) or false end
mod.BossLootDailyDone = DailyDone

local function MarkDaily(enc)
    if not enc then return end
    local now = ServerNow()
    local left = C_DateAndTime and C_DateAndTime.GetSecondsUntilDailyReset and Safe(C_DateAndTime.GetSecondsUntilDailyReset) or 86400
    Daily()[enc] = now + left
end

-- this character's Real count (nil: can't be read)
local function RealCount()
    local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Safe(C_CurrencyInfo.GetCurrencyInfo, REAL_CURRENCY)
    if type(info) ~= "table" or type(info.quantity) ~= "number" or MMT.IsSecret(info.quantity) then return nil end
    return info.quantity
end
mod.BossLootRealCount = RealCount

local function Capped()
    local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and Safe(C_CurrencyInfo.GetCurrencyInfo, REAL_CURRENCY)
    if type(info) ~= "table" or type(info.quantity) ~= "number" or MMT.IsSecret(info.quantity) then return false end
    local max = type(info.maxQuantity) == "number" and not MMT.IsSecret(info.maxQuantity) and info.maxQuantity > 0 and info.maxQuantity or REAL_CAP
    return info.quantity >= max
end

-- a Real boss whose Real I haven't had today (and not at the cap)
-- (Reals drop from level 45 on, as Nova Instance Tracker has it)
local function ExpectReal(rec)
    local level = Safe(UnitLevel, "player")
    if type(level) == "number" and not MMT.IsSecret(level) and level > 0 and level < 45 then return false end
    return rec.enc and REAL_BOSSES[rec.enc] and not rec.gotReal and not DailyDone(rec.enc) and not Capped() or false
end

local function InInstance()
    if not IsInInstance then return false end
    local inst, kind = IsInInstance()
    return inst and (kind == "party" or kind == "raid")
end

local function Remember(unit)
    if not encounter then return end
    local guid = Safe(UnitGUID, unit)
    if type(guid) ~= "string" or not guid:find("^Creature%-") and not guid:find("^Vehicle%-") then return end
    local name = Safe(UnitName, unit)
    local boss = unit:match("^boss%d") or (name and name == encounter.name) or Safe(UnitIsBossMob, unit)
        or Safe(UnitClassification, unit) == "worldboss" or Safe(UnitLevel, unit) == -1
    if boss and name then encounter.guids[guid] = name end
end
mod.BossLootRemember = Remember

-- loot left for me on any of the boss's corpses? true / false / nil (can't tell)
-- (CanLootUnit: hasLoot = the corpse still has loot for anyone, canLoot = I may take it - with
-- group loot a corpse keeps loot the others can't take)
local function LootLeft(rec)
    if type(CanLootUnit) ~= "function" then return nil end
    local any, known = false, false
    for guid in pairs(rec.guids) do
        local ok, hasLoot, canLoot = pcall(CanLootUnit, guid)
        if ok and hasLoot ~= nil and not MMT.IsSecret(hasLoot) then
            known = true
            if canLoot ~= nil and MMT.IsSecret(canLoot) then canLoot = nil end
            if hasLoot and canLoot ~= false then any = true end
        end
    end
    if not known then return nil end
    return any
end

local OnReport   -- (below)

-- the Real count before the loot: taken once per kill (the fight's start when known), and
-- whether a Real is expected from it at all
local function NoteBase(rec, base)
    if rec.realBase ~= nil or not (rec.enc and REAL_BOSSES[rec.enc]) then return end
    rec.realBase = base or RealCount() or false
    rec.expectReal = ExpectReal(rec)
end

-- the Real's count went up since the kill: confirmed (true); expected but not there yet (false);
-- nil: no Real expected / can't tell
local function RealConfirmed(boss, rec)
    NoteBase(rec)
    if not rec.expectReal or not rec.realBase then return nil end
    if rec.gotReal then return true end
    local now = RealCount()
    if not now then return nil end
    if now > rec.realBase then
        rec.gotReal = true
        MarkDaily(rec.enc)
        bls.dailies = bls.dailies + 1
        Trace("%s: Real count %d -> %d, the Real is looted", boss, rec.realBase, now)
        return true
    end
    return false
end

local function SendState(boss, rec)
    local left = LootLeft(rec)
    -- a Real expected but its count didn't go up: still to loot, whatever the corpse says
    local real = RealConfirmed(boss, rec)
    if real == false then
        if left == false or rec.looted then
            if not rec.realWarned then
                rec.realWarned = true
                Trace("%s: the corpse says looted, but the Real count is still %d - not looted", boss, rec.realBase)
            end
        end
        rec.looted = nil
        left = true
    end
    -- no corpse known (the game hid the boss, the loot window was emptied at once): a Real boss
    -- still owes me today's Real until I get it (as Nova Instance Tracker counts it)
    if left == nil and rec.enc and REAL_BOSSES[rec.enc] then left = ExpectReal(rec) end
    -- once I have looted it (the game said nothing is left for me, or I closed its loot window),
    -- it stays so: items nobody took become free for all a few minutes later and would show
    -- the whole team as not looted again
    if real == false then
        -- (the Real decides above)
    elseif left == false then rec.looted = true elseif left and rec.looted then left = false end
    if left == nil then return end
    local flags = rec.flags                       -- (what my loot window showed)
    if flags == nil or real == false then
        -- (not opened yet, or the Real not arrived: a Real boss gives me one)
        flags = (flags or ""):gsub("R", "")
        if real == false or ExpectReal(rec) then flags = "R" .. flags end
    end
    if rec.gotReal then flags = flags:gsub("R", "") end
    if not left then flags = "" end
    -- D: a Real boss whose Real I already had today
    if rec.enc and REAL_BOSSES[rec.enc] and (rec.gotReal or DailyDone(rec.enc)) then flags = flags .. "D" end
    if left == rec.left and flags == (rec.sentFlags or "") then return end
    rec.left = left
    if left then rec.sentLeft = true end
    if not left and not rec.sentLeft and not flags:find("D") then return end   -- never had loot here: nothing to say
    rec.sentFlags = flags
    local body = ("%s:%d%s"):format(mod.Esc(boss), left and 1 or 0, flags ~= "" and ":" .. flags or "")
    MMT.SendToTeam("BLK:" .. body, true)
    bls.sent = bls.sent + 1
    Trace("sent %s", body)
    OnReport(MMT.PlayerFull(), nil, body)   -- (our own answer, too)
end

-- the open loot window: a Tarnished Undermine Real / a quest item in it, from one of the watched corpses?
local function Slot(i)
    local link = Safe(GetLootSlotLink, i)
    local name = type(link) == "string" and link:match("%[(.-)%]") or nil
    local quest = false
    if type(link) == "string" and (link:find("currency:" .. REAL_CURRENCY .. "[^%d]") or link:find("item:" .. REAL_ITEM .. "[^%d]")) then
        name = "Tarnished Undermine Real"
    end
    if GetLootSlotInfo then
        local ok, _, n, _, cur, _, _, isQuest, questID = pcall(GetLootSlotInfo, i)
        if ok then
            if cur == REAL_CURRENCY and not MMT.IsSecret(cur) then name = "Tarnished Undermine Real" end
            if not name and type(n) == "string" and not MMT.IsSecret(n) then name = n end
            quest = (isQuest == true and not MMT.IsSecret(isQuest)) or (type(questID) == "number" and questID > 0 and not MMT.IsSecret(questID))
        end
    end
    return name, quest
end

local Share   -- (below)
local lastLoot, lastLootAt   -- the watched corpse of my latest loot window (for a Real I get)

-- a kill whose corpse nobody knew (the game hides the boss during the fight): the
-- first loot window after it, from a creature, is the boss's
local function Pending()
    local best, bestBoss
    local now = GetTime()
    for boss, rec in pairs(mine) do
        if not next(rec.guids) and now - rec.at <= ADOPT and (not best or rec.at > best.at) then best, bestBoss = rec, boss end
    end
    return bestBoss, best
end

local function Known(guid)
    for _, rec in pairs(mine) do if rec.guids[guid] then return true end end
    return false
end
mod.BossLootKnown = Known

-- a boss killed within the last sec seconds (the corpse can't be told apart when the
-- game hides GUIDs: Loot Retry's "Only for bosses")
function mod.BossLootRecentKill(sec)
    local now = GetTime()
    for _, rec in pairs(mine) do if rec.at and now - rec.at <= sec then return true end end
    return false
end

local inWindow = {}   -- [rec] = true: the boss corpses in the open loot window
local function ScanLoot()
    if not next(mine) or not GetNumLootItems then return end
    local n = Safe(GetNumLootItems) or 0
    local seen = {}     -- [rec] = { real, quest, n = slots I can take }
    local readable = false
    for i = 1, n do
        local name, quest = Slot(i)
        local okI, _, _, _, _, _, locked = pcall(GetLootSlotInfo, i)   -- (locked: being rolled for, or not mine)
        local mineToTake = not (okI and locked and not MMT.IsSecret(locked))
        local real = type(name) == "string" and name:lower():find(REAL, 1, true) ~= nil
        local src = GetLootSourceInfo and { pcall(GetLootSourceInfo, i) } or {}
        for s = 2, #src, 2 do
            local guid = src[s]
            if type(guid) == "string" and not MMT.IsSecret(guid) then
                readable = true
                if not Known(guid) and (guid:find("^Creature%-") or guid:find("^Vehicle%-")) then
                    local boss, rec
                    local enc = NPC_ENCOUNTER[NpcOf(guid) or 0]
                    if enc then    -- (a Real boss: its kill, also when it isn't the latest)
                        for b, r in pairs(mine) do if r.enc == enc then boss, rec = b, r end end
                    end
                    if not rec then boss, rec = Pending() end
                    if rec then
                        rec.guids[guid] = boss
                        bls.adopted = bls.adopted + 1
                        Trace("%s's corpse from my loot window", boss)
                        Share(boss, rec.guids)
                    end
                end
                for _, rec in pairs(mine) do
                    if rec.guids[guid] then
                        lastLoot, lastLootAt = rec, GetTime()
                        local f = seen[rec] or {}
                        seen[rec] = f
                        f.real = f.real or real
                        f.quest = f.quest or quest
                        f.n = (f.n or 0) + (mineToTake and 1 or 0)
                    end
                end
            end
        end
    end
    if not readable and Pending() then Trace("loot window (%d slots), but its source can't be read", n) end
    for rec in pairs(seen) do inWindow[rec] = true end
    for rec in pairs(inWindow) do rec.slotsLeft = seen[rec] and seen[rec].n or 0 end
    for rec, f in pairs(seen) do
        local flags = (f.real and "R" or "") .. (f.quest and "Q" or "")
        if f.real and not (rec.flags or ""):find("R") then bls.reals = bls.reals + 1 end
        if f.quest and not (rec.flags or ""):find("Q") then bls.quests = bls.quests + 1 end
        rec.flags = flags
    end
end
mod.BossLootScan = ScanLoot

local function CheckMine()
    local now = GetTime()
    for boss, rec in pairs(mine) do
        if now - rec.at > KEEP then
            mine[boss] = nil
        else
            SendState(boss, rec)
        end
    end
end
mod.BossLootCheck = CheckMine

Share = function(name, guids)
    local list = {}
    for g in pairs(guids) do list[#list + 1] = g end
    if #list == 0 then return end
    table.sort(list)
    MMT.SendToTeam(("BLG:%s:%s"):format(mod.Esc(name), table.concat(list, ",")), true)
end

local function OnEncounterEnd(encID, name, _, _, success)
    if not Active() then encounter = nil return end
    local id = type(encID) == "number" and not MMT.IsSecret(encID) and encID or nil
    -- (a reload during the fight: no start seen - a Real boss still counts)
    if not encounter and id and REAL_BOSSES[id] and InInstance() then encounter = { guids = {} } end
    if not encounter then return end
    name = (type(name) == "string" and not MMT.IsSecret(name) and name) or encounter.name
    Remember("target")
    Remember("mouseover")
    local guids = encounter.guids
    local realBase = encounter.realBase
    encounter = nil
    if not name then return end
    local won = success == 1 or success == true
    encID = type(encID) == "number" and not MMT.IsSecret(encID) and encID or nil
    if not next(guids) then
        -- (the game hid the boss: its corpse comes from the first loot window, mine or a team member's)
        if won and not mine[name] then
            mine[name] = { guids = {}, at = GetTime(), enc = encID }
            bls.kills = bls.kills + 1
        elseif mine[name] then
            mine[name].enc = mine[name].enc or encID
        end
        if won and mine[name] then NoteBase(mine[name], realBase) end
        Trace("%s (encounter %s) %s, no corpse known yet%s", name, tostring(encID), won and "killed" or "not killed",
            won and (REAL_BOSSES[encID or 0] and " - a Real boss: counted without one" or " - waiting for a loot window") or "")
        if won then C_Timer.After(2, CheckMine) end
        return
    end
    Share(name, guids)
    local rec = mine[name]
    if rec then
        for g, n in pairs(guids) do rec.guids[g] = n end   -- (a team member's came first)
    else
        mine[name] = { guids = guids, at = GetTime(), enc = encID }
        bls.kills = bls.kills + 1
    end
    mine[name].enc = mine[name].enc or encID
    if won then NoteBase(mine[name], realBase) end
    Trace("%s (encounter %s) ended, watching its corpse", name, tostring(encID))
    -- (sending works again a moment after the fight)
    C_Timer.After(2, CheckMine)
end

-- a team member's boss corpses: watch them too (also when I never saw the boss)
local function OnGuids(key, _, body)
    if not Active() or MMT.IsSelf(key) then return end
    local boss, list = body:match("^(.*):([^:]*)$")
    if not boss or list == "" then return end
    boss = mod.Unesc(boss)
    local rec = mine[boss]
    if not rec then
        rec = { guids = {}, at = GetTime() }
        mine[boss] = rec
        bls.kills = bls.kills + 1
    end
    local added = 0
    for g in list:gmatch("[^,]+") do
        if (g:find("^Creature%-") or g:find("^Vehicle%-")) and not rec.guids[g] then rec.guids[g] = boss; added = added + 1 end
    end
    bls.guidsGot = bls.guidsGot + added
    if added > 0 then
        Trace("%s's corpse from %s", boss, tostring(key))
        C_Timer.After(1, CheckMine)
    end
end

M:On("ENCOUNTER_START", function(_, name)
    if not Active() or not InInstance() then return end
    name = type(name) == "string" and not MMT.IsSecret(name) and name or nil
    encounter = { name = name, guids = {}, realBase = RealCount() }   -- (the Real count before the fight)
end)
M:On("ENCOUNTER_END", function(...) local ok, err = pcall(OnEncounterEnd, ...) if not ok then mod.BossLootTrace("error: %s", tostring(err)) end end)
M:On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", function() for i = 1, 5 do Remember("boss" .. i) end end)
M:On("PLAYER_TARGET_CHANGED", function() Remember("target") end)
M:On("UPDATE_MOUSEOVER_UNIT", function() Remember("mouseover") end)
-- a Real for me: today's from the boss I looted (or the latest Real boss)
-- (MMT's handlers get the event's arguments without its name: currencyType, quantity, quantityChange)
local function OnCurrency(currencyType, _, change)
    if currencyType ~= REAL_CURRENCY or MMT.IsSecret(currencyType) then return end
    if type(change) == "number" and not MMT.IsSecret(change) and change <= 0 then return end
    local rec = lastLoot and GetTime() - lastLootAt < 60 and lastLoot or nil
    if not (rec and rec.enc and REAL_BOSSES[rec.enc]) then
        rec = nil
        for _, r in pairs(mine) do
            if r.enc and REAL_BOSSES[r.enc] and not r.gotReal and (not rec or r.at > rec.at) then rec = r end
        end
    end
    if not rec then return end
    rec.gotReal = true
    MarkDaily(rec.enc)
    bls.dailies = bls.dailies + 1
    C_Timer.After(0.5, CheckMine)
end
mod.BossLootCurrency = OnCurrency
M:On("CURRENCY_DISPLAY_UPDATE", function(...) if next(mine) then pcall(OnCurrency, ...) end end)
-- (LOOT_READY too: a fast-loot addon empties the window before LOOT_OPENED)
M:On("LOOT_READY", function() if next(mine) then pcall(ScanLoot) end end)
M:On("LOOT_OPENED", function() if next(mine) then pcall(ScanLoot) end end)
M:On("LOOT_SLOT_CLEARED", function() if next(mine) then pcall(ScanLoot) end end)
M:On("LOOT_CLOSED", function()
    if not next(mine) then return end
    -- its loot window closed with nothing left in it I could take: I have looted that boss
    for rec in pairs(inWindow) do
        if (rec.slotsLeft or 0) == 0 and not rec.looted then
            rec.looted = true
            for boss, r in pairs(mine) do if r == rec then Trace("%s: my loot window closed empty - looted", boss) end end
        end
        inWindow[rec] = nil
    end
    C_Timer.After(0.5, CheckMine)
end)

---------------------------------------------------------------------------
-- The reminder (on the leader, or everyone)
---------------------------------------------------------------------------
local hadReal = {}           -- [boss] = { [key] = true }: had today's Real from it already
local kills = {}             -- [boss] = { at, left = { [key] = true|false }, real = { [key] = true }, quest = { [key] = true }, said, done }

local function ShowsHere()
    local where = M.db.blShow
    if where == "OFF" then return false end
    if where == "ALL" then return true end
    local leader = MMT.FTLLeader and MMT.FTLLeader()
    if leader then return MMT.IsSelf(leader) end
    if IsInGroup and IsInGroup() then return UnitIsGroupLeader and UnitIsGroupLeader("player") or false end
    return true
end
mod.BossLootShowsHere = ShowsHere

local function Who(key) return MMT.ShownName and MMT.ShownName(key) or (key:match("^[^-]+")) end

-- the team members (keys) with loot left on boss, sorted
function mod.BossLootLeft(boss)
    local k = kills[boss]
    local out = {}
    if not k then return out end
    for key, left in pairs(k.left) do if left then out[#out + 1] = key end end
    table.sort(out)
    return out
end

local function Say(text, r, g, b)
    MMT.Print("|cffffa020%s|r", text)
    if M.db.blRaid and RaidNotice_AddMessage and RaidWarningFrame then
        pcall(RaidNotice_AddMessage, RaidWarningFrame, text, { r = r, g = g, b = b })
    end
    if M.db.blSound and PlaySound then pcall(PlaySound, RAID_WARNING_SOUND or 8959, "Master") end
    bls.shown = bls.shown + 1
end

local function Remind(boss)
    local k = kills[boss]
    if not k or k.done or not ShowsHere() then return end
    local list = mod.BossLootLeft(boss)
    if #list == 0 then return end
    local names, reals, quests = {}, {}, {}
    for _, key in ipairs(list) do
        if k.real[key] then reals[#reals + 1] = Who(key) end
        if k.quest[key] then quests[#quests + 1] = Who(key) end
        if not k.real[key] and not k.quest[key] then names[#names + 1] = Who(key) end
    end
    if #reals > 0 then
        Say(("Loot %s: %s %s to loot the Tarnished Undermine Real!"):format(boss, table.concat(reals, ", "),
            #reals == 1 and "still needs" or "still need"), 1, 0.82, 0)
    end
    local had = {}
    for key in pairs(hadReal[boss] or {}) do had[#had + 1] = Who(key) end
    table.sort(had)
    if #had > 0 and not k.saidHad then
        k.saidHad = true
        MMT.Print("|cffa0a0a0%s: today's Tarnished Undermine Real already looted by %s.|r", boss, table.concat(had, ", "))
    end
    if #quests > 0 then
        Say(("Loot %s: %s %s a quest item on it!"):format(boss, table.concat(quests, ", "),
            #quests == 1 and "still has" or "still have"), 1, 1, 0.3)
    end
    if #names > 0 then
        Say(("Loot %s: %s %s not looted it yet."):format(boss, table.concat(names, ", "), #names == 1 and "has" or "have"), 1, 0.63, 0.13)
    end
    k.said = true
    if mod.BossLootWindow then pcall(mod.BossLootWindow.Flash, boss) end
end
mod.BossLootRemind = Remind

OnReport = function(key, _, body)
    local boss, left, flags = body:match("^(.*):([01]):([RQD]+)$")
    if not boss then boss, left = body:match("^(.*):([01])$") end
    if not boss then return end
    boss = mod.Unesc(boss)
    if flags and flags:find("D") then
        hadReal[boss] = hadReal[boss] or {}
        hadReal[boss][key] = true
    elseif hadReal[boss] then
        hadReal[boss][key] = nil
    end
    bls.got = bls.got + 1
    local now = GetTime()
    for b, k in pairs(kills) do if now - k.at > KEEP then kills[b] = nil end end
    local k = kills[boss]
    if not k or k.done then
        if left ~= "1" then return end   -- a boss starts with someone who has loot on it
        k = { at = now, left = {}, real = {}, quest = {} }
        kills[boss] = k
        -- the first reminder a little after the kill (time to loot), then every blRepeat s
        local first = tonumber(M.db.blFirst) or 15
        C_Timer.After(first, function() Remind(boss) end)
        local again = tonumber(M.db.blRepeat) or 0
        if again > 0 then
            local n = 0
            local function Tick()
                n = n + 1
                if not kills[boss] or kills[boss] ~= k or k.done or first + n * again > KEEP then return end
                Remind(boss)
                C_Timer.After(again, Tick)
            end
            C_Timer.After(first + again, Tick)
        end
    end
    k.left[key] = left == "1"
    k.real[key] = left == "1" and flags and flags:find("R") and true or nil
    k.quest[key] = left == "1" and flags and flags:find("Q") and true or nil
    if #mod.BossLootLeft(boss) == 0 then
        k.done = true
        if k.said and ShowsHere() then Say(("Everyone has looted %s."):format(boss), 0.4, 1, 0.4) end
    end
    if mod.BossLootWindow then pcall(mod.BossLootWindow.Update, boss, k, hadReal[boss]) end   -- (BossLootWindow.lua)
end

-- MMT Loot Distribution 1.8 and newer has this reminder itself: this part steps aside
local function InLootDistribution()
    local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    local meta = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
    if type(isLoaded) ~= "function" or type(meta) ~= "function" then return false end
    local ok, loaded = pcall(isLoaded, "MMT_LootDistribution")
    if not ok or not loaded then return false end
    local ok2, v = pcall(meta, "MMT_LootDistribution", "Version")
    local major, minor = tostring(ok2 and v or ""):match("^(%d+)%.(%d+)")
    major, minor = tonumber(major), tonumber(minor)
    return major ~= nil and (major > 1 or major == 1 and minor >= 8)
end
mod.BossLootInLootDistribution = InLootDistribution

-- the team's messages
local TAGS = { BLK = OnReport, BLG = OnGuids,
    QLG = function(...) return mod.QuestLootTags.QLG(...) end,      -- (QuestLoot.lua)
    QLK = function(...) return mod.QuestLootTags.QLK(...) end }
M:Listen("TEAM_MESSAGE", function(key, sender, text)
    if not Active() or type(text) ~= "string" then return end
    local tag, body = text:match("^(%u%u%u):(.*)$")
    local fn = tag and TAGS[tag]
    if fn then
        local ok, err = pcall(fn, key, sender, body)
        if not ok then Trace("%s: %s", tag, tostring(err)) end
    end
end)

-- my corpse check every few seconds while a boss is watched
if C_Timer and C_Timer.NewTicker then
    C_Timer.NewTicker(CHECK_EVERY, function()
        if not Active() then encounter = nil if next(mine) then for k in pairs(mine) do mine[k] = nil end end return end
        if next(mine) then CheckMine() end
    end)
end

-- the debug report
function mod.BossLootReport(add)
    if mod.QuestLootReport then mod.QuestLootReport(add) end
    local n = 0
    for _ in pairs(mine) do n = n + 1 end
    add(("boss loot: on=%s kills=%d watching=%d sent=%d got=%d shown=%d reals=%d quests=%d guidsGot=%d adopted=%d dailyReals=%d showsHere=%s encounter=%s CanLootUnit=%s"):format(tostring(Active()), bls.kills, n, bls.sent, bls.got,
        bls.shown, bls.reals, bls.quests, bls.guidsGot, bls.adopted, (function() local c = 0 for _ in pairs(Daily()) do c = c + 1 end return c end)(), tostring(ShowsHere()), encounter and tostring(encounter.name) or "-", tostring(type(CanLootUnit) == "function")))
    add(("  Real count now: %s"):format(tostring(RealCount())))
    for boss, rec in pairs(mine) do
        if rec.enc and REAL_BOSSES[rec.enc] then
            add(("  my %s: Real expected=%s count before=%s got=%s looted=%s"):format(boss, tostring(rec.expectReal),
                tostring(rec.realBase), tostring(rec.gotReal or false), tostring(rec.looted or false)))
        end
    end
    for boss, k in pairs(kills) do
        local list = mod.BossLootLeft(boss)
        for i, key in ipairs(list) do
            list[i] = key .. (k.real[key] and " (Real)" or "") .. (k.quest[key] and " (quest)" or "")
        end
        add(("  %s: %ds ago, left: %s%s"):format(boss, GetTime() - k.at, #list > 0 and table.concat(list, ", ") or "nobody", k.done and " (done)" or ""))
    end
end

-- for the tests
mod.BossLoot = { mine = mine, kills = kills, OnReport = function(...) return OnReport(...) end, OnEncounterEnd = OnEncounterEnd, OnGuids = OnGuids,
    Encounter = function() return encounter end }
