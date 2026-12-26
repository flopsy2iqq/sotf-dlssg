#pragma once
// Installs everything that needs the game's scripting runtime (unity_camera,
// hudless, game_menu) at a moment when that is safe:
//  - GameAssembly.dll is loaded long after this DLL, and its functions may be
//    used only once il2cpp_init has finished;
//  - the hooks patch functions that only Unity's main thread runs, so they
//    are written on that thread, between two messages, where none of the
//    functions can be running.
// StartUnityHost, called when the game's main window gets its swap chain,
// starts one thread. It waits for GameAssembly.dll, and then has the window's
// thread run one attempt per 250 ms through a WH_GETMESSAGE hook until the
// runtime is ready there. After the attempt, or after 5 minutes, thread and
// message hook are gone.
#include <windows.h>

#include <string>

#include "config.h"

namespace sfg {

void StartUnityHost(HWND mainWindow, const Config& config);

// One attempt on the calling (main) thread. True when it is decided: hooks
// installed or refused; false when the runtime is not ready yet.
bool UnityHostAttempt(HMODULE gameAssembly, const Config& config);

bool UnityHostDone();
void ResetUnityHostForTest();  // removes the hooks

}  // namespace sfg
