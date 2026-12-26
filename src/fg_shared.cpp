#include "fg_shared.h"

#include <windows.h>

#include <cstdio>

#include "fg_policy.h"

namespace sfg {

bool ValidFgChoice(int choice) { return choice == static_cast<int>(kFgChoiceOff) || ValidFgMultiplier(choice); }

FgShared& FgShared::Get() {
    static FgShared instance;
    return instance;
}

FgStatus FgShared::Status() const {
    std::lock_guard<std::mutex> lock(mu_);
    return status_;
}

bool FgShared::Request(int choice, bool save) {
    if (!ValidFgChoice(choice)) return false;
    std::lock_guard<std::mutex> lock(mu_);
    // A save asked for by an earlier request of the same frame is not lost.
    save_ = pending_ ? (save_ || save) : save;
    pending_ = true;
    choice_ = static_cast<unsigned>(choice);
    return true;
}

bool FgShared::TakeRequest(unsigned* choice, bool* save) {
    std::lock_guard<std::mutex> lock(mu_);
    if (!pending_) return false;
    pending_ = false;
    if (choice) *choice = choice_;
    if (save) *save = save_;
    return true;
}

unsigned FgChoiceOf(const FgStatus& status) { return status.fgUserOn ? status.multRequested : kFgChoiceOff; }

IniKeyValues SavedChoiceKeys(unsigned choice) {
    if (choice == kFgChoiceOff) return {{"start_with_fg", "0"}};
    return {{"start_with_fg", "1"}, {"fg_multiplier", std::to_string(choice)}};
}

unsigned MultiplierMax(bool maxKnown, uint32_t numFramesToGenerateMax) {
    if (!maxKnown) return 0;
    return ChooseFgMultiplier(4, numFramesToGenerateMax).multiplier;
}

std::string StatusReason(bool fgOn, bool userOn, const std::string& userOffReason, const std::string& gateReason) {
    if (fgOn) return "on";
    if (!userOn) return userOffReason;
    if (!gateReason.empty()) return gateReason;
    return "off";
}

std::string GateReasonNow(bool supported, bool stalled, const std::string& lastFrameReason) {
    if (supported && stalled) return "D3D12 stall";
    return lastFrameReason;
}

bool FgPausedInSecond(uint32_t presents, uint32_t fgFrames, uint64_t generated, bool stateAnswered) {
    return stateAnswered && fgFrames > 0 && uint64_t{fgFrames} * 2 >= presents && generated == 0;
}

std::string HotkeyText(const Hotkey& hotkey) {
    std::string text;
    if (hotkey.ctrl) text += "Ctrl+";
    if (hotkey.shift) text += "Shift+";
    if (hotkey.alt) text += "Alt+";
    const unsigned vk = hotkey.vk;
    if (vk >= VK_F1 && vk <= VK_F24) {
        text += "F" + std::to_string(vk - VK_F1 + 1);
    } else if ((vk >= 'A' && vk <= 'Z') || (vk >= '0' && vk <= '9')) {
        text += static_cast<char>(vk);
    } else {
        char buf[16];
        std::snprintf(buf, sizeof(buf), "VK 0x%02X", vk);
        text += buf;
    }
    return text;
}

}  // namespace sfg
