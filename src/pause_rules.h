#pragma once
// pause_in_menus: real frames only while a menu, the inventory or a dialog is
// open, because DLSS-G would interpolate its text and the mouse cursor.
#include <windows.h>

#include <cstdint>
#include <string>

namespace sfg {

// The mouse cursor is on screen while the game window has the focus:
// GetCursorInfo's CURSOR_SHOWING with a cursor image (Unity hides it with an
// empty one). False while another window has the focus, where Streamline
// pauses by itself.
bool GameCursorShowing(HWND gameWindow);

class PauseRules {
public:
    // Frames without any sign of a menu before DLSS-G comes back, so that a
    // cursor that flickers between two screens does not toggle it.
    static constexpr unsigned kResumeFrames = 10;

    // Once per Present: the CameraFlags of the frame's record (0 without one)
    // and GameCursorShowing. The reason to keep DLSS-G off, or empty. A menu
    // is a cursor that both Unity and Windows show, or Windows alone while
    // Unity's state is unknown; the first sign of one counts at once.
    std::string Update(uint32_t cameraFlags, bool cursorShowing);
    // The last Update was the first one without a reason after a pause.
    bool Resumed() const { return resumed_; }
    bool Paused() const { return paused_; }

private:
    bool paused_ = false;
    bool resumed_ = false;
    unsigned clear_frames_ = 0;
    std::string reason_;
};

}  // namespace sfg
