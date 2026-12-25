-- MMT next: the building blocks every section uses, MMT's own and those of modules
-- (MMT.Next.Kit). What they are called and when to use which: DesignGuide.md in the
-- repository. All of them side by side in game: /mmtnext kit
--
-- Every block has Refresh() and is redrawn with its tab: when the tab opens, when any
-- setting changes and after a profile switch. "when" (a function) greys a block out while
-- it returns false.

local _, ns = ...
local UI = ns.UI
local Next = ns.Next
local A = UI.ACCENT

local Kit = {}
Next.Kit = Kit

Kit.GOLD = Next.GOLD                       -- headline of a section
Kit.ACCENT = A                             -- group titles, selected things, values
Kit.MUTED = { 0.6, 0.6, 0.6 }              -- descriptions and notes
Kit.WIDTH = Next.PAGE_W                    -- width of a tab
Kit.HEIGHT = Next.TAB_H                    -- height of a tab with a description
Kit.GAP = 10                               -- between tiles
Kit.ROW = 24                               -- height of an option row
Kit.PAD = 10                               -- inside a group tile
local SLIDER_W, BOX_W, CHOICE_W, COLOR_W, IN_GAP = 90, 44, 150, 60, 8

-- the page a block belongs to redraws it
local function Track(parent, w)
    local page = parent
    while page and type(rawget(page, "widgets")) ~= "table" do page = page:GetParent() end
    if page then table.insert(page.widgets, w) end
end

-- get, set of one setting: Kit.Bind(function() return M.db end, "reserve")
function Kit.Bind(where, key)
    return function() local t = where() return t and t[key] end,
           function(v) local t = where() if t then t[key] = v end end
end

---------------------------------------------------------------------------
-- A number: input box, with a small slider before it. Both show the same value.
-- n = { get =, set =, min =, max =, step = 1, slider = true, fmt = }
---------------------------------------------------------------------------
local function Number(parent, n)
    local min, max, step = n.min or 0, n.max or 100, n.step or 1
    local fmt = n.fmt or (step >= 1 and "%.0f" or step >= 0.1 and "%.1f" or "%.2f")
    local withSlider = n.slider ~= false
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize((withSlider and SLIDER_W + IN_GAP or 0) + BOX_W, UI.ROW - 2)
    local slider, updating

    local box = UI.EditBox(f, BOX_W, "")
    box:SetPoint("RIGHT")
    box:SetJustifyH("CENTER")
    box:SetTextInsets(2, 2, 0, 0)
    f.box = box

    local function Show(v, typed)
        updating = true
        if slider then slider:SetValue(v) end
        updating = false
        if typed or not box:HasFocus() then box:SetText(fmt:format(v)) end
    end
    local function Set(v, typed)
        v = math.floor((v - min) / step + 0.5) * step + min
        v = math.max(min, math.min(max, v))
        v = tonumber(fmt:format(v)) or v   -- 1.05, not 1.0500000000000001
        local new = v ~= n.get()
        if new then n.set(v) end
        Show(v, typed)
        if new then ns.Refresh() end
    end

    if withSlider then
        slider = CreateFrame("Slider", nil, f)
        slider:SetOrientation("HORIZONTAL")
        slider:SetSize(SLIDER_W, 14)
        slider:SetPoint("LEFT")
        slider:SetMinMaxValues(min, max)
        slider:SetValueStep(step)
        slider:SetObeyStepOnDrag(true)
        local track = slider:CreateTexture(nil, "BACKGROUND")
        track:SetColorTexture(0.18, 0.18, 0.18, 1)
        track:SetPoint("LEFT"); track:SetPoint("RIGHT"); track:SetHeight(4)
        local thumb = slider:CreateTexture(nil, "OVERLAY")
        thumb:SetColorTexture(A[1], A[2], A[3], 1)
        thumb:SetSize(8, 12)
        slider:SetThumbTexture(thumb)
        slider:SetScript("OnValueChanged", function(_, v)
            if updating then return end
            if box:HasFocus() then box.mmtDrop = true box:ClearFocus() end   -- the slider wins over a half typed number
            Set(v)
        end)
        f.slider = slider
    end

    -- typed: taken with Enter or by clicking elsewhere, Esc drops it
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self.mmtDrop = true self:ClearFocus() end)
    box:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:HookScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0)
        local drop = self.mmtDrop
        self.mmtDrop = nil
        local v = not drop and tonumber(((self:GetText() or ""):gsub(",", ".")))
        if v then Set(v, true) else Show(n.get() or min, true) end
    end)
    f.Refresh = function() Show(n.get() or min) end
    return f
end
Kit.Number = Number

---------------------------------------------------------------------------
-- An option: always one row. [x] label ........ slider [input] / [drop-down] / [colour]
-- o = { label =, tip =, get =, set =          the checkbox (left out: only a label)
--       number = { get =, set =, min =, max =, step =, slider = },
--       choice = { get =, set =, list = { { value =, text = }, ... } or a function, width = },
--       color  = { get =, set = },
--       when   = function }                   greyed out while it returns false
-- The value on the right is greyed out while the checkbox is off.
---------------------------------------------------------------------------
function Kit.Option(parent, width, o)
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(width, Kit.ROW)
    local value, valueW
    if o.number then
        value = Number(row, o.number)
        valueW = (o.number.slider ~= false and SLIDER_W + IN_GAP or 0) + BOX_W
    elseif o.choice then
        valueW = o.choice.width or CHOICE_W
        value = UI.Dropdown(row, valueW, "", o.choice.list, o.choice.get, o.choice.set)
    elseif o.color then
        valueW = COLOR_W
        value = UI.Color(row, valueW, "", o.color.get, o.color.set)
    end
    if value then value:SetPoint("RIGHT") end
    local left
    local leftW = width - (value and valueW + IN_GAP or 0)
    if o.get then
        left = UI.Check(row, leftW, o.label, o.get, o.set, o.tip)
    else
        left = CreateFrame("Frame", nil, row)
        left:SetSize(leftW, UI.ROW - 4)
        left.label = UI.Label(left, o.label)
        left.label:SetPoint("LEFT")
        left.label:SetPoint("RIGHT")
        left.label:SetJustifyH("LEFT")
        left.label:SetWordWrap(false)
        if o.tip then left:EnableMouse(true) UI.Tooltip(left, o.label, o.tip) end
    end
    left:SetPoint("LEFT")
    row.left, row.value = left, value
    row.Refresh = function()
        local on = not o.when or (o.when() and true or false)
        if left.Refresh then left.Refresh() end
        UI.SetActive(left, on)
        if value then
            if value.Refresh then value.Refresh() end
            UI.SetActive(value, on and (not o.get or (o.get() and true or false)))
        end
    end
    Track(parent, row)
    return row
end

---------------------------------------------------------------------------
-- A column: blocks below each other
---------------------------------------------------------------------------
local Column = {}
Column.__index = Column

function Kit.Column(parent, x, y, width)
    return setmetatable({ parent = parent, x = x, y = y, width = width }, Column)
end

-- everything added after this depends on fn (greyed out while it returns false), besides
-- its own "when"; Depends() ends it
function Column:Depends(fn) self.on = fn end

function Column:When(own)
    local on = self.on
    if not on then return own end
    if not own then return on end
    return function() return on() and own() end
end

function Column:Add(frame, height)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", self.parent, "TOPLEFT", self.x, self.y)
    self.y = self.y - (height or Kit.ROW)
    return frame
end
function Column:Space(h) self.y = self.y - (h or 8) end

-- greys a block of another kind by the column's Depends()
function Column:Follow(frame, own)
    local when = self:When(own)
    if when then
        Track(self.parent, { Refresh = function() UI.SetActive(frame, when() and true or false) end })
    end
    return frame
end

function Column:Option(o)
    local c = {}
    for k, v in pairs(o) do c[k] = v end
    c.when = self:When(o.when)
    return self:Add(Kit.Option(self.parent, self.width, c))
end
function Column:Check(label, get, set, tip) return self:Option({ label = label, get = get, set = set, tip = tip }) end

function Column:Note(text)
    local fs = UI.Label(self.parent, text)
    fs:SetTextColor(Kit.MUTED[1], Kit.MUTED[2], Kit.MUTED[3])
    fs:SetWidth(self.width)
    fs:SetJustifyH("LEFT")
    fs:SetPoint("TOPLEFT", self.parent, "TOPLEFT", self.x, self.y - 2)
    self.y = self.y - math.max(Kit.ROW - 4, (fs:GetStringHeight() or 12) + 8)
    return self:Follow(fs)
end

function Column:Button(text, onClick, tip, width)
    local b = UI.Button(self.parent, width or self.width, text, onClick)
    if tip then UI.Tooltip(b, text, tip) end
    return self:Follow(self:Add(b, Kit.ROW + 2))
end

-- the height the column took, e.g. for the tile around it
function Column:Used() return -self.y + Kit.PAD end

---------------------------------------------------------------------------
-- Group tiles: n next to each other fill the tab; column i of n
---------------------------------------------------------------------------
function Kit.TileW(n) return math.floor((Kit.WIDTH - (n - 1) * Kit.GAP) / n) end
function Kit.TileX(i, n) return (i - 1) * (Kit.TileW(n) + Kit.GAP) end

-- g = { title =, icon = "Interface\\Icons\\...", x = 0, y = 0, w = Kit.TileW(1), h = }
-- returns the tile and the column inside it. Without h: tile:Fit() after filling it.
function Kit.GroupTile(parent, g)
    local w = g.w or Kit.TileW(1)
    local t = ns.ConfigHelpers.Tile(parent, g.x or 0, g.y or 0, w, g.h or 60, g.title, g.icon)
    local col = Kit.Column(t, Kit.PAD, -44, w - 2 * Kit.PAD)
    function t:Fit(least)
        local h = math.max(col:Used(), least or 0)
        self:SetHeight(h)
        return h
    end
    return t, col
end

---------------------------------------------------------------------------
-- Scrolling: more content than room. An arrow in the middle of the top / bottom edge
-- while there is more that way; mouse wheel or a click on it.
-- local view, scroll = Kit.Scroll(parent, w, h) ... fill view ... scroll:SetContentHeight(h)
---------------------------------------------------------------------------
local STEP = 40
function Kit.Scroll(parent, w, h)
    local s = CreateFrame("ScrollFrame", nil, parent)
    s:SetSize(w, h)
    local view = CreateFrame("Frame", nil, s)
    view:SetSize(w, h)
    s:SetScrollChild(view)
    s.content = h
    local function By(d)
        local most = math.max(0, s.content - h)
        s:SetVerticalScroll(math.max(0, math.min(most, s:GetVerticalScroll() + d)))
        s:Arrows()
    end
    local function Edge(dir, point)
        local e = CreateFrame("Frame", nil, s)
        e:SetFrameLevel(s:GetFrameLevel() + 30)
        e:SetPoint(point .. "LEFT"); e:SetPoint(point .. "RIGHT")
        e:SetHeight(14)
        UI.Fill(e, 0.05, 0.05, 0.06, 0.85)
        local a = UI.ScrollArrow(e, dir, function() By(dir == "UP" and -STEP or STEP) end)
        a:SetPoint("CENTER")
        a:Show()
        e:Hide()
        return e
    end
    s.up, s.down = Edge("UP", "TOP"), Edge("DOWN", "BOTTOM")
    function s:Arrows()
        local at, most = self:GetVerticalScroll(), math.max(0, self.content - h)
        self.up:SetShown(at > 0.5)
        self.down:SetShown(at < most - 0.5)
    end
    function s:SetContentHeight(height)
        self.content = height
        view:SetHeight(math.max(h, height))
        By(0)
    end
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(_, delta) By(-delta * STEP) end)
    s:HookScript("OnVerticalScroll", function() s:Arrows() end)   -- (the search scrolls to its result)
    return view, s
end

-- a list of equal rows; scrolls with the same arrows:
-- list = Kit.List(parent, width, rows, rowHeight, makeRow(list, i), fillRow(row, entry, index));
-- list:Render(entries)
Kit.List = ns.ConfigHelpers.List

---------------------------------------------------------------------------
-- /mmtnext kit: every block with example values (nothing is saved)
---------------------------------------------------------------------------
local demo = { bags = true, bagsAt = 2, scale = 1, who = "LEADER", mode = true, kind = "BEAM", master = false,
    herbs = true, ore = false, size = 100, color = { r = 1, g = 0.84, b = 0.36 } }
local function D(key) return Kit.Bind(function() return demo end, key) end
local function Num(key, min, max, step, slider)
    local get, set = D(key)
    return { get = get, set = set, min = min, max = max, step = step, slider = slider }
end

local function OptionsTab(body)
    local w = Kit.TileW(2)
    local t1, c = Kit.GroupTile(body, { title = "Options", icon = "Interface\\Icons\\INV_Misc_Gear_01", w = w })
    local get, set = D("bags")
    c:Option({ label = "Checkbox, slider and input", tip = "Slider and input box change the same value.", get = get, set = set, number = Num("bagsAt", 0, 20) })
    c:Option({ label = "Checkbox and input", get = get, set = set, number = Num("bagsAt", 0, 20, 1, false) })
    c:Option({ label = "Slider and input", number = Num("scale", 0.5, 2, 0.05) })
    get, set = D("mode")
    local cget, cset = D("who")
    c:Option({ label = "Checkbox and drop-down", get = get, set = set, choice = { get = cget, set = cset,
        list = { { value = "LEADER", text = "Leader" }, { value = "TEAM", text = "Whole team" } } } })
    c:Note("A note explains what the options above can't say themselves.")
    c:Button("Button", function() end)

    local t2, d = Kit.GroupTile(body, { title = "Depending options", icon = "Interface\\Icons\\INV_Misc_Herb_10", x = Kit.TileX(2, 2), w = w })
    local mget, mset = D("master")
    d:Check("Main switch", mget, mset, "Everything below is greyed out while this is off.")
    d:Depends(mget)
    get, set = D("herbs")
    d:Check("Herbs", get, set)
    get, set = D("ore")
    d:Check("Ore", get, set)
    cget, cset = D("kind")
    d:Option({ label = "Style", choice = { get = cget, set = cset, list = { { value = "SPARKLES", text = "Sparkles" }, { value = "BEAM", text = "Beam of light" } } } })
    d:Option({ label = "Size", number = Num("size", 50, 200, 5) })
    cget, cset = D("color")
    d:Option({ label = "Color", color = { get = cget, set = cset } })
    d:Depends()
    local h = math.max(t1:Fit(), t2:Fit())
    t1:Fit(h); t2:Fit(h)
end

local function ListsTab(body)
    local w = Kit.TileW(2)
    local t = Kit.GroupTile(body, { title = "Scrolling content", icon = "Interface\\Icons\\INV_Misc_Note_01", w = w, h = 260 })
    local view, scroll = Kit.Scroll(t, w - 2 * Kit.PAD, 206)
    scroll:SetPoint("TOPLEFT", Kit.PAD, -44)
    local c = Kit.Column(view, 0, 0, w - 2 * Kit.PAD)
    for i = 1, 14 do
        local v = false
        c:Check("Option " .. i, function() return v end, function(x) v = x end)
    end
    scroll:SetContentHeight(-c.y)

    local t2 = Kit.GroupTile(body, { title = "List", icon = "Interface\\Icons\\INV_Misc_Book_09", x = Kit.TileX(2, 2), w = w, h = 260 })
    local list = Kit.List(t2, w - 2 * Kit.PAD, 8, 22, function(parent, i)
        local row = CreateFrame("Frame", nil, parent)
        ns.ConfigHelpers.RowBackground(row, i)
        row.text = UI.Label(row, "")
        row.text:SetPoint("LEFT", 8, 0)
        return row
    end, function(row, entry) row.text:SetText(entry) end)
    list:SetPoint("TOPLEFT", Kit.PAD, -56)
    local entries = {}
    for i = 1, 20 do entries[i] = "Entry " .. i end
    list:Render(entries)
end

Next.AddSection({ key = "kit", title = "Building blocks", hidden = true, tabs = {
    { key = "options", title = "Options", desc = "Everything about one setting is in one row. Values here are examples, nothing is saved.", build = OptionsTab },
    { key = "lists", title = "Lists", desc = "Content that doesn't fit scrolls: an arrow shows where there is more.", build = ListsTab },
} })
