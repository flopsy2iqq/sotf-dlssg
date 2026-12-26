#pragma once
// One-time start-up on the first CreateDXGIFactory* call. "possible" means:
// enabled in the config and Streamline initialised from <data_dir>\sl.
// Compatibility is evaluated per swap chain in FactoryHook, because it needs
// the swap chain's description and the module state at that moment.
#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

#include "compat.h"
#include "config.h"
#include "driver_profile.h"

namespace sfg {

// How the bridge is loaded. Standalone: it is the process's dxgi.dll (in the
// game folder), which d3d11.dll's import and UnityPlayer's LoadLibrary find
// before System32's. Proxy: any other file name, i.e. ReShade's
// [PROXY] ProxyLibrary, or a test loading it by path.
enum class BridgeMode { Proxy, Standalone };

// Standalone when the file name part of modulePath is "dxgi.dll"
// (case-insensitive); Proxy otherwise, including for an empty path.
BridgeMode BridgeModeFromPath(const std::wstring& modulePath);
const char* BridgeModeName(BridgeMode mode);  // "standalone" or "proxy"

// The start banner's first line in bridge.log: "sotf-dlssg <SFG_VERSION>
// (<what the bridge does>)", with no milestone text.
std::string BannerLine();

// The banner line about the game folder's dxgi.dll. isThisBridge: that file
// is this module (standalone), which is never called ReShade.
std::string GameFolderDxgiLine(bool loaded, bool isThisBridge, const std::string& path, const std::string& version);

// Pure: the dedicated server's exe, or -batchmode or -nographics on the
// command line: nothing to present, so the bridge does nothing.
bool IsHeadless(const std::wstring& exePath, const std::wstring& commandLine);

// What the bootstrap starts (pure): the spoof, MFG-Unlocker and Streamline
// only when the bridge is enabled and the process has graphics; otherwise the
// game passes through with reason, "disabled in sotf-dlssg.ini" first.
struct BridgeStart {
    bool start = false;
    std::string reason;  // empty when start
};
BridgeStart PlanBridgeStart(bool enabled, bool headless);

struct BootstrapState {
    bool possible = false;
    BridgeMode mode = BridgeMode::Proxy;  // from BridgeModule()'s file name
    std::string reason;         // why not possible; empty when possible
    Config config;
    std::wstring game_dir;      // directory of the host exe
    std::wstring data_dir;      // <game_dir>\sotf-dlssg
    std::wstring config_path;   // <data_dir>\sotf-dlssg.ini (read here; the settings row writes it)
    bool started = false;       // PlanBridgeStart: enabled, and the process has graphics
    CompatInputs compat;        // registry HAGS read at bootstrap; module flags re-read and
                                // HAGS taken from the render adapter per swap chain (FactoryHook)
    bool streamline_ok = false;       // StreamlineRuntime::Init succeeded
    std::string streamline_error;     // why not, for the log and the decision line
    bool spoof_loaded = false;        // dlssg_for_sm86 is in the process (DecideSpoof)
    // MFG-Unlocker is in the process: the pinned copy in data_dir\mfg that
    // the bootstrap loaded (DecideMfg), or a copy the user installed.
    bool mfg_loaded = false;
    DriverProfileReport driver_profile;
    // DriverProfileNotes(driver_profile, the add-on that needs sotf-dlssg\sl's
    // DLSS-G: dlssg_for_sm86 on an RTX 20/30, MFG-Unlocker on an RTX 40).
    std::vector<DriverProfileNote> driver_notes;
};

void SetBridgeModule(HMODULE module);
HMODULE BridgeModule();

// Runs once (std::call_once), in this order: loads <data_dir>\sotf-dlssg.ini;
// moves the previous run's <data_dir>\logs\bridge.log to bridge.prev.log and
// opens a new one; logs the banner (version, host exe, this module and its
// mode, Windows build, version.dll, ReShade, the config, every DXGI adapter
// with its driver and D3DKMT state); reads CompatInputs; loads dlssg_for_sm86
// (DecideSpoof) and MFG-Unlocker (DecideMfg); reads the driver profile and
// logs its findings; initialises Streamline from <data_dir>\sl; publishes
// what the settings row shows (FgShared) and starts the probe when asked.
// Must not be called from DllMain. Adapters are enumerated through
// GetSystemDxgi() under InternalCallScope.
const BootstrapState& BootstrapRunOnce();

}  // namespace sfg
