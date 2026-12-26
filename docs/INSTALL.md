[![English](https://img.shields.io/badge/lang-English-blue)](INSTALL.md) [![Русский](https://img.shields.io/badge/lang-Русский-red)](INSTALL.ru.md)

# How to install sotf-dlssg

It takes about 5 minutes, most of it the download.

## What you need

- An **NVIDIA RTX 20, 30, 40 or 50**, or an RTX 2050. Laptops are fine. GTX, MX and T-series cards, AMD and Intel are not supported.
- **Sons Of The Forest** from Steam.
- An internet connection. The installer downloads the NVIDIA files by itself (276 MB).

## Install

1. **Close the game.**
2. **Download** `sotf-dlssg-0.1.0.zip` from the [latest release](https://github.com/flopsy2iqq/sotf-dlssg/releases/latest).
3. **Unpack it.** Right-click the zip, **Extract All**.
4. **Double-click `install.bat`.**
   - A window opens with the game folder selected. Check it and click **Select Folder**, or choose the folder with `SonsOfTheForest.exe`. **Cancel** stops, and nothing is changed.
   - If Windows asks "Do you want to allow this app to make changes to your device?", click **Yes**.
   - **RTX 40 and RTX 50 only:** the installer asks whether it may turn NVIDIA Smooth Motion off for this game. That is the driver's own frame generation, and DLSS Frame Generation cannot run together with it. Press **Enter** for yes, then click **Yes** in the Windows prompt ("sotf-dlssg driver profile helper"). Other games keep their setting, and the uninstaller restores it.
   - Wait for "installed" and press **Enter**. You can delete the unpacked folder and the zip now.
5. **Turn on GPU scheduling**, if it is off: Windows Settings > System > Display > Graphics > Change default graphics settings > **Hardware-accelerated GPU scheduling**. Restart the PC after changing it.
6. **Start the game**, open the graphics settings, and set **Dynamic Resolution** to **DLSS** (any quality mode in the row **DLSS**). Below it, choose **Frame Generation**: 2X, 3X or 4X. Then click **Apply**.

**Co-op:** only you need it. The host and the other players install nothing.

## Check that it works

- Press **Ctrl+F10** while you play: frame generation goes off, and on again with the next press.
- The NVIDIA overlay (Alt+R) shows the frames that reach the screen. The game's own counter shows only the real ones.
- If it stays off, the text next to the **Frame Generation** row says why.

## Something is wrong?

- **"another program's dxgi.dll is in the game folder" or "ReShade is installed for this game":** sotf-dlssg needs that file name and never replaces a file of another program. Remove ReShade from this game with its setup program, or rename its `dxgi.dll` to `d3d11.dll` (ReShade works under that name too, but nobody has tested the two together). Then run `install.bat` again.
- **RedLoader** can stay. The installer does not touch it or its mods.
- **"download of ... failed":** open the address from the message in a web browser, put the file it saves next to `install.bat`, and run `install.bat` again. The file gets the same checks as a download.
- **"is running. Close Sons Of The Forest first":** the game is still open. If its window is gone, wait a few seconds or end `SonsOfTheForest.exe` in the Task Manager.
- **"is a dedicated server":** you chose the server's folder. Choose the game's.
- **Laptop:** in Windows Settings > System > Display > Graphics, set `SonsOfTheForest.exe` to **High performance**.
- **You need help:** close the game, open the folder `sotf-dlssg` in the game folder and double-click **`collect-logs.bat`**. Attach the zip it puts on your desktop to a [new issue](https://github.com/flopsy2iqq/sotf-dlssg/issues/new). It holds no server names, Steam IDs, chat or user name.

## Update

Download the new zip, unpack it and run its `install.bat`. It replaces the old version and keeps your settings. The NVIDIA files are not downloaded again while the installed ones are intact.

## Uninstall

1. In Steam, right-click **Sons Of The Forest**, choose **Manage**, then **Browse local files**.
2. Open the folder **`sotf-dlssg`** and double-click **`uninstall.bat`**.
3. Wait for "sotf-dlssg is removed" and press **Enter**.

The game folder is then as it was before, and the uninstaller has removed itself too. `uninstall.bat -KeepData` keeps your settings and the logs.

## Options

Run them in a command prompt in the unpacked folder:

| Command | What it does |
|---|---|
| `install.bat -GameDir "D:\Games\Sons Of The Forest"` | takes this folder, without the window |
| `install.bat -NoSpoof` | RTX 20 and 30: without dlssg_for_sm86 (frame generation then does not run) |
| `install.bat -NoMfgUnlocker` | RTX 40: without MFG-Unlocker (2X only) |
| `install.bat -SmoothMotion Keep` | leaves the NVIDIA driver profile alone |

## Support

sotf-dlssg is free. If it helped, you can [buy the author a coffee on Ko-fi](https://ko-fi.com/flopsy2iq) or [join on Patreon](https://www.patreon.com/c/flopsy2iq). It is optional.

[![Support on Ko-fi](https://img.shields.io/badge/Support-Ko--fi-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/flopsy2iq) [![Support on Patreon](https://img.shields.io/badge/Patreon-FF424D?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/c/flopsy2iq)
