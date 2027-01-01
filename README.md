<p align="center">
  <img src="media/mmt-banner.png" alt="MMT - Manage My Team: multiboxing assistant for World of Warcraft: Forever" width="760">
</p>

# MMT - Manage My Team

A lean multiboxing assistant for World of Warcraft: Forever (interface 16001).
Version 1.4.144: core addon (MMT) plus optional modules (MMT_*).
To install, download the repository (Code > Download ZIP) and copy the four `MMT*` folders.

## Install
Copy the `MMT` folder and the module folders you want (e.g. `MMT_ItemCompare`) into
`World of Warcraft/_classic_beta_/Interface/AddOns/`.
Install them on **every** account/client you multibox with.
If you used OMT: keep it enabled for the first login with MMT (its settings are
copied into the "Default" profile), then disable or delete OMT.
Saved data from MMT 0.1.x is converted automatically.

## Quick Setup
At the first login with an empty team, MMT opens a small Quick Setup window: invite your
characters into a group (ISBoxer: Shift + Alt + I), click "Add Group" and check the
team list. Closing it marks it as seen; `/mmt setup` opens it again.

## Core and modules
- **Core** (`MMT`, always on): Team, Roles, Info Window, Alerts, FTL, Automations, Trade / Mail / Vendor, Profiles, plus team
  communication, profile sync and debug tools.
- **Modules** (`MMT_<Name>`, optional): separate addons that build on the core. Loot
  Distribution, Quest Tracker and Statistics are on by default, the others off (`## DefaultState:
  disabled` and `## X-MMT-DefaultState: disabled` in their TOC) until switched on in /mmt > Modules or the AddOns list. They
  appear in the game's AddOns list and under MODULES in /mmt (header "MODULES (4 of 11)":
  switched on of installed), switched-on modules first, switched-off ones greyed out below. With
  modules from both, MODULES splits into "Official" (MMT's own repository) and "Community"
  (everyone else's), each with its own count and collapsible on its own. Switching one off in /mmt stops it right away and disables
  it for the next login; switching one on starts it right away, or after a reload if
  it wasn't loaded. "Manage modules" lists all installed modules with version, author and
  repository link (TOC fields `## Version`, `## Author`, `## X-Repository`; click the link
  to copy it). When a switch needs a UI reload, a "Reload UI" bar appears at the bottom.
- Modules so far: **Item Bar** (`MMT_ItemBar`), **Item Compare** (`MMT_ItemCompare`), **Loot
  Distribution** (`MMT_LootDistribution`), **Quest Tracker** (`MMT_QuestTracker`), **Statistics**
  (`MMT_Statistics`).
- Lists that scroll (the page list, module and team lists) show a small arrow at the top or
  bottom edge while there is more above or below; clicking it scrolls.
- Every core settings page (Team, Roles, Info Window, Alerts, FTL, Automations, Trade / Mail /
  Vendor) has its own "Sync to team" button in the bottom right: it sends only the settings
  of that page (`ns.PAGE_SYNC` in Profiles.lua lists them); Profiles > Sync to team sends all.
- Settings sync for modules: add `sync = true` to `MMT.NewModule{...}` and the module gets
  a "Sync to team" button in the bottom right of its settings page and `/mmt sync <name>`.
  Only `M.db` is sent (never `M.store`). Optional: `syncExclude = { "key", ... }` for
  settings that stay on each client, `positions = { "point", ... }` for the keys holding
  window positions (they also travel with the core profile sync `/mmt sync`; the module's
  `OnProfileChanged` places the windows again), `M.OnSyncReceived(m, from)` after settings arrived,
  `M:SyncToTeam()` and `M:SyncButton(frame)` for windows of your own. Example on /mmt > Help.
- A new module folder needs a full game restart (not just /reload) before the game lists it.
- Key bindings: Esc > Options > Keybindings > "MMT (Manage My Team)" holds every MMT key,
  one header per addon: Core (open the settings, show / hide the Info window, make this
  character the FTL leader), Item Compare, Item Bar (one key per slot), Statistics (open
  it). Modules add theirs with `category="BINDING_CATEGORY_MMT"` (CreateModules.md).
- Writing your own module: see [CreateModules.md](CreateModules.md) (team management
  API, team communication, two complete examples).

## Settings (/mmt)
- **Team** (tiles: Team Members, Communication, Team Invite, Privacy): Add group / Add me / Add target, or type "First Last". Drag a row by its dots to
  change the order.
  **Team Invite** (idea by Phobix): "Auto-Invite team after 8 seconds" (off by default)
  invites the team into one group after login. When the time is up, the online members
  check on each other again (INVQ / INVA, over the guild channel or by whisper like all
  team messages), and one of them invites the rest in team order: the FTL leader, or
  without one the first online member in team order who can lead (not in a group, or its
  leader / an assistant). A member who comes online later is invited the same way.
  "Invite-Retry count" (1): members who haven't joined are invited again, every 10 seconds
  each time. "Allow creation of raid" (on): with more than 5 team members a full party
  becomes a raid; with 5 or fewer never. Invite right away from the client you're on:
  key binding "Invite the team" (Key Bindings > MMT, also on this tile), `/mmt invite`
  or middle-click on the Info window - all three do the same, without the delay.
  Only members MMT knows to be online are invited, and never into a full party unless MMT
  made it a raid.
  The others accept through "Accept from team members" (Automations > Socializing).
  Keep the setting the same on every client (Profiles > Sync to team).
  **Privacy**: "Show characters by" first name (default), last name, full name, class
  ("Druid 1", "Druid 2" in team order) or slot ("Slot 1", "Slot 2"). This applies to
  everything MMT shows: windows, settings, tooltips, its chat lines and raid warnings.
  Real names are only used where the game needs them (macros, invites, whispers, team
  communication). `/mmt leader` also understands the shown name (`/mmt leader Druid 2`).
  **Own names per character...** sets a name of your own for any character ("Warrior 1" ->
  "Warr1", up to 24 letters), shown instead everywhere MMT shows names (not with "Full
  name"); empty keeps the setting's name. The names go to the team with the Team settings.
  "Keep full names in debug logs" (on by default): off replaces them in the debug log
  and report. "Hide names outside MMT too" (off by default, not with "Full name"):
  replaces your team's names in chat (all chat windows; clicking a name still whispers
  the right character), unit frames, raid frames, nameplates, unit tooltips, lines other
  addons add to any tooltip (e.g. Syndicator's character counts on item tooltips) and the
  text of other addons' frames (e.g. their raid frames), where the game allows it.
  A first or last name two of your characters share (e.g. two called "John") gets the
  character the frame or tooltip shows, or the player link in chat names; without that, the
  only one of them that is here (you or in your group), else "(team member)" - never the
  other character's alias.
  HUF (Hivemind Unitframes): HUF reads this privacy setting and the team itself and shows
  your characters on its frames and nameplates the way you choose there ("MMT's privacy for
  my team"). MMT leaves HUF's frames alone and tells HUF to redraw whenever names change.
  The API other addons can use is listed at the top of MMT/Privacy.lua (MMT.PRIVACY_API).
  The names the game draws above characters in the world (nameplates off) can't be
  changed by any addon (protected by Blizzard). "Name above characters" (only with "Hide
  names outside MMT too") picks what MMT does instead: "Show nameplates" (default)
  switches "Always Show Nameplates", "Friendly Player Nameplates" and the friendly
  player names on (Blizzard's nameplates or an addon's show the replaced names) and
  your own name above your character off (it has no nameplate); "Hide friendly player
  names" switches all of them off: no names of friendly players in the world (unit
  frames, tooltips etc. still show them). The game settings before are put back
  when hiding is off again.
  Switching "Hide names outside MMT too" on or off, or changing "Show characters by"
  while it is on, asks to reload the UI right away, because other addons only pick it up
  after a reload; Cancel leaves it as it was. (The game no longer lets addons reload the UI
  themselves; MMT's "Reload now" buttons are secure macro buttons running /reload.) A profile switch that changes either
  says in chat that a reload is needed; a sync that changes it asks to reload.
- **Roles** (tiles: Roles, Members of the role, Items for the role): example roles come with every profile ("Tailor" = item group Cloth,
  "Enchanter" = all Bind on Equip items + item group Enchanting materials, "Tanner /
  Leather" = Leather & hides, "Smith" = Ore, bars & stone, "Herbalist" = Herbs; added
  once to existing profiles too, deleted ones stay deleted); create roles, tick their members, add items (drop one on the slot, or
  click the field and shift-click an item anywhere; IDs and exact names work too),
  rules (all grey, all Bind on Equip, by quality) and item groups (Cloth, Leather,
  Herbs, Ore/bars/stone, Gems, Enchanting, Potions, Food & drink, Reagents, Consumables, Lockboxes
  (the ones a rogue opens with Lockpicking: Ornate Bronze to Eternium Lockbox, the Junkboxes), ...).
  Opening a trade with a team member puts the matching items in (switch on the Trade /
  Mail / Vendor page). You accept yourself.
- **Info Window**: XP %, rested XP %, gold, free bag slots, durability (lowest item or
  average), level, reputation, hunter pets and layer. "Pet happiness" (off by
  default, before Layer): every hunter's client sends whether a pet is out with its
  happiness, read from the game's pet frame (with the heartbeat, and when the pet is
  summoned, dismissed or its happiness changes: only a real change, at most every 10
  seconds); shown as an icon, "-" for characters that aren't hunters. Loyalty isn't shown:
  the game gives addons no way to read it. The column hides while no hunter of the team
  has a pet out and comes back when one is summoned; the row tooltip keeps the last known
  value ("?" when the game gives no happiness: `/mmt debug dump` shows what the client
  can read). "Currency: Money" (gold), "Currency: Merchants Favor" and "Currency: Undermine
  Real" (both off by default): the Forever currencies of the character sheet's Currency tab,
  found by name and sent with the heartbeat. "Info Cycling" (on, right after Level): the columns
  picked in its cogwheel take turns in one column, 3 seconds each (slider in the cogwheel),
  fading over to the next; a picked column isn't shown on its own and is marked "Cycl" in the
  column list (click it to give it back its own column) (default: XP / Reputation, Quest XP
  available, Rested XP, Undermine Real).
  "Show flights" (Name cogwheel, on): while a character is on a flight path, "Fly to X, mm:ss"
  and the name take turns (as long as each Info Cycling value); flights then show only there,
  not in place of the XP. "New mail" (off by
  default): a letter for characters with unread mail waiting (sent with the heartbeat,
  and when it changes). "Highlight when I can level up" (Basics, on): every client adds up
  the XP of its quests that are ready to turn in and sends it with the heartbeat; when that
  reaches the next level, the row shows a pulsing "LvlUp available" instead of XP % and
  rested XP, 5 seconds on, 5 seconds off (row tooltip: "Ready quests"). "Highlight big XP
  gains" (Basics, on): a gain of at least 3% of the level's XP at once lights up the gained
  part of the bar and the XP value. "Show flights" (XP / Reputation cogwheel, on): while a character is on a
  flight path its row shows "Fly to X, mm:ss" instead of the XP, and "arrived X" for 5
  seconds after landing; with "LvlUp available" at the same time the two take turns every
  5 seconds. Flight times are learned per route on this account (the game doesn't tell
  addons) and checked on every landing (up to 2 seconds off: averaged, more: replaced);
  routes not flown yet use the times that come with MMT (about 880 Classic routes by taxi
  node ID, from the InFlight addon, MIT License), else the first flight shows no time. "/mmt flights" (or "Export flight times" in the cogwheel) lists them all to copy. The settings page has four tiles: Basics, General
  Look & Feel (with a "Fonts, Bars, Scale, Opacity" side window), Column Visibility & Order
  and Miscellaneous (Layer Hop). Whether it shows on every client or only on the lead
  client: "Team windows show on" on the FTL page. Each of
  these is a piece, and so is the name: one order left to right (default: Durability, Free
  bag slots, Currency: Money, Name, Level, Info Cycling, XP / Reputation, Rested XP), the bar behind the whole row. Switch
  pieces on or off (the name is always shown) and drag them into place in the Info Window
  page's list ("Restore Default Column Order" resets it) or in the window itself. A
  cogwheel in a piece's row opens its own settings: XP / Reputation ("XP 45.0%" / "Rep 40.0%": decimals, the bar colour
  without class colours, the level-up and XP-gain highlights), Rested
  XP ("RXP 35%") and Quest XP available ("QXP 20%") (colour and opacity on the bar; the RXP / QXP text follows in a
  lighter shade), Free bag slots and Durability (when they turn yellow / red; durability
  lowest or average), Class Reagents (off by default: Ankh, Symbol of Kings, candles, seeds; the
  limit per class, the warning for the leader, not for characters with the Legacy perk "Reagent Economy"), Currency: Money (format), Level ("L60" or "60"), Layer (orange when not your
  layer), Reputation ("Watch my faction on every character": every team character watches
  the faction this one watches, so the Info window compares the same one). Window-wide choices (class colours, what the bars show) stay in Basics
  ("Enable drag&drop mode for the Info window" /
  `/mmt info arrange`: every piece shows with dots, drag pieces along a row and rows up or
  down to change the team order). "Column alignment behavior" puts each piece in its own column
  (centred, left or right in it, or "icons lined up": bag and durability icons at the
  column's start, the gold coins at its end), so it sits in the same place on every row; "Layout":
  the name takes the free space, or all pieces left / centred / right. Modules can add pieces
  (`MMT.RegisterXPPiece`, CreateModules.md). "Bars show": experience
  or the reputation of each character's watched faction (standing and %, faction in
  the tooltip). "Layer Hop": when the game
  offers a layer/phase switch, a pulsing red "Layer Hop" appears left of the name.
  Click it to accept in 3 seconds (a teammate's tag makes their client accept), or let
  MMT accept automatically after X seconds. Both count down in chat. Hover a row for all details of that member,
  Mouse on a member: click makes them the FTL leader, right-click invites, Ctrl-click
  inspects, Ctrl-right-click shows the talents, middle-click invites the whole team.
  Shift + drag moves the window, Shift-right-click opens the settings. A crown marks
  the FTL leader.
  "Click-through" turns the mouse off for it. During a layer hop countdown every
  client's Info window shows "Layer Hop 5, 4, ...".
- **Alerts** (settings page):
  "Follow": every client reports when its character starts or stops following (/follow).
  A member who stops gets a red row that pulses for 10 seconds, then "(no follow)" in red
  after the name until they follow again; the client of the character that was
  followed shows the raid warning "<Name> stopped following" and plays the raid warning
  sound. Options: check /follow of team, warning, sound, ignore breaks during combat
  (then nothing shows during a fight, on either character's side; it only counts if the
  character still isn't following some seconds after combat; default 5, adjustable),
  ignore follow breaks in instances (off by default; inside a dungeon or raid a break
  never counts: no red row, warning or sound).
  Flight paths don't count as a break, nor does following again within half a second
  (a new /follow ends the old one for a split second). The same alert about the same
  character (follow, crowd control, bags and quest log) shows at most once every 5 s.
  "Crowd control": every client reports when its character can't move: stunned, feared or
  charmed, incapacitated (polymorph, sap, sleep) or rooted (each can be switched off;
  effects shorter than 2 seconds are ignored, adjustable). The row turns orange and
  pulses, with "(stunned 4)" counting down after the name and the spell in the tooltip.
  The raid warning "<Name> is stunned (4 s)" and its sound come from the FTL leader's
  client (the character you play); with no leader known, from every client.
  Follow, crowd control and layer hop messages go to the FTL leader first (whispered,
  highest priority) and then to the rest of the team.
  "Bags and quest log": the leader (the FTL leader; without one online, the group leader if in the team, else the first online team member) gets a chat line,
  and optionally a raid warning and sound, when a character gets down to a set number
  of free bag slots (default 2) or free quest slots (default 3), and again when full.
- **FTL** (Focusless, Targetless, Leaderless): macros that always target the character
  you are controlling right now, like `/follow {FTL}` or `/assist {FTL}`. Write them on
  the FTL page; MMT turns them into account macros where {FTL} is the leader's name
  ("Drag to bar" puts one on the cursor; macro names have at most 16 characters).
  Defaults: "FTL Follow" (`/follow {FOLLOW}` + `/focus {FTL}`; profiles made before
  {FOLLOW} keep `/follow {FTL}`, always the leader; while Follow mode is Train or Party,
  the Macros tile says so, with an "Update macro" button), "FTL Assist" (`/assist {FTL}`
  + `/focus {FTL}`): the game sets the focus only on a key press or click, so following or
  assisting once after a leader change makes the leader the focus, and `[@focustarget]`
  works. Examples: "Pri: Lesser Heal" =
  `/cast [@{FTL},nodead] Lesser Heal`, "Dru: Heal Touch" (Healing Touch) and "Sha: Light
  Bolt" = `/cast [@focustarget,nodead,harm] Lightning Bolt`.
  Lines with {FTL} are left out on the leader's own client (setting). Change the leader
  by clicking a character in the Info window, with the key binding "Make this character
  the leader (FTL)", with `/mmt leader [name]`, or automatically when you move a
  character on its own (Leader: "Automatic, when you move"; off by default). Automatic detection ignores movement while following, on a
  flight path, in combat or without control (feared, charmed), and movement of several team
  characters at once (a movement key or Interact with Target broadcast to every
  window): then the current leader stays. Two claims in the same second are decided
  the same way on every client. The idea comes from ISBoxer, but unlike there the
  FTL target **cannot change during combat**: WoW only lets addons edit macros outside
  combat, so a change in combat is applied when combat ends.
  Follow-Train: the key binding "Create a Follow-Train" (Key Bindings > MMT, also set on
  the FTL page) lines the team up in team order: the first character (the FTL leader, also
  outside the group, else the one pressing the key) leads, everybody else follows the character before it.
  The game only starts following on a key press on that client, so broadcast the key to
  every window. "Follow mode" on the FTL page switches it to "Everyone follows the leader"
  (every character follows the leader directly) or "Party" (the second character
  follows the leader, everyone else follows the second). In FTL macros, `{FOLLOW}` is
  the character this one follows under that setting, e.g. `/follow {FOLLOW}` plus your
  own lines: the line starts at the FTL leader, and `{FOLLOW}` lines are left out on the
  leader; a leader outside the group still heads the line (by name). MMT rewrites them when the leader, the
  group or the setting changes (outside combat, like {FTL}).
  "The leader is also the group leader" (off): when the leader changes, the group leader
  hands the group lead to it. "Leave group / disband" (key binding, `/mmt disband`): on the
  leader the whole team leaves the group, on any other character only that one.
  "Team windows show on" (every client): windows such as the Info window and the quest
  tracker show on every client, or only on the lead client (the FTL leader, else the group
  leader, else the first online member); when the lead moves, so do they. The gear next to
  it sets exceptions for single windows. The page's "Sync to team" sends it.
  Sending the macros to the team: characters on the same account with the same profile
  already have them; for other accounts use Profiles > Sync to team (`/mmt sync`). Each
  character still needs the macros on an action bar once.
- **Item Bar** (module, off by default): item slots that are the same on every team
  member (2 to 8, horizontal or vertical, scale 80-200%). Drop an item from your bags on
  a slot and it appears there on every character, also on those that don't have it;
  Ctrl-click removes it everywhere. A macro can go on a slot too: it is shared by its
  name, and every character runs its own macro of that name (a question mark where a
  character has none; the tooltip shows the macro's lines). The tooltip shows every character's count ("Name -
  bag: X / bank: Y", privacy names; optionally the guild bank). A click uses the item on
  this character (WoW lets an addon use an item only on a click or key press on that
  client, so there is no "use on the team" click). Every slot has a key binding (Esc > Options > Keybindings > MMT (Manage My Team) >
  Item Bar): with key broadcasting one key press uses the item everywhere.
  Small buttons: refresh (sync the bar to the team) and clear (both can be hidden).
  Shift + drag moves the bar, Shift-right-click opens its settings.
- **Statistics** (module, on by default; `/mmtstats`). Tabs Gold, Kills, Quests, Leveling,
  Zones and Settings. Only gold is shared with the team; kills, quests, levels and zones
  stay on the account (every character of it that runs MMT, in the team or not).
  - Gold, with three sub tabs:
    - Overview: a table with one row per WoW account of the team (team members on the same
      account share a row, "Druid 1 + Rogue 1" in team order, so nothing counts twice):
      "Team Characters", "Other Characters" (the account's characters outside the team) and
      "Combined"; the row tooltip lists the account's characters. Every character records
      its gold after login and on every change: one record per day, kept for 60 days,
      saved per account. A chart of the combined gold (from the first day with data, up to 60 days) for "Current
      team", "Current account", "Account of X" or "All accounts" (round whole-gold steps,
      hover a day), with green / red bars for the gold earned and spent each day, and the
      totals earned, spent and net above it. "Include guild bank" (a tick at the top right,
      off by default) adds a row per guild bank of the team's accounts and its gold to the
      chart: the game only tells a guild bank's gold while it is open, so it is read then
      (opening, deposits, withdrawals), kept per day like a character's and shared with the team.
    - Earnings / Expenses: every change of a character's gold is sorted by what was open or
      just happened. Earned: Looted, Quests, Vendor sales, Auction house (also auction money
      taken from a mail), Mail, Trade, Guild bank, Other. Spent: Vendor purchases, Repairs,
      Flights, Training, Auction house, Mail (postage, COD), Trade, Guild bank, Other.
      A table per category for today, the last 7 days, the last 60 days and since tracking
      began (same scope choice as the chart; shared with the team like the gold), and the
      game's own lifetime counters for this character: gold acquired, looted, quest rewards,
      vendor and auction sales, spent on travel, most gold owned (statistic ids as listed by
      the ForeverIRS addon).
  - Accounts: every WoW account keeps its own saved variables, so MMT gives each one a
    random id (two clients with the same id, from copied saved variables: the later name
    takes a new one; a character only counts for an account once it logged in there).
    Clients send their account's gold (characters and daily totals, compressed) to the
    team and keep the latest of every other account, named after the member that sent it.
    Never in real time: after combat, at most every 5 minutes (Settings: 1 to 30), lowest
    priority; answers to a request at most every 20 s. Exchanged at login, 20 s after
    joining a group, and on "Request update" (beside "Sync to team").
  - Kills (this character, another character of this account, or the whole account):
    Kills come from several sources (threat, target, nameplates, boss encounters, the
    experience line, "X dies." / "You have slain X!", the group's kill and death events);
    one kill seen by several counts once. Names the game hides in instances come from the
    NPC names remembered by NPC ID, or from the corpse later; only what stays hidden counts
    as "(unknown NPC)".
    boxes for NPCs, Rares (rare and rare elite), Dungeon Bosses (the bosses of a dungeon
    encounter), Big Baddies (raid encounter bosses, the game's boss flag, world bosses,
    skull level), Deaths with
    "By Gravity" (right after a fall) and critters ("cuddly kills"). Left: the top 10 kills by kind
    (all, rares, dungeon bosses, big baddies, critters) and zone or instance, and the top 3
    zones (or instances) with the most NPC kills. Right: the Dungeon Journal (a box of its
    own): total unique instances visited, an instance with kills (the current one, else the
    last visited), how often and when last visited, NPCs and dungeon bosses killed there,
    and its bosses with kills and deaths; below it the top 3 that killed you. The kind of an NPC is read when it is targeted, moused over, has a nameplate or
    is an encounter's boss, and remembered by name for the account. Kills count where the
    game lets addons see them (the combat log is reserved for the Blizzard UI on WoW:
    Forever): the target dying, NPCs with a nameplate dying tapped by you or your group
    (also without experience: level 60, grey NPCs, AoE), dungeon encounters won, the
    experience message, and NPCs without experience a team member near you killed; a kill
    seen twice counts once. Each kill and death is also kept with the level and zone.
  - Quests: every quest a character accepts, completes (character level, experience,
    money and item rewards incl. the chosen one) and abandons. "Scan completed quests"
    adds the quests completed before (as Questie does), without date, experience and
    money; tracked quests keep their details. Names and levels from the quest log,
    QuestieDB when installed, or the game. The tab shows accepted (active, completed and
    abandoned together), completed, abandoned, scanned and scanned completed, and the last
    10 completed quests (date, character, quest, quest level, character level, XP, money).
  - Leveling (a character, or the average of the account): per level 1-59, newest first,
    the time played to the next level (dd:hh:mm:ss), when it was reached, Quests
    (completed), NPCs (killed), deaths, instances entered on that level, Professions
    (skill-ups of all professions on that level; hover: each profession with its start
    and end skill) and the zone with the most time; a "Total" row on top sums up every level below. For a character every level
    from 1 up to its level has a row: one without data says "no data recorded (was addon
    disabled?)", one whose level-up wasn't recorded ends at the next level's start (~), and
    only the highest level can be "(current)".
  - Zones (a character or the account): favourite zone by time and by kills; per main zone
    (a town counts for its zone) time (hh:mm:ss), NPC kills, quests and XP gain; per
    instance visit Lvl In / Lvl Out, time, kills, XP/Kill (XP from kills / kills), quests, XP gain (incl. quest rewards), XP % (of the XP the entry level needed, also when leveling up inside),
    XP/hr and money in gold and silver ("Include vendor trash in Money", on: plus the sell
    value of the grey items looted; tooltip: money gained and vendor trash on separate lines, XP/Kill, profession skill-ups and each profession's skill-ups, zone of the entrance, dates, per-hour values, visits in the
    last 60 minutes). The instance ID is hidden from addons on WoW: Forever, so every
    entry is a new row, numbered #1, #2; re-entering an instance left within 3 hours
    without a reset asks whether it is the same ("Same instance" merges the rows); after
    a /reload inside it is the same without asking. Logged in inside an instance (it may
    have been reset while you were logged out): the visit continues and MMT asks;
    "New instance" starts a new row from the login (counts toward the hourly limit). When
    the game shows the instance copy ID and it changed, that is decided without asking.
    When the group leader resets the instances, it tells the team (SIR); members in its
    group who enter that instance within a minute, without changing the group, get a new
    row without being asked.
    Right-click a visit to remove it (e.g. entered and left at once; not the one you are
    in): it still counts for the hourly instance limit. Chat
    notes on entering: new or the same instance, and how many instances the account
    entered in the last hour (WoW: Forever allows 5).
  - Professions (this account only, not shared): five tiles with the current skill of
    the two primary professions and Cooking, Fishing and First Aid ("not learned" when
    missing; an unlearned profession leaves the tiles but its history stays), then a
    Character dropdown (this character by default, any character of this account or "All
    Characters") and a Profession dropdown ("All Professions" by default) over a table:
    Character, Char. Lvl, Profession, DateTime (by the hour), Level Ups (+n with the skill
    before and after), Gold Start, Gold End. Skill-ups of one profession in the same hour on
    the same character level are one row.
  - Settings tab: what to track (gold, kills and deaths, leveling / zones / instances,
    professions, quests), share with the team, ask about re-entered instances, chat notes about
    instances, money format, scan completed quests, clear this account's statistics,
    forget other accounts, live statistics.
  - MMT Live Statistics ("Show live statistics", off): a small window of its own for the
    running session. A session starts at login and /reload (not at loading screens:
    instances, zeppelins and ships keep it going), and when someone outside the team joins
    the group (it counts this character only then) or the last outsider leaves. With only
    team members in the group (or alone) it counts the whole team: every team member that
    was in the group during the session. A line under the title, then two buttons:
    "Extended view" / "Simple view" and "Session Details". The round arrow next to the x
    starts a new session by hand (asks first; the ended one stays in Session Details).
    Simple view: Session (hh:mm:ss), Kills, XP (click it: Rep), Gold (GG.SS: coins, quest
    rewards and the items' worth), Gold / Hr.
    Extended view: Session, in Combat, Kills (elites), Quests, XP / Rep, XP / Rep from
    Quests, Gold, Gold / Hr, Gold (raw) (only the coins looted from NPCs), Items (looted,
    gathered, chests, quest rewards), Greys / vendor value, Whites & Greens, Rares and
    Epics / worth (Auctionator's price when it is loaded, else the vendor price). Kills are the group's kills (counted once); a quest the team turned in together
    counts once; XP, reputation, gold and items add up the characters. Tooltips: from
    kills / quests / other and per hour.
    Session Details: tabs Items/Gold and XP/Reputation, newest first, with a Period dropdown
    (the running session, this character's other sessions of the day, earlier days) and
    filters Source (Corpse, Quest, Gathered, Other), Type (Money, Equipment, Other Items /
    Experience, Reputation), Character (ALL) and, on Items/Gold, Rarity (All, Poor ...
    Legendary; coins don't show with a rarity picked). Items/Gold: Time | Source | Source Name |
    count x item or coins | Worth (greys: vendor price; other items the looter's
    Auctionator price, else its vendor price - sent with the loot sources, so an item the
    master looter gave to another character has it too; else the recipient's) | Character
    (who got it; with master loot the character it was given to). XP/Reputation: Time |
    Type | Source | Source Name | Gained | Faction | Character. Hover an item for its
    tooltip, shift-click links it.
    More sources: Vendor (one row per vendor visit: the coins for everything sold and how
    many items), Trade (what the partner put in), Mail (what you take out) and Auction
    (sales, purchases, returned items, outbid money). Not counted, shown in grey: vendor
    visits (the items counted with their worth when looted), trades and mails from team
    members (counted where they came from), auction purchases, returns and outbid money.
    An auction sale counts only its price minus the item's worth when looted (when MMT
    finds that loot; else shown only). Trades and mails from anyone else count.
    Export (Settings tab > Export, CSV): "Live Statistics: sessions" (one row per session,
    a day that is over one per character, with its sums), "Session Details: items and gold"
    and "Session Details: XP and reputation" (every event of the 30 days, the whole team's).
    Kept account-wide for 30 days: the sessions of a day stay separate until the day is
    over, then each character's sessions of that day become one day record; the single
    events stay with their times. A session past midnight counts for its start day.
    Every client sends its own character's events to the team (LSE, out of combat, every
    15 seconds at most, lowest priority; "Share live statistics with the team", on) and
    keeps the whole team's. With master or group loot the looter sends where the loot
    window's items came from (LSRC), so the character that gets an item later knows it.
    Lock, font and font size in the Settings tab; redrawn at most once a second. "Sync to
    team" sends it along: on or off, position, lock, font and size.
    With the damage meter (HUF's, or EllesmereUI's when that one is used): "Meter look" takes
    the meter's title bar, background, edge and font; "Dock" puts it above, below, left or
    right of a meter window ("Window"), where it moves, resizes and fades with it; "Fill the
    space" (on) lines it up with a taller window beside it. Dragging it next to a meter
    window (within 30 px) docks it there, dragging it away frees it again. Without a meter
    it keeps its own look and position.
  - Export (Settings tab): CSV text to copy into a spreadsheet or a .csv file (addons can't
    write files): gold per day and character, gold per day and account, characters, kills
    and deaths per NPC (with their kind), the kill summary per character, kills by zone and
    level, the Dungeon Journal, quests, zones, instance visits, professions (skill-ups by
    the hour, this account), or leveling (one row per
    character and level, levels without data included: start, end and where the end comes from, how the Leveling tab
    shows it, time, quests, kills, deaths, instances, favourite zone); comma or semicolon (decimal
    comma) as separator; names follow the privacy setting.
  - Backup / import (Settings tab): "Backup (for import)" puts all statistics of this
    account (real names, gold per day, kills, quests, levels, zones, instances) into the
    box as one text; "Import backup" merges it on another computer or after a reinstall
    (data recorded there is kept, missing records are added, counts take the higher one).
- **Item Compare** (module): set a key, hover an item and press it to see what every team
  member wears in that slot (both slots for rings, trinkets and one-hand weapons),
  with the stat and item level changes if they equipped the hovered item.
- **Item counts in tooltips** (core): hovering over an item shows for every team member how many it
  has: `bags | bank (total) | guild bank`. The other characters of all accounts are
  listed when they have one, with their account ("WoW3: Name"). Switch it off with `/mmtnext` > My Team > Team Inventory.
- **Summon Me** (`/mmtnext` > Summon Me, off until you switch it on): the Warlocks who sell a summon right now, from the
  Wuber network: place, zone, price, driver and status, with search, filters and sorting by every column. Nobody is put
  first. A click on a ride opens a small window that requests it and follows every step: place in line, invite, summon,
  payment. Works without the addon Wuber, and does nothing on a character where Wuber or Wyft is running. MMT only asks for
  rides, it never offers any. Addons can't put gold into a trade: you type the amount yourself.
  The team shares the list: whoever opens it or logs in gets it from the member who knows the most rides. Drivers you rode
  with 3 times become favorites (a star and a filter); a right-click on a ride does that by hand. An optional summon button (Settings > Summon
  button) opens the list from the screen.
- **Loot Distribution** (module): sets Free for All, Round Robin or Master Looter and the
  loot threshold when a group forms or a team character becomes leader. "Return to Group
  Loot when outsiders join": while a player who isn't in your team list is in the group, the method
  is Group Loot from Uncommon, and the chosen method and threshold again when they leave.
  "Keep loot settings in raid, even with outsiders" (off by default) keeps the chosen method
  in a raid group regardless. Converting between party and raid sets the method again (the
  game resets it then). As master
  looter it gives items at or above the threshold to the team member whose roles want
  them. When roles of different members want the same item, the most specific rule
  wins: an exact item, then an item group ("Cloth"), then an item class, then Bind on
  Equip or a quality ("white items"); this also applies to trades and mail. "Several
  have the role": fill up by team order (the first in team order with
  more free bag slots than the reserve gets everything, then the next), round robin
  (in turns) or prioritize Master Looter (when the master looter has the role too, it
  gets the item regardless of team order; the others only when its bags are full). "Role members have no room": leave for manual, give to the next team
  member with room (round robin, the default), or to the master looter. "No role wants
  it" defaults to round robin to the team. Bind on Pickup
  items are never given out: they are posted in group chat for manual assignment.
  "Never Loot" tab: items on the Never Loot List are left on the corpse (not handed out,
  not looted). The list is part of the Exclusion List; "Show Trade / Mail too" in its
  window shows every item with its trade, mail and loot ticks. "Loot anyway when worth at
  least" (gold / silver / copper, off by default): a never-loot item whose vendor price
  times the count in the loot slot reaches the amount is handed out as usual; "Count a
  full stack for stackable items" uses a full stack's price instead. Item tooltips say
  "never looted (reason)" or "looted anyway" with the item's worth ("Show it on item
  tooltips", on by default). Other addons can add their own rules and options to
  that tab (MMT.RegisterLootSkip, see Module.lua). Only master loot is covered (every
  item with the threshold Poor); it adds no loot time.
  "Dejunk" tab: destroying items. The game only lets addons destroy an item during a real
  key press or click, one item per press, so MMT destroys during your next key presses or
  clicks (moving, clicking in the world, ...) - without the game's confirmation popup.
  "Destroy the least valued item, when free bag slot-limit is reached" (off by default,
  also in the Loot tab under "Keep free bag slots"): at that many free slots the cheapest
  item that may go is destroyed, one per press, until the bags are above the limit; works
  for every character. "Never destroy above" (White): better items only go when an
  "Always destroy" role lists them; quest items, items without a sell price and items on
  the core's Never Sell List (Trade / Mail / Vendor) never.
  "Destroy the same item on the team" (on): when you destroy an item yourself, MMT asks
  whether the team destroys it too (DJX); every member then destroys all its stacks during
  its next key presses (broadcast your keys with ISBoxer and they go as you move).
  "Destroy the cheapest item": button and key binding (Key Bindings > MMT), at once.
  Never / Always destroy: pick roles (several each); their item rules (Roles > Items) say
  which items count. "Always destroy" items go first, and "Right after looting" (on)
  destroys them as soon as they land in the bags. Never in combat. Every automatic
  destroy (bags full, always destroy, asked by the team) is told to the FTL leader
  (NOTE:DJ), who gets one line for several characters a few seconds later.
  Other addons can pick the receiver of an item first with `MMT.RegisterLootChooser`
  (see CreateModules.md); what they leave goes by the roles as above.
  "Auto-Round Robin quest items": quest items go to the team in turns (team order, the master looter's turn
  last - "Master looter's turn last", on by default - so the first drop goes to someone else).
  The master looter first asks the team who still needs the item (each client checks
  its quest log) and skips characters whose objective is complete. A quest item nobody needs any more (everyone's
  objective is done) is handed out like other loot - its role, else "No role wants it" - or left in the loot window
  ("Quest item nobody needs"). An item the game files under "Quest" that a role lists by
  name goes to that role unless a team member needs it for a quest. A Bind on Pickup quest
  item goes, in turns, only to the members who need it for a quest (nobody: by hand). If the game still
  refuses a hand-out, that character is skipped for that item for 10 minutes.
  A character with full bags still counts as having room for a stackable item that fits
  onto a stack it carries (the master looter asks the team). Items nobody has room for
  stay in the loot window with a chat note.
  The "keep free bag slots" reserve doesn't apply to quest items: they are given even
  into the last free slot, and with full bags they are still tried (they may stack).
  Items are recognised as quest items by the loot window, by their item class, or by
  being an item objective of a quest in your or a teammate's log (e.g. "Jungle Remedy",
  an ordinary item). An item the team just said nobody needs (or whose objectives are
  complete for everyone) isn't asked about again for 2 minutes.
  "Speed up assignment by caching" (on by default): the master looter keeps a
  snapshot of every member's quest items, refreshed every 2 minutes and after each quest
  item it gives, so no question to the team is needed while looting. Members with full
  bags (free slots at most the reserve + 2) also send which of their stacks can still take
  items whenever their bags change, so a loot window with someone full doesn't wait for
  their answers either. A missing or old snapshot falls back to asking the team as before.
  "No role wants it": leave for manual assignment, give to the master looter, or
  "Round robin to the team" (in turns, keeping the reserve; not for quest items or
  Bind on Pickup). Only members the game offers as receivers count (in the group, online
  and in range): an offline member (e.g. a bank character that only gets mail) is left out
  of roles, quest items and round robin; when no member of a role is here, the item goes
  by the rule for items without a role. Chat report (only for you): items given are collected for 5 seconds
  and printed together, one line per group: "Given [A], [B] to <Name> (Role)"; several
  members of a role: "Role: Given [A] to <Name1> and [B] to <Name2> (Rule: RR)"; quest
  items: "Quest Item: [A] to <Name1>x2 and <Name2>x1"; no role: "Given [A] to <Name1>
  and [B] to <Name2> (no Role; Rule: RR)" ("Say so in chat"). RR = round robin, Fill Up
  = by team order, ML prio = master looter first, ML = given to the master looter.
  "Automatically pass on loot rolls" (off by default): with Group Loot or Need before
  Greed every character passes on its rolls, except the group leader or, if chosen, the
  FTL leader (the character you play), who rolls as usual.
  "Enable 'Pass on Loot' while in a group" (on by default): switches on the game's Pass
  on Loot for every character in a group except that same leader; it is switched off
  again when the character leaves the group or becomes the leader (only if MMT set it).
  "Do not 'Pass on Loot' with outsider in group" (on): while a player outside the team is
  in the group, Pass on Loot stays off, so every character gets its own loot.
  Sparkles tab: "Sparkles" (off by default; switching it on with Master Looter (in use, or
  set as the loot method MMT uses when you lead) while
  the game's "Enable Interact Key" is off asks first, as the interact key changes how
  "Interact with Target" behaves; switching it off asks whether the interact key goes
  off too, Yes switches it off, No leaves it on; it is never put back by itself)
  highlights the herb, ore vein, corpse you
  can skin (or gather) and, with "Other world objects", other things you can interact
  with, each kind on or off (quest objects, mailboxes, chests & containers, fishing
  pools, corpses with loot, everything else), right in front of you, with twinkling
  sparkles or a beam of light, coloured by your skill (orange / yellow / green / grey,
  red when too low; quest objects purple, other objects white) or in one colour; size and
  height adjustable. Quest objects include corpses with loot a quest still wants (yours
  or a group member's, from the quest progress the game shows in the corpse's tooltip),
  until everyone has enough; kill objectives don't count. Corpses only get a nameplate
  (which the highlight sits on) with the game's "Enemy Unit Nameplates" and "Enable
  Interact Key": "Corpses you can skin" and "Corpses with loot" switch the nameplates on
  (so every enemy shows a nameplate), Sparkles switches the interact key on (off and on
  again once, as the options box does, so the game picks it up); both put back when off.
  "Sync-Behaviour": "Only on Group Leader" (default) keeps Sparkles on the team's leader
  only (the FTL leader if set, else the group leader): it travels with the sync, and
  every character checks after a sync, a group leader or an FTL leader change whether
  it is that leader and switches Sparkles on or off;
  when the leader changes, the old leader switches "Enable Interact Key" off and the
  new one on, without asking (a client that is offline keeps its setting); the same
  when a sync (or profile switch) turns Sparkles off on a character;
  "Enable on entire team" lets every character sparkle and syncs it like the rest.
  Only for professions you have. The game only tells addons about the one thing the
  interact key would pick (within 15 yards), so only that one is highlighted: MMT
  switches on the game's interact target, its nameplate (the highlight hangs on it;
  its name and bar are made see-through) and icon (see-through too, unless a game
  controller is used), and puts these settings back when the option is off. Herbs and
  ore are known by name (with words in front, "Wilted Peacebloom"), by the object's
  tooltip, and by what you gathered before.
  Boss Loot tab: "Remind until the team has looted a boss" (on): after a dungeon or raid
  boss dies, the FTL leader (else the group leader; or every character, "Show the
  reminder") is told who of the team still has loot on its corpse - each character asks
  the game whether the corpse still has loot for it and tells the team; the corpse is
  shared, and when the game hides the boss the first loot window after the kill tells
  which it is. A chat line, raid warning text and sound a little after the kill and then
  again (both adjustable), for up to 5 minutes, until "Everyone has looted ...". "Loot
  window": a small window of the team, a green tick for each one who has looted, a red
  cross for each one with loot left, with the Tarnished Undermine Real or a quest item
  named; it follows the team live, flashes with each reminder, closes itself once all
  have looted and can be dragged ("Show a sample loot window"). The daily Tarnished
  Undermine Real: the bosses Nova Instance Tracker lists for Forever count right at the
  kill; who already had it today (also as Nova Instance Tracker recorded it) is shown as
  done, and characters under level 45 owe none. The Real is confirmed by its count: the
  count is noted at the fight's start, and a character counts as looted only once it
  went up (not when the corpse or a window closed "empty" says so). "Quest items on other mobs too": after
  someone loots a mob, who still needs a quest item it drops is named with the item
  (which mob drops what: the looter's loot window, a list learned from the team's loot
  windows, and Questie when loaded). Only team members with this module count.
  Loot Retry (Boss Loot tab, right): several team members opening the same corpse at
  once (a quest item each of them can loot) - the game lets only one of them loot it.
  Addons can't open a loot window (each try needs your key press), so MMT makes the next
  press work: "Retry a busy corpse" (on) closes the empty loot window (or reacts to the
  game's "busy" error) and tells the team (LRW); "Free the corpse for the others" (on):
  the member whose window holds that corpse takes its own quest items and closes it once
  its master loot is handed out (never on the FTL leader), and a closed window tells the
  team the corpse is free (LRF); a member that got its loot after a failed try says so
  (LRS). "\"Loot again\" reminder" (on): "Loot again: Monika, Elsa" as raid warning text
  with a sound where the boss loot reminders show, once the corpse is free (or 3 seconds
  after the failed try), for up to 20 seconds; "Only for bosses" (off) leaves out tries on
  trash (the rest still works there). The debug log has every loot window (items,
  source, the dead unit, what the game says about the corpse) and the game's errors near
  looting; /mmt debug the counters.
- **Quest Tracker** (module): replaces the Blizzard quest tracker with a team tracker:
  Zone > [Level] Quest > Objective > one row per team member with their progress
  ("3/8", "done", "completed" when that character already turned it in, "not on quest").
  Elite and group quests show a "+" after the level ([32+]), as in the game's quest log.
  Every client or only the lead client: "Team windows show on" on the FTL page; the
  clients that hide it keep the Blizzard tracker hidden too.
  A quest done on every character that has it shows only its name with "(Ready)", so
  the tracker gets shorter the more quests are ready to turn in ("(Ready for you)" while
  others still work on it). The same for a single objective: one of several monsters to
  kill that every character on the quest has done shows as one line with "(Ready)"
  ("Collapse objectives the team has done", on by default). A grey "(3/4)" after a
  quest title: 3 of 4 shown team members have the quest or completed it (the tooltip
  names who is missing), so it can still be shared before the others turn it in.
  A timed quest (escorts, "within
  10 minutes") gets a "Time left: 4:58" line, red in the last minute ("Time left of timed
  quests", on by default). With only your character shown, it is a classic tracker: the
  progress right behind each objective, done objectives in green. Item objectives the game
  counts lower than the bags hold (seen after trading quest items: the game counted only
  the new stack) take the number of items of that name in the bags, up to the amount
  needed, marked "(MMT count)" on that character's line.
  Mouse:
  - +/- at the start of a line: collapse / expand it; [-] / [+] on the header: collapse
    all zones / open all zones (quests you collapsed stay collapsed); +/- before the
    header folds the whole list away (only "Quests 10/40" left, synced to the team).
  - The window keeps its top corner on its side of the screen (top-left, or top-right in
    the right half) while the list grows, shrinks or is folded, and when it is scaled.
  - Shift + drag: move the tracker (unless locked). Right-click: settings.
  - Quest: click opens it in the quest log. Shift-click works as in the game's tracker:
    with the chat input open it links the quest there, otherwise it stops tracking it
    (tracks it, for a quest that isn't tracked; teammates' quests can only be linked).
    Ctrl-click collapses / expands all its objectives (only the objective names, as
    Ctrl-click on a zone does for its quests). Alt-click focuses it (the game's active
    quest: map pin and arrow, as "Focus" in the game's menu); the focused quest is marked
    with a yellow ">", and Alt-click on it again removes the focus.
    Shift-right-click abandons it (asks first). Right-click opens the game tracker's own
    quest menu for a tracked quest. A quest that isn't tracked gets a menu with the same
    entries (open in the quest log, track, share in a group, abandon) plus link in chat;
    a teammate's quest has link in chat and, in a group, "Ask <name> to share" for each
    teammate who has it (as the sharing window's Ask button). With "Only quests you track",
    a quest you start tracking is shown: its zone and the quest open, also a zone collapsed
    or hidden automatically or by a zone focus (not when the game tracks it by itself on
    progress).
  - Zone: Ctrl-click collapses / expands all its quests (only the quest names),
    Ctrl-right-click shows only that zone (again: all zones). The quest log's tracked
    quests aren't changed by this.
  - "Same view on the whole team" (Order tab, on): collapsing / expanding and the zone
    focus change the trackers of the team members in the group too.
  Order (own tab; by default everything as in the quest log): the zone you are in first;
  the other zones shown, collapsed (open one with its +, until the next zone change) or
  hidden while the zone you are in has quests; zones in quest-log order (a zone keeps its
  place until reload, new zones go last), nearest first
  (your continent, by distance to the middle of the zone or, with Questie loaded, to the
  nearest open objective) or A - Z; quests in a zone in quest-log order, by level, by team progress or nearest
  first (needs Questie); quests ready to turn in in order, on top or at the bottom.
  With HUF loaded: "HUF quest categories" (on) shows quests you put into a category of
  your own in HUF's quest log under that category, above the zones, in HUF's order
  (also teammates' quests; always shown, never collapsed automatically).
  With a "nearest" order the tracker re-sorts every 5 s after you moved 20 yards and
  redraws only when the order changed.
  Background colour and opacity, width, maximum height (scrolls beyond; a scrolling list keeps that height, and a thin scroll bar shows while scrolling or under the mouse, then fades; drag it or click the track to scroll), indent,
  alignment, outline, and font, size and colour for each of the four levels.
  "Quest item buttons" (on): the item a quest of yours wants you to use shows as a
  clickable button beside the quest's row, on the tracker's outer edge (it can't move in
  combat and follows the tracker again after the fight).
  "Hide other addons' quest trackers" (on by default): Questie's tracker window and
  EllesmereUI Quest Tracker are hidden while the module is on (their own settings stay
  untouched) and come back when the option or the module is switched off.
  Quest automation lives here too: accept from NPCs and from the group, turn in, skip
  grey quests, announce "ready for turn-in", share new quests automatically, announce
  quests that can't be shared, mark the reward choices (a coin on the one that sells
  for the most, a green arrow on upgrades: wearable and of a higher item level than
  what is worn in that slot), announce looted items that start a quest ("Looted
  [Item] - it starts a quest!", on by default), and abandon a quest on the whole team (asks first:
  "Do you want to abort this quest on your entire team?"). The quest settings of
  Core > Automations are copied over once.
  "Share quests when the group changes" (off): 5 seconds after the group forms or someone
  joins (and nothing changed since), every team client sends its quest list with a
  shareable flag; each quest that someone can share and a member lacks (completed counts
  as having it) is offered once, by one character: the FTL leader if it has the quest, else
  the group leader, else the first in team order. One chat line, on the leader. "...only for
  team members" (on): players who aren't on the team don't count. Quest sharing overview
  (`/mmt share`): who has, is missing or has completed each quest, with Share / Ask buttons;
  "Warn when quests aren't synced" (off) shows a banner on the leader's client, checked once
  no quest log in the team has changed for 10 seconds (slider "...check after").
  Quest XP available (Info window piece "Quest XP available", "QXP 20%", on by default;
  switched on and off on the Info Window page): the XP of the quests ready to turn in,
  shaded like rested XP but in its own colour (default gold; colour and opacity in the
  piece's cogwheel) right after the XP, on every member's bar in the Info window. The game's own XP bar is left alone. The XP is the core's turn-in XP (the
  same value as "LvlUp available"; needs MMT 1.1.0 or newer). When turning in would reach the next level the shade stops
  at the end of the bar with a bright edge, and the piece shows over 100%.
- **Automations** (tiles: NPC Interactions, Socializing, Group-wide Interactions; distance
  window and other automations in the "Miscellaneous" side window): gossip to vendor, bank or flight map, click through dialog-only NPCs (plain
  dialog lines; anything that could cost gold, teleport, train or start a fight stays
  manual), invites (team, friends, guild, and anyone who whispers the keyword, default
  "mybox"), maximum camera zoom (always on, factor 2.6), distance window (off by default; distance to your target, mostly for hunters
  avoiding the dead zone; font, outline, alignment, size, width and background are in
  "Format Distance Window", a small window beside the settings).
  - Other Automations: auto-open clams and sacks (on; bag items that hold loot, out of
    combat, not at a vendor / bank / mailbox / auction house / trade, with a free bag slot;
    quest items, locked lockboxes and Never Sell List items stay shut; MMT loots the window
    when the game's Auto Loot is on), and "Hunter: change Tracking based on target" (off;
    switches Track Beasts / Humanoids / ... to the target's creature type out of combat,
    not while dead, mounted, flying, feigning death, stealthed, eating or drinking).
    Inside instances the game hides the target's type: there the tracking set per dungeon
    is used ("Dungeons" button: one dropdown per dungeon, defaults = the most common NPC
    type of the dungeon, dungeons without a default appear once visited).
  - "Whisper-Relay" (side window; formerly the MMT_Whispers module by Quiding, inspired by
    EMA's Talk): whispers your alts get from players outside the team show up on the
    receiver (group leader, FTL leader, a character or everyone with a role) in the chosen
    chat window; whisper an alt to answer through it ("@Name text" picks someone else than
    the last one), R replies through the alt (or straight from you). Options: also what the
    alts whisper, Battle.net whispers, keep "<...>" automatic answers and whispers with
    chosen words on the alt, timestamps, sound. `/mmtw test` shows example lines. The old
    module, if still installed and on, is switched off at login (chat line) and the core
    part waits for the next /reload. Messages: MWF (same as the module).
  - "NPC Replay" (side window, on), "Replay style" "Full Interaction (keybind)" (default),
    "Quest Rewards only (auto)" or "Reward Pre-Selection"; "Save Replay for" (30-300 s, default 60) is how long a
    recording or reward choice waits. Quest Rewards only: MMT's automations keep working;
    when the leader (FTL > group > team order) turns in a quest with a reward choice, the
    choice goes to the team (NPCQ, by item, else position). A member at that quest's reward
    page takes it and turns it in; one waiting at another quest's reward page keeps waiting
    and keeps the choice; at the NPC, quests with a kept choice are turned in first.
    Reward Pre-Selection: right-click a quest reward in the quest log and tick the team
    members that take it (one reward per member and quest; the names show under the
    reward). The picks go to the team (NPCA) and stay up to 7 days; a member turning in
    that quest takes its reward. Members offline at the time: the client that made the
    pick sends them all picks when they come online, the leader sends all picks when
    someone joins the group, and a member at a reward choice without a pick asks the team
    (NPCAQ / NPCAS) and waits 3 seconds for the answer before leaving the choice to you. With another style or NPC Replay off the right-click
    does nothing.
    Full Interaction: record a talk with an NPC on one character and the
    team replays it. Press the key binding "Record an NPC talk" (Key Bindings > MMT) or
    `/mmt record`, then talk to the NPC within 15 seconds ("Pause Automations", up to 30): MMT's gossip and
    quest automation pauses from the press until the talk is over, so every page is
    yours. Or click "Rec" on the gossip / quest window to record from that page on
    ("Stop" ends it). Recorded: dialog lines, quests picked, Accept, Decline, Complete and the
    quest reward. The talk ends when no NPC window was open for 1.5 s; the steps go to
    the team (NPCR). A team member that talks to the same NPC (NPC ID, else name) within
    "Save Replay for" walks through them, or starts at once when that NPC's window is open
    already. Steps that don't fit (a quest it has already, a line it doesn't see) are
    skipped; quest reward: the same choice (by position); quests that cost
    gold and lines asking for a confirmation stay manual. The replayed talk follows the
    recording only: pages without a recorded step (a follow-up quest you didn't take)
    stay yours, MMT's automation stays out of it. A decline is recorded from the window
    (offered quest closed without Accept). Each recording replays once per character.
  - "Take flight paths with the team": when a team member picks a destination at a
    flight master, every team member talking to a flight master too (flight map open, or
    opened within 5 seconds) flies to the same destination (as in EMA). "Tell the
    leader": the leader's chat shows who took the flight too or couldn't (one line for
    everybody within 3 seconds: "Taxi: John and Monika fly to Ironforge too.").
    The one who picked the flight sees "Taxi: you fly to X; the team follows in N s", and
    each member answers whether it flies too or why not (not at a flight master, in combat,
    already on a flight, refused by the game). "Delay before following" (1-5 s, default 1)
    sets how long the team waits; "Enable Flight-Train" (off by default) lets the team take
    off one by one in team order, every N seconds, instead of all at once.
  - "Mount up / Dismount with the leader": when the leader mounts, the team mounts the
    same mount (or one of the same kind, or a random favourite); when it dismounts, the
    team dismounts (never in the air). Hold Shift to ride alone.
  - Key bindings (Key Bindings > MMT), pressed on the leader: "Mount team: random
    favourite", "Mount team: chosen mount" (the mount picked under "Chosen mount (key)";
    a random favourite where it can't be used) and "Dismount team". The team follows even
    with the two options above off; pressed while mounted, the mount keys dismount the
    team. On a team member they only mount that character.
  - "Release as team" / "Revive as team": an MMT panel under the game's death dialog and
    under the corpse dialog, on every character it concerns. One click releases every
    dead team member, or revives every ghost at its corpse (one with a corpse delay
    revives when it ends). The panel lists who is dead or a ghost and who can revive now.
  - "Accept automatically": resurrections and warlock summons, each from team, friends,
    guild and/or anyone.
  The leader is the FTL leader; without one online, the group leader if in the team, else the first online team member (team order).
- **Trade / Mail / Vendor** (tiles: Vendor: Buy & Sell, Trading, Bank & Mailing):
  - Vendor: repair (optionally with guild funds), sell grey items, print results, tell
    the leader (sales and repairs of the other characters), money format. One chat line
    per character and visit: "Vendor: John sold 12 items for 1g 20s and repaired for 3g".
  - Sell list / never-sell list: roles from the Roles page (items and rules: item,
    quality, Bind on Equip, item group). Items of the sell list are sold too; the
    never-sell list wins, greys included.
  - Alt + sell (on): hold Alt while selling an item by hand and every team character with a
    vendor open sells all its stacks of the same item (not Never Sell List items).
  - Alt + buy (on): hold Alt and right-click an item at the vendor and every team character
    with a vendor open that has the item buys as many too (items that cost gold). Limited
    stock (e.g. Strange Dust (3)) is shared out: characters at the same vendor share what
    is left, others use their own vendor's stock; when there isn't enough, the one that
    bought first, then the FTL leader, the group leader and the team order.
    Chat: the buyer sees "Vendor Team-Buy: requesting team to buy [item]" (once per item
    and vendor visit) and, when its vendor window closes, an overview per online member
    and the buyer itself (bought, no stock, not enough money, not at a vendor); each
    member prints "<buyer> requested to buy 3 x [item]" when its own vendor window closes.
  - Never Sell (button in the Vendor tile's headline): a side window to drop items that
    are never sold, whatever role, rule or grey setting includes them. An item of it
    sold by hand (or by another addon) is bought back from the vendor right away, with
    a chat line.
  - Trade: "Fill trades from role rules" puts the items the partner's roles want into
    the trade window (it was on the Roles page); "Don't fill with roles you both have"
    (on) leaves out a role you have too (e.g. both "greys"). The same option for "Mail to
    team" (Bank & Mailing tile) passes such an item on to the next member in team order
    whose role you don't have, else keeps it. The guild bank tab is a dropdown now.
    "Share among team" picks any number
    of roles; the items of each are split evenly among the members that have that role: every member's MMT
    reports its counts, the share per item is the total of the role members divided by
    their number (rounded down), and in a trade between two members the one above the
    share gives the other what is missing (no more than it has above the share). The
    trade window only takes whole bag slots, so the giver re-stacks first to hand over as
    few stacks as possible: full stacks (partial ones merged into full ones when needed),
    then the rest as one stack: one with exactly that many, else the biggest smaller one
    topped up from the others, else a part split off into an empty bag slot (only then a
    free bag slot is needed). Trades with characters without the role are not affected.
  - Exclusion List (button in the Trading tile's headline): a side window to drop items
    on (or shift-click them in); each listed item has "in Trade" and "in Mail" ticks:
    ticked, MMT never puts it into a trade (role rules and sharing) or mails it ("Mail
    to team"), whatever role includes it. Saved in the profile. Loot Distribution's
    Never Loot List is kept in the same list (items only on that one aren't shown here).
    Example: members 1, 2 and 4 carry 50, 0 and 40 water: 30 each; 1 trading with 2
    gives 20, 1 with 4 gives nothing, 4 with 2 gives 10. An item in several shared roles
    is shared by the first of them (alphabetical).
  - Buy list: a table of Item | Quantity | Characters. "Add Item" (or Edit / double-click
    a row) opens a window beside the settings: the item (drop it, shift-click it or type
    its ID), the quantity to carry and the characters that buy it (any of the team, or
    "Every character", also ones added later). At a vendor that sells it, each of those
    characters buys up to the quantity (gold only). Delete removes the selected row.
  - Mail: the "MMT Auto-Mailing" window beside the mail window. Its "Mail to team"
    button sends every item another team member's role wants to that member (items your
    own role wants stay), 12 per mail, and optionally the gold above an amount to one
    team member. Below it a table lists each mail (to whom, for which role, how many
    items; a stack counts as one; hover for the items), each with a tick to leave it out
    (all ticked whenever the mailbox opens), and the postage for the ticked mails
    (30 copper per item, at least 30 per mail).
  - Guild bank: a "Deposit to guild bank" button puts the items of a chosen role into a
    chosen tab, and optionally the gold above an amount.

- **Shift**: hold it while an NPC window opens to keep that page manual; pick an option
  without Shift and the next page (dialog, quest, reward) is automated again.
- **Profiles** ("Show Minimap button" on top; tiles: Active Profile, New & Copy, Share with the Team, Export / Import): per character; copy, reset, delete, export/import (the export optionally without names: every team member becomes their class and a number, Paladin1, Mage1, ...). After a reset or a new
  empty profile, MMT asks whether to switch the modules back to their default (on or off) too.
- **Sync to team**: `/mmt sync` (or the blue button in the bottom right of Profiles) sends
  the core settings of the active profile: team, roles, Info window incl. its position,
  automations, distance window, and the window positions of the modules (quest tracker,
  item bar, live statistics incl. docking, Session Details). Other module settings are
  not included. Item Compare, Loot
  Distribution and Quest Tracker have their own button and `/mmt sync <module>`
  (e.g. `/mmt sync questtracker`), which sends only that module's settings.
  Messages are paced to stay under the game's addon message limit. The sender sees who
  it went to and who confirmed (received, accepted, declined); recipients see when a
  transfer starts and a small movable window with a progress bar per incoming transfer
  (parts arrived / total; green when received, red when it stopped), then a dialog to accept it. "Auto-accept
  synced settings" (beside the button) applies core and module settings from team
  members without the dialog; it is stored per account and never synced.
  `/mmt sync` also sends which modules are on or off, the settings window's look (Help >
  Appearance) and scale, and with "Use guild channel" and
  every recipient in your guild also the settings of the modules (sync = true; if that
  would be more than the 200 parts recipients accept, it falls back to the core settings
  and module states, with a note; offline group members are not recipients); the
  recipients switch their modules the same way (modules switched on that weren't loaded need a UI reload; modules they don't
  have installed are named in chat). Modules page > "Sync to team" (or
  `/mmt sync modules`) sends only the on/off states.
  When a sync switches a module on or off, or changes "Hide names outside MMT too", the
  recipient is asked to reload the UI (Yes / No), and the sender's chat names the
  characters that need a reload.
- **Help** (tabs: Debugging, Writing modules, Team communication, Appearance): debug tools with a how-to, guides for writing modules and using the team
  communication (with copyable example code), and **Appearance**: a background for the
  settings window (plain looks such as Dark, Dusk, Vignette, Accent or Class glow, Grid,
  Glass, or the game's talent tree paintings: one per class and spec, or "My class", which
  follows the talent tree with the most points), its opacity (default 30 %) and whether
  the painting is drawn in MMT's accent colour. Per account, default None; sent along with
  the profile sync (`/mmt sync`), together with the settings window's scale.
  "Debug mode (ignore online requirements)" (off, per account): the Info window and the
  Quest Tracker list every team member, also those offline or never heard from (in grey,
  with their last known values). Only for testing: while it is on, MMT asks at every
  login or /reload whether to switch it off.

The page list on the left shows up to 16 pages; scroll it with the mouse wheel. Click
CORE or MODULES to collapse or expand that section (remembered per account).

The settings window has its own scale (- / + at the bottom left, right-click resets, Help > Appearance,
or `/mmt scale 130`), kept per account and sent along with the profile sync. The Info window's scale is under Info Window > Look.

Names follow Team > Privacy (first name by default) in windows and chat messages;
the debug report keeps full names unless "Keep full names in debug logs" is off.

## Layer and phasing
- Layer (zoneUID of nearby NPCs) and phasing (`UnitPhaseReason`) are still shown in the
  Info window's mouseover details and in the debug report:
  0 Phased, 1 Sharded, 2 War Mode, 3 Chromie Time, 4 Timerunning, 5 Ruleset.
- Layer hops ("World refresh in N minutes", event SHARD_TRANSFER_IMMINENT) are accepted
  with `C_PlayerInteractionManager.ShardTransferConfirm()`.
  "Sharded" on the same layer: cross a zone border together, re-invite from the
  character whose shard you want to keep, or meet in a capital city.

## Item Compare data
Each client stores the team's equipped items (account-wide, so offline members are
shown with the age of their data). Only item strings are sent, never tooltips:
the core heartbeat carries a hash of your gear, a member with an outdated copy asks
once for a snapshot, and gear changes send only the changed slots.
The key can also be set in Esc > Options > Keybindings > MMT (Manage My Team) > Item Compare.

## Quest Tracker data
Every client keeps the team's quest logs (quest ID, level, zone, title, objective
progress). The heartbeat carries a hash (qt=), an outdated copy is requested once
(QTREQ, answered in chunks QTS), and changes send only the changed quests (QTD).
Team abandon is QTAB:<questID>.

## Commands
- Minimap button (Profiles > "Show Minimap button", per account): left-click opens the settings, right-click shows / hides the Info window, drag moves it.
- `/mmt` settings, `/mmt info` (or `/mmt xp`) toggle Info window, `/mmt info arrange` drag its pieces and rows, `/mmt trade` refill open trade,
  `/mmt sync` send the core settings to the team, `/mmt sync <module>` only that module's settings, `/mmt sync modules` only which modules are on or off, `/mmt modules` installed
  modules, `/mmt scale <percent>` settings window size, `/mmt leader [name]` FTL leader (this character or the named one), `/jamba-team iammaster all` same as `/mmt leader` (only when Jamba isn't loaded, for old Jamba macros), `/mmt help` help page, `/mmt reset` reset profile.

## Team communication
- All messages go through one send queue in the core with three priorities (alerts such
  as follow and layer hop first, then normal messages, large transfers last). It keeps to
  the game's limit of about 10 messages per addon prefix and then 1 per second on group
  and guild channels, caps the data rate (800 bytes/s; Team > "Faster sending": 1200) and
  sends throttled messages again.
- During instance boss fights the game blocks addon messages (AddOnMessageLockdown).
  The queue then holds every message and sends it when the fight is over; alerts older
  than 60 seconds are dropped. So during a boss fight team messages (follow, loot, kill
  sharing, quest progress) arrive only afterwards; key presses and ISBoxer are not
  affected. The debug report shows how often and how long.
- Large transfers (settings sync, Item Compare and Quest Tracker snapshots) use their own
  prefix "MMTB", so they never delay the normal messages, and outside instances they go
  by whisper to each team member (whispers aren't throttled there).
- Team > "Use guild channel": one message on the guild channel reaches every team member
  in your guild, grouped or not. A member counts only when both clients have the option
  on in the same guild (each client sends its guild in the heartbeat, checked with every
  heartbeat and roster update) and the guild roster shows them online. Everybody else
  (no guild, another guild, option off there) gets party/raid when grouped, else a
  whisper. It can only be switched on in a guild, and is switched off (with a chat note)
  at login when the character isn't in one any more.
  Large transfers use it too when that is faster: a settings sync goes once on the guild
  channel instead of once per recipient by whisper (from 2 recipients in the guild, when
  the estimate is lower), other large data from 3 online team members in the guild on.
- Large transfers on the guild or group channel are spread over four prefixes ("MMTB" to
  "MMTB4"): the game's allowance of 1 message per second counts per prefix, so they go up
  to four times as fast (the data-rate cap still applies).
- Settings syncs are compressed (Deflate, then Base64) when the client has
  `C_EncodingUtil`; the debug report shows `compress=true` then.
- Modules: `MMT.SendToTeam(msg, onlyOnline, prio)`, `MMT.SendAddon(msg, channel, target, prio)`,
  `MMT.SendLong(text[, target])` for texts of any size (Help > Team communication).
- Leader tag (FTL): `MMT.SendToLeader(msg[, prio])` reaches only the FTL leader (whispered
  to the leader if known and online, otherwise sent to the team with the tag). Scope
  `"FOLLOWERS"` as 5th argument of `SendToTeam` (4th of `SendLong`) reaches everybody but
  the leader. Each receiving client checks against the leader it knows and drops what
  isn't meant for it; modules get the scope as 4th argument of `TEAM_MESSAGE`.
  `MMT.SendAlert(msg)` sends to the leader first and then to everybody else (leader tag,
  highest priority); MMT uses it for follow, crowd control and layer hop. Clients
  older than 0.8.8 don't know the tag and would pass such messages on to every module.
- All clients need MMT 0.8.4 or later for large transfers (older versions don't listen
  on "MMTB").

## Character names
Characters on WoW: Forever have a first and a last name. MMT keeps two rules:
- **Internally, always the full name.** Team keys ("First-Last"), messages between the
  clients, whispers, invites and unit lookups use the real first and last name, so
  every feature finds the right character.
- **Everything you see follows Team > Privacy** (first name by default, or last name,
  full name, "Druid 1", "Slot 1"): windows, settings pages, tooltips, MMT's chat lines
  and raid warnings. With "Hide names outside MMT too" also chat, unit frames,
  nameplates, tooltips and other addons' frames.
- **Exception: macros.** `{FTL}` macros contain the real name, because the game needs it
  to find the character.

For modules: show names with `MMT.ShownName(key)` (`MMT.FirstName` and
`MMT.FullDisplay` do the same); use `MMT.RealName(key)` / `MMT.RealFirst(key)` /
`MMT.RealLast(key)` only where the game needs the real name. Never put a real name
into text the player sees.

## Two accounts = two separate teams
Every account keeps its own saved settings, so the team must exist on each client:
group up and press *Add group* on every client, or add the team once and send it
with `/mmt sync` (accept the popup on the others).

## Debugging (also on /mmt > Help)
1. `/mmt debug` switches the debug log on (again to switch off).
2. `/mmt debug clear`, then add your characters, run `/mmt ping` and open a trade.
3. `/mmt debug dump` opens a report (names, group, layer, phase reasons, team, trade,
   log). *Select all*, Ctrl+C, paste it to Claude.
- `/mmt ping` whispers every team member with three spellings of the name.
- `/mmt debug name First Last` shows how a typed name is understood.
- `/mmt debug talents` lists what the game offers to view talents (Info window Ctrl-click).
- `/mmt debug chat` prints the log lines live into chat.

## Logo
The MMT logo is in [`media/`](media): profile images (`mmt-logo.png` dark, `mmt-logo-light.png` light,
512×512), the GitHub social preview (`mmt-banner.png`, 1280×640) and the mark as SVG
(`mmt-mark.svg`). In the game it shows in the settings window and the AddOns list
(`MMT/Media`).

## License
GNU General Public License v3.0, see [LICENSE](LICENSE).
The default flight times (MMT/FlightTimes.lua) come from InFlight, MIT License,
Copyright (c) 2009-2024 TotalPackage, 2022 Deranjata, 2025-2026 LudiusMaximus.
The built-in NPC names (MMT/NpcNames.lua) come from the Forever NPC data of QuestieDB
(github.com/Questie/QuestieDB, commits 5a68449 and 3bd0486), names and levels only, copied under the GPLv3 terms the
Questie team allows; thanks to the Questie team and its contributors.
Summon Me (MMT/Next/Summon*.lua) speaks the protocol of Wuber 4.2.0 by Anita Lift (github.com/WuberAddon/wuber,
GPL-3.0-only); its list of places and the way a driver's packed list is read come from there.
