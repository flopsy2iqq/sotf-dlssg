# Changelog

All notable changes to sotf-dlssg are listed here. Versions follow
[Semantic Versioning](https://semver.org/). The release workflow publishes the
section of a version as its GitHub release notes.

## [0.1.0] - Unreleased

The first version. In development, not tested in the game yet.

### Added

- **DLSS Frame Generation for Sons Of The Forest** (DLSS-G 2X, 3X and 4X), as one `dxgi.dll` in the game folder and a folder `sotf-dlssg` next to it. It grew out of the frame generation bridge of [ac-dlssg](https://github.com/flopsy2iqq/ac-dlssg) 1.3.0. No mod loader is needed.
- **A row "Frame Generation"** on the game's graphics page, below DLSS: Off, 2X, 3X or 4X, as far as the card allows. It applies at once and is saved in `sotf-dlssg.ini`. When frame generation is off, the row says why. The hotkey is Ctrl+F10.
- **A sharp interface:** frame generation gets the picture from before the game draws its interface, so that text and icons are not interpolated.
- **No generated frames in menus** and while the game is paused.
- **All RTX cards:** RTX 50 as it is, RTX 40 with MFG-Unlocker for 3X and 4X, RTX 30, RTX 2050 and RTX 20 through dlssg_for_sm86. Both are third-party projects; the installer downloads them from their authors and checks them against pinned hashes. They go into folders of their own, so that the `version.dll` of RedLoader stays in place.
- **An installer** that finds the game through Steam, asks for confirmation in a folder window, recognises the graphics card, gets NVIDIA Streamline 2.14.1 and upgrades in place. It refuses a dedicated server's folder, never replaces another program's `dxgi.dll` (ReShade), and undoes everything when a step fails.
- **NVIDIA Smooth Motion** can be turned off for this game on RTX 40 and RTX 50, after a question; the uninstaller restores it.
- **An uninstaller** that leaves the game folder as it was before the install.
- **`collect-logs.bat`**, which makes a zip for a bug report. From the game's log and settings it takes only the graphics lines: no server names, Steam IDs, chat or user names.
