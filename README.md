# GarlicTransfer Tests

Test runs of [GarlicTransfer](https://github.com/Moolynx/GarlicTransfer). Nothing here is needed to use the app.

The branches called `compile` and `temp-…` come from single runs and can be deleted at any time.

## Tools

`tools/setup.sh` puts everything in place on a Linux computer. After that:

| Script | What it does |
|---|---|
| `scripts/try.sh` | Compiles the project as it is in the folder, on a Mac of this repository. |
| `scripts/tap.sh PART…` | Starts tap tests on a simulated iPad, with the project as it is in the folder. `TESTS1="testSelect testList"` says what part `touch1` runs, and so on up to `touch5`. |
| `scripts/waitshots.sh "2026-12-26 08:00" PART…` | Waits for results newer than that time (UTC) and unpacks pictures and notes to `/tmp/x<part>`. |
| `scripts/fetchshots.sh PART…` | Gets what is there by now, without waiting. The time of the start is in `/tmp/tapstart`. |
| `scripts/uistate.sh` | What the Macs of the newest run are doing. |
| `scripts/notes.sh "2026-12-26 08:00" PART…` | Shows at once what the parts have noted so far, without waiting. |
| `scripts/now.sh "2026-12-26 08:00" PART…` | The same with the pictures, and every note. `N=90` shows the last 90 lines. |
| `scripts/mkhooks.sh` | Writes `uitest/hooks.patch` again from two copies of the app, one of them with the hooks. |
| `scripts/moves.sh PART TEST OUT.jpg WORDS SECONDS` | From the video of a test: the frames in which something moves, from a mark on. `testMotion`, `testCorner` and `testOpen` are filmed. |
| `scripts/frames.sh PART TEST OUT.jpg WORDS` | The same with every frame, a few for each second. |
| `scripts/see.sh` | Shows how far the last run is. |
| `scripts/fresh.sh MINUTES PART…` | Waits for results newer than the last push, unpacks them to `/tmp/z<part>` and shows what a test missed. |
| `scripts/rules_check.py` | Run in the folder of the app: finds corners, buttons, colours, questions and words that break the design rules. |
| `scripts/sheet.py OUT.jpg 3 IN.jpg…` | Puts pictures side by side, three in a row here. |
| `runtime/runtime_check.mjs FILE` | Tries `EditorRuntime.js` with a made-up game. What is shown, counted and saved has to be the same after many random changes. Needs Node.js. |
| `swift/core/t.sh [filter]` | Tests the core on Linux. |
| `swift/apptest/t.sh` | A whole transfer there and back, with a pretend PS5. |

- `uitest/TouchCheck.swift` holds the tap tests. `scripts/tap.sh` adds the hooks they need, `uitest/hooks.patch`, to a temporary copy of the app, never to the project itself.
- `uitest/PPSA21704 Example Quest.js` is a made-up editor for them.
- All saves, names and accounts in here are made up.
- One round takes about half an hour, as the simulators are slow.
