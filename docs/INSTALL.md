# BStoeq setup guide

[← README](../README.md) · [User guide](GUIDE.md) · **English** / [Türkçe](INSTALL.tr.md)

This guide covers installing the ready-made app, the automatic setup with the download tools, building from source and making an installer package.

## Ready-made app

Each release offers the same app in three forms. Pick one; none of them needs Xcode or Homebrew.

| File | How to install |
|---|---|
| [**BStoeq-macOS.dmg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg) | Open it and drag **BStoeq** onto the **Applications** folder beside it. |
| [**BStoeq-macOS.pkg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.pkg) | Double-click it and follow the installer. It asks for an administrator password. |
| [**BStoeq-macOS.zip**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.zip) | Open it in Finder and move **BStoeq.app** to the **Applications** folder. |

1. If you are updating, quit BStoeq from the menu bar first.
2. Before opening the download, you can check it in Terminal, for example `shasum -a 256 ~/Downloads/BStoeq-macOS.dmg`, and compare the result with the SHA-256 on the [release page](https://github.com/BSARPEL/BStoeq/releases/latest).
3. Open BStoeq from the **Applications** folder. After an update it may need its [permissions](guide/permissions.md#after-an-update) again.

> [!NOTE]
> This package is signed locally (*ad hoc*) and is not notarized by Apple. macOS therefore stops it the first time and says that Apple could not verify it is free of malware. If you trust the source and have checked the SHA-256 digest, click **Done** and then choose **System Settings → Privacy & Security → Open Anyway**. If macOS says that the app is damaged instead, do not open it and download it again. [Apple’s guide to opening apps for the first time](https://support.apple.com/102445)

## Automatic setup

**To install the ready-made app and the download tools together**, download the source archive of this repository with **Code → Download ZIP**. Open the archive in Finder and double-click **BStoeq Kur.command** in the resulting `BStoeq-main` folder. If macOS refuses to open it because Apple could not verify it, click **Done**, choose **System Settings → Privacy & Security → Open Anyway** and confirm, or start the setup from Terminal as described below. The setup runs in Terminal. It downloads the published `v2.3.2` ZIP, checks its SHA-256 digest, installs any missing media tools and places the app in the **Applications** folder. Full Xcode is not needed. [Download the installer files (main branch ZIP)](https://github.com/BSARPEL/BStoeq/archive/refs/heads/main.zip)

To start the same process from Terminal, type `cd` followed by a space, drag the project folder into Terminal, press Return and run the command below.

```sh
./scripts/install.sh --release
```

**To install with the newest fixes on the main branch**, run `./scripts/install.sh` in the project folder. This option finds or installs a suitable Xcode, builds the app from the source in this folder and installs it with a local signature. If you use Git, you can run these commands from start to finish.

```sh
git clone https://github.com/BSARPEL/BStoeq.git
cd BStoeq
./scripts/install.sh
```

Run the script from your own user account and keep Terminal open during setup. If you are updating an existing copy of BStoeq, quit the app from its menu bar icon first.

- **Homebrew** is needed only to install a missing package. If your Mac does not have it, the script downloads the official Homebrew installer, which also installs the required Apple Command Line Tools. Terminal may ask for confirmation or an administrator password. [Homebrew installation documentation](https://docs.brew.sh/Installation)
- **If no suitable Xcode is found when installing from source**, the script installs the `mas` tool through Homebrew and tries to get or update Xcode from the Mac App Store. If the App Store opens, sign in there with your Apple Account, let Xcode finish downloading and run `./scripts/install.sh` in the project folder again. If Xcode asks for first-launch components or a license agreement, complete the steps in the Xcode window that opens. [Installing from the App Store with mas](https://github.com/mas-cli/mas#commands)
- **For media downloads**, the installer uses the existing tools the app can reach. If they are missing, it installs `yt-dlp` and the JavaScript runtime `deno` for YouTube links, and `ffmpeg` with `ffprobe` for audio and video processing. [Homebrew yt-dlp package](https://formulae.brew.sh/formula/yt-dlp)

When setup finishes, open **Applications → BStoeq** or run this command in Terminal.

```sh
open /Applications/BStoeq.app
```

On first launch the settings window and the menu bar icon appear. After closing the window, right-click the icon and choose **BStoeq Settings…** or **Open archive manager…**.

## Packaging and installing by hand

GitHub’s **Code → Download ZIP** and **Source code (zip)** options contain the source code for building.

To build the package yourself, install the full Xcode app with the Swift 6 toolchain and the macOS 27 SDK. Open Xcode and complete its first-launch steps. Run the command below in the project folder. When the build succeeds, open the ZIP selected in Finder and move **BStoeq.app** to the **Applications** folder.

```sh
BSTOEQ_SIGNING_IDENTITY=- ./scripts/build.sh && open -R dist/BStoeq-macOS.zip
```

A local signature needs no developer certificate. If macOS cannot verify a ready-made app you downloaded from the internet, check where the package came from. You can build your own copy from this repository. [Apple’s guide to app security](https://support.apple.com/102445)

## Building an installer package

To hand BStoeq to someone as a double-click installer, build **BStoeq-macOS.pkg**. The command below builds the app as described above and wraps it in a standard macOS installer package.

```sh
BSTOEQ_SIGNING_IDENTITY=- ./scripts/package-installer.sh && open -R dist/BStoeq-macOS.pkg
```

Double-clicking the package opens Installer. It asks for an administrator password and places **BStoeq.app** in the **Applications** folder, so the app starts from the location it expects. The package installs on the startup disk of an Apple Silicon Mac with macOS 27.0 or later.

- **To package a copy you already have**, pass it to the script. For example, after checking the SHA-256 of the published ZIP, run `./scripts/package-installer.sh ~/Downloads/BStoeq-macOS.zip`. A `BStoeq.app` bundle is accepted as well.
- **When updating**, quit BStoeq from its menu bar icon first. The installer stops if the app is still running. A previous copy in the Applications folder is replaced as a whole and your settings are kept.
- **The package contains only the app.** To download video and music, add `yt-dlp` and `ffmpeg` afterwards. [Downloading video and music](guide/downloads.md)
- **The package is unsigned** unless you set `BSTOEQ_INSTALLER_IDENTITY` to a *Developer ID Installer* certificate in your keychain. macOS warns about an unsigned package that was downloaded from the internet. If you trust where it came from, use **System Settings → Privacy & Security → Open Anyway**.

## Checking the installation

- **If the app asks you to open the Applications folder**, move the extracted copy to `/Applications/BStoeq.app` and start it from there.
- **If the build fails with an SDK or `SwiftUIMacros` error**, open the full Xcode app that includes the macOS 27 SDK. Select that Xcode under **Xcode → Settings → Locations → Command Line Tools**. Check the SDK version in Terminal with `xcrun --sdk macosx --show-sdk-version` and run the setup command again. [Apple’s Xcode download page](https://developer.apple.com/xcode/resources/)
- **To check the installed version**, run the command below. The output shows the version, the app’s location and the state of the Accessibility permission. If it shows `MenuBarClientCore: unavailable`, the system component needed to hide menu bar icons cannot be used on this macOS version.

```sh
/Applications/BStoeq.app/Contents/MacOS/BStoeq --diagnostics
```

## Removing BStoeq

If you installed the fan helper, remove it first: **Settings → Temperature & fans → Options → Remove…**. macOS asks for an administrator password. The helper lives outside the app, so deleting the app alone would leave it behind. Then quit BStoeq from its menu bar icon and move it to the Trash.
