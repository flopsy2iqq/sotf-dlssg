// Runtime mode (standalone or proxy) from the bridge's own module path, the
// banner line about the game folder's dxgi.dll, and the banner's first line.
#include <regex>
#include <string>

#include "bootstrap.h"
#include "test_framework.h"

using namespace sfg;

// The version comes from CMakeLists.txt, and the release workflow expects the tag v<major.minor.patch>.
TEST(Banner_VersionIsMajorMinorPatch) {
    CHECK(std::regex_match(std::string(SFG_VERSION), std::regex(R"(\d+\.\d+\.\d+)")));
}

TEST(Banner_NamesTheVersionAndWhatTheBridgeDoes) {
    const std::string line = BannerLine();
    std::printf("  %s\n", line.c_str());
    const std::string head = std::string("sotf-dlssg ") + SFG_VERSION + " (";
    CHECK(line.compare(0, head.size(), head) == 0);
    CHECK(!line.empty() && line.back() == ')');
    CHECK(line.find("DLSS Frame Generation 2X/3X/4X") != std::string::npos);
    CHECK(line.find("Reflex") != std::string::npos);
    CHECK(line.find("Streamline") != std::string::npos);
    // A release banner names no development milestone.
    CHECK(!std::regex_search(line, std::regex(R"(\bM\d\b)")));
}

// What the bootstrap starts: nothing when disabled, which is what the user
// chose, and nothing in a process without graphics.
TEST(BridgeStart_NothingStartsWhenDisabledOrHeadless) {
    CHECK(PlanBridgeStart(true, false).start);
    CHECK(PlanBridgeStart(true, false).reason.empty());
    CHECK(!PlanBridgeStart(true, true).start);
    CHECK(PlanBridgeStart(true, true).reason.find("dedicated server") != std::string::npos);
    CHECK_EQ(PlanBridgeStart(false, true).reason, std::string("disabled in sotf-dlssg.ini"));
}

TEST(BridgeStart_TheServerAndBatchModeAreHeadless) {
    CHECK(IsHeadless(L"D:\\Server\\SonsOfTheForestDS.exe", L""));
    CHECK(IsHeadless(L"D:\\Game\\SonsOfTheForest.exe", L"SonsOfTheForest.exe -batchmode"));
    CHECK(IsHeadless(L"D:\\Game\\SonsOfTheForest.exe", L"x -NoGraphics"));
    CHECK(!IsHeadless(L"D:\\Game\\SonsOfTheForest.exe", L"SonsOfTheForest.exe -screen-width 1920"));
}

TEST(BridgeMode_DxgiDllIsStandalone) {
    CHECK(BridgeModeFromPath(L"C:\\Games\\Sons Of The Forest\\dxgi.dll") == BridgeMode::Standalone);
    CHECK(BridgeModeFromPath(L"C:\\Games\\Sons Of The Forest\\DXGI.DLL") == BridgeMode::Standalone);
    CHECK(BridgeModeFromPath(L"C:/Games/Sons Of The Forest/Dxgi.dll") == BridgeMode::Standalone);
    CHECK(BridgeModeFromPath(L"dxgi.dll") == BridgeMode::Standalone);
    CHECK(BridgeModeFromPath(L"\\\\?\\C:\\Program Files (x86)\\Steam\\steamapps\\common\\Sons Of The Forest\\dxgi.dll") ==
          BridgeMode::Standalone);
}

TEST(BridgeMode_AnyOtherNameIsProxy) {
    CHECK(BridgeModeFromPath(L"C:\\Games\\Sons Of The Forest\\sotf-dlssg.dll") == BridgeMode::Proxy);
    CHECK(BridgeModeFromPath(L"C:\\dxgi.dll\\sotf-dlssg.dll") == BridgeMode::Proxy);
    CHECK(BridgeModeFromPath(L"C:\\Games\\Sons Of The Forest\\dxgi.dll.bak") == BridgeMode::Proxy);
    CHECK(BridgeModeFromPath(L"C:\\Games\\Sons Of The Forest\\mydxgi.dll") == BridgeMode::Proxy);
    CHECK(BridgeModeFromPath(L"C:\\Games\\Sons Of The Forest\\dxgi") == BridgeMode::Proxy);
    CHECK(BridgeModeFromPath(L"") == BridgeMode::Proxy);
}

TEST(BridgeMode_Names) {
    CHECK(std::string(BridgeModeName(BridgeMode::Standalone)) == "standalone");
    CHECK(std::string(BridgeModeName(BridgeMode::Proxy)) == "proxy");
}

TEST(BridgeMode_StandaloneBannerNeverCallsTheBridgeReShade) {
    const std::string line = GameFolderDxgiLine(true, true, "C:\\Game\\dxgi.dll", "no version resource");
    CHECK(line == "dxgi.dll: C:\\Game\\dxgi.dll is this bridge (standalone), not ReShade");
    CHECK(line.find("ReShade:") == std::string::npos);
}

TEST(BridgeMode_ProxyBannerNamesReShade) {
    CHECK(GameFolderDxgiLine(true, false, "C:\\Game\\dxgi.dll", "6.8.0.2155") ==
          "ReShade: C:\\Game\\dxgi.dll, version 6.8.0.2155");
    CHECK(GameFolderDxgiLine(false, false, "", "") == "ReShade: dxgi.dll is not loaded from the game folder");
}
