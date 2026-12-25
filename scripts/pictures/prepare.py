"""Prepares the copy of the project in which make.sh draws the pages of the app.

It adds the files in stage/ and changes the few places of the copy that would show something of this Mac,
that would be out of date with the next release, or that only the app itself may set. When the source no
longer has one of these places, it stops and names the file and the text it looked for.
"""
import shutil
from pathlib import Path

STAGE = Path("scripts/pictures/stage")
PROJECT = Path(".build/pictures/project")

shutil.copy(STAGE / "SampleApps.swift", PROJECT / "Sources/BStoeq")
for name in ("Camera.swift", "StagePictures.swift", "StageArchives.swift"):
    shutil.copy(STAGE / name, PROJECT / "Tests/BStoeqTests")


def change(file, old, new):
    path = PROJECT / "Sources" / file
    text = path.read_text(encoding="utf-8") if path.is_file() else ""
    if text.count(old) != 1:
        raise SystemExit(f"scripts/pictures/prepare.py: Sources/{file} should contain this text once, not {text.count(old)} times: {old}")
    path.write_text(text.replace(old, new), encoding="utf-8")


# The stage puts in its own parts, which know only made-up files, apps and temperatures.
change("BStoeq/AppModel.swift", "private(set) lazy var toolbox", "lazy var toolbox")
for part in ("cache = CacheCleanupManager()", "duplicates = DuplicateFinderManager()", "uninstaller = AppUninstallManager()"):
    change("BStoeq/AppModel.swift", f"let {part}", f"var {part}")
change("BStoeq/ConverterManager.swift", "@Published private(set) var history", "@Published var history")
change("BStoeq/MediaDownloader.swift", "@Published private(set) var items: [DownloadItem]", "@Published var items: [DownloadItem]")
change("BStoeq/RevealPanel.swift", "private struct RevealPanelView", "struct RevealPanelView")

# Nothing of the real menu bar or of the apps that run here gets into a picture.
change("BStoeq/MenuBarLayoutController.swift", "@Published private(set) var items", "@Published var items")
change("BStoeq/MenuBarLayoutController.swift", "guard !active else { refresh(); return }", "guard false else { return }")
change("BStoeq/MenuBarEditorView.swift", "NSRunningApplication(processIdentifier: item.pid)?.icon", "SampleApps.icon(item.bundleID, side: 25)")
change("BStoeq/SettingsView.swift", "if model.conflict {", "if false {")

# Temporary folders look like the home folder and the Applications folder.
for file in ("DuplicatesView.swift", "UninstallView.swift"):
    change(f"BStoeq/{file}", "(path as NSString).abbreviatingWithTildeInPath", "SampleApps.shown(path)")

# No version number, so that the pictures stay right after a release.
change("BStoeq/SettingsView.swift", 'Spacer(); Text("v\\(appVersion)")', "Spacer()")
change("ArchiveWorkspace/MainView.swift", 'Text("  BStoeq " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))', 'Text("  BStoeq")')
