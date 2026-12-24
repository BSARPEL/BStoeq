<p align="center">
  <img src="docs/images/bstoeq-hero-en.png" alt="BStoeq — menu bar, archive, disk space and download tools for macOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest"><img src="https://img.shields.io/github/v/release/BSARPEL/BStoeq?style=flat-square&color=6d55cc&label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-27%2B-2b1d4a?style=flat-square&logo=apple&logoColor=white" alt="macOS 27+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-2b1d4a?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-f05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/languages-TR%20%C2%B7%20EN%20%C2%B7%20DE-6d55cc?style=flat-square" alt="Interface in Turkish, English and German">
</p>

<p align="center">
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg"><b>Download for Mac</b></a> &nbsp;·&nbsp;
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest">Release notes</a> &nbsp;·&nbsp;
  <a href="docs/INSTALL.md">Setup guide</a> &nbsp;·&nbsp;
  <b>English</b> / <a href="README.tr.md">Türkçe</a>
</p>

**Six tools in one menu bar app.** BStoeq tidies your menu bar icons, opens and creates archives, converts files where they are, shows what fills your disk, finds duplicate files, uninstalls apps together with their data and manages YouTube downloads. Archives, conversions and scans run on your Mac; nothing is uploaded.

| Tool | What it does |
|---|---|
| [**Menu bar**](#menu-bar) | Choose which icons stay visible, hidden or always hidden. Open the hidden ones in the bar, a panel or a searchable list. |
| [**Archives**](#archives) | Open, preview, test and extract archives. Create ZIP, 7z and TAR, with AES-256 encryption for ZIP and 7z. |
| [**Converter**](#converting-files) | Hold Option while dragging files and drop them on a format. Images, PDF, documents, spreadsheets, video, audio and subtitles. |
| [**Disk space**](#disk-space-and-cleanup) | Scan a disk or folder, walk through it as a list or in columns, and clear old caches, logs and installers. |
| [**Duplicates and uninstalling**](#duplicate-files-and-uninstalling-apps) | Find files with exactly the same content. Remove an app together with the data it left in your Library. |
| [**Downloads**](#downloading-video-and-music) | Save a YouTube video or a whole playlist as video, MP3 or M4A. |

## Installing from GitHub

BStoeq needs **a Mac with Apple Silicon and macOS 27.0 or later**. You can see your processor and macOS version under **Apple menu → About This Mac**.

Each release offers the same app in three forms. Pick one; none of them needs Xcode or Homebrew.

| File | How to install |
|---|---|
| [**BStoeq-macOS.dmg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg) | Open it and drag **BStoeq** onto the **Applications** folder beside it. |
| [**BStoeq-macOS.pkg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.pkg) | Double-click it and follow the installer. It asks for an administrator password. |
| [**BStoeq-macOS.zip**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.zip) | Open it in Finder and move **BStoeq.app** to the **Applications** folder. |

1. If you are updating, quit BStoeq from the menu bar first.
2. Before opening the download, you can check it in Terminal, for example `shasum -a 256 ~/Downloads/BStoeq-macOS.dmg`, and compare the result with the SHA-256 on the release page. [Release and verification summary](https://github.com/BSARPEL/BStoeq/releases/latest)
3. Open BStoeq from the **Applications** folder.

> [!NOTE]
> This package is signed locally (*ad hoc*) and is not notarized by Apple. If the first launch only warns that the developer cannot be verified, and you trust the source and have checked the SHA-256 digest, you can use **System Settings → Privacy & Security → Open Anyway**. [Apple’s guide to opening apps for the first time](https://support.apple.com/102445)

**To install the download tools at the same time, build BStoeq from source or make an installer package**, see the [setup guide](docs/INSTALL.md).

## Menu bar

Under **Settings → Menu bar**, choose which app icons stay visible, hidden or always hidden. You can open hidden items in the menu bar, in a panel below it or in a searchable list. To reorder other apps’ icons by dragging, or to open their menus from the panel, enable **BStoeq** under **System Settings → Privacy & Security → Accessibility**.

### Keyboard shortcuts

`⌥⌘B` shows or hides the hidden icons. `⌥⌘K` opens the settings and moves to the app search. You can change these two shortcuts under **Settings → Shortcuts**. When you cannot find an icon in the menu bar, `⌥⌘0` brings every icon back.

![BStoeq’s default keyboard shortcuts and the option that brings back all icons](docs/images/shortcut-settings.png)

## Archives

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/archive-workspace-dark.png">
  <img src="docs/images/archive-workspace-light.png" alt="A sample ZIP file open in the BStoeq archive manager, showing the toolbar, folders and the compressed sizes of the files." width="100%">
</picture>

In the **Archives** window, open an archive or drag one onto the window. Search files by name, preview them, test the archive’s integrity or extract your selection to a new folder. When creating an archive, choose files or folders and set the format and compression level.

- The bundled **7-Zip** engine creates ZIP, 7z, TAR, TAR.GZ, TAR.BZ2 and TAR.XZ. RAR4 and RAR5 files can be opened and extracted.
- ZIP and 7z archives support AES-256 encryption and multi-part output. To read a multi-part archive, put the parts in one folder and open the `.001` file.
- You can add files to unencrypted, single-part ZIP, 7z and TAR archives, and delete or rename files inside them. When the edit finishes, the original archive is kept as `.backup`. An archive opened from inside another archive can be read and extracted, but not edited.
- To create or repair RAR files, get RARLAB’s separately licensed `rar` tool and select it in the archive settings. To repair a damaged RAR that no longer opens, right-click it in the file list of the archive window and choose **Repair RAR archive…**. [RARLAB license terms](https://www.rarlab.com/license.htm)

Extraction finishes in a new folder. Files from an archive you downloaded stay marked as downloaded, so macOS still checks an app inside before its first launch. Paths that could write outside it, clashing file names and archives containing links are reported as errors. In the archive window **⌘O** opens, **⌘N** creates a new archive, **⌘E** extracts and **⌘T** tests integrity. In Finder, right-click an archive to reach opening, extracting and testing from the **Services** menu.

## Converting files

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/converter-ring-dark.png">
  <img src="docs/images/converter-ring-light.png" alt="The conversion ring that opens at the pointer while three HEIC photos are dragged: JPG is highlighted, with PNG, PDF, Merge, Half size, Compress and More around it." width="520">
</picture>

Hold **Option** after you start dragging files in Finder: a ring of formats opens at the pointer. Drop the files on a slice and the converted copies are saved next to the originals. Scroll, or rest on **More**, to turn the ring to its other side with more formats and tools: for photos, remove background, text recognition (OCR), WebP, AVIF and TIFF. Drop in the middle to cancel. You can switch the ring off, use Shift instead or allow drags from every app under **Settings → Converter**; the status-item menu also has **Convert while dragging**.

The **Converter** page takes files by drag and drop or **Choose files…**, lists every target that fits them, and shows running and recent conversions. A conversion can be undone: its results go to the Trash as long as you have not changed them. In Finder, right-click files and choose **Services → Convert with BStoeq…** to open them on this page. **Watched folders** convert every new file that lands in a folder; the results are saved in a "Converted" folder inside it.

- **Images:** JPG, PNG, HEIC, AVIF, TIFF, GIF, BMP, JPEG 2000, ICO and ICNS, and PDF. WebP needs `cwebp` (`brew install webp`).
- **PDF:** pages to images or text, split, merge (bookmarks and internal links are kept), compress, and OCR for scans. Pages without a text layer are also read with OCR when a PDF becomes text or Word.
- **Documents:** Word, RTF, ODT, HTML, Markdown and text to PDF, DOCX, RTF, ODT, HTML or TXT. Word documents carry styled text only; pictures and tables are not taken over. Pictures in HTML pages and RTFD documents reach PDF results only.
- **Spreadsheets and data:** CSV, TSV, XLSX, JSON and property lists. Dates in Excel files come out as dates.
- **Video and audio:** MP4, MOV, GIF, M4A, ALAC, WAV, AIFF, FLAC and iPhone ringtones without extra software. MP3, Opus, WebM and MKV need `ffmpeg`. HDR video from an iPhone is converted to standard range for H.264 and kept as HDR for HEVC.
- **Subtitles:** SRT and WebVTT.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/converter-page-dark.png">
  <img src="docs/images/converter-page-light.png" alt="The Converter page in BStoeq’s settings: a drop zone, two waiting files set to be merged into one PDF, and the recent conversions with buttons to show and undo them." width="100%">
</picture>

Nothing is uploaded and an existing file is never replaced: a result whose name is taken gets a number. Originals stay where they are unless you turn on **Move the original to the Trash after format conversions**. Even then, an original stays when its result is not complete, for example because pictures were left out.

## Disk space and cleanup

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/disk-columns-dark.png">
  <img src="docs/images/disk-columns-light.png" alt="The Disk space page in columns: a sample folder, the projects in it and the files of one project side by side, with sizes from 1 GB in orange and one file selected." width="100%">
</picture>

Under **Settings → Disk space**, scan a disk, your home folder or a folder you choose. Results are ordered by the space they take on disk. Open folders to see which files use the space. The buttons above the results switch between a **list** and **columns**. In columns, every folder on the way stays on screen, so you can open a neighbour or tick a folder without going back. Sizes from 1 GB are shown in orange and from 10 GB in red.

**Settings → Cleanup** runs the scan by file type and location.

- Caches in user and app containers, and recognized Chromium and Electron caches.
- Archived logs, old diagnostic reports, Xcode intermediate files and the supported parts of the npm, pip and Gradle caches.
- Old `.dmg`, `.pkg`, `.mpkg` and `.xip` files in the Downloads folder.
- Apps in `/Applications` and `~/Applications` whose last-used date recorded by macOS is older than the chosen threshold. The default threshold is **180 days**; **30** and **90 days** can also be chosen.

Files are offered when they have not changed for at least 30 days and macOS has no newer access on record. macOS does not record every read, so a file that is still being read can be among them. Caches in folders named after the bundle identifier of an open app are left out. If an app has no usage record, you can inspect the bundle in Finder. Running apps, Apple’s apps and recently updated bundles are left out of the candidates.

After the scan you choose what to move. BStoeq checks the selection again and moves what you approve to the **Trash**. App cleanup covers the selected `.app` bundle. You can put items back from the Trash. The space is freed when the Trash is emptied. If the disk scan reports unreadable folders, you can choose a folder you have access to. To scan protected locations as well, allow BStoeq under **System Settings → Privacy & Security → Full Disk Access** and repeat the scan.

## Duplicate files and uninstalling apps

Under **Settings → Duplicate files**, scan your home folder, Downloads or a folder you choose. BStoeq first finds files of the same size, then compares their contents by SHA-256 digest. Only files with exactly the same content are shown in one group. Copies with a different name or date are found as well. You can choose the smallest file size to compare before scanning. The default is **1 MB**.

- Hidden items, the `~/Library` folder and packages such as apps or photo libraries are not scanned. Files kept only in the cloud are neither downloaded nor compared; their number is shown with the result. Folders that belong to macOS are not scanned.
- Symbolic links are not followed. Hard links to the same file do not count as copies. The space that can be freed leaves out copies that share their storage with a file that stays, such as those made with **Duplicate** in Finder.
- At least one file in every group stays unticked. The **Keep the oldest in each group, select the rest** link ticks everything except the oldest file of each group.
- Before moving, both the selected file and the copy that stays are checked again. Files that changed after the scan are skipped.

**Settings → Uninstall apps** lists the third-party apps in `/Applications` and `~/Applications`. The **Inspect** button measures the app and looks under `~/Library` for data that matches the app’s bundle identifier exactly. This covers app data, caches, preferences, saved window state, web data, logs, the sandbox container and a launch agent. Matches by identifier come ticked. Folders that match only the app’s name are shown with a **By name** label and unticked.

Apple’s apps and BStoeq are not listed. An open app is not removed. If another installed copy uses the same identifier, their shared data stays in place. After you confirm **Remove…**, the app and the data you selected are moved to the **Trash**. For apps installed from the App Store or by an installer, Finder takes over the move and macOS may ask for an administrator’s approval. If the app cannot be moved, its data is not touched. Data that could not be moved, or was not reached because you pressed **Stop**, stays listed so that you can try again.

## Downloading video and music

Paste a YouTube video or playlist link under **Settings → Downloads**. Choose the resolution for video, MP3 or M4A for audio, and the folder to save to. Downloads use the local `yt-dlp` tool; audio conversion and stream merging use `ffmpeg`. The automatic setup installs both. If you installed by hand and use Homebrew, add the tools with this command.

```sh
brew install yt-dlp ffmpeg
```

After installing, press **Settings → Downloads → Check again**. With only `yt-dlp` installed, the app can download videos whose audio and picture are already merged, or ready-made audio files. Converting to MP3 and merging separate audio and video streams need `ffmpeg`.

## Permissions

The **Settings → Permissions** page shows the macOS permissions BStoeq uses and the state of each. Every permission is optional. Hiding icons needs none of them.

- **Open at login:** BStoeq adds itself to your login items the first time it is opened from the Applications folder, so it is in the menu bar after every restart. The page shows whether it is on and turns it on or off; it also appears under **System Settings → General → Login Items**. If you turn it off, BStoeq never turns it back on by itself.
- The state of **Accessibility** and **Full Disk Access** is read automatically. The page refreshes when you come back from System Settings.
- For the **Desktop**, **Documents** and **Downloads** folders, press **Check**. If macOS has not asked about that folder before, it shows its permission prompt. Granting Full Disk Access covers these folders too.
- macOS does not report the state of the **App Management** permission. The button on the page opens the matching section of System Settings.

## Project and components

The SwiftUI and AppKit interface, the SwiftPM targets and the distribution files of the embedded archive engine live in this project. Development and test steps, and the sources of the bundled third-party components, are described in separate documents, currently in Turkish. [Contributing guide](CONTRIBUTING.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)
