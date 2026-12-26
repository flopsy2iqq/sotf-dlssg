#pragma once
// sotf-dlssg.ini, sections [bridge] and [debug]. Missing keys keep their
// defaults; an invalid value keeps the default and is reported in warnings.
#include <string>
#include <vector>

#include "ini.h"
#include "log.h"

namespace sfg {

struct Hotkey {
    unsigned vk = 0x79;  // VK_F10
    bool ctrl = true;
    bool shift = false;
    bool alt = false;
};

struct Config {
    bool enabled = true;           // enabled=1
    bool start_with_fg = true;     // start_with_fg=1
    Hotkey hotkey;                 // hotkey=ctrl+f10
    unsigned max_frame_latency = 0;  // 0 = unset; 1..16 overrides the game's value
    LogLevel log_level = LogLevel::Info;  // log_level=error|warn|info|debug
    // Camera A/B switches (FrameConstantsOptions), for a game update that
    // changes a convention.
    bool camera_flip_handedness = false;  // camera_flip_handedness=0|1 (flipHandedness)
    bool camera_negate_side = false;      // camera_negate_side=0|1 (negateSide)
    // When Streamline says DLSS-G is unsupported: 0 fails the presenter, so the
    // chain passes through (spec criterion 5); 1 keeps the M2 behaviour of
    // proxying without DLSS-G.
    bool proxy_without_fg = false;  // proxy_without_fg=0|1
    // 1 sets tags and constants every frame with a capture and a fresh camera
    // even while DLSS-G is unsupported or off (test app).
    bool tag_without_fg = false;  // tag_without_fg=0|1
    // Video memory guard (spec 6.11): free budget must cover the DLSS-G
    // estimate plus a headroom. fg_vram_headroom_mib=auto (the default) sets
    // fg_vram_headroom_auto: the headroom follows the render adapter's budget
    // (AutoVramHeadroomMib), and a 2X shortfall within VramTightToleranceMib
    // turns DLSS-G on anyway as "tight". A number 0..65536 clears it and is
    // the headroom, with the guard as before auto existed (a 512 kept DLSS-G
    // off on the 4 GB RTX 3050 Ti laptop: 346 MiB free for 283 MiB). A
    // number that keeps DLSS-G off where auto would run it is switched to
    // auto by the presenter and saved as auto (DecideVramHeadroom).
    bool fg_vram_headroom_auto = true;  // fg_vram_headroom_mib=auto
    unsigned fg_vram_headroom_mib = 0;  // fg_vram_headroom_mib=<MiB>, used when not auto
    // When the process bound VERSION.dll to System32 (Windows 11 25H2), the
    // bootstrap loads the game folder's version.dll itself only if it is the
    // pinned dlssg_for_sm86 release; 1 loads any version.dll there.
    bool spoof_load_any = false;  // spoof_load_any=0|1
    // On an RTX 40 the bootstrap loads the pinned MFG-Unlocker that the
    // installer put into sotf-dlssg\mfg (DecideMfg); 0 leaves it unloaded, so
    // that DLSS-G runs as NVIDIA ships it (2X).
    bool mfg_unlocker = true;  // mfg_unlocker=0|1
    // Multi frame generation (spec 3, 6.8): the multiplier asked of DLSS-G,
    // numFramesToGenerate = fg_multiplier - 1. Streamline's
    // numFramesToGenerateMax and the video memory guard may lower it
    // (ChooseFgMultiplier, DecideVramMultiplier); SetFgMultiplier changes it
    // at runtime.
    unsigned fg_multiplier = 2;  // fg_multiplier=2|3|4
    // 1 presents real frames only while the mouse cursor is visible or the
    // game is paused (menus, the inventory), so that DLSS-G does not
    // interpolate text and cursors (pause_rules.h).
    bool pause_in_menus = true;  // pause_in_menus=0|1
    // 1 gives DLSS-G the frame without the HUD as well, so that the HUD does
    // not smear; it turns itself off when the frame cannot be captured
    // (hudless.h).
    bool hudless = true;  // hudless=0|1
    // HDRP renders the scene upside down in memory (row 0 is the bottom) and
    // flips it only when it writes the back buffer. DLSS-G compares depth and
    // motion vectors with the back buffer, so the capture flips them; 0
    // passes them as the game has them (capture_slots.h).
    bool flip_inputs = true;  // flip_inputs=0|1
    // 1 adds the game's own settings row (Off/2X/3X/4X) to its graphics
    // options (game_menu.h).
    bool settings_row = true;  // settings_row=0|1
    // Section [debug]. The diagnostic first run: logs what the mod sees of
    // the game, bounded (probe.h).
    bool probe = false;  // [debug] probe=0|1
    std::vector<std::string> warnings;    // human-readable parse problems
};

// Accepts "ctrl+f10", "Ctrl+Shift+G", "alt+5", "f9". Key names: F1..F24,
// A..Z, 0..9. Modifiers: ctrl, shift, alt. Case-insensitive, no spaces.
bool ParseHotkey(const std::string& text, Hotkey* out);

Config ParseConfig(const IniFile& ini);
// Defaults when the file is missing.
Config LoadConfig(const std::wstring& path);

}  // namespace sfg
