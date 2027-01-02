# Handbook

Everything there is to know about GarlicTransfer, in one place: what is planned, how it looks, which words it uses, how it works and how it is made. What changed in each version is in the [Changelog](CHANGELOG.md).

## Where It Stands

### Next Version

Nothing is collected yet.

### Later

- One app for iPad and Mac. It starts with a plan and drawings. Running the iPad app on the Mac is another way to get there.
- Keeping up with new versions of [GarlicTransfer](https://github.com/earthonion/GarlicTransfer).

### Only Tested with a Pretend PS5

These parts passed their tests on a simulated iPad with a pretend PS5 and a pretend GarlicSaves. They still have to prove themselves on real ones.

- **The editors for Kingdom Come: Deliverance II and Assassin's Creed Valhalla.** Whether every change loads in the game.
- **Several jobs at once.** Whether GarlicSaves decrypts one save and encrypts another at the same time. If it refuses, the app does one after the other.
- **An upload or an import that waits** for the end of the one before it.
- **Folders in Import from Files.** Whether the Files app of a real iPad hands over a whole folder.
- **Region / Re-sign** with a save from the other region, and whether the game loads the copy.
- **Two fingers on the covers** of a real iPad: whether it is as smooth as in Photos.
- **The cover that glides** into the page of its game on a real iPad.
- Two games in one upload. Start with small games, and keep the copies on the iPad until both load.
- Signing saves of another account or region as part of the upload.
- Shared saves for a game without a save of one's own, or from another region.
- Cloud backups: how long iPadOS goes on sending, and whether a finished backup can be deleted.
- **Console settings.** The upload stops when the PS5 asks for them. Whether a PS5 only asks when more than Saved Data is selected is not known yet. If an upload stops although only Saved Data is selected, this rule is wrong.
- The plan, the days left and the cloud space of a real account with Priority.
- Whether the 25 GB of the cloud are for all backups together. GarlicTransfer describes it that way.
- The messages for used-up transfer keys and a closed free queue.
- The sizes of shared saves. Without an answer from GarlicSaves, no size is shown.
- Whether GarlicTransfer is listed only once under Data Transfer.

Not tested at all yet:

- **Who Is It For?** in the upload window, with several accounts.
- Uploading a save that says **Owner unknown**.
- Stopping between the two jobs of a region change.

## The Main Ideas

1. **One way for each thing.** The same job looks the same and has the same name everywhere.
2. **Say what happens, nothing more.** Plain words, no small talk, no technical terms outside the log.
3. **Nothing is lost by surprise.** Before something is replaced or deleted, the app says what goes and what stays.
4. **Few menus.** What is used every day is a button. The rest is in one menu, sorted by how often it is needed.
5. **Quiet by default.** The app does little automatically, to save battery, data and space.

## What Was Decided

**Uploads and Backups**

- They are always for a whole game, because the PS5 takes the saves of a game as a whole.
- An upload follows the ticks. Ticked saves go up with their edits, the others go along unchanged.
- Backups on the iPad are normal files, not ZIPs. They share their room with the saves, so only edited files take any. ZIP backups of old versions do not have to be supported.
- **Backup / Restore** shows each set of saves with **Back Up**, and below it everything it can go back to. Every line says what comes back. Nothing has to be opened for that.
- **Restore** asks which saves come back. All are ticked at first, and the others stay as they are. What is there now is backed up first.
- Backing up always covers all saves of a date, so it is in **Manage**. **Restore** is also in the menu of a save, with only that save ticked.
- An upload is for saves only. If the PS5 asks for console settings, the upload ends and nothing is answered. The window says to select only Saved Data.

**Cloud**

- Nothing is sent automatically. The app asks each time whether the original or the edits go to the cloud.
- GarlicSaves is not known to send the space left. The app counts the sizes of all backups in the account, also those it does not list, and takes them from 25 GB.
- From 80% on, the space left is orange, with a triangle. A full cloud says **No space left** and stays orange, because red is for deleting.
- A cloud backup comes back as a version of its own and replaces nothing.
- The files are the same as in GarlicTransfer for Mac and PC.
- While edits are encrypted for it, the window says that the app has to stay open until the upload starts. If iPadOS does not take over the upload, the app sends it itself and says to keep it open.

**Editors**

- Each game is one file in the folder [`Editors`](Editors), and it can be changed without a new version of the app. How one is made is in the [Editor Guide](Editors/Editor%20Guide.md), with a test tool that has the same rules as the app.
- One game ID is enough, because the app knows the IDs of the other regions.
- A save opens at once with the editor on the iPad. Meanwhile the app looks for a newer one, at most once a minute. If there is one, the page changes to it, unless something was changed already. Then it comes with the next save.
- Every editor has a version, which is shown on its page, such as **Editor 1.0, beta**.
- An editor runs in a web view without a page and without access to the internet. The app draws the page, so every game looks the same.
- An editor may offer any value the save can hold. The app warns, and the player decides.
- What the groups are called, their order and their symbols are up to the editor. The guide only recommends.
- What is shown, what is counted and what is saved are always the same. When a change is taken back or made again, the app opens the original and repeats the other changes, because a script can change more than one value.
- Nothing is written before **Save**. The app opens the result again and compares every value first.
- Once everything is saved, **Upload to PS5** takes the place of Save, as long as the edits are not on the PS5. A button beside it exports the file or the save.
- Files up to 64 MB open in the editor. Larger ones only open in **Advanced**.

**The Page of a Game**

- One tree by date instead of two panels. A tap opens a save, and everything else is behind three dots or swiping.
- A save that was decrypted to be opened only opens if the page is still the same. Otherwise the message above the saves offers **Open**.
- Nothing is decrypted automatically, and there is no setting for it. After an import, the app asks which saves to decrypt and shows their size, because some are very large.

**Stopping**

- There is no Pause, only Stop. **Resume** is for work that was interrupted, for example when iPadOS ended the time in the background. The bar then says **Interrupted**.

**Several Things at Once**

- Anything can be started at any time. What cannot run together waits in a queue, and nothing is refused because something else is running.
- The PS5 does one thing at a time. An import or upload that comes later waits, and the app asks before it starts, because somebody has to do a few steps at the PS5.
- A job that fails does not stop the others. Only what needs its result ends with it.
- After the app was closed, waiting jobs do not start automatically. **Activity** offers **Start**.

**Import from Community**

- It is under **Get Saves**. Games are found by their name.
- A shared save goes as a whole, without picking parts.
- **Prepare for My PS5** is the main button, **Import** the second.
- Without a copy of one's own save, a warning is enough. **Download My Save** is beside it.
- There is no voting on shared saves.

**Other Accounts and Regions**

- Saves are signed as part of **Upload to PS5**, not when they are imported.
- **Region / Re-sign** is one window for both: which saves, who they are for, and which region. The app picks the jobs.
- Another region needs a save of that version of the game, because its key goes into the copy. It can be a save in the app, from Community, from the PS5 or from Files, encrypted or decrypted. The app remembers the key of each version, so it is needed once.
- Without such a save there is no region change, because the game would not load the copy. An upload asks for it, too.

**Priority**

- There is no advertising. Priority has its page in Settings, and one link where a free account cannot go on.
- The app shows no prices, because GarlicSaves changes them. They are on its plans page.
- GarlicSaves gives the longer plans one name, so the days left come from the end date, never from the name.
- With 7 days or less and no automatic renewal, the days turn orange, with a triangle.
- The days left and the cloud space are also in PS5 Status. Without Priority or cloud backups, that part is left out.
- The app asks for cloud access again as soon as the plan changes.

**The Free Queue**

- A full free queue does not stop the PS5, because transfer keys have an allowance of their own. **Import from PS5** and uploads without edits only stop when the queue is closed.
- When the transfer keys are used up, the app says so and does not try again.

**GarlicSaves Account**

- To use another account, sign out first. **Sign Out** is at the bottom of the GarlicSaves page, asks first and waits until no job runs. The saves stay on the iPad.
- Signed out, or when the sign-in is no longer valid, the page is empty apart from **Sign In**.
- The page of the account at GarlicSaves opens from the Account line.

**The App Itself**

- PS5 saves only, no PS4.
- iPad only for now. No iPhone version and no translations.
- Mode, Theme, App Icon, Text Size and the covers are on one page, **Appearance**. Only Custom Theme has a page of its own.
- Themes and app icons are named by their colour, without a story.
- Credits are in the README and in [Work by Others](THIRD_PARTY_NOTICES.md), not in the code.

## Words

One name for each thing. If a word is not here, look for the closest one before making up a new one.

### How It Is Written

- **Professional, like the settings of the iPad.** Nothing playful, childish or chatty. The app, the PS5 and the saves are not people: they do not wait, know or do things "by themselves".
- Say what happens and what it means for the person. Leave out everything else.
- Short sentences and everyday words. No small talk, no jokes, no exclamation marks.
- Titles, buttons and questions have capitals, like a headline: **Who Is It For?**
- Sentences and status words only start with a capital: **Edited, 2 files**
- Speak to the reader: **your PS5**, **your saves**.
- A problem says what happened and what to do next.
- If something stays, say so: **Your original stays unchanged.**
- Counting is done properly: **1 save**, **2 saves**, never "save(s)".
- The app is called **GarlicTransfer**, without the name of a device.
- The device is named by the system, so the same text can say **this iPad** or **this Mac**.

### Professional Wording

| Say | Not |
|---|---|
| Automatically, Automatic renewal | By itself |
| No automatic renewal | Does not renew by itself |
| The account of these saves is unknown | Nobody knows whose saves these are |
| No shared saves for this game | Nobody has shared a save for this game yet |
| This save is too large | This save has grown too big |
| No longer exists | Is gone |
| Waiting for your PS5 to accept | Waiting for your PS5 to agree |
| The game of this save is unknown | The save does not say which game it is for |
| Your edits are included | Your edits go along |

### Saves Coming and Going

**Import** is always towards the app. **Upload** is always towards the PS5.

| Say | Not |
|---|---|
| Import from PS5 | Get from PS5 |
| Import from Files, Import from Cloud | |
| Import from Community | Import from the Community |
| Imported from PS5 | Came back from your PS5 |
| Upload to PS5 | Send to PS5 |
| Uploaded to PS5 | Sent to your PS5, On its way |
| Back Up to Cloud | Upload to Cloud |
| Disconnect. Its question is **Disconnect from PS5?** | Finish |
| Imported just now, for a game that came over in this connection | |

### Jobs

| Say | For |
|---|---|
| Decrypt | Opening a save, so its files can be seen |
| Encrypt | Closing it again. It is signed for an account at the same time |
| Re-sign | Signing an encrypted save for another account, without opening it. Written with a hyphen |
| Region / Re-sign | The window for the two below |
| Change Region | Moving a save to the version of the game from another region |
| Backup / Restore | Keeping a whole game, and going back to it |
| Prepare for My PS5 | Getting a shared save ready and going on to the upload |
| Stop | Ending a job. The bar adds which one, such as Stop Decrypting |
| Hide | Closing the window while the job goes on |
| Resume | Going on with a job that was interrupted. There is no Pause |
| Export | Taking a file out of the app |
| Restore | Going back to a backup or to the original |
| Queue, Next | Jobs that start when others are done |

While it runs: **Decrypting**, **Encrypting**, **Re-signing**. For somebody: **Encrypting for Alex**, **Re-signing for Alex**.

### Steps

The four steps at GarlicSaves always have these names:

1. Uploading to GarlicSaves
2. Processing on GarlicSaves
3. Downloading from GarlicSaves
4. Checking the download

If the last one goes wrong: **The download could not be used**.

| Say | Not |
|---|---|
| Preparing | Getting it ready |
| Checking your saves | Having a look |
| Loading cover art | |

### How a Save Is Doing

| Word | Means |
|---|---|
| Encrypted | The way it came from the PS5 |
| Decrypted | It was opened and nothing in it has changed |
| Edited, 2 files | Files in it have changed |
| Not on your PS5 yet | It is new in the app |
| Ready to upload | It is encrypted again |
| Uploaded to PS5 | Done |

In the upload window: **Edited**, **Original**, **Unchanged**, **Uploaded before**, **Shared**.

### Where a Save Is From

| Word | Means |
|---|---|
| From Files | Imported from the Files app |
| From Cloud | From a cloud backup |
| From Community | Shared by somebody else |
| From another account | It belongs to another PSN account |
| Owner unknown | The file does not say whose it is |
| Original from PS5 | The untouched copy, without edits. The same name in every menu |
| Earlier Copies | Older versions of the same game |
| PS5 Backup | A backup the PS5 made automatically |

### Accounts

- The question is always **Who Is It For?**
- The line that shows the account a save goes to is called **Account**.

### Deleting

- **Delete** is for saves, files and backups. **Clear** empties a list, such as **Clear Log**.
- **Is deleted permanently**, not "gone for good".
- Always say what stays: **Nothing on your PS5 is touched.**
- **Remove** takes a line off a list. The save itself stays.
- **Undo Changes** brings a file back. **Put Back** does the same for a deleted one.

### GarlicSaves and Priority

| Say | Not |
|---|---|
| 28 days left, Renews in 12 days | Expires soon |
| Renews automatically, No automatic renewal | |
| 18.8 GB left, 25% of 25 GB used | 6.2 GB of 25 GB |
| Get Priority, Renew Priority, Manage Priority | Buy, Upgrade |
| Free queue | Free line |
| Sign Out | Sign In Again |

### Appearance

| Say | Not |
|---|---|
| Mode | Light or Dark |
| Refresh Covers | New Pictures |
| Display, as the heading in Settings | Look |

### Finding the PS5

| Say | Not |
|---|---|
| Check My PS5 | Look at My PS5 |
| Search Again | Look Again |
| Search This Address | Look There |

### Editors

| Say | Not |
|---|---|
| Editor | Cheats, Trainer |
| Advanced, as a tab beside Editor | Expert |
| Hex Editor, where the game has no editor | |
| Open in Editor | Edit |
| Max All, or what it raises, such as Max Level | Maximum, Best Values |
| Add All, with the number of entries | A button for every kind |
| Outside the limits of the game | Invalid |
| Not Tested | Never tried, Beta. Beta is for a whole editor |

### Covers

The pictures of the games are always **covers**: Smaller Covers, Bigger Covers, Refresh Covers. Never posters.

### Sizes, Speed and Time

One line everywhere, always in this order:

```text
760 MB of 2.0 GB, 3.4 MB/s, about 6 minutes left
```

- Time left is rounded and starts with **about**.
- An amount that is not known is left out, not guessed.

## Look

The colours, corners and button heights are in the code in [`App/Rules.swift`](App/Rules.swift), and every page takes them from there.

### Colours

A colour always has a meaning. Nothing is coloured only to look nice.

| Colour | Means | Dark | Light |
|---|---|---|---|
| Gold | The main button, and what is picked, edited or shared | `#E6BE63` | `#8F6300` |
| Orange | Needs your attention, also in the log | `#FFB04D` | `#A34F00` |
| Red | Deletes or loses something, Stop, Disconnect, points below zero | `#FF6961` | `#C0281E` |
| Green | Done | `#5BD67A` | `#1D7A36` |

- Red buttons are `#B0453B` with white words.
- Gold is the accent of the standard theme. Another theme brings its own accent, which then takes the place of gold. Orange, red and green stay the same in every theme.
- Light pages use the darker colours, because small words in the bright ones are hard to read there.
- Words on a filled button are black or white, whichever is easier to read.
- Colour is never the only sign. A check mark, a triangle or a word says the same.

#### Themes

| Theme | Page | Cards | Accent |
|---|---|---|---|
| Gold (standard) | `#131417` | `#1B1D21` | `#E6BE63` |
| Blue | `#0B0F14` | `#161D27` | `#4A90D9` |
| Red | `#0A1117` | `#16242E` | `#AD5260` |
| Teal | `#101316` | `#1B2328` | `#64D2E0` |
| Purple | `#17101E` | `#281B34` | `#C28AFF` |
| Green | `#101811` | `#18291D` | `#8ADE72` |
| White (light) | `#FAFAFA` | `#F0F3F7` | `#246CA8` |
| Neon | `#000000` | `#101410` | `#39FF14` |

White switches the app to Light and Neon to Dark. Another theme brings back the mode from before.

### Sizes

| Corners | Size |
|---|---|
| Covers and small fields | 9 |
| Rows and answers | 14 |
| Cards and windows | 22 |
| Buttons | Always fully round |

| Button height | Size |
|---|---|
| Inside a row | 36 |
| Normal | 46 |
| Main button of a window | 50 |

Everything that can be tapped is at least about 44 high, even when it looks smaller.

### Buttons

- **Filled in gold:** the one step the window is about. There is only one.
- **Soft:** other steps, such as Hide.
- **Words only:** small steps, such as Later or Change.
- **Red:** see Colours.
- The main button is at the bottom right. Stop or Cancel is on its left.
- **Two buttons side by side are equally wide,** as wide as the longer one needs. The length of a word must not make one of them look more important. If both do not fit, they stand below each other.
- A button that cannot be used yet is grey, and a line nearby says why.

### Menus

- **All menus and lists to pick from are panels of the app** that hang below their button. A system menu would cover it, and looks different.
- They are 248 wide, and every line is 46 high: a symbol and a name, without a description. A shorter menu is read faster.
- **Grey words below a name** are only there when a line cannot be used and says why, such as **Your PS5 was not found**, or when they tell two entries apart, such as the date of a save. That line is 54 high.
- **What is picked has a gold tick.** In a list that sorts, a gold arrow shows the direction, and a second tap turns it. Where several can be picked, the panel stays open.
- Groups are separated by a thin line. Inside a window, the panel is a little lighter than the window.
- What deletes something is at the end, in red and set apart.
- **Only holding a finger on something** opens a menu of the system, because iPadOS lifts it out of the page. The share window, the file picker and the colour picker are also those of the system.
- A tap on a save opens it, so its menu does not have a line for that.

| Menu | Lines |
|---|---|
| Get Saves | Import from PS5, Files, Cloud, Community |
| Manage | Select Saves, Backup / Restore, Region / Re-sign, Delete |
| A date | Upload to PS5, Decrypt All, Export, Delete |
| A save | Files, Upload to PS5, Restore, Export, Delete |
| An encrypted save | Decrypt, Upload to PS5, Export, Details, Delete |
| The files of a save | Select Files, Show in Files, Upload to PS5, Restore, Details, Delete |

## Windows

| Window | Size |
|---|---|
| All windows, whatever their step is | 720 × 700 |
| Questions | 400 wide |
| Activity and PS5 Status, which hang below their buttons | 360 wide |

- The title is at the top left and the X at the top right.
- Closing a window never stops a job. The bar at the bottom brings it back.
- Notes that should be read first have an orange triangle and stand above the buttons.
- iPadOS 17 chooses the size of a window. The sizes above need iPadOS 18 or newer.

### Questions

- Questions are always asked in the app's own window, never in one of the system.
- **One answer:** two buttons side by side, Cancel and what it does. The explanation is text above them. The button is red when something is deleted or lost, and gold otherwise.
- **Several answers:** one row for each, with a line below it that says what it does. Cancel is at the bottom.
- **Which ones?** A question can have a tick for each save, all set at first. Its button needs at least one.
- The button has the name of the action, such as Delete or Restore. It never says Yes.
- **Only to know:** a single OK.

### Motion

One set of times for everything, in `Motion` in [`App/Rules.swift`](App/Rules.swift). Movement shows where something comes from, and is over before anybody waits for it.

| What | How | Seconds |
|---|---|---|
| A question or a notice comes | The page behind it darkens, the box fades in and grows from 94 % | 0.2 |
| It goes | It only fades | 0.15 |
| The bar at the bottom, the bar while selecting | From the lower edge | 0.2 |
| Messages above the saves, the frame for dropped files | As a question | 0.2 |
| Rows that open and close, such as dates, Details and the headings of long lists | They glide, and what is below moves along | 0.25 |
| A game opens | Its cover glides to its place at the top of the game page, and the rest fades. Closing the game is the same, backwards | 0.3 |
| The minus and plus of a number | They come out of the number and go back into it | 0.2 |
| Another group in the editor | It fades | 0.25 |
| An entry or a long list in the editor | In from the right, back from the left | 0.25 |

- Windows, the page of the editor and menus of the system come in the way iPadOS does it. Changing between other whole pages has no movement.
- **The cover of a game** only glides back when everything still stands where it was. After turning the iPad or another order of the games, the pages fade.
- **Two fingers on the covers** change their size as in the Photos app. The covers follow the fingers evenly, from the smallest to the largest. Between two numbers of columns, both are there at the same size, and one fades into the other. The row below the fingers keeps its height, and nothing moves sideways. The words below the covers fade out first and come back last. On letting go, the covers go on to the nearest number of columns, and a quick flick goes one further.
- While the fingers move, only finished pictures are moved and faded. The page below gets its new columns at the end, when nothing moves any more.
- With **Reduce Motion** in the settings of the iPad, everything only fades.

### Long Jobs

- A job shows its steps in a window with a red **Stop** and **Hide**.
- Stop deletes only what is unfinished. The window says so.
- The bar at the bottom shows what runs, how far it is, and Stop with the name of the job.
- Every transfer has the same line in its window, in the bar and in Activity: size, speed and time left.

### Steps and Details

Every window that lists steps uses the same signs:

| Sign | Means |
|---|---|
| Green check mark | Done |
| Gold dot | Running now |
| Grey dot | Still to come |
| Orange triangle | Something went wrong |

- The running step is a dot, not a spinner. A small spinner is only for short checks.
- **Details** opens a list in plain words, with how long each step took.
- Technical lines are only in Copy Log, Share Log and the log page.

## Pages

### Lists

- The list of games only shows games. The saves and their files are on the page of the game.
- The page of a game shows its saves by date. The PS5, the activity and the settings are at the top, and Get Saves, Manage and Upload to PS5 are beside the name of the game.
- **Dates open and close with a tap.** The current saves are open, and several dates can be open at once. A closed date shows where it is from, how many saves it has and what is edited.
- **The second line of a save** says what its newest file is about, such as the quest and the play time, then what was done with it. Without an editor for the game, it says **Decrypted** and the size.
- **The line below the name of the game** says what is not on the PS5 yet. Only then is Upload to PS5 gold.
- **The search** covers the files of all dates. A file that is the same in several copies is listed once.
- **Files** is a page of its own, with the names, dates and sizes of all files of one save.
- **Three dots and swiping** have the same actions. Swiping to the left is Delete, which asks first. To the right are Files and Export.
- **Pick Your Games** keeps a game in the list after its import, with a green check mark and **Imported just now**. It cannot be picked again until the next connection. **Last Copied** is remembered by itself, so it stays right when the import is deleted.
- **Long lists of the same kind are a tree.** Tapping one opens it and closes the other. One is picked, and one set of buttons is at the bottom, such as in Import from Cloud.
- **Select Saves** is in Manage. Selecting a date takes all its saves, also when it is closed.
- Deleting is always the last line of a menu, in red and set apart.

### The Editor

- The tabs **Editor** and **Advanced** are at the top. Undo, Redo and Save are beside them, but only when there is something to undo, redo or save. After saving, **Upload to PS5** stands there, and the button for **Export** is always at the end. Save shows the number of changes. One step is one change, and so is holding a minus or plus, or one Max All.
- The box below them changes the file: the five newest, then the older ones by what they are about, with a search. It makes room for the keyboard, but while somebody searches in an open box, the page below stays as it is. The other saves of the same date are below.
- The groups of the editor are on the left, with their symbols, headings and the number of changes in each. In a narrow window, they are a drop-down.
- The lists of a page all look the same. They stand on it with their entries if each has up to eight, or if there is only one. Otherwise, each list is a row that opens a page of its own. A list that cannot be used is a grey row with the reason below it.
- A long list with three or more headings opens and closes them, as a tree does. With more than 60 entries, they start closed. A search opens what it finds.
- **A number has no box, only a thin grey line below it.** A tap opens the keyboard with the number selected, and the line turns gold and a little thicker. It is red when the value does not fit. The **minus is on the left and the plus on the right**, on a page as in a list. They are only there while somebody types, but their place is always free, so the number never moves.
- All numbers of a column or a page are equally wide. A tap on the minus or plus is one step, and holding runs to the limit of the game in about two seconds. More than that has to be typed. The keyboard stays until a tap somewhere else.
- **A text looks the same:** centred, with a line as wide as that of a number on a page. Both grow when the text is longer.
- **Hours and minutes** stand close together. The plus of the hours and the minus of the minutes share one place, because only one of them is open.
- **A drop-down has no line,** only its value and an arrow. The grey text of a value that cannot be changed has no arrow.
- A slider is only there when the editor asks for it. It stands beside the number.
- A section has a small heading with a gap above it. **Max All** is above the column it raises, or at the end of the heading when it raises the whole section. A short list has its buttons beside its heading, a long one beside its search.
- **Add** opens a list with a search. If each thing can exist only once, the list leaves out what is there already, and **Add All** at its end adds everything it shows, with the search and the filters. That is one change, so one Undo takes it back.
- Explanations are behind an ⓘ and open below the name. They are not in a window, so the control stays in sight.
- Notes of the editor are green, orange or red. The app has the colours, and the words say everything without them.
- A row shows two values that can be changed at once. The arrow opens everything else in it.
- What was changed is gold: the value, the number of changes beside its group, and Save. No old values and no other marks, because that gets too busy.
- A value the game itself does not allow says so in orange. What nobody has tried in the game has the label **Not Tested**, an orange outline without a filling, so that it does not look like a button. The app asks once before it saves either of them.
- With unsaved changes, the app asks before the file or the tab changes, or the page closes.
- iPadOS can end the web view of an editor, or the whole app. The app remembers every step and repeats it. After a restart of the app, it asks once whether to restore the changes. If the file itself has changed since then, they are gone.

### Activity and Log

- Activity hangs below the clock at the top and has three parts:
  - **Now:** the PS5, the job that is running and the cloud, each with its figures and **Stop**. Stop ends only that one.
  - **Next:** what waits, in the order it starts. Each line says what it waits for, such as **After the import**, and has an x. What needs the PS5 says that it asks first.
  - **Finished:** what is done and what went wrong.
- It shows only live figures, no totals of the past.
- The log is a full page in plain words, with the technical details below. Its titles sort it.

### Everybody Can Use It

- Every symbol button has a name for VoiceOver. Pictures that only decorate are skipped.
- A row is read as one sentence, not as five pieces.
- Whatever opens and closes says whether it is open or closed.
- The text size can be changed, and rows grow with it.
- Every page also works in half a screen.

## How It Works

### The Way of a Save

1. **Import from PS5.** The iPad connects to the PS5 on the same network. You pick games, and their saves are copied. Nothing on the PS5 is changed.
2. **Decrypt.** GarlicSaves opens the save. The untouched copy stays in the app.
3. **Edit.** The files can be changed in the editor of the game, in the hex editor or in the Files app.
4. **Upload to PS5.** Edited saves are encrypted first. Then the PS5 takes them over through Data Transfer.

The PS5 always takes the saves of a game as a whole. This is why uploads and backups are for a whole game too. Saves you did not tick go along unchanged.

### Signing

Every save belongs to one PSN account, and the PS5 only takes saves of the person who is signed in. **Upload to PS5** therefore signs what belongs to another account:

| The save | What happens | Jobs |
|---|---|---|
| Is yours, no edits | Nothing | 0 |
| Is yours, with edits | Encrypted | 1 |
| Another account, no edits | Re-signed | 1 |
| Another account, with edits | Encrypted for you, which also signs it | 1 |
| Another region, no edits | Decrypted, then encrypted for your version of the game | 2 |
| Another region, with edits | Encrypted for your version of the game | 1 |

The copies made for this are deleted after the upload. Your own copies stay unchanged.

For another region, the app needs the key of that version of the game. It comes from any save of that version, and the app remembers it.

### Several Jobs

| What | How many at once |
|---|---|
| Import from PS5, Upload to PS5, Pairing | One. The next one waits and asks before it starts |
| Decrypt, Encrypt, Re-sign, Change Region | One, or two with Priority, in the order they were started |
| Export, Backup, Restore, Delete, changes to files | One after the other, beside everything else |

- **The PS5 goes first.** It waits only a short time for its keys and needs the network. A job that is running at GarlicSaves comes to its end, and the others start after the transfer. While the PS5 waits for you to pick games, they go on.
- What an upload still needs goes before the other jobs, and so does the second job of a region change.
- **A save is locked while a job needs it.** It can be looked at and exported, but not deleted, restored or saved in the editor.
- When GarlicSaves refuses a job beside one of another kind, the app does one after the other from then on.
- A save that is refused or fails leaves the queue and says why. Two failures in a row stop all jobs, because the reason is probably not the save.

### Backups

- **On the iPad:** a backup covers all saves of a game. Only edited files take extra room, because the untouched copies are kept anyway. The app keeps the last 10 of each game, as normal files in the Files app.
- **In the cloud:** a copy of a whole game on GarlicSaves. It comes back as a version of its own and replaces nothing. GarlicTransfer for Mac and PC reads the same backups.
- Nothing is backed up to the cloud automatically, and the app asks before it uses mobile data.

### Battery, Data and Room

- The search for the PS5 ends after 5 minutes without an answer. **Search Again**, a window that needs the PS5, or coming back to the app starts it again.
- In Low Power Mode, the app does not search for the PS5 automatically.
- Covers are asked for once and then stay on the iPad. A missing one is tried again after an hour, then once a day.
- Temporary files are deleted after each job, when the app goes to the background and when it starts.
- The free space is checked before a download.
- Cloud backups go on while the iPad is locked, because iPadOS does the sending.

### Privacy

- Keys and sign-ins are only in the Keychain of the iPad.
- Keys, passwords, names, accounts and addresses are taken out before a line goes into the log.
- **Privacy Mode** hides names and accounts on the screen.
- The tests only use made-up saves, names and accounts. Real ones never belong in this project.

### Limits

| What | Limit |
|---|---|
| One upload to the PS5 | 4 GB |
| One save at GarlicSaves | 11 GB |
| One cloud backup | 25 GB |
| All cloud backups of an account | 25 GB |
| Transfer keys of a free account | 15 in 12 hours |
| Saves waiting in the free queue | 500 |
| One shared save | 2,000 files and 2 GB |
| Backups on the iPad | The last 10 of each game |

- The PS5 needs about 30 seconds to find the app and about 15 to list its saves. That is its own delay.
- GarlicSaves tells apps about shared saves for one game at a time. The app remembers the answers for a day.

## Making It

### The Folders

| Folder | What is in it |
|---|---|
| `App` | The pages and windows, in SwiftUI |
| `App/Model` | What the app knows and does |
| `App/Editors` | The page of an editor, and what runs it |
| `App/Resources/EditorRuntime.js` | Reads the files in `Editors`. It has the same code as the test tool in the Editor Guide |
| `Editors` | One file for each game, and the guide |
| `App/Rules.swift` | Colours, corners and button heights |
| `Sources/GarlicCore` | Everything without a screen. It can be tested without an iPad |
| `Sources/GarlicCore/PS5Link` | The connection to the PS5 |
| `Sources/GarlicCore/Service` | The connection to GarlicSaves |
| `Sources/GarlicCore/Files` | Saves, backups and archives |
| `Sources/GarlicCore/Work` | Jobs, their steps and their words |
| `Tests` | Tests of GarlicCore, with a pretend PS5 |
| `Scripts` | The lists of games, and making the IPA |

### From an Idea to a Version

1. Ideas are collected in the list under **Next Version**.
2. What changes on the screen is drawn first.
3. When the list is agreed, it is built in one go.
4. Only what a change touches is tested, with one short test for each part.
5. The version is released, and the list starts empty again.

### Making a Release

1. Raise `MARKETING_VERSION` in `project.yml`. The build number counts up automatically: 605 plus the number of the **App** run.
2. Add the version to the [Changelog](CHANGELOG.md), with the GarlicTransfer version it is based on.
3. Run **App** under Actions. It runs the tests and makes the IPA. The names of the functions are taken out of the app, which makes it much smaller, and kept in a file of their own.
4. Run **Publish** with the number of that run. It makes the release and updates the source for Feather. Releases are only made this way. The file `GarlicTransfer-…-Symbols.zip` in the release turns the addresses of a crash report into names, with `atos` on a Mac. It only fits the build with the same number.
5. Open the source and check the version and the size.

### Good to Know

- This project only gets finished versions. Trying things out and tap tests belong in [GarlicTransfer Tests](https://github.com/Moolynx/GarlicTransfer-Tests), where the tools are explained.
- `rules_check.py` there finds colours, corners, buttons, questions and words that do not keep to this handbook. Run it in the folder of the app.
- The simulators on GitHub are slow. A tap test that runs out of time there is not a bug yet, so run it again.
- Texts take the name of the device from `Here.device`. The tests of GarlicCore run on a Mac, so they must not expect the word iPad.
- The app has its own version numbers.
- Learn from other apps, but build it in its own way.
- Nothing in the app is made for one single game.

## Keeping This File

- Every new idea, rule, word or decision goes in here, and what is no longer true comes out.
- When a version is released, its list moves to the Changelog.
- This page is public. No names, accounts, IDs, addresses or real saves.
