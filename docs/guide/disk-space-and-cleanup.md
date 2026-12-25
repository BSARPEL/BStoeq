# Disk space and cleanup

[← User guide](../GUIDE.md) · **English** / [Türkçe](disk-space-and-cleanup.tr.md)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-disk-en-dark.webp">
    <img src="../images/guide-disk-en-light.webp" alt="The Disk space page in columns: a sample folder, the projects in it and the files of one project side by side, with sizes from 1 GB in orange and from 10 GB in red, and one file selected." width="100%">
  </picture>
</p>

Under **Settings → Disk space**, scan a disk, your home folder or a folder you choose. Results are ordered by the space they take on disk. Open folders to see which files use the space. The buttons above the results switch between a **list** and **columns**. In columns, every folder on the way stays on screen, so you can open a neighbor or tick a folder without going back. Sizes from 1 GB are shown in orange and from 10 GB in red.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-cleanup-en-dark.webp">
    <img src="../images/guide-cleanup-en-light.webp" alt="The Cleanup page after a scan of sample files: user cache, old logs, and disk images and installers with their number and size." width="100%">
  </picture>
</p>

**Settings → Cleanup** runs the scan by file type and location.

- Caches in user and app containers, and recognized Chromium and Electron caches.
- Archived logs, old diagnostic reports, Xcode intermediate files and the supported parts of the npm, pip and Gradle caches.
- Old `.dmg`, `.pkg`, `.mpkg` and `.xip` files in the Downloads folder.
- Apps in `/Applications` and `~/Applications` whose last-used date recorded by macOS is older than the chosen threshold. The default threshold is **180 days**; **30** and **90 days** can also be chosen.

Files are offered when they have not changed for at least 30 days and macOS has no newer access on record. macOS does not record every read, so a file that is still being read can be among them. Folders that carry the bundle identifier or the name of an open app are left out. If an app has no usage record, you can inspect the bundle in Finder. Running apps, Apple’s apps and recently updated bundles are left out of the candidates.

After the scan you choose what to move. BStoeq checks the selection again and moves what you approve to the **Trash**. App cleanup covers the selected `.app` bundle. You can put items back from the Trash. The space is freed when the Trash is emptied. If the disk scan reports unreadable folders, you can choose a folder you have access to. To scan protected locations as well, allow BStoeq under **System Settings → Privacy & Security → Full Disk Access** and repeat the scan.

Next page: [Duplicate files and uninstalling apps](duplicates-and-uninstalling.md)
