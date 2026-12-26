# GarlicTransfer Tests

Test runs of [GarlicTransfer](https://github.com/Moolynx/GarlicTransfer). Nothing here is needed to use the app.

The branches called `compile` and `temp-…` come from single runs and can be deleted at any time.

## Tools

`tools/setup.sh` puts everything in place on a Linux computer. After that:

| Script | What it does |
|---|---|
| `scripts/try.sh` | Compiles the project as it is in the folder, on a Mac of this repository. |
| `scripts/pushcheck.sh PART…` | Starts tap tests on a simulated iPad. `TESTS1="testSelect testList"` says what part `touch1` runs, and so on up to `touch5`. |
| `scripts/waitshots.sh "2026-12-26 08:00" PART…` | Waits for results newer than that time (UTC) and unpacks pictures and notes to `/tmp/x<part>`. |
| `scripts/see.sh` | Shows how far the last run is. |
| `scripts/sheet.py OUT.jpg 3 IN.jpg…` | Puts pictures side by side, three in a row here. |
| `swift/core/t.sh [filter]` | Tests the core on Linux. |
| `swift/apptest/t.sh` | A whole transfer there and back, with a pretend PS5. |

- `uitest/TouchCheck.swift` holds the tap tests. `scripts/uicheck.py` adds the hooks they need to a temporary copy of the app, never to the project itself.
- All saves, names and accounts in here are made up.
- One round takes about half an hour, as the simulators are slow.
