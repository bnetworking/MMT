-- MMT: vertical, movable window with XP %, rested XP %, layer and phasing
-- of every online team member. Offline members are hidden. A row shows the name
-- and the other pieces (XPPieces.lua) in the player's order, the bar behind them;
-- /mmt info arrange drags them (and the rows) into place.

local _, ns = ...

local PAD = 3
local function Gap() return ns.db.xp.rowGap or 3 end
local A = { 0.31, 0.70, 1.00 }

local f = CreateFrame("Frame", "MMTXPFrame", UIParent)
f:SetFrameStrata("MEDIUM")
f:SetClampedToScreen(true)
f:SetMovable(true)
f:RegisterForDrag("LeftButton")
f:Hide()
f.bg = f:CreateTexture(nil, "BACKGROUND")
f.bg:SetAllPoints()
f.rows = {}

-- moving: Shift + drag, or the move tab (unless locked)
local dragging, dragEnd = false, 0
f:SetScript("OnDragStart", function(self)
    if ns.db.xp.locked or not IsShiftKeyDown() then return end
    dragging = true
    self:StartMoving()
end)
f:SetScript("OnDragStop", function(self)
    if not dragging then return end
    dragging, dragEnd = false, GetTime()
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    ns.db.xp.point = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) }
end)
-- the window's own border / background: right-click = settings
f:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" and GetTime() - dragEnd > 0.2 then ns.ToggleConfig("xp") end
end)

-- move tab above the top-left corner: while unlocked, it shows when the mouse is over the
-- window (always while arranging); dragging it moves the window, no Shift needed
local handle = CreateFrame("Frame", nil, f)
handle:SetSize(40, 12)
handle:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, 0)
handle.bg = handle:CreateTexture(nil, "BACKGROUND")
handle.bg:SetAllPoints()
handle.bg:SetColorTexture(0, 0, 0, 0.6)
handle.line = handle:CreateTexture(nil, "BORDER")
handle.line:SetPoint("TOPLEFT"); handle.line:SetPoint("TOPRIGHT")
handle.line:SetHeight(1)
handle.line:SetColorTexture(A[1], A[2], A[3], 0.8)
for c = 0, 4 do
    for r = 0, 1 do
        local d = handle:CreateTexture(nil, "ARTWORK")
        d:SetSize(2, 2)
        d:SetPoint("CENTER", (c - 2) * 5, r == 0 and 2 or -2)
        d:SetColorTexture(1, 1, 1, 0.8)
    end
end
handle:EnableMouse(true)
handle:RegisterForDrag("LeftButton")
handle:SetScript("OnDragStart", function()
    if ns.db.xp.locked then return end
    dragging = true
    f:StartMoving()
end)
handle:SetScript("OnDragStop", function() f:GetScript("OnDragStop")(f) end)
handle:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Info window")
    GameTooltip:AddLine("Drag to move it. Lock its position on the Info Window page.", 1, 1, 1, true)
    GameTooltip:Show()
end)
handle:SetScript("OnLeave", function() GameTooltip:Hide() end)
handle:Hide()
f.handle = handle

local function HandleWanted()
    if ns.db.xp.locked then return false end
    return dragging or ns.xpArrange or f:IsMouseOver(14, 0, 0, 0) or handle:IsMouseOver()
end
local handleCheck = 0
f:SetScript("OnUpdate", function(_, elapsed)
    handleCheck = handleCheck + elapsed
    if handleCheck < 0.15 then return end
    handleCheck = 0
    handle:SetShown(HandleWanted() and true or false)
end)

---------------------------------------------------------------------------
-- Row actions
--   click: FTL leader   right-click: invite   middle-click: invite the team
--   Ctrl-click: inspect   Ctrl-right-click: talents
--   Shift + drag: move   Shift-right-click: settings
---------------------------------------------------------------------------
local function GroupUnit(key)
    if ns.IsSelf(key) then return "player" end
    return ns.UnitForMember(key)
end

local function CanLead()
    return not IsInGroup() or UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
end

local function Invite(key)
    if ns.IsSelf(key) then return end
    if ns.UnitForMember(key) then ns.Print("%s is already in your group.", ns.FullDisplay(key)) return end
    if not CanLead() then ns.Print("Only the group leader can invite.") return end
    local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
    local ok, err = pcall(invite, ns.WhisperTarget(key))
    ns.Debug("Info window invite %s -> %s %s", ns.Repr(ns.WhisperTarget(key)), tostring(ok), tostring(err or ""))
    if ok then ns.Print("Invited %s.", ns.FullDisplay(key)) end
end

-- middle-click: invite every team member who isn't in the group yet (the same
-- as the key binding and /mmt invite: TeamInvite.lua)
local function InviteTeam() ns.InviteTeam(true) end

local function MakeLeader(key)
    if not ns.db.ftl.enabled then ns.Print("FTL is switched off (/mmt > FTL).") return end
    ns.SetFTLLeader(key)
end

-- Blizzard windows are only opened outside combat (opening them from addon
-- code in combat can trigger the "blocked action" message)
local function NotInCombat()
    if InCombatLockdown() then ns.Print("Not in combat.") return false end
    return true
end

-- Forever's unit menu has "View Talents" (below "Inspect"), which opens the
-- talents in their own window. The menu entry is a UnitPopup button mixin;
-- MMT finds it by name and calls its OnClick the way the menu does. Fallback:
-- inspect, then the inspect window's Talents button / tab.
local talentMixin

local function FindTalentMixin()
    if talentMixin then return talentMixin end   -- only a find is kept (the menu code may load later)
    local names = {}
    for name, v in pairs(_G) do
        if type(name) == "string" and type(v) == "table" and name:find("^UnitPopup") and name:find("Talent")
            and type(rawget(v, "OnClick")) == "function" then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    -- prefer "View..." / "Inspect..." over others
    for _, name in ipairs(names) do
        if name:find("View") or name:find("Inspect") then talentMixin = _G[name] break end
    end
    talentMixin = talentMixin or (names[1] and _G[names[1]])
    ns.Debug("talent view: menu entries %s -> %s", table.concat(names, ", "), tostring(#names > 0))
    return talentMixin
end

-- debug: every global name about talents / inspect (/mmt debug talents)
function ns.ListTalentGlobals()
    local out = {}
    for name, v in pairs(_G) do
        if type(name) == "string" and #out < 300 and (name:find("Talent") or name:find("Inspect")
            or (name:find("^UnitPopup") and name:find("Mixin$"))) then
            out[#out + 1] = name .. " (" .. type(v) .. ")"
        end
    end
    table.sort(out)
    return out
end

local function ClickTalentsButton(frame, depth)
    if not frame or depth > 4 or not frame.GetChildren then return false end
    for _, child in ipairs({ frame:GetChildren() }) do
        if child.IsShown and child:IsShown() and child.GetText and child.Click then
            local text = child:GetText()
            if type(text) == "string" and not ns.IsSecret(text)
                and (text == (TALENTS or "Talents") or text:lower():find("talent", 1, true)) then
                pcall(child.Click, child)
                ns.Debug("talent view: clicked %s (%s)", child:GetName() or "button", text)
                return true
            end
        end
        if ClickTalentsButton(child, depth + 1) then return true end
    end
    return false
end

local function ViewTalents(unit, key)
    local mixin = FindTalentMixin()
    if mixin then
        local ctx = { unit = unit, name = GetUnitName(unit, true), guid = UnitGUID(unit) }
        local ok, err = pcall(mixin.OnClick, mixin, ctx)
        ns.Debug("talent view: menu entry OnClick(%s) -> %s %s", unit, tostring(ok), tostring(err or ""))
        if ok then return end
    end
    -- fallback: inspect window, then its Talents button / tab
    local ok, err = pcall(InspectUnit, unit)
    ns.Debug("InspectUnit(%s) -> %s %s", unit, tostring(ok), tostring(err or ""))
    if not ok then return end
    C_Timer.After(0.6, function()
        if ClickTalentsButton(InspectFrame, 0) then return end
        if InspectFrameTab3 and InspectFrameTab3:IsShown() then pcall(InspectFrameTab3.Click, InspectFrameTab3) return end
        ns.Debug("talent view: no Talents button found; /mmt debug talents lists candidates")
        ns.Print("Couldn't open the talents of %s. Please run /mmt debug talents and send me the report.", ns.FullDisplay(key))
    end)
end

local function Inspect(key, talents)
    if not NotInCombat() then return end
    if ns.IsSelf(key) then
        if talents then
            if ToggleTalentFrame then pcall(ToggleTalentFrame)
            elseif PlayerSpellsUtil and PlayerSpellsUtil.ToggleClassTalentFrame then pcall(PlayerSpellsUtil.ToggleClassTalentFrame) end
        elseif ToggleCharacter then
            pcall(ToggleCharacter, "PaperDollFrame")
        end
        return
    end
    local unit = GroupUnit(key)
    if not unit then ns.Print("%s must be in your group to be inspected.", ns.FullDisplay(key)) return end
    if CanInspect and not CanInspect(unit) then ns.Print("%s is too far away to inspect.", ns.FullDisplay(key)) return end
    if not InspectUnit then return end
    if talents then ViewTalents(unit, key) return end
    local ok, err = pcall(InspectUnit, unit)
    ns.Debug("InspectUnit(%s) -> %s %s", unit, tostring(ok), tostring(err or ""))
end

local function RowClick(row, button)
    local key = row.key
    if not key or dragging or GetTime() - dragEnd < 0.2 then return end
    if ns.xpArrange then return end                -- arranging: rows are dragged, not clicked
    local shift, ctrl = IsShiftKeyDown(), IsControlKeyDown()
    if button == "MiddleButton" then InviteTeam() return end
    if button == "RightButton" and shift then ns.ToggleConfig("xp") return end
    if shift then return end                      -- Shift + drag moves the window
    if button == "LeftButton" then
        if ctrl then Inspect(key, false) else MakeLeader(key) end
    elseif button == "RightButton" then
        if ctrl then Inspect(key, true) else Invite(key) end
    end
end

-- gold / silver / copper for the tooltip. The game's coin string (GetCoinTextureString) shifts each
-- icon 2 px right of where its width is measured, so in a right-aligned tooltip line the last coin
-- ran past the edge and was cut off: these icons have no offset, so drawn = measured
local TIP_COIN = "|TInterface\\MoneyFrame\\UI-%sIcon:0:0:0:0|t"
local function TipCoins(copper)
    copper = math.floor(copper or 0)
    local g, sv, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. TIP_COIN:format("Gold") end
    if g > 0 or sv > 0 then parts[#parts + 1] = sv .. TIP_COIN:format("Silver") end
    parts[#parts + 1] = c .. TIP_COIN:format("Copper")
    return table.concat(parts, " ")
end

-- mouseover on a row: full name and all details of that member
local function RowTooltip(row)
    local key, s = row.key, row.status
    if not key or not s then return end
    local tip = ns.MemberTooltip(row, key, "ANCHOR_RIGHT")
    tip:AddLine(" ")
    if s.isMax or s.max <= 0 then
        tip:AddDoubleLine("Level " .. s.level, "max level", 1, 1, 1, 0.7, 0.7, 0.7)
    else
        tip:AddDoubleLine("Level " .. s.level, ("%d / %d XP (%.1f%%)"):format(s.cur, s.max, s.cur / s.max * 100), 1, 1, 1, 1, 1, 1)
        if s.rested > 0 then
            local rr, rg, rb = ns.XPRestedTextColour()
            tip:AddDoubleLine("Rested", ("%d XP (%d%%)"):format(s.rested, math.floor(s.rested / s.max * 100 + 0.5)), rr, rg, rb, rr, rg, rb)
        end
        if ns.LevelUpTooltip then ns.LevelUpTooltip(tip, key, s) end
        if ns.FlightTooltip then ns.FlightTooltip(tip, key, s) end
        for _, sh in ipairs(ns.XPBarPieces(key, s)) do
            if sh.def.barTitle then   -- a tooltip line only when the piece names one
                local r, g, b = 0.4 + sh.r * 0.6, 0.4 + sh.g * 0.6, 0.4 + sh.b * 0.6   -- readable on the dark tooltip
                local right = ("%d XP (%d%%)"):format(sh.xp, math.floor(sh.xp / s.max * 100 + 0.5))
                if s.cur + sh.xp >= s.max then right = right .. ", next level" end
                tip:AddDoubleLine(sh.def.barTitle, right, r, g, b, r, g, b)
            end
        end
    end
    if s.money then tip:AddDoubleLine("Gold", TipCoins(s.money), 1, 1, 1, 1, 1, 1) end
    for _, c in ipairs({ { "mf", "Merchant's Favor" }, { "ur", "Undermine Real" } }) do
        local n = ns.CurrencyOf(key, s, c[1])
        if n then tip:AddDoubleLine(ns.CurrencyName(c[1], c[2]), tostring(n), 1, 1, 1, 1, 1, 1) end
    end
    if s.free then tip:AddDoubleLine("Bags", ("%d of %d slots free"):format(s.free, s.slots or 0), 1, 1, 1, 1, 1, 1) end
    if s.durMin then
        tip:AddDoubleLine("Durability", ("lowest %d%%, average %d%%"):format(s.durMin, s.durAvg or s.durMin), 1, 1, 1, 1, 1, 1)
    end
    if s.rep then
        local c = FACTION_BAR_COLORS and FACTION_BAR_COLORS[s.rep.standing]
        local standing = _G["FACTION_STANDING_LABEL" .. tostring(s.rep.standing)] or ""
        tip:AddDoubleLine(s.rep.name, ("%s  %d / %d"):format(standing, s.rep.cur or 0, s.rep.max or 0),
            1, 1, 1, c and c.r or 1, c and c.g or 1, c and c.b or 1)
    end
    if ns.ReagentTooltip then ns.ReagentTooltip(tip, key, s) end
    if ns.PetTooltip and ns.XPPieceOn("pet") then ns.PetTooltip(tip, key) end
    if ns.HasMail and ns.HasMail(key) then tip:AddDoubleLine("Mail", "new mail waiting", 1, 1, 1, 1, 0.82, 0) end
    tip:AddDoubleLine("Layer", s.layer and ("#" .. s.layer) or "unknown", 1, 1, 1, 0.7, 0.7, 0.7)
    local phase = ns.PhaseOf(key)
    if phase then tip:AddDoubleLine("Phasing", phase, 1, 1, 1, 1, 0.25, 0.25) end
    if ns.db.xp.followCheck then
        local fi = ns.FollowInfo(key)
        if fi and fi.broken then
            tip:AddDoubleLine("Follow", "stopped following " .. ns.Ago(time() - math.floor(GetTime() - (fi.since or GetTime()))), 1, 1, 1, 1, 0.3, 0.3)
        elseif fi and fi.combatBreak then
            tip:AddDoubleLine("Follow", "broke in combat", 1, 1, 1, 1, 0.85, 0.2)
        elseif fi and fi.following then
            local t = fi.targetKey and ns.FullDisplay(fi.targetKey) or fi.target
            tip:AddDoubleLine("Follow", t and ("following " .. t) or "following", 1, 1, 1, 0.4, 1, 0.4)
        end
    end
    local cc = ns.db.cc.enabled and ns.CCState and ns.CCState(key)
    if cc then
        local left, spell = ns.CCLeft(cc), ns.CCSpellName(cc)
        tip:AddDoubleLine("Control", ns.CCLabel(cc.kind) .. (left and (", " .. left .. " s") or "") .. (spell and (" (" .. spell .. ")") or ""),
            1, 1, 1, 1, 0.6, 0.1)
    end
    if ns.IsFTLLeader(key) then tip:AddLine("FTL leader: {FTL} macros point to this character.", 1, 0.82, 0) end
    tip:AddLine(" ")
    if ns.xpArrange then
        tip:AddLine("Arranging: drag the row up or down, or a piece along it. /mmt info arrange to stop.", 0.5, 0.5, 0.5, true)
        tip:Show()
        return
    end
    tip:AddLine("Click: make FTL leader   Right-click: invite", 0.5, 0.5, 0.5)
    tip:AddLine(ns.IsSelf(key) and "Ctrl-click: character   Ctrl-right-click: talents"
        or "Ctrl-click: inspect   Ctrl-right-click: talents", 0.5, 0.5, 0.5)
    tip:AddLine("Middle-click: invite the whole team", 0.5, 0.5, 0.5)
    tip:AddLine((ns.db.xp.locked and "" or "Shift-drag or the tab above: move   ") .. "Shift-right-click: settings", 0.5, 0.5, 0.5)
    tip:Show()
end

---------------------------------------------------------------------------
-- Arranging (ns.xpArrange, session only: /mmt info arrange, Info Window page):
-- every switched-on piece, the name included, shows with dots and can be
-- dragged along its row (XPPieces.lua keeps the order); a row dragged up or
-- down changes the team order.
---------------------------------------------------------------------------
local drag   -- { kind = "piece", id, row } | { kind = "row", key }
local driver = CreateFrame("Frame")
driver:Hide()
local marker = CreateFrame("Frame", nil, f)
marker:SetFrameLevel(f:GetFrameLevel() + 30)
marker.tex = marker:CreateTexture(nil, "OVERLAY")
marker.tex:SetAllPoints()
marker.tex:SetColorTexture(1, 0.82, 0, 1)
marker:Hide()

local function PieceGap() return math.max(4, math.floor(ns.db.xp.size * 0.5)) end
local rowWidth = 325   -- the rows' width at the last redraw: the set width, or more when the pieces need it

local function Cursor()
    local scale = f:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    return cx / scale, cy / scale
end

-- the piece a dragged one would go before (nil: the end of the row)
local function PieceTarget(d)
    local row = d.row
    local cx = Cursor()
    local frames = {}
    for _, p in ipairs(row.pieces) do
        if p:IsShown() and p.id then frames[#frames + 1] = p end
    end
    table.sort(frames, function(a, b) return (a:GetLeft() or 0) < (b:GetLeft() or 0) end)
    for _, p in ipairs(frames) do
        local l, r = p:GetLeft(), p:GetRight()
        if l and r and cx < (l + r) / 2 then return p.id, p, frames end
    end
    return nil, nil, frames
end

local function PieceNoMove(d, beforeId)
    if beforeId == d.id then return true end
    local next, seen
    for _, q in ipairs(ns.XPPieceOrder()) do
        if q.id == d.id then seen = true
        elseif seen and (q.on or q.id == "name") and ns.xpPieces[q.id] then next = q.id break end
    end
    return next == beforeId
end

-- the row a dragged one would go above (nil: below the last)
local function RowTarget()
    local _, cy = Cursor()
    local last
    for _, row in ipairs(f.rows) do
        if row:IsShown() and row.key then
            local t, b = row:GetTop(), row:GetBottom()
            if t and b and cy > (t + b) / 2 then return row.key, row end
            last = row
        end
    end
    return nil, nil, last
end

local function RowNoMove(d, beforeKey)
    if beforeKey == d.key then return true end
    local seen
    for _, row in ipairs(f.rows) do
        if row:IsShown() and row.key then
            if seen then return row.key == beforeKey end
            if row.key == d.key then seen = true end
        end
    end
    return beforeKey == nil
end

local function ShowMarker()
    local d = drag
    marker:ClearAllPoints()
    local x = ns.db.xp
    local h = math.max(x.barHeight, x.size + 4)
    if d.kind == "piece" then
        local beforeId, p, frames = PieceTarget(d)
        if PieceNoMove(d, beforeId) then marker:Hide() return end
        local half = PieceGap() / 2
        marker:SetSize(2, h)
        if p then
            marker:SetPoint("CENTER", p, "LEFT", -half, 0)
        elseif #frames > 0 then
            marker:SetPoint("CENTER", frames[#frames], "RIGHT", half, 0)
        else
            marker:SetPoint("LEFT", d.row, "LEFT", 2, 0)
        end
    else
        local beforeKey, row, last = RowTarget()
        if RowNoMove(d, beforeKey) or not (row or last) then marker:Hide() return end
        local half = Gap() / 2
        marker:SetSize(rowWidth, 2)
        if row then marker:SetPoint("CENTER", row, "TOP", 0, half)
        else marker:SetPoint("CENTER", last, "BOTTOM", 0, -half) end
    end
    marker:Show()
end

local function EndDrag()
    local d = drag
    if not d then return end
    drag = nil
    driver:Hide()
    marker:Hide()
    if d.kind == "piece" then
        local beforeId = PieceTarget(d)
        if not PieceNoMove(d, beforeId) then ns.MoveXPPiece(d.id, nil, beforeId) return end
    else
        local beforeKey = RowTarget()
        if not RowNoMove(d, beforeKey) then ns.MoveMemberBefore(d.key, beforeKey) return end
    end
    ns.UpdateXPWindow()   -- undim
end

driver:SetScript("OnUpdate", function()
    if not drag then driver:Hide() return end
    if not IsMouseButtonDown("LeftButton") then EndDrag() return end
    ShowMarker()
end)

local function StartDrag(d)
    GameTooltip:Hide()
    drag = d
    ns.UpdateXPWindow()   -- dims it
    driver:Show()
end

function ns.ToggleXPArrange(on)
    if on == nil then on = not ns.xpArrange end
    ns.xpArrange = on and true or nil
    if on and not ns.db.xp.enabled then ns.Print("The Info window is hidden: /mmt info shows it.") end
    ns.Print(on and "Info window: arranging. Drag a piece (the name too) along its row, or a row up or down. /mmt info arrange again to stop."
        or "Info window: arranging off.")
    ns.Refresh()
end

local function DotGrip(parent)
    local g = CreateFrame("Frame", nil, parent)
    g:SetSize(6, 10)
    for c = 0, 1 do
        for r = 0, 2 do
            local d = g:CreateTexture(nil, "OVERLAY")
            d:SetSize(2, 2)
            d:SetPoint("TOPLEFT", c * 4, -r * 4)
            d:SetColorTexture(1, 1, 1, 0.9)
        end
    end
    return g
end

-- one piece of a row: its own frame, so it can be dragged while arranging
local function PieceFrame(row, n)
    local p = row.pieces[n]
    if p then return p end
    p = CreateFrame("Frame", nil, row)
    p:SetFrameLevel(row:GetFrameLevel() + 4)
    p.bg = p:CreateTexture(nil, "BACKGROUND")
    p.bg:SetAllPoints()
    p.bg:SetColorTexture(0, 0, 0, 0.55)
    p.grip = DotGrip(p)
    p.grip:SetPoint("LEFT", 2, 0)
    p.text = p:CreateFontString(nil, "OVERLAY")
    p.text:SetWordWrap(false)
    -- pulsing text ("LvlUp available", a big XP gain)
    p.pulse = p.text:CreateAnimationGroup()
    p.pulse:SetLooping("BOUNCE")
    local pf = p.pulse:CreateAnimation("Alpha")
    pf:SetFromAlpha(1); pf:SetToAlpha(0.3); pf:SetDuration(0.5)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", function(self)
        if ns.xpArrange and self.id and not drag then StartDrag({ kind = "piece", id = self.id, row = row }) end
    end)
    p:SetScript("OnDragStop", EndDrag)
    p:SetScript("OnEnter", function(self)
        local d = self.id and ns.xpPieces[self.id]
        if not d then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(d.title)
        GameTooltip:AddLine("Drag along the row to move it.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    p:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p:Hide()
    row.pieces[n] = p
    return p
end

-- piece.lead: room before the text (the name's Layer Hop tag)
local function SetPiece(p, piece, h, arranging)
    local x = ns.db.xp
    ns.ApplyFont(p.text, x.font, x.size, x.outline)
    p.text:SetText(piece.text)
    if piece.colour then p.text:SetTextColor(piece.colour[1], piece.colour[2], piece.colour[3]) else p.text:SetTextColor(1, 1, 1) end
    local pad = (arranging and 10 or 0) + (piece.lead or 0)
    p.text:ClearAllPoints()
    p.text:SetPoint("LEFT", pad, 0)
    local w = p.text:GetStringWidth() or 0
    if piece.alts then
        -- values taking turns (Info Cycling, flights in the name): as wide as the widest
        for _, t in ipairs(piece.alts) do
            p.text:SetText(t)
            w = math.max(w, p.text:GetStringWidth() or 0)
        end
        p.text:SetText(piece.text)
    end
    p:SetSize(math.ceil(w) + pad + (arranging and 3 or 0), h)
    p.fade = (piece.fade and not arranging) and true or nil
    p.id = piece.id
    local draggable = arranging and piece.id ~= nil
    local c = piece.id == "name" and ns.XP_NAME_COLOUR or ns.XP_PIECE_COLOUR
    p.bg:SetColorTexture(c[1] * 0.3, c[2] * 0.3, c[3] * 0.3, 0.8)   -- the side's colour, dark
    p.bg:SetShown(draggable)
    p.grip:SetShown(draggable)
    p:EnableMouse(draggable)
    p:SetAlpha((drag and drag.kind == "piece" and drag.id == piece.id and drag.row == p:GetParent()) and 0.4 or 1)
    if p.fade then p:SetAlpha(ns.XPFadeAlpha()) end
    if piece.pulse then
        if not p.pulse:IsPlaying() then p.pulse:Play() end
    elseif p.pulse:IsPlaying() then
        p.pulse:Stop()
    end
    p:ClearAllPoints()
    p:Show()
end

local function Row(i)
    local row = f.rows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, f)
    row.pieces = {}
    -- the bar starts right of the left pieces (gold, bags, durability, ...)
    row.bar = CreateFrame("Frame", nil, row)
    row.bar:SetPoint("TOPRIGHT"); row.bar:SetPoint("BOTTOMRIGHT")
    row.bar:SetPoint("LEFT", 0, 0)
    row.track = row.bar:CreateTexture(nil, "BACKGROUND")
    row.track:SetAllPoints()
    row.track:SetColorTexture(1, 1, 1, 0.04)
    row.fill = row.bar:CreateTexture(nil, "BORDER")
    row.fill:SetPoint("TOPLEFT"); row.fill:SetPoint("BOTTOMLEFT")
    row.rest = row.bar:CreateTexture(nil, "BORDER")
    row.rest:SetColorTexture(1, 1, 1, 1)   -- coloured in Update (rested colour setting)
    -- a big XP gain: the gained part of the bar lights up (CheckGain)
    row.gain = row.bar:CreateTexture(nil, "ARTWORK")
    row.gain:SetPoint("TOP"); row.gain:SetPoint("BOTTOM")
    row.gain:SetColorTexture(1, 0.85, 0.2, 0.8)
    row.gain:SetAlpha(0)
    row.gain.anim = row.gain:CreateAnimationGroup()
    local steps = { { 0, 1, 0.15 }, { 1, 0.3, 0.3 }, { 0.3, 1, 0.3 }, { 1, 0.3, 0.3 }, { 0.3, 1, 0.3 }, { 1, 0, 0.8 } }
    for n, st in ipairs(steps) do
        local a = row.gain.anim:CreateAnimation("Alpha")
        a:SetFromAlpha(st[1]); a:SetToAlpha(st[2]); a:SetDuration(st[3]); a:SetOrder(n)
    end
    row.gain.anim:SetScript("OnFinished", function() row.gain:SetAlpha(0) row.gain:Hide() end)
    row.gain:Hide()
    row.shades = {}   -- shades of pieces with a bar value (XPPieces.lua), made when needed
    -- red, pulsing mark: this member stopped following
    row.alertLayer = CreateFrame("Frame", nil, row)   -- above the bar area
    row.alertLayer:SetAllPoints()
    row.alertLayer:SetFrameLevel(row:GetFrameLevel() + 3)
    row.alert = row.alertLayer:CreateTexture(nil, "OVERLAY")
    row.alert:SetAllPoints()
    row.alert:SetColorTexture(1, 0.1, 0.1, 0.35)
    row.alert.pulse = row.alert:CreateAnimationGroup()
    row.alert.pulse:SetLooping("BOUNCE")
    local afade = row.alert.pulse:CreateAnimation("Alpha")
    afade:SetFromAlpha(1); afade:SetToAlpha(0.3); afade:SetDuration(0.8)
    row.alert:Hide()
    -- orange, pulsing mark: this member can't move (stun, fear, root ...)
    row.ccMark = row.alertLayer:CreateTexture(nil, "OVERLAY")
    row.ccMark:SetAllPoints()
    row.ccMark:SetColorTexture(1, 0.55, 0.05, 0.35)
    row.ccMark.pulse = row.ccMark:CreateAnimationGroup()
    row.ccMark.pulse:SetLooping("BOUNCE")
    local cfade = row.ccMark.pulse:CreateAnimation("Alpha")
    cfade:SetFromAlpha(1); cfade:SetToAlpha(0.3); cfade:SetDuration(0.4)
    row.ccMark:Hide()
    row.name = row.bar:CreateFontString(nil, "OVERLAY")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    -- dots while arranging: the row itself can be dragged up or down
    row.grip = DotGrip(row.alertLayer)
    row.grip:SetPoint("RIGHT", row, "LEFT", -2, 0)
    row.grip:Hide()
    -- pulsing red "Layer Hop" left of the name; clickable even when the window is click-through
    row.hop = CreateFrame("Button", nil, row)
    row.hop:SetFrameLevel(row:GetFrameLevel() + 5)
    row.hop.text = row.hop:CreateFontString(nil, "OVERLAY")
    row.hop.text:SetPoint("LEFT")
    row.hop.text:SetTextColor(1, 0.2, 0.2)
    local pulse = row.hop.text:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1); fade:SetToAlpha(0.25); fade:SetDuration(0.6)
    row.hop.pulse = pulse
    row.hop:SetScript("OnClick", function() ns.HopClicked(row.key) end)
    row.hop:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Layer Hop", 1, 0.2, 0.2)
        if ns.IsSelf(row.key) then
            GameTooltip:AddLine("The game offers to move you to another layer. Click to accept in 3 seconds.", 1, 1, 1, true)
        else
            GameTooltip:AddLine(("%s has a layer hop pending. Click to make %s accept it in 3 seconds."):format(
                ns.FullDisplay(row.key), ns.FirstName(row.key)), 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    row.hop:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.hop:Hide()
    -- rows show details on mouseover and pass dragging / right-click to the window;
    -- while arranging, dragging a row (without Shift) moves it up or down
    row:RegisterForDrag("LeftButton")
    row:SetScript("OnDragStart", function(self)
        if ns.xpArrange and not IsShiftKeyDown() then
            if self.key and not drag then StartDrag({ kind = "row", key = self.key }) end
            return
        end
        f:GetScript("OnDragStart")(f)
    end)
    row:SetScript("OnDragStop", function()
        if drag then EndDrag() return end
        f:GetScript("OnDragStop")(f)
    end)
    row:SetScript("OnMouseUp", function(self, button) if self:IsMouseOver() then RowClick(self, button) end end)
    row:SetScript("OnEnter", RowTooltip)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.rows[i] = row
    return row
end

local Hex = ns.XPHex

-- big XP gains: at least FLASH_SHARE of the level's XP in one step (quest
-- turn-ins, ...) light up the gained part of the bar and the XP value
local FLASH_SHARE, FLASH_TIME = 0.03, 2.5
local seenXP, flash = {}, {}
local function CheckGain(key, s)
    if s.noData or s.isMax or (s.max or 0) <= 0 then seenXP[key] = nil return end
    local old = seenXP[key]
    seenXP[key] = { level = s.level, cur = s.cur, max = s.max }
    if not old or ns.db.xp.xpFlash == false then return end
    local gain, from
    if s.level == old.level then
        gain, from = s.cur - old.cur, old.cur / s.max
    elseif s.level == old.level + 1 then
        gain, from = (old.max - old.cur) + s.cur, 0
    else
        return
    end
    if gain <= 0 or gain < old.max * FLASH_SHARE then return end
    flash[key] = { untl = GetTime() + FLASH_TIME, from = from, to = math.min(1, s.cur / s.max), new = true }
    C_Timer.After(FLASH_TIME + 0.1, function() if ns.UpdateXPWindow then ns.UpdateXPWindow() end end)
end

function ns.XPGainFlashing(key)
    local fl = flash[key]
    return fl and GetTime() < fl.untl or false
end

local function ClassColor(class)
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c then return c.r, c.g, c.b end
    return nil
end

-- names to show, in team order (your own character first if not in the team)
local function Members()
    local list = {}
    local me = ns.PlayerFull()
    local inTeam = false
    for _, key in ipairs(ns.SortedMembers()) do
        if ns.IsSelf(key) then
            inTeam = true
            if ns.db.xp.showSelf then list[#list + 1] = key end
        elseif (ns.IsOnline(key) and ns.status[key]) or ns.DebugMode() then
            list[#list + 1] = key   -- debug mode: offline members too
        end
    end
    if not inTeam and ns.db.xp.showSelf and me then table.insert(list, 1, me) end
    return list
end

-- a member's status; in debug mode members never heard from get an empty one
local function StatusOf(key)
    if ns.status[key] then return ns.status[key] end
    if ns.IsSelf(key) then return ns.UpdateOwnStatus() end
    local m = ns.db.team[key]
    return { level = 0, cur = 0, max = 0, rested = 0, class = m and m.class, noData = true }
end

-- a row's pieces in order (the name among them); no data: the name and a
-- note; offline (debug mode): a note at the end
local function RowPieces(key, s, arranging)
    if s.noData and not arranging then
        return { { id = "name", name = true }, { text = Hex(0.5, 0.5, 0.5) .. "offline, no data|r" } }
    end
    local list = ns.XPRowPieces(key, s, arranging)
    if not ns.IsSelf(key) and not ns.IsOnline(key) then list[#list + 1] = { text = Hex(0.5, 0.5, 0.5) .. "offline|r" } end
    return list
end

-- lining up the pieces: a column per piece (in the pieces' order, notes like "offline" last),
-- as wide as its widest value; within it left / centred / right (x.pieceAlign), or ICONS:
-- each column by where its piece's icon sits (def.icon) - gold right (the coin icons line up),
-- bags and durability left (their icons line up), the rest centred
local SHIFT = { LEFT = 0, CENTER = 0.5, RIGHT = 1 }
local ICON_SHIFT = { START = 0, END = 1 }

-- how far into its column a piece is pushed (0 = left, 1 = right)
local function ShiftOf(p, shift)
    if shift ~= "ICONS" then return shift end
    local def = p.id and ns.xpPieces[p.id]
    return def and ICON_SHIFT[def.icon] or 0.5
end

local function ColumnKey(p, n) return p.id or ("_" .. n) end

-- { key, ... } in order, .width[key], .total (all columns and the gaps between them)
local function Columns(rowsFrames)
    local rank = {}
    for i, e in ipairs(ns.XPPieceOrder()) do rank[e.id] = i end
    local cols, width = {}, {}
    for _, frames in ipairs(rowsFrames) do
        for n, p in ipairs(frames) do
            local k = ColumnKey(p, n)
            if not width[k] then cols[#cols + 1] = k; width[k] = 0 end
            width[k] = math.max(width[k], p:GetWidth())
        end
    end
    table.sort(cols, function(a, b)
        local ra, rb = rank[a] or (1000 + #a), rank[b] or (1000 + #b)
        if ra ~= rb then return ra < rb end
        return a < b
    end)
    local total = 0
    for i, k in ipairs(cols) do total = total + width[k] + (i > 1 and PieceGap() or 0) end
    cols.width, cols.total = width, total
    return cols
end

-- width of one row's pieces side by side
local function Flow(frames)
    local w = 0
    for n, p in ipairs(frames) do w = w + p:GetWidth() + (n > 1 and PieceGap() or 0) end
    return w
end

-- places one row's pieces: cols = { {frame|nil, width}, ... } left to right in
-- the space 4 .. rowWidth - 4; "free" goes to the name column (SPLIT) or
-- before / around the pieces (LEFT / CENTER / RIGHT)
local function Place(row, cols, total, nameIndex, shift)
    local x = ns.db.xp
    local gap = PieceGap()
    local free = math.max(0, rowWidth - 8 - total)
    local px = 4
    if x.align == "CENTER" then px = 4 + math.floor(free / 2)
    elseif x.align == "RIGHT" then px = 4 + free end
    for c, col in ipairs(cols) do
        local cw = col[2]
        if x.align == "SPLIT" and c == nameIndex then cw = cw + free end
        local p = col[1]
        if p then
            local s = (c == nameIndex) and 0 or ShiftOf(p, shift)
            p:SetPoint("LEFT", row, "LEFT", px + math.floor((cw - p:GetWidth()) * s), 0)
        end
        px = px + cw + gap
    end
end

local cycleSlot   -- the 3 second slot the window was drawn in (Info Cycling)

-- values taking turns fade out and in at the end / start of each slot
local FADE = 0.35
function ns.XPFadeAlpha()
    local T = ns.XPCycleTime()
    local t = GetTime() % T
    return math.max(0, math.min(1, t / FADE, (T - t) / FADE))
end

-- on, and on this client (team windows setting, TeamWindows.lua)
ns.TeamWindow("xp", "Info window")
local function Wanted()
    return ns.db.xp.enabled and ns.ShowHere("xp")
end

local function Update()
    local x = ns.db.xp
    if not ns.ready or not Wanted() then f:Hide() return end
    ns.UpdateOwnStatus()
    local list = Members()
    if #list == 0 then f:Hide() return end
    local arranging = ns.xpArrange and true or false
    local h = math.max(x.barHeight, x.size + 4)
    local lined = x.pieceAlign ~= "OFF"
    local shift = (x.pieceAlign == "ICONS") and "ICONS" or SHIFT[x.pieceAlign] or 0.5

    -- Info Cycling / flights in the name: what is shown in this 3 second slot
    local slot = math.floor(GetTime() / ns.XPCycleTime())
    cycleSlot = slot
    ns.xpCycleIds = ns.XPCycleActive(list, StatusOf)
    local nIds = #ns.xpCycleIds
    ns.xpCycleNow = nIds > 0 and ns.xpCycleIds[slot % nIds + 1] or nil

    -- the name column's turns, the same for every row: the name, then flights,
    -- then "LvlUp available" - each only when some row has it. A row without
    -- it shows its name in that turn.
    local function FlyOf(key, s)
        return not arranging and x.flightName ~= false and ns.FlightText and ns.FlightText(key, s) or nil
    end
    local function LvlOf(key, s)
        if arranging or x.levelUpHint == false or x.levelUpName == false or x.barMode == "REP" then return nil end
        return ns.CanLevelUp and ns.CanLevelUp(key, s) and ns.LevelUpText and ns.LevelUpText() or nil
    end
    local nameTurns = { "name" }
    do
        local anyFly, anyLvl = false, false
        for _, key in ipairs(list) do
            local s = StatusOf(key)
            anyFly = anyFly or FlyOf(key, s) ~= nil
            anyLvl = anyLvl or LvlOf(key, s) ~= nil
        end
        if anyFly then nameTurns[#nameTurns + 1] = "fly" end
        if anyLvl then nameTurns[#nameTurns + 1] = "lvl" end
    end
    local nameTurn = nameTurns[slot % #nameTurns + 1]

    -- first pass: set up the pieces of every row, the name with its crown, notes and Layer Hop
    local rows = {}
    for i, key in ipairs(list) do
        local s = StatusOf(key)
        CheckGain(key, s)
        local row = Row(i)
        row.name:Hide()   -- (the name is a piece now)
        local broken = x.followCheck and ns.FollowBroken and ns.FollowBroken(key)
        local ccText = ns.db.cc.enabled and ns.CCShort and ns.CCShort(key)
        local cr, cg, cb = ClassColor(s.class)
        local useClass = x.classColors and cr
        local name = ns.Display(key)
        if ns.db.ftl.enabled and ns.db.ftl.crown and ns.IsFTLLeader(key) then
            local crown = "|TInterface\\GroupFrame\\UI-Group-LeaderIcon:0:0:0:-1|t"
            if ns.db.ftl.crownSide == "RIGHT" then name = name .. " " .. crown else name = crown .. name end
        end
        name = name .. (broken and " |cffff4040(no follow)|r" or "") .. (ccText and (" |cffffa020(" .. ccText .. ")|r") or "")
        -- Layer Hop tag before the name
        local hop = x.layerHopNotify and ns.HopPendingFor(key)
        local lead = 0
        if hop then
            ns.ApplyFont(row.hop.text, x.font, x.size, x.outline)
            local cdLeft = ns.HopCountdownFor and ns.HopCountdownFor(key)
            row.hop.text:SetText(cdLeft and ("Layer Hop " .. cdLeft) or "Layer Hop")
            row.hop:SetSize(row.hop.text:GetStringWidth() + 4, h)
            row.hop:Show()
            if not row.hop.pulse:IsPlaying() then row.hop.pulse:Play() end
            lead = row.hop:GetWidth() + 4
        else
            row.hop.pulse:Stop()
            row.hop:Hide()
        end
        local frames, nameIndex = {}, nil
        for n, piece in ipairs(RowPieces(key, s, arranging)) do
            local p = PieceFrame(row, n)
            if piece.name then
                piece = { id = "name", text = name, lead = lead,
                    colour = useClass and { cr, cg, cb } or { 1, 1, 1 } }
                -- on a flight / a level up ready to turn in: the same turn as all rows
                local fly, lvl = FlyOf(key, s), LvlOf(key, s)
                if #nameTurns > 1 then
                    local alts = { name }
                    if fly then alts[#alts + 1] = fly end
                    if lvl then alts[#alts + 1] = lvl end
                    piece.alts, piece.fade = alts, #alts > 1   -- (only the name: no fading)
                    piece.text = (nameTurn == "fly" and fly) or (nameTurn == "lvl" and lvl) or name
                end
                nameIndex = n
            end
            SetPiece(p, piece, h, arranging)
            frames[n] = p
        end
        for n = #frames + 1, #row.pieces do row.pieces[n]:Hide(); row.pieces[n].id = nil end
        rows[i] = { key = key, s = s, row = row, frames = frames, nameIndex = nameIndex, broken = broken,
            ccText = ccText, useClass = useClass, cr = cr, cg = cg, cb = cb, hop = hop }
    end
    -- the row width: the set width, or more when the pieces need it (never overlapping)
    local cols = Columns((function() local t = {} for i, r in ipairs(rows) do t[i] = r.frames end return t end)())
    local need = lined and cols.total or 0
    if not lined then for _, r in ipairs(rows) do need = math.max(need, Flow(r.frames)) end end
    rowWidth = math.max(x.width, math.ceil(need + 8))
    local rep = x.barMode == "REP"

    for i, e in ipairs(rows) do
        local key, s, row = e.key, e.s, e.row
        row.key, row.status = key, s
        row:EnableMouse(arranging or not x.clickThrough)
        row:SetAlpha((drag and drag.kind == "row" and drag.key == key) and 0.5 or 1)
        row.grip:SetShown(arranging)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", PAD + (arranging and 10 or 0), -(PAD + (i - 1) * (h + Gap())))
        row:SetSize(rowWidth, h)
        local pulsing = e.broken and ns.FollowJustBroke(key) and not e.ccText
        row.alert:SetShown(pulsing and true or false)
        if pulsing then
            if not row.alert.pulse:IsPlaying() then row.alert.pulse:Play() end
        else
            row.alert.pulse:Stop()
        end
        row.ccMark:SetShown(e.ccText and true or false)
        if e.ccText then
            if not row.ccMark.pulse:IsPlaying() then row.ccMark.pulse:Play() end
        else
            row.ccMark.pulse:Stop()
        end

        -- the pieces, left to right
        local placed, nameCol = {}, nil
        if lined then
            local byKey = {}
            for n, p in ipairs(e.frames) do byKey[ColumnKey(p, n)] = p end
            for c, k in ipairs(cols) do
                placed[c] = { byKey[k], cols.width[k] }
                if k == "name" then nameCol = c end
            end
            Place(row, placed, cols.total, nameCol, shift)
        else
            for n, p in ipairs(e.frames) do placed[n] = { p, p:GetWidth() } end
            Place(row, placed, Flow(e.frames), e.nameIndex, 0)
        end
        local namePiece = e.nameIndex and e.frames[e.nameIndex]
        if e.hop and namePiece then
            row.hop:ClearAllPoints()
            row.hop:SetPoint("LEFT", namePiece, "LEFT", arranging and 10 or 0, 0)
        end

        -- the bar behind the whole row
        row.bar:SetPoint("LEFT", 0, 0)
        local barWidth = rowWidth
        local br, bg, bb = ns.XPBarColour()
        local r, g, b = e.useClass and e.cr or br, e.useClass and e.cg or bg, e.useClass and e.cb or bb
        local pct, restPct
        if rep then
            local rp = s.rep
            pct = (rp and (rp.max or 0) > 0) and math.min(1, math.max(0, rp.cur / rp.max)) or (rp and 1 or 0)
            restPct = 0
            local rr, rg, rb = ns.XPRepColour(rp and rp.standing or 4)
            row.fill:SetColorTexture(rr * 0.7, rg * 0.7, rb * 0.7, 0.85)
        else
            pct = (s.isMax or s.max <= 0) and 0 or math.min(1, s.cur / s.max)
            restPct = (s.isMax or s.max <= 0) and 0 or math.min(1 - pct, s.rested / s.max)
            row.fill:SetColorTexture(r * 0.6, g * 0.6, b * 0.6, 0.85)
        end
        row.fill:SetShown(x.showBars and pct > 0)
        row.fill:SetWidth(math.max(1, barWidth * pct))
        -- shades of pieces (e.g. completed quest XP) right after the fill, then rested XP;
        -- each capped at the end of the bar, with a bright edge there when it would go past it
        local at, nShades = pct, 0
        if x.showBars and not rep and not s.isMax and s.max > 0 then
            for _, sh in ipairs(ns.XPBarPieces(key, s)) do
                if at >= 1 then break end
                nShades = nShades + 1
                local t = row.shades[nShades]
                if not t then
                    t = row.bar:CreateTexture(nil, "BORDER", nil, 1)
                    t.edge = row.bar:CreateTexture(nil, "BORDER", nil, 2)
                    t.edge:SetWidth(2)
                    t.edge:SetPoint("TOPRIGHT", row.bar, "TOPRIGHT"); t.edge:SetPoint("BOTTOMRIGHT", row.bar, "BOTTOMRIGHT")
                    row.shades[nShades] = t
                end
                local w = sh.xp / s.max
                local over = at + w > 1
                if over then w = 1 - at end
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", row.bar, "TOPLEFT", barWidth * at, 0)
                t:SetPoint("BOTTOMLEFT", row.bar, "BOTTOMLEFT", barWidth * at, 0)
                t:SetWidth(math.max(1, barWidth * w))
                t:SetColorTexture(sh.r, sh.g, sh.b, sh.a)
                t:Show()
                t.edge:SetColorTexture(sh.r, sh.g, sh.b, 1)
                t.edge:SetShown(over)
                at = at + w
            end
        end
        for i = nShades + 1, #row.shades do row.shades[i]:Hide(); row.shades[i].edge:Hide() end
        restPct = math.min(restPct, math.max(0, 1 - at))
        row.rest:SetColorTexture(ns.XPRestedColour())
        row.rest:ClearAllPoints()
        row.rest:SetPoint("TOPLEFT", row.bar, "TOPLEFT", barWidth * at, 0)
        row.rest:SetPoint("BOTTOMLEFT", row.bar, "BOTTOMLEFT", barWidth * at, 0)
        row.rest:SetShown(x.showBars and not rep and ns.XPPieceOn("rested") and restPct > 0)
        row.rest:SetWidth(math.max(1, barWidth * restPct))
        row.track:SetShown(x.showBars)
        local fl = flash[key]
        if fl and fl.new then
            fl.new = false
            if x.showBars and not rep and fl.to > fl.from then
                row.gain:ClearAllPoints()
                row.gain:SetPoint("TOP"); row.gain:SetPoint("BOTTOM")
                row.gain:SetPoint("LEFT", row.bar, "LEFT", math.floor(barWidth * fl.from), 0)
                row.gain:SetWidth(math.max(2, barWidth * (fl.to - fl.from)))
                row.gain:Show()
                row.gain.anim:Stop()
                row.gain.anim:Play()
            end
        elseif not fl and row.gain:IsShown() and not row.gain.anim:IsPlaying() then
            row.gain:Hide()
        end
        row:Show()
    end
    for i = #list + 1, #f.rows do f.rows[i]:Hide() end

    f:SetScale(x.scale)
    f:SetAlpha(x.alpha)
    f:SetSize(rowWidth + PAD * 2 + (arranging and 10 or 0), #list * (h + Gap()) - Gap() + PAD * 2)
    f.bg:SetColorTexture(0, 0, 0, x.bgAlpha)
    f:Show()
end
ns.UpdateXPWindow = Update

-- a new slot redraws the window (the next value); in between the fading
local fader = CreateFrame("Frame")
fader:SetScript("OnUpdate", function()
    if not f:IsShown() or ns.xpArrange then return end
    local now, T = GetTime(), ns.XPCycleTime()
    local slot = math.floor(now / T)
    local any = false
    for _, row in ipairs(f.rows) do
        if row:IsShown() then
            for _, p in ipairs(row.pieces) do if p.fade and p:IsShown() then any = true break end end
        end
        if any then break end
    end
    if not any then return end
    if slot ~= cycleSlot then Update() end
    local a = ns.XPFadeAlpha()
    for _, row in ipairs(f.rows) do
        if row:IsShown() then
            for _, p in ipairs(row.pieces) do if p.fade and p:IsShown() then p:SetAlpha(a) end end
        end
    end
end)

local function Layout()
    local x = ns.db.xp
    f:ClearAllPoints()
    local p = x.point
    f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    f:EnableMouse(ns.xpArrange or not x.clickThrough)
    Update()
end

function ns.ResetXPPosition()
    ns.db.xp.point = { unpack(ns.defaults.xp.point) }
    Layout()
end

function ns.ToggleXPWindow()
    ns.db.xp.enabled = not ns.db.xp.enabled
    ns.Refresh()
end

---------------------------------------------------------------------------
-- Other XP bars out of sight (option xp.hideOtherXP)
--   * the game's: the status bar container that shows XP goes to alpha 0
--     and its bar takes no mouse (never Hide: the game's bottom bars / Edit
--     Mode lay it out); a container showing a reputation stays
--   * EllesmereUI's XP bar: hidden, and hidden again whenever it shows; it
--     comes back on the next /reload after switching the option off
--   * HUF's XP bar (HUFxpBar): hidden, and hidden again whenever it shows;
--     switched off, HUF draws it again at once (HUF.ExtraBars.Update)
---------------------------------------------------------------------------
local faded = {}            -- frame -> true: alpha / mouse changed by MMT
local function Fade(fr, on)
    if on then
        if fr:GetAlpha() ~= 0 then fr:SetAlpha(0) end
        if not faded[fr] then
            faded[fr] = true
            if fr.EnableMouse and not InCombatLockdown() then pcall(fr.EnableMouse, fr, false) end
        end
    elseif faded[fr] then
        faded[fr] = nil
        fr:SetAlpha(1)
        if fr.EnableMouse and not InCombatLockdown() then pcall(fr.EnableMouse, fr, true) end
    end
end

-- the game's container is showing the XP bar
local function ShowsXP(c)
    local BE = StatusTrackingBarInfo and StatusTrackingBarInfo.BarsEnum
    local xp = BE and BE.Experience
    if xp and c.shownBarIndex ~= nil then return c.shownBarIndex == xp end
    local bar = xp and type(c.bars) == "table" and c.bars[xp]
    return bar and bar.IsShown and bar:IsShown() or false
end

local ellesmereHooked, hufHooked, hufHidden
local function HideOtherXP()
    local on = ns.db and ns.db.xp and ns.db.xp.hideOtherXP and true or false
    for _, name in ipairs({ "MainStatusTrackingBarContainer", "SecondaryStatusTrackingBarContainer" }) do
        local c = _G[name]
        if c then
            local xp = on and ShowsXP(c)
            Fade(c, xp)
            local BE = StatusTrackingBarInfo and StatusTrackingBarInfo.BarsEnum
            local bar = BE and type(c.bars) == "table" and c.bars[BE.Experience]
            if bar then Fade(bar, xp) end
        end
    end
    -- older clients: the classic XP bar
    for _, name in ipairs({ "MainMenuExpBar", "ExhaustionTick" }) do
        if _G[name] then Fade(_G[name], on) end
    end
    local e = _G.EllesmereEAB_XPBar
    if e then
        if on and e:IsShown() then e:Hide() end
        if on and not ellesmereHooked then
            ellesmereHooked = true
            hooksecurefunc(e, "Show", function(self)
                if ns.db and ns.db.xp and ns.db.xp.hideOtherXP then self:Hide() end
            end)
        end
    end
    local h = _G.HUFxpBar
    if h then
        if not hufHooked then
            hufHooked = true
            hooksecurefunc(h, "Show", function(self)
                if ns.db and ns.db.xp and ns.db.xp.hideOtherXP then self:Hide() end
            end)
        end
        if on then
            hufHidden = true
            if h:IsShown() then h:Hide() end
        elseif hufHidden then
            hufHidden = false
            local H = _G.HUF
            if type(H) == "table" and H.ExtraBars and H.ExtraBars.Update then pcall(H.ExtraBars.Update, "xp") end
        end
    end
end
ns.HideOtherXP = HideOtherXP

ns.OnRefresh(Layout)
ns.OnRefresh(HideOtherXP)
ns.OnLogin(function() C_Timer.NewTicker(0.5, HideOtherXP) end)
ns.Listen("STATUS_CHANGED", ns.Coalesce(Update, 0.1))   -- bursts (follow spam, many heartbeats): one redraw
ns.Listen("TEAM_CHANGED", Update)
ns.Listen("LEAD_CHANGED", function() if ns.ready then Update() end end)   -- team windows: the lead moved
ns.Listen("PROFILE_CHANGED", function() if ns.ready then Layout() end end)
ns.OnLogin(function()
    C_Timer.NewTicker(5, Update) -- drops members whose heartbeat stopped, updates phase tags
end)

-- HUF's unlock mode moves the Info window too
ns.OnLogin(function()
    local get, set = ns.HUFPlace(function() return ns.db.xp end, "point", f)
    ns.HUFMover("info", "Info window", f, function(fr) ns.db.xp.point = ns.PointOf(fr) end,
        function() return Wanted() end, "xp", get, set)
    ns.HUFScaleGrips("info", function() return ns.db.xp end, "scale", f, 0.5, 2)
end)
