#include <windows.h>

#include <string>

#include "spoof_loader.h"
#include "test_framework.h"

using namespace sfg;

namespace {

std::wstring TempDir(const wchar_t* leaf) {
    wchar_t buf[MAX_PATH] = {};
    GetTempPathW(MAX_PATH, buf);
    std::wstring dir = std::wstring(buf) + leaf;
    CreateDirectoryW(dir.c_str(), nullptr);
    return dir;
}

bool WriteBytes(const std::wstring& path, const char* data, DWORD size) {
    HANDLE f = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (f == INVALID_HANDLE_VALUE) return false;
    DWORD written = 0;
    const bool ok = WriteFile(f, data, size, &written, nullptr) && written == size;
    CloseHandle(f);
    return ok;
}

}  // namespace

TEST(Spoof_Sha256OfAKnownFile) {
    const std::wstring path = TempDir(L"sfg_spoof_sha") + L"\\abc.bin";
    REQUIRE(WriteBytes(path, "abc", 3));
    std::string hex, err;
    REQUIRE(Sha256File(path, &hex, &err));
    CHECK_EQ(hex, std::string("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
    CHECK(!Sha256File(path + L".missing", &hex, &err));
    CHECK(!err.empty());
    DeleteFileW(path.c_str());
    RemoveDirectoryW(TempDir(L"sfg_spoof_sha").c_str());
}

// A DLL named version.dll is loaded by full path next to System32's
// VERSION.dll, which the test executable imports statically.
TEST(Spoof_LoadsASecondVersionDllByFullPath) {
    const HMODULE system = GetModuleHandleW(L"version.dll");
    REQUIRE(system != nullptr);
    const std::wstring dir = TempDir(L"sfg_spoof_load");
    const std::wstring path = dir + L"\\version.dll";
    REQUIRE(CopyFileW(L"" SFG_SPOOF_FIXTURE_PATH, path.c_str(), FALSE));
    SetEnvironmentVariableW(L"SFG_SPOOF_FIXTURE_LOADED", nullptr);

    std::string err;
    const HMODULE loaded = LoadSpoofModule(path, &err);
    REQUIRE(loaded != nullptr);
    CHECK(loaded != system);
    wchar_t name[MAX_PATH] = {};
    GetModuleFileNameW(loaded, name, MAX_PATH);
    CHECK(_wcsicmp(name, path.c_str()) == 0);
    wchar_t mark[4] = {};
    CHECK(GetEnvironmentVariableW(L"SFG_SPOOF_FIXTURE_LOADED", mark, 4) == 1);
    CHECK(GetModuleHandleW(L"version.dll") == system);  // the process's binding is unchanged

    CHECK(LoadSpoofModule(dir + L"\\missing.dll", &err) == nullptr);
    CHECK(!err.empty());
    FreeLibrary(loaded);
    DeleteFileW(path.c_str());
    RemoveDirectoryW(dir.c_str());
}

// ---------------------------------------------------------------------------
// What a game-folder version.dll is: the pinned dlssg_for_sm86 by its hash, a
// copy of MFG-Unlocker by the export every build of it has, else unknown.

namespace {

const std::string kOtherSha = "1111111111111111111111111111111111111111111111111111111111111111";

}  // namespace

TEST(Spoof_VersionDllIsIdentifiedByHashThenByExport) {
    CHECK(IdentifyVersionDll(kPinnedSpoofSha256, false) == VersionDllKind::Sm86Pin);
    CHECK(IdentifyVersionDll(kOtherSha, true) == VersionDllKind::MfgUnlocker);
    CHECK(IdentifyVersionDll(kOtherSha, false) == VersionDllKind::Unknown);
    CHECK(IdentifyVersionDll("", false) == VersionDllKind::Unknown);
    CHECK(IdentifyVersionDll("", true) == VersionDllKind::MfgUnlocker);
}

// The export probe maps the file as data: its DllMain never runs.
TEST(Spoof_TheExportProbeReadsAFileWithoutRunningIt) {
    SetEnvironmentVariableW(L"SFG_MFG_FIXTURE_LOADED", nullptr);
    std::string err;
    CHECK(FileExportsName(L"" SFG_MFG_FIXTURE_PATH, "MfgUnlockSingleModuleQuery", &err));
    CHECK(!FileExportsName(L"" SFG_SPOOF_FIXTURE_PATH, "MfgUnlockSingleModuleQuery", &err));
    CHECK(FileExportsName(L"" SFG_SPOOF_FIXTURE_PATH, "SfgSpoofFixture", &err));
    wchar_t mark[4] = {};
    CHECK(GetEnvironmentVariableW(L"SFG_MFG_FIXTURE_LOADED", mark, 4) == 0);

    err.clear();
    CHECK(!FileExportsName(TempDir(L"sfg_spoof_probe") + L"\\missing.dll", "MfgUnlockSingleModuleQuery", &err));
    CHECK(!err.empty());
    const std::wstring text = TempDir(L"sfg_spoof_probe") + L"\\not-a-dll.dll";
    REQUIRE(WriteBytes(text, "not a PE file", 13));
    err.clear();
    CHECK(!FileExportsName(text, "MfgUnlockSingleModuleQuery", &err));
    CHECK(!err.empty());
    DeleteFileW(text.c_str());
    RemoveDirectoryW(TempDir(L"sfg_spoof_probe").c_str());
}

TEST(Spoof_TheInstallersCopyIsLoadedFromItsOwnFolder) {
    CHECK(SpoofPath(L"D:\\Game\\sotf-dlssg") == L"D:\\Game\\sotf-dlssg\\spoof\\version.dll");
    SpoofInputs in;
    CHECK(DecideSpoof(in).action == SpoofAction::NotPresent);
    in.own_exists = true;
    in.own_sha256 = kPinnedSpoofSha256;
    CHECK(DecideSpoof(in).action == SpoofAction::LoadOwn);
    // RedLoader's version.dll in the game folder changes nothing.
    in.game_loaded = true;
    in.game_loaded_sha256 = kOtherSha;
    CHECK(DecideSpoof(in).action == SpoofAction::LoadOwn);
}

TEST(Spoof_AnotherModsVersionDllInTheGameFolderIsLeftAlone) {
    SpoofInputs in;
    in.game_loaded = true;
    in.game_loaded_sha256 = kOtherSha;
    in.allow_any = true;
    SpoofDecision d = DecideSpoof(in);
    CHECK(d.action == SpoofAction::NotPresent);
    CHECK(d.reason.find("RedLoader") != std::string::npos);
    in.game_loaded = false;
    in.game_exists = true;
    in.game_sha256 = kOtherSha;
    CHECK(DecideSpoof(in).action == SpoofAction::NotPresent);
}

TEST(Spoof_ThePinnedFileInTheGameFolderStillCounts) {
    SpoofInputs in;
    in.game_loaded = true;
    in.game_loaded_sha256 = kPinnedSpoofSha256;
    in.own_exists = true;  // never a second copy
    in.own_sha256 = kPinnedSpoofSha256;
    CHECK(DecideSpoof(in).action == SpoofAction::AlreadyLoaded);
    SpoofInputs file;
    file.game_exists = true;
    file.game_sha256 = kPinnedSpoofSha256;
    CHECK(DecideSpoof(file).action == SpoofAction::LoadGameFolder);
}

TEST(Spoof_AnUnknownInstallerCopyNeedsSpoofLoadAnyAndMfgNeverLoads) {
    SpoofInputs in;
    in.own_exists = true;
    in.own_sha256 = kOtherSha;
    SpoofDecision d = DecideSpoof(in);
    CHECK(d.action == SpoofAction::Refused);
    CHECK(d.reason.find("spoof_load_any=1") != std::string::npos);
    CHECK(d.reason.find(kOtherSha) != std::string::npos);
    in.allow_any = true;
    CHECK(DecideSpoof(in).action == SpoofAction::LoadOwn);
    in.own_is_mfg = true;
    CHECK(DecideSpoof(in).action == SpoofAction::Refused);
    in.own_is_mfg = false;
    in.own_sha256.clear();
    in.allow_any = false;
    CHECK(DecideSpoof(in).action == SpoofAction::Refused);
}
