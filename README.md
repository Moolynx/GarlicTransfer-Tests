# GarlicTransfer

A companion app for [GarlicSaves](https://garlicsaves.com).

Back up your PS5 saves to your iPad, keep them organised, and send them back when you need them.

## What You Need

- An iPad with iPadOS 17 or newer
- A PS5 on the same network
- A GarlicSaves account

## Install

Add this source to [Feather](https://github.com/khcrysalis/Feather), then install GarlicTransfer from it:

```text
https://github.com/Moolynx/GarlicTransfer/releases/latest/download/sideload-source.json
```

Install updates over the old version, so your saves and settings stay. What changed is in the [Changelog](CHANGELOG.md).

## Getting Started

1. **Sign in to GarlicSaves** in Settings.
2. **Pair your PS5.** Allow Local Network access, then tap the PS5 status at the top.
3. **Get Saves** copies the games you pick to your iPad.
4. **Upload to PS5** sends them back. The app shows you each step.

Sending saves back replaces the ones on your PS5. Keep your backup until the game has loaded.

## Building It Yourself

You need a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```text
xcodegen generate
open GarlicTransfer.xcodeproj
```

`swift test` runs the tests. The lists of games come from `Scripts/game_lists.py`.

## Privacy

- GarlicTransfer has no server of its own.
- Your saves stay on your iPad. They go to your PS5 or GarlicSaves only when you start it, for example to decrypt or upload them. GarlicSaves has its own rules for what it receives.
- If iCloud Backup is on for GarlicTransfer, your saves are also in the backup of your iPad. You can switch that off in the iCloud settings.
- Sign-ins are kept in the iPad's Keychain.
- Covers come from PlayStation, and you can switch them off. Names of games come from GitHub. Your saves are never sent there.

## About

This is a personal project. It isn't made by GarlicSaves or Sony.

Based on [GarlicTransfer](https://github.com/earthonion/GarlicTransfer) by earthonion and contributors, and [GarlicTransfer iOS](https://github.com/jxzvyy/GarlicTransfer-iOS) by jxzvyy. Other credits are in [Work by Others](THIRD_PARTY_NOTICES.md).

Licensed under [GPL-3.0](LICENSE).
