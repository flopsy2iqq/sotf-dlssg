#include "unity_host.h"

#include <atomic>
#include <mutex>

#include "game_menu.h"
#include "hudless.h"
#include "il2cpp_api.h"
#include "log.h"
#include "probe.h"
#include "unity_camera.h"

namespace sfg {

namespace {

constexpr DWORD kPollMs = 250;
constexpr ULONGLONG kGiveUpMs = 5 * 60 * 1000;

std::atomic<bool> g_started{false};
std::atomic<bool> g_done{false};
std::atomic<unsigned> g_generation{0};  // tests only: a reset ends an older thread
std::mutex g_config_mu;
Config g_config;

Config CurrentConfig() {
    std::lock_guard<std::mutex> lock(g_config_mu);
    return g_config;
}

LRESULT CALLBACK OnMessage(int code, WPARAM w, LPARAM l) {
    static thread_local bool inside = false;
    if (code >= 0 && !g_done && !inside) {
        inside = true;
        try {
            if (const HMODULE ga = GetModuleHandleW(L"GameAssembly.dll"))
                if (UnityHostAttempt(ga, CurrentConfig())) g_done = true;
        } catch (...) {
            LOGE("unity: exception while the hooks were installed");
            SetCameraSourceProblem("the camera hook is not installed: exception");
            g_done = true;
        }
        inside = false;
    }
    return CallNextHookEx(nullptr, code, w, l);
}

DWORD WINAPI HostThread(void* param) {
    const DWORD tid = GetWindowThreadProcessId(static_cast<HWND>(param), nullptr);
    const ULONGLONG start = GetTickCount64();
    const unsigned generation = g_generation;
    HHOOK hook = nullptr;
    while (!g_done && tid && generation == g_generation) {
        if (GetTickCount64() - start > kGiveUpMs) {
            LOGW("unity: the game's scripting runtime was not ready after 5 minutes; no camera, so no DLSS-G");
            SetCameraSourceProblem("the camera hook is not installed: the game's scripting runtime was never ready");
            g_done = true;
            break;
        }
        if (GetModuleHandleW(L"GameAssembly.dll")) {
            if (!hook) {
                hook = SetWindowsHookExW(WH_GETMESSAGE, OnMessage, nullptr, tid);
                if (!hook) {
                    LOGW("unity: SetWindowsHookEx failed (%lu); no camera, so no DLSS-G", GetLastError());
                    SetCameraSourceProblem("the camera hook is not installed: no access to the main thread");
                    g_done = true;
                    break;
                }
            }
            PostThreadMessageW(tid, WM_NULL, 0, 0);
        }
        Sleep(kPollMs);
    }
    if (hook) UnhookWindowsHookEx(hook);
    return 0;
}

// One module's result, in the log and for the probe.
void Report(const char* what, bool ok, const std::string& error, const char* consequence) {
    Probe::Get().Note("il2cpp", std::string(what) + (ok ? ": all names found, hook installed" : ": " + error));
    if (!ok) LOGW("unity: %s: %s; %s", what, error.c_str(), consequence);
}

}  // namespace

bool UnityHostAttempt(HMODULE gameAssembly, const Config& config) {
    Il2CppApi& api = Il2CppApi::Get();
    std::string err;
    if (!api.Bound() && !api.Bind(gameAssembly, &err)) {
        LOGW("unity: %s; no camera, so no DLSS-G", err.c_str());
        SetCameraSourceProblem("the camera hook is not installed: " + err);
        Probe::Get().Note("il2cpp", err);
        return true;
    }
    if (!api.RuntimeReady()) return false;
    err.clear();
    const bool camera = InstallUnityCamera(&err);
    Report("camera", camera, err, "DLSS-G stays off (did a game update change the renderer?)");
    if (config.hudless) {
        err.clear();
        const bool hudless = InstallHudlessEvent(&err);
        Report("picture without the interface", hudless, err, "DLSS-G works without it");
    }
    if (config.settings_row) {
        err.clear();
        const bool menu = InstallGameMenu(&err);
        Report("settings row", menu, err, "use the hotkey or sotf-dlssg.ini");
    }
    return true;
}

void StartUnityHost(HWND mainWindow, const Config& config) {
    if (g_started.exchange(true)) return;
    {
        std::lock_guard<std::mutex> lock(g_config_mu);
        g_config = config;
    }
    const HANDLE t = CreateThread(nullptr, 0, HostThread, mainWindow, 0, nullptr);
    if (t) {
        CloseHandle(t);
    } else {
        LOGW("unity: no thread for the hooks (%lu); no camera, so no DLSS-G", GetLastError());
    }
}

bool UnityHostDone() { return g_done; }

void ResetUnityHostForTest() {
    ++g_generation;
    RemoveGameMenu();
    RemoveHudlessEvent();
    RemoveUnityCamera();
    Il2CppApi::Get().Unbind();
    g_done = false;
    g_started = false;
}

}  // namespace sfg
