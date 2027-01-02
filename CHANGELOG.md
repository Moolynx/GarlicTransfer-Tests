# Changelog

The app has its own version numbers. Each version says which [GarlicTransfer](https://github.com/earthonion/GarlicTransfer) it keeps up with.

## 1.8.0

2 January 2027, based on GarlicTransfer 0.4.38

**Covers**
- **Two fingers on the covers** change their size evenly all the way, without steps.
- **Opening a game** lets its cover glide to the top of the game page, and back when you close it.

**Windows**
- All windows have the same size.

**Editors**
- All lists of a page look the same, and the ones that cannot be used are grey and say why.
- The search for another file of a save no longer closes the box when the keyboard comes.
- Deleting can say **Not Tested**, too.

**Fixed**
- A save that is ready to upload no longer says "1 file changed" when nothing in it changed.

**Smaller**
- The app needs about 17 MB less on your iPad, which is almost half.

## 1.7.0

1 January 2027, based on GarlicTransfer 0.4.38

**Several Things at Once**
- **Start as many jobs as you like.** What cannot run together waits in a queue, such as decrypting during an import from the PS5. With Priority, two jobs run at once.
- Export, backup, restore and delete no longer wait for other jobs. Only a save that is being worked on is locked.
- **Activity** has three parts: **Now**, **Next** and **Finished**. Every waiting job can be taken out.
- An import or upload can be added while the PS5 is busy. The app asks before it starts.
- One save that does not work no longer stops the others.

**Game Page and Menus**
- All menus are shorter, narrower and look the same, also Sort, View and the filters. Grey words are only there when something cannot be used.
- **Restore** and **Upload to PS5** are in the menu of every save.

**Backup / Restore**
- A simpler window: **Back Up** at the top, and below it everything you can go back to. Every line says what comes back.
- **Restore** asks which saves come back.

**Region / Re-sign**
- One window instead of two: which saves, who they are for, and which region.
- A region change takes the key it needs from a save of the other region: one in the app, from Community, from the PS5 or from Files. The app remembers it.
- **Import from Files** also takes folders.

**Editors**
- After saving, **Upload to PS5** is in the place of Save.
- A new button exports the file or the save.
- **Max All** stands above the column it raises.

**PS5 Status**
- The search for the PS5 ends after 5 minutes, to save battery. **Search Again** starts it again.
- Jobs waiting, saves per minute and users online replace the totals of all jobs.

## 1.6.1

1 January 2027, based on GarlicTransfer 0.4.38

**Editors**
- **Numbers and texts** have no box any more, only a thin line below them. It turns gold while you type.
- **The minus is on the left and the plus on the right**, everywhere. On a page, both were on the left.
- Groups, entries and long lists move in and out, and added and deleted rows glide.
- **Add All** adds everything a list shows, with its search and filters, where each thing can exist only once. What is there already is not offered any more.
- **A save opens at once.** The app looks for a newer editor meanwhile and no longer waits for the answer.
- For editors: the date of a save can also be a number in UTC, and `tried` can be a single value.

**Windows and Buttons**
- Questions, messages and bars all come in and go the same way. With Reduce Motion, they only fade.
- **Pick Your Games** grows out of the window before it instead of jumping to its size.
- Two buttons side by side are equally wide, and **Disconnect from PS5** is now **Disconnect**.

**Covers**
- When two fingers zoom the covers, the top left corner stays where it is, with the same cover in it.

**Import from PS5**
- A game stays in **Pick Your Games** after its import, with a green check mark.
- **Last Copied** is remembered by itself. Before, an older date could come back.

## 1.6.0

1 January 2027, based on GarlicTransfer 0.4.37

**Editors**
- **Numbers** are in small boxes. A tap opens the keyboard, and a minus and a plus appear beside the box. Holding one runs to the limit of the game. A slider is only there when the editor asks for one.
- **Drop-downs** have no box any more, so there is more room for names.
- **Undo and Redo** go one change back and forward. They replace Undo All. Together with Save, they are only there when something was changed.
- **Max All** raises a whole section or a column to the limit of the game, where the editor offers it. It can say what it raises, such as **Max Level**.
- **Not Tested** marks what nobody has tried in the game yet.
- Pages can have sections, explanations behind an ⓘ, and notes in green, orange or red. The list of groups can have headings and symbols.
- Short lists stand on the page of their group, with their buttons beside the heading.
- **Long lists with several headings** open and close, and every heading says how much is below it.
- A line in a list can end with a short summary, such as the number of runes in a weapon.
- Swapping an item and taking the swap back leaves the item as it was. Before, it could lose its level without a word.
- Changes that are not saved yet survive when iPadOS closes the app. It offers to restore them when the same file is opened again.
- The newest file of a save opens right after an editor was loaded for the first time.

**Re-sign and Change Region**
- Both windows are larger.
- From the page of a game, Re-sign only shows this game, and Change Region starts with it.

## 1.5.0

31 December 2026, based on GarlicTransfer 0.4.37

**Editors**
- A game can have an editor with switches, numbers, drop-downs and lists. The first one is for Kingdom Come: Deliverance II, and it is still beta.
- The page of a save has two tabs, **Editor** and **Advanced**. Advanced is the hex editor. Without an editor for the game, there is only the hex editor.
- The box at the top changes to another file of the save, the newest first, or to another save of the same date.
- The app looks for a newer editor when a game or a save is opened. New games and changes need no new version of the app.
- After each change, the file is opened again and compared before it is kept. The original from the PS5 stays as it is.
- With unsaved changes, the app asks before it changes the file or the tab, or closes the page.

**The page of a game**
- All saves are in one list by date. A save shows what its newest file is about, such as the quest and the play time.
- A tap opens a save in the editor. An encrypted save can be decrypted and opened in one step.
- Three dots and swiping offer the rest, for a save and for a whole date.
- **Files** shows all files of a save on a page of its own.
- **Select Saves** is in **Manage**. The search covers all dates.
- The line below the name says what is not on the PS5 yet.

**Buttons and menus**
- Get Saves, Region / Re-sign and Manage open below their button, and every line says what it does. A line that cannot be used says why.
- Pause is gone. **Stop** ends a job, and what was interrupted can be resumed.
- The covers follow two fingers and settle on whole columns.
- After an import with several games, one button selects all of them for decrypting.

## 1.3.0

31 December 2026, based on GarlicTransfer 0.4.37

**GarlicSaves**
- **Settings, GarlicSaves** shows your Priority plan, the days left, the day it ends or renews, and whether it includes cloud backups. With 7 days or less and no automatic renewal, the days turn orange.
- **Get Priority** and **Renew Priority** open the plans page of GarlicSaves, and **Manage Priority** the page of your account.
- **Cloud Space** shows what is left of the 25 GB and how many percent are used. It turns orange from 80% on.
- **PS5 Status** shows the days left and the cloud space as well. Tapping the line opens Settings, GarlicSaves.
- **Sign Out** replaces Sign In Again. Your saves stay on the iPad.
- Cloud backups are available right after the plan changes, not only a day later.

**PS5**
- An upload stops when the PS5 asks for console settings as well. Nothing is answered, and the window says to select only Saved Data.
- A full free queue no longer stops **Import from PS5** or an upload without edits. Only a closed one does.
- When the transfer keys of a free account are used up, the app says so and does not try again.

**Appearance**
- Mode, Theme, App Icon, Text Size and the covers are on one page.
- Themes and app icons are named by their colour: Gold, Blue, Red, Teal, Purple, Green, White and Neon. Your choice stays.
- White is shown in light colours and switches the app to Light.

**Wording**
- The texts of the whole app are shorter and more professional.
- The untouched copy of a save has one name everywhere: **Original from PS5**.

## 1.2.0

30 December 2026, based on GarlicTransfer 0.4.32

**Saves from Elsewhere**
- **Upload to PS5** signs saves of another PSN account for yours, as part of preparing the upload. Edited saves are encrypted for you, the others re-signed, each with one job.
- Saves for another region of a game are changed to the one on your PS5 on the way.
- Such saves say **From another account** or **Owner unknown**. Nothing is refused any more: a cloud backup of another account can be imported, and saves from another PS5 can be uploaded.
- The upload window shows the **Account** they go to. With several accounts, it asks who the saves are for. It also says when they take the place of your own saves.
- **Keep Encrypted** no longer asks whose the save is.
- The signed copies are only made for the upload, and deleted afterwards.

**Games**
- The dates of a game open and close with a tap. The newest one is open. A closed one shows where it is from, how many saves it has and what is edited.
- Selecting a closed date takes all its saves, and a search opens every date with a match.

**PS5**
- **Details** while connecting, importing and uploading is a list in plain words, with how long each step took, like in the other windows. The technical lines are still in Copy Log, Share Log and the log page.
- What runs is marked with the same dot everywhere.

## 1.1.0

29 December 2026, based on GarlicTransfer 0.4.32

### Cloud backup

- **Back Up to Cloud** keeps a copy of a whole game on GarlicSaves, so it is still there when the iPad or the app is gone. It is in **Backup / Restore**, under **In the Cloud**. You choose the original from PS5 or your edits. Edits are encrypted first.
- **Import from Cloud** is under **Get Saves** and lists all your backups by game, also when there is no save in the app. A backup comes back as a version of its own and replaces nothing.
- The upload and the download go on while you use other apps or lock the iPad.
- Every backup shows its date and size and can be deleted.
- GarlicTransfer for Mac and PC reads the same backups. Only PS5 saves are listed.
- Nothing is backed up by itself, and the app asks before it uses mobile data. If GarlicSaves does not keep backups for your account, none of this is shown.

### Smaller things

- Every transfer shows its size, speed and time left in the same way, in its window, in the bar at the bottom and in Activity.
- **Check My Setup** explains the error code your PS5 shows.
- **Add File** puts a new file into a decrypted save.
- The number of files is at the top of a save.
- Questions with one answer have two buttons, **Cancel** and what it does.
- The next window always opens after a question, also when the iPad is busy.

## 1.0.0

29 December 2026, based on GarlicTransfer 0.4.31

### Import from Community

- The size of every shared save stands beside it, without downloading it.
- Tapping a shared save only picks it. It is downloaded after **Import** or **Prepare for My PS5**, with a **Stop** button.
- A shared save goes to your PS5 as a whole and takes the place of all your saves of the game. Only your own settings stay. In the app it is a version of its own, so you can still upload your own saves later.

### Activity

- The clock opens a list of what is running, waiting and finished. Slide a line to the left to take it off the list, or tap a finished save to open its game.
- The log is a page of its own, in plain words, with the technical details below. Its titles sort it. It is no longer in the settings.

### PS5 and longer jobs

- The bar at the bottom has a **Stop** button for what is running. **Disconnect from PS5** is in the PS5 status, which **Show** opens.
- Changing the region, re-signing, exporting and importing show their steps in a window. **Stop** only deletes what is unfinished.
- The app checks the free space before a download.

### One look

- All questions are asked in the app's own window. The upload window is larger.
- One rule for colours: gold is picked, edited or shared, orange needs your attention, red deletes, loses or stops something, and green is done. Light themes use darker colours that are easier to read.
- One name for each thing, such as **Import from PS5** and **Upload to PS5**, and plainer texts.

### Battery and storage

- The app wakes up less often: to search for your PS5, to ask GarlicSaves how busy it is, and to check your account.
- In Low Power Mode it does not search for your PS5 by itself.
- Temporary files are deleted after each job. **Settings**, **Storage** shows how much they take.

## 0.9.7

27 December 2026, based on GarlicTransfer 0.4.31

### Import from Community

- Takes the place of Swap a Save and is under **Get Saves** now. Your games are on the left, what others shared for one of them is on the right. In half a screen, the shared saves come after a tap.
- The search finds any PS5 game by its name, also games you have no save of.
- A shared save goes to your PS5 as a whole. Before that, the app says what it replaces and what stays. Your own settings stay.
- A save from another region works, too: the app changes its region to yours on the way.
- **Prepare for My PS5** goes straight on to the upload. **Import** keeps the save on your iPad, so you can edit it first.
- You no longer need a copy of your own save. The app warns you when the only one is on your PS5.
- Shared saves can have up to 2,000 files and 2 GB.
- The app remembers for a day which games have shared saves.

### Smaller changes

- **Swap / Region** is called **Region / Re-sign**, because that is what is left in it.
- In narrow windows, the date of an edited file is not cut off any more.

## 0.9.6

27 December 2026, based on GarlicTransfer 0.4.31

### Backups

- A backup is of the whole game, like an upload. **Backup / Restore** is under **Manage** and lists every transfer with its backups. One save can still come back alone.
- There is a backup before every upload and before every restore, or with **Back Up**. The last 10 of each game stay, and none is kept twice.
- Backups are folders in the Files app that share their storage with the saves, so they take almost no space. Backups from earlier versions stay in the Files app, but are not listed any more.
- **Delete Earlier Copies** keeps the copies that a backup needs, and says how much they take.

### Selecting

- On the page of a game, single files can be selected, too, to delete or export them. The circle in front of a save takes all of its files, and a tap on its name shows them.
- Selected saves go to the PS5 with your edits. The others go along as they came from it.

### Smaller changes

- Decrypting a save from the Files app starts right away.
- In narrow windows, **Changed** stands below the name of a file.
- When your PS5 does not answer for five minutes, the app looks for it once a minute, to save the battery.

## 0.9.5

27 December 2026, based on GarlicTransfer 0.4.31

### The page of a game

- Two sides: the saves on the left, the files of the chosen save on the right. In half a screen, the files come after a tap.
- Export and Backup / Restore are buttons. An encrypted save has its Decrypt button there.
- All files of a save are listed at once, and the column titles sort them.
- A search shows only the saves with a match.

### Games

- The list shows only the games, with the same facts as the posters.
- The banner about the last save is gone.
- Selected saves say how many of them can be decrypted.

### Fewer menus

- The menus of games, saves and files are shorter. Dates, Pick Your Games and PSN Accounts have none any more.
- Rename is in Details. The encrypted file of a save is under Export, and is made first when it has to be.
- Import from Files asks what to do with an encrypted save.
- The tick above the games of your PS5 takes all of them.
- PSN Accounts shows the users of your PS5, also when it is not connected.

## 0.9.4

27 December 2026, based on GarlicTransfer 0.4.31

### The page of a game

- Search all files of a game. Each file stays below its save.
- Sort saves and files by name, last saved or size.
- An opened save shows its changed files and the newest three. **Show All** shows the rest.
- Swipe a save or a file to the right to show it in Files or to export it, and to the left for what takes something away.
- **Backup / Restore** takes the place of Undo All Edits and Backups. It also goes back to the save as it came from your PS5, and your edits always get a backup first. Every backup shows its time, and deleting one asks first.
- The headings Current Copies and Earlier Copies are gone, because the dates already say it. **Delete Earlier Copies** is in **Manage** now, and **Select** is beside it.
- The PS5's own backups come last.

### While your PS5 is connected

- **Disconnect from PS5** takes the place of Finish. It is in the line at the bottom and in the window of the work, too.
- Decrypting starts right away while your PS5 is still connected. It only waits while saves are being copied.
- There is one line at the bottom instead of two.
- The window of the work shows the cover of the game. **Details** shows every step with its figures, and why something stopped. **Copy Log** and **Share Log** have all of it, without accounts or keys.

### Posters and lists

- Posters show how much space a game takes, the same number as in the list, on its page and in the storage settings.
- Picking games on your PS5 always has a search.

### Fixed

- A save whose files are missing says so now, instead of loading forever.

## 0.9.3

26 December 2026, based on GarlicTransfer 0.4.31

### Games page

- **Select** ticks games right on their posters, without switching to the list. The list has the same button.
- The bar at the bottom counts games and saves, and its button says what it does: decrypt them, or upload them to your PS5. If it can't, it says why.
- Posters come in four sizes. Pinch them, use the sort menu, or press ⌘+ and ⌘−.
- Pull down to refresh your saves. Pull further to refresh the cover art, too.
- The list ends with the saves. Tap one to open it on the page of its game. Going back leads to the same place.

### PS5

- **Several games in one upload.** Tick them and press Upload to PS5. Your PS5 only restarts once.
- Your PS5 is a button like the others now, with a light that says whether it is ready.
- **Check My Setup** is in the window that opens from it, too.
- The device shows up only once when your PS5 looks for it. 0.9.1 and 0.9.2 announced themselves without being asked, and some PS5s listed them twice. It did not make the PS5 any faster.
- It is called GarlicTransfer there.

### Calmer lists

- Activity is a button beside Settings. The menus behind three dots are gone from the top, the posters, the dates and the files. Hold any of them for the same menu.
- One tap on a file opens it for editing.
- Saves the PS5 backed up by itself are marked **PS5 Backup** and stand below the save they are a copy of.

### Fixed

- Spinners and other marks stand in line with the words beside them.

## 0.9.2

26 December 2026, based on GarlicTransfer 0.4.31

### Game page

- The buttons from the top of the Games page are here too: your PS5, Get Saves, Swap / Region, Settings and the menu. Nobody has to go back for them.
- **Manage** opens everything for the whole game. It was behind three dots before.
- The game stands out from its saves.
- Select is beside the saves.

### Changed

- The flag shows the version of the game on your PS5. Some games keep their saves in a folder that is called like the version of another country, and the flag came from that folder. The ID beside it is still the one of the saves, because that one has to match. Details shows both.

## 0.9.1

26 December 2026, based on GarlicTransfer 0.4.31

### PS5 connection

- The iPad speaks up when your PS5 looks for it. Wi-Fi often loses the PS5's own call, and then nothing showed up for a while.
- Your PS5 can find the iPad as soon as the Upload window is open, and while your saves are being encrypted.
- Session keys are picked up faster.
- A PS5 that never comes for the saves gets another address the next time it asks. This helps some newer PS5s, such as the PS5 Pro.
- Details and the log show how many seconds each step took.

### New

- **Backups.** Edited saves get a backup before they are encrypted, as a ZIP with the date in its name. They are in the Files app and in the menu of each save, which also brings them back. The last 10 of each save stay.
- **Check My Setup** in Settings, My PS5 looks at your network, your PS5 and GarlicSaves, and says what to do.
- A save the PS5 did not change since last time is not sent to GarlicSaves again. It is ready at once.
- Edited saves are compressed on their way to GarlicSaves, so big ones get there sooner.
- Two identical saves only need the room of one.

### Fixed

- Signing in to GarlicSaves did not always finish after you approved it on the website. The page now opens inside the app and closes by itself.

### Changed

- The steps for sending saves back say which user to sign in with, where to delete the old saves, and when to just wait.

## 0.9.0

26 December 2026, based on GarlicTransfer 0.4.31

The first version under its own name. It installs next to the older app and starts empty.

### New

- Everything behind the screens is written for this app: the connection to GarlicSaves, the work queue, storage, and packing saves for the PS5.
- A save that goes wrong no longer holds up the others.
- If GarlicSaves refuses a large save as it is, the app sends it once more as a ZIP.
- When a connection breaks at the last moment, the save shows Send Again instead of being sent twice.
- Failed saves show the reason GarlicSaves gave, with a Try Again button next to them.
- Taking one save out of the queue no longer pauses the rest.
- Uploads to the PS5 use the PS5's newest list of games. A game that has no saves on the PS5 any more can get them back.
- Encrypted saves are kept once instead of twice, so they need less room.
- Folders in the Files app have the date in their name.

### Changed

- iPad only for now.
- Custom Theme has its four colours. Theme files and other fonts are gone.
- Deleting a save in the Files app also takes it out of the app, while the untouched copy from the PS5 stays.

## Before 0.9.0

Test versions with numbers from 0.4.23 to 0.4.32, based on GarlicTransfer with the same numbers.
