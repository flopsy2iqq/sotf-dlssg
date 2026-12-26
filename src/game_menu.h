#pragma once
// The "Frame Generation" row on the game's graphics settings page, below the
// game's DLSS row: Off, 2X, 3X, 4X as far as the GPU allows, and under the
// name a small line that says what DLSS-G does or why it is off.
//
// The row is a copy of the DLSS row's GameObject only. The game does not know
// it: it is not in the page's list of options and has none of its settings
// objects, so choosing a value never touches the game's own settings. The
// bridge reads the copy's dropdown in the page's own update, on the main
// thread, and passes a new choice to the presenter through FgShared, which
// saves it in sotf-dlssg.ini.
//
// All names of the game's classes are in one table in game_menu.cpp.
#include <string>
#include <vector>

#include "fg_shared.h"

namespace sfg {

// Main thread, after Il2CppApi::Bind with the runtime ready. False with *error
// when a name or a signature does not fit: then there is no row, and the ini
// and the hotkey still work.
bool InstallGameMenu(std::string* error);
void RemoveGameMenu();  // tests

// ---- Pure: what the row shows.

// "Off", then "2X" up to the highest multiplier Streamline allows; "Off" alone
// when the bridge cannot generate frames in this session.
std::vector<std::string> MenuOptions(const FgStatus& status);
// The option of the status' choice, within MenuOptions.
int MenuIndex(const FgStatus& status);
// The FgShared request of an option: 0 is Off, 1 is 2X, ...
int MenuChoice(int index);
// The name with the status line in TextMesh Pro's rich text.
std::string MenuLabel(const FgStatus& status);

}  // namespace sfg
