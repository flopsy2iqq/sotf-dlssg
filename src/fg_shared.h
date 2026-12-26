#pragma once
// The process-wide state the in-game settings row (game_menu.h) shows, and
// the requests it makes. Three writers meet here: the bootstrap and
// FactoryHook (why the bridge passes through), the presenter on Unity's
// render thread (the status, once per second and at every change) and the
// settings row on Unity's main thread (requests, which the presenter picks up
// at the start of its next frame). Plus the pure texts and rules both use.
#include <cstdint>
#include <mutex>
#include <string>

#include "config.h"
#include "ini.h"

namespace sfg {

enum class FgAvailability {
    NotDecided,   // no main-window swap chain was decided yet
    PassThrough,  // the game's chain passes through: stateReason says why
    ProxyNoFg,    // proxied, but DLSS-G cannot run: stateReason says why
    Available,    // proxied with DLSS-G
};

struct FgStatus {
    FgAvailability availability = FgAvailability::NotDecided;
    bool fgOn = false;            // Streamline has DLSS-G on
    bool fgUserOn = false;        // the user's switch: start_with_fg, the hotkey, the settings row
    bool fgPaused = false;        // on, but Streamline generated nothing in the last second (window not focused)
    bool menuPaused = false;      // only pause_in_menus keeps DLSS-G off; the rates are those before the menu
    unsigned multRequested = 2;   // fg_multiplier, then the settings row
    unsigned multUsed = 2;        // what the DLSS-G options carry
    unsigned multMax = 0;         // the highest multiplier Streamline allows; 0 until it was asked
    float baseFps = 0;            // the game's own frames per second
    float presentedFps = 0;       // generated frames included
    std::string reason;           // "on", or why DLSS-G is off now
    std::string stateReason;      // why availability is below Available
    std::string note;             // why multUsed < multRequested, or the video memory note
    std::string gpuName;
};

// What the settings row asks for: 0 is Off, 2..4 is on at that multiplier.
constexpr unsigned kFgChoiceOff = 0;
bool ValidFgChoice(int choice);

class FgShared {
public:
    static FgShared& Get();

    FgStatus Status() const;
    template <class F>
    void Update(F&& change) {
        std::lock_guard<std::mutex> lock(mu_);
        change(status_);
    }

    // The settings row, any thread. False for an invalid choice. The last
    // request before the presenter's next frame wins. With save, the choice
    // becomes the default in sotf-dlssg.ini.
    bool Request(int choice, bool save);
    // The presenter: true once per request.
    bool TakeRequest(unsigned* choice, bool* save);

private:
    mutable std::mutex mu_;
    FgStatus status_;
    bool pending_ = false;
    unsigned choice_ = 0;
    bool save_ = false;
};

// Off, or on at multRequested: the settings row's selected option.
unsigned FgChoiceOf(const FgStatus& status);

// The keys a saved choice writes into [bridge]: start_with_fg, and
// fg_multiplier unless the choice is Off (which keeps the multiplier).
IniKeyValues SavedChoiceKeys(unsigned choice);

// FgStatus::multMax: 0 while Streamline's numFramesToGenerateMax is not
// known, else the highest multiplier it allows, 2..4.
unsigned MultiplierMax(bool maxKnown, uint32_t numFramesToGenerateMax);

// The status' reason: "on"; else, while the user's switch is off, userOffReason;
// else the gate's reason of the last frame; else "off".
std::string StatusReason(bool fgOn, bool userOn, const std::string& userOffReason, const std::string& gateReason);

// StatusReason's gateReason: the gate's reason of the last decided frame,
// except during a D3D12 stall, which skips every frame's decision: then
// "D3D12 stall", unless the adapter cannot run DLSS-G at all.
std::string GateReasonNow(bool supported, bool stalled, const std::string& lastFrameReason);

// DLSS-G was on for at least half of the second's Presents, slDLSSGGetState
// has answered, and Streamline generated no frame: it pauses interpolation
// while the game window is not focused, with the mode still eOn.
bool FgPausedInSecond(uint32_t presents, uint32_t fgFrames, uint64_t generated, bool stateAnswered);

// "Ctrl+F10", "Ctrl+Shift+G", "Alt+5".
std::string HotkeyText(const Hotkey& hotkey);

}  // namespace sfg
