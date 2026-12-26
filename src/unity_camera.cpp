#include "unity_camera.h"

#include <windows.h>

#include <atomic>
#include <mutex>

#include "camera_math.h"
#include "camera_ring.h"
#include "il2cpp_api.h"
#include "inline_hook.h"
#include "log.h"

namespace sfg {

namespace {

constexpr char kHdrp[] = "UnityEngine.Rendering.HighDefinition";

struct Offsets {
    int params_camera = -1;  // DLSSPass.Parameters.hdCamera
    int view = -1, proj = -1, pos = -1;
    int jitter = -1, z_buffer = -1;
    int width = -1, height = -1, first_frame = -1;
};

std::mutex g_problem_mu;
std::string g_problem = "the camera hook is not installed yet";
Offsets g_offsets;
InlineHook* g_hook = nullptr;
bool g_installed = false;
bool (*g_cursor_visible)() = nullptr;
float (*g_time_scale)() = nullptr;

// The last record of each camera, by the address of its HDCamera. The
// address is only compared, never used.
struct Known {
    const void* camera = nullptr;
    CameraRecord last;
};
Known g_known[4];
unsigned g_next_known = 0;

// this, Parameters&, CameraResources, CommandBuffer, MethodInfo.
using InternalRenderFn = void (*)(void*, const void*, void*, void*, const void*);

double Seconds(int64_t from, int64_t to) {
    LARGE_INTEGER f{};
    QueryPerformanceFrequency(&f);
    return f.QuadPart ? static_cast<double>(to - from) / static_cast<double>(f.QuadPart) : 0.0;
}

bool ReadCamera(const void* camera, HdCameraRaw* raw) {
    const Offsets& o = g_offsets;
    uint8_t first = 0;
    const bool ok = SafeReadAt(camera, o.view, &raw->view) && SafeReadAt(camera, o.proj, &raw->proj) &&
                    SafeReadAt(camera, o.pos, &raw->pos) && SafeReadAt(camera, o.jitter, &raw->jitter) &&
                    SafeReadAt(camera, o.z_buffer, &raw->zBuffer) && SafeReadAt(camera, o.width, &raw->width) &&
                    SafeReadAt(camera, o.height, &raw->height) && SafeReadAt(camera, o.first_frame, &first);
    raw->firstFrame = first != 0;
    return ok;
}

void RecordCamera(const void* params) {
    const void* camera = nullptr;
    if (!SafeReadAt(params, g_offsets.params_camera, &camera) || !camera) return;
    HdCameraRaw raw;
    CameraRecord r;
    std::string why = "HDCamera could not be read";
    if (!ReadCamera(camera, &raw) || !RecordFromHdCamera(raw, &r, &why)) {
        SetCameraSourceProblem(why);
        static std::atomic<int> left{5};
        if (left.fetch_sub(1) > 0) LOGW("camera: a DLSS camera is not usable: %s", why.c_str());
        return;
    }
    LARGE_INTEGER now{};
    QueryPerformanceCounter(&now);
    r.qpc = now.QuadPart;
    Known* known = nullptr;
    for (Known& k : g_known)
        if (k.camera == camera) known = &k;
    if (!known) {
        known = &g_known[g_next_known++ % 4];
        known->camera = camera;
        r.flags |= kCamJumped;
    } else if (CameraJumped(known->last, r, Seconds(known->last.qpc, r.qpc))) {
        r.flags |= kCamJumped;
    }
    known->last = r;
    r.flags |= UnityStateFlags();
    CameraRing::Get().Push(r);
    static std::atomic<bool> first{true};
    if (first.exchange(false)) {
        SetCameraSourceProblem("no camera record for this frame");
        LOGI("camera: the hook runs: render %dx%d, fov %.2f, near %.4f, far %.1f, jitter (%.4f, %.4f)", raw.width,
             raw.height, r.fovVDeg, r.clipNear, r.clipFar, r.jitterX, r.jitterY);
    }
}

void DetourInternalRender(void* self, const void* params, void* resources, void* cmd, const void* method) {
    try {
        RecordCamera(params);
    } catch (...) {
    }
    reinterpret_cast<InternalRenderFn>(g_hook->Original())(self, params, resources, cmd, method);
}

bool Resolve(void** target, std::string* error) {
    const Il2CppApi& api = Il2CppApi::Get();
    Il2CppClass* pass = api.FindClass(kHdrp, "DLSSPass", nullptr, error);
    if (!pass) return false;
    MethodSpec render;
    render.name = "InternalNVIDIARender";
    render.params = {"UnityEngine.Rendering.HighDefinition.DLSSPass.Parameters&",
                     "UnityEngine.Rendering.HighDefinition.DLSSPass.CameraResources",
                     "UnityEngine.Rendering.CommandBuffer"};
    const Il2CppMethod* m = api.FindMethod(pass, render, error);
    if (!m) return false;
    *target = api.MethodCode(m, error);
    if (!*target) return false;

    Il2CppClass* params = api.FindClass(kHdrp, "DLSSPass", "Parameters", error);
    Il2CppClass* camera = api.FindClass(kHdrp, "HDCamera", nullptr, error);
    Il2CppClass* views = api.FindClass(kHdrp, "HDCamera", "ViewConstants", error);
    if (!params || !camera || !views) return false;
    Offsets o;
    int main_view = -1;
    const auto field = [&](Il2CppClass* cls, const char* name, const char* type, int* out) {
        *out = api.FieldOffset(cls, name, type, error);
        return *out >= 0;
    };
    if (!field(params, "hdCamera", "UnityEngine.Rendering.HighDefinition.HDCamera", &o.params_camera) ||
        !field(camera, "mainViewConstants", "UnityEngine.Rendering.HighDefinition.HDCamera.ViewConstants",
               &main_view) ||
        !field(views, "viewMatrix", "UnityEngine.Matrix4x4", &o.view) ||
        !field(views, "projMatrix", "UnityEngine.Matrix4x4", &o.proj) ||
        !field(views, "worldSpaceCameraPos", "UnityEngine.Vector3", &o.pos) ||
        !field(camera, "taaJitter", "UnityEngine.Vector4", &o.jitter) ||
        !field(camera, "zBufferParams", "UnityEngine.Vector4", &o.z_buffer) ||
        !field(camera, "<actualWidth>k__BackingField", "System.Int32", &o.width) ||
        !field(camera, "<actualHeight>k__BackingField", "System.Int32", &o.height) ||
        !field(camera, "<isFirstFrame>k__BackingField", "System.Boolean", &o.first_frame))
        return false;
    o.view += main_view;
    o.proj += main_view;
    o.pos += main_view;
    g_offsets = o;
    return true;
}

}  // namespace

bool InstallUnityCamera(std::string* error) {
    if (g_installed) return true;
    const Il2CppApi& api = Il2CppApi::Get();
    // Optional: without them only Windows' own cursor state pauses DLSS-G.
    g_cursor_visible = reinterpret_cast<bool (*)()>(api.ResolveIcall("UnityEngine.Cursor::get_visible"));
    g_time_scale = reinterpret_cast<float (*)()>(api.ResolveIcall("UnityEngine.Time::get_timeScale"));
    std::string why;
    void* target = nullptr;
    if (Resolve(&target, &why)) {
        if (!g_hook) g_hook = new InlineHook();  // never destroyed: the patch stays until the process ends
        g_installed = g_hook->Install(target, reinterpret_cast<void*>(&DetourInternalRender), &why);
    }
    if (!g_installed) {
        SetCameraSourceProblem("the camera hook is not installed: " + why);
        if (error) *error = why;
        return false;
    }
    SetCameraSourceProblem("the camera hook has not run yet");
    LOGI("camera: DLSSPass.InternalNVIDIARender hooked at GameAssembly.dll+0x%llX; cursor state %s, time scale %s",
         static_cast<unsigned long long>(static_cast<uint8_t*>(target) - reinterpret_cast<uint8_t*>(api.Module())),
         g_cursor_visible ? "readable" : "not found", g_time_scale ? "readable" : "not found");
    return true;
}

void RemoveUnityCamera() {
    if (g_hook) g_hook->Remove();
    g_installed = false;
    g_cursor_visible = nullptr;
    g_time_scale = nullptr;
    for (Known& k : g_known) k = Known();
}

std::string CameraSourceProblem() {
    std::lock_guard<std::mutex> lock(g_problem_mu);
    return g_problem;
}

void SetCameraSourceProblem(const std::string& text) {
    std::lock_guard<std::mutex> lock(g_problem_mu);
    g_problem = text;
}

uint32_t UnityStateFlags() {
    uint32_t flags = 0;
    if (g_cursor_visible) flags |= g_cursor_visible() ? kCamCursorKnown | kCamCursorVisible : kCamCursorKnown;
    if (g_time_scale && g_time_scale() == 0.0f) flags |= kCamPaused;
    return flags;
}

}  // namespace sfg
