#include "pause_rules.h"

#include "camera_record.h"

namespace sfg {

bool GameCursorShowing(HWND gameWindow) {
    const HWND foreground = GetForegroundWindow();
    if (!foreground || !gameWindow) return false;
    if (foreground != gameWindow && GetAncestor(foreground, GA_ROOT) != GetAncestor(gameWindow, GA_ROOT)) return false;
    CURSORINFO ci{};
    ci.cbSize = sizeof(ci);
    return GetCursorInfo(&ci) && ci.flags == CURSOR_SHOWING && ci.hCursor != nullptr;
}

std::string PauseRules::Update(uint32_t cameraFlags, bool cursorShowing) {
    resumed_ = false;
    // Unity keeps Cursor.visible while a locked cursor is hidden, and Windows
    // shows the cursor of another window that lies under it: a menu needs both.
    const bool menu = cursorShowing && (!(cameraFlags & kCamCursorKnown) || (cameraFlags & kCamCursorVisible));
    const char* why = nullptr;
    if (cameraFlags & kCamPaused) {
        why = "the game is paused (pause_in_menus=1)";
    } else if (menu) {
        why = "a menu or the inventory is open: the mouse cursor is visible (pause_in_menus=1)";
    }
    if (why) {
        // The first reason of a pause stays, so that one menu is one log line.
        if (!paused_) reason_ = why;
        paused_ = true;
        clear_frames_ = 0;
        return reason_;
    }
    if (!paused_) return {};
    if (++clear_frames_ < kResumeFrames) return reason_;
    paused_ = false;
    resumed_ = true;
    clear_frames_ = 0;
    reason_.clear();
    return {};
}

}  // namespace sfg
