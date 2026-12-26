// The refusal rules (compat.h): their order, their texts, and which of
// Unity's swap chains the bridge stands in for.
#include <windows.h>
#include <dxgi1_2.h>

#include <string>

#include "compat.h"
#include "temp_dir.h"
#include "test_framework.h"

using namespace sfg;

namespace {

CompatInputs GoodInputs() {
    CompatInputs in;
    in.hags_on = true;
    return in;
}

std::string Reason(const CompatInputs& in) { return EvaluateCompat(in).reason; }

bool Has(const std::string& text, const char* part) { return text.find(part) != std::string::npos; }

// What UnityPlayer.dll 2022.2.16 asks for in windowed and borderless mode.
DXGI_SWAP_CHAIN_DESC1 UnityDesc() {
    DXGI_SWAP_CHAIN_DESC1 d{};
    d.Width = 1920;
    d.Height = 1080;
    d.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    d.SampleDesc.Count = 1;
    d.BufferUsage = 0x30;
    d.BufferCount = 2;
    d.Scaling = DXGI_SCALING_STRETCH;
    d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    d.Flags = 0x842;
    return d;
}

}  // namespace

TEST(Compat_GoodInputsPass) {
    const CompatResult r = EvaluateCompat(GoodInputs());
    CHECK(r.ok);
    CHECK(r.reason.empty());
}

TEST(Compat_RulesAreReportedInOrder) {
    CompatInputs in;  // everything wrong
    in.nvpresent_caller = true;
    in.chain_refusal = "a chain reason";
    in.dlss5_bridge_loaded = true;
    in.renodx_dlss5_loaded = true;
    CHECK(Has(Reason(in), "NVIDIA Smooth Motion (the driver's own frame generation) is active"));
    CHECK(Has(Reason(in), "install.bat"));
    in.nvpresent_caller = false;
    CHECK_EQ(Reason(in), std::string("a chain reason"));
    in.chain_refusal.clear();
    CHECK(Has(Reason(in), "DLSS 5 Bridge (dlss5-bridge.addon64)"));
    in.dlss5_bridge_loaded = false;
    CHECK(Has(Reason(in), "RenoDX DLSS5 (renodx-dlss5.addon64)"));
    in.renodx_dlss5_loaded = false;
    CHECK_EQ(Reason(in), std::string("hardware-accelerated GPU scheduling is off"));
    in.hags_on = true;
    CHECK(EvaluateCompat(in).ok);
}

TEST(Compat_TheSmoothMotionReasonFollowsTheDriverProfile) {
    CompatInputs in = GoodInputs();
    in.nvpresent_caller = true;
    CHECK(SmoothMotionFixOf(in) == SmoothMotionFix::Installer);
    in.sm_profile = "Sons of the Forest";
    CHECK(SmoothMotionFixOf(in) == SmoothMotionFix::Installer);
    in.sm_dx11_excluded = true;
    CHECK(SmoothMotionFixOf(in) == SmoothMotionFix::GlobalProfile);
    CHECK(Has(Reason(in), "\"Base Profile\""));
    in.sm_dx11_excluded = false;
    in.sm_profile_foreign = true;
    in.sm_profile = "Another Game With A Long Name";
    CHECK(SmoothMotionFixOf(in) == SmoothMotionFix::ForeignProfile);
    CHECK(Has(Reason(in), "\"Another Game With...\""));
}

TEST(Compat_UnitysFlipChainIsProxied) {
    DXGI_SWAP_CHAIN_FULLSCREEN_DESC fs{};
    fs.Windowed = TRUE;
    CHECK_EQ(ChainShapeRefusal(UnityDesc(), &fs), std::string());
    CHECK_EQ(ChainShapeRefusal(UnityDesc(), nullptr), std::string());
}

TEST(Compat_ExclusiveFullscreenHdrAndMsaaPassThroughWithAReason) {
    DXGI_SWAP_CHAIN_FULLSCREEN_DESC fs{};
    fs.Windowed = FALSE;
    CHECK(Has(ChainShapeRefusal(UnityDesc(), &fs), "exclusive fullscreen"));
    // Unity's exclusive chain: blt model, one buffer, made windowed first.
    DXGI_SWAP_CHAIN_DESC1 d = UnityDesc();
    d.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    d.BufferCount = 1;
    fs.Windowed = TRUE;
    CHECK(Has(ChainShapeRefusal(d, &fs), "borderless or windowed"));
    for (DXGI_FORMAT f : {DXGI_FORMAT_R16G16B16A16_FLOAT, DXGI_FORMAT_R10G10B10A2_UNORM}) {
        d = UnityDesc();
        d.Format = f;
        CHECK(Has(ChainShapeRefusal(d, &fs), "HDR output is on"));
    }
    d = UnityDesc();
    d.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    CHECK(Has(ChainShapeRefusal(d, &fs), "unsupported swap chain format 87"));
    d = UnityDesc();
    d.SampleDesc.Count = 4;
    CHECK(Has(ChainShapeRefusal(d, &fs), "4 samples"));
}

TEST(Compat_AspectMismatchBoundaries) {
    CHECK(!AspectMismatch(1920, 1080, 1280, 720));
    CHECK(!AspectMismatch(1920, 1080, 1281, 720));
    CHECK(AspectMismatch(1920, 1080, 1290, 720));
    CHECK(!AspectMismatch(0, 1080, 1290, 720));
}

TEST(Compat_TheOldDlss5BridgeFileNameCountsAsDlss5Bridge) {
    REQUIRE(GetModuleHandleW(L"dlss5-bridge.addon64") == nullptr);
    REQUIRE(GetModuleHandleW(L"dlss5-dx11-bridge.addon64") == nullptr);
    CHECK(LoadedDlss5BridgeFile().empty());
    sfg_test::TempDir dir(L"compat_dlss5");
    const std::wstring copy = dir.Str() + L"\\dlss5-dx11-bridge.addon64";
    REQUIRE(CopyFileW(L"" SFG_SPOOF_FIXTURE_PATH, copy.c_str(), FALSE));
    const HMODULE m = LoadLibraryW(copy.c_str());
    REQUIRE(m != nullptr);
    CHECK_EQ(LoadedDlss5BridgeFile(), std::string("dlss5-dx11-bridge.addon64"));
    const CompatInputs in = ReadCompatInputs();
    CHECK(in.dlss5_bridge_loaded);
    CHECK_EQ(in.dlss5_bridge_file, std::string("dlss5-dx11-bridge.addon64"));
    FreeLibrary(m);
    CHECK(LoadedDlss5BridgeFile().empty());
}

TEST(Compat_ReadHagsMatchesRegistry) {
    DWORD value = 0;
    DWORD size = sizeof(value);
    HKEY key = nullptr;
    bool expected = false;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers", 0, KEY_READ,
                      &key) == ERROR_SUCCESS) {
        DWORD type = 0;
        if (RegQueryValueExW(key, L"HwSchMode", nullptr, &type, reinterpret_cast<BYTE*>(&value), &size) ==
                ERROR_SUCCESS &&
            type == REG_DWORD)
            expected = value == 2;
        RegCloseKey(key);
    }
    CHECK_EQ(ReadHagsEnabled(), expected);
}
