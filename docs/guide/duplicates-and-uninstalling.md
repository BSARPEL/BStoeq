# Duplicate files and uninstalling apps

[← User guide](../GUIDE.md) · **English** / [Türkçe](duplicates-and-uninstalling.tr.md)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-duplicates-en-dark.webp">
    <img src="../images/guide-duplicates-en-light.webp" alt="The Duplicate files page: three groups of files with the same content; the oldest file of each group stays, the copies are ticked." width="100%">
  </picture>
</p>

Under **Settings → Duplicate files**, scan your home folder, Downloads or a folder you choose. BStoeq first finds files of the same size, then compares their contents by SHA-256 digest. Only files with exactly the same content are shown in one group. Copies with a different name or date are found as well. You can choose the smallest file size to compare before scanning. The default is **1 MB**. The number of smaller files is shown with the result.

- Hidden items, the `~/Library` folder and packages such as apps or photo libraries are not scanned. Files kept only in the cloud are neither downloaded nor compared; their number is shown with the result. Folders that belong to macOS are not scanned. If you choose `~/Library`, a folder inside it or a folder of macOS, BStoeq says so instead of scanning it. iCloud Drive and the folders of cloud services such as Dropbox or Google Drive are the exception: macOS keeps them in `~/Library`, but they hold your own files. A scan of your home folder does not reach them; choose one of them to scan it.
- Symbolic links are not followed. Hard links to the same file do not count as copies. The space that can be freed leaves out copies that share their storage with a file that stays, such as those made with **Duplicate** in Finder.
- At least one file in every group stays unticked. The **Keep the oldest in each group, select the rest** link ticks everything except the oldest file of each group.
- Before moving, both the selected file and the copy that stays are checked again. Files that changed after the scan are skipped.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-uninstall-en-dark.webp">
    <img src="../images/guide-uninstall-en-light.webp" alt="The Uninstall apps page for a sample app: the app and the data found under its identifier are ticked, a folder that matches only its name is not." width="100%">
  </picture>
</p>

**Settings → Uninstall apps** lists the third-party apps in `/Applications` and `~/Applications`. The **Inspect** button measures the app and looks under `~/Library` for data that matches the app’s bundle identifier exactly. This covers app data, caches, preferences, saved window state, web data, logs, the sandbox container, application scripts and a launch agent. Matches by identifier come ticked. Folders of the app’s extensions and of app groups that carry its identifier are shown with an **Extension or group** label, folders that match only the app’s name with a **By name** label; both are unticked.

Apple’s apps and BStoeq are not listed. An open app is not removed. If another installed copy uses the same identifier, their shared data stays in place. After you confirm **Remove…**, the app and the data you selected are moved to the **Trash**. For apps installed from the App Store or by an installer, Finder takes over the move and macOS may ask for an administrator’s approval. If the app cannot be moved, its data is not touched. Data that could not be moved, or was not reached because you pressed **Stop**, stays listed so that you can try again.

Next page: [Downloading video and music](downloads.md)
