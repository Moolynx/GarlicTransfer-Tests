# Editor Guide

This is the guide for making an **editor**: a single file that tells GarlicTransfer what can be changed in the saves of one game. The app reads it the way Excel reads a workbook. The app stays the same, and a new game only needs a new file.

It is written for everybody who makes an editor, people and AI assistants alike. Read it completely before you make or change one.

This is **Format 1**. Fields can be added to it later, and an older version of the app ignores them. An editor never brings a format of its own.

## Contents

1. [The Idea](#the-idea)
2. [Rules That Always Apply](#rules-that-always-apply)
3. [One File for Each Game](#one-file-for-each-game)
4. [The Smallest Editor](#the-smallest-editor)
5. [The Parts of an Editor](#the-parts-of-an-editor)
6. [Finding a Value](#finding-a-value)
7. [Controls](#controls)
8. [Lists](#lists)
9. [Compressed Saves and Checksums](#compressed-saves-and-checksums)
10. [Different Versions of a Game](#different-versions-of-a-game)
11. [Scripts](#scripts)
12. [What the App Does](#what-the-app-does)
13. [How to Make an Editor](#how-to-make-an-editor)
14. [A Complete Example](#a-complete-example)
15. [An Example with a Script](#an-example-with-a-script)
16. [Checklist](#checklist)
17. [Test Tool](#test-tool)

## The Idea

- One file is one editor for one game.
- `editor` lists the controls: switches, numbers, drop-downs, lists and buttons. The app draws them, so every game looks the same.
- Each control says where its value is in the save.
- A game with a complicated save also has a `script`. It finds and stores the values. The app still draws the page.

Use the simplest way that works:

| The save | What the editor needs |
|---|---|
| Values at fixed places | `offset` |
| Values that move, but follow a known pattern | `find` |
| Compressed or encrypted as a whole, with a known key | `layers` |
| JSON text | `path` |
| Compressed in blocks, nested records with sizes, or entries of different lengths | `script` |

## Rules That Always Apply

1. **Never guess.** A control is only added when its place has been proven with real saves. If something is unclear, ask for another save or leave it out.
2. **Warn first, refuse last.** A save is only refused when it cannot be read or written safely, such as a file of another kind or one that is incomplete. For everything else there are warnings, and the player decides. The original always stays.
3. **Keep every other byte.** A change touches its own value and what depends on it, such as sizes and checksums. Nothing else.
4. **Any value the save can hold.** `min` and `max` are the lowest and highest value that fits in the save. If the game itself allows less, `game` says so, and the app warns above and below it. The player decides. A value that does not fit in the save would turn into another number, so it cannot be entered.
5. **Nothing private.** No saves, account IDs, user names or keys of a person in the file. Examples use made-up bytes.
6. **Say what is proven.** `beta` until somebody has loaded the changed save in the game. Only then `tested`.
7. **An ID never changes.** Names and texts can.

## One File for Each Game

`PPSA00001 Example Quest.js`

- The name begins with a game ID of the game, then a space and the name in Title Case, without `:` `/` `?` `*` `"` `<` `>` `|`.
- **One game ID is enough.** The app knows the IDs of the other regions and finds the file for all of them. The layout of the save is checked separately.
- It is a JavaScript module in UTF-8. It has `export const editor` and, only if needed, `export const script`. It imports nothing.
- All editors are in the folder `Editors` of [GarlicTransfer](https://github.com/Moolynx/GarlicTransfer). To add a game, put the file there. Nothing else has to be changed.

## The Smallest Editor

One game, one file, one value:

```js
export const editor = {
  format: 1,
  name: "Example Quest",
  version: "1.0",
  status: "beta",
  files: [
    { id: "slot", match: "slot*.sav",
      check: [{ offset: 0, is: "45 58 51 53" }, { size: [416, 416] }] },
  ],
  groups: [
    {
      name: "Money", icon: "coin",
      controls: [
        { id: "gold", name: "Gold", kind: "number", min: 0, max: 999999,
          at: { offset: "0x10", type: "u32" } },
      ],
    },
  ],
};
```

## The Parts of an Editor

### Top Level

| Field | Required | Meaning |
|---|---|---|
| `format` | Yes | Always `1` |
| `name` | Yes | Name of the game |
| `version` | Yes | A text such as `"1.0"`. It goes up with every change of the file, and the page of the editor shows it |
| `status` | Yes | `tested` or `beta` |
| `files` | Yes | The files in a save that this editor can change |
| `groups` | Yes | The controls, in the order they are shown |
| `lists` | No | Names for drop-downs, flags and tables |
| `filters` | No | Tick boxes that show or hide entries. See [Filters](#filters) |
| `stats` | No | Values by which entries can be sorted. See [Lists](#lists) |

`editor` holds only values: no functions and nothing that is calculated. Comments are welcome and are never shown.

### Files

A game can have several saves, and each save can have several files. Files that fit one of these entries open with the controls, all others in **Advanced**.

| Field | Required | Meaning |
|---|---|---|
| `id` | Yes | Used by groups |
| `match` | Yes | File name. `*` stands for any characters, `?` for one |
| `name` | No | Shown when the save has no name of its own |
| `script` | No | `true` when the `script` opens this file |
| `layout` | No | `bytes` (default) or `json` |
| `big` | No | `true` when numbers are stored big endian. Default is little endian |
| `layers` | No | How to unpack the file. See [Compressed Saves and Checksums](#compressed-saves-and-checksums) |
| `checksums` | No | What has to be calculated again after a change |
| `check` | Yes | What must be true. If not, the file opens in **Advanced** |
| `known` | No | Checks for the versions of the game that were tried. If they are not true, the app opens the save and warns first |
| `summary` | No | What the list of saves shows for this file. See [Summary of a File](#summary-of-a-file) |
| `versions`, `otherwise` | No | See [Different Versions of a Game](#different-versions-of-a-game) |

### Checks

All of them must be true.

| Check | Example |
|---|---|
| These bytes are here | `{ offset: 0, is: "45 58 51 53" }` |
| This value is one of these | `{ offset: 8, type: "u32", in: [3, 4] }` |
| The file has this size | `{ size: [4096, 8192] }`, smallest and largest |
| This text or pattern exists | `{ find: "text:PlayerData" }` |
| This path exists, for `json` | `{ path: "player.gold" }` |

Use `check` for the kind of file and its size, so that a shortened file is refused. Use `known` for the version. A script can check more in its own `check`.

Try `known` with a save of another version, or with one whose version you changed by hand. A short text is easily part of a longer one: `Version="10506"` is also found in `NewVersion="10506"`. Take the character before it along.

### Summary of a File

A save can hold 59 files with names such as `autosave171.whs`. The summary says what the player knows them by, like the **Load** menu of the game:

```js
summary: { name: "quest", detail: ["played", "region"], order: "save-number" }
```

| Field | Required | Meaning |
|---|---|---|
| `name` | Yes | The main line, such as the quest or the place |
| `detail` | No | The second line, such as the play time. Several are joined by commas |
| `order` | No | A number that is higher in a newer file. The newest is shown first |
| `saved` | No | When the player saved, as `2026-12-31T09:49` or as a number, the seconds since 1970 in UTC (app 1.6.1). Used for the order if there is no `order` |

Each field names a control, also one of the kind `info`. The app has to open every file for this. If that takes long, write `summary: "script"`, and the script reads it from the beginning of the file:

```js
summary(bytes, app) {
  return { name: "Wedding Crashers", detail: "17 h 12 min", saved: "2026-12-31T09:49", order: 171 };
}
```

It gets the content after all `layers`, and should not unpack the rest of the save. Aim for less than 10 milliseconds. Without a `summary`, the list shows the file name and its date.

### Two Kinds of Files

Some games keep the profile of the player in a file of its own beside the saves. Each kind of file gets an entry in `files`, and each group names its `file`. When the player opens the profile, the page only shows the groups for the profile.

```js
export const editor = {
  format: 1,
  name: "Example Quest III",
  version: "1.0",
  status: "beta",
  files: [
    { id: "save", match: "slot*.sav", name: "Save Slot",
      check: [{ offset: 0, is: "45 58 51 53" }, { size: [64, 64] }],
      known: [{ offset: 4, type: "u32", in: [3, 4] }] },
    { id: "profile", match: "profile.dat", name: "Profile",
      check: [{ offset: 0, is: "50 52 4F 46" }, { size: [32, 32] }] },
  ],
  groups: [
    { name: "Hero", icon: "person", file: "save", controls: [
      { id: "gold", name: "Gold", kind: "number", min: 0, max: 999999,
        at: { offset: 8, type: "u32" } },
    ] },
    { name: "Rewards", icon: "trophy", file: "profile", controls: [
      { id: "points", name: "Reward Points", kind: "number", min: 0, max: 500,
        at: { offset: 8, type: "u16" } },
    ] },
  ],
};
```

If both need a script, `app.file` says which one is open.

### Groups

| Field | Required | Meaning |
|---|---|---|
| `name` | Yes | In Title Case. Shown at the left |
| `controls` | Yes | At least one |
| `file` | No | `id` of the file. Default is the first one |
| `detail` | No | One line under the name |
| `when` | No | The group is only shown if this is true. See [Controls](#controls) |

Put the most used changes first, in a group called **Quick Changes**.

### Dividing a Page

The app draws the lines between the controls, chooses all sizes and adapts the page to narrow windows. An editor only says what belongs together:

```js
groups: [
  { name: "Stats", area: "Hero", icon: "person",
    help: "Values the game shows under Player. Food and potions still change them for a while.",
    sections: {
      "Attributes": { all: true, help: "The game adds 10 to every level during the prologue. These are the levels without it." },
    },
    controls: [
      { id: "gold", name: "Gold", kind: "number", section: "Money", … },
      { id: "strength", name: "Strength", kind: "number", section: "Attributes", game: [1, 30], … },
      { id: "speech", name: "Speech", kind: "number", section: "Attributes", game: [1, 30], … },
    ] },
  { name: "Map", area: "World", icon: "map", controls: [ … ] },
]
```

| Field | Where | Meaning |
|---|---|---|
| `area` | Group | Heading in the list of groups, such as **Hero** or **World**. It stands above this group and the next ones with the same `area` |
| `icon` | Group | The symbol in front of its name. Recommended for every group. See [Symbols](#symbols) |
| `section` | Control | Heading on the page, above this control and the next ones with the same `section`. Not for columns |
| `sections` | Group | More about its sections, by name: `help`, `note`, `untested`, `all` and `allName`. Only for sections that need it |
| `help` | Group, section, control | An explanation behind a small button. It can have several sentences, up to 400 characters |
| `untested` | Group, section, control | `true` for something nobody has tried in the game yet. See [Not Tested](#not-tested) |

- **Areas** help from about seven groups on. **Sections** help from about six controls on. A page with three controls needs none.
- The controls of a section, and the groups of an area, stand together. The same heading twice looks like a mistake.
- `detail` says in a few words what a control is. What takes longer goes into `help`, so that the page stays short.
- A table or `flags` has its own name as a heading and does not need a section.
- There are no fields for places, spacing, fonts, colours or pictures. They would only fit the screen of the person who made the editor.

### Symbols

An `icon` for every group is recommended, because players find a group faster with it. **Which symbol goes with which group is up to the editor.** These are only ideas:

| Group | Ideas |
|---|---|
| Quick Changes | `bolt`, `magic` |
| Stats, the hero | `person`, `heart`, `chart` |
| Skills, perks | `star`, `book` |
| Items | `bag`, `key` |
| Weapons, armour | `fight`, `target`, `shield`, `shirt` |
| Money, resources | `coin`, `gem`, `tools` |
| Recipes, potions, food | `flask`, `food`, `leaf` |
| Animals, vehicles | `horse`, `paw`, `car`, `ship` |
| Map, places | `map`, `world`, `home` |
| Quests, trophies | `flag`, `trophy` |
| Other people | `people` |
| This Save | `save`, `clock` |

- A symbol that suits the game is better than one from this table. The same one can also stand at two groups.
- If only some groups have a symbol, the others have an empty space in front of their name.
- If a good one is missing, name it in the report under **What Did Not Fit the Format**, so that the app can get it.

All symbols: `bag`, `bolt`, `book`, `car`, `chart`, `clock`, `coin`, `fight`, `fire`, `flag`, `flask`, `food`, `gem`, `heart`, `home`, `horse`, `key`, `leaf`, `lock`, `magic`, `map`, `music`, `paw`, `people`, `person`, `save`, `settings`, `shield`, `ship`, `shirt`, `star`, `target`, `tools`, `trophy`, `world`.

### Max All

`all: true` adds a **Max All** button that sets several numbers to their highest value with one tap. It can be on:

- a section, in `sections`: all numbers in it
- a number that is a column of a table: this column in all rows that are shown

- **It is never there automatically,** because higher is not always better. Weight, hunger, a wanted level or the number of a save must not go to their highest value.
- It goes to the limit of the game and never past it. So every number it changes needs `game`, `tried` or `limits: "script"`.
- It counts as one change, and what is grey or hidden by a filter stays as it is.
- To mix numbers with switches and lists, use an [action](#kinds) instead.
- **The button says what goes up.** **Max All** alone is not clear when there are other values beside it that it does not change. In a list of weapons, for example, it raises the level, but not the quality. Give the button a name with `allName`, beside `all`:

```js
{ id: "level", name: "Level", kind: "number", all: true, allName: "Max Level", … }
```

- A column always gets an `allName`. A section only needs one if its heading does not say it already, such as **Attributes**.
- The name is short and in Title Case, up to 20 characters, and names only what really changes.
- `all` stays `true`. The button is beside the heading of a short list, and beside the search of a long one.

All of this needs version 1.6.0 of the app. Older versions leave it out and show everything else.

## Finding a Value

`at` says where a value is. It has exactly one of `offset`, `find`, `path` or `script`.

| Field | Meaning |
|---|---|
| `offset` | Distance from the start. A number or a text such as `"0x1A4"`. A negative number counts from the end |
| `find` | Bytes such as `"4D 6F ?? 65"`, where `??` is any byte, or `"text:Money"`. The place is the first byte after the match |
| `nth` | Which match, starting with 1. Without it, there has to be exactly one match |
| `follow` | The place holds the address of the value. Says the type of that address, such as `"u32"` |
| `plus` | Added at the end, after `find` and `follow`. Can be negative |
| `path` | For `json`: `player.stats.gold` or `slots[2].name`. Only this value is replaced, and the rest of the text stays as it is |
| `script` | The script reads and stores the value under this name. Only for files with `script: true` |
| `type` | See below. Not needed for `path` and `script` |
| `big` | `true` or `false`, only when it differs from the file. It also counts for the address of `follow` |

If the place is not found, the control is grey and says **Not found in this save**. The rest of the page still works.

`at` can be a list when the game stores the same value several times. The first place is read, and all are written.

### Types

| Type | Meaning |
|---|---|
| `u8` `u16` `u32` `u64` | Whole number, 0 or higher |
| `i8` `i16` `i32` `i64` | Whole number, also negative |
| `f32` `f64` | Decimal number |
| `bit` | One bit. Needs `bit`, 0 to 7, where 0 is the lowest |
| `text` | Text. Needs `bytes`, the full length of the field. `encoding` is `utf8` (default) or `utf16`. The rest of the field is filled with zeros |

### When the Game Counts Differently

`store` turns the number on the screen into the number in the save: shown number × `times` + `plus`.

A game that stores money in tenths, minus one, needs:

```js
store: { times: 10, plus: -1 }
```

The player sees 250, and the save gets 2499.

## Controls

### Fields for Every Control

| Field | Required | Meaning |
|---|---|---|
| `id` | Yes | Small letters, digits and `-`. Unique in the editor. Never changes |
| `name` | Yes | In Title Case, as the game calls it |
| `kind` | Yes | See below |
| `at` | Mostly | See [Finding a Value](#finding-a-value) |
| `detail` | No | One short line, no full stop |
| `status` | No | `beta`, when the editor is `tested` but this control is not |
| `warning` | No | One sentence. The app shows it before the change is made |
| `note` | No | A short line in colour, such as **May be unstable**. See [Coloured Notes](#coloured-notes) |
| `untested` | No | `true` for something nobody has tried in the game yet. See [Not Tested](#not-tested) |
| `section`, `help` | No | A heading above the control, and a longer explanation. See [Dividing a Page](#dividing-a-page) |
| `when` | No | The control can only be used if this is true |
| `why` | With `when` | Shown when it is not true, such as **Only with the expansion** |

`when` looks at another control: `{ id: "level", least: 20 }`. It knows `is`, `not`, `least` and `most`. Several go into `{ all: [ … ] }` or `{ any: [ … ] }`. A script can answer as well: `{ script: "has-expansion" }` is true when `read` returns `true` for this name.

In a column of a table, `when` first looks at the columns of the same row, and `why` is not needed: the column is just empty in rows where it is not true.

A group can have `when`, too. If it is not true, the whole group is hidden, for example for a second character that is not in the save yet.

### Coloured Notes

`detail` is always grey. For something the player should notice, there is `note`:

```js
{ id: "speed", name: "Movement Speed", kind: "number", min: 0, max: 10,
  detail: "How fast the hero walks",
  note: { text: "Above 3, the game may be unstable", tone: "warning" },
  at: { offset: "0x24", type: "f32" } }
```

| `tone` | Colour | For |
|---|---|---|
| `good` | Green | Something to recommend, such as **Works in every chapter** |
| `warning` | Orange | It may be unstable, or nobody knows all of its effects |
| `danger` | Red | It can stop a quest or break the save |

- Controls, columns, groups and list entries can have one. It stands on a line of its own below `detail`.
- One short line without a full stop. The words have to say it all, because not everybody can tell the colours apart.
- An editor names the meaning, not the colour. The app has several themes and a light mode, and a fixed colour could not be read in all of them.
- Use it rarely. If every line has a colour, nobody notices any of them.
- `note` is always there to read. `warning` asks before the change. Something with `danger` should have both.
- Notes need version 1.6.0 of the app. Older versions leave them out.

### Not Tested

`untested: true` puts an orange label, **Not Tested**, beside the name of a control, a column, a section or a whole group:

```js
{ id: "fast-travel", name: "Unlock Fast Travel", kind: "action", untested: true, … }
```

- It means that nobody has loaded a save with this change in the game. When somebody has, take it out.
- It is for the risky changes only. The version of the editor says **beta** already, and a label on everything says nothing.
- `untestedDelete: true` beside `delete` is for a table whose rows nobody has deleted in the game yet. The label then stands above **Delete** on the page of a row, and the app asks before every delete. It needs version 1.8.0 of the app; older versions leave it out.
- A number past its `tried` range gets the same label by itself.
- Say what can go wrong in `warning` or `help`. The label does not replace that.

### Kinds

| Kind | Shown as | For |
|---|---|---|
| `switch` | Switch | Something that is on or off |
| `number` | The number, with a thin line below it. A tap opens the keyboard, with a minus on the left and a plus on the right. A slider if the editor asks for one | Money, levels, stats |
| `choice` | Drop-down | One of several, such as the difficulty |
| `flags` | List of switches with a search field | Many things that are on or off, such as perks, places or recipes |
| `text` | Text field | Names |
| `time` | Hours and minutes | Play time |
| `table` | List with **Add** and delete | Items, horses, companions |
| `action` | Button | Several changes with one tap |
| `info` | Text that cannot be changed | Values that help, such as the version of the save |

**switch**

```js
{ id: "map", name: "Show the Whole Map", kind: "switch",
  at: { offset: "0x14", type: "u8" }, on: 1, off: 0 }
```

`on` and `off` default to 1 and 0. With `type: "bit"` they are not needed. A script returns and gets `true` or `false`. If the save has a third value, the app shows the switch as off and leaves the value alone until it is tapped.

**number**

```js
{ id: "strength", name: "Strength", kind: "number", min: 0, max: 1000, game: [1, 30],
  at: { offset: "0x1C", type: "f32" } }
```

- `min` and `max` are required: the lowest and highest value that can be entered. They have to fit in the save. For `u16`, for example, this is 65535, and with `store`, it is the number after the calculation that counts.
- `game` is what the game itself allows, such as `game: [1, 30]`. Minus, plus and the slider stay in this range, and any other value can still be typed. The app then shows **Outside the limits of the game** and asks once before saving. Leave it out if the game has no limit, or if it is not known.
- `tried` is for a limit that is not known: the lowest and highest value that was loaded in the game, such as `tried: [1, 999]`. It works like `game`, and the app shows the label **Not Tested** instead. Use one of both. If only one value was ever loaded, it can stand alone, such as `tried: 13` (app 1.6.1).
- If the limits depend on the save, use `limits: "script"` instead of all of them.
- A tap on the number opens the keyboard, and a minus appears on the left and a plus on the right. A tap on them changes the number by one `step`. Holding one runs to the limit of the game.
- `look: "slider"` adds a slider beside the number. It suits values that are felt more than counted, such as a volume or a walking speed. Without it, there is only the number.
- `step` defaults to 1. For decimals, use for example `0.1`.
- `unit` is shown after the number, such as `kg`.
- `store` is explained in [When the Game Counts Differently](#when-the-game-counts-differently).
- A value in the save that is outside `min` and `max` is shown as it is and only changes when the player changes it.

**choice**

```js
{ id: "difficulty", name: "Difficulty", kind: "choice",
  at: { offset: "0x18", type: "u8" },
  options: [
    { value: 0, name: "Easy" },
    { value: 1, name: "Normal" },
    { value: 2, name: "Hard", detail: "Enemies take less damage" }
  ] }
```

Use `list: "weapons"` instead of `options` for more than about ten. The drop-down then gets a search field. If the choices depend on the row or the save, such as the qualities of an item, use `options: "script"`. From 13 choices on, they get the same as a `list`: a search field, headings, **Sort By** and filters. A filter with `script: true` only works with a `list`, so here the script gives an entry its `tag` itself. A value that is not in the list is shown as **Unknown** with its number, and stays as it is until another one is chosen.

**flags**

```js
{ id: "perks", name: "Perks", kind: "flags", list: "perks",
  at: { offset: "0x20", type: "bit" } }
```

The `value` of each list entry is the number of its bit, counted from the place in `at`: 0 to 7 are in the first byte, 8 to 15 in the second. With `type: "u8"` it is the number of a byte that is 0 or 1. For a script, it can also be a text. An entry with a `warning` asks before it is turned on, but not when it is turned off. The app adds **All On** and **All Off**. `all: false` hides them.

**text**

```js
{ id: "hero", name: "Name", kind: "text",
  at: { offset: "0x30", type: "text", bytes: 16 } }
```

The app limits the length automatically. `pattern` can allow only certain characters, such as `"[A-Za-z ]*"`.

**time**

```js
{ id: "played", name: "Play Time", kind: "time", unit: "seconds", max: 3599999,
  at: { offset: "0x40", type: "u32" } }
```

`unit` is `milliseconds`, `seconds`, `minutes` or `frames`, which counts 60 per second. `max` is in the same unit.

**table**

```js
{ id: "items", name: "Items", kind: "table",
  rows: {
    offset: "0x100", size: 8, most: 20,
    count: { offset: "0xFC", type: "u32" }
  },
  columns: [
    { id: "item", name: "Item", kind: "choice", list: "items",
      at: { offset: 0, type: "u32" } },
    { id: "amount", name: "Amount", kind: "number", min: 1, max: 99,
      at: { offset: 4, type: "u16" } }
  ],
  add: { new: "00 00 00 00 01 00 00 00" },
  delete: true }
```

- `rows` says where the first row is, how many bytes a row has and how many rows fit (`most`).
- With `count`, the rows have no gaps. A deleted row is closed up, and the app corrects the number.
- Without `count`, every place exists already. `empty: { offset: 0, type: "u32", is: 0 }` says how to recognise a free one. Adding uses the first free place, and deleting clears the row.
- `columns` are normal controls. Their places count from the start of the row. Two that can be changed stand beside the name, and the rest is shown when the row is opened.
- The line below the name shows up to five of the other columns, in their order, such as **Dane Axe, Attack 152, Speed 31**. In a narrow window there are three.
- `line: true` is for an `info` that only stands at the end of this line, such as **2 Runes**. It is always there, also after five others, and not on the page of the row. Use it for one short text that sums something up.
- A column that does not apply to a row, such as the damage of a potion, is empty there. A script returns `null` for it, and `when` does the same without a script.
- `info` is a column that can only be read. `action` is a button for this row: `{ id: "repair", name: "Repair", kind: "action", run: "repair" }`. With `can`, a script says in which rows it exists. `flags` cannot be a column.
- The first column is the name of the row. If it is a `choice`, **Add** opens its list with a search field.
- Deleting a row may take other rows with it, such as the shield that belongs to a sabre. The test tool only asks that the deleted row is gone.
- `add` holds the bytes of a new row. Take them from a real save. Without `add` or `delete`, the button does not exist.
- `once: true` beside `add` says that each thing exists only once, see [Add All](#add-all).
- For `json`, `rows` is `{ path: "inventory" }`, places in columns are paths inside the row, and `new` is an object.
- With a script, `rows` is `{ script: "items" }`, and `add` is just `true`.
- Several places to keep things, such as a bag and a chest, are several tables.
- From 12 rows on, the table has a search field. It finds every text in a row. The rows can be sorted by each column that is shown. This never changes their order in the save.

For a script, a row is just its ID, or an object that says more:

| Field | Meaning |
|---|---|
| `id` | Required. A number or a text, unique in this table |
| `group` | Heading above this row and the next ones with the same `group`. See [Headings in a List](#headings-in-a-list) |
| `level` | `0`, `1`, `2` … A higher level is indented below the row before it, and can be folded. For trees, such as regions, towns and their people |
| `tag` | See [Filters](#filters) |
| `delete` | `false` for a row that must stay, such as something the character is wearing. A text is shown as a warning before the row is deleted, such as **This belongs to a quest that may not finish** |

```js
rows: (model, name) => [
  { id: "town-1", level: 0 },
  { id: "town-1-guards", level: 1, delete: false },
]
```

#### Headings in a List

Rows of a table and entries of `flags` with a `group` stand below a heading:

- **From three headings on, they open and close.** Each one says how much is below it. In a list with more than 60 entries, they start closed. The editor does not have to do anything for that.
- A search opens everything it finds. Sorting takes the headings away, because the rows are then in another order.
- What the heading says is not repeated in the line below a name. A column with the kind, such as **Tattoos**, can stay: it is there again when the list is sorted.
- **Max All**, **All On** and **All Off** also change what is below a closed heading.
- Older versions than 1.6.0 show the headings, but they stay open.

#### Add All

In some games, each thing exists only once, such as the weapons of a hero. `once` beside `add` says so:

```js
{ id: "weapons", name: "In the Inventory", kind: "table", rows: { script: "weapons" },
  add: true, delete: true, once: ["weapons-used"],
  columns: [
    { id: "item", name: "Item", kind: "choice", list: "weapons", at: { script: "item" } },
    …
  ] }
```

- **The list of Add leaves out what is there already.** Below it, **Add All** adds everything the list shows at that moment, with its search and its filters. So it replaces a button for every kind.
- `once: true` looks only in the rows of this table. If the things can be somewhere else, too, such as in the hand of the hero, name the other tables: `once: ["weapons-used"]`. Their first column has to be the same kind of choice.
- The first column has to be a `choice` with a `list`.
- **Add All** is one change. It calls `add` for one thing after the other, in the order of the list. If not everything fits, the app adds what does and says how much that was. A script throws an error instead, and then nothing is added.
- An entry with a `warning` is named before the change.
- This needs version 1.6.1 of the app. Older versions offer everything and have no **Add All**.

#### Tables Inside Rows

A column can be a table itself, as deep as needed. The row then shows how many entries it has, without those that a filter hides, and a tap opens them on a page of their own. For quests and their steps:

```js
{ id: "quests", name: "Quests", kind: "table", rows: { script: "quests" },
  columns: [
    { id: "quest", name: "Quest", kind: "info", at: { script: "quest" } },
    { id: "steps", name: "Steps", kind: "table", rows: { script: "steps" },
      columns: [
        { id: "step", name: "Step", kind: "info", at: { script: "step" } },
        { id: "state", name: "State", kind: "choice", options: "script",
          at: { script: "step-state" } },
      ] },
  ] }
```

- A script gets the ID of the outer row as the last value of `rows`, `add` and `remove`. For everything else, it only gets the ID of the inner row, so this one has to be unique in the whole save, such as `"quest-12/step-3"`.
- When the depth differs from quest to quest, use one inner table with `level`.
- Without a script, `offset`, `count` and `path` of the inner table count from the start of the outer row.

**action**

```js
{ id: "ready", name: "Ready for Anything", kind: "action",
  detail: "Full money and strength",
  do: [
    { set: "gold", to: "max" },
    { set: "strength", to: "max" },
    { set: "perks", to: "on" },
    { run: "repair" }
  ] }
```

- `to` is a value, `min`, `max`, `on` or `off`. With `game` or `tried`, `min` and `max` are those limits, so that one tap never goes past them unnoticed.
- `run` starts a function of the script. It can return a short text, such as **Repaired 12 items**, which the app shows under the button.
- With `can`, the script says beforehand whether there is something to do. If not, the button is grey and shows the reason, such as **Nothing to repair**.
- An action never does more than its name and detail say.

**info**

```js
{ id: "saveversion", name: "Save Version", kind: "info",
  at: { offset: 8, type: "u32" } }
```

## Lists

```js
lists: {
  perks: [
    { value: 0, name: "Strong Back", detail: "Carry more" },
    { value: 1, name: "Night Eyes" },
  ],
  items: "script",
}
```

| Field | Meaning |
|---|---|
| `value` | Required. A number, or a text for scripts and `json`. Only once in a list |
| `name` | Required |
| `group` | Heading, such as **Weapons** |
| `detail` | Second line |
| `warning` | One sentence. The app asks before this entry is chosen or added |
| `note` | A short line in colour. See [Coloured Notes](#coloured-notes) |
| `choose` | `false` for something that has a name but is never offered, such as a broken shield. Without it, the page would show **Unknown** |
| `tag` | See [Filters](#filters) |
| `stats` | Values to sort by, such as `{ damage: 45, strength: 12 }` |

- The names of the `stats` are in `editor`: `stats: [{ id: "damage", name: "Damage" }, { id: "strength", name: "Strength Needed" }]`. The list then has **Sort By** with the ones that occur in it, and shows the chosen one beside each entry. The highest is first. With `low: true` it is the lowest, for example for weight or noise. A second tap turns the order around.
- Names are the ones the player sees in the game, not internal ones.
- Entries that can cause trouble, such as items of a running quest, get a `warning`. Only what certainly breaks a save is left out.
- **Thousands of entries** make the file large. `"script"` means that the script makes the list, for example from a compressed text in the file. See `list` in [Scripts](#scripts).

### Filters

```js
filters: [
  { tag: "dlc", name: "Show DLC Items", on: false },
]
```

- Every list entry and every row with this `tag` is only shown when the box is ticked. The boxes are behind **Filters**, above each list and table in which the tag occurs.
- If it depends on the save which entries have the tag, add `script: true` to the filter, such as `{ tag: "too-heavy", name: "Show Items That Need More Strength", script: true }`. The script then returns their values in `tagged`, and the app asks again after every change.
- `on` is how the box starts, `true` if it is left out. The app remembers the choice of the player for this editor. It is not a change of the save.
- What is in the save is never hidden because of its list entry: a DLC item that the character already has stays in the table, and a DLC perk that is on stays in the list. Only the `tag` of the row itself hides a row.
- A row that gets its `tag` through a change, such as a place that was just set to **Hidden**, stays visible until the page is opened again. The player can then change it back.
- Also useful for things that are many and seldom needed, such as people without a name.

## Compressed Saves and Checksums

### Layers

`layers` unpack a file from top to bottom. When saving, the app goes from bottom to top. The controls see the unpacked content.

```js
layers: [
  { kind: "zlib", from: "0x10",
    unpacked: { offset: "0x08", type: "u32" },
    packed: { offset: "0x0C", type: "u32" } }
]
```

| Field | Meaning |
|---|---|
| `kind` | `zlib`, `gzip`, `deflate`, `xor`, `aes-cbc`, `aes-ecb` or `base64` |
| `from` | Where the packed part begins. What is before it stays as it is |
| `unpacked`, `packed` | Where the two sizes are stored. The app corrects them |
| `key`, `iv` | Bytes for `xor` and `aes`. Only keys that are the same for every player. The length of the content for `aes` is a multiple of 16 |

Places in `unpacked` and `packed` count in the content before this layer is unpacked.

### Checksums

```js
checksums: [
  { kind: "crc32", from: 8, to: "end",
    at: { offset: 4, type: "u32" }, layer: 0 }
]
```

- `kind` is `crc32`, `adler32`, `md5`, `sha1`, `sha256` or `sum8`, `sum16`, `sum32`, which add up the bytes.
- `from` is the first byte, and `to` is the first byte that is not part of it any more, or `"end"`.
- `layer` is `0` for the file as it is stored, `1` after the first layer, and so on. The default is the unpacked content. A check can have a `layer`, too.
- For `md5`, `sha1` and `sha256`, `at` has no `type`, because the length is known.
- The app calculates every checksum when it opens a save. If one is wrong before anything was changed, the editor does not understand the save, and it is not opened.

Everything else, such as Oodle, Zstandard, LZ4 or a checksum made by the game's developer, needs a script.

## Different Versions of a Game

An update can move values. `versions` tells the saves apart, and `at` then has one place for each:

```js
files: [
  {
    id: "slot",
    match: "slot*.sav",
    check: [{ offset: 0, is: "45 58 51 53" }],
    versions: {
      old: [{ offset: 8, type: "u32", in: [3] }],
      new: [{ offset: 8, type: "u32", in: [4, 5] }]
    }
  }
]
```

```js
at: {
  old: { offset: "0x10", type: "u32" },
  new: { offset: "0x18", type: "u32" }
}
```

- The first version whose checks are all true is used. If none is, the save is not opened. With `otherwise: "new"` beside `versions`, the app uses this version instead and warns first.
- A control without a place for this version is grey and says **Not in this version of the game**.
- If an update does not move anything, no `versions` are needed. A `known` check is enough, so that the player is warned but can go on.
- A version is only added to `known` or `versions` when a save from it was looked at.

## Scripts

```js
export const script = {
  open(bytes, app) {},                 // the file as Uint8Array in, your own model out
  close(model, app) {},                // the finished file as Uint8Array

  check(model) {},                     // true, a text that says why not, or { warning: "…" }
  read(model, name, row) {},           // the value of a control, or null if it does not apply
  write(model, name, value, row) {},
  limits(model, name, row) {},         // { min, max, game }, for limits: "script"
  options(model, name, row) {},        // a list, for options: "script"
  rows(model, name, outer) {},         // the rows of a table, in the order shown
  add(model, name, value, outer) {},   // returns the ID of the row
  remove(model, name, row, outer) {},
  run(model, name, row) {},            // for an action, can return a text
  can(model, name, row) {},            // true, a text that says why not, or null
  tagged(model, tag, list) {},         // the values with this tag, for filters with script: true
  summary(bytes, app) {},              // for summary: "script", without opening the save
  list(name, app) {},                  // the entries of a list, for lists: { … : "script" }
};
```

- `open` and `close` are required, the others only if a control needs them. All of them can be `async`.
- `name` is the text in `at: { script: "…" }`, `rows: { script: "…" }` or `run`.
- For `flags`, `row` is the `value` of the list entry. For a table, it is the ID of the row.
- `add` gets the `value` that was chosen in the first column, or nothing if that is not a `choice`. If the save already has the same thing and the game counts both together, `add` raises the amount and returns the ID of that row.
- `can` is asked for every `run`, with the ID of the row if the button is in a table. `null` means that the button does not exist in this row. Without `can`, every button can be used.
- `check` returns a text only if the save cannot be changed safely. For an unknown version that was read without problems, it returns `{ warning: "This version of the game was not tried yet" }`.
- `open` gets the content after all `layers`.
- If a file has `script: true`, the script handles all of its values. `offset`, `find` and `path` are then not possible in this file.
- With several files, `app.file` is the `id` of the one that is open.

| Helper | What it does |
|---|---|
| `await app.unpack(kind, bytes)` | Unpacks `zlib`, `gzip` or `deflate` |
| `await app.pack(kind, bytes)` | The other way |
| `app.hash(kind, bytes)` | The checksums from above, as Uint8Array, highest byte first |
| `app.base64(text)` | Text to Uint8Array, for data inside the file |
| `app.list(name)` | A list of the editor, not inside `list` or `summary` |
| `app.log(text)` | A line in the log of the app. Never content of a save |

Rules for scripts:

1. **It runs in a browser engine without a page.** Standard JavaScript works, and besides it only `TextEncoder`, `TextDecoder`, `WebAssembly`, `structuredClone`, `atob` and `btoa`. There is no `document`, no `window`, no `console`, no `setTimeout`, nothing of Node and no internet. The test tool has only the same.
2. **Same in, same out.** No clock, no random numbers. For **Undo**, after a restart, and when the player changes the same thing a second time, the app opens the original again and repeats the changes. The same steps have to give the same bytes and the same IDs of rows.
3. `open` followed by `close` without a change gives the same content.
4. If something is unexpected, `throw new Error("…")` with a sentence that a player understands. Never carry on.
5. Whoever changes the length of a record corrects every size above it.
6. Values that are not understood are kept as they were read.
7. `read` changes nothing.
8. Code of others is allowed inside the file if its licence fits GPL-3.0, the licence of GarlicTransfer. Name it in a comment. Names, numbers and IDs from the game are fine, because the player has to recognise things. Pictures, maps and longer texts from the game stay out.
9. Large data goes into the file as compressed Base64 text: `await app.unpack("gzip", app.base64(DATA))`.

## What the App Does

**Finding an editor**

1. When the player opens a save, the app looks into the folder `Editors` for a file whose name begins with an ID of the game, in any region.
2. The file stays on the iPad. The next time, the save opens at once with this copy, and the app asks GitHub in the background. Only the first time, it waits for the download.
3. If GitHub has a newer file, the page changes to it, as long as nothing in the save was changed. Otherwise the newer one is used the next time.
4. The page shows the version, such as **Editor 1.0, beta**.

**From a save to its editor**

- A tap on a save opens its newest file. If the save is encrypted, the app asks first, decrypts it and then opens it.
- The page has two tabs at the top: **Editor** with the controls, and **Advanced** with the hex editor. The box below them changes to another file of the same save. It shows the five newest first and the older ones by the `name` of their summary, with a search.
- A game without an editor only has the hex editor, without tabs.
- A file that no entry in `files` fits, or that does not pass its `check`, opens in **Advanced**. **Editor** is grey and says why.
- A save with a warning, such as an unknown version, opens normally with a line at the top. The app asks once before the first change is saved.
- A table or `flags` that is the only one in its group stands on the page of the group. If there are several, they stand there when none has more than 8 entries. With a longer one among them, each of them is a row with a page of its own, so that all look the same. One that cannot be used is grey and says why. Before version 1.8.0, each list went by its own length.
- With unsaved changes, the app asks to save or discard them before it changes the file or the tab, or closes the page. If the app is closed by iPadOS, it offers to restore them when the same file is opened again.
- **Advanced** shows the file as it is stored. If it is compressed, the values of the controls cannot be found there.

**Changing a save**

1. The app works on a copy. **Original from PS5** always stays.
2. Nothing is written until the player saves. The button shows the number of changes. **Undo** and **Redo** go one change back and forward. All three are only there when there is something to save, undo or redo. Holding a minus or plus, **Max All** and an action are one change each.
3. Taking a change back is no change. If a player swaps a sword for an axe and picks the sword again, it is the same sword with its level. A script does not have to remember anything for that, because the app opens the original again. Version 1.5.0 did not do this yet.
4. If the first column of a row is a `choice` and the player picks another item, the changes made to the last one go with it.
5. When saving, the app corrects sizes and checksums, and opens the result again.
6. Every control has to show the same as before saving. If one does not, nothing is saved, and the app names it.
7. The save is then marked as edited. It is encrypted as part of **Upload to PS5**.

**When an editor has a mistake**

- An unknown field is ignored. Format 1 can therefore get new fields later without breaking older editors or older versions of the app.
- An unknown `kind` is grey and says **Needs a newer version of the app**.
- A broken file or another `format` is not opened. The saves and **Advanced** still work.

**Limits**

| What | Limit |
|---|---|
| The file of an editor | 25 MB |
| Time to open or save | 60 seconds |

## How to Make an Editor

This order works best:

1. **Ask for the material.** A decrypted save of the player, and two saves with one known difference, such as before and after spending 100 gold. Ask what the player wants to change.
2. **Look at the file.** What are the first bytes? Is it text, plain bytes, compressed or encrypted? Is there a checksum?
3. **Open and close it without a change.** Before the first control, the result has to have the same content.
4. **Find a value and prove it.** Compare the two saves, change it, and look whether everything else still fits. One match in one save is no proof. Use at least two saves.
5. **Find what depends on it.** Sizes, checksums, a second copy of the value, a total.
6. **Use what already works.** If there is an editor for this game already, for example a web page, take the part that reads and writes the save and put it into the `script`. Leave its screens, buttons and styles out, because the app draws the page.
7. **Write `editor`.** Start with the fewest controls that are useful. Use a script only when the table in [The Idea](#the-idea) says so.
8. **Write `check`.** A save of another game and a shortened file have to be refused. An unknown version gets a warning, unless it cannot be read.
9. **Run the [test tool](#test-tool)** with at least two real saves. It opens and saves them without a change, tries the controls and reads every result again. Repair the file until there are no problems, and read two parts of the report: every line under **Also Changed** has to be intended, and what is under **Not Proven** needs another save or another proof.
10. **Hand it over as `beta`** with the report. Say exactly what was tested and what was not, and which part of the game did not fit the format. Suggest one small change as the first try in the game, and keep the original.
11. **After the game has loaded it,** set `tested`, for single controls or for all.

When you change an existing editor, read it completely first, keep every `id`, raise `version` and test the old controls as well.

### Texts

- Names in Title Case. Details in normal sentences, without a full stop.
- Short, factual and friendly. No jokes, no exclamation marks, no words such as hack.
- Use the words of the game.
- Say what happens, not how: **Shows every place on the map**, not **Sets the map flags**.

## A Complete Example

A made-up game with a header, a checksum and a table. The file is called `PPSA00001 Example Quest.js`.

```js
// Made up for the guide. No real game.
export const editor = {
  format: 1,
  name: "Example Quest",
  version: "1.0",
  status: "beta",
  files: [
    {
      id: "slot",
      match: "slot*.sav",
      name: "Save Slot", icon: "save",
      check: [
        { offset: 0, is: "45 58 51 53" },
        { size: [416, 416] }
      ],
      known: [{ offset: 8, type: "u32", in: [3] }],
      checksums: [
        { kind: "crc32", from: 8, to: "end", at: { offset: 4, type: "u32" } }
      ]
    }
  ],
  lists: {
    perks: [
      { value: 0, name: "Strong Back", detail: "Carry more" },
      { value: 1, name: "Night Eyes" },
      { value: 9, name: "Silver Tongue" }
    ],
    items: [
      { value: 1, name: "Healing Potion", group: "Potions", detail: "Restores 50 health" },
      { value: 2, name: "Iron Sword", group: "Weapons" },
      { value: 3, name: "Rope" }
    ]
  },
  groups: [
    {
      name: "Quick Changes", icon: "bolt",
      controls: [
        {
          id: "ready", name: "Ready for Anything", kind: "action",
          detail: "Full money and strength, all perks",
          do: [
            { set: "gold", to: "max" },
            { set: "strength", to: "max" },
            { set: "perks", to: "on" }
          ]
        },
        {
          id: "map", name: "Show the Whole Map", kind: "switch",
          at: { offset: "0x14", type: "u8" }
        }
      ]
    },
    {
      name: "Hero", icon: "person",
      controls: [
        {
          id: "hero", name: "Name", kind: "text",
          at: { offset: "0x30", type: "text", bytes: 16 }
        },
        {
          id: "gold", name: "Gold", kind: "number", min: 0, max: 99999,
          store: { times: 10, plus: -1 },
          at: { offset: "0x10", type: "i32" }
        },
        {
          id: "strength", name: "Strength", kind: "number", min: 0, max: 1000, game: [1, 30],
          at: { offset: "0x1C", type: "f32" }
        },
        {
          id: "difficulty", name: "Difficulty", kind: "choice",
          at: { offset: "0x18", type: "u8" },
          options: [
            { value: 0, name: "Easy" },
            { value: 1, name: "Normal" },
            { value: 2, name: "Hard" }
          ]
        },
        {
          id: "perks", name: "Perks", kind: "flags", list: "perks",
          at: { offset: "0x20", type: "bit" }
        },
        {
          id: "played", name: "Play Time", kind: "time", unit: "seconds", max: 3599999,
          at: { offset: "0x40", type: "u32" }
        }
      ]
    },
    {
      name: "Items", icon: "bag",
      controls: [
        {
          id: "items", name: "Items", kind: "table",
          rows: {
            offset: "0x100", size: 8, most: 20,
            count: { offset: "0xFC", type: "u32" }
          },
          columns: [
            {
              id: "item", name: "Item", kind: "choice", list: "items",
              at: { offset: 0, type: "u32" }
            },
            {
              id: "amount", name: "Amount", kind: "number", min: 1, max: 99,
              at: { offset: 4, type: "u16" }
            }
          ],
          add: { new: "00 00 00 00 01 00 00 00" },
          delete: true
        }
      ]
    }
  ]
};
```

## An Example with a Script

Another made-up game. Its save is packed in a way of its own: a header of 8 bytes, then blocks that each begin with their packed size. Inside are records with a type, a length and a content. An item can have a name of any length.

```js
// Made up for the guide. No real game.
export const editor = {
  format: 1,
  name: "Example Quest II",
  version: "1.0",
  status: "beta",
  files: [
    { id: "world", match: "world*.dat", script: true, check: [{ offset: 0, is: "57 52 4C 44" }] },
  ],
  lists: { names: "script" },
  groups: [
    {
      name: "Hero", icon: "person",
      controls: [
        { id: "gold", name: "Gold", kind: "number", min: 0, max: 99999, at: { script: "gold" } },
      ],
    },
    {
      name: "Items", icon: "bag",
      controls: [
        { id: "items-count", name: "Number of Items", kind: "info", at: { script: "items-count" } },
        {
          id: "items", name: "Items", kind: "table", rows: { script: "items" },
          columns: [
            { id: "item", name: "Item", kind: "choice", list: "names", at: { script: "item" } },
            { id: "amount", name: "Amount", kind: "number", min: 1, max: 99, at: { script: "amount" } },
          ],
          add: true,
          delete: true,
        },
      ],
    },
  ],
};

const NAMES = "Healing Potion|Iron Sword|Rope|Torch";
const GOLD = 1, ITEM = 2;
const view = (b) => new DataView(b.buffer, b.byteOffset, b.byteLength);

// ---------- Reading and writing the save ----------

function join(parts) {
  const all = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const part of parts) { all.set(part, at); at += part.length; }
  return all;
}
function size(n) { const b = new Uint8Array(4); view(b).setUint32(0, n, true); return b; }

async function open(bytes, app) {
  const parts = [];
  for (let at = 8; at < bytes.length;) {
    if (at + 4 > bytes.length) throw new Error("This save is incomplete.");
    const length = view(bytes).getUint32(at, true);
    if (length === 0 || at + 4 + length > bytes.length) throw new Error("This save is incomplete.");
    parts.push(await app.unpack("zlib", bytes.subarray(at + 4, at + 4 + length)));
    at += 4 + length;
  }
  const plain = join(parts), records = [];
  for (let at = 0; at < plain.length;) {
    if (at + 5 > plain.length) throw new Error("This save is incomplete.");
    const type = plain[at], length = view(plain).getUint32(at + 1, true);
    if (at + 5 + length > plain.length) throw new Error("This save is incomplete.");
    records.push({ id: records.length + 1, type, content: plain.slice(at + 5, at + 5 + length) });
    at += 5 + length;
  }
  return { header: bytes.slice(0, 8), records, next: records.length + 1 };
}

function check(model) {
  const gold = model.records.filter((r) => r.type === GOLD);
  return gold.length === 1 && gold[0].content.length === 4 ? true : "This version of the game is not known yet.";
}

const goldOf = (model) => model.records.find((r) => r.type === GOLD);
const rowOf = (model, id) => {
  const row = model.records.find((r) => r.id === id);
  if (!row) throw new Error("This item is not in the save any more.");
  return row;
};

function read(model, name, row) {
  if (name === "gold") return view(goldOf(model).content).getUint32(0, true);
  if (name === "items-count") return rows(model).length;
  const content = rowOf(model, row).content;
  if (name === "amount") return content[0];
  if (name === "item") return new TextDecoder().decode(content.subarray(1));
}

function write(model, name, value, row) {
  if (name === "gold") { view(goldOf(model).content).setUint32(0, value, true); return; }
  const record = rowOf(model, row);
  if (name === "amount") record.content[0] = value;
  // The name has another length, so the record gets new content. Its size is written in close.
  if (name === "item") record.content = join([record.content.slice(0, 1), new TextEncoder().encode(value)]);
}

const rows = (model) => model.records.filter((r) => r.type === ITEM).map((r) => r.id);

function add(model, name, value) {
  const id = model.next++;
  model.records.push({ id, type: ITEM, content: join([Uint8Array.of(1), new TextEncoder().encode(value)]) });
  return id;
}

function remove(model, name, row) {
  model.records = model.records.filter((r) => r.id !== row);
}

async function close(model, app) {
  const plain = join(model.records.flatMap((r) => [Uint8Array.of(r.type), size(r.content.length), r.content]));
  const parts = [model.header];
  for (let at = 0; at < plain.length; at += 65536) {
    const packed = await app.pack("zlib", plain.subarray(at, at + 65536));
    parts.push(size(packed.length), packed);
  }
  return join(parts);
}

export const script = {
  open, close, check, read, write, rows, add, remove,
  list: () => NAMES.split("|").map((name) => ({ value: name, name })),
};
```

## Checklist

Before an editor goes into the folder `Editors`:

- [ ] The file name begins with a game ID and has the name of the game
- [ ] The test tool finds no problems with at least two real saves
- [ ] Every line under **Also Changed** in the report is intended
- [ ] Everything under **Not Proven** was proven in another way, or is named in the report
- [ ] A save of another game and a shortened file are refused, an unknown version gets a warning
- [ ] Every control was proven with at least two saves
- [ ] `min` and `max` fit in the save, and `game` holds the limits of the game if they are known
- [ ] Groups have an `icon` (recommended), many groups have an `area`, and long pages have sections
- [ ] Every **Max All** says what it raises, with `allName`
- [ ] What is risky and was never tried in the game has `untested`
- [ ] No save, account ID, user name or personal key is in the file
- [ ] Names in lists are the names from the game
- [ ] No `id` has changed since the last version, and `version` has gone up
- [ ] Code of others is named in a comment, with its licence
- [ ] **What Did Not Fit the Format** in the report is filled in
- [ ] `status` says `tested` only if the game has loaded the changed save

## Test Tool

It needs Node.js 22 or newer and nothing else. Take it out of this guide:

```sh
sed -n '/^```js check-editor.mjs$/,/^```$/p' "Editor Guide.md" | sed '1d;$d' > check-editor.mjs
```

Try an editor with real saves. This also writes `Editor Report.md`:

```sh
node check-editor.mjs "PPSA00001 Example Quest.js" slot1.sav slot2.sav
```

Make one changed save, to try it in the game:

```sh
node check-editor.mjs "PPSA00001 Example Quest.js" slot1.sav --set gold=500 --out changed.sav
```

Do not change the tool to make an editor pass. If the tool itself is wrong, write that into the report.

```js check-editor.mjs
// Checks an editor file against real saves, with the same rules as the app.
//   node check-editor.mjs "PPSA00001 Example Quest.js" save1.sav save2.sav
//   node check-editor.mjs editor.js save.sav --set gold=500 --out changed.sav
import fs from "node:fs"; import path from "node:path"; import zlib from "node:zlib"; import crypto from "node:crypto"; import proc from "node:process"; import util from "node:util"; import os from "node:os"; import url from "node:url"; import child from "node:child_process";

// ---------- Reader: what the app does with an editor ----------
const SIZE = { u8: 1, i8: 1, u16: 2, i16: 2, u32: 4, i32: 4, f32: 4, u64: 8, i64: 8, f64: 8 };
const CALL = { u8: "Uint8", i8: "Int8", u16: "Uint16", i16: "Int16", u32: "Uint32", i32: "Int32", f32: "Float32", u64: "BigUint64", i64: "BigInt64", f64: "Float64" };
const RANGE = { u8: [0, 255], i8: [-128, 127], u16: [0, 65535], i16: [-32768, 32767], u32: [0, 4294967295], i32: [-2147483648, 2147483647] };
const KINDS = ["switch", "number", "choice", "flags", "text", "time", "table", "action", "info"];
const PLACES = ["offset", "find", "path", "script"];
const num = (x) => (typeof x === "string" ? Number(x) : x);
const hex = (s) => s.trim().split(/\s+/).map((b) => (b === "??" ? null : parseInt(b, 16)));
const view = (b) => new DataView(b.buffer, b.byteOffset, b.byteLength);
const same = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
const isPlace = (a) => PLACES.some((k) => k in a);
const join = (list) => { const all = new Uint8Array(list.reduce((n, p) => n + p.length, 0)); let at = 0; for (const p of list) { all.set(p, at); at += p.length; } return all; };

const sys = {
  unpack: async (kind, b) => new Uint8Array(({ zlib: zlib.inflateSync, gzip: zlib.gunzipSync, deflate: zlib.inflateRawSync })[kind](b)),
  pack: async (kind, b) => new Uint8Array(({ zlib: zlib.deflateSync, gzip: zlib.gzipSync, deflate: zlib.deflateRawSync })[kind](b)),
  hash: (kind, b) => {
    const four = (n) => Uint8Array.of(n >>> 24, n >>> 16 & 255, n >>> 8 & 255, n & 255);
    if (kind === "crc32") return four(zlib.crc32(b));
    if (kind === "adler32") { let x = 1, y = 0; for (const v of b) { x = (x + v) % 65521; y = (y + x) % 65521; } return four((y * 65536 + x) >>> 0); }
    if (kind.startsWith("sum")) return four(b.reduce((n, v) => (n + v) >>> 0, 0));
    return new Uint8Array(crypto.createHash(kind).update(b).digest());
  },
  base64: (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0)),
  cipher: (layer, b, open) => {
    const key = Uint8Array.from(hex(layer.key)), iv = layer.iv ? Uint8Array.from(hex(layer.iv)) : null;
    const make = open ? crypto.createDecipheriv : crypto.createCipheriv;
    const c = make(`aes-${key.length * 8}-${layer.kind.slice(4)}`, key, iv); c.setAutoPadding(false);
    return join([new Uint8Array(c.update(b)), new Uint8Array(c.final())]);
  },
};

// The place of a value in JSON text, so that everything else stays as it is.
function locate(text, want) {
  let i = 0;
  const space = () => { while (/\s/.test(text[i])) i++; };
  const string = () => { const from = i++; while (text[i] !== '"') i += text[i] === "\\" ? 2 : 1; i++; return JSON.parse(text.slice(from, i)); };
  const skip = () => {
    space(); const from = i, parts = [];
    if (text[i] === '"') string();
    else if (text[i] === "{" || text[i] === "[") {
      const list = text[i++] === "["; space();
      while (text[i] !== "}" && text[i] !== "]") {
        let key = parts.length; if (!list) { key = string(); space(); i++; }
        parts.push({ key, ...skip() }); space(); if (text[i] === ",") { i++; space(); }
      }
      i++;
    } else while (i < text.length && !/[\s,}\]]/.test(text[i])) i++;
    return { from, to: i, parts };
  };
  let node = skip();
  for (const key of want.replace(/\[(\d+)\]/g, ".$1").split(".").filter(Boolean)) { node = node.parts.find((p) => String(p.key) === key); if (!node) return null; }
  return node;
}

function find(b, pattern, nth) {
  const want = pattern.startsWith("text:") ? [...new TextEncoder().encode(pattern.slice(5))] : hex(pattern), hits = [];
  for (let i = 0; i + want.length <= b.length; i++) if (want.every((x, k) => x === null || x === b[i + k])) { hits.push(i + want.length); if (nth ? hits.length === nth : hits.length > 1) break; }
  return nth ? hits[nth - 1] : hits.length === 1 ? hits[0] : undefined;
}

// Not a mistake of the player: the file is simply not one for this editor.
const unfit = (text) => Object.assign(new Error(text), { unfit: true });
const words = (v) => (typeof v === "bigint" ? `${v}n` : JSON.stringify(v));

class Save {
  static async open(module, file, raw) { const s = await Save.unpacked(module, file, raw); await s.start(); return s; }
  static async unpacked(module, file, raw) {
    const s = new Save(); Object.assign(s, { editor: module.editor, script: module.script, file, json: file.layout === "json", lists: {} });
    s.app = { unpack: sys.unpack, pack: sys.pack, hash: sys.hash, base64: sys.base64, file: file.id, log: () => {}, list: (n) => s.lists[n] };
    s.levels = [Uint8Array.from(raw)];
    for (const layer of file.layers || []) {
      const b = s.levels.at(-1), from = num(layer.from || 0), body = b.subarray(from);
      let out;
      if (layer.kind === "xor") { const key = hex(layer.key); out = body.map((x, i) => x ^ key[i % key.length]); }
      else if (layer.kind.startsWith("aes")) out = sys.cipher(layer, body, true);
      else if (layer.kind === "base64") out = sys.base64(new TextDecoder().decode(body).trim());
      else out = await sys.unpack(layer.kind, body);
      s.levels.push(Uint8Array.from(out));
    }
    s.b = s.levels.at(-1); return s;
  }
  async start() {
    const s = this, file = s.file;
    for (const [name, list] of Object.entries(s.editor.lists || {})) s.lists[name] = list === "script" ? await s.script.list(name, s.app) : list;
    if (s.json) JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(s.b));
    for (const c of file.check) if (!s.passes(c)) throw unfit("check not passed: " + JSON.stringify(c));
    if (file.versions) { s.version = Object.keys(file.versions).find((k) => file.versions[k].every((c) => s.passes(c))); if (!s.version) { if (!file.otherwise) throw unfit("unknown version of the save"); s.version = file.otherwise; s.warning = "unknown version, opened as " + file.otherwise; } }
    if (file.known && !file.known.every((c) => s.passes(c))) s.warning = "unknown version";
    for (const c of file.checksums || []) if (!same(s.stored(c), s.sum(c))) throw unfit(`the ${c.kind} checksum is not correct`);
    if (file.script) {
      s.model = await s.script.open(s.b, s.app);
      const fine = s.script.check ? await s.script.check(s.model) : true;
      if (fine?.warning) s.warning = fine.warning; else if (fine !== true) throw new Error(fine);
    }
  }
  level(n) { return n === undefined || n >= this.levels.length - 1 ? this.b : this.levels[n]; }
  passes(c) {
    const b = this.level(c.layer);
    if (c.size) return b.length >= c.size[0] && b.length <= c.size[1];
    if (c.path) return locate(new TextDecoder().decode(b), c.path) !== null;
    if (c.find) return find(b, c.find, 1) !== undefined;
    let o = num(c.offset); if (o < 0) o += b.length;
    if (c.in) return o + SIZE[c.type] <= b.length && c.in.includes(Number(view(b)["get" + CALL[c.type]](o, !(c.big ?? this.file.big))));
    return hex(c.is).every((x, k) => x === null || b[o + k] === x);
  }
  sum(c) {
    const b = this.level(c.layer), out = sys.hash(c.kind, b.subarray(num(c.from), c.to === "end" ? b.length : num(c.to)));
    if (!c.at.type) return out;
    const n = view(out).getUint32(0), size = SIZE[c.at.type], to = new Uint8Array(size);
    view(to)["set" + CALL[c.at.type]](0, c.kind === "sum8" ? n & 255 : c.kind === "sum16" ? n & 65535 : n, !(c.at.big ?? this.file.big)); return to;
  }
  stored(c) { const b = this.level(c.layer); let o = num(c.at.offset); if (o < 0) o += b.length; return b.subarray(o, o + this.sum(c).length); }
  store(c) { const b = this.level(c.layer); let o = num(c.at.offset); if (o < 0) o += b.length; b.set(this.sum(c), o); }

  // One value
  places(at) { const a = Array.isArray(at) ? at : isPlace(at) ? [at] : [at[this.version]]; return a.filter(Boolean); }
  spot(a, base) {
    let o = a.find ? find(this.b, a.find, a.nth) : num(a.offset); if (o === undefined) return;
    if (!a.find) o = o < 0 ? this.b.length + o : base + o;
    if (a.follow) o = Number(view(this.b)["get" + CALL[a.follow]](o, !(a.big ?? this.file.big)));
    o += a.plus || 0; return o >= 0 && o < this.b.length ? o : undefined;
  }
  async get(c, row, extra) {
    const [a] = this.places(c.at); if (!a) return;
    if (a.script) return this.script.read(this.model, a.script, extra ?? row);
    if (this.json) { const text = new TextDecoder().decode(this.b), n = locate(text, (row === undefined ? "" : row + ".") + a.path); return n ? JSON.parse(text.slice(n.from, n.to)) : undefined; }
    const o = this.spot(a, row || 0); if (o === undefined) return;
    if (a.type === "bit") { const n = (a.bit || 0) + (extra || 0); return this.b[o + (n >> 3)] >> (n & 7) & 1; }
    if (a.type === "text") { const s = this.b.subarray(o, o + a.bytes), text = new TextDecoder(a.encoding === "utf16" ? "utf-16le" : "utf-8").decode(s), end = text.indexOf("\0"); return end < 0 ? text : text.slice(0, end); }
    const v = view(this.b)["get" + CALL[a.type]](o + (extra || 0), !(a.big ?? this.file.big)); return typeof v === "bigint" && v <= 9007199254740991n && v >= -9007199254740991n ? Number(v) : v;
  }
  async put(c, value, row, extra) {
    for (const a of this.places(c.at)) {
      if (a.script) { await this.script.write(this.model, a.script, value, extra ?? row); continue; }
      if (this.json) { const text = new TextDecoder().decode(this.b), n = locate(text, (row === undefined ? "" : row + ".") + a.path); this.b = new TextEncoder().encode(text.slice(0, n.from) + JSON.stringify(value) + text.slice(n.to)); continue; }
      const o = this.spot(a, row || 0);
      if (a.type === "bit") { const n = (a.bit || 0) + (extra || 0), i = o + (n >> 3); this.b[i] = value ? this.b[i] | 1 << (n & 7) : this.b[i] & ~(1 << (n & 7)); continue; }
      if (a.type === "text") {
        const s = a.encoding === "utf16" ? Uint8Array.from([...value].flatMap((ch) => [...ch].flatMap((_, i) => [ch.charCodeAt(i) & 255, ch.charCodeAt(i) >> 8]))) : new TextEncoder().encode(value);
        if (s.length > a.bytes) throw new Error("This text is too long."); this.b.fill(0, o, o + a.bytes); this.b.set(s, o); continue;
      }
      if (RANGE[a.type] && (value < RANGE[a.type][0] || value > RANGE[a.type][1])) throw new Error(`${value} does not fit in ${a.type}.`);
      view(this.b)["set" + CALL[a.type]](o + (extra || 0), a.type.endsWith("64") && a.type[0] !== "f" ? BigInt(Math.round(value)) : value, !(a.big ?? this.file.big));
    }
  }
  // What the player sees
  async show(c, row) {
    const v = await this.get(c, row); if (v === undefined || v === null) return v;
    if (c.kind === "switch") return typeof v === "boolean" ? v : v === (c.on ?? 1);
    if (!c.store) return v;
    return Number(((Number(v) - (c.store.plus || 0)) / (c.store.times || 1)).toPrecision(12));
  }
  async set(c, value, row) {
    if (c.kind === "switch") value = c.at.script || this.json && typeof (await this.get(c, row)) === "boolean" ? !!value : value ? c.on ?? 1 : c.off ?? 0;
    if (c.kind === "number" || c.kind === "time") { const { min = 0, max } = await this.limits(c, row); if (value < min || value > max) throw new Error(`${value} is outside ${min} to ${max}.`); if (c.store) { value = value * (c.store.times || 1) + (c.store.plus || 0); if (!this.places(c.at)[0].type?.startsWith("f")) value = Math.round(value); } }
    await this.put(c, value, row);
  }
  async limits(c, row) { const l = c.limits === "script" ? await this.script.limits(this.model, c.at.script, row) : c; return l?.tried === undefined || Array.isArray(l.tried) ? l : { ...l, tried: [l.tried, l.tried] }; }
  // For actions: the limit of the game, if the control goes further than the game does.
  async usual(c, which) { const l = await this.limits(c), usual = l.game || l.tried; return usual ? usual[which === "min" ? 0 : 1] : l[which] ?? 0; }
  async options(c, row) { return c.options === "script" ? this.script.options(this.model, c.at.script, row) : c.options || this.lists[c.list]; }
  // Tables. A table inside a row gets the ID of that row as parent.
  async list(c, parent) {
    const r = c.rows; if (r.script) return (await this.script.rows(this.model, r.script, parent)).map((x) => (x !== null && typeof x === "object" ? x : { id: x }));
    if (this.json) { const p = (parent === undefined ? "" : parent + ".") + r.path; return (locate(new TextDecoder().decode(this.b), p)?.parts || []).map((_, i) => ({ id: `${p}[${i}]` })); }
    const n = r.count ? await this.get({ at: r.count }, parent) : r.most, first = (parent || 0) + num(r.offset), all = [];
    for (let i = 0; i < n; i++) { const o = first + i * r.size; if (!r.empty || await this.get({ at: { ...r.empty, offset: num(r.empty.offset) } }, o) !== r.empty.is) all.push({ id: o }); }
    return all;
  }
  async rows(c, parent) { return (await this.list(c, parent)).map((x) => x.id); }
  async add(c, value, parent) {
    const r = c.rows; if (r.script) return this.script.add(this.model, r.script, value, parent);
    const list = await this.rows(c, parent); if (r.most && list.length >= r.most) throw new Error("No more entries fit.");
    let row;
    if (this.json) { const p = (parent === undefined ? "" : parent + ".") + r.path, text = new TextDecoder().decode(this.b), n = locate(text, p), at = n.parts.at(-1)?.to ?? n.from + 1; this.b = new TextEncoder().encode(text.slice(0, at) + (n.parts.length ? "," : "") + JSON.stringify(c.add.new) + text.slice(at)); row = `${p}[${n.parts.length}]`; }
    else {
      const first = (parent || 0) + num(r.offset); row = first + list.length * r.size;
      if (r.count) await this.put({ at: r.count }, list.length + 1, parent); else for (row = first; list.includes(row); row += r.size);
      this.b.set(hex(c.add.new), row);
    }
    if (value !== undefined) await this.set(c.columns[0], value, row); return row;
  }
  // With `once`: what is there already, also in the other tables it names.
  async had(c, parent) {
    const all = [], more = (Array.isArray(c.once) ? c.once : []).map((id) => this.editor.groups.flatMap((g) => g.controls).find((x) => x.id === id));
    for (const t of [c, ...more]) for (const row of await this.rows(t, t === c ? parent : undefined)) { const v = await this.show(t.columns[0], row); if (v !== undefined && v !== null) all.push(v); }
    return all;
  }
  async addAll(c, values, parent) {
    const had = new Set(await this.had(c, parent)), want = values.filter((v) => !had.has(v)), most = c.rows.script ? undefined : c.rows.most, room = most ? most - (await this.rows(c, parent)).length : want.length;
    if (want.length && room < 1) throw new Error("No more entries fit.");
    for (const v of want.slice(0, room)) await this.add(c, v, parent);
    return room < want.length ? `Only ${room} of ${want.length} fit` : "";
  }
  async remove(c, row, parent) {
    const r = c.rows; if (r.script) return this.script.remove(this.model, r.script, row, parent);
    if (this.json) { const text = new TextDecoder().decode(this.b), p = locate(text, row.replace(/\[\d+\]$/, "")).parts, i = Number(/\[(\d+)\]$/.exec(row)[1]); const [from, to] = p.length === 1 ? [p[0].from, p[0].to] : i ? [p[i - 1].to, p[i].to] : [p[0].from, p[1].from]; this.b = new TextEncoder().encode(text.slice(0, from) + text.slice(to)); return; }
    if (!r.count) { this.b.fill(0, row, row + r.size); return; }
    const n = (await this.rows(c, parent)).length, end = (parent || 0) + num(r.offset) + n * r.size; this.b.copyWithin(row, row + r.size, end); this.b.fill(0, end - r.size, end); await this.put({ at: r.count }, n - 1, parent);
  }
  // In a row, `when` looks at the columns of the same row first.
  async holds(w, row, columns = []) {
    if (!w) return true; if (w.all) { for (const x of w.all) if (!(await this.holds(x, row, columns))) return false; return true; }
    if (w.any) { for (const x of w.any) if (await this.holds(x, row, columns)) return true; return false; }
    if (w.script) return (await this.script.read(this.model, w.script, row)) === true;
    const own = columns.find((x) => x.id === w.id), v = own ? await this.show(own, row) : await this.show(this.editor.groups.flatMap((g) => g.controls).find((x) => x.id === w.id));
    return (w.is === undefined || v === w.is) && (w.not === undefined || v !== w.not) && (w.least === undefined || v >= w.least) && (w.most === undefined || v <= w.most);
  }
  // true: possible, a text: why not, null: does not exist in this row
  async can(name, row) { return this.script?.can ? this.script.can(this.model, name, row) : true; }
  async controls(usable) {
    const all = [];
    for (const g of this.editor.groups) if ((g.file || this.editor.files[0].id) === this.file.id && await this.holds(g.when)) for (const c of g.controls) if (!usable || await this.holds(c.when)) all.push(c);
    return all;
  }
  async act(c) {
    for (const step of c.do) {
      if (step.run) { await this.run(step.run); continue; }
      const t = (await this.controls()).find((x) => x.id === step.set); if (!t) continue;
      if (t.kind === "flags") for (const e of this.lists[t.list]) await this.flag(t, e.value, step.to === "on");
      else await this.set(t, step.to === "on" ? true : step.to === "off" ? false : step.to === "max" || step.to === "min" ? await this.usual(t, step.to) : step.to);
    }
  }
  async run(name, row) { const said = await this.script.run(this.model, name, row); if (said !== undefined && typeof said !== "string") throw new Error(`run "${name}" has to return a text or nothing`); return said; }
  async flag(c, value, on) { await this.put(c, c.at.script ? !!on : on ? 1 : 0, undefined, value); }
  // What the list of saves shows for this file. A script reads it from the file alone, without opening it.
  static async summary(module, file, raw) {
    const s = await Save.unpacked(module, file, raw), x = await module.script.summary(s.b, s.app); return x;
  }
  async summed() {
    const c = this.file.summary, all = this.editor.groups.flatMap((g) => g.controls), one = async (id) => { const k = all.find((x) => x.id === id), v = await this.show(k); return k.kind === "choice" ? (await this.options(k)).find((e) => e.value === v)?.name : v; };
    const detail = []; for (const id of [c.detail || []].flat()) detail.push(await one(id));
    return { name: String(await one(c.name) ?? ""), detail: detail.filter((x) => x !== undefined && x !== null).join(", "), ...(c.saved ? { saved: await one(c.saved) } : {}), ...(c.order ? { order: await one(c.order) } : {}) };
  }
  // Everything the page shows, to compare before and after. Rows are named by their place, or by their ID.
  async values(byId) {
    const all = {};
    const table = async (c, parent, name) => {
      let i = 0;
      for (const { id: row } of await this.list(c, parent)) {
        const here = `${name} > ${byId ? row : i + 1}`; i++;
        for (const k of c.columns) if (k.kind === "table") await table(k, row, `${here} > ${k.id}`); else if (k.kind !== "action") all[`${here} > ${k.id}`] = await this.holds(k.when, row, c.columns) ? await this.show(k, row) : null;
      }
      all[`${name} > rows`] = i;
    };
    for (const c of await this.controls()) {
      if (c.kind === "flags") for (const e of this.lists[c.list]) all[`${c.id} > ${e.name}`] = !!(await this.get(c, undefined, e.value));
      else if (c.kind === "table") await table(c, undefined, c.id);
      else if (c.at) all[c.id] = await this.show(c);
    }
    return all;
  }
  async finish() {
    if (this.file.script) this.b = await this.script.close(this.model, this.app);
    this.levels[this.levels.length - 1] = this.b;
    const sums = (n) => { for (const c of this.file.checksums || []) if ((c.layer ?? this.levels.length - 1) === n) this.store(c); };
    for (let i = this.levels.length - 1; i >= 0; i--) {
      sums(i); if (!i) break;
      const layer = this.file.layers[i - 1], from = num(layer.from || 0), plain = this.level(i), before = this.levels[i - 1].slice(0, from); let body;
      if (layer.kind === "xor") { const key = hex(layer.key); body = plain.map((x, k) => x ^ key[k % key.length]); }
      else if (layer.kind.startsWith("aes")) body = sys.cipher(layer, plain, false);
      else if (layer.kind === "base64") body = new TextEncoder().encode(btoa(Array.from(plain, (x) => String.fromCharCode(x)).join("")));
      else body = await sys.pack(layer.kind, plain);
      for (const [k, n] of [["unpacked", plain.length], ["packed", body.length]]) if (layer[k]) view(before)["set" + CALL[layer[k].type]](num(layer[k].offset), n, !(layer[k].big ?? this.file.big));
      this.levels[i - 1] = join([before, body]);
    }
    return this.levels.length === 1 ? this.b : this.levels[0];
  }
}

// ---------- Checker ----------
const problems = [], notes = [], bad = (t) => problems.includes(t) || problems.push(t), text = (e) => String(e?.message || e);
function checkList(e, n, l) {
  if (!Array.isArray(l) || l.some((x) => x.value === undefined || !x.name)) return bad(`List ${n}: every entry needs value and name.`);
  if (new Set(l.map((x) => x.value)).size !== l.length) bad(`List ${n}: a value exists twice.`);
  for (const x of l) { noted(`List ${n}, ${x.name}`, x.note); tagged(e, `List ${n}, ${x.name}`, x.tag); for (const k of Object.keys(x.stats || {})) if (!e.stats?.some((y) => y.id === k)) bad(`List ${n}: ${k} is not in stats.`); }
}
// The limits have to fit into the save, and those of the game into them.
function range(l, at = l.at) {
  const game = l.game, tried = l.tried === undefined || Array.isArray(l.tried) ? l.tried : [l.tried, l.tried];
  if (game && !(game.length === 2 && game[0] < game[1] && game[0] >= l.min && game[1] <= l.max)) return "game has to be [lowest, highest], within min and max.";
  if (tried && !(tried.length === 2 && tried[0] <= tried[1] && tried[0] >= l.min && tried[1] <= l.max)) return "tried has to be [lowest, highest] or a single value, within min and max.";
  const all = !at ? [] : Array.isArray(at) ? at : isPlace(at) ? [at] : Object.values(at), stored = (v) => Math.round(v * (l.store?.times || 1) + (l.store?.plus || 0));
  for (const a of all) { const [low, high] = RANGE[a.type] || (/^[ui]64$/.test(a.type) ? [a.type === "u64" ? 0 : -Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER] : [-Infinity, Infinity]); if (stored(l.min) < low || stored(l.max) > high) return `min and max do not fit in ${a.type}.`; }
}
const TONES = ["good", "warning", "danger"];
function noted(where, note) {
  if (note === undefined) return;
  if (typeof note?.text !== "string" || !note.text.trim()) return bad(`${where}: a note needs a text.`);
  if (!TONES.includes(note.tone)) bad(`${where}: the tone of a note has to be ${TONES.join(", ")}.`);
  if (note.text.length > 80) bad(`${where}: a note has to be one short line, 80 characters at most.`);
}
const ICONS = "bag bolt book car chart clock coin fight fire flag flask food gem heart home horse key leaf lock magic map music paw people person save settings shield ship shirt star target tools trophy world".split(" ");
function helped(where, help) { if (help !== undefined && (typeof help !== "string" || !help.trim() || help.length > 400)) bad(`${where}: help has to be a text of up to 400 characters.`); }
/** Headings, symbols, explanations and Max All. */
function divided(e) {
  const apart = (names) => names.filter((n, i) => n !== undefined && n !== names[i - 1] && names.indexOf(n) < i);
  const bare = (e.groups || []).filter((g) => g.icon === undefined).map((g) => g.name); if (bare.length) notes.push(`No symbol: ${bare.join(", ")}. An icon is recommended.`);
  for (const a of new Set(apart((e.groups || []).map((g) => g.area)))) bad(`The groups of the area ${a} have to stand together.`);
  for (const g of e.groups || []) {
    named(`Group ${g.name}`, g); const at = `Group ${g.name}`, controls = g.controls || [], used = new Set(controls.map((c) => c.section));
    helped(at, g.help); if (g.icon !== undefined && !ICONS.includes(g.icon)) bad(`${at}: there is no symbol ${g.icon}.`);
    for (const s of new Set(apart(controls.map((c) => c.section)))) bad(`${at}: the controls of the section ${s} have to stand together.`);
    for (const [name, s] of Object.entries(g.sections || {})) {
      if (!used.has(name)) bad(`${at}: no control is in the section ${name}.`);
      helped(`${at}, ${name}`, s.help); noted(`${at}, ${name}`, s.note); named(`${at}, ${name}`, s);
      const numbers = controls.filter((c) => c.section === name && c.kind === "number");
      if (s.all && !numbers.length) bad(`${at}, ${name}: Max All needs numbers.`);
      if (s.all) for (const c of numbers) limited(`${at}, ${c.id}`, c);
    }
    const inside = (c, where) => { helped(where, c.help); for (const k of c.columns || []) { if (k.section !== undefined) bad(`${where}, ${k.id}: a column has no section.`); named(`${where}, ${k.id}`, k, true); if (k.line !== undefined && k.kind !== "info") bad(`${where}, ${k.id}: only an info can have line.`); if (k.kind === "number" && k.all) limited(`${where}, ${k.id}`, k); inside(k, `${where}, ${k.id}`); } };
    for (const c of controls) { if (c.kind !== "flags") named(`${at}, ${c.id}`, c); if (c.kind === "number" && c.all) bad(`${at}, ${c.id}: Max All is for a section or a column.`); inside(c, `${at}, ${c.id}`); }
  }
}
/** What the button for Max All says, and the label Not Tested. */
function named(where, x, column) {
  if (x.allName !== undefined && (typeof x.allName !== "string" || !x.allName.trim() || x.allName.length > 20)) bad(`${where}: allName has to be a text of up to 20 characters.`);
  if (x.allName !== undefined && x.all !== true) bad(`${where}: allName needs all: true beside it.`);
  if (column && x.all === true && !x.allName) notes.push(`${where}: Max All does not say what it raises. Give it an allName, such as "Max ${x.name}".`);
  if (x.untested !== undefined && typeof x.untested !== "boolean") bad(`${where}: untested has to be true or false.`);
}
function limited(where, c) { if (!c.game && c.tried === undefined && c.limits !== "script") bad(`${where}: Max All needs the limit of the game, so game, tried or limits: "script".`); }
function tagged(e, where, tag) { if (tag !== undefined && !e.filters?.some((f) => f.tag === tag)) bad(`${where}: the tag ${tag} has no filter.`); }
function structure(m, name, source) {
  const e = m.editor; if (!e) return bad("There is no `export const editor`.");
  if (/^\s*import\b|\bimport\s*\(/m.test(source)) bad("The file must not import anything.");
  if (!/^PPSA\d{5} .+\.js$/.test(name)) bad(`The file name has to be like "PPSA00001 Example Quest.js".`);
  if (e.format !== 1) bad("format has to be 1.");
  for (const k of ["name", "version", "status", "files", "groups"]) if (!e[k]) bad(`${k} is missing.`);
  if (e.version && !/^\d+(\.\d+)*$/.test(e.version)) bad("version has to be a text like \"1.0\".");
  if (!["tested", "beta"].includes(e.status)) bad("status has to be tested or beta.");
  const files = new Set((e.files || []).map((f) => f.id)), seen = new Set(), whens = [];
  for (const f of e.files || []) { if (!f.match) bad(`File ${f.id}: match is missing.`); if (!f.check?.length) bad(`File ${f.id}: check is missing.`); if (f.script && !(m.script?.open && m.script?.close)) bad(`File ${f.id}: the script needs open and close.`); }
  const one = (c, where, scripted, column) => {  // column: all columns of the table
    const at = `${where}, ${c.id || c.name || "?"}`, need = (ok, t) => { if (!ok) bad(`${at}: ${t}`); };
    need(/^[a-z0-9-]+$/.test(c.id || ""), "id has to be small letters, digits and -."); need(c.name, "name is missing."); noted(at, c.note); need(KINDS.includes(c.kind), `unknown kind ${c.kind}.`);
    if (!column) { need(!seen.has(c.id), "this id exists twice."); seen.add(c.id); }
    if (c.detail) need(!/[.!]$/.test(c.detail), "detail ends without a full stop.");
    if (!["table", "action"].includes(c.kind)) need(c.at, "at is missing.");
    if (c.kind === "number") need(c.limits === "script" || c.min < c.max, "min and max are needed, min below max.");
    if (c.kind === "number") { const e = range(c); if (e) need(false, e); }
    if (c.kind === "time") need(c.max && ["milliseconds", "seconds", "minutes", "frames"].includes(c.unit), "unit and max are needed.");
    if (c.kind === "choice") need(c.options || e.lists?.[c.list], "options or an existing list is needed.");
    if (c.kind === "flags") need(e.lists?.[c.list], "an existing list is needed.");
    if (c.kind === "action" && !column) need(c.do?.length, "do is missing.");
    if (c.when) { need(c.why || column, "when needs why."); whens.push([at, c.when, column]); }
    if (column && c.kind === "action") need(c.run && m.script?.run, "run is missing.");
    if (c.at) { const a = Array.isArray(c.at) ? c.at : isPlace(c.at) ? [c.at] : Object.values(c.at); for (const p of a) { need(!!p.script === !!scripted, scripted ? "this file is opened by the script, so at needs script." : "at can only use script if the file has script: true."); if (!p.script && !p.path) need(p.type, "at needs a type."); } }
    if (c.kind === "table") { need(c.rows && c.columns?.length, "rows and columns are needed."); need(!!c.rows?.script === !!scripted, "rows and the file have to use the script both, or none of them."); if (c.add) need(!scripted || m.script.add, "the script needs add."); if (c.delete) need(!scripted || m.script.remove, "the script needs remove."); if (c.untestedDelete !== undefined) need(c.untestedDelete === true && c.delete, "untestedDelete is true, beside delete."); if (c.once !== undefined) once(c, need); for (const k of c.columns || []) one(k, at, scripted, c.columns); }
  };
  // Each thing exists only once, also in the other tables that are named.
  const once = (c, need) => {
    const first = c.columns?.[0], tables = (e.groups || []).flatMap((g) => g.controls || []).filter((x) => x.kind === "table" && x.id !== c.id);
    need(c.add, "once needs add."); need(first?.kind === "choice" && first.list, "once needs a choice with a list as the first column.");
    need(c.once === true || Array.isArray(c.once) && c.once.length, "once has to be true, or the IDs of other tables in which the things can be, too.");
    for (const id of Array.isArray(c.once) ? c.once : []) need(tables.find((x) => x.id === id)?.columns?.[0]?.kind === "choice", `once names ${id}, which is not a table with a choice as the first column.`);
  };
  for (const g of e.groups || []) { noted(`Group ${g.name}`, g.note); if (g.file && !files.has(g.file)) bad(`Group ${g.name}: file ${g.file} does not exist.`); if (g.when) whens.push([g.name, g.when]); const f = e.files?.find((x) => x.id === (g.file || e.files[0].id)); for (const c of g.controls || []) one(c, g.name, f?.script); }
  divided(e);
  for (const f of e.filters || []) if (!f.tag || !f.name) bad("filters: tag and name are needed.");
  for (const f of e.filters || []) if (f.script && !m.script?.tagged) bad(`filters, ${f.tag}: the script needs tagged.`);
  for (const f of e.files || []) if (f.summary === "script") { if (!m.script?.summary) bad(`File ${f.id}: the script needs summary.`); }
    else if (f.summary) for (const id of [f.summary.name, f.summary.detail || [], f.summary.saved || [], f.summary.order || []].flat()) if (!seen.has(id)) bad(`File ${f.id}: summary names ${id}, which does not exist.`);
  for (const f of e.stats || []) if (!f.id || !f.name) bad("stats: id and name are needed.");
  for (const f of e.files || []) if (f.otherwise && !f.versions?.[f.otherwise]) bad(`File ${f.id}: otherwise has to be one of versions.`);
  const known = (w, own) => w.all || w.any ? (w.all || w.any).every((x) => known(x, own)) : w.script ? true : seen.has(w.id) || own?.some((x) => x.id === w.id);
  for (const [at, w, own] of whens) if (!known(w, own)) bad(`${at}: when names a control that does not exist.`);
  for (const g of e.groups || []) for (const c of g.controls || []) for (const d of c.do || []) if (d.set && !seen.has(d.set)) bad(`${g.name}, ${c.id}: do names ${d.set}, which does not exist.`);
  for (const [n, l] of Object.entries(e.lists || {})) if (l !== "script") checkList(e, n, l);
  for (const w of ["fetch(", "XMLHttpRequest", "WebSocket", "localStorage", "Math.random", "Date.now", "new Date", "require(", "document.", "window."]) if (source.includes(w)) notes.push(`The file contains \`${w}\`. It must never be used while the app runs it.`);
}
const fits = (f, name) => new RegExp("^" + f.match.replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".") + "$", "i").test(name);
const differ = (a, b) => [...new Set([...Object.keys(a), ...Object.keys(b)])].filter((k) => words(a[k]) !== words(b[k]));

async function trial(m, file, raw, label, change) {
  const s = await Save.open(m, file, raw), before = await s.values(true);
  try { await change(s); } catch (e) { bad(`${label}: ${text(e)}`); return null; }
  const now = await s.values(), after = await s.values(true); let again;
  try { again = await (await Save.open(m, file, await s.finish())).values(); } catch (e) { bad(`${label}: the result cannot be opened. ${text(e)}`); return null; }
  const lost = differ(now, again); if (lost.length) bad(`${label}: not the same after saving: ${lost.slice(0, 5).join(", ")}`);
  return differ(before, after);
}

async function run() {
  const args = proc.argv.slice(2), option = (n) => { const i = args.indexOf(n); return i < 0 ? undefined : args.splice(i, 2)[1]; }, out = option("--out"), sets = [];
  for (let s; (s = option("--set"));) sets.push(s);
  const [editorPath, ...saves] = args; if (!editorPath) { console.log("node check-editor.mjs editor.js save1 save2 [--set id=value --out file]"); return; }
  const source = fs.readFileSync(editorPath, "utf8"), report = [`# Report: ${path.basename(editorPath)}`, ""];
  // Like in the app: no internet, no random numbers, nothing of Node.
  const found = new Set(), usable = new Set(), orders = [], tried = new Map(), sides = new Map(), blank = new Map(), print = console.log; const clock = performance, language = new Set(["Object", "Function", "Array", "Number", "parseFloat", "parseInt", "Infinity", "NaN", "undefined", "Boolean", "String", "Symbol", "Date", "Promise", "RegExp", "Error", "AggregateError", "EvalError", "RangeError", "ReferenceError", "SyntaxError", "TypeError", "URIError", "globalThis", "JSON", "Math", "Intl", "ArrayBuffer", "Atomics", "Uint8Array", "Int8Array", "Uint16Array", "Int16Array", "Uint32Array", "Int32Array", "Float32Array", "Float64Array", "Uint8ClampedArray", "BigUint64Array", "BigInt64Array", "DataView", "Map", "BigInt", "Set", "WeakMap", "WeakSet", "WeakRef", "FinalizationRegistry", "Proxy", "Reflect", "Iterator", "SharedArrayBuffer", "decodeURI", "decodeURIComponent", "encodeURI", "encodeURIComponent", "escape", "unescape", "eval", "isFinite", "isNaN", "TextDecoder", "TextEncoder", "WebAssembly", "atob", "btoa", "structuredClone"]);
  for (const k of Object.getOwnPropertyNames(globalThis)) if (!language.has(k)) try { Object.defineProperty(globalThis, k, { value: undefined, configurable: true, writable: true }); } catch { /* stays */ }
  Math.random = () => { throw new Error("Math.random is not allowed"); };
  let m = {}; const copy = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "editor-")), "editor.mjs"); fs.writeFileSync(copy, source);
  try { m = await import(url.pathToFileURL(copy).href); structure(m, path.basename(editorPath), source); }
  catch (e) { const told = child.spawnSync(proc.execPath, ["--check", copy], { encoding: "utf8" }).stderr || String(e?.stack || e); bad(`The file cannot be read. ${told.split("\n").filter((l) => l.trim() && !l.includes("node:") && !l.startsWith("Node.js")).slice(0, 4).map((l) => l.trim()).join(" | ").replaceAll(url.pathToFileURL(copy).href, "line").replaceAll(copy, "line")}`); }
  fs.rmSync(path.dirname(copy), { recursive: true });
  report.push(`- Version: ${m.editor?.version}`, `- Size: ${Math.ceil(source.length / 1024)} KB`, `- Status: ${m.editor?.status}`, `- Saves tried: ${saves.length}`);
  if (problems.length === 0) for (const p of saves) {
    const own = path.basename(p), name = `Save ${saves.indexOf(p) + 1}`, raw = new Uint8Array(fs.readFileSync(p)), file = m.editor.files.find((f) => fits(f, own)) || (m.editor.files.length === 1 ? m.editor.files[0] : null);
    report.push("", `## ${name}`, ""); if (!file) { bad(`${name}: no entry in files fits.`); continue; }
    if (!fits(file, own)) notes.push(`${name}: its file name does not fit ${file.match}, tried anyway.`);
    let s, start = clock.now(); try { s = await Save.open(m, file, raw); } catch (e) { bad(`${name}: not opened. ${text(e)}`); continue; }
    for (const [n, l] of Object.entries(s.lists)) checkList(m.editor, n, l);
    if (s.warning) report.push(`- Opened with a warning: ${s.warning}`);
    if (file.summary) try {
      if (file.summary === "script") await Save.summary(m, file, raw); // the first time may prepare something
      const at = clock.now(), x = file.summary === "script" ? await Save.summary(m, file, raw) : await s.summed(), took = Math.round(clock.now() - at);
      if (!x || typeof x.name !== "string" || !x.name) bad(`${name}: the summary has no name.`);
      else {
        if (x.detail !== undefined && typeof x.detail !== "string") bad(`${name}: detail of the summary has to be a text.`);
        if (x.order !== undefined && typeof x.order !== "number") bad(`${name}: order of the summary has to be a number.`);
        if (x.saved !== undefined && x.saved !== null && !(typeof x.saved === "number" ? x.saved > 0 && x.saved < 1e10 : /^\d{4}-\d\d-\d\dT\d\d:\d\d/.test(x.saved))) bad(`${name}: saved of the summary has to be like 2026-12-31T09:49, or the seconds since 1970 in UTC.`);
        report.push(`- Summary: ${["name", "detail", "saved", "order"].filter((k) => x[k] !== undefined && x[k] !== null && x[k] !== "").join(", ")}, read in ${took} ms`); if (file.summary === "script" && took > 50) notes.push(`${name}: the summary took ${took} ms. It should not open the whole save.`);
        if (x.order !== undefined) orders.push(`${file.id} ${x.order}`);
      }
    } catch (e) { bad(`${name}: the summary could not be read. ${text(e)}`); }
    if (file.script) for (const f of m.editor.filters || []) if (f.script) for (const n of Object.keys(s.lists)) { const v = await s.script.tagged(s.model, f.tag, n); if (!Array.isArray(v) || v.some((x) => !s.lists[n].some((y) => y.value === x))) bad(`${name}, filter ${f.tag}: tagged has to return values of the list ${n}.`); }
    report.push(`- File: ${file.id}, opened in ${Math.round(clock.now() - start)} ms${s.version ? `, version ${s.version}` : ""}`);
    const values = await s.values(), missing = Object.keys(values).filter((k) => (values[k] === undefined || values[k] === null) && !k.includes(" > "));
    report.push(`- Controls: ${(await s.controls()).length}, values: ${Object.keys(values).length}`); if (missing.length) report.push(`- Not found in this save: ${missing.join(", ")}`); for (const k of Object.keys(values)) if (!missing.includes(k)) found.add(k.split(" > ")[0]);
    if (sets.length) {
      for (const one of sets) { const [id, v] = one.split(/=(.*)/s), c = (await s.controls()).find((x) => x.id === id); if (!c) { bad(`--set ${id}: there is no such control.`); continue; } if (c.kind === "action") await s.act(c); else await s.set(c, v === "true" ? true : v === "false" ? false : v !== "" && !isNaN(v) ? Number(v) : v); }
      if (out) { fs.writeFileSync(out, await s.finish()); print(`Written: ${out}`); } continue;
    }
    // 1. Open and save without a change
    const kept = Uint8Array.from(s.b); let done, plain;
    try { done = await s.finish(); plain = await Save.open(m, file, done); } catch (e) { bad(`${name}: cannot be opened again after saving without a change. ${text(e)}`); continue; }
    const first = (await Save.open(m, file, raw)).model, equal = !differ(values, await plain.values()).length, label = "- Opening and saving without a change: ";
    if (same(done, raw)) report.push(label + "every byte is the same");
    else if (equal && (file.script ? util.isDeepStrictEqual(first, plain.model) : same(plain.b, kept))) report.push(label + "the content is the same, it is only packed differently");
    else if (equal && same(done, await (await Save.open(m, file, done)).finish())) { report.push(label + "the values are the same, but not every byte"); notes.push(`${name}: find out what differs after saving without a change, and write down why it is right.`); }
    else bad(`${name}: opening and saving without a change gives something else.`);
    // 2. Every control, each time from the original save
    s = await Save.open(m, file, raw); let count = 0; const save = saves.indexOf(p) + 1, top = (k) => k.split(" > ")[0], into = (map, k, v) => map.set(k, (map.get(k) || new Set()).add(v));
    const put = async (x, c, v, row) => { await x.set(c, v, row); const now = await x.show(c, row); if (typeof v === "number" ? !(Math.abs(Number(now) - v) <= Math.max(1, Math.abs(v)) / 1000) : now !== v) throw new Error(`set to ${v}, but then it shows ${now}`); };
    const go = async (id, label, change, must, row) => {  // must: the new value is another one, so something has to change
      count++; if (!tried.has(id)) tried.set(id, false);
      const all = await trial(m, file, raw, `${name}, ${label}`, change); if (!all) return true; if (must && !all.length) bad(`${name}, ${label}: setting it changes nothing.`); if (all.length) tried.set(id, true);
      if (!actions.has(id)) for (const k of new Set(all.map(top))) if (k !== top(id)) into(sides, `${id} also changes ${k}`, save);
      if (row !== undefined && all.some((k) => k.startsWith(top(id) + " > ") && !k.endsWith(" > rows") && !k.includes(` > ${row} > `))) into(sides, `${id} also changes other rows`, save);
      return all.length > 0;
    };
    const actions = new Set((await s.controls()).filter((c) => c.kind === "action").map((c) => c.id)), choices = (l) => l.filter((e) => e.choose !== false);
    const table = async (c, parent, id) => {
      const list = await s.list(c, parent), first = c.columns[0]; for (const r of list) { tagged(m.editor, `${name}, ${id}`, r.tag); if (![undefined, true, false].includes(r.delete) && typeof r.delete !== "string") bad(`${name}, ${id}: delete of a row is false or a text.`); }
      if (new Set(list.map((r) => r.id)).size !== list.length) bad(`${name}, ${id}: two rows have the same ID.`);
      for (const k of c.columns) {
        const own = `${id} > ${k.id}`, usable = async (r) => s.holds(k.when, r, c.columns);
        if (k.kind === "info") continue;
        if (k.kind === "table") { let best; for (const r of list) if ((await s.rows(k, r.id)).length) { best = r; break; } if (best || list.length) await table(k, (best || list[0]).id, own); continue; }
        if (k.kind === "action") { if (!tried.has(own)) tried.set(own, false); let n = 0; for (const r of list) if (n < 25 && await usable(r.id) && await s.can(k.run, r.id) === true) { n++; if (await go(own, own, (x) => x.run(k.run, r.id))) break; } continue; }
        let row, now; for (const r of list) if (await usable(r.id)) { now = await s.show(k, r.id); if (now !== undefined && now !== null) { row = r.id; break; } }
        if (row === undefined) continue;
        if (k.kind === "choice" && k.list) for (const r of list) { const v = await s.show(k, r.id); if (v !== undefined && v !== null && !s.lists[k.list].some((e) => e.value === v)) into(blank, own, v); }
        if (k.kind === "flags") { bad(`${id}, ${k.id}: flags cannot be a column. Use a table inside the row.`); continue; }
        const o = k.kind === "choice" ? choices(await s.options(k, row)) : null, limits = o || ["switch", "text"].includes(k.kind) ? {} : await s.limits(k, row); if (k.limits === "script") { const e = range(limits, null); if (e) bad(`${own}: ${e}`); }
        const v = k.kind === "switch" ? !now : o ? (o.find((e) => e.value !== now) || o[0])?.value : k.kind === "text" ? (now === "A" ? "B" : "A") : now === limits.max ? limits.min ?? 0 : limits.max;
        if (v !== undefined) await go(own, own, (x) => put(x, k, v, row), v !== now, row);
      }
      const had = new Set(c.once ? await s.had(c, parent) : []), more = c.add && first.kind === "choice" ? choices((await s.options(first)) || []).map((e) => e.value).filter((v) => !had.has(v)) : [];
      if (c.once && had.size !== (await s.had(c, parent)).length) notes.push(`${name}, ${id}: something is there twice. Find out whether each thing really exists only once.`);
      if (c.once && more.length) await go(`${id} > Add All`, `${id}, Add All`, async (x) => { const said = await x.addAll(c, more, parent), now = new Set(await x.had(c, parent)); if (!said && !more.every((v) => now.has(v))) throw new Error("some of them were not added"); });
      if (c.add && !(c.once && !more.length)) await go(`${id} > add`, `${id}, add`, async (x) => { const o = more[0], r = await x.add(c, o, parent); if (!(await x.rows(c, parent)).includes(r)) throw new Error("add has to return the ID of the new row, or of the row that got more"); });
      const free = list.filter((r) => r.delete !== false);
      if (c.delete && free.length) for (const r of new Set([free[0], free.at(-1)])) await go(`${id} > delete`, `${id}, delete`, async (x) => { const old = await x.rows(c, parent), placed = old.every((id, i) => id === i); await x.remove(c, r.id, parent); const now = await x.rows(c, parent); if (placed ? now.length >= old.length : now.includes(r.id)) throw new Error("the row was not deleted"); });
    };
    for (const c of await s.controls(true)) {
      const now = values[c.id]; usable.add(c.id);
      if (c.kind === "table") { await table(c, undefined, c.id); continue; }
      if (c.kind === "action") { if (!tried.has(c.id)) tried.set(c.id, false); let able = c.do.some((d) => d.set); for (const d of c.do) if (d.run && await s.can(d.run) === true) able = true; if (able) await go(c.id, c.id, (x) => x.act(c)); continue; }
      if (["info"].includes(c.kind) || c.kind !== "flags" && (now === undefined || now === null)) continue;
      if (c.kind === "flags") { const l = choices(s.lists[c.list]); for (const e of new Set([l[0], l.at(-1)])) await go(c.id, `${c.id} > ${e.name}`, async (x) => x.flag(c, e.value, !(await x.get(c, undefined, e.value)))); if (c.all !== false) await go(c.id, `${c.id}, all on`, async (x) => { for (const e of l) await x.flag(c, e.value, true); }); }
      else if (c.kind === "switch") await go(c.id, c.id, (x) => put(x, c, !now), true);
      else if (c.kind === "text") await go(c.id, c.id, (x) => put(x, c, now === "A" ? "B" : "A"), true);
      else if (c.kind === "choice") { const o = choices(await s.options(c)); if (c.list && !s.lists[c.list].some((e) => e.value === now)) into(blank, c.id, now); for (const e of new Set([o[0], o.at(-1)])) if (e && e.value !== now) await go(c.id, `${c.id} = ${e.name}`, (x) => put(x, c, e.value), true); }
      else for (const k of ["min", "max"]) { if (c.limits === "script") { const e = range(await s.limits(c), null); if (e) bad(`${c.id}: ${e}`); } const v = (await s.limits(c))[k] ?? 0; if (v !== now) await go(c.id, `${c.id} = ${v}`, (x) => put(x, c, v), true); }
    }
    report.push(`- Changes tried: ${count}`);
    // 3. What has to be refused
    for (const [what, b] of [["a file of zeros", new Uint8Array(raw.length)], ["half of the save", raw.slice(0, raw.length >> 1)], ["a save without its last tenth", raw.slice(0, Math.floor(raw.length * 0.9))]]) try { await Save.open(m, file, b); bad(`${name}: ${what} was opened. It has to be refused.`); } catch { report.push(`- Refused: ${what}`); }
  }
  if (!sets.length) {
    const never = [...tried].filter(([, done]) => !done).map(([id]) => id);
    if (saves.length && !problems.length) for (const c of m.editor.groups.flatMap((g) => g.controls)) if (!usable.has(c.id) && !["info"].includes(c.kind)) never.push(`${c.id}, could not be used in any save`);
    if (new Set(orders).size !== orders.length) notes.push("Two saves have the same order in the summary. That is only right if it is the same save.");
    if (sides.size) report.push("", "## Also Changed", "", "Each line has to be intended.", "", ...[...sides].map(([t, n]) => `- ${t}, in ${n.size === saves.length ? "every save" : `save ${[...n].join(", ")}`}`));
    if (never.length) report.push("", "## Not Proven", "", "These did nothing in any of the saves. Try them with a save in which there is something to do, or say in the report how they were proven.", "", ...never.map((id) => `- ${id}`));
    for (const [id, all] of blank) notes.push(`${id}: ${all.size} ${all.size === 1 ? "value has" : "values have"} no name in the list. Add them with choose: false.`);
  }
  if (saves.length && !problems.length && !sets.length) { const never = m.editor.groups.flatMap((g) => g.controls).filter((c) => !["action"].includes(c.kind) && !found.has(c.id) && (usable.has(c.id) || c.kind === "info")).map((c) => c.id); if (never.length) notes.push(`Not found in any save, so not tried: ${never.join(", ")}`); }
  report.splice(2, 0, problems.length ? `**${problems.length} ${problems.length === 1 ? "problem" : "problems"}**` : saves.length > 1 ? "**No problems found**" : "**No problems found, but try at least two saves**", "");
  if (problems.length) report.push("", "## Problems", "", ...problems.map((t) => "- " + t));
  if (notes.length) report.push("", "## Notes", "", ...[...new Set(notes)].map((t) => "- " + t));
  if (!sets.length) { report.push("", "## What Did Not Fit the Format", "", "[To be written by hand. Write **Nothing** if everything fits.]"); fs.writeFileSync("Editor Report.md", report.join("\n") + "\n"); }
  print(report.join("\n")); proc.exitCode = problems.length ? 1 : 0;
}
await run();
```
