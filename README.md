<p align="center">
  <img src="assets/Folder-Size-Viewer.png" alt="Folder Size Viewer icon" width="128">
</p>

# Folder Size Viewer

See what's taking up space on each drive and the NAS, as a map you can click into.

![Version](https://img.shields.io/badge/version-v1.07-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Folder-Size-Viewer)


## ✨ Features

Folder Size Viewer is a PowerShell/WPF tool that shows what is taking up space on a drive, the NAS or any folder, as a map you can click into.

- **Every drive and NAS share** in one list, with its free space. Or **Choose folder...** for any folder.
- **A map of the space**: each block is a folder, sized by how much it holds, and big folders show their own folders inside them. Click a block to go in; **Up** (or Backspace) comes back.
- **A list beside the map**, biggest first, with each folder's size and share. Double-click to go in; **Open in Explorer** opens the folder you are in.
- **Quick and safe**: the scan runs in the background (with a Stop button), only reads sizes, and never follows folder links, so nothing is counted twice. Folders it can't read are left out and counted.
- Light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Folder Size Viewer main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.

## 📦 Installation

1. Download `Folder-Size-Viewer-v1.07.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Folder Size Viewer.cmd** in the unzipped folder. It makes a **Folder Size Viewer** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Folder Size Viewer.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Folder Size Viewer v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Folder Size Viewer.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Folder Size Viewer (the shortcut, the Start menu, or **Folder Size Viewer.cmd**).
2. Pick a drive in the list (or **Choose folder...**) and press **Scan**. A whole drive takes a minute or two; the NAS longer.
3. Click the biggest blocks to see where the space goes. **Up** goes back; **Open in Explorer** opens the folder to tidy it up.

To open it straight on one folder (from another launcher or a shortcut of your own), start `Folder-Size-Viewer.ps1` with `-Path "<folder>"`: it picks that folder and scans it. If the folder's drive isn't plugged in, it says so and you can pick another.

## ⚙️ Configuration

**Where settings live:** `%APPDATA%\Folder Size Viewer`, never inside the repo or a release folder.

- `settings.json`: the look and the last drive or folder scanned.
- `Folder Size Viewer.log`: scans and anything that went wrong.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
