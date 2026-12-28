<div align="center">

<img src="docs/logo/sotf-dlssg-banner.png" alt="sotf-dlssg: DLSS Frame Generation for Sons Of The Forest" width="100%">

[![English](https://img.shields.io/badge/English-1F1F24?style=for-the-badge)](README.md) [![Русский](https://img.shields.io/badge/Русский-1F1F24?style=for-the-badge)](README.ru.md) [![Install](https://img.shields.io/badge/Install-F26A14?style=for-the-badge&logo=windows&logoColor=white)](docs/INSTALL.md) [![Support on Ko-fi](https://img.shields.io/badge/Support-Ko--fi-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/flopsy2iq) [![Support on Patreon](https://img.shields.io/badge/Patreon-FF424D?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/c/flopsy2iq)

[![Release](https://img.shields.io/github/v/release/flopsy2iqq/sotf-dlssg?color=F26A14)](https://github.com/flopsy2iqq/sotf-dlssg/releases/latest) [![Downloads](https://img.shields.io/github/downloads/flopsy2iqq/sotf-dlssg/total?color=F26A14)](https://github.com/flopsy2iqq/sotf-dlssg/releases) [![Build](https://github.com/flopsy2iqq/sotf-dlssg/actions/workflows/build.yml/badge.svg)](https://github.com/flopsy2iqq/sotf-dlssg/actions/workflows/build.yml) ![NVIDIA RTX 20 | 30 | 40 | 50](https://img.shields.io/badge/NVIDIA-RTX%2020%20%7C%2030%20%7C%2040%20%7C%2050-76B900?logo=nvidia&logoColor=white) [![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

NVIDIA DLSS Frame Generation (DLSS-G 2X, 3X and 4X) for **Sons Of The Forest**.

</div>

> [!NOTE]
> **The first release is out.** It was tested in the game on two PCs, at 1920x1080 (2026-12-26). RTX 3080, DLSS Quality: at 3X, 76 real frames per second became 228. Acer Nitro 5 laptop with an RTX 3050 Ti (4 GB), DLSS Performance: at 4X, about 32 real frames became 130, and at 2X about 31 became 62. RTX 20, 40 and 50 have not been tested in this game yet: if you have one, [tell how it went](https://github.com/flopsy2iqq/sotf-dlssg/issues/new).

Sons Of The Forest has DLSS upscaling, but no frame generation. The game draws with DirectX 11, and DLSS Frame Generation only runs on DirectX 12 and Vulkan. sotf-dlssg connects the two:

- The game keeps drawing with DirectX 11.
- Each finished frame is shown through a DirectX 12 swap chain made with NVIDIA Streamline, and DLSS-G adds one, two or three generated frames between the real ones.
- Depth and motion vectors come from the DLSS upscaling that the game already runs.
- It is one DLL and one folder. No mod loader is needed, and RedLoader and its mods stay as they are.

**By the same author:** [SOTF Complete](https://flopsy2iqq.github.io/sotf-complete/), a free overhaul mod for Sons Of The Forest: light, weather, sound, building, interface and speed. It runs beside sotf-dlssg, and neither needs the other.

## Supported graphics cards

| Graphics card | 2X | 3X and 4X | What the installer adds |
|---|---|---|---|
| **RTX 50** | NVIDIA's own support | NVIDIA's own support | nothing else |
| **RTX 40** | NVIDIA's own support | through [MFG-Unlocker](#rtx-40-and-mfg-unlocker) (unofficial) | MFG-Unlocker |
| **RTX 30** and RTX 2050 | through [dlssg_for_sm86](#rtx-20-and-30-and-dlssg_for_sm86) (unofficial) | the same | dlssg_for_sm86 |
| **RTX 20** | through [dlssg_for_sm86](#rtx-20-and-30-and-dlssg_for_sm86) (unofficial, experimental) | the same | dlssg_for_sm86 |
| GTX, MX, T-series, AMD, Intel | no | no | they cannot run DLSS |

Laptop cards count too. The installer finds out which card you have and gets the right files by itself.

## Requirements

- **Sons Of The Forest** from Steam, with **Dynamic Resolution** set to **DLSS** in its graphics settings. Any quality mode will do; frame generation takes its depth and motion vectors from it.
- **Windows 10 version 2004 or newer, or Windows 11**, with hardware-accelerated GPU scheduling on: Settings > System > Display > Graphics > Change default graphics settings.
- **A current NVIDIA driver.** RTX 20 and RTX 30 need R580 or newer.
- **Internet on the first install.** The installer downloads NVIDIA Streamline (276 MB), on RTX 20 and 30 also dlssg_for_sm86 (about 30 MB), and on RTX 40 also MFG-Unlocker (about 3 MB), each from its author, and checks their hashes. They are not part of this project's download.

## Install

1. Close the game.
2. Download `sotf-dlssg-<version>.zip` from the [latest release](https://github.com/flopsy2iqq/sotf-dlssg/releases/latest) and unpack it (right-click, **Extract All**).
3. Double-click **`install.bat`** and confirm the game folder in the window that opens.
4. Start the game, set **Dynamic Resolution** to **DLSS** in the graphics settings, click **Apply**, and play.

Step by step, with every question the installer asks: **[docs/INSTALL.md](docs/INSTALL.md)**.

To update, run `install.bat` of the new version; your settings are kept. To remove it, double-click `uninstall.bat` in `<game>\sotf-dlssg`: the game folder is then as it was before.

## In the game

- **The setting:** the row **Frame Generation** on the graphics page, below DLSS: Off, 2X, 3X or 4X. Only what your card can do is offered. It applies at once.
- **The hotkey:** **Ctrl+F10** turns frame generation on and off while you play.
- **In menus** no frames are generated while the cursor is visible.
- **The file:** `<game>\sotf-dlssg\sotf-dlssg.ini` holds the same settings, and the hotkey.

The game's own frame counter only counts the real frames. The NVIDIA overlay (Alt+R) shows how many reach the screen.

## Co-op

Only the player who wants more frames installs it. sotf-dlssg changes the picture on your own PC: it sends nothing over the network, does not touch gameplay or saves, and the other players and the host need nothing. It does not belong on a dedicated server, and the installer refuses that folder.

## Troubleshooting

- **Frame generation does not start:** look at the text next to the **Frame Generation** row, which says why it is off. Most often the game does not use DLSS, or hardware-accelerated GPU scheduling is off. The game turns DLSS on in the row **Dynamic Resolution**; the row **DLSS** only chooses the quality mode. A change counts after **Apply**.
- **`install.bat` says that another program's `dxgi.dll` is in the game folder:** that is usually ReShade. sotf-dlssg needs that file name and never replaces a file it did not install. The message says what you can do.
- **RTX 40 and 50, NVIDIA Smooth Motion:** the driver's own frame generation cannot run together with DLSS-G. Run `install.bat` again and answer yes when it offers to turn Smooth Motion off for this game. The uninstaller restores the setting.
- **A download fails:** the installer names the address and the file. Download it in a web browser, put it next to `install.bat` and run `install.bat` again.
- **The game no longer starts:** double-click `<game>\sotf-dlssg\collect-logs.bat` first, then `uninstall.bat`.
- **After a game update** frame generation can switch itself off until sotf-dlssg is updated. The game runs on normally.

**Report a problem:** close the game, double-click `<game>\sotf-dlssg\collect-logs.bat` and attach the zip it puts on your desktop to a [new issue](https://github.com/flopsy2iqq/sotf-dlssg/issues/new). From the game's own log and settings the zip only takes the graphics lines. Server names, Steam IDs, chat and your Windows user name are left out.

## Limitations

- Frame generation needs the game's DLSS. With FSR or without upscaling there are no motion vectors to work with.
- It makes motion smoother, not the game faster: controls respond at the speed of the real frames. It feels best when the game already reaches about 40 to 60 fps by itself.
- Generating frames costs the graphics card time, and a weak card feels it. On the RTX 3050 Ti laptop the real frame rate fell from about 50 to 60 down to about 30, so 2X gained little there and 4X much more. On the RTX 3080 it fell by about a tenth at most.
- It needs video memory. When too little is free, it waits, and the log says so.
- Exclusive fullscreen, HDR output and VR mods are not supported. In the game's display settings choose **Fullscreen**: in this game that is a borderless window over the whole screen. A **Windowed** game has a frame.
- ReShade as `dxgi.dll` cannot stay next to it, see [Troubleshooting](#troubleshooting).

## RTX 20 and 30 and dlssg_for_sm86

NVIDIA allows DLSS Frame Generation only on RTX 40 and newer. [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) by sdli1995, with Coldwood1026's RTX 20 work, lifts that lock.

- sotf-dlssg does not contain or change it. On these cards the installer downloads two files of the pinned release 0.3.5 from the author's repository, checks their hashes and puts them into `<game>\sotf-dlssg\spoof`.
- That repository has no LICENSE file. Its README says the source is GPLv3, but no source is published. It embeds NVIDIA's `nvngx_dlssg.dll`, which is not relicensed.
- Using it circumvents a technical limitation, which section 4.d of the NVIDIA RTX SDKs License forbids for that license's licensees.

Whether to use it is your decision: `install.bat -NoSpoof` installs without it and removes it again. Frame generation then does not run on RTX 20 and RTX 30.

## RTX 40 and MFG-Unlocker

NVIDIA allows 2X on RTX 40, and 3X and 4X only on RTX 50. [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker) by dashdogy lifts that limit.

- sotf-dlssg does not contain or change it. On a PC whose NVIDIA cards are all RTX 40, the installer downloads the pinned release 1.5.0-hotfix.1 from the author's GitHub, checks its hashes and puts it into `<game>\sotf-dlssg\mfg`. If that fails, everything else is installed and 2X stays.
- Its code is under the MIT license. It also contains data derived from Intel XeSS, which stays under Intel's terms. It is not an NVIDIA project.
- It changes NVIDIA's DLSS-G code in memory, not on disk. Lifting the limit circumvents a technical limitation, which section 4.d of the NVIDIA RTX SDKs License forbids for that license's licensees.
- It has a menu of its own (Backspace). Leave it on "Follow game", so that the setting in the game decides.

Whether to use it is your decision: `install.bat -NoMfgUnlocker` installs without it and removes it again.

## Building from source

You need the Visual Studio 2022 Build Tools (MSVC), a Windows 10 or 11 SDK and CMake.

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\fetch-deps.ps1
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Release
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-dev-scripts.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-package.ps1
```

`fetch-deps.ps1` puts the pinned Streamline SDK and NVAPI headers into `deps\`, which git ignores. The zip lands in `build\package`.

Every release zip is built by GitHub Actions from this repository and carries a build provenance attestation. To check a download with the GitHub CLI: `gh attestation verify sotf-dlssg-<version>.zip --repo flopsy2iqq/sotf-dlssg`.

## Credits

- [NVIDIA Streamline](https://github.com/NVIDIA-RTX/Streamline): the SDK that provides DLSS Frame Generation and Reflex.
- [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) by sdli1995, with Coldwood1026's work: DLSS-G on RTX 20 and RTX 30.
- [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker) by dashdogy: 3X and 4X on RTX 40.
- [dlss5-bridge](https://github.com/NIGos/dlss5-bridge) by NIGos (MIT): the approach for hooking a game's DLSS call.
- [open-shaders](https://github.com/alandtse/open-shaders) and [Community Shaders](https://github.com/doodlum/skyrim-community-shaders): the design of a DirectX 11 game with a DirectX 12 Streamline swap chain.
- [ac-dlssg](https://github.com/flopsy2iqq/ac-dlssg), the same author's mod for Assetto Corsa, which this project grew out of.

## Support

sotf-dlssg is free, and every feature stays free. If you want to thank the author, you can [buy a coffee on Ko-fi](https://ko-fi.com/flopsy2iq) or [join on Patreon](https://www.patreon.com/c/flopsy2iq). It is optional.

## License

GPL-3.0 with the exceptions in [EXCEPTIONS.md](EXCEPTIONS.md). See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).

sotf-dlssg is an unofficial fan project. It is not affiliated with, endorsed by or supported by Endnight Games or NVIDIA. Sons Of The Forest is a trademark of its owner; NVIDIA, GeForce RTX and DLSS are trademarks of NVIDIA Corporation. No game files and no NVIDIA files are part of this repository.
