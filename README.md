<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-en-dark.webp">
    <img src="docs/images/hero-en-light.webp" alt="BStoeq, one menu bar app instead of many" width="100%">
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
  <a href="docs/GUIDE.md#menu-bar"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-menubar-en-dark.webp"><img src="docs/images/card-menubar-en-light.webp" width="416" alt="Menu bar. Decide which icons stay in sight. The hidden ones are a click or ⌥⌘B away."></picture></a>
  <a href="docs/GUIDE.md#converting-files"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-converter-en-dark.webp"><img src="docs/images/card-converter-en-light.webp" width="416" alt="Converting files. Press Option while you drag files and drop them on a format: images, PDF, documents, video, audio."></picture></a>
  <a href="docs/GUIDE.md#archives"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-archives-en-dark.webp"><img src="docs/images/card-archives-en-light.webp" width="416" alt="Archives. Open, preview, test and extract ZIP, 7z, RAR and TAR. Create ZIP, 7z and TAR."></picture></a>
  <a href="docs/GUIDE.md#disk-space-and-cleanup"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-disk-en-dark.webp"><img src="docs/images/card-disk-en-light.webp" width="416" alt="Disk space and cleanup. See what fills a disk or a folder and clear old caches, logs and installers."></picture></a>
  <a href="docs/GUIDE.md#duplicate-files-and-uninstalling-apps"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-duplicates-en-dark.webp"><img src="docs/images/card-duplicates-en-light.webp" width="416" alt="Duplicate files and uninstalling apps. Find files with exactly the same content. Remove an app together with its data."></picture></a>
  <a href="docs/GUIDE.md#downloading-video-and-music"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-downloads-en-dark.webp"><img src="docs/images/card-downloads-en-light.webp" width="416" alt="Downloading video and music. Save a video or a playlist you have the right to, as video, MP3 or M4A."></picture></a>
  <a href="docs/GUIDE.md#toolbox"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-toolbox-en-dark.webp"><img src="docs/images/card-toolbox-en-light.webp" width="416" alt="Toolbox. 56 small tools: screen recording, clipboard history, window layouts, timers, text recognition."></picture></a>
  <a href="docs/GUIDE.md#temperature-and-fans"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-fans-en-dark.webp"><img src="docs/images/card-fans-en-light.webp" width="416" alt="Temperature and fans. Temperatures and fan speed in the menu bar. Run the fans yourself or by rules."></picture></a>
</p>

> [!NOTE]
> The toolbox and the temperature page are newer than release 2.3.1. To use them before the next release, install from source with `./scripts/install.sh`, see the [setup guide](docs/INSTALL.md#automatic-setup).

## Installing from GitHub

BStoeq needs **a Mac with Apple Silicon and macOS 27.0 or later**. You can see your processor and macOS version under **Apple menu → About This Mac**.

Each release offers the same app in three forms. Pick one; none of them needs Xcode or Homebrew.

| File | How to install |
|---|---|
| [**BStoeq-macOS.dmg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg) | Open it and drag **BStoeq** onto the **Applications** folder beside it. |
| [**BStoeq-macOS.pkg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.pkg) | Double-click it and follow the installer. It asks for an administrator password. |
| [**BStoeq-macOS.zip**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.zip) | Open it in Finder and move **BStoeq.app** to the **Applications** folder. |

1. If you are updating, quit BStoeq from the menu bar first.
2. Before opening the download, you can check it in Terminal, for example `shasum -a 256 ~/Downloads/BStoeq-macOS.dmg`, and compare the result with the SHA-256 on the [release page](https://github.com/BSARPEL/BStoeq/releases/latest).
3. Open BStoeq from the **Applications** folder.

> [!NOTE]
> This package is signed locally (*ad hoc*) and is not notarized by Apple. If the first launch only warns that the developer cannot be verified, and you trust the source and have checked the SHA-256 digest, you can use **System Settings → Privacy & Security → Open Anyway**. [Apple’s guide to opening apps for the first time](https://support.apple.com/102445)

To install the download tools at the same time, build BStoeq from source or make an installer package, see the [setup guide](docs/INSTALL.md).

## Privacy and safety

- **Your files stay on your Mac.** BStoeq goes online only for what you ask for: downloads and their tools, the page you capture, the exchange rates of the European Central Bank, and alerts sent through your mail account.
- **You decide what goes.** Cleanup, duplicate files and uninstalling first show what they found. Only what you approve moves, and it moves to the Trash.
- **Every permission is optional.** Hiding icons needs none. [What each one is for](docs/GUIDE.md#permissions)
- **The fans go back to macOS** when BStoeq quits or hangs and before the Mac sleeps.

## Project

BStoeq is written in Swift with SwiftUI and AppKit; the whole source is in this repository. The [contributing guide](CONTRIBUTING.md) describes building and testing, the [third-party notices](THIRD_PARTY_NOTICES.md) list the bundled components and their licenses; both are currently in Turkish.

BStoeq is an independent project. It is not affiliated with or endorsed by Apple, YouTube or the makers of other software named here; their names are trademarks of their owners.
