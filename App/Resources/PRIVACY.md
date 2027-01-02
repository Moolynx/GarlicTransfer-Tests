# Privacy

Last changed: December 25, 2026

GarlicTransfer has no server of its own. It collects no statistics, shows no ads and has no accounts. This page says what it keeps on your iPad and who it talks to.

## What stays on your iPad

- Your saves, in the folders Downloads, Decrypted, Encrypted and Backups. You can open them in the Files app. So can anybody who uses your unlocked iPad, or a computer that your iPad trusts.
- The folders are also in the iCloud backup of your iPad, unless you switch that off for GarlicTransfer in the iCloud settings.
- The pairing with your PS5 and your GarlicSaves sign-in, in the iPad's Keychain. They are not carried over to another device.
- The PSN accounts you add, your settings, the work that is not finished yet and the game covers.
- A log of the last three hours. It helps to find out what went wrong. The app never sends it anywhere.

## Your PS5

The app looks for your PS5 on your own network and talks to it directly. Your saves go straight from the PS5 to the iPad and back.

## GarlicSaves

GarlicSaves decrypts and encrypts your saves. It is a separate service with its own privacy rules. It receives:

- the saves you decrypt or encrypt, and the PSN account ID they are meant for
- a few random numbers when you pair or connect, from which it makes the keys for that connection. Your pairing itself stays on the iPad.

In **Import from Community**, the app asks GarlicSaves which of your games have shared saves, and the same for games you search for. It sends only the number of each game, remembers the answer for a day, and downloads the save you pick.

With **Back Up to Cloud**, GarlicSaves keeps the encrypted saves of a game until you delete the backup in the app or on its website. The backup holds the number of the game, the names of the saves and a fingerprint of the PSN account, not the account itself. Nothing is backed up by itself. With **Explain** in Check My Setup, the page of GarlicSaves for the error code you typed opens.

What GarlicSaves keeps, and for how long, is up to GarlicSaves. You can sign this iPad out on its website.

## PlayStation

Game covers come from the PlayStation Store. The app asks for them with the number of the game and a store region, keeps them on the iPad and does not ask again for a while. PlayStation sees your IP address, as with any website. It does not see your PSN account or your saves. You can switch covers off in Settings.

## GitHub

When you open Change Region, the app asks GitHub for the newest list of game versions.

When you open a game or a save, the app asks the [project on GitHub](https://github.com/Moolynx/GarlicTransfer/tree/main/Editors) which editors there are, and downloads the one for your game when it is new or has changed. An editor runs inside the app without access to the internet, and your saves stay on the iPad.

GitHub sees your IP address and which editor is downloaded. It sees nothing about you or your saves.

## Privacy Mode

Privacy Mode hides names, account IDs and addresses on the screen, so that you can share a screenshot. It does not lock your files, and the names of saves and most PS5 names stay visible.

## Deleting things

- Saves: in Storage, or in the Files app.
- PSN accounts and paired PS5s: in Settings.
- The log: in Activity, under Show Log.
- Everything: delete the app. The files that GarlicSaves has are not deleted by that.

Copies that you exported or shared stay where you put them.

## Questions

Ask on the [project page](https://github.com/Moolynx/GarlicTransfer). Everybody can read what is written there, so leave out account IDs and saves. [Reporting a security problem](SECURITY.md) works differently.
