// The state behind the settings row (fg_shared.h), the row's texts and
// options (game_menu.h), and the pause rules (pause_rules.h).
#include <string>

#include "camera_record.h"
#include "fg_policy.h"
#include "fg_shared.h"
#include "game_menu.h"
#include "ini.h"
#include "pause_rules.h"
#include "test_framework.h"

using namespace sfg;

namespace {

FgStatus Running() {
    FgStatus s;
    s.availability = FgAvailability::Available;
    s.fgOn = s.fgUserOn = true;
    s.multRequested = s.multUsed = 3;
    s.multMax = 4;
    s.baseFps = 60;
    s.presentedFps = 180;
    s.reason = "on";
    return s;
}

std::string OptionsText(const FgStatus& s) {
    std::string t;
    for (const std::string& o : MenuOptions(s)) t += (t.empty() ? "" : " ") + o;
    return t;
}

}  // namespace

TEST(FgShared_ARequestIsTakenOnceAndTheLastOneWins) {
    FgShared shared;
    unsigned choice = 9;
    bool save = false;
    CHECK(!shared.TakeRequest(&choice, &save));
    CHECK(!shared.Request(1, true));
    CHECK(!shared.Request(5, true));
    CHECK(shared.Request(3, false));
    CHECK(shared.Request(0, true));
    REQUIRE(shared.TakeRequest(&choice, &save));
    CHECK_EQ(choice, 0u);
    CHECK(save);
    CHECK(!shared.TakeRequest(&choice, &save));
}

TEST(FgShared_ASavedChoiceWritesOnlyItsKeys) {
    const IniKeyValues off = SavedChoiceKeys(0);
    REQUIRE(off.size() == 1u);
    CHECK(off[0].first == "start_with_fg" && off[0].second == "0");
    const IniKeyValues three = SavedChoiceKeys(3);
    REQUIRE(three.size() == 2u);
    CHECK(three[0].first == "start_with_fg" && three[0].second == "1");
    CHECK(three[1].first == "fg_multiplier" && three[1].second == "3");
}

TEST(FgShared_MultiplierMaxIsZeroUntilKnown) {
    CHECK_EQ(MultiplierMax(false, 0), 0u);
    CHECK_EQ(MultiplierMax(false, 3), 0u);
    CHECK_EQ(MultiplierMax(true, 0), 2u);  // a failed query: 2X only
    CHECK_EQ(MultiplierMax(true, 1), 2u);
    CHECK_EQ(MultiplierMax(true, 2), 3u);
    CHECK_EQ(MultiplierMax(true, 3), 4u);
    CHECK_EQ(MultiplierMax(true, 5), 4u);
}

TEST(FgShared_TheReasonIsOnThenTheUsersSwitchThenTheGate) {
    CHECK_EQ(StatusReason(true, true, "off by the user (hotkey)", ""), std::string("on"));
    CHECK_EQ(StatusReason(false, false, "off by the user (hotkey)", "not supported"),
             std::string("off by the user (hotkey)"));
    CHECK_EQ(StatusReason(false, true, "off by the user (hotkey)", "game paused"), std::string("game paused"));
    CHECK_EQ(StatusReason(false, true, "off by the user (hotkey)", ""), std::string("off"));
    // A stall skips every frame's decision.
    CHECK_EQ(GateReasonNow(true, true, ""), std::string("D3D12 stall"));
    CHECK_EQ(GateReasonNow(false, true, "not supported"), std::string("not supported"));
    CHECK_EQ(GateReasonNow(true, false, "game paused"), std::string("game paused"));
}

TEST(FgShared_DlssgOnWithoutGeneratedFramesIsAPause) {
    CHECK(FgPausedInSecond(52, 31, 0, true));
    CHECK(!FgPausedInSecond(52, 52, 1, true));
    CHECK(!FgPausedInSecond(56, 1, 0, true));    // the first second after the enable
    CHECK(!FgPausedInSecond(52, 52, 0, false));  // slDLSSGGetState never answered
    CHECK(!FgPausedInSecond(0, 0, 0, true));
}

TEST(FgShared_HotkeyTextNamesTheChord) {
    Hotkey hk;
    CHECK_EQ(HotkeyText(hk), std::string("Ctrl+F10"));
    REQUIRE(ParseHotkey("ctrl+shift+g", &hk));
    CHECK_EQ(HotkeyText(hk), std::string("Ctrl+Shift+G"));
}

TEST(GameMenu_OffersWhatTheGpuAllows) {
    FgStatus s = Running();
    CHECK_EQ(OptionsText(s), std::string("Off 2X 3X 4X"));
    s.multMax = 2;
    CHECK_EQ(OptionsText(s), std::string("Off 2X"));
    s.multMax = 0;  // not asked yet: up to the configured one
    CHECK_EQ(OptionsText(s), std::string("Off 2X 3X"));
    s.availability = FgAvailability::ProxyNoFg;
    CHECK_EQ(OptionsText(s), std::string("Off"));
    s.availability = FgAvailability::PassThrough;
    CHECK_EQ(OptionsText(s), std::string("Off"));
}

TEST(GameMenu_IndexAndChoiceAreEachOthersInverse) {
    FgStatus s = Running();
    CHECK_EQ(MenuIndex(s), 2);
    for (unsigned m = 2; m <= 4; ++m) {
        s.multRequested = m;
        CHECK_EQ(MenuChoice(MenuIndex(s)), static_cast<int>(m));
    }
    s.multMax = 2;  // 4X was asked for, the GPU allows 2X
    CHECK_EQ(MenuIndex(s), 1);
    s.fgUserOn = false;
    CHECK_EQ(MenuIndex(s), 0);
    CHECK_EQ(MenuChoice(0), 0);
}

TEST(GameMenu_TheLabelSaysWhatRunsOrWhyNot) {
    FgStatus s = Running();
    CHECK_EQ(MenuLabel(s), std::string("Frame Generation\n<size=55%>on, 3X: 60 to 180 fps</size>"));
    s.fgPaused = true;
    CHECK(MenuLabel(s).find("waiting for the game window") != std::string::npos);
    // The row is seen in a menu, where DLSS-G waits.
    s = Running();
    s.fgOn = false;
    s.menuPaused = true;
    s.reason = "a menu or the inventory is open";
    CHECK_EQ(MenuLabel(s), std::string("Frame Generation\n<size=55%>on, waits while a menu is open; before it 3X: 60 to "
                                       "180 fps</size>"));
    s = Running();
    s.fgOn = false;
    s.reason = "a <b>menu</b> is open";
    CHECK_EQ(MenuLabel(s), std::string("Frame Generation\n<size=55%>off: a (b)menu(/b) is open</size>"));
    s.availability = FgAvailability::PassThrough;
    s.stateReason = std::string(300, 'x');
    const std::string text = MenuLabel(s);
    CHECK(text.size() < 170);
    CHECK(text.find("...</size>") != std::string::npos);
}

// The game's upscaler is chosen in its row "Dynamic Resolution" (Off, DLSS,
// FSR ...); its row "Dlss" only holds the quality mode and keeps it while DLSS
// is off. The hint has to name the row, and to fit into the label.
TEST(MenuLabel_WithoutDlssNamesTheGamesRowInFull) {
    FgStatus s;
    s.availability = FgAvailability::Available;
    s.fgUserOn = true;
    s.reason = kNoEvaluateReason;
    const std::string text = MenuLabel(s);
    CHECK(text.find("set Dynamic Resolution to DLSS and press Apply") != std::string::npos);
    CHECK(text.find("...</size>") == std::string::npos);
}

TEST(PauseRules_AMenuPausesAtOnceAndResumesAfterTenClearFrames) {
    PauseRules p;
    CHECK(p.Update(0, false).empty());
    CHECK(!p.Resumed());
    const std::string why = p.Update(kCamCursorKnown | kCamCursorVisible, true);
    CHECK(why.find("mouse cursor is visible") != std::string::npos);
    CHECK(p.Paused());
    for (unsigned i = 1; i < PauseRules::kResumeFrames; ++i) {
        CHECK_EQ(p.Update(0, false), why);
        CHECK(!p.Resumed());
    }
    CHECK(p.Update(0, false).empty());
    CHECK(p.Resumed());
    CHECK(!p.Paused());
    CHECK(p.Update(0, false).empty());
    CHECK(!p.Resumed());
}

TEST(PauseRules_WindowsCursorAndTheTimeScaleCountToo) {
    PauseRules p;
    CHECK(!p.Update(0, true).empty());  // Unity's state is not known
    PauseRules q;
    CHECK(q.Update(kCamCursorKnown | kCamCursorVisible, false).empty());  // locked while playing
    CHECK(q.Update(kCamCursorKnown, true).empty());  // another window's cursor
    CHECK(q.Update(kCamPaused | kCamCursorVisible, true).find("the game is paused") != std::string::npos);
    CHECK(!GameCursorShowing(nullptr));
}
