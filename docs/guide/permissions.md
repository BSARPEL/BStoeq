# Permissions

[← User guide](../GUIDE.md) · **English** / [Türkçe](permissions.tr.md)

The **Settings → Permissions** page shows the macOS permissions BStoeq uses and the state of each. Every permission is optional. Hiding icons needs none of them.

- **Launch at login:** BStoeq adds itself to your login items the first time it is opened from the Applications folder, so it is in the menu bar after every restart. The page shows whether it is on and turns it on or off; it also appears under **System Settings → General → Login Items & Extensions**. If you turn it off, BStoeq never turns it back on by itself.
- **Accessibility:** for reordering icons by dragging, opening the menus of hidden apps, revealing icons on hover, placing windows with the toolbox and telling you when the temperature item does not fit in the menu bar.
- **Full Disk Access:** for reading protected folders during disk, cleanup and duplicate scans, and for moving the protected data of removed apps.
- **Desktop, Documents and Downloads:** for scanning these folders and working with the files you choose there. Full Disk Access covers them too.
- **App Management:** for moving other apps to the Trash when you uninstall an app or clean up old ones.
- **Screen recording, camera and microphone:** only for the toolbox tools that use them. macOS asks the first time you use one. In the same way airplane mode may ask for **Bluetooth**, the sleep timer for **Automation** when it is set to shut the Mac down, and the clipboard history for **Paste from Other Apps**.

The page reads the state of Accessibility and Full Disk Access by itself and refreshes when you come back from System Settings. For the three folders, press **Check**: if macOS has not asked about a folder before, it shows its permission prompt. macOS does not report the state of App Management; the button opens the matching section of System Settings.

## After an update

macOS ties the permissions of a ready-made package to that exact version. After an update, Accessibility and Full Disk Access can stop working although their switches are still on. Remove BStoeq from both lists under **System Settings → Privacy & Security** with **–**, add it again with **+** and restart BStoeq. Your settings are kept.

## Going online

BStoeq goes online only for what you ask for: video and music downloads, the page you capture, the exchange rates of the European Central Bank, and alerts sent through your mail account.

[Back to the user guide](../GUIDE.md)
