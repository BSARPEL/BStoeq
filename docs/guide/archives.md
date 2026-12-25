# Archives

[← User guide](../GUIDE.md) · **English** / [Türkçe](archives.tr.md)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-archives-en-dark.webp">
    <img src="../images/guide-archives-en-light.webp" alt="A sample ZIP file open in the BStoeq archive manager, showing the toolbar, folders and the compressed sizes of the files." width="100%">
  </picture>
</p>

Open the archive manager with **Settings → Archives** or with **Open archive manager…** in the menu you get by right-clicking BStoeq’s icon. In its window, open an archive or drag one onto it. Search files by name, preview them, test the archive’s integrity or extract your selection to a new folder. When creating an archive, choose files or folders and set the format and compression level.

- The bundled **7-Zip** engine creates ZIP, 7z, TAR, TAR.GZ, TAR.BZ2 and TAR.XZ. RAR4 and RAR5 files can be opened and extracted.
- ZIP and 7z archives support AES-256 encryption and multi-part output. To read a multi-part archive, put the parts in one folder and open the `.001` file.
- You can add files to unencrypted, single-part ZIP, 7z and TAR archives, and delete or rename files inside them. When the edit finishes, the original archive is kept as `.backup`. An archive opened from inside another one, an archive locked in Finder and a TAR with hard links or macOS attributes can be opened, but not edited.
- To create or repair RAR files, get RARLAB’s separately licensed `rar` tool and select it in the archive settings. To repair a damaged RAR that no longer opens, right-click it in the file list of the archive window and choose **Repair RAR archive…**. [RARLAB license terms](https://www.rarlab.com/license.htm)

Extraction finishes in a new folder. Files from an archive you downloaded stay marked as downloaded, so macOS still checks an app inside before its first launch. Paths that could write outside the new folder, clashing file names, hard links and links that lead out of the archive are reported as errors. A link to something in the same archive stays a link; ZIP, 7z and TAR archives you create keep such links, too. In the archive window **⌘O** opens, **⌘N** creates a new archive, **⌘E** extracts and **⌘T** tests integrity. In Finder, right-click an archive to reach opening, extracting and testing from the **Services** menu.

Next page: [Disk space and cleanup](disk-space-and-cleanup.md)
