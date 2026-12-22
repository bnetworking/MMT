-- MMT: privacy. Replaces the names of your team's characters in text with the
-- name chosen in Team > Privacy ("Apple", "Bikini", "Druid 1", "Slot 2").
--
--   * ns.ReplaceNames(text, forDebug): used for debug logs and reports when
--     "Keep full names in debug logs" is off.
--   * "Hide names outside MMT too": chat (every chat window), other addons'
--     alert lines (SmartBuff's "X needs Mark of the Wild"), unit frames
--     (player, target, focus, target of target, party, raid), nameplates,
--     unit tooltips, lines other addons add to any tooltip (Syndicator's
--     character counts on item tooltips, ...) and any text other addons show
--     in their own frames (raid
--     frames of other addons), as far as the game allows: values the game
--     hands out as secrets can't be read and stay as they are. One exception:
--     EllesmereUI's damage meter, whose rows get other players' names as
--     secrets in combat - a row whose class only one team member in the
--     group has gets that member's name (see "Damage meter rows" below). The names the
--     game draws above characters in the world (nameplates off) can't be
--     changed: friendly nameplates are switched on or those names off instead
--     ("Name above characters").
--
-- A first or last name two team characters share (two characters named
-- John, shown as just "John"): the character the unit frame / tooltip
-- shows or the chat player link names, else the only one of them here (you or
-- in your group), else "(team member)" (ns.AmbiguousAlias).
--
-- Only what is shown changes: player links in chat keep the real name, so
-- clicking a name still whispers the right character. Addon messages,
-- macros, invites and whispers always use the real names.

local _, ns = ...

local function Settings() return ns.db and ns.db.privacy end

local function Active()
    local p = Settings()
    return p and p.hideOutside and p.nameMode ~= "FULL"
end
-- "Hide names outside MMT too" in effect (true/false)
function ns.PrivacyHidesOutside() return Active() and true or false end

-- Public privacy API for other addons (HUF reads it; _G.MMT is ns):
--   MMT.PRIVACY_API                 -> 1
--   MMT.db.privacy.nameMode         FIRST | LAST | FULL | CLASS | SLOT ("Show characters by")
--   MMT.db.privacy.hideOutside      "Hide names outside MMT too" (MMT.PrivacyHidesOutside())
--   MMT.Resolve(name)               team key ("First-Last") of a full name, or nil (a bare
--                                   first name two characters share gives nil)
--   MMT.ShownName(key)              the name to show for a team key
--   MMT.PrivacyChanged()            called by MMT whenever shown names change (setting, team,
--                                   profile, a class learned): hook it with hooksecurefunc
--   MMT.Listen("TEAM_CHANGED" | "PROFILE_CHANGED", fn), MMT.OnRefresh(fn)
-- MMT leaves the frames of an addon that does this itself alone (HUF, below).
ns.PRIVACY_API = 1

---------------------------------------------------------------------------
-- Text replacement
---------------------------------------------------------------------------
local LETTER = "%w\128-\255"
local function Esc(s) return (s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")) end
-- upper / lower case don't matter: the game reports "Lookingglass", other
-- addons may show "LookingGlass"
local function Caseless(pattern)
    return (pattern:gsub("%a", function(c) return "[" .. c:lower() .. c:upper() .. "]" end))
end

-- { pattern, replacement } for every spelling of every team name, longest first
local function Rules(forDebug)
    local rules = {}
    local team = ns.db and ns.db.team
    if not team then return rules end
    local mode = Settings() and Settings().nameMode or "FIRST"
    -- a first or last name two characters share (two characters named John):
    -- one rule for it that picks the character at replace time (AmbiguousAlias)
    local holders = {}
    for key in pairs(team) do
        for _, part in ipairs({ ns.RealFirst(key), ns.RealLast(key) }) do
            if part and part ~= "" then
                local l = part:lower()
                holders[l] = holders[l] or {}
                local h = holders[l]
                if h[#h] ~= key then h[#h + 1] = key end
            end
        end
    end
    local sharedDone = {}
    for key, m in pairs(team) do
        local first, last = ns.RealFirst(key), ns.RealLast(key)
        local alias
        if forDebug and mode == "FULL" then alias = ns.NameFor(key, "SLOT")
        else alias = ns.ShownName(key) end
        local function Add(text)
            if text and text ~= "" and text ~= alias then
                rules[#rules + 1] = { text = text, alias = alias }
            end
        end
        if first and last then
            Add(first .. " " .. last)
            Add(first .. "-" .. last)
            if forDebug then
                Add(first .. "<20>" .. last)   -- ns.Repr spellings
                Add(first .. "<2d>" .. last)
            end
        end
        for _, part in ipairs({ first, last }) do
            local h = part and part ~= "" and holders[part:lower()]
            if h and #h > 1 then
                if not sharedDone[part:lower()] then
                    sharedDone[part:lower()] = true
                    rules[#rules + 1] = { text = part, alias = "", shared = h, forDebug = forDebug }
                end
            else
                Add(part)
            end
        end
    end
    table.sort(rules, function(a, b) return #a.text > #b.text end)
    for _, r in ipairs(rules) do
        r.pattern = "%f[" .. LETTER .. "]" .. Caseless(Esc(r.text)) .. "%f[^" .. LETTER .. "]"
        if r.shared then
            local list, dbg = r.shared, r.forDebug
            r.repl = function() return ns.AmbiguousAlias(list, dbg) end
        else
            r.repl = r.alias:gsub("%%", "%%%%")
        end
    end
    -- first name + space/hyphen + the start of the last name: other addons
    -- shorten names to fit ("John Multiboxe", "John Mul", "John M.").
    -- These go first, before the single names.
    local shortened = {}
    for key in pairs(team) do
        local first, last = ns.RealFirst(key), ns.RealLast(key)
        if first and last and first ~= "" and last ~= "" then
            local alias = (forDebug and mode == "FULL") and ns.NameFor(key, "SLOT") or ns.ShownName(key)
            local lastLower = last:lower()
            shortened[#shortened + 1] = {
                text = first .. " " .. last, alias = alias, first = #first,
                pattern = "%f[" .. LETTER .. "]" .. Caseless(Esc(first)) .. "[%s%-]+([" .. LETTER .. "]+)%f[^" .. LETTER .. "]",
                repl = function(part)
                    if lastLower:sub(1, #part) == part:lower() then return alias end
                end,
            }
        end
    end
    table.sort(shortened, function(a, b) return a.first > b.first end)
    for i = #shortened, 1, -1 do table.insert(rules, 1, shortened[i]) end
    return rules
end

-- The character a frame being fixed shows (its unit), set while its text is
-- replaced: a name two characters share then gets the right one.
local hintKey
local function AliasOf(key, forDebug)
    local mode = Settings() and Settings().nameMode or "FIRST"
    if forDebug and mode == "FULL" then return ns.NameFor(key, "SLOT") end
    return ns.ShownName(key)
end
-- for a name several characters share: the one the frame shows, else the only
-- one of them that is here (you, or in your group), else "(team member)" -
-- never the wrong character's name
function ns.AmbiguousAlias(keys, forDebug)
    if hintKey then
        for _, k in ipairs(keys) do if k == hintKey then return AliasOf(k, forDebug) end end
    end
    local here = {}
    for _, unit in ipairs(ns.GroupUnits and ns.GroupUnits() or {}) do
        local _, _, full = ns.SplitUnit(unit)
        local k = full and ns.Resolve(full)
        if k then here[k] = true end
    end
    local found
    for _, k in ipairs(keys) do
        if ns.IsSelf(k) or here[k] then
            if found then found = false break end
            found = k
        end
    end
    if found then return AliasOf(found, forDebug) end
    return "(team member)"
end

-- the team member a unit frame (or a font string in one) shows, else nil
local function UnitKeyOf(obj)
    local f, n = obj, 0
    while type(f) == "table" and n < 6 do
        n = n + 1
        local unit = rawget(f, "displayedUnit") or rawget(f, "unit")
        if type(unit) == "string" and not ns.IsSecret(unit) then
            local _, _, full = ns.SplitUnit(unit)
            return full and ns.Resolve(full) or nil
        end
        local ok, parent = pcall(function() return f.GetParent and f:GetParent() end)
        if not ok then return nil end
        f = parent
    end
end
ns.PrivacyUnitKeyOf = UnitKeyOf   -- (tests)

local cache = {}
local function CachedRules(forDebug)
    local k = forDebug and "debug" or "show"
    if not cache[k] then
        local rules = Rules(forDebug)
        -- quick test: the names that must appear for any rule to match
        local needles, seen = {}, {}
        for _, r in ipairs(rules) do
            local word = (r.text:match("^[^%s%-<]+") or r.text):lower()
            if not seen[word] then seen[word] = true; needles[#needles + 1] = Caseless(Esc(word)) end
        end
        rules.needles = needles
        cache[k] = rules
    end
    return cache[k]
end
local Reapply   -- below
-- the setting, the team or a class changed: new rules, and everything shown again
-- hiding on/off as at login: a profile switch or a synced profile that
-- changes it needs a reload for other addons (said once in chat)
-- The same for "Show characters by" while hiding: other addons' frames keep
-- the names they were given until a reload.
local activeAtLogin, modeAtLogin, reloadSaid
ns.OnLogin(function()
    activeAtLogin, reloadSaid = Active() and true or false, false
    modeAtLogin = Settings() and Settings().nameMode
end)
local function CheckReload()
    if activeAtLogin == nil or reloadSaid or ns.privacyReloading then return end
    local now = Active() and true or false
    if now ~= activeAtLogin or (now and Settings().nameMode ~= modeAtLogin) then
        reloadSaid = true
        ns.Print("Privacy names changed (\"Hide names outside MMT too\" or \"Show characters by\"): reload the UI (/reload) so other addons follow.")
    end
end

---------------------------------------------------------------------------
-- Names above characters in the 3D world: the game draws them itself, no
-- addon can change that text. While hiding, Team > Privacy > "Name above
-- characters" picks what to do:
--   NAMEPLATES: "Always show nameplates", friendly player nameplates and
--               friendly player names on (Blizzard's or an addon's nameplates, their names
--               are replaced like all other text); your own character has no
--               nameplate, so its name above it is switched off
--   HIDE:       "Always show nameplates", friendly player nameplates and the
--               names of your own character and all friendly players off
-- The values before are kept per character (MMTDB.worldNames) and put back
-- when hiding is off again (or the other choice is made), unless they were
-- changed by hand in the meantime.
---------------------------------------------------------------------------
local WORLD_CVARS = {
    -- Always Show Nameplates, Friendly Player Nameplates (Options > Nameplates;
    -- nameplateShowFriends is the older clients' name, only used where it
    -- exists), the friendly player names drawn by the game (Interface > Names)
    -- and your own name (your character has no nameplate)
    NAMEPLATES = { nameplateShowAll = "1", nameplateShowFriendlyPlayers = "1", nameplateShowFriends = "1",
                   UnitNameFriendlyPlayerName = "1", UnitNameOwn = "0" },
    HIDE       = { nameplateShowAll = "0", nameplateShowFriendlyPlayers = "0", nameplateShowFriends = "0",
                   UnitNameFriendlyPlayerName = "0", UnitNameOwn = "0" },
}
local function GetCV(name)
    if C_CVar and C_CVar.GetCVar then return C_CVar.GetCVar(name) end
    if GetCVar then return GetCVar(name) end
end
local function SetCV(name, value)
    local ok
    if C_CVar and C_CVar.SetCVar then ok = pcall(C_CVar.SetCVar, name, value)
    elseif SetCVar then ok = pcall(SetCVar, name, value) end
    return ok
end
local worldPending
function ns.ApplyWorldNames()
    if not MMTDB or not ns.PlayerFull then return end
    if InCombatLockdown and InCombatLockdown() then worldPending = true return end
    worldPending = nil
    MMTDB.worldNames = MMTDB.worldNames or {}
    local me = ns.PlayerFull()
    -- saved[cvar] = { old = value before, set = value MMT put in }
    local saved = MMTDB.worldNames[me] or {}
    local p = Settings()
    local want = Active() and (WORLD_CVARS[p.worldNames] or WORLD_CVARS.NAMEPLATES) or {}
    -- back what the current choice doesn't need
    for cvar, s in pairs(saved) do
        if want[cvar] == nil then
            if type(s) == "table" and GetCV(cvar) == s.set then SetCV(cvar, s.old) end
            saved[cvar] = nil
        end
    end
    for cvar, value in pairs(want) do
        local cur = GetCV(cvar)
        if cur ~= nil and cur ~= value then
            if saved[cvar] then saved[cvar].set = value   -- the value before MMT stays
            else saved[cvar] = { old = cur, set = value } end
            SetCV(cvar, value)
        end
    end
    MMTDB.worldNames[me] = next(saved) and saved or nil
end
ns.OnLogin(function() ns.ApplyWorldNames() end)
ns.On("PLAYER_REGEN_ENABLED", function() if worldPending then ns.ApplyWorldNames() end end)

function ns.PrivacyChanged()
    CheckReload()
    if ns.ApplyWorldNames then ns.ApplyWorldNames() end
    cache = {}
    if ns.RefreshNameFrames then ns.RefreshNameFrames() end
    if Reapply then Reapply() end
    if ns.PrivacyTellHUF then ns.PrivacyTellHUF() end
end
ns.Listen("TEAM_CHANGED", function() ns.PrivacyChanged() end)
ns.Listen("PROFILE_CHANGED", function() ns.PrivacyChanged() end)
-- a class learned later turns "Slot 4" into "Druid 3"
local knownClass = {}
ns.Listen("XP_RECEIVED", function(key, sender, st)
    local class = st and st.class
    if class and class ~= "" and knownClass[key] ~= class then
        knownClass[key] = class
        ns.PrivacyChanged()
    end
end)

local function ReplacePlain(text, rules)
    if text == "" then return text end
    for _, r in ipairs(rules) do text = text:gsub(r.pattern, r.repl) end
    return text
end

-- escape sequences that are not shown text: links (data part), textures,
-- atlases, Battle.net names, colour codes, "|r", "||", "|n". They separate
-- words, so "|cffaad372John Multiboxer|r" is found as a whole name.
local ESCAPES = { "^|H.-|h", "^|T.-|t", "^|A.-|a", "^|K.-|k", "^|c%x%x%x%x%x%x%x%x", "^|cn[^:]*:", "^|r", "^||", "^|n" }

local function Contains(text, needles)
    for _, n in ipairs(needles) do
        if text:find(n) then return true end
    end
    return false
end

-- replaces the names in shown text; escape sequences stay as they are
function ns.ReplaceNames(text, forDebug)
    if type(text) ~= "string" or ns.IsSecret(text) or text == "" then return text end
    local rules = CachedRules(forDebug)
    if #rules == 0 or not Contains(text, rules.needles) then return text end
    local out, pos, len = {}, 1, #text
    local outer, linkKey = hintKey, nil
    while pos <= len do
        local bar = text:find("|", pos, true)
        if not bar then break end
        hintKey = linkKey or outer
        out[#out + 1] = ReplacePlain(text:sub(pos, bar - 1), rules)
        local stop
        for _, pattern in ipairs(ESCAPES) do
            local _, e = text:find(pattern, bar)
            if e then stop = e break end
        end
        stop = stop or bar
        local esc = text:sub(bar, stop)
        out[#out + 1] = esc
        -- a player link names the character: its shown name "[John]" gets that one
        local who = esc:match("^|Hplayer:([^:|]+)")
        if who then linkKey = ns.Resolve(who)
        elseif text:sub(bar, bar + 1) == "|h" then linkKey = nil end
        pos = stop + 1
    end
    hintKey = linkKey or outer
    out[#out + 1] = ReplacePlain(text:sub(pos), rules)
    hintKey = outer
    return table.concat(out)
end

---------------------------------------------------------------------------
-- Chat: every chat window shows the replaced text
---------------------------------------------------------------------------
local wrapped = {}
-- replaced chat line -> original line (the last 500), so a changed setting can redo them
local chatOriginal, chatOrder = {}, {}
local function RememberChat(shown, orig)
    if chatOriginal[shown] == nil then
        chatOrder[#chatOrder + 1] = shown
        if #chatOrder > 500 then chatOriginal[table.remove(chatOrder, 1)] = nil end
    end
    chatOriginal[shown] = orig
end

local function WrapChatFrame(frame)
    if not frame or wrapped[frame] or type(frame.AddMessage) ~= "function" then return end
    wrapped[frame] = true
    local original = frame.AddMessage
    frame.AddMessage = function(self, text, ...)
        if Active() and type(text) == "string" and not ns.IsSecret(text) then
            local ok, replaced = pcall(ns.ReplaceNames, text)
            if ok and replaced ~= text then
                RememberChat(replaced, text)
                text = replaced
            end
        end
        return original(self, text, ...)
    end
end

-- lines already in the chat windows: shown again with the current setting
-- (original names back when the option is off); needs TransformMessages
local function ReapplyChat()
    for frame in pairs(wrapped) do
        if frame.TransformMessages then
            pcall(frame.TransformMessages, frame,
                function(entry)
                    return type(entry) == "table" and type(entry.message) == "string" and not ns.IsSecret(entry.message)
                end,
                function(entry)
                    local orig = chatOriginal[entry.message] or entry.message
                    local new = Active() and ns.ReplaceNames(orig) or orig
                    if new ~= entry.message then
                        entry.message = new
                        if new ~= orig then RememberChat(new, orig) end
                    end
                end)
        end
    end
end

-- other addons' alert frames (message frames, written with AddMessage like chat)
local ALERT_FRAMES = { "SmartBuffSplashFrame" }

local function WrapAllChatFrames()
    for i = 1, (NUM_CHAT_WINDOWS or 10) do WrapChatFrame(_G["ChatFrame" .. i]) end
    for _, name in ipairs(CHAT_FRAMES or {}) do WrapChatFrame(_G[name]) end
    for _, name in ipairs(ALERT_FRAMES) do WrapChatFrame(_G[name]) end
end

---------------------------------------------------------------------------
-- Unit frames, nameplates
---------------------------------------------------------------------------
-- forbidden frames (the game's protected nameplates) can't be read: GetText / GetName on them
-- error "Attempt to access forbidden object from code tainted by an AddOn"
local function Forbidden(f)
    return type(f) == "table" and f.IsForbidden and f:IsForbidden() and true or false
end

local function NameText(frame)
    if not frame or Forbidden(frame) then return nil end
    local content = frame.TargetFrameContent and frame.TargetFrameContent.TargetFrameContentMain
    local fs = frame.name or frame.Name or (content and content.Name)
    if not fs and frame.GetName and frame:GetName() then
        fs = _G[frame:GetName() .. "Name"] or _G[frame:GetName() .. "TextureFrameName"]
    end
    if fs and fs.GetText and fs.SetText and not Forbidden(fs) then return fs end
end

---------------------------------------------------------------------------
-- HUF (Hivemind Unitframes): HUF reads MMT's privacy setting itself (through
-- the public API below) and draws team members' names on its own frames, with
-- its own choice for them ("MMT's privacy for my team"). MMT's text
-- replacement therefore leaves HUF's frames alone, and tells HUF when names
-- change.
---------------------------------------------------------------------------
local hufStats = { skipped = 0, refreshed = 0 }
local function HUF()
    local h = _G.HUF
    if type(h) == "table" and h.API_VERSION then return h end
end
local hufOwn = setmetatable({}, { __mode = "k" })   -- [font string] = true/false
local function IsHUFText(fs)
    local h = HUF()
    if not h then return false end
    local known = hufOwn[fs]
    if known ~= nil then return known end
    local plates = type(h.Nameplates) == "table" and type(h.Nameplates.plates) == "table" and h.Nameplates.plates
    local f, n, mine = fs, 0, false
    while type(f) == "table" and n < 8 do
        n = n + 1
        if rawget(f, "hufLabel") or rawget(f, "hufBuilt") then mine = true break end
        -- an HUF nameplate (pooled, so also before it is attached): its parts
        if rawget(f, "health") and rawget(f, "cast") and rawget(f, "elite") and rawget(f, "auras") then mine = true break end
        if plates then
            for _, p in pairs(plates) do if p == f then mine = true break end end
            if mine then break end
        end
        local ok, parent = pcall(function() return f.GetParent and f:GetParent() end)
        if not ok then break end
        f = parent
    end
    hufOwn[fs] = mine
    return mine
end
ns.PrivacyIsHUFText = IsHUFText   -- (tests)

-- names changed: HUF redraws (HUF also hooks ns.PrivacyChanged; this covers
-- an HUF that linked late)
local function TellHUF()
    local h = HUF()
    if h and type(h.RefreshNames) == "function" then
        hufStats.refreshed = hufStats.refreshed + 1
        pcall(h.RefreshNames)
    end
end

ns.PrivacyTellHUF = TellHUF

local AfterSetText   -- below: replaces and remembers the original text
local function FixFrame(frame)
    if not Active() then return end
    local fs = NameText(frame)
    if fs then AfterSetText(fs, nil) end
end

local FRAMES = { "PlayerFrame", "TargetFrame", "FocusFrame", "TargetFrameToT", "FocusFrameToT",
    "PartyMemberFrame1", "PartyMemberFrame2", "PartyMemberFrame3", "PartyMemberFrame4" }

function ns.RefreshNameFrames()
    if not Active() then return end
    for _, name in ipairs(FRAMES) do FixFrame(_G[name]) end
    if PlayerName then FixFrame({ name = PlayerName }) end
    local party = _G.PartyFrame
    if party then
        for i = 1, 4 do FixFrame(party["MemberFrame" .. i]) end
    end
end

local function RefreshSoon() C_Timer.After(0, ns.RefreshNameFrames) end

if hooksecurefunc then
    if UnitFrame_Update then hooksecurefunc("UnitFrame_Update", function(self) FixFrame(self) end) end
    if CompactUnitFrame_UpdateName then
        hooksecurefunc("CompactUnitFrame_UpdateName", function(self) FixFrame(self) end)   -- raid frames, nameplates
    end
    if FCF_OpenTemporaryWindow then hooksecurefunc("FCF_OpenTemporaryWindow", function() C_Timer.After(0, WrapAllChatFrames) end) end
end

for _, e in ipairs({ "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "GROUP_ROSTER_UPDATE", "UNIT_NAME_UPDATE",
    "PLAYER_ENTERING_WORLD" }) do
    ns.On(e, RefreshSoon)
end

---------------------------------------------------------------------------
-- Every other text in the interface (unit and raid frames of other addons,
-- e.g. Ellesmere): after any FontString:SetText / SetFormattedText the text
-- is checked. Cheap when no team name is in it (a few plain searches).
---------------------------------------------------------------------------
local busy = false
-- texts MMT replaced: [fontString] = { orig = text before, shown = text now }
local tracked = setmetatable({}, { __mode = "k" })

local function SetQuietly(fs, text)
    busy = true
    pcall(fs.SetText, fs, text)
    busy = false
end

---------------------------------------------------------------------------
-- Damage meter rows (EllesmereUIDamageMeters). In combat the game gives the
-- meter other players' names as secrets: they can't be read, so the text
-- replacement can't see them. The row's class can still be seen on the row
-- itself, painted from the never-secret classFilename before the name: its icon
-- (the class sheet "UI-CHARACTERCREATE-CLASSES" at that class's CLASS_ICON_TCOORDS)
-- or else its bar colour (EllesmereUI's class colour). When exactly one member
-- of the group (not you - your own row is never secret) has that class and it's a
-- team member, the row gets that member's name. Two of a class (team or not),
-- or a stranger of that class: left as it is.
-- A row: label font string (left-aligned; the amount, right-aligned, is secret too and stays) -> text frame -> bar.fill (StatusBar, holds the
-- icon texture) -> bar.row -> ... -> the window "EllesmereUIDMFrame<n>".
---------------------------------------------------------------------------
local meterSet = setmetatable({}, { __mode = "k" })       -- [fontString] = name we put there
local meterPending = setmetatable({}, { __mode = "k" })
local meterSaid = setmetatable({}, { __mode = "k" })     -- [fontString] = when the debug line said why

-- the bar (StatusBar) of the EllesmereUI meter row this font string is the name of, else nil
local function MeterFill(fs)
    -- only the name: left-aligned (the amount on the right is secret in combat too; the rank isn't)
    local okJ, justify = pcall(fs.GetJustifyH, fs)
    -- (the alignment can come back secret: such a string is left alone)
    if not okJ or ns.IsSecret(justify) or justify ~= "LEFT" then return nil end
    local ok, tf = pcall(fs.GetParent, fs)
    if not ok or type(tf) ~= "table" or not tf.GetParent then return nil end
    local ok2, fill = pcall(tf.GetParent, tf)
    if not ok2 or type(fill) ~= "table" or not fill.GetStatusBarColor then return nil end
    local f, n = fill, 0
    while f and n < 12 do
        n = n + 1
        local okN, name = pcall(f.GetName, f)
        if okN and type(name) == "string" and not ns.IsSecret(name) and name:find("^EllesmereUIDMFrame%d+$") then return fill end
        local okP, parent = pcall(f.GetParent, f)
        if not okP or parent == UIParent then return nil end
        f = parent
    end
end

-- the class sheet's texture id, as the game reports it for a texture showing it
local sheetID
local function SheetID()
    if sheetID == nil then
        sheetID = false
        local t = UIParent and UIParent.CreateTexture and UIParent:CreateTexture()
        if t then
            t:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
            sheetID = t:GetTexture() or false
            t:Hide()
        end
    end
    return sheetID
end

local function Plain(v) return v ~= nil and not ns.IsSecret(v) end
local function Near(a, b) return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 0.012 end

-- does this row show that class? its class icon first, else the bar colour
local function RowShowsClass(fill, class)
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
    local sheet = SheetID()
    local okR, regions = pcall(function() return { fill:GetRegions() } end)
    local sawIcon = false
    if okR and coords and sheet then
        for _, r in ipairs(regions) do
            if r.GetTexCoord and r.GetTexture and r:IsShown() then
                local okT, tex = pcall(r.GetTexture, r)
                if okT and Plain(tex) and tex == sheet then
                    sawIcon = true
                    local okC, l, t, _, _, _, _, rr, b = pcall(r.GetTexCoord, r)
                    if okC and Plain(l) and Plain(rr) and Plain(t) and Plain(b) then
                        local cx, cy = (l + rr) / 2, (t + b) / 2
                        if cx > coords[1] and cx < coords[2] and cy > coords[3] and cy < coords[4] then return true end
                    end
                end
            end
        end
    end
    if sawIcon then return false end   -- the icon shows another class
    local okB, r, g, b = pcall(fill.GetStatusBarColor, fill)
    if not okB or not (Plain(r) and Plain(g) and Plain(b)) then return false end
    local cols = {}
    local EUI = rawget(_G, "EllesmereUI")
    if EUI and EUI.GetClassColor then
        local okE, c = pcall(EUI.GetClassColor, class)
        if okE and type(c) == "table" then cols[#cols + 1] = c end
    end
    if RAID_CLASS_COLORS and RAID_CLASS_COLORS[class] then cols[#cols + 1] = RAID_CLASS_COLORS[class] end
    for _, c in ipairs(cols) do
        if Near(r, c.r) and Near(g, c.g) and Near(b, c.b) then return true end
    end
    return false
end

-- everyone in the group (not you) by class: { [class] = team key }, false for a class two of them
-- have - team members or not (a stranger's row must never get a team member's name). Someone
-- whose class can't be told: no class is sure, nothing is replaced.
local function GroupedByClass()
    local by = {}
    if not ns.db then return by end
    for _, unit in ipairs(ns.GroupUnits()) do
        local _, _, full = ns.SplitUnit(unit)
        local key = full and ns.Resolve(full)
        local m = key and ns.db.team[key]
        local ok, _, class = pcall(UnitClass, unit)
        if not ok or type(class) ~= "string" or ns.IsSecret(class) then class = m and m.class end
        if type(class) ~= "string" then return {} end
        if not (key and ns.IsSelf(key)) then
            local who = m and key or false   -- false: not on the team
            if by[class] ~= nil and by[class] ~= who then by[class] = false else by[class] = who end
        end
    end
    return by
end

-- the one team member in the group whose class this row shows, else nil
local function MemberForRow(fill)
    local found
    for class, key in pairs(GroupedByClass()) do
        if RowShowsClass(fill, class) then
            if not key or found then return nil end   -- two of that class, or two classes match
            found = key
        end
    end
    return found
end

local FixMeterRow
FixMeterRow = function(fs, later)
    local fill = MeterFill(fs)
    if not fill then return false end
    local key = MemberForRow(fill)
    if not key and not later then
        local now = GetTime and GetTime() or 0
        if now - (meterSaid[fs] or -99) > 10 then   -- why a row keeps its name (/mmt debug)
            meterSaid[fs] = now
            local classes = {}
            for class, k in pairs(GroupedByClass()) do classes[#classes + 1] = class .. (k and "" or "(unsure)") end
            ns.Debug("privacy: meter row left as it is - team classes in the group: %s", table.concat(classes, ", "))
        end
    end
    if key then
        local name = ns.ShownName(key)
        local ok, cur = pcall(fs.GetText, fs)
        if not (ok and not ns.IsSecret(cur) and cur == name) then SetQuietly(fs, name) end
        meterSet[fs] = name
    end
    if not later and not meterPending[fs] then
        meterPending[fs] = true
        C_Timer.After(0, function()
            meterPending[fs] = nil
            if not Active() then return end
            local ok, cur = pcall(fs.GetText, fs)
            -- still the secret name, or the name we put there: again (the row may have changed)
            if ok and (ns.IsSecret(cur) or cur == meterSet[fs]) then FixMeterRow(fs, true) end
        end)
    end
    return true
end
ns.PrivacyMeter = { MemberForRow = MemberForRow, RowShowsClass = RowShowsClass, FixMeterRow = FixMeterRow }   -- (tests / debug)

AfterSetText = function(fs, text)
    if busy or not Active() or Forbidden(fs) then return end
    -- a text MMT itself shows unmasked on purpose (a name revealed by a click, /mmtnext Dashboard)
    if type(fs) == "table" and rawget(fs, "mmtShowsReal") then return end
    if IsHUFText(fs) then hufStats.skipped = hufStats.skipped + 1 return end
    if text == nil then
        local ok, cur = pcall(fs.GetText, fs)
        if not ok then return end
        text = cur
    end
    if ns.IsSecret(text) then FixMeterRow(fs) return end
    if type(text) ~= "string" then return end
    hintKey = UnitKeyOf(fs)
    local okR, new = pcall(ns.ReplaceNames, text)
    hintKey = nil
    if not okR then return end
    if new ~= text then
        tracked[fs] = { orig = text, shown = new, key = UnitKeyOf(fs) }
        SetQuietly(fs, new)
    elseif tracked[fs] and tracked[fs].shown ~= text then
        tracked[fs] = nil   -- new text without names
    end
end

-- everything MMT replaced: again with the current setting, or back to the
-- original when the option is off; chat history too
Reapply = function()
    for fs, t in pairs(tracked) do
        local ok, current = pcall(fs.GetText, fs)
        if ok and current == t.shown then
            hintKey = t.key
            local okR, new = pcall(function() return Active() and ns.ReplaceNames(t.orig) or t.orig end)
            hintKey = nil
            if not okR then new = current end
            if new ~= current then SetQuietly(fs, new) end
            t.shown = new   -- kept when restored, so switching on again redoes it
        else
            tracked[fs] = nil   -- the frame shows something else by now
        end
    end
    ReapplyChat()
end

do
    local probe = UIParent and UIParent.CreateFontString and UIParent:CreateFontString()
    local meta = probe and getmetatable(probe)
    local methods = meta and meta.__index
    if hooksecurefunc and type(methods) == "table" then
        if methods.SetText then hooksecurefunc(methods, "SetText", function(fs, text) AfterSetText(fs, text) end) end
        if methods.SetFormattedText then hooksecurefunc(methods, "SetFormattedText", function(fs) AfterSetText(fs, nil) end) end
    end
end

---------------------------------------------------------------------------
-- Unit tooltips
---------------------------------------------------------------------------
-- every line, both sides: the name lines on top, and lines further down such as
-- "Master Looter: <name>" and "Loot: <name>" on NPC tooltips, the party members'
-- names under quest objectives, who can loot a corpse.
-- Tooltip addons (EllesmereUI, ...) may rebuild the lines after the game's post
-- call, so the check runs again a frame later and every 0.1 s while a tooltip
-- shows (cheap: a handful of lines, only while the privacy option is on).
local tipStats = { checked = 0, replaced = 0, secret = 0, again = 0, last = {} }
local function FixTooltip(tt, later)
    if not Active() or not tt or not tt.NumLines or not tt.GetName or not tt:GetName() then return end
    local name = tt:GetName()
    for i = 1, tt:NumLines() or 0 do
        for _, side in ipairs({ "TextLeft", "TextRight" }) do
            local fs = _G[name .. side .. i]
            local text = fs and fs:GetText()
            if text ~= nil and ns.IsSecret(text) then
                tipStats.secret = tipStats.secret + 1
            elseif type(text) == "string" then
                tipStats.checked = tipStats.checked + 1
                -- the name line: the character the tooltip is about
                if i == 1 and tt.GetUnit then
                    local okU, _, unit = pcall(tt.GetUnit, tt)
                    if okU and type(unit) == "string" and not ns.IsSecret(unit) then
                        local _, _, full = ns.SplitUnit(unit)
                        hintKey = full and ns.Resolve(full) or nil
                    end
                end
                local okR, new = pcall(ns.ReplaceNames, text)
                hintKey = nil
                if not okR then new = text end
                if new ~= text then
                    fs:SetText(new)
                    tipStats.replaced = tipStats.replaced + 1
                    if later then
                        -- set again by something after MMT's first pass
                        tipStats.again = tipStats.again + 1
                        table.insert(tipStats.last, 1, ("%s %s%d"):format(name, side, i))
                        if #tipStats.last > 5 then table.remove(tipStats.last) end
                    end
                end
            end
        end
    end
end

ns.PrivacyFixTooltip = FixTooltip   -- (tests / debug)

-- In instances the game hands addons tooltip text as secret values: they can't
-- be read, so no name can be found in them. What can be read is each line's
-- type (TooltipDataProcessor data): a QuestPlayer line is always a group
-- member's name under a quest objective, a UnitOwner line names who loots a
-- corpse ("Master Looter: <name>", "Loot: <name>") or owns a pet; both are
-- replaced with a neutral "team member" (which member can't be known). On NPC
-- tooltips in a group the last two generic lines ("Master Looter: <name>",
-- "Loot: <name>") too, by position. Other secret lines stay.
local LINE_NAME, NAME_LINES
local secretTypes = {}   -- [type name] = count (debug)
local layouts = {}       -- debug: the line layout of the last 3 GameTooltip unit tooltips
local function Layout(tt, data)
    local name = tt:GetName()
    local unit = select(2, pcall(function() return tt.GetUnit and select(2, tt:GetUnit()) end))
    local dead = unit and not ns.IsSecret(unit) and UnitIsDead and select(2, pcall(UnitIsDead, unit))
    local parts = {}
    local n = tt:NumLines() or 0
    for i = 1, math.max(n, #data.lines) do
        local line = data.lines[i]
        local kind = line and (LINE_NAME[line.type] or tostring(line.type)) or "-"
        local fs = _G[name .. "TextLeft" .. i]
        local text = fs and fs:GetText()
        local shown
        if text == nil then shown = "nil"
        elseif ns.IsSecret(text) then shown = "secret"
        else shown = ("%q"):format(ns.ReplaceNames(tostring(text)):sub(1, 30)) end
        -- what else the data line carries (to tell lines of the same type apart)
        local extra = {}
        if line and kind ~= "QuestObjective" and kind ~= "QuestPlayer" and kind ~= "QuestTitle" then
            for k, v in pairs(line) do
                if k ~= "type" and k ~= "leftText" then
                    local tv = type(v)
                    if ns.IsSecret(v) then extra[#extra + 1] = k .. "=secret"
                    elseif tv == "number" or tv == "boolean" then extra[#extra + 1] = k .. "=" .. tostring(v)
                    elseif tv == "table" and v.GetRGB then
                        local ok, r, g, b = pcall(v.GetRGB, v)
                        extra[#extra + 1] = ok and not ns.IsSecret(r) and ("%s=%.2f,%.2f,%.2f"):format(k, r, g, b) or (k .. "=color")
                    elseif tv == "string" then extra[#extra + 1] = k .. "=" .. ns.ReplaceNames(v):sub(1, 20)
                    else extra[#extra + 1] = k .. "=" .. tv end
                end
            end
            table.sort(extra)
        end
        parts[#parts + 1] = ("%d %s %s%s"):format(i, kind, shown, #extra > 0 and (" {" .. table.concat(extra, " ") .. "}") or "")
    end
    local top = {}
    for k, v in pairs(data) do
        if k ~= "lines" then
            top[#top + 1] = k .. "=" .. (ns.IsSecret(v) and "secret" or (type(v) == "table" and "table" or tostring(v):sub(1, 20)))
        end
    end
    table.sort(top)
    table.insert(layouts, 1, ("dead=%s lines=%d data=%d [%s]: %s"):format(tostring(dead), n, #data.lines,
        table.concat(top, " "), table.concat(parts, " | ")))
    while #layouts > 3 do table.remove(layouts) end
end
---------------------------------------------------------------------------
-- Quest lines of group members on a unit tooltip ("<name>" over "1/1 ...
-- slain", one pair per member who has the quest). In instances the name,
-- its guid and the progress are all secret, so which member a line is can
-- only come from the order. Outside instances (names readable) MMT watches
-- whether the lines follow the group order (party1, party2, ...) and where
-- your own character stands (first, last, not listed); once that held and
-- never failed, a secret block whose line count matches gets the members'
-- names in that order. Anything else keeps "(team member)".
-- Kept in MMTDB.questOrder: { ok, bad, first, last, none } (counts).
---------------------------------------------------------------------------
local function QuestOrder()
    MMTDB.questOrder = MMTDB.questOrder or { ok = 0, bad = 0, first = 0, last = 0, none = 0 }
    return MMTDB.questOrder
end
local function Plain(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", ""):gsub("%s+$", ""))
end
-- the unit (player / partyN) whose name a readable quest line shows
local function UnitByName(text)
    local want = Plain(text)
    for _, unit in ipairs({ "player", "party1", "party2", "party3", "party4" }) do
        local n = ns.Safe(UnitName, unit)
        if n and not ns.IsSecret(n) and n == want then return unit end
    end
    return nil
end
-- the quest blocks: the indexes of their QuestPlayer lines, in order
local function QuestBlocks(data)
    local LINE = Enum and Enum.TooltipDataLineType or {}
    local blocks, cur = {}, nil
    for i, line in ipairs(data.lines) do
        if line.type == LINE.QuestTitle then
            cur = {}
            blocks[#blocks + 1] = cur
        elseif line.type == LINE.QuestPlayer and cur then
            cur[#cur + 1] = i
        end
    end
    return blocks
end
-- outside instances: does this tooltip's order follow the group order?
local function LearnOrder(tt, data)
    if IsInRaid() or not IsInGroup() then return end
    local name = tt:GetName()
    for _, block in ipairs(QuestBlocks(data)) do
        if #block >= 2 then
            local units, readable = {}, true
            for _, i in ipairs(block) do
                local fs = _G[name .. "TextLeft" .. i]
                local text = fs and fs:GetText()
                local unit = type(text) == "string" and not ns.IsSecret(text) and UnitByName(text)
                if not unit then readable = false break end
                units[#units + 1] = unit
            end
            if readable then
                local o, last, selfAt = QuestOrder(), 0, nil
                local inOrder = true
                for pos, unit in ipairs(units) do
                    if unit == "player" then selfAt = pos
                    else
                        local n = tonumber(unit:match("%d+"))
                        if n <= last then inOrder = false end
                        last = n
                    end
                end
                if selfAt and selfAt ~= 1 and selfAt ~= #units then inOrder = false end
                if inOrder then o.ok = o.ok + 1 else o.bad = o.bad + 1 end
                if not selfAt then o.none = o.none + 1
                elseif selfAt == 1 then o.first = o.first + 1
                else o.last = o.last + 1 end
            end
        end
    end
end
-- inside: the names for one secret block, or nil (not sure)
local function OrderedNames(count)
    local o = QuestOrder()
    if o.ok < 1 or o.bad > 0 or IsInRaid() then return nil end
    local party = {}
    for i = 1, GetNumSubgroupMembers() do party[#party + 1] = "party" .. i end
    local units
    if count == #party + 1 then
        if o.first >= o.last and o.first > 0 then units = { "player" } for _, u in ipairs(party) do units[#units + 1] = u end
        elseif o.last > 0 then units = {} for _, u in ipairs(party) do units[#units + 1] = u end units[#units + 1] = "player"
        else return nil end
    elseif count == #party and o.none > 0 then
        units = party
    else
        return nil
    end
    local names = {}
    for i, unit in ipairs(units) do
        local _, _, full = ns.SplitUnit(unit)
        local key = full and ns.Resolve(full)
        if key then names[i] = AliasOf(key)
        else
            local n = ns.Safe(UnitName, unit)
            names[i] = (n and not ns.IsSecret(n)) and n or nil
        end
        if not names[i] then return nil end
    end
    return names
end

local LINE_QUEST = Enum and Enum.TooltipDataLineType or {}
-- the FontString a tooltip data line was drawn into: its lineIndex (lines other
-- addons add or leave out shift the rest), else the data position
local function LineFS(name, line, i)
    local li = type(line) == "table" and line.lineIndex
    if type(li) == "number" and not ns.IsSecret(li) then return _G[name .. "TextLeft" .. li] end
    return _G[name .. "TextLeft" .. i]
end
-- Questie (WoW Forever version) replaces the game's quest rows on unit
-- tooltips: no row per member, the name follows each objective. Not in raids.
local function QuestieOwnsQuestRows()
    local Q = rawget(_G, "Questie")
    local ok, on = pcall(function() return Q and Q.IsForever and Q.db.profile.enableTooltips end)
    return ok and on and not IsInRaid() or false
end

local function MaskSecretLines(tt, data)
    if not (Active() and type(data) == "table" and type(data.lines) == "table") then return end
    if not LINE_NAME then
        local LINE = Enum and Enum.TooltipDataLineType or {}
        LINE_NAME, NAME_LINES = {}, {}
        for k, v in pairs(LINE) do LINE_NAME[v] = k end
        if LINE.QuestPlayer then NAME_LINES[LINE.QuestPlayer] = true end
        -- corpses: "Master Looter: <name>" and "Loot: <name>" (also "<name>'s Pet")
        if LINE.UnitOwner then NAME_LINES[LINE.UnitOwner] = true end
    end
    local name = tt.GetName and tt:GetName()
    if not name then return end
    -- NPC tooltips in a group: "Master Looter: <name>" and "Loot: <name>" are the
    -- last two generic (None) lines, after the name, the two lines below it
    -- (level, type) and any quest block. The dumps showed every line, colours
    -- included, secret, so their position is all there is to go by.
    -- members' quest lines: their names by the group order, when MMT is sure of it
    local questNames = {}
    local anySecret = false
    local questieRows = QuestieOwnsQuestRows()
    for _, block in ipairs(questieRows and {} or QuestBlocks(data)) do
        local first = block[1] and LineFS(name, data.lines[block[1]], block[1])
        local t = first and first:GetText()
        if t ~= nil and ns.IsSecret(t) then
            anySecret = true
            local names = OrderedNames(#block)
            if names then
                for k, i in ipairs(block) do questNames[i] = names[k] end
            end
        end
    end
    if not anySecret then pcall(LearnOrder, tt, data) end
    local lootLines = {}
    local NONE = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.None
    local UNIT = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit
    if NONE and data.type == UNIT and IsInGroup and IsInGroup() then
        local lines, last = data.lines, #data.lines
        local j = last
        while j > 3 and lines[j] and lines[j].type == NONE do j = j - 1 end
        for i = math.max(j + 1, last - 1), last do lootLines[i] = true end
    end
    for i, line in ipairs(data.lines) do
        local fs = LineFS(name, line, i)
        local text = fs and fs:GetText()
        -- Questie draws the quest rows itself (a member's row is not drawn, the
        -- name follows each objective): its rows are left to the Questie hook below
        local skip = questieRows and (line.type == LINE_QUEST.QuestPlayer or line.type == LINE_QUEST.QuestObjective
            or line.type == LINE_QUEST.QuestTitle)
        if not skip and text ~= nil and ns.IsSecret(text) then
            local kind = LINE_NAME[line.type] or tostring(line.type)
            secretTypes[kind] = (secretTypes[kind] or 0) + 1
            if questNames[i] then
                fs:SetText("|cffaaaaaa" .. questNames[i] .. "|r")
                tipStats.named = (tipStats.named or 0) + 1
            elseif NAME_LINES[line.type] or lootLines[i] then
                fs:SetText("|cffaaaaaa(team member)|r")
                tipStats.masked = (tipStats.masked or 0) + 1
            end
        end
    end
end

ns.PrivacyMaskSecretLines = MaskSecretLines   -- (tests / debug)

local lastData = setmetatable({}, { __mode = "k" })   -- [tooltip] = its data (for the 0.1 s re-check)
local function FixNowAndLater(tt, data)
    lastData[tt] = data
    FixTooltip(tt)
    pcall(MaskSecretLines, tt, data)
    if tt == GameTooltip and Active() and type(data) == "table" and type(data.lines) == "table" then
        -- debug layout, once per tooltip, a frame later (what the player sees)
        C_Timer.After(0, function() if LINE_NAME then pcall(Layout, tt, data) end end)
    end
    C_Timer.After(0, function()
        if not tt:IsShown() then return end
        FixTooltip(tt, true)
        pcall(MaskSecretLines, tt, data)
    end)
end

ns.PrivacyFixNowAndLater = FixNowAndLater   -- (tests / debug)

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    local all = TooltipDataProcessor.AllTypes
    if all then
        TooltipDataProcessor.AddTooltipPostCall(all, FixNowAndLater)
    else
        for _, t in ipairs({ "Unit", "Corpse", "Object", "Item" }) do
            if Enum.TooltipDataType[t] then TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType[t], FixNowAndLater) end
        end
    end
elseif GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", FixNowAndLater)
end

if GameTooltip and GameTooltip.HookScript then
    local wait = 0
    GameTooltip:HookScript("OnShow", function(tt) C_Timer.After(0, function() FixTooltip(tt, true) end) end)
    GameTooltip:HookScript("OnHide", function(tt) lastData[tt] = nil end)
    GameTooltip:HookScript("OnUpdate", function(tt, elapsed)
        wait = wait - (elapsed or 0)
        if wait > 0 then return end
        wait = 0.1
        FixTooltip(tt, true)
        if lastData[tt] then pcall(MaskSecretLines, tt, lastData[tt]) end
    end)
end

---------------------------------------------------------------------------
-- Questie: inside instances it puts the member's name behind each quest
-- objective, picked by the game from the (secret) name among the group's
-- names (Forever.SelectUnitText). Its candidates carry each member's full
-- name: the shown text becomes the privacy name (class colour kept), and
-- the game's own name - shown when no member matched - "(team member)".
---------------------------------------------------------------------------
local questieHooked, questieSwaps = false, 0
local function HookQuestie()
    if questieHooked then return end
    local loader = rawget(_G, "QuestieLoader")
    if not (loader and loader.ImportModule) then return end
    local ok, F = pcall(loader.ImportModule, loader, "Forever")
    if not (ok and type(F) == "table" and type(F.SelectUnitText) == "function") then return end
    questieHooked = true
    local orig = F.SelectUnitText
    F.SelectUnitText = function(unitName, candidates, fallback, ...)
        if not Active() or type(candidates) ~= "table" then return orig(unitName, candidates, fallback, ...) end
        local swapped, members, all = {}, 0, 0
        for i, c in ipairs(candidates) do
            all = all + 1
            local key = type(c) == "table" and type(c.name) == "string" and not ns.IsSecret(c.name) and ns.Resolve(c.name)
            if key and ns.db.team[key] then
                local color = type(c.text) == "string" and not ns.IsSecret(c.text) and c.text:match("^(|c%x%x%x%x%x%x%x%x)") or ""
                swapped[i] = { name = c.name, text = color .. AliasOf(key) .. (color ~= "" and "|r" or "") }
                members = members + 1
            else
                swapped[i] = c
            end
        end
        if members == 0 then return orig(unitName, candidates, fallback, ...) end
        questieSwaps = questieSwaps + 1
        -- a list of group members: the unmatched fallback is a member's real name
        if members == all and fallback ~= nil then fallback = "|cffaaaaaa(team member)|r" end
        return orig(unitName, swapped, fallback, ...)
    end
end
ns.On("PLAYER_LOGIN", HookQuestie)
ns.On("ADDON_LOADED", function(name) if name == "Questie" then HookQuestie() end end)
C_Timer.After(0, HookQuestie)

-- /mmt debug dump: how the tooltip check went
function ns.PrivacyTooltipReport(add)
    add(("-- Privacy  active=%s  api=%s"):format(tostring(Active()), tostring(ns.PRIVACY_API)))
    local h = HUF()
    if h then
        local st = h.Bridge and type(h.Bridge.Status) == "function" and select(2, pcall(h.Bridge.Status)) or nil
        local hdb = type(h.db) == "table" and type(h.db.privacy) == "table" and h.db.privacy or {}
        add(("  HUF: loaded api=%s  its MMT setting=%s  linked=%s active=%s  HUF texts left to HUF=%d  HUF told to redraw=%d"):format(
            tostring(h.API_VERSION), tostring(hdb.mmt), tostring(type(st) == "table" and st.loaded),
            tostring(type(st) == "table" and st.active), hufStats.skipped, hufStats.refreshed))
    else
        add("  HUF: not loaded")
    end
    add(("  tooltips: lines checked=%d replaced=%d (set again after MMT's first pass: %d) secret (unreadable)=%d  last set again: %s"):format(
        tipStats.checked, tipStats.replaced, tipStats.again, tipStats.secret,
        #tipStats.last > 0 and table.concat(tipStats.last, ", ") or "-"))
    local kinds = {}
    for k, n in pairs(secretTypes) do kinds[#kinds + 1] = k .. "=" .. n end
    table.sort(kinds)
    add(("  secret tooltip lines by type: %s  (QuestPlayer / UnitOwner masked: %d)"):format(
        #kinds > 0 and table.concat(kinds, ", ") or "none", tipStats.masked or 0))
    add(("  Questie: draws the quest rows=%s  name hook=%s  names swapped=%d"):format(
        tostring(QuestieOwnsQuestRows()), tostring(questieHooked), questieSwaps))
    do
        local q = MMTDB and MMTDB.questOrder
        add(("  quest lines on tooltips (group order seen outside instances): in order %s, out of order %s; you first %s, last %s, not listed %s"):format(
            q and q.ok or 0, q and q.bad or 0, q and q.first or 0, q and q.last or 0, q and q.none or 0))
    end
    for i, l in ipairs(layouts) do add(("  unit tooltip %d (newest first): %s"):format(i, l)) end
end

---------------------------------------------------------------------------
-- Lines other addons add to any tooltip (item tooltips too): Syndicator's /
-- Baganator's "Salsa Berry-PvP: Bags 56", Questie, ... The game fills
-- tooltip lines itself, so the FontString hook above never sees them: after
-- every AddLine / AddDoubleLine the line just added is checked (both sides).
---------------------------------------------------------------------------
local function FixLastLine(tt)
    if not Active() or not tt or not tt.NumLines or not tt.GetName then return end
    local name, n = tt:GetName(), tt:NumLines()
    if not name or not n or n < 1 then return end
    for _, side in ipairs({ "TextLeft", "TextRight" }) do
        local fs = _G[name .. side .. n]
        local text = fs and fs:GetText()
        if type(text) == "string" and not ns.IsSecret(text) then
            local new = ns.ReplaceNames(text)
            if new ~= text then fs:SetText(new) end
        end
    end
end

do
    -- every tooltip shares these methods (GameTooltip, ItemRefTooltip, the shopping tooltips, addons' own)
    local meta = GameTooltip and getmetatable(GameTooltip)
    local methods = meta and meta.__index
    if hooksecurefunc and type(methods) == "table" then
        if methods.AddLine then hooksecurefunc(methods, "AddLine", FixLastLine) end
        if methods.AddDoubleLine then hooksecurefunc(methods, "AddDoubleLine", FixLastLine) end
    end
end

ns.OnLogin(function()
    WrapAllChatFrames()
    RefreshSoon()
end)
ns.On("UPDATE_CHAT_WINDOWS", function() WrapAllChatFrames() end)
ns.On("ADDON_LOADED", function() WrapAllChatFrames() end)   -- an alert frame's addon loaded after MMT
