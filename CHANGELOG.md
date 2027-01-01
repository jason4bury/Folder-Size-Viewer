# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.07] - 2027-01-01

### Added
- Open it straight on a folder: start `Folder-Size-Viewer.ps1` with `-Path "<folder>"` and it picks that folder and scans it. After Hours' **Clips folder sizes** tile uses this. If the folder isn't there (a drive that isn't plugged in), it says so.

## [1.06] - 2026-12-28

### Added
- **F1** opens Help, like the other Home apps. The Help button says so when you point at it.

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, The map and list and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.03] - 2026-12-26

### Fixed
- If a drive can't be read while the drive list is filled in, the app now writes a line about it in its log instead of saying nothing, so a problem is easier to track down. The drive is still left out of the list as before.

## [1.02] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.01] - 2026-12-07

### Fixed
- The taskbar and title bar icon is sharp and full size: Windows now gets every size of the icon, not just the small one.

## [1.00] - 2026-11-21
First release.

### Added
- **Drives and NAS shares** in one list with their free space, or any folder with Choose folder...
- **Map of the space** (a treemap): each folder is a block sized by what it holds, with big folders
  showing their own folders inside. Click to go in, Up or Backspace to come back.
- **List beside the map**, biggest first, with size, share and a bar; double-click to go in; Open in
  Explorer.
- Background scan with Stop; folder links and junctions are not followed; folders that can't be read
  are left out and counted.
- Light, Dark and Auto looks, Help and an About box. Listed in the Home Launcher's Utilities tab.
