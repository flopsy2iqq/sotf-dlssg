#pragma once
// dlssg_for_sm86, which runs DLSS-G on RTX 30 (and RTX 20) GPUs, is a
// version.dll proxy. The game's mod loader RedLoader is a version.dll proxy
// too, so the installer puts the spoof into <game>\sotf-dlssg\spoof\ and the
// bootstrap loads it from there by full path, before slInit. A copy the user
// put next to the game's exe still counts when it is the pinned release: it
// may be loaded already (UnityPlayer.dll imports VERSION.dll), or the
// process bound VERSION.dll to System32 and the bootstrap loads it.
//
// Other mods use the name version.dll too, so every such file is identified
// by the pinned hash or by MFG-Unlocker's export before it is called the
// spoof.
#include <windows.h>

#include <cstdint>
#include <string>

namespace sfg {

// SHA-256 of version.dll from sdli1995/dlssg_for_sm86 commit 9621db57 (tag
// 0.3.5), the release the installer pins.
constexpr char kPinnedSpoofSha256[] = "c3934a09399f022504227c72df0bf8c0de55f9a08880dddde898c5262cefa838";

// The export every MFG-Unlocker build has (github.com/dashdogy/MFG-Unlocker;
// it refuses to chain a module with it, so as not to load itself twice).
constexpr char kMfgQueryExport[] = "MfgUnlockSingleModuleQuery";

// What a game-folder version.dll is.
enum class VersionDllKind { Sm86Pin, MfgUnlocker, Unknown };

// Pure: the pinned dlssg_for_sm86 by its SHA-256 (lower-case hex), else
// MFG-Unlocker when the file exports kMfgQueryExport, else unknown.
VersionDllKind IdentifyVersionDll(const std::string& sha256, bool exportsMfgQuery);

struct SpoofInputs {
    // <game>\version.dll in the process.
    bool game_loaded = false;
    std::string game_loaded_sha256;  // empty when unknown
    // <data dir>\spoof\version.dll, the installer's copy.
    bool own_exists = false;
    std::string own_sha256;   // lower-case hex; empty when unknown
    bool own_is_mfg = false;  // it exports kMfgQueryExport (FileExportsName)
    // <game>\version.dll as a file (looked at only when it is not loaded).
    bool game_exists = false;
    std::string game_sha256;
    bool allow_any = false;  // sotf-dlssg.ini spoof_load_any=1
};

enum class SpoofAction {
    AlreadyLoaded,   // the pinned spoof from the game folder is in the process
    NotPresent,      // nothing to load
    LoadOwn,         // load <data dir>\spoof\version.dll
    LoadGameFolder,  // load <game>\version.dll, the pinned spoof the process did not bind
    Refused,         // the installer's folder holds something else
};

struct SpoofDecision {
    SpoofAction action = SpoofAction::NotPresent;
    std::string reason;  // for the log
};

// Pure, in this order:
//  1. The game folder's version.dll is loaded and is the pin: AlreadyLoaded;
//  2. the installer's copy exists: LoadOwn when it is the pin, or anything but
//     MFG-Unlocker with spoof_load_any=1; Refused otherwise;
//  3. The game folder's version.dll exists, is not loaded and is the pin:
//     LoadGameFolder;
//  4. NotPresent. Another mod's version.dll in the game folder (RedLoader) is
//     named in the reason and left alone.
SpoofDecision DecideSpoof(const SpoofInputs& in);

// <dataDir>\spoof\version.dll.
std::wstring SpoofPath(const std::wstring& dataDir);

// True when the PE file exports a function of that name. The file is mapped
// as an image resource (LOAD_LIBRARY_AS_DATAFILE |
// LOAD_LIBRARY_AS_IMAGE_RESOURCE): none of its code runs. False with *error
// when it cannot be mapped or its export table is broken.
bool FileExportsName(const std::wstring& path, const char* name, std::string* error);

// Lower-case hex SHA-256 of a file (CryptoAPI in ADVAPI32).
bool Sha256File(const std::wstring& path, std::string* hex, std::string* error);

// LoadLibraryExW(path, LOAD_WITH_ALTERED_SEARCH_PATH). Not from DllMain.
HMODULE LoadSpoofModule(const std::wstring& path, std::string* error);

}  // namespace sfg
