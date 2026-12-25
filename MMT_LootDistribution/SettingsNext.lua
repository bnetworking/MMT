-- MMT Loot Distribution: its section in the new settings window (/mmtnext), built by
-- DesignGuide.md. The same settings as Settings.lua (the page in /mmt), which stays until
-- the new window replaces the old one.

local _, mod = ...
local MMT = MMT
local M = mod.M
local UI = MMT.UI
local Next = MMT.Next
local Kit = Next and Next.Kit
if not (Kit and Kit.Stack) then return end   -- an older core

local W, X2 = Kit.TileW(2), Kit.TileX(2, 2)
local WIDE = 190   -- drop-downs with longer texts
local ICON = "Interface\\Icons\\"

local function DB() return M.db end
-- a checkbox option of one setting; more = its value and the like
local function Opt(label, key, tip, more, after)
    local o = more or {}
    o.label, o.tip = label, tip
    o.get, o.set = Kit.Bind(DB, key, after)
    return o
end
local function Choice(key, list, width, after)
    local get, set = Kit.Bind(DB, key, after)
    return { get = get, set = set, list = list, width = width }
end
local function Num(key, min, max, step, after)
    local get, set = Kit.Bind(DB, key, after)
    return { get = get, set = set, min = min, max = max, step = step }
end
local function Qualities(max)
    local list = {}
    for q = 0, max do list[#list + 1] = { value = q, text = MMT.QualityName(q) } end
    return list
end

---------------------------------------------------------------------------
-- Loot
---------------------------------------------------------------------------
local function CurrentLoot()
    if not IsInGroup() then return "Not in a group." end
    local method = mod.GetMethod()
    local text = "Now: " .. (mod.METHOD_TEXT[method] or tostring(method))
    local t = method and method ~= "freeforall" and mod.GetThreshold()
    if t then text = text .. ", from " .. MMT.QualityName(t) end
    if method == "master" and mod.IsMasterLooter() then text = text .. " (you are master looter)" end
    return text
end

local function LootTab(body)
    local auto = Kit.Bind(DB, "autoMethod")
    local function IsMaster() return M.db.method == "master", "Only with the method Master Looter." end

    local t1, c = Kit.GroupTile(body, { title = "Loot Method", icon = ICON .. "INV_Misc_Bag_10", w = W })
    c:Option(Opt("Set loot method automatically", "autoMethod", "When a group forms or one of your team characters becomes leader, that character sets the method and threshold set here. Only the group leader can change loot settings.", { choice = Choice("method", {
        { value = "freeforall", text = "Free for All" }, { value = "roundrobin", text = "Round Robin" }, { value = "master", text = "Master Looter" } }) }))
    c:Depends(auto)
    c:Option({ label = "Threshold", choice = Choice("threshold", Qualities(5)) })
    local looter = c:Option({ label = "Master looter", when = IsMaster, choice = Choice("looter", function()
        local l = { { value = "LEADER", text = "Group leader" } }
        for _, key in ipairs(MMT.SortedMembers()) do l[#l + 1] = { value = key, text = MMT.ShownName(key) } end
        return l
    end) })
    MMT.HoverMember(looter.value, function() return M.db.looter ~= "LEADER" and M.db.looter or nil end)
    c:Option(Opt("Return to Group Loot with outsiders", "outsiderGroup", "While a player who isn't in your team list is in the group, the loot method is Group Loot with the threshold Uncommon. When they leave, the method and threshold above are set again."))
    c:Depends(function() return M.db.outsiderGroup end, true)
    c:Option(Opt("Not in a raid", "keepRaid", "In a raid group the method and threshold above stay, also while players outside the team are in it."))
    c:Depends()
    local said
    c:Option({ label = "Apply these settings now", button = { text = "Apply now", onClick = function()
        local ok, err = mod.ApplyLootSettings(true)
        said = ok and "Loot settings applied." or ("|cffff6666" .. tostring(err) .. "|r")
        C_Timer.After(5, function() said = nil body.Redraw() end)
    end } })
    c:Depends()
    c:Status(function() return said or CurrentLoot() end)

    local t2, p = Kit.GroupTile(body, { title = "Passing on Loot", icon = ICON .. "Ability_Rogue_Sprint", w = W })
    p:Option(Opt("Pass on loot rolls", "autoPass", "With Group Loot or Need before Greed, every character passes on its rolls by itself, except the leader chosen below, who rolls as usual. Set it on every client."))
    p:Option(Opt("\"Pass on Loot\" while in a group", "optOut", "Switches on the game's \"Pass on Loot\" for every character in a group except the leader chosen below, so they don't get loot (rolls and Round Robin). Switched off again when the character leaves the group or becomes the leader. Set it on every client."))
    p:Depends(function() return M.db.optOut end, true)
    p:Option(Opt("Not with an outsider in the group", "optOutOutsider", "While a player outside the team is in the group, \"Pass on Loot\" stays off on every character, so each one gets its own share of the loot. It comes back on when the outsider leaves. Set it on every client."))
    p:Depends()
    p:Option({ label = "Unless I'm the", when = function() return M.db.autoPass or M.db.optOut end, choice = Choice("passExcept", {
        { value = "GROUP", text = "Group leader" }, { value = "FTL", text = "FTL leader (you play)" } }) })

    local t3, b = Kit.GroupTile(body, { title = "Bag Space", icon = ICON .. "INV_Misc_Bag_08", w = W })
    b:Option({ label = "Keep free bag slots", tip = "A team member with this many free slots or fewer gets no more loot by the rules of this page. Quest items are given even into the last slot.", number = Num("reserve", 0, 20) })
    b:Option(Opt("Destroy the cheapest item at this limit", "dejunkFull", "When a character is down to the free bag slots above, its least valuable item is destroyed during its next key press or click (the game only allows destroying on a key press or click), one per press, until it is above the limit again. Works for every character, not only as master looter.\nWhat may go is set in the Dejunk tab (quality limit, Never / Always destroy roles)."))

    local t4, r = Kit.GroupTile(body, { title = "Master Loot by Roles", icon = ICON .. "INV_Misc_Coin_02", x = X2, w = W })
    r:Depends(IsMaster)
    r:Option(Opt("Give items by roles", "byRoles", "As master looter, items at or above the threshold go to the team member whose roles want them (see Roles). Several members with that role: the first one in team order who has room."))
    r:Option({ label = "Several have the role", tip = "Fill up by team order: the first of them in team order gets everything until their bags are full (keeping the free bag slots), then the next. Round robin: they get the items in turns. Master looter first: when the master looter has the role too, it gets the item regardless of team order; the others (in team order) only when its bags are full.", choice = Choice("multiRole", {
        { value = "FILL", text = "Fill up by team order" }, { value = "RR", text = "Round robin" }, { value = "ML", text = "Master looter first" } }, WIDE) })
    r:Option({ label = "They have no room", tip = "When a role wants the item but none of its members has room: leave it in the loot window, give it to the next team member with room (round robin, keeping the free slots), or to the master looter. Quest items are handled by their own round robin.", choice = Choice("noRoom", {
        { value = "LEAVE", text = "Leave for manual" }, { value = "RR", text = "Next member with room" }, { value = "SELF", text = "Give to master looter" } }, WIDE) })
    r:Option({ label = "No role wants it", choice = Choice("unassigned", {
        { value = "LEAVE", text = "Leave for manual" }, { value = "SELF", text = "Give to master looter" }, { value = "RR", text = "Round robin to the team" } }, WIDE) })
    r:Option(Opt("Say so in chat (round robin)", "rrNotice", "Prints the items no role wants and where they went (only for you), e.g. \"Given [Item1], [Item2] to <Name1> and [Item3] to <Name2> (no Role; Rule: RR)\". Round robin keeps the free bag slots; quest items are never part of it."))
    r:Option(Opt("Report in chat", "report", "Prints the items given and the loot settings that were applied (only for you). Items are collected for 5 seconds and printed together, one line per role (\"Given [Item1], [Item2] to <Name> (Role)\"), per quest item (\"Quest Item: [Item] to <Name1>x2 and <Name2>x1\") and for items without a role. RR = round robin, Fill Up = by team order, ML prio = master looter first."))
    r:Option(Opt("Bind on Pickup on a role's item list", "bopRoles", "A Bind on Pickup item that a role lists by name (Roles > Items, e.g. Corrupted Soul Shard) goes to that role's members like other loot. Only exact items count: a quality, item group or class rule never takes a Bind on Pickup item. Bind on Pickup recipes (patterns, plans, formulas, ...) are never given out this way: the master looter assigns them. With no member of the role here with room, it is posted in group chat as usual.\n\nOther Bind on Pickup items are never given out or looted: they are posted in group chat, and the master looter assigns them by hand. Items without loaded item data are left alone, too."))
    r:Header("Quest items")
    r:Option(Opt("Round robin for quest items", "questRR", "As master looter, quest items go to the team members in turns, in team order. Only characters the game offers for the item (on the quest and able to receive it) get a turn. Turns are kept per item, so drops spread evenly. The free bag slots setting doesn't apply: quest items are given even into the last slot."))
    r:Depends(function() return M.db.questRR end, true)
    r:Option(Opt("Master looter's turn last", "questMLLast", "In the quest item turns the master looter comes after everyone else, so the first drop of an item goes to the next team member instead of into the master looter's bags. Off: team order, the master looter first when it leads the team list."))
    r:Depends()
    r:Option({ label = "Nobody needs it", tip = "A quest item whose objective is already done for every team member (e.g. Un'Goro Soil once everyone has enough): hand it out like any other item - its role, else \"No role wants it\" - or leave it in the loot window.", choice = Choice("questNobody", {
        { value = "LOOT", text = "Hand out like other loot" }, { value = "LEAVE", text = "Leave for manual" } }, WIDE) })
    r:Option(Opt("Speed up assignment by caching", "questCache", "Enabling this option should speed up automatic loot distribution for quest items and for members with full bags.\nMMT will snapshot the status of quest items per member regularly outside of looting, instead of asking the team on every looting about the quest status.\nMembers with full bags also report which of their stacks can still take items whenever their bags change, so MMT doesn't have to ask them while looting.\nDisable it if you experience issues looting quest items or with full bags."))
    r:Depends()
    r:Status(function()
        if M.db.method ~= "master" then return "These options only apply with Master Looter." end
        local first = {}
        for _, ch in ipairs(mod.ActiveChoosers()) do first[#first + 1] = ch.title or ch.name end
        return #first > 0 and ("Picked first by " .. table.concat(first, ", ") .. "; the rest goes by the rules above.") or ""
    end, 2)

    Kit.Stack({ { t1, t2, t3 }, { t4 } })
    M:On("PARTY_LOOT_METHOD_CHANGED", body.Redraw)
end

---------------------------------------------------------------------------
-- Sparkles
---------------------------------------------------------------------------
local TIPS = {
    quest = "Objects a quest in your log still wants (the game says so, or the tooltip shows progress like 3/8), and corpses with loot a quest still wants: yours or a group member's, until everyone has enough. Kill objectives don't count. Corpses only show with \"Corpses with loot\" or \"Corpses you can skin\" on (they switch on the game's enemy nameplates, which corpses need).",
    mailbox = "Mailboxes.",
    chest = "Chests, footlockers, strongboxes, lockboxes, coffers, trunks, caches, crates, barrels.",
    fishing = "Fishing schools and pools, floating wreckage and debris.",
    loot = "Dead creatures with loot left on them (corpses to skin are above).\n|cffffd100Switches on the game's \"Enemy Unit Nameplates\"|r (Options > Nameplates) and, like all sparkles, \"Enable Interact Key\" (Options > Controls): only with both does the game give a corpse near you a nameplate the highlight can sit on. So every enemy shows a nameplate while this is on; put back as it was when it is off.",
    other = "Everything else the interact key picks: doors, levers, chairs, books, ...",
}

local function SparklesTab(body)
    local S = mod.Sparkles
    local function On() return M.db.sparkles end
    local function Update() S.Update() end

    local t1, c = Kit.GroupTile(body, { title = "Highlight in the World", icon = ICON .. "INV_Misc_Herb_10", w = W })
    c:Option({ label = "Sparkles", tip = "Highlights the herb, ore vein, corpse or object right in front of you, as long as you have the skill to gather it.\nThe game only tells addons about the one thing the interact key would pick (close by, in front of you), so only that one is highlighted, not everything around you.\n|cffffd100Switches on (out of combat) the game's \"Enable Interact Key\"|r (Options > Controls; switching Sparkles off asks whether it goes off too), the interact target's nameplate and icon, and a reach of 15 yards all around you; those are put back as they were when this is off.", get = On, set = function(v)
        local function done() MMT.Refresh() end
        if v then S.SwitchOn(done) else S.SwitchOff(done) end
    end })
    c:Depends(On)
    c:Option({ label = "Shown on", tip = "It is recommended to only enable Sparkles on the main character, to reduce unintended behavior of the background windows.\n\n"
        .. "Select \"Only the leader\" to keep it only on the leader (FTL leader > Group leader)\n"
        .. "Select \"The whole team\" to see Sparkles for the rest of the team.\n"
        .. "Select \"Manage myself\" to see Sparkles on the entire team, while MMT leaves the game's \"Enable Interact Key\" alone: it is only switched on when you switch Sparkles on here, and switching Sparkles off asks. Set it on each character yourself (Options > Controls).", choice = Choice("sparkleSync", {
        { value = "LEADER", text = "Only the leader" }, { value = "TEAM", text = "The whole team" }, { value = "MANUAL", text = "Manage myself" } }, nil, Update) })
    c:Status(function()
        if M.db.sparkleSync == "MANUAL" then return "|cffffd100MMT leaves WoW's \"Enable Interact Key\" alone: change it yourself in Options > Controls.|r" end
        return M.db.sparkles and not S.Allowed() and "|cffff8040Not active on this character: only the team's leader shows Sparkles.|r" or ""
    end, 2)
    c:Option(Opt("Herbs (Herbalism)", "sparkleHerbs", nil, nil, Update))
    c:Option(Opt("Ore veins (Mining)", "sparkleOre", nil, nil, Update))
    c:Option(Opt("Corpses you can skin", "sparkleCorpses", "A dead creature you can skin (or gather with Herbalism or Mining) is highlighted until you did it.\n|cffffd100Switches on the game's \"Enemy Unit Nameplates\"|r (Options > Nameplates) and, like all sparkles, \"Enable Interact Key\" (Options > Controls): only with both does the game give a corpse near you a nameplate the highlight can sit on. So every enemy shows a nameplate while this is on; put back as it was when it is off.", nil, Update))
    c:Option(Opt("Other world objects", "sparkleObjects", "Also other things in the world you can interact with, each kind on or off below. With \"Color by skill\": quest objects purple, the rest white.", nil, Update))
    c:Depends(function() return M.db.sparkleObjects end, true)
    for _, k in ipairs(S.KINDS) do
        local get, set = Kit.Bind(function() return M.db.sparkleKinds end, k[1], Update)
        c:Option({ label = k[2], tip = TIPS[k[1]], get = get, set = set })
    end
    c:Depends()
    c:Note("Only one thing at a time: what the interact key would pick, within 15 yards. Gathered nodes are learned, so new names sparkle from then on.")

    local t2, l = Kit.GroupTile(body, { title = "Look", icon = ICON .. "Spell_Holy_Aura", x = X2, w = W })
    l:Depends(On)
    l:Option({ label = "Style", choice = Choice("sparkleStyle", { { value = "SPARKLES", text = "Sparkles" }, { value = "BEAM", text = "Beam of light" } }, nil, Update) })
    l:Option(Opt("Color by skill", "sparkleColors", "Like recipes: orange, yellow, green (skill-ups likely to rare), grey (no skill-ups any more), red (skill too low). Quest objects are purple, other objects white. Off: the colour below.", nil, Update))
    local get, set = Kit.Bind(DB, "sparkleColor", Update)
    l:Option({ label = "Color", when = function() return not M.db.sparkleColors, "Only with \"Color by skill\" off." end, color = { get = get, set = set } })
    l:Option({ label = "Size (%)", number = Num("sparkleSize", 50, 200, 10, Update) })
    l:Option({ label = "Height", number = Num("sparkleHeight", -60, 60, 5, Update) })
    l:Option(Opt("Hide the game's interact icon", "sparkleHideIcon", "The game's own icon over the object (switched on for the sparkles) is made see-through. Not with a game controller, which needs it.", nil, Update))
    Kit.Stack({ { t1 }, { t2 } })
end

---------------------------------------------------------------------------
-- Never Loot
---------------------------------------------------------------------------
local function NeverTab(body)
    local t1, c = Kit.GroupTile(body, { title = "Never Loot", icon = ICON .. "INV_Misc_Bone_HumanSkull_01", w = W })
    c:Note("As master looter, these items stay on the corpse: not handed out and not looted.")
    c:Option({ label = "Never Loot List", tip = "Drop items on the list (or shift-click them in). It is part of MMT's Exclusion List: \"Show Trade / Mail too\" in the window shows its trade and mail ticks as well.",
        button = { text = "Edit", onClick = function() MMT.OpenExclusionList(Next.Window(), "loot") end } })
    c:Status(function()
        local n = 0
        for _, e in ipairs(MMT.db.exclusions or {}) do if e.loot then n = n + 1 end end
        return n == 0 and "No items on the list yet." or ("%d item%s on the list."):format(n, n == 1 and "" or "s")
    end)
    c:Option(Opt("Show it on item tooltips", "skipTip", "Item tooltips say when the team never loots the item, and why (the list or an option below). With \"Loot anyway when worth at least\" they show its worth too, or \"looted anyway\" when it is worth enough (the stack in the bag or loot slot counts, or a full stack with \"Count a full stack\")."))
    -- options of the loot skips other addons registered (MMT.RegisterLootSkip)
    for _, s in ipairs(mod.skips) do
        local headed
        for _, o in ipairs(type(s.options) == "table" and s.options or {}) do
            local ok, show = true, true
            if o.shown then ok, show = pcall(o.shown) end
            if ok and show then
                if not headed then headed = true c:Header(s.title or s.name) end
                c:Option({ label = o.text or "?", tip = o.tip, get = function() return o.get and o.get() end,
                    set = function(v) if o.set then o.set(v) end end,
                    when = o.usable and function()
                        local called, can, why = pcall(o.usable)
                        return called and can, called and why or "Not available."
                    end })
            end
        end
    end
    c:Note("Only items Loot Distribution hands out are covered: with the threshold Poor that is every item. Items below the threshold are picked up by the game's auto loot before any addon sees them, and gathering is never master loot.")

    local t2, v = Kit.GroupTile(body, { title = "Valuable Items", icon = ICON .. "INV_Misc_Coin_01", x = X2, w = W })
    local get, set = Kit.Bind(DB, "worthMin")
    v:Option(Opt("Loot anyway if worth", "worthOn", "An item that the rules above would leave on the corpse (the Never Loot List and every option above) is handed out as usual when its vendor sell price, times how many are in the loot slot, reaches this amount.\nItems whose data the game hasn't loaded yet have no price: they stay on the corpse.", { money = { get = get, set = set } }))
    v:Depends(function() return M.db.worthOn end)
    v:Option(Opt("Count a full stack", "worthStack", "For items that stack (cloth, herbs, potions, ...), the price of a full stack counts instead of how many dropped: 1 Linen Cloth that sells for 10 copper counts as a stack of 20, 2 silver."))
    Kit.Stack({ { t1 }, { t2 } })
end

---------------------------------------------------------------------------
-- Dejunk
---------------------------------------------------------------------------
local function DejunkTab(body)
    local t1, c = Kit.GroupTile(body, { title = "Destroying Items", icon = ICON .. "INV_Misc_Gear_01", w = W })
    c:Note("The game only lets addons destroy an item during a real key press or click, one item per press. MMT destroys without the game's confirmation popup, during your next key presses or clicks (moving, clicking in the world, ...).")
    c:Status(function()
        return M.db.dejunkFull and ("At %d free bag slots the cheapest item is destroyed (Loot tab)."):format(M.db.reserve or 0)
            or "Full bags: nothing is destroyed (Loot tab, Bag Space)."
    end)
    c:Option({ label = "Never destroy above", tip = "Items of a better quality are never destroyed, unless an \"Always destroy\" role lists them. Quest items, items without a sell price and items on the Never Sell List (Trade / Mail / Vendor) are never destroyed either.", choice = Choice("dejunkMaxQuality", Qualities(4)) })
    c:Option(Opt("Destroy the same item on the team", "dejunkTeam", "When you destroy an item yourself (drag it out of the bags), MMT asks whether the team should destroy it too. If yes, every team member destroys all its stacks of it during its next key presses or clicks (broadcast your keys with ISBoxer and they go as you move). A member only does so with this option on. \"Never destroy\" roles and the Never Sell List still protect an item."))
    c:Option(Opt("Say so in chat", "dejunkChat", "Prints what was destroyed and why (only for you)."))
    c:Header("Destroy now")
    c:Option({ label = "The cheapest item", tip = "An item of an \"Always destroy\" role goes first.", button = { text = "Destroy", onClick = function() mod.DejunkNow() end } })
    c:Option({ label = "Key binding", tip = "Key binding (also in the game's Key Bindings > MMT). Click, then press a key; right-click clears it. An item of an \"Always destroy\" role goes first.", key = "MMT_DEJUNK" })
    c:Status(function()
        local item, value = mod.DejunkCandidate()
        if not item then return "Nothing to destroy right now." end
        local worth = mod.MoneyText and mod.MoneyText(value) or (GetCoinTextureString and GetCoinTextureString(value or 0)) or tostring(value)
        return ("Next: %s  |cff999999(%s)|r"):format(tostring(item.link), worth)
    end)

    local t2, r = Kit.GroupTile(body, { title = "Never / Always Destroy", icon = ICON .. "INV_Misc_Bone_HumanSkull_01", x = X2, w = W })
    r:Note("Pick roles: their item rules (Roles > Items) say which items count.")
    local function Roles(field)
        return { width = WIDE, list = function()
            local list = {}
            for _, name in ipairs(MMT.SortedRoleNames()) do list[#list + 1] = { value = name, text = name } end
            return list
        end, isOn = function(role) return M.db[field][role] end,
        toggle = function(role) M.db[field][role] = not M.db[field][role] or nil end }
    end
    local function Any() return #MMT.SortedRoleNames() > 0, "No roles yet: make them in Roles." end
    r:Option({ label = "Never destroy", when = Any, multi = Roles("dejunkNever") })
    r:Option({ label = "Always destroy", when = Any, multi = Roles("dejunkAlways") })
    r:Depends(function() return next(M.db.dejunkAlways) ~= nil, "Only with a role in \"Always destroy\"." end, true)
    r:Option(Opt("Right after looting", "dejunkAlwaysLooted", "Items of these roles are destroyed during the next key presses or clicks after they land in the bags. Off: only with the button / key or at the free bag slot limit, where they always go first."))
    r:Depends()
    r:Status(function() return Any() and "" or "No roles yet: make them in Roles." end)
    Kit.Stack({ { t1 }, { t2 } })
    body.OnRefresh = function()   -- roles deleted since
        for _, field in ipairs({ "dejunkNever", "dejunkAlways" }) do
            for role in pairs(M.db[field]) do if not MMT.db.roles[role] then M.db[field][role] = nil end end
        end
    end
end

---------------------------------------------------------------------------
-- Boss Loot
---------------------------------------------------------------------------
local function BossTab(body)
    local t1, c = Kit.GroupTile(body, { title = "Boss Loot Reminder", icon = ICON .. "INV_Misc_Bag_10_Black", w = W })
    c:Option(Opt("Remind until the team has looted a boss", "bossLoot", "After a dungeon or raid boss dies, the FTL leader (or everyone, see below) is told who of the team still has loot on its corpse - again every so often until all of them have looted it."))
    c:Depends(function() return M.db.bossLoot end)
    c:Option({ label = "First reminder after (seconds)", number = Num("blFirst", 5, 60, 5) })
    -- saved as one number, 0 = only once
    local last = 30
    c:Option({ label = "Repeat every (seconds)", tip = "Off: only one reminder.",
        get = function() return (M.db.blRepeat or 0) > 0 end,
        set = function(v)
            if not v and M.db.blRepeat > 0 then last = M.db.blRepeat end
            M.db.blRepeat = v and last or 0
        end,
        number = { get = function() return (M.db.blRepeat or 0) > 0 and M.db.blRepeat or last end,
            set = function(v) M.db.blRepeat = v end, min = 10, max = 60, step = 5 } })
    c:Option({ label = "Show the reminder", choice = Choice("blShow", { { value = "LEADER", text = "Only on the FTL leader" },
        { value = "ALL", text = "On every character" }, { value = "OFF", text = "Not on this character" } }, WIDE) })
    c:Option(Opt("Loot window", "blWindow", "A small window with the team after a kill: a green tick for each one who has looted the boss, a red cross (with the Real or quest item) for each one with loot left. It follows the team live, flashes with each reminder and closes itself once everyone has looted. Drag it to move it.", { button = { text = "Show a sample", onClick = function()
        if mod.BossLootWindow then mod.BossLootWindow.Sample() end
    end } }))
    c:Option(Opt("Raid warning text", "blRaid", "The reminder in the middle of the screen, like a raid warning."))
    c:Option(Opt("Sound", "blSound", "The raid warning sound with each reminder."))
    c:Option(Opt("Quest items on other mobs too", "blMobs", "After someone loots a mob, everyone who needs a quest item it drops checks whether the corpse still has loot for them - the reminder names them with the item. Which mob drops what: the looter's own loot window, a list learned from the team's loot windows, and Questie when it is loaded."))

    local t2, r = Kit.GroupTile(body, { title = "Loot Retry", icon = ICON .. "INV_Misc_Bag_08", x = X2, w = W })
    r:Option(Opt("Retry a busy corpse", "lrOn", "Several team members opening the same corpse at once (a quest item each of them can loot): the game lets only one of them loot it. The others' empty loot window closes at once, so pressing your loot key again works right away, and the team is told who still has to loot. (Addons can't open a loot window themselves: each try needs your key press.)"))
    r:Depends(function() return M.db.lrOn end)
    r:Option(Opt("Free the corpse for the others", "lrYield", "When a team member waits for the corpse in this character's loot window, it takes its own quest items and closes the window (after the master loot is handed out). Never on the character you play (the FTL leader)."))
    r:Option(Opt("\"Loot again\" reminder", "lrCue", "\"Loot again: ...\" with the names, as raid warning text with a sound, once the corpse is free (or 3 seconds after the failed try), on the character set in \"Show the reminder\"."))
    r:Depends(function() return M.db.lrCue end, true)
    r:Option(Opt("Only for bosses", "lrCueBoss", "The \"Loot again\" reminder only when the failed try was on a boss's corpse - not on trash (e.g. every character looting its own Scourgestone). The empty window is still closed and the corpse freed on trash too."))
    r:Depends()
    r:Note("Press your loot key again until everyone has looted.")

    local t3, h = Kit.GroupTile(body, { title = "How it works", icon = ICON .. "INV_Misc_Note_01", x = X2, w = W })
    h:Note("Each character watches the boss it fought and, after the kill, asks the game whether its corpse still has loot for it (after each loot window and every few seconds) and tells the team. When the game hides the boss, the first loot window after the kill tells which corpse it is.")
    h:Note("The reminder names everyone with loot left: chat line, raid warning text and sound, a little after the kill and again, for up to 5 minutes, until \"Everyone has looted ...\".")
    h:Note("A Tarnished Undermine Real or a quest item left on the boss is named with it; who already had today's Real (also as Nova Instance Tracker recorded it) counts as done. Only team members with this module count.")
    Kit.Stack({ { t1 }, { t2, t3 } })
end

Next.AddSection({ key = "loot", title = "Loot Distribution", module = M, tabs = {
    { key = "loot", title = "Loot", desc = "Sets the loot method when one of your characters leads the group, and hands out loot by your roles.", build = LootTab },
    { key = "sparkles", title = "Sparkles", desc = "Highlights what you can gather right in front of you.", build = SparklesTab },
    { key = "never", title = "Never Loot", desc = "Items the team leaves on the corpse.", build = NeverTab },
    { key = "dejunk", title = "Dejunk", desc = "Destroys worthless items to keep bags free.", build = DejunkTab },
    { key = "boss", title = "Boss Loot", desc = "Makes sure nobody forgets the loot of a boss.", build = BossTab },
} })
