-- MMT: "New mail" in the Info window. Every client sends with the heartbeat
-- whether its character has unread mail waiting ("ml=1"; nothing without), and
-- right away when that changes (at most every 10 seconds). The piece "New mail"
-- (off by default) shows a letter for those characters.

local _, ns = ...

local LETTER = "|TInterface\\Minimap\\Tracking\\Mailbox:0|t"

local function OwnMail()
    if not HasNewMail then return false end
    local ok, v = pcall(HasNewMail)
    return ok and not ns.IsSecret(v) and v and true or false
end

local lastSent
ns.CoreHeartbeat("ml", function()
    local v = OwnMail() and "1" or nil
    lastSent = v or "0"
    return v
end)

function ns.HasMail(key)
    if ns.IsSelf(key) then return OwnMail() end
    local s = ns.status[key]
    return s and s.ext and s.ext.ml == "1" or false
end

ns.RegisterXPPiece{ id = "mail", title = "New mail", side = "RIGHT", on = false, before = "layer",
    icon = "START", sample = LETTER,
    tip = "A letter for characters with unread mail waiting at a mailbox.",
    text = function(key)
        if ns.HasMail(key) then return LETTER end
        return ""
    end }

-- mail arrived / read: tell the team (only a change, at most every 10 seconds)
local lastAt, pending = 0, false
local function SendIfChanged()
    pending = false
    if not ns.ready then return end
    local v = OwnMail() and "1" or "0"
    if v == lastSent then return end
    local wait = 10 - (GetTime() - lastAt)
    if wait > 0 then pending = true C_Timer.After(wait, SendIfChanged) return end
    lastAt = GetTime()
    ns.BroadcastXP(true)
end
ns.On("UPDATE_PENDING_MAIL", function()
    if pending then return end
    pending = true
    C_Timer.After(1, SendIfChanged)
end)

---------------------------------------------------------------------------
-- Mails in the inbox, per character of this account (MMTDB.mailCount). The game
-- only tells the count while a mailbox is open: it is noted then (and again when
-- mails are taken or deleted). Between visits only "new mail waiting" is known.
-- Statistics shares the counts with the other accounts of the team.
---------------------------------------------------------------------------
local function NoteInbox()
    if not (ns.ready and GetInboxNumItems) then return end
    local ok, shown, total = pcall(GetInboxNumItems)
    if not ok or ns.IsSecret(shown) or type(shown) ~= "number" then return end
    local key = ns.PlayerFull()
    if not key then return end
    MMTDB.mailCount = MMTDB.mailCount or {}
    MMTDB.mailCount[key] = { n = math.max(shown, tonumber(total) or 0), at = time() }
end
ns.On("MAIL_INBOX_UPDATE", NoteInbox)
ns.On("MAIL_CLOSED", NoteInbox)

-- { [key] = { n = mails, at = when counted } } of this account's characters
function ns.MailCounts()
    return MMTDB.mailCount or {}
end
