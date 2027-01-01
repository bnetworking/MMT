# MMT next: design guide

How the new settings window (`/mmtnext`) is built, for MMT itself and for module authors.
Use these names and building blocks so every section looks and works the same.

`/mmtnext kit` shows all building blocks in the game, with example values.

The window is still in the works. The old settings window (`/mmt`) stays as it is, so a
module keeps its `M.Page` there until the new window replaces it.

## Names

| Name | What it is |
|---|---|
| **Section** | An entry in the main navigation on the left, e.g. "My Team" |
| **Panel** | The rest of the window, right of the sections. Everything is shown and set here |
| **Headline row** | First row of the panel. Left: the name of the section, in gold. Top right corner: "Sync to Team" and "Search settings" |
| **Tabs** | The row below the headline. Switches between topics of the same section |
| **Tab description** | Optional. One short row below the tabs that says what the tab is for |
| **Data tile** | A small tile with one key figure and a short text below it, e.g. "Total Gold" on the Dashboard |
| **Group tile** | A framed tile with an icon, a title and the settings or information that belong together |
| **Option** | One setting. Always one row |

## Panel

1. Headline row
2. Tabs
3. Tab description, if the tab needs one
4. Content: group tiles, tables, lists

- A section combines related things, so most sections have several tabs.
- Where a module goes: settings for one topic are a tab in the section they belong to
  (`AddTab`). A module with several topics of its own gets a section with tabs under MODULES
  (`AddSection`). `before = "alerts"` puts a section of MMT's own above that one.
- A tab has room for 799 x 585 pixels. More than that: another tab, or a scrolling area.
- The headline is gold. Tab titles, group titles and values follow the rules under Colors.
- "Sync to Team" sends the settings of the open tab. It is hidden when a tab has nothing to
  send. Never put a sync button into the content.
- The search finds every option by its label and its tooltip. Nothing to do for that, but
  write labels people would search for.

## Options

**One option, one row.** What belongs to a setting is in the same row:

```
[x] Label ........................ ---|------ [ 12 ]
[x] Label .................................... [ 12 ]
[x] Label ......................... [ Leader      v ]
    Label ........................ ---|------ [ 12 ]
[x] Label ........................ [12] g [50] s [0] c
    Label .................................. [ Button ]
```

- **Checkbox with a number**: the number is an input box in the same row. Add the small
  slider before it when people try out values (size, opacity). Leave the slider out when
  they know the number (item level, gold).
- **Slider and input box** always come together and show the same value. Changing one
  changes the other. There is no slider without an input box.
- **Checkbox with a drop-down**: the drop-down is in the same row.
- **The value also matters while the checkbox is off**: two rows. In one row the value would
  be greyed out.
- **Several of a longer list** (roles, characters): one drop-down with several choices
  (`multi`), not a row of checkboxes.
- **Two checkboxes for one thing**, or a number with a special value like "0 = never": show it
  as checkbox and number. How it is saved can stay as it is (`get` / `set` translate).
- **Input box**: Enter or a click elsewhere takes the number, Esc drops it. Numbers outside
  the range become the lowest / highest one allowed.
- **Checkbox off**: the value in its row is greyed out.
- **Main switch off**: every setting that depends on it is greyed out and can't be changed.
  Switched on again, all of them are back with their old values. Greyed out settings are
  never hidden. Options that depend on one of several checkboxes are moved in a little below it.
- **Why is it greyed out?** When the reason isn't right above, say it: `when` and `Depends`
  can return it as second value, the tooltip shows it.
- **Label**: short, no full stop. The unit goes into the label: "Warn after (seconds)".
- **Tooltip**: what the option does and when it matters. Long explanations go here.
- **Note**: grey text in the tile, only for what everybody has to know.
- **Status text**: how things are right now ("Now: Master Looter", "3 items on the list").
  It isn't a setting and redraws on its own.
- **One setting, one place.** Another tab that needs it mentions it in a status text.

## Group tiles

- Two next to each other is the default. Full width for lists and tables, three for short
  groups.
- The columns of a tab end at the same height (`Kit.Stack` does that).
- One topic per tile. A main switch is the first option of its tile. A second, smaller topic
  that belongs to the first gets a heading inside the tile.

## Lists and tables

- Contents that don't fit scroll with the mouse wheel. While there is more, an arrow shows
  in the middle of the top or bottom edge. A click on it scrolls too.
- Never cut contents off without an arrow or a "+ 5 more".
- Rows made up of others fold open (+ / -).
- An empty list says so, and says how to fill it.

## Colors

| Use | Color |
|---|---|
| Headline of a section | Gold `1, 0.82, 0` (`Kit.GOLD`) |
| Group titles, table headings, values, the line below the open tab | Blue `0.31, 0.70, 1` (`Kit.ACCENT`) |
| Descriptions and notes | Grey `0.6, 0.6, 0.6` (`Kit.MUTED`) |
| Good / earned, low / soon, bad / spent | Green, yellow, red |

Color never is the only hint: the number or text says it too.

## Character names

Shown names follow the privacy setting: `MMT.ShownName(key)`. Full names are for the game
and for messages between clients only (see CreateModules.md).

## Adding a tab

Call `AddTab` while the module loads. The tab is built when it is opened or searched.

```lua
local MMT = MMT
local M = MMT.NewModule({ name = "Example", title = "Example", sync = true,
    defaults = { sparkle = true, size = 100, keepFree = true, free = 2, who = "LEADER" } })

local Kit = MMT.Next and MMT.Next.Kit
if Kit then
    local function DB() return M.db end

    MMT.Next.AddTab("team", {
        key = "example",                 -- unique within the section
        title = "Example",
        desc = "What this tab is for, in one row.",
        sync = M,                        -- "Sync to Team" sends this module's settings
        build = function(body)
            local w = Kit.TileW(2)       -- two tiles next to each other

            -- left: a number and a drop-down in the row of their checkbox
            local left, col = Kit.GroupTile(body, { title = "Bags", icon = "Interface\\Icons\\INV_Misc_Bag_08", w = w })
            local get, set = Kit.Bind(DB, "keepFree")
            local nget, nset = Kit.Bind(DB, "free")
            col:Option({ label = "Keep free bag slots", tip = "Stops looting at this many free slots.",
                get = get, set = set, number = { get = nget, set = nset, min = 0, max = 20 } })

            -- right: a main switch, everything below depends on it
            local right, r = Kit.GroupTile(body, { title = "Sparkles", icon = "Interface\\Icons\\INV_Misc_Herb_10",
                x = Kit.TileX(2, 2), w = w })
            local on, setOn = Kit.Bind(DB, "sparkle")
            r:Check("Show sparkles", on, setOn)
            r:Depends(on)
            local sget, sset = Kit.Bind(DB, "size")
            r:Option({ label = "Size (%)", number = { get = sget, set = sset, min = 50, max = 200, step = 5 } })
            local wget, wset = Kit.Bind(DB, "who")
            r:Option({ label = "Shown to", choice = { get = wget, set = wset,
                list = { { value = "LEADER", text = "Leader" }, { value = "TEAM", text = "Whole team" } } } })
            r:Depends()                  -- ends it

            Kit.Stack({ { left }, { right } })   -- heights: the columns end together
        end,
    })
end
```

Sections: `stats` ("Statistics & Data"), `team`, `automations`, `trade`, `alerts`, `ftl`, `profiles`, `help`.

A section of the module's own, under MODULES:

```lua
MMT.Next.AddSection({ key = "example", title = "Example", module = M, tabs = {
    { key = "bags", title = "Bags", desc = "...", build = BagsTab },
    { key = "look", title = "Look", desc = "...", build = LookTab },
} })
```

`module = M` does three things: the section shows "off" in the navigation while the module is
off, its tabs are covered with a "Switch on" button then, and "Sync to Team" sends the
module's settings. A single tab takes `module = M` too. `sync = false` on a tab: nothing to
send there.

`MMT_LootDistribution/SettingsNext.lua` is a complete section with five tabs.

Inside `build(body)`:

- `body.OnRefresh = function() ... end` runs on every redraw, e.g. to tidy up lists.
- `body.Redraw()` redraws the tab if it is seen. For game events:
  `M:On("PARTY_LOOT_METHOD_CHANGED", body.Redraw)`.
- `figures = true` in the tab's definition: it has no settings, the search leaves it out.
- `MMT.Next.Open(section, tab)` opens the window on a tab, e.g. from a button elsewhere.
- `MMT.Next.Views(body, { { key, text }, ... }, get, set, title, tip)`: small buttons at the top
  left that switch between two or three views of the same tab. Use them instead of a drop-down
  for that; drop-downs are for filters and longer lists.
- `MMT.Next.LootTable(panel, left, opts)`: the window with an NPC's loot table (see
  `Dashboard.lua`).
- `MMT.Next.Window()` is the window, for side windows that open next to it.

## Adding a Dashboard tile

A module can add a data tile with its own panel to the Dashboard. The tile is listed in the
menu behind the cogwheel, where the user switches it on and picks its place. It starts
switched off, because the Dashboard shows at most five tiles.

```lua
if MMT.Next and MMT.Next.AddTile then
    MMT.Next.AddTile({
        key = "example",                 -- unique; start it with your module's name
        label = "Things found",          -- below the figure and in the cogwheel menu
        module = M,                      -- a dash while the module is off
        fill = function(tile)            -- the key figure
            tile:Value(M.count or 0, { 1, 1, 1 })      -- text, color, icon (the last two are optional)
            tile.tip = function(tt)
                tt:SetText("Things found", 1, 1, 1)
                tt:AddLine("What the figure means.", 0.9, 0.9, 0.9, true)
            end
        end,
        filters = true,                  -- the character and date filters above the panel
        panel = function(body)           -- built when the tile is first clicked
            local list = MMT.Next.Table(body, body:GetWidth(), { { "Character", 0 }, { "Found", 300 } }, 15, true, true)
            list:SetPoint("TOPLEFT")
            body.OnRefresh = function()
                local match, range = MMT.Next.FilterMatcher(), MMT.Next.FilterRange()
                local rows = {}
                for key, n in pairs(M:FoundBetween(range.from, range.before)) do   -- your own function
                    if match(key) then rows[#rows + 1] = { MMT.ShownName(key), n, sort = { MMT.ShownName(key), n } } end
                end
                list:Fill(rows, "Nothing found in this period.")
            end
        end,
    })
end
-- when the figure changes:
if MMT.Next and MMT.Next.RefreshDashboard then MMT.Next.RefreshDashboard() end
```

| Field | |
|---|---|
| `key`, `label`, `fill` | Required. `AddTile` returns false if one is missing or the key is taken |
| `module` | Your module. While it is off, the tile shows a dash and the panel a "Switch on" button |
| `panel` | `panel(body)`, like `build(body)` of a tab: `Kit` blocks, `body.OnRefresh`, `body.Redraw()`. Left out: the tile has no details |
| `filters` | `true`: the character and date filters. `FilterMatcher()` returns a function that takes a character's full name (and, if you have it, the account's id). `FilterRange()` returns `from` and `before` as times; `before` is nil for the current session |
| `quick` | `{ { label, get, set, tip }, ... }`: checkboxes behind a "Quick Settings" button |

- The panel has room for 799 x 545 pixels, 799 x 513 with filters or Quick Settings.
- `fill` and `body.OnRefresh` also run every 30 seconds while the Dashboard is open. Only
  show figures there that are ready; don't collect them.
- One figure per tile, and a label of about 20 characters.

## Building blocks (`MMT.Next.Kit`)

| Block | |
|---|---|
| `Kit.Bind(where, key, after)` | `get, set` of one setting; `where()` returns the settings table. `after(value)`, optional: what else has to happen on a change |
| `Kit.Option(parent, width, o)` | One option row (fields below) |
| `Kit.GroupTile(parent, g)` | `g = { title, icon, x, y, w, h }`; returns the tile and its column. `tile:Fit()` sets the height by the content |
| `Kit.Stack({ { left1, left2 }, { right } })` | Call it last: heights of all tiles, and the tiles of a column below each other. Returns the height used |
| `Kit.TileW(n)`, `Kit.TileX(i, n)` | Width of a tile, and x of the i-th, with n next to each other |
| `Kit.Column(parent, x, y, width)` | Blocks below each other: `Option`, `Check(label, get, set, tip)`, `Note(text)`, `Status(fn, lines)`, `Header(text)`, `Button(text, onClick, tip, width)`, `Space(h)`, `Add(frame, height)`, `Depends(fn, indent)` |
| `Depends(fn, indent)` | Everything added after it is greyed out while `fn()` is false. `indent = true` moves it in. They nest; `Depends()` ends the last one |
| `Kit.Number(parent, n)`, `Kit.Money(parent, m)` | Only the number (slider and input box) or the money boxes, for a row of your own |
| `Kit.Scroll(parent, w, h)` | A scrolling area with arrows; returns `view, scroll`. Fill `view`, then `scroll:SetContentHeight(h)` |
| `Kit.List(parent, width, rows, rowHeight, makeRow, fillRow)` | A list of equal rows with arrows; `list:Render(entries)` |
| `Kit.WIDTH`, `Kit.HEIGHT` | Room of a tab with a description (799 x 585) |
| `Kit.GAP`, `Kit.PAD`, `Kit.ROW` | Between tiles, inside a tile, height of an option row |
| `MMT.Next.DataTile(parent, label)` | A data tile: `tile:Value(text, color, icon)`; five fill a row |
| `MMT.Next.Table(parent, width, columns, maxRows, sortable, scroll)` | A table with headings, sorting and rows that fold open. Loads after `Kit`, so use it inside `build` |

Fields of an option:

| Field | |
|---|---|
| `label`, `tip` | Text of the row and its tooltip (a text, or a function that returns one) |
| `get`, `set` | The checkbox. Left out: a row with only a label |
| `number` | `{ get, set, min, max, step = 1, slider = true, fmt }` |
| `choice` | `{ get, set, list, width = 150 }`; `list` = `{ { value, text }, ... }` or a function |
| `multi` | `{ list, isOn(value), toggle(value), width }`: a drop-down with several choices |
| `color` | `{ get, set }` with `{ r, g, b }` |
| `money` | `{ get, set }` in copper |
| `key` | Name of a key binding, e.g. `"MMT_DEJUNK"` |
| `button` | `{ text, onClick, width = 120 }` |
| `when` | A function; the row is greyed out while it returns false. Second value: why |

An option has one value (`number`, `choice`, ...), not several. The row's parts are
`row.left` and `row.value`, e.g. for a tooltip of your own. All blocks redraw on their
own when a setting or the profile changes. After changing settings from your own code, call
`MMT.Refresh()`.

## Migrating a page from the old window

The old page and the new tabs work side by side on the same settings. So a module can migrate
at any time, and nothing is lost if something is still missing.

### Rules

- Leave the old page (`M.Page`) as it is. Put the new one into a file of its own,
  `SettingsNext.lua`, after the old one in the TOC.
- Same settings, same keys, same defaults. Nothing is converted or renamed in the saved data.
- Don't change what a setting does. Only where it is and how it looks.
- Start the file so it does nothing with an older core:

```lua
local Next = MMT.Next
local Kit = Next and Next.Kit
if not (Kit and Kit.Stack) then return end
```

### Steps

1. **List the settings.** Every `M.db` key of the old page, plus buttons, lists and texts that
   show a state.
2. **Choose the place**: a tab in an existing section, or a section of its own (see Panel).
3. **Tabs.** Old sub tabs become tabs. A page without sub tabs that needs more than 585 pixels
   is split by topic.
4. **Tiles.** Old tiles become group tiles with the same title and icon. Old headers become a
   heading, or a tile of their own when the topic is a different one.
5. **Options.** Replace each widget by the table below. Then look for rows that belong
   together: a checkbox and the number or drop-down below it become one row.
6. **Dependencies.** Whatever has no effect while another option is off gets `Depends` or
   `when`. Check in the code what the setting really does, the old page may not show it.
7. **Texts.** The intro line of the old page becomes the tab description, in one row. Shorten
   labels to one line; what doesn't fit goes into the tooltip. Correct "above", "below" and
   names of other options in the tooltips.
8. **Heights.** End every tab with `Kit.Stack`. No fixed heights.
9. **Check** with the list below.

### What becomes what

| Old | New |
|---|---|
| Page 698 x 564, tiles 344 wide | Tab 799 x 585, tiles 394 wide (`Kit.TileW(2)`). No fixed numbers, use `Kit` |
| `H.Intro` | `desc` of the tab |
| `H.TabStrip` | `tabs` of the section |
| `H.Tile(page, x, y, w, h, title, icon)` | `Kit.GroupTile(body, { title, icon, x, w })` |
| `UI.Check`, `col:Check` | `col:Check` or `col:Option` |
| `col:Slider` | `col:Option` with `number` |
| Drop-down with fixed numbers (5, 15, 30 seconds) | `number` |
| `col:Cycle`, `col:Dropdown` | `col:Option` with `choice` |
| Several checkboxes made from a list | `multi` |
| `col:Color` | `color` |
| `UI.KeyBind` | `key` |
| Gold / silver / copper boxes | `money` |
| `col:Button` | `button` in a row with a label |
| `col:Header` | `col:Header` |
| `col:Note` with fixed text | `col:Note`, or into a tooltip |
| `col:Note("")` filled in `OnRefresh` | `col:Status(fn)` |
| `H.Mark`, `H.After`, `H.Depend`, `SetAlpha(0.4)` | `Depends`, `when` |
| `page.OnRefresh` with `widget.Refresh()` | Not needed. Only for tidying up: `body.OnRefresh` |
| `page:GetParent()` as window | `MMT.Next.Window()` |
| `m:SyncButton(frame)`, `H.SYNC_RESERVE` | Not needed (`module = M`) |

### Checklist

- [ ] Every setting of the old page is there. From the module's folder:

```
diff <(grep -oE 'M\.db\.\w+|"\w+"' Settings.lua | tr -d '"' | sed 's/M.db.//' | sort -u) \
     <(grep -oE 'M\.db\.\w+|"\w+"' SettingsNext.lua | tr -d '"' | sed 's/M.db.//' | sort -u)
```

  Lines with `<` are only in the old file: each has to be a text, not a setting.
- [ ] A change in the old window shows in the new one, and the other way round.
- [ ] Every main switch, off and on.
- [ ] The tab fits (`Kit.Stack` returns 585 or less), no label is cut off.
- [ ] Module switched off: the section says so, "Switch on" works.
- [ ] The search finds the options and opens the right tab.
- [ ] "Sync to Team" sends the right settings.
- [ ] Names shown with `MMT.ShownName`.

## Still open

Not decided or not built yet. Ask before you build your own version of one of these.

- **Text input** as an option (names, keywords, macro texts).
- **Lists people edit**: adding, removing, sorting by dragging, dropping items in.
- **Side windows** (editors, item lists): size, place and look.
- **Live preview** for looks: fonts, sizes, positions.
- **Settings per character or client**, and settings that need a `/reload`: how to mark them.
- **Defaults**: a way to reset a tab or a single option.
- **Many entries**: the navigation has room for about 12 modules and doesn't scroll yet, nor
  does the tab row.
- **Modules not loaded** at login have no section. There is no page to manage modules yet.
- **Which topics go into which section**, once the sections are combined.
