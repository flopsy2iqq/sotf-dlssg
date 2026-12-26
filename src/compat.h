#pragma once
// Reasons why the game's swap chain is not proxied although the bridge could
// run: pure rules over what FactoryHook observed at the swap chain's creation.
#include <windows.h>
#include <dxgi1_2.h>

#include <string>

namespace sfg {

struct CompatInputs {
    // ReadCompatInputs: the registry value (HwSchMode == 2). Per swap chain
    // FactoryHook replaces it with the render adapter's D3DKMT state and uses
    // the registry value only when D3DKMT cannot answer (EvaluateChainCompat).
    bool hags_on = false;
    // The DLSS 5 ReShade add-ons hook the same DLSS evaluate as the bridge.
    bool dlss5_bridge_loaded = false;   // LoadedDlss5BridgeFile() is not empty
    std::string dlss5_bridge_file;      // ... and which file it is, for the reason
    bool renodx_dlss5_loaded = false;   // GetModuleHandleW(L"renodx-dlss5.addon64")
    // NVIDIA Smooth Motion creates the game's swap chain: NvPresentInCallStack()
    // at its CreateSwapChainForHwnd (FactoryHook sets it per swap chain).
    bool nvpresent_caller = false;
    // The driver profile that holds the game's exe, for rule 1's reason; the
    // bootstrap sets them from ReadDriverProfile. sm_profile: its name
    // (UTF-8), empty when none holds the exe or the settings could not be
    // read; sm_profile_foreign: it is another game's predefined profile;
    // sm_dx11_excluded: "Smooth Motion - Enabled APIs" in effect for it
    // already lacks DX11 (SmoothMotionDx11Excluded).
    std::string sm_profile;
    bool sm_profile_foreign = false;
    bool sm_dx11_excluded = false;
    // ChainShapeRefusal of the swap chain, which FactoryHook sets.
    std::string chain_refusal;
};

struct CompatResult {
    bool ok = true;
    std::string reason;  // empty when ok; otherwise the first failing rule, in English
};

// Rules in this order; the first that fails is reported:
//  1. nvpresent_caller       -> SmoothMotionRefusal(in)
//  2. chain_refusal          -> chain_refusal
//  3. dlss5_bridge_loaded    -> "DLSS 5 Bridge (<file>) hooks the same DLSS call as sotf-dlssg ..."
//  4. renodx_dlss5_loaded    -> the same for "RenoDX DLSS5 (renodx-dlss5.addon64)"
//  5. !hags_on               -> "hardware-accelerated GPU scheduling is off"
CompatResult EvaluateCompat(const CompatInputs& in);

// The swap chains Unity makes on the game window, and which of them the
// bridge can stand in for. Unity 2022.2 creates a flip-model chain for
// windowed and borderless mode (R8G8B8A8_UNORM, FLIP_SEQUENTIAL) and another,
// blt-model one when the player picks exclusive fullscreen; it keeps the
// first and returns to it later. With HDR output the format is R16G16B16A16
// or R10G10B10A2. Empty when the chain can be proxied, else the reason:
//  - an HDR format           -> "HDR output is on ..."
//  - a blt-model swap effect, or a fullscreen description that is not
//    windowed                -> "exclusive fullscreen ..."
//  - MSAA back buffers or another format -> the format or sample count
std::string ChainShapeRefusal(const DXGI_SWAP_CHAIN_DESC1& desc, const DXGI_SWAP_CHAIN_FULLSCREEN_DESC* fullscreen);

// Rule 1's reason, by the driver profile that holds the game's exe:
//  - sm_dx11_excluded with a profile: the global profile still turns it on;
//  - sm_profile_foreign: the installer leaves another game's profile alone;
//  - else: running the installer again turns it off.
// A profile name longer than 20 bytes is cut at a whole UTF-8 character.
std::string SmoothMotionRefusal(const CompatInputs& in);

enum class SmoothMotionFix { Installer, GlobalProfile, ForeignProfile };
SmoothMotionFix SmoothMotionFixOf(const CompatInputs& in);

// True when the aspect ratios aW/aH and bW/bH differ by more than 0.5%.
// False when any argument is zero.
bool AspectMismatch(double aW, double aH, double bW, double bH);

// The HAGS registry value (the fallback) and the module flags.
CompatInputs ReadCompatInputs();

// HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers HwSchMode == 2. The
// value can be absent while HAGS is on for the GPU (hybrid laptops), so it is
// only the fallback for the per-adapter state (adapter_caps.h).
bool ReadHagsEnabled();

// The DLSS 5 Bridge ReShade add-on in the process, by its file name:
// "dlss5-bridge.addon64", or "dlss5-dx11-bridge.addon64" (its name up to
// 1.1.0, which ReShade still loads); empty when neither is loaded.
std::string LoadedDlss5BridgeFile();

}  // namespace sfg
