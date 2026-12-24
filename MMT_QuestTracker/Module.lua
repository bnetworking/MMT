-- MMT module: Quest Tracker.
--
-- * Replaces the Blizzard quest tracker with a team tracker:
--     Zone > [Level] Quest > Objective > progress of every team member.
--   Every level can be collapsed. Team progress comes over the core's
--   team communication (Data.lua).
-- * Quest automation (moved here from Core > Automations): accept, turn in,
--   announce "ready for turn-in", share new quests, announce quests that
--   can't be shared, abandon a quest on the whole team (Automation.lua).
-- * Completed quest XP: the XP of the quests ready to turn in (added up by the
--   core, MMT.TurnInXP), shaded on the Info window's bars of every member
--   (QuestXP.lua).

local _, mod = ...
local MMT = MMT

local function Font(size, r, g, b)
    return { font = "Friz Quadrata", size = size, color = { r = r, g = g, b = b } }
end

local M = MMT.NewModule({
    name = "QuestTracker",
    title = "Quest Tracker",
    description = "Team quest tracker (zone, quest, objective, progress per team member) and quest automation.",
    sync = true,   -- /mmt sync <module> and the Sync button share M.db with the team
    syncExclude = { "movedFromCore", "height650" },   -- internal migration flags stay on each client
    positions = { "point", "sharePoint", "warnPoint" },   -- also sent with the core profile sync
    defaults = {
        -- automation (the first five were in Core > Automations > Quests)
        acceptNPC       = true,
        acceptShared    = true,
        turnIn          = true,
        skipTrivial     = true,
        hideGreyMissing = true,    -- mmtnext Dashboard, "Not everyone has": not for members the quest is grey for
        announce        = true,   -- "[Quest] is ready for turn-in." in party chat
        autoShare       = true,   -- share newly accepted quests with the group
        shareOnJoin     = false,  -- share quests when the group forms or changes (the team picks one sharer per quest)
        shareJoinTeamOnly = true,  -- ...but only when the one who joins is on your MMT team (off: strangers too)
        warnUnsynced    = false,  -- banner (on the leader) when team members in the group are missing quests or haven't synced
        syncDelay       = 10,     -- seconds without a quest log change before that check runs
        announceNoShare = true,   -- "[Quest] can't be shared." in party chat
        abortTeam       = true,   -- abandoning asks to abandon on the whole team
        announceStarter = true,   -- "Looted [Item] - it starts a quest!" in party chat
        shareOnlyGaps   = true,   -- sharing window: only quests someone is missing
        shareOnlyMine   = false,  -- sharing window: only quests in your own log
        shareOffline    = false,  -- sharing window: offline members too
        markRewards     = true,   -- coin on the best-selling reward, arrow on upgrades

        -- completed quest XP (QuestXP.lua; shown while its Info window piece is on)
        questXPColour   = { r = 1, g = 0.72, b = 0.15 },
        questXPAlpha    = 0.55,

        -- tracker
        show          = true,
        hideBlizzard  = true,
        hideOthers    = true,     -- Questie's / EllesmereUI's quest tracker (Tracker.lua)
        locked        = false,
        clickThrough  = false,
        questItems    = true,     -- the quest's usable item as a button beside its row (QuestItems.lua)
        showHeader    = true,
        onlyWatched   = false,    -- only quests you track in the quest log
        teamQuests    = true,     -- also quests only teammates have
        showMissing   = true,     -- members who don't have the quest
        objectiveReady = true,    -- an objective done by the whole team: one "(Ready)" line
        showOffline   = false,    -- members who are offline (last known progress)
        classColors   = true,     -- member names in class colour
        levelColors   = true,     -- [level] in quest difficulty colour
        showTimers    = true,     -- the time left of timed quests behind the quest line
        syncView      = true,     -- collapsing / expanding / zone focus go to the team's trackers too (QTV)
        -- order (Arrange.lua)
        currentZoneFirst = false, -- the zone you are in on top
        otherZones    = "show",   -- show | collapse | hide (while the zone you are in has quests)
        zoneOrder     = "log",    -- log | near | name
        questOrder    = "log",    -- log | level | progress | near
        readyQuests   = "keep",   -- keep | top | bottom
        useQuestie    = true,     -- distances from Questie when it is loaded
        hufCategories = true,     -- HUF's own quest categories as sections (when HUF is loaded)
        width         = 260,
        maxHeight     = 650,
        scale         = 1,
        indent        = 10,
        align         = "LEFT",     -- LEFT | RIGHT (the whole tracker mirrored); an old CENTER shows as LEFT
        outline       = "OUTLINE",
        bg            = { r = 0, g = 0, b = 0 },
        bgAlpha       = 0.35,
        point         = { "TOPRIGHT", "TOPRIGHT", -90, -240 },
        fonts = {
            zone      = Font(13, 1, 0.82, 0),
            quest     = Font(12, 1, 1, 1),
            objective = Font(11, 0.85, 0.85, 0.85),
            member    = Font(10, 0.7, 0.7, 0.7),
        },
    },
})
mod.M = M

mod.LEVELS = {
    { key = "zone", title = "Zone" },
    { key = "quest", title = "Quest" },
    { key = "objective", title = "Objective" },
    { key = "member", title = "Team member" },
}

-- The quest settings of older profiles (Core > Automations) are copied once.
local MOVED = { "acceptNPC", "acceptShared", "turnIn", "skipTrivial", "announce" }

local function MigrateCoreSettings()
    local old = MMT.db and MMT.db.quests
    if M.db.movedFromCore then return end
    if type(old) == "table" then
        for _, k in ipairs(MOVED) do
            if type(old[k]) == "boolean" then M.db[k] = old[k] end
        end
        MMT.db.quests = nil
        M:Debug("quest settings copied from Core > Automations")
    end
    M.db.movedFromCore = true
end

-- 1.4.15: the default height went from 450 to 650; a profile still at the old default
-- (never changed) gets the new one, once
local function MigrateHeight()
    if M.db.height650 then return end
    if M.db.maxHeight == 450 then M.db.maxHeight = 650 M:Debug("maximum height: old default 450 -> 650") end
    M.db.height650 = true
end

function M.OnEnable()
    MigrateCoreSettings()
    MigrateHeight()
    if mod.OnEnableData then mod.OnEnableData() end
    if mod.OnEnableTracker then mod.OnEnableTracker() end
    if mod.OnEnableQuestXP then mod.OnEnableQuestXP() end
end

function M.OnDisable()
    if mod.OnDisableTracker then mod.OnDisableTracker() end
    if mod.OnDisableQuestXP then mod.OnDisableQuestXP() end
    if mod.OnDisableShare then mod.OnDisableShare() end
    if mod.OnDisableAutomation then mod.OnDisableAutomation() end
end

function M.OnProfileChanged()
    MigrateCoreSettings()
    MigrateHeight()
    if mod.Layout then mod.Layout() end
    if mod.UpdateBlizzardTracker then mod.UpdateBlizzardTracker() end
end

---------------------------------------------------------------------------
-- Shared helpers
---------------------------------------------------------------------------
function mod.GroupChannel()
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then return "INSTANCE_CHAT" end
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
    return nil
end

function mod.SayGroup(msg)
    local channel = mod.GroupChannel()
    if not channel then return false end
    local ok, err = pcall(SendChatMessage, msg, channel)
    if not ok then M:Debug("SendChatMessage failed: %s", tostring(err)) end
    return ok
end

function mod.QuestLink(questID, title)
    if type(questID) == "number" and GetQuestLink then
        local ok, link = pcall(GetQuestLink, questID)
        if ok and type(link) == "string" and not MMT.IsSecret(link) and link:find("|Hquest:", 1, true) then return link end
    end
    return "[" .. tostring(title or questID) .. "]"
end
