// The Unity side over a fake GameAssembly.dll (tests/fake_gameassembly): name
// and signature checks (il2cpp_api.h), the camera hook (unity_camera.h), the
// event in front of the interface (hudless.h), the settings row (game_menu.h)
// and the moment it all happens (unity_host.h). Plus the pure camera maths
// and the ring. No GPU needed.
#include <windows.h>

#include <cmath>
#include <cstring>
#include <string>

#include "camera_math.h"
#include "camera_ring.h"
#include "child_process.h"
#include "fake_gameassembly/fake_gameassembly.h"
#include "fg_shared.h"
#include "game_menu.h"
#include "hudless.h"
#include "il2cpp_api.h"
#include "test_framework.h"
#include "unity_camera.h"
#include "unity_host.h"

using namespace sfg;

namespace {

// A camera at pos, turned by yaw (radians) to the right, in HDRP's
// conventions: a view matrix that looks along -z, a projection flipped for a
// render texture, reversed Z.
HdCameraRaw MakeRaw(float x, float y, float z, float yaw = 0, float fovDeg = 60, float n = 0.1f, float f = 2000) {
    HdCameraRaw r;
    const float c = std::cos(yaw), s = std::sin(yaw);
    const float right[3] = {c, 0, -s};
    const float up[3] = {0, 1, 0};
    const float fwd[3] = {s, 0, c};
    for (int i = 0; i < 3; ++i) {
        r.view[0 + 4 * i] = right[i];
        r.view[1 + 4 * i] = up[i];
        r.view[2 + 4 * i] = -fwd[i];
    }
    r.view[15] = 1;
    const float t = 1.0f / std::tan(fovDeg * 0.5f / 57.29577951f);
    r.proj[0] = t * 9 / 16;
    r.proj[5] = -t;
    r.proj[8] = 0.0007f;  // the jitter, which must not matter
    r.proj[11] = -1;
    r.pos[0] = x;
    r.pos[1] = y;
    r.pos[2] = z;
    r.jitter[0] = 0.125f;
    r.jitter[1] = -0.375f;
    r.zBuffer[0] = f / n - 1;
    r.zBuffer[1] = 1;
    r.zBuffer[2] = 1 / n - 1 / f;
    r.zBuffer[3] = 1 / f;
    r.width = 1280;
    r.height = 720;
    return r;
}

FakeGaCamera ToFake(const HdCameraRaw& r) {
    FakeGaCamera c{};
    std::memcpy(c.view, r.view, sizeof(c.view));
    std::memcpy(c.proj, r.proj, sizeof(c.proj));
    std::memcpy(c.pos, r.pos, sizeof(c.pos));
    std::memcpy(c.jitter, r.jitter, sizeof(c.jitter));
    std::memcpy(c.zBuffer, r.zBuffer, sizeof(c.zBuffer));
    c.width = r.width;
    c.height = r.height;
    c.firstFrame = r.firstFrame;
    return c;
}

bool Near(float a, float b, float tol = 1e-3f) { return std::fabs(a - b) <= tol; }

CameraRecord WithJitter(float x, float y, float fov = 60) {
    CameraRecord r;
    r.jitterX = x;
    r.jitterY = y;
    r.fovVDeg = fov;
    return r;
}

struct Game {
    HMODULE module = LoadLibraryW(FAKE_GAMEASSEMBLY_PATH);
    FakeGa* ga = nullptr;
    Config config;
    Game() {
        const auto get = reinterpret_cast<FakeGaGetFn>(GetProcAddress(module, "FakeGaGet"));
        ga = get ? get() : nullptr;
        ResetUnityHostForTest();
        ga->attached = true;
        ga->hide = ga->retype = nullptr;
        ga->cursorVisible = ga->labelFights = ga->throwInClone = ga->localized = false;
        ga->timeScale = 1;
        ga->dlssPasses = ga->finalTargetPasses = ga->eventsRun = ga->eventsUnbound = ga->clones = ga->gameSettingWrites = 0;
        CameraRing::Get().Clear();
        FgShared::Get().Update([](FgStatus& s) { s = FgStatus(); });
        unsigned choice = 0;
        bool save = false;
        FgShared::Get().TakeRequest(&choice, &save);
    }
    ~Game() {
        ga->hide = ga->retype = nullptr;
        ga->ClosePage();
        ResetUnityHostForTest();
        FgShared::Get().Update([](FgStatus& s) { s = FgStatus(); });
    }
    bool Attempt() { return UnityHostAttempt(module, config); }
};

struct CountingSink : HudlessSink {
    int events = 0;
    HudlessResult result = HudlessResult::Picture;
    HudlessResult OnBeforeInterface(std::string* why) override {
        ++events;
        *why = "a reason";
        return result;
    }
};

}  // namespace

// ---------------------------------------------------------------- camera maths

TEST(CameraMath_ReadsHdrpsConventions) {
    CameraRecord r;
    std::string why;
    REQUIRE(RecordFromHdCamera(MakeRaw(10, 2, -5, 0.5f), &r, &why));
    CHECK(Near(r.side[0], std::cos(0.5f)) && Near(r.side[2], -std::sin(0.5f)));
    CHECK(Near(r.up[1], 1));
    CHECK(Near(r.fwd[0], std::sin(0.5f)) && Near(r.fwd[2], std::cos(0.5f)));
    // Left-handed: right = up x forward.
    CHECK(Near(r.up[1] * r.fwd[2] - r.up[2] * r.fwd[1], r.side[0]));
    CHECK_EQ(r.pos[0], 10.0f);
    CHECK(Near(r.fovVDeg, 60, 0.01f));  // the flipped projection has the same field of view
    CHECK(Near(r.clipNear, 0.1f, 1e-5f));
    CHECK(Near(r.clipFar, 2000, 0.5f));
    CHECK_EQ(r.renderW, 1280.0f);
    CHECK_EQ(r.jitterX, 0.125f);
    CHECK_EQ(r.flags, 0u);
}

TEST(CameraMath_RefusesWhatIsNotAPerspectiveCamera) {
    CameraRecord r;
    std::string why;
    HdCameraRaw raw = MakeRaw(0, 0, 0);
    raw.view[0] = 3;
    CHECK(!RecordFromHdCamera(raw, &r, &why));
    CHECK(why.find("rotation") != std::string::npos);
    raw = MakeRaw(0, 0, 0);
    raw.proj[11] = 0;  // orthographic
    CHECK(!RecordFromHdCamera(raw, &r, &why));
    raw = MakeRaw(0, 0, 0);
    raw.zBuffer[2] = -5;  // not reversed
    CHECK(!RecordFromHdCamera(raw, &r, &why));
    CHECK(why.find("reversed") != std::string::npos);
    raw = MakeRaw(0, 0, 0);
    raw.width = 0;
    CHECK(!RecordFromHdCamera(raw, &r, &why));
    raw = MakeRaw(std::nanf(""), 0, 0);
    CHECK(!RecordFromHdCamera(raw, &r, &why));
}

TEST(CameraMath_JumpsAreCutsNotFastTurns) {
    CameraRecord a, b;
    std::string why;
    const double dt = 1.0 / 60;
    REQUIRE(RecordFromHdCamera(MakeRaw(0, 0, 0), &a, &why));
    REQUIRE(RecordFromHdCamera(MakeRaw(0.5f, 0, 0.5f, 0.4f), &b, &why));
    CHECK(!CameraJumped(a, b, dt));
    REQUIRE(RecordFromHdCamera(MakeRaw(20, 0, 0), &b, &why));
    CHECK(CameraJumped(a, b, dt));
    CHECK(!CameraJumped(a, b, 0.5));  // half a second at 40 m/s
    REQUIRE(RecordFromHdCamera(MakeRaw(0, 0, 0, 1.6f), &b, &why));
    CHECK(CameraJumped(a, b, dt));
    REQUIRE(RecordFromHdCamera(MakeRaw(0, 0, 0, 0, 40), &b, &why));  // aiming through a scope
    CHECK(CameraJumped(a, b, dt));
}

TEST(CameraRing_MatchesByJitterMagnitudeAndDropsOlderRecords) {
    CameraRing ring;
    CameraRecord r;
    CHECK(ring.Take(0.1f, 0.2f, &r) == CameraMatch::None);
    ring.Push(WithJitter(0.1f, 0.2f, 1));
    ring.Push(WithJitter(0.3f, -0.4f, 2));
    ring.Push(WithJitter(-0.2f, 0.1f, 3));
    REQUIRE(ring.Take(-0.3f, 0.4f, &r) == CameraMatch::ByJitter);
    CHECK_EQ(r.fovVDeg, 2.0f);
    CHECK_EQ(r.id, 2ull);
    CHECK_EQ(ring.Size(), 1u);
    // No record has this jitter: the oldest unused one.
    REQUIRE(ring.Take(0.45f, 0.45f, &r) == CameraMatch::Oldest);
    CHECK_EQ(r.fovVDeg, 3.0f);
    CHECK(ring.Take(0.45f, 0.45f, &r) == CameraMatch::None);
}

TEST(CameraRing_OverflowDropsTheOldest) {
    CameraRing ring;
    for (int i = 0; i < 11; ++i) ring.Push(WithJitter(0, 0, static_cast<float>(i)));
    CHECK_EQ(ring.Size(), CameraRing::kCapacity);
    CHECK_EQ(ring.Overflowed(), 3ull);
    CameraRecord r;
    REQUIRE(ring.Take(0, 0, &r) == CameraMatch::Oldest);
    CHECK_EQ(r.fovVDeg, 3.0f);
    ring.Clear();
    CHECK_EQ(ring.Size(), 0u);
}

// ---------------------------------------------------------------- il2cpp

TEST(Il2Cpp_TypeNamesAreComparedInOneSpelling) {
    CHECK_EQ(NormalizeTypeName("A.B+C/D"), std::string("A.B.C.D"));
    CHECK_EQ(NormalizeTypeName("System.Collections.Generic.List`1<System.String>"),
             std::string("System.Collections.Generic.List<System.String>"));
    int x = 0, y = 7;
    CHECK(SafeRead(&y, &x, sizeof(x)) && x == 7);
    CHECK(!SafeRead(reinterpret_cast<const void*>(16), &x, sizeof(x)));
}

TEST(Unity_NothingHappensBeforeTheRuntimeIsReady) {
    Game game;
    game.ga->attached = false;
    CHECK(!game.Attempt());
    CHECK(CameraSourceProblem().find("hook") != std::string::npos);
    game.ga->attached = true;
    CHECK(game.Attempt());
    CHECK_EQ(CameraSourceProblem(), std::string("the camera hook has not run yet"));
}

TEST(Unity_AModuleWithoutTheExportsIsRefused) {
    Game game;
    CHECK(UnityHostAttempt(GetModuleHandleW(L"kernel32.dll"), game.config));
    CHECK(CameraSourceProblem().find("does not export il2cpp_get_corlib") != std::string::npos);
}

// ---------------------------------------------------------------- the camera hook

TEST(Unity_TheCameraHookPushesOneRecordPerDlssPass) {
    Game game;
    REQUIRE(game.Attempt());
    HdCameraRaw raw = MakeRaw(100, 5, 40, 0.2f);
    FakeGaCamera data = ToFake(raw);
    void* camera = game.ga->NewCamera(&data);
    game.ga->RunDlssPass(camera);
    CHECK_EQ(game.ga->dlssPasses, 1);  // the original ran
    CameraRecord r;
    REQUIRE(CameraRing::Get().Take(-0.125f, 0.375f, &r) == CameraMatch::ByJitter);
    CHECK(Near(r.pos[0], 100) && Near(r.fovVDeg, 60, 0.01f) && Near(r.clipNear, 0.1f, 1e-5f));
    CHECK_EQ(r.renderW, 1280.0f);
    CHECK_EQ(r.renderH, 720.0f);
    CHECK_EQ(r.flags, static_cast<uint32_t>(kCamJumped | kCamCursorKnown));  // a camera not seen before

    data.pos[0] += 0.1f;
    game.ga->SetCamera(camera, &data);
    game.ga->cursorVisible = true;
    game.ga->timeScale = 0;
    game.ga->RunDlssPass(camera);
    REQUIRE(CameraRing::Get().Take(-0.125f, 0.375f, &r) == CameraMatch::ByJitter);
    CHECK_EQ(r.flags, static_cast<uint32_t>(kCamCursorKnown | kCamCursorVisible | kCamPaused));

    data.pos[2] += 500;  // a teleport
    game.ga->SetCamera(camera, &data);
    game.ga->cursorVisible = false;
    game.ga->timeScale = 1;
    game.ga->RunDlssPass(camera);
    REQUIRE(CameraRing::Get().Take(-0.125f, 0.375f, &r) == CameraMatch::ByJitter);
    CHECK_EQ(r.flags, static_cast<uint32_t>(kCamJumped | kCamCursorKnown));

    // A camera that cannot be used gives no record, and the game goes on.
    data.width = 0;
    game.ga->SetCamera(camera, &data);
    game.ga->RunDlssPass(camera);
    game.ga->RunDlssPass(nullptr);
    CHECK_EQ(CameraRing::Get().Size(), 0u);
    CHECK_EQ(game.ga->dlssPasses, 5);
}

TEST(Unity_AMissingOrChangedNameLeavesTheGameUnpatched) {
    const char* const missing[] = {"DLSSPass",  "InternalNVIDIARender",         "hdCamera", "ViewConstants",
                                   "viewMatrix", "<actualWidth>k__BackingField", "taaJitter"};
    for (const char* name : missing) {
        Game game;
        game.ga->hide = name;
        CHECK(game.Attempt());
        const std::string problem = CameraSourceProblem();
        if (problem.find(name) == std::string::npos) std::printf("  %s: %s\n", name, problem.c_str());
        CHECK(problem.find("the camera hook is not installed: ") == 0);
        CHECK(problem.find(name) != std::string::npos);
        FakeGaCamera data = ToFake(MakeRaw(0, 0, 0));
        game.ga->hide = nullptr;
        game.ga->RunDlssPass(game.ga->NewCamera(&data));
        CHECK_EQ(game.ga->dlssPasses, 1);
        CHECK_EQ(CameraRing::Get().Size(), 0u);
    }
    for (const char* name : {"InternalNVIDIARender", "projMatrix"}) {
        Game game;
        game.ga->retype = name;
        CHECK(game.Attempt());
        CHECK(CameraSourceProblem().find("System.UInt64") != std::string::npos);
    }
}

// ---------------------------------------------------------------- the end of the pipeline

// One event per camera, behind the pass's own commands; the interface comes
// after the pipeline. The counts say where a missing picture got lost.
TEST(Unity_TheHudlessEventRunsWhenTheTargetIsBound) {
    Game game;
    REQUIRE(game.Attempt());
    CountingSink sink;
    SetHudlessSink(&sink);
    TakeHudlessCounts();
    game.ga->RunFinalTargetPass(nullptr, nullptr);
    CHECK_EQ(game.ga->finalTargetPasses, 1);
    CHECK_EQ(sink.events, 1);
    CHECK_EQ(game.ga->eventsRun, 1);
    CHECK_EQ(game.ga->eventsUnbound, 0);
    for (const HudlessResult r : {HudlessResult::OtherTarget, HudlessResult::NoFrame, HudlessResult::Refused}) {
        sink.result = r;
        game.ga->RunFinalTargetPass(nullptr, nullptr);
    }
    SetHudlessSink(nullptr);
    game.ga->RunFinalTargetPass(nullptr, nullptr);
    CHECK_EQ(sink.events, 4);
    HudlessCounts c = TakeHudlessCounts();
    CHECK_EQ(c.passes, 5ull);
    CHECK_EQ(c.noCommand, 0ull);
    CHECK_EQ(c.events, 5ull);
    CHECK_EQ(c.noSink, 1ull);
    CHECK_EQ(c.pictures, 1ull);
    CHECK_EQ(c.otherTarget, 1ull);
    CHECK_EQ(c.noFrame, 1ull);
    CHECK_EQ(c.refused, 1ull);
    CHECK_EQ(c.why, std::string("a reason"));
    c = TakeHudlessCounts();
    CHECK_EQ(c.passes + c.events, 0ull);
    CHECK(c.why.empty());
}

TEST(Unity_HudlessOffOrMissingLeavesTheCameraWorking) {
    {
        Game game;
        game.config.hudless = false;
        REQUIRE(game.Attempt());
        game.ga->RunFinalTargetPass(nullptr, nullptr);
        CHECK_EQ(game.ga->eventsRun, 0);
        CHECK_EQ(CameraSourceProblem(), std::string("the camera hook has not run yet"));
    }
    Game game;
    game.ga->hide = "UnityEngine.Rendering.CommandBuffer::IssuePluginEventAndDataInternal";
    REQUIRE(game.Attempt());
    game.ga->RunFinalTargetPass(nullptr, nullptr);
    CHECK_EQ(game.ga->finalTargetPasses, 1);
    CHECK_EQ(game.ga->eventsRun, 0);
    CHECK_EQ(CameraSourceProblem(), std::string("the camera hook has not run yet"));
}

// ---------------------------------------------------------------- the settings row

namespace {
void Status(bool on, unsigned mult, unsigned max) {
    FgShared::Get().Update([&](FgStatus& s) {
        s.availability = FgAvailability::Available;
        s.fgOn = s.fgUserOn = on;
        s.multRequested = s.multUsed = mult;
        s.multMax = max;
        s.reason = on ? "on" : "off by the user (hotkey)";
    });
}
}  // namespace

TEST(Unity_TheSettingsRowSitsBelowTheDlssRow) {
    Game game;
    REQUIRE(game.Attempt());
    Status(true, 3, 4);
    game.ga->OpenPage();
    CHECK_EQ(game.ga->RowCount(), 3);
    game.ga->UpdatePage();
    REQUIRE(game.ga->RowCount() == 4);
    CHECK_EQ(std::string(game.ga->RowName(1)), std::string("DlssOptionGui"));
    CHECK_EQ(std::string(game.ga->RowName(2)), std::string("FrameGenerationOptionGui (sotf-dlssg)"));
    CHECK_EQ(std::string(game.ga->RowOptions(2)), std::string("Off|2X|3X|4X"));
    CHECK_EQ(game.ga->RowValue(2), 2);
    CHECK(game.ga->RowActive(2));
    CHECK(std::string(game.ga->RowLabel(2)).find("Frame Generation") == 0);
    // The game's own row is as it was.
    CHECK_EQ(std::string(game.ga->RowOptions(1)), std::string("OFF|Quality|Balanced"));
    CHECK_EQ(game.ga->RowValue(1), 1);
    CHECK_EQ(std::string(game.ga->RowLabel(1)), std::string("Dlss"));
    for (int i = 0; i < 40; ++i) game.ga->UpdatePage();
    CHECK_EQ(game.ga->RowCount(), 4);
    CHECK_EQ(game.ga->clones, 1);
}

TEST(Unity_AChoiceInTheRowIsARequestAndNeverAGameSetting) {
    Game game;
    REQUIRE(game.Attempt());
    Status(true, 2, 4);
    game.ga->OpenPage();
    game.ga->UpdatePage();
    REQUIRE(game.ga->RowCount() == 4);
    unsigned choice = 9;
    bool save = false;
    CHECK(!FgShared::Get().TakeRequest(&choice, &save));
    game.ga->Choose(2, 3);
    game.ga->UpdatePage();
    REQUIRE(FgShared::Get().TakeRequest(&choice, &save));
    CHECK_EQ(choice, 4u);
    CHECK(save);
    CHECK_EQ(game.ga->gameSettingWrites, 0);
    // The presenter answers; the hotkey turns it off: the row follows.
    Status(true, 4, 4);
    for (int i = 0; i < 20; ++i) game.ga->UpdatePage();
    CHECK_EQ(game.ga->RowValue(2), 3);
    Status(false, 4, 4);
    for (int i = 0; i < 20; ++i) game.ga->UpdatePage();
    CHECK_EQ(game.ga->RowValue(2), 0);
    CHECK(std::string(game.ga->RowLabel(2)).find("off by the user (hotkey)") != std::string::npos);
    CHECK(!FgShared::Get().TakeRequest(&choice, &save));
    // Streamline turns out to allow less.
    Status(true, 4, 2);
    for (int i = 0; i < 20; ++i) game.ga->UpdatePage();
    CHECK_EQ(std::string(game.ga->RowOptions(2)), std::string("Off|2X"));
    CHECK_EQ(game.ga->RowValue(2), 1);
    CHECK(!FgShared::Get().TakeRequest(&choice, &save));
}

TEST(Unity_TheRowSurvivesANewPageAndALocalisedLabel) {
    Game game;
    REQUIRE(game.Attempt());
    Status(true, 2, 2);
    game.ga->OpenPage();
    game.ga->UpdatePage();
    CHECK_EQ(game.ga->handles, 4);
    game.ga->ClosePage();
    game.ga->OpenPage();
    game.ga->UpdatePage();
    CHECK_EQ(game.ga->RowCount(), 4);
    CHECK_EQ(game.ga->clones, 2);
    CHECK_EQ(game.ga->handles, 4);  // the old ones were freed
    game.ga->labelFights = true;
    for (int i = 0; i < 31; ++i) game.ga->UpdatePage();
    game.ga->labelFights = false;
    for (int i = 0; i < 15; ++i) game.ga->UpdatePage();
    CHECK(std::string(game.ga->RowLabel(2)).find("Frame Generation") == 0);
}

TEST(Unity_ATranslatedGameLeavesTheRowsOptionsAlone) {
    Game game;
    REQUIRE(game.Attempt());
    Status(true, 3, 4);
    game.ga->localized = true;
    game.ga->OpenPage();
    game.ga->UpdatePage();
    REQUIRE(game.ga->RowCount() == 4);
    CHECK_EQ(std::string(game.ga->RowOptions(2)), std::string("Off|2X|3X|4X"));
    CHECK_EQ(std::string(game.ga->RowCaption(2)), std::string("3X"));
    // The game's own row is still translated.
    CHECK_EQ(std::string(game.ga->RowOptions(1)), std::string("Aus|Qualitaet|Ausgewogen"));
}

TEST(Unity_OptionsRenamedByTheGameAreWrittenBackInTheNextFrame) {
    Game game;
    game.ga->hide = "GameObjectLocalizer";  // the component cannot be removed from the copy
    REQUIRE(game.Attempt());
    game.ga->hide = nullptr;
    Status(true, 2, 4);
    game.ga->localized = true;
    game.ga->OpenPage();
    game.ga->UpdatePage();
    REQUIRE(game.ga->RowCount() == 4);
    CHECK_EQ(std::string(game.ga->RowCaption(2)), std::string("Qualitaet"));
    game.ga->UpdatePage();
    CHECK_EQ(std::string(game.ga->RowOptions(2)), std::string("Off|2X|3X|4X"));
    CHECK_EQ(std::string(game.ga->RowCaption(2)), std::string("2X"));
    CHECK_EQ(game.ga->RowValue(2), 1);
    unsigned choice = 9;
    bool save = false;
    CHECK(!FgShared::Get().TakeRequest(&choice, &save));  // writing them back is no choice
}

TEST(Unity_AFailingRowGivesUpWithoutASecondDlssRow) {
    {
        Game game;
        game.ga->throwInClone = true;
        REQUIRE(game.Attempt());
        game.ga->OpenPage();
        for (int i = 0; i < 10; ++i) game.ga->UpdatePage();
        CHECK_EQ(game.ga->RowCount(), 3);
        game.ga->throwInClone = false;  // it stays off for the session
        for (int i = 0; i < 10; ++i) game.ga->UpdatePage();
        CHECK_EQ(game.ga->RowCount(), 3);
    }
    for (const char* name : {"GraphicsOptionsGui", "_dropdown", "SetValueWithoutNotify", "TMP_Text"}) {
        Game game;
        game.ga->hide = name;
        REQUIRE(game.Attempt());
        game.ga->hide = nullptr;
        game.ga->OpenPage();
        game.ga->UpdatePage();
        CHECK_EQ(game.ga->RowCount(), 3);
        CHECK_EQ(CameraSourceProblem(), std::string("the camera hook has not run yet"));  // the camera works
    }
}

// ---------------------------------------------------------------- the moment

// The hooks are written on the window's thread, from its message loop. In a
// process of its own: the built bridge DLL, which other tests load, waits for
// a GameAssembly.dll and a message loop too and would patch the fake first.
TEST(Unity_TheHostInstallsFromTheMessageLoop) {
    CHECK_EQ(sfg_test::RunChildTest("Child_Unity_TheHost", 30000), 0);
}

TEST(Child_Unity_TheHost) {
    Game game;
    const HWND hwnd = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0, 0, 16, 16, nullptr, nullptr, nullptr, nullptr);
    REQUIRE(hwnd != nullptr);
    game.ga->attached = false;
    REQUIRE(GetModuleHandleW(L"GameAssembly.dll") == game.module);
    StartUnityHost(hwnd, game.config);
    const ULONGLONG start = GetTickCount64();
    bool early = false;
    while (!UnityHostDone() && GetTickCount64() - start < 10000) {
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
        if (GetTickCount64() - start > 800) game.ga->attached = true;  // il2cpp_init is done
        if (!game.ga->attached && UnityHostDone()) early = true;
        Sleep(5);
    }
    CHECK(!early);
    CHECK(UnityHostDone());
    CHECK_EQ(CameraSourceProblem(), std::string("the camera hook has not run yet"));
    Sleep(400);  // the host's thread ends before the fake is reset
    DestroyWindow(hwnd);
}

// ---------------------------------------------------------------- the check of the copy

TEST(HudlessCheck_JudgesOnlyARowOfWrongPictures) {
    HudlessCheck c;
    for (unsigned i = 1; i < HudlessCheck::kWrongInARow; ++i) CHECK(!c.Judge(0.9f));
    CHECK(!c.Judge(0.1f));  // a normal interface in between
    for (unsigned i = 1; i < HudlessCheck::kWrongInARow; ++i) CHECK(!c.Judge(0.9f));
    CHECK(c.Judge(0.9f));
    CHECK(c.Wrong());
}
