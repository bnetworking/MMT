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

- A section combines related things, so most sections have several tabs. A module adds its
  settings as a tab to the section they belong to, not as a section of its own.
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
```

- **Checkbox with a number**: the number is an input box in the same row. Add the small
  slider before it when people try out values (size, opacity). Leave the slider out when
  they know the number (item level, gold).
- **Slider and input box** always come together and show the same value. Changing one
  changes the other. There is no slider without an input box.
- **Checkbox with a drop-down**: the drop-down is in the same row.
- **Input box**: Enter or a click elsewhere takes the number, Esc drops it. Numbers outside
  the range become the lowest / highest one allowed.
- **Checkbox off**: the value in its row is greyed out.
- **Main switch off**: every setting that depends on it is greyed out and can't be changed.
  Switched on again, all of them are back with their old values. Greyed out settings are
  never hidden.
- **Label**: short, no full stop. The unit goes into the label: "Warn after (seconds)".
- **Tooltip**: what the option does and when it matters. A **note** in the tile only for what
  everybody has to know.

## Group tiles

- Two next to each other is the default. Full width for lists and tables, three for short
  groups.
- Tiles next to each other have the same height.
- One topic per tile. A main switch is the first option of its tile.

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

            local h = math.max(left:Fit(), right:Fit())
            left:Fit(h) right:Fit(h)     -- the same height
        end,
    })
end
```

Sections: `team`, `automations`, `trade`, `alerts`, `ftl`, `profiles`, `help`.

## Building blocks (`MMT.Next.Kit`)

| Block | |
|---|---|
| `Kit.Bind(where, key)` | `get, set` of one setting; `where()` returns the settings table |
| `Kit.Option(parent, width, o)` | One option row (fields below) |
| `Kit.GroupTile(parent, g)` | `g = { title, icon, x, y, w, h }`; returns the tile and its column. `tile:Fit(least)` sets the height by the content |
| `Kit.TileW(n)`, `Kit.TileX(i, n)` | Width of a tile, and x of the i-th, with n next to each other |
| `Kit.Column(parent, x, y, width)` | Blocks below each other: `Option`, `Check(label, get, set, tip)`, `Note(text)`, `Button(text, onClick, tip, width)`, `Space(h)`, `Add(frame, height)`, `Depends(fn)` |
| `Kit.Number(parent, n)` | Only the number (slider and input box), e.g. for a row of your own |
| `Kit.Scroll(parent, w, h)` | A scrolling area with arrows; returns `view, scroll`. Fill `view`, then `scroll:SetContentHeight(h)` |
| `Kit.List(parent, width, rows, rowHeight, makeRow, fillRow)` | A list of equal rows with arrows; `list:Render(entries)` |
| `Kit.WIDTH`, `Kit.HEIGHT` | Room of a tab with a description (799 x 585) |
| `Kit.GAP`, `Kit.PAD`, `Kit.ROW` | Between tiles, inside a tile, height of an option row |
| `MMT.Next.DataTile(parent, label)` | A data tile: `tile:Value(text, color, icon)`; five fill a row |
| `MMT.Next.Table(parent, width, columns, maxRows, sortable, scroll)` | A table with headings, sorting and rows that fold open. Loads after `Kit`, so use it inside `build` |

Fields of an option:

| Field | |
|---|---|
| `label`, `tip` | Text of the row and its tooltip |
| `get`, `set` | The checkbox. Left out: a row with only a label |
| `number` | `{ get, set, min, max, step = 1, slider = true, fmt }` |
| `choice` | `{ get, set, list, width = 150 }`; `list` = `{ { value, text }, ... }` or a function |
| `color` | `{ get, set }` with `{ r, g, b }` |
| `when` | A function; the row is greyed out while it returns false |

An option has one of `number`, `choice` or `color`, not several. All blocks redraw on their
own when a setting or the profile changes. After changing settings from your own code, call
`MMT.Refresh()`.
