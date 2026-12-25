<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-en-dark.webp">
    <img src="docs/images/hero-en-light.webp" alt="BStoeq, one menu bar app instead of many" width="838">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg"><img src="docs/images/download-en.webp" alt="Download for Mac" height="48"></a>
</p>

<p align="center"><sub>macOS 27 or later &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; in English, Turkish and German</sub></p>

<p align="center">
  <a href="docs/GUIDE.md">User guide</a> &nbsp;·&nbsp;
  <a href="docs/INSTALL.md">Setup guide</a> &nbsp;·&nbsp;
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest">Release notes</a> &nbsp;·&nbsp;
  <b>English</b> / <a href="README.tr.md">Türkçe</a>
</p>

BStoeq keeps your menu bar tidy and takes over the jobs you would otherwise install a separate app for: archives, file conversion, disk cleanup, duplicate files, uninstalling, downloads, temperatures and fans, and 56 small tools. Your files stay on your Mac.

<p align="center">
  <a href="docs/guide/menu-bar.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-menubar-en-dark.webp"><img src="docs/images/card-menubar-en-light.webp" width="416" alt="Menu bar. Decide which icons stay in sight. The hidden ones are a click or ⌥⌘B away."></picture></a>
  <a href="docs/guide/converting-files.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-converter-en-dark.webp"><img src="docs/images/card-converter-en-light.webp" width="416" alt="Converting files. Press Option while you drag files and drop them on a format: images, PDF, documents, video, audio."></picture></a>
  <a href="docs/guide/archives.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-archives-en-dark.webp"><img src="docs/images/card-archives-en-light.webp" width="416" alt="Archives. Open, preview, test and extract ZIP, 7z, RAR and TAR. Create ZIP, 7z and TAR."></picture></a>
  <a href="docs/guide/disk-space-and-cleanup.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-disk-en-dark.webp"><img src="docs/images/card-disk-en-light.webp" width="416" alt="Disk space and cleanup. See what fills a disk or a folder and clear old caches, logs and installers."></picture></a>
  <a href="docs/guide/duplicates-and-uninstalling.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-duplicates-en-dark.webp"><img src="docs/images/card-duplicates-en-light.webp" width="416" alt="Duplicate files and uninstalling apps. Find files with exactly the same content. Remove an app together with its data."></picture></a>
  <a href="docs/guide/downloads.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-downloads-en-dark.webp"><img src="docs/images/card-downloads-en-light.webp" width="416" alt="Downloading video and music. Save a YouTube video or playlist you have the right to download, as video, MP3 or M4A."></picture></a>
  <a href="docs/guide/toolbox.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-toolbox-en-dark.webp"><img src="docs/images/card-toolbox-en-light.webp" width="416" alt="Toolbox. 56 small tools: screen recording, clipboard history, window layouts, timers, text recognition."></picture></a>
  <a href="docs/guide/temperature-and-fans.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-fans-en-dark.webp"><img src="docs/images/card-fans-en-light.webp" width="416" alt="Temperature and fans. Temperatures and fan speed in the menu bar. Run the fans yourself or by rules."></picture></a>
</p>

> [!NOTE]
> The toolbox and the temperature page are newer than release 2.3.1, so the download does not have them yet. To use them before the next release, install from source with `./scripts/install.sh`; the [setup guide](docs/INSTALL.md#automatic-setup) explains how.

## Installing from GitHub

BStoeq needs **a Mac with Apple Silicon and macOS 27.0 or later**. **Apple menu → About This Mac** shows both: the name of the chip must begin with “Apple”, for example Apple M1.

1. [Download BStoeq](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg). If you are updating, quit BStoeq from the menu bar first.
2. Open the downloaded file and drag **BStoeq** onto the **Applications** folder beside it.
3. Open BStoeq from the **Applications** folder.

> [!NOTE]
> This package is signed locally (*ad hoc*) and is not notarized by Apple. macOS therefore stops it the first time and says that Apple could not verify it is free of malware. If you trust the source and have [checked the download](docs/INSTALL.md#ready-made-app), click **Done** and then choose **System Settings → Privacy & Security → Open Anyway**. [Apple’s guide to opening apps for the first time](https://support.apple.com/102445)

There is also an installer package and a ZIP file. To download video and music, BStoeq needs two tools that do not come with it: `yt-dlp` and `ffmpeg`. The [setup guide](docs/INSTALL.md) covers the other packages, these tools and building from source.

## Privacy and safety

- **Your files stay on your Mac.** BStoeq goes online only for what you ask for: video and music downloads, the page you capture, the exchange rates of the European Central Bank, and alerts sent through your mail account.
- **You decide what goes.** Cleanup, duplicate files and uninstalling first show what they found. Only what you approve moves, and it moves to the Trash.
- **Every permission is optional.** Hiding icons needs none. [What each one is for](docs/guide/permissions.md)
- **The fans go back to macOS** when BStoeq quits or hangs and before the Mac sleeps.

## Project

BStoeq is written in Swift with SwiftUI and AppKit; the whole source is in this repository. The [contributing guide](CONTRIBUTING.md) describes building and testing, and the [third-party notices](THIRD_PARTY_NOTICES.md) list the bundled components and their licenses. Both are currently in Turkish.

BStoeq is an independent project. It is not affiliated with or endorsed by Apple, YouTube or the makers of other software named here; their names are trademarks of their owners.
