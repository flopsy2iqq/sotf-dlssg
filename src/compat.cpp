#include "compat.h"

#include <cmath>

namespace sfg {
namespace {

std::string Dlss5AddOnRefusal(const std::string& addOn) {
    return addOn +
           " hooks the same DLSS call as sotf-dlssg, and the two cannot run together yet; remove the add-on to use "
           "frame generation";
}

CompatResult Refuse(std::string reason) {
    CompatResult r;
    r.ok = false;
    r.reason = std::move(reason);
    return r;
}

// A profile name for a reason: at most 20 bytes, cut at a whole UTF-8
// character and marked with "...".
std::string ShortProfileName(const std::string& name) {
    constexpr size_t kMax = 20;
    if (name.size() <= kMax) return name;
    size_t n = kMax - 3;
    while (n > 0 && (static_cast<unsigned char>(name[n]) & 0xC0) == 0x80) --n;
    return name.substr(0, n) + "...";
}

bool IsHdrFormat(DXGI_FORMAT f) {
    return f == DXGI_FORMAT_R16G16B16A16_FLOAT || f == DXGI_FORMAT_R10G10B10A2_UNORM;
}

}  // namespace

SmoothMotionFix SmoothMotionFixOf(const CompatInputs& in) {
    if (in.sm_profile.empty()) return SmoothMotionFix::Installer;
    if (in.sm_dx11_excluded) return SmoothMotionFix::GlobalProfile;
    if (in.sm_profile_foreign) return SmoothMotionFix::ForeignProfile;
    return SmoothMotionFix::Installer;
}

std::string SmoothMotionRefusal(const CompatInputs& in) {
    switch (SmoothMotionFixOf(in)) {
        case SmoothMotionFix::GlobalProfile:
            return "NVIDIA Smooth Motion is still on for the game, though the profile \"" +
                   ShortProfileName(in.sm_profile) +
                   "\" keeps DX11 out; DLSS-G cannot run with it. In NVIDIA Profile Inspector set Smooth Motion - "
                   "Enabled APIs to 5 in the global profile (\"Base Profile\") too, then restart the game.";
        case SmoothMotionFix::ForeignProfile:
            return "NVIDIA Smooth Motion is on for the game; DLSS-G cannot run with it. SonsOfTheForest.exe gets "
                   "another game's NVIDIA profile \"" +
                   ShortProfileName(in.sm_profile) +
                   "\", which the installer leaves alone: in NVIDIA Profile Inspector set its Smooth Motion - Enabled "
                   "APIs to 5, then restart the game.";
        case SmoothMotionFix::Installer:
            break;
    }
    return "NVIDIA Smooth Motion (the driver's own frame generation) is active for Sons Of The Forest, even if the "
           "NVIDIA App shows it off. It cannot run with DLSS-G. Run install.bat again to turn it off for the game (or "
           "see the README), then restart the game.";
}

std::string ChainShapeRefusal(const DXGI_SWAP_CHAIN_DESC1& desc, const DXGI_SWAP_CHAIN_FULLSCREEN_DESC* fullscreen) {
    if (IsHdrFormat(desc.Format))
        return "HDR output is on (swap chain format " + std::to_string(static_cast<int>(desc.Format)) +
               "); frame generation supports SDR only for now: turn HDR off in the game, or for the monitor in Windows";
    const bool flip =
        desc.SwapEffect == DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL || desc.SwapEffect == DXGI_SWAP_EFFECT_FLIP_DISCARD;
    if (!flip || (fullscreen && !fullscreen->Windowed))
        return "exclusive fullscreen: frame generation needs the game in borderless or windowed mode (Options > "
               "Display)";
    if (desc.SampleDesc.Count > 1)
        return "the swap chain has " + std::to_string(desc.SampleDesc.Count) + " samples per pixel";
    if (desc.Format != DXGI_FORMAT_R8G8B8A8_UNORM)
        return "unsupported swap chain format " + std::to_string(static_cast<int>(desc.Format)) +
               " (expected R8G8B8A8_UNORM)";
    return {};
}

bool AspectMismatch(double aW, double aH, double bW, double bH) {
    if (aW == 0 || aH == 0 || bW == 0 || bH == 0) return false;
    // |(aW/aH) / (bW/bH) - 1| > 0.005, rearranged to
    // 200 * |aW*bH - aH*bW| > |aH*bW| so that integer sizes compare exactly
    // (0.005 has no exact binary representation).
    return 200.0 * std::fabs(aW * bH - aH * bW) > std::fabs(aH * bW);
}

CompatResult EvaluateCompat(const CompatInputs& in) {
    if (in.nvpresent_caller) return Refuse(SmoothMotionRefusal(in));
    if (!in.chain_refusal.empty()) return Refuse(in.chain_refusal);
    if (in.dlss5_bridge_loaded)
        return Refuse(Dlss5AddOnRefusal("DLSS 5 Bridge (" +
                                        (in.dlss5_bridge_file.empty() ? std::string("dlss5-bridge.addon64")
                                                                      : in.dlss5_bridge_file) +
                                        ")"));
    if (in.renodx_dlss5_loaded) return Refuse(Dlss5AddOnRefusal("RenoDX DLSS5 (renodx-dlss5.addon64)"));
    if (!in.hags_on) return Refuse("hardware-accelerated GPU scheduling is off");
    return CompatResult();
}

CompatInputs ReadCompatInputs() {
    CompatInputs in;
    in.hags_on = ReadHagsEnabled();
    in.dlss5_bridge_file = LoadedDlss5BridgeFile();
    in.dlss5_bridge_loaded = !in.dlss5_bridge_file.empty();
    in.renodx_dlss5_loaded = GetModuleHandleW(L"renodx-dlss5.addon64") != nullptr;
    return in;
}

std::string LoadedDlss5BridgeFile() {
    for (const wchar_t* name : {L"dlss5-bridge.addon64", L"dlss5-dx11-bridge.addon64"}) {
        if (GetModuleHandleW(name)) {
            std::string file;
            for (const wchar_t* c = name; *c; ++c) file.push_back(static_cast<char>(*c));
            return file;
        }
    }
    return {};
}

bool ReadHagsEnabled() {
    DWORD value = 0;
    DWORD size = sizeof(value);
    const LSTATUS st = RegGetValueW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers",
                                    L"HwSchMode", RRF_RT_REG_DWORD, nullptr, &value, &size);
    return st == ERROR_SUCCESS && value == 2;
}

}  // namespace sfg
