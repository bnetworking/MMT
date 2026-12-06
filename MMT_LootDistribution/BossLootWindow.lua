-- MMT Loot Distribution: the boss loot window (part of the boss loot reminder, BossLoot.lua).
--
-- Where the reminders show (the FTL leader, or everyone), a small window lists the team after
-- a boss kill: one row per team member, in the style of HUF's loot feed - a green tick once
-- they have looted the corpse (or had nothing on it), a red cross while loot is left, and what
-- is left (the Tarnished Undermine Real, a quest item). It shows at the first report after the
-- kill, follows the reports live, flashes with each reminder, and closes itself a few seconds
-- after everyone has looted. Drag it to move it (the place is kept); option blWindow.

local _, mod = ...
local M = mod.M

local W, ROW_H, HEAD_H, MAX_ROWS = 230, 22, 24, 20
local READY = "Interface\\RaidFrame\\ReadyCheck-Ready"
local NOT_READY = "Interface\\RaidFrame\\ReadyCheck-NotReady"
local GREEN, RED, GREY = { 0.25, 0.9, 0.3 }, { 0.95, 0.2, 0.2 }, { 0.5, 0.5, 0.5 }

local win, current, hideAt
local LW = {}
mod.BossLootWindow = LW

local function Who(key) return MMT.ShownName and MMT.ShownName(key) or (key:match("^[^-]+")) end

local function SavePos(f)
    local point, _, rel, x, y = f:GetPoint(1)
    M.db.blWinPos = { point or "TOP", rel or "TOP", x or 0, y or 0 }
end

local function Place(f)
    f:ClearAllPoints()
    local p = M.db.blWinPos
    if type(p) == "table" and p[1] then
        f:SetPoint(p[1], UIParent, p[2] or p[1], tonumber(p[3]) or 0, tonumber(p[4]) or 0)
    else
        f:SetPoint("TOP", UIParent, "TOP", 0, -190)    -- under the raid warnings
    end
end

local function NewRow(parent, i)
    local r = CreateFrame("Frame", nil, parent)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", 4, -HEAD_H - (i - 1) * (ROW_H + 2))
    r:SetPoint("TOPRIGHT", -4, -HEAD_H - (i - 1) * (ROW_H + 2))
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(0.05, 0.05, 0.06, 0.6)
    r.bar = r:CreateTexture(nil, "ARTWORK")
    r.bar:SetPoint("TOPLEFT") r.bar:SetPoint("BOTTOMLEFT") r.bar:SetWidth(3)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ROW_H - 6, ROW_H - 6)
    r.icon:SetPoint("LEFT", 7, 0)
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.text:SetJustifyH("LEFT")
    r.text:SetWordWrap(false)
    r.value = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.value:SetJustifyH("RIGHT")
    r.value:SetPoint("RIGHT", -6, 0)
    r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.text:SetPoint("RIGHT", r.value, "LEFT", -6, 0)
    return r
end

local function Build()
    local UI = MMT.UI
    local f = CreateFrame("Frame", "MMTLootDistBossLootWindow", UIParent)
    f:SetSize(W, HEAD_H + ROW_H + 6)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() SavePos(self) end)
    if UI and UI.Fill and UI.Border then UI.Fill(f, 0.03, 0.03, 0.04, 0.75) UI.Border(f, 0.22, 0.24, 0.28, 1) end
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.title:SetPoint("TOPLEFT", 8, -6)
    f.title:SetPoint("TOPRIGHT", -22, -6)
    f.title:SetJustifyH("LEFT")
    f.title:SetWordWrap(false)
    if UI and UI.TextButton then
        local close = UI.TextButton(f, "x", function() f:Hide() end)
        close:SetPoint("TOPRIGHT", -3, -3)
    end
    -- the flash with each reminder: a red-gold glow around the window, fading out
    f.flash = f:CreateTexture(nil, "BACKGROUND", nil, -1)
    f.flash:SetPoint("TOPLEFT", -4, 4)
    f.flash:SetPoint("BOTTOMRIGHT", 4, -4)
    f.flash:SetColorTexture(1, 0.6, 0.1, 0)
    f.rows = {}
    f:SetScript("OnUpdate", function(self, elapsed)
        if self.flashLeft and self.flashLeft > 0 then
            self.flashLeft = self.flashLeft - elapsed
            local a = math.max(0, self.flashLeft) / 1.5
            self.flash:SetColorTexture(1, 0.6, 0.1, 0.5 * a * (0.6 + 0.4 * math.abs(math.sin(self.flashLeft * 6))))
        end
        if hideAt and GetTime() >= hideAt then hideAt = nil self:Hide() end
    end)
    f:SetScript("OnHide", function() hideAt = nil end)
    Place(f)
    f:Hide()
    win = f
    return f
end

-- entries: { { key, left = bool, real = bool, quest = bool, had = bool } }, sorted: loot left first
local function Entries(k, had)
    local out, seen = {}, {}
    for key, left in pairs(k.left) do
        seen[key] = true
        out[#out + 1] = { key = key, name = Who(key), left = left, real = k.real[key], quest = k.quest[key], had = had and had[key] }
    end
    for key in pairs(had or {}) do
        if not seen[key] then out[#out + 1] = { key = key, name = Who(key), left = false, had = true } end
    end
    table.sort(out, function(a, b)
        if a.left ~= b.left then return a.left end
        return a.name < b.name
    end)
    return out
end
LW.Entries = Entries

local function Render(boss, k, had)
    local f = win or Build()
    local list = Entries(k, had)
    local n = math.min(#list, MAX_ROWS)
    local left = 0
    for _, e in ipairs(list) do if e.left then left = left + 1 end end
    if left == 0 then
        f.title:SetText(("|cff40ff40Everyone has looted %s|r"):format(boss))
    else
        f.title:SetText(("Loot |cffffd100%s|r  |cffff5050%d left|r"):format(boss, left))
    end
    for i = 1, n do
        local r = f.rows[i] or NewRow(f, i)
        f.rows[i] = r
        local e = list[i]
        local c = e.left and RED or (e.had and not k.left[e.key] and GREY or GREEN)
        r.bar:SetColorTexture(c[1], c[2], c[3], 1)
        r.icon:SetTexture(e.left and NOT_READY or READY)
        r.text:SetText(e.name)
        r.text:SetTextColor(e.left and 1 or 0.8, e.left and 1 or 0.8, e.left and 1 or 0.8)
        local v
        if e.left then
            local parts = {}
            if e.real then parts[#parts + 1] = "|cffffd100Real|r" end
            if e.quest then parts[#parts + 1] = "|cffffff4dQuest item|r" end
            v = #parts > 0 and table.concat(parts, " + ") or "|cffff9020Loot|r"
        elseif e.had and not k.left[e.key] then
            v = "|cff909090Real done today|r"
        else
            v = "|cff40ff40Looted|r"
        end
        r.value:SetText(v)
        r:Show()
    end
    for i = n + 1, #f.rows do f.rows[i]:Hide() end
    f:SetHeight(HEAD_H + n * (ROW_H + 2) + 4)
    return f, left
end

local function Wanted()
    return M.db.blWindow ~= false and mod.BossLootShowsHere and mod.BossLootShowsHere()
end

-- a report came in for boss (kills[boss] = k, hadReal[boss] = had)
function LW.Update(boss, k, had)
    if not Wanted() or not k then return end
    -- the newest kill takes the window (an older one only once the shown one is done or closed)
    if current and current ~= boss and win and win:IsShown() and not win.done then
        local cur = mod.BossLoot and mod.BossLoot.kills[current]
        if cur and not cur.done and (k.at or 0) < (cur.at or 0) then return end
    end
    if current ~= boss and k.done then return end      -- (never open on a boss already finished)
    current = boss
    local f, left = Render(boss, k, had)
    f.done = left == 0
    if left == 0 then
        if f:IsShown() then hideAt = GetTime() + 8 end
    else
        hideAt = nil
        if not f:IsShown() then f:Show() end
    end
end

-- with each reminder
function LW.Flash(boss)
    if not win or not win:IsShown() or current ~= boss then return end
    win.flashLeft = 1.5
end

-- a sample, to place it (from the settings page)
function LW.Sample()
    local me = MMT.PlayerFull and MMT.PlayerFull() or "You-Realm"
    local k = { at = GetTime(), left = { [me] = false, ["Alt One-Realm"] = true, ["Alt Two-Realm"] = true, ["Alt Three-Realm"] = false },
        real = { ["Alt One-Realm"] = true }, quest = { ["Alt Two-Realm"] = true } }
    local had = { ["Alt Four-Realm"] = true }
    current = "Sample boss"
    local f = Render("Sample boss", k, had)
    f.done = false
    hideAt = GetTime() + 20
    f:Show()
    f.flashLeft = 1.5
end

function LW.Hide() if win then win:Hide() end end
function LW.Shown() return win and win:IsShown() and current or nil end
